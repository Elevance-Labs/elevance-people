import { useState, type ReactNode } from 'react'
import { Link as RouterLink } from 'react-router-dom'
import {
  Accordion,
  AccordionDetails,
  AccordionSummary,
  Box,
  Chip,
  Divider,
  Link,
  Paper,
  Stack,
  Typography,
} from '@mui/material'
import ExpandMoreIcon from '@mui/icons-material/ExpandMore'
import type { FeedbackWithAnswers } from '../lib/managerFeedback'
import { MIN_RESPONSES } from '../lib/peerReviews'
import {
  addMonths,
  expectationsMet,
  formatScore,
  goalQuarterOf,
  monthLabel,
  overallScore,
  quarterLabel,
  type ReviewWithLines,
} from '../lib/performance'
import { RATERS, feedbackByQuarter, type FeedbackQuarter, type FeedbackSources } from '../lib/performanceQuarters'
import { SELF_REVIEW_FIRST_PERIOD, hasSelfReview } from '../lib/selfReviews'
import { HrFeedbackItem } from './HrFeedback'
import { PeerFeedbackSummary } from './PeerReviews'
import { RatingsTable } from './Performance'
import { RaterDot } from './PerformanceTrend'

/**
 * The signed-in person's feedback, a quarter at a time, newest first: what
 * their manager, peers and HR wrote, their own ratings, and what they wrote
 * about their manager. The latest quarter with any starts open, as does one
 * with something to acknowledge.
 */
export function QuarterlyFeedback({
  nameOf,
  onAcknowledgeHr,
  ...sources
}: FeedbackSources & { nameOf: (id: string | null) => string | undefined; onAcknowledgeHr: (id: string) => void }) {
  const quarters = feedbackByQuarter(sources)
  const [open, setOpen] = useState(() => {
    const latest = quarters.find((q) => q.hasFeedback)
    return new Set(quarters.filter((q) => q === latest || q.unread).map((q) => q.quarter))
  })

  const toggle = (quarter: string) =>
    setOpen((was) => {
      const next = new Set(was)
      if (!next.delete(quarter)) next.add(quarter)
      return next
    })

  return (
    <Box component="section" aria-label="By quarter">
      <Typography variant="h6" component="h2">
        By quarter
      </Typography>
      <Typography variant="body2" sx={{ color: 'text.secondary', mb: 1.5 }}>
        Everything about each quarter, by the month reviewed. Scores are averages out of 5.
      </Typography>
      {!quarters.length && (
        <Paper variant="outlined" sx={{ p: 4, textAlign: 'center', color: 'text.secondary' }}>
          <Typography variant="body2">
            No feedback yet. It shows here, quarter by quarter, once your manager submits a review.
          </Typography>
        </Paper>
      )}
      {quarters.map((q) => (
        <Accordion
          key={q.quarter}
          variant="outlined"
          disableGutters
          expanded={open.has(q.quarter)}
          onChange={() => toggle(q.quarter)}
          slotProps={{ transition: { unmountOnExit: true } }}
        >
          <AccordionSummary expandIcon={<ExpandMoreIcon />} aria-label={quarterLabel(q.quarter)}>
            <QuarterHeader q={q} />
          </AccordionSummary>
          <AccordionDetails sx={{ borderTop: 1, borderColor: 'divider', px: { xs: 2, sm: 3 }, py: 1 }}>
            <Box component="section" aria-label={`${quarterLabel(q.quarter)} feedback`}>
              <QuarterDetails q={q} nameOf={nameOf} onAcknowledgeHr={onAcknowledgeHr} />
            </Box>
          </AccordionDetails>
        </Accordion>
      ))}
    </Box>
  )
}

