import { isoDate } from './leaves'
import type { FeedbackWithAnswers } from './managerFeedback'
import { MIN_RESPONSES, type AssignmentWithAnswers, type AssignmentWithCycle } from './peerReviews'
import {
  addMonths,
  expectationsMet,
  goalQuarterOf,
  overallScore,
  quarterStart,
  type ReviewWithLines,
} from './performance'
import type { SelfReviewWithLines } from './selfReviews'
import type { HrFeedback, MyPeerFeedback } from './types'

// A person's performance by quarter. A quarter is its first day (YYYY-MM-01).
// What belongs to a reviewed month goes by that month, not by when the 1:1 was
// held: December's review is Q4's, though it is written in January.

// Who a score out of 5 comes from, in the order (and colour) charts show them.
export type Rater = 'manager' | 'self' | 'peers'
export const RATERS: { key: Rater; label: string }[] = [
  { key: 'manager', label: 'Manager' },
  { key: 'self', label: 'Self' },
  { key: 'peers', label: 'Peers' },
]

// Data colours, told apart by colour-blind readers in both themes and beside
// the theme's indigo, which is the manager's.
export const RATER_COLORS: Record<'light' | 'dark', Record<Exclude<Rater, 'manager'>, string>> = {
  light: { self: '#f47230', peers: '#00b894' },
  dark: { self: '#e76624', peers: '#00a888' },
}

export type Scores = Record<Rater, number | null>

const mean = (values: (number | null)[]) => {
  const known = values.filter((v): v is number => v != null)
  return known.length ? known.reduce((a, b) => a + b, 0) / known.length : null
}

export const quarterKey = ({ year, quarter }: { year: number; quarter: number }) =>
  `${year}-${String(quarter * 3 - 2).padStart(2, '0')}-01`

// One peer's ratings of someone in a quarter, without who gave them.
export type PeerRatings = { year: number; quarter: number; answers: { rating: number | null }[] }

/**
 * HR's view of the peer reviews of someone, as the ratings their subject gets
 * to see: submitted ones of closed cycles (peersByQuarter wants enough of them).
 */
export const closedPeerRatings = (rows: (AssignmentWithCycle & AssignmentWithAnswers)[]): PeerRatings[] =>
  rows.flatMap((a) =>
    a.submitted_at && a.cycle?.status === 'closed'
      ? [{ year: a.cycle.year, quarter: a.cycle.quarter, answers: a.answers }]
      : [],
  )

// The average peer rating per quarter, for quarters with enough responses to show.
export function peersByQuarter(peers: PeerRatings[]) {
  const quarters = new Map<string, PeerRatings[]>()
  for (const p of peers) quarters.set(quarterKey(p), [...(quarters.get(quarterKey(p)) ?? []), p])
  return new Map(
    [...quarters]
      .filter(([, responses]) => responses.length >= MIN_RESPONSES)
      .map(([q, responses]) => [q, mean(responses.flatMap((r) => r.answers.map((a) => a.rating)))]),
  )
}

export type ScoreSources = {
  reviews: Pick<ReviewWithLines, 'period' | 'status' | 'kpis'>[]
  selfReviews: Pick<SelfReviewWithLines, 'period' | 'status' | 'kpis'>[]
  peers: PeerRatings[]
}

export type TrendPoint = { period: string } & Scores
export type TrendStep = 'month' | 'quarter'
// How far back the trend goes: a year of months, two of quarters.
const SLOTS: Record<TrendStep, number> = { month: 12, quarter: 8 }

/**
 * The scores out of 5 over time, oldest first, one point per month or quarter
 * from the first scored to the last (those in between with none are null). A
 * quarter averages its months. Peer reviews are quarterly, so months have none.
 */
