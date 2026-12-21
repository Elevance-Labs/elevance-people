import type { ReactNode } from 'react'
import { Link } from 'react-router-dom'
import {
  Box,
  Chip,
  Grid,
  LinearProgress,
  List,
  ListItemButton,
  ListItemText,
  Paper,
  Stack,
  Table,
  TableBody,
  TableCell,
  TableContainer,
  TableHead,
  TableRow,
  Typography,
  alpha,
  useTheme,
} from '@mui/material'
import CheckCircleIcon from '@mui/icons-material/CheckCircle'
import CancelIcon from '@mui/icons-material/Cancel'
import {
  REVIEW_STATE_COLORS,
  REVIEW_STATE_LABELS,
  currentGoal,
  expectationsMet,
  formatScore,
  goalQuarterOf,
  lineKey,
  monthLabel,
  overallScore,
  quarterLabel,
  reviewState,
  scoreSummary,
  shortMonthLabel,
  type CurrentLines,
  type ReviewState,
  type ReviewWithLines,
} from '../lib/performance'
import type { PeerRatings } from '../lib/performanceQuarters'
import type { SelfReviewWithLines } from '../lib/selfReviews'
import type { PerformanceReview } from '../lib/types'
import { PerformanceTrend } from './PerformanceTrend'

// How many months the report tabulates.
const MONTHS_SHOWN = 12

export function ReviewStateChip({ state }: { state: ReviewState }) {
  return (
    <Chip
      label={REVIEW_STATE_LABELS[state]}
      color={REVIEW_STATE_COLORS[state]}
      size="small"
      variant={state === 'submitted' ? 'filled' : 'outlined'}
    />
  )
}

function StatTile({ label, value, detail }: { label: string; value: ReactNode; detail?: ReactNode }) {
  return (
    <Paper variant="outlined" sx={{ p: 2, height: '100%' }}>
      <Typography variant="body2" sx={{ color: 'text.secondary' }}>
        {label}
      </Typography>
      <Typography variant="h5" component="p" sx={{ my: 0.5 }}>
        {value}
      </Typography>
      {detail && (
        <Typography variant="body2" sx={{ color: 'text.secondary', overflowWrap: 'anywhere' }}>
          {detail}
        </Typography>
      )}
    </Paper>
  )
}

const MET = <CheckCircleIcon fontSize="small" color="success" aria-label="Met" />
const NOT_MET = <CancelIcon fontSize="small" color="error" aria-label="Not met" />

/** Every KPI, expectation and goal progress rated in some submitted reviews, a column per month, oldest first. */
export function RatingsTable({ months }: { months: ReviewWithLines[] }) {
  const theme = useTheme()
  // Every KPI and expectation in these months, in the latest review's order first.
  const keyOf = lineKey
  const kpiRows = new Map<string, string>()
  const expectationRows = new Map<string, string>()
  for (const r of [...months].reverse()) {
    for (const k of r.kpis) if (!kpiRows.has(keyOf(k.kpi_id, k.name))) kpiRows.set(keyOf(k.kpi_id, k.name), k.name)
    for (const x of r.expectations)
      if (!expectationRows.has(keyOf(x.expectation_id, x.title))) expectationRows.set(keyOf(x.expectation_id, x.title), x.title)
  }
  // A sequential tint of the primary hue: the higher the rating, the deeper.
  const tint = (rating: number) => alpha(theme.palette.primary.main, 0.06 + (rating - 1) * 0.07)

  return (
    <Paper variant="outlined" component="section" aria-label="By month" sx={{ overflow: 'hidden' }}>
      <Typography variant="subtitle1" component="h3" sx={{ fontWeight: 600, p: 2, pb: 1 }}>
        By month
      </Typography>
      <TableContainer>
        <Table size="small">
          <TableHead>
            <TableRow>
              <TableCell sx={{ minWidth: 200 }} />
              {months.map((r) => (
                <TableCell key={r.id} align="center" sx={{ whiteSpace: 'nowrap' }}>
                  {shortMonthLabel(r.period)}
                </TableCell>
              ))}
            </TableRow>
          </TableHead>
          <TableBody>
            <TableRow>
              <TableCell sx={{ fontWeight: 600 }}>Overall</TableCell>
              {months.map((r) => (
                <TableCell key={r.id} align="center" sx={{ fontWeight: 600, fontVariantNumeric: 'tabular-nums' }}>
                  {formatScore(overallScore(r.kpis))}
                </TableCell>
              ))}
            </TableRow>
            {[...kpiRows].map(([key, name]) => (
              <TableRow key={key}>
                <TableCell>{name}</TableCell>
                {months.map((r) => {
                  const rating = r.kpis.find((k) => keyOf(k.kpi_id, k.name) === key)?.rating
                  return (
                    <TableCell
                      key={r.id}
                      align="center"
                      sx={{ fontVariantNumeric: 'tabular-nums', bgcolor: rating ? tint(rating) : undefined }}
                    >
                      {rating ?? '—'}
                    </TableCell>
                  )
                })}
              </TableRow>
            ))}
            {[...expectationRows].map(([key, title]) => (
              <TableRow key={key}>
                <TableCell>{title}</TableCell>
                {months.map((r) => {
                  const x = r.expectations.find((e) => keyOf(e.expectation_id, e.title) === key)
                  return (
                    <TableCell key={r.id} align="center" sx={{ lineHeight: 0 }}>
                      {x?.met == null ? '—' : x.met ? MET : NOT_MET}
                    </TableCell>
                  )
                })}
              </TableRow>
            ))}
            <TableRow sx={{ '& td': { borderBottom: 0 } }}>
              <TableCell>Goal progress</TableCell>
              {months.map((r) => (
                <TableCell key={r.id} align="center" sx={{ fontVariantNumeric: 'tabular-nums' }}>
                  {r.goal_progress == null ? '—' : `${r.goal_progress}/10`}
                </TableCell>
              ))}
            </TableRow>
          </TableBody>
        </Table>
      </TableContainer>
    </Paper>
  )
}

