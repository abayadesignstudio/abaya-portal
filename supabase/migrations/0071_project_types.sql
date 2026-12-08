-- A project's full type list as picked (e.g. {S,PFO}), including types added in Settings → Agreement types.
-- categories (project_category[]) stays the filed category list used by filters and colours.
alter table public.projects add column if not exists types text[] not null default '{}';
