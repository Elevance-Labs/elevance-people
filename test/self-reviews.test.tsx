// Employees' self-ratings at the monthly 1:1: the to-do and the 1:1 card,
// starting, saving and submitting one, a review staying closed to the employee
// until they have rated themselves, what the manager is told before and after
// both are in, and the two side by side. The database decides who reads what
// (RLS, self_review_* RPCs), which the mock doesn't enforce; these checks prove
// the app asks for the right things and says where each side stands.
import { setupDom, reporter, text, button, click, type, choose, dialog, row, waitFor, freezeToday } from './setup'
setupDom()
// December's 1:1s are held in January; the 10th has passed.
freezeToday('2027-01-21')

const { mountApp, location } = await import('./app')
const { reset, signInAs, captured, failNext, table, PEOPLE } = await import('./mockSupabase')
const self = await import('../src/lib/selfReviews')

const { check, done } = reporter()

const rpcArgs = (name: string) => captured.rpcs.filter((r) => r.name === name).map((r) => JSON.stringify(r.args))
const section = (name: string, root: ParentNode = document) => root.querySelector<HTMLElement>(`section[aria-label="${name}"]`)
const card = () => section('Your 1:1')
const updatesOf = (t: string) => captured.updates.filter((u) => u.table === t)
const DEC = '2026-12-01'

// Amna's reviews of Sara: September's set the Q4 goal; `status` is December's.
function reviews(status?: 'draft' | 'submitted') {
  const base = {
    employee_id: 'e-sara', evaluation: 'Manager words', feedback: 'F', goal_set: null, goal_rated: null, goal_progress: null,
    created_by: 'e-amna', created_at: '2027-01-02T09:00:00Z', updated_at: '2027-01-02T09:00:00Z', submitted_by: null,
    submitted_at: null, late: false, acknowledged_at: null,
  }
  table('performance_reviews').push({
    ...base, id: 'r-sep', period: '2026-09-01', due_date: '2026-10-10', status: 'submitted', goal_set: 'Launch billing',
    submitted_by: 'e-amna', submitted_at: '2026-10-05T09:00:00Z', acknowledged_at: '2026-10-06T09:00:00Z',
  })
  if (!status) return
  table('performance_reviews').push({
    ...base, id: 'r-dec', period: DEC, due_date: '2027-01-10', status, goal_progress: 6, goal_rated: 'Launch billing',
    ...(status === 'submitted' && { submitted_by: 'e-amna', submitted_at: '2027-01-08T09:00:00Z' }),
  })
  table('performance_review_kpis').push(
    { id: 'nk-1', review_id: 'r-dec', kpi_id: 'k-1', name: 'Code review turnaround', description: null, target: null, weight: 40, sort_order: 0, rating: 3, note: 'Okay' },
  )
  table('performance_review_expectations').push(
    { id: 'nx-1', review_id: 'r-dec', expectation_id: 'x-standup', title: 'Joins standup', sort_order: 0, met: true, note: null },
  )
}
function selfRating() {
  table('self_reviews').push({
    id: 's-dec', employee_id: 'e-sara', period: DEC, due_date: '2027-01-10', status: 'submitted', comments: 'Proud of billing.',
    goal_rated: 'Launch billing', goal_progress: 8, created_at: '2027-01-09T09:00:00Z', updated_at: '2027-01-09T09:00:00Z',
    submitted_at: '2027-01-09T09:00:00Z', late: false,
  })
  table('self_review_kpis').push(
    { id: 'sk-1', review_id: 's-dec', kpi_id: 'k-1', name: 'Code review turnaround', description: null, target: null, weight: 40, sort_order: 0, rating: 5, note: 'Same day' },
  )
  table('self_review_expectations').push(
    { id: 'sx-1', review_id: 's-dec', expectation_id: 'x-standup', title: 'Joins standup', sort_order: 0, met: false, note: null },
  )
}

// ============================== the rules, mirrored ==============================
check('self-ratings start with December 2026', self.hasSelfReview(DEC) && !self.hasSelfReview('2026-11-01'))
check('one stands as not submitted, overdue after the 10th, or submitted, late or not',
  self.selfReviewState({ due_date: '2027-01-10', submitted_at: null, late: null }, '2027-01-10') === 'not_started' &&
    self.selfReviewState({ due_date: '2027-01-10', submitted_at: null, late: null }, '2027-01-11') === 'overdue' &&
    self.selfReviewState({ due_date: '2027-01-10', submitted_at: 'x', late: false }, '2027-01-21') === 'submitted' &&
    self.selfReviewState({ due_date: '2027-01-10', submitted_at: 'x', late: true }, '2027-01-21') === 'submitted_late')