/**
 * An employee's submitted reviews as a report: the latest figures, their scores
 * over time beside their own ratings and their peers', and every rating month
 * by month.
 */
export function PerformanceReport({
  reviews,
  selfReviews,
  peers,
}: {
  reviews: ReviewWithLines[]
  selfReviews: SelfReviewWithLines[]
  peers: PeerRatings[]
}) {
  const months = reviews
    .filter((r) => r.status === 'submitted')
    .sort((a, b) => a.period.localeCompare(b.period))
    .slice(-MONTHS_SHOWN)

  if (!months.length) {
    return (
      <Paper variant="outlined" sx={{ p: 4, textAlign: 'center', color: 'text.secondary' }}>
        <Typography variant="body2">No submitted reviews yet. They show here once a manager submits one.</Typography>
      </Paper>
    )
  }

  const latest = months.at(-1)!
  const previous = months.at(-2)
  const score = overallScore(latest.kpis)
  const delta = previous && score != null ? score - (overallScore(previous.kpis) ?? score) : null
  const met = expectationsMet(latest.expectations)
  const goal = currentGoal(reviews)

  return (
    <Stack spacing={3}>
      <Grid container spacing={2}>
        <Grid size={{ xs: 12, sm: 4 }}>
          <StatTile
            label={`Overall, ${monthLabel(latest.period)}`}
            value={`${formatScore(score)} / 5`}
            detail={
              delta == null
                ? 'Weighted average of the KPI ratings'
                : `${delta >= 0 ? '+' : '−'}${Math.abs(delta).toFixed(1)} on ${monthLabel(previous!.period)}`
            }
          />
        </Grid>
        <Grid size={{ xs: 12, sm: 4 }}>
          <StatTile
            label="Expectations met"
            value={met.percent == null ? '—' : `${met.percent}%`}
            detail={met.total ? `${met.met} of ${met.total} in ${monthLabel(latest.period)}` : 'No expectations set'}
          />
        </Grid>
        <Grid size={{ xs: 12, sm: 4 }}>
          <StatTile
            label={goal ? `Goal, ${goal.quarter}` : 'Goal'}
            value={latest.goal_progress == null ? '—' : `${latest.goal_progress} / 10`}
            detail={goal?.goal ?? 'No goal set yet'}
          />
        </Grid>
      </Grid>

      <PerformanceTrend reviews={reviews} selfReviews={selfReviews} peers={peers} />

      <RatingsTable months={months} />
    </Stack>
  )
}

// One KPI's or expectation's average, with a bar out of the most it can be;
// not scored yet, the same row with a dash and an empty bar.
function AverageRow({ name, value, percent, detail }: { name: string; value?: string; percent?: number; detail: string }) {
  const shown = value ?? '—'
  return (
    <Box sx={{ px: 2, py: 1.25 }}>
      <Stack direction="row" spacing={2} sx={{ alignItems: 'baseline', mb: 0.75 }}>
        <Typography variant="body2" sx={{ flexGrow: 1, minWidth: 0, overflowWrap: 'anywhere' }}>
          {name}
        </Typography>
        <Typography variant="body2" sx={{ fontWeight: 600, fontVariantNumeric: 'tabular-nums', whiteSpace: 'nowrap' }}>
          {shown}
        </Typography>
      </Stack>
      <LinearProgress variant="determinate" value={percent ?? 0} aria-label={`${name}: ${shown}, ${detail}`} />
      <Typography variant="caption" sx={{ color: 'text.secondary' }}>
        {detail}
      </Typography>
    </Box>
  )
}

const reviewCount = (n: number) => (n === 1 ? '1 review' : `${n} reviews`)
const NOT_SCORED = 'Not scored yet'
const NO_REVIEWS = 'No submitted reviews yet'

/**
 * Scores across every submitted review: the performance score, the KPI and
 * expectation scores, then each KPI's average rating and each expectation's
 * share met. The designation's current KPIs and expectations always show,
 * without a score until one is given.
 */
