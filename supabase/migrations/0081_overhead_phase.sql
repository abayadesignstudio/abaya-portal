-- One firm-wide Overhead phase, kept on the Overhead project (OH). The time forms offer it under every project, so a
-- person can log overhead against a project (the activity says what kind). No project gets a phase row of its own, so
-- budgets, agreements, invoices and the client portal are untouched. Time on it is never billable.
insert into public.phases (project_id, code, name, fee, status)
select p.id, 'OH', 'Overhead', 0, 'in_progress' from public.projects p
where p.number = 'OH' and not exists (select 1 from public.phases x where x.code = 'OH');

create or replace function private.time_entry_overhead_not_billable() returns trigger
language plpgsql set search_path = '' as $$
begin
  if new.billable and (exists (select 1 from public.projects p where p.id = new.project_id and p.number = 'OH')
    or exists (select 1 from public.phases ph where ph.id = new.phase_id and ph.code = 'OH')) then
    new.billable := false;
  end if;
  return new;
end $$;
drop trigger if exists time_entry_overhead_not_billable on public.time_entries;
create trigger time_entry_overhead_not_billable before insert or update of billable, project_id, phase_id on public.time_entries
  for each row execute function private.time_entry_overhead_not_billable();
