// Employee records: the list, the form (who may set roles, what is sent, how a
// delete is ordered) and documents (upload rules, signed links, soft delete).
import {
  setupDom, reporter, text, button, checkbox, click, type, choose, dialog, row, field, valueOf, options, pickFile, settle, waitFor,
} from './setup'
setupDom()

const { mountApp, location } = await import('./app')
const { reset, signInAs, captured, failNext, table, PEOPLE, FINANCE } = await import('./mockSupabase')

const { check, done } = reporter()

const tab = (label: string) => [...document.querySelectorAll('[role="tab"]')].find((t) => t.textContent === label)
const keys = (o: object | undefined) => JSON.stringify(Object.keys(o ?? {}).sort())

// ============================== the list ==============================

reset()
signInAs(PEOPLE.hr)
await mountApp('/employees')
check('the list shows everyone, with their designation and department',
  row('Sara Iqbal')?.textContent?.includes('Software Engineer') && row('Sara Iqbal')?.textContent?.includes('Engineering'))
check('employee numbers are shown padded', row('Sara Iqbal')?.textContent?.includes('#0003'))
const SEARCH = 'Search name, email, department…'
table('employees').find((e) => e.id === 'e-sara')!.job_title = 'Payments Developer'
await mountApp('/employees')
check('a job title is listed beside the designation',
  row('Sara Iqbal')?.textContent?.includes('Payments DeveloperSoftware Engineer'), row('Sara Iqbal')?.textContent)
await type(SEARCH, 'payments dev')
check('search matches job titles', !!row('Sara Iqbal') && !row('Bilal Ahmed'))
await type(SEARCH, 'people ops')
check('search matches department names', !!row('Bilal Ahmed') && !row('Sara Iqbal'), text().slice(0, 300))
await type(SEARCH, '')
await choose('Status', 'Left')
check('the status filter keeps only that status', !!row('Omar Farooq') && !row('Sara Iqbal'))
await click(row('Omar Farooq'))
check('a row opens that employee', location.pathname === '/employees/e-omar', location.pathname)

// ============================== the form, as HR ==============================

reset()
signInAs(PEOPLE.hr)
await mountApp('/employees/e-sara?tab=details')
check('the record loads', valueOf('Full name') === 'Sara Iqbal', valueOf('Full name'))
check('HR cannot change the access role', field('Access role')?.textContent?.includes('Only a company admin can change this'))
check('…nor the company email, which is the login',
  field('Company email')?.querySelector('input')?.disabled === true &&
  !!field('Company email')?.textContent?.includes('Only a company admin can change this'))
check('HR is not offered delete', !button('Delete employee'))
check('a link straight to the details opens them', tab('Details')?.getAttribute('aria-selected') === 'true' &&
  !text().includes('cnic.pdf'))
await click(tab('Documents'))
check('documents have their own tab, kept in the URL', location.search === '?tab=documents', location.search)
// The documents panel has no spinner of its own.
check('her documents are listed, but not the deleted one',
  (await waitFor(() => text().includes('cnic.pdf'))) && !text().includes('old-photo.png'))
await click(tab('Details'))
check('…and back to the details', !!valueOf('Full name') && location.search === '?tab=details', location.search)

await type('Phone number', ' 0300 1234567 ')
await click(button('Save changes'))
const hrSave = captured.updates.find((u) => u.table === 'employees')
check('HR\'s save leaves the role out, so the database guard is not tripped',
  !!hrSave && !('app_role' in hrSave.values), JSON.stringify(hrSave?.values))
check('…and the company email too', !!hrSave && !('company_email' in hrSave.values))
check('…sends the edit trimmed', hrSave?.values.phone === '0300 1234567')
check('…turns empty fields into nulls', hrSave?.values.cnic_number === null && hrSave?.values.bank === null)
check('…with the employee number as a number', hrSave?.values.employee_number === 3, JSON.stringify(hrSave?.values))
check('…and updates only that record',
  JSON.stringify(hrSave?.filters) === JSON.stringify([['id', 'eq', 'e-sara']]), JSON.stringify(hrSave?.filters))
check('…and no job title as null', hrSave?.values.job_title === null)
check('saving says so', text().includes('Changes saved'))
await type('Job title', ' Senior Backend Developer ')
await click(button('Save changes'))
check('HR sets the job title, sent trimmed',
  captured.updates.filter((u) => u.table === 'employees').at(-1)?.values.job_title === 'Senior Backend Developer')
