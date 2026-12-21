// The eye in the header: it blurs every amount of money in the signed-in app,
// for a shared screen, and is remembered in the browser. What a person may see
// at all is the database's business; this only covers what is on the screen.
import { setupDom, reporter, button, buttons, click, dialog, row, settle, field, freezeToday } from './setup'
setupDom()
freezeToday('2026-06-10')

const { mountApp } = await import('./app')
const { reset, signInAs, table, PEOPLE } = await import('./mockSupabase')

const { check, done } = reporter()
const KEY = 'el-people:money-hidden'

const isBlurred = (el: Element | null | undefined) => !!el && window.getComputedStyle(el).filter.includes('blur')
const amounts = () => [...document.querySelectorAll('.money')]
// Anything that reads like an amount (12,345 or PKR 5) outside a <Money>.
const bare = () => {
  const found: string[] = []
  const walk = document.createTreeWalker(document.body, 4)
  while (walk.nextNode()) {
    const node = walk.currentNode
    if (node.parentElement?.closest('.money, style, script')) continue
    if (/\d,\d{3}|(PKR|USD) \d/.test(node.textContent ?? '')) found.push(node.textContent!)
  }
  return found
}

// ---------------- the toggle ----------------
window.localStorage.removeItem(KEY)
reset()
signInAs(PEOPLE.member)
await mountApp('/profile?tab=salary')
check('amounts show by default, and everyone has the eye', !!button('Hide amounts') && amounts().length > 0 && !isBlurred(amounts()[0]))
await click(button('Hide amounts'))
check('hiding blurs every amount', amounts().length > 0 && amounts().every(isBlurred))
check('the eye now offers to show them', !!button('Show amounts') && !buttons('Hide amounts').length)
check('the choice is remembered in this browser', window.localStorage.getItem(KEY) === '1')
await mountApp('/profile?tab=payslips')
check('a fresh load stays hidden', !!button('Show amounts') && amounts().length > 0 && amounts().every(isBlurred))
await click(document.querySelector('tbody tr'))
const inDialog = [...(dialog()?.querySelectorAll('.money') ?? [])]
check('an open dialog is covered too', inDialog.length > 0 && inDialog.every(isBlurred), dialog()?.textContent)
await click(button('Close', dialog()!))
await click(button('Show amounts'))
check('showing brings them back', !amounts().some(isBlurred) && window.localStorage.getItem(KEY) === '0')

// ---------------- no amount is missed ----------------
signInAs(PEOPLE.companyAdmin)
const payroll = table('payrolls').find((p) => p.status === 'draft') as { id: string }
const pages = [
  '/dashboard', '/appraisals', '/appraisals?status=review', '/appraisals?status=approved', '/finance/payroll',
  `/finance/payroll/${payroll?.id}`, '/finance/reimbursements?status=all', '/reimbursements',
  ...['overview', 'salary', 'reimbursements'].map((t) => `/employees/${PEOPLE.member.id}?tab=${t}`),
  ...table('job_applications').map((a) => `/applications?job=${a.job_opening_id}&application=${a.id}`),
]
let seen = 0
for (const path of pages) {
  await mountApp(path)
  await settle()
  seen += amounts().length
  check(`every amount on ${path} can be hidden`, !bare().length, bare().join(' | '))
}
check('…and there were amounts to check', seen > 20, seen)

// ---------------- fields ----------------
window.localStorage.setItem(KEY, '1')
await mountApp(`/finance/payroll/${payroll.id}`)
await click(row(String(table('payroll_items').find((i) => i.payroll_id === payroll.id)?.full_name)))
const basic = field('Basic salary', dialog()!)?.querySelector('input')
check('an amount in a form is blurred', isBlurred(basic))
check('…and not focused, so not readable, on opening', !!basic && document.activeElement !== basic)
check('other fields are left alone', !isBlurred(field('Absent days', dialog()!)?.querySelector('input')))
basic?.focus()
await settle()
check('it is readable while typed in', !isBlurred(basic))
window.localStorage.setItem(KEY, '0')
await mountApp(`/finance/payroll/${payroll.id}`)
await click(row(String(table('payroll_items').find((i) => i.payroll_id === payroll.id)?.full_name)))
check('with amounts showing, the first field is focused as before',
  document.activeElement === field('Basic salary', dialog()!)?.querySelector('input'))

done()
