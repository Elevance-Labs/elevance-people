import { useCallback, useEffect, useMemo, useState } from 'react'
import { Link, useNavigate, useSearchParams } from 'react-router-dom'
import {
  Alert,
  Box,
  Button,
  Chip,
  LinearProgress,
  MenuItem,
  Paper,
  Stack,
  Tab,
  Table,
  TableBody,
  TableCell,
  TableContainer,
  TableHead,
  TableRow,
  Tabs,
  TextField,
  Typography,
} from '@mui/material'
import { useAuth } from '../../auth/AuthProvider'
import { supabase } from '../../lib/supabase'
import { formatDate, formatDay } from '../../lib/constants'
import {
  REVIEW_WITH_LINES,
  currentCycle,
  dueCountdown,
  feedbackError,
  longDate,
  monthLabel,
  recentCycles,
  reviewError,
  reviewState,
  sortLines,
  type ReviewWithLines,
} from '../../lib/performance'
import { FEEDBACK_WITH_ANSWERS, type FeedbackWithAnswers } from '../../lib/managerFeedback'
import type { FeedbackSources } from '../../lib/performanceQuarters'
import { titleAndLevel } from '../../lib/people'
import type { DirectoryEntry, HrFeedback, MyPeerFeedback, ReviewDue } from '../../lib/types'
import { PageHeader, PersonAvatar } from '../../components/common'
import { ReviewStateChip } from '../../components/Performance'
import { PerformanceTrend } from '../../components/PerformanceTrend'
import { QuarterlyFeedback } from '../../components/QuarterlyFeedback'
import { PeerCycles, PeerReviewList } from '../../components/PeerReviews'
import { PipAdmin, PipSection } from '../../components/Pips'
import { ManagerFeedbackAdmin, MyOneOnOne } from '../../components/ManagerFeedback'
import { EarlierSelfReviews, SelfReviewChip } from '../../components/SelfReviews'
import { SELF_REVIEW_WITH_LINES, hasSelfReview, selfReviewState, type SelfReviewWithLines } from '../../lib/selfReviews'

// One page for the module; each tab shows to whoever it concerns. The tab
// lives in the URL (?tab=team), the month on the team and people tabs too
// (?month=2026-09-01). The database decides what each person reads.
const TABS = [
  { value: 'me', label: 'Me' },
  { value: 'team', label: 'My team', managersOnly: true },
  { value: 'peer', label: 'Peer reviews', reviewersOnly: true },
  { value: 'people', label: 'People', hrOnly: true },
  { value: 'pips', label: 'PIPs', hrOnly: true },
  { value: 'cycles', label: 'Peer cycles', hrOnly: true },
  { value: 'manager', label: 'Manager feedback', hrOnly: true },
]

export default function Performance() {
  const { employee, isHr, isManager } = useAuth()
  const me = employee!.id
  const [params, setParams] = useSearchParams()
  // Whether anyone has asked this person for a peer review (RLS: opened cycles only).
  const [isReviewer, setIsReviewer] = useState(false)
  useEffect(() => {
    supabase
      .from('peer_review_assignments')
      .select('id', { count: 'exact', head: true })
      .eq('reviewer_id', me)
      .then(({ count }) => setIsReviewer(!!count))
  }, [me])
  const tabs = TABS.filter(
    (t) => (isHr || !t.hrOnly) && (isManager || !t.managersOnly) && (isReviewer || !t.reviewersOnly),
  )
  const tab = tabs.find((t) => t.value === params.get('tab'))?.value ?? 'me'

  return (
    <>
      <PageHeader title="Performance" subtitle="Monthly 1:1 reviews, KPIs, expectations, goals and feedback" />
      {tabs.length > 1 && (
        <Tabs
          value={tab}
          onChange={(_, value: string) => setParams(value === 'me' ? {} : { tab: value }, { replace: true })}
          sx={{ mb: 3, borderBottom: 1, borderColor: 'divider' }}
        >
          {tabs.map((t) => (
            <Tab key={t.value} value={t.value} label={t.label} />
          ))}
        </Tabs>
      )}
      {tab === 'me' && <MyPerformance />}
      {tab === 'team' && <DueList scope="team" />}
      {tab === 'people' && <DueList scope="people" />}
      {tab === 'peer' && <PeerReviewList />}
      {tab === 'pips' && <PipAdmin />}
      {tab === 'cycles' && <PeerCycles />}
      {tab === 'manager' && <ManagerFeedbackAdmin />}
    </>
  )
}

