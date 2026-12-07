-- Invoices can bill a payment from the signed agreement's payment schedule.
-- The app stores that as 'schedule:' + JSON {label, due, pct} (app/src/lib/billingBasis.ts),
-- which the original check (progress | advance only) rejected.
alter table public.invoices drop constraint if exists invoices_billing_basis_check;
alter table public.invoices add constraint invoices_billing_basis_check
  check (billing_basis in ('progress', 'advance') or billing_basis like 'schedule:%');
