import { useCallback, useEffect, useState } from 'react'
import { Navigate, useParams } from 'react-router-dom'
import {
  Alert,
  Box,
  Button,
  Chip,
  LinearProgress,
  MenuItem,
  Stack,
  TextField,
  ToggleButton,
  ToggleButtonGroup,
  Typography,
} from '@mui/material'
import { useAuth } from '../../auth/AuthProvider'
import { supabase } from '../../lib/supabase'
import { formatDate, formatDateRange, formatDay } from '../../lib/constants'
import { todayIso } from '../../lib/leaves'
import { formatScore } from '../../lib/performance'
import {
  CHECK_IN_LABELS,
  CHECK_IN_STATE_COLORS,
  CHECK_IN_STATE_LABELS,
  PIP_OUTCOME_LABELS,
  PIP_RATINGS,
  PIP_WITH_PARTS,
  addDays,
  canClose,
  checkInProblems,
  checkInState,
  closingFrom,
  pipError,
  pipScores,
  ratingLabel,
  sortPip,
  type CheckInWithRatings,
  type PipWithParts,
  type RatingDraft,
} from '../../lib/pips'
import type { DirectoryEntry, PipOutcome } from '../../lib/types'
import { FormDialog, PageHeader } from '../../components/common'
import { PipStatusChip } from '../../components/Pips'
import { Block, Text } from '../../components/ReviewLines'
import PipForm from './PipForm'

type Dialog = { kind: 'acknowledge' } | { kind: 'cancel' } | { kind: 'close' } | { kind: 'checkIn'; checkIn: CheckInWithRatings }

/**
 * One performance improvement plan. HR writes it (a draft shows the form),
 * closes, extends or cancels it; the manager or HR fills in the check-ins;
 * the employee reads everything and acknowledges it. RLS decides who gets it.
 */
export default function PipPage() {
  const { id } = useParams()
  // Only HR has the route to write one.
  if (id === 'new') return <Navigate to="/performance" replace />
  return id ? <ExistingPip key={id} id={id} /> : <PipForm />
}

