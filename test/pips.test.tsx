// Performance improvement plans: HR being told who might need one, writing and
// starting one; the employee's banner, plan and acknowledgement; the manager's
// check-ins; HR closing it (passed, extended, failed); the history; and low
// peer reviews. The database decides who may do what (pip_* RPCs, RLS), which
// the mock mostly doesn't enforce; these checks prove what the app offers and
// sends.
import {
  setupDom, reporter, text, button, buttons, click, type, choose, dialog, row, field, options, waitFor, freezeToday, settle, valueOf,
} from './setup'
setupDom()
freezeToday('2026-06-10')

const { mountApp, location } = await import('./app')
const { reset, signInAs, captured, failNext, table, PEOPLE, FINANCE } = await import('./mockSupabase')
const pips = await import('../src/lib/pips')
const { pipTodos } = await import('../src/lib/todos')
const { lowPeerScores } = await import('../src/lib/peerReviews')

const { check, done } = reporter()

const rpcArgs = (name: string) => captured.rpcs.filter((r) => r.name === name).map((r) => JSON.stringify(r.args))
const section = (name: string, root: ParentNode = document) => root.querySelector<HTMLElement>(`section[aria-label="${name}"]`)
const todo = (key: string) => document.querySelector<HTMLElement>(`[data-todo="${key}"]`)
const banner = () => document.querySelector<HTMLElement>('main [aria-label="Performance improvement plan"].MuiAlert-root')
const has = (el: Element | null | undefined, ...parts: string[]) => !!el && parts.every((p) => el.textContent!.includes(p))

// Sara's plan (she reports to Amna), weekly, June 1 to 29; check-ins due June 8, 15, 22, 29.
const DUE = ['2026-06-08', '2026-06-15', '2026-06-22', '2026-06-29']
function plan(extra: Record<string, unknown> = {}, ratings: number[][] = []) {
  table('pips').push({
    id: 'p-sara', employee_id: 'e-sara', status: 'active', reason: 'Work is often late.', start_date: '2026-06-01', end_date: '2026-06-29',
    check_in_weeks: 1, created_by: 'e-bilal', created_at: '2026-05-30T09:00:00Z', started_by: 'e-bilal', started_at: '2026-06-01T09:00:00Z',
    acknowledged_at: null, employee_comment: null, evaluation: null, outcome: null, last_working_day: null, cancel_reason: null,
    closed_by: null, closed_at: null, ...extra,
  })
  table('pip_areas').push(
    { id: 'a-2', pip_id: 'p-sara', title: 'Communication', target: 'A daily update', sort_order: 1 },
    { id: 'a-1', pip_id: 'p-sara', title: 'Missing deadlines', target: '90% on time', sort_order: 0 },
  )
  DUE.forEach((due_date, i) => {
    const r = ratings[i]
    table('pip_check_ins').push({
      id: `c-${i + 1}`, pip_id: 'p-sara', due_date, feedback: r ? `Week ${i + 1}` : null, submitted_by: r ? 'e-amna' : null,
      submitted_at: r ? `${due_date}T09:00:00Z` : null, late: false,
    })
    r?.forEach((rating, j) => table('pip_check_in_ratings').push({
      id: `cr-${i}-${j}`, check_in_id: `c-${i + 1}`, area_id: `a-${j + 1}`, rating, note: rating <= 2 ? 'Still slow' : null,
    }))
  })
}

// ============================== the rules, mirrored ==============================
check('check-ins fall every week, and on the end date instead of one just before it',
  pips.checkInDates('2027-01-01', '2027-01-31', 1).join() === '2027-01-08,2027-01-15,2027-01-22,2027-01-31')
check('…or every two', pips.checkInDates('2027-01-01', '2027-01-31', 2).join() === '2027-01-15,2027-01-31')
check('…ending exactly on the end date when it is a whole number of weeks',
  pips.checkInDates('2027-01-01', '2027-01-29', 2).join() === '2027-01-15,2027-01-29')
