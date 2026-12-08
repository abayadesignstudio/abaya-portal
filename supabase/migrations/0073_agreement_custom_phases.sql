-- Custom phases written in an agreement (doc.xph, e.g. ZDR) become custom (CU) phases on the project, with their
-- share of the fee by phase (doc.split key "x:<id>"). phases.agreement_key links the project phase to the agreement phase.
alter table public.phases add column if not exists agreement_key text;
create unique index if not exists phases_project_agreement_key on public.phases (project_id, agreement_key) where agreement_key is not null;

-- is a fee-by-phase key switched on in this agreement? (standard code in ph, or "x:<id>" in xph)
create or replace function private.split_key_on(d jsonb, k text) returns boolean language sql immutable set search_path = '' as $$
  select case when k like 'x:%' then exists (select 1 from jsonb_array_elements(case when jsonb_typeof(d->'xph') = 'array' then d->'xph' else '[]'::jsonb end) x
                                             where 'x:' || (x->>'id') = k and coalesce(x->>'on', 'false') = 'true')
              else k in ('CE','SD','DD','CD','BN','PM','CA') and coalesce(d->'ph'->k->>'on', 'false') = 'true' end $$;

create or replace function private.agreement_codes(d jsonb) returns text[] language sql immutable set search_path = '' as $$
  select coalesce(
    (select array_agg(e.key) from jsonb_each_text(case when jsonb_typeof(d->'split') = 'object' then d->'split' else '{}'::jsonb end) e
      where private.split_key_on(d, e.key)
        and coalesce(nullif(regexp_replace(e.value, '[^0-9.]', '', 'g'), '')::numeric, 0) > 0),
    (select array_agg(k.key) from jsonb_each(case when jsonb_typeof(d->'ph') = 'object' then d->'ph' else '{}'::jsonb end) k
      where coalesce(k.value->>'on', 'false') = 'true'),
    '{}'::text[]) $$;

create or replace function private.sync_phases_from_agreement() returns trigger
language plpgsql security definer set search_path = '' as $$
declare r record; n int; mapped int; t numeric := coalesce(new.total_fee, 0); ssum numeric := 0; held text[]; nm text; xid text;
begin
  if new.project_id is null or new.status <> 'draft' then return new; end if;
  held := private.locked_codes(new.project_id, new.id);

  if jsonb_typeof(new.doc->'split') = 'object' then
    select coalesce(sum(coalesce(nullif(regexp_replace(e.value, '[^0-9.]', '', 'g'), '')::numeric, 0)), 0) into ssum
      from jsonb_each_text(new.doc->'split') e where e.key not like 'x:%' and private.split_key_on(new.doc, e.key); -- the split applies once the standard phases are split
  end if;
  if ssum > 0 then
    for r in select e.key as c, coalesce(nullif(regexp_replace(e.value, '[^0-9.]', '', 'g'), '')::numeric, 0) as pct
             from jsonb_each_text(new.doc->'split') e where private.split_key_on(new.doc, e.key) loop
      continue when r.pct = 0 or r.c = any(held);
      if r.c like 'x:%' then
        -- custom phase: a CU phase named after it, linked by agreement_key
        xid := substr(r.c, 3);
        select coalesce(nullif(btrim(x->>'name'), ''), 'Custom Phase') into nm
          from jsonb_array_elements(new.doc->'xph') x where x->>'id' = xid limit 1;
        perform set_config('abaya.fee_apply', 'on', true);
        update public.phases set fee = round(t * r.pct / 100, 2), fee_pct = null, name = nm
          where project_id = new.project_id and agreement_key = xid
            and (fee is distinct from round(t * r.pct / 100, 2) or fee_pct is not null or name is distinct from nm);
        if not exists (select 1 from public.phases where project_id = new.project_id and agreement_key = xid) then
          insert into public.phases (project_id, code, name, fee, agreement_key) values (new.project_id, 'CU', nm, round(t * r.pct / 100, 2), xid);
        end if;
        perform set_config('abaya.fee_apply', '', true);
        continue;
      end if;
      update public.phases set fee = round(t * r.pct / 100, 2), fee_pct = null
        where project_id = new.project_id and code::text = r.c and (fee is distinct from round(t * r.pct / 100, 2) or fee_pct is not null);
      if not exists (select 1 from public.phases where project_id = new.project_id and code::text = r.c) then
        insert into public.phases (project_id, code, fee) values (new.project_id, r.c::public.phase_code, round(t * r.pct / 100, 2));
      end if;
    end loop;
    update public.phases set fee = 0, fee_pct = null
      where project_id = new.project_id and code::text in ('CE','SD','DD','CD','BN','PM','CA') and fee <> 0
        and not (code::text = any(held))
        and code::text not in (select e.key from jsonb_each_text(new.doc->'split') e
          where coalesce(nullif(regexp_replace(e.value, '[^0-9.]', '', 'g'), '')::numeric, 0) > 0 and private.split_key_on(new.doc, e.key));
    -- custom phases taken out of this agreement (or set to 0%) drop to $0
    perform set_config('abaya.fee_apply', 'on', true);
    update public.phases set fee = 0, fee_pct = null
      where project_id = new.project_id and agreement_key is not null and fee <> 0
        and not (('x:' || agreement_key) = any(held))
        and ('x:' || agreement_key) not in (select e.key from jsonb_each_text(new.doc->'split') e
          where coalesce(nullif(regexp_replace(e.value, '[^0-9.]', '', 'g'), '')::numeric, 0) > 0 and private.split_key_on(new.doc, e.key));
    perform set_config('abaya.fee_apply', '', true);
    return new;
  end if;

  if private.fee_locked(new.project_id) then return new; end if;
  select count(*), count(private.phase_code_of(x->>'phase')) into n, mapped from jsonb_array_elements(coalesce(new.doc->'pay', '[]'::jsonb)) x;
  if n = 0 or mapped < n then
    update public.phases set fee = round(t * fee_pct / 100, 2)
      where project_id = new.project_id and fee_pct is not null and fee is distinct from round(t * fee_pct / 100, 2);
    return new;
  end if;
  for r in select private.phase_code_of(x->>'phase') as c,
                  sum(coalesce(nullif(regexp_replace(coalesce(x->>'pct', ''), '[^0-9.]', '', 'g'), '')::numeric, 0)) as pct
           from jsonb_array_elements(new.doc->'pay') x group by 1 loop
    update public.phases set fee = round(t * r.pct / 100, 2), fee_pct = null
      where project_id = new.project_id and code::text = r.c and (fee is distinct from round(t * r.pct / 100, 2) or fee_pct is not null);
    if not exists (select 1 from public.phases where project_id = new.project_id and code::text = r.c) then
      insert into public.phases (project_id, code, fee) values (new.project_id, r.c::public.phase_code, round(t * r.pct / 100, 2));
    end if;
  end loop;
  update public.phases set fee = 0, fee_pct = null
    where project_id = new.project_id and code::text in ('CE','SD','DD','CD','BN','PM','CA') and fee <> 0
      and code::text not in (select private.phase_code_of(x->>'phase') from jsonb_array_elements(new.doc->'pay') x);
  return new;
