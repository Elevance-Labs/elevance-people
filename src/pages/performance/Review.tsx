import { useCallback, useEffect, useMemo, useState } from 'react'
import { useParams } from 'react-router-dom'
import { Alert, Box, Button, LinearProgress, Stack, TextField, Typography } from '@mui/material'
import { useAuth } from '../../auth/AuthProvider'
import { supabase } from '../../lib/supabase'
import { formatDate, formatDay } from '../../lib/constants'
import {
  REVIEW_WITH_LINES,
  dueCountdown,
  formatScore,
  longDate,
  goalPlan,
  goalQuarterOf,
  monthLabel,
  overallScore,
  quarterLabel,
  reviewError,
  reviewState,
  sortLines,
  submitProblems,
  type ReviewWithLines,
} from '../../lib/performance'
import { SELF_REVIEW_WITH_LINES, hasSelfReview, type SelfReviewWithLines } from '../../lib/selfReviews'
import { titleAndLevel } from '../../lib/people'
import type { DirectoryEntry, PerformanceReview, ReviewExpectation, ReviewKpi } from '../../lib/types'
import { ConfirmDialog, PageHeader } from '../../components/common'
import { ReviewStateChip } from '../../components/Performance'
import { PrivateNotes } from '../../components/PrivateNotes'
import { Block, ExpectationLines, GoalProgress, KpiLines, RATING_HINT, Text } from '../../components/ReviewLines'

type GoalSource = Pick<PerformanceReview, 'id' | 'period' | 'status' | 'goal_set'>

// The parts of a draft the manager writes, compared to decide what to save.
const reviewFields = (r: ReviewWithLines) => ({
  evaluation: r.evaluation?.trim() ? r.evaluation : null,
  feedback: r.feedback?.trim() ? r.feedback : null,
  goal_set: r.goal_set?.trim() ? r.goal_set : null,
  goal_progress: r.goal_progress,
})
const kpiFields = (k: ReviewKpi) => ({ rating: k.rating, note: k.note?.trim() ? k.note : null })
const expectationFields = (x: ReviewExpectation) => ({ met: x.met, note: x.note?.trim() ? x.note : null })
const same = (a: object, b: object) => JSON.stringify(a) === JSON.stringify(b)