check('…and the header shows it with the designation',
  text().includes('#0003 · Senior Backend Developer · Software Engineer · Engineering'), text().slice(0, 300))

// Backfilled records carry their real numbers: HR changes them, unique.
check('HR can change the employee number', valueOf('Employee number') === '3' &&
  field('Employee number')?.querySelector('input')?.disabled === false, valueOf('Employee number'))
await type('Employee number', '17')
await click(button('Save changes'))
check('…and the new number is sent',
  captured.updates.filter((u) => u.table === 'employees').at(-1)?.values.employee_number === 17)
check('…and shown in the header', text().includes('#0017'))
await type('Employee number', '5')
failNext('employees.update', { code: '23505', message: 'duplicate key value violates unique constraint "employees_employee_number_key"' })
await click(button('Save changes'))
check('a number already taken is explained', text().includes('Another employee already has number #0005.'))

// A designation belongs to one department: changing department clears it.
await choose('Department', 'People Ops')
check('changing department clears the designation', valueOf('Designation') === '', valueOf('Designation'))
const combo = field('Designation')!.querySelector('[role="combobox"]')!
combo.dispatchEvent(new MouseEvent('mousedown', { bubbles: true, button: 0 }))
await settle()
check('only the new department\'s designations are offered',
  options().map((o) => o.textContent).join() === 'None,HR Generalist', options().map((o) => o.textContent).join())

// ---------------- sections, and the manager in the org chart ----------------
reset()
signInAs(PEOPLE.hr)
await mountApp('/employees/e-sara?tab=details')
const sections = [...document.querySelectorAll('form .MuiTypography-subtitle1')].map((h) => h.textContent).join()
check('the form is in sections, status first on its own',
  sections === 'Status,Employment,Department,People Software,Personal,Bank', sections)
const inSection = (title: string, label: string) =>
  !!field(label, [...document.querySelectorAll('form .MuiPaper-root')].find((p) => p.querySelector('.MuiTypography-subtitle1')?.textContent === title)!)
check('Department holds the department, designation, job title and manager',
  inSection('Department', 'Job title') &&
  inSection('Department', 'Department') && inSection('Department', 'Designation') && inSection('Department', 'Manager'))
check('People Software holds the sign-in and access role', inSection('People Software', 'Sign-in') && inSection('People Software', 'Access role'))
check('the manager is their parent in the org chart', valueOf('Manager') === 'e-amna', valueOf('Manager'))

captured.calls.length = 0
await click(button('Save changes'))
check('saving with the manager unchanged leaves the org chart alone',
  captured.calls.includes('employees.update') &&
    !captured.calls.some((c) => c.includes('org_chart') && !c.endsWith('.select')), captured.calls.join())

await choose('Manager', 'Bilal Ahmed')
check('a manager not yet in the chart is said to be added at the top',
  field('Manager')?.textContent?.includes('Not in the org chart yet: saving adds them at the top'))
captured.calls.length = 0
await click(button('Save changes'))
check('saving writes the record, then places the manager, then moves them under the manager',
  captured.calls.join() === 'employees.update,org_chart_nodes.insert,org_chart_nodes.update,employee_directory.select,org_chart_nodes.select',
  captured.calls.join())
check('…the manager goes in at the top',
  JSON.stringify(captured.inserts.find((i) => i.table === 'org_chart_nodes')?.rows) ===
    JSON.stringify([{ employee_id: 'e-bilal', manager_id: null }]), JSON.stringify(captured.inserts))
const reparent = captured.updates.find((u) => u.table === 'org_chart_nodes')
check('…and she reports to him',
  JSON.stringify(reparent?.values) === '{"manager_id":"e-bilal"}' &&
    JSON.stringify(reparent?.filters) === JSON.stringify([['employee_id', 'eq', 'e-sara']]), JSON.stringify(reparent))
check('…which the form then shows', valueOf('Manager') === 'e-bilal' && text().includes('Changes saved'))

await choose('Manager', 'No manager (top of the chart)')
failNext('org_chart_nodes.update', { message: 'A person cannot report to someone below them in the chart.' })
await click(button('Save changes'))
check('a refused move says the record saved but the manager did not',
  text().includes('Saved, but the manager was not changed: A person cannot report to someone below them in the chart.'))