// The quarter, its goal, and its scores side by side, so quarters compare without opening them.
function QuarterHeader({ q }: { q: FeedbackQuarter }) {
  return (
    <Stack
      direction={{ xs: 'column', md: 'row' }}
      sx={{ flexGrow: 1, minWidth: 0, gap: { xs: 1, md: 3 }, alignItems: { md: 'center' }, pr: 2 }}
    >
      <Box sx={{ flexGrow: 1, minWidth: 0 }}>
        <Stack direction="row" spacing={1} sx={{ alignItems: 'center' }}>
          <Typography variant="subtitle1" component="span" sx={{ fontWeight: 600 }}>
            {quarterLabel(q.quarter)}
          </Typography>
          {q.unread && <Chip size="small" color="info" label="To acknowledge" />}
        </Stack>
        <Typography variant="body2" sx={{ color: 'text.secondary', overflowWrap: 'anywhere' }}>
          {q.goal
            ? `Goal: ${q.goal.text}${q.goal.progress == null ? '' : ` · ${q.goal.progress} / 10`}`
            : 'No goal set'}
        </Typography>
      </Box>
      {q.hasFeedback && (
        <Stack direction="row" sx={{ columnGap: 3, rowGap: 1, flexWrap: 'wrap', flexShrink: 0 }}>
          {RATERS.map((r) => (
            <Figure key={r.key} label={r.label} value={formatScore(q.scores[r.key])} dot={<RaterDot rater={r.key} />} />
          ))}
          <Figure label="Expectations" value={q.expectations.percent == null ? '—' : `${q.expectations.percent}%`} />
        </Stack>
      )}
    </Stack>
  )
}

function Figure({ label, value, dot }: { label: string; value: string; dot?: ReactNode }) {
  return (
    <Box sx={{ minWidth: 56 }}>
      <Stack direction="row" spacing={0.75} sx={{ alignItems: 'center' }}>
        {dot}
        <Typography variant="caption" sx={{ color: 'text.secondary' }}>
          {label}
        </Typography>
      </Stack>
      <Typography variant="subtitle1" component="p" sx={{ fontWeight: 600, lineHeight: 1.3, fontVariantNumeric: 'tabular-nums' }}>
        {value}
      </Typography>
    </Box>
  )
}

function QuarterDetails({
  q,
  nameOf,
  onAcknowledgeHr,
}: {
  q: FeedbackQuarter
  nameOf: (id: string | null) => string | undefined
  onAcknowledgeHr: (id: string) => void
}) {
  return (
    <Stack divider={<Divider flexItem />}>
      <Source title="From your manager" empty="No review for this quarter yet.">
        {q.reviews.length > 0 && (
          <>
            {q.reviews.map((r) => (
              <ReviewEntry key={r.id} review={r} />
            ))}
            <RatingsTable months={[...q.reviews].reverse()} />
          </>
        )}
      </Source>
      <Source
        title="Your self-ratings"
        empty={
          hasSelfReview(addMonths(q.quarter, 2))
            ? 'None submitted for this quarter.'
            : `Self-ratings start with ${monthLabel(SELF_REVIEW_FIRST_PERIOD)}.`
        }
      >
        {q.selfReviews.map((s) => (
          <Entry key={s.id} to={`/performance/self/${s.id}`} title={monthLabel(s.period)} score={overallScore(s.kpis)}>
            {s.comments && <Words>{s.comments}</Words>}
          </Entry>
        ))}
      </Source>
      <Source
        title="From your peers"
        note="Without their names."
        empty={`Nothing to show. A quarter's peer reviews appear once they close with at least ${MIN_RESPONSES} responses.`}
      >
        {q.peers.length > 0 && (
          <>
            <Typography variant="body2" sx={{ color: 'text.secondary' }}>
              {q.peers.length} responses
            </Typography>
            <PeerFeedbackSummary responses={q.peers} />
          </>
        )}
      </Source>
      <Source title="From HR" empty="No feedback from HR this quarter.">
        {q.hr.map((f) => (
          <HrFeedbackItem key={f.id} feedback={f} author={nameOf(f.author_id)} onAcknowledge={() => onAcknowledgeHr(f.id)} />
        ))}
      </Source>
      <Source title="To your manager" note="Only HR reads it." empty="You gave none for this quarter.">
        {q.toManager.map((f) => (
          <Entry
            key={f.id}
            to={`/performance/manager-feedback/${f.id}`}
            title={monthLabel(f.period)}
            detail={nameOf(f.manager_id) && `on ${nameOf(f.manager_id)}`}
            score={averageRating(f)}
          >
            {f.body && <Words>{f.body}</Words>}
          </Entry>
        ))}
      </Source>
    </Stack>
  )
}

