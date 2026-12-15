-- Peer reviews: every question now needs a comment as well as a rating
-- before the form can be submitted. Until now only the rating was checked,
-- so reviewers could submit bare numbers. The open feedback stays optional.
-- The previous build keeps working: it saves comments as before, and a submit
-- without them is refused with this message.
-- Grants are unchanged (create or replace keeps them).

create or replace function public.peer_review_submit(p_assignment_id uuid)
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
