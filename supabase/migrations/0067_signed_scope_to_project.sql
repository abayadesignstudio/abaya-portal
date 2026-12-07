-- 0067 When an agreement is signed (in the portal or recorded on paper), copy what it includes into the project so staff and
-- client track the same thing: each included phase's meetings (phases.meetings_included) and deliverables (contract_items).
-- Existing deliverables with the same title on the same phase are left alone; nothing is deleted.
create or replace function private.apply_signed_scope() returns trigger
language plpgsql security definer set search_path = '' as $$
declare k text; v jsonb; ph uuid; line text; n int; m text;
begin
  if new.status <> 'signed' or old.status = 'signed' or new.project_id is null then return new; end if;
  for k, v in select key, value from jsonb_each(case when jsonb_typeof(new.doc->'ph') = 'object' then new.doc->'ph' else '{}'::jsonb end)
              order by coalesce(array_position(array['CE','SD','DD','CD','BN','PM','CA'], key), 99) loop
    continue when coalesce(v->>'on', 'false') <> 'true';
    select id into ph from public.phases where project_id = new.project_id and code::text = k order by sort nulls last limit 1;
    continue when ph is null;
    m := regexp_replace(coalesce(v->>'meet', ''), '[^0-9]', '', 'g');
    if m <> '' then update public.phases set meetings_included = m::int where id = ph; end if;
    n := (select coalesce(max(sort), 0) from public.contract_items where project_id = new.project_id);
    for line in select trim(x) from regexp_split_to_table(coalesce(v->>'deliv', ''), E'\n') x where trim(x) <> '' loop
      if not exists (select 1 from public.contract_items where project_id = new.project_id and phase_id = ph and lower(title) = lower(line)) then
        n := n + 1;
        insert into public.contract_items (project_id, phase_id, title, sort) values (new.project_id, ph, line, n);
      end if;
    end loop;
  end loop;
  return new;
end $$;
revoke all on function private.apply_signed_scope() from public, anon, authenticated;
drop trigger if exists agreements_apply_scope on public.agreements;
create trigger agreements_apply_scope after update of status on public.agreements
  for each row execute function private.apply_signed_scope();