function ExistingPip({ id }: { id: string }) {
  const { employee, isHr } = useAuth()
  const me = employee!.id
  const [pip, setPip] = useState<PipWithParts | null>(null)
  const [managerId, setManagerId] = useState<string | null>(null)
  const [names, setNames] = useState<Map<string, string>>(new Map())
  const [loading, setLoading] = useState(true)
  const [error, setError] = useState<string | null>(null)
  const [dialog, setDialog] = useState<Dialog | null>(null)

  const load = useCallback(async () => {
    const { data, error: loadError } = await supabase.from('pips').select(PIP_WITH_PARTS).eq('id', id).maybeSingle()
    if (loadError || !data) {
      setError(loadError ? loadError.message : 'Plan not found.')
      setLoading(false)
      return
    }
    const row = sortPip(data as unknown as PipWithParts)
    const [nodeRes, peopleRes] = await Promise.all([
      supabase.from('org_chart_nodes').select('manager_id').eq('employee_id', row.employee_id).maybeSingle(),
      supabase.from('employee_directory').select('id, full_name'),
    ])
    setManagerId((nodeRes.data as { manager_id: string | null } | null)?.manager_id ?? null)
    setNames(new Map(((peopleRes.data ?? []) as Pick<DirectoryEntry, 'id' | 'full_name'>[]).map((p) => [p.id, p.full_name])))
    setPip(row)
    setError(null)
    setLoading(false)
  }, [id])

  useEffect(() => {
    load()
  }, [load])

  if (loading) return <LinearProgress />
  if (!pip) return <Alert severity="error">{error}</Alert>
  if (pip.status === 'draft') return <PipForm pip={pip} onStarted={load} />

  const nameOf = (who: string | null) => (who && names.get(who)) || 'Someone no longer here'
  const mine = pip.employee_id === me
  const manages = isHr && !mine
  const checksIn = manages || (!mine && managerId === me)
  const active = pip.status === 'active'
  const scores = pipScores(pip)
  const closing = canClose(pip)
  const today = todayIso()
  const done = () => {
    setDialog(null)
    load()
  }

  return (
    <>
      <PageHeader
        title={mine ? 'Your performance improvement plan' : `${nameOf(pip.employee_id)}'s performance improvement plan`}
        subtitle={[formatDateRange(pip.start_date, pip.end_date), CHECK_IN_LABELS[pip.check_in_weeks].toLowerCase()].join(
          ' · check-ins ',
        )}
        back={mine ? '/performance' : isHr ? '/performance?tab=pips' : '/performance?tab=team'}
        actions={
          <Stack direction="row" spacing={1} sx={{ alignItems: 'center' }}>
            <PipStatusChip status={pip.status} />
            {manages && active && (
              <>
                <Button color="error" onClick={() => setDialog({ kind: 'cancel' })}>
                  Cancel plan
                </Button>
                <Button variant="contained" disabled={!closing} onClick={() => setDialog({ kind: 'close' })}>
                  Close plan
                </Button>
              </>
            )}
          </Stack>
        }
      />
      <Stack spacing={3}>
        {error && (
          <Alert severity="error" onClose={() => setError(null)}>
            {error}
          </Alert>
        )}
        {manages && active && (
          <Alert severity={closing ? (today > pip.end_date ? 'error' : 'warning') : 'info'} variant="outlined">
            {closing
              ? `Close or extend this plan by ${formatDate(pip.end_date)}${today > pip.end_date ? '. That has passed.' : '.'}`
              : `You can close or extend this plan from ${formatDate(closingFrom(pip))}.`}
          </Alert>
        )}
        {mine && active && !pip.acknowledged_at && (
          <Alert
            severity="warning"
            action={
              <Button color="inherit" size="small" onClick={() => setDialog({ kind: 'acknowledge' })}>
                Acknowledge
              </Button>
            }
          >
            Please read this plan and confirm that you have. That doesn't mean you agree with it, and you can add a comment.
          </Alert>
        )}

        {(pip.status === 'passed' || pip.status === 'failed') && (
          <Block title="Result" subtitle={`Closed ${formatDay(pip.closed_at!)} by ${nameOf(pip.closed_by)}`}>
            <Stack spacing={1.5}>
              <Text value={pip.evaluation} />
              {pip.outcome && (
                <Typography variant="body2">
                  {PIP_OUTCOME_LABELS[pip.outcome]}, last working day {formatDate(pip.last_working_day)}.
                </Typography>
              )}
            </Stack>
          </Block>
        )}
        {pip.status === 'cancelled' && (
          <Alert severity="info">
            Cancelled {formatDay(pip.closed_at!)}: {pip.cancel_reason}
          </Alert>
        )}

        <Block title="Reason">
          <Text value={pip.reason} />
          {pip.extensions.map((x) => (
            <Box key={x.id}>
              <Typography variant="body2" sx={{ color: 'text.secondary' }}>
                Extended from {formatDate(x.previous_end_date)} to {formatDate(x.end_date)}, {formatDay(x.created_at)}
              </Typography>
              <Text value={x.reason} />
            </Box>
          ))}
        </Block>

        <Block
          title="Areas for improvement"
          subtitle={
            scores.score == null
              ? 'Each rated 1 to 5 against its target at every check-in.'
              : `Score so far ${formatScore(scores.score)} / 5, the average of every check-in. 3 meets the targets.`
          }
        >
          <AreaScores pip={pip} />
        </Block>

        <Block title="Check-ins" subtitle={checksIn ? 'Filled in by their manager or HR, and read by the employee once submitted.' : undefined}>
          {pip.check_ins.map((c) => {
            const state = checkInState(pip, c)
            return (
              <Box key={c.id} component="section" aria-label={`Check-in ${formatDate(c.due_date)}`}>
                <Stack direction="row" spacing={1.5} sx={{ alignItems: 'center', flexWrap: 'wrap', rowGap: 1 }}>
                  <Typography sx={{ fontWeight: 500 }}>{formatDate(c.due_date)}</Typography>
                  <Chip size="small" label={CHECK_IN_STATE_LABELS[state]} color={CHECK_IN_STATE_COLORS[state]} variant="outlined" />
                  {c.submitted_at && (
                    <Typography variant="caption" sx={{ color: 'text.secondary' }}>
                      {nameOf(c.submitted_by)}, {formatDay(c.submitted_at)}
                    </Typography>
                  )}
                  <Box sx={{ flexGrow: 1 }} />
                  {checksIn && (state === 'open' || state === 'overdue') && (
                    <Button size="small" variant="contained" onClick={() => setDialog({ kind: 'checkIn', checkIn: c })}>
                      Fill in
                    </Button>
                  )}
                </Stack>
                {c.submitted_at && (
                  <Stack spacing={1} sx={{ mt: 1 }}>
                    <Text value={c.feedback} />
                    {pip.areas.map((a) => {
                      const r = c.ratings.find((x) => x.area_id === a.id)
                      return (
                        r && (
                          <Typography key={a.id} variant="body2" sx={{ color: 'text.secondary', overflowWrap: 'anywhere' }}>
                            {a.title}:{' '}
                            <Box component="span" sx={{ fontWeight: 600, color: 'text.primary' }}>
                              {r.rating} · {ratingLabel(r.rating)}
                            </Box>
                            {r.note && ` (${r.note})`}
                          </Typography>
                        )
                      )
                    })}
                  </Stack>
                )}
              </Box>
            )
          })}
        </Block>

        <Block title={mine ? 'Your acknowledgement' : 'Acknowledgement'}>
          {pip.acknowledged_at ? (
            <Stack spacing={1}>
              <Typography variant="body2">Read on {formatDay(pip.acknowledged_at)}.</Typography>
              {pip.employee_comment && <Text value={pip.employee_comment} />}
            </Stack>
          ) : (
            <Typography variant="body2" sx={{ color: 'text.secondary' }}>
              Not acknowledged{active ? ' yet' : ''}.
            </Typography>
          )}
        </Block>
      </Stack>

      {dialog?.kind === 'acknowledge' && (
        <TextDialog
          title="Acknowledge your plan"
          label="Comment"
          helperText="Optional. HR and your manager can read it."
          submitLabel="I have read it"
          maxLength={2000}
          send={(comment) => supabase.rpc('pip_acknowledge', { p_pip_id: pip.id, p_comment: comment || null })}
          onDone={done}
          onClose={() => setDialog(null)}
        />
      )}
      {dialog?.kind === 'cancel' && (
        <TextDialog
          title="Cancel this plan?"
          label="Reason"
          required="Give a reason for cancelling."
          helperText={`${nameOf(pip.employee_id)} and their manager can read it. The plan stays in the history as cancelled.`}
          submitLabel="Cancel plan"
          maxLength={2000}
          send={(reason) => supabase.rpc('pip_cancel', { p_pip_id: pip.id, p_reason: reason })}
          onDone={done}
          onClose={() => setDialog(null)}
        />
      )}
      {dialog?.kind === 'checkIn' && (
        <CheckInDialog pip={pip} checkIn={dialog.checkIn} onDone={done} onClose={() => setDialog(null)} />
      )}
      {dialog?.kind === 'close' && (
        <CloseDialog pip={pip} name={nameOf(pip.employee_id)} onDone={done} onClose={() => setDialog(null)} />
      )}
    </>
  )
}

