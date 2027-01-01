# CLAUDE.md — Project Map for AI Agents

Orientation for an agent planning work in this repo. **Read this first; read code
second.** It is deliberately high-level: modules, roles, boundaries and rules —
never line-level detail. Anything granular belongs in the code or `README.md`
(the human-facing product and setup doc, which stays the source of truth for
behaviour).

---

## 1. What this is

- In-house **HR / people management** for Elevance Labs.
- Modules so far: **home** (dashboard, handbook, resources, own profile),
  **employee records** (with documents), **org chart**, **appraisals**
  (salary history), **performance**
  (monthly 1:1 reviews: KPIs, expectations, quarterly goal; employees'
  monthly self-ratings on the same; HR feedback;
  quarterly peer reviews; feedback on one's manager at each monthly 1:1;
  performance improvement plans, PIPs),
  **leaves** (types,
  quotas, requests, two-step approval, public holidays), **hiring** (job openings, each with a
  public application page; an applications board with stages), **human
  resources** (onboarding, offboarding with HR and manager sign-off), **finance** (payroll,
  reimbursements),
  **operations** (equipment, its assignments, employees' requests), **company settings**
  (departments, designations, KPIs, expectations, holidays, announcements, branding), and
  **configuration** (the onboarding and offboarding checklists, vendors, the
  Resources guides).
- Stack: **React 19 + Vite + MUI + TypeScript** on the front, **Supabase**
  (Postgres + RLS, Auth, Storage) behind it. No backend of our own; one Edge
  Function (`set-password`, deployed by hand).
- Deployed as a static SPA to **GitHub Pages**; `HashRouter` so no rewrites are
  needed.

## 2. Ground rules an agent must not break

- **Security is enforced in the database, not the UI.** Every role check in the
  app (`isHr`, `isCompanyAdmin`, nav and route gating) is mirrored by RLS,
  column grants or a trigger. A UI change that grants access is not a feature
  until the SQL agrees.
- **The anon key is public.** Nothing private may be reachable by `anon`; every
  table revokes it. The only ways in for `anon` are the public job functions
  (`job_postings`, `job_posting`, `public_branding`, `submit_application`) and adding a PDF to
  an open job's CV folder; keep them that narrow. Employee data is sensitive (CNIC, bank, IBAN, DOB) — only
  HR sees full records; everyone else goes through `employee_directory`.
- **Login is bound by company email and sign-in method.** An auth user is
  linked to the employee row whose `company_email` matches and whose
  `login_method` matches the session's provider (Google on the company domain,
  or a confirmed email/password user on an outside address), and only while
  that row's status may log in. Anything that changes emails, methods,
  statuses or roles must keep that binding safe (see the `employees_guard`
  trigger).
- **Business rules live in triggers too** (role changes, document stamping, org
  chart cycles, leave quotas/overlaps/approval). Client-side checks are a
  convenience, never the only guard.
- **Some state changes only through RPCs.** A leave's status and approvals are
  not client-writable; `leave_decide` / `leave_cancel` are the only way in.
  Job applications are written only by `submit_application` and, by HR for
  an open job at an early stage, `application_add` (HR's current
  salary and notes by `application_set_hr_details`); their stage
  moves only through `application_move` / `application_undo`, and to hired
  only through `application_hire`; the test score and interview ratings
  are given only with `application_move`. Test files are attached and
  removed only through `application_add_test_file` / `_remove_test_file`.
  Onboardings are created only by `application_hire` and HR's
  `onboarding_start` (someone joining, with none), and change only through
  `onboarding_task_set` / `_complete` / `_cancel`, and the checklist sync
  (`onboarding_sync` / `offboarding_sync`, run by triggers on checklist and
  department changes, in progress only); checklist order only
  through `onboarding_reorder_sections` / `_tasks`. Offboardings are started
  only by the `employees_offboarding` trigger (status to notice period) and
  HR's `offboarding_start` (notice, left or terminated, none in progress or
  completed since, never one's own), auto-cancelled only by the trigger (back
  to working from notice, left or terminated), and change only through `offboarding_set_details` /
  `_task_set` / `_sign_off` / `_cancel`; the last sign-off is what marks the
  employee left. An appraisal's status moves only through
  `salary_revision_move`; clients write only a draft's month, figures and
  note. Payrolls are created and
  change status only through `payroll_create` / `payroll_move`. Equipment
  changes hands only through `equipment_assign` / `equipment_unassign`, which
  keep its history; an employee asks for it only through `equipment_request`
  (declining is deleting the row). A monthly review is created and changes status only
  through `review_start` / `_submit` / `_acknowledge` and is final once
  submitted (no reopen, by design); clients
  write only a draft's text and ratings, as the employee's current manager.
  A self-rating is created only by `self_review_start` and submitted only by
  `self_review_submit` (final); clients write only their own draft's text and
  ratings. **Both rate first**: RLS gives a manager the self-rating only once
  that month's review is submitted, and the employee the review only once
  their self-rating is (or they had acknowledged it); never widen either.
  A peer review cycle is created and moves only through `peer_cycle_create`
  / `_open` / `_close`, a peer review is submitted only through
  `peer_review_submit` (final), and a subject reads responses about them
  only through `my_peer_feedback` (anonymised), HR included. Feedback on one's manager is
  made only by `manager_feedback_start` and submitted only by
  `manager_feedback_submit` (final), for the month of the current 1:1;
  nothing sets a month up. An employee learns the state of their manager's
  draft review only through `my_one_on_one` (state, not contents).
  A PIP and its parts have no client writes but deleting a draft (HR):
  `pip_save` (draft) / `_start` / `_extend` / `_close` / `_cancel` (HR, never
  their own), `pip_acknowledge` (the employee), `pip_check_in_submit` (the
  manager or HR; final). A failed close changes the employee's status and
  starts their offboarding itself.
  A reimbursement claim is inserted in review, by its employee while HR
  allows them to claim, or by a payroll role for anyone who may log in
  (`reimbursements_guard`, which stamps the creator); it moves only through
  `reimbursement_move` (approve / reject by HR, process / reject by finance,
  withdraw by the employee or creator) and `reimbursement_disburse`
  (finance, with the payment details). Nobody decides a claim they are the
  employee of or made.
- **Column grants also hide.** Clients can't select
  `job_applications.expected_salary`, `current_salary` (and its currency),
  `current_benefits` or `hr_notes`; HR and the hiring manager read them via
  `application_hr_details`, and only HR changes the applicant's details
  (not the expected salary) and notes, via `application_set_hr_details`. Never select `*` from that table, nor embed
  `job_applications(count)` (PostgREST makes that a whole-row reference, which
  is refused); count with the `application_count` computed field.
- **Stored HTML is untrusted.** Job descriptions and announcements are
  sanitised on save and again on render (`lib/richText.ts`); never render one
  any other way.
