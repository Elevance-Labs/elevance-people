-- Peer reviews: HR can add themselves as someone to be reviewed, and pick who
-- reviews them. Until now only another HR or company admin could, so a sole HR
-- admin never got feedback from their peers.
--
-- What is written about them stays as hidden as before: no policy shows them
-- those rows, and they read the answers only through my_peer_feedback. New:
--   * peer_review_assignments.added_by, stamped by the guard (null for those
--     made before), so that HR sees only the reviewers they picked themselves;
--   * my_peer_reviewers: those reviewers, and how many have submitted;
--   * my_peer_reviewer_remove: take one back while the cycle is a draft.
-- The previous build keeps working: it doesn't offer HR themselves.

alter table public.peer_review_assignments
  add column added_by uuid references public.employees (id) on delete set null;

-- Assignments: added and removed until the cycle closes, only between people
-- who may log in; a submitted one stays. Stamps who added it. Open feedback changes only while the
-- cycle is open and it isn't submitted.
create or replace function public.peer_review_assignments_guard()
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

revoke execute on function
  public.my_peer_reviewers(uuid), public.my_peer_reviewer_remove(uuid, uuid)
  from public, anon, authenticated;
grant execute on function
  public.my_peer_reviewers(uuid), public.my_peer_reviewer_remove(uuid, uuid)
  to authenticated;

drop policy peer_review_assignments_insert on public.peer_review_assignments;
create policy peer_review_assignments_insert on public.peer_review_assignments for insert to authenticated
  with check ((select public.is_hr()));
