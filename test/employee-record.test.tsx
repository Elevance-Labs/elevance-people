// The employee record as one window on a person: the overview, and a tab for
// each area. What each reads (that person's rows only), what it shows, and
// what it leaves out of the viewer's own record.
import { setupDom, reporter, text, button, click, choose, dialog, row, field, type, valueOf, waitFor, freezeToday } from './setup'
setupDom()

const { mountApp, location } = await import('./app')
const { reset, signInAs, captured, failNext, table, PEOPLE, TODAY } = await import('./mockSupabase')
freezeToday(TODAY)

const { check, done } = reporter()

const tabs = () => [...document.querySelectorAll('[role="tab"]')]
const tab = (label: string) => tabs().find((t) => t.textContent === label)
const labelled = (label: string) => document.querySelector<HTMLElement>(`main [aria-label="${label}"]`)
const has = (label: string, ...parts: string[]) => parts.every((p) => labelled(label)?.textContent?.includes(p))
const linksTo = (href: string, root: ParentNode | null = document.querySelector('main')) =>
  !!root?.querySelector(`a[href$="${href}"]`)
// Every read of these tables since the last reset was narrowed to one person.
const readsOnly = (name: string, column: string, id: string) => {
  const reads = captured.selects.filter((s) => s.table === name)
  return reads.length > 0 && reads.every((s) => s.filters.some(([c, op, v]) => c === column && op === 'eq' && v === id))
}

// ============================== overview ==============================

reset()
signInAs(PEOPLE.hr)
await mountApp('/employees/e-sara')
check('the record opens on the overview', tab('Overview')?.getAttribute('aria-selected') === 'true' && location.search === '')
check('…with a tab per area', tabs().map((t) => t.textContent).join() ===
  'Overview,Details,Documents,Leaves,Salary,Performance,Equipment,Reimbursements', tabs().map((t) => t.textContent).join())
check('it shows their manager', has('Manager', 'Amna Khan'), labelled('Manager')?.textContent)
check('…how long they have been here', has('Time with the company', '2 years, 4 months', 'Jan 15, 2024'),
  labelled('Time with the company')?.textContent)
check('…leave left this year, over the types with a quota', has('Leave left in 2026', '14 days', 'Annual 7 · Sick 7'),
  labelled('Leave left in 2026')?.textContent)
check('…the salary in force, not the one in review', has('Current salary', '115,000', 'June 2026'), labelled('Current salary')?.textContent)
check('…the latest submitted review', has('Latest review', '2.4 / 5', 'April 2026'), labelled('Latest review')?.textContent)
check('…what they have and asked for', has('Equipment', '2 items', 'Laptop', 'Mouse', '1 requested'), labelled('Equipment')?.textContent)
check('…and claims still to be paid', has('Open claims', 'Open claims2', '5,700'), labelled('Open claims')?.textContent)
check('it reads only their rows',
  readsOnly('leaves', 'employee_id', 'e-sara') && readsOnly('salary_revisions', 'employee_id', 'e-sara') &&
    readsOnly('performance_reviews', 'employee_id', 'e-sara') && readsOnly('reimbursements', 'employee_id', 'e-sara'),
  JSON.stringify(captured.selects.map((s) => [s.table, s.filters])))

const attention = () => labelled('Needs attention')
check('leave waiting for approval needs attention', attention()?.textContent?.split('Leave waiting for approval').length === 3 &&
  has('Needs attention', 'Annual, Jun 15, 2026') &&
  linksTo('/leaves/requests', attention()), attention()?.textContent)
check('…so does the appraisal in review', has('Needs attention', 'Appraisal in review', 'From September 2026') &&
  linksTo('/appraisals?status=review', attention()))
check('…and the overdue onboarding, and the offboarding', has('Needs attention', 'Onboarding is overdue', 'Offboarding in progress') &&
  linksTo('/hr/onboarding/ob-sara', attention()) && linksTo('/hr/offboarding/off-sara', attention()))
check('last month’s review isn’t overdue on its due date', !attention()?.textContent?.includes('review is overdue'))

await click(labelled('Equipment')?.querySelector('a'))
check('a card opens its tab', location.pathname === '/employees/e-sara' && location.search === '?tab=equipment', location.search)