// ============================== before they start ==============================
// December 2026: November's 1:1 has no self-rating, and its review reads as before.
reset()
reviews('submitted')
Object.assign(table('performance_reviews').find((r) => r.id === 'r-dec')!, { period: '2026-11-01', due_date: '2026-12-10', submitted_at: '2026-12-08T09:00:00Z' })
signInAs(PEOPLE.member)
freezeToday('2026-12-21')
await mountApp('/performance')
check('before January 2027 the 1:1 asks for no self-rating, and the review can be read',
  await waitFor(() => !!card()) && card()!.textContent!.includes('Your November 2026 1:1') &&
    !card()!.textContent!.includes('self-rating') && !!button('Read', card()!) && !section('Earlier self-ratings'), card()?.textContent)
await mountApp('/dashboard')
check('…nor does the dashboard', await waitFor(() => text().includes('ready to read')) && !text().includes('Rate yourself'))
freezeToday('2027-01-21')

// ============================== the employee ==============================
reset()
reviews('submitted')
signInAs(PEOPLE.member) // Sara, who reports to Amna
await mountApp('/dashboard')
check('the dashboard asks for the self-rating, saying it opens the review, and that it is overdue',
  await waitFor(() => text().includes('Rate yourself for December 2026 to read your review.')) &&
    text().includes('Overdue · due Jan 10, 2027'), text().slice(0, 500))

await mountApp('/performance')
check('the 1:1 card has their self-rating, overdue',
  await waitFor(() => !!card()) && card()!.textContent!.includes('Your self-rating') && card()!.textContent!.includes('Overdue') &&
    card()!.textContent!.includes("You see each other's ratings once both are in."), card()?.textContent)
check('…and their review is in but can’t be read yet',
  card()!.textContent!.includes('You can read it once you have submitted your self-rating.') && !button('Read', card()!))
failNext('rpc.self_review_start', { message: 'You have no manager in the org chart to review you.' })
await click(button('Rate yourself', card()!))
check('a refusal to start is shown', text().includes('You have no manager in the org chart to review you.'))
await click(card()!.querySelector('[role="alert"] button'))
await click(button('Rate yourself', card()!))
check('starting goes through self_review_start for that month',
  rpcArgs('self_review_start').at(-1) === JSON.stringify({ p_period: DEC }), rpcArgs('self_review_start').join())
check('…and opens the form', await waitFor(() => location.pathname.startsWith('/performance/self/new-')), location.pathname)
const id = location.pathname.split('/').at(-1)!
check('it asks what the review asks: the KPIs, the expectations and the quarter’s goal',
  await waitFor(() => !!section('Code review turnaround')) && !!section('Escaped defects') && !!section('Joins standup') &&
    !!section('Updates tickets daily') && text().includes('Q4 2026 goal') && text().includes('Launch billing'), text().slice(0, 700))
check('…says neither sees the other’s first, and that it will be late, and shows nothing of the review',
  text().includes("Neither of you sees the other's ratings until you have both submitted") &&
    text().includes('it will be marked late') && !text().includes('Manager words'))

await click(button('Submit self-rating'))
check('an empty one lists what is missing, without asking the database',
  text().includes('Rate every KPI.') && text().includes('Mark every expectation met or not met.') &&
    text().includes('Rate progress on the goal out of 10.') && !dialog() && !rpcArgs('self_review_submit').length)
await click(button('5', section('Code review turnaround')!))
await click(button('2', section('Escaped defects')!))
check('a low rating needs no note', !section('Escaped defects')!.textContent!.includes('Needed for'))
await click(button('Met', section('Joins standup')!))
await click(button('Not met', section('Updates tickets daily')!))
await choose('Progress', '8 / 10')
await type('Your comments', 'Proud of billing.')
await click(button('Save draft'))
check('saving writes the comments and progress, each rating and each expectation, and only to the self-rating',
  JSON.stringify(updatesOf('self_reviews')) === JSON.stringify([{
    table: 'self_reviews', values: { comments: 'Proud of billing.', goal_progress: 8 }, filters: [['id', 'eq', id]],
  }]) &&
    updatesOf('self_review_kpis').map((u) => JSON.stringify(u.values)).join() ===
      [{ rating: 5, note: null }, { rating: 2, note: null }].map((v) => JSON.stringify(v)).join() &&
    updatesOf('self_review_expectations').map((u) => JSON.stringify(u.values)).join() ===
      [{ met: true, note: null }, { met: false, note: null }].map((v) => JSON.stringify(v)).join() &&
    captured.updates.every((u) => u.table.startsWith('self_')), JSON.stringify(captured.updates))
await click(button('Submit self-rating'))
check('submitting asks first, saying it is final and who reads it',
  !!dialog() && dialog()!.textContent!.includes("Once submitted it can't be changed") &&
    dialog()!.textContent!.includes('your manager can once they have submitted their review'), dialog()?.textContent)
await click(button('Submit', dialog()!))
check('…then goes through self_review_submit', rpcArgs('self_review_submit').join() === JSON.stringify({ p_review_id: id }))
check('it turns read-only, late, with the review now open beside it',
  await waitFor(() => text().includes('after the due date')) && !button('Save draft') && !button('Submit self-rating') &&
    text().includes('Compare with the review'), text().slice(0, 500))

