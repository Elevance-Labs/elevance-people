import { useEffect, useState } from 'react'
import { Link, useNavigate } from 'react-router-dom'
import { Alert, Button, Chip, List, ListItem, ListItemButton, ListItemText, Paper, Typography } from '@mui/material'
import { supabase } from '../lib/supabase'
import { formatDate } from '../lib/constants'
import { currentCycle, formatScore, monthLabel, overallScore } from '../lib/performance'
import {
  SELF_REVIEW_STATE_COLORS,
  SELF_REVIEW_STATE_LABELS,
  selfReviewError,
  selfReviewState,
  type SelfReviewState,
  type SelfReviewWithLines,
} from '../lib/selfReviews'
import type { SelfReviewDue } from '../lib/types'

export function SelfReviewChip({ state }: { state: SelfReviewState }) {
  return <Chip size="small" variant="outlined" label={SELF_REVIEW_STATE_LABELS[state]} color={SELF_REVIEW_STATE_COLORS[state]} />
}

/** Opens the signed-in person's self-rating for a month, making it first if they haven't started. */
export function RateYourselfButton({ period, selfReviewId }: { period: string; selfReviewId: string | null }) {
  const navigate = useNavigate()
  const [starting, setStarting] = useState(false)
  const [error, setError] = useState<string | null>(null)

  async function open() {
    if (selfReviewId) return navigate(`/performance/self/${selfReviewId}`)
    setStarting(true)
    setError(null)
    const { data, error: startError } = await supabase.rpc('self_review_start', { p_period: period })
    setStarting(false)
    if (startError) return setError(selfReviewError(startError))
    navigate(`/performance/self/${data as string}`)
  }

  if (error)
    return (
      <Alert severity="error" onClose={() => setError(null)}>
        {error}
      </Alert>
    )
  return (
    <Button variant="contained" onClick={open} loading={starting} sx={{ flexShrink: 0 }}>
      {selfReviewId ? 'Continue' : 'Rate yourself'}
    </Button>
  )
}

/**
 * The signed-in person's earlier months still to rate themselves for (the
 * current one is on their 1:1 card). A review of them stays closed until they do.
 */
export function EarlierSelfReviews() {
  const [rows, setRows] = useState<SelfReviewDue[]>([])

  useEffect(() => {
    supabase.rpc('my_self_reviews_due').then(({ data }) => {
      setRows(((data ?? []) as SelfReviewDue[]).filter((r) => r.period < currentCycle()))
    })
  }, [])

  if (!rows.length) return null
  return (
    <Paper variant="outlined" component="section" aria-label="Earlier self-ratings">
      <Typography variant="subtitle1" component="h2" sx={{ fontWeight: 600, px: 2, pt: 2 }}>
        Self-ratings still to do
      </Typography>
      <List disablePadding>
        {rows.map((r, i) => (
          <ListItem key={r.period} divider={i < rows.length - 1} sx={{ gap: 2 }}>
            <ListItemText
              primary={monthLabel(r.period)}
              secondary={
                r.review_status === 'submitted'
                  ? 'Your review is in. You can read it once you have rated yourself.'
                  : `Was due ${formatDate(r.due_date)}`
              }
            />
            <RateYourselfButton period={r.period} selfReviewId={r.self_review_id} />
          </ListItem>
        ))}
      </List>
    </Paper>
  )
}

/** Submitted self-ratings, newest first, each linking to its page. */
export function SelfReviewList({ selfReviews, empty }: { selfReviews: SelfReviewWithLines[]; empty: string }) {
  const sorted = selfReviews.filter((s) => s.submitted_at).sort((a, b) => b.period.localeCompare(a.period))
  return (
    <Paper variant="outlined">
      <List disablePadding>
        {sorted.map((s, i) => (
          <ListItemButton key={s.id} component={Link} to={`/performance/self/${s.id}`} divider={i < sorted.length - 1}>
            <ListItemText primary={monthLabel(s.period)} secondary={`Overall ${formatScore(overallScore(s.kpis))} / 5`} />
            <SelfReviewChip state={selfReviewState(s)} />
          </ListItemButton>
        ))}
        {!sorted.length && (
          <Typography variant="body2" sx={{ p: 3, textAlign: 'center', color: 'text.secondary' }}>
            {empty}
          </Typography>
        )}
      </List>
    </Paper>
  )
}
