-- Extra PDFs attached to an invoice (drawings, backup, receipts). They ride along with the invoice email
-- and are listed for download on the client's invoice page (signed links from the invoice-public function).
create table if not exists public.invoice_files (
  id uuid primary key default gen_random_uuid(),
  invoice_id uuid not null references public.invoices(id) on delete cascade,
  name text not null,
  path text not null,
  size_bytes integer not null default 0,
  created_by uuid references public.profiles(id) default auth.uid(),
  created_at timestamptz not null default now()
);
create index if not exists invoice_files_invoice_idx on public.invoice_files (invoice_id);
alter table public.invoice_files enable row level security;
drop policy if exists "staff manage invoice files" on public.invoice_files;
create policy "staff manage invoice files" on public.invoice_files for all to authenticated
  using (private.is_staff()) with check (private.is_staff());

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
  values ('invoice-files', 'invoice-files', false, 10485760, array['application/pdf'])
  on conflict (id) do nothing;
drop policy if exists "staff manage invoice files" on storage.objects;
create policy "staff manage invoice files" on storage.objects for all to authenticated
  using (bucket_id = 'invoice-files' and private.is_staff()) with check (bucket_id = 'invoice-files' and private.is_staff());