type Mine = FeedbackSources & { names: Map<string, string> }

// The signed-in person's own performance: what waits on them, their scores
// over time, then everything written about and by them, quarter by quarter.
function MyPerformance() {
  const { employee } = useAuth()
  const me = employee!.id
  const [data, setData] = useState<Mine | null>(null)
  const [error, setError] = useState<string | null>(null)

  const load = useCallback(async () => {
    const [reviews, selfReviews, peers, hr, toManager] = await Promise.all([
      // Only submitted ones reach an employee (RLS); HR could read more, so ask for those alone.
      supabase.from('performance_reviews').select(REVIEW_WITH_LINES).eq('employee_id', me).eq('status', 'submitted'),
      supabase.from('self_reviews').select(SELF_REVIEW_WITH_LINES).eq('employee_id', me).eq('status', 'submitted'),
      supabase.rpc('my_peer_feedback'),
      supabase.from('hr_feedback').select('*').eq('employee_id', me),
      supabase.from('manager_feedback').select(FEEDBACK_WITH_ANSWERS).eq('employee_id', me),
    ])
    const failure = reviews.error ?? selfReviews.error ?? peers.error ?? hr.error ?? toManager.error
    if (failure) return setError(failure.message)
    const hrRows = hr.data as HrFeedback[]
    const forms = toManager.data as unknown as FeedbackWithAnswers[]
    const ids = [...new Set([...hrRows.map((f) => f.author_id), ...forms.map((f) => f.manager_id)])].filter((x) => x != null)
    const { data: people } = ids.length
      ? await supabase.from('employee_directory').select('id, full_name').in('id', ids)
      : { data: [] }
    setData({
      reviews: (reviews.data as unknown as ReviewWithLines[]).map(sortLines),
      selfReviews: selfReviews.data as unknown as SelfReviewWithLines[],
      peers: (peers.data ?? []) as MyPeerFeedback[],
      hr: hrRows,
      toManager: forms,
      names: new Map(((people ?? []) as Pick<DirectoryEntry, 'id' | 'full_name'>[]).map((p) => [p.id, p.full_name])),
    })
  }, [me])

  useEffect(() => {
    load()
  }, [load])

  async function acknowledgeHr(id: string) {
    setError(null)
    const { error: ackError } = await supabase.rpc('hr_feedback_acknowledge', { p_feedback_id: id })
    if (ackError) return setError(feedbackError(ackError))
    load()
  }

  if (!data) return error ? <Alert severity="error">{error}</Alert> : <LinearProgress />

  const { names, ...sources } = data
  const unread = data.reviews.filter((r) => !r.acknowledged_at).length
  return (
    <Stack spacing={3}>
      {error && (
        <Alert severity="error" onClose={() => setError(null)}>
          {error}
        </Alert>
      )}
      {unread > 0 && (
        <Alert severity="info">
          {unread === 1 ? 'A review is' : `${unread} reviews are`} waiting for you to read and acknowledge.
        </Alert>
      )}
      <PipSection employeeId={me} />
      <MyOneOnOne />
      <EarlierSelfReviews />
      <PerformanceTrend reviews={data.reviews} selfReviews={data.selfReviews} peers={data.peers} />
      <QuarterlyFeedback {...sources} nameOf={(id) => (id ? names.get(id) : undefined)} onAcknowledgeHr={acknowledgeHr} />
    </Stack>
  )
}

