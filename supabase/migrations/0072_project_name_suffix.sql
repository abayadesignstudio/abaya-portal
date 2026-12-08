-- Project names get their type codes appended automatically: base_name "Guirguis & Ewaida Medical Offices"
-- + types {S,PFO} -> name "Guirguis & Ewaida Medical Offices (S, PFO)". Consultation (CON) adds no suffix.
-- Projects with base_name null (not yet re-saved) keep the name exactly as typed.
alter table public.projects add column if not exists base_name text;

create or replace function private.project_name_suffix() returns trigger
language plpgsql set search_path = '' as $$
declare codes text;
begin
  if new.base_name is null or btrim(new.base_name) = '' then new.base_name := null; return new; end if;
  codes := array_to_string(array(
    select c from unnest(case when cardinality(coalesce(new.types, '{}')) > 0 then new.types else new.categories::text[] end) with ordinality u(c, i)
    where c <> 'CON' order by i), ', ');
  new.name := btrim(new.base_name) || case when coalesce(codes, '') <> '' then ' (' || codes || ')' else '' end;
  return new;
end $$;

drop trigger if exists zz_project_name_suffix on public.projects;
-- "zz_" so it runs after the categories sync trigger
create trigger zz_project_name_suffix before insert or update on public.projects
  for each row execute function private.project_name_suffix();
