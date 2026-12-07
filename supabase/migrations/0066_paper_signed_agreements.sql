-- 0066 Agreements signed on paper. An admin uploads the signed scan to the agreement written in the portal; it then counts as
-- signed exactly like a portal e-signature: phase fees and the payment schedule lock to the project, and the client sees the
-- signed copy under Agreements in their portal.
alter table public.agreements
  add column if not exists signed_copy text,          -- storage path in the private 'agreements' bucket: <agreement id>/<file>
  add column if not exists paper_signer text,
  add column if not exists signed_recorded_by uuid references public.profiles(id);

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('agreements', 'agreements', false, 52428800, array['application/pdf', 'image/jpeg', 'image/png', 'image/heic'])
on conflict (id) do nothing;

drop policy if exists "staff manage signed agreements" on storage.objects;
create policy "staff manage signed agreements" on storage.objects for all to authenticated
  using (bucket_id = 'agreements' and private.is_staff()) with check (bucket_id = 'agreements' and private.is_staff());
drop policy if exists "client reads own signed agreement" on storage.objects;
create policy "client reads own signed agreement" on storage.objects for select to authenticated
  using (bucket_id = 'agreements' and exists (select 1 from public.agreements a
    where a.id::text = (storage.foldername(name))[1] and a.status = 'signed' and a.client_id = private.my_client_id()));

create or replace function public.record_paper_signature(p_id uuid, p_path text, p_signer text, p_signed_on date)
returns timestamptz language plpgsql security definer set search_path = public as $$
declare a public.agreements; t timestamptz;
begin
  if not private.is_admin() then raise exception 'Only an admin can record a signed agreement.'; end if;
  select * into a from agreements where id = p_id for update;
  if a.id is null then raise exception 'Agreement not found'; end if;
  if a.status not in ('draft', 'sent') then raise exception 'Only a draft or published agreement can be recorded as signed.'; end if;
  if coalesce(trim(p_signer), '') = '' then raise exception 'Enter the name of the person who signed.'; end if;
  if p_signed_on is null or p_signed_on > current_date then raise exception 'Enter the date it was signed (not in the future).'; end if;
  if p_path is null or split_part(p_path, '/', 1) <> p_id::text
     or not exists (select 1 from storage.objects where bucket_id = 'agreements' and name = p_path) then
    raise exception 'The signed copy didn''t upload. Try again.';
  end if;
  -- a draft goes through the same checks as publishing (phases add up to the fee, no phase already under another agreement)
  if a.status = 'draft' then perform public.publish_agreement(p_id, '{}', null, false); end if;
  t := (p_signed_on + time '12:00') at time zone 'America/Chicago';
  update agreements set status = 'signed', signed_at = t, signed_copy = p_path, paper_signer = trim(p_signer), signed_recorded_by = auth.uid()
    where id = p_id;
  if a.project_id is not null then
    insert into updates (project_id, author, kind, title, body, visible_to_client, notify)
    values (a.project_id, auth.uid(), 'memo', 'Signed agreement on file',
      'The signed copy of “' || a.title || '” is in your portal under Agreements.', true, 'none');
  end if;
  return t;
end $$;
revoke all on function public.record_paper_signature(uuid, text, text, date) from public, anon;
grant execute on function public.record_paper_signature(uuid, text, text, date) to authenticated;