reset()
plan({}, [[1, 3], [2, 3], [3, 2], [4, 2]])
const built = () => {
  const p = table('pips')[0]
  return pips.sortPip({
    ...p, areas: table('pip_areas'), extensions: [],
    check_ins: table('pip_check_ins').map((c) => ({ ...c, ratings: table('pip_check_in_ratings').filter((r) => r.check_in_id === c.id) })),
  } as never)
}
const scores = pips.pipScores(built())
check('two areas with the same average are told apart by their latest rating',
  scores.areas.map((a) => `${a.title} ${a.average} ${a.latest}`).join() === 'Missing deadlines 2.5 4,Communication 2.5 2' && scores.score === 2.5,
  JSON.stringify(scores))
reset()
plan({}, [[3, 3]])
check('a check-in opens the day after the one before was due, and can be late',
  (['2026-06-08', '2026-06-09', '2026-06-15', '2026-06-16'] as const).map((d) => pips.checkInState(built(), built().check_ins[1], d)).join() ===
    'upcoming,open,open,overdue')
check('…and one left when the plan closed was missed',
  pips.checkInState({ ...built(), status: 'passed' }, built().check_ins[1], '2026-07-01') === 'missed')
check('a plan closes from a week before its end', !pips.canClose({ status: 'active', end_date: '2026-06-29' }, '2026-06-21') &&
  pips.canClose({ status: 'active', end_date: '2026-06-29' }, '2026-06-22') && !pips.canClose({ status: 'draft', end_date: '2026-06-29' }, '2026-06-29'))

const viewer = (id: string, isHr: boolean) => ({ id, isHr, isFinance: false, isCompanyAdmin: false, canManagePayroll: isHr, departmentId: null })
const todosOn = (today: string, who: ReturnType<typeof viewer>, managerId: string | null = 'e-amna', submitted = 0) =>
  pipTodos([{ id: 'p', employee_id: 'e-sara', status: 'active', start_date: '2026-06-01', end_date: '2026-06-29', acknowledged_at: null,
    check_ins: DUE.map((due_date, i) => ({ due_date, submitted_at: i < submitted ? 'x' : null })) }], [],
  { nameOf: () => 'Sara', managerOf: () => managerId }, who, today).map((t) => t.key).join()
check('a check-in is nudged from two days before, to the manager',
  todosOn('2026-06-05', viewer('e-amna', false)) === '' && todosOn('2026-06-06', viewer('e-amna', false)) === 'pip-p-check-in')
check('…to HR only once overdue, or when there is no manager',
  todosOn('2026-06-08', viewer('e-bilal', true)) === '' && todosOn('2026-06-09', viewer('e-bilal', true)) === 'pip-p-check-in' &&
    todosOn('2026-06-08', viewer('e-bilal', true), null) === 'pip-p-check-in')
check('…and closing it to HR alone, from a week before the end',
  todosOn('2026-06-22', viewer('e-bilal', true), 'e-amna', 4) === 'pip-p-close' && todosOn('2026-06-22', viewer('e-amna', false), 'e-amna', 4) === '')
check('low peer reviews: below 3 on average, with at least two responses',
  JSON.stringify([...lowPeerScores([
    { subject_id: 'a', submitted_at: 'x', answers: [{ rating: 2 }, { rating: 3 }] }, { subject_id: 'a', submitted_at: 'x', answers: [{ rating: 3 }] },
    { subject_id: 'b', submitted_at: 'x', answers: [{ rating: 1 }] }, { subject_id: 'b', submitted_at: null, answers: [{ rating: 1 }] },
    { subject_id: 'c', submitted_at: 'x', answers: [{ rating: 3 }] }, { subject_id: 'c', submitted_at: 'x', answers: [{ rating: 3 }] },
  ]).keys()]) === '["a"]')