end $$;

-- publish: the agreement's phases on the project include its custom phases
create or replace function public.publish_agreement(p_id uuid, p_sections integer[], p_logo text, p_notify boolean default true)
returns text language plpgsql security definer set search_path to 'public' as $$
declare a public.agreements; h text; pt numeric; mine text[]; clash text[];
begin
  if not private.is_staff() then raise exception 'Staff only'; end if;
  select * into a from agreements where id = p_id for update;
  if a.id is null then raise exception 'Agreement not found'; end if;
  if a.status <> 'draft' then raise exception 'Only a draft can be published'; end if;
  if a.client_id is null then raise exception 'Link the agreement to a project and client first'; end if;
  if a.project_id is not null then
    mine := private.agreement_codes(a.doc);
    clash := array(select unnest(mine) intersect select unnest(private.locked_codes(a.project_id, a.id)));
    if cardinality(clash) > 0 then
      raise exception '% already in another published or signed agreement on this project. Leave % out of this one.', array_to_string(clash, ', '), case when cardinality(clash) = 1 then 'it' else 'them' end;
    end if;
    pt := (select coalesce(sum(fee), 0) from phases where project_id = a.project_id
             and ((agreement_key is null and name is null and code::text = any(mine)) or ('x:' || agreement_key) = any(mine)));
    if not private.fee_locked(a.project_id) and coalesce(jsonb_typeof(a.doc->'split'), '') <> 'object' then
      pt := private.phase_fee_total(a.project_id);
    end if;
    if abs(pt - coalesce(a.total_fee, 0)) >= 0.05 then
      raise exception 'This agreement''s phases add up to $% on the project but its fee is $%. Fix the fee by phase (or the project''s phases) before publishing.',
        to_char(pt, 'FM999,999,990.00'), to_char(coalesce(a.total_fee, 0), 'FM999,999,990.00');
    end if;
  end if;
  h := encode(sha256(convert_to(a.doc::text, 'UTF8')), 'hex');
  update agreements set status = 'sent', sent_at = now(), doc_hash = h, initial_sections = coalesce(p_sections, '{}'),
    published_logo = nullif(p_logo, '') where id = p_id;
  if a.project_id is not null and p_notify then
    insert into updates (project_id, author, kind, title, body, visible_to_client, notify)
    values (a.project_id, auth.uid(), 'memo', 'Your agreement is ready to sign',
      'Please review the agreement in your portal, initial each section and sign it there.', true, 'now');
  end if;
  return h;
end $$;