await choose('Manager', 'Not in the org chart')
await click(button('Save changes'))
check('taking someone off the chart goes through org_chart_remove',
  JSON.stringify(captured.rpcs.filter((r) => r.name === 'org_chart_remove').map((r) => r.args)) ===
    JSON.stringify([{ p_employee_id: 'e-sara' }]), JSON.stringify(captured.rpcs))

reset()
signInAs(PEOPLE.hr)
await mountApp('/employees/e-amna?tab=details')
check('taking a manager off the chart warns that their reports move up', await (async () => {
  await choose('Manager', 'Not in the org chart')
  return field('Manager')?.textContent?.includes('their reports move up to their manager')
})())
field('Manager')!.querySelector('[role="combobox"]')!.dispatchEvent(new MouseEvent('mousedown', { bubbles: true, button: 0 }))
await settle()
check('the manager offered is never themselves, someone who left, or someone below them',
  options().map((o) => o.textContent).join() === 'Not in the org chart,No manager (top of the chart),Bilal Ahmed',
  options().map((o) => o.textContent).join())

// ---------------- a new employee ----------------
reset()
signInAs(PEOPLE.hr)
await mountApp('/employees/new')
check('a new record starts outside the org chart', valueOf('Manager') === '', valueOf('Manager'))
await type('Full name', 'Zara Ali')
await type('Company email', 'zara@elevancelabs.com')
await type('Date of joining', '2026-07-01')
await choose('Manager', 'Sara Iqbal')
await click(button('Create employee'))
await click(tab('Details'))
const newId = captured.inserts.find((i) => i.table === 'employees') && table('employees').at(-1)?.id
check('a new record is placed under their manager once it exists',
  JSON.stringify(captured.inserts.find((i) => i.table === 'org_chart_nodes')?.rows) ===
    JSON.stringify([{ employee_id: newId, manager_id: 'e-sara' }]), JSON.stringify(captured.inserts))
check('…and opens showing them', (await waitFor(() => location.pathname === `/employees/${newId}`)) &&
  valueOf('Manager') === 'e-sara', valueOf('Manager'))

reset()
signInAs(PEOPLE.hr)
await mountApp('/employees/new')
await type('Full name', 'Zara Ali')
await type('Company email', 'zara@elevancelabs.com')
await type('Date of joining', '2026-07-01')
await choose('Manager', 'Sara Iqbal')
failNext('org_chart_nodes.insert', { message: 'permission denied for table org_chart_nodes' })
await click(button('Create employee'))
check('if placing a new record fails, it still opens and says so',
  (await waitFor(() => location.pathname.startsWith('/employees/new-'))) &&
    (await waitFor(() => text().includes('Created, but not placed in the org chart: permission denied for table org_chart_nodes'))),
  text().slice(0, 400))

reset()
signInAs(PEOPLE.hr)
await mountApp('/employees/new')
check('documents wait until the record exists',
  text().includes('Documents can be uploaded after the employee is created') && !tab('Documents'))
await type('Full name', '  Zara Ali ')
await type('Company email', 'zara@elevancelabs.com')
await type('Date of joining', '2026-07-01')
await click(button('Create employee'))
const created = captured.inserts.find((i) => i.table === 'employees')?.rows[0]
check('creating sends the record trimmed', created?.full_name === 'Zara Ali' && created?.company_email === 'zara@elevancelabs.com',
  JSON.stringify(created))
check('HR creating sends no role', !!created && !('app_role' in created), keys(created))
check('…nor a sign-in method, so it is Google', !!created && !('login_method' in created), keys(created))
check('…and never the login', !!created && !('user_id' in created))
check('a blank number is left out, so the database gives the next one', !!created && !('employee_number' in created), keys(created))
check('after creating, the new record opens', await waitFor(() => location.pathname.startsWith('/employees/new-')),
  location.pathname)

reset()
signInAs(PEOPLE.hr)
await mountApp('/employees/new')
await type('Full name', 'Zara Ali')
await type('Company email', 'zara@elevancelabs.com')
await type('Date of joining', '2026-07-01')
await type('Employee number', '42')
await click(button('Create employee'))
check('a number typed in on a new record is sent',
  captured.inserts.find((i) => i.table === 'employees')?.rows[0]?.employee_number === 42)

