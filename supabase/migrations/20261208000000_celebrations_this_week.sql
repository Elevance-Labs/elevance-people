-- Celebrations: this week, Monday to Sunday, instead of today and the next
-- 30 days. The dashboard now shows "Celebrations this week"; with the 30-day
-- window it listed birthdays and anniversaries weeks away as this week's.
-- Same columns, so the previous build keeps working (it shows today's and
-- the rest of the week's; days already past this week it leaves out).
-- Grants are unchanged (create or replace keeps them).

-- Birthdays and work anniversaries, for everyone's dashboard: people who may
-- log in whose birthday (date of birth set) or joining anniversary (a year
-- or more) falls this week, Monday to Sunday (Pakistan time, as
-- company_today), days already past included.
-- The next date only, never the date of birth or its year; years for an
-- anniversary only. A 29 February falls on the 28th in other years.
-- Empty unless the caller is a bound employee.
create or replace function public.celebrations()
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
