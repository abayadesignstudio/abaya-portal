-- Two-way link between a project's phases and its open (draft) agreement.
--   Project -> agreement: adding a phase on the Budget switches it on in 2.11 (custom phases are added to the agreement);
--     deleting it switches it off; renaming a custom phase renames it; any fee change re-derives the agreement's total
--     (= sum of its phases) and fee by phase (split), the payment percentages and the consultants' share.
--   Agreement -> project: the existing split sync (fee by phase -> phase fees, custom phases -> CU phases); an agreement
--     without a split adopts the project's phases (when they carry fees) so both sides share one set of numbers.
-- A transaction-local flag (abaya.link) stops each side re-triggering the other. Phases held by published or signed
-- agreements are never touched. Additional-service phases (AS / service lines) are not agreement phases.

create or replace function private.link_on() returns boolean language sql stable set search_path = '' as $$
  select coalesce(current_setting('abaya.link', true), '') = 'on' $$;

create or replace function private.std_phase_name(k text) returns text language sql immutable set search_path = '' as $$
  select case k when 'CE' then 'Conceptual / Exploratory' when 'SD' then 'Schematic Design' when 'DD' then 'Design Development'
    when 'CD' then 'Construction Documents' when 'BN' then 'Bidding & Negotiation' when 'PM' then 'Permitting'
    when 'CA' then 'Construction Administration' else k end $$;

-- name of a fee-by-phase key in an agreement ("SD" or "x:<id>")
create or replace function private.agreement_key_name(d jsonb, k text) returns text language sql immutable set search_path = '' as $$
  select case when k like 'x:%' then coalesce((select nullif(btrim(x->>'name'), '') from jsonb_array_elements(
      case when jsonb_typeof(d->'xph') = 'array' then d->'xph' else '[]'::jsonb end) x where 'x:' || (x->>'id') = k limit 1), 'Custom Phase')
    else coalesce(nullif(btrim(d->'ph'->k->>'name'), ''), private.std_phase_name(k)) end $$;

-- Re-derive an agreement's money from its project's phases: total, fee by phase, payment percentages, consultants.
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

-- Project -> agreement
create or replace function private.link_phase_to_agreement() returns trigger
language plpgsql security definer set search_path = '' as $$
declare r public.phases; pid uuid; aid uuid; d jsonb; d0 jsonb; held text[]; k text; xid text; nm text; ab text; aft text; i int;
begin
  if private.link_on() then return null; end if;
  r := case when tg_op = 'DELETE' then old else new end;
  if r.code = 'AS' or r.service_id is not null or r.parent_phase_id is not null then return null; end if;
  if tg_op = 'UPDATE' and new.fee is not distinct from old.fee and new.name is not distinct from old.name
     and new.code = old.code and new.agreement_key is not distinct from old.agreement_key then return null; end if;
  pid := r.project_id;
  select id, doc into aid, d from public.agreements where project_id = pid and status = 'draft' order by created_at desc limit 1;
  if aid is null then return null; end if;
  d0 := d; held := private.locked_codes(pid, aid);

  if r.code = 'CU' then
    xid := r.agreement_key; nm := coalesce(nullif(btrim(r.name), ''), 'Custom Phase');
    if xid is null and tg_op <> 'DELETE' then
      -- link to the agreement's custom phase of the same name or abbreviation that has no project phase yet, else add one
      select x->>'id' into xid from jsonb_array_elements(case when jsonb_typeof(d->'xph') = 'array' then d->'xph' else '[]'::jsonb end) x
        where (lower(btrim(x->>'name')) = lower(nm) or lower(btrim(x->>'ab')) = lower(nm))
          and not exists (select 1 from public.phases q where q.project_id = pid and q.agreement_key = x->>'id')
        limit 1;
      if xid is null then
        xid := substr(md5(random()::text || clock_timestamp()::text), 1, 7);
        ab := upper(left(regexp_replace(nm, '[^A-Za-z ]', '', 'g'), 4));
        if nm ~ ' ' then ab := upper(array_to_string(array(select left(w, 1) from regexp_split_to_table(regexp_replace(nm, '[^A-Za-z ]', '', 'g'), '\s+') w where w <> ''), '')); end if;
        -- place it after the standard phase just before it on the Budget
        select q.code::text into aft from public.phases q where q.project_id = pid and q.code::text in ('CE','SD','DD','CD','BN','PM','CA')
          and coalesce(q.sort, 0) <= coalesce(r.sort, 2147483647) and q.id <> r.id order by q.sort desc nulls last limit 1;
        d := jsonb_set(d, '{xph}', (case when jsonb_typeof(d->'xph') = 'array' then d->'xph' else '[]'::jsonb end) || jsonb_build_array(jsonb_build_object(
          'id', xid, 'ab', left(ab, 5), 'name', nm, 'after', coalesce(aft, ''), 'on', true, 'meet', 0, 'rev', 0, 'scope', '', 'deliv', '', 'note', '')));
      end if;
      perform set_config('abaya.link', 'on', true);
      update public.phases set agreement_key = xid where id = r.id;
      perform set_config('abaya.link', '', true); -- this trigger only runs when the flag was off
    end if;
    if xid is null then return null; end if;
    k := 'x:' || xid;
    if k = any(held) then return null; end if;
    select i0 - 1 into i from jsonb_array_elements(d->'xph') with ordinality t(x, i0) where x->>'id' = xid limit 1;
    if i is not null then
      d := jsonb_set(d, array['xph', i::text, 'on'], to_jsonb(tg_op <> 'DELETE'));
      if tg_op <> 'DELETE' then d := jsonb_set(d, array['xph', i::text, 'name'], to_jsonb(nm)); end if;
    end if;
  else
    k := r.code::text;
    if k = any(held) then return null; end if;
    if tg_op = 'INSERT' or tg_op = 'DELETE' then
      if d->'ph'->k is null then
        d := jsonb_set(d, array['ph', k], jsonb_build_object('on', tg_op = 'INSERT', 'meet', 0, 'rev', 0, 'scope', '', 'deliv', ''));
      else
        d := jsonb_set(d, array['ph', k, 'on'], to_jsonb(tg_op = 'INSERT'));
      end if;
    end if;
  end if;

  if d is distinct from d0 then
    perform set_config('abaya.link', 'on', true);
    update public.agreements set doc = d, updated_at = now() where id = aid;
    perform set_config('abaya.link', '', true);
  end if;
  perform private.rebuild_agreement_from_phases(aid);
  return null;