reset()
signInAs(PEOPLE.hr)
await mountApp('/employees/new')
await type('Full name', 'Zara Ali')
await type('Company email', 'Zara.Ali@elevancelabs.com')
await type('Date of joining', '2026-07-01')
failNext('employees.insert', { code: '23505', message: 'duplicate key value violates unique constraint "employees_company_email_key"' })
await click(button('Create employee'))
check('the email is lower-cased before sending',
  captured.inserts.find((i) => i.table === 'employees')?.rows[0]?.company_email === 'zara.ali@elevancelabs.com')
check('a duplicate email is explained', text().includes('An employee with this company email already exists.'))

reset()
signInAs(PEOPLE.hr)
await mountApp('/employees/new')
await type('Full name', 'Zara Ali')
await type('Company email', 'zara@elevancelabs.com')
await type('Date of joining', '2026-07-01')
await type('Probation end date', '2026-06-30')
failNext('employees.insert', { code: '23514', message: 'new row for relation "employees" violates check constraint "employees_probation_end_check"' })
await click(button('Create employee'))
check('HR sends the probation end date',
  captured.inserts.find((i) => i.table === 'employees')?.rows[0]?.probation_end_date === '2026-06-30')
check('a probation ending before joining is explained', text().includes('Probation can\'t end before the date of joining.'))

reset()
signInAs(PEOPLE.hr)
await mountApp('/employees/new')
await type('Full name', 'Zara Ali')
await type('Company email', 'zara@gmail.com')
await type('Date of joining', '2026-07-01')
await click(button('Create employee'))
check('the form refuses an email outside the company domain', !captured.inserts.some((i) => i.table === 'employees'))
check('HR cannot set up a password login', field('Sign-in')?.querySelector('[role="combobox"]')?.getAttribute('aria-disabled') === 'true')

// ============================== the form, as company admin ==============================

reset()
signInAs(PEOPLE.companyAdmin)
await mountApp('/employees/e-sara?tab=details')
check('a company admin can change the access role', !field('Access role')?.textContent?.includes('Only a company admin'))
check('…and the company email', field('Company email')?.querySelector('input')?.disabled === false)
await choose('Access role', 'HR Admin')
await type('Company email', 'Sara.Iqbal@elevancelabs.com')
await click(button('Save changes'))
check('a company admin\'s save sends the role',
  captured.updates.find((u) => u.table === 'employees')?.values.app_role === 'hr_admin')
check('…and the new email, lower-cased',
  captured.updates.find((u) => u.table === 'employees')?.values.company_email === 'sara.iqbal@elevancelabs.com')

captured.calls.length = 0
await click(button('Delete employee'))
check('delete asks first', dialog()?.textContent?.includes('Sara Iqbal and all their documents will be permanently deleted'))
await click(button('Delete', dialog()!))
// (The list it goes back to then reads its own data.)
// A file can only be removed once no document row points at it (storage policy).
check('delete removes the record first, then its files',
  captured.calls.slice(0, 5).join() ===
    'employee_documents.select,reimbursements.select,employees.delete,storage.remove,storage.remove', captured.calls.join())
check('…every document file, the hidden ones too, and every reimbursement receipt and proof of payment',
  JSON.stringify(captured.removals) === JSON.stringify([
    { bucket: 'employee-docs', paths: ['e-sara/1111.pdf', 'e-sara/2222.png'] },
    { bucket: 'reimbursements', paths: [
      'e-sara/rb-review-1.jpg', 'e-sara/rb-review-2.pdf', 'e-sara/rb-approved-1.jpg', 'e-sara/rb-disbursed-1.jpg',
      'e-sara/proof-1.pdf', 'e-sara/rb-rejected-1.jpg',
    ] },
  ]),
  JSON.stringify(captured.removals))
check('…and goes back to the list', await waitFor(() => location.pathname === '/employees'), location.pathname)

// ---------------- a password login ----------------
reset()
signInAs(PEOPLE.companyAdmin)
await mountApp('/employees/new')
check('a new record signs in with Google by default', valueOf('Sign-in') === 'google', valueOf('Sign-in'))
await choose('Sign-in', 'Email and password')
check('a password login asks for a login email instead', !!field('Login email') && !field('Company email'))
await type('Full name', 'Hina Raza')
await type('Login email', 'Hina@Gmail.com')
await type('Date of joining', '2026-07-01')
failNext('employees.insert', { code: '23514', message: 'new row for relation "employees" violates check constraint "employees_company_email_check"' })
await click(button('Create employee'))
const passwordRow = captured.inserts.find((i) => i.table === 'employees')?.rows[0]
check('an outside address is accepted for it, and sent with the method',
  passwordRow?.company_email === 'hina@gmail.com' && passwordRow?.login_method === 'password', JSON.stringify(passwordRow))