// Each area with its target, how it was rated over time, the average, and the
// latest beside it: an average alone hides who has since improved.
function AreaScores({ pip }: { pip: PipWithParts }) {
  return (
    <Stack spacing={2}>
      {pipScores(pip).areas.map((a) => (
        <Stack
          key={a.id}
          component="section"
          aria-label={a.title}
          direction={{ xs: 'column', sm: 'row' }}
          spacing={{ xs: 0.5, sm: 2 }}
          sx={{ justifyContent: 'space-between' }}
        >
          <Box sx={{ minWidth: 0 }}>
            <Typography sx={{ fontWeight: 500, overflowWrap: 'anywhere' }}>{a.title}</Typography>
            <Typography variant="body2" sx={{ color: 'text.secondary', overflowWrap: 'anywhere' }}>
              Target: {a.target}
            </Typography>
          </Box>
          {a.latest != null && (
            <Box sx={{ flexShrink: 0, textAlign: { sm: 'right' } }}>
              <Typography variant="body2" sx={{ fontWeight: 600 }}>
                Latest {a.latest} · {ratingLabel(a.latest)}
              </Typography>
              <Typography variant="body2" sx={{ color: 'text.secondary', fontVariantNumeric: 'tabular-nums' }}>
                {a.ratings.join(' → ')} · average {formatScore(a.average)}
              </Typography>
            </Box>
          )}
        </Stack>
      ))}
    </Stack>
  )
}