// ============================== HR: suggested, written, started ==============================
reset()
table('pip_suggestions').push({ employee_id: 'e-sara', full_name: 'Sara Iqbal', score: 2.2, review_id: 'r-apr' })
signInAs(PEOPLE.hr) // Bilal
await mountApp('/dashboard')
check('the dashboard suggests a PIP to HR for a score below 50%',
  await waitFor(() => !!todo('pip-suggested-e-sara')) && has(todo('pip-suggested-e-sara'), 'Sara Iqbal scored 44% over their last two reviews. Consider a PIP.'),
  todo('pip-suggested-e-sara')?.textContent)
check('…leading to the PIPs tab', todo('pip-suggested-e-sara')!.querySelector('a')!.getAttribute('href')!.endsWith('/performance?tab=pips'))
check('someone not on a plan has no banner', !banner())
await mountApp('/performance?tab=pips')
check('the tab lists who is suggested, with their score', await waitFor(() => !!section('Suggested')) &&
  has(section('Suggested'), 'Sara Iqbal', '44% · 2.2 / 5') && text().includes('Nobody is on a performance improvement plan.'), section('Suggested')?.textContent)
await click(button('Put on a PIP', section('Suggested')!))
check('Put on a PIP opens the form for them', await waitFor(() => location.pathname === '/performance/pips/new') && location.search === '?employee=e-sara' &&
  await waitFor(() => valueOf('Employee') === 'Sara Iqbal'), `${location.pathname}${location.search} ${valueOf('Employee')}`)
check('it offers what was rated low or not met in their last two reviews', await waitFor(() => has(
  document.querySelector('[aria-label="From their last two reviews"]'), 'Escaped defects', 'Joins standup')))
await click(button('Start plan'))
check('an empty form says what is missing and sends nothing',
  text().includes('Give the reason.') && text().includes('Give every area a name and a target.') && !dialog() && !rpcArgs('pip_save').length)
await type('Reason', ' Work is often late. ')
await click([...document.querySelectorAll('[aria-label="From their last two reviews"] .MuiChip-root')].find((c) => c.textContent === 'Escaped defects'))
check('an idea fills the area', valueOf('Area', section('Area 1')!) === 'Escaped defects', valueOf('Area', section('Area 1')!))
await type('Target', 'No hotfixes', section('Area 1')!)
await type('End date', '2026-07-08')
await choose('Check-ins', 'Every two weeks')
check('it shows when the check-ins will be', text().includes('2 check-ins') && text().includes('Jun 24, 2026 · Jul 8, 2026'), text().slice(-600))
await type('Start date', '2026-06-01')
await click(button('Start plan'))
check('a plan can’t start in the past', text().includes('The start date has passed. Move it to today or later.') && !dialog())
await type('Start date', '2026-06-10')
await click(button('Start plan'))
check('starting asks first, saying who sees it and that it is then fixed', has(dialog(), 'Sara Iqbal sees it on their dashboard', "can't be changed after this"),
  dialog()?.textContent)
failNext('rpc.pip_start', { message: 'The start date has passed. Move it to today or later.' })
await click(button('Start', dialog()!))
check('a refusal to start is shown, with the draft saved', text().includes('The start date has passed.') && rpcArgs('pip_save').length === 1 &&
  location.pathname === '/performance/pips/new')
const saved = JSON.parse(rpcArgs('pip_save')[0])
check('saving sends everything at once, trimmed', rpcArgs('pip_save')[0] === JSON.stringify({
  p_pip_id: null, p_employee_id: 'e-sara', p_reason: 'Work is often late.', p_start_date: '2026-06-10', p_end_date: '2026-07-08',
  p_check_in_weeks: 2, p_areas: [{ title: 'Escaped defects', target: 'No hotfixes' }],
}), JSON.stringify(saved))
await waitFor(() => !dialog())
await click(button('Start plan'))
await click(button('Start', dialog()!))
check('a retry changes that draft rather than adding another', JSON.parse(rpcArgs('pip_save')[1]).p_pip_id !== null && table('pips').length === 1)
check('…and opens the started plan', await waitFor(() => text().includes("Sara Iqbal's performance improvement plan")) && text().includes('In progress') &&
  !!section('Check-in Jun 24, 2026') && !!section('Check-in Jul 8, 2026'), text().slice(0, 400))