await mountApp('/performance')
check('the card then lets them read the review', await waitFor(() => !!card()?.textContent?.includes('Ready to read.')) &&
  !!button('Read', card()!) && !!button('View', card()!), card()?.textContent)
check('…and has the self-rating under its quarter', await waitFor(() =>
  !!section('Your self-ratings', section('Q4 2026 feedback') ?? undefined)?.textContent?.includes('December 2026') &&
    !!section('Your self-ratings')?.textContent?.includes('Proud of billing.')), section('By quarter')?.textContent)
await mountApp('/performance/reviews/r-dec')
check('the review shows their own ratings beside the manager’s',
  await waitFor(() => !!section('Code review turnaround')) &&
    section('Code review turnaround')!.textContent!.includes('Your self-rating: 5 / 5') &&
    section('Joins standup')!.textContent!.includes('Your self-rating: Met') &&
    text().includes('Your self-rating: 8 / 10') && text().includes('Proud of billing.'), text().slice(0, 900))
await mountApp('/dashboard')
check('…and the dashboard stops asking', await waitFor(() => text().includes('2 reviews are ready to read.')) &&
  !text().includes('Rate yourself for'))

// An earlier month left undone stays reachable.
reset()
reviews('submitted')
signInAs(PEOPLE.member)
freezeToday('2027-02-05')
await mountApp('/performance')
const earlier = () => section('Earlier self-ratings')
check('a month left behind can still be rated, and says its review is waiting',
  await waitFor(() => !!earlier()) && earlier()!.textContent!.includes('December 2026') &&
    earlier()!.textContent!.includes('Your review is in.') && card()!.textContent!.includes('Your January 2027 1:1'), earlier()?.textContent)
await click(button('Rate yourself', earlier()!))
check('…for that month', rpcArgs('self_review_start').at(-1) === JSON.stringify({ p_period: DEC }))
freezeToday('2027-01-21')

// ============================== the manager ==============================
reset()
reviews('draft')
signInAs(PEOPLE.companyAdmin) // Amna, Sara's manager
await mountApp('/performance?tab=team')
check('My team says who hasn’t rated themselves', await waitFor(() => !!row('Sara Iqbal')) &&
  row('Sara Iqbal')!.textContent!.includes('Overdue') && text().includes('Self-rating'), row('Sara Iqbal')?.textContent)
await choose('Month reviewed', 'November 2026')
check('…but not for months before self-ratings', await waitFor(() => !text().includes('Self-rating')))
await mountApp('/performance/reviews/r-dec')
check('the draft says neither sees the other’s until both are in',
  await waitFor(() => text().includes("neither of you sees the other's ratings until you have both submitted")) &&
    !text().includes('Self-rating:'))

reset()
reviews('submitted')
signInAs(PEOPLE.companyAdmin)
await mountApp('/performance/reviews/r-dec')
check('once submitted, the manager is told the employee hasn’t rated themselves',
  await waitFor(() => text().includes("Sara Iqbal hasn't submitted their self-rating yet.")))

reset()
reviews('submitted')
selfRating()
signInAs(PEOPLE.companyAdmin)
await mountApp('/performance/reviews/r-dec')
check('with both in, the manager compares them line by line',
  await waitFor(() => !!section('Code review turnaround')) &&
    section('Code review turnaround')!.textContent!.includes('Self-rating: 5 / 5Same day') &&
    section('Joins standup')!.textContent!.includes('Self-rating: Not met') && text().includes('Self-rating: 8 / 10') &&
    section("Sara Iqbal's comments")!.textContent!.includes('Proud of billing.') && !text().includes("hasn't submitted"), text().slice(0, 900))
const asked = captured.selects.filter((s) => s.table === 'self_reviews').at(-1)
check('…asking only for that month’s submitted one', JSON.stringify(asked?.filters) ===
  JSON.stringify([['employee_id', 'eq', 'e-sara'], ['period', 'eq', DEC], ['status', 'eq', 'submitted']]), JSON.stringify(asked))

// ============================== HR ==============================
signInAs(PEOPLE.hr)
await mountApp('/performance?tab=people')
check('HR sees who has rated themselves', await waitFor(() => !!row('Sara Iqbal')) &&
  (row('Sara Iqbal')!.textContent!.match(/Submitted/g) ?? []).length === 2, row('Sara Iqbal')?.textContent)
await mountApp('/performance/people/e-sara')
check('…and a person’s self-ratings on their page',
  await waitFor(() => !!section('Self-ratings')?.textContent?.includes('December 2026Overall 5.0 / 5')), section('Self-ratings')?.textContent)
check('self-ratings never count towards the scores', text().includes('Overall, December 2026') && text().includes('3.0 / 5'))
await click(section('Self-ratings')!.querySelector('a'))
check('one opens read-only', await waitFor(() => text().includes("Sara Iqbal's December 2026 self-rating")) &&
  !button('Save draft') && !button('Submit self-rating'), text().slice(0, 300))

done()
