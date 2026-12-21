import { useCallback } from 'react'
import { Link } from 'react-router-dom'
import {
  Alert,
  Box,
  Link as MuiLink,
  List,
  ListItemButton,
  ListItemText,
  Paper,
  Stack,
  Typography,
} from '@mui/material'
import { useAuth } from '../../auth/AuthProvider'
import { Loading } from '../../components/common'
import { HrFeedback } from '../../components/HrFeedback'
import { LowPeerAlert, LowPeerChip, PeerResponses } from '../../components/PeerReviews'
import { PipSection } from '../../components/Pips'
import { canPutOnPip } from '../../lib/pips'
import { PerformanceReport, ReviewList } from '../../components/Performance'
import { SelfReviewList } from '../../components/SelfReviews'
import { supabase } from '../../lib/supabase'
import { FEEDBACK_WITH_ANSWERS, type FeedbackWithAnswers } from '../../lib/managerFeedback'
import { REVIEW_WITH_LINES, formatScore, monthLabel, type ReviewWithLines } from '../../lib/performance'
import {
  ASSIGNMENT_WITH_CYCLE_AND_ANSWERS,
  cycleLabel,
  type AssignmentWithAnswers,
  type AssignmentWithCycle,
} from '../../lib/peerReviews'
import { closedPeerRatings } from '../../lib/performanceQuarters'
import { SELF_REVIEW_WITH_LINES, type SelfReviewWithLines } from '../../lib/selfReviews'
import type { PeerReviewQuestion } from '../../lib/types'
import { read, useTabData, type TabProps } from './useTabData'

type PeerRow = AssignmentWithCycle & AssignmentWithAnswers

// Everything on an employee's performance: their report, reviews and submitted self-ratings, feedback
// from HR (written here), what peers wrote about them, and feedback on
// managers both ways. RLS never gives the viewer what is about themselves
// (their draft reviews, peer reviews, feedback on them), so their own record
// says so instead of looking empty.
export default function PerformanceTab({ employee, managerId, nameOf }: TabProps) {
  const { employee: me, isHr } = useAuth()
  const own = employee.id === me!.id
  const load = useCallback(async () => {
    const [reviews, selfReviews, peers, given, received] = await Promise.all([
      read<ReviewWithLines[]>(
        supabase.from('performance_reviews').select(REVIEW_WITH_LINES).eq('employee_id', employee.id),
      ),
      read<SelfReviewWithLines[]>(
        supabase.from('self_reviews').select(SELF_REVIEW_WITH_LINES).eq('employee_id', employee.id).eq('status', 'submitted'),
      ),
      own
        ? []
        : read<PeerRow[]>(
            supabase.from('peer_review_assignments').select(ASSIGNMENT_WITH_CYCLE_AND_ANSWERS).eq('subject_id', employee.id),
          ),
      read<FeedbackWithAnswers[]>(
        supabase
          .from('manager_feedback')
          .select(FEEDBACK_WITH_ANSWERS)
          .eq('employee_id', employee.id)
          .order('period', { ascending: false }),
      ),
      own
        ? []
        : read<FeedbackWithAnswers[]>(
            supabase
              .from('manager_feedback')
              .select(FEEDBACK_WITH_ANSWERS)
              .eq('manager_id', employee.id)
              .order('period', { ascending: false }),
          ),
    ])
    const cycleIds = [...new Set(peers.map((p) => p.cycle_id))]
    const questions = cycleIds.length
      ? await read<PeerReviewQuestion[]>(supabase.from('peer_review_questions').select('*').in('cycle_id', cycleIds))
      : []
    const submitted = (forms: FeedbackWithAnswers[]) => forms.filter((f) => f.submitted_at)
    return { reviews, selfReviews, peers, questions, given: submitted(given), received: submitted(received) }
  }, [employee.id, own])
  const { data, error } = useTabData(load)

  if (error) return <Alert severity="error">{error}</Alert>
  if (!data) return <Loading />

  const cycles = [...new Map(data.peers.map((p) => [p.cycle_id, p.cycle])).entries()]
    .filter(([, c]) => c && c.status !== 'draft')
    .sort(([, a], [, b]) => b!.year - a!.year || b!.quarter - a!.quarter)

  return (
    <Stack spacing={4}>
      {own && (
        <Alert severity="info">
          Draft reviews of you, reviews of months you haven’t rated yourself for, and what peers and reports wrote about you, aren’t shown here.{' '}
          <MuiLink component={Link} to="/performance">
            Your own performance page
          </MuiLink>{' '}
          has what you can see.
        </Alert>
      )}
      <PipSection
        employeeId={employee.id}
        name={employee.full_name}
        canCreate={canPutOnPip({ id: me!.id, isHr }, employee)}
      />
      <LowPeerAlert rows={data.peers} />
      <PerformanceReport reviews={data.reviews} selfReviews={data.selfReviews} peers={closedPeerRatings(data.peers)} />
      <Box component="section" aria-label="Reviews">
        <Heading>Reviews</Heading>
        <ReviewList reviews={data.reviews} empty="No reviews yet." />
      </Box>
      <Box component="section" aria-label="Self-ratings">
        <Heading>Self-ratings</Heading>
        <SelfReviewList
          selfReviews={data.selfReviews}
          empty={
            !own && managerId === me!.id
              ? 'None to show. A month’s appears once you have both submitted.'
              : 'None submitted yet.'
          }
        />
      </Box>
      {!own && <HrFeedback employeeId={employee.id} name={employee.full_name} />}

      {!own && (
        <Box component="section" aria-label="Peer reviews">
          <Heading note="With reviewers’ names, which only HR sees.">Peer reviews</Heading>
          <Stack spacing={2}>
            {cycles.map(([cycleId, cycle]) => {
              const theirs = data.peers.filter((p) => p.cycle_id === cycleId)
              const responses = theirs.filter((p) => p.submitted_at)
              return (
                <Paper key={cycleId} variant="outlined" sx={{ p: { xs: 2, sm: 3 } }}>
                  <Typography variant="subtitle1" component="h3" sx={{ fontWeight: 600 }}>
                    <MuiLink component={Link} to={`/performance/cycles/${cycleId}`}>
                      {cycleLabel(cycle!)}
                    </MuiLink>{' '}
                    · {responses.length} of {theirs.length} submitted{' '}
                    <LowPeerChip rows={cycle!.status === 'closed' ? theirs : []} subjectId={employee.id} />
                  </Typography>
                  {responses.length > 0 && (
                    <PeerResponses
                      questions={data.questions.filter((q) => q.cycle_id === cycleId)}
                      responses={responses}
                      nameOf={nameOf}
                    />
                  )}
                </Paper>
              )
            })}
            {!cycles.length && <Empty>No peer reviews about them yet.</Empty>}
          </Stack>
        </Box>
      )}

      <Box component="section" aria-label="Feedback on their manager">
        <Heading note="What they wrote at their monthly 1:1s. Their manager doesn’t see it.">
          Feedback on their manager
        </Heading>
        {/* Feedback about the viewer is hidden from them by RLS. */}
        {!own && managerId === me!.id && (
          <Alert severity="info" sx={{ mb: 1.5 }}>
            What they write about you isn’t shown to you.
          </Alert>
        )}
        <FeedbackList forms={data.given} who={(f) => `on ${nameOf(f.manager_id)}`} empty="No feedback submitted." />
      </Box>

      {data.received.length > 0 && (
        <Box component="section" aria-label="Feedback from their reports">
          <Heading note="What the people they manage wrote about them. Only HR sees it.">Feedback from their reports</Heading>
          <FeedbackList forms={data.received} who={(f) => `from ${nameOf(f.employee_id)}`} empty="" />
        </Box>
      )}
    </Stack>
  )
}

