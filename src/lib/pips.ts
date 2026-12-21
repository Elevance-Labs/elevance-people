import type { ChipProps } from '@mui/material'
import { isoDate, todayIso } from './leaves'
import type { ReviewWithLines } from './performance'
import type {
  EmployeeStatus,
  Pip,
  PipArea,
  PipCheckIn,
  PipExtension,
  PipOutcome,
  PipRating,
  PipStatus,
} from './types'

// Performance improvement plans. The rules live in the pip_* functions; what
// is here mirrors them, so the app offers only what they allow.

export type CheckInWithRatings = PipCheckIn & { ratings: PipRating[] }
export type PipWithParts = Pip & { areas: PipArea[]; check_ins: CheckInWithRatings[]; extensions: PipExtension[] }
export const PIP_WITH_PARTS =
  '*, areas:pip_areas(*), check_ins:pip_check_ins(*, ratings:pip_check_in_ratings(*)), extensions:pip_extensions(*)'

// Parts come back in no particular order.
export function sortPip(pip: PipWithParts): PipWithParts {
  return {
    ...pip,
    areas: [...pip.areas].sort((a, b) => a.sort_order - b.sort_order),
    check_ins: [...pip.check_ins].sort((a, b) => a.due_date.localeCompare(b.due_date)),
    extensions: [...pip.extensions].sort((a, b) => a.end_date.localeCompare(b.end_date)),
  }
}

// Mirrors pip_save and pip_start: who can be put on a plan (never oneself).
export const PIP_STATUSES: EmployeeStatus[] = ['probation', 'extended_probation', 'active']

/** Whether HR can put this person on a plan (if they have none). */
export const canPutOnPip = (viewer: { id: string; isHr: boolean }, person: { id: string; status: EmployeeStatus }) =>
  viewer.isHr && person.id !== viewer.id && PIP_STATUSES.includes(person.status)

export const MAX_AREAS = 5
// HR closes or extends a plan from this many days before it ends.
export const CLOSING_DAYS = 7

export const PIP_STATUS_LABELS: Record<PipStatus, string> = {
  draft: 'Draft',
  active: 'In progress',
  passed: 'Passed',
  failed: 'Failed',
  cancelled: 'Cancelled',
}

export const PIP_STATUS_COLORS: Record<PipStatus, ChipProps['color']> = {
  draft: 'default',
  active: 'warning',
  passed: 'success',
  failed: 'error',
  cancelled: 'default',
}

export const PIP_OUTCOME_LABELS: Record<PipOutcome, string> = {
  notice_period: 'Notice period',
  termination: 'Termination',
}

export const CHECK_IN_LABELS: Record<Pip['check_in_weeks'], string> = {
  1: 'Every week',
  2: 'Every two weeks',
}

// How an area stands against its target at a check-in.
export const PIP_RATINGS: { value: number; label: string }[] = [
  { value: 1, label: 'Unsatisfactory' },
  { value: 2, label: 'Needs improvement' },
  { value: 3, label: 'Meets target' },
  { value: 4, label: 'Exceeds target' },
  { value: 5, label: 'Outstanding' },
]
export const ratingLabel = (rating: number) => PIP_RATINGS.find((r) => r.value === rating)?.label ?? ''

export function addDays(date: string, n: number) {
  const [y, m, d] = date.split('-').map(Number)
  return isoDate(new Date(y, m - 1, d + n))
}

const daysBetween = (from: string, to: string) =>
  Math.round((Date.parse(`${to}T00:00:00Z`) - Date.parse(`${from}T00:00:00Z`)) / 86400000)

/**
 * Mirrors pip_check_in_dates: a check-in every one or two weeks, and one on
 * the end date, which stands in for one falling less than half an interval
 * before it.
 */
export function checkInDates(from: string, to: string, weeks: number) {
  const step = weeks * 7
  const length = daysBetween(from, to)
  const dates: string[] = []
  for (let day = step; day < length; day += step) if ((length - day) * 2 >= step) dates.push(addDays(from, day))
  return length > 0 ? [...dates, to] : []
}

// ---------------------------------------------------------------------------
// Check-ins
// ---------------------------------------------------------------------------

export type CheckInState = 'submitted' | 'submitted_late' | 'overdue' | 'open' | 'upcoming' | 'missed'

/**
 * Where a check-in stands. One opens the day after the one before it was due
 * (the first on the start date), and can be submitted late until the plan closes.
 */
export function checkInState(pip: PipWithParts, checkIn: PipCheckIn, today = todayIso()): CheckInState {
  if (checkIn.submitted_at) return checkIn.late ? 'submitted_late' : 'submitted'
  if (pip.status !== 'active') return 'missed'
  if (today > checkIn.due_date) return 'overdue'
  const before = pip.check_ins.map((c) => c.due_date).filter((d) => d < checkIn.due_date).sort().at(-1)
  return today >= (before ? addDays(before, 1) : pip.start_date) ? 'open' : 'upcoming'
}