export function ScoreSummary({ reviews, current }: { reviews: ReviewWithLines[]; current?: CurrentLines }) {
  const s = scoreSummary(reviews, current)
  if (!s.reviews && !s.kpis.length && !s.expectations.length) {
    return (
      <Paper variant="outlined" sx={{ p: 3, textAlign: 'center', color: 'text.secondary' }}>
        <Typography variant="body2">No scores yet. They show here once your manager submits a monthly review.</Typography>
      </Paper>
    )
  }
  return (
    <Stack spacing={2}>
      <Grid container spacing={2}>
        <Grid size={{ xs: 12, sm: 4 }}>
          <StatTile
            label="Performance score"
            value={s.performance == null ? '—' : `${s.performance}%`}
            detail="Average KPI score out of 5, as a percentage"
          />
        </Grid>
        <Grid size={{ xs: 12, sm: 4 }}>
          <StatTile
            label="KPI score"
            value={`${formatScore(s.kpiScore)} / 5`}
            detail={s.reviews ? `Average over ${reviewCount(s.reviews)}` : NO_REVIEWS}
          />
        </Grid>
        <Grid size={{ xs: 12, sm: 4 }}>
          <StatTile
            label="Expectation score"
            value={s.expectationScore == null ? '—' : `${s.expectationScore}%`}
            detail={s.reviews ? `Expectations met over ${reviewCount(s.reviews)}` : NO_REVIEWS}
          />
        </Grid>
      </Grid>
      <Grid container spacing={2}>
        <Grid size={{ xs: 12, md: 6 }}>
          <Paper variant="outlined" component="section" aria-label="KPIs">
            <Typography variant="subtitle1" component="h3" sx={{ fontWeight: 600, px: 2, pt: 1.5 }}>
              KPIs
            </Typography>
            {s.kpis.map((k) =>
              k.average == null ? (
                <AverageRow key={k.key} name={k.name} detail={NOT_SCORED} />
              ) : (
                <AverageRow
                  key={k.key}
                  name={k.name}
                  value={`${formatScore(k.average)} / 5`}
                  percent={(k.average / 5) * 100}
                  detail={`Average of ${reviewCount(k.count)}`}
                />
              ),
            )}
            {!s.kpis.length && (
              <Typography variant="body2" sx={{ px: 2, py: 1.5, color: 'text.secondary' }}>
                No KPIs set.
              </Typography>
            )}
          </Paper>
        </Grid>
        <Grid size={{ xs: 12, md: 6 }}>
          <Paper variant="outlined" component="section" aria-label="Expectations">
            <Typography variant="subtitle1" component="h3" sx={{ fontWeight: 600, px: 2, pt: 1.5 }}>
              Expectations
            </Typography>
            {s.expectations.map((x) =>
              x.average == null ? (
                <AverageRow key={x.key} name={x.name} detail={NOT_SCORED} />
              ) : (
                <AverageRow
                  key={x.key}
                  name={x.name}
                  value={`${Math.round(x.average * 100)}%`}
                  percent={x.average * 100}
                  detail={`Met in ${Math.round(x.average * x.count)} of ${reviewCount(x.count)}`}
                />
              ),
            )}
            {!s.expectations.length && (
              <Typography variant="body2" sx={{ px: 2, py: 1.5, color: 'text.secondary' }}>
                No expectations set.
              </Typography>
            )}
          </Paper>
        </Grid>
      </Grid>
    </Stack>
  )
}

/** Reviews, newest first, each linking to its page. */
export function ReviewList({
  reviews,
  empty,
}: {
  reviews: (Pick<PerformanceReview, 'id' | 'period' | 'status' | 'due_date' | 'late' | 'acknowledged_at' | 'goal_set'> & {
    kpis?: ReviewWithLines['kpis']
  })[]
  empty: string
}) {
  const sorted = [...reviews].sort((a, b) => b.period.localeCompare(a.period))
  return (
    <Paper variant="outlined">
      <List disablePadding>
        {sorted.map((r) => {
          const score = r.kpis ? overallScore(r.kpis) : null
          return (
            <ListItemButton key={r.id} component={Link} to={`/performance/reviews/${r.id}`} divider>
              <ListItemText
                primary={monthLabel(r.period)}
                secondary={[
                  score != null && `Overall ${formatScore(score)} / 5`,
                  r.goal_set && `Set the ${quarterLabel(goalQuarterOf(r.period))} goal`,
                  r.status === 'submitted' && !r.acknowledged_at && 'Not yet acknowledged',
                ]
                  .filter(Boolean)
                  .join(' · ')}
              />
              <ReviewStateChip state={reviewState(r)} />
            </ListItemButton>
          )
        })}
        {!sorted.length && (
          <Typography variant="body2" sx={{ p: 3, textAlign: 'center', color: 'text.secondary' }}>
            {empty}
          </Typography>
        )}
      </List>
    </Paper>
  )
}
