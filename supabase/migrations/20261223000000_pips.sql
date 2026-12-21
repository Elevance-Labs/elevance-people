-- Performance improvement plans (PIPs). HR puts an employee on one: the
-- reason, one to five areas for improvement each with a target, start and end
-- dates, and a check-in every week or two. Their manager (or HR) rates every
-- area 1–5 at each check-in; from a week before the end HR closes it (passed,
-- or failed with notice period or termination, which changes the employee's
-- status and starts their offboarding) or extends it. Closed ones are kept.
--
-- HR is also told whose last two scored reviews average below 50%
-- (pip_suggestions), and can set that aside until the next review.
--
-- Everything here is new, so the previous build keeps working.

-- A performance improvement plan: written by HR (draft), running (active),
-- then passed, failed or cancelled. What follows a failed one.
create type public.pip_status as enum ('draft', 'active', 'passed', 'failed', 'cancelled');
create type public.pip_outcome as enum ('notice_period', 'termination');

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

alter table public.pips enable row level security;
alter table public.pip_areas enable row level security;
alter table public.pip_check_ins enable row level security;
alter table public.pip_check_in_ratings enable row level security;
alter table public.pip_extensions enable row level security;
-- No policies: only the functions touch it.
alter table public.pip_dismissals enable row level security;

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
