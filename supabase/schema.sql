-- ===========================================================================
-- Elevance People — complete database schema
--
-- The whole database as it stands after every file in supabase/migrations/:
-- types, tables, functions, triggers, privileges, row level security and the
-- storage bucket. Read this to know the database; read the migrations to know
-- how it got here.
--
-- Kept in step with the migrations: a change to the database is a new
-- migration AND the matching edit here, in the same commit. Only the end
-- state lives here — one-off data moves (backfills, renames) stay in their
-- migration.
--
-- Running it in the SQL editor of a fresh project gives the same database as
-- `supabase db push`. Use one or the other, not both: this file does not
-- record migration history, so a later `db push` would try to replay it.
-- ===========================================================================

-- ---------------------------------------------------------------------------
-- Types
-- ---------------------------------------------------------------------------
create type public.app_role as enum ('company_admin', 'hr_admin', 'finance_admin', 'member');
create type public.employment_type as enum ('full_time', 'part_time', 'freelance', 'contract');
create type public.employee_status as enum
  ('joining', 'probation', 'extended_probation', 'active', 'notice_period', 'left', 'terminated');
-- How a person signs in: their @elevancelabs.com Google account, or (for
-- someone without one) an outside address with email and password.
create type public.login_method as enum ('google', 'password');
create type public.leave_status as enum ('pending', 'approved', 'rejected', 'cancelled');
create type public.job_opening_status as enum ('draft', 'open', 'on_hold', 'closed');
create type public.application_stage as enum (
  'new', 'screened', 'shortlisted', 'test', 'interview_1', 'interview_2', 'interview_3',
  'cleared', 'shelf', 'offer_sent', 'hired', 'rejected', 'abandoned', 'declined');
create type public.onboarding_status as enum ('in_progress', 'completed', 'cancelled');
create type public.offboarding_status as enum ('in_progress', 'completed', 'cancelled');
create type public.offboarding_reason as enum ('resigned', 'terminated', 'contract_ended', 'other');
create type public.payroll_status as enum ('draft', 'review', 'approved', 'processed', 'disbursed');
create type public.salary_revision_status as enum ('draft', 'review', 'approved');
create type public.equipment_status as enum ('requested', 'active', 'faulty', 'retired', 'sold');
create type public.review_status as enum ('draft', 'submitted');
create type public.feedback_kind as enum ('appreciation', 'improvement', 'general');
create type public.peer_cycle_status as enum ('draft', 'open', 'closed');
-- A performance improvement plan: written by HR (draft), running (active),
-- then passed, failed or cancelled. What follows a failed one.
create type public.pip_status as enum ('draft', 'active', 'passed', 'failed', 'cancelled');
create type public.pip_outcome as enum ('notice_period', 'termination');
-- What a department does for the company; groups the Resources page's guides.
create type public.business_function as enum ('production', 'growth', 'operations');
-- A reimbursement claim: in review, then approved by HR, processed and
-- disbursed by finance; or rejected, or withdrawn by its employee.
create type public.reimbursement_status as enum
  ('review', 'approved', 'processed', 'disbursed', 'rejected', 'withdrawn');

-- ---------------------------------------------------------------------------
-- Company configuration: departments, designations (each in a department),
-- and KPIs and expectations (each for a designation). Every logged-in
-- employee reads them; company admins write departments and designations,
-- HR (HR admins and company admins) KPIs and expectations.
-- ---------------------------------------------------------------------------
create table public.departments (
  id          uuid primary key default gen_random_uuid(),
  name        text not null check (name = trim(name) and name <> ''),
  description text,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  -- Null only for departments made before functions existed; the app asks
  -- for one on every save.
  business_function public.business_function
);
create unique index departments_name_key on public.departments (lower(name));

-- Deleting a department deletes its designations (and their KPIs), but is
-- refused while any employee is still linked to it.
create table public.designations (
  id            uuid primary key default gen_random_uuid(),
  department_id uuid not null,
  title         text not null check (title = trim(title) and title <> ''),
  description   text,
  created_at    timestamptz not null default now(),
  updated_at    timestamptz not null default now(),
  -- Named explicitly: the app embeds departments through this exact FK
  -- (src/lib/company.ts), because employees also references departments.
  constraint designations_department_id_fkey foreign key (department_id)
    references public.departments (id) on delete cascade,
  -- Target of employees (designation_id, department_id), which keeps an
  -- employee's designation inside their department.
  constraint designations_id_department_key unique (id, department_id)
);
create unique index designations_title_key on public.designations (department_id, lower(title));

create table public.kpis (
  id             uuid primary key default gen_random_uuid(),
  designation_id uuid not null,
  name           text not null check (name = trim(name) and name <> ''),
  description    text,
  target         text,
  -- Percentage share of the designation's KPIs. Optional; not forced to sum to 100.
  weight         numeric(5, 2) check (weight > 0 and weight <= 100),
  created_at     timestamptz not null default now(),
  updated_at     timestamptz not null default now(),
  constraint kpis_designation_id_fkey foreign key (designation_id)
    references public.designations (id) on delete cascade
);
create unique index kpis_name_key on public.kpis (designation_id, lower(name));

-- Short statements of what the designation is expected to do; each is marked
-- met or not in a monthly review.
create table public.expectations (
  id             uuid primary key default gen_random_uuid(),
  designation_id uuid not null,
  title          text not null check (title = trim(title) and title <> '' and length(title) <= 300),
  created_at     timestamptz not null default now(),
  updated_at     timestamptz not null default now(),
  constraint expectations_designation_id_fkey foreign key (designation_id)
    references public.designations (id) on delete cascade
);
create unique index expectations_title_key on public.expectations (designation_id, lower(title));

-- ---------------------------------------------------------------------------
-- People
-- ---------------------------------------------------------------------------

-- The employee record is also the login: a Google user (or, for a password
-- login, an email user) is bound to the row with the same company_email and
-- login_method (see bind_employee). Column order matches the
-- migrated database (department_id / designation_id were added last).
create table public.employees (
  id                 uuid primary key default gen_random_uuid(),
  -- Set by HR (unique); left out, the next after the highest (employees_guard).
  employee_number    integer not null unique check (employee_number > 0),
  user_id            uuid unique references auth.users (id) on delete set null,
  full_name          text not null check (length(trim(full_name)) > 0),
  company_email      text not null unique,
  date_of_joining    date not null,
  date_of_separation date,
  personal_email     text,
  phone              text,
  cnic_number        text,
  cnic_expiry        date,
  dob                date,
  bank               text,
  iban               text,
  emergency_contact  text,
  employment_type    public.employment_type not null default 'full_time',
  status             public.employee_status not null default 'joining',
  app_role           public.app_role not null default 'member',
  created_at         timestamptz not null default now(),
  updated_at         timestamptz not null default now(),
  department_id      uuid,
  designation_id     uuid,
  login_method       public.login_method not null default 'google',
  -- Set by HR: may claim reimbursements.
  can_claim_reimbursements boolean not null default false,
  -- Set by HR; never before joining.
  probation_end_date date,
  -- Set by HR: what they do (Senior Backend Developer), free text. The
  -- designation is their level, which pay, KPIs and expectations follow.
  job_title          text,
  -- Company addresses always sign in with Google; anything else only by password.
  constraint employees_company_email_check
    check (company_email = lower(company_email)
           and case login_method
                 when 'google' then company_email like '%@elevancelabs.com'
                 else company_email like '_%@_%._%' and company_email not like '%@elevancelabs.com'
               end),
  constraint employees_department_id_fkey foreign key (department_id)
    references public.departments (id) on delete restrict,
  -- Moving a designation to another department moves its employees with it.
  constraint employees_designation_fkey foreign key (designation_id, department_id)
    references public.designations (id, department_id) on update cascade on delete restrict,
  constraint employees_designation_needs_department
    check (designation_id is null or department_id is not null),
  constraint employees_probation_end_check
    check (probation_end_date is null or probation_end_date >= date_of_joining),
  constraint employees_job_title_check
    check (job_title = trim(job_title) and job_title <> '')
);
create index employees_department_idx on public.employees (department_id);
create index employees_designation_idx on public.employees (designation_id, department_id);

create table public.employee_documents (
  id           uuid primary key default gen_random_uuid(),
  employee_id  uuid not null references public.employees (id) on delete cascade,
  doc_type     text not null,
  file_name    text not null,
  storage_path text not null unique,
  mime_type    text not null,
  size_bytes   bigint not null,
  uploaded_by  uuid references public.employees (id) on delete set null,
  created_at   timestamptz not null default now(),
  -- Soft delete only: hidden in the app, file and row are kept. Neither goes
  -- until the employee is deleted.
  deleted_at   timestamptz,
  deleted_by   uuid references public.employees (id) on delete set null
);
create index employee_documents_employee_idx on public.employee_documents (employee_id);

-- One row per person placed in the chart. manager_id null = top level.
create table public.org_chart_nodes (
  employee_id uuid primary key references public.employees (id) on delete cascade,
  manager_id  uuid references public.org_chart_nodes (employee_id) on delete set null,
  updated_at  timestamptz not null default now(),
  check (manager_id is distinct from employee_id)
);
create index org_chart_nodes_manager_idx on public.org_chart_nodes (manager_id);

-- ---------------------------------------------------------------------------
-- Leaves: types with a default yearly quota, per-employee quota overrides,
-- and the leaves themselves. Granted once HR and the employee's org chart
-- manager have both approved (HR alone when there is no manager).
-- ---------------------------------------------------------------------------
create table public.leave_types (
  id           uuid primary key default gen_random_uuid(),
  name         text not null check (name = trim(name) and name <> ''),
  description  text,
  -- Default days per calendar year, in half days. Null = no limit (e.g. unpaid).
  annual_quota numeric(4, 1) check (annual_quota >= 0 and annual_quota % 0.5 = 0),
  -- Inactive types can't be applied for; their leaves are kept.
  is_active    boolean not null default true,
  created_at   timestamptz not null default now(),
  updated_at   timestamptz not null default now()
);
create unique index leave_types_name_key on public.leave_types (lower(name));

-- One employee's quota for a type and year, replacing the type's default.
create table public.leave_quotas (
  employee_id   uuid not null references public.employees (id) on delete cascade,
  leave_type_id uuid not null references public.leave_types (id) on delete cascade,
  year          integer not null check (year between 2000 and 2999),
  days          numeric(4, 1) not null check (days >= 0 and days % 0.5 = 0),
  updated_at    timestamptz not null default now(),
  primary key (employee_id, leave_type_id, year)
);
create index leave_quotas_type_idx on public.leave_quotas (leave_type_id);

-- The company's public holidays: a name and a date range within one year.
-- HR keeps them; everyone reads them. A leave doesn't count them.
create table public.holidays (
  id         uuid primary key default gen_random_uuid(),
  name       text not null check (name = trim(name) and name <> '' and length(name) <= 100),
  start_date date not null,
  end_date   date not null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint holidays_dates_check check (end_date >= start_date),
  -- A holiday belongs to the year it falls in, so it can't span two.
  constraint holidays_one_year_check
    check (extract(year from start_date) = extract(year from end_date))
);
-- One holiday of a name per year.
create unique index holidays_name_key
  on public.holidays ((extract(year from start_date)), lower(name));
create index holidays_dates_idx on public.holidays (start_date, end_date);

-- Working days a leave takes: Monday–Friday between the dates that aren't a
-- holiday, halved for a half day. Mirrored in src/lib/leaves.ts for the form
-- preview.
create function public.leave_days(p_start date, p_end date, p_half_day boolean)
returns numeric language sql stable set search_path = '' as $$
  select count(*) * case when p_half_day then 0.5 else 1 end
    from generate_series(p_start::timestamp, p_end::timestamp, interval '1 day') as d
   where extract(isodow from d) < 6
     and not exists (select 1 from public.holidays h
                      where d::date between h.start_date and h.end_date);
$$;

-- A type in use can't be deleted (deactivate it instead).
create table public.leaves (
  id                  uuid primary key default gen_random_uuid(),
  employee_id         uuid not null references public.employees (id) on delete cascade,
  leave_type_id       uuid not null references public.leave_types (id) on delete restrict,
  start_date          date not null,
  end_date            date not null,
  half_day            boolean not null default false,
  -- Working days (leave_days), set by leaves_guard on every write and
  -- recounted when a holiday over the dates changes.
  days                numeric(4, 1) not null,
  reason              text,
  status              public.leave_status not null default 'pending',
  -- The employee themself, or the HR person who recorded it.
  created_by          uuid references public.employees (id) on delete set null,
  hr_approved_by      uuid references public.employees (id) on delete set null,
  hr_approved_at      timestamptz,
  manager_approved_by uuid references public.employees (id) on delete set null,
  manager_approved_at timestamptz,
  rejected_by         uuid references public.employees (id) on delete set null,
  rejected_at         timestamptz,
  rejection_reason    text,
  cancelled_by        uuid references public.employees (id) on delete set null,
  cancelled_at        timestamptz,
  -- Last HR change to the dates.
  edited_by           uuid references public.employees (id) on delete set null,
  edited_at           timestamptz,
  created_at          timestamptz not null default now(),
  updated_at          timestamptz not null default now(),
  constraint leaves_dates_check check (end_date >= start_date),
  -- A leave counts against the year it falls in, so it can't span two.
  constraint leaves_one_year_check
    check (extract(year from start_date) = extract(year from end_date)),
  constraint leaves_half_day_check check (not half_day or start_date = end_date)
);
create index leaves_employee_idx on public.leaves (employee_id, start_date);
create index leaves_type_idx on public.leaves (leave_type_id);

-- ---------------------------------------------------------------------------
-- Hiring: job openings (HR), their interviewers, and the applications people
-- send from an open job's public page. The public page reaches none of these
-- tables directly; it goes through job_posting and submit_application.
-- ---------------------------------------------------------------------------

-- A job's interview questions: 1 to 10, each trimmed text.
create function public.valid_interview_questions(p text[])
returns boolean language sql immutable set search_path = '' as $$
  select cardinality(p) between 1 and 10
     and not exists (select 1 from unnest(p) q
                      where q is null or q <> trim(q) or q = '' or length(q) > 300);
$$;

-- Only an open job is shown publicly, and it takes applications until its
-- due date. Deleting one is refused while it has applications (close it).
create table public.job_openings (
  id             uuid primary key default gen_random_uuid(),
  title          text not null check (title = trim(title) and title <> ''),
  department_id  uuid not null,
  designation_id uuid not null,
  status         public.job_opening_status not null default 'draft',
  -- Last day applications are accepted. Null = until the job is closed.
  due_date       date,
  -- HTML from the app's editor, sanitised before it's saved and again
  -- wherever it's shown.
  description    text,
  manager_id     uuid,
  created_by     uuid,
  created_at     timestamptz not null default now(),
  updated_at     timestamptz not null default now(),
  -- What each interview rates (1-5 per question; see application_move).
  -- Defaults mirrored in src/lib/hiring.ts.
  interview_questions text[] not null default array[
    'Technical skills: depth of knowledge and hands-on ability for the role',
    'Problem solving: breaks down unfamiliar problems and reasons to sound solutions',
    'Communication and people skills: explains clearly, listens and works well with others',
    'Culture fit: shares our values and suits how we work',
    'Mindset: ownership, curiosity and a drive to learn and grow'
  ]::text[] check (public.valid_interview_questions(interview_questions)),
  constraint job_openings_department_id_fkey foreign key (department_id)
    references public.departments (id) on delete restrict,
  -- Keeps the designation inside the department, as for employees.
  constraint job_openings_designation_fkey foreign key (designation_id, department_id)
    references public.designations (id, department_id) on update cascade on delete restrict,
  constraint job_openings_manager_id_fkey foreign key (manager_id)
    references public.employees (id) on delete set null,
  constraint job_openings_created_by_fkey foreign key (created_by)
    references public.employees (id) on delete set null
);
create index job_openings_department_idx on public.job_openings (department_id);
create index job_openings_designation_idx on public.job_openings (designation_id, department_id);
create index job_openings_manager_idx on public.job_openings (manager_id);

create table public.job_opening_interviewers (
  job_opening_id uuid not null references public.job_openings (id) on delete cascade,
  employee_id    uuid not null references public.employees (id) on delete cascade,
  primary key (job_opening_id, employee_id)
);
create index job_opening_interviewers_employee_idx on public.job_opening_interviewers (employee_id);

-- One per person per job (by email). Written only by submit_application
-- (the public page) and application_add (HR, for one received elsewhere).
create table public.job_applications (
  id             uuid primary key default gen_random_uuid(),
  job_opening_id uuid not null references public.job_openings (id) on delete restrict,
  full_name      text not null
                 check (full_name = trim(full_name) and full_name <> '' and length(full_name) <= 200),
  email          text not null
                 check (email = lower(trim(email)) and length(email) <= 320
                        and email ~ '^[^@\s]+@[^@\s]+\.[^@\s]+$'),
  phone          text not null check (phone = trim(phone) and phone <> '' and length(phone) <= 50),
  note           text check (length(note) <= 5000),
  -- PDF in the job-applications bucket at <job_opening_id>/<uuid>.pdf.
  resume_path    text not null unique,
  resume_name    text not null check (length(resume_name) <= 255),
  created_at     timestamptz not null default now(),
  -- Monthly, in PKR. Required by submit_application; null only on
  -- applications sent before it was asked for.
  expected_salary integer check (expected_salary >= 0),
  -- Changed only by application_move / application_undo.
  stage            public.application_stage not null default 'new',
  stage_changed_at timestamptz not null default now(),
  -- Monthly, in its currency: the applicant's (required by
  -- submit_application), which HR can correct with
  -- application_set_hr_details; null only on applications sent before it
  -- was asked for and HR left blank. Hidden like expected_salary.
  current_salary integer check (current_salary >= 0),
  -- HR's notes. Set only by application_set_hr_details; hidden too.
  hr_notes       text check (length(hr_notes) <= 5000),
  current_salary_currency text not null default 'PKR'
                 check (current_salary_currency in ('PKR', 'USD')),
  -- The applicant's, all optional; HR can fill them in or correct them with
  -- application_set_hr_details. The benefits are hidden like the salaries.
  current_benefits   text check (length(current_benefits) <= 2000),
  switch_reason      text check (length(switch_reason) <= 2000),
  notice_period_days smallint check (notice_period_days between 0 and 365),
  -- Who in HR added it (application_add); null when applied through the
  -- public page.
  added_by uuid references public.employees (id) on delete set null
);
create unique index job_applications_email_key on public.job_applications (job_opening_id, email);
create index job_applications_job_stage_idx on public.job_applications (job_opening_id, stage);

