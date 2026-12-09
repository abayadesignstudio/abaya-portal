-- 0077 Proposals: a page layout (fixed US Letter pages, freely positioned blocks) made from an agreement draft.
-- Staff only; clients never see this table. The agreement stays the binding document.
-- pages: [{ id, blocks: [{ id, kind, x, y, w, h, z, html?, src?, style? }] }] in CSS px at 96 px/in (816 x 1056 per page).
-- is_template: a reusable layout; a new proposal copies it and fills it from its own agreement.
create table if not exists public.proposals (
  id uuid primary key default gen_random_uuid(),
  project_id uuid references public.projects(id) on delete cascade,
  agreement_id uuid references public.agreements(id) on delete set null,
  title text not null default 'Proposal',
  is_template boolean not null default false,
  pages jsonb not null default '[]'::jsonb,
  created_by uuid default auth.uid() references public.profiles(id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists proposals_agreement on public.proposals (agreement_id);
create index if not exists proposals_project on public.proposals (project_id);
alter table public.proposals enable row level security;
drop policy if exists "staff manage proposals" on public.proposals;
create policy "staff manage proposals" on public.proposals for all to authenticated
  using (private.is_staff()) with check (private.is_staff());

-- Images placed on proposals (cover watercolors, photos). Private; staff only.
insert into storage.buckets (id, name, public) values ('proposal-media', 'proposal-media', false) on conflict (id) do nothing;
drop policy if exists "staff manage proposal media" on storage.objects;
create policy "staff manage proposal media" on storage.objects for all to authenticated
  using (bucket_id = 'proposal-media' and private.is_staff()) with check (bucket_id = 'proposal-media' and private.is_staff());