reset()
signInAs(PEOPLE.hr)
table('performance_reviews').push({ ...table('performance_reviews')[0], id: 'r-feb', period: '2026-02-01', due_date: '2026-03-10', status: 'draft' })
await mountApp('/employees/e-sara')
check('a draft review past its due date needs attention', has('Needs attention', 'February 2026 review is overdue', 'Still a draft') &&
  linksTo('/performance/reviews/r-feb', attention()), attention()?.textContent)

reset()
signInAs(PEOPLE.hr)
await mountApp('/employees/e-omar')
check('someone with nothing open needs nothing', has('Needs attention', 'Nothing right now.'), attention()?.textContent)
check('…and someone gone with no date of separation has no running time', has('Time with the company', 'No longer here'))
check('…nor anyone to report to', has('Manager', 'Not in the org chart'))

reset()
signInAs(PEOPLE.hr)
failNext('equipment.select', { message: 'Equipment is unavailable' })
await mountApp('/employees/e-sara')
check('if something can’t be read, it says so rather than showing it as none',
  text().includes('Equipment is unavailable') && !labelled('Equipment'))

// ============================== details keep unsaved edits ==============================

reset()
signInAs(PEOPLE.hr)
await mountApp('/employees/e-sara?tab=details')
await type('Phone number', '0300 7654321')
await click(tab('Leaves'))
await click(tab('Details'))
check('an unsaved edit survives a look at another tab', valueOf('Phone number') === '0300 7654321', valueOf('Phone number'))

// ============================== leaves ==============================

reset()
signInAs(PEOPLE.hr)
await mountApp('/employees/e-sara?tab=leaves')
check('leaves lists the year’s, with who it waits for',
  !!row('Family wedding')?.textContent?.includes('Waiting for Amna Khan') && !!row('Concert') && !row('Last year trip'))
check('…and only theirs', !row('Dentist') && readsOnly('leaves', 'employee_id', 'e-sara'))
check('…to read: nothing to approve or cancel here', !button('Approve') && !button('Reject') && !button('Cancel') &&
  linksTo('/leaves/requests'))
check('…asking for their balance', captured.rpcs.some((r) => r.name === 'leave_balances' &&
  JSON.stringify(r.args) === JSON.stringify({ p_employee_id: 'e-sara', p_year: 2026 })))
await choose('Year', '2025')
check('another year shows that year’s', !!row('Last year trip') && !row('Family wedding'))

// ============================== salary ==============================

reset()
signInAs(PEOPLE.hr)
await mountApp('/employees/e-sara?tab=salary')
check('salary shows the one in force', has('Current salary', '115,000', 'June 2026'), labelled('Current salary')?.textContent)
check('…the open appraisal, linking to it', text().includes('Appraisal from September 2026: PKR 130,000 (+13%) · In review') &&
  linksTo('/appraisals?status=review'))
check('…the history, without what is still in review', has('Salary history', 'June 2026', '+21.1%', 'January 2026') &&
  !labelled('Salary history')?.textContent?.includes('September 2026'), labelled('Salary history')?.textContent)
const april = () => [...(labelled('Payroll')?.querySelectorAll('tbody tr') ?? [])].find((r) => r.textContent?.includes('April 2026'))
check('…and their line on each payroll, newest first, with what came off',
  labelled('Payroll')?.querySelector('tbody tr')?.textContent?.includes('May 2026') &&
    !!april()?.textContent?.includes('117,000') && !!april()?.textContent?.includes('4,000') && !!april()?.textContent?.includes('113,000'),
  labelled('Payroll')?.textContent)
check('…linking to that payroll', linksTo('/finance/payroll/pr-apr'))
check('…theirs only', readsOnly('payroll_items', 'employee_id', 'e-sara') && readsOnly('salary_revisions', 'employee_id', 'e-sara'))

// ============================== performance ==============================

reset()
signInAs(PEOPLE.hr)
await mountApp('/employees/e-sara?tab=performance')
await waitFor(() => text().includes('Thanks for covering the release.'))
check('performance shows the report and reviews', text().includes('Overall, April 2026') && linksTo('/performance/reviews/r-apr'))
check('…feedback from HR, which can be written here', has('Feedback from HR', 'Thanks for covering the release.') && !!button('Write feedback'))
check('…peer reviews with who wrote them', has('Peer reviews', 'Q1 2026', '2 of 2 submitted', 'Amna Khan (4): Great pairing',
  'Bilal Ahmed (4): Clear standups', 'Always helpful in code reviews.'), labelled('Peer reviews')?.textContent)
