import type { ChipProps } from '@mui/material'
import { todayIso } from './leaves'
import { reviewState, type ReviewState } from './performance'
import type { ReviewExpectation, ReviewKpi, SelfReview } from './types'

export type SelfReviewWithLines = SelfReview & { kpis: ReviewKpi[]; expectations: ReviewExpectation[] }
export const SELF_REVIEW_WITH_LINES = '*, kpis:self_review_kpis(*), expectations:self_review_expectations(*)'

// The first month employees rate themselves for (mirrors
// public.self_review_first_period). Reviews of earlier months need none.
export const SELF_REVIEW_FIRST_PERIOD = '2026-12-01'
export const hasSelfReview = (period: string) => period >= SELF_REVIEW_FIRST_PERIOD

/** Mirrors self_review_submit's checks: what still stops a draft. Notes and comments are optional. */
export function selfReviewProblems(self: SelfReviewWithLines) {
  const problems: string[] = []
  if (self.kpis.some((k) => k.rating == null)) problems.push('Rate every KPI.')
  if (self.expectations.some((x) => x.met == null)) problems.push('Mark every expectation met or not met.')
  if (self.goal_rated && self.goal_progress == null) problems.push('Rate progress on the goal out of 10.')
  return problems
}

// Where someone's self-rating stands, as others see it: drafts are private,
// so one started counts as not submitted.
export type SelfReviewState = Extract<ReviewState, 'not_started' | 'overdue' | 'submitted' | 'submitted_late'>

export const selfReviewState = (
  row: { due_date: string; submitted_at: string | null; late: boolean | null },
  today = todayIso(),
) =>
  reviewState(
    { status: row.submitted_at ? 'submitted' : null, due_date: row.due_date, late: row.late },
    today,
  ) as SelfReviewState

export const SELF_REVIEW_STATE_LABELS: Record<SelfReviewState, string> = {
  not_started: 'Not submitted',
  overdue: 'Overdue',
  submitted: 'Submitted',
  submitted_late: 'Submitted late',
}

export const SELF_REVIEW_STATE_COLORS: Record<SelfReviewState, ChipProps['color']> = {
  not_started: 'default',
  overdue: 'error',
  submitted: 'success',
  submitted_late: 'warning',
}

export function selfReviewError(error: { code?: string; message: string }) {
  if (error.message.includes('self_review_kpis_rating_check')) return 'Ratings are from 1 to 5.'
  if (error.message.includes('self_reviews_goal_progress_check')) return 'Goal progress is from 0 to 10.'
  if (error.code === '42501' && error.message.includes('row-level security')) return "You can't change this self-rating."
  return error.message
}