check('the email check is explained for a password login',
  text().includes('A password login needs an address outside @elevancelabs.com.'), text().slice(0, 300))

// ---------------- setting a password login's password ----------------
const withPasswordLogin = () =>
  table('employees').push({ ...FINANCE, company_email: 'hina@gmail.com', login_method: 'password' })
const passwordInput = () => field('New password', dialog()!)?.querySelector('input')

reset()
signInAs(PEOPLE.companyAdmin)
await mountApp('/employees/e-sara?tab=details')
check('a Google login has no password to set', !button('Set password'))

reset()
withPasswordLogin()
signInAs(PEOPLE.hr)
await mountApp('/employees/e-hina?tab=details')
check('HR cannot set a password', valueOf('Full name') === 'Hina Raza' && !button('Set password'))

reset()
withPasswordLogin()
signInAs(PEOPLE.companyAdmin)
await mountApp('/employees/e-hina?tab=details')
check('a company admin can set a password login\'s password', !!button('Set password') && text().includes('hina@gmail.com'))
await click(button('Set password'))
const first = passwordInput()?.value ?? ''
check('the dialog starts with a strong generated password', /^[A-Za-z2-9]{16}$/.test(first) && !/[0O1lI]/.test(first), first)
await click(button('Generate', dialog()!))
check('…and Generate makes another', !!passwordInput()?.value && passwordInput()?.value !== first)
await type('New password', 'short', dialog()!)
await click(button('Set password', dialog()!))
check('a short password is refused before anything is sent',
  dialog()?.textContent?.includes('Use at least 10 characters.') && !captured.functions.length)
await type('New password', 'a-long-enough-one', dialog()!)
failNext('functions.set-password', { message: 'Only a company admin can set passwords.' })
await click(button('Set password', dialog()!))
check('a refusal from the function is shown as it says',
  dialog()?.textContent?.includes('Only a company admin can set passwords.'), dialog()?.textContent ?? '')
await click(button('Set password', dialog()!))
check('it sends only the employee and the password, to the set-password function',
  JSON.stringify(captured.functions.at(-1)) ===
    JSON.stringify({ name: 'set-password', body: { employee_id: 'e-hina', password: 'a-long-enough-one' } }),
  JSON.stringify(captured.functions))
check('…then closes and says to send it another way',
  (await waitFor(() => !dialog())) && text().includes('Password set. Send it to them through a different channel'))

reset()
signInAs(PEOPLE.companyAdmin)
await mountApp('/employees/e-sara?tab=details')
failNext('employees.delete', { message: 'Permission denied' })
await click(button('Delete employee'))
await click(button('Delete', dialog()!))
check('if the record cannot be deleted, its files are kept', !captured.removals.length)
check('…and the error is shown', text().includes('Permission denied'))

reset()
signInAs(PEOPLE.companyAdmin)
await mountApp('/employees/e-sara?tab=details')
failNext('storage.remove', { message: 'Storage is unavailable' })
await click(button('Delete employee'))
await click(button('Delete', dialog()!))
check('once the record is gone, a failed file removal still goes back to the list',
  !table('employees').some((e) => e.id === 'e-sara') && (await waitFor(() => location.pathname === '/employees')),
  location.pathname)

// ============================== documents ==============================

reset()
signInAs(PEOPLE.hr)
await mountApp('/employees/e-sara?tab=documents')
check('a link straight to the Documents tab opens it', tab('Documents')?.getAttribute('aria-selected') === 'true')
const docRead = captured.selects.find((s) => s.table === 'employee_documents')
check('documents are read for this employee, hiding deleted ones',
  JSON.stringify(docRead?.filters) === JSON.stringify([['employee_id', 'eq', 'e-sara'], ['deleted_at', 'is', null]]),
  JSON.stringify(docRead?.filters))

