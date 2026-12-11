-- 0078 Project Files become multidisciplinary: every file in public.drawings carries the trade whose drawing it is
-- (Architecture, Structural, MEP, TAS, or any trade staff type in), and staff choose file by file whether the client
-- portal shows it. Existing drawings were all issued to the client, so they stay Architecture and visible.
-- Files may now be PDF, DWG or DXF (storage_path keeps the extension; drawing-url names the download after it).
alter table public.drawings
  add column if not exists discipline text not null default 'Architecture',
  add column if not exists visible_to_client boolean not null default true;
alter table public.drawings drop constraint if exists drawings_discipline_len;
alter table public.drawings add constraint drawings_discipline_len check (char_length(btrim(discipline)) between 1 and 40);
create index if not exists drawings_project_discipline_idx on public.drawings (project_id, discipline);

-- clients list (and so, through drawing-url, open) only the files marked for the portal
drop policy if exists "client reads drawing list" on public.drawings;
create policy "client reads drawing list" on public.drawings for select to authenticated
  using (visible_to_client and private.client_can_see_project(project_id));

-- trades already used on any project, so one typed in once is offered on the next upload (row-level security applies)
create or replace function public.drawing_disciplines() returns setof text
language sql stable security invoker set search_path = '' as $$
  select distinct btrim(discipline) from public.drawings order by 1
$$;
revoke execute on function public.drawing_disciplines() from public, anon;
grant execute on function public.drawing_disciplines() to authenticated;