check('…which can’t be closed yet', (button('Close plan') as HTMLButtonElement).disabled && text().includes('You can close or extend this plan from Jul 1, 2026.'))

// A draft, and a dismissal.
reset()
table('pip_suggestions').push({ employee_id: 'e-sara', full_name: 'Sara Iqbal', score: 2.2, review_id: 'r-apr' })
signInAs(PEOPLE.hr)
await mountApp('/performance?tab=pips')
await waitFor(() => !!section('Suggested'))
await click(button('Dismiss', section('Suggested')!))
check('a suggestion can be dismissed', rpcArgs('pip_suggestion_dismiss').join() === JSON.stringify({ p_employee_id: 'e-sara' }) && await waitFor(() => !section('Suggested')))
await click(button('New PIP'))
await waitFor(() => !!field('Employee'))
field('Employee')!.querySelector('input')!.dispatchEvent(new MouseEvent('mousedown', { bubbles: true, button: 0 }))
await settle()
const offered = options().map((o) => o.textContent)
check('anyone working here can be picked, never HR themselves or someone who left', offered.join() === 'Amna Khan,Sara Iqbal', offered.join())

reset()
plan({ status: 'draft', started_at: null, started_by: null })
signInAs(PEOPLE.hr)
await mountApp('/performance/pips/p-sara')
check('a draft opens as the form, areas in order', await waitFor(() => valueOf('Area', section('Area 1') ?? undefined) === 'Missing deadlines') &&
  valueOf('Area', section('Area 2')!) === 'Communication' && !field('Employee'))
await click(button('Remove area 2'))
await click(button('Save draft'))
check('…and saves back to itself', JSON.parse(rpcArgs('pip_save')[0]).p_pip_id === 'p-sara' && JSON.parse(rpcArgs('pip_save')[0]).p_areas.length === 1 &&
  text().includes('Draft saved.'))
await click(button('Delete draft'))
await click(button('Delete', dialog()!))
check('…or is deleted', captured.deletes.some((d) => d.table === 'pips' && JSON.stringify(d.filters) === '[["id","eq","p-sara"]]') &&
  await waitFor(() => location.search === '?tab=pips'))

// ============================== the employee ==============================
reset()
plan({ status: 'draft', started_at: null })
signInAs(PEOPLE.member) // Sara
await mountApp('/dashboard')
await waitFor(() => text().includes('To do'))
check('nothing tells the employee about a draft', !banner() && !text().includes('improvement plan'))

reset()
plan({}, [[2, 3]])
signInAs(PEOPLE.member)
await mountApp('/dashboard')
check('the dashboard tells the employee they are on a plan, until when', await waitFor(() => !!banner()) &&
  has(banner(), "You're on a performance improvement plan until Jun 29, 2026.", 'Read it and confirm'), banner()?.textContent)
check('…and asks them to acknowledge it, but not for check-ins', await waitFor(() => !!todo('pip-p-sara-read')) && !todo('pip-p-sara-check-in'))
await mountApp('/performance')
const mine = () => section('Performance improvement plan')
check('their performance shows its dates, reason and areas', await waitFor(() => !!mine()) &&
  has(mine(), 'Jun 1, 2026 – Jun 29, 2026', 'In progress', 'Work is often late.', 'Missing deadlines: 90% on time', 'Communication: A daily update'), mine()?.textContent)
check('…without offering to make one', !button('Put on a PIP') && !button('New PIP') && ![...document.querySelectorAll('[role="tab"]')].some((t) => t.textContent === 'PIPs'))
await click(button('View plan', mine()!))
check('the plan has each check-in and its ratings', await waitFor(() => text().includes('Your performance improvement plan')) &&
  has(section('Check-in Jun 8, 2026'), 'Submitted', 'Week 1', 'Missing deadlines: 2 · Needs improvement (Still slow)') &&
  has(section('Check-in Jun 15, 2026'), 'To do'), section('Check-ins')?.textContent)
