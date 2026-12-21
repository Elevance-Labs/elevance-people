-- ---------------------------------------------------------------------------
-- Employee self-ratings, at each monthly 1:1.
--
-- Every month the employee rates themselves on what their manager rates them
-- on: their designation's KPIs and expectations, progress on the quarter's
-- goal, and a comments box. Same window as the review: from the 1st, due the
-- 10th of the month after the one rated, late after. It never closes, because
-- of the rule below, and once submitted it is final.
--
-- Neither sees the other's ratings before giving their own: the manager reads
-- the self-rating once they have submitted that month's review, and the
-- employee reads the review once they have submitted their self-rating. A
-- review the employee already acknowledged stays readable. HR reads both.
--
-- Starts with December 2026 (self_review_first_period), whose 1:1s are held
-- in January 2027; reviews of earlier months are read as before. Kept in tables
-- of their own so they never count as reviews or towards scores.
--
-- my_one_on_one and performance_due gain columns, last, so the previous build
-- keeps working.
-- ---------------------------------------------------------------------------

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

create trigger self_reviews_touch before update on public.self_reviews
  for each row execute function public.touch_updated_at();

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
create or replace function public.review_config_changed()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  perform public.review_sync(r.id) from public.performance_reviews r where r.status = 'draft';
  perform public.self_review_sync(s.id) from public.self_reviews s where s.status = 'draft';
  return null;
end;
$$;

-- An employee moved to another designation gets its KPIs and expectations
-- on their drafts, self-ratings too.
create or replace function public.employees_reviews()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  perform public.review_sync(r.id) from public.performance_reviews r
    where r.employee_id = new.id and r.status = 'draft';
  perform public.self_review_sync(s.id) from public.self_reviews s
    where s.employee_id = new.id and s.status = 'draft';
  return null;
end;
$$;

-- Submit a draft, as the employee's manager, once everything is filled in:
-- every KPI rated (a note for 1 or 2), every expectation met or not (a note
-- when not), the evaluation and feedback, progress on the quarter's goal if
-- it has one, and the next goal if its quarter has none yet. Earlier drafts
-- of the same person go first.
create or replace function public.review_submit(p_review_id uuid)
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
create or replace function public.review_acknowledge(p_review_id uuid)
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

-- More columns, so these are dropped and made again.
drop function public.performance_due(date);
-- One month's reviews, as a list of who is due one: everyone who may log in
-- and had joined by the month's first day, with their manager and their
-- review if started. HR sees everyone (those without a manager too, who
-- can't be reviewed); a manager sees their direct reports. Whether each has
-- submitted their self-rating too, never what it says.
create function public.performance_due(p_period date)
returns table (employee_id uuid, full_name text, designation text, manager_id uuid, manager_name text,
               review_id uuid, status public.review_status, due_date date, submitted_at timestamptz,
               late boolean, acknowledged_at timestamptz, self_submitted_at timestamptz, self_late boolean)
language sql stable security definer set search_path = '' as $$
  select e.id, e.full_name, g.title, n.manager_id, m.full_name, r.id, r.status,
         (date_trunc('month', p_period)::date + interval '1 month 9 days')::date,
         r.submitted_at, r.late, r.acknowledged_at,
         s.submitted_at, case when s.submitted_at is not null then s.late end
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

drop function public.my_one_on_one();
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
-- Privileges and row level security
-- ---------------------------------------------------------------------------
revoke all on public.self_reviews, public.self_review_kpis, public.self_review_expectations
  from anon, authenticated;
-- Self-ratings are created and submitted only by the functions above; while a
-- draft, the employee writes these columns (RLS).
grant select, update (comments, goal_progress) on public.self_reviews to authenticated;
grant select, update (rating, note) on public.self_review_kpis to authenticated;
grant select, update (met, note) on public.self_review_expectations to authenticated;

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

revoke execute on function public.performance_due(date), public.my_one_on_one() from public, anon, authenticated;
grant execute on function public.performance_due(date), public.my_one_on_one() to authenticated;

alter table public.self_reviews enable row level security;
alter table public.self_review_kpis enable row level security;
alter table public.self_review_expectations enable row level security;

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

-- The employee reads a submitted review once they have rated themselves for
-- that month (or had already acknowledged it).
drop policy performance_reviews_select on public.performance_reviews;
create policy performance_reviews_select on public.performance_reviews for select to authenticated
  using (((select public.is_hr()) and employee_id is distinct from (select public.current_employee_id()))
         or public.is_manager_of(employee_id)
         or (status = 'submitted' and employee_id = (select public.current_employee_id())
             and (acknowledged_at is not null or public.own_review_open(period))));
