-- Agreement cover "Type" options added in Settings (e.g. Partial Interior Finish-Out).
-- Each: { code, name, filed } where filed is the project_category (S, FO, CON) the type is saved as on a project.
-- Staff read it (firm_settings policies); admins edit it in Settings.
alter table public.firm_settings
  add column if not exists agreement_types jsonb not null
  default '[{"code":"PFO","name":"Partial Interior Finish-Out","filed":"FO"}]'::jsonb;