check('…and their feedback on their manager', has('Feedback on their manager', 'February 2026, on Amna Khan', '4.0 / 5') &&
  linksTo('/performance/manager-feedback/mf-q1'), labelled('Feedback on their manager')?.textContent)
check('…with none from reports for someone who manages nobody', !labelled('Feedback from their reports'))

reset()
signInAs(PEOPLE.hr)
await mountApp('/employees/e-amna?tab=performance')
check('a manager’s record has what their reports wrote', has('Feedback from their reports', 'February 2026, from Sara Iqbal', 'Clear priorities'),
  labelled('Feedback from their reports')?.textContent)

reset()
signInAs(PEOPLE.hr)
table('manager_feedback').push({ ...table('manager_feedback')[0], id: 'mf-draft', period: '2026-05-01', body: 'Half written', submitted_at: null })
await mountApp('/employees/e-sara?tab=performance')
check('feedback not yet submitted isn’t shown', !text().includes('Half written') && has('Feedback on their manager', 'February 2026'))

reset()
signInAs(PEOPLE.companyAdmin)
await mountApp('/employees/e-sara?tab=performance')
check('their own manager is told feedback about them isn’t shown', has('Feedback on their manager', 'What they write about you isn’t shown to you.'))

// ============================== equipment ==============================

reset()
signInAs(PEOPLE.hr)
await mountApp('/employees/e-sara?tab=equipment')
check('equipment lists what they have, linking to it', has('Has now', 'Laptop', 'LT-0042', 'Mouse') && linksTo('/operations/equipment/eq-laptop'))
check('…and what they asked for', has('Requested', 'Standing desk') && !labelled('Has now')?.textContent?.includes('Standing desk'))
check('…with nothing they had before', !labelled('Had before'))
await mountApp('/employees/e-bilal?tab=equipment')
check('someone who handed theirs on has it under before', has('Has now', 'Nothing assigned to them.') &&
  has('Had before', 'Laptop', 'LT-0042', 'Jan 10, 2026'), text().slice(0, 600))

// ============================== reimbursements ==============================

reset()
signInAs(PEOPLE.hr)
await mountApp('/employees/e-sara?tab=reimbursements')
check('reimbursements lists their claims', !!row('Client lunch') && !!row('Conference ticket') && !row('Team offsite snacks'))
check('…whether they may claim, and what was paid', text().includes('Can’t claim reimbursements themselves') && text().includes('15,000 paid out'))
await click(row('Client lunch'))
check('a claim opens with its actions', !!dialog()?.textContent?.includes('Sara Iqbal’s claim') && !!button('Approve', dialog()!))
await click(button('Approve', dialog()!))
check('approving goes through reimbursement_move, and the list reloads',
  captured.rpcs.some((r) => r.name === 'reimbursement_move' && r.args?.p_reimbursement_id === 'rb-review' && r.args?.p_status === 'approved') &&
    (await waitFor(() => !dialog() && row('Client lunch')?.textContent?.includes('Approved'))), row('Client lunch')?.textContent)

// ============================== one's own record ==============================

reset()
signInAs(PEOPLE.hr)
await mountApp('/employees/e-bilal')
check('on their own record HR is not shown a salary, or an empty one', has('Current salary', 'In your profile'))
await click(tab('Salary'))
check('…the tab points to their profile instead', text().includes('You can’t see your own appraisals here.') &&
  linksTo('/profile?tab=salary') && !labelled('Salary history'))
check('…and their appraisals are never asked for', !captured.selects.some((s) => s.table === 'salary_revisions'))
await click(tab('Performance'))
check('…nor peer reviews or feedback about them', text().includes('aren’t shown here') && !labelled('Peer reviews') &&
  !captured.selects.some((s) => s.table === 'peer_review_assignments' && s.filters.some(([c]) => c === 'subject_id')) &&
  !captured.selects.some((s) => s.table === 'manager_feedback' && s.filters.some(([c]) => c === 'manager_id')))
check('…and they can’t send themselves feedback', !button('Write feedback'))

// ============================== who gets in ==============================

reset()
signInAs(PEOPLE.member)
await mountApp('/employees/e-sara?tab=salary')
check('a member can’t open a record, whatever the tab', location.pathname === '/dashboard' && !field('Full name'), location.pathname)

done()