-- An application's moves between stages, written only by application_move and
-- application_undo. An undone move keeps its row, marked undone. A move on
-- from the test carries its score, one on from an interview a rating per
-- question (the job's questions at the time, copied in).
create table public.application_stage_events (
  id             bigint generated always as identity primary key,
  application_id uuid not null references public.job_applications (id) on delete cascade,
  kind           text not null check (kind in ('move', 'undo')),
  from_stage     public.application_stage not null,
  to_stage       public.application_stage not null,
  reason         text check (length(reason) <= 2000),
  created_by     uuid references public.employees (id) on delete set null,
  created_at     timestamptz not null default now(),
  undone_by      uuid references public.employees (id) on delete set null,
  undone_at      timestamptz,
  test_score     smallint check (test_score between 1 and 5),
  interview_questions text[],
  interview_ratings   smallint[],
  constraint application_stage_events_ratings_check check (
    (interview_questions is null) = (interview_ratings is null)
    and cardinality(interview_ratings) = cardinality(interview_questions)
    and array_position(interview_ratings, null) is null
    and 1 <= all (interview_ratings) and 5 >= all (interview_ratings))
);
create index application_stage_events_application_idx
  on public.application_stage_events (application_id, id);

-- Submitted tests attached to an application (up to three, PDFs or images),
-- written only by application_add_test_file / application_remove_test_file.
create table public.application_test_files (
  id             uuid primary key default gen_random_uuid(),
  application_id uuid not null references public.job_applications (id) on delete cascade,
  -- In the application-tests bucket at <application_id>/<uuid>.<ext>.
  storage_path   text not null unique,
  file_name      text not null
                 check (file_name = trim(file_name) and file_name <> '' and length(file_name) <= 255),
  uploaded_by    uuid references public.employees (id) on delete set null,
  created_at     timestamptz not null default now()
);
create index application_test_files_application_idx
  on public.application_test_files (application_id, created_at);

-- ---------------------------------------------------------------------------
-- Branding: logo, primary colour, perks and benefits, and the company's
-- details (names, address, contacts, INC and NTN numbers; payslips show
-- them). Exactly one row; every employee reads it, company admins change it,
-- and the public job page gets the logo, colour and perks through
-- public_branding.
-- ---------------------------------------------------------------------------

-- Perks are [{ "title": "…", "description": "…" | null }, …] in display order.
create function public.valid_perks(p jsonb)
returns boolean language sql immutable set search_path = '' as $$
  select case when jsonb_typeof(p) <> 'array' or jsonb_array_length(p) > 30 then false
         else not exists (
           select 1 from jsonb_array_elements(p) e
            where jsonb_typeof(e) <> 'object'
               or jsonb_typeof(e -> 'title') is distinct from 'string'
               or trim(e ->> 'title') = '' or length(e ->> 'title') > 120
               or jsonb_typeof(coalesce(e -> 'description', 'null')) not in ('string', 'null')
               or length(e ->> 'description') > 1000)
         end;
$$;

create table public.branding (
  id            boolean primary key default true check (id),
  -- Object in the public branding bucket. Null = the app's default mark.
  logo_path     text,
  primary_color text not null default '#3f51b5' check (primary_color ~ '^#[0-9a-f]{6}$'),
  perks         jsonb not null default '[]' check (public.valid_perks(perks)),
  updated_at    timestamptz not null default now(),
  -- Company details, free text; emails and numbers may hold several.
  business_name_short text
    check (business_name_short is null or (btrim(business_name_short) <> '' and length(business_name_short) <= 100)),
  business_name_long text
    check (business_name_long is null or (btrim(business_name_long) <> '' and length(business_name_long) <= 200)),
  address text
    check (address is null or (btrim(address) <> '' and length(address) <= 500)),
  internal_emails text
    check (internal_emails is null or (btrim(internal_emails) <> '' and length(internal_emails) <= 500)),
  external_emails text
    check (external_emails is null or (btrim(external_emails) <> '' and length(external_emails) <= 500)),
  internal_numbers text
    check (internal_numbers is null or (btrim(internal_numbers) <> '' and length(internal_numbers) <= 500)),
  external_numbers text
    check (external_numbers is null or (btrim(external_numbers) <> '' and length(external_numbers) <= 500)),
  inc_number text
    check (inc_number is null or (btrim(inc_number) <> '' and length(inc_number) <= 50)),
  ntn_number text
    check (ntn_number is null or (btrim(ntn_number) <> '' and length(ntn_number) <= 50))
);
insert into public.branding default values;

-- ---------------------------------------------------------------------------
-- Announcements: a rich-text body, nothing else. HR writes them, everyone
-- reads them; while one is pinned it leads every employee's dashboard.
-- ---------------------------------------------------------------------------

-- The body is HTML from the app's editor, sanitised before it's saved and
-- again wherever it's shown.
create table public.announcements (
  id           uuid primary key default gen_random_uuid(),
  body         text not null check (btrim(body) <> '' and length(body) <= 20000),
  -- On dashboards through this date. Null = not pinned.
  pinned_until date,
  created_by   uuid references public.employees (id) on delete set null,
  created_at   timestamptz not null default now(),
  updated_at   timestamptz not null default now()
);

-- ---------------------------------------------------------------------------
-- Guides: the per-function docs on the Resources page. An employee reads only
-- those of their own department's business function; company admins read all
-- and manage them (Configuration → Guides).
-- ---------------------------------------------------------------------------
create table public.guides (
  id                uuid primary key default gen_random_uuid(),
  -- Its address on the Resources page: /resources/guides/<slug>. Set on
  -- insert, never updated (no grant), so the address stays put.
  slug              text not null unique check (slug ~ '^[a-z0-9]+(-[a-z0-9]+)*$'),
  title             text not null check (title = trim(title) and title <> ''),
  description       text,
  business_function public.business_function not null,
  -- A Google Docs, Sheets or Slides link. Null = coming soon.
  doc_url           text check (doc_url ~ '^https://docs\.google\.com/'),
  -- Order within the function.
  sort_order        integer not null default 0,
  created_at        timestamptz not null default now(),
  updated_at        timestamptz not null default now()
);

-- ---------------------------------------------------------------------------
-- Onboarding: the checklist company admins keep (sections of tasks, in their
-- order), and one onboarding per hire, with its own copy of the checklist.
-- HR ticks tasks off, then completes or cancels it.
-- ---------------------------------------------------------------------------
create table public.onboarding_template_sections (
  id         uuid primary key default gen_random_uuid(),
  name       text not null check (name = trim(name) and name <> '' and length(name) <= 200),
  -- Set on insert (last), changed only by onboarding_reorder_sections.
  sort_order integer not null default 0,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  -- Null = for everyone; else copied only for employees in this department.
  department_id uuid references public.departments (id) on delete cascade
);
-- Names are unique within a department, or among the sections for everyone.
create unique index onboarding_template_sections_name_key
  on public.onboarding_template_sections (department_id, lower(name)) nulls not distinct;

create table public.onboarding_template_tasks (
  id         uuid primary key default gen_random_uuid(),
  section_id uuid not null references public.onboarding_template_sections (id) on delete cascade,
  title      text not null check (title = trim(title) and title <> '' and length(title) <= 500),
  -- Within the section. Set on insert (last), changed only by onboarding_reorder_tasks.
  sort_order integer not null default 0,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index onboarding_template_tasks_section_idx on public.onboarding_template_tasks (section_id, sort_order);

-- Onboardings: written only by application_hire, onboarding_start and the
-- onboarding functions.
create table public.onboardings (
  id             uuid primary key default gen_random_uuid(),
  employee_id    uuid not null,
  -- The hire that started it.
  application_id uuid,
  due_date       date not null,
  status         public.onboarding_status not null default 'in_progress',
  created_by     uuid references public.employees (id) on delete set null,
  created_at     timestamptz not null default now(),
  completed_by   uuid references public.employees (id) on delete set null,
  completed_at   timestamptz,
  cancelled_by   uuid references public.employees (id) on delete set null,
  cancelled_at   timestamptz,
  cancel_reason  text check (length(cancel_reason) <= 2000),
  -- Named: the app embeds the employee through this exact FK, since
  -- onboardings references employees several times.
  constraint onboardings_employee_id_fkey foreign key (employee_id)
    references public.employees (id) on delete cascade,
  constraint onboardings_employee_id_key unique (employee_id),
  constraint onboardings_application_id_fkey foreign key (application_id)
    references public.job_applications (id) on delete set null,
  constraint onboardings_application_id_key unique (application_id),
  constraint onboardings_cancel_needs_reason check (status <> 'cancelled' or cancel_reason is not null)
);

-- The checklist as it was when the onboarding started.
create table public.onboarding_tasks (
  id            uuid primary key default gen_random_uuid(),
  onboarding_id uuid not null references public.onboardings (id) on delete cascade,
  section       text not null,
  section_order integer not null,
  title         text not null,
  sort_order    integer not null,
  done_by       uuid references public.employees (id) on delete set null,
  done_at       timestamptz,
  -- The department of the section it came from (null = for everyone): the
  -- employee's manager may tick it if it's their own department.
  department_id uuid references public.departments (id) on delete set null,
  -- The checklist task it came from; kept in line while in progress.
  template_task_id uuid references public.onboarding_template_tasks (id) on delete set null
);
create index onboarding_tasks_onboarding_idx
  on public.onboarding_tasks (onboarding_id, section_order, sort_order);
create index onboarding_tasks_template_idx on public.onboarding_tasks (template_task_id);

-- ---------------------------------------------------------------------------
-- Offboarding: the checklist company admins keep (like onboarding's), and an
-- offboarding per departure with its own copy of it. Started when an employee
-- is put on notice; HR and their manager tick tasks off and sign off, and the
-- last sign-off marks them as left.
-- ---------------------------------------------------------------------------
create table public.offboarding_template_sections (
  id         uuid primary key default gen_random_uuid(),
  name       text not null check (name = trim(name) and name <> '' and length(name) <= 200),
  -- Set on insert (last), changed only by offboarding_reorder_sections.
  sort_order integer not null default 0,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  -- Null = for everyone; else copied only for employees in this department.
  department_id uuid references public.departments (id) on delete cascade
);
-- Names are unique within a department, or among the sections for everyone.
create unique index offboarding_template_sections_name_key
  on public.offboarding_template_sections (department_id, lower(name)) nulls not distinct;

create table public.offboarding_template_tasks (
  id         uuid primary key default gen_random_uuid(),
  section_id uuid not null references public.offboarding_template_sections (id) on delete cascade,
  title      text not null check (title = trim(title) and title <> '' and length(title) <= 500),
  -- Within the section. Set on insert (last), changed only by offboarding_reorder_tasks.
  sort_order integer not null default 0,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index offboarding_template_tasks_section_idx on public.offboarding_template_tasks (section_id, sort_order);

-- Offboardings: written only by employees_offboarding, offboarding_start and
-- the offboarding functions. At most one in progress per employee; closed ones
-- are kept.
create table public.offboardings (
  id                uuid primary key default gen_random_uuid(),
  employee_id       uuid not null,
  status            public.offboarding_status not null default 'in_progress',
  -- Set by HR; both are needed before anyone signs off.
  reason            public.offboarding_reason,
  last_working_day  date,
  -- Whoever put the employee on notice.
  started_by        uuid references public.employees (id) on delete set null,
  started_at        timestamptz not null default now(),
  hr_signed_by      uuid references public.employees (id) on delete set null,
  hr_signed_at      timestamptz,
  manager_signed_by uuid references public.employees (id) on delete set null,
  manager_signed_at timestamptz,
  completed_at      timestamptz,
  cancelled_by      uuid references public.employees (id) on delete set null,
  cancelled_at      timestamptz,
  cancel_reason     text check (length(cancel_reason) <= 2000),
  -- Named: offboardings references employees several times.
  constraint offboardings_employee_id_fkey foreign key (employee_id)
    references public.employees (id) on delete cascade,
  constraint offboardings_cancel_needs_reason check (status <> 'cancelled' or cancel_reason is not null),
  constraint offboardings_complete_needs_details
    check (status <> 'completed' or (reason is not null and last_working_day is not null))
);
create unique index offboardings_one_open_key on public.offboardings (employee_id) where status = 'in_progress';
create index offboardings_employee_idx on public.offboardings (employee_id);

-- The checklist as it was when the offboarding started.
create table public.offboarding_tasks (
  id             uuid primary key default gen_random_uuid(),
  offboarding_id uuid not null references public.offboardings (id) on delete cascade,
  section        text not null,
  section_order  integer not null,
  title          text not null,
  sort_order     integer not null,
  done_by        uuid references public.employees (id) on delete set null,
  done_at        timestamptz,
  -- The department of the section it came from (null = for everyone): the
  -- employee's manager may tick it if it's their own department.
  department_id  uuid references public.departments (id) on delete set null,
  -- The checklist task it came from; kept in line while in progress.
  template_task_id uuid references public.offboarding_template_tasks (id) on delete set null
);
create index offboarding_tasks_offboarding_idx
  on public.offboarding_tasks (offboarding_id, section_order, sort_order);
create index offboarding_tasks_template_idx on public.offboarding_tasks (template_task_id);


-- ---------------------------------------------------------------------------
-- Payroll: one per month, with a line per employee. HR, finance and company
-- admins work on it. It moves draft → review → approved → processed →
-- disbursed through payroll_move, is never deleted, and its lines change only
-- while a draft. Employees see their payslips once it's disbursed.
-- ---------------------------------------------------------------------------

-- Written only by payroll_create and payroll_move.
create table public.payrolls (
  id           uuid primary key default gen_random_uuid(),
  year         integer not null check (year between 2000 and 2999),
  month        integer not null check (month between 1 and 12),
  status       public.payroll_status not null default 'draft',
  created_by   uuid references public.employees (id) on delete set null,
  created_at   timestamptz not null default now(),
  -- The last move to review, approved, processed and disbursed. Going back
  -- to draft clears the review and approval. Disbursed was added later, so
  -- its columns come last.
  submitted_by uuid references public.employees (id) on delete set null,
  submitted_at timestamptz,
  approved_by  uuid references public.employees (id) on delete set null,
  approved_at  timestamptz,
  processed_by uuid references public.employees (id) on delete set null,
  processed_at timestamptz,
  updated_at   timestamptz not null default now(),
  disbursed_by uuid references public.employees (id) on delete set null,
  disbursed_at timestamptz,
  constraint payrolls_period_key unique (year, month)
);

-- Money is in PKR. Column order matches the migrated database (arrears was
-- added later, and gross and net re-added after it).
create table public.payroll_items (
  id                 uuid primary key default gen_random_uuid(),
  payroll_id         uuid not null references public.payrolls (id) on delete cascade,
  -- Null once the employee record is deleted; the name and number stay.
  employee_id        uuid references public.employees (id) on delete set null,
  -- Copied from the employee by payroll_items_guard.
  employee_number    integer not null,
  full_name          text not null,
  basic_salary       numeric(12, 2) not null default 0 check (basic_salary >= 0),
  contractual_amount numeric(12, 2) not null default 0 check (contractual_amount >= 0),
  -- An amount, or a percentage of basic salary.
  bonus_type         text not null default 'amount' check (bonus_type in ('amount', 'percent')),
  bonus_value        numeric(12, 2) not null default 0 check (bonus_value >= 0),
  -- The generated columns are mirrored in src/lib/payroll.ts.
  bonus              numeric(12, 2) not null generated always as (
                       case when bonus_type = 'percent' then round(basic_salary * bonus_value / 100, 2)
                            else bonus_value end) stored,
  -- In half days.
  absent_days        numeric(3, 1) not null default 0
                     check (absent_days between 0 and 31 and absent_days % 0.5 = 0),
  absent_deduction   numeric(12, 2) not null default 0 check (absent_deduction >= 0),
  allowance          numeric(12, 2) not null default 0 check (allowance >= 0),
  advance_salary     numeric(12, 2) not null default 0 check (advance_salary >= 0),
  loan_deduction     numeric(12, 2) not null default 0 check (loan_deduction >= 0),
  tax_amount         numeric(12, 2) not null default 0 check (tax_amount >= 0),
  hr_remarks         text check (length(hr_remarks) <= 1000),
  finance_remarks    text check (length(finance_remarks) <= 1000),
  created_at         timestamptz not null default now(),
  updated_at         timestamptz not null default now(),
  -- Pay owed from earlier months.
  arrears            numeric(12, 2) not null default 0 check (arrears >= 0),
  -- Advance salary is paid out with the month's pay (in gross), recovered
  -- later by the loan deduction. True = the earlier rule, kept for lines on
  -- payrolls run before that change: the advance comes off net, not in
  -- gross. Not client-writable; new lines are false.
  advance_deducted   boolean not null default false,
  gross_salary       numeric(12, 2) not null generated always as (
                       basic_salary + contractual_amount
                       + case when bonus_type = 'percent' then round(basic_salary * bonus_value / 100, 2)
                              else bonus_value end
                       + allowance + arrears - absent_deduction
                       + case when advance_deducted then 0 else advance_salary end) stored,
  net_salary         numeric(12, 2) not null generated always as (
                       basic_salary + contractual_amount
                       + case when bonus_type = 'percent' then round(basic_salary * bonus_value / 100, 2)
                              else bonus_value end
                       + allowance + arrears - absent_deduction
                       + case when advance_deducted then -advance_salary else advance_salary end
                       - loan_deduction - tax_amount) stored,
  constraint payroll_items_employee_key unique (payroll_id, employee_id)
);
create index payroll_items_employee_idx on public.payroll_items (employee_id);

-- ---------------------------------------------------------------------------
-- Salary history: appraisals, written by HR as drafts, sent for review and
-- approved (or rejected back to draft) by a company admin. Approved ones are
-- the history; the active salary is the latest approved one whose month has
-- come. New payroll lines take their basic salary and contractual amount
-- from it.
-- ---------------------------------------------------------------------------
create table public.salary_revisions (
  id                 uuid primary key default gen_random_uuid(),
  employee_id        uuid not null,
  -- The first day of the month the salary applies from.
  effective_from     date not null check (extract(day from effective_from) = 1),
  basic_salary       numeric(12, 2) not null check (basic_salary >= 0),
  contractual_amount numeric(12, 2) not null default 0 check (contractual_amount >= 0),
  note               text check (length(note) <= 2000),
  status             public.salary_revision_status not null default 'draft',
  -- Stamped by salary_revisions_guard and salary_revision_move.
  created_by         uuid references public.employees (id) on delete set null,
  created_at         timestamptz not null default now(),
  updated_at         timestamptz not null default now(),
  submitted_by       uuid references public.employees (id) on delete set null,
  submitted_at       timestamptz,
  approved_by        uuid references public.employees (id) on delete set null,
  approved_at        timestamptz,
  -- The last rejection, kept on the draft it went back to.
  rejected_by        uuid references public.employees (id) on delete set null,
  rejected_at        timestamptz,
  rejection_reason   text check (length(rejection_reason) <= 2000),
  -- Named: salary_revisions references employees several times.
  constraint salary_revisions_employee_id_fkey foreign key (employee_id)
    references public.employees (id) on delete cascade
);
create unique index salary_revisions_one_open_key
  on public.salary_revisions (employee_id) where status <> 'approved';
create unique index salary_revisions_month_key
  on public.salary_revisions (employee_id, effective_from) where status = 'approved';
create index salary_revisions_employee_idx on public.salary_revisions (employee_id, effective_from);

-- The approved salary in force for an employee in a month.
create function public.salary_on(p_employee_id uuid, p_month date)
returns public.salary_revisions language sql stable security definer set search_path = '' as $$
  select r.* from public.salary_revisions r
   where r.employee_id = p_employee_id and r.status = 'approved' and r.effective_from <= p_month
   order by r.effective_from desc limit 1;
$$;

-- ---------------------------------------------------------------------------
-- Operations: equipment, its assignment history, and the vendors it comes
-- from. HR, finance and company admins manage them. Who has a piece of
-- equipment changes only through equipment_assign / equipment_unassign.
-- ---------------------------------------------------------------------------
create table public.vendors (
  id          uuid primary key default gen_random_uuid(),
  name        text not null check (name = trim(name) and name <> ''),
  description text,
  bank_name   text,
  -- Without spaces, upper case.
  iban        text check (iban ~ '^[A-Z]{2}[0-9]{2}[A-Z0-9]{11,30}$'),
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now()
);
create unique index vendors_name_key on public.vendors (lower(name));

-- An employee's request is a row in status requested, made only by
-- equipment_request; declining it deletes the row. Identifier and purchase
-- date may wait, but equipment_assign needs both.
create table public.equipment (
  id            uuid primary key default gen_random_uuid(),
  -- The previous build's copy of description, kept equal by equipment_guard;
  -- to be dropped.
  name          text not null check (name = trim(name) and name <> ''),
  -- A serial or asset tag, typed in by hand.
  identifier    text check (identifier = trim(identifier) and identifier <> ''),
  status        public.equipment_status not null default 'active',
  purchase_date date,
  vendor_id     uuid,
  -- Files in the equipment bucket.
  invoice_path  text,
  photo_path    text,
  -- Set only by equipment_assign / equipment_unassign. Deleting the employee
  -- unassigns it.
  assigned_to   uuid references public.employees (id) on delete set null,
  assigned_on   date,
  created_by    uuid references public.employees (id) on delete set null,
  created_at    timestamptz not null default now(),
  updated_at    timestamptz not null default now(),
  -- What it is, in one line.
  description   text not null
                constraint equipment_description_check
                check (description = trim(description) and description <> '' and length(description) <= 150
                       and description !~ '[\r\n]'),
  request_date  date,
  -- Who asked for it; set only by equipment_request.
  requested_by  uuid references public.employees (id) on delete set null,
  -- Named explicitly: the app embeds the vendor through this FK.
  constraint equipment_vendor_id_fkey foreign key (vendor_id)
    references public.vendors (id) on delete restrict
);
create unique index equipment_identifier_key on public.equipment (lower(identifier));
create index equipment_vendor_idx on public.equipment (vendor_id);
create index equipment_assigned_to_idx on public.equipment (assigned_to);

-- Who has had each piece of equipment. The open row (no unassigned_on) is
-- the current holder. Goes with the equipment, and with the employee.
create table public.equipment_assignments (
  id            uuid primary key default gen_random_uuid(),
  equipment_id  uuid not null references public.equipment (id) on delete cascade,
  employee_id   uuid not null references public.employees (id) on delete cascade,
  assigned_on   date not null,
  assigned_by   uuid references public.employees (id) on delete set null,
  unassigned_on date,
  unassigned_by uuid references public.employees (id) on delete set null,
  created_at    timestamptz not null default now(),
  check (unassigned_on >= assigned_on)
);
create unique index equipment_assignments_open
  on public.equipment_assignments (equipment_id) where unassigned_on is null;
create index equipment_assignments_employee_idx on public.equipment_assignments (employee_id);

-- ---------------------------------------------------------------------------
-- Reimbursements: employees HR allows claim back what they spent for work,
-- with one to three receipts; HR, finance and company admins may claim for
-- themselves or anyone who may log in. A claim is in review until HR approves or
-- rejects it; finance then marks it processed (or rejects it) and disbursed,
-- with how it was paid. The employee may withdraw it while in review.
-- ---------------------------------------------------------------------------
-- Inserted by the employee (in review); every later change is by the functions below.
create table public.reimbursements (
  id                     uuid primary key default gen_random_uuid(),
  employee_id            uuid not null,
  description            text not null
                         check (description = trim(description) and description <> '' and length(description) <= 2000),
  expense_date           date not null,
  -- PKR.
  amount                 numeric(12, 2) not null check (amount > 0),
  -- 1–3 files in the reimbursements bucket, in the employee's folder.
  receipt_paths          text[] not null
                         check (cardinality(receipt_paths) between 1 and 3 and array_position(receipt_paths, null) is null),
  status                 public.reimbursement_status not null default 'review',
  created_at             timestamptz not null default now(),
  updated_at             timestamptz not null default now(),
  approved_by            uuid references public.employees (id) on delete set null,
  approved_at            timestamptz,
  processed_by           uuid references public.employees (id) on delete set null,
  processed_at           timestamptz,
  disbursed_by           uuid references public.employees (id) on delete set null,
  disbursed_at           timestamptz,
  rejected_by            uuid references public.employees (id) on delete set null,
  rejected_at            timestamptz,
  rejection_reason       text check (length(rejection_reason) <= 2000),
  withdrawn_at           timestamptz,
  -- How it was paid, set on disbursal: the date, and a reference or a proof
  -- file (in the bucket, in the employee's folder), or both.
  transaction_date       date,
  transaction_reference  text check (length(transaction_reference) <= 200),
  transaction_proof_path text,
  -- Who made the claim: the employee, or a payroll role for them. Stamped by
  -- reimbursements_guard.
  created_by             uuid references public.employees (id) on delete set null,
  -- Named: reimbursements references employees several times.
  constraint reimbursements_employee_id_fkey foreign key (employee_id)
    references public.employees (id) on delete cascade,
  constraint reimbursements_disbursal_check
    check (status <> 'disbursed'
           or (transaction_date is not null
               and (transaction_reference is not null or transaction_proof_path is not null)))
);
create index reimbursements_employee_idx on public.reimbursements (employee_id);
create index reimbursements_status_idx on public.reimbursements (status);

-- ---------------------------------------------------------------------------
-- Performance: monthly reviews. In the first ten days of each month, every
-- employee's org chart manager reviews the month before: KPIs rated 1–5,
-- expectations met or not, an evaluation, feedback and the quarterly goal.
-- The manager saves a draft and submits it by the 10th (later = late); the
-- employee then reads and acknowledges it. Once submitted it is final.
-- ---------------------------------------------------------------------------

-- One per employee and reviewed month. Written only by the review functions,
-- apart from the draft's text and ratings.
create table public.performance_reviews (
  id              uuid primary key default gen_random_uuid(),
  employee_id     uuid not null,
  -- The month reviewed, as its first day.
  period          date not null check (period = date_trunc('month', period)::date),
  -- The 10th of the month after.
  due_date        date not null generated always as ((period + interval '1 month 9 days')::date) stored,
  status          public.review_status not null default 'draft',
  evaluation      text check (length(evaluation) <= 5000),
  feedback        text check (length(feedback) <= 5000),
  -- The goal this review sets, for the quarter it is held in (the month after
  -- the reviewed one), when that quarter has none yet. Kept by review_submit
  -- only when it does.
  goal_set        text check (length(goal_set) <= 2000),
  -- The goal of the reviewed month's quarter, copied in by review_submit, and
  -- its progress out of 10.
  goal_rated      text,
  goal_progress   smallint check (goal_progress between 0 and 10),
  created_by      uuid references public.employees (id) on delete set null,
  created_at      timestamptz not null default now(),
  updated_at      timestamptz not null default now(),
  -- When it was submitted, and whether that was after the due date.
  submitted_by    uuid references public.employees (id) on delete set null,
  submitted_at    timestamptz,
  late            boolean not null default false,
  acknowledged_at timestamptz,
  -- Named: performance_reviews references employees several times.
  constraint performance_reviews_employee_id_fkey foreign key (employee_id)
    references public.employees (id) on delete cascade,
  constraint performance_reviews_period_key unique (employee_id, period)
);

-- The KPIs and expectations as they were when the review started.
create table public.performance_review_kpis (
  id          uuid primary key default gen_random_uuid(),
  review_id   uuid not null references public.performance_reviews (id) on delete cascade,
  kpi_id      uuid references public.kpis (id) on delete set null,
  name        text not null,
  description text,
  target      text,
  weight      numeric(5, 2),
  sort_order  integer not null,
  rating      smallint check (rating between 1 and 5),
  note        text check (length(note) <= 2000)
);
create index performance_review_kpis_review_idx on public.performance_review_kpis (review_id, sort_order);

create table public.performance_review_expectations (
  id             uuid primary key default gen_random_uuid(),
  review_id      uuid not null references public.performance_reviews (id) on delete cascade,
  expectation_id uuid references public.expectations (id) on delete set null,
  title          text not null,
  sort_order     integer not null,
  met            boolean,
  note           text check (length(note) <= 2000)
);
create index performance_review_expectations_review_idx
  on public.performance_review_expectations (review_id, sort_order);

-- Employees' ratings of themselves, each month, on what their manager rates
-- them on. Neither reads the other's before giving their own (RLS). Separate
-- from reviews, so they never count towards scores.

-- One per employee and month. Created and submitted only by the functions
-- below; the employee writes the comments, progress and ratings of a draft.
create table public.self_reviews (
  id            uuid primary key default gen_random_uuid(),
  employee_id   uuid not null references public.employees (id) on delete cascade,
  -- The month rated, as its first day (as for the monthly review).
  period        date not null check (period = date_trunc('month', period)::date),
  -- The 10th of the month after.
  due_date      date not null generated always as ((period + interval '1 month 9 days')::date) stored,
  status        public.review_status not null default 'draft',
  comments      text check (length(comments) <= 5000),
  -- The goal of the rated month's quarter, copied in by self_review_sync, and
  -- its progress out of 10.
  goal_rated    text,
  goal_progress smallint check (goal_progress between 0 and 10),
  created_at    timestamptz not null default now(),
  updated_at    timestamptz not null default now(),
  submitted_at  timestamptz,
  late          boolean not null default false,
  constraint self_reviews_period_key unique (employee_id, period)
);
create index self_reviews_period_idx on public.self_reviews (period);

create table public.self_review_kpis (
  id          uuid primary key default gen_random_uuid(),
  review_id   uuid not null references public.self_reviews (id) on delete cascade,
  kpi_id      uuid references public.kpis (id) on delete set null,
  name        text not null,
  description text,
  target      text,
  weight      numeric(5, 2),
  sort_order  integer not null,
  rating      smallint check (rating between 1 and 5),
  note        text check (length(note) <= 2000)
);
create index self_review_kpis_review_idx on public.self_review_kpis (review_id, sort_order);

create table public.self_review_expectations (
  id             uuid primary key default gen_random_uuid(),
  review_id      uuid not null references public.self_reviews (id) on delete cascade,
  expectation_id uuid references public.expectations (id) on delete set null,
  title          text not null,
  sort_order     integer not null,
  met            boolean,
  note           text check (length(note) <= 2000)
);
create index self_review_expectations_review_idx
  on public.self_review_expectations (review_id, sort_order);

-- Each manager's one running note per direct report, to raise at 1:1s. Only
-- the author reads or writes it (RLS); never part of a review.
create table public.manager_notes (
  id          uuid primary key default gen_random_uuid(),
  -- Who the note is about.
  employee_id uuid not null,
  -- Who wrote it, and the only one who reads it. Stamped by manager_notes_stamp.
  author_id   uuid not null references public.employees (id) on delete cascade,
  -- Free text; may be emptied.
  body        text not null default '' check (length(body) <= 10000),
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  -- Named: manager_notes references employees twice.
  constraint manager_notes_employee_id_fkey foreign key (employee_id)
    references public.employees (id) on delete cascade,
  -- One note per manager and report.
  constraint manager_notes_author_employee_key unique (author_id, employee_id)
);

-- Feedback from HR to one employee. Only HR and that employee read it; once
-- sent it isn't edited (no update grant), HR can delete it.
create table public.hr_feedback (
  id              uuid primary key default gen_random_uuid(),
  employee_id     uuid not null,
  kind            public.feedback_kind not null default 'general',
  body            text not null check (body = trim(body) and body <> '' and length(body) <= 5000),
  -- Stamped by hr_feedback_stamp.
  author_id       uuid references public.employees (id) on delete set null,
  created_at      timestamptz not null default now(),
  acknowledged_at timestamptz,
  -- Named: hr_feedback references employees twice.
  constraint hr_feedback_employee_id_fkey foreign key (employee_id)
    references public.employees (id) on delete cascade
);
create index hr_feedback_employee_idx on public.hr_feedback (employee_id, created_at);

-- Quarterly peer reviews: a cycle per quarter with 3–5 questions, who reviews
-- whom, and the answers. Set up and run by HR; each reviewer writes their own;
-- the subject reads them anonymised once the cycle closes (my_peer_feedback).
create table public.peer_review_cycles (
  id         uuid primary key default gen_random_uuid(),
  year       integer not null check (year between 2000 and 2999),
  quarter    integer not null check (quarter between 1 and 4),
  status     public.peer_cycle_status not null default 'draft',
  due_date   date not null,
  created_by uuid references public.employees (id) on delete set null,
  created_at timestamptz not null default now(),
  opened_at  timestamptz,
  closed_at  timestamptz,
  updated_at timestamptz not null default now(),
  constraint peer_review_cycles_period_key unique (year, quarter)
);

create table public.peer_review_questions (
  id         uuid primary key default gen_random_uuid(),
  cycle_id   uuid not null references public.peer_review_cycles (id) on delete cascade,
  prompt     text not null check (prompt = trim(prompt) and prompt <> '' and length(prompt) <= 500),
  -- Set on insert (last) by peer_review_questions_guard.
  sort_order integer not null default 0
);
create index peer_review_questions_cycle_idx on public.peer_review_questions (cycle_id, sort_order);

-- One reviewer writing about one subject in a cycle.
create table public.peer_review_assignments (
  id            uuid primary key default gen_random_uuid(),
  cycle_id      uuid not null references public.peer_review_cycles (id) on delete cascade,
  subject_id    uuid not null,
  reviewer_id   uuid not null,
  open_feedback text check (length(open_feedback) <= 5000),
  created_at    timestamptz not null default now(),
  -- Set only by peer_review_submit; final.
  submitted_at  timestamptz,
  -- Who set it up; stamped by peer_review_assignments_guard.
  added_by      uuid references public.employees (id) on delete set null,
  -- Named: peer_review_assignments references employees more than once.
  constraint peer_review_assignments_subject_id_fkey foreign key (subject_id)
    references public.employees (id) on delete cascade,
  constraint peer_review_assignments_reviewer_id_fkey foreign key (reviewer_id)
    references public.employees (id) on delete cascade,
  constraint peer_review_assignments_pair_key unique (cycle_id, subject_id, reviewer_id),
  constraint peer_review_assignments_not_self check (subject_id <> reviewer_id)
);
create index peer_review_assignments_reviewer_idx on public.peer_review_assignments (reviewer_id);
create index peer_review_assignments_subject_idx on public.peer_review_assignments (subject_id);

-- One per question of an assignment, made when the cycle opens (or the
-- assignment is added to an open cycle).
create table public.peer_review_answers (
  id            uuid primary key default gen_random_uuid(),
  assignment_id uuid not null references public.peer_review_assignments (id) on delete cascade,
  question_id   uuid not null references public.peer_review_questions (id) on delete cascade,
  rating        smallint check (rating between 1 and 5),
  comment       text check (length(comment) <= 2000),
  constraint peer_review_answers_question_key unique (assignment_id, question_id)
);

-- Feedback on one's manager, at each monthly 1:1: one form per employee and
-- reviewed month, made when they open it (manager_feedback_start), with HR's
-- questions copied in. Only HR reads them; never the manager.
-- The questions every form copies when it starts.
create table public.manager_feedback_questions (
  id         uuid primary key default gen_random_uuid(),
  prompt     text not null check (prompt = trim(prompt) and prompt <> '' and length(prompt) <= 500),
  -- Set on insert (last) by manager_feedback_questions_guard.
  sort_order integer not null default 0,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

-- One per employee and quarter. Created and submitted only by the functions
-- below; the employee writes the feedback box and ratings while a draft.
create table public.manager_feedback (
  id           uuid primary key default gen_random_uuid(),
  -- Who writes it.
  employee_id  uuid not null,
  -- Their manager when the form was started.
  manager_id   uuid,
  body         text check (length(body) <= 5000),
  created_at   timestamptz not null default now(),
  updated_at   timestamptz not null default now(),
  submitted_at timestamptz,
  late         boolean not null default false,
  -- The month its 1:1 reviewed, as its first day (as for the monthly review).
  period       date not null check (period = date_trunc('month', period)::date),
  -- The 10th of the month after.
  due_date     date not null generated always as ((period + interval '1 month 9 days')::date) stored,
  -- Named: manager_feedback references employees twice.
  constraint manager_feedback_employee_id_fkey foreign key (employee_id)
    references public.employees (id) on delete cascade,
  constraint manager_feedback_manager_id_fkey foreign key (manager_id)
    references public.employees (id) on delete set null,
  constraint manager_feedback_period_key unique (employee_id, period)
);
create index manager_feedback_period_idx on public.manager_feedback (period);
create index manager_feedback_manager_idx on public.manager_feedback (manager_id);

-- The questions as they were when the form started.
create table public.manager_feedback_answers (
  id          uuid primary key default gen_random_uuid(),
  feedback_id uuid not null references public.manager_feedback (id) on delete cascade,
  prompt      text not null,
  sort_order  integer not null,
  rating      smallint check (rating between 1 and 5)
);
create index manager_feedback_answers_feedback_idx on public.manager_feedback_answers (feedback_id, sort_order);

insert into public.manager_feedback_questions (prompt, sort_order) values
  ('Gives me clear goals and priorities.', 0),
  ('Gives me useful, timely feedback.', 1),
  ('Is available and supportive when I need help.', 2),
  ('Recognises my work and treats me fairly.', 3),
  ('Supports my growth and career development.', 4);

-- ---------------------------------------------------------------------------
-- Performance improvement plans (PIPs). HR writes one for an employee: why,
-- one to five areas for improvement each with a target, and the dates. Once
-- started, their manager (or HR) rates every area at each check-in, and HR
-- closes it: passed, failed (notice period or termination) or extended.
-- Clients only read these; every write is one of the pip_* functions.
-- ---------------------------------------------------------------------------
create table public.pips (
  id               uuid primary key default gen_random_uuid(),
  employee_id      uuid not null,
  status           public.pip_status not null default 'draft',
  reason           text not null check (reason = trim(reason) and reason <> '' and length(reason) <= 5000),
  start_date       date not null,
  -- Moved only by pip_extend once started.
  end_date         date not null,
  -- A check-in every week, or every two.
  check_in_weeks   smallint not null check (check_in_weeks in (1, 2)),
  created_by       uuid references public.employees (id) on delete set null,
  created_at       timestamptz not null default now(),
  started_by       uuid references public.employees (id) on delete set null,
  started_at       timestamptz,
  -- When the employee confirmed they had read it, and what they had to say.
  acknowledged_at  timestamptz,
  employee_comment text check (length(employee_comment) <= 2000),
  -- HR's closing words (passed or failed), and what follows a failed one.
  evaluation       text check (length(evaluation) <= 5000),
  outcome          public.pip_outcome,
  last_working_day date,
  cancel_reason    text check (length(cancel_reason) <= 2000),
  -- Who passed, failed or cancelled it, and when.
  closed_by        uuid references public.employees (id) on delete set null,
  closed_at        timestamptz,
  -- Named: pips references employees several times.
  constraint pips_employee_id_fkey foreign key (employee_id)
    references public.employees (id) on delete cascade,
  constraint pips_dates_check check (end_date > start_date),
  constraint pips_started_check check (status = 'draft' or started_at is not null),
  constraint pips_closed_check check ((status in ('passed', 'failed', 'cancelled')) = (closed_at is not null)),
  constraint pips_close_needs_evaluation check (status not in ('passed', 'failed') or evaluation is not null),
  constraint pips_outcome_check
    check ((status = 'failed') = (outcome is not null) and (outcome is null or last_working_day is not null)),
  constraint pips_cancel_needs_reason check (status <> 'cancelled' or cancel_reason is not null)
);
-- At most one being written or running per employee; closed ones are kept.
create unique index pips_one_open_key on public.pips (employee_id) where status in ('draft', 'active');
create index pips_employee_idx on public.pips (employee_id);

create table public.pip_areas (
  id         uuid primary key default gen_random_uuid(),
  pip_id     uuid not null references public.pips (id) on delete cascade,
  title      text not null check (title = trim(title) and title <> '' and length(title) <= 200),
  -- What must be true by the end date.
  target     text not null check (target = trim(target) and target <> '' and length(target) <= 1000),
  sort_order integer not null
);
create index pip_areas_pip_idx on public.pip_areas (pip_id, sort_order);

-- One per date a check-in is due, made when the plan starts (and when it is
-- extended); empty until submitted, final after.
create table public.pip_check_ins (
  id           uuid primary key default gen_random_uuid(),
  pip_id       uuid not null references public.pips (id) on delete cascade,
  due_date     date not null,
  feedback     text check (length(feedback) <= 5000),
  submitted_by uuid references public.employees (id) on delete set null,
  submitted_at timestamptz,
  late         boolean not null default false,
  constraint pip_check_ins_due_key unique (pip_id, due_date),
  constraint pip_check_ins_submit_needs_feedback check (submitted_at is null or feedback is not null)
);

-- How each area stood against its target at a check-in: 1 unsatisfactory,
-- 2 needs improvement, 3 meets, 4 exceeds the target, 5 outstanding.
create table public.pip_check_in_ratings (
  id          uuid primary key default gen_random_uuid(),
  check_in_id uuid not null references public.pip_check_ins (id) on delete cascade,
  area_id     uuid not null references public.pip_areas (id) on delete cascade,
  rating      smallint not null check (rating between 1 and 5),
  note        text check (length(note) <= 2000),
  constraint pip_check_in_ratings_area_key unique (check_in_id, area_id),
  constraint pip_check_in_ratings_low_needs_note check (rating > 2 or note is not null)
);

create table public.pip_extensions (
  id                uuid primary key default gen_random_uuid(),
  pip_id            uuid not null references public.pips (id) on delete cascade,
  previous_end_date date not null,
  end_date          date not null,
  reason            text not null check (reason = trim(reason) and reason <> '' and length(reason) <= 2000),
  extended_by       uuid references public.employees (id) on delete set null,
  created_at        timestamptz not null default now(),
  constraint pip_extensions_later_check check (end_date > previous_end_date)
);
create index pip_extensions_pip_idx on public.pip_extensions (pip_id);

-- HR set aside the suggestion to put someone on a PIP, until their next
-- scored review. Read and written only by the functions.
create table public.pip_dismissals (
  employee_id  uuid primary key,
  -- Their latest scored review then.
  review_id    uuid not null references public.performance_reviews (id) on delete cascade,
  dismissed_by uuid references public.employees (id) on delete set null,
  dismissed_at timestamptz not null default now(),
  -- Named: pip_dismissals references employees twice.
  constraint pip_dismissals_employee_id_fkey foreign key (employee_id)
    references public.employees (id) on delete cascade
);

-- ---------------------------------------------------------------------------
-- Identity helpers (used by RLS)
-- ---------------------------------------------------------------------------

-- Statuses that are allowed to log in. Change here to widen/narrow access.
create function public.is_login_status(s public.employee_status)
returns boolean language sql immutable set search_path = '' as $$
  select s in ('probation', 'extended_probation', 'active', 'notice_period');
$$;

create function public.current_employee_id()
returns uuid language sql stable security definer set search_path = '' as $$
  select id from public.employees
  where user_id = (select auth.uid()) and public.is_login_status(status);
$$;

create function public.current_app_role()
returns public.app_role language sql stable security definer set search_path = '' as $$
  select app_role from public.employees
  where user_id = (select auth.uid()) and public.is_login_status(status);
$$;

create function public.is_hr()
returns boolean language sql stable set search_path = '' as $$
  select coalesce(public.current_app_role() in ('hr_admin', 'company_admin'), false);
$$;

create function public.is_company_admin()
returns boolean language sql stable set search_path = '' as $$
  select coalesce(public.current_app_role() = 'company_admin', false);
$$;

-- Finance admin or company admin, as HR is HR admin or company admin.
create function public.is_finance()
returns boolean language sql stable set search_path = '' as $$
  select coalesce(public.current_app_role() in ('finance_admin', 'company_admin'), false);
$$;

create function public.can_manage_payroll()
returns boolean language sql stable set search_path = '' as $$
  select public.is_hr() or public.is_finance();
$$;

-- Equipment and vendors: the same people as payroll.
create function public.can_manage_operations()
returns boolean language sql stable set search_path = '' as $$
  select public.is_hr() or public.is_finance();
$$;

-- HR's flag, or a payroll role (HR, finance and company admins).
create or replace function public.can_claim_reimbursements()
returns boolean language sql stable security definer set search_path = '' as $$
  select public.can_manage_payroll()
         or coalesce((select e.can_claim_reimbursements from public.employees e
                       where e.id = public.current_employee_id()), false);
$$;

-- The caller's department's business function, if any.
create function public.current_business_function()
returns public.business_function language sql stable security definer set search_path = '' as $$
  select d.business_function
    from public.employees e
    join public.departments d on d.id = e.department_id
   where e.id = public.current_employee_id();
$$;

-- True when the caller is the employee's manager in the org chart.
create function public.is_manager_of(p_employee_id uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.org_chart_nodes
                  where employee_id = p_employee_id
                    and manager_id = public.current_employee_id());
$$;

-- Called by the app right after Google sign-in. Binds the auth user to the
-- employee record with the same company email, if that record may log in.
-- Returns the employee row, or nothing when login must be refused.
create function public.bind_employee()
returns setof public.employees
language plpgsql security definer set search_path = '' as $$
declare
  v_uid      uuid := auth.uid();
  v_email    text := lower(auth.jwt() ->> 'email');
  v_provider text := coalesce(auth.jwt() -> 'app_metadata' ->> 'provider', '');
  v_method   public.login_method;
begin
  if v_uid is null or v_email is null then
    return;
  end if;
  -- The session's provider must match the row's method, so a Google account
  -- never claims a password row nor a password account a Google one.
  if v_provider = 'google' and v_email like '%@elevancelabs.com' then
    v_method := 'google';
  elsif v_provider = 'email'
        and exists (select 1 from auth.users u
                     where u.id = v_uid and u.email_confirmed_at is not null) then
    v_method := 'password';
  else
    return;
  end if;

  update public.employees e
     set user_id = v_uid
   where e.company_email = v_email
     and e.login_method = v_method
     and e.user_id is null
     and public.is_login_status(e.status);

  return query
    select * from public.employees e
     where e.user_id = v_uid
       and e.company_email = v_email
       and e.login_method = v_method
       and public.is_login_status(e.status);
end;
$$;

-- Optional hardening: enable as the "Before User Created" auth hook so that
-- people without a matching employee record never get an auth user at all.
create function public.hook_before_user_created(event jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_email text := lower(event -> 'user' ->> 'email');
begin
  -- An outside address passes only with a row, and its email check makes
  -- that a password one; bind_employee still checks the method.
  if v_email is null or not exists (select 1 from public.employees
                                     where company_email = v_email and public.is_login_status(status)) then
    return jsonb_build_object('error', jsonb_build_object(
      'http_code', 403, 'message', 'No active employee record found for this account.'));
  end if;
  return '{}'::jsonb;
end;
$$;

-- For the set-password Edge Function (service role only): the auth users with
-- this email, which it replaces with one that has the new password.
create function public.auth_user_ids_by_email(p_email text)
returns setof uuid language sql stable security definer set search_path = '' as $$
  select u.id from auth.users u where lower(u.email) = lower(p_email);
$$;

-- ---------------------------------------------------------------------------
-- Triggers
-- ---------------------------------------------------------------------------
create function public.employees_guard()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  -- auth.uid() is null for the SQL editor / service role: no restrictions.
  if auth.uid() is not null and not public.is_company_admin() then
    if tg_op = 'INSERT' and new.app_role <> 'member' then
      raise exception 'Only a company admin can assign admin roles.' using errcode = '42501';
    end if;
    if tg_op = 'INSERT' and new.login_method <> 'google' then
      raise exception 'Only a company admin can set up a password login.' using errcode = '42501';
    end if;
    if tg_op = 'UPDATE' then
      if new.app_role is distinct from old.app_role then
        raise exception 'Only a company admin can change roles.' using errcode = '42501';
      end if;
      -- Login is bound by company email, so changing it would hand this
      -- person's login to whoever holds the new address.
      if new.company_email is distinct from old.company_email then
        raise exception 'Only a company admin can change a company email.' using errcode = '42501';
      end if;
      if new.login_method is distinct from old.login_method then
        raise exception 'Only a company admin can change how someone signs in.' using errcode = '42501';
      end if;
    end if;
  end if;

  -- No number given: the next after the highest in use. The lock keeps two
  -- inserts at once from picking the same one (the unique constraint would
  -- refuse the second anyway).
  if tg_op = 'INSERT' and new.employee_number is null then
    perform pg_advisory_xact_lock(hashtext('public.employees.employee_number'));
    select coalesce(max(e.employee_number), 0) + 1 into new.employee_number from public.employees e;
  end if;

  if tg_op = 'UPDATE' then
    if new.company_email is distinct from old.company_email
       or new.login_method is distinct from old.login_method then
      new.user_id := null; -- rebinds on next login with the new email / method
    end if;
    new.updated_at := now();
  end if;
  return new;
end;
$$;

create trigger employees_guard
  before insert or update on public.employees
  for each row execute function public.employees_guard();

create function public.employee_documents_stamp()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if tg_op = 'INSERT' then
    new.uploaded_by := public.current_employee_id();
  elsif new.deleted_at is not null and old.deleted_at is null then
    new.deleted_by := public.current_employee_id();
  end if;
  return new;
end;
$$;

create trigger employee_documents_stamp
  before insert or update on public.employee_documents
  for each row execute function public.employee_documents_stamp();

create function public.org_chart_guard()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.manager_id is not null and exists (
    with recursive up as (
      select n.employee_id, n.manager_id
        from public.org_chart_nodes n where n.employee_id = new.manager_id
      union all
      select n.employee_id, n.manager_id
        from public.org_chart_nodes n join up on n.employee_id = up.manager_id
    )
    select 1 from up where up.employee_id = new.employee_id
  ) then
    raise exception 'A person cannot report to someone below them in the chart.';
  end if;
  new.updated_at := now();
  return new;
end;
$$;

create trigger org_chart_guard
  before insert or update on public.org_chart_nodes
  for each row execute function public.org_chart_guard();

-- Remove a person from the chart; their reports move up to their manager.
create function public.org_chart_remove(p_employee_id uuid)
returns void language plpgsql set search_path = '' as $$
declare
  v_manager uuid;
begin
  select manager_id into v_manager
    from public.org_chart_nodes where employee_id = p_employee_id;
  if not found then
    return;
  end if;
  update public.org_chart_nodes set manager_id = v_manager where manager_id = p_employee_id;
  delete from public.org_chart_nodes where employee_id = p_employee_id;
end;
$$;

create function public.touch_updated_at()
returns trigger language plpgsql set search_path = '' as $$
begin
  new.updated_at := now();
  return new;
end;
$$;

create trigger departments_touch before update on public.departments
  for each row execute function public.touch_updated_at();
create trigger designations_touch before update on public.designations
  for each row execute function public.touch_updated_at();
create trigger kpis_touch before update on public.kpis
  for each row execute function public.touch_updated_at();
create trigger expectations_touch before update on public.expectations
  for each row execute function public.touch_updated_at();
create trigger guides_touch before update on public.guides
  for each row execute function public.touch_updated_at();

-- Stamps who did what, counts the working days, validates dates against
-- overlaps and the quota, and grants a pending leave once it has every
-- approval it needs.
create function public.leaves_guard()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  v_me      uuid := public.current_employee_id();
  v_manager uuid;
  v_year    integer := extract(year from new.start_date);
  v_name    text;
  v_quota   numeric;
  v_used    numeric;
begin
  select manager_id into v_manager
    from public.org_chart_nodes where employee_id = new.employee_id;

  if tg_op = 'INSERT' then
    new.created_by := v_me;
    -- HR recording a leave for someone else approves it as they record it.
    if new.employee_id <> v_me and public.is_hr() then
      new.hr_approved_by := v_me;
      new.hr_approved_at := now();
      if v_manager = v_me then
        new.manager_approved_by := v_me;
        new.manager_approved_at := now();
      end if;
    end if;
  else
    new.updated_at := now();
  end if;

  -- Counted on every write, so it follows the holidays.
  new.days := public.leave_days(new.start_date, new.end_date, new.half_day);

  if tg_op = 'INSERT' or (new.start_date, new.end_date, new.half_day)
                         is distinct from (old.start_date, old.end_date, old.half_day) then
    if tg_op = 'UPDATE' then
      if new.employee_id = v_me then
        raise exception 'You cannot change the dates of your own leave.' using errcode = '42501';
      end if;
      if old.status not in ('pending', 'approved') then
        raise exception 'Only a pending or approved leave can be changed.';
      end if;
      new.edited_by := v_me;
      new.edited_at := now();
    elsif not (select t.is_active from public.leave_types t where t.id = new.leave_type_id) then
      raise exception 'This leave type is no longer in use.';
    end if;

    if new.days = 0 then
      raise exception 'A leave must include at least one working day (Monday to Friday, not a holiday).';
    end if;

    if exists (select 1 from public.leaves l
                where l.employee_id = new.employee_id and l.id <> new.id
                  and l.status in ('pending', 'approved')
                  and l.start_date <= new.end_date and l.end_date >= new.start_date) then
      raise exception 'These dates overlap another pending or approved leave.';
    end if;

    select t.name, coalesce(q.days, t.annual_quota) into v_name, v_quota
      from public.leave_types t
      left join public.leave_quotas q
        on q.leave_type_id = t.id and q.employee_id = new.employee_id and q.year = v_year
     where t.id = new.leave_type_id;
    if v_quota is not null then
      select coalesce(sum(l.days), 0) into v_used
        from public.leaves l
       where l.employee_id = new.employee_id and l.leave_type_id = new.leave_type_id
         and l.id <> new.id and l.status in ('pending', 'approved')
         and extract(year from l.start_date) = v_year;
      if v_used + new.days > v_quota then
        raise exception 'Not enough % left for %: % of % day(s) remaining, this leave needs %.',
          v_name, v_year, trim_scale(greatest(v_quota - v_used, 0)), trim_scale(v_quota),
          trim_scale(new.days);
      end if;
    end if;
  end if;

  -- Granted once HR has approved, and the manager too if the employee has one.
  if new.status = 'pending' and new.hr_approved_by is not null
     and (new.manager_approved_by is not null or v_manager is null) then
    new.status := 'approved';
  end if;
  return new;
end;
$$;

create trigger leaves_guard
  before insert or update on public.leaves
  for each row execute function public.leaves_guard();

-- A holiday added, moved or removed recounts the leaves over its dates
-- (old and new). The quota isn't checked again: the dates didn't change.
create function public.holidays_recount()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  update public.leaves l
     set days = public.leave_days(l.start_date, l.end_date, l.half_day)
   where ((tg_op <> 'INSERT' and l.start_date <= old.end_date and l.end_date >= old.start_date)
          or (tg_op <> 'DELETE' and l.start_date <= new.end_date and l.end_date >= new.start_date))
     and l.days is distinct from public.leave_days(l.start_date, l.end_date, l.half_day);
  return null;
end;
$$;

create trigger holidays_recount
  after insert or update or delete on public.holidays
  for each row execute function public.holidays_recount();

create trigger holidays_touch before update on public.holidays
  for each row execute function public.touch_updated_at();

create trigger leave_types_touch before update on public.leave_types
  for each row execute function public.touch_updated_at();
create trigger leave_quotas_touch before update on public.leave_quotas
  for each row execute function public.touch_updated_at();

create function public.job_openings_stamp()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if tg_op = 'INSERT' then
    new.created_by := public.current_employee_id();
  else
    new.updated_at := now();
  end if;
  return new;
end;
$$;

create trigger job_openings_stamp
  before insert or update on public.job_openings
  for each row execute function public.job_openings_stamp();

create trigger branding_touch before update on public.branding
  for each row execute function public.touch_updated_at();

create function public.announcements_stamp()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if tg_op = 'INSERT' then
    new.created_by := public.current_employee_id();
  else
    new.updated_at := now();
  end if;
  return new;
end;
$$;

create trigger announcements_stamp
  before insert or update on public.announcements
  for each row execute function public.announcements_stamp();

-- A new checklist section or task goes last.
create function public.onboarding_template_sections_stamp()
returns trigger language plpgsql set search_path = '' as $$
begin
  if tg_op = 'INSERT' then
    select coalesce(max(s.sort_order) + 1, 0) into new.sort_order
      from public.onboarding_template_sections s;
  else
    new.updated_at := now();
  end if;
  return new;
end;
$$;

create trigger onboarding_template_sections_stamp
  before insert or update on public.onboarding_template_sections
  for each row execute function public.onboarding_template_sections_stamp();

create function public.onboarding_template_tasks_stamp()
returns trigger language plpgsql set search_path = '' as $$
begin
  if tg_op = 'INSERT' then
    select coalesce(max(t.sort_order) + 1, 0) into new.sort_order
      from public.onboarding_template_tasks t where t.section_id = new.section_id;
  else
    new.updated_at := now();
  end if;
  return new;
end;
$$;

create trigger onboarding_template_tasks_stamp
  before insert or update on public.onboarding_template_tasks
  for each row execute function public.onboarding_template_tasks_stamp();

-- A new offboarding checklist section or task goes last.
create function public.offboarding_template_sections_stamp()
returns trigger language plpgsql set search_path = '' as $$
begin
  if tg_op = 'INSERT' then
    select coalesce(max(s.sort_order) + 1, 0) into new.sort_order
      from public.offboarding_template_sections s;
  else
    new.updated_at := now();
  end if;
  return new;
end;
$$;

create trigger offboarding_template_sections_stamp
  before insert or update on public.offboarding_template_sections
  for each row execute function public.offboarding_template_sections_stamp();

create function public.offboarding_template_tasks_stamp()
returns trigger language plpgsql set search_path = '' as $$
begin
  if tg_op = 'INSERT' then
    select coalesce(max(t.sort_order) + 1, 0) into new.sort_order
      from public.offboarding_template_tasks t where t.section_id = new.section_id;
  else
    new.updated_at := now();
  end if;
  return new;
end;
$$;

create trigger offboarding_template_tasks_stamp
  before insert or update on public.offboarding_template_tasks
  for each row execute function public.offboarding_template_tasks_stamp();

create trigger payrolls_touch before update on public.payrolls
  for each row execute function public.touch_updated_at();

-- Lines change only while their payroll is a draft; HR's columns only by HR
-- and the rest only by finance. A new line takes the employee's name and
-- number, basic salary and contractual amount from their salary for the
-- payroll's month (else their latest earlier payroll), and the allowance from
-- their latest earlier payroll.
create function public.payroll_items_guard()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  v_payroll  public.payrolls;
  v_employee public.employees;
  v_previous public.payroll_items;
  v_salary   public.salary_revisions;
  v_hr       boolean := false;
  v_finance  boolean := false;
begin
  if tg_op = 'UPDATE' then
    v_hr := (new.basic_salary, new.contractual_amount, new.absent_days, new.hr_remarks)
            is distinct from (old.basic_salary, old.contractual_amount, old.absent_days, old.hr_remarks);
    v_finance := (new.bonus_type, new.bonus_value, new.absent_deduction, new.allowance, new.arrears,
                  new.advance_salary, new.loan_deduction, new.tax_amount, new.finance_remarks)
                 is distinct from (old.bonus_type, old.bonus_value, old.absent_deduction, old.allowance,
                                   old.arrears, old.advance_salary, old.loan_deduction, old.tax_amount,
                                   old.finance_remarks);
    -- Nothing a person edits (e.g. employee_id cleared as the record is deleted).
    if not (v_hr or v_finance) then
      return new;
    end if;
    -- auth.uid() is null for the SQL editor / service role.
    if auth.uid() is not null then
      if v_hr and not public.is_hr() then
        raise exception 'Only HR can change basic salary, contractual amount, absent days and HR remarks.'
          using errcode = '42501';
      end if;
      if v_finance and not public.is_finance() then
        raise exception 'Only finance can change bonus, arrears, deductions, allowance, tax and finance remarks.'
          using errcode = '42501';
      end if;
    end if;
  end if;

  select * into v_payroll from public.payrolls
   where id = case when tg_op = 'DELETE' then old.payroll_id else new.payroll_id end
     for share;
  if not found then
    raise exception 'Payroll not found.' using errcode = 'P0002';
  end if;
  if v_payroll.status <> 'draft' then
    raise exception 'This payroll is %. Only a draft payroll can be changed.',
      case v_payroll.status when 'review' then 'in review' else v_payroll.status::text end;
  end if;

  if tg_op = 'DELETE' then
    return old;
  end if;
  if tg_op = 'UPDATE' then
    new.updated_at := now();
    return new;
  end if;

  select * into v_employee from public.employees where id = new.employee_id;
  if not found or not public.is_login_status(v_employee.status) then
    raise exception 'Only employees on probation, active or on their notice period can be on a payroll.';
  end if;
  new.employee_number := v_employee.employee_number;
  new.full_name := v_employee.full_name;

  select i.* into v_previous
    from public.payroll_items i join public.payrolls p on p.id = i.payroll_id
   where i.employee_id = new.employee_id and (p.year, p.month) < (v_payroll.year, v_payroll.month)
   order by p.year desc, p.month desc limit 1;
  if found then
    new.basic_salary := v_previous.basic_salary;
    new.contractual_amount := v_previous.contractual_amount;
    new.allowance := v_previous.allowance;
  end if;

  v_salary := public.salary_on(new.employee_id, make_date(v_payroll.year, v_payroll.month, 1));
  if v_salary.id is not null then
    new.basic_salary := v_salary.basic_salary;
    new.contractual_amount := v_salary.contractual_amount;
  end if;
  return new;
end;
$$;

create trigger payroll_items_guard
  before insert or update or delete on public.payroll_items
  for each row execute function public.payroll_items_guard();

create trigger vendors_touch before update on public.vendors
  for each row execute function public.touch_updated_at();

-- Stamps the creator; keeps name equal to description (whichever the caller
-- changed); keeps assigned_on with assigned_to (also when the employee is
-- deleted); refuses retired or sold equipment with a holder, and a holder on
-- equipment with no identifier or purchase date, or still a request.
create function public.equipment_guard()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if tg_op = 'INSERT' then
    new.created_by := public.current_employee_id();
    new.description := coalesce(new.description, new.name);
  else
    new.updated_at := now();
    if new.description is not distinct from old.description and new.name is distinct from old.name then
      new.description := new.name;
    end if;
  end if;
  new.name := new.description;
  if new.assigned_to is null then
    new.assigned_on := null;
  end if;
  if new.status in ('retired', 'sold') and new.assigned_to is not null then
    if tg_op = 'UPDATE' and new.status is distinct from old.status then
      raise exception 'Unassign it before marking it %.', new.status using errcode = '23514';
    end if;
    raise exception 'Retired or sold equipment can''t be assigned.' using errcode = '23514';
  end if;
  if new.assigned_to is not null then
    if new.identifier is null or new.purchase_date is null then
      raise exception 'Equipment someone has needs an identifier and a purchase date.' using errcode = '23514';
    end if;
    if new.status = 'requested' then
      raise exception 'Equipment someone has can''t be a request.' using errcode = '23514';
    end if;
  end if;
  return new;
end;
$$;

create trigger equipment_guard
  before insert or update on public.equipment
  for each row execute function public.equipment_guard();

-- A new claim: for someone who may log in, made by themselves while they
-- may claim, or by a payroll role for anyone; for a day that has come, with
-- receipts already uploaded into the employee's folder and on no other
-- claim. Stamps who made it.
create or replace function public.reimbursements_guard()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  v_me   uuid := public.current_employee_id();
  v_path text;
begin
  -- auth.uid() is null for the SQL editor / service role: anyone may be claimed for.
  if auth.uid() is not null
     and not public.can_manage_payroll()
     and not (new.employee_id = v_me and public.can_claim_reimbursements()) then
    raise exception 'You can''t claim reimbursements. Ask HR if you think you should.' using errcode = '42501';
  end if;
  if not exists (select 1 from public.employees e
                  where e.id = new.employee_id and public.is_login_status(e.status)) then
    raise exception 'Claims can only be made for someone on probation, active or on their notice period.'
      using errcode = '23514';
  end if;
  if new.expense_date > public.company_today() then
    raise exception 'The expense date can''t be in the future.' using errcode = '23514';
  end if;
  if (select count(distinct p) from unnest(new.receipt_paths) p) <> cardinality(new.receipt_paths) then
    raise exception 'The same receipt is attached twice.' using errcode = '23514';
  end if;
  foreach v_path in array new.receipt_paths loop
    if split_part(v_path, '/', 1) <> new.employee_id::text
       or not exists (select 1 from storage.objects o
                       where o.bucket_id = 'reimbursements' and o.name = v_path) then
      raise exception 'Upload the receipts before submitting the claim.';
    end if;
  end loop;
  if exists (select 1 from public.reimbursements r where r.receipt_paths && new.receipt_paths) then
    raise exception 'A receipt is already on another claim.' using errcode = '23505';
  end if;
  new.created_by := v_me;
  return new;
end;
$$;

create trigger reimbursements_guard
  before insert on public.reimbursements
  for each row execute function public.reimbursements_guard();

create trigger reimbursements_touch before update on public.reimbursements
  for each row execute function public.touch_updated_at();

-- ---------------------------------------------------------------------------
-- Leave actions (RPCs). The only way a leave's status or approvals change.
-- ---------------------------------------------------------------------------

-- Approve or reject a pending leave, as HR and/or the employee's manager
-- (both at once when one person is both). Nobody decides their own leave,
-- except that a company admin may approve theirs: as HR and as manager at
-- once, which grants it. leaves_guard turns the leave approved once every
-- approval is in.
create function public.leave_decide(p_leave_id uuid, p_approve boolean, p_reason text default null)
returns public.leaves language plpgsql security definer set search_path = '' as $$
declare
  v_me         uuid := public.current_employee_id();
  v_as_hr      boolean := public.is_hr();
  v_as_manager boolean;
  v_leave      public.leaves;
begin
  select * into v_leave from public.leaves where id = p_leave_id for update;
  if not found or v_me is null then
    raise exception 'Leave not found.' using errcode = 'P0002';
  end if;
  v_as_manager := public.is_manager_of(v_leave.employee_id);
  if not (v_as_hr or v_as_manager or v_leave.employee_id = v_me) then
    raise exception 'Leave not found.' using errcode = 'P0002';
  end if;
  if v_leave.employee_id = v_me then
    if not (p_approve and public.is_company_admin()) then
      raise exception 'You cannot approve or reject your own leave.' using errcode = '42501';
    end if;
    v_as_manager := true;
  end if;
  if v_leave.status <> 'pending' then
    raise exception 'This leave is already %.', v_leave.status;
  end if;

  if p_approve then
    update public.leaves
       set hr_approved_by      = case when v_as_hr and hr_approved_by is null
                                      then v_me else hr_approved_by end,
           hr_approved_at      = case when v_as_hr and hr_approved_by is null
                                      then now() else hr_approved_at end,
           manager_approved_by = case when v_as_manager and manager_approved_by is null
                                      then v_me else manager_approved_by end,
           manager_approved_at = case when v_as_manager and manager_approved_by is null
                                      then now() else manager_approved_at end
     where id = p_leave_id
    returning * into v_leave;
  else
    update public.leaves
       set status = 'rejected', rejected_by = v_me, rejected_at = now(),
           rejection_reason = nullif(trim(p_reason), '')
     where id = p_leave_id
    returning * into v_leave;
  end if;
  return v_leave;
end;
$$;

-- Cancel a pending or approved leave. HR can cancel any; an employee their
-- own, until an approved leave has started.
create function public.leave_cancel(p_leave_id uuid)
returns public.leaves language plpgsql security definer set search_path = '' as $$
declare
  v_me    uuid := public.current_employee_id();
  v_as_hr boolean := public.is_hr();
  v_leave public.leaves;
begin
  select * into v_leave from public.leaves where id = p_leave_id for update;
  if not found or v_me is null
     or not (v_as_hr or v_leave.employee_id = v_me or public.is_manager_of(v_leave.employee_id)) then
    raise exception 'Leave not found.' using errcode = 'P0002';
  end if;
  if not v_as_hr then
    if v_leave.employee_id <> v_me then
      raise exception 'Only HR or the employee can cancel a leave.' using errcode = '42501';
    end if;
    if v_leave.status = 'approved' and v_leave.start_date <= current_date then
      raise exception 'This leave has already started. Ask HR to change or cancel it.'
        using errcode = '42501';
    end if;
  end if;
  if v_leave.status not in ('pending', 'approved') then
    raise exception 'This leave is already %.', v_leave.status;
  end if;

  update public.leaves
     set status = 'cancelled', cancelled_by = v_me, cancelled_at = now()
   where id = p_leave_id
  returning * into v_leave;
  return v_leave;
end;
$$;

-- One employee's year, per leave type: quota (null = no limit) and days
-- approved and pending. Active types, plus inactive ones with leave that
-- year. Empty unless the caller is the employee, their manager or HR.
create function public.leave_balances(p_employee_id uuid, p_year integer)
returns table (leave_type_id uuid, name text, quota numeric, approved numeric, pending numeric)
language sql stable security definer set search_path = '' as $$
  select t.id, t.name, coalesce(q.days, t.annual_quota),
         coalesce(sum(l.days) filter (where l.status = 'approved'), 0),
         coalesce(sum(l.days) filter (where l.status = 'pending'), 0)
    from public.leave_types t
    left join public.leave_quotas q
      on q.leave_type_id = t.id and q.employee_id = p_employee_id and q.year = p_year
    left join public.leaves l
      on l.leave_type_id = t.id and l.employee_id = p_employee_id
     and l.status in ('pending', 'approved') and extract(year from l.start_date) = p_year
   where (t.is_active or l.id is not null)
     and (p_employee_id = public.current_employee_id() or public.is_hr()
          or public.is_manager_of(p_employee_id))
   group by t.id, t.name, q.days, t.annual_quota
   order by t.name;
$$;

-- Who's off, for everyone's dashboard: approved leave of people who may log
-- in, ending today or later and starting within 30 days (Pakistan time, as
-- company_today). Name, dates and half day only: no type, reason or days.
-- Empty unless the caller is a bound employee.
create function public.who_is_off()
returns table (employee_id uuid, full_name text, start_date date, end_date date, half_day boolean)
language sql stable security definer set search_path = '' as $$
  select l.employee_id, e.full_name, l.start_date, l.end_date, l.half_day
    from public.leaves l
    join public.employees e on e.id = l.employee_id
   where (select public.current_employee_id()) is not null
     and l.status = 'approved'
     and public.is_login_status(e.status)
     and l.end_date >= (now() at time zone 'Asia/Karachi')::date
     and l.start_date <= (now() at time zone 'Asia/Karachi')::date + 30
   order by l.start_date, e.full_name;
$$;

-- Birthdays and work anniversaries, for everyone's dashboard: people who may
-- log in whose birthday (date of birth set) or joining anniversary (a year
-- or more) falls this week, Monday to Sunday (Pakistan time, as
-- company_today), days already past included.
-- The next date only, never the date of birth or its year; years for an
-- anniversary only. A 29 February falls on the 28th in other years.
-- Empty unless the caller is a bound employee.
create function public.celebrations()
returns table (employee_id uuid, full_name text, kind text, on_date date, years integer)
language sql stable security definer set search_path = '' as $$
  with week as (select date_trunc('week', (now() at time zone 'Asia/Karachi')::date)::date as d),
  dates as (
    select e.id, e.full_name, 'birthday'::text as kind, e.dob as since
      from public.employees e
     where e.dob is not null and public.is_login_status(e.status)
    union all
    select e.id, e.full_name, 'anniversary', e.date_of_joining
      from public.employees e
     where public.is_login_status(e.status)
  )
  select p.id, p.full_name, p.kind, n.on_date,
         case when p.kind = 'anniversary'
              then extract(year from n.on_date)::integer - extract(year from p.since)::integer end
    from dates p
   cross join week t
   cross join lateral (
     select min(o.d) as on_date
       from (select (p.since + make_interval(
                       years => extract(year from t.d)::integer + k - extract(year from p.since)::integer))::date as d
               from (values (0), (1)) v (k)) o
      where o.d >= t.d
   ) n
   where (select public.current_employee_id()) is not null
     and n.on_date > p.since
     and n.on_date <= t.d + 6
   order by n.on_date, p.kind desc, p.full_name;
$$;

-- ---------------------------------------------------------------------------
-- Public functions: the only way in for someone who isn't signed in (the
-- public job page). Executable by anon.
-- ---------------------------------------------------------------------------

-- Takes text so a storage policy can pass a folder name that isn't a uuid.
create function public.job_accepts_applications(p_job_opening_id text)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.job_openings j
                  where j.id::text = p_job_opening_id and j.status = 'open'
                    and (j.due_date is null or j.due_date >= current_date));
$$;

-- An open job as the public page shows it. Nothing for any other status.
create function public.job_posting(p_id uuid)
returns table (id uuid, title text, department text, designation text, due_date date,
               description text, accepting boolean)
language sql stable security definer set search_path = '' as $$
  select j.id, j.title, d.name, g.title, j.due_date, j.description,
         j.due_date is null or j.due_date >= current_date
    from public.job_openings j
    join public.departments d on d.id = j.department_id
    join public.designations g on g.id = j.designation_id
   where j.id = p_id and j.status = 'open';
$$;

-- Every open job still taking applications, for the public list.
create function public.job_postings()
returns table (id uuid, title text, department text, designation text, due_date date, description text)
language sql stable security definer set search_path = '' as $$
  select j.id, j.title, d.name, g.title, j.due_date, j.description
    from public.job_openings j
    join public.departments d on d.id = j.department_id
    join public.designations g on g.id = j.designation_id
   where j.status = 'open' and (j.due_date is null or j.due_date >= current_date)
   order by j.created_at desc, j.title;
$$;

create function public.public_branding()
returns table (logo_path text, primary_color text, perks jsonb)
language sql stable security definer set search_path = '' as $$
  select b.logo_path, b.primary_color, b.perks from public.branding b;
$$;

-- Apply for an open job. The CV must already be uploaded into that job's
-- folder (the storage policy only allows that for a job taking applications).
create function public.submit_application(
  p_job_opening_id uuid, p_full_name text, p_email text, p_phone text,
  p_current_salary integer, p_current_salary_currency text, p_expected_salary integer,
  p_current_benefits text, p_switch_reason text, p_notice_period_days integer,
  p_note text, p_resume_path text, p_resume_name text)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if not public.job_accepts_applications(p_job_opening_id::text) then
    raise exception 'This job is no longer taking applications.' using errcode = 'P0002';
  end if;
  if p_current_salary is null or p_current_salary_currency is null then
    raise exception 'Enter your current salary.' using errcode = '23514';
  end if;
  if p_expected_salary is null then
    raise exception 'Enter your expected salary.' using errcode = '23514';
  end if;
  if split_part(p_resume_path, '/', 1) <> p_job_opening_id::text
     or not exists (select 1 from storage.objects o
                     where o.bucket_id = 'job-applications' and o.name = p_resume_path) then
    raise exception 'Upload your CV before applying.';
  end if;

  insert into public.job_applications
    (job_opening_id, full_name, email, phone, current_salary, current_salary_currency, expected_salary,
     current_benefits, switch_reason, notice_period_days, note, resume_path, resume_name)
  values (p_job_opening_id, trim(p_full_name), lower(trim(p_email)), trim(p_phone),
          p_current_salary, p_current_salary_currency, p_expected_salary,
          nullif(trim(p_current_benefits), ''), nullif(trim(p_switch_reason), ''), p_notice_period_days,
          nullif(trim(p_note), ''), p_resume_path, trim(p_resume_name));
end;
$$;

-- ---------------------------------------------------------------------------
-- Application stages. HR sees and moves every application. A job's hiring
-- manager and interviewers (its hiring team) see its applications from
-- shortlisted through cleared, and move them out of shortlisted, test and
-- the interviews. Only HR and the hiring manager see the salaries, the
-- current benefits and HR's notes; only HR fills in or corrects what the
-- applicant gave (but the expected salary) and writes the notes.
-- ---------------------------------------------------------------------------

-- Where an application may go next. Mirrored in src/lib/hiring.ts.
-- hired, rejected, abandoned and declined are final.
create function public.application_next_stages(p_stage public.application_stage)
returns public.application_stage[] language sql immutable set search_path = '' as $$
  select case p_stage
    when 'new'         then array['screened', 'rejected']
    when 'screened'    then array['shortlisted', 'test', 'rejected']
    when 'shortlisted' then array['test', 'interview_1', 'rejected', 'abandoned']
    when 'test'        then array['interview_1', 'rejected', 'abandoned']
    when 'interview_1' then array['interview_2', 'cleared', 'shelf', 'rejected', 'abandoned']
    when 'interview_2' then array['interview_3', 'cleared', 'shelf', 'rejected', 'abandoned']
    when 'interview_3' then array['cleared', 'shelf', 'rejected', 'abandoned']
    when 'cleared'     then array['shelf', 'offer_sent', 'rejected', 'abandoned']
    when 'shelf'       then array['offer_sent', 'rejected', 'abandoned']
    when 'offer_sent'  then array['hired', 'shelf', 'declined', 'rejected', 'abandoned']
    else '{}'
  end::public.application_stage[];
$$;

-- Moving into these needs text: remarks for an interview or cleared, a
-- reason for shelf, rejected, declined or abandoned.
create function public.application_stage_needs_reason(p_stage public.application_stage)
returns boolean language sql immutable set search_path = '' as $$
  select p_stage in ('interview_1', 'interview_2', 'interview_3', 'cleared',
                     'shelf', 'rejected', 'declined', 'abandoned');
$$;

-- The stages the hiring team sees.
create function public.application_team_stage(p_stage public.application_stage)
returns boolean language sql immutable set search_path = '' as $$
  select p_stage in ('screened', 'shortlisted', 'test', 'interview_1', 'interview_2', 'interview_3', 'cleared');
$$;

-- The stages the hiring team may move an application out of.
create function public.application_team_movable(p_stage public.application_stage)
returns boolean language sql immutable set search_path = '' as $$
  select p_stage in ('screened', 'shortlisted', 'test', 'interview_1', 'interview_2', 'interview_3');
$$;

-- Where the hiring team may move an application from a stage: the next
-- stages, except that from screened they only shortlist or reject (HR then
-- sets up the test or interview).
create function public.application_team_next_stages(p_stage public.application_stage)
returns public.application_stage[] language sql immutable set search_path = '' as $$
  select case p_stage
    when 'screened' then array['shortlisted', 'rejected']::public.application_stage[]
    else public.application_next_stages(p_stage)
  end;
$$;

-- The caller is the job's hiring manager or one of its interviewers.
create function public.is_hiring_team(p_job_opening_id uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.job_openings j
                  where j.id = p_job_opening_id and j.manager_id = public.current_employee_id())
      or exists (select 1 from public.job_opening_interviewers i
                  where i.job_opening_id = p_job_opening_id
                    and i.employee_id = public.current_employee_id());
$$;

-- The caller is on the hiring team of any job (gates the Applications page).
create function public.on_hiring_team()
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.job_openings j where j.manager_id = public.current_employee_id())
      or exists (select 1 from public.job_opening_interviewers i
                  where i.employee_id = public.current_employee_id());
$$;

create function public.can_see_application(p_job_opening_id uuid, p_stage public.application_stage)
returns boolean language sql stable set search_path = '' as $$
  select public.is_hr()
      or (public.application_team_stage(p_stage) and public.is_hiring_team(p_job_opening_id));
$$;

-- HR, or the job's hiring manager while the application is in a stage the
-- hiring team sees. Takes text so the storage policies can pass a folder name.
create function public.can_attach_test_files(p_application_id text)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.job_applications a
      join public.job_openings j on j.id = a.job_opening_id
     where a.id::text = p_application_id
       and (public.is_hr()
            or (j.manager_id = public.current_employee_id() and public.application_team_stage(a.stage))));
$$;

-- A job's applications that the caller can see. A computed field
-- (select=…,application_count): PostgREST's embedded count would be a
-- whole-row reference, refused because the hidden columns aren't selectable.
create function public.application_count(p_job public.job_openings)
returns integer language sql stable set search_path = '' as $$
  select count(*)::integer from public.job_applications a where a.job_opening_id = p_job.id;
$$;

-- Current salary (with its currency), expected salary, the current
-- employer's benefits and HR's notes, for HR and the job's hiring manager.
-- No row for anyone else.
create function public.application_hr_details(p_application_id uuid)
returns table (current_salary integer, current_salary_currency text, expected_salary integer,
               current_benefits text, hr_notes text)
language sql stable security definer set search_path = '' as $$
  select a.current_salary, a.current_salary_currency, a.expected_salary, a.current_benefits, a.hr_notes
    from public.job_applications a
    join public.job_openings j on j.id = a.job_opening_id
   where a.id = p_application_id
     and public.can_see_application(a.job_opening_id, a.stage)
     and (public.is_hr() or j.manager_id = public.current_employee_id());
$$;

-- HR fills in or corrects what the applicant gave (current salary and its
-- currency, current benefits, reason for switching, notice period) and sets
-- their notes. Empty text clears; no currency keeps the one there.
create function public.application_set_hr_details(
  p_application_id uuid, p_current_salary integer, p_current_salary_currency text,
  p_current_benefits text, p_switch_reason text, p_notice_period_days integer, p_hr_notes text)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if not public.is_hr() then
    raise exception 'Only HR can change these details.' using errcode = '42501';
  end if;
  update public.job_applications
     set current_salary = p_current_salary,
         current_salary_currency = coalesce(p_current_salary_currency, current_salary_currency),
         current_benefits = nullif(trim(p_current_benefits), ''),
         switch_reason = nullif(trim(p_switch_reason), ''),
         notice_period_days = p_notice_period_days,
         hr_notes = nullif(trim(p_hr_notes), '')
   where id = p_application_id;
  if not found then
    raise exception 'Application not found.' using errcode = 'P0002';
  end if;
end;
$$;

-- The application has a standing move on from the test (not to rejected or
-- abandoned): it must keep at least one test file.
create function public.application_passed_test(p_application_id uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.application_stage_events e
                  where e.application_id = p_application_id and e.kind = 'move' and e.undone_at is null
                    and e.from_stage = 'test' and e.to_stage not in ('rejected', 'abandoned'));
$$;

-- Attach a file already uploaded into the application's folder. Up to three.
create function public.application_add_test_file(p_application_id uuid, p_path text, p_name text)
returns uuid language plpgsql security definer set search_path = '' as $$
declare
  v_app public.job_applications;
  v_id  uuid;
begin
  select * into v_app from public.job_applications where id = p_application_id for update;
  if not found or public.current_employee_id() is null
     or not public.can_see_application(v_app.job_opening_id, v_app.stage) then
    raise exception 'Application not found.' using errcode = 'P0002';
  end if;
  if not public.can_attach_test_files(p_application_id::text) then
    raise exception 'Only HR and the hiring manager can attach test files.' using errcode = '42501';
  end if;
  if split_part(p_path, '/', 1) <> p_application_id::text
     or not exists (select 1 from storage.objects o
                     where o.bucket_id = 'application-tests' and o.name = p_path) then
    raise exception 'Upload the file before attaching it.';
  end if;
  if (select count(*) from public.application_test_files f where f.application_id = p_application_id) >= 3 then
    raise exception 'An application takes up to 3 test files.' using errcode = '23514';
  end if;
  insert into public.application_test_files (application_id, storage_path, file_name, uploaded_by)
  values (p_application_id, p_path, left(trim(p_name), 255), public.current_employee_id())
  returning id into v_id;
  return v_id;
end;
$$;

-- Detach a file; returns its path so the caller can remove it from storage.
-- Once the application has moved on from the test, its last file stays.
create function public.application_remove_test_file(p_file_id uuid)
returns text language plpgsql security definer set search_path = '' as $$
declare
  v_file public.application_test_files;
  v_app  public.job_applications;
begin
  select * into v_file from public.application_test_files where id = p_file_id;
  if found then
    select * into v_app from public.job_applications where id = v_file.application_id for update;
  end if;
  if v_file.id is null or public.current_employee_id() is null
     or not public.can_see_application(v_app.job_opening_id, v_app.stage) then
    raise exception 'Test file not found.' using errcode = 'P0002';
  end if;
  if not public.can_attach_test_files(v_app.id::text) then
    raise exception 'Only HR and the hiring manager can remove test files.' using errcode = '42501';
  end if;
  if public.application_passed_test(v_app.id)
     and (select count(*) from public.application_test_files f where f.application_id = v_app.id) <= 1 then
    raise exception 'The application has moved on from the test, so it keeps at least one test file.'
      using errcode = '23514';
  end if;
  delete from public.application_test_files where id = p_file_id;
  return v_file.storage_path;
end;
$$;

-- Move an application to one of its next stages (with a reason where one is
-- required). The only way forward, except to hired (application_hire).
-- Moving on from the test takes a test score, and from an interview a rating
-- for each of the job's interview questions; neither when abandoned. Moving
-- on from the test, except to rejected or abandoned, needs a test file.
create function public.application_move(
  p_application_id uuid, p_stage public.application_stage, p_reason text default null,
  p_test_score smallint default null, p_ratings smallint[] default null)
returns void language plpgsql security definer set search_path = '' as $$
declare
  v_me        uuid := public.current_employee_id();
  v_app       public.job_applications;
  v_reason    text := nullif(trim(p_reason), '');
  v_scored    boolean;
  v_questions text[];
begin
  select * into v_app from public.job_applications where id = p_application_id for update;
  if not found or v_me is null or not public.can_see_application(v_app.job_opening_id, v_app.stage) then
    raise exception 'Application not found.' using errcode = 'P0002';
  end if;
  if not public.is_hr() and not public.application_team_movable(v_app.stage) then
    raise exception 'Only HR can move an application on from this stage.' using errcode = '42501';
  end if;
  if not p_stage = any (public.application_next_stages(v_app.stage)) then
    raise exception 'An application can''t move from % to %.', v_app.stage, p_stage;
  end if;
  if not public.is_hr() and not p_stage = any (public.application_team_next_stages(v_app.stage)) then
    raise exception 'Only HR can move an application from % to %.', v_app.stage, p_stage using errcode = '42501';
  end if;
  if p_stage = 'hired' then
    raise exception 'Hire through application_hire, which creates the employee record.';
  end if;
  if public.application_stage_needs_reason(p_stage) and v_reason is null then
    raise exception 'Give a reason for moving this application to %.', p_stage using errcode = '23514';
  end if;

  v_scored := p_stage <> 'abandoned';
  if v_app.stage = 'test' and v_scored then
    if p_test_score is null or p_test_score not between 1 and 5 then
      raise exception 'Give the test a score from 1 to 5.' using errcode = '23514';
    end if;
  elsif p_test_score is not null then
    raise exception 'Only a move on from the test takes a test score.' using errcode = '23514';
  end if;
  if v_app.stage = 'test' and p_stage not in ('rejected', 'abandoned')
     and not exists (select 1 from public.application_test_files f where f.application_id = p_application_id) then
    raise exception 'Attach the submitted test before moving the application on.' using errcode = '23514';
  end if;
  if v_app.stage in ('interview_1', 'interview_2', 'interview_3') and v_scored then
    select j.interview_questions into v_questions
      from public.job_openings j where j.id = v_app.job_opening_id;
    if p_ratings is null or cardinality(p_ratings) <> cardinality(v_questions)
       or array_position(p_ratings, null) is not null
       or not (1 <= all (p_ratings) and 5 >= all (p_ratings)) then
      raise exception 'Rate every interview question from 1 to 5.' using errcode = '23514';
    end if;
  elsif p_ratings is not null then
    raise exception 'Only a move on from an interview takes ratings.' using errcode = '23514';
  end if;

  update public.job_applications set stage = p_stage, stage_changed_at = now()
   where id = p_application_id;
  insert into public.application_stage_events
    (application_id, kind, from_stage, to_stage, reason, created_by,
     test_score, interview_questions, interview_ratings)
  values (p_application_id, 'move', v_app.stage, p_stage, v_reason, v_me,
          p_test_score, case when p_ratings is not null then v_questions end, p_ratings);
end;
$$;

-- HR adds an application received elsewhere, for an open job, into one of
-- the early stages. The CV must already be uploaded into that job's folder.
-- Returns the new application's id.
create function public.application_add(
  p_job_opening_id uuid, p_stage public.application_stage, p_reason text,
  p_full_name text, p_email text, p_phone text,
  p_current_salary integer, p_current_salary_currency text, p_expected_salary integer,
  p_current_benefits text, p_switch_reason text, p_notice_period_days integer,
  p_note text, p_resume_path text, p_resume_name text)
returns uuid language plpgsql security definer set search_path = '' as $$
declare
  v_me     uuid := public.current_employee_id();
  v_reason text := nullif(trim(p_reason), '');
  v_id     uuid;
begin
  if v_me is null or not public.is_hr() then
    raise exception 'Only HR can add applications.' using errcode = '42501';
  end if;
  if not exists (select 1 from public.job_openings j where j.id = p_job_opening_id and j.status = 'open') then
    raise exception 'Applications can only be added to an open job.' using errcode = 'P0002';
  end if;
  if p_stage is null or p_stage not in ('screened', 'shortlisted', 'test', 'interview_1') then
    raise exception 'An added application starts at Screened, Shortlisted, Test or Interview 1.' using errcode = '23514';
  end if;
  if public.application_stage_needs_reason(p_stage) and v_reason is null then
    raise exception 'Give remarks for adding this application at %.', p_stage using errcode = '23514';
  end if;
  if split_part(p_resume_path, '/', 1) <> p_job_opening_id::text
     or not exists (select 1 from storage.objects o
                     where o.bucket_id = 'job-applications' and o.name = p_resume_path) then
    raise exception 'Upload the CV before adding the application.';
  end if;

  insert into public.job_applications
    (job_opening_id, full_name, email, phone, current_salary, current_salary_currency, expected_salary,
     current_benefits, switch_reason, notice_period_days, note, resume_path, resume_name,
     stage, added_by)
  values (p_job_opening_id, trim(p_full_name), lower(trim(p_email)), trim(p_phone),
          p_current_salary, coalesce(p_current_salary_currency, 'PKR'), p_expected_salary,
          nullif(trim(p_current_benefits), ''), nullif(trim(p_switch_reason), ''), p_notice_period_days,
          nullif(trim(p_note), ''), p_resume_path, trim(p_resume_name),
          p_stage, v_me)
  returning id into v_id;
  insert into public.application_stage_events (application_id, kind, from_stage, to_stage, reason, created_by)
  values (v_id, 'move', 'new', p_stage, v_reason, v_me);
  return v_id;
end;
$$;

-- HR only: move an application back to where its last (not yet undone) move
-- came from. Repeated undos walk further back. A hire stays while the
-- employee record it created exists.
create function public.application_undo(p_application_id uuid, p_reason text default null)
returns void language plpgsql security definer set search_path = '' as $$
declare
  v_me    uuid := public.current_employee_id();
  v_app   public.job_applications;
  v_event public.application_stage_events;
begin
  if not public.is_hr() then
    raise exception 'Only HR can undo a move.' using errcode = '42501';
  end if;
  select * into v_app from public.job_applications where id = p_application_id for update;
  if not found then
    raise exception 'Application not found.' using errcode = 'P0002';
  end if;
  select * into v_event from public.application_stage_events
   where application_id = p_application_id and kind = 'move' and undone_at is null
   order by id desc limit 1;
  if not found or v_event.to_stage <> v_app.stage then
    raise exception 'There is no move to undo.';
  end if;
  if exists (select 1 from public.onboardings o where o.application_id = p_application_id) then
    raise exception 'This hire created an employee record. A company admin must delete it before the hire can be undone.';
  end if;

  update public.application_stage_events set undone_by = v_me, undone_at = now()
   where id = v_event.id;
  update public.job_applications set stage = v_event.from_stage, stage_changed_at = now()
   where id = p_application_id;
  insert into public.application_stage_events
    (application_id, kind, from_stage, to_stage, reason, created_by)
  values (p_application_id, 'undo', v_app.stage, v_event.from_stage, nullif(trim(p_reason), ''), v_me);
end;
$$;

-- HR only: hire an applicant who has an offer. Creates their employee record
-- (status joining, the job's title as theirs) and their onboarding, due the
-- day after joining, with the checklist copied in, then moves the application
-- to hired.
create function public.application_hire(
  p_application_id uuid, p_company_email text, p_date_of_joining date, p_reason text default null)
returns uuid language plpgsql security definer set search_path = '' as $$
declare
  v_me         uuid := public.current_employee_id();
  v_app        public.job_applications;
  v_job        public.job_openings;
  v_employee   uuid;
  v_onboarding uuid;
begin
  if not public.is_hr() then
    raise exception 'Only HR can hire.' using errcode = '42501';
  end if;
  select * into v_app from public.job_applications where id = p_application_id for update;
  if not found then
    raise exception 'Application not found.' using errcode = 'P0002';
  end if;
  if not 'hired' = any (public.application_next_stages(v_app.stage)) then
    raise exception 'An application can''t move from % to hired.', v_app.stage;
  end if;
  if nullif(trim(p_company_email), '') is null or p_date_of_joining is null then
    raise exception 'Give the new employee''s company email and date of joining.' using errcode = '23514';
  end if;
  select * into v_job from public.job_openings where id = v_app.job_opening_id;

  insert into public.employees
    (full_name, company_email, date_of_joining, personal_email, phone, department_id, designation_id, job_title, status)
  values (v_app.full_name, lower(trim(p_company_email)), p_date_of_joining, v_app.email, v_app.phone,
          v_job.department_id, v_job.designation_id, v_job.title, 'joining')
  returning id into v_employee;

  insert into public.onboardings (employee_id, application_id, due_date, created_by)
  values (v_employee, v_app.id, p_date_of_joining + 1, v_me)
  returning id into v_onboarding;
  -- The checklist: sections for everyone, and those for the job's department.
  perform public.onboarding_sync(v_onboarding);

  update public.job_applications set stage = 'hired', stage_changed_at = now()
   where id = p_application_id;
  insert into public.application_stage_events
    (application_id, kind, from_stage, to_stage, reason, created_by)
  values (p_application_id, 'move', v_app.stage, 'hired', nullif(trim(p_reason), ''), v_me);
  return v_onboarding;
end;
$$;

-- ---------------------------------------------------------------------------
-- Onboarding actions (RPCs). The checklist's order changes only through the
-- reorder functions (company admins); an onboarding only through the rest (HR).
-- ---------------------------------------------------------------------------

-- Each reorder takes every id, in the new order, so a stale list is refused
-- rather than half applied.
create function public.onboarding_reorder_sections(p_ids uuid[])
returns void language plpgsql security definer set search_path = '' as $$
begin
  if not public.is_company_admin() then
    raise exception 'Only a company admin can change the onboarding checklist.' using errcode = '42501';
  end if;
  if cardinality(p_ids) is distinct from (select count(*) from public.onboarding_template_sections)::integer
     or exists (select 1 from public.onboarding_template_sections s where s.id <> all (p_ids)) then
    raise exception 'The checklist has changed. Reload and try again.';
  end if;
  update public.onboarding_template_sections s set sort_order = o.n - 1
    from unnest(p_ids) with ordinality as o(id, n)
   where s.id = o.id;
end;
$$;

create function public.onboarding_reorder_tasks(p_section_id uuid, p_ids uuid[])
returns void language plpgsql security definer set search_path = '' as $$
begin
  if not public.is_company_admin() then
    raise exception 'Only a company admin can change the onboarding checklist.' using errcode = '42501';
  end if;
  if cardinality(p_ids) is distinct from
       (select count(*) from public.onboarding_template_tasks t where t.section_id = p_section_id)::integer
     or exists (select 1 from public.onboarding_template_tasks t
                 where t.section_id = p_section_id and t.id <> all (p_ids)) then
    raise exception 'The checklist has changed. Reload and try again.';
  end if;
  update public.onboarding_template_tasks t set sort_order = o.n - 1
    from unnest(p_ids) with ordinality as o(id, n)
   where t.id = o.id and t.section_id = p_section_id;
end;
$$;

-- HR, or the employee's manager in the org chart.
create function public.can_see_onboarding(p_employee_id uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select public.is_hr() or public.is_manager_of(p_employee_id);
$$;

-- HR ticks any checklist task; anyone else (the manager) only those from
-- their own department's sections.
create function public.can_tick_checklist_task(p_department_id uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select public.is_hr()
      or p_department_id = (select e.department_id from public.employees e
                             where e.id = public.current_employee_id());
$$;


-- Tick a task off, or untick it, while the onboarding is in progress: HR any
-- task, the employee's manager those from their own department's sections.
create function public.onboarding_task_set(p_task_id uuid, p_done boolean)
returns void language plpgsql security definer set search_path = '' as $$
declare
  v_status     public.onboarding_status;
  v_employee   uuid;
  v_department uuid;
begin
  select o.status, o.employee_id, t.department_id into v_status, v_employee, v_department
    from public.onboarding_tasks t join public.onboardings o on o.id = t.onboarding_id
   where t.id = p_task_id for update of o;
  if not found or not public.can_see_onboarding(v_employee) then
    raise exception 'Task not found.' using errcode = 'P0002';
  end if;
  if not public.can_tick_checklist_task(v_department) then
    raise exception 'Only HR can tick this task. Managers tick the tasks for their own department.'
      using errcode = '42501';
  end if;
  if v_status <> 'in_progress' then
    raise exception 'This onboarding is already %.', v_status;
  end if;
  update public.onboarding_tasks
     set done_by = case when p_done then public.current_employee_id() end,
         done_at = case when p_done then now() end
   where id = p_task_id;
end;
$$;

-- Mark an onboarding complete, whatever is still unticked.
create function public.onboarding_complete(p_onboarding_id uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare
  v_status public.onboarding_status;
begin
  if not public.is_hr() then
    raise exception 'Only HR can complete an onboarding.' using errcode = '42501';
  end if;
  select status into v_status from public.onboardings where id = p_onboarding_id for update;
  if not found then
    raise exception 'Onboarding not found.' using errcode = 'P0002';
  end if;
  if v_status <> 'in_progress' then
    raise exception 'This onboarding is already %.', v_status;
  end if;
  update public.onboardings
     set status = 'completed', completed_by = public.current_employee_id(), completed_at = now()
   where id = p_onboarding_id;
end;
$$;

create function public.onboarding_cancel(p_onboarding_id uuid, p_reason text)
returns void language plpgsql security definer set search_path = '' as $$
declare
  v_status public.onboarding_status;
begin
  if not public.is_hr() then
    raise exception 'Only HR can cancel an onboarding.' using errcode = '42501';
  end if;
  select status into v_status from public.onboardings where id = p_onboarding_id for update;
  if not found then
    raise exception 'Onboarding not found.' using errcode = 'P0002';
  end if;
  if v_status <> 'in_progress' then
    raise exception 'This onboarding is already %.', v_status;
  end if;
  if nullif(trim(p_reason), '') is null then
    raise exception 'Give a reason for cancelling this onboarding.' using errcode = '23514';
  end if;
  update public.onboardings
     set status = 'cancelled', cancelled_by = public.current_employee_id(), cancelled_at = now(),
         cancel_reason = trim(p_reason)
   where id = p_onboarding_id;
end;
$$;

-- HR starts an onboarding for someone joining who has none (a record made by
-- hand rather than by a hire): due the day after joining, with the checklist.
create function public.onboarding_start(p_employee_id uuid)
returns uuid language plpgsql security definer set search_path = '' as $$
declare
  v_employee   public.employees;
  v_onboarding uuid;
begin
  if not public.is_hr() then
    raise exception 'Only HR can start an onboarding.' using errcode = '42501';
  end if;
  select * into v_employee from public.employees where id = p_employee_id for update;
  if not found then
    raise exception 'Employee not found.' using errcode = 'P0002';
  end if;
  if v_employee.status <> 'joining' then
    raise exception 'Only someone joining can be onboarded.';
  end if;
  if exists (select 1 from public.onboardings o where o.employee_id = p_employee_id) then
    raise exception 'They already have an onboarding.' using errcode = '23505';
  end if;
  insert into public.onboardings (employee_id, due_date, created_by)
  values (p_employee_id, v_employee.date_of_joining + 1, public.current_employee_id())
  returning id into v_onboarding;
  -- The checklist: sections for everyone, and those for their department.
  perform public.onboarding_sync(v_onboarding);
  return v_onboarding;
end;
$$;

-- ---------------------------------------------------------------------------
-- Offboarding actions. The checklist's order changes only through the
-- reorder functions (company admins); an offboarding only through the rest.
-- ---------------------------------------------------------------------------

-- HR, or the employee's manager in the org chart — never the employee.
create function public.can_work_offboarding(p_employee_id uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select p_employee_id is distinct from public.current_employee_id()
     and (public.is_hr() or public.is_manager_of(p_employee_id));
$$;

-- Starts an offboarding, with a copy of the checklist, when someone is put on
-- notice; cancels the one under way if they go back to working (from notice,
-- left or terminated).
create function public.employees_offboarding()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  v_offboarding uuid;
begin
  if new.status = 'notice_period'
     and (tg_op = 'INSERT' or old.status is distinct from 'notice_period')
     and not exists (select 1 from public.offboardings o
                      where o.employee_id = new.id and o.status = 'in_progress') then
    insert into public.offboardings (employee_id, last_working_day, started_by)
    values (new.id, new.date_of_separation, public.current_employee_id())
    returning id into v_offboarding;
    -- The checklist: sections for everyone, and those for their department.
    perform public.offboarding_sync(v_offboarding);
  elsif tg_op = 'UPDATE' and old.status in ('notice_period', 'left', 'terminated')
        and new.status in ('probation', 'extended_probation', 'active') then
    update public.offboardings
       set status = 'cancelled', cancelled_by = public.current_employee_id(), cancelled_at = now(),
           cancel_reason = 'Back to ' || replace(new.status::text, '_', ' ')
                           || ' from ' || replace(old.status::text, '_', ' ') || '.'
     where employee_id = new.id and status = 'in_progress';
  end if;
  return null;
end;
$$;

create trigger employees_offboarding
  after insert or update of status on public.employees
  for each row execute function public.employees_offboarding();

-- HR starts an offboarding for someone on notice, left or terminated who has
-- none in progress and none completed since (never their own): the last
-- working day is their date of separation, the reason terminated if they were.
create function public.offboarding_start(p_employee_id uuid)
returns uuid language plpgsql security definer set search_path = '' as $$
declare
  v_employee    public.employees;
  v_offboarding uuid;
begin
  if not public.is_hr() then
    raise exception 'Only HR can start an offboarding.' using errcode = '42501';
  end if;
  select * into v_employee from public.employees where id = p_employee_id for update;
  if not found or not public.can_work_offboarding(p_employee_id) then
    raise exception 'Employee not found.' using errcode = 'P0002';
  end if;
  if v_employee.status not in ('notice_period', 'left', 'terminated') then
    raise exception 'Only someone on notice, left or terminated can be offboarded.';
  end if;
  if exists (select 1 from public.offboardings o
              where o.employee_id = p_employee_id and o.status = 'in_progress') then
    raise exception 'Their offboarding is already in progress.' using errcode = '23505';
  end if;
  if (select o.status from public.offboardings o where o.employee_id = p_employee_id
       order by o.started_at desc limit 1) = 'completed' then
    raise exception 'They have already been offboarded.' using errcode = '23505';
  end if;
  insert into public.offboardings (employee_id, reason, last_working_day, started_by)
  values (p_employee_id, case when v_employee.status = 'terminated' then 'terminated'::public.offboarding_reason end,
          v_employee.date_of_separation, public.current_employee_id())
  returning id into v_offboarding;
  -- The checklist: sections for everyone, and those for their department.
  perform public.offboarding_sync(v_offboarding);
  return v_offboarding;
end;
$$;

-- Each reorder takes every id, in the new order, so a stale list is refused
-- rather than half applied.
create function public.offboarding_reorder_sections(p_ids uuid[])
returns void language plpgsql security definer set search_path = '' as $$
begin
  if not public.is_company_admin() then
    raise exception 'Only a company admin can change the offboarding checklist.' using errcode = '42501';
  end if;
  if cardinality(p_ids) is distinct from (select count(*) from public.offboarding_template_sections)::integer
     or exists (select 1 from public.offboarding_template_sections s where s.id <> all (p_ids)) then
    raise exception 'The checklist has changed. Reload and try again.';
  end if;
  update public.offboarding_template_sections s set sort_order = o.n - 1
    from unnest(p_ids) with ordinality as o(id, n)
   where s.id = o.id;
end;
$$;

create function public.offboarding_reorder_tasks(p_section_id uuid, p_ids uuid[])
returns void language plpgsql security definer set search_path = '' as $$
begin
  if not public.is_company_admin() then
    raise exception 'Only a company admin can change the offboarding checklist.' using errcode = '42501';
  end if;
  if cardinality(p_ids) is distinct from
       (select count(*) from public.offboarding_template_tasks t where t.section_id = p_section_id)::integer
     or exists (select 1 from public.offboarding_template_tasks t
                 where t.section_id = p_section_id and t.id <> all (p_ids)) then
    raise exception 'The checklist has changed. Reload and try again.';
  end if;
  update public.offboarding_template_tasks t set sort_order = o.n - 1
    from unnest(p_ids) with ordinality as o(id, n)
   where t.id = o.id and t.section_id = p_section_id;
end;
$$;

-- HR sets why the employee is leaving and their last working day. Changing
-- either clears the sign-offs given.
create function public.offboarding_set_details(
  p_offboarding_id uuid, p_reason public.offboarding_reason, p_last_working_day date)
returns void language plpgsql security definer set search_path = '' as $$
declare
  v_offboarding public.offboardings;
begin
  select * into v_offboarding from public.offboardings where id = p_offboarding_id for update;
  if not found or not public.can_work_offboarding(v_offboarding.employee_id) then
    raise exception 'Offboarding not found.' using errcode = 'P0002';
  end if;
  if not public.is_hr() then
    raise exception 'Only HR can change the reason and last working day.' using errcode = '42501';
  end if;
  if v_offboarding.status <> 'in_progress' then
    raise exception 'This offboarding is already %.', v_offboarding.status;
  end if;
  if (p_reason, p_last_working_day)
     is distinct from (v_offboarding.reason, v_offboarding.last_working_day) then
    update public.offboardings
       set reason = p_reason, last_working_day = p_last_working_day,
           hr_signed_by = null, hr_signed_at = null, manager_signed_by = null, manager_signed_at = null
     where id = p_offboarding_id;
  end if;
end;
$$;

-- Tick a task off, or untick it (which clears the sign-offs): HR any task,
-- the manager those from their own department's sections.
create function public.offboarding_task_set(p_task_id uuid, p_done boolean)
returns void language plpgsql security definer set search_path = '' as $$
declare
  v_offboarding public.offboardings;
  v_department  uuid;
begin
  select o.* into v_offboarding
    from public.offboarding_tasks t join public.offboardings o on o.id = t.offboarding_id
   where t.id = p_task_id for update of o;
  if not found or not public.can_work_offboarding(v_offboarding.employee_id) then
    raise exception 'Task not found.' using errcode = 'P0002';
  end if;
  select t.department_id into v_department from public.offboarding_tasks t where t.id = p_task_id;
  if not public.can_tick_checklist_task(v_department) then
    raise exception 'Only HR can tick this task. Managers tick the tasks for their own department.'
      using errcode = '42501';
  end if;
  if v_offboarding.status <> 'in_progress' then
    raise exception 'This offboarding is already %.', v_offboarding.status;
  end if;
  update public.offboarding_tasks
     set done_by = case when p_done then public.current_employee_id() end,
         done_at = case when p_done then now() end
   where id = p_task_id and (done_at is null) = p_done;
  if not p_done and found then
    update public.offboardings
       set hr_signed_by = null, hr_signed_at = null, manager_signed_by = null, manager_signed_at = null
     where id = v_offboarding.id;
  end if;
end;
$$;

-- Brings an onboarding in progress in line with the checklist for the
-- employee's department. Does nothing to a closed one.
create function public.onboarding_sync(p_onboarding_id uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare
  v_department uuid;
begin
  select e.department_id into v_department
    from public.onboardings o join public.employees e on e.id = o.employee_id
   where o.id = p_onboarding_id and o.status = 'in_progress';
  if not found then
    return;
  end if;
  delete from public.onboarding_tasks k
   where k.onboarding_id = p_onboarding_id
     and not exists (select 1 from public.onboarding_template_tasks t
                       join public.onboarding_template_sections s on s.id = t.section_id
                      where t.id = k.template_task_id
                        and (s.department_id is null or s.department_id = v_department));
  update public.onboarding_tasks k
     set section = s.name, section_order = s.sort_order, title = t.title, sort_order = t.sort_order,
         department_id = s.department_id
    from public.onboarding_template_tasks t
    join public.onboarding_template_sections s on s.id = t.section_id
   where k.onboarding_id = p_onboarding_id and k.template_task_id = t.id
     and (k.section, k.section_order, k.title, k.sort_order, k.department_id)
         is distinct from (s.name, s.sort_order, t.title, t.sort_order, s.department_id);
  insert into public.onboarding_tasks
    (onboarding_id, template_task_id, section, section_order, title, sort_order, department_id)
  select p_onboarding_id, t.id, s.name, s.sort_order, t.title, t.sort_order, s.department_id
    from public.onboarding_template_tasks t
    join public.onboarding_template_sections s on s.id = t.section_id
   where (s.department_id is null or s.department_id = v_department)
     and not exists (select 1 from public.onboarding_tasks k
                      where k.onboarding_id = p_onboarding_id and k.template_task_id = t.id);
end;
$$;

-- The same for an offboarding; a task added clears the sign-offs given.
create function public.offboarding_sync(p_offboarding_id uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare
  v_department uuid;
begin
  select e.department_id into v_department
    from public.offboardings o join public.employees e on e.id = o.employee_id
   where o.id = p_offboarding_id and o.status = 'in_progress';
  if not found then
    return;
  end if;
  delete from public.offboarding_tasks k
   where k.offboarding_id = p_offboarding_id
     and not exists (select 1 from public.offboarding_template_tasks t
                       join public.offboarding_template_sections s on s.id = t.section_id
                      where t.id = k.template_task_id
                        and (s.department_id is null or s.department_id = v_department));
  update public.offboarding_tasks k
     set section = s.name, section_order = s.sort_order, title = t.title, sort_order = t.sort_order,
         department_id = s.department_id
    from public.offboarding_template_tasks t
    join public.offboarding_template_sections s on s.id = t.section_id
   where k.offboarding_id = p_offboarding_id and k.template_task_id = t.id
     and (k.section, k.section_order, k.title, k.sort_order, k.department_id)
         is distinct from (s.name, s.sort_order, t.title, t.sort_order, s.department_id);
  insert into public.offboarding_tasks
    (offboarding_id, template_task_id, section, section_order, title, sort_order, department_id)
  select p_offboarding_id, t.id, s.name, s.sort_order, t.title, t.sort_order, s.department_id
    from public.offboarding_template_tasks t
    join public.offboarding_template_sections s on s.id = t.section_id
   where (s.department_id is null or s.department_id = v_department)
     and not exists (select 1 from public.offboarding_tasks k
                      where k.offboarding_id = p_offboarding_id and k.template_task_id = t.id);
  if found then
    update public.offboardings
       set hr_signed_by = null, hr_signed_at = null, manager_signed_by = null, manager_signed_at = null
     where id = p_offboarding_id;
  end if;
end;
$$;

-- Any change to a checklist reaches every one of its kind in progress.
create function public.onboarding_checklist_changed()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  perform public.onboarding_sync(o.id) from public.onboardings o where o.status = 'in_progress';
  return null;
end;
$$;

create function public.offboarding_checklist_changed()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  perform public.offboarding_sync(o.id) from public.offboardings o where o.status = 'in_progress';
  return null;
end;
$$;

create trigger onboarding_checklist_changed
  after insert or update or delete on public.onboarding_template_sections
  for each statement execute function public.onboarding_checklist_changed();
create trigger onboarding_checklist_changed
  after insert or update or delete on public.onboarding_template_tasks
  for each statement execute function public.onboarding_checklist_changed();
create trigger offboarding_checklist_changed
  after insert or update or delete on public.offboarding_template_sections
  for each statement execute function public.offboarding_checklist_changed();
create trigger offboarding_checklist_changed
  after insert or update or delete on public.offboarding_template_tasks
  for each statement execute function public.offboarding_checklist_changed();

-- An employee moved to another department gets that department's sections.
create function public.employees_checklists()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  perform public.onboarding_sync(o.id) from public.onboardings o
    where o.employee_id = new.id and o.status = 'in_progress';
  perform public.offboarding_sync(o.id) from public.offboardings o
    where o.employee_id = new.id and o.status = 'in_progress';
  return null;
end;
$$;

create trigger employees_checklists
  after update of department_id on public.employees
  for each row when (old.department_id is distinct from new.department_id)
  execute function public.employees_checklists();

-- HR and the manager sign off, as whichever they are (both, for a manager
-- who is HR). The manager is resolved now, from the org chart; with none, HR
-- alone. The last sign-off completes the offboarding and marks the employee
-- as left, or terminated, from their last working day.
create function public.offboarding_sign_off(p_offboarding_id uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare
  v_me          uuid := public.current_employee_id();
  v_offboarding public.offboardings;
  v_manager     uuid;
  v_as_hr       boolean;
  v_as_manager  boolean;
begin
  select * into v_offboarding from public.offboardings where id = p_offboarding_id for update;
  if not found or not public.can_work_offboarding(v_offboarding.employee_id) then
    raise exception 'Offboarding not found.' using errcode = 'P0002';
  end if;
  if v_offboarding.status <> 'in_progress' then
    raise exception 'This offboarding is already %.', v_offboarding.status;
  end if;
  if v_offboarding.reason is null or v_offboarding.last_working_day is null then
    raise exception 'HR has to set the reason and last working day first.';
  end if;
  if exists (select 1 from public.offboarding_tasks t
              where t.offboarding_id = p_offboarding_id and t.done_at is null) then
    raise exception 'Every task has to be ticked off first.';
  end if;
  if v_offboarding.last_working_day > public.company_today() then
    raise exception 'Sign-off opens on the last working day, %.', to_char(v_offboarding.last_working_day, 'DD Mon YYYY');
  end if;

  select n.manager_id into v_manager
    from public.org_chart_nodes n where n.employee_id = v_offboarding.employee_id;
  v_as_hr := public.is_hr() and v_offboarding.hr_signed_by is null;
  v_as_manager := v_manager is not distinct from v_me and v_offboarding.manager_signed_by is null;
  if not v_as_hr and not v_as_manager then
    raise exception 'You have already signed off.';
  end if;

  update public.offboardings
     set hr_signed_by = case when v_as_hr then v_me else hr_signed_by end,
         hr_signed_at = case when v_as_hr then now() else hr_signed_at end,
         manager_signed_by = case when v_as_manager then v_me else manager_signed_by end,
         manager_signed_at = case when v_as_manager then now() else manager_signed_at end
   where id = p_offboarding_id
  returning * into v_offboarding;

  if v_offboarding.hr_signed_by is not null
     and (v_offboarding.manager_signed_by is not null or v_manager is null) then
    update public.offboardings set status = 'completed', completed_at = now() where id = p_offboarding_id;
    update public.employees
       set status = case when v_offboarding.reason = 'terminated' then 'terminated' else 'left' end::public.employee_status,
           date_of_separation = v_offboarding.last_working_day
     where id = v_offboarding.employee_id;
  end if;
end;
$$;

-- HR closes an offboarding that won't go ahead. The employee's status stays
-- as it is.
create function public.offboarding_cancel(p_offboarding_id uuid, p_reason text)
returns void language plpgsql security definer set search_path = '' as $$
declare
  v_offboarding public.offboardings;
begin
  select * into v_offboarding from public.offboardings where id = p_offboarding_id for update;
  if not found or not public.can_work_offboarding(v_offboarding.employee_id) then
    raise exception 'Offboarding not found.' using errcode = 'P0002';
  end if;
  if not public.is_hr() then
    raise exception 'Only HR can cancel an offboarding.' using errcode = '42501';
  end if;
  if v_offboarding.status <> 'in_progress' then
    raise exception 'This offboarding is already %.', v_offboarding.status;
  end if;
  if nullif(trim(p_reason), '') is null then
    raise exception 'Give a reason for cancelling this offboarding.' using errcode = '23514';
  end if;
  update public.offboardings
     set status = 'cancelled', cancelled_by = public.current_employee_id(), cancelled_at = now(),
         cancel_reason = trim(p_reason)
   where id = p_offboarding_id;
end;
$$;

-- ---------------------------------------------------------------------------
-- Payroll actions (RPCs). The only way a payroll is created or moves status.
-- ---------------------------------------------------------------------------

-- Start a month's payroll with everyone who may log in (probation, active,
-- notice period). Refused if that month and year already has one; others
-- may be open at the same time.
create function public.payroll_create(p_year integer, p_month integer)
returns uuid language plpgsql security definer set search_path = '' as $$
declare
  v_id uuid;
begin
  if not public.can_manage_payroll() then
    raise exception 'Only HR and finance can create a payroll.' using errcode = '42501';
  end if;
  if p_year is null or p_month is null or p_year not between 2000 and 2999 or p_month not between 1 and 12 then
    raise exception 'Pick a month and year.' using errcode = '23514';
  end if;
  if exists (select 1 from public.payrolls where year = p_year and month = p_month) then
    raise exception 'There is already a payroll for %.', to_char(make_date(p_year, p_month, 1), 'FMMonth YYYY')
      using errcode = '23505';
  end if;

  insert into public.payrolls (year, month, created_by)
  values (p_year, p_month, public.current_employee_id())
  returning id into v_id;
  insert into public.payroll_items (payroll_id, employee_id)
  select v_id, e.id from public.employees e where public.is_login_status(e.status);
  return v_id;
end;
$$;

create function public.payroll_move(p_payroll_id uuid, p_status public.payroll_status)
returns void language plpgsql security definer set search_path = '' as $$
declare
  v_me      uuid := public.current_employee_id();
  v_payroll public.payrolls;
begin
  select * into v_payroll from public.payrolls where id = p_payroll_id for update;
  if not found or not public.can_manage_payroll() then
    raise exception 'Payroll not found.' using errcode = 'P0002';
  end if;

  if v_payroll.status = 'draft' and p_status = 'review' then
    if not exists (select 1 from public.payroll_items where payroll_id = p_payroll_id) then
      raise exception 'Add at least one employee before sending the payroll for review.';
    end if;
    update public.payrolls set status = 'review', submitted_by = v_me, submitted_at = now()
     where id = p_payroll_id;
  elsif v_payroll.status = 'review' and p_status = 'approved' then
    if not public.is_company_admin() then
      raise exception 'Only a company admin can approve a payroll.' using errcode = '42501';
    end if;
    update public.payrolls set status = 'approved', approved_by = v_me, approved_at = now()
     where id = p_payroll_id;
  elsif v_payroll.status in ('review', 'approved') and p_status = 'draft' then
    if not public.is_company_admin() then
      raise exception 'Only a company admin can send a payroll back to draft.' using errcode = '42501';
    end if;
    update public.payrolls
       set status = 'draft', submitted_by = null, submitted_at = null, approved_by = null, approved_at = null
     where id = p_payroll_id;
  elsif v_payroll.status = 'approved' and p_status = 'processed' then
    if not public.is_finance() then
      raise exception 'Only finance can mark a payroll processed.' using errcode = '42501';
    end if;
    update public.payrolls set status = 'processed', processed_by = v_me, processed_at = now()
     where id = p_payroll_id;
  elsif v_payroll.status = 'processed' and p_status = 'disbursed' then
    if not public.is_finance() then
      raise exception 'Only finance can mark a payroll disbursed.' using errcode = '42501';
    end if;
    update public.payrolls set status = 'disbursed', disbursed_by = v_me, disbursed_at = now()
     where id = p_payroll_id;
  else
    raise exception 'A payroll can''t move from % to %.', v_payroll.status, p_status;
  end if;
end;
$$;

-- ---------------------------------------------------------------------------
-- Equipment actions (RPCs). The only way equipment changes hands; each keeps
-- the assignment history.
-- ---------------------------------------------------------------------------

-- Assign to an employee from a date (today or earlier), ending the current
-- holder's assignment that day. The date can't go back past the equipment's
-- history. Needs an identifier and a purchase date; a request becomes active.
create function public.equipment_assign(p_equipment_id uuid, p_employee_id uuid, p_assigned_on date)
returns void language plpgsql security definer set search_path = '' as $$
declare
  v_me     uuid := public.current_employee_id();
  v_item   public.equipment;
  v_status public.employee_status;
  v_since  date;
begin
  if not public.can_manage_operations() then
    raise exception 'Only HR and finance can assign equipment.' using errcode = '42501';
  end if;
  select * into v_item from public.equipment where id = p_equipment_id for update;
  if not found then
    raise exception 'Equipment not found.' using errcode = 'P0002';
  end if;
  if v_item.identifier is null or v_item.purchase_date is null then
    raise exception 'Add its identifier and purchase date before assigning it.' using errcode = '23514';
  end if;
  if p_assigned_on is null or p_assigned_on > current_date then
    raise exception 'Pick an assignment date, today or earlier.' using errcode = '23514';
  end if;
  select status into v_status from public.employees where id = p_employee_id;
  if not found or v_status in ('left', 'terminated') then
    raise exception 'Equipment can only be assigned to a current employee.' using errcode = '23514';
  end if;
  if v_item.assigned_to = p_employee_id then
    raise exception 'It is already assigned to them.' using errcode = '23514';
  end if;
  select max(coalesce(unassigned_on, assigned_on)) into v_since
    from public.equipment_assignments where equipment_id = p_equipment_id;
  if p_assigned_on < v_since then
    raise exception 'Its assignment history runs to %. Pick that day or later.', to_char(v_since, 'FMDD Mon YYYY')
      using errcode = '23514';
  end if;

  update public.equipment_assignments set unassigned_on = p_assigned_on, unassigned_by = v_me
   where equipment_id = p_equipment_id and unassigned_on is null;
  insert into public.equipment_assignments (equipment_id, employee_id, assigned_on, assigned_by)
  values (p_equipment_id, p_employee_id, p_assigned_on, v_me);
  update public.equipment
     set assigned_to = p_employee_id, assigned_on = p_assigned_on,
         status = case when status = 'requested' then 'active'::public.equipment_status else status end
   where id = p_equipment_id;
end;
$$;

-- End the current assignment on a date (today or earlier, not before it began).
create function public.equipment_unassign(p_equipment_id uuid, p_unassigned_on date)
returns void language plpgsql security definer set search_path = '' as $$
declare
  v_item public.equipment;
begin
  if not public.can_manage_operations() then
    raise exception 'Only HR and finance can unassign equipment.' using errcode = '42501';
  end if;
  select * into v_item from public.equipment where id = p_equipment_id for update;
  if not found then
    raise exception 'Equipment not found.' using errcode = 'P0002';
  end if;
  if v_item.assigned_to is null then
    raise exception 'It isn''t assigned to anyone.' using errcode = '23514';
  end if;
  if p_unassigned_on is null or p_unassigned_on > current_date or p_unassigned_on < v_item.assigned_on then
    raise exception 'Pick a date from % to today.', to_char(v_item.assigned_on, 'FMDD Mon YYYY')
      using errcode = '23514';
  end if;

  update public.equipment_assignments set unassigned_on = p_unassigned_on, unassigned_by = public.current_employee_id()
   where equipment_id = p_equipment_id and unassigned_on is null;
  update public.equipment set assigned_to = null where id = p_equipment_id;
end;
$$;

-- The caller's own equipment, as their profile shows it: no vendor, files or
-- history. name is the previous build's copy of description.
create function public.my_equipment()
returns table (description text, identifier text, assigned_on date, name text)
language sql stable security definer set search_path = '' as $$
  select e.description, e.identifier, e.assigned_on, e.description
    from public.equipment e
   where e.assigned_to = public.current_employee_id()
   order by e.assigned_on desc, e.description;
$$;

-- The caller asks for equipment: a one-line description, up to 150
-- characters. Requested today, by them. Returns its id.
create function public.equipment_request(p_description text)
returns uuid language plpgsql security definer set search_path = '' as $$
declare
  v_me          uuid := public.current_employee_id();
  v_description text := trim(p_description);
  v_id          uuid;
begin
  if v_me is null then
    raise exception 'Not signed in.' using errcode = '42501';
  end if;
  if v_description is null or v_description = '' or length(v_description) > 150 or v_description ~ '[\r\n]' then
    raise exception 'Describe what you need in one line, up to 150 characters.' using errcode = '23514';
  end if;
  insert into public.equipment (description, status, request_date, requested_by)
  values (v_description, 'requested', public.company_today(), v_me)
  returning id into v_id;
  return v_id;
end;
$$;

-- The caller's requests still waiting: never assigned to anyone yet. A
-- declined one is gone; an assigned one is in my_equipment.
create function public.my_equipment_requests()
returns table (id uuid, description text, request_date date)
language sql stable security definer set search_path = '' as $$
  select e.id, e.description, e.request_date
    from public.equipment e
   where e.requested_by = public.current_employee_id()
     and e.assigned_to is null
     and not exists (select 1 from public.equipment_assignments a where a.equipment_id = e.id)
   order by e.request_date desc nulls last, e.created_at desc;
$$;

-- ---------------------------------------------------------------------------
-- Reimbursement actions (RPCs). The only way a claim changes status.
-- ---------------------------------------------------------------------------

-- Moves a claim: review → approved or rejected (HR), approved → processed or
-- rejected (finance), review → withdrawn (its employee, or whoever made it).
-- Rejecting needs a reason. Nobody decides a claim they are the employee of
-- or made.
create or replace function public.reimbursement_move(
  p_reimbursement_id uuid, p_status public.reimbursement_status, p_reason text default null)
returns void language plpgsql security definer set search_path = '' as $$
declare
  v_me     uuid := public.current_employee_id();
  v_claim  public.reimbursements;
  v_reason text := nullif(trim(p_reason), '');
  v_own    boolean;
begin
  select * into v_claim from public.reimbursements where id = p_reimbursement_id for update;
  v_own := coalesce(v_me in (v_claim.employee_id, v_claim.created_by), false);
  if not found or not (v_own or public.can_manage_payroll()) then
    raise exception 'Claim not found.' using errcode = 'P0002';
  end if;

  if p_status = 'withdrawn' then
    if not v_own then
      raise exception 'Only the employee, or whoever made the claim, can withdraw it.' using errcode = '42501';
    end if;
    if v_claim.status <> 'review' then
      raise exception 'Only a claim in review can be withdrawn.';
    end if;
    update public.reimbursements set status = 'withdrawn', withdrawn_at = now() where id = p_reimbursement_id;
    return;
  end if;

  if v_own then
    raise exception 'Someone else has to decide a claim that is yours or that you made.' using errcode = '42501';
  end if;
  if v_claim.status = 'review' and p_status in ('approved', 'rejected') then
    if not public.is_hr() then
      raise exception 'Only HR can approve or reject a claim in review.' using errcode = '42501';
    end if;
  elsif v_claim.status = 'approved' and p_status in ('processed', 'rejected') then
    if not public.is_finance() then
      raise exception 'Only finance can process or reject an approved claim.' using errcode = '42501';
    end if;
  else
    raise exception 'A claim can''t move from % to %.', v_claim.status, p_status;
  end if;

  if p_status = 'rejected' then
    if v_reason is null then
      raise exception 'Give a reason for rejecting the claim.' using errcode = '23514';
    end if;
    update public.reimbursements
       set status = 'rejected', rejected_by = v_me, rejected_at = now(), rejection_reason = v_reason
     where id = p_reimbursement_id;
  elsif p_status = 'approved' then
    update public.reimbursements set status = 'approved', approved_by = v_me, approved_at = now()
     where id = p_reimbursement_id;
  else
    update public.reimbursements set status = 'processed', processed_by = v_me, processed_at = now()
     where id = p_reimbursement_id;
  end if;
end;
$$;

-- Finance marks a processed claim disbursed: the transaction date (not in the
-- future) and a reference, or proof of payment uploaded into the employee's
-- folder, or both. Not a claim they are the employee of or made. Final.
create or replace function public.reimbursement_disburse(
  p_reimbursement_id uuid, p_transaction_date date, p_reference text, p_proof_path text)
returns void language plpgsql security definer set search_path = '' as $$
declare
  v_me        uuid := public.current_employee_id();
  v_claim     public.reimbursements;
  v_reference text := nullif(trim(p_reference), '');
  v_proof     text := nullif(p_proof_path, '');
begin
  select * into v_claim from public.reimbursements where id = p_reimbursement_id for update;
  if not found or not public.can_manage_payroll() then
    raise exception 'Claim not found.' using errcode = 'P0002';
  end if;
  if not public.is_finance() then
    raise exception 'Only finance can mark a claim disbursed.' using errcode = '42501';
  end if;
  if coalesce(v_me in (v_claim.employee_id, v_claim.created_by), false) then
    raise exception 'Someone else has to decide a claim that is yours or that you made.' using errcode = '42501';
  end if;
  if v_claim.status <> 'processed' then
    raise exception 'Only a processed claim can be disbursed.';
  end if;
  if p_transaction_date is null or p_transaction_date > public.company_today() then
    raise exception 'Enter the transaction date (today or earlier).' using errcode = '23514';
  end if;
  if v_reference is null and v_proof is null then
    raise exception 'Enter the transaction reference or upload proof of payment.' using errcode = '23514';
  end if;
  if v_proof is not null
     and (split_part(v_proof, '/', 1) <> v_claim.employee_id::text
          or not exists (select 1 from storage.objects o
                          where o.bucket_id = 'reimbursements' and o.name = v_proof)) then
    raise exception 'Upload the proof of payment first.';
  end if;

  update public.reimbursements
     set status = 'disbursed', disbursed_by = v_me, disbursed_at = now(), transaction_date = p_transaction_date,
         transaction_reference = v_reference, transaction_proof_path = v_proof
   where id = p_reimbursement_id;
end;
$$;

-- ---------------------------------------------------------------------------
-- Payslips: an employee's own lines once a payroll is disbursed. The payroll
-- tables stay HR and finance only.
-- ---------------------------------------------------------------------------

-- The caller's own lines on disbursed payrolls, newest first. No remarks.
create function public.my_payslips()
returns table (payroll_id uuid, year integer, month integer, disbursed_at timestamptz,
               employee_number integer, full_name text, basic_salary numeric,
               contractual_amount numeric, bonus_type text, bonus_value numeric, bonus numeric,
               absent_days numeric, absent_deduction numeric, allowance numeric, arrears numeric,
               gross_salary numeric, advance_salary numeric, loan_deduction numeric,
               tax_amount numeric, net_salary numeric, advance_deducted boolean)
language sql stable security definer set search_path = '' as $$
  select p.id, p.year, p.month, p.disbursed_at, i.employee_number, i.full_name, i.basic_salary,
         i.contractual_amount, i.bonus_type, i.bonus_value, i.bonus, i.absent_days,
         i.absent_deduction, i.allowance, i.arrears, i.gross_salary, i.advance_salary,
         i.loan_deduction, i.tax_amount, i.net_salary, i.advance_deducted
    from public.payroll_items i
    join public.payrolls p on p.id = i.payroll_id
   where p.status = 'disbursed' and i.employee_id = public.current_employee_id()
   order by p.year desc, p.month desc;
$$;

-- Drafts only: stamps the creator, refuses someone's own, someone who has
-- left, and a month not after their latest approved salary. Status isn't
-- client-writable, so a status change is salary_revision_move's, and passes.
create function public.salary_revisions_guard()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  v_status public.employee_status;
  v_latest date;
begin
  if tg_op = 'UPDATE' and new.status is distinct from old.status then
    return new;
  end if;
  -- Deleting the employee cascades to all of their appraisals.
  if tg_op = 'DELETE' and not exists (select 1 from public.employees e where e.id = old.employee_id) then
    return old;
  end if;
  if tg_op <> 'INSERT' and old.status <> 'draft' then
    raise exception 'Only a draft appraisal can be changed.';
  end if;
  if (case when tg_op = 'DELETE' then old.employee_id else new.employee_id end)
     = public.current_employee_id() then
    raise exception 'You cannot write an appraisal for yourself.' using errcode = '42501';
  end if;
  if tg_op = 'DELETE' then
    return old;
  end if;

  if tg_op = 'INSERT' then
    new.created_by := public.current_employee_id();
    select status into v_status from public.employees where id = new.employee_id;
    if v_status in ('left', 'terminated') then
      raise exception 'This employee has left.';
    end if;
  else
    if new.employee_id <> old.employee_id then
      raise exception 'An appraisal can''t be moved to another employee.';
    end if;
    new.updated_at := now();
  end if;

  select max(r.effective_from) into v_latest
    from public.salary_revisions r
   where r.employee_id = new.employee_id and r.status = 'approved' and r.id <> new.id;
  if new.effective_from <= v_latest then
    raise exception 'An appraisal must start after the current salary, from %.', to_char(v_latest, 'FMMonth YYYY');
  end if;
  return new;
end;
$$;

create trigger salary_revisions_guard
  before insert or update or delete on public.salary_revisions
  for each row execute function public.salary_revisions_guard();

-- Moves an appraisal: draft → review (HR), review → approved (a company
-- admin), review → draft (a company admin, rejecting it with a reason).
-- Nobody moves their own.
create function public.salary_revision_move(
  p_revision_id uuid, p_status public.salary_revision_status, p_reason text default null)
returns void language plpgsql security definer set search_path = '' as $$
declare
  v_me       uuid := public.current_employee_id();
  v_revision public.salary_revisions;
  v_latest   date;
begin
  select * into v_revision from public.salary_revisions where id = p_revision_id for update;
  if not found or not public.is_hr() or v_revision.employee_id = v_me then
    raise exception 'Appraisal not found.' using errcode = 'P0002';
  end if;

  if v_revision.status = 'draft' and p_status = 'review' then
    update public.salary_revisions
       set status = 'review', submitted_by = v_me, submitted_at = now(), updated_at = now()
     where id = p_revision_id;
  elsif v_revision.status = 'review' and p_status in ('approved', 'draft') then
    if not public.is_company_admin() then
      raise exception 'Only a company admin can approve or reject an appraisal.' using errcode = '42501';
    end if;
    if p_status = 'draft' then
      if nullif(trim(p_reason), '') is null then
        raise exception 'Give a reason for rejecting this appraisal.' using errcode = '23514';
      end if;
      update public.salary_revisions
         set status = 'draft', rejected_by = v_me, rejected_at = now(), rejection_reason = trim(p_reason),
             updated_at = now()
       where id = p_revision_id;
    else
      -- Another may have been approved since this one was written.
      select max(r.effective_from) into v_latest
        from public.salary_revisions r
       where r.employee_id = v_revision.employee_id and r.status = 'approved';
      if v_revision.effective_from <= v_latest then
        raise exception 'An appraisal must start after the current salary, from %. Reject it to change the month.',
          to_char(v_latest, 'FMMonth YYYY');
      end if;
      update public.salary_revisions
         set status = 'approved', approved_by = v_me, approved_at = now(), updated_at = now()
       where id = p_revision_id;
    end if;
  else
    raise exception 'An appraisal % can''t be moved to %.',
      case v_revision.status when 'review' then 'in review' else 'that is ' || v_revision.status::text end,
      p_status;
  end if;
end;
$$;

-- The caller's own approved salaries, newest first: the month each applies
-- from, the figures and when it was approved. No notes.
create function public.my_salaries()
returns table (id uuid, effective_from date, basic_salary numeric, contractual_amount numeric,
               approved_at timestamptz)
language sql stable security definer set search_path = '' as $$
  select r.id, r.effective_from, r.basic_salary, r.contractual_amount, r.approved_at
    from public.salary_revisions r
   where r.employee_id = public.current_employee_id() and r.status = 'approved'
   order by r.effective_from desc;
$$;

-- ---------------------------------------------------------------------------
-- Performance helpers
-- ---------------------------------------------------------------------------

-- Today where the company is. Review months and due dates follow it.
create function public.company_today()
returns date language sql stable set search_path = '' as $$
  select (now() at time zone 'Asia/Karachi')::date;
$$;

-- The quarter (its first day) a review of this month sets its goal for: the
-- quarter of the month it is held in. Mirrored in src/lib/performance.ts.
create function public.review_goal_quarter(p_period date)
returns date language sql immutable set search_path = '' as $$
  select date_trunc('quarter', p_period + interval '1 month')::date;
$$;

-- At most one goal per person and quarter.
create unique index performance_reviews_one_goal
  on public.performance_reviews (employee_id, public.review_goal_quarter(period))
  where status = 'submitted' and goal_set is not null;

create trigger performance_reviews_touch before update on public.performance_reviews
  for each row execute function public.touch_updated_at();

create trigger self_reviews_touch before update on public.self_reviews
  for each row execute function public.touch_updated_at();

create function public.manager_notes_stamp()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if tg_op = 'INSERT' then
    new.author_id := public.current_employee_id();
  else
    new.updated_at := now();
  end if;
  return new;
end;
$$;

create trigger manager_notes_stamp
  before insert or update on public.manager_notes
  for each row execute function public.manager_notes_stamp();

create function public.hr_feedback_stamp()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  new.author_id := public.current_employee_id();
  return new;
end;
$$;

create trigger hr_feedback_stamp
  before insert on public.hr_feedback
  for each row execute function public.hr_feedback_stamp();

-- The employee confirms they have read feedback sent to them.
create function public.hr_feedback_acknowledge(p_feedback_id uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare
  v_feedback public.hr_feedback;
begin
  select * into v_feedback from public.hr_feedback where id = p_feedback_id for update;
  if not found or v_feedback.employee_id is distinct from public.current_employee_id() then
    raise exception 'Feedback not found.' using errcode = 'P0002';
  end if;
  if v_feedback.acknowledged_at is null then
    update public.hr_feedback set acknowledged_at = now() where id = p_feedback_id;
  end if;
end;
$$;

create trigger peer_review_cycles_touch before update on public.peer_review_cycles
  for each row execute function public.touch_updated_at();

-- For RLS: cycles and assignments refer to each other, so these read past it.
create function public.is_peer_reviewer_in(p_cycle_id uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.peer_review_assignments
                  where cycle_id = p_cycle_id and reviewer_id = public.current_employee_id());
$$;

create function public.peer_cycle_status_of(p_cycle_id uuid)
returns public.peer_cycle_status language sql stable security definer set search_path = '' as $$
  select status from public.peer_review_cycles where id = p_cycle_id;
$$;

-- Questions change only while their cycle is a draft; a new one goes last.
create function public.peer_review_questions_guard()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  v_status public.peer_cycle_status;
begin
  select status into v_status from public.peer_review_cycles
   where id = case when tg_op = 'DELETE' then old.cycle_id else new.cycle_id end;
  -- Its cycle is being deleted (only a draft can be), taking it along.
  if tg_op = 'DELETE' and v_status is null then
    return old;
  end if;
  if v_status is distinct from 'draft' then
    raise exception 'Questions can only be changed before the cycle opens.';
  end if;
  if tg_op = 'DELETE' then
    return old;
  end if;
  if tg_op = 'INSERT' then
    select coalesce(max(q.sort_order) + 1, 0) into new.sort_order
      from public.peer_review_questions q where q.cycle_id = new.cycle_id;
  elsif new.cycle_id <> old.cycle_id then
    raise exception 'A question can''t move to another cycle.';
  end if;
  return new;
end;
$$;

create trigger peer_review_questions_guard
  before insert or update or delete on public.peer_review_questions
  for each row execute function public.peer_review_questions_guard();

-- Assignments: added and removed until the cycle closes, only between people
-- who may log in; a submitted one stays. Stamps who added it. Open feedback changes only while the
-- cycle is open and it isn't submitted.
create function public.peer_review_assignments_guard()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  v_cycle public.peer_review_cycles;
begin
  select * into v_cycle from public.peer_review_cycles
   where id = case when tg_op = 'DELETE' then old.cycle_id else new.cycle_id end;
  if tg_op = 'DELETE' then
    -- Deleting the subject or reviewer's employee record takes it along.
    if (select count(*) from public.employees e where e.id in (old.subject_id, old.reviewer_id)) < 2 then
      return old;
    end if;
    if v_cycle.status = 'closed' or old.submitted_at is not null then
      raise exception 'A submitted review, or one in a closed cycle, can''t be removed.';
    end if;
    return old;
  end if;
  if tg_op = 'INSERT' then
    if v_cycle.status = 'closed' then
      raise exception 'This cycle is closed.';
    end if;
    if exists (select 1 from public.employees e
                where e.id in (new.subject_id, new.reviewer_id) and not public.is_login_status(e.status)) then
      raise exception 'Only employees on probation, active or on their notice period take part in peer reviews.'
        using errcode = '23514';
    end if;
    new.added_by := public.current_employee_id();
    return new;
  end if;
  if (new.cycle_id, new.subject_id, new.reviewer_id) is distinct from (old.cycle_id, old.subject_id, old.reviewer_id) then
    raise exception 'Remove the reviewer and add them again instead.';
  end if;
  if new.open_feedback is distinct from old.open_feedback
     and (v_cycle.status <> 'open' or old.submitted_at is not null) then
    raise exception 'This review can no longer be changed.';
  end if;
  return new;
end;
$$;

create trigger peer_review_assignments_guard
  before insert or update or delete on public.peer_review_assignments
  for each row execute function public.peer_review_assignments_guard();

-- An assignment added to an open cycle gets its blank answers at once.
create function public.peer_review_assignments_answers()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if (select status from public.peer_review_cycles where id = new.cycle_id) = 'open' then
    insert into public.peer_review_answers (assignment_id, question_id)
    select new.id, q.id from public.peer_review_questions q where q.cycle_id = new.cycle_id;
  end if;
  return null;
end;
$$;

create trigger peer_review_assignments_answers
  after insert on public.peer_review_assignments
  for each row execute function public.peer_review_assignments_answers();

-- Answers change only while the cycle is open and the review isn't submitted.
create function public.peer_review_answers_guard()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if (new.assignment_id, new.question_id) is distinct from (old.assignment_id, old.question_id) then
    raise exception 'An answer can''t move.';
  end if;
  if exists (select 1 from public.peer_review_assignments a
               join public.peer_review_cycles c on c.id = a.cycle_id
              where a.id = new.assignment_id and (c.status <> 'open' or a.submitted_at is not null)) then
    raise exception 'This review can no longer be changed.';
  end if;
  return new;
end;
$$;

create trigger peer_review_answers_guard
  before update on public.peer_review_answers
  for each row execute function public.peer_review_answers_guard();

-- ---------------------------------------------------------------------------
-- Peer review actions (RPCs). The only way a cycle is created or changes
-- status, and a review is submitted.
-- ---------------------------------------------------------------------------

-- Start a quarter's cycle as a draft, with the questions of the latest
-- earlier cycle (or starter questions for the first one). Returns its id.
create function public.peer_cycle_create(p_year integer, p_quarter integer, p_due_date date)
returns uuid language plpgsql security definer set search_path = '' as $$
declare
  v_id       uuid;
  v_previous uuid;
begin
  if not public.is_hr() then
    raise exception 'Only HR can set up peer reviews.' using errcode = '42501';
  end if;
  if p_year is null or p_quarter is null or p_quarter not between 1 and 4 then
    raise exception 'Pick a quarter.' using errcode = '23514';
  end if;
  if p_due_date is null or p_due_date < public.company_today() then
    raise exception 'Pick a due date, today or later.' using errcode = '23514';
  end if;
  if exists (select 1 from public.peer_review_cycles where year = p_year and quarter = p_quarter) then
    raise exception 'There are already peer reviews for Q% %.', p_quarter, p_year using errcode = '23505';
  end if;

  select id into v_previous from public.peer_review_cycles
   where (year, quarter) < (p_year, p_quarter) order by year desc, quarter desc limit 1;
  insert into public.peer_review_cycles (year, quarter, due_date, created_by)
  values (p_year, p_quarter, p_due_date, public.current_employee_id())
  returning id into v_id;
  if v_previous is not null then
    insert into public.peer_review_questions (cycle_id, prompt)
    select v_id, q.prompt from public.peer_review_questions q
     where q.cycle_id = v_previous order by q.sort_order;
  end if;
  if not exists (select 1 from public.peer_review_questions where cycle_id = v_id) then
    insert into public.peer_review_questions (cycle_id, prompt)
    select v_id, x.prompt from unnest(array[
      'Collaborates well and is easy to work with.',
      'Communicates clearly and keeps others informed.',
      'Delivers reliable, high-quality work.',
      'Takes ownership and follows through.']) with ordinality as x(prompt, n)
     order by x.n;
  end if;
  return v_id;
end;
$$;

-- Open a draft cycle: 3–5 questions and at least one reviewer. Each reviewer
-- gets their form.
create function public.peer_cycle_open(p_cycle_id uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare
  v_cycle     public.peer_review_cycles;
  v_questions integer;
begin
  if not public.is_hr() then
    raise exception 'Only HR can open peer reviews.' using errcode = '42501';
  end if;
  select * into v_cycle from public.peer_review_cycles where id = p_cycle_id for update;
  if not found then
    raise exception 'Peer review cycle not found.' using errcode = 'P0002';
  end if;
  if v_cycle.status <> 'draft' then
    raise exception 'This cycle is already %.', v_cycle.status;
  end if;
  select count(*) into v_questions from public.peer_review_questions where cycle_id = p_cycle_id;
  if v_questions not between 3 and 5 then
    raise exception 'A cycle needs 3 to 5 questions; this one has %.', v_questions using errcode = '23514';
  end if;
  if not exists (select 1 from public.peer_review_assignments where cycle_id = p_cycle_id) then
    raise exception 'Add at least one person and their reviewers first.' using errcode = '23514';
  end if;
  if v_cycle.due_date < public.company_today() then
    raise exception 'The due date has passed. Move it first.' using errcode = '23514';
  end if;

  update public.peer_review_cycles set status = 'open', opened_at = now() where id = p_cycle_id;
  insert into public.peer_review_answers (assignment_id, question_id)
  select a.id, q.id
    from public.peer_review_assignments a
    join public.peer_review_questions q on q.cycle_id = a.cycle_id
   where a.cycle_id = p_cycle_id;
end;
$$;

-- Close an open cycle. Reviews not submitted by then are missed, and the
-- subjects can read what was written about them.
create function public.peer_cycle_close(p_cycle_id uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare
  v_status public.peer_cycle_status;
begin
  if not public.is_hr() then
    raise exception 'Only HR can close peer reviews.' using errcode = '42501';
  end if;
  select status into v_status from public.peer_review_cycles where id = p_cycle_id for update;
  if not found then
    raise exception 'Peer review cycle not found.' using errcode = 'P0002';
  end if;
  if v_status <> 'open' then
    raise exception 'Only an open cycle can be closed; this one is %.', v_status;
  end if;
  update public.peer_review_cycles set status = 'closed', closed_at = now() where id = p_cycle_id;
end;
$$;

-- Submit one's own review while the cycle is open, every question rated and
-- commented on.
-- Final.
create function public.peer_review_submit(p_assignment_id uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare
  v_assignment public.peer_review_assignments;
  v_status     public.peer_cycle_status;
begin
  select * into v_assignment from public.peer_review_assignments where id = p_assignment_id for update;
  if not found or v_assignment.reviewer_id is distinct from public.current_employee_id() then
    raise exception 'Peer review not found.' using errcode = 'P0002';
  end if;
  select status into v_status from public.peer_review_cycles where id = v_assignment.cycle_id;
  if v_status <> 'open' then
    raise exception 'This cycle is closed.';
  end if;
  if v_assignment.submitted_at is not null then
    raise exception 'This review is already submitted.';
  end if;
  if exists (select 1 from public.peer_review_answers
              where assignment_id = p_assignment_id
                and (rating is null or coalesce(trim(comment), '') = '')) then
    raise exception 'Rate and comment on every question.' using errcode = '23514';
  end if;
  update public.peer_review_assignments
     set submitted_at = now(), open_feedback = nullif(trim(open_feedback), '')
   where id = p_assignment_id;
end;
$$;

-- What was written about the caller in closed cycles with at least two
-- responses: one row per response, without who wrote it, in an order that
-- says nothing about who submitted first.
create function public.my_peer_feedback()
returns table (cycle_id uuid, year integer, quarter integer, response integer, open_feedback text, answers jsonb)
language sql stable security definer set search_path = '' as $$
  select c.id, c.year, c.quarter,
         (row_number() over (partition by c.id order by md5(a.id::text || c.id::text)))::integer,
         a.open_feedback,
         (select jsonb_agg(jsonb_build_object('prompt', q.prompt, 'sort_order', q.sort_order,
                                              'rating', r.rating, 'comment', r.comment) order by q.sort_order)
            from public.peer_review_answers r
            join public.peer_review_questions q on q.id = r.question_id
           where r.assignment_id = a.id)
    from public.peer_review_assignments a
    join public.peer_review_cycles c on c.id = a.cycle_id
   where a.subject_id = public.current_employee_id()
     and c.status = 'closed' and a.submitted_at is not null
     and (select count(*) from public.peer_review_assignments s
           where s.cycle_id = c.id and s.subject_id = a.subject_id and s.submitted_at is not null) >= 2
   order by c.year desc, c.quarter desc, 4;
$$;

-- The reviewers the caller (HR) added for themselves in a cycle, as RLS hides
-- those rows from them: who, and how many of them have submitted, never which.
-- Reviewers someone else added for them stay unknown to them.
create function public.my_peer_reviewers(p_cycle_id uuid)
returns table (reviewer_id uuid, submitted integer)
language sql stable security definer set search_path = '' as $$
  select a.reviewer_id, (count(a.submitted_at) over ())::integer
    from public.peer_review_assignments a
   where public.is_hr() and a.cycle_id = p_cycle_id
     and a.subject_id = public.current_employee_id() and a.added_by = a.subject_id;
$$;

-- HR takes back a reviewer they added for themselves. Only in a draft: later,
-- a refusal would tell them who has submitted.
create function public.my_peer_reviewer_remove(p_cycle_id uuid, p_reviewer_id uuid)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if not public.is_hr() then
    raise exception 'Only HR can change who reviews whom.' using errcode = '42501';
  end if;
  if public.peer_cycle_status_of(p_cycle_id) is distinct from 'draft' then
    raise exception 'Your own reviewers can only be removed before the cycle opens.';
  end if;
  delete from public.peer_review_assignments
   where cycle_id = p_cycle_id and reviewer_id = p_reviewer_id
     and subject_id = public.current_employee_id() and added_by = subject_id;
end;
$$;

-- ---------------------------------------------------------------------------
-- Self-ratings: who has rated, which decides who reads what (RLS)
-- ---------------------------------------------------------------------------

-- The first month employees rate themselves for. Mirrored in
-- src/lib/selfReviews.ts.
create function public.self_review_first_period()
returns date language sql immutable set search_path = '' as $$
  select date '2026-12-01';
$$;

-- Whether the caller may read a submitted review of themselves for a month:
-- once they have submitted their self-rating for it, if it has one.
create function public.own_review_open(p_period date)
returns boolean language sql stable security definer set search_path = '' as $$
  select p_period < public.self_review_first_period()
      or exists (select 1 from public.self_reviews
                  where employee_id = public.current_employee_id() and period = p_period and status = 'submitted');
$$;

-- Whether the caller may read someone else's submitted self-rating: their
-- manager once that month's review is submitted (HR or not), other HR always.
create function public.can_read_self_review(p_employee_id uuid, p_period date)
returns boolean language sql stable security definer set search_path = '' as $$
  select case
    when public.is_manager_of(p_employee_id) then
      exists (select 1 from public.performance_reviews
               where employee_id = p_employee_id and period = p_period and status = 'submitted')
    else public.is_hr()
  end;
$$;

-- The last day a reviewed month's feedback can be submitted: the end of the
-- month after it.
create function public.manager_feedback_closes(p_period date)
returns date language sql immutable set search_path = '' as $$
  select (date_trunc('month', p_period) + interval '2 months - 1 day')::date;
$$;

-- Keeps the list at 3 to 5 questions; a new one goes last.
create function public.manager_feedback_questions_guard()
returns trigger language plpgsql set search_path = '' as $$
declare
  v_count integer := (select count(*) from public.manager_feedback_questions);
begin
  if tg_op = 'DELETE' then
    if v_count <= 3 then
      raise exception 'Keep at least 3 questions.' using errcode = '23514';
    end if;
    return old;
  end if;
  if tg_op = 'INSERT' then
    if v_count >= 5 then
      raise exception 'There can be at most 5 questions.' using errcode = '23514';
    end if;
    select coalesce(max(q.sort_order) + 1, 0) into new.sort_order from public.manager_feedback_questions q;
  else
    new.updated_at := now();
  end if;
  return new;
end;
$$;

create trigger manager_feedback_questions_guard
  before insert or update or delete on public.manager_feedback_questions
  for each row execute function public.manager_feedback_questions_guard();

-- The text and ratings change only while the form is unsubmitted and its
-- month's window hasn't closed.
create function public.manager_feedback_guard()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  v_form public.manager_feedback;
begin
  if tg_table_name = 'manager_feedback' then
    -- Only the text is the employee's; other changes are the database's own
    -- (manager_id cleared as that employee is deleted, the submit itself).
    if new.body is not distinct from old.body then
      return new;
    end if;
    v_form := old;
    new.updated_at := now();
  else
    if (new.feedback_id, new.prompt, new.sort_order) is distinct from (old.feedback_id, old.prompt, old.sort_order) then
      raise exception 'Only the rating can change.';
    end if;
    select * into v_form from public.manager_feedback where id = new.feedback_id;
  end if;
  if v_form.submitted_at is not null or public.company_today() > public.manager_feedback_closes(v_form.period) then
    raise exception 'This feedback can no longer be changed.';
  end if;
  return new;
end;
$$;

create trigger manager_feedback_guard
  before update on public.manager_feedback
  for each row execute function public.manager_feedback_guard();
create trigger manager_feedback_answers_guard
  before update on public.manager_feedback_answers
  for each row execute function public.manager_feedback_guard();

-- ---------------------------------------------------------------------------
-- Manager feedback actions (RPCs). The only way a form is made or submitted.
-- ---------------------------------------------------------------------------

-- The caller's form for their current 1:1 (last month's), made the first time
-- they open it: for someone who may log in, had joined by that month's first
-- day and has a manager — whoever is due a review. Returns its id.
create function public.manager_feedback_start()
returns uuid language plpgsql security definer set search_path = '' as $$
declare
  v_me        uuid := public.current_employee_id();
  v_period    date := (date_trunc('month', public.company_today()) - interval '1 month')::date;
  v_employee  public.employees;
  v_manager   uuid;
  v_questions integer;
  v_id        uuid;
begin
  if v_me is null then
    raise exception 'Not signed in.' using errcode = '42501';
  end if;
  select id into v_id from public.manager_feedback where employee_id = v_me and period = v_period;
  if found then
    return v_id;
  end if;
  select * into v_employee from public.employees where id = v_me;
  if v_employee.date_of_joining > v_period then
    raise exception 'You joined after % began, so there''s no feedback for it.', to_char(v_period, 'FMMonth YYYY')
      using errcode = '23514';
  end if;
  select manager_id into v_manager from public.org_chart_nodes where employee_id = v_me;
  if v_manager is null then
    raise exception 'You have no manager in the org chart to give feedback on.' using errcode = '23514';
  end if;
  select count(*) into v_questions from public.manager_feedback_questions;
  if v_questions not between 3 and 5 then
    raise exception 'HR hasn''t finished setting up the questions yet.' using errcode = '23514';
  end if;

  insert into public.manager_feedback (employee_id, manager_id, period)
  values (v_me, v_manager, v_period)
  returning id into v_id;
  insert into public.manager_feedback_answers (feedback_id, prompt, sort_order)
  select v_id, q.prompt, row_number() over (order by q.sort_order) - 1
    from public.manager_feedback_questions q;
  return v_id;
end;
$$;

-- Submit one's own form, every question rated, before its month's window
-- closes. After the 10th it is marked late. Final.
create function public.manager_feedback_submit(p_feedback_id uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare
  v_form public.manager_feedback;
begin
  select * into v_form from public.manager_feedback where id = p_feedback_id for update;
  if not found or v_form.employee_id is distinct from public.current_employee_id() then
    raise exception 'Feedback not found.' using errcode = 'P0002';
  end if;
  if v_form.submitted_at is not null then
    raise exception 'This feedback is already submitted.';
  end if;
  if public.company_today() > public.manager_feedback_closes(v_form.period) then
    raise exception 'The 1:1 for % has passed; this feedback can no longer be submitted.',
      to_char(v_form.period, 'FMMonth YYYY');
  end if;
  if exists (select 1 from public.manager_feedback_answers where feedback_id = p_feedback_id and rating is null) then
    raise exception 'Rate every question.' using errcode = '23514';
  end if;
  update public.manager_feedback
     set submitted_at = now(), late = public.company_today() > due_date, body = nullif(trim(body), '')
   where id = p_feedback_id;
end;
$$;

-- HR: one reviewed month's feedback, as a list of who owes it — whoever is
-- due a review that month (may log in, had joined by its first day, has a
-- manager) — with their form if started (the manager it was started for).
-- Leaves out feedback about the caller.
create function public.manager_feedback_due(p_period date)
returns table (employee_id uuid, full_name text, manager_id uuid, manager_name text, feedback_id uuid,
               due_date date, submitted_at timestamptz, late boolean)
language sql stable security definer set search_path = '' as $$
  select e.id, e.full_name, coalesce(f.manager_id, n.manager_id), m.full_name, f.id,
         (date_trunc('month', p_period)::date + interval '1 month 9 days')::date, f.submitted_at, f.late
    from public.employees e
    left join public.org_chart_nodes n on n.employee_id = e.id
    left join public.manager_feedback f
      on f.employee_id = e.id and f.period = date_trunc('month', p_period)::date
    left join public.employees m on m.id = coalesce(f.manager_id, n.manager_id)
   where public.is_hr()
     -- Not who has or hasn't written about the HR person looking.
     and coalesce(f.manager_id, n.manager_id) is distinct from public.current_employee_id()
     and (f.id is not null
          or (public.is_login_status(e.status) and n.manager_id is not null
              and e.date_of_joining <= date_trunc('month', p_period)::date))
   order by e.full_name;
$$;

-- The caller's current 1:1 — last month's — if they are due one: its due
-- date, their manager, the state of the review of them (not its contents,
-- which they read from performance_reviews once it is submitted and they have
-- rated themselves), of their feedback on the manager and of their
-- self-rating. No row when they aren't due one.
create function public.my_one_on_one()
returns table (period date, due_date date, manager_id uuid, manager_name text, review_id uuid,
               review_status public.review_status, review_submitted_at timestamptz,
               feedback_id uuid, feedback_submitted_at timestamptz,
               self_review_id uuid, self_submitted_at timestamptz)
language sql stable security definer set search_path = '' as $$
  with c as (select (date_trunc('month', public.company_today()) - interval '1 month')::date as period)
  select c.period, (c.period + interval '1 month 9 days')::date, coalesce(f.manager_id, n.manager_id),
         m.full_name, r.id, r.status, r.submitted_at, f.id, f.submitted_at, s.id, s.submitted_at
    from c
    join public.employees e on e.id = public.current_employee_id()
    left join public.org_chart_nodes n on n.employee_id = e.id
    left join public.performance_reviews r on r.employee_id = e.id and r.period = c.period
    left join public.manager_feedback f on f.employee_id = e.id and f.period = c.period
    left join public.self_reviews s on s.employee_id = e.id and s.period = c.period
    left join public.employees m on m.id = coalesce(f.manager_id, n.manager_id)
   where r.id is not null or f.id is not null or s.id is not null
      or (public.is_login_status(e.status) and n.manager_id is not null and e.date_of_joining <= c.period);
$$;

-- ---------------------------------------------------------------------------
-- Review actions (RPCs). The only way a review is created or changes status.
-- ---------------------------------------------------------------------------

-- Brings a draft review's KPIs and expectations in line with the employee's
-- current designation. Does nothing to a submitted one.
create function public.review_sync(p_review_id uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare
  v_designation uuid;
begin
  select e.designation_id into v_designation
    from public.performance_reviews r join public.employees e on e.id = r.employee_id
   where r.id = p_review_id and r.status = 'draft';
  if not found then
    return;
  end if;

  delete from public.performance_review_kpis l
   where l.review_id = p_review_id
     and not exists (select 1 from public.kpis k where k.id = l.kpi_id and k.designation_id = v_designation);
  update public.performance_review_kpis l
     set name = k.name, description = k.description, target = k.target, weight = k.weight,
         sort_order = k.ord
    from (select k.*, row_number() over (order by lower(k.name)) - 1 as ord
            from public.kpis k where k.designation_id = v_designation) k
   where l.review_id = p_review_id and l.kpi_id = k.id
     and (l.name, l.description, l.target, l.weight, l.sort_order)
         is distinct from (k.name, k.description, k.target, k.weight, k.ord);
  insert into public.performance_review_kpis (review_id, kpi_id, name, description, target, weight, sort_order)
  select p_review_id, k.id, k.name, k.description, k.target, k.weight, k.ord
    from (select k.*, row_number() over (order by lower(k.name)) - 1 as ord
            from public.kpis k where k.designation_id = v_designation) k
   where not exists (select 1 from public.performance_review_kpis l
                      where l.review_id = p_review_id and l.kpi_id = k.id);

  delete from public.performance_review_expectations l
   where l.review_id = p_review_id
     and not exists (select 1 from public.expectations x
                      where x.id = l.expectation_id and x.designation_id = v_designation);
  update public.performance_review_expectations l
     set title = x.title, sort_order = x.ord
    from (select x.*, row_number() over (order by lower(x.title)) - 1 as ord
            from public.expectations x where x.designation_id = v_designation) x
   where l.review_id = p_review_id and l.expectation_id = x.id
     and (l.title, l.sort_order) is distinct from (x.title, x.ord);
  insert into public.performance_review_expectations (review_id, expectation_id, title, sort_order)
  select p_review_id, x.id, x.title, x.ord
    from (select x.*, row_number() over (order by lower(x.title)) - 1 as ord
            from public.expectations x where x.designation_id = v_designation) x
   where not exists (select 1 from public.performance_review_expectations l
                      where l.review_id = p_review_id and l.expectation_id = x.id);
end;
$$;

-- Brings a draft self-rating in line with the employee's designation, as
-- review_sync does a review, and with the goal of the rated month's quarter:
-- the one an earlier review set, once the employee may read that review.
create function public.self_review_sync(p_review_id uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare
  v_self        public.self_reviews;
  v_designation uuid;
  v_goal        text;
begin
  select * into v_self from public.self_reviews where id = p_review_id and status = 'draft';
  if not found then
    return;
  end if;
  select designation_id into v_designation from public.employees where id = v_self.employee_id;

  delete from public.self_review_kpis l
   where l.review_id = p_review_id
     and not exists (select 1 from public.kpis k where k.id = l.kpi_id and k.designation_id = v_designation);
  update public.self_review_kpis l
     set name = k.name, description = k.description, target = k.target, weight = k.weight,
         sort_order = k.ord
    from (select k.*, row_number() over (order by lower(k.name)) - 1 as ord
            from public.kpis k where k.designation_id = v_designation) k
   where l.review_id = p_review_id and l.kpi_id = k.id
     and (l.name, l.description, l.target, l.weight, l.sort_order)
         is distinct from (k.name, k.description, k.target, k.weight, k.ord);
  insert into public.self_review_kpis (review_id, kpi_id, name, description, target, weight, sort_order)
  select p_review_id, k.id, k.name, k.description, k.target, k.weight, k.ord
    from (select k.*, row_number() over (order by lower(k.name)) - 1 as ord
            from public.kpis k where k.designation_id = v_designation) k
   where not exists (select 1 from public.self_review_kpis l
                      where l.review_id = p_review_id and l.kpi_id = k.id);

  delete from public.self_review_expectations l
   where l.review_id = p_review_id
     and not exists (select 1 from public.expectations x
                      where x.id = l.expectation_id and x.designation_id = v_designation);
  update public.self_review_expectations l
     set title = x.title, sort_order = x.ord
    from (select x.*, row_number() over (order by lower(x.title)) - 1 as ord
            from public.expectations x where x.designation_id = v_designation) x
   where l.review_id = p_review_id and l.expectation_id = x.id
     and (l.title, l.sort_order) is distinct from (x.title, x.ord);
  insert into public.self_review_expectations (review_id, expectation_id, title, sort_order)
  select p_review_id, x.id, x.title, x.ord
    from (select x.*, row_number() over (order by lower(x.title)) - 1 as ord
            from public.expectations x where x.designation_id = v_designation) x
   where not exists (select 1 from public.self_review_expectations l
                      where l.review_id = p_review_id and l.expectation_id = x.id);

  select r.goal_set into v_goal from public.performance_reviews r
   where r.employee_id = v_self.employee_id and r.status = 'submitted' and r.goal_set is not null
     and r.period < v_self.period
     and public.review_goal_quarter(r.period) = date_trunc('quarter', v_self.period::timestamp)::date
     -- As the review's own RLS: read already, of before self-ratings, or self-rated.
     and (r.acknowledged_at is not null or r.period < public.self_review_first_period()
          or exists (select 1 from public.self_reviews s
                      where s.employee_id = r.employee_id and s.period = r.period and s.status = 'submitted'));
  if v_goal is distinct from v_self.goal_rated then
    update public.self_reviews set goal_rated = v_goal, goal_progress = null where id = p_review_id;
  end if;
end;
$$;

-- Any change to KPIs or expectations reaches every draft, self-ratings too.
create function public.review_config_changed()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  perform public.review_sync(r.id) from public.performance_reviews r where r.status = 'draft';
  perform public.self_review_sync(s.id) from public.self_reviews s where s.status = 'draft';
  return null;
end;
$$;

create trigger review_config_changed
  after insert or update or delete on public.kpis
  for each statement execute function public.review_config_changed();
create trigger review_config_changed
  after insert or update or delete on public.expectations
  for each statement execute function public.review_config_changed();

-- An employee moved to another designation gets its KPIs and expectations
-- on their drafts.
create function public.employees_reviews()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  perform public.review_sync(r.id) from public.performance_reviews r
    where r.employee_id = new.id and r.status = 'draft';
  perform public.self_review_sync(s.id) from public.self_reviews s
    where s.employee_id = new.id and s.status = 'draft';
  return null;
end;
$$;

create trigger employees_reviews
  after update of designation_id on public.employees
  for each row when (old.designation_id is distinct from new.designation_id)
  execute function public.employees_reviews();


-- Start the review of a month that is over, as the employee's manager, with
-- their designation's KPIs and expectations copied in (review_sync). Only
-- someone who may log in and had joined by the month's first day is reviewed.
create function public.review_start(p_employee_id uuid, p_period date)
returns uuid language plpgsql security definer set search_path = '' as $$
declare
  v_period   date := date_trunc('month', p_period)::date;
  v_employee public.employees;
  v_id       uuid;
begin
  if p_employee_id is null or not public.is_manager_of(p_employee_id) then
    raise exception 'Only their manager can start a review.' using errcode = '42501';
  end if;
  if v_period is null or v_period >= date_trunc('month', public.company_today())::date then
    raise exception 'A month can be reviewed once it is over.' using errcode = '23514';
  end if;
  select * into v_employee from public.employees where id = p_employee_id;
  if not public.is_login_status(v_employee.status) then
    raise exception 'Only employees on probation, active or on their notice period are reviewed.'
      using errcode = '23514';
  end if;
  if v_employee.date_of_joining > v_period then
    raise exception '% joined after % began.', v_employee.full_name, to_char(v_period, 'FMMonth YYYY')
      using errcode = '23514';
  end if;
  if exists (select 1 from public.performance_reviews where employee_id = p_employee_id and period = v_period) then
    raise exception '% already has a review for %.', v_employee.full_name, to_char(v_period, 'FMMonth YYYY')
      using errcode = '23505';
  end if;

  insert into public.performance_reviews (employee_id, period, created_by)
  values (p_employee_id, v_period, public.current_employee_id())
  returning id into v_id;
  perform public.review_sync(v_id);
  return v_id;
end;
$$;

-- Submit a draft, as the employee's manager, once everything is filled in:
-- every KPI rated (a note for 1 or 2), every expectation met or not (a note
-- when not), the evaluation and feedback, progress on the quarter's goal if
-- it has one, and the next goal if its quarter has none yet. Earlier drafts
-- of the same person go first.
create function public.review_submit(p_review_id uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare
  v_review  public.performance_reviews;
  v_earlier date;
  v_rated   text;
  v_sets    boolean;
begin
  select * into v_review from public.performance_reviews where id = p_review_id for update;
  if not found or not (public.is_manager_of(v_review.employee_id) or public.is_hr()) then
    raise exception 'Review not found.' using errcode = 'P0002';
  end if;
  if not public.is_manager_of(v_review.employee_id) then
    raise exception 'Only their manager can submit a review.' using errcode = '42501';
  end if;
  if v_review.status <> 'draft' then
    raise exception 'This review is already submitted.';
  end if;
  select min(period) into v_earlier from public.performance_reviews
   where employee_id = v_review.employee_id and period < v_review.period and status = 'draft';
  if v_earlier is not null then
    raise exception 'Submit the % review first.', to_char(v_earlier, 'FMMonth YYYY');
  end if;

  if exists (select 1 from public.performance_review_kpis where review_id = p_review_id and rating is null) then
    raise exception 'Rate every KPI.' using errcode = '23514';
  end if;
  if exists (select 1 from public.performance_review_kpis
              where review_id = p_review_id and rating <= 2 and nullif(trim(note), '') is null) then
    raise exception 'Add a note to every KPI rated 1 or 2.' using errcode = '23514';
  end if;
  if exists (select 1 from public.performance_review_expectations where review_id = p_review_id and met is null) then
    raise exception 'Mark every expectation met or not met.' using errcode = '23514';
  end if;
  if exists (select 1 from public.performance_review_expectations
              where review_id = p_review_id and not met and nullif(trim(note), '') is null) then
    raise exception 'Add a note to every expectation not met.' using errcode = '23514';
  end if;
  if nullif(trim(v_review.evaluation), '') is null then
    raise exception 'Write the evaluation.' using errcode = '23514';
  end if;
  if nullif(trim(v_review.feedback), '') is null then
    raise exception 'Write the feedback.' using errcode = '23514';
  end if;

  -- The goal of the reviewed month's quarter, and whether the quarter the
  -- review is held in still needs one.
  select r.goal_set into v_rated from public.performance_reviews r
   where r.employee_id = v_review.employee_id and r.id <> p_review_id and r.status = 'submitted'
     and r.goal_set is not null
     and public.review_goal_quarter(r.period) = date_trunc('quarter', v_review.period::timestamp)::date;
  v_sets := not exists (
    select 1 from public.performance_reviews r
     where r.employee_id = v_review.employee_id and r.id <> p_review_id and r.status = 'submitted'
       and r.goal_set is not null
       and public.review_goal_quarter(r.period) = public.review_goal_quarter(v_review.period));
  if v_rated is not null and v_review.goal_progress is null then
    raise exception 'Rate progress on the goal out of 10.' using errcode = '23514';
  end if;
  if v_sets and nullif(trim(v_review.goal_set), '') is null then
    raise exception 'Set the goal for Q% %.', extract(quarter from public.review_goal_quarter(v_review.period)),
      extract(year from public.review_goal_quarter(v_review.period))
      using errcode = '23514';
  end if;

  update public.performance_reviews
     set status = 'submitted', submitted_by = public.current_employee_id(), submitted_at = now(),
         late = case when submitted_at is null then public.company_today() > due_date else late end,
         evaluation = trim(evaluation), feedback = trim(feedback),
         goal_set = case when v_sets then trim(goal_set) end,
         goal_rated = v_rated,
         goal_progress = case when v_rated is not null then goal_progress end
   where id = p_review_id;
  -- A goal just set reaches the employee's later self-ratings, if they may read it.
  perform public.self_review_sync(s.id) from public.self_reviews s
    where s.employee_id = v_review.employee_id and s.status = 'draft';
end;
$$;

-- The employee confirms they have read their submitted review, which they can
-- once they have rated themselves for that month.
create function public.review_acknowledge(p_review_id uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare
  v_review public.performance_reviews;
begin
  select * into v_review from public.performance_reviews where id = p_review_id for update;
  if not found or v_review.employee_id is distinct from public.current_employee_id()
     or v_review.status <> 'submitted' then
    raise exception 'Review not found.' using errcode = 'P0002';
  end if;
  if v_review.acknowledged_at is null and not public.own_review_open(v_review.period) then
    raise exception 'Submit your self-rating for % first.', to_char(v_review.period, 'FMMonth YYYY');
  end if;
  if v_review.acknowledged_at is null then
    update public.performance_reviews set acknowledged_at = now() where id = p_review_id;
  end if;
end;
$$;

-- ---------------------------------------------------------------------------
-- Self-rating actions (RPCs). The only way one is created or submitted.
-- ---------------------------------------------------------------------------

-- The caller's self-rating for a month that is over, made the first time
-- they open it: last month's, for whoever is due a review (had joined by its
-- first day, has a manager), or an earlier month's that has a review of them,
-- which they read once they have rated themselves. Returns its id.
create function public.self_review_start(p_period date)
returns uuid language plpgsql security definer set search_path = '' as $$
declare
  v_me     uuid := public.current_employee_id();
  v_period date := date_trunc('month', p_period)::date;
  v_last   date := (date_trunc('month', public.company_today()) - interval '1 month')::date;
  v_id     uuid;
begin
  if v_me is null then
    raise exception 'Not signed in.' using errcode = '42501';
  end if;
  select id into v_id from public.self_reviews where employee_id = v_me and period = v_period;
  if found then
    return v_id;
  end if;
  if v_period is null or v_period > v_last then
    raise exception 'You can rate yourself for a month once it is over.' using errcode = '23514';
  end if;
  if v_period < public.self_review_first_period() then
    raise exception 'Self-ratings start with %.', to_char(public.self_review_first_period(), 'FMMonth YYYY')
      using errcode = '23514';
  end if;
  if not exists (select 1 from public.performance_reviews where employee_id = v_me and period = v_period) then
    if v_period < v_last then
      raise exception 'There is no review of you for %.', to_char(v_period, 'FMMonth YYYY') using errcode = '23514';
    end if;
    if (select date_of_joining from public.employees where id = v_me) > v_period then
      raise exception 'You joined after % began, so there''s no self-rating for it.', to_char(v_period, 'FMMonth YYYY')
        using errcode = '23514';
    end if;
    if not exists (select 1 from public.org_chart_nodes where employee_id = v_me and manager_id is not null) then
      raise exception 'You have no manager in the org chart to review you.' using errcode = '23514';
    end if;
  end if;

  insert into public.self_reviews (employee_id, period) values (v_me, v_period) returning id into v_id;
  perform public.self_review_sync(v_id);
  return v_id;
end;
$$;

-- Submit one's own self-rating: every KPI rated, every expectation met or
-- not, and progress on the goal if the quarter has one. Final. It opens that
-- month's review to the employee, and with it the goal it set.
create function public.self_review_submit(p_review_id uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare
  v_self public.self_reviews;
begin
  select * into v_self from public.self_reviews where id = p_review_id for update;
  if not found or v_self.employee_id is distinct from public.current_employee_id() then
    raise exception 'Self-rating not found.' using errcode = 'P0002';
  end if;
  if v_self.status <> 'draft' then
    raise exception 'This self-rating is already submitted.';
  end if;
  if exists (select 1 from public.self_review_kpis where review_id = p_review_id and rating is null) then
    raise exception 'Rate every KPI.' using errcode = '23514';
  end if;
  if exists (select 1 from public.self_review_expectations where review_id = p_review_id and met is null) then
    raise exception 'Mark every expectation met or not met.' using errcode = '23514';
  end if;
  if v_self.goal_rated is not null and v_self.goal_progress is null then
    raise exception 'Rate progress on the goal out of 10.' using errcode = '23514';
  end if;

  update public.self_reviews
     set status = 'submitted', submitted_at = now(), late = public.company_today() > due_date,
         comments = nullif(trim(comments), '')
   where id = p_review_id;
  perform public.self_review_sync(s.id) from public.self_reviews s
    where s.employee_id = v_self.employee_id and s.status = 'draft';
end;
$$;

-- The months the caller still has to rate themselves for, oldest first: last
-- month if they are due a review, and earlier ones they started, or whose
-- review they haven't read. The review's state only, as my_one_on_one.
create function public.my_self_reviews_due()
returns table (period date, due_date date, self_review_id uuid, review_status public.review_status)
language sql stable security definer set search_path = '' as $$
  with me as (
    select e.id, e.date_of_joining, n.manager_id,
           (date_trunc('month', public.company_today()) - interval '1 month')::date as last_month
      from public.employees e
      left join public.org_chart_nodes n on n.employee_id = e.id
     where e.id = public.current_employee_id()
  ), months as (
    select me.last_month as period from me where me.manager_id is not null and me.date_of_joining <= me.last_month
    union
    select r.period from public.performance_reviews r join me on me.id = r.employee_id
     where r.acknowledged_at is null or r.period = me.last_month
    union
    select s.period from public.self_reviews s join me on me.id = s.employee_id
  )
  select m.period, (m.period + interval '1 month 9 days')::date, s.id, r.status
    from me
    cross join months m
    left join public.self_reviews s on s.employee_id = me.id and s.period = m.period
    left join public.performance_reviews r on r.employee_id = me.id and r.period = m.period
   where m.period >= public.self_review_first_period() and s.submitted_at is null
   order by m.period;
$$;

-- One month's reviews, as a list of who is due one: everyone who may log in
-- and had joined by the month's first day, with their manager and their
-- review if started. HR sees everyone (those without a manager too, who
-- can't be reviewed); a manager sees their direct reports. Whether each has
-- submitted their self-rating too, never what it says.
create function public.performance_due(p_period date)
returns table (employee_id uuid, full_name text, designation text, manager_id uuid, manager_name text,
               review_id uuid, status public.review_status, due_date date, submitted_at timestamptz,
               late boolean, acknowledged_at timestamptz, self_submitted_at timestamptz, self_late boolean,
               job_title text)
language sql stable security definer set search_path = '' as $$
  select e.id, e.full_name, g.title, n.manager_id, m.full_name, r.id, r.status,
         (date_trunc('month', p_period)::date + interval '1 month 9 days')::date,
         r.submitted_at, r.late, r.acknowledged_at,
         s.submitted_at, case when s.submitted_at is not null then s.late end, e.job_title
    from public.employees e
    left join public.designations g on g.id = e.designation_id
    left join public.org_chart_nodes n on n.employee_id = e.id
    left join public.employees m on m.id = n.manager_id
    left join public.performance_reviews r
      on r.employee_id = e.id and r.period = date_trunc('month', p_period)::date
    left join public.self_reviews s
      on s.employee_id = e.id and s.period = date_trunc('month', p_period)::date
   where public.is_login_status(e.status) and e.date_of_joining <= date_trunc('month', p_period)::date
     and (public.is_hr() or n.manager_id = public.current_employee_id())
   order by e.full_name;
$$;

-- ---------------------------------------------------------------------------
-- PIP actions (RPCs). The only way a plan is written, started, checked in on
-- or closed. HR runs them, never their own; the manager only checks in.
-- ---------------------------------------------------------------------------

-- Lock a plan for HR to act on; refused to anyone else and for their own.
create function public.pip_for_hr(p_pip_id uuid)
returns public.pips language plpgsql security definer set search_path = '' as $$
declare
  v_pip public.pips;
begin
  if not public.is_hr() then
    raise exception 'Only HR can manage performance improvement plans.' using errcode = '42501';
  end if;
  select * into v_pip from public.pips where id = p_pip_id for update;
  if not found or v_pip.employee_id = public.current_employee_id() then
    raise exception 'Plan not found.' using errcode = 'P0002';
  end if;
  return v_pip;
end;
$$;

-- The check-ins due between two dates: every one or two weeks, and the end
-- date itself, which stands in for one falling less than half an interval
-- before it. Mirrored in src/lib/pips.ts.
create function public.pip_check_in_dates(p_from date, p_to date, p_weeks integer)
returns setof date language sql immutable set search_path = '' as $$
  select p_from + n * p_weeks * 7
    from generate_series(1, (p_to - p_from) / (p_weeks * 7)) n
   where (p_to - (p_from + n * p_weeks * 7)) * 2 >= p_weeks * 7
  union
  select p_to;
$$;

-- Write a draft (p_pip_id null) or change one, areas included: p_areas is
-- [{"title", "target"}, …] in order. The employee can't change.
create function public.pip_save(p_pip_id uuid, p_employee_id uuid, p_reason text, p_start_date date,
                                p_end_date date, p_check_in_weeks integer, p_areas jsonb)
returns uuid language plpgsql security definer set search_path = '' as $$
declare
  v_pip      public.pips;
  v_employee public.employees;
  v_id       uuid := p_pip_id;
begin
  if not public.is_hr() then
    raise exception 'Only HR can manage performance improvement plans.' using errcode = '42501';
  end if;
  if p_pip_id is not null then
    v_pip := public.pip_for_hr(p_pip_id);
    if v_pip.status <> 'draft' then
      raise exception 'A plan can''t be changed once it has started.';
    end if;
    if v_pip.employee_id is distinct from p_employee_id then
      raise exception 'A plan stays with its employee.' using errcode = '23514';
    end if;
  end if;
  select * into v_employee from public.employees where id = p_employee_id for update;
  if not found then
    raise exception 'Pick an employee.' using errcode = '23514';
  end if;
  if v_employee.id = public.current_employee_id() then
    raise exception 'You can''t write a plan for yourself.' using errcode = '42501';
  end if;
  if v_employee.status not in ('probation', 'extended_probation', 'active') then
    raise exception 'Only employees on probation or active can be put on a plan.' using errcode = '23514';
  end if;
  if nullif(trim(p_reason), '') is null then
    raise exception 'Give the reason.' using errcode = '23514';
  end if;
  if p_check_in_weeks is null or p_check_in_weeks not in (1, 2) then
    raise exception 'Check-ins are every week or every two weeks.' using errcode = '23514';
  end if;
  if p_start_date is null or p_end_date is null then
    raise exception 'Set the start and end dates.' using errcode = '23514';
  end if;
  if p_end_date < p_start_date + p_check_in_weeks * 7 then
    raise exception 'The plan has to last at least until its first check-in.' using errcode = '23514';
  end if;
  if p_end_date > p_start_date + 366 then
    raise exception 'A plan can last a year at most.' using errcode = '23514';
  end if;
  if p_areas is null or jsonb_typeof(p_areas) <> 'array' or jsonb_array_length(p_areas) not between 1 and 5 then
    raise exception 'Add 1 to 5 areas for improvement.' using errcode = '23514';
  end if;
  if exists (select 1 from jsonb_array_elements(p_areas) a
              where nullif(trim(a ->> 'title'), '') is null or nullif(trim(a ->> 'target'), '') is null) then
    raise exception 'Every area needs a name and a target.' using errcode = '23514';
  end if;

  if v_id is null then
    if exists (select 1 from public.pips where employee_id = p_employee_id and status in ('draft', 'active')) then
      raise exception '% already has a plan.', v_employee.full_name using errcode = '23505';
    end if;
    insert into public.pips (employee_id, reason, start_date, end_date, check_in_weeks, created_by)
    values (p_employee_id, trim(p_reason), p_start_date, p_end_date, p_check_in_weeks, public.current_employee_id())
    returning id into v_id;
  else
    update public.pips
       set reason = trim(p_reason), start_date = p_start_date, end_date = p_end_date,
           check_in_weeks = p_check_in_weeks
     where id = v_id;
    delete from public.pip_areas where pip_id = v_id;
  end if;
  insert into public.pip_areas (pip_id, title, target, sort_order)
  select v_id, trim(a.value ->> 'title'), trim(a.value ->> 'target'), a.n - 1
    from jsonb_array_elements(p_areas) with ordinality as a(value, n);
  return v_id;
end;
$$;

-- Start a draft: the employee and their manager see it from now on, and its
-- check-ins are laid out. Not with a start date already gone.
create function public.pip_start(p_pip_id uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare
  v_pip public.pips := public.pip_for_hr(p_pip_id);
begin
  if v_pip.status <> 'draft' then
    raise exception 'This plan has already started.';
  end if;
  if v_pip.start_date < public.company_today() then
    raise exception 'The start date has passed. Move it to today or later.' using errcode = '23514';
  end if;
  if not exists (select 1 from public.employees e
                  where e.id = v_pip.employee_id and e.status in ('probation', 'extended_probation', 'active')) then
    raise exception 'Only employees on probation or active can be put on a plan.' using errcode = '23514';
  end if;
  update public.pips
     set status = 'active', started_by = public.current_employee_id(), started_at = now()
   where id = p_pip_id;
  insert into public.pip_check_ins (pip_id, due_date)
  select p_pip_id, d from public.pip_check_in_dates(v_pip.start_date, v_pip.end_date, v_pip.check_in_weeks) d;
end;
$$;

-- The employee confirms they have read their plan (not that they agree), with
-- a comment if they like. Once.
create function public.pip_acknowledge(p_pip_id uuid, p_comment text default null)
returns void language plpgsql security definer set search_path = '' as $$
declare
  v_pip public.pips;
begin
  select * into v_pip from public.pips where id = p_pip_id for update;
  if not found or v_pip.employee_id is distinct from public.current_employee_id() or v_pip.status = 'draft' then
    raise exception 'Plan not found.' using errcode = 'P0002';
  end if;
  if v_pip.status <> 'active' then
    raise exception 'This plan is already closed.';
  end if;
  if v_pip.acknowledged_at is not null then
    raise exception 'You have already acknowledged this plan.';
  end if;
  update public.pips
     set acknowledged_at = now(), employee_comment = nullif(trim(p_comment), '')
   where id = p_pip_id;
end;
$$;

-- Submit a check-in, as the employee's manager or HR: every area rated (a
-- note for 1 or 2) and overall feedback. p_ratings is [{"area_id", "rating",
-- "note"}, …]. It opens the day after the one before was due (the first on
-- the start date), can be late while the plan runs, and is final.
create function public.pip_check_in_submit(p_check_in_id uuid, p_feedback text, p_ratings jsonb)
returns void language plpgsql security definer set search_path = '' as $$
declare
  v_me       uuid := public.current_employee_id();
  v_check_in public.pip_check_ins;
  v_pip      public.pips;
  v_opens    date;
begin
  -- The plan first, as every other function locks it, then the check-in.
  select p.* into v_pip from public.pips p
    join public.pip_check_ins c on c.pip_id = p.id
   where c.id = p_check_in_id for update of p;
  if not found or v_pip.employee_id is not distinct from v_me
     or not (public.is_hr() or public.is_manager_of(v_pip.employee_id)) then
    raise exception 'Check-in not found.' using errcode = 'P0002';
  end if;
  select * into v_check_in from public.pip_check_ins where id = p_check_in_id for update;
  if v_pip.status <> 'active' then
    raise exception 'This plan is already closed.';
  end if;
  if v_check_in.submitted_at is not null then
    raise exception 'This check-in is already submitted.';
  end if;
  select coalesce(max(c.due_date) + 1, v_pip.start_date) into v_opens
    from public.pip_check_ins c where c.pip_id = v_pip.id and c.due_date < v_check_in.due_date;
  if public.company_today() < v_opens then
    raise exception 'This check-in opens on %.', to_char(v_opens, 'DD Mon YYYY');
  end if;
  if nullif(trim(p_feedback), '') is null then
    raise exception 'Write the overall feedback.' using errcode = '23514';
  end if;
  if p_ratings is null or jsonb_typeof(p_ratings) <> 'array' then
    raise exception 'Rate every area.' using errcode = '23514';
  end if;
  -- Each area of this plan exactly once, and nothing else.
  if jsonb_array_length(p_ratings) <> (select count(*) from public.pip_areas a where a.pip_id = v_pip.id)
     or exists (select 1 from public.pip_areas a
                 where a.pip_id = v_pip.id
                   and not exists (select 1 from jsonb_array_elements(p_ratings) r
                                    where r ->> 'area_id' = a.id::text and r ->> 'rating' in ('1', '2', '3', '4', '5'))) then
    raise exception 'Rate every area.' using errcode = '23514';
  end if;
  if exists (select 1 from jsonb_array_elements(p_ratings) r
              where (r ->> 'rating')::integer <= 2 and nullif(trim(r ->> 'note'), '') is null) then
    raise exception 'Add a note to every area rated 1 or 2.' using errcode = '23514';
  end if;

  insert into public.pip_check_in_ratings (check_in_id, area_id, rating, note)
  select p_check_in_id, (r ->> 'area_id')::uuid, (r ->> 'rating')::smallint, nullif(trim(r ->> 'note'), '')
    from jsonb_array_elements(p_ratings) r;
  update public.pip_check_ins
     set feedback = trim(p_feedback), submitted_by = v_me, submitted_at = now(),
         late = public.company_today() > due_date
   where id = p_check_in_id;
end;
$$;

-- When HR can close or extend a plan: from a week before it ends.
create function public.pip_closing_open(p_end_date date)
returns boolean language sql stable set search_path = '' as $$
  select public.company_today() >= p_end_date - 7;
$$;

-- Carry a running plan on to a later end date, with a reason. Its check-ins
-- continue at the same frequency from the old end date.
create function public.pip_extend(p_pip_id uuid, p_end_date date, p_reason text)
returns void language plpgsql security definer set search_path = '' as $$
declare
  v_pip public.pips := public.pip_for_hr(p_pip_id);
begin
  if v_pip.status <> 'active' then
    raise exception 'Only a running plan can be extended.';
  end if;
  if not public.pip_closing_open(v_pip.end_date) then
    raise exception 'A plan can be extended from a week before it ends.';
  end if;
  if p_end_date is null or p_end_date < v_pip.end_date + 7 or p_end_date <= public.company_today() then
    raise exception 'Pick an end date in the future, at least a week after the current one.' using errcode = '23514';
  end if;
  if p_end_date > v_pip.end_date + 366 then
    raise exception 'A plan can be extended by a year at most.' using errcode = '23514';
  end if;
  if nullif(trim(p_reason), '') is null then
    raise exception 'Give a reason for extending it.' using errcode = '23514';
  end if;
  insert into public.pip_extensions (pip_id, previous_end_date, end_date, reason, extended_by)
  values (p_pip_id, v_pip.end_date, p_end_date, trim(p_reason), public.current_employee_id());
  update public.pips set end_date = p_end_date where id = p_pip_id;
  insert into public.pip_check_ins (pip_id, due_date)
  select p_pip_id, d from public.pip_check_in_dates(v_pip.end_date, p_end_date, v_pip.check_in_weeks) d;
end;
$$;

-- Close a running plan, from a week before it ends: passed, or failed with
-- what follows. Failing puts the employee on notice or terminates them (which
-- ends their login at once) and starts their offboarding, with the reason and
-- last working day filled in, all in one transaction.
create function public.pip_close(p_pip_id uuid, p_passed boolean, p_evaluation text,
                                 p_outcome public.pip_outcome default null, p_last_working_day date default null)
returns void language plpgsql security definer set search_path = '' as $$
declare
  v_pip         public.pips := public.pip_for_hr(p_pip_id);
  v_offboarding uuid;
begin
  if v_pip.status <> 'active' then
    raise exception 'Only a running plan can be closed.';
  end if;
  if not public.pip_closing_open(v_pip.end_date) then
    raise exception 'A plan can be closed from a week before it ends.';
  end if;
  if p_passed is null then
    raise exception 'Pick the result.' using errcode = '23514';
  end if;
  if nullif(trim(p_evaluation), '') is null then
    raise exception 'Write the evaluation.' using errcode = '23514';
  end if;
  if not p_passed then
    if p_outcome is null or p_last_working_day is null then
      raise exception 'Pick notice period or termination, and the last working day.' using errcode = '23514';
    end if;
    if p_outcome = 'notice_period' and p_last_working_day < public.company_today() then
      raise exception 'The last working day of a notice period is today or later.' using errcode = '23514';
    end if;
    if p_outcome = 'termination' and p_last_working_day > public.company_today() then
      raise exception 'Termination takes effect at once. For a later last working day, pick notice period.'
        using errcode = '23514';
    end if;
  end if;

  -- Before the status change, so that employees_pips finds nothing to cancel.
  update public.pips
     set status = case when p_passed then 'passed' else 'failed' end::public.pip_status,
         evaluation = trim(p_evaluation),
         outcome = case when not p_passed then p_outcome end,
         last_working_day = case when not p_passed then p_last_working_day end,
         closed_by = public.current_employee_id(), closed_at = now()
   where id = p_pip_id;
  if p_passed then
    return;
  end if;

  update public.employees
     set status = case p_outcome when 'termination' then 'terminated' else 'notice_period' end::public.employee_status,
         date_of_separation = p_last_working_day
   where id = v_pip.employee_id;
  -- employees_offboarding has started one for a notice period.
  select o.id into v_offboarding from public.offboardings o
   where o.employee_id = v_pip.employee_id and o.status = 'in_progress';
  if v_offboarding is null then
    insert into public.offboardings (employee_id, started_by)
    values (v_pip.employee_id, public.current_employee_id()) returning id into v_offboarding;
    perform public.offboarding_sync(v_offboarding);
  end if;
  update public.offboardings
     set reason = 'terminated', last_working_day = p_last_working_day
   where id = v_offboarding;
end;
$$;

-- Call off a running plan, with a reason.
create function public.pip_cancel(p_pip_id uuid, p_reason text)
returns void language plpgsql security definer set search_path = '' as $$
declare
  v_pip public.pips := public.pip_for_hr(p_pip_id);
begin
  if v_pip.status <> 'active' then
    raise exception 'Only a running plan can be cancelled.';
  end if;
  if nullif(trim(p_reason), '') is null then
    raise exception 'Give a reason for cancelling this plan.' using errcode = '23514';
  end if;
  update public.pips
     set status = 'cancelled', cancel_reason = trim(p_reason),
         closed_by = public.current_employee_id(), closed_at = now()
   where id = p_pip_id;
end;
$$;

-- Someone leaving for another reason (on notice, left or terminated) ends
-- their plan: a running one is cancelled, a draft dropped.
create function public.employees_pips()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  delete from public.pips where employee_id = new.id and status = 'draft';
  update public.pips
     set status = 'cancelled', closed_by = public.current_employee_id(), closed_at = now(),
         cancel_reason = 'Status changed to ' || replace(new.status::text, '_', ' ') || '.'
   where employee_id = new.id and status = 'active';
  return null;
end;
$$;

create trigger employees_pips
  after update of status on public.employees
  for each row when (old.status is distinct from new.status and new.status in ('notice_period', 'left', 'terminated'))
  execute function public.employees_pips();

-- A review's KPI ratings as one score out of 5: by weight when every rated
-- KPI has one, else each the same. Mirrors overallScore in src/lib/performance.ts.
create function public.review_score(p_review_id uuid)
returns numeric language sql stable security definer set search_path = '' as $$
  select case when bool_and(coalesce(k.weight, 0) > 0) then sum(k.rating * k.weight) / nullif(sum(k.weight), 0)
              else avg(k.rating) end
    from public.performance_review_kpis k
   where k.review_id = p_review_id and k.rating is not null;
$$;

-- HR: who might need a PIP. Their last two scored reviews average below half
-- of 5, they have no plan being written or running, the latest came in after
-- any plan that finished, and HR hasn't set this aside since. Never the caller.
create function public.pip_suggestions()
returns table (employee_id uuid, full_name text, score numeric, review_id uuid)
language sql stable security definer set search_path = '' as $$
  with scored as (
    select r.employee_id, r.id, r.submitted_at, public.review_score(r.id) as score,
           row_number() over (partition by r.employee_id order by r.period desc) as n
      from public.performance_reviews r
     where r.status = 'submitted' and public.review_score(r.id) is not null
  ), latest as (
    select s.employee_id, avg(s.score) as score,
           (array_agg(s.id order by s.n))[1] as review_id, max(s.submitted_at) filter (where s.n = 1) as submitted_at
      from scored s where s.n <= 2
     group by s.employee_id having count(*) = 2
  )
  select e.id, e.full_name, round(l.score, 2), l.review_id
    from latest l
    join public.employees e on e.id = l.employee_id
   where public.is_hr() and e.id is distinct from public.current_employee_id()
     and e.status in ('probation', 'extended_probation', 'active')
     and l.score < 2.5
     and not exists (select 1 from public.pips p
                      where p.employee_id = e.id
                        and (p.status in ('draft', 'active') or p.closed_at >= l.submitted_at))
     and not exists (select 1 from public.pip_dismissals d
                      where d.employee_id = e.id and d.review_id = l.review_id)
   order by l.score, e.full_name;
$$;

-- HR sets a suggestion aside until that person's next scored review.
create function public.pip_suggestion_dismiss(p_employee_id uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare
  v_review uuid;
begin
  if not public.is_hr() then
    raise exception 'Only HR can manage performance improvement plans.' using errcode = '42501';
  end if;
  select s.review_id into v_review from public.pip_suggestions() s where s.employee_id = p_employee_id;
  if v_review is null then
    return; -- no longer suggested
  end if;
  insert into public.pip_dismissals (employee_id, review_id, dismissed_by)
  values (p_employee_id, v_review, public.current_employee_id())
  on conflict (employee_id) do update
     set review_id = excluded.review_id, dismissed_by = excluded.dismissed_by, dismissed_at = now();
end;
$$;

-- ---------------------------------------------------------------------------
-- Directory view: the non-sensitive columns every logged-in employee may see
-- (needed for the org chart). Runs with owner rights, so it bypasses the
-- employees RLS on purpose and gates on the caller being a bound employee.
-- Department and designation are exposed as names, not ids.
-- ---------------------------------------------------------------------------
create view public.employee_directory with (security_invoker = false) as
  select e.id, e.employee_number, e.full_name, e.company_email,
         g.title as designation, d.name as department, e.status, e.job_title
    from public.employees e
    left join public.departments d on d.id = e.department_id
    left join public.designations g on g.id = e.designation_id
   where (select public.current_employee_id()) is not null;

-- ---------------------------------------------------------------------------
-- Privileges
-- ---------------------------------------------------------------------------
revoke all on public.employees, public.employee_documents, public.org_chart_nodes,
              public.departments, public.designations, public.kpis,
              public.leave_types, public.leave_quotas, public.leaves, public.holidays,
              public.job_openings, public.job_opening_interviewers, public.job_applications,
              public.application_stage_events, public.application_test_files, public.branding, public.announcements, public.employee_directory,
              public.onboarding_template_sections, public.onboarding_template_tasks,
              public.onboardings, public.onboarding_tasks, public.payrolls, public.payroll_items,
              public.offboarding_template_sections, public.offboarding_template_tasks,
              public.offboardings, public.offboarding_tasks, public.salary_revisions,
              public.vendors, public.equipment, public.equipment_assignments,
              public.expectations, public.performance_reviews, public.performance_review_kpis,
              public.performance_review_expectations, public.manager_notes, public.guides,
              public.hr_feedback, public.peer_review_cycles, public.peer_review_questions,
              public.peer_review_assignments, public.peer_review_answers,
              public.manager_feedback_questions, public.manager_feedback, public.manager_feedback_answers,
              public.self_reviews, public.self_review_kpis, public.self_review_expectations,
              public.reimbursements
  from anon, authenticated;

grant select, delete on public.employees to authenticated;
-- user_id is deliberately not writable by clients.
grant insert (employee_number, full_name, company_email, date_of_joining, date_of_separation, personal_email,
              phone, cnic_number, cnic_expiry, dob, department_id, designation_id, bank, iban,
              emergency_contact, employment_type, status, app_role, login_method,
              probation_end_date, job_title),
      update (employee_number, full_name, company_email, date_of_joining, date_of_separation, personal_email,
              phone, cnic_number, cnic_expiry, dob, department_id, designation_id, bank, iban,
              emergency_contact, employment_type, status, app_role, login_method,
              can_claim_reimbursements, probation_end_date, job_title)
  on public.employees to authenticated;

grant select on public.employee_documents to authenticated;
grant insert (employee_id, doc_type, file_name, storage_path, mime_type, size_bytes),
      update (deleted_at)
  on public.employee_documents to authenticated;

grant select, insert, update, delete on public.org_chart_nodes to authenticated;

grant select, delete on public.departments, public.designations, public.kpis to authenticated;
grant insert (name, description, business_function), update (name, description, business_function)
  on public.departments to authenticated;
grant insert (department_id, title, description), update (department_id, title, description)
  on public.designations to authenticated;
grant insert (designation_id, name, description, target, weight),
      update (designation_id, name, description, target, weight)
  on public.kpis to authenticated;
grant select, delete on public.expectations to authenticated;
grant insert (designation_id, title), update (designation_id, title) on public.expectations to authenticated;

grant select, delete on public.leave_types, public.leave_quotas to authenticated;
grant insert (name, description, annual_quota, is_active),
      update (name, description, annual_quota, is_active)
  on public.leave_types to authenticated;
grant insert (employee_id, leave_type_id, year, days), update (days)
  on public.leave_quotas to authenticated;
-- Status, approvals and stamps change only through the functions above.
grant select on public.leaves to authenticated;
grant insert (employee_id, leave_type_id, start_date, end_date, half_day, reason),
      update (start_date, end_date, half_day)
  on public.leaves to authenticated;
grant select, delete on public.holidays to authenticated;
grant insert (name, start_date, end_date), update (name, start_date, end_date)
  on public.holidays to authenticated;

grant select, delete on public.job_openings to authenticated;
-- created_by is stamped by the trigger, so it isn't writable.
grant insert (title, department_id, designation_id, status, due_date, description, manager_id,
              interview_questions),
      update (title, department_id, designation_id, status, due_date, description, manager_id,
              interview_questions)
  on public.job_openings to authenticated;
grant select, insert, delete on public.job_opening_interviewers to authenticated;
-- Applications are only ever written by submit_application, application_add
-- and the stage functions. Every column but the salaries, the current benefits and HR's
-- notes (see application_hr_details).
grant select (id, job_opening_id, full_name, email, phone, note, resume_path, resume_name,
              created_at, stage, stage_changed_at, switch_reason, notice_period_days, added_by)
  on public.job_applications to authenticated;
grant select on public.application_stage_events to authenticated;
-- Test files change only through application_add_test_file / _remove_test_file.
grant select on public.application_test_files to authenticated;
grant select, update (logo_path, primary_color, perks, business_name_short, business_name_long, address,
                      internal_emails, external_emails, internal_numbers, external_numbers, inc_number, ntn_number)
  on public.branding to authenticated;

grant select, delete on public.announcements to authenticated;
-- created_by is stamped by the trigger, so it isn't writable.
grant insert (body, pinned_until), update (body, pinned_until)
  on public.announcements to authenticated;

-- sort_order is set by the trigger and the reorder functions only.
grant select, delete on public.onboarding_template_sections, public.onboarding_template_tasks
  to authenticated;
grant insert (name, department_id), update (name, department_id)
  on public.onboarding_template_sections to authenticated;
grant insert (section_id, title), update (title) on public.onboarding_template_tasks to authenticated;
-- Onboardings change only through application_hire and the onboarding functions.
grant select on public.onboardings, public.onboarding_tasks to authenticated;

grant select, delete on public.offboarding_template_sections, public.offboarding_template_tasks
  to authenticated;
grant insert (name, department_id), update (name, department_id)
  on public.offboarding_template_sections to authenticated;
grant insert (section_id, title), update (title) on public.offboarding_template_tasks to authenticated;
-- Offboardings change only through employees_offboarding and the offboarding functions.
grant select on public.offboardings, public.offboarding_tasks to authenticated;

-- Payrolls change only through the functions above.
grant select on public.payrolls to authenticated;
-- Name, number and the worked-out columns aren't writable; the trigger
-- decides who may change which of the rest.
grant select, delete on public.payroll_items to authenticated;
grant insert (payroll_id, employee_id),
      update (basic_salary, contractual_amount, absent_days, hr_remarks, bonus_type, bonus_value,
              absent_deduction, allowance, advance_salary, loan_deduction, tax_amount, finance_remarks,
              arrears)
  on public.payroll_items to authenticated;

-- Appraisals: status and stamps change only through the guard and
-- salary_revision_move.
grant select, delete on public.salary_revisions to authenticated;
grant insert (employee_id, effective_from, basic_salary, contractual_amount, note),
      update (effective_from, basic_salary, contractual_amount, note)
  on public.salary_revisions to authenticated;

grant select, delete on public.vendors to authenticated;
grant insert (name, description, bank_name, iban), update (name, description, bank_name, iban)
  on public.vendors to authenticated;
-- Who has it changes only through the functions above; created_by is stamped.
grant select, delete on public.equipment to authenticated;
-- name is the previous build's; requested_by is set only by equipment_request.
grant insert (name, identifier, status, purchase_date, vendor_id, invoice_path, photo_path, description, request_date),
      update (name, identifier, status, purchase_date, vendor_id, invoice_path, photo_path, description, request_date)
  on public.equipment to authenticated;
grant select on public.equipment_assignments to authenticated;

-- Status, stamps and payment details change only through the functions above.
grant select, insert (employee_id, description, expense_date, amount, receipt_paths)
  on public.reimbursements to authenticated;

-- Reviews are created and change status only through the functions above;
-- while a draft, the manager writes these columns (RLS).
grant select, update (evaluation, feedback, goal_set, goal_progress) on public.performance_reviews to authenticated;
grant select, update (rating, note) on public.performance_review_kpis to authenticated;
grant select, update (met, note) on public.performance_review_expectations to authenticated;
-- Self-ratings are created and submitted only by the functions above; while a
-- draft, the employee writes these columns (RLS).
grant select, update (comments, goal_progress) on public.self_reviews to authenticated;
grant select, update (rating, note) on public.self_review_kpis to authenticated;
grant select, update (met, note) on public.self_review_expectations to authenticated;
-- author_id is stamped by the trigger, so it isn't writable.
grant select, delete on public.manager_notes to authenticated;
grant insert (employee_id, body), update (body) on public.manager_notes to authenticated;
-- Sent feedback isn't editable: no update grant. author_id and
-- acknowledged_at are set by the database.
grant select, delete on public.hr_feedback to authenticated;
grant insert (employee_id, kind, body) on public.hr_feedback to authenticated;
-- Cycles are created and move only through the functions above; HR moves
-- the due date and deletes a draft.
grant select, delete, update (due_date) on public.peer_review_cycles to authenticated;
grant select, delete, insert (cycle_id, prompt), update (prompt) on public.peer_review_questions to authenticated;
-- HR adds and removes reviewers; the reviewer writes their open feedback.
grant select, delete, insert (cycle_id, subject_id, reviewer_id), update (open_feedback)
  on public.peer_review_assignments to authenticated;
-- Made by the database; the reviewer writes their ratings and comments.
grant select, update (rating, comment) on public.peer_review_answers to authenticated;
-- sort_order is set by the trigger, which also keeps 3 to 5 questions.
grant select, delete, insert (prompt), update (prompt) on public.manager_feedback_questions to authenticated;
-- Forms are made and submitted only by the functions above.
grant select, update (body) on public.manager_feedback to authenticated;
grant select, update (rating) on public.manager_feedback_answers to authenticated;

grant select on public.employee_directory to authenticated;

-- Company admins manage the guides (RLS); the slug is set only on insert.
grant select, delete on public.guides to authenticated;
grant insert (slug, title, description, business_function, doc_url, sort_order) on public.guides to authenticated;
grant update (title, description, business_function, doc_url, sort_order) on public.guides to authenticated;

revoke execute on function
  public.is_login_status(public.employee_status), public.current_employee_id(),
  public.current_app_role(), public.is_hr(), public.is_company_admin(),
  public.bind_employee(), public.org_chart_remove(uuid),
  public.hook_before_user_created(jsonb), public.employees_guard(),
  public.employee_documents_stamp(), public.org_chart_guard(), public.touch_updated_at(),
  public.leave_days(date, date, boolean), public.is_manager_of(uuid), public.leaves_guard(),
  public.holidays_recount(),
  public.leave_decide(uuid, boolean, text), public.leave_cancel(uuid),
  public.leave_balances(uuid, integer), public.valid_perks(jsonb), public.job_openings_stamp(),
  public.valid_interview_questions(text[]),
  public.job_accepts_applications(text), public.job_posting(uuid), public.job_postings(),
  public.public_branding(),
  public.submit_application(uuid, text, text, text, integer, text, integer, text, text, integer, text, text, text),
  public.announcements_stamp(),
  public.application_next_stages(public.application_stage),
  public.application_stage_needs_reason(public.application_stage),
  public.application_team_stage(public.application_stage),
  public.application_team_movable(public.application_stage),
  public.application_team_next_stages(public.application_stage),
  public.is_hiring_team(uuid), public.on_hiring_team(),
  public.can_see_application(uuid, public.application_stage), public.application_hr_details(uuid),
  public.application_set_hr_details(uuid, integer, text, text, text, integer, text),
  public.application_move(uuid, public.application_stage, text, smallint, smallint[]),
  public.application_add(uuid, public.application_stage, text, text, text, text, integer, text, integer,
                         text, text, integer, text, text, text),
  public.can_attach_test_files(text), public.application_passed_test(uuid),
  public.application_add_test_file(uuid, text, text), public.application_remove_test_file(uuid),
  public.application_undo(uuid, text), public.application_count(public.job_openings),
  public.onboarding_template_sections_stamp(), public.onboarding_template_tasks_stamp(),
  public.onboarding_reorder_sections(uuid[]), public.onboarding_reorder_tasks(uuid, uuid[]),
  public.application_hire(uuid, text, date, text), public.can_see_onboarding(uuid),
  public.onboarding_task_set(uuid, boolean),
  public.onboarding_complete(uuid), public.onboarding_cancel(uuid, text), public.onboarding_start(uuid),
  public.can_tick_checklist_task(uuid), public.onboarding_sync(uuid), public.offboarding_sync(uuid),
  public.onboarding_checklist_changed(), public.offboarding_checklist_changed(), public.employees_checklists(),
  public.offboarding_template_sections_stamp(), public.offboarding_template_tasks_stamp(),
  public.can_work_offboarding(uuid), public.employees_offboarding(),
  public.offboarding_reorder_sections(uuid[]), public.offboarding_reorder_tasks(uuid, uuid[]),
  public.offboarding_set_details(uuid, public.offboarding_reason, date),
  public.offboarding_task_set(uuid, boolean), public.offboarding_sign_off(uuid),
  public.offboarding_cancel(uuid, text), public.offboarding_start(uuid),
  public.is_finance(), public.can_manage_payroll(), public.payroll_items_guard(),
  public.payroll_create(integer, integer), public.payroll_move(uuid, public.payroll_status),
  public.salary_on(uuid, date), public.salary_revisions_guard(),
  public.salary_revision_move(uuid, public.salary_revision_status, text), public.my_salaries(),
  public.can_manage_operations(), public.equipment_guard(),
  public.equipment_assign(uuid, uuid, date), public.equipment_unassign(uuid, date), public.my_equipment(),
  public.company_today(), public.review_goal_quarter(date), public.review_start(uuid, date),
  public.review_sync(uuid), public.review_config_changed(), public.employees_reviews(),
  public.review_submit(uuid), public.review_acknowledge(uuid),
  public.performance_due(date), public.manager_notes_stamp(), public.current_business_function(),
  public.hr_feedback_stamp(), public.hr_feedback_acknowledge(uuid),
  public.peer_review_questions_guard(), public.peer_review_assignments_guard(),
  public.peer_review_assignments_answers(), public.peer_review_answers_guard(),
  public.peer_cycle_create(integer, integer, date), public.peer_cycle_open(uuid), public.peer_cycle_close(uuid),
  public.peer_review_submit(uuid), public.my_peer_feedback(), public.is_peer_reviewer_in(uuid),
  public.peer_cycle_status_of(uuid),
  public.my_peer_reviewers(uuid), public.my_peer_reviewer_remove(uuid, uuid),
  public.manager_feedback_closes(date), public.manager_feedback_questions_guard(), public.manager_feedback_guard(),
  public.manager_feedback_start(), public.manager_feedback_submit(uuid), public.manager_feedback_due(date), public.my_one_on_one(),
  public.can_claim_reimbursements(), public.reimbursements_guard(),
  public.reimbursement_move(uuid, public.reimbursement_status, text),
  public.reimbursement_disburse(uuid, date, text, text)
  from public, anon, authenticated;

grant execute on function
  public.is_login_status(public.employee_status), public.current_employee_id(),
  public.current_app_role(), public.is_hr(), public.is_company_admin(),
  public.bind_employee(), public.org_chart_remove(uuid),
  public.leave_days(date, date, boolean), public.is_manager_of(uuid),
  public.leave_decide(uuid, boolean, text), public.leave_cancel(uuid),
  public.leave_balances(uuid, integer), public.valid_perks(jsonb), public.valid_interview_questions(text[]),
  public.application_next_stages(public.application_stage),
  public.application_stage_needs_reason(public.application_stage),
  public.application_team_stage(public.application_stage),
  public.application_team_movable(public.application_stage),
  public.application_team_next_stages(public.application_stage),
  public.is_hiring_team(uuid), public.on_hiring_team(),
  public.can_see_application(uuid, public.application_stage), public.application_hr_details(uuid),
  public.application_set_hr_details(uuid, integer, text, text, text, integer, text),
  public.application_move(uuid, public.application_stage, text, smallint, smallint[]),
  public.application_add(uuid, public.application_stage, text, text, text, text, integer, text, integer,
                         text, text, integer, text, text, text),
  public.can_attach_test_files(text), public.application_passed_test(uuid),
  public.application_add_test_file(uuid, text, text), public.application_remove_test_file(uuid),
  public.application_undo(uuid, text), public.application_count(public.job_openings),
  public.onboarding_reorder_sections(uuid[]), public.onboarding_reorder_tasks(uuid, uuid[]),
  public.application_hire(uuid, text, date, text), public.can_see_onboarding(uuid),
  public.onboarding_task_set(uuid, boolean),
  public.onboarding_complete(uuid), public.onboarding_cancel(uuid, text), public.onboarding_start(uuid),
  public.can_work_offboarding(uuid),
  public.offboarding_reorder_sections(uuid[]), public.offboarding_reorder_tasks(uuid, uuid[]),
  public.offboarding_set_details(uuid, public.offboarding_reason, date),
  public.offboarding_task_set(uuid, boolean), public.offboarding_sign_off(uuid),
  public.offboarding_cancel(uuid, text), public.offboarding_start(uuid),
  public.is_finance(), public.can_manage_payroll(),
  public.payroll_create(integer, integer), public.payroll_move(uuid, public.payroll_status),
  public.salary_revision_move(uuid, public.salary_revision_status, text), public.my_salaries(),
  public.can_manage_operations(),
  public.equipment_assign(uuid, uuid, date), public.equipment_unassign(uuid, date), public.my_equipment(),
  public.company_today(), public.review_goal_quarter(date), public.review_start(uuid, date),
  public.review_submit(uuid), public.review_acknowledge(uuid),
  public.performance_due(date), public.current_business_function(), public.hr_feedback_acknowledge(uuid),
  public.peer_cycle_create(integer, integer, date), public.peer_cycle_open(uuid), public.peer_cycle_close(uuid),
  public.peer_review_submit(uuid), public.my_peer_feedback(), public.is_peer_reviewer_in(uuid),
  public.peer_cycle_status_of(uuid),
  public.my_peer_reviewers(uuid), public.my_peer_reviewer_remove(uuid, uuid),
  public.manager_feedback_closes(date), public.manager_feedback_start(), public.manager_feedback_submit(uuid),
  public.manager_feedback_due(date), public.my_one_on_one(),
  public.can_claim_reimbursements(),
  public.reimbursement_move(uuid, public.reimbursement_status, text),
  public.reimbursement_disburse(uuid, date, text, text)
  to authenticated;

-- An employee's own payslips.
revoke execute on function public.my_payslips() from public, anon, authenticated;
grant execute on function public.my_payslips() to authenticated;

-- Self-ratings.
revoke execute on function
  public.self_review_first_period(), public.own_review_open(date), public.can_read_self_review(uuid, date),
  public.self_review_sync(uuid), public.self_review_start(date), public.self_review_submit(uuid),
  public.my_self_reviews_due()
  from public, anon, authenticated;
grant execute on function
  public.own_review_open(date), public.can_read_self_review(uuid, date),
  public.self_review_start(date), public.self_review_submit(uuid), public.my_self_reviews_due()
  to authenticated;

-- PIPs: read under RLS, written only by the functions; HR deletes a draft.
revoke all on public.pips, public.pip_areas, public.pip_check_ins, public.pip_check_in_ratings,
              public.pip_extensions, public.pip_dismissals
  from anon, authenticated;
grant select on public.pips, public.pip_areas, public.pip_check_ins, public.pip_check_in_ratings,
                public.pip_extensions
  to authenticated;
grant delete on public.pips to authenticated;
revoke execute on function
  public.pip_for_hr(uuid), public.pip_check_in_dates(date, date, integer), public.pip_closing_open(date),
  public.pip_save(uuid, uuid, text, date, date, integer, jsonb), public.pip_start(uuid),
  public.pip_acknowledge(uuid, text), public.pip_check_in_submit(uuid, text, jsonb),
  public.pip_extend(uuid, date, text), public.pip_close(uuid, boolean, text, public.pip_outcome, date),
  public.pip_cancel(uuid, text), public.employees_pips(), public.review_score(uuid),
  public.pip_suggestions(), public.pip_suggestion_dismiss(uuid)
  from public, anon, authenticated;
grant execute on function
  public.pip_save(uuid, uuid, text, date, date, integer, jsonb), public.pip_start(uuid),
  public.pip_acknowledge(uuid, text), public.pip_check_in_submit(uuid, text, jsonb),
  public.pip_extend(uuid, date, text), public.pip_close(uuid, boolean, text, public.pip_outcome, date),
  public.pip_cancel(uuid, text), public.pip_suggestions(), public.pip_suggestion_dismiss(uuid)
  to authenticated;

-- Who's off: everyone's dashboard.
revoke execute on function public.who_is_off() from public, anon, authenticated;
grant execute on function public.who_is_off() to authenticated;
revoke execute on function public.celebrations() from public, anon, authenticated;
grant execute on function public.celebrations() to authenticated;

-- Equipment requests: anyone signed in, for themselves.
revoke execute on function public.equipment_request(text), public.my_equipment_requests()
  from public, anon, authenticated;
grant execute on function public.equipment_request(text), public.my_equipment_requests() to authenticated;

-- The public job pages, for people who aren't signed in.
grant execute on function
  public.job_accepts_applications(text), public.job_posting(uuid), public.job_postings(),
  public.public_branding(),
  public.submit_application(uuid, text, text, text, integer, text, integer, text, text, integer, text, text, text)
  to anon, authenticated;

grant usage on schema public to supabase_auth_admin;
grant execute on function public.hook_before_user_created(jsonb) to supabase_auth_admin;

-- The set-password Edge Function's lookup.
revoke execute on function public.auth_user_ids_by_email(text) from public, anon, authenticated;
grant execute on function public.auth_user_ids_by_email(text) to service_role;

-- ---------------------------------------------------------------------------
-- Row level security
-- ---------------------------------------------------------------------------
alter table public.employees enable row level security;
alter table public.employee_documents enable row level security;
alter table public.org_chart_nodes enable row level security;
alter table public.departments enable row level security;
alter table public.designations enable row level security;
alter table public.kpis enable row level security;
alter table public.leave_types enable row level security;
alter table public.leave_quotas enable row level security;
alter table public.leaves enable row level security;
alter table public.holidays enable row level security;
alter table public.job_openings enable row level security;
alter table public.job_opening_interviewers enable row level security;
alter table public.job_applications enable row level security;
alter table public.application_stage_events enable row level security;
alter table public.application_test_files enable row level security;
alter table public.branding enable row level security;
alter table public.announcements enable row level security;
alter table public.onboarding_template_sections enable row level security;
alter table public.onboarding_template_tasks enable row level security;
alter table public.onboardings enable row level security;
alter table public.onboarding_tasks enable row level security;
alter table public.offboarding_template_sections enable row level security;
alter table public.offboarding_template_tasks enable row level security;
alter table public.offboardings enable row level security;
alter table public.offboarding_tasks enable row level security;
alter table public.payrolls enable row level security;
alter table public.payroll_items enable row level security;
alter table public.salary_revisions enable row level security;
alter table public.vendors enable row level security;
alter table public.equipment enable row level security;
alter table public.equipment_assignments enable row level security;
alter table public.expectations enable row level security;
alter table public.performance_reviews enable row level security;
alter table public.performance_review_kpis enable row level security;
alter table public.performance_review_expectations enable row level security;
alter table public.self_reviews enable row level security;
alter table public.self_review_kpis enable row level security;
alter table public.self_review_expectations enable row level security;
alter table public.manager_notes enable row level security;
alter table public.hr_feedback enable row level security;
alter table public.peer_review_cycles enable row level security;
alter table public.peer_review_questions enable row level security;
alter table public.peer_review_assignments enable row level security;
alter table public.peer_review_answers enable row level security;
alter table public.manager_feedback_questions enable row level security;
alter table public.manager_feedback enable row level security;
alter table public.manager_feedback_answers enable row level security;
alter table public.guides enable row level security;
alter table public.reimbursements enable row level security;
alter table public.pips enable row level security;
alter table public.pip_areas enable row level security;
alter table public.pip_check_ins enable row level security;
alter table public.pip_check_in_ratings enable row level security;
alter table public.pip_extensions enable row level security;
-- No policies: only the functions touch it.
alter table public.pip_dismissals enable row level security;

-- Employees: HR/company admins see and edit all; members see only themselves.
create policy employees_select on public.employees for select to authenticated
  using ((select public.is_hr()) or id = (select public.current_employee_id()));
create policy employees_insert on public.employees for insert to authenticated
  with check ((select public.is_hr()));
create policy employees_update on public.employees for update to authenticated
  using ((select public.is_hr())) with check ((select public.is_hr()));
create policy employees_delete on public.employees for delete to authenticated
  using ((select public.is_company_admin()));

-- Documents. HR sees soft-deleted rows (the app shows them on request, and
-- the soft-delete UPDATE needs them to pass RLS); the employee doesn't.
create policy employee_documents_select on public.employee_documents for select to authenticated
  using ((select public.is_hr())
         or (employee_id = (select public.current_employee_id()) and deleted_at is null));
create policy employee_documents_insert on public.employee_documents for insert to authenticated
  with check ((select public.is_hr()));
create policy employee_documents_update on public.employee_documents for update to authenticated
  using ((select public.is_hr())) with check ((select public.is_hr()));
-- No delete: a document row goes only with its employee (cascade).

-- Org chart: every employee can view, HR/company admins can change.
create policy org_chart_select on public.org_chart_nodes for select to authenticated
  using ((select public.current_employee_id()) is not null);
create policy org_chart_insert on public.org_chart_nodes for insert to authenticated
  with check ((select public.is_hr()));
create policy org_chart_update on public.org_chart_nodes for update to authenticated
  using ((select public.is_hr())) with check ((select public.is_hr()));
create policy org_chart_delete on public.org_chart_nodes for delete to authenticated
  using ((select public.is_hr()));

-- Company configuration: every employee reads, company admins write.
create policy departments_select on public.departments for select to authenticated
  using ((select public.current_employee_id()) is not null);
create policy departments_insert on public.departments for insert to authenticated
  with check ((select public.is_company_admin()));
create policy departments_update on public.departments for update to authenticated
  using ((select public.is_company_admin())) with check ((select public.is_company_admin()));
create policy departments_delete on public.departments for delete to authenticated
  using ((select public.is_company_admin()));

create policy designations_select on public.designations for select to authenticated
  using ((select public.current_employee_id()) is not null);
create policy designations_insert on public.designations for insert to authenticated
  with check ((select public.is_company_admin()));
create policy designations_update on public.designations for update to authenticated
  using ((select public.is_company_admin())) with check ((select public.is_company_admin()));
create policy designations_delete on public.designations for delete to authenticated
  using ((select public.is_company_admin()));

create policy kpis_select on public.kpis for select to authenticated
  using ((select public.current_employee_id()) is not null);
create policy kpis_insert on public.kpis for insert to authenticated
  with check ((select public.is_hr()));
create policy kpis_update on public.kpis for update to authenticated
  using ((select public.is_hr())) with check ((select public.is_hr()));
create policy kpis_delete on public.kpis for delete to authenticated
  using ((select public.is_hr()));

create policy expectations_select on public.expectations for select to authenticated
  using ((select public.current_employee_id()) is not null);
create policy expectations_insert on public.expectations for insert to authenticated
  with check ((select public.is_hr()));
create policy expectations_update on public.expectations for update to authenticated
  using ((select public.is_hr())) with check ((select public.is_hr()));
create policy expectations_delete on public.expectations for delete to authenticated
  using ((select public.is_hr()));

-- Leave types: every employee reads, HR writes.
create policy leave_types_select on public.leave_types for select to authenticated
  using ((select public.current_employee_id()) is not null);
create policy leave_types_insert on public.leave_types for insert to authenticated
  with check ((select public.is_hr()));
create policy leave_types_update on public.leave_types for update to authenticated
  using ((select public.is_hr())) with check ((select public.is_hr()));
create policy leave_types_delete on public.leave_types for delete to authenticated
  using ((select public.is_hr()));

-- Quotas: HR reads and writes all; employees read their own.
create policy leave_quotas_select on public.leave_quotas for select to authenticated
  using ((select public.is_hr()) or employee_id = (select public.current_employee_id()));
create policy leave_quotas_insert on public.leave_quotas for insert to authenticated
  with check ((select public.is_hr()));
create policy leave_quotas_update on public.leave_quotas for update to authenticated
  using ((select public.is_hr())) with check ((select public.is_hr()));
create policy leave_quotas_delete on public.leave_quotas for delete to authenticated
  using ((select public.is_hr()));

-- Holidays: every employee reads, HR writes.
create policy holidays_select on public.holidays for select to authenticated
  using ((select public.current_employee_id()) is not null);
create policy holidays_insert on public.holidays for insert to authenticated
  with check ((select public.is_hr()));
create policy holidays_update on public.holidays for update to authenticated
  using ((select public.is_hr())) with check ((select public.is_hr()));
create policy holidays_delete on public.holidays for delete to authenticated
  using ((select public.is_hr()));

-- Leaves: HR sees all, managers their reports', employees their own.
-- Employees apply for themselves, HR for anyone. Only HR edits (dates).
create policy leaves_select on public.leaves for select to authenticated
  using ((select public.is_hr()) or employee_id = (select public.current_employee_id())
         or public.is_manager_of(employee_id));
create policy leaves_insert on public.leaves for insert to authenticated
  with check ((select public.is_hr()) or employee_id = (select public.current_employee_id()));
create policy leaves_update on public.leaves for update to authenticated
  using ((select public.is_hr())) with check ((select public.is_hr()));

-- Job openings and their interviewers: HR manages; a job's hiring team reads
-- the job.
create policy job_openings_select on public.job_openings for select to authenticated
  using ((select public.is_hr()) or public.is_hiring_team(id));
create policy job_openings_insert on public.job_openings for insert to authenticated
  with check ((select public.is_hr()));
create policy job_openings_update on public.job_openings for update to authenticated
  using ((select public.is_hr())) with check ((select public.is_hr()));
create policy job_openings_delete on public.job_openings for delete to authenticated
  using ((select public.is_hr()));

create policy job_opening_interviewers_select on public.job_opening_interviewers
  for select to authenticated using ((select public.is_hr()));
create policy job_opening_interviewers_insert on public.job_opening_interviewers
  for insert to authenticated with check ((select public.is_hr()));
create policy job_opening_interviewers_delete on public.job_opening_interviewers
  for delete to authenticated using ((select public.is_hr()));

-- Applications: HR sees all; the hiring team its job's, from shortlisted
-- through cleared. Their timeline follows the application.
create policy job_applications_select on public.job_applications for select to authenticated
  using (public.can_see_application(job_opening_id, stage));
create policy application_stage_events_select on public.application_stage_events
  for select to authenticated
  using (exists (select 1 from public.job_applications a where a.id = application_id));
create policy application_test_files_select on public.application_test_files
  for select to authenticated
  using (exists (select 1 from public.job_applications a where a.id = application_id));

-- Branding: every employee reads, company admins change.
create policy branding_select on public.branding for select to authenticated
  using ((select public.current_employee_id()) is not null);
create policy branding_update on public.branding for update to authenticated
  using ((select public.is_company_admin())) with check ((select public.is_company_admin()));

-- Announcements: every employee reads all of them; HR manages them.
create policy announcements_select on public.announcements for select to authenticated
  using ((select public.current_employee_id()) is not null);
create policy announcements_insert on public.announcements for insert to authenticated
  with check ((select public.is_hr()));
create policy announcements_update on public.announcements for update to authenticated
  using ((select public.is_hr())) with check ((select public.is_hr()));
create policy announcements_delete on public.announcements for delete to authenticated
  using ((select public.is_hr()));

-- Guides: an employee's own business function; company admins all.
create policy guides_select on public.guides for select to authenticated
  using ((select public.is_company_admin())
         or business_function = (select public.current_business_function()));
create policy guides_insert on public.guides for insert to authenticated
  with check ((select public.is_company_admin()));
create policy guides_update on public.guides for update to authenticated
  using ((select public.is_company_admin())) with check ((select public.is_company_admin()));
create policy guides_delete on public.guides for delete to authenticated
  using ((select public.is_company_admin()));

-- The checklist: HR reads it, company admins change it.
create policy onboarding_template_sections_select on public.onboarding_template_sections
  for select to authenticated using ((select public.is_hr()));
create policy onboarding_template_sections_insert on public.onboarding_template_sections
  for insert to authenticated with check ((select public.is_company_admin()));
create policy onboarding_template_sections_update on public.onboarding_template_sections
  for update to authenticated
  using ((select public.is_company_admin())) with check ((select public.is_company_admin()));
create policy onboarding_template_sections_delete on public.onboarding_template_sections
  for delete to authenticated using ((select public.is_company_admin()));

create policy onboarding_template_tasks_select on public.onboarding_template_tasks
  for select to authenticated using ((select public.is_hr()));
create policy onboarding_template_tasks_insert on public.onboarding_template_tasks
  for insert to authenticated with check ((select public.is_company_admin()));
create policy onboarding_template_tasks_update on public.onboarding_template_tasks
  for update to authenticated
  using ((select public.is_company_admin())) with check ((select public.is_company_admin()));
create policy onboarding_template_tasks_delete on public.onboarding_template_tasks
  for delete to authenticated using ((select public.is_company_admin()));

-- Onboardings and their tasks: HR, and the employee's manager.
create policy onboardings_select on public.onboardings
  for select to authenticated using (public.can_see_onboarding(employee_id));
create policy onboarding_tasks_select on public.onboarding_tasks
  for select to authenticated
  using (exists (select 1 from public.onboardings o
                  where o.id = onboarding_id and public.can_see_onboarding(o.employee_id)));

-- The offboarding checklist: HR reads it, company admins change it.
create policy offboarding_template_sections_select on public.offboarding_template_sections
  for select to authenticated using ((select public.is_hr()));
create policy offboarding_template_sections_insert on public.offboarding_template_sections
  for insert to authenticated with check ((select public.is_company_admin()));
create policy offboarding_template_sections_update on public.offboarding_template_sections
  for update to authenticated
  using ((select public.is_company_admin())) with check ((select public.is_company_admin()));
create policy offboarding_template_sections_delete on public.offboarding_template_sections
  for delete to authenticated using ((select public.is_company_admin()));

create policy offboarding_template_tasks_select on public.offboarding_template_tasks
  for select to authenticated using ((select public.is_hr()));
create policy offboarding_template_tasks_insert on public.offboarding_template_tasks
  for insert to authenticated with check ((select public.is_company_admin()));
create policy offboarding_template_tasks_update on public.offboarding_template_tasks
  for update to authenticated
  using ((select public.is_company_admin())) with check ((select public.is_company_admin()));
create policy offboarding_template_tasks_delete on public.offboarding_template_tasks
  for delete to authenticated using ((select public.is_company_admin()));

-- Offboardings and their tasks: HR and the employee's manager, not the employee.
create policy offboardings_select on public.offboardings
  for select to authenticated using (public.can_work_offboarding(employee_id));
create policy offboarding_tasks_select on public.offboarding_tasks
  for select to authenticated
  using (exists (select 1 from public.offboardings o
                  where o.id = offboarding_id and public.can_work_offboarding(o.employee_id)));

-- Payrolls and their lines: HR and finance only. payroll_items_guard decides
-- who may change which columns, and only while the payroll is a draft.
create policy payrolls_select on public.payrolls
  for select to authenticated using ((select public.can_manage_payroll()));
create policy payroll_items_select on public.payroll_items
  for select to authenticated using ((select public.can_manage_payroll()));
create policy payroll_items_insert on public.payroll_items
  for insert to authenticated with check ((select public.can_manage_payroll()));
create policy payroll_items_update on public.payroll_items
  for update to authenticated
  using ((select public.can_manage_payroll())) with check ((select public.can_manage_payroll()));
create policy payroll_items_delete on public.payroll_items
  for delete to authenticated using ((select public.can_manage_payroll()));

-- Appraisals: HR (and company admins) see and write everyone's but their own.
-- Writes are drafts only (salary_revisions_guard). Employees read their own
-- approved salaries through my_salaries.
create policy salary_revisions_select on public.salary_revisions for select to authenticated
  using ((select public.is_hr()) and employee_id is distinct from (select public.current_employee_id()));
create policy salary_revisions_insert on public.salary_revisions for insert to authenticated
  with check ((select public.is_hr()));
create policy salary_revisions_update on public.salary_revisions for update to authenticated
  using ((select public.is_hr())) with check ((select public.is_hr()));
create policy salary_revisions_delete on public.salary_revisions for delete to authenticated
  using ((select public.is_hr()));

-- Vendors and equipment: HR, finance and company admins only; only a company
-- admin deletes a vendor. Employees see their own equipment through
-- my_equipment, and ask for some through equipment_request (their waiting
-- requests through my_equipment_requests). The history is written only by
-- the equipment functions.
create policy vendors_select on public.vendors
  for select to authenticated using ((select public.can_manage_operations()));
create policy vendors_insert on public.vendors
  for insert to authenticated with check ((select public.can_manage_operations()));
create policy vendors_update on public.vendors
  for update to authenticated
  using ((select public.can_manage_operations())) with check ((select public.can_manage_operations()));
create policy vendors_delete on public.vendors
  for delete to authenticated using ((select public.is_company_admin()));

create policy equipment_select on public.equipment
  for select to authenticated using ((select public.can_manage_operations()));
create policy equipment_insert on public.equipment
  for insert to authenticated with check ((select public.can_manage_operations()));
create policy equipment_update on public.equipment
  for update to authenticated
  using ((select public.can_manage_operations())) with check ((select public.can_manage_operations()));
create policy equipment_delete on public.equipment
  for delete to authenticated using ((select public.can_manage_operations()));

create policy equipment_assignments_select on public.equipment_assignments
  for select to authenticated using ((select public.can_manage_operations()));

-- Reimbursements: the employee their own; HR and finance all. Inserted for
-- oneself while allowed to claim, or by HR and finance for anyone (the guard
-- checks that too). Status changes only through the functions.
create policy reimbursements_select on public.reimbursements for select to authenticated
  using (employee_id = (select public.current_employee_id()) or (select public.can_manage_payroll()));
create policy reimbursements_insert on public.reimbursements for insert to authenticated
  with check ((select public.can_manage_payroll())
              or (employee_id = (select public.current_employee_id()) and (select public.can_claim_reimbursements())));

-- HR reads every review but drafts of their own; the employee's current
-- manager reads all of theirs and edits drafts; the employee reads their own
-- once submitted and they have rated themselves for that month (or had
-- already acknowledged it).
create policy performance_reviews_select on public.performance_reviews for select to authenticated
  using (((select public.is_hr()) and employee_id is distinct from (select public.current_employee_id()))
         or public.is_manager_of(employee_id)
         or (status = 'submitted' and employee_id = (select public.current_employee_id())
             and (acknowledged_at is not null or public.own_review_open(period))));
create policy performance_reviews_update on public.performance_reviews for update to authenticated
  using (status = 'draft' and public.is_manager_of(employee_id))
  with check (status = 'draft' and public.is_manager_of(employee_id));

-- A review's lines: seen with the review, edited with its draft.
create policy performance_review_kpis_select on public.performance_review_kpis for select to authenticated
  using (exists (select 1 from public.performance_reviews r where r.id = review_id));
create policy performance_review_kpis_update on public.performance_review_kpis for update to authenticated
  using (exists (select 1 from public.performance_reviews r
                  where r.id = review_id and r.status = 'draft' and public.is_manager_of(r.employee_id)))
  with check (exists (select 1 from public.performance_reviews r
                       where r.id = review_id and r.status = 'draft' and public.is_manager_of(r.employee_id)));
create policy performance_review_expectations_select on public.performance_review_expectations
  for select to authenticated
  using (exists (select 1 from public.performance_reviews r where r.id = review_id));
create policy performance_review_expectations_update on public.performance_review_expectations
  for update to authenticated
  using (exists (select 1 from public.performance_reviews r
                  where r.id = review_id and r.status = 'draft' and public.is_manager_of(r.employee_id)))
  with check (exists (select 1 from public.performance_reviews r
                       where r.id = review_id and r.status = 'draft' and public.is_manager_of(r.employee_id)));

-- Self-ratings: the employee their own, editing a draft. Others only once
-- submitted: their manager after submitting that month's review, and HR.
create policy self_reviews_select on public.self_reviews for select to authenticated
  using (employee_id = (select public.current_employee_id())
         or (status = 'submitted' and public.can_read_self_review(employee_id, period)));
create policy self_reviews_update on public.self_reviews for update to authenticated
  using (status = 'draft' and employee_id = (select public.current_employee_id()))
  with check (status = 'draft' and employee_id = (select public.current_employee_id()));

-- A self-rating's lines: seen with it, edited with its draft.
create policy self_review_kpis_select on public.self_review_kpis for select to authenticated
  using (exists (select 1 from public.self_reviews r where r.id = review_id));
create policy self_review_kpis_update on public.self_review_kpis for update to authenticated
  using (exists (select 1 from public.self_reviews r
                  where r.id = review_id and r.status = 'draft'
                    and r.employee_id = (select public.current_employee_id())))
  with check (exists (select 1 from public.self_reviews r
                       where r.id = review_id and r.status = 'draft'
                         and r.employee_id = (select public.current_employee_id())));
create policy self_review_expectations_select on public.self_review_expectations
  for select to authenticated
  using (exists (select 1 from public.self_reviews r where r.id = review_id));
create policy self_review_expectations_update on public.self_review_expectations
  for update to authenticated
  using (exists (select 1 from public.self_reviews r
                  where r.id = review_id and r.status = 'draft'
                    and r.employee_id = (select public.current_employee_id())))
  with check (exists (select 1 from public.self_reviews r
                       where r.id = review_id and r.status = 'draft'
                         and r.employee_id = (select public.current_employee_id())));

-- Private notes: the author only. A note can only be started about one of
-- their direct reports.
create policy manager_notes_select on public.manager_notes for select to authenticated
  using (author_id = (select public.current_employee_id()));
create policy manager_notes_insert on public.manager_notes for insert to authenticated
  with check (author_id = (select public.current_employee_id()) and public.is_manager_of(employee_id));
create policy manager_notes_update on public.manager_notes for update to authenticated
  using (author_id = (select public.current_employee_id()))
  with check (author_id = (select public.current_employee_id()));
create policy manager_notes_delete on public.manager_notes for delete to authenticated
  using (author_id = (select public.current_employee_id()));

-- PIPs: HR all but a draft about themselves; the employee and their current
-- manager once started. HR deletes a draft, never one about themselves.
create policy pips_select on public.pips for select to authenticated
  using (((select public.is_hr()) and employee_id is distinct from (select public.current_employee_id()))
         or (status <> 'draft' and (employee_id = (select public.current_employee_id())
                                    or public.is_manager_of(employee_id))));
create policy pips_delete on public.pips for delete to authenticated
  using (status = 'draft' and (select public.is_hr())
         and employee_id is distinct from (select public.current_employee_id()));
-- Its parts: seen with the plan.
create policy pip_areas_select on public.pip_areas for select to authenticated
  using (exists (select 1 from public.pips p where p.id = pip_id));
create policy pip_check_ins_select on public.pip_check_ins for select to authenticated
  using (exists (select 1 from public.pips p where p.id = pip_id));
create policy pip_check_in_ratings_select on public.pip_check_in_ratings for select to authenticated
  using (exists (select 1 from public.pip_check_ins c where c.id = check_in_id));
create policy pip_extensions_select on public.pip_extensions for select to authenticated
  using (exists (select 1 from public.pips p where p.id = pip_id));

-- HR reads and deletes all; the employee reads their own. HR writes to
-- anyone but themselves.
create policy hr_feedback_select on public.hr_feedback for select to authenticated
  using ((select public.is_hr()) or employee_id = (select public.current_employee_id()));
create policy hr_feedback_insert on public.hr_feedback for insert to authenticated
  with check ((select public.is_hr()) and employee_id is distinct from (select public.current_employee_id()));
create policy hr_feedback_delete on public.hr_feedback for delete to authenticated
  using ((select public.is_hr()));

-- Cycles: HR, and the reviewers in them once opened.
create policy peer_review_cycles_select on public.peer_review_cycles for select to authenticated
  using ((select public.is_hr()) or (status <> 'draft' and public.is_peer_reviewer_in(id)));
create policy peer_review_cycles_update on public.peer_review_cycles for update to authenticated
  using ((select public.is_hr()) and status <> 'closed') with check ((select public.is_hr()));
create policy peer_review_cycles_delete on public.peer_review_cycles for delete to authenticated
  using ((select public.is_hr()) and status = 'draft');

-- Questions: HR writes (while a draft, by trigger); reviewers read those of
-- an opened cycle they are in.
create policy peer_review_questions_select on public.peer_review_questions for select to authenticated
  using ((select public.is_hr())
         or (public.is_peer_reviewer_in(cycle_id) and public.peer_cycle_status_of(cycle_id) <> 'draft'));
create policy peer_review_questions_insert on public.peer_review_questions for insert to authenticated
  with check ((select public.is_hr()));
create policy peer_review_questions_update on public.peer_review_questions for update to authenticated
  using ((select public.is_hr())) with check ((select public.is_hr()));
create policy peer_review_questions_delete on public.peer_review_questions for delete to authenticated
  using ((select public.is_hr()));

-- Assignments: HR all but those about themselves; a reviewer their own, once
-- the cycle is open. HR may add themselves as a subject, but reads that only
-- through my_peer_reviewers and my_peer_feedback.
create policy peer_review_assignments_select on public.peer_review_assignments for select to authenticated
  using (((select public.is_hr()) and subject_id is distinct from (select public.current_employee_id()))
         or (reviewer_id = (select public.current_employee_id()) and public.peer_cycle_status_of(cycle_id) <> 'draft'));
create policy peer_review_assignments_insert on public.peer_review_assignments for insert to authenticated
  with check ((select public.is_hr()));
create policy peer_review_assignments_update on public.peer_review_assignments for update to authenticated
  using (reviewer_id = (select public.current_employee_id()))
  with check (reviewer_id = (select public.current_employee_id()));
create policy peer_review_assignments_delete on public.peer_review_assignments for delete to authenticated
  using ((select public.is_hr()) and subject_id is distinct from (select public.current_employee_id()));

-- Answers: seen with their assignment; written by its reviewer.
create policy peer_review_answers_select on public.peer_review_answers for select to authenticated
  using (exists (select 1 from public.peer_review_assignments a where a.id = assignment_id));
create policy peer_review_answers_update on public.peer_review_answers for update to authenticated
  using (exists (select 1 from public.peer_review_assignments a
                  where a.id = assignment_id and a.reviewer_id = (select public.current_employee_id())))
  with check (exists (select 1 from public.peer_review_assignments a
                       where a.id = assignment_id and a.reviewer_id = (select public.current_employee_id())));

-- The questions: HR only (each form carries its own copy).
create policy manager_feedback_questions_select on public.manager_feedback_questions
  for select to authenticated using ((select public.is_hr()));
create policy manager_feedback_questions_insert on public.manager_feedback_questions
  for insert to authenticated with check ((select public.is_hr()));
create policy manager_feedback_questions_update on public.manager_feedback_questions
  for update to authenticated using ((select public.is_hr())) with check ((select public.is_hr()));
create policy manager_feedback_questions_delete on public.manager_feedback_questions
  for delete to authenticated using ((select public.is_hr()));

-- The forms: the employee their own; HR all but those about themselves.
-- Never the manager.
create policy manager_feedback_select on public.manager_feedback for select to authenticated
  using (employee_id = (select public.current_employee_id())
         or ((select public.is_hr()) and manager_id is distinct from (select public.current_employee_id())));
create policy manager_feedback_update on public.manager_feedback for update to authenticated
  using (employee_id = (select public.current_employee_id()))
  with check (employee_id = (select public.current_employee_id()));

create policy manager_feedback_answers_select on public.manager_feedback_answers for select to authenticated
  using (exists (select 1 from public.manager_feedback f where f.id = feedback_id));
create policy manager_feedback_answers_update on public.manager_feedback_answers for update to authenticated
  using (exists (select 1 from public.manager_feedback f
                  where f.id = feedback_id and f.employee_id = (select public.current_employee_id())))
  with check (exists (select 1 from public.manager_feedback f
                       where f.id = feedback_id and f.employee_id = (select public.current_employee_id())));

-- ---------------------------------------------------------------------------
-- Storage: private bucket, files live at <employee_id>/<uuid>.<ext>
-- ---------------------------------------------------------------------------
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('employee-docs', 'employee-docs', false, 10485760,
        array['image/jpeg', 'image/png', 'image/webp', 'image/gif', 'application/pdf'])
on conflict (id) do nothing;

create policy employee_docs_read on storage.objects for select to authenticated
  using (bucket_id = 'employee-docs'
         and ((select public.is_hr())
              or (storage.foldername(name))[1] = (select public.current_employee_id())::text));
create policy employee_docs_upload on storage.objects for insert to authenticated
  with check (bucket_id = 'employee-docs' and (select public.is_hr()));
-- Files are only ever removed when a company admin deletes the employee:
-- once no document row points at the file any more.
create policy employee_docs_delete on storage.objects for delete to authenticated
  using (bucket_id = 'employee-docs'
         and (select public.is_company_admin())
         and not exists (select 1 from public.employee_documents d where d.storage_path = objects.name));

-- ---------------------------------------------------------------------------
-- Storage: job application CVs (private, <job_opening_id>/<uuid>.pdf) and the
-- branding logo (public bucket, so the public job page can show it)
-- ---------------------------------------------------------------------------
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('job-applications', 'job-applications', false, 6291456, array['application/pdf']),
       ('branding', 'branding', true, 2097152, array['image/png', 'image/jpeg', 'image/webp'])
on conflict (id) do nothing;

-- CVs: anyone may add one to the folder of a job taking applications. With
-- no update policy nothing can be overwritten. Whoever can see an application
-- can read its CV (job_applications RLS applies inside the policy).
create policy job_application_cvs_upload on storage.objects for insert to anon, authenticated
  with check (bucket_id = 'job-applications'
              and public.job_accepts_applications((storage.foldername(name))[1]));
create policy job_application_cvs_read on storage.objects for select to authenticated
  using (bucket_id = 'job-applications'
         and exists (select 1 from public.job_applications a where a.resume_path = objects.name));
-- HR uploads a CV into an open job's folder, due date or not (application_add),
-- and removes one no application points at.
create policy job_application_cvs_hr_upload on storage.objects for insert to authenticated
  with check (bucket_id = 'job-applications'
              and (select public.is_hr())
              and exists (select 1 from public.job_openings j
                           where j.id::text = (storage.foldername(name))[1] and j.status = 'open'));
create policy job_application_cvs_hr_delete on storage.objects for delete to authenticated
  using (bucket_id = 'job-applications'
         and (select public.is_hr())
         and not exists (select 1 from public.job_applications a where a.resume_path = objects.name));

-- Submitted tests (private, <application_id>/<uuid>.<ext>, 5 MB, PDFs and
-- images): HR and the hiring manager upload into the application's folder;
-- whoever can see a file's row reads it; a file goes only once no row points
-- at it. Nothing is overwritten.
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('application-tests', 'application-tests', false, 5242880,
        array['image/jpeg', 'image/png', 'image/webp', 'application/pdf'])
on conflict (id) do nothing;

create policy application_test_files_upload on storage.objects for insert to authenticated
  with check (bucket_id = 'application-tests'
              and public.can_attach_test_files((storage.foldername(name))[1]));
create policy application_test_files_read on storage.objects for select to authenticated
  using (bucket_id = 'application-tests'
         and exists (select 1 from public.application_test_files f where f.storage_path = objects.name));
create policy application_test_files_delete on storage.objects for delete to authenticated
  using (bucket_id = 'application-tests'
         and public.can_attach_test_files((storage.foldername(name))[1])
         and not exists (select 1 from public.application_test_files f where f.storage_path = objects.name));

-- Logo: anyone can fetch it by its public URL; company admins manage files.
create policy branding_files_read on storage.objects for select to authenticated
  using (bucket_id = 'branding' and (select public.is_company_admin()));
create policy branding_files_upload on storage.objects for insert to authenticated
  with check (bucket_id = 'branding' and (select public.is_company_admin()));
create policy branding_files_delete on storage.objects for delete to authenticated
  using (bucket_id = 'branding' and (select public.is_company_admin()));

-- ---------------------------------------------------------------------------
-- Storage: equipment invoices and photos (private, <uuid>.<ext>), for
-- whoever manages equipment
-- ---------------------------------------------------------------------------
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('equipment', 'equipment', false, 10485760,
        array['image/jpeg', 'image/png', 'image/webp', 'application/pdf'])
on conflict (id) do nothing;

create policy equipment_files_read on storage.objects for select to authenticated
  using (bucket_id = 'equipment' and (select public.can_manage_operations()));
create policy equipment_files_upload on storage.objects for insert to authenticated
  with check (bucket_id = 'equipment' and (select public.can_manage_operations()));
create policy equipment_files_delete on storage.objects for delete to authenticated
  using (bucket_id = 'equipment' and (select public.can_manage_operations()));

-- ---------------------------------------------------------------------------
-- Storage: reimbursement receipts and proof of payment (private,
-- <employee_id>/<uuid>.<ext>). The employee uploads receipts into their own
-- folder; HR and finance upload receipts and proof into anyone's. The
-- employee, HR and finance read them. A file goes only while no claim points at it. Nothing
-- is overwritten.
-- ---------------------------------------------------------------------------
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('reimbursements', 'reimbursements', false, 10485760,
        array['image/jpeg', 'image/png', 'image/webp', 'application/pdf'])
on conflict (id) do nothing;

create policy reimbursement_files_read on storage.objects for select to authenticated
  using (bucket_id = 'reimbursements'
         and ((storage.foldername(name))[1] = (select public.current_employee_id())::text
              or (select public.can_manage_payroll())));
create policy reimbursement_files_upload on storage.objects for insert to authenticated
  with check (bucket_id = 'reimbursements'
              and (((storage.foldername(name))[1] = (select public.current_employee_id())::text
                    and (select public.can_claim_reimbursements()))
                   or (select public.can_manage_payroll())));
create policy reimbursement_files_delete on storage.objects for delete to authenticated
  using (bucket_id = 'reimbursements'
         and ((storage.foldername(name))[1] = (select public.current_employee_id())::text
              or (select public.can_manage_payroll()))
         and not exists (select 1 from public.reimbursements r
                          where objects.name = any (r.receipt_paths) or r.transaction_proof_path = objects.name));