type Answer = PromiseLike<{ error: { code?: string; message: string } | null }>

// A dialog with one text box, sent as it is (trimmed).
function TextDialog({
  title,
  label,
  helperText,
  required,
  submitLabel,
  maxLength,
  send,
  onDone,
  onClose,
}: {
  title: string
  label: string
  helperText: string
  // The message when left empty; optional without it.
  required?: string
  submitLabel: string
  maxLength: number
  send: (text: string) => Answer
  onDone: () => void
  onClose: () => void
}) {
  const [text, setText] = useState('')
  const [error, setError] = useState<string | null>(null)
  const [busy, setBusy] = useState(false)
  async function submit() {
    if (required && !text.trim()) return setError(required)
    setBusy(true)
    const { error: sendError } = await send(text.trim())
    setBusy(false)
    if (sendError) return setError(pipError(sendError))
    onDone()
  }
  return (
    <FormDialog open title={title} submitLabel={submitLabel} error={error} busy={busy} onSubmit={submit} onClose={onClose}>
      <TextField
        label={label}
        required={!!required}
        autoFocus
        fullWidth
        multiline
        minRows={3}
        helperText={helperText}
        value={text}
        onChange={(e) => setText(e.target.value)}
        slotProps={{ htmlInput: { maxLength } }}
      />
    </FormDialog>
  )
}