// One month's reviews: a manager's direct reports, or (HR) everyone.
function DueList({ scope }: { scope: 'team' | 'people' }) {
  const { employee } = useAuth()
  const me = employee!.id
  const navigate = useNavigate()
  const [params, setParams] = useSearchParams()
  const cycles = useMemo(() => recentCycles(), [])
  const month = cycles.includes(params.get('month') ?? '') ? params.get('month')! : currentCycle()
  const [rows, setRows] = useState<ReviewDue[]>([])
  const [loading, setLoading] = useState(true)
  const [error, setError] = useState<string | null>(null)
  const [starting, setStarting] = useState<string | null>(null)
  // My team: the reports the manager has private notes about.
  const [noted, setNoted] = useState<Set<string>>(new Set())
  // Who is on a performance improvement plan, and which (RLS: a manager's reports').
  const [pips, setPips] = useState<Map<string, string>>(new Map())

  const load = useCallback(async () => {
    setLoading(true)
    const { data, error: loadError } = await supabase.rpc('performance_due', { p_period: month })
    if (loadError) setError(loadError.message)
    else {
      // HR gets everyone from the function; My team is only their own reports.
      const all = (data ?? []) as ReviewDue[]
      setRows(scope === 'team' ? all.filter((r) => r.manager_id === me) : all)
      setError(null)
    }
    setLoading(false)
  }, [month, scope, me])

  useEffect(() => {
    load()
  }, [load])

  useEffect(() => {
    if (scope !== 'team') return
    // RLS returns only the caller's own notes.
    supabase
      .from('manager_notes')
      .select('employee_id')
      .neq('body', '')
      .then(({ data }) => setNoted(new Set(((data ?? []) as { employee_id: string }[]).map((n) => n.employee_id))))
  }, [scope])

  useEffect(() => {
    supabase
      .from('pips')
      .select('id, employee_id')
      .eq('status', 'active')
      .then(({ data }) =>
        setPips(new Map(((data ?? []) as { id: string; employee_id: string }[]).map((p) => [p.employee_id, p.id]))),
      )
  }, [])

  async function start(row: ReviewDue) {
    setStarting(row.employee_id)
    const { data, error: startError } = await supabase.rpc('review_start', {
      p_employee_id: row.employee_id,
      p_period: month,
    })
    setStarting(null)
    if (startError) return setError(reviewError(startError))
    navigate(`/performance/reviews/${data as string}`)
  }

  const submitted = rows.filter((r) => r.status === 'submitted').length
  const reviewable = rows.filter((r) => r.manager_id)
  const late = reviewable.filter((r) => ['overdue', 'draft_overdue'].includes(reviewState(r))).length
  const noManager = rows.length - reviewable.length
  const due = rows[0]?.due_date
  const countdown = due ? dueCountdown(due) : null
  const left = reviewable.length - submitted

  return (
    <Stack spacing={2}>
      {/* The manager's deadline, front and centre: the 1:1s for this month are due by the 10th. */}
      {scope === 'team' && !loading && countdown && reviewable.length > 0 && (
        <Alert
          severity={!left ? 'success' : countdown.overdue ? 'error' : countdown.days <= 3 ? 'warning' : 'info'}
          variant="filled"
          aria-label="Due date"
        >
          <Typography variant="subtitle1" component="p" sx={{ fontWeight: 600 }}>
            {!left
              ? `All ${monthLabel(month)} reviews are in.`
              : `${monthLabel(month)} reviews are due ${longDate(due!)} · ${countdown.label}`}
          </Typography>
          {left > 0 && (
            <Typography variant="body2">
              {left} of {reviewable.length} still to submit. Hold each 1:1 and submit its review by then; your reports
              {hasSelfReview(month) ? 'rate themselves and ' : ''}give their feedback on you at the same time.
            </Typography>
          )}
        </Alert>
      )}
      <Paper variant="outlined" sx={{ overflow: 'hidden' }}>
        <Stack direction="row" spacing={2} sx={{ p: 2, alignItems: 'center', flexWrap: 'wrap', rowGap: 1.5 }}>
          <TextField
            select
            label="Month reviewed"
            value={month}
            onChange={(e) => {
              const next = new URLSearchParams(params)
              next.set('month', e.target.value)
              setParams(next, { replace: true })
            }}
            sx={{ minWidth: 200 }}
          >
            {cycles.map((c) => (
              <MenuItem key={c} value={c}>
                {monthLabel(c)}
              </MenuItem>
            ))}
          </TextField>
          {!loading && due && (
            <Typography variant="body2" sx={{ color: 'text.secondary', flexGrow: 1 }}>
              Due {formatDate(due)} · {submitted} of {reviewable.length} submitted
              {late > 0 && ` · ${late} overdue`}
            </Typography>
          )}
          {scope === 'people' && noManager > 0 && (
            <Chip color="warning" variant="outlined" label={`${noManager} without a manager`} />
          )}
        </Stack>
        {error && (
          <Alert severity="error" sx={{ mx: 2, mb: 2 }} onClose={() => setError(null)}>
            {error}
          </Alert>
        )}
        {loading && <LinearProgress />}
        <TableContainer>
          <Table>
            <TableHead>
              <TableRow>
                <TableCell>Employee</TableCell>
                {scope === 'people' && <TableCell>Manager</TableCell>}
                {hasSelfReview(month) && <TableCell>Self-rating</TableCell>}
                <TableCell>Review</TableCell>
                <TableCell>Submitted</TableCell>
                <TableCell>Acknowledged</TableCell>
                {scope === 'team' && <TableCell align="right" />}
              </TableRow>
            </TableHead>
            <TableBody>
              {rows.map((r) => (
                <TableRow
                  key={r.employee_id}
                  hover
                  onClick={scope === 'people' ? () => navigate(`/performance/people/${r.employee_id}`) : undefined}
                  sx={{ cursor: scope === 'people' ? 'pointer' : undefined, '&:last-child td': { borderBottom: 0 } }}
                >
                  <TableCell>
                    <Stack direction="row" spacing={1.5} sx={{ alignItems: 'center' }}>
                      <PersonAvatar name={r.full_name} size={32} />
                      <Box>
                        <Typography variant="body2" sx={{ fontWeight: 500 }}>
                          {r.full_name}
                        </Typography>
                        <Typography variant="caption" sx={{ color: 'text.secondary' }}>
                          {titleAndLevel({ job_title: r.job_title, designation: r.designation ?? 'No designation' })}
                          {scope === 'team' && noted.has(r.employee_id) && ' · Has private notes'}
                        </Typography>
                      </Box>
                      {pips.has(r.employee_id) && (
                        <Chip
                          size="small"
                          color="warning"
                          label="On a PIP"
                          component={Link}
                          to={`/performance/pips/${pips.get(r.employee_id)}`}
                          clickable
                          onClick={(e) => e.stopPropagation()}
                        />
                      )}
                    </Stack>
                  </TableCell>
                  {scope === 'people' && (
                    <TableCell>
                      {r.manager_name ?? <Chip size="small" color="warning" variant="outlined" label="No manager" />}
                    </TableCell>
                  )}
                  {hasSelfReview(month) && (
                    <TableCell>
                      {r.manager_id ? (
                        <SelfReviewChip
                          state={selfReviewState({ due_date: r.due_date, submitted_at: r.self_submitted_at, late: r.self_late })}
                        />
                      ) : (
                        '—'
                      )}
                    </TableCell>
                  )}
                  <TableCell>{r.manager_id ? <ReviewStateChip state={reviewState(r)} /> : '—'}</TableCell>
                  <TableCell>{r.submitted_at ? formatDay(r.submitted_at) : '—'}</TableCell>
                  <TableCell>{r.acknowledged_at ? formatDay(r.acknowledged_at) : '—'}</TableCell>
                  {scope === 'team' && (
                    <TableCell align="right">
                      {r.review_id ? (
                        <Button size="small" onClick={() => navigate(`/performance/reviews/${r.review_id}`)}>
                          {r.status === 'draft' ? 'Continue' : 'View'}
                        </Button>
                      ) : (
                        <Button
                          size="small"
                          variant="contained"
                          loading={starting === r.employee_id}
                          onClick={() => start(r)}
                        >
                          Start review
                        </Button>
                      )}
                    </TableCell>
                  )}
                </TableRow>
              ))}
              {!loading && !rows.length && (
                <TableRow>
                  <TableCell colSpan={7} sx={{ py: 8, textAlign: 'center', color: 'text.secondary' }}>
                    {scope === 'team'
                      ? `None of your reports is due a review for ${monthLabel(month)}.`
                      : `Nobody is due a review for ${monthLabel(month)}.`}
                  </TableCell>
                </TableRow>
              )}
            </TableBody>
          </Table>
        </TableContainer>
      </Paper>
    </Stack>
  )
}