- **One shell, four apps.** The theme (indigo, Inter from `src/fonts.css`, bold `h5` titles) and
  the layout (header: switcher, logo, account button with name and role;
  tinted current page; navigation that folds to a rail from **Collapse** at its
  foot, via `components/useNavCollapsed`, one localStorage key shared by the
  apps; the first load is the app's icon over a running bar, `Splash` in `components/common`)
  match Work, Support, People and Grow. A change to either belongs in all four.
  Exception for now: Grow still has Roboto.
- **Light, dark or system.** `theme.ts` has both colour schemes (no CSS
  variables, so `theme.palette` is the mode in use); `ThemeProvider` takes
  `themeSettings` (one localStorage key, `elevance.theme`, shared by the
  apps); `components/ThemeModeSwitch` is its control in the account menu.
  Colours come from the palette (`background.subtle` / `muted` for tints,
  `divider`, `text.*`); a fixed hex is for brand or data only, and accent text
  on the handbook pages goes through `readableInk`. The public job page stays
  light (`brandedTheme`).
- **Amounts can be blurred.** The header's eye (`components/Money.tsx`; People
  only, not in the sibling shells) blurs money for a shared screen. Every
  amount shown when signed in goes in `<Money>`, a field for one takes
  `className="money-input"`. Cosmetic, never access control.
- **One of four apps.** `lib/suite.ts` lists the suite (Work, Support,
  People, Grow), where each lives (the sibling folder, or `VITE_SUITE_*_URL`) and the
  `?sso=<company email>` hand-over; `components/AppSwitcher` is the grid icon
  before the logo, hidden when running installed (`components/useStandalone`). `AuthProvider` takes the hint once at load, strips it from
  the address and, with no session, goes to Google with `login_hint` and no
  chooser. The hint is never trusted: binding decides who gets in.
- **Installable (PWA).** `vite.pwa.ts` (build plugin, no dependency) emits
  `manifest.webmanifest` and `sw.js`; `src/pwa.ts` registers it, keeps the
  browser's install offer, and `components/UpdatePrompt` offers a waiting build.
  `components/InstallApp` is the Install button (nav foot beside Collapse;
  a dismissible banner atop the phone navigation): the browser's dialog where
  it has one, else steps from `lib/install.ts`; hidden when running installed. The worker caches the
  app's own files only, **never a Supabase response**, and stays inside its
  own folder (sibling apps share the origin). A page load is answered from
  the stored build (the network only when nothing is stored), so a deploy
  reaches people through `UpdatePrompt`: see §10 on migrations. Not
  registered on the public job page (`#/careers`). Icons in `public/icons/`.
- **The built page locks itself down.** A Content Security Policy is added at
  build time (`vite.config.ts`, which also preconnects to Supabase) and the app refuses to run framed
  (`main.tsx`). A new external host (API, iframe, image, font) is added to
  that policy; `script-src` is never widened. No `console` in `src/` (lint).
- **Column-level grants are the write allow-list.** A new column on a writable
  table is not writable from the app until it is added to the `grant insert /
  update (...)` list — and should not be, if clients must not set it.

## 3. Layout

