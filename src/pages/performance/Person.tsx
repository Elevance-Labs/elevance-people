import { useEffect, useState } from 'react'
import { useParams } from 'react-router-dom'
import { Alert, Box, LinearProgress, Stack, Typography } from '@mui/material'
import { useAuth } from '../../auth/AuthProvider'
import { supabase } from '../../lib/supabase'
import { REVIEW_WITH_LINES, type ReviewWithLines } from '../../lib/performance'
import { SELF_REVIEW_WITH_LINES, type SelfReviewWithLines } from '../../lib/selfReviews'
import {
  ASSIGNMENT_WITH_CYCLE_AND_ANSWERS,
  type AssignmentWithAnswers,
  type AssignmentWithCycle,
} from '../../lib/peerReviews'
import { closedPeerRatings, type PeerRatings } from '../../lib/performanceQuarters'
import { titleAndLevel } from '../../lib/people'
import type { DirectoryEntry, MyPeerFeedback } from '../../lib/types'
import { PageHeader } from '../../components/common'
import { PerformanceReport, ReviewList } from '../../components/Performance'
import { PrivateNotes } from '../../components/PrivateNotes'
import { HrFeedback } from '../../components/HrFeedback'
import { LowPeerAlert } from '../../components/PeerReviews'
import { PipSection } from '../../components/Pips'
import { canPutOnPip } from '../../lib/pips'
import { SelfReviewList } from '../../components/SelfReviews'

type PersonRow = Pick<DirectoryEntry, 'id' | 'full_name' | 'designation' | 'job_title' | 'department' | 'status'>

// One person's performance, for HR and their manager: the report from their
// submitted reviews, and every review (drafts too) to open. RLS decides which
// reviews come back. Their current manager also keeps private notes here, and
// HR writes them feedback (which their manager doesn't see). Their submitted
// self-ratings follow; the manager gets a month's after reviewing it. For HR
// the trend has their peers' ratings too, once a quarter's have closed.
export default function Person() {
  const { id } = useParams()
  const { employee, isHr } = useAuth()
  const [isTheirManager, setIsTheirManager] = useState(false)
  const [person, setPerson] = useState<PersonRow | null>(null)
  const [reviews, setReviews] = useState<ReviewWithLines[]>([])
  const [selfReviews, setSelfReviews] = useState<SelfReviewWithLines[]>([])
  const [peers, setPeers] = useState<PeerRatings[]>([])
  // HR: every peer review about them, with answers.
  const [peerRows, setPeerRows] = useState<(AssignmentWithCycle & AssignmentWithAnswers)[]>([])
  const [loading, setLoading] = useState(true)
  const [error, setError] = useState<string | null>(null)

  useEffect(() => {
    Promise.all([
      supabase.from('employee_directory').select('id, full_name, designation, job_title, department, status').eq('id', id!).maybeSingle(),
      supabase.from('performance_reviews').select(REVIEW_WITH_LINES).eq('employee_id', id!),
      supabase.from('org_chart_nodes').select('manager_id').eq('employee_id', id!).maybeSingle(),
      supabase.from('self_reviews').select(SELF_REVIEW_WITH_LINES).eq('employee_id', id!).eq('status', 'submitted'),
      // Peers' ratings are HR's to see (a manager would get back only a form
      // they wrote themselves), and one's own come without names.
      !isHr
        ? null
        : id === employee!.id
          ? supabase.rpc('my_peer_feedback')
          : supabase.from('peer_review_assignments').select(ASSIGNMENT_WITH_CYCLE_AND_ANSWERS).eq('subject_id', id!),
    ]).then(([personRes, reviewsRes, nodeRes, selfRes, peersRes]) => {
      const failure = personRes.error ?? reviewsRes.error ?? nodeRes.error ?? selfRes.error ?? peersRes?.error
      if (failure) setError(failure.message)
      else if (!personRes.data) setError('Employee not found.')
      else {
        setPerson(personRes.data as PersonRow)
        setReviews(reviewsRes.data as unknown as ReviewWithLines[])
        setSelfReviews(selfRes.data as unknown as SelfReviewWithLines[])
        if (isHr && id !== employee!.id)
          setPeerRows((peersRes?.data ?? []) as unknown as (AssignmentWithCycle & AssignmentWithAnswers)[])
        setPeers(
          id === employee!.id
            ? ((peersRes?.data ?? []) as MyPeerFeedback[])
            : closedPeerRatings((peersRes?.data ?? []) as unknown as (AssignmentWithCycle & AssignmentWithAnswers)[]),
        )
        setIsTheirManager((nodeRes.data as { manager_id: string | null } | null)?.manager_id === employee!.id)
      }
      setLoading(false)
    })
  }, [id, employee, isHr])

  if (loading) return <LinearProgress />
  if (error || !person) return <Alert severity="error">{error}</Alert>

  return (
    <>
      <PageHeader
        title={person.full_name}
        subtitle={[titleAndLevel(person), person.department].filter(Boolean).join(' · ') || undefined}
        back={isHr ? '/performance?tab=people' : '/performance?tab=team'}
      />
      <Stack spacing={3}>
        {isTheirManager && <PrivateNotes employeeId={id!} name={person.full_name} />}
        <PipSection employeeId={id!} name={person.full_name} canCreate={canPutOnPip({ id: employee!.id, isHr }, person)} />
        {isHr && id !== employee!.id && <LowPeerAlert rows={peerRows} />}
        <PerformanceReport reviews={reviews} selfReviews={selfReviews} peers={peers} />
        {isHr && id !== employee!.id && <HrFeedback employeeId={id!} name={person.full_name} />}
        <Box component="section">
          <Typography variant="h6" component="h2" sx={{ mb: 1.5 }}>
            Reviews
          </Typography>
          <ReviewList reviews={reviews} empty="No reviews yet." />
        </Box>
        <Box component="section" aria-label="Self-ratings">
          <Typography variant="h6" component="h2" sx={{ mb: 1.5 }}>
            Self-ratings
          </Typography>
          <SelfReviewList
            selfReviews={selfReviews}
            empty={isTheirManager ? "None to show. A month's appears once you have both submitted." : 'None submitted yet.'}
          />
        </Box>
      </Stack>
    </>
  )
}