function averageRating(f: FeedbackWithAnswers) {
  const ratings = f.answers.flatMap((a) => a.rating ?? [])
  return ratings.length ? ratings.reduce((s, r) => s + r, 0) / ratings.length : null
}

// One kind of feedback: its name beside what there is, or a line saying why there is none.
function Source({ title, note, empty, children }: { title: string; note?: string; empty: string; children: ReactNode }) {
  const none = !children || (Array.isArray(children) && !children.length)
  return (
    <Stack
      component="section"
      aria-label={title}
      direction={{ xs: 'column', md: 'row' }}
      sx={{ py: 2, gap: { xs: 1, md: 3 } }}
    >
      <Box sx={{ width: { md: 160 }, flexShrink: 0 }}>
        <Typography variant="subtitle2" component="h3">
          {title}
        </Typography>
        {note && (
          <Typography variant="caption" component="p" sx={{ color: 'text.secondary' }}>
            {note}
          </Typography>
        )}
      </Box>
      {none ? (
        <Typography variant="body2" sx={{ color: 'text.secondary' }}>
          {empty}
        </Typography>
      ) : (
        <Stack spacing={2.5} sx={{ flexGrow: 1, minWidth: 0 }}>
          {children}
        </Stack>
      )}
    </Stack>
  )
}

// One month's form: its month, opening it, its score, and what it says.
function Entry({
  to,
  title,
  detail,
  score,
  chip,
  children,
}: {
  to: string
  title: string
  detail?: string
  score: number | null
  chip?: ReactNode
  children?: ReactNode
}) {
  return (
    <Box>
      <Stack direction="row" spacing={1} sx={{ alignItems: 'center', mb: 0.5 }}>
        <Link component={RouterLink} to={to} variant="body2" sx={{ fontWeight: 600 }}>
          {title}
        </Link>
        {detail && (
          <Typography variant="body2" sx={{ color: 'text.secondary' }}>
            {detail}
          </Typography>
        )}
        {chip}
        <Box sx={{ flexGrow: 1 }} />
        <Typography variant="body2" sx={{ fontWeight: 600, fontVariantNumeric: 'tabular-nums', whiteSpace: 'nowrap' }}>
          {formatScore(score)} / 5
        </Typography>
      </Stack>
      <Stack spacing={1}>{children}</Stack>
    </Box>
  )
}

function ReviewEntry({ review: r }: { review: ReviewWithLines }) {
  const met = expectationsMet(r.expectations)
  const facts = [
    met.total > 0 && `${met.met} of ${met.total} expectations met`,
    r.goal_progress != null && `Goal progress ${r.goal_progress} / 10`,
    r.goal_set && `Set the ${quarterLabel(goalQuarterOf(r.period))} goal`,
  ].filter(Boolean)
  return (
    <Entry
      to={`/performance/reviews/${r.id}`}
      title={monthLabel(r.period)}
      score={overallScore(r.kpis)}
      chip={!r.acknowledged_at && <Chip size="small" variant="outlined" color="info" label="Not yet acknowledged" />}
    >
      {r.evaluation && <Words label="Evaluation">{r.evaluation}</Words>}
      {r.feedback && <Words label="Feedback">{r.feedback}</Words>}
      {facts.length > 0 && (
        <Typography variant="body2" sx={{ color: 'text.secondary' }}>
          {facts.join(' · ')}
        </Typography>
      )}
    </Entry>
  )
}

function Words({ label, children }: { label?: string; children: string }) {
  return (
    <Box>
      {label && (
        <Typography variant="caption" component="p" sx={{ color: 'text.secondary' }}>
          {label}
        </Typography>
      )}
      <Typography variant="body2" sx={{ whiteSpace: 'pre-wrap', overflowWrap: 'anywhere' }}>
        {children}
      </Typography>
    </Box>
  )
}