check('…and nothing for them to fill in, close or cancel', !button('Fill in') && !button('Close plan') && !button('Cancel plan'))
await click(button('Acknowledge'))
await type('Comment', ' I need clearer briefs. ', dialog()!)
await click(button('I have read it', dialog()!))
check('acknowledging sends their comment', rpcArgs('pip_acknowledge').join() === JSON.stringify({ p_pip_id: 'p-sara', p_comment: 'I need clearer briefs.' }) &&
  await waitFor(() => has(section('Your acknowledgement'), 'Read on Jun 10, 2026.', 'I need clearer briefs.')) && !button('Acknowledge'))
await mountApp('/performance/pips/new')
check('a member can’t write a plan', await waitFor(() => location.pathname === '/performance') && !field('Reason'), location.pathname)

// ============================== the manager ==============================
// Hina, who isn't HR, manages Sara.
reset()
table('employees').push({ ...FINANCE })
table('org_chart_nodes').push({ employee_id: 'e-hina', manager_id: null })
table('org_chart_nodes').find((n) => n.employee_id === 'e-sara')!.manager_id = 'e-hina'
plan({ acknowledged_at: '2026-06-02T09:00:00Z' })
signInAs(FINANCE)
await mountApp('/dashboard')
check('the manager is asked for the overdue check-in, not to close it', await waitFor(() => !!todo('pip-p-sara-check-in')) &&
  has(todo('pip-p-sara-check-in'), 'Fill in Sara Iqbal’s PIP check-in.', 'Overdue · due Jun 8, 2026') && !todo('pip-p-sara-close') && !banner(), todo('pip-p-sara-check-in')?.textContent)
check('…without asking who is suggested', !rpcArgs('pip_suggestions').length)
await mountApp('/performance?tab=team')
check('My team marks who is on a plan, linking to it', await waitFor(() => !!row('Sara Iqbal')?.querySelector('a[href*="/performance/pips/p-sara"]')) &&
  has(row('Sara Iqbal'), 'On a PIP'), row('Sara Iqbal')?.textContent)
await mountApp('/performance/pips/p-sara')
check('the manager can fill in check-ins that are open or overdue, only', await waitFor(() => buttons('Fill in').length === 2) &&
  !!button('Fill in', section('Check-in Jun 8, 2026')!) && !!button('Fill in', section('Check-in Jun 15, 2026')!) && !button('Close plan') && !button('Cancel plan'))
await click(button('Fill in', section('Check-in Jun 8, 2026')!))
check('the form has each area with its target, and says it will be late', has(dialog(), 'Missing deadlines', 'Target: 90% on time', 'Communication', 'It will be marked late.'))
await click(button('2', section('Missing deadlines', dialog()!)!))
await click(button('3', section('Communication', dialog()!)!))
check('a rating says what it means', has(section('Missing deadlines', dialog()!), 'Needs improvement', 'Needed for a rating of 1 or 2'))
await click(button('Submit check-in', dialog()!))
check('without the note and feedback it isn’t sent', !!dialog() && !rpcArgs('pip_check_in_submit').length)
check('…and the rules say why', pips.checkInProblems([{ rating: 2, note: ' ' }, { rating: 3, note: '' }], '').join(' ') ===
  'Add a note to every area rated 1 or 2. Write the overall feedback.' && pips.checkInProblems([{ rating: null, note: '' }], 'x').join() === 'Rate every area.')
await type('Note', 'Two slipped', section('Missing deadlines', dialog()!)!)
await type('Overall feedback', 'A better week.', dialog()!)
await click(button('Submit check-in', dialog()!))
check('it is submitted in one go', rpcArgs('pip_check_in_submit').join() === JSON.stringify({
  p_check_in_id: 'c-1', p_feedback: 'A better week.',
  p_ratings: [{ area_id: 'a-1', rating: 2, note: 'Two slipped' }, { area_id: 'a-2', rating: 3, note: null }],
}), rpcArgs('pip_check_in_submit').join())
check('…and then can’t be changed', await waitFor(() => has(section('Check-in Jun 8, 2026'), 'Submitted late', 'A better week.')) &&
  !button('Fill in', section('Check-in Jun 8, 2026')!) && text().includes('Score so far 2.5 / 5'), text().slice(0, 700))

