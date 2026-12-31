-- Job titles. A designation is a level (what pay, KPIs and expectations
-- follow); the job title says what someone does: Senior Backend Developer, HR
-- Generalist, Delivery Manager. Free text on the employee, set by HR and
-- optional; where it is blank the app shows the designation, as before.
--   * employees.job_title, and in the directory everyone signed in reads;
--   * application_hire gives a new employee the title of the job;
--   * performance_due gains it.
-- The new columns come last, so the previous build keeps working.

alter table public.employees
  add column job_title text,
  add constraint employees_job_title_check
    check (job_title = trim(job_title) and job_title <> '');

grant insert (job_title), update (job_title) on public.employees to authenticated;

create or replace view public.employee_directory with (security_invoker = false) as
  select e.id, e.employee_number, e.full_name, e.company_email,
         g.title as designation, d.name as department, e.status, e.job_title
    from public.employees e
    left join public.departments d on d.id = e.department_id
    left join public.designations g on g.id = e.designation_id
   where (select public.current_employee_id()) is not null;

-- HR only: hire an applicant who has an offer. Creates their employee record
-- (status joining, the job's title as theirs) and their onboarding, due the
-- day after joining, with the checklist copied in, then moves the application
-- to hired.
create or replace function public.application_hire(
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

-- One more column, so it is dropped and made again.
drop function public.performance_due(date);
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

revoke execute on function public.performance_due(date) from public, anon, authenticated;
grant execute on function public.performance_due(date) to authenticated;