function Heading({ note, children }: { note?: string; children: string }) {
  return (
    <Box sx={{ mb: 1.5 }}>
      <Typography variant="h6" component="h2">
        {children}
      </Typography>
      {note && (
        <Typography variant="body2" sx={{ color: 'text.secondary' }}>
          {note}
        </Typography>
      )}
    </Box>
  )
}

function Empty({ children }: { children: string }) {
  return (
    <Paper variant="outlined" sx={{ p: 3, textAlign: 'center', color: 'text.secondary' }}>
      <Typography variant="body2">{children}</Typography>
    </Paper>
  )
}

// Submitted feedback on a manager, each with its average rating, opening the form.
function FeedbackList({
  forms,
  who,
  empty,
}: {
  forms: FeedbackWithAnswers[]
  who: (f: FeedbackWithAnswers) => string
  empty: string
}) {
  if (!forms.length) return <Empty>{empty}</Empty>
  return (
    <Paper variant="outlined">
      <List disablePadding>
        {forms.map((f, i) => {
          const ratings = f.answers.flatMap((a) => (a.rating == null ? [] : [a.rating]))
          const average = ratings.length ? ratings.reduce((s, r) => s + r, 0) / ratings.length : null
          return (
            <ListItemButton
              key={f.id}
              component={Link}
              to={`/performance/manager-feedback/${f.id}`}
              divider={i < forms.length - 1}
            >
              <ListItemText primary={`${monthLabel(f.period)}, ${who(f)}`} secondary={f.body} />
              <Typography variant="body2" sx={{ fontWeight: 600, whiteSpace: 'nowrap', ml: 2 }}>
                {formatScore(average)} / 5
              </Typography>
            </ListItemButton>
          )
        })}
      </List>
    </Paper>
  )
}