export function scoreTrend({ reviews, selfReviews, peers }: ScoreSources, step: TrendStep): TrendPoint[] {
  const slotOf = (period: string) => (step === 'month' ? period : quarterStart(period))
  const collect = (rows: ScoreSources['reviews']) => {
    const slots = new Map<string, number[]>()
    for (const r of rows) {
      const score = r.status === 'submitted' ? overallScore(r.kpis) : null
      if (score != null) slots.set(slotOf(r.period), [...(slots.get(slotOf(r.period)) ?? []), score])
    }
    return slots
  }
  const manager = collect(reviews)
  const self = collect(selfReviews)
  const peer = step === 'quarter' ? peersByQuarter(peers) : new Map<string, number | null>()

  const scored = [...new Set([...manager.keys(), ...self.keys(), ...peer.keys()])].sort()
  if (!scored.length) return []
  const months = step === 'month' ? 1 : 3
  const last = scored.at(-1)!
  const earliest = addMonths(last, -(SLOTS[step] - 1) * months)
  const points: TrendPoint[] = []
  for (let p = scored[0] > earliest ? scored[0] : earliest; p <= last; p = addMonths(p, months))
    points.push({ period: p, manager: mean(manager.get(p) ?? []), self: mean(self.get(p) ?? []), peers: peer.get(p) ?? null })
  return points
}

export type FeedbackSources = {
  reviews: ReviewWithLines[]
  selfReviews: SelfReviewWithLines[]
  peers: MyPeerFeedback[]
  hr: HrFeedback[]
  toManager: FeedbackWithAnswers[]
}

export type FeedbackQuarter = FeedbackSources & {
  quarter: string
  scores: Scores
  expectations: ReturnType<typeof expectationsMet>
  goal: { text: string; progress: number | null } | null
  // Whether there is anything besides a goal.
  hasFeedback: boolean
  // Whether something in it waits for the employee to acknowledge.
  unread: boolean
}

/**
 * Everything written about (and by) someone, under the quarter it belongs to,
 * newest quarter first, and newest first within each. Feedback from HR goes by
 * the day it was sent. A quarter whose goal is set shows before anything else
 * is in.
 */
export function feedbackByQuarter({ reviews, selfReviews, peers, hr, toManager }: FeedbackSources): FeedbackQuarter[] {
  const newest = <T extends { period: string }>(rows: T[]) => [...rows].sort((a, b) => b.period.localeCompare(a.period))
  const submitted = newest(reviews.filter((r) => r.status === 'submitted'))
  const rated = newest(selfReviews.filter((s) => s.status === 'submitted'))
  const given = newest(toManager.filter((f) => f.submitted_at))
  const sent = [...hr].sort((a, b) => b.created_at.localeCompare(a.created_at))
  const sentIn = (f: HrFeedback) => quarterStart(isoDate(new Date(f.created_at)))

  const quarters = new Set([
    ...[...submitted, ...rated, ...given].map((r) => quarterStart(r.period)),
    ...submitted.filter((r) => r.goal_set).map((r) => goalQuarterOf(r.period)),
    ...peers.map(quarterKey),
    ...sent.map(sentIn),
  ])
  const peerScores = peersByQuarter(peers)

  return [...quarters]
    .sort((a, b) => b.localeCompare(a))
    .map((quarter) => {
      const within = <T extends { period: string }>(rows: T[]) => rows.filter((r) => quarterStart(r.period) === quarter)
      const q = {
        reviews: within(submitted),
        selfReviews: within(rated),
        peers: peers.filter((p) => quarterKey(p) === quarter),
        hr: sent.filter((f) => sentIn(f) === quarter),
        toManager: within(given),
      }
      const goal =
        submitted.find((r) => r.goal_set && goalQuarterOf(r.period) === quarter)?.goal_set ??
        q.reviews.find((r) => r.goal_rated)?.goal_rated
      return {
        ...q,
        quarter,
        scores: {
          manager: mean(q.reviews.map((r) => overallScore(r.kpis))),
          self: mean(q.selfReviews.map((s) => overallScore(s.kpis))),
          peers: peerScores.get(quarter) ?? null,
        },
        expectations: expectationsMet(q.reviews.flatMap((r) => r.expectations)),
        goal: goal
          ? { text: goal, progress: q.reviews.find((r) => r.goal_progress != null)?.goal_progress ?? null }
          : null,
        hasFeedback: Object.values(q).some((rows) => rows.length > 0),
        unread: q.reviews.some((r) => !r.acknowledged_at) || q.hr.some((f) => !f.acknowledged_at),
      }
    })
}
