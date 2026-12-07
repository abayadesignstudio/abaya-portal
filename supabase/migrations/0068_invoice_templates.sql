-- 0068 Invoice templates: named sets of what an invoice shows (columns, hours/expense detail, footer lines, title, note).
-- Each invoice keeps the template it was made with (template_id) and a copy of its options (template_opts), so editing a
-- template later doesn't change invoices already sent.
create table if not exists public.invoice_templates (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  options jsonb not null default '{}'::jsonb,
  is_default boolean not null default false,
  created_by uuid default auth.uid() references public.profiles(id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create unique index if not exists invoice_templates_one_default on public.invoice_templates (is_default) where is_default;
alter table public.invoice_templates enable row level security;
drop policy if exists "staff read templates" on public.invoice_templates;
create policy "staff read templates" on public.invoice_templates for select to authenticated using (private.is_staff());
drop policy if exists "staff write templates" on public.invoice_templates;
create policy "staff write templates" on public.invoice_templates for all to authenticated using (private.is_staff()) with check (private.is_staff());

alter table public.invoices
  add column if not exists template_id uuid references public.invoice_templates(id) on delete set null,
  add column if not exists template_opts jsonb;

insert into public.invoice_templates (name, options, is_default, created_by)
select 'Standard', '{}'::jsonb, true, null
where not exists (select 1 from public.invoice_templates);