export default function Review() {
  const { id } = useParams()
  const { employee } = useAuth()
  const me = employee!.id
  const [saved, setSaved] = useState<ReviewWithLines | null>(null)
  const [draft, setDraft] = useState<ReviewWithLines | null>(null)
  const [people, setPeople] = useState<Map<string, DirectoryEntry>>(new Map())
  const [managerId, setManagerId] = useState<string | null>(null)
  const [others, setOthers] = useState<GoalSource[]>([])
  // The employee's own rating of the month: the manager gets it once this
  // review is submitted (RLS), so it never sways a draft.
  const [self, setSelf] = useState<SelfReviewWithLines | null>(null)
  const [loading, setLoading] = useState(true)
  const [error, setError] = useState<string | null>(null)
  const [problems, setProblems] = useState<string[]>([])
  const [busy, setBusy] = useState<'save' | 'submit' | 'acknowledge' | null>(null)
  const [notice, setNotice] = useState<string | null>(null)
  const [confirming, setConfirming] = useState(false)

  // Returns whether a submitted review still waits on the self-rating to be read.
  const load = useCallback(async () => {
    const { data, error: loadError } = await supabase
      .from('performance_reviews')
      .select(REVIEW_WITH_LINES)
      .eq('id', id!)
      .maybeSingle()
    if (loadError || !data) {
      setError(
        loadError
          ? loadError.message
          : 'Review not found. A review of you opens once you have submitted your self-rating for that month.',
      )
      setLoading(false)
      return false
    }
    const review = sortLines(data as unknown as ReviewWithLines)
    const ids = [review.employee_id, review.submitted_by].filter((x): x is string => !!x)
    const [peopleRes, nodeRes, othersRes, selfRes] = await Promise.all([
      supabase.from('employee_directory').select('id, full_name, designation, job_title').in('id', ids),
      supabase.from('org_chart_nodes').select('manager_id').eq('employee_id', review.employee_id).maybeSingle(),
      // The person's other reviews decide what the draft does with the goal.
      supabase.from('performance_reviews').select('id, period, status, goal_set').eq('employee_id', review.employee_id),
      supabase
        .from('self_reviews')
        .select(SELF_REVIEW_WITH_LINES)
        .eq('employee_id', review.employee_id)
        .eq('period', review.period)
        .eq('status', 'submitted')
        .maybeSingle(),
    ])
    const failure = peopleRes.error ?? nodeRes.error ?? othersRes.error ?? selfRes.error
    if (failure) setError(failure.message)
    else {
      setPeople(new Map((peopleRes.data as DirectoryEntry[]).map((p) => [p.id, p])))
      setManagerId((nodeRes.data as { manager_id: string | null } | null)?.manager_id ?? null)
      setOthers(othersRes.data as GoalSource[])
      setSelf(selfRes.data as unknown as SelfReviewWithLines | null)
      setSaved(review)
      setDraft(review)
      setError(null)
    }
    setLoading(false)
    return !selfRes.data && hasSelfReview(review.period)
  }, [id])

  useEffect(() => {
    load()
  }, [load])

  const plan = useMemo(() => (draft ? goalPlan(draft, others) : null), [draft, others])

  if (loading) return <LinearProgress />
  if (!draft || !saved || !plan) return <Alert severity="error">{error}</Alert>

  const editable = draft.status === 'draft' && managerId === me
  const own = draft.employee_id === me
  const person = people.get(draft.employee_id)
  const nameOf = (who: string | null) => (who && people.get(who)?.full_name) || 'someone no longer here'
  const dirty =
    !same(reviewFields(draft), reviewFields(saved)) ||
    draft.kpis.some((k, i) => !same(kpiFields(k), kpiFields(saved.kpis[i]))) ||
    draft.expectations.some((x, i) => !same(expectationFields(x), expectationFields(saved.expectations[i])))
  const score = overallScore(draft.kpis)
  const selfScore = self && overallScore(self.kpis)
  const selfLabel = own ? 'Your self-rating' : 'Self-rating'

  const setKpi = (i: number, change: Partial<ReviewKpi>) =>
    setDraft((d) => d && { ...d, kpis: d.kpis.map((k, j) => (j === i ? { ...k, ...change } : k)) })
  const setExpectation = (i: number, change: Partial<ReviewExpectation>) =>
    setDraft((d) => d && { ...d, expectations: d.expectations.map((x, j) => (j === i ? { ...x, ...change } : x)) })
  const setField = (change: Partial<PerformanceReview>) => setDraft((d) => d && { ...d, ...change })

  // Writes only what changed since the last save. False if anything failed.
  async function save() {
    const writes = []
    if (!same(reviewFields(draft!), reviewFields(saved!)))
      writes.push(() => supabase.from('performance_reviews').update(reviewFields(draft!)).eq('id', draft!.id))
    draft!.kpis.forEach((k, i) => {
      if (!same(kpiFields(k), kpiFields(saved!.kpis[i])))
        writes.push(() => supabase.from('performance_review_kpis').update(kpiFields(k)).eq('id', k.id))
    })
    draft!.expectations.forEach((x, i) => {
      if (!same(expectationFields(x), expectationFields(saved!.expectations[i])))
        writes.push(() => supabase.from('performance_review_expectations').update(expectationFields(x)).eq('id', x.id))
    })
    for (const write of writes) {
      const { error: saveError } = await write()
      if (saveError) {
        setError(reviewError(saveError))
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

  // Checks the draft, then asks for confirmation: a submitted review is final.
  function askToSubmit() {
    setError(null)
    setNotice(null)
    const found = submitProblems(draft!, plan!)
    setProblems(found)
    if (!found.length) setConfirming(true)
  }

  async function submit() {
    setConfirming(false)
    setBusy('submit')
    if (await save()) {
      const { error: submitError } = await supabase.rpc('review_submit', { p_review_id: draft!.id })
      if (submitError) setError(reviewError(submitError))
      else {
        const waiting = await load()
        setNotice(`Submitted. ${person?.full_name ?? 'They'} can ${waiting ? 'read it once they have rated themselves' : 'now read it'}.`)
      }
    }
    setBusy(null)
  }

  async function acknowledge() {
    setBusy('acknowledge')
    const { error: ackError } = await supabase.rpc('review_acknowledge', { p_review_id: draft!.id })
    setBusy(null)
    if (ackError) return setError(reviewError(ackError))
    load()
  }

  // Submitted: the goal as review_submit recorded it. Draft: as it will.
  const rated = draft.status === 'submitted'
    ? draft.goal_rated && { goal: draft.goal_rated, quarter: quarterLabel(draft.period) }
    : plan.rated
  const setsQuarter = draft.status === 'submitted'
    ? draft.goal_set && quarterLabel(goalQuarterOf(draft.period))
    : plan.sets

  return (
    <>
      <PageHeader
        title={`${own ? 'Your' : `${person?.full_name ?? 'Employee'}'s`} ${monthLabel(draft.period)} review`}
        subtitle={[titleAndLevel(person), `Due ${formatDate(draft.due_date)}`, score != null && `Overall ${formatScore(score)} / 5`,
          selfScore != null && `${selfLabel} ${formatScore(selfScore)} / 5`]
          .filter(Boolean)
          .join(' · ')}
        back={own ? '/performance' : managerId === me ? '/performance?tab=team' : `/performance/people/${draft.employee_id}`}
        actions={<ReviewStateChip state={reviewState(draft)} />}
      />

      <Stack spacing={2} sx={{ mb: 3 }}>
        {draft.status === 'submitted' && (
          <Alert severity={draft.acknowledged_at ? 'success' : 'info'} variant="outlined">
            Submitted by {nameOf(draft.submitted_by)} on {formatDay(draft.submitted_at!)}
            {draft.late && ', after the due date'}.{' '}
            {draft.acknowledged_at
              ? `Acknowledged on ${formatDay(draft.acknowledged_at)}.`
              : own
                ? 'Read it through, then acknowledge it below.'
                : 'Not yet acknowledged.'}
          </Alert>
        )}
        {editable && (
          <Alert
            severity={dueCountdown(draft.due_date).overdue ? 'error' : dueCountdown(draft.due_date).days <= 3 ? 'warning' : 'info'}
            variant="filled"
            aria-label="Due date"
          >
            <Typography variant="subtitle1" component="p" sx={{ fontWeight: 600 }}>
              Due {longDate(draft.due_date)} · {dueCountdown(draft.due_date).label}
            </Typography>
            <Typography variant="body2">
              Fill it in at your 1:1 with {person?.full_name ?? 'them'}, then submit it.
              {hasSelfReview(draft.period) &&
                " They rate themselves too: neither of you sees the other's ratings until you have both submitted."}
            </Typography>
          </Alert>
        )}
        {draft.status === 'submitted' && !own && !self && !draft.acknowledged_at && hasSelfReview(draft.period) && (
          <Alert severity="warning" variant="outlined">
            {person?.full_name ?? 'The employee'} hasn't submitted their self-rating yet. They can read this review once
            they do, and theirs will show here beside it.
          </Alert>
        )}
        {draft.status === 'draft' && !editable && (
          <Alert severity="info" variant="outlined">
            A draft. Only {person?.full_name ?? 'the employee'}'s manager can fill it in and submit it.
          </Alert>
        )}
      </Stack>

      <Stack spacing={3}>
        {/* The manager's own talking points, beside the form; never part of the review. */}
        {managerId === me && <PrivateNotes employeeId={draft.employee_id} name={person?.full_name ?? 'them'} />}

        <Block title="KPIs" subtitle={editable ? RATING_HINT : 'Rated out of 5'}>
          <KpiLines
            kpis={draft.kpis}
            editable={editable}
            notesRequired
            onChange={setKpi}
            other={self && { label: selfLabel, lines: self.kpis }}
          />
        </Block>

        <Block title="Expectations">
          <ExpectationLines
            expectations={draft.expectations}
            editable={editable}
            notesRequired
            onChange={setExpectation}
            other={self && { label: selfLabel, lines: self.expectations }}
          />
        </Block>

        <Block title="Goal">
          {rated && (
            <GoalProgress
              goal={rated.goal}
              quarter={rated.quarter}
              progress={draft.goal_progress}
              editable={editable}
              onChange={(goal_progress) => setField({ goal_progress })}
              other={self && { label: selfLabel, progress: self.goal_progress }}
            />
          )}
          {setsQuarter && (
            <Box>
              {editable ? (
                <TextField
                  label={`Goal for ${setsQuarter}`}
                  required
                  fullWidth
                  multiline
                  minRows={2}
                  helperText="Set in the first review of each quarter, then rated out of 10 in the next ones"
                  value={draft.goal_set ?? ''}
                  onChange={(e) => setField({ goal_set: e.target.value })}
                />
              ) : (
                <>
                  <Typography variant="body2" sx={{ color: 'text.secondary' }}>
                    Goal set for {setsQuarter}
                  </Typography>
                  <Text value={draft.goal_set} />
                </>
              )}
            </Box>
          )}
          {!rated && !setsQuarter && <Text value="No goal in this review." />}
        </Block>

        <Block title="Evaluation and feedback">
          {editable ? (
            <TextField
              label="Evaluation"
              required
              fullWidth
              multiline
              minRows={3}
              helperText={`How ${monthLabel(draft.period)} went`}
              value={draft.evaluation ?? ''}
              onChange={(e) => setField({ evaluation: e.target.value })}
            />
          ) : (
            <Box>
              <Typography variant="body2" sx={{ color: 'text.secondary' }}>
                Evaluation
              </Typography>
              <Text value={draft.evaluation} />
            </Box>
          )}
          {editable ? (
            <TextField
              label="Feedback"
              required
              fullWidth
              multiline
              minRows={3}
              helperText="What to keep doing and what to change"
              value={draft.feedback ?? ''}
              onChange={(e) => setField({ feedback: e.target.value })}
            />
          ) : (
            <Box>
              <Typography variant="body2" sx={{ color: 'text.secondary' }}>
                Feedback
              </Typography>
              <Text value={draft.feedback} />
            </Box>
          )}
        </Block>

        {self && (
          <Block title={own ? 'Your comments' : `${person?.full_name ?? 'Employee'}'s comments`} subtitle="From the self-rating">
            <Text value={self.comments} />
          </Block>
        )}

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

        <Stack direction="row" spacing={1.5} sx={{ justifyContent: 'flex-end' }}>
          {editable && (
            <>
              <Button onClick={saveDraft} loading={busy === 'save'} disabled={!dirty || !!busy}>
                Save draft
              </Button>
              <Button variant="contained" onClick={askToSubmit} loading={busy === 'submit'} disabled={!!busy}>
                Submit review
              </Button>
            </>
          )}
          {own && draft.status === 'submitted' && !draft.acknowledged_at && (
            <Button variant="contained" onClick={acknowledge} loading={busy === 'acknowledge'}>
              Acknowledge
            </Button>
          )}
        </Stack>
      </Stack>

      <ConfirmDialog
        open={confirming}
        title="Submit this review?"
        message={`Once submitted it can't be changed or reopened, by you or anyone else. ${
          person?.full_name ?? 'The employee'
        } will be able to read it${hasSelfReview(draft.period) ? ' once they have submitted their self-rating' : ''}.`}
        confirmLabel="Submit"
        onConfirm={submit}
        onClose={() => setConfirming(false)}
      />
    </>
  )
}