function CheckInDialog({
  pip,
  checkIn,
  onDone,
  onClose,
}: {
  pip: PipWithParts
  checkIn: CheckInWithRatings
  onDone: () => void
  onClose: () => void
}) {
  const [ratings, setRatings] = useState<RatingDraft[]>(() => pip.areas.map(() => ({ rating: null, note: '' })))
  const [feedback, setFeedback] = useState('')
  const [error, setError] = useState<string | null>(null)
  const [busy, setBusy] = useState(false)
  const setRating = (i: number, change: Partial<RatingDraft>) =>
    setRatings((all) => all.map((r, j) => (j === i ? { ...r, ...change } : r)))

  async function submit() {
    const problems = checkInProblems(ratings, feedback)
    if (problems.length) return setError(problems.join(' '))
    setBusy(true)
    setError(null)
    const { error: submitError } = await supabase.rpc('pip_check_in_submit', {
      p_check_in_id: checkIn.id,
      p_feedback: feedback.trim(),
      p_ratings: pip.areas.map((a, i) => ({ area_id: a.id, rating: ratings[i].rating, note: ratings[i].note.trim() || null })),
    })
    setBusy(false)
    if (submitError) return setError(pipError(submitError))
    onDone()
  }

  return (
    <FormDialog
      open
      title={`Check-in for ${formatDate(checkIn.due_date)}`}
      submitLabel="Submit check-in"
      closeButton
      error={error}
      busy={busy}
      onSubmit={submit}
      onClose={onClose}
    >
      <Typography variant="body2" sx={{ color: 'text.secondary' }}>
        Rate where each area stands now, against its target. The employee reads this once you submit it, and it can't be
        changed after.{checkIn.due_date < todayIso() && ' It will be marked late.'}
      </Typography>
      {pip.areas.map((a, i) => {
        const low = ratings[i].rating != null && ratings[i].rating! <= 2
        return (
          <Box key={a.id} component="section" aria-label={a.title}>
            <Typography sx={{ fontWeight: 500 }}>{a.title}</Typography>
            <Typography variant="body2" sx={{ color: 'text.secondary', mb: 1 }}>
              Target: {a.target}
            </Typography>
            <Stack direction="row" spacing={1.5} sx={{ alignItems: 'center', flexWrap: 'wrap', rowGap: 0.5 }}>
              <ToggleButtonGroup
                exclusive
                size="small"
                value={ratings[i].rating}
                onChange={(_, value: number | null) => value != null && setRating(i, { rating: value })}
                aria-label={`Rating for ${a.title}`}
              >
                {PIP_RATINGS.map((r) => (
                  <ToggleButton key={r.value} value={r.value} title={r.label} sx={{ width: 40 }}>
                    {r.value}
                  </ToggleButton>
                ))}
              </ToggleButtonGroup>
              <Typography variant="body2" sx={{ color: 'text.secondary' }}>
                {ratings[i].rating == null ? '1 unsatisfactory to 5 outstanding; 3 meets target' : ratingLabel(ratings[i].rating!)}
              </Typography>
            </Stack>
            <TextField
              label="Note"
              fullWidth
              multiline
              required={low}
              helperText={low ? 'Needed for a rating of 1 or 2' : undefined}
              value={ratings[i].note}
              onChange={(e) => setRating(i, { note: e.target.value })}
              slotProps={{ htmlInput: { maxLength: 2000 } }}
              sx={{ mt: 1.5 }}
            />
          </Box>
        )
      })}
      <TextField
        label="Overall feedback"
        required
        fullWidth
        multiline
        minRows={3}
        value={feedback}
        onChange={(e) => setFeedback(e.target.value)}
        slotProps={{ htmlInput: { maxLength: 5000 } }}
      />
    </FormDialog>
  )
}

type Result = 'passed' | 'extend' | 'failed'