| Path | Role |
|---|---|
| `src/pages/` | One file per route. Fetches its own data, owns page state. Every page but the Dashboard loads as its own chunk (`src/lazyPages.ts`, through `components/lazyPage`: reloads once if a deploy removed a chunk; everyone's own pages are preloaded when idle). |
| `src/pages/employee/` | The employee record's tabs but Details and Documents (overview, leaves, salary, performance, equipment, reimbursements) and its onboarding / offboarding card; `EmployeeForm.tsx` hosts them. Each reads its own data when opened (`useTabData`). |
| `src/pages/home/` | Dashboard, handbook, resources, profile — everyone. |
| `src/pages/company/` | Company settings pages (company admins; the KPIs, Expectations, Leaves, Holidays and Announcements pages also HR). |
| `src/pages/leaves/` | Leaves pages: own leaves, requests to approve. |
| `src/pages/hiring/` | Job openings list and form (HR); applications board and its dialog. |
| `src/pages/hr/` | Human Resources pages: onboarding and offboarding lists and details (HR, and managers). |
| `src/pages/finance/` | Finance pages: payroll list and one payroll, reimbursements (HR, finance admins, company admins); my reimbursements (whoever HR allows to claim). |
| `src/pages/operations/` | Operations pages (HR, finance admins, company admins): equipment list and one item. |
| `src/pages/performance/` | Performance: the tabbed page (Me, My team, People), one review, one person's history. |
| `src/pages/configuration/` | Configuration pages: the onboarding and offboarding checklists (one page, by kind; company admins); vendors (HR, finance admins, company admins); guides (company admins). |
| `src/pages/public/` | Pages served without sign-in (the careers list and the public job page). |
| `src/components/` | Shared UI: app shell (with `ThemeModeSwitch`, light / dark / system), documents panel, rich text, small common pieces. |
| `src/theme.ts` | MUI theme (light and dark), its provider settings, `readableInk`, and the branded (always light) variant the public page uses. |
| `src/auth/` | `AuthProvider` — session, employee binding, role flags (on a session restored from the device, asked beside `bind_employee`; after it on a fresh sign-in). |
| `src/lib/` | Supabase client, domain types, constants/formatters, company-config helpers. |
| `supabase/migrations/` | Ordered, timestamped changes, applied by `supabase db push`. |
| `supabase/functions/` | Edge Functions (Deno), deployed by hand with `supabase functions deploy`; the only code that holds the service role key. |
| `supabase/schema.sql` | The **whole current database** in one file. Kept in step with the migrations. |
| `scripts/check-schema.sh` | Proves `schema.sql` equals the migrations (`yarn check:schema`). |
| `test/` | Behaviour tests: plain scripts run by `vite-node` in jsdom against an in-memory Supabase mock. |
| `.github/workflows/deploy.yml` | Lint, typecheck, test, build, then deploy to GitHub Pages on push to `main`. |

## 4. Routes and pages

- `/careers` and `/careers/:id` — **public**, matched in `src/App.tsx` before
  the sign-in gate: the open jobs taking applications as cards, and one open
  job with the application form; both branded (`?branding=off` drops the top
  bar only, kept on links between them). Use no session.
- `/jobs` offers the careers page link (with and without branding).
- Otherwise no session → `Login` (Google; email and password, with a reset
  link, for password logins); no other routes exist until signed in.
- `/dashboard` — everyone; the landing page. A banner while on a PIP
  (`PipBanner`), then *To do*
  (`components/Todos.tsx`, builders in `lib/todos.ts`: performance reminders, PIPs, low peer reviews,
  self-ratings, leave to approve, claims to approve / process / disburse, one nudge per
  onboarding / offboarding section left — a department's to the manager in
  it, the rest to HR — offboarding details and sign-off, each open payroll's next
  step and a start nudge from the 25th, appraisals to approve, equipment
  requests waiting; hidden when
  empty), own scores (*My performance*: performance, KPI and
  expectation scores, each KPI's and expectation's average over own submitted
  reviews; the designation's current KPIs and expectations always listed,
  unscored until rated), pinned announcements (body
  only; *View all* opens the drawer in `components/Announcements.tsx` with the
  last 4 months') beside who's off (`who_is_off`, avatars: today, next 30 days),
  celebrations this week (`celebrations`, Mon–Sun: one card, birthdays and
  work anniversaries split by a divider, each only when it has someone),
  own upcoming leave (no balance) beside upcoming holidays, then the company values
  (static, in `components/CompanyValues.tsx`).
- `/resources` — everyone: tab *Work ethics* (the remote work &
  collaboration guidelines, static, in `components/WorkingGuidelines.tsx`),
  then the viewer's own business function's guides (company admins: a tab
  per function); tab in `?tab=`. `/resources/guides/:slug` — one guide's doc
  in an iframe (a shared link through its `/edit` view, so Google commenters
  can comment); back to Resources if RLS hides it or it has no link.
- `/handbook` — everyone: the Google Doc handbook in an iframe (its `/preview`
  URL, from `constants.ts`). `/profile` — everyone: own record, read-only (RLS: a member reads only their own row); tabs *Profile*, *Equipment* (own equipment via `my_equipment`: identifier, description, date; own waiting requests via `my_equipment_requests`; *Request equipment* via `equipment_request`), *Salary* (own approved salaries via `my_salaries`: current, then history), *Payslips* (own disbursed payroll lines via `my_payslips`; breakdown dialog and PDF), tab kept in `?tab=`.
- `/employees` — HR list of employee records. HR only.
- `/appraisals` — HR: salary revisions by status (`?status=`, drafts by
  default); write drafts, send for review; company admins approve / reject.
  A name opens that person's salary history. Never your own (RLS).
- `/employees/new`, `/employees/:id` — `EmployeeForm`: create/edit a record;
  on edit, tabs in `?tab=`: *Overview* (default: what needs attention, a card
  per area), *Details* (the form), *Documents* (deleted ones behind *Show
  deleted*), and *Leaves*, *Salary* (appraisals, payroll lines),
  *Performance*, *Equipment*, *Reimbursements* — read-only, linking to the
  pages that act, but for HR feedback and the claim dialog. On the viewer's
  own record, what RLS hides from them is said to be, not shown as empty. Roles, and on edit the company email, are only sent
  by company admins, as is the sign-in method; delete and, for a password
  login, *Set password* are company-admin only. Details are in sections
  (status first); *Manager* is the person's org chart place, written to
  `org_chart_nodes` after the record (HR's writes, as on the chart). On the overview, a card shows the
  onboarding and latest offboarding (link, or start where the RPC allows);
  creating someone joining offers the onboarding, and a status change to
  notice / left / terminated with none offers the offboarding.
- `/org-chart` — everyone. Reads `employee_directory`; HR can place, move and
  remove people.
- `/performance` — everyone; tabs in `?tab=`: *Me* (own scores over time,
  then a quarter at a time: reviews, self-ratings, anonymised peer feedback,
  HR feedback, own feedback on the manager), *My team* (managers:
  reports' reviews for a month, `?month=`, start one), *Peer reviews*
  (anyone asked for one: their forms), *People* (HR: everyone due a review),
  *PIPs* (HR: suggested, current, past), *Peer cycles* (HR: each quarter's
  peer reviews, set one up), *Manager
  feedback* (HR: a month's feedback on managers, `?tab=manager`, and its
  questions). The *Me* tab starts with the current 1:1 (`my_one_on_one`):
  due date, one's self-rating, the review's state, and one's feedback on the
  manager; then earlier months still to rate oneself for. *My team*
  and the review form show the due date prominently. `/performance/reviews/:id`
  — everyone (RLS decides): the form for the current manager while a draft,
  read-only otherwise (submit asks to confirm); acknowledge (the employee).
  `/performance/people/:id` — HR and managers: one person's report and reviews,
  plus private notes for their current manager and (HR, not their own) HR
  feedback. HR's trend there includes peers' ratings; a manager's doesn't.
  `/performance/self/:id` — everyone (RLS decides): one self-rating, editable
  by its author until submitted. The review page shows it beside the review
  once both are in.
  `/performance/peer/:id` — everyone (RLS decides): one peer review form,
  editable by its reviewer while open and unsubmitted. `/performance/cycles/:id`
  — HR: a cycle's due date, questions (draft only), who reviews whom, open /
  close / delete, responses with names. `/performance/manager-feedback/:id` —
  everyone (RLS decides): one feedback-on-manager form, editable by its
  author until submitted or the quarter ends; read-only for HR.
- `/performance/pips/new` (`?employee=`) — HR: write a PIP.
  `/performance/pips/:id` — everyone (RLS decides): a draft is the form (HR);
  else the plan: acknowledge (employee), check-ins (manager, HR), close /
  extend / cancel (HR). Also shown on the *Me* tab, the person page and the
  employee record (`PipSection`).
- `/leaves` — everyone: own balance and requests; apply and cancel; the year's holidays.
- `/leaves/requests` — HR, and managers (direct reports in the org chart):
  approve/reject; HR also records leave, changes dates, cancels.
- `/jobs`, `/jobs/new`, `/jobs/:id` — HR: job openings; the form (with the
  rich text editor) is lazy-loaded.
- `/applications` — HR and hiring teams: one job's board (`?job=` required,
  defaults to the one last picked on the device, else the first), open application in `?application=`; HR also
  *Add application* (`AddApplicationDialog`) for a CV received elsewhere.
- `/hr/onboarding` — HR and managers (RLS: their reports'): onboardings by
  status (`?status=`, in progress by default). `/hr/onboarding/:id` — one
  onboarding's checklist; tick (managers: their own department's tasks),
  complete or cancel (HR). `/hr/offboarding` — HR and managers (RLS: never their own):
  offboardings by status (`?status=`). `/hr/offboarding/:id` — details
  (HR), tick tasks, sign off, cancel (HR).
- `/finance/payroll` — HR, finance admins, company admins: payrolls by month,
  start a new one. `/finance/payroll/:id` — one payroll's lines: edit, add,
  remove (draft only), status moves, CSV download (built in the browser).
- `/finance/reimbursements` — HR, finance admins, company admins: tab
  *Claims* (everyone's, by `?status=`; review by default for HR, approved
  for finance; a row opens the claim and its actions), tab *Who can claim*
  (HR: the flag per person), tab in `?tab=`. `/reimbursements` — whoever
  HR allows to claim (flag read at sign-in), and payroll roles: own claims
  (payroll roles: also those they made), new claim with receipts (payroll
  roles: *Claim for* anyone, themselves by default), withdraw while in review.
- `/operations/equipment` — HR, finance admins, company admins: equipment
  (`?status=` filter, search). `/operations/equipment/new`, `/:id` — details,
  invoice and photo, delete (a request: *Decline*); assign / reassign /
  unassign, history.
- `/configuration/vendors` — HR, finance admins, company admins: add, edit;
  delete is company-admin only.
- `/company/departments`, `/company/designations`, `/company/branding`,
  `/configuration/onboarding`, `/configuration/offboarding`,
  `/configuration/guides` (add, edit, delete the Resources guides) —
  company admins only. The checklists filter by department in `?department=`
  (its sections and everyone's).
- `/company/leaves` — HR: tabs *Types* (default yearly quota per type) and
  *Quotas* (per-person overrides for a year); tab kept in `?tab=`.
- `/company/kpis`, `/company/expectations` — HR: a designation's KPIs
  (with weights) and expectations (`?designation=`).
- `/company/holidays` — HR: a year's holidays (year picker); add, edit, delete.
- `/company/announcements` — HR: write, pin, unpin, delete; lazy-loaded (rich
  text editor).
- Unknown paths redirect to `/dashboard`.
- Gating is by **not registering** routes in `src/App.tsx`; the nav in
  `components/Layout.tsx` hides the same items (`hrOnly`, `approversOnly`,
  `hiringTeamOnly`, `companyAdminOnly`, `payrollOnly`, `operationsOnly`, `claimantsOnly`, per item; a section with no visible items is hidden).

## 5. Shared state

| Provider | Supplies | Scope |
|---|---|---|
| `AuthProvider` | `loading`, `employee`, `error`, `isHr`, `isCompanyAdmin`, `isFinance`, `canManagePayroll`, `canManageOperations`, `canClaimReimbursements`, `isManager`, `isHiringTeam`, `recovering`, `endRecovery`, `signIn`, `signInWithPassword`, `signOut` | Whole app |

- A Supabase session alone is not a login: after sign-in the provider calls
  `bind_employee`; no row back → error shown and the user is signed out.
- `isManager` (has direct reports in the org chart) is read once at sign-in;
  it only gates the leave requests page, the *My team* tab, the person
  page and the onboarding and offboarding pages — RLS decides what a manager
  sees.
- `isHiringTeam` (hiring manager or interviewer on any job, RPC
  `on_hiring_team`) is read the same way and only gates the applications page.
- `canClaimReimbursements` is the bound row's flag or a payroll role, so it
  too changes at the next sign-in; it only gates *My reimbursements*.
- There is no other global state; pages load what they need.

## 6. Modules (`src/lib/`, `src/components/`)

- `supabase.ts` — the shared client (PKCE, so the hash stays free for the
  router) and the bucket names.
- `types.ts` — row shapes for the tables and the directory view. Update it with
  any column change.
- `people.ts` — how a person is described: job title, else designation
  (`titleOf`); both, where the level matters (`titleAndLevel`).
- `constants.ts` — company domain, handbook doc URLs, enum labels/colours (role, status,
  employment type), document types and upload limits, number/date formatting.
  Dates are plain `YYYY-MM-DD`, parsed as local time.
- `todos.ts` — the dashboard's to-dos: one builder per source deciding
  whether the next step is the viewer's (mirrors of the approval, checklist,
  sign-off and payroll rules), their order and due caption.
- `install.ts` — the device and browser (`detectDevice`), running installed
  or in a tab (`isStandalone`), the install steps for each (`installGuide`).
- `leaves.ts` — leave select with its type, who may approve a pending leave (mirror of `leave_decide`), client mirror of the working-day
  count (weekends and holidays out), holiday columns and helpers, year
  helpers, balance maths, leave and holiday error messages.
- `hiring.ts` — job select (named FKs), public careers and job URLs (and
  the `branding` param), logo URL, job and
  application error messages; application stages: transitions, reason and
  hiring-team rules (mirrors of the SQL), board columns, hire error messages;
  default interview questions, which moves need scores, the score maths;
  test files: limits, when one is needed or kept, attach / remove.
- `onboarding.ts` — onboarding selects (named employee FK), who may start one
  (mirror of `onboarding_start`), progress, overdue,
  grouping tasks by section (also offboarding's), who may tick a task (mirror
  of `can_tick_checklist_task`, both kinds), reorder helper, error messages.
- `salary.ts` — appraisal totals, months, the salary in force (mirror of
  `salary_on`), active / upcoming / past, change %, error messages.
- `offboarding.ts` — offboarding list select (names from the directory),
  leaving / working statuses and who may start one (mirrors of
  `employees_offboarding` / `offboarding_start`), the sign-off state (mirror
  of `offboarding_sign_off`), error messages.
- `payroll.ts` — payroll selects, the day the start nudge begins, which columns HR vs finance edit, client
  mirror of bonus / gross / net, totals, CSV building, file download, the
  payslip breakdown, error messages.
- `performance.ts` — review select with its lines, months and quarters,
  client mirrors of the goal rule (`review_goal_quarter`, what a draft rates
  and sets), the submit checks and the due date, the weighted overall score,
  the score summary across reviews (dashboard), review states and error messages.
- `performanceQuarters.ts` — feedback grouped by quarter (by the month
  reviewed; HR's by the day sent), the score trend by month or quarter,
  whose scores it has and their colours, peers' ratings only from closed
  cycles with enough responses.
- `selfReviews.ts` — self-rating select, the first month that has one (mirror
  of `self_review_first_period`), submit checks, states and error messages.
- `peerReviews.ts` — peer review selects, quarters and labels, a form's
  state (to do, overdue, submitted, missed), per-question averages, the
  question and response limits (mirrors of the SQL), who scored low in a
  closed cycle (HR's highlight), error messages.
- `pips.ts` — PIP select with its parts, who can be put on one, check-in
  dates and states, area and plan scores, the closing window and form checks
  (mirrors of the SQL), area ideas from reviews, error messages.
- `managerFeedback.ts` — feedback-on-manager select, when a month's form
  closes (mirror of `manager_feedback_closes`), a form's state, the question
  limits, error messages. The due date and its countdown are in
  `performance.ts`.
- `reimbursements.ts` — claim select, what a viewer may do to a claim
  (mirror of `reimbursement_move` / `_disburse`), the receipt and reference
  limits, file checks, reimbursements-bucket upload / remove, error messages.
- `payslip.ts` — the payslip PDF (jsPDF, imported dynamically so it loads
  only on download): logo and company details from branding.
- `branding.ts` — the company detail fields on branding (labels, limits,
  select list) and splitting a multi-line field.
- `equipment.ts` — equipment select (named vendor FK), vendor select with
  equipment count, the description limit, when it can be assigned (mirror of
  `equipment_assign`), open requests, IBAN normalising, equipment-bucket
  upload / remove, error messages.
- `passwordLogin.ts` — password minimum (mirror of the function's), the
  password generator, and calling `set-password` with its error message.
- `guides.ts` — guide select, function summaries, turning a Google
  Docs / Sheets / Slides link into its embeddable address, the link check,
  a new guide's slug, error messages.
- `richText.ts` — DOMPurify allow-list sanitiser, plain-text excerpt, and
  styles shared by the editor and the view.
- `company.tsx` — helpers for the config pages: embedded-count reading, the
  designation-with-department select (names the FK explicitly), sorting, the
  designation picker's options, and mapping Postgres error codes to messages.
- `components/Layout.tsx` — app bar, role-filtered nav drawer, account menu
  (password logins: change password, also opened by a reset link).
- `components/Documents.tsx` — an employee's document list: upload to the
  private bucket, open via signed URL, soft delete, *Show deleted* toggle.
- `components/Leaves.tsx` — leave status chip, approval progress, balance
  cards, one person's leaves table, holiday list, and the apply / record / change-dates dialog (reads
  the year's holidays for its count).
- `components/Performance.tsx` — review state chip, the performance report
  (stat tiles, trend, month-by-month table) and review list, shared by the
  person page and the employee record; the ratings table (also in a quarter);
  the score summary (dashboard).
- `components/PerformanceTrend.tsx` — the scores-over-time chart (manager,
  self, and by quarter peers), on the Me tab and in the report.
- `components/QuarterlyFeedback.tsx` — the Me tab's feedback by quarter,
  every kind under each.
- `components/ReviewLines.tsx` — the KPI, expectation and goal progress
  inputs shared by the review and the self-rating, with the other side's
  rating beside each once both are in.
- `components/SelfReviews.tsx` — self-rating state chip, the *Rate yourself*
  button, earlier months still to do (Me tab), and the list of submitted ones.
- `components/PrivateNotes.tsx` — a manager's one private note about a report
  (a text block, saved on blur or Save); on the review form and the person
  page, for the current manager only.
- `components/HrFeedback.tsx` — feedback from HR: one item (acknowledged by
  the employee on the Me tab), and HR's list for one person, to write and
  delete (person page, employee record).
- `components/Money.tsx` — `Money` (an amount, blurred while hidden) and
  `MoneyToggle` (the header's eye and the blur styles); the choice is in
  `components/useMoneyHidden.ts`, kept per browser.
- `components/Salary.tsx` — the salary in force and the salary history table;
  shared by the profile, appraisals and the employee record.
- `components/PeerReviews.tsx` — a reviewer's forms list, HR's cycles list
  and set-up dialog, a subject's responses with names (HR), and the subject's anonymised peer feedback (Me tab).
- `components/Pips.tsx` — PIP status chip, the dashboard's banner, one
  person's plans (`PipSection`), HR's tab.
- `components/ManagerFeedback.tsx` — the employee's current 1:1 card (Me tab:
  due date, their self-rating, their review's state, their feedback on the manager), and HR's
  tab: who owes feedback for a month, averages per manager with names, the
  questions.
- `components/Careers.tsx` — the public careers pages' frame (branded theme,
  top bar unless `?branding=off`) and perks; their hooks (branding, the
  param, page title) in `components/useCareers.ts`.
- `components/Reimbursements.tsx` — claim status chip, claims table, and the claim dialog
  (details, receipts, history, and the viewer's actions: withdraw, approve,
  reject, process, disburse); shared by both reimbursement pages and the employee record.
- `components/Todos.tsx` — the dashboard's *To do* card: reads what the
  viewer's roles may act on and lists the nudges, overdue first.
- `components/RichText.tsx` — TipTap editor with toolbar (heavy: only the
  lazy job form and announcements pages import it). `components/RichTextView.tsx` — sanitised read-only HTML.
- `components/common.tsx` — logo, avatar, status chips, page header, confirm and
  form dialogs.

## 7. Data model (conceptual)

Full detail in `supabase/schema.sql`.

- **Roles** — `app_role` enum on the employee row: `member`, `hr_admin`,
  `finance_admin`, `company_admin`. HR = HR admin or company admin
  (`is_hr`); Finance = finance admin or company admin (`is_finance`); payroll
  = either (`can_manage_payroll`), and so are equipment and vendors
  (`can_manage_operations`). A finance admin is otherwise a member.
  Only a company admin may assign or change a role, change a company
  email, or set or change the sign-in method (trigger).
- `employees` — the person and their login. `employee_number` unique, set
  by HR (blank on insert: highest plus one, by `employees_guard`);
  `user_id` set only by `bind_employee`, not client-writable.
  `login_method` (`google`, the default: company domain only; `password`:
  an outside address only, check constraint). Statuses
  `probation` / `extended_probation` / `active` / `notice_period` may log in (`is_login_status`).
  `can_claim_reimbursements` is set by HR. Linked to a department and a designation (both optional; a designation needs
  its department, and the FK keeps them consistent). The designation is the
  level (pay, KPIs, expectations); `job_title` (free text, optional, HR; from the
  job's title on hire) is what they do, and what identifies them to others,
  the designation standing in when blank. HR reads/writes all; a
  member reads only their own row.
- `employee_documents` — metadata for files in the private `employee-docs`
  bucket at `<employee_id>/…`. Soft delete only: no client delete grant (rows
  go only by cascade with the employee), and the storage policy removes a
  file only once no row points at it. HR reads deleted rows; the employee
  doesn't.
- `org_chart_nodes` — one row per placed person with an optional manager;
  trigger refuses cycles. `org_chart_remove` lifts a person's reports to their
  manager.
- `leave_types` (default yearly quota, null = no limit; inactive = can't apply)
  and `leave_quotas` (per employee, type and year override). Everyone reads
  types; HR writes both; employees read their own quotas.
- `holidays` — name and date range within one year (name unique per year).
  Everyone signed in reads; HR writes. `holidays_recount` trigger recounts
  the days of leaves over a changed holiday's old and new dates.
- `leaves` — one request. Working days from `leave_days` (Mon–Fri, not a
  holiday, half days), set by `leaves_guard` on every write, not
  client-writable. `leaves_guard` trigger stamps creator, approvals when HR records
  for someone, and date edits; refuses overlaps, over-quota, inactive types,
  self-edits; flips `pending` → `approved` once HR and the org-chart manager
  (if any) have approved. Visible to the employee, their manager
  (`is_manager_of`) and HR. Clients insert and HR updates dates only; status
  moves via `leave_decide` (approve/reject; never one's own, except a
  company admin approving theirs, as HR and manager at once) and
  `leave_cancel`.
  `leave_balances` returns quota/approved/pending per type for one person-year.
  `who_is_off` — everyone's dashboard: approved leave of login statuses,
  today to 30 days out, name and dates only (no type or reason).
  `celebrations` — everyone's dashboard: birthdays (date of birth set) and
  joining anniversaries (a year on) of login statuses, this week (Mon–Sun);
  name, the coming date and an anniversary's years, never the date of birth.
- `departments` → `designations` → `kpis` and `expectations` — company
  config; everyone reads, company admins write departments and designations,
  HR KPIs and expectations. A department has a `business_function` enum (production, growth,
  operations; null only for departments made before it). Names unique case-insensitively within their parent. Deleting cascades down the config
  but is refused while employees or job openings are linked.
- `job_openings` (+ `job_opening_interviewers`, `manager_id`) — HR manages;
  the job's hiring team (manager, interviewers; `is_hiring_team`) reads it. Department and designation required, kept consistent by the same
  composite FK as employees. Public only while `open`; takes applications
  until `due_date`, and only then listed (`job_postings`). `created_by` stamped by trigger. Its interview
  questions (1–10, five defaults) are what each interview rates.
- `job_applications` — written only by `submit_application` (security
  definer, callable by anon) and `application_add` (HR: an open job, due
  date or not, into screened / shortlisted / test / interview 1, with a
  move from new in the timeline; `added_by` stamped): the applicant gives current salary (PKR or
  USD) and expected salary, and optionally current benefits, reason for
  switching, notice period and a note. HR fills in or corrects all but the
  expected salary and the note, and writes notes, only by
  `application_set_hr_details`; the salaries, benefits
  and notes are read through `application_hr_details` (HR and the hiring
  manager). `stage` (enum, starts `new`) changes only via
  `application_move` (allowed steps in `application_next_stages`; text
  required per `application_stage_needs_reason`), `application_hire` (to
  hired) and HR's `application_undo`. Visible to HR, and to the hiring team from screened
  through cleared (`can_see_application`); the team moves only out of
  screened (to shortlisted or rejected, `application_team_next_stages`),
  shortlisted, test and interviews. `application_stage_events` is the
  timeline (moves and undos, undone moves kept); a move on from the test
  carries its score, one on from an interview a 1–5 rating per question
  (questions copied in), both required by `application_move` except to
  abandoned. The app's percentages (`hiring.ts`) leave out the test and
  undone moves. CV in the private
  `job-applications` bucket at `<job_opening_id>/…`, where the storage policy
  only lets anyone upload while that job takes applications (HR: while it
  is open; HR also removes a CV no application points at), and reads follow
  who can see the application. A job with
  applications can't be deleted.
- `application_test_files` — the submitted test (1–3 files, needed by
  `application_move` to go on from the test except to rejected / abandoned),
  in the private `application-tests` bucket at `<application_id>/…`.
  Attached and removed by HR or the job's hiring manager while they see the
  application (`can_attach_test_files`), at any stage; the last one stays once
  moved on from the test (`application_passed_test`). Read by whoever sees
  the application.
- `onboarding_template_sections` → `onboarding_template_tasks` — the
  checklist. A section may name a department (null = everyone; names unique
  per department); a person gets everyone's and their department's. HR reads, company admins write; `sort_order` set by trigger (last)
  and changed only by the reorder RPCs, which take every id.
- `onboardings` (+ `onboarding_tasks`) — one per employee, created only by
  `application_hire` or `onboarding_start` (HR, someone joining); due the day
  after joining. Tasks link to their
  checklist task and keep its section's department; while in progress
  `onboarding_sync` keeps them in line with the checklist (adds, renames,
  order, removals; ticks kept). Status `in_progress` → `completed` /
  `cancelled` (reason required). Visible via `can_see_onboarding`: HR and the
  org-chart manager. Ticked by HR, or the manager for their own department's
  tasks (`can_tick_checklist_task`); completed / cancelled by HR. No client
  writes. Cascades away with the employee.
- `offboarding_template_sections` → `offboarding_template_tasks` — the
  offboarding checklist; same rules as onboarding's (migration seeds a
  starter one).
- `offboardings` (+ `offboarding_tasks`) — at most one in progress per
  employee (partial unique index), closed ones kept; started by
  `employees_offboarding` or `offboarding_start` (HR; date of separation as
  the last day, reason terminated for someone terminated); tasks kept in line with the checklist like
  onboarding's (`offboarding_sync`; a task added clears sign-offs). Reason
  and last working day set by HR. Tasks ticked by HR, or the org-chart
  manager for their own department's; sign-off (HR, and the
  manager resolved at the time, if any) needs every task, both details and
  the last day reached; unticking or changing details clears sign-offs. The
  last sign-off completes it and sets the employee's status (left /
  terminated) and date of separation. Visible via `can_work_offboarding`:
  HR and the manager, never the employee. No client writes. Cascades away
  with the employee.
- `payrolls` — one per month and year (any status), never deleted (no
  grant); any number may be open at once. Status `draft` → `review` →
  `approved` → `processed` → `disbursed` only via `payroll_move` (approve
  and back to draft: company admin; processed and disbursed: finance);
  `payroll_create` adds everyone
  who may log in. `payroll_items` — one line per person; name and number
  copied in, bonus / gross / net are generated columns, kept (employee id
  nulled) if the employee is deleted; advance salary adds to gross, except
  on lines flagged `advance_deducted` (payrolls run before that rule; not
  client-writable). `payroll_items_guard`: changes only
  while draft, HR's columns vs finance's, only login statuses added,
  basic and contractual from the salary in force that month (`salary_on`),
  else carried from the latest earlier payroll, as the allowance always is. Payroll roles
  only (RLS). `my_payslips` — the caller's own lines on disbursed payrolls,
  without remarks; the only way an employee reads payroll data.
- `salary_revisions` — appraisals: employee, starting month (first day),
  basic, contractual, note. `draft` → `review` → `approved`, or rejected
  back to draft (reason kept), only via `salary_revision_move` (review: HR;
  approve / reject: company admin). One open per employee (partial unique
  index); approved ones are final and the history, and the one in force is
  the latest approved whose month has come (`salary_on`, derived — no job).
  `salary_revisions_guard`: drafts only, never your own, not someone who
  has left, month after the latest approved; creator stamped. HR reads all
  but their own (RLS); `my_salaries` — the caller's own approved ones,
  without notes. Cascades away with the employee.
- `vendors` — name (unique case-insensitively), description, bank, IBAN
  (format checked). Operations roles read and write; only company admins
  delete, refused while equipment is linked.
- `equipment` — identifier (unique case-insensitively), one-line
  description, status enum, purchase date, request date, vendor, invoice and
  photo in the private `equipment` bucket. Identifier and purchase date may
  be blank until assigned (`equipment_assign` needs both; the guard keeps
  them while held). `name` is a legacy copy of description for the previous
  build, kept equal by `equipment_guard`; drop it in a later change.
  `assigned_to` / `assigned_on` / `requested_by` not client-writable.
  `equipment_guard` stamps `created_by`, refuses retired / sold with a
  holder. Operations roles only (RLS). `equipment_request` — anyone signed
  in: a requested row, dated today, `requested_by` them; assigning makes it
  active, declining deletes it. `equipment_assignments` — the history, one
  open row per item; written only by `equipment_assign` / `_unassign`.
  Deleting the employee unassigns (FK set null) and drops their history
  rows. `my_equipment` (the caller's items: identifier, description, date)
  and `my_equipment_requests` (their requests never yet assigned) are the
  only ways an employee reads equipment.
- `reimbursements` — one claim: description, expense date, amount, 1–3
  receipt paths in the private `reimbursements` bucket at
  `<employee_id>/…`, and who made it (`created_by`). Status `review` → `approved` → `processed` →
  `disbursed`, or `rejected` (reason) / `withdrawn`, only via
  `reimbursement_move` / `reimbursement_disburse` (transaction date, and a
  reference or proof file). `reimbursements_guard` (insert): the caller
  claims for themselves while allowed (`can_claim_reimbursements()`: the
  flag or a payroll role) or is a payroll role, the employee may log in,
  date not in the future, receipts uploaded in their folder and on no
  other claim; stamps `created_by`. RLS: the employee their own, payroll
  roles all; insert for oneself, or payroll roles for anyone. Bucket: the
  employee uploads to their folder, payroll roles to anyone's; a file
  goes only while no claim points at it. Cascades away with the employee.
- `performance_reviews` (+ `performance_review_kpis`,
  `performance_review_expectations`) — one per employee and reviewed month
  (`period`, first day), due the 10th of the next month (generated).
  `review_start` (the org-chart manager, a month that is over, someone who
  may log in and had joined); `review_sync` keeps a draft's KPIs and
  expectations in line with the designation's (triggers on KPI / expectation
  and designation changes; ratings kept). While a draft, the current manager updates evaluation, feedback, goal
  and ratings (RLS + column grants). `review_submit` checks completeness and
  order (earlier drafts first), keeps or clears the goal fields by the goal
  rule (`review_goal_quarter`; one goal per person and quarter, partial
  unique index) and stamps `late` on the first submit. HR reads all but
  their own drafts, the manager all of their report's, the employee their
  own once submitted and self-rated for that month (`own_review_open`). `performance_due` lists who is due a review for a
  month (HR everyone, a manager their reports). Days follow
  `company_today` (Pakistan time). Cascades away with the employee.
- `self_reviews` (+ `self_review_kpis`, `self_review_expectations`) — an
  employee's rating of themselves, one per person and month (`period`, due as
  the review, `late` after, never closes), from `self_review_first_period`
  (December 2026). Separate from reviews, so never in scores. `self_review_start`:
  last month's for whoever is due a review, or an earlier month's with a
  review. `self_review_sync` keeps drafts in line with the designation and the
  quarter's goal (the triggers `review_sync` runs on, and both submits). RLS:
  the author their own; once submitted, the manager after that month's review
  is (`can_read_self_review`), and HR who aren't their manager.
  `my_self_reviews_due` — the caller's months still to do. `performance_due`
  and `my_one_on_one` carry whether it's in. Cascades away with the employee.
- `manager_notes` — one private note per manager and report (unique), for
  1:1s. Author stamped by trigger, not client-writable; every policy is
  author only (not the employee, not HR); insert also needs
  `is_manager_of`. Only the text is editable. Never joined into reviews.
- `hr_feedback` — HR's feedback to one employee, with a `feedback_kind`
  label. HR inserts (not to themselves) and deletes; no update grant, so
  never edited; author stamped by trigger. HR and the employee read it, not
  the manager. `hr_feedback_acknowledge` is the employee's only write.
- `peer_review_cycles` (one per year and quarter, `draft` → `open` →
  `closed`) → `peer_review_questions` (3–5 to open; changed only while
  draft, by trigger) and `peer_review_assignments` (subject, reviewer, open
  feedback; HR adds and removes until closed, not submitted ones; never
  self; `added_by` stamped) → `peer_review_answers` (made by the database
  on open, or on adding to an open cycle; the reviewer writes rating and
  comment while open and unsubmitted). HR reads all but responses about
  themselves; a reviewer their own forms once opened. `my_peer_feedback` —
  the subject's responses from closed cycles with two or more, no reviewer,
  shuffled. HR may make themselves a subject: they read only the reviewers
  they picked and how many submitted (`my_peer_reviewers`), and take one back
  only in a draft (`my_peer_reviewer_remove`). `is_peer_reviewer_in` / `peer_cycle_status_of` let the policies
  refer to each other without recursion.
- `manager_feedback_questions` (HR only; 3–5 kept by trigger; seeded) →
  `manager_feedback` (one per employee and reviewed month, `period`, with the
  manager at the time; due the 10th of the month after, generated, as the
  review) + `manager_feedback_answers` (the questions copied in). Made only
  by `manager_feedback_start`, for the current 1:1's month (a manager,
  joined by its 1st); the author writes the text and ratings until submitted
  or `manager_feedback_closes` (end of the month after), by trigger;
  `manager_feedback_submit` stamps `late` after the 10th. RLS: the author
  their own; HR all but feedback about themselves; never the manager.
  `manager_feedback_due` — HR: who owes it for a month, not rows about the
  caller. `my_one_on_one` — the caller's current 1:1: due date, manager, the
  review's state (not contents), their feedback's and their self-rating's.
- `pips` (+ `pip_areas`, `pip_check_ins`, `pip_check_in_ratings`,
  `pip_extensions`) — a performance improvement plan: `draft` → `active` →
  `passed` / `failed` (with outcome and last working day) / `cancelled`; one
  open per employee (partial unique index), closed ones kept. `pip_start`
  makes the check-in rows (`pip_check_in_dates`), `pip_extend` adds more; an
  area is rated 1–5 at each. Closing and extending open 7 days before the
  end. `employees_pips` trigger: leaving any other way cancels it. RLS: HR
  all but a draft about themselves; the employee and current manager once
  started. `pip_suggestions` — HR: whose last two scored reviews average
  below 2.5 (`review_score`, mirror of `overallScore`), unless set aside
  (`pip_suggestion_dismiss`, `pip_dismissals`: no client access) until the
  next review. Cascades away with the employee.
- `branding` — one row: logo path, primary colour, perks (jsonb checked by
  `valid_perks`), company details (names, address, internal / external
  emails and numbers, INC and NTN; payslips show them). Everyone signed in
  reads, company admins update; anon gets only logo, colour and perks via
  `public_branding`. Logo in the public `branding` bucket.
- `guides` — one per doc: slug, title, function, optional Google link,
  order. Company admins write them (RLS; the slug only on insert, no
  update grant); reads: company admins all, everyone else only
  `current_business_function()` — their department's. Who may comment on a
  doc is Google's sharing, not ours.
- `announcements` — rich-text body, optional `pinned_until` date, author
  stamped by trigger. Everyone signed in reads all (RLS); HR writes. The
  dashboard shows pinned ones (body only) and the drawer the rest.
- `employee_directory` — view of non-sensitive columns (names, not ids, for
  department/designation) for every logged-in employee. Bypasses employee RLS
  on purpose and gates on the caller being bound.
- `hook_before_user_created` — optional auth hook that refuses sign-up without
  a matching login-eligible record (any domain; `bind_employee` checks the
  method).
- `auth_user_ids_by_email` — service role only: lets `set-password` find an
  address's auth users.
- `set-password` (Edge Function) — company admins (`is_company_admin` as the
  caller) set a password-method employee's password: any auth user with that
  address is deleted and made again, confirmed, with the new password (ends
  its sessions; the row rebinds at next sign-in).

## 8. How things connect

- Sign-in: Google OAuth (PKCE), or email and password for a password login
  (user made by a company admin's *Set password*, via `set-password`) →
  `AuthProvider` sees a
  session → RPC `bind_employee` links auth user ↔ employee by company email
  and method → app renders with role flags (direct reports, hiring team).
  A session restored from the device asks for those beside `bind_employee`
  (the whole org chart's managers, kept only if read as a bound employee);
  a fresh sign-in, which may be binding for the first time, asks after it. A reset link (PKCE, same
  browser) signs in and fires `PASSWORD_RECOVERY` → set a new password.
- Document upload: storage upload → `employee_documents` insert (trigger stamps
  `uploaded_by`). Delete in the app = set `deleted_at` (trigger stamps
  `deleted_by`).
- Employee delete (company admin): delete row → cascades to documents, org
  chart node and reimbursements → remove their storage files (only then
  allowed).
- Leave: insert (`leaves_guard` validates) → `leave_decide` by HR and the
  manager, in either order → approved. Approvers are resolved from the org
  chart at decision time, not stored at application.
- Public application: `job_postings` (the list) → `job_posting` +
  `public_branding` → CV upload into the
  job's folder → `submit_application`, which re-checks the job and that the
  file is there.
- Branding save: upload new logo → update the row → remove the old file.
- Application stage: board reloads after `application_move` / `_undo`; if the
  application left what the viewer can see, the dialog closes.
- Hire (HR, from offer sent): `application_hire` with company email and
  joining date → employee (status joining, prefilled from the application and
  job) + onboarding + tasks (`onboarding_sync`) + stage event, in one
  transaction. Its undo is
  refused while that employee exists (a company admin deletes it first).
- Checklist edit, or an employee's department change → statement / row
  triggers run `onboarding_sync` / `offboarding_sync` on those in progress.
- Offboarding: HR sets status to notice period → `employees_offboarding`
  starts it (`offboarding_sync`) → HR sets details, HR and manager tick tasks →
  `offboarding_sign_off` by each → completed, employee left. HR may also
  start one from the record (`offboarding_start`). Status back to probation /
  extended probation / active, from notice, left or terminated, cancels it.
- Peer reviews: `peer_cycle_create` (HR) → questions edited, assignments
  added → `peer_cycle_open` (answers made) → reviewers save and
  `peer_review_submit` → `peer_cycle_close` → subjects read
  `my_peer_feedback`.
- The monthly 1:1: from the 1st, `my_one_on_one` shows the employee their
  1:1 and `performance_due` the manager theirs (no job) → the manager's
  review (`review_start` → `review_submit`), the employee's self-rating
  (`self_review_start` → `self_review_submit`) and *Give feedback*
  (`manager_feedback_start` → `manager_feedback_submit`), all due the 10th →
  once review and self-rating are both in, each reads the other's; HR reads the feedback.
- Monthly review: `review_start` (manager, from *My team*) → draft saved as
  the lines and review row are updated → `review_submit` → the employee, once
  self-rated, reads it and `review_acknowledge`s. Nothing reopens a submitted review.
- PIP: `pip_suggestions` (or HR's own call) → `pip_save` → `pip_start` →
  `pip_acknowledge`, `pip_check_in_submit` at each date → `pip_close` or
  `pip_extend`. Failed: `pip_close` sets the PIP first, then the employee's
  status, then fills in the offboarding.
- Reimbursement: receipts uploaded → insert (in review) → HR
  `reimbursement_move` approve → finance processed → proof uploaded (if
  any) → `reimbursement_disburse`. Uploads are removed if the insert or
  disbursal fails.
- Payroll: `payroll_create` → lines edited / added / removed while draft
  (`payroll_items_guard`) → `payroll_move` to review, approved, processed,
  disbursed (only then do payslips show).
- Equipment save: upload picked invoice / photo → insert or update the row
  (uploads removed if it fails) → remove the replaced files. Delete: row,
  then files. Holder names come from `employee_directory` (finance admins
  can't read `employees`).
- Pages talk to Supabase directly. The company config pages turn `23505` /
  `23503` / `42501` into user-facing messages via `company.tsx`.

## 9. Working in the repo

- **yarn** (v1) only — `yarn.lock` is the lockfile; never add a
  `package-lock.json`. CI runs `yarn install --frozen-lockfile`.
- `yarn dev` (5173) · `yarn build` (runs `tsc --noEmit` first) · `yarn lint`
  (oxlint, warnings fail) · `yarn typecheck` (app and tests) · `yarn test` ·
  `yarn check:schema` (needs local Postgres binaries on `PATH`).
- CI runs lint, typecheck, test and build; any failure stops the deploy.
  `check:schema` is local only.
- Tests (`test/`):
  - Each `*.test.ts(x)` is a script with a tiny reporter; exits non-zero on
    any failed check. `TZ` is pinned west of UTC so date bugs show.
  - `test/vite.config.ts` swaps `src/lib/supabase` for `test/mockSupabase.ts`:
    fixtures, real filtering, writes that stick, every call recorded,
    `failNext` to inject database errors. It does **not** enforce RLS,
    grants or triggers — the SQL does.
  - `test/app.tsx` mounts the real app (AuthProvider + routes) at a path as a
    signed-in fixture person, having loaded every lazy page first (a new one
    goes in `preloadAllPages`); `test/setup.ts` has jsdom and the
    click/type/choose helpers. Leave tests freeze today to the mock's date.
  - Tests are **behavioural**: who is offered what, and exactly what is sent.
    Add to them when changing a rule, a role boundary or a write.
- Env: `VITE_SUPABASE_URL`, `VITE_SUPABASE_ANON_KEY` — see `.env.example`. CI
  reads them from repository Variables.
- Vite `base: './'` so the build works under any Pages sub-path.

## 10. Changing the database

Every schema change is **three edits in the same change**:

1. A **new migration** in `supabase/migrations/`, named
   `YYYYMMDDHHMMSS_<what>.sql`, opening with a comment that says what changes
   and why. Never edit a migration that has shipped. It must keep the
   **previous build** working: the installed app opens from its stored build
   until someone takes the update. Add first; drop or rename what the old
   build reads in a later change.
2. The **same end state folded into `supabase/schema.sql`** — edit the table,
   function, grant or policy where it lives, as if it had always been that
   way. One-off data moves (backfills, renames of values) stay in the
   migration only.
3. `src/lib/types.ts` updated for any column change.

Then run `yarn check:schema`; it must pass before the change is done. If
Postgres is not available locally, say so rather than claiming it passed. If
the change adds a table or function the app calls, give the mock fixtures or
a stand-in for it and cover the app's use of it in `test/`.

Per migration, remember: grants for new columns, RLS on new tables (and
`revoke all … from anon, authenticated` first), `set search_path = ''` and
schema-qualified names in functions, revoke `execute` on functions clients
must not call.

---

## 11. Keeping the docs current

**`CLAUDE.md`, `README.md`, `supabase/schema.sql` and the tests ship in the
same change as the code they describe.** Treat them as code. Before calling a
change done: `yarn lint`, `yarn typecheck`, `yarn test` and, for a database
change, `yarn check:schema`.

Update **`README.md`** when a change alters anything a person using, setting
up or deploying the app would notice: modules and pages, the access model
table, setup steps, env vars, deploy steps, or the behaviour notes at the end.

Update **`CLAUDE.md`** when a change:

- adds, removes or renames a **route, page, provider, lib module or component
  shared across pages**;
- changes the **role matrix**, a permission boundary, or where a rule is
  enforced;
- adds or reshapes a **table, view, function or bucket**;
- changes the **build, check or deploy** commands or required env vars;
- changes **how modules connect** (a new provider, a new data flow).

Do **not** update `CLAUDE.md` for bug fixes, styling, copy, refactors inside a
module, or other implementation detail.

Rules for edits to this file:

- Keep it **pointers, not prose**. Bullets and tables only.
- Keep it **short** — if a section needs paragraphs, it belongs in `README.md`.
- Never paste code, signatures, column lists or line numbers into this file.
- Prefer editing an existing bullet over adding a new section.