// ============================== HR closes it ==============================
freezeToday('2026-06-24')
const open = async (ratings: number[][]) => {
  reset()
  plan({ acknowledged_at: '2026-06-02T09:00:00Z' }, ratings)
  signInAs(PEOPLE.hr)
  await mountApp('/performance/pips/p-sara')
  await waitFor(() => !!button('Close plan'))
  await click(button('Close plan'))
}
reset()
plan({}, [[3, 3], [3, 3], [3, 3]])
signInAs(PEOPLE.hr)
await mountApp('/dashboard')
check('a week before the end HR is asked to close it', await waitFor(() => !!todo('pip-p-sara-close')) &&
  has(todo('pip-p-sara-close'), 'Close or extend Sara Iqbal’s PIP.', 'Due Jun 29, 2026'), todo('pip-p-sara-close')?.textContent)

await open([[1, 3], [2, 3], [4, 2]])
check('closing shows the scores, the latest beside each average, and what is missing',
  has(section('Scores', dialog()!), 'Score 2.5 / 5') && has(section('Missing deadlines', dialog()!), 'Latest 4 · Exceeds target', '1 → 2 → 4 · average 2.3') &&
    has(dialog(), '1 check-in has not been submitted'), dialog()?.textContent)
await click(button('Passed', dialog()!))
await click(button('Close plan', dialog()!))
check('an evaluation is needed', !!dialog() && !rpcArgs('pip_close').length)
await type('Evaluation', 'Turned it around.', dialog()!)
await click(button('Close plan', dialog()!))
check('passing sends the result, with nothing to follow', rpcArgs('pip_close').join() === JSON.stringify({
  p_pip_id: 'p-sara', p_passed: true, p_evaluation: 'Turned it around.', p_outcome: null, p_last_working_day: null,
}), rpcArgs('pip_close').join())
check('…and the plan shows it', await waitFor(() => has(section('Result'), 'Turned it around.', 'Bilal Ahmed')) && text().includes('Passed') && !button('Close plan') &&
  has(section('Check-in Jun 29, 2026'), 'Missed'))
signInAs(PEOPLE.member)
await mountApp('/dashboard')
await waitFor(() => text().includes('To do'))
check('once passed, the employee’s banner is gone', !banner() && !todo('pip-p-sara-read'))
await mountApp('/performance')
check('…and it stays in their history', await waitFor(() => has(mine(), 'Jun 1, 2026 – Jun 29, 2026', 'Turned it around.', 'Passed')), mine()?.textContent)

await open([[3, 3], [3, 3], [3, 3]])
await type('Evaluation', 'Nearly there.', dialog()!)
await click(button('Close plan', dialog()!))
check('a result is needed', has(dialog(), 'Pick the result.') && !rpcArgs('pip_close').length)
await click(button('Extend', dialog()!))
await type('New end date', '2026-07-03', dialog()!)
await type('Reason for extending', 'Nearly there.', dialog()!)
await click(button('Extend plan', dialog()!))
check('an extension is at least a week', has(dialog(), 'at least a week after the current one') && !rpcArgs('pip_extend').length)
await type('New end date', '2026-07-13', dialog()!)
await click(button('Extend plan', dialog()!))
check('extending sends the new date and why', rpcArgs('pip_extend').join() === JSON.stringify({ p_pip_id: 'p-sara', p_end_date: '2026-07-13', p_reason: 'Nearly there.' }))
check('…and the check-ins carry on', await waitFor(() => !!section('Check-in Jul 6, 2026') && !!section('Check-in Jul 13, 2026')) &&
  text().includes('Extended from Jun 29, 2026 to Jul 13, 2026') && text().includes('In progress'))

