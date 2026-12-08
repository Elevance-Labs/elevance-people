-- Birthdays and work anniversaries on the dashboard.
--
-- Everyone signed in sees whose birthday or joining anniversary is today or
-- in the next 30 days. Date of birth is sensitive (HR only), so this is a
-- security definer function like who_is_off: names, the coming date and,
-- for an anniversary, the years. Never the date of birth or the birth year.
-- Adds only; the previous build doesn't call it.

-- Birthdays and work anniversaries, for everyone's dashboard: people who may
-- log in whose birthday (date of birth set) or joining anniversary (a year
-- or more) falls today or within 30 days (Pakistan time, as company_today).
-- The next date only, never the date of birth or its year; years for an
-- anniversary only. A 29 February falls on the 28th in other years.
-- Empty unless the caller is a bound employee.
create function public.celebrations()
returns table (employee_id uuid, full_name text, kind text, on_date date, years integer)
language sql stable security definer set search_path = '' as $$
  with today as (select (now() at time zone 'Asia/Karachi')::date as d),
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
   cross join today t
   cross join lateral (
     select min(o.d) as on_date
       from (select (p.since + make_interval(
                       years => extract(year from t.d)::integer + k - extract(year from p.since)::integer))::date as d
               from (values (0), (1)) v (k)) o
      where o.d >= t.d
   ) n
   where (select public.current_employee_id()) is not null
     and n.on_date > p.since
     and n.on_date <= t.d + 30
   order by n.on_date, p.kind desc, p.full_name;
$$;

revoke execute on function public.celebrations() from public, anon, authenticated;
grant execute on function public.celebrations() to authenticated;