export const CHECK_IN_STATE_LABELS: Record<CheckInState, string> = {
  submitted: 'Submitted',
  submitted_late: 'Submitted late',
  overdue: 'Overdue',
  open: 'To do',
  upcoming: 'Upcoming',
  missed: 'Missed',
}

export const CHECK_IN_STATE_COLORS: Record<CheckInState, ChipProps['color']> = {
  submitted: 'success',
  submitted_late: 'warning',
  overdue: 'error',
  open: 'info',
  upcoming: 'default',
  missed: 'default',
}

// The earliest check-in still to submit.
export const nextCheckIn = <T extends Pick<PipCheckIn, 'due_date' | 'submitted_at'>>(checkIns: T[]) =>
  checkIns.filter((c) => !c.submitted_at).sort((a, b) => a.due_date.localeCompare(b.due_date))[0]

export type RatingDraft = { rating: number | null; note: string }

// Mirrors pip_check_in_submit's checks.
export function checkInProblems(ratings: RatingDraft[], feedback: string) {
  const problems: string[] = []
  if (ratings.some((r) => r.rating == null)) problems.push('Rate every area.')
  else if (ratings.some((r) => r.rating! <= 2 && !r.note.trim())) problems.push('Add a note to every area rated 1 or 2.')
  if (!feedback.trim()) problems.push('Write the overall feedback.')
  return problems
}

// ---------------------------------------------------------------------------
// Scores
// ---------------------------------------------------------------------------

const mean = (values: number[]) => (values.length ? values.reduce((a, b) => a + b, 0) / values.length : null)

export type AreaScore = PipArea & { ratings: number[]; average: number | null; latest: number | null }

/**
 * Each area's ratings over the submitted check-ins, oldest first, with their
 * average and the latest; and the plan's score, the average of the areas'.
 * A guide for HR: an average holds a slow start against someone who has since
 * improved, so the latest is always shown with it.
 */
export function pipScores(pip: PipWithParts) {
  const submitted = pip.check_ins.filter((c) => c.submitted_at).sort((a, b) => a.due_date.localeCompare(b.due_date))
  const areas: AreaScore[] = pip.areas.map((area) => {
    const ratings = submitted.flatMap((c) => c.ratings.filter((r) => r.area_id === area.id).map((r) => r.rating))
    return { ...area, ratings, average: mean(ratings), latest: ratings.at(-1) ?? null }
  })
  return { areas, score: mean(areas.flatMap((a) => (a.average == null ? [] : [a.average]))) }
}

// ---------------------------------------------------------------------------
// Closing
// ---------------------------------------------------------------------------

export const closingFrom = (pip: Pick<Pip, 'end_date'>) => addDays(pip.end_date, -CLOSING_DAYS)
export const canClose = (pip: Pick<Pip, 'status' | 'end_date'>, today = todayIso()) =>
  pip.status === 'active' && today >= closingFrom(pip)

// ---------------------------------------------------------------------------
// Writing one
// ---------------------------------------------------------------------------

export interface PipDraft {
  employee_id: string
  reason: string
  start_date: string
  end_date: string
  check_in_weeks: Pip['check_in_weeks']
  areas: { title: string; target: string }[]
}

// Mirrors pip_save's checks (and pip_start's, when starting).
export function pipDraftProblems(d: PipDraft, starting: boolean, today = todayIso()) {
  const problems: string[] = []
  if (!d.employee_id) problems.push('Pick an employee.')
  if (!d.reason.trim()) problems.push('Give the reason.')
  if (!d.areas.length) problems.push('Add at least one area for improvement.')
  else if (d.areas.some((a) => !a.title.trim() || !a.target.trim())) problems.push('Give every area a name and a target.')
  if (!d.start_date || !d.end_date) problems.push('Set the start and end dates.')
  else {
    if (d.end_date < addDays(d.start_date, d.check_in_weeks * 7))
      problems.push('The plan has to last at least until its first check-in.')
    if (d.end_date > addDays(d.start_date, 366)) problems.push('A plan can last a year at most.')
    if (starting && d.start_date < today) problems.push('The start date has passed. Move it to today or later.')
  }
  return problems
}

// What to work on, from the last two submitted reviews: KPIs rated 1 or 2 and
// expectations not met, newest first, each once.
export function areaIdeas(reviews: Pick<ReviewWithLines, 'period' | 'status' | 'kpis' | 'expectations'>[]) {
  const latest = reviews
    .filter((r) => r.status === 'submitted')
    .sort((a, b) => b.period.localeCompare(a.period))
    .slice(0, 2)
  return [
    ...new Set(
      latest.flatMap((r) => [
        ...r.kpis.filter((k) => k.rating != null && k.rating <= 2).map((k) => k.name),
        ...r.expectations.filter((x) => x.met === false).map((x) => x.title),
      ]),
    ),
  ]
}

// The database's own messages are written for people.
export function pipError(error: { code?: string; message: string }) {
  if (error.message.includes('pips_one_open_key')) return 'They already have a plan.'
  if (error.code === '42501' && error.message.includes('row-level security')) return "You don't have permission to do that."
  if (/violates check constraint/.test(error.message)) return 'Something is too long or missing. Check the form and try again.'
  return error.message
}