const fileOf = (name: string, type: string, size: number) => {
  const file = new File(['x'], name, { type })
  Object.defineProperty(file, 'size', { value: size })
  return file
}
await pickFile(fileOf('notes.docx', 'application/vnd.openxmlformats-officedocument.wordprocessingml.document', 1000))
check('only images and PDFs may be picked', text().includes('Only images (JPEG, PNG, WebP, GIF) and PDF files are allowed.'))
await pickFile(fileOf('scan.pdf', 'application/pdf', 11 * 1024 * 1024))
check('files over 10 MB are refused', text().includes('File is larger than 10 MB.'))
check('a refused file cannot be uploaded', (button('Upload') as HTMLButtonElement | undefined)?.disabled === true)

await choose('Document type', 'Offer letter')
await pickFile(fileOf('Offer.PDF', 'application/pdf', 50_000))
await click(button('Upload'))
const upload = captured.uploads[0]
check('the file goes to the private bucket under the employee\'s folder',
  upload?.bucket === 'employee-docs' && /^e-sara\/[0-9a-f-]{36}\.pdf$/.test(upload.path), JSON.stringify(upload))
check('…with its content type', upload?.contentType === 'application/pdf')
const docRow = captured.inserts.find((i) => i.table === 'employee_documents')?.rows[0]
check('the document row carries only what the client may write',
  keys(docRow) === keys({ employee_id: 0, doc_type: 0, file_name: 0, storage_path: 0, mime_type: 0, size_bytes: 0 }),
  keys(docRow))
check('…pointing at the uploaded file', docRow?.storage_path === upload?.path && docRow?.doc_type === 'Offer letter')
check('the list reloads with it', await waitFor(() => text().includes('Offer.PDF')))

reset()
signInAs(PEOPLE.hr)
await mountApp('/employees/e-sara?tab=documents')
failNext('storage.upload', { message: 'Bucket quota exceeded' } as never)
await pickFile(fileOf('scan.pdf', 'application/pdf', 1000))
await click(button('Upload'))
check('a failed upload writes no document row', !captured.inserts.some((i) => i.table === 'employee_documents'))
check('…and says why', text().includes('Bucket quota exceeded'))

// Viewing opens a short-lived signed link.
const opened: { url?: string } = {}
window.open = (() => ({ close() {}, location: { set href(v: string) { opened.url = v } } })) as never
await click(button('View', row('cnic.pdf')))
check('viewing signs a link that lasts a minute',
  JSON.stringify(captured.signedUrls) === JSON.stringify([{ bucket: 'employee-docs', path: 'e-sara/1111.pdf', expiresIn: 60 }]))
check('…and opens it', opened.url === 'https://signed.example/employee-docs/e-sara/1111.pdf', opened.url)

await click(button('Delete', row('cnic.pdf')))
await click(button('Delete', dialog()!))
const softDelete = captured.updates.find((u) => u.table === 'employee_documents')
check('deleting a document only hides it', keys(softDelete?.values) === '["deleted_at"]' && !captured.removals.length,
  JSON.stringify(softDelete))
check('…that document', JSON.stringify(softDelete?.filters) === JSON.stringify([['id', 'eq', 'doc-1']]))
check('…and it leaves the list', await waitFor(() => !text().includes('cnic.pdf')))
check('there is no way to delete a document for good',
  !captured.deletes.some((d) => d.table === 'employee_documents') && !captured.removals.length)

// ---------------- show deleted ----------------
reset()
signInAs(PEOPLE.hr)
await mountApp('/employees/e-sara?tab=documents')
await waitFor(() => text().includes('cnic.pdf'))
const showDeleted = () => checkbox('Show deleted') as HTMLInputElement | undefined
const item = (name: string) => [...document.querySelectorAll('li')].find((li) => li.textContent?.includes(name))
check('deleted documents are hidden by default', showDeleted()?.checked === false && !text().includes('old-photo.png'))
captured.selects.length = 0
await click(showDeleted())
const allRead = captured.selects.find((s) => s.table === 'employee_documents')
check('Show deleted reads them all for this employee',
  JSON.stringify(allRead?.filters) === JSON.stringify([['employee_id', 'eq', 'e-sara']]), JSON.stringify(allRead?.filters))
check('…and lists the deleted one, marked as such',
  (await waitFor(() => text().includes('old-photo.png'))) && !!item('old-photo.png')?.textContent?.includes('Deleted'))
check('a deleted document can still be viewed', !!button('View', item('old-photo.png')!))
check('…but not deleted again', !button('Delete', item('old-photo.png')!) && !!button('Delete', item('cnic.pdf')!))
await click(showDeleted())
check('turning it off hides it again', await waitFor(() => !text().includes('old-photo.png')))

done()
