-- Report "Started On" = date of the first (non-deleted) effort log on the ticket, by anyone (user request 2026-12-03).
-- Previously tickets.started_on. The column becomes a date, so the function is recreated.
drop function if exists public.get_effort_report(uuid, date, date, uuid);

create function public.get_effort_report(p_user_id uuid, p_start date, p_end date, p_application_id uuid default null)
returns table(ticket_id uuid, ticket_number text, title text, application_name text, category public.ticket_category,
              status public.ticket_status, effort_minutes bigint, started_on date, qa_deployed_on timestamptz,
              prod_deployed_on timestamptz, created_in_range boolean, effort_in_range boolean)
language plpgsql stable security definer set search_path = ''
as $function$
begin
  if not private.is_active_user() then
    raise exception 'Not allowed' using errcode = '42501';
  end if;
  if p_user_id is null then
    raise exception 'Employee is required' using errcode = '22023';
  end if;
  if p_user_id <> auth.uid() and not private.is_admin() then
    raise exception 'You can only generate reports for your own work' using errcode = '42501';
  end if;
  if p_start is null or p_end is null or p_start > p_end then
    raise exception 'Invalid date range' using errcode = '22023';
  end if;
  if p_end - p_start > 366 then
    raise exception 'Date range cannot exceed one year' using errcode = '22023';
  end if;
  if not exists (select 1 from public.profiles where id = p_user_id and 'employee' = any (roles)) then
    raise exception 'Reports are available for users with the Employee role' using errcode = '22023';
  end if;

  return query
  with effort as (
    select e.ticket_id as tid, sum(e.effort_minutes)::bigint as minutes
    from public.effort_logs e
    where e.user_id = p_user_id
      and e.deleted_at is null
      and e.effort_date between p_start and p_end
    group by e.ticket_id
  ),
  created as (
    select t.id as tid
    from public.tickets t
    where (t.created_by = p_user_id or t.assigned_to = p_user_id)
      and (t.created_at at time zone 'Asia/Kolkata')::date between p_start and p_end
  ),
  ids as (
    select tid from created
    union
    select tid from effort
  )
  select t.id, t.ticket_number, t.title, a.name, t.category, t.status,
         coalesce(ef.minutes, 0),
         (select min(fe.effort_date) from public.effort_logs fe where fe.ticket_id = t.id and fe.deleted_at is null),
         t.qa_deployed_on, t.prod_deployed_on,
         exists (select 1 from created c where c.tid = t.id),
         ef.tid is not null
  from ids
  join public.tickets t on t.id = ids.tid
  left join public.applications a on a.id = t.application_id
  left join effort ef on ef.tid = t.id
  where t.deleted_at is null
    and (p_application_id is null or t.application_id = p_application_id)
  order by t.ticket_number;
end;
$function$;

revoke all on function public.get_effort_report(uuid, date, date, uuid) from public, anon;
grant execute on function public.get_effort_report(uuid, date, date, uuid) to authenticated;