// HR's decision: passed, extended to a later date, or failed with what
// follows. The scores are there to guide it, never to make it.
function CloseDialog({
  pip,
  name,
  onDone,
  onClose,
}: {
  pip: PipWithParts
  name: string
  onDone: () => void
  onClose: () => void
}) {
  const [result, setResult] = useState<Result | null>(null)
  const [text, setText] = useState('')
  const [endDate, setEndDate] = useState(() => {
    const twoWeeks = addDays(pip.end_date, 14)
    return twoWeeks > todayIso() ? twoWeeks : addDays(todayIso(), 14)
  })
  const [outcome, setOutcome] = useState<PipOutcome | ''>('')
  const [lastDay, setLastDay] = useState('')
  const [error, setError] = useState<string | null>(null)
  const [busy, setBusy] = useState(false)
  const { score } = pipScores(pip)
  const missing = pip.check_ins.filter((c) => !c.submitted_at).length

  // Mirrors the checks of pip_close and pip_extend.
  function problem() {
    const today = todayIso()
    if (!result) return 'Pick the result.'
    if (!text.trim()) return result === 'extend' ? 'Give a reason for extending it.' : 'Write the evaluation.'
    if (result === 'extend' && (!endDate || endDate < addDays(pip.end_date, 7) || endDate <= today))
      return 'Pick an end date in the future, at least a week after the current one.'
    if (result === 'failed') {
      if (!outcome || !lastDay) return 'Pick notice period or termination, and the last working day.'
      if (outcome === 'notice_period' && lastDay < today) return 'The last working day of a notice period is today or later.'
      if (outcome === 'termination' && lastDay > today)
        return 'Termination takes effect at once. For a later last working day, pick notice period.'
    }
    return null
  }

  async function submit() {
    const found = problem()
    if (found) return setError(found)
    setBusy(true)
    setError(null)
    const { error: closeError } = await (result === 'extend'
      ? supabase.rpc('pip_extend', { p_pip_id: pip.id, p_end_date: endDate, p_reason: text.trim() })
      : supabase.rpc('pip_close', {
          p_pip_id: pip.id,
          p_passed: result === 'passed',
          p_evaluation: text.trim(),
          p_outcome: result === 'failed' ? outcome : null,
          p_last_working_day: result === 'failed' ? lastDay : null,
        }))
    setBusy(false)
    if (closeError) return setError(pipError(closeError))
    onDone()
  }

  return (
    <FormDialog
      open
      title={`Close ${name}'s plan`}
      submitLabel={result === 'extend' ? 'Extend plan' : 'Close plan'}
      closeButton
      error={error}
      busy={busy}
      onSubmit={submit}
      onClose={onClose}
    >
      <Box component="section" aria-label="Scores">
        <Typography variant="body2" sx={{ color: 'text.secondary', mb: 1.5 }}>
          {score == null ? 'No check-ins submitted, so there is no score.' : `Score ${formatScore(score)} / 5. 3 meets the targets. It's a guide: the result is yours to decide.`}
        </Typography>
        <AreaScores pip={pip} />
      </Box>
      {missing > 0 && (
        <Alert severity="warning">
          {missing === 1 ? '1 check-in has' : `${missing} check-ins have`} not been submitted, so the score has gaps. Closing
          the plan marks {missing === 1 ? 'it' : 'them'} missed.
        </Alert>
      )}
      <ToggleButtonGroup
        exclusive
        fullWidth
        value={result}
        onChange={(_, value: Result | null) => value && setResult(value)}
        aria-label="Result"
      >
        <ToggleButton value="passed" color="success">
          Passed
        </ToggleButton>
        <ToggleButton value="extend" color="primary">
          Extend
        </ToggleButton>
        <ToggleButton value="failed" color="error">
          Failed
        </ToggleButton>
      </ToggleButtonGroup>
      {result === 'extend' && (
        <TextField
          type="date"
          label="New end date"
          required
          helperText="Check-ins carry on at the same frequency."
          value={endDate}
          onChange={(e) => setEndDate(e.target.value)}
          slotProps={{ inputLabel: { shrink: true } }}
        />
      )}
      <TextField
        label={result === 'extend' ? 'Reason for extending' : 'Evaluation'}
        required
        fullWidth
        multiline
        minRows={3}
        helperText="The employee and their manager can read it."
        value={text}
        onChange={(e) => setText(e.target.value)}
        slotProps={{ htmlInput: { maxLength: result === 'extend' ? 2000 : 5000 } }}
      />
      {result === 'failed' && (
        <>
          <Stack direction={{ xs: 'column', sm: 'row' }} spacing={2}>
            <TextField
              select
              label="What happens next"
              required
              fullWidth
              value={outcome}
              onChange={(e) => {
                const next = e.target.value as PipOutcome
                setOutcome(next)
                setLastDay(next === 'termination' ? todayIso() : addDays(todayIso(), 30))
              }}
            >
              {(Object.keys(PIP_OUTCOME_LABELS) as PipOutcome[]).map((o) => (
                <MenuItem key={o} value={o}>
                  {PIP_OUTCOME_LABELS[o]}
                </MenuItem>
              ))}
            </TextField>
            <TextField
              type="date"
              label="Last working day"
              required
              fullWidth
              value={lastDay}
              onChange={(e) => setLastDay(e.target.value)}
              slotProps={{ inputLabel: { shrink: true } }}
            />
          </Stack>
          {outcome === 'notice_period' && (
            <Alert severity="warning">{name}'s status changes to notice period and their offboarding starts.</Alert>
          )}
          {outcome === 'termination' && (
            <Alert severity="error">
              {name} loses access to the app at once, so they won't see this evaluation here: give it to them yourself.
              They also can't be added to a new payroll, so settle their final pay separately. Their offboarding starts.
            </Alert>
          )}
        </>
      )}
    </FormDialog>
  )
}
