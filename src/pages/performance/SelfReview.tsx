import { useCallback, useEffect, useState } from 'react'
import { Link, useParams } from 'react-router-dom'
import { Alert, Box, Button, LinearProgress, Stack, TextField } from '@mui/material'
import { useAuth } from '../../auth/AuthProvider'
import { supabase } from '../../lib/supabase'
import { formatDate, formatDay } from '../../lib/constants'
import { dueCountdown, formatScore, monthLabel, overallScore, quarterLabel } from '../../lib/performance'
import {
  SELF_REVIEW_WITH_LINES,
  selfReviewError,
  selfReviewProblems,
  selfReviewState,
  type SelfReviewWithLines,
} from '../../lib/selfReviews'
import type { ReviewExpectation, ReviewKpi } from '../../lib/types'
import { ConfirmDialog, PageHeader } from '../../components/common'
import { Block, ExpectationLines, GoalProgress, KpiLines, RATING_HINT, Text } from '../../components/ReviewLines'
import { SelfReviewChip } from '../../components/SelfReviews'

const blankToNull = (s: string | null) => (s?.trim() ? s : null)
// The parts of a draft the employee writes, compared to decide what to save.
const formFields = (s: SelfReviewWithLines) => ({ comments: blankToNull(s.comments), goal_progress: s.goal_progress })
const kpiFields = (k: ReviewKpi) => ({ rating: k.rating, note: blankToNull(k.note) })
const expectationFields = (x: ReviewExpectation) => ({ met: x.met, note: blankToNull(x.note) })
const same = (a: object, b: object) => JSON.stringify(a) === JSON.stringify(b)
const bySort = <T extends { sort_order: number }>(rows: T[]) => [...rows].sort((a, b) => a.sort_order - b.sort_order)

