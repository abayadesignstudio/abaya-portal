-- The agreement's total fee is fixed: it changes only when edited directly (agreement Total fee, or the Architecture fee there).
-- Phase edits on the Budget re-divide it and may leave it under- or over-allocated; percentages stay as typed.
create or replace function private.rebuild_agreement_from_phases(aid uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare a public.agreements; d jsonb; held text[]; total numeric; sp jsonb; pays jsonb; lastp int; extra jsonb; csum numeric; items jsonb;
  prev_link text := coalesce(current_setting('abaya.link', true), ''); prev_fee text := coalesce(current_setting('abaya.fee_apply', true), '');
begin
  select * into a from public.agreements where id = aid;
  if a.id is null or a.project_id is null or a.status <> 'draft' then return; end if;
  d := a.doc; held := private.locked_codes(a.project_id, aid);

  select coalesce(sum(p.fee), 0) into total from public.phases p
    where p.project_id = a.project_id and p.code <> 'AS' and p.service_id is null and p.parent_phase_id is null
      and (p.code <> 'CU' or p.agreement_key is not null)
      and not ((case when p.code = 'CU' then 'x:' || p.agreement_key else p.code::text end) = any(held))
      and private.split_key_on(d, case when p.code = 'CU' then 'x:' || p.agreement_key else p.code::text end);
  -- the agreement's total fee is set by hand and never follows the phases: phases only divide it
  -- (under- or over-allocation shows on the project and in 6.2). Only a brand-new agreement with no total adopts the phases' sum.
  if coalesce(a.total_fee, 0) > 0 then total := a.total_fee; end if;
  if total > 0 then
    with ph as (
      select case when p.code = 'CU' then 'x:' || p.agreement_key else p.code::text end as k, p.fee, p.fee_pct
      from public.phases p
      where p.project_id = a.project_id and p.code <> 'AS' and p.service_id is null and p.parent_phase_id is null
        and (p.code <> 'CU' or p.agreement_key is not null)
    ), mine as (select k, sum(fee) as fee, case when bool_and(fee_pct is not null) then sum(fee_pct) end as pct
                from ph where not (k = any(held)) and private.split_key_on(d, k) group by k)
    -- a % phase keeps the % you typed; a $ phase is its share of the fixed total
    select jsonb_object_agg(k, to_jsonb(rtrim(rtrim((case when pct is not null then round(pct, 6) else round(fee / total * 100, 6) end)::text, '0'), '.'))) into sp from mine;
  else
    sp := '{}'::jsonb;
  end if;
  d := jsonb_set(d, '{split}', coalesce(sp, '{}'::jsonb));
  d := jsonb_set(d, '{v,fee}', to_jsonb(round(total, 2)::text));

  -- payments (when every row lists its phases): rows keep only this agreement's phases; phases in no payment join the last row;
  -- each row's % = the sum of its phases' shares
  pays := case when jsonb_typeof(d->'pay') = 'array' then d->'pay' else '[]'::jsonb end;
  -- only a schedule built entirely from phase chips is re-derived; a hand-written one (e.g. 50% / 50% with "1/2 CD") is left as written
  select max(i) into lastp from jsonb_array_elements(pays) with ordinality t(x, i)
    where jsonb_typeof(x->'phases') = 'array' and jsonb_array_length(x->'phases') > 0;
  if exists (select 1 from jsonb_array_elements(pays) x where coalesce(jsonb_typeof(x->'phases'), '') <> 'array'
             or (case when jsonb_typeof(x->'phases') = 'array' then jsonb_array_length(x->'phases') else 0 end) = 0) then lastp := null; end if;
  if lastp is not null then
    select coalesce(jsonb_agg(to_jsonb(k) order by k), '[]'::jsonb) into extra from jsonb_object_keys(sp) k
      where (sp->>k)::numeric > 0 and not exists (select 1 from jsonb_array_elements(pays) x, jsonb_array_elements_text(
        case when jsonb_typeof(x->'phases') = 'array' then x->'phases' else '[]'::jsonb end) c where c = k);
    select jsonb_agg(
      case when jsonb_typeof(x->'phases') = 'array' and jsonb_array_length(x->'phases') > 0 then
        (select jsonb_set(jsonb_set(jsonb_set(x, '{phases}', coalesce(jsonb_agg(to_jsonb(c)), '[]'::jsonb)),
           '{phase}', to_jsonb(coalesce(string_agg(private.agreement_key_name(d, c), ', '), ''))),
           '{pct}', to_jsonb(round(coalesce(sum((sp->>c)::numeric), 0), 4)::text))
         from jsonb_array_elements_text(x->'phases' || case when i = lastp then extra else '[]'::jsonb end) c
         where sp ? c)
      else x end order by i)
      into pays from jsonb_array_elements(pays) with ordinality t(x, i);
    d := jsonb_set(d, '{pay}', coalesce(pays, '[]'::jsonb));
  end if;

  -- consultants: mirror the project's Budget (client pays = their fee + markup); architecture = total - consultants
  select coalesce(sum(round(c.fee * (1 + coalesce(c.markup_pct, 0) / 100), 2)), 0),
         coalesce(jsonb_agg(jsonb_build_object('id', c.id, 'label', case when coalesce(c.discipline, '') <> '' then c.discipline || ' (' || c.name || ')' else c.name end,
           'amount', round(c.fee * (1 + coalesce(c.markup_pct, 0) / 100), 2)::text, 'theirs', round(c.fee, 2)::text, 'markup', coalesce(c.markup_pct, 0)::text) order by c.created_at), '[]'::jsonb)
    into csum, items from public.project_consultants c where c.project_id = a.project_id;
  if jsonb_array_length(items) > 0 or coalesce((d->'cfee'->>'linked')::boolean, false) then
    d := jsonb_set(d, '{cfee}', jsonb_build_object('items', items, 'show', coalesce((d->'cfee'->>'show')::boolean, false), 'linked', true,
      'arch', round(total - csum, 2)::text));
  end if;

  if d is distinct from a.doc or a.total_fee is distinct from round(total, 2) then
    perform set_config('abaya.link', 'on', true);
    perform set_config('abaya.fee_apply', 'on', true);
    update public.agreements set doc = d, total_fee = round(total, 2), updated_at = now() where id = aid;
    perform set_config('abaya.link', prev_link, true);
    perform set_config('abaya.fee_apply', prev_fee, true);
  end if;
end $$;

-- consultants: a consultant's fee is carried inside its phase's fee (what the client pays for that phase), so changing it
-- shifts the architecture share within the phase; the phase fee and the total stay as set. The agreement's consultant lines refresh.
create or replace function private.link_consultant_fee() returns trigger
language plpgsql security definer set search_path = '' as $$
declare pid uuid := coalesce(new.project_id, old.project_id); aid uuid;
begin
  select id into aid from public.agreements where project_id = pid and status = 'draft' order by created_at desc limit 1;
  if aid is not null then perform private.rebuild_agreement_from_phases(aid); end if;
  return null;
end $$;
