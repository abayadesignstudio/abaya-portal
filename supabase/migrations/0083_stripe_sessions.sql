-- Online payments: one row per Stripe Checkout session, so a payment is recorded exactly once and
-- a second checkout on the same invoice is caught.
--
--  open        checkout page created, nothing paid yet
--  processing  bank transfer (ACH) submitted, clearing
--  paid        recorded on the invoice
--  failed      bank transfer failed
--  expired     replaced by a newer checkout, or timed out
create table if not exists public.stripe_sessions (
  session_id text primary key,
  invoice_id uuid not null references public.invoices(id) on delete cascade,
  method     text not null check (method in ('card', 'ach')),
  applied    numeric(12,2) not null check (applied > 0),
  status     text not null default 'open' check (status in ('open', 'processing', 'paid', 'failed', 'expired')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists stripe_sessions_invoice on public.stripe_sessions (invoice_id, status);
alter table public.stripe_sessions enable row level security;
drop policy if exists "staff read stripe sessions" on public.stripe_sessions;
create policy "staff read stripe sessions" on public.stripe_sessions for select to authenticated using (private.is_staff());

-- Move a session to processing / failed / expired. Returns true only when this call changed it,
-- so a repeated Stripe delivery adds no second event or notice. Never moves a session out of 'paid'.
create or replace function public.mark_stripe_session(p_session text, p_invoice uuid, p_method text, p_applied numeric, p_status text)
returns boolean language plpgsql security invoker set search_path = '' as $$
declare v text;
begin
  if p_status not in ('open', 'processing', 'failed', 'expired') then raise exception 'bad status %', p_status; end if;
  insert into public.stripe_sessions (session_id, invoice_id, method, applied, status)
  values (p_session, p_invoice, case when p_method = 'ach' then 'ach' else 'card' end, p_applied, p_status)
  on conflict (session_id) do update set status = excluded.status, updated_at = now()
    where (public.stripe_sessions.status = 'open' and excluded.status <> 'open')
       or (public.stripe_sessions.status = 'processing' and excluded.status = 'failed')
  returning session_id into v;
  return v is not null;
end $$;

-- Record a finished payment on its invoice: once per session, in one transaction, with the invoice row locked
-- so two deliveries of the same event (or two payments landing together) cannot both add to amount_paid.
create or replace function public.record_stripe_payment(p_session text, p_invoice uuid, p_applied numeric, p_method text, p_email text, p_fee numeric)
returns jsonb language plpgsql security invoker set search_path = '' as $$
declare
  inv public.invoices;
  v text; v_paid numeric; v_full boolean; v_over numeric; how text;
  usd constant text := 'FM$999,999,990.00';
begin
  if p_session is null or p_session = '' or p_applied is null or p_applied <= 0 then return jsonb_build_object('result', 'no invoice'); end if;
  select * into inv from public.invoices where id = p_invoice for update;
  if not found then return jsonb_build_object('result', 'invoice missing'); end if;
  -- payments recorded before this table existed carry the session id in their event text
  if exists (select 1 from public.invoice_events e where e.invoice_id = p_invoice and e.kind = 'paid' and e.detail like '%' || p_session || '%') then
    return jsonb_build_object('result', 'already recorded');
  end if;
  insert into public.stripe_sessions (session_id, invoice_id, method, applied, status)
  values (p_session, p_invoice, case when p_method = 'ach' then 'ach' else 'card' end, p_applied, 'paid')
  on conflict (session_id) do update set status = 'paid', updated_at = now() where public.stripe_sessions.status <> 'paid'
  returning session_id into v;
  if v is null then return jsonb_build_object('result', 'already recorded'); end if;

  how    := case when p_method = 'ach' then 'ACH (Stripe)' else 'Card (Stripe)' end;
  v_paid := round(inv.amount_paid + p_applied, 2);
  v_full := v_paid >= inv.total - 0.005;
  v_over := greatest(round(v_paid - inv.total, 2), 0);
  update public.invoices
     set amount_paid = v_paid,
         status = case when v_full then 'paid'::public.invoice_status else status end,
         paid_at = case when v_full then coalesce(paid_at, now()) else paid_at end,
         payment_method = how
   where id = inv.id;
  insert into public.invoice_events (invoice_id, kind, recipient, detail)
  values (inv.id, 'paid', p_email,
    (case when v_full then 'Paid in full' else 'Partial payment' end) || ' online: ' || to_char(p_applied, usd) || ' by ' || how
    || (case when coalesce(p_fee, 0) > 0.004 then ' (client also paid ' || to_char(p_fee, usd) || ' processing fee)' else '' end)
    || '. Stripe ref ' || p_session);
  if v_over > 0.004 then
    insert into public.invoice_events (invoice_id, kind, detail)
    values (inv.id, 'note', 'Overpaid by ' || to_char(v_over, usd) || ': more was paid online than the invoice total. Refund ' || to_char(v_over, usd) || ' in Stripe (ref ' || p_session || ').');
  end if;
  return jsonb_build_object('result', 'recorded', 'number', inv.number, 'full', v_full, 'overpaid', v_over, 'how', how);
end $$;

-- Only the server (edge functions, with the service key) may call these.
revoke all on function public.mark_stripe_session(text, uuid, text, numeric, text) from public, anon, authenticated;
revoke all on function public.record_stripe_payment(text, uuid, numeric, text, text, numeric) from public, anon, authenticated;
grant execute on function public.mark_stripe_session(text, uuid, text, numeric, text) to service_role;
grant execute on function public.record_stripe_payment(text, uuid, numeric, text, text, numeric) to service_role;
