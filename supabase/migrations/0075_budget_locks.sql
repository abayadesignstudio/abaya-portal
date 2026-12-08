-- 1. Signed contract = locked budget. With a signed agreement and no new draft agreement on the project, a phase's fee
--    can't be added, changed or removed except through a fee change the client signs (sign_fee_change sets abaya.fee_apply).
--    Additional-service lines keep their own approval flow. $0 phases and dates/status stay editable.
create or replace function private.guard_locked_fees() returns trigger
language plpgsql set search_path = '' as $$
declare pid uuid := coalesce(new.project_id, old.project_id); c text := coalesce(new.code, old.code)::text; held boolean;
  r public.phases := case when tg_op = 'DELETE' then old else new end;
begin
  if coalesce(current_setting('abaya.fee_apply', true), '') = 'on' or not private.fee_locked(pid) then return coalesce(new, old); end if;
  if tg_op = 'INSERT' and coalesce(new.fee, 0) = 0 then return new; end if;
  if tg_op = 'DELETE' and coalesce(old.fee, 0) = 0 then return old; end if;
  if tg_op = 'UPDATE' and new.fee is not distinct from old.fee and new.fee_pct is not distinct from old.fee_pct
     and new.billing is not distinct from old.billing and new.project_id = old.project_id then return new; end if;
  -- signed and nothing new in draft: the whole budget is the contract
  if private.contract_signed(pid) and r.code <> 'AS' and r.service_id is null
     and not exists (select 1 from public.agreements where project_id = pid and status = 'draft') then
    raise exception 'The agreement is signed, so the budget is locked. Use “Change fee” on the project to send the client a fee change to sign.';
  end if;
  held := c = any(private.locked_codes(pid)) or c not in ('CE','SD','DD','CD','BN','PM','CA');
  if not held then return coalesce(new, old); end if;
  if c = any(private.locked_codes(pid, null, true)) or (c not in ('CE','SD','DD','CD','BN','PM','CA') and private.contract_signed(pid)) then
    raise exception 'This phase''s fee is locked by a signed agreement. Use “Change fee” on the project to send the client a fee change to sign.';
  end if;
  raise exception 'This phase is in an agreement that is out for the client''s signature, so its fee is locked. Unpublish it to change it.';
end $$;

-- 2. Consultants stay editable after signing (internal: their fee and our markup). On a signed project with no new draft
--    agreement, a consultant change doesn't move any phase fee, so the client's price stays as signed.
drop trigger if exists consultants_fee_lock on public.project_consultants;

-- 3. "Lock total" on an agreement: Budget changes re-share the fixed total instead of changing it.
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
  -- total locked on the agreement: the phases share that fixed total (any unallocated part shows in 6.2)
  if coalesce((d->>'lockTotal')::boolean, false) and coalesce(a.total_fee, 0) > 0 then total := a.total_fee; end if;
  if total > 0 then
    with ph as (
      select case when p.code = 'CU' then 'x:' || p.agreement_key else p.code::text end as k, p.fee
      from public.phases p
      where p.project_id = a.project_id and p.code <> 'AS' and p.service_id is null and p.parent_phase_id is null
        and (p.code <> 'CU' or p.agreement_key is not null)
    ), mine as (select k, sum(fee) as fee from ph where not (k = any(held)) and private.split_key_on(d, k) group by k)
    select jsonb_object_agg(k, to_jsonb(round(fee / total * 100, 6)::text)) into sp from mine;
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
    -- percentage phases show their share of the new total (their dollars don't change)
    update public.phases p set fee_pct = round((sp->>(case when p.code = 'CU' then 'x:' || p.agreement_key else p.code::text end))::numeric, 3)
      where p.project_id = a.project_id and p.fee_pct is not null
        and sp ? (case when p.code = 'CU' then 'x:' || p.agreement_key else p.code::text end)
        and p.fee_pct is distinct from round((sp->>(case when p.code = 'CU' then 'x:' || p.agreement_key else p.code::text end))::numeric, 3)
        and not ((case when p.code = 'CU' then 'x:' || p.agreement_key else p.code::text end) = any(held));
    perform set_config('abaya.link', prev_link, true);
    perform set_config('abaya.fee_apply', prev_fee, true);
  end if;
end $$;