await open([[1, 1], [1, 2], [1, 2]])
await click(button('Failed', dialog()!))
await type('Evaluation', 'Targets not met.', dialog()!)
await click(button('Close plan', dialog()!))
check('failing needs what happens next', !!field('What happens next', dialog()!) && !rpcArgs('pip_close').length)
await choose('What happens next', 'Termination', dialog()!)
check('termination warns that access ends at once', has(dialog(), 'loses access to the app at once') && valueOf('Last working day', dialog()!) === '2026-06-24')
await type('Last working day', '2026-07-24', dialog()!)
await click(button('Close plan', dialog()!))
check('…and can’t be for later', has(dialog(), 'For a later last working day, pick notice period.') && !rpcArgs('pip_close').length)
await choose('What happens next', 'Notice period', dialog()!)
check('notice period says what it changes', has(dialog(), 'status changes to notice period and their offboarding starts') && valueOf('Last working day', dialog()!) === '2026-07-24')
await click(button('Close plan', dialog()!))
check('failing sends what follows', rpcArgs('pip_close').join() === JSON.stringify({
  p_pip_id: 'p-sara', p_passed: false, p_evaluation: 'Targets not met.', p_outcome: 'notice_period', p_last_working_day: '2026-07-24',
}) && await waitFor(() => has(section('Result'), 'Notice period, last working day Jul 24, 2026.')), rpcArgs('pip_close').join())

reset()
plan()
signInAs(PEOPLE.hr)
await mountApp('/performance/pips/p-sara')
await waitFor(() => !!button('Cancel plan'))
await click(button('Cancel plan'))
await type('Reason', 'Resigned', dialog()!)
await click(button('Cancel plan', dialog()!))
check('HR can cancel one, with a reason', rpcArgs('pip_cancel').join() === JSON.stringify({ p_pip_id: 'p-sara', p_reason: 'Resigned' }) &&
  await waitFor(() => text().includes(': Resigned')))

// ============================== the employee record and page ==============================
reset()
signInAs(PEOPLE.hr)
await mountApp('/performance/people/e-sara')
check('HR can put someone on a plan from their page', await waitFor(() => has(mine(), 'Sara has never been on one.')) &&
  button('Put on a PIP')?.getAttribute('href')?.endsWith('/performance/pips/new?employee=e-sara'), mine()?.textContent)
plan()
await mountApp('/employees/e-sara')
check('the employee record says they are on one', await waitFor(() => has(section('Needs attention'), 'On a performance improvement plan', 'Until Jun 29, 2026')))
await mountApp('/employees/e-sara?tab=performance')
check('…and shows it under Performance, without offering another', await waitFor(() => has(mine(), 'Work is often late.')) && !button('Put on a PIP'))

// ============================== low peer reviews ==============================
reset()
table('peer_review_answers').forEach((a) => { a.rating = 2 })
Object.assign(table('peer_review_cycles')[0], { closed_at: '2026-06-01T09:00:00Z' })
signInAs(PEOPLE.hr)
await mountApp('/dashboard')
check('HR is told of low peer reviews once a quarter’s have closed', await waitFor(() => has(todo('low-peer-reviews'), '1 person had low peer reviews in Q1 2026.')), text().slice(0, 500))
await mountApp('/performance/cycles/pc-q1')
check('…the cycle marks who', await waitFor(() => has(section('Sara Iqbal'), 'Low · 2.0 / 5')))
await mountApp('/performance/people/e-sara')
check('…and so does their page', await waitFor(() => text().includes('Low peer reviews in Q1 2026: 2.0 / 5 on average.')))
Object.assign(table('peer_review_cycles')[0], { closed_at: '2026-05-01T09:00:00Z' })
await mountApp('/dashboard')
await waitFor(() => !!todo('peer-cycle'))
check('…the dashboard for a month only', !todo('low-peer-reviews'))
reset()
table('peer_review_answers').forEach((a) => { a.rating = 2 })
Object.assign(table('peer_review_cycles')[0], { closed_at: '2026-06-01T09:00:00Z' })
signInAs(PEOPLE.member)
await mountApp('/dashboard')
await waitFor(() => text().includes('To do'))
check('nobody else is told', !text().includes('low peer reviews'))

done()