end $$;

drop trigger if exists zz_phases_link_agreement on public.phases;
create trigger zz_phases_link_agreement after insert or update or delete on public.phases
  for each row execute function private.link_phase_to_agreement();

-- Agreement -> project: the split sync, guarded by the link flag; an agreement without a split adopts the project's phases.
create or replace function private.apply_agreement_to_phases(new public.agreements) returns void
language plpgsql security definer set search_path = '' as $$
declare r record; n int; mapped int; t numeric := coalesce(new.total_fee, 0); ssum numeric := 0; held text[]; nm text; xid text; psum numeric;
  prev_fee text := coalesce(current_setting('abaya.fee_apply', true), '');
begin
  held := private.locked_codes(new.project_id, new.id);
  if jsonb_typeof(new.doc->'split') = 'object' then
    select coalesce(sum(coalesce(nullif(regexp_replace(e.value, '[^0-9.]', '', 'g'), '')::numeric, 0)), 0) into ssum
      from jsonb_each_text(new.doc->'split') e where e.key not like 'x:%' and private.split_key_on(new.doc, e.key);
  end if;

  if ssum = 0 then
    -- no split yet: percentage phases follow the total, phases switched on in 2.11 exist on the project,
    -- then (if the project's phases carry fees) the agreement adopts them as its fee by phase
    if not private.fee_locked(new.project_id) then
      update public.phases set fee = round(t * fee_pct / 100, 2)
        where project_id = new.project_id and fee_pct is not null and fee is distinct from round(t * fee_pct / 100, 2);
    end if;
    for r in select e.key as c from jsonb_each(case when jsonb_typeof(new.doc->'ph') = 'object' then new.doc->'ph' else '{}'::jsonb end) e
             where e.key in ('CE','SD','DD','CD','BN','PM','CA') and coalesce(e.value->>'on', 'false') = 'true' loop
      continue when r.c = any(held);
      if not exists (select 1 from public.phases where project_id = new.project_id and code::text = r.c and service_id is null) then
        insert into public.phases (project_id, code, fee) values (new.project_id, r.c::public.phase_code, 0);
      end if;
    end loop;
    for r in select x->>'id' as id, coalesce(nullif(btrim(x->>'name'), ''), 'Custom Phase') as nm, x->>'ab' as ab
             from jsonb_array_elements(case when jsonb_typeof(new.doc->'xph') = 'array' then new.doc->'xph' else '[]'::jsonb end) x
             where coalesce(x->>'on', 'false') = 'true' and coalesce(x->>'id', '') <> '' loop
      continue when ('x:' || r.id) = any(held);
      -- an unlinked custom phase of the same name/abbreviation on the Budget is the same phase
      update public.phases set agreement_key = r.id
        where id = (select q.id from public.phases q where q.project_id = new.project_id and q.code = 'CU' and q.agreement_key is null
                      and (lower(btrim(q.name)) = lower(btrim(r.nm)) or lower(btrim(q.name)) = lower(btrim(coalesce(r.ab, '')))) limit 1);
      update public.phases set name = r.nm where project_id = new.project_id and agreement_key = r.id and name is distinct from r.nm;
      if not exists (select 1 from public.phases where project_id = new.project_id and agreement_key = r.id) then
        insert into public.phases (project_id, code, name, fee, agreement_key) values (new.project_id, 'CU', r.nm, 0, r.id);
      end if;
    end loop;
    select coalesce(sum(fee), 0) into psum from public.phases where project_id = new.project_id and code <> 'AS' and service_id is null;
    if psum > 0 then perform private.rebuild_agreement_from_phases(new.id); end if;
    return;
  end if;

  for r in select e.key as c, coalesce(nullif(regexp_replace(e.value, '[^0-9.]', '', 'g'), '')::numeric, 0) as pct
           from jsonb_each_text(new.doc->'split') e where private.split_key_on(new.doc, e.key) loop
    continue when r.c = any(held);
    if r.c like 'x:%' then
      xid := substr(r.c, 3);
      select coalesce(nullif(btrim(x->>'name'), ''), 'Custom Phase') into nm from jsonb_array_elements(new.doc->'xph') x where x->>'id' = xid limit 1;
      perform set_config('abaya.fee_apply', 'on', true);
      update public.phases set fee = round(t * r.pct / 100, 2), fee_pct = case when fee_pct is null then null else round(r.pct, 3) end, name = nm
        where project_id = new.project_id and agreement_key = xid
          and (fee is distinct from round(t * r.pct / 100, 2) or name is distinct from nm or (fee_pct is not null and fee_pct <> round(r.pct, 3)));
      if not exists (select 1 from public.phases where project_id = new.project_id and agreement_key = xid) then
        insert into public.phases (project_id, code, name, fee, agreement_key) values (new.project_id, 'CU', nm, round(t * r.pct / 100, 2), xid);
      end if;
      perform set_config('abaya.fee_apply', prev_fee, true);
      continue;
    end if;
    update public.phases set fee = round(t * r.pct / 100, 2), fee_pct = case when fee_pct is null then null else round(r.pct, 3) end
      where project_id = new.project_id and code::text = r.c and service_id is null
        and (fee is distinct from round(t * r.pct / 100, 2) or (fee_pct is not null and fee_pct <> round(r.pct, 3)));
    if not exists (select 1 from public.phases where project_id = new.project_id and code::text = r.c and service_id is null) then
      insert into public.phases (project_id, code, fee) values (new.project_id, r.c::public.phase_code, round(t * r.pct / 100, 2));
    end if;
  end loop;
  -- cents left over from rounding go on the largest phase, so the phases always add up to the total exactly
  perform set_config('abaya.fee_apply', 'on', true);
  update public.phases p set fee = p.fee + (t - (select coalesce(sum(q.fee), 0) from public.phases q where q.project_id = new.project_id and q.code <> 'AS'
        and q.service_id is null and q.parent_phase_id is null and (q.code <> 'CU' or q.agreement_key is not null)
        and not ((case when q.code = 'CU' then 'x:' || q.agreement_key else q.code::text end) = any(held))
        and private.split_key_on(new.doc, case when q.code = 'CU' then 'x:' || q.agreement_key else q.code::text end)
        and coalesce(nullif(regexp_replace(coalesce(new.doc->'split'->>(case when q.code = 'CU' then 'x:' || q.agreement_key else q.code::text end), ''), '[^0-9.]', '', 'g'), '')::numeric, 0) > 0))
    where p.id = (select q.id from public.phases q where q.project_id = new.project_id and q.code <> 'AS' and q.service_id is null and q.parent_phase_id is null
        and (q.code <> 'CU' or q.agreement_key is not null)
        and not ((case when q.code = 'CU' then 'x:' || q.agreement_key else q.code::text end) = any(held))
        and private.split_key_on(new.doc, case when q.code = 'CU' then 'x:' || q.agreement_key else q.code::text end)
        and coalesce(nullif(regexp_replace(coalesce(new.doc->'split'->>(case when q.code = 'CU' then 'x:' || q.agreement_key else q.code::text end), ''), '[^0-9.]', '', 'g'), '')::numeric, 0) > 0
        order by q.fee desc limit 1)
      and abs(t - (select coalesce(sum(q.fee), 0) from public.phases q where q.project_id = new.project_id and q.code <> 'AS'
        and q.service_id is null and q.parent_phase_id is null and (q.code <> 'CU' or q.agreement_key is not null)
        and not ((case when q.code = 'CU' then 'x:' || q.agreement_key else q.code::text end) = any(held))
        and private.split_key_on(new.doc, case when q.code = 'CU' then 'x:' || q.agreement_key else q.code::text end)
        and coalesce(nullif(regexp_replace(coalesce(new.doc->'split'->>(case when q.code = 'CU' then 'x:' || q.agreement_key else q.code::text end), ''), '[^0-9.]', '', 'g'), '')::numeric, 0) > 0)) between 0.005 and 0.10;
  perform set_config('abaya.fee_apply', prev_fee, true);
  -- phases not in this agreement's fee (switched off, or 0%) drop to $0; they stay on the project so logged time isn't lost
  update public.phases set fee = 0, fee_pct = case when fee_pct is null then null else 0 end
    where project_id = new.project_id and code::text in ('CE','SD','DD','CD','BN','PM','CA') and service_id is null and fee <> 0
      and not (code::text = any(held))
      and code::text not in (select e.key from jsonb_each_text(new.doc->'split') e
        where coalesce(nullif(regexp_replace(e.value, '[^0-9.]', '', 'g'), '')::numeric, 0) > 0 and private.split_key_on(new.doc, e.key));
  perform set_config('abaya.fee_apply', 'on', true);
  update public.phases set fee = 0, fee_pct = case when fee_pct is null then null else 0 end
    where project_id = new.project_id and agreement_key is not null and fee <> 0
      and not (('x:' || agreement_key) = any(held))
      and ('x:' || agreement_key) not in (select e.key from jsonb_each_text(new.doc->'split') e
        where coalesce(nullif(regexp_replace(e.value, '[^0-9.]', '', 'g'), '')::numeric, 0) > 0 and private.split_key_on(new.doc, e.key));
  perform set_config('abaya.fee_apply', prev_fee, true);
end $$;

create or replace function private.sync_phases_from_agreement() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if private.link_on() or new.project_id is null or new.status <> 'draft' then return new; end if;
  perform set_config('abaya.link', 'on', true);
  perform private.apply_agreement_to_phases(new);
  perform set_config('abaya.link', '', true);
  return new;
end $$;

-- Consultants on the Budget -> the phase they're assigned to carries their client-pays fee, so the agreement total follows
create or replace function private.link_consultant_fee() returns trigger
language plpgsql security definer set search_path = '' as $$
declare pid uuid := coalesce(new.project_id, old.project_id); aid uuid; held text[];
  oldamt numeric := case when tg_op = 'INSERT' then 0 else round(old.fee * (1 + coalesce(old.markup_pct, 0) / 100), 2) end;
  newamt numeric := case when tg_op = 'DELETE' then 0 else round(new.fee * (1 + coalesce(new.markup_pct, 0) / 100), 2) end;
  oph uuid := case when tg_op = 'INSERT' then null else old.phase_id end;
  nph uuid := case when tg_op = 'DELETE' then null else new.phase_id end;
  fallback uuid;
begin
  select id into aid from public.agreements where project_id = pid and status = 'draft' order by created_at desc limit 1;
  if aid is null then return null; end if;
  held := private.locked_codes(pid, aid);
  select id into fallback from public.phases where project_id = pid and code = 'CD' and service_id is null limit 1;
  oph := coalesce(oph, fallback); nph := coalesce(nph, fallback);
  perform set_config('abaya.fee_apply', 'on', true);
  if oph is not null and oldamt <> 0 then
    update public.phases set fee = greatest(fee - oldamt, 0) where id = oph and not ((case when code = 'CU' then 'x:' || agreement_key else code::text end) = any(held));
  end if;
  if nph is not null and newamt <> 0 then
    update public.phases set fee = fee + newamt where id = nph and not ((case when code = 'CU' then 'x:' || agreement_key else code::text end) = any(held));
  end if;
  perform set_config('abaya.fee_apply', '', true);
  perform private.rebuild_agreement_from_phases(aid);
  return null;
end $$;

drop trigger if exists zz_consultants_link_fee on public.project_consultants;
create trigger zz_consultants_link_fee after insert or update of fee, markup_pct, phase_id or delete on public.project_consultants
  for each row execute function private.link_consultant_fee();