// One month's self-rating: the employee fills it in and submits it (final),
// without seeing their manager's review until then; their manager reads it
// after submitting that review, and HR once it's in. RLS decides who gets it.
export default function SelfReview() {
  const { id } = useParams()
  const { employee } = useAuth()
  const me = employee!.id
  const [saved, setSaved] = useState<SelfReviewWithLines | null>(null)
  const [draft, setDraft] = useState<SelfReviewWithLines | null>(null)
  const [name, setName] = useState<string | null>(null)
  // That month's review, once the viewer may read it.
  const [reviewId, setReviewId] = useState<string | null>(null)
  const [loading, setLoading] = useState(true)
  const [error, setError] = useState<string | null>(null)
  const [notice, setNotice] = useState<string | null>(null)
  const [problems, setProblems] = useState<string[]>([])
  const [busy, setBusy] = useState<'save' | 'submit' | null>(null)
  const [confirming, setConfirming] = useState(false)

  const load = useCallback(async () => {
    const { data, error: loadError } = await supabase
      .from('self_reviews')
      .select(SELF_REVIEW_WITH_LINES)
      .eq('id', id!)
      .maybeSingle()
    if (loadError || !data) {
      setError(loadError ? loadError.message : 'Self-rating not found.')
      setLoading(false)
      return
    }
    const row = data as unknown as SelfReviewWithLines
    const sorted = { ...row, kpis: bySort(row.kpis), expectations: bySort(row.expectations) }
    const [personRes, reviewRes] = await Promise.all([
      supabase.from('employee_directory').select('full_name').eq('id', row.employee_id).maybeSingle(),
      row.submitted_at
        ? supabase
            .from('performance_reviews')
            .select('id')
            .eq('employee_id', row.employee_id)
            .eq('period', row.period)
            .eq('status', 'submitted')
            .maybeSingle()
        : null,
    ])
    setName((personRes.data as { full_name: string } | null)?.full_name ?? null)
    setReviewId((reviewRes?.data as { id: string } | null | undefined)?.id ?? null)
    setSaved(sorted)
    setDraft(sorted)
    setError(null)
    setLoading(false)
  }, [id])

  useEffect(() => {
    load()
  }, [load])

  if (loading) return <LinearProgress />
  if (!draft || !saved) return <Alert severity="error">{error}</Alert>

  const mine = draft.employee_id === me
  const editable = mine && draft.status === 'draft'
  const month = monthLabel(draft.period)
  const countdown = dueCountdown(draft.due_date)
  const score = overallScore(draft.kpis)
  const dirty =
    !same(formFields(draft), formFields(saved)) ||
    draft.kpis.some((k, i) => !same(kpiFields(k), kpiFields(saved.kpis[i]))) ||
    draft.expectations.some((x, i) => !same(expectationFields(x), expectationFields(saved.expectations[i])))

  const setKpi = (i: number, change: Partial<ReviewKpi>) =>
    setDraft((d) => d && { ...d, kpis: d.kpis.map((k, j) => (j === i ? { ...k, ...change } : k)) })
  const setExpectation = (i: number, change: Partial<ReviewExpectation>) =>
    setDraft((d) => d && { ...d, expectations: d.expectations.map((x, j) => (j === i ? { ...x, ...change } : x)) })

  // Writes only what changed since the last save. False if anything failed.
  async function save() {
    const writes = []
    if (!same(formFields(draft!), formFields(saved!)))
      writes.push(() => supabase.from('self_reviews').update(formFields(draft!)).eq('id', draft!.id))
    draft!.kpis.forEach((k, i) => {
      if (!same(kpiFields(k), kpiFields(saved!.kpis[i])))
        writes.push(() => supabase.from('self_review_kpis').update(kpiFields(k)).eq('id', k.id))
    })
    draft!.expectations.forEach((x, i) => {
      if (!same(expectationFields(x), expectationFields(saved!.expectations[i])))
        writes.push(() => supabase.from('self_review_expectations').update(expectationFields(x)).eq('id', x.id))
    })
    for (const write of writes) {
      const { error: saveError } = await write()
      if (saveError) {
        setError(selfReviewError(saveError))
        return false
      }
    }
    setSaved(draft)
    return true
  }

  async function saveDraft() {
    setBusy('save')
    setError(null)
    setNotice(null)
    if (await save()) setNotice('Draft saved.')
    setBusy(null)
  }

  // Checks the draft, then asks for confirmation: once submitted it is final.
  function askToSubmit() {
    setError(null)
    setNotice(null)
    const found = selfReviewProblems(draft!)
    setProblems(found)
    if (!found.length) setConfirming(true)
  }

  async function submit() {
    setConfirming(false)
    setBusy('submit')
    if (await save()) {
      const { error: submitError } = await supabase.rpc('self_review_submit', { p_review_id: draft!.id })
      if (submitError) setError(selfReviewError(submitError))
      else {
        setNotice('Submitted. Thank you.')
        await load()
      }
    }
    setBusy(null)
  }

  return (
    <>
      <PageHeader
        title={`${mine ? 'Your' : `${name ?? 'Employee'}'s`} ${month} self-rating`}
        subtitle={[`Due ${formatDate(draft.due_date)}`, score != null && `Overall ${formatScore(score)} / 5`].filter(Boolean).join(' · ')}
        back={mine ? '/performance' : `/performance/people/${draft.employee_id}`}
        actions={<SelfReviewChip state={selfReviewState(draft)} />}
      />

      <Stack spacing={3}>
        {editable && (
          <Alert severity={countdown.overdue ? 'warning' : 'info'} variant="outlined">
            Rate your own {month}, on what your manager rates you on. Neither of you sees the other's ratings until you
            have both submitted. HR reads both.
            {countdown.overdue && ` It was due ${formatDate(draft.due_date)}, so it will be marked late.`}
          </Alert>
        )}
        {draft.submitted_at && (
          <Alert
            severity="info"
            variant="outlined"
            action={
              reviewId && (
                <Button component={Link} to={`/performance/reviews/${reviewId}`} color="inherit" size="small">
                  Compare with the review
                </Button>
              )
            }
          >
            Submitted on {formatDay(draft.submitted_at)}
            {draft.late && ', after the due date'}.
            {mine && !reviewId && " You can read your manager's review once they submit it."}
          </Alert>
        )}

        <Block title="KPIs" subtitle={editable ? RATING_HINT : 'Rated out of 5'}>
          <KpiLines kpis={draft.kpis} editable={editable} onChange={setKpi} />
        </Block>
        <Block title="Expectations">
          <ExpectationLines expectations={draft.expectations} editable={editable} onChange={setExpectation} />
        </Block>
        {draft.goal_rated && (
          <Block title="Goal">
            <GoalProgress
              goal={draft.goal_rated}
              quarter={quarterLabel(draft.period)}
              progress={draft.goal_progress}
              editable={editable}
              onChange={(goal_progress) => setDraft((d) => d && { ...d, goal_progress })}
            />
          </Block>
        )}
        <Block title="Comments">
          {editable ? (
            <TextField
              label="Your comments"
              fullWidth
              multiline
              minRows={3}
              helperText={`Optional: how ${month} went, what you're proud of, what got in the way`}
              value={draft.comments ?? ''}
              onChange={(e) => setDraft((d) => d && { ...d, comments: e.target.value })}
              slotProps={{ htmlInput: { maxLength: 5000 } }}
            />
          ) : (
            <Text value={draft.comments} />
          )}
        </Block>

        {problems.length > 0 && (
          <Alert severity="warning">
            Before submitting:
            <Box component="ul" sx={{ m: 0, pl: 2.5 }}>
              {problems.map((p) => (
                <li key={p}>{p}</li>
              ))}
            </Box>
          </Alert>
        )}
        {error && (
          <Alert severity="error" onClose={() => setError(null)}>
            {error}
          </Alert>
        )}
        {notice && <Alert severity="success">{notice}</Alert>}

        {editable && (
          <Stack direction="row" spacing={1.5} sx={{ justifyContent: 'flex-end' }}>
            <Button onClick={saveDraft} loading={busy === 'save'} disabled={!dirty || !!busy}>
              Save draft
            </Button>
            <Button variant="contained" onClick={askToSubmit} loading={busy === 'submit'} disabled={!!busy}>
              Submit self-rating
            </Button>
          </Stack>
        )}
      </Stack>

      <ConfirmDialog
        open={confirming}
        title="Submit your self-rating?"
        message="Once submitted it can't be changed. HR can read it, and your manager can once they have submitted their review of you."
        confirmLabel="Submit"
        onConfirm={submit}
        onClose={() => setConfirming(false)}
      />
    </>
  )
}
