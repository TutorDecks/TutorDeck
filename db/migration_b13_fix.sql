-- B13-FIX (bundle 13 round 1; findings of the bundle-12 test, T59). One migration, LAST link of the chain (after family_tools). Functions, one trigger and one clean-up UPDATE; no table, column or policy.
--   1. A student's DEPOSIT draft is now cancelled together with the lesson draft when the student's family changes (move, split, merge, split back); the run and the Deposits tab offer it again
--      under the new family. New guard: a lesson or deposit invoice can't be ISSUED to a family without students / without that student (credit notes, late fees and opening invoices may).
--   2/10. The request cards carry slot_weekday (the day the weekly slot has NOW). 3/5. (screens + server only.) 4. wa_connection_get: the ids, the webhook key and the "ends ..." hints go to the OWNER only.
--   5. the send log shows the fake message id of a test send. 6. test sends count towards the daily / hourly caps (wa_claim, wa_status).
--   7/8. family cards count the merged-in families' unpaid invoices and show the free credit; the Families list shows merged-away families; Split back is offered only while possible; the merge preview names the billing contacts.
--   9. Statements: a paid invoice is not offered under "Which family paid?". 12. a weekly-slot change / stop says which lessons stay.
-- Every replaced function carries the CUMULATIVE version of the one before (read from the newest migration that defines it); undo hands those back. Safe to run twice.

create or replace function public.family_stale_drafts(p_org uuid, p_hhs uuid[], p_students uuid[]) returns setof uuid
language sql stable security definer set search_path = public as $$
-- B13-FIX: the refundable DEPOSIT draft of a student is stale too when the student's family changes
  select i.id from centre_invoices i
   where i.org_id = p_org and i.kind in ('lesson', 'deposit') and i.status = 'draft' and (i.household_id = any(p_hhs) or i.student_id = any(p_students))
$$;

-- why a merge can no longer be split back (null = it still can). The same rules as family_merge_undo, so the screen can hide the button instead of refusing afterwards.
create or replace function public.family_merge_undo_blocked(p_org uuid, p_event uuid) returns text
language plpgsql stable security definer set search_path = public as $$
-- B13-FIX
declare e family_events; b households;
begin
  select * into e from family_events x where x.id = p_event and x.org_id = p_org and x.kind = 'merge';
  if e.id is null then return 'not found'; end if;
  if exists (select 1 from family_events u where u.org_id = p_org and u.reverses_id = e.id) then return 'already split back'; end if;
  select * into b from households x where x.id = e.other_household_id and x.org_id = p_org;
  if b.id is null or b.merged_into is distinct from e.household_id then return 'not found'; end if;
  if exists (select 1 from centre_invoices i where i.org_id = p_org and i.household_id = e.household_id and i.created_at > e.created_at)
     or exists (select 1 from centre_payments p where p.org_id = p_org and p.household_id = e.household_id and p.created_at > e.created_at)
     or exists (select 1 from centre_family_credit c where c.org_id = p_org and c.household_id = e.household_id and c.created_at > e.created_at and c.kind <> 'family_transfer')
     or exists (select 1 from family_events x where x.org_id = p_org and x.id <> e.id and x.created_at > e.created_at
                  and (x.household_id in (e.household_id, e.other_household_id) or x.other_household_id in (e.household_id, e.other_household_id))) then
    return 'the merged family was invoiced, paid or changed after the merge';
  end if;
  if (select count(*) from students s where s.org_id = p_org and s.household_id = e.household_id and s.id = any(e.student_ids)) <> cardinality(e.student_ids)
     or (select count(*) from guardians g where g.org_id = p_org and g.household_id = e.household_id and g.id = any(e.guardian_ids)) <> cardinality(e.guardian_ids) then
    return 'some of those students or guardians are no longer in the merged family';
  end if;
  return null;
end $$;

create or replace function public.family_card(p_org uuid, p_hh uuid) returns jsonb
language plpgsql stable security definer set search_path = public as $$
-- B13-FIX: unpaid invoices include the merged-in families; the credit reserved by an approved refund is shown apart from the free credit; drafts include deposits
declare h households; res jsonb; grp uuid[];
begin
  select * into h from households x where x.id = p_hh and x.org_id = p_org;
  if h.id is null then return null; end if;
  select array_agg(x.id) into grp from households x where x.org_id = p_org and (x.id = p_hh or x.merged_into = p_hh);
  select jsonb_build_object(
    'id', h.id, 'name', h.name, 'merged_into', h.merged_into,
    'students', coalesce((select jsonb_agg(jsonb_build_object('id', s.id, 'name', s.name, 'ended', s.end_date is not null and s.end_date < (now() at time zone o.timezone)::date) order by lower(s.name), s.id)
                            from students s where s.org_id = p_org and s.household_id = p_hh), '[]'::jsonb),
    'guardians', (select count(*) from guardians g where g.org_id = p_org and g.household_id = p_hh),
    'billing_contacts', (select count(*) from guardians g where g.org_id = p_org and g.household_id = p_hh and g.billing_contact),
    'open_invoices', (select count(*) from centre_invoices i, lateral centre_balance_rows(p_org, array[i.id]) b
                       where i.org_id = p_org and i.household_id = any(grp) and i.status = 'issued' and i.kind <> 'credit_note' and b.balance_cents > 0),
    'lesson_drafts', (select count(*) from centre_invoices i where i.org_id = p_org and i.household_id = p_hh and i.kind in ('lesson', 'deposit') and i.status = 'draft'),
    'credit_cents', centre_credit_balance(p_org, p_hh), 'credit_reserved_cents', centre_credit_reserved(p_org, p_hh),
    'credit_free_cents', greatest(centre_credit_balance(p_org, p_hh) - centre_credit_reserved(p_org, p_hh), 0),
    'deposits_held_cents', coalesce((select sum(greatest(centre_deposit_held_cents(p_org, d.student_id), 0)) from centre_deposits d where d.org_id = p_org and d.household_id = any(grp)), 0))
    into res from organisations o where o.id = p_org;
  return res;
end $$;

create or replace function public.family_impacts(p_org uuid, p_hhs uuid[], p_students uuid[]) returns jsonb
language plpgsql stable security definer set search_path = public as $$
-- B13-FIX: deposit drafts are counted in drafts_to_void, not in other_drafts_left
begin
  return jsonb_build_object(
    'drafts_to_void', (select count(*) from family_stale_drafts(p_org, p_hhs, p_students)),
    'issued_invoices_stay', (select count(*) from centre_invoices i where i.org_id = p_org and i.status = 'issued' and i.kind <> 'credit_note'
                               and (i.household_id = any(p_hhs) or i.student_id = any(p_students))
                               and (p_students is null or cardinality(p_students) = 0 or i.student_id = any(p_students)
                                    or exists (select 1 from centre_invoice_lines l where l.org_id = p_org and l.invoice_id = i.id and l.student_id = any(p_students)))),
    'deposits_stay_cents', coalesce((select sum(greatest(centre_deposit_held_cents(p_org, d.student_id), 0)) from centre_deposits d
                                      where d.org_id = p_org and d.student_id = any(p_students)), 0),
    'other_drafts_left', (select count(*) from centre_invoices i where i.org_id = p_org and i.status = 'draft' and i.kind not in ('lesson', 'deposit')
                            and (i.household_id = any(p_hhs) or i.student_id = any(p_students))));
end $$;

create or replace function public.family_list(p_org uuid, p_q text default null, p_page int default 1, p_size int default 25) returns jsonb
language plpgsql stable security definer set search_path = public as $$
-- B13-FIX: a family that was merged into another is listed too (merged_into / merged_into_name), read only
declare today date := staff_students_gate(p_org); q text := nullif(btrim(coalesce(p_q, '')), ''); pat text; dig text; pg int; sz int; res jsonb;
begin
  if q is not null and length(q) > 100 then raise exception 'BAD_SEARCH: search for at most 100 characters' using errcode = 'P0001'; end if;
  sz := least(greatest(coalesce(p_size, 25), 1), 100); pg := greatest(coalesce(p_page, 1), 1);
  if q is not null then
    pat := '%' || replace(replace(replace(q, '\', '\\'), '%', '\%'), '_', '\_') || '%';
    dig := nullif(regexp_replace(q, '\D', '', 'g'), '');
    if q !~ '^[0-9+()\s-]+$' or length(coalesce(dig, '')) < 3 then dig := null; else dig := org_phone_key(q); end if;     -- "+65 9123 4567" finds "9123 4567" (the country code is ignored, as in the hints)
  end if;
  with hinted as (select unnest(hids) as hid from family_hint_rows(p_org)),
  matched as (
    select h.id, h.name, h.merged_into from households h
     where h.org_id = p_org and (h.merged_into is not null or exists (select 1 from students s0 where s0.org_id = p_org and s0.household_id = h.id))
       and (q is null or h.name ilike pat
            or exists (select 1 from students s where s.org_id = p_org and s.household_id = h.id and (s.name ilike pat or s.level ilike pat))
            or exists (select 1 from guardians g where g.org_id = p_org and g.household_id = h.id
                         and (g.name ilike pat or g.email ilike pat or g.phone ilike pat
                              or (dig is not null and coalesce(org_phone_key(g.phone), '') like '%' || dig || '%'))))),
  page as (select * from matched order by lower(name), id limit sz offset (pg - 1) * sz)
  select jsonb_build_object('org_id', p_org, 'today', today, 'page', pg, 'size', sz, 'total', (select count(*) from matched),
    'hints', (select count(*) from family_hint_rows(p_org)),
    'rows', coalesce((select jsonb_agg(jsonb_build_object('id', p.id, 'name', p.name, 'merged_into', p.merged_into, 'merged_into_name', (select x.name from households x where x.id = p.merged_into and x.org_id = p_org),
        'students', (select coalesce(jsonb_agg(jsonb_build_object('id', s.id, 'name', s.name) order by lower(s.name), s.id), '[]'::jsonb) from students s where s.org_id = p_org and s.household_id = p.id),
        'guardian_name', (select g.name from guardians g where g.org_id = p_org and g.household_id = p.id order by g.created_at, g.id limit 1),
        'guardian_phone', (select g.phone from guardians g where g.org_id = p_org and g.household_id = p.id order by g.created_at, g.id limit 1),
        'guardians', (select count(*) from guardians g where g.org_id = p_org and g.household_id = p.id),
        'possibly_same', exists (select 1 from hinted x where x.hid = p.id)) order by lower(p.name), p.id) from page p), '[]'::jsonb))
    into res;
  return res;
end $$;

create or replace function public.family_get(p_org uuid, p_household uuid) returns jsonb
language plpgsql stable security definer set search_path = public as $$
-- B13-FIX: Split back is only offered while it is still possible
declare today date := staff_students_gate(p_org); h households;
begin
  h := family_must_exist(p_org, p_household, true);
  return jsonb_build_object('today', today, 'family', family_card(p_org, p_household),
    'guardians', coalesce((select jsonb_agg(jsonb_build_object('id', g.id, 'name', g.name, 'relation', g.relation, 'phone', g.phone, 'email', g.email, 'billing_contact', g.billing_contact)
                                              order by g.created_at, g.id) from guardians g where g.org_id = p_org and g.household_id = p_household), '[]'::jsonb),
    'absorbed', coalesce((select jsonb_agg(jsonb_build_object('id', x.id, 'name', x.name) order by x.name) from households x where x.org_id = p_org and x.merged_into = p_household), '[]'::jsonb),
    'hint', exists (select 1 from family_hint_rows(p_org) r where p_household = any(r.hids)),
    'history', coalesce((select jsonb_agg(jsonb_build_object('id', e.id, 'kind', e.kind, 'at', e.created_at, 'reason', e.reason, 'students', cardinality(e.student_ids),
                           'guardians', cardinality(e.guardian_ids), 'cents', e.cents, 'reverses_id', e.reverses_id, 'household_id', e.household_id, 'other_household_id', e.other_household_id,
                           'undone', exists (select 1 from family_events u where u.org_id = p_org and u.reverses_id = e.id),
                           'can_undo', e.kind = 'merge' and not exists (select 1 from family_events u where u.org_id = p_org and u.reverses_id = e.id) and public.family_merge_undo_blocked(p_org, e.id) is null)
                         order by e.created_at desc, e.id)
                         from (select * from family_events x where x.org_id = p_org and (x.household_id = p_household or x.other_household_id = p_household)
                                order by x.created_at desc, x.id limit 20) e), '[]'::jsonb));
end $$;

create or replace function public.family_merge_preview(p_org uuid, p_keep uuid, p_absorb uuid) returns jsonb
language plpgsql stable security definer set search_path = public as $$
-- B13-FIX: names the billing contacts that move
declare today date := staff_students_gate(p_org); a households; b households; ca jsonb; cb jsonb; blocker text;
begin
  a := family_must_exist(p_org, p_keep); b := family_must_exist(p_org, p_absorb);
  if p_keep = p_absorb then raise exception 'BAD_VALUE: choose two different families' using errcode = 'P0001'; end if;
  ca := family_card(p_org, p_keep); cb := family_card(p_org, p_absorb);
  if centre_credit_reserved(p_org, p_absorb) > 0 then blocker := 'A refund of the credit of ' || b.name || ' is waiting for approval; finish or cancel it first'; end if;
  return jsonb_build_object('today', today, 'keep', ca, 'absorb', cb, 'blocker', blocker,
    'will_move', jsonb_build_object('students', jsonb_array_length(cb->'students'), 'guardians', (cb->>'guardians')::int, 'billing_contacts', (cb->>'billing_contacts')::int,
                                    'credit_cents', (cb->>'credit_cents')::bigint, 'deposits_held_cents', (cb->>'deposits_held_cents')::bigint, 'open_invoices', (cb->>'open_invoices')::int,
                                    'billing_contact_names', (select coalesce(jsonb_agg(g.name order by g.created_at, g.id), '[]'::jsonb) from guardians g where g.org_id = p_org and g.household_id = p_absorb and g.billing_contact),
                                    'keep_billing_contact_names', (select coalesce(jsonb_agg(g.name order by g.created_at, g.id), '[]'::jsonb) from guardians g where g.org_id = p_org and g.household_id = p_keep and g.billing_contact)),
    'after', jsonb_build_object('students', jsonb_array_length(ca->'students') + jsonb_array_length(cb->'students'),
                                'credit_cents', (ca->>'credit_cents')::bigint + (cb->>'credit_cents')::bigint,
                                'deposits_held_cents', (ca->>'deposits_held_cents')::bigint + (cb->>'deposits_held_cents')::bigint,
                                'billing_contacts', (ca->>'billing_contacts')::int + (cb->>'billing_contacts')::int),
    'impacts', family_impacts(p_org, array[p_keep, p_absorb], '{}'::uuid[]));
end $$;

create or replace function public.wa_connection_get(p_org uuid) returns jsonb
language plpgsql stable security definer set search_path = public as $$
-- B13-FIX: only the centre owner gets the ids, the webhook key and the 'ends ...' hints; everyone else only learns whether it is connected
declare today date := wa_gate(p_org, 'view'); own boolean := org_can(p_org, 'owner'); c wa_connections; cfg jsonb; sec jsonb := '{}'::jsonb; k text; x wa_secrets;
begin
  select * into c from wa_connections where org_id = p_org;
  cfg := wa_org_cfg(p_org, today);
  foreach k in array array['access_token', 'app_secret', 'verify_token'] loop
    select * into x from wa_secrets where org_id = p_org and kind = k;
    sec := sec || jsonb_build_object(k, case when x.org_id is null then jsonb_build_object('saved', false)
                                         when not own then jsonb_build_object('saved', true)
                                         else jsonb_build_object('saved', true, 'ends', case when x.last4 = '' then '' else '...' || x.last4 end, 'saved_at', x.saved_at) end);
  end loop;
  return jsonb_build_object('connected', c.org_id is not null, 'phone_number_id', case when own then c.phone_number_id end, 'business_account_id', case when own then c.business_account_id end, 'hook_key', case when own then c.hook_key end,
    'secrets', sec, 'ready_to_send', c.org_id is not null and (sec#>>'{access_token,saved}')::boolean,
    'ready_for_replies', c.org_id is not null and (sec#>>'{app_secret,saved}')::boolean and (sec#>>'{verify_token,saved}')::boolean,
    'last_test_at', c.last_test_at, 'last_test_result', c.last_test_result, 'test_mode', (cfg->>'test_mode')::boolean, 'can_edit', own);
end $$;

create or replace function public.wa_status(p_org uuid) returns jsonb
language plpgsql stable security definer set search_path = public as $$
-- B13-FIX: test sends count as sent today
declare today date := wa_gate(p_org, 'view'); tz text; cfg jsonb; q int; held int; sending int; sent_today int; failed_24h int; skipped_24h int; cap int; rem int; days int; bad int; last_at timestamptz;
  consented int; unconsented int; plan jsonb; conn jsonb; stopped_7d int;
begin
  select timezone into tz from organisations where id = p_org;
  cfg := wa_org_cfg(p_org, today);
  cap := (cfg->>'daily_cap')::int;
  select count(*) filter (where status = 'queued'), count(*) filter (where status = 'held'), count(*) filter (where status = 'sending') into q, held, sending
    from wa_queue where org_id = p_org and status in ('queued', 'held', 'sending');
  select count(*) filter (where result in ('sent', 'test_sent') and (at at time zone tz)::date = today), count(*) filter (where result = 'failed' and at > now() - interval '24 hours'),
         count(*) filter (where result in ('skipped', 'cancelled') and at > now() - interval '24 hours'), max(at) filter (where result = 'sent'),
         count(*) filter (where result = 'stopped' and at > now() - interval '7 days')
    into sent_today, failed_24h, skipped_24h, last_at, stopped_7d from wa_send_log where org_id = p_org and at > now() - interval '8 days';
  select count(*) filter (where whatsapp_status = 'bad'), count(*) filter (where whatsapp_ok and wa_phone_wa(phone) is not null),
         count(*) filter (where not whatsapp_ok and wa_phone_wa(phone) is not null) into bad, consented, unconsented from guardians where org_id = p_org;
  rem := greatest(cap - sent_today, 0);
  days := case when q = 0 then 0 when q <= rem then 1 else 1 + ceil((q - rem)::numeric / cap)::int end;
  plan := wa_plan(p_org, true);
  conn := wa_connection_get(p_org);
  return jsonb_build_object('enabled', cfg->>'enabled', 'test_mode', cfg->'test_mode', 'invoice_mode', cfg->>'invoice_mode', 'queued', q, 'held', held, 'sending', sending, 'sent_today', sent_today,
    'failed_24h', failed_24h, 'skipped_24h', skipped_24h, 'daily_cap', cap, 'per_hour', (cfg->>'per_hour')::int, 'remaining_today', rem, 'sends_over_days', days,
    'bad_numbers', bad, 'consented', consented, 'not_consented', unconsented, 'stopped_7d', stopped_7d, 'last_sent_at', last_at, 'share_link', cfg->'share_link',
    'switches', jsonb_build_object('lesson_reminder', cfg#>'{lesson_reminder,enabled}', 'invoice', to_jsonb(cfg->>'invoice_mode' <> 'off'), 'overdue', cfg#>'{overdue,enabled}', 'receipt', cfg->'receipt',
                                    'absence', cfg->'absence', 'staff_alert', cfg#>'{staff_alert,enabled}'),
    'plan_now', plan, 'connected', conn->'connected', 'ready_to_send', conn->'ready_to_send', 'ready_for_replies', conn->'ready_for_replies', 'can_edit', conn->'can_edit',
    'quiet_now', wa_is_quiet(cfg, (now() at time zone tz)::time), 'today', today);
end $$;

create or replace function public.wa_claim(p_org uuid default null, p_max int default 20) returns jsonb
language plpgsql security definer set search_path = public as $$
-- B13-FIX: test sends count towards the daily and hourly caps, so the caps can be tried with test mode on
declare o record; tz text; today date; cfg jsonb; used_day int; used_hr int; busy int; room int; claimed int; total int := 0; q record; st jsonb; g guardians; why text; hold text; pay centre_payments;
  res_list jsonb := '[]'::jsonb; fields jsonb; tpl jsonb; tok uuid; centre text; cname text; hname text; conn wa_connections; has_token boolean; tstat text; quiet boolean; l record; nums text;
  num text; is_test boolean; digits text; n_inv int;
begin
  p_max := least(greatest(coalesce(p_max, 1), 1), 100);
  update wa_queue set status = case when attempts >= 3 then 'failed' else 'queued' end, reason = case when attempts >= 3 then 'stuck' else reason end, not_before = now(), updated_at = now()
   where status = 'sending' and updated_at < now() - interval '15 minutes' and (p_org is null or org_id = p_org);
  for o in select distinct x.org_id from wa_queue x where x.status in ('queued', 'held') and x.not_before <= now() and (p_org is null or x.org_id = p_org) order by x.org_id loop
    exit when total >= p_max;
    select timezone, trading_name into tz, centre from organisations where id = o.org_id and kind = 'centre';
    if tz is null then continue; end if;
    today := (now() at time zone tz)::date;
    cfg := wa_org_cfg(o.org_id, today);
    is_test := (cfg->>'test_mode')::boolean;
    quiet := wa_is_quiet(cfg, (now() at time zone tz)::time);
    select count(*) filter (where result in ('sent', 'test_sent') and (at at time zone tz)::date = today), count(*) filter (where result in ('sent', 'test_sent') and at > now() - interval '1 hour')
      into used_day, used_hr from wa_send_log where org_id = o.org_id and at > now() - interval '2 days';
    select count(*) into busy from wa_queue where org_id = o.org_id and status = 'sending';
    room := least((cfg->>'daily_cap')::int - used_day - busy, (cfg->>'per_hour')::int - used_hr - busy, p_max - total);
    continue when room <= 0;
    select * into conn from wa_connections where org_id = o.org_id;
    select exists (select 1 from wa_secrets s where s.org_id = o.org_id and s.kind = 'access_token') into has_token;
    claimed := 0;
    for q in select * from wa_queue where org_id = o.org_id and status in ('queued', 'held') and not_before <= now() order by requested_at, id limit 500 for update skip locked loop
      exit when claimed >= room;
      if quiet and q.kind <> 'staff_alert' then continue; end if;          -- quiet hours: families are not messaged at night; the message simply waits
      why := null; st := null; g := null; tok := null; fields := null; num := null; hold := null; l := null; pay := null;
      -- 1. is this message still wanted?
      if not (cfg->>'enabled')::boolean then why := 'whatsapp_off';
      elsif q.kind = 'lesson_reminder' and not (cfg#>>'{lesson_reminder,enabled}')::boolean then why := 'lesson_reminder_off';
      elsif q.kind = 'invoice' and cfg->>'invoice_mode' = 'off' then why := 'invoice_off';
      elsif q.kind = 'overdue' and not (cfg#>>'{overdue,enabled}')::boolean then why := 'overdue_off';
      elsif q.kind = 'receipt' and not (cfg->>'receipt')::boolean then why := 'receipt_off';
      elsif q.kind = 'absence' and not (cfg->>'absence')::boolean then why := 'absence_off';
      elsif q.kind = 'staff_alert' and not (cfg#>>'{staff_alert,enabled}')::boolean then why := 'staff_alert_off';
      end if;
      if why is null and q.kind in ('invoice', 'overdue') then
        st := email_invoice_state(q.org_id, q.invoice_id, today);
        if not (st->>'ok')::boolean then why := st->>'reason'; elsif not (cfg->>'share_link')::boolean then why := 'no_link'; end if;
      elsif why is null and q.kind = 'receipt' then
        select * into pay from centre_payments where id = q.payment_id and org_id = q.org_id;
        if pay.id is null then why := 'not_found';
        elsif exists (select 1 from centre_payments r where r.reverses_payment_id = pay.id and r.org_id = q.org_id) then why := 'reversed'; end if;
      elsif why is null and q.kind in ('lesson_reminder', 'absence', 'staff_alert') then
        select ls.id, ls.lesson_date, ls.start_time, ls.subject, ls.status, s.name as student, s.end_date, s.active into l
          from lessons ls left join students s on s.id = ls.student_id and s.org_id = ls.org_id where ls.id = q.lesson_id and ls.org_id = q.org_id;
        if l.id is null then why := 'lesson_gone';
        elsif q.kind = 'lesson_reminder' and (l.status = 'cancelled' or ((l.lesson_date + l.start_time) at time zone tz) <= now() or (l.end_date is not null and l.lesson_date > l.end_date) or coalesce(l.active, true) = false) then why := 'lesson_changed';
        elsif q.kind = 'absence' and l.status <> 'cancelled' then why := 'lesson_changed';
        end if;
      end if;
      if why is null and q.kind = 'staff_alert' then
        num := wa_phone_wa(cfg#>>'{staff_alert,number}');
        if num is null then why := 'no_staff_number';
        elsif not (case q.info->>'what' when 'cancelled' then (cfg#>>'{staff_alert,on_cancel}')::boolean when 'added' then (cfg#>>'{staff_alert,on_add}')::boolean else (cfg#>>'{staff_alert,on_move}')::boolean end) then why := 'staff_alert_off'; end if;
      elsif why is null then
        select * into g from guardians x where x.id = q.guardian_id and x.org_id = q.org_id;
        why := case when g.id is null then 'no_recipient' when wa_phone_wa(g.phone) is null then 'no_phone' when not g.whatsapp_ok then 'no_consent' when g.whatsapp_status = 'bad' then 'bad_number' end;
        num := wa_phone_wa(g.phone);
      end if;
      if why is not null then
        update wa_queue set status = case when why in ('no_recipient', 'no_phone', 'no_consent', 'bad_number', 'no_staff_number') then 'skipped' else 'cancelled' end, reason = why, updated_at = now() where id = q.id;
        insert into wa_send_log(org_id, queue_id, kind, invoice_id, lesson_id, guardian_id, to_masked, template, result, detail)
        values (q.org_id, q.id, q.kind, q.invoice_id, q.lesson_id, q.guardian_id, wa_mask(num), q.kind,
                case when why in ('no_recipient', 'no_phone', 'no_consent', 'bad_number', 'no_staff_number') then 'skipped' else 'cancelled' end, why);
        continue;
      end if;
      -- 2. may it go yet? (Only approved templates are ever sent: the 24-hour rule. A real send needs the centre's connection and token.)
      tpl := wa_tpl(cfg, q.kind);
      if not is_test then
        select w.status into tstat from wa_templates w where w.org_id = q.org_id and w.kind = q.kind and w.meta_name = tpl->>'name' and w.language = tpl->>'language';
        hold := case when conn.org_id is null or not has_token then 'not_connected' when tstat is null then 'template_not_checked' when tstat <> 'approved' then 'template_' || tstat end;
      end if;
      if hold is not null then
        if q.status <> 'held' or q.reason is distinct from hold then
          update wa_queue set status = 'held', reason = hold, updated_at = now() where id = q.id;
          insert into wa_send_log(org_id, queue_id, kind, invoice_id, lesson_id, guardian_id, to_masked, template, result, detail) values (q.org_id, q.id, q.kind, q.invoice_id, q.lesson_id, q.guardian_id, wa_mask(num), q.kind, 'held', hold);
        end if;
        continue;
      end if;
      -- 3. the values for the template's {{1}}, {{2}} ...
      select name into hname from households where id = q.household_id and org_id = q.org_id;
      cname := coalesce(cfg->>'centre_name', centre);
      fields := jsonb_build_object('centre', cname, 'contact', coalesce(cfg->>'reply_to', ''), 'name', coalesce(nullif(trim(g.name), ''), hname, 'there'));
      if q.kind in ('lesson_reminder', 'absence') then
        fields := fields || jsonb_build_object('student', l.student, 'date', l.lesson_date, 'time', to_char(l.start_time, 'HH24:MI'), 'subject', coalesce(l.subject, ''));
      elsif q.kind = 'staff_alert' then
        fields := fields || jsonb_build_object('tutor', q.info->>'tutor', 'what', q.info->>'what', 'student', l.student, 'date', l.lesson_date, 'time', to_char(l.start_time, 'HH24:MI'));
      elsif q.kind = 'receipt' then
        select string_agg(x.num, ', ' order by x.num), count(*) into nums, n_inv from (select distinct i.number_text num from centre_payment_allocations a
          join centre_invoices i on i.id = a.invoice_id and i.org_id = a.org_id where a.payment_id = pay.id and a.org_id = q.org_id limit 3) x;
        fields := fields || jsonb_build_object('number', coalesce(nums, ''), 'amount_cents', pay.amount_cents, 'paid_on', pay.received_on);
      else
        tok := email_share_token(q.org_id, q.invoice_id, today);
        fields := fields || jsonb_build_object('number', st->>'number', 'amount_cents', (st->>'balance_cents')::bigint, 'due_date', st->>'due_date',
                  'days_overdue', greatest(today - (st->>'due_date')::date, 0), 'token', tok);
      end if;
      update wa_queue set status = 'sending', reason = null, attempts = attempts + 1, updated_at = now() where id = q.id;
      res_list := res_list || jsonb_build_object('queue_id', q.id, 'org_id', q.org_id, 'kind', q.kind, 'attempt', q.attempts + 1, 'to', num, 'phone_number_id', conn.phone_number_id,
        'test_mode', is_test, 'template', jsonb_build_object('name', tpl->>'name', 'language', tpl->>'language'), 'var_order', tpl->'vars', 'fields', fields);
      claimed := claimed + 1; total := total + 1;
    end loop;
  end loop;
  return res_list;
end $$;

create or replace function public.wa_log_list(p_org uuid, p_limit int default 100, p_before bigint default null) returns jsonb
language plpgsql stable security definer set search_path = public as $$
-- B13-FIX: a test send shows its fake message id
declare today date := wa_gate(p_org, 'view');
begin
  return coalesce((select jsonb_agg(jsonb_build_object('id', l.id, 'at', l.at, 'kind', l.kind, 'template', l.template, 'result', l.result, 'detail', l.detail, 'attempt', l.attempt,
      'to_masked', l.to_masked, 'invoice_number', i.number_text, 'message_id', case when l.result = 'test_sent' then l.provider_message_id end,
      'by', case when l.by_user is null then null else (select m.display_name from memberships m where m.org_id = p_org and m.user_id = l.by_user and m.status = 'active' limit 1) end,
      'automatic', l.by_user is null) order by l.id desc)
    from (select * from wa_send_log x where x.org_id = p_org and (p_before is null or x.id < p_before) order by x.id desc limit least(greatest(coalesce(p_limit, 100), 1), 300)) l
    left join centre_invoices i on i.id = l.invoice_id and i.org_id = p_org), '[]'::jsonb);
end $$;

create or replace function public.stmt_queue(p_org uuid) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
-- B13-FIX: a paid invoice (balance 0) is never offered as a choice
declare today date := stmt_gate(p_org); s jsonb := org_settings_on(p_org, today);
begin
  -- B10-FIX: every suggested invoice carries its family (household_id + household name), so the screen can ask which family paid
  return jsonb_build_object(
    'settings', jsonb_build_object('auto_confirm', coalesce(s#>>'{payments,statement,auto_confirm}', 'exact_only'),
      'window_before_days', coalesce((s#>>'{payments,statement,window_before_days}')::int, 7), 'window_after_days', coalesce((s#>>'{payments,statement,window_after_days}')::int, 90),
      'partial_payments', coalesce((s#>>'{payments,partial_payments}')::boolean, true), 'overpayments', centre_overpay_mode(s)),
    'review_total', (select count(*) from statement_lines where org_id = p_org),
    'review', coalesce((select jsonb_agg(r order by r->>'line_date', (r->>'row_no')::int) from (
        select jsonb_build_object('id', l.id, 'line_date', l.line_date, 'row_no', l.row_no, 'cents', l.cents, 'ref_text', l.ref_text, 'payer_text', l.payer_text, 'bank_ref', l.bank_ref, 'stub', l.stub,
          'rule', l.sugg_rule, 'exact', l.sugg_exact, 'reason', l.reason, 'purge_after', l.purge_after,
          'household', (select h.name from households h where h.id = l.sugg_household and h.org_id = p_org),
          'invoices', coalesce((select jsonb_agg(jsonb_build_object('id', i.id, 'number', i.number_text, 'balance_cents', b.balance_cents, 'due_date', i.due_date,
                                   'household_id', centre_invoice_household(i.id), 'household', (select h.name from households h where h.id = centre_invoice_household(i.id) and h.org_id = p_org)) order by i.issue_date, i.number_seq)
                                 from centre_invoices i, lateral centre_balance_rows(p_org, array[i.id]) b where i.org_id = p_org and i.id = any(l.sugg_invoice_ids) and b.balance_cents > 0), '[]'::jsonb)) r
          from statement_lines l where l.org_id = p_org order by l.line_date, l.row_no limit 500) q), '[]'::jsonb),
    'matched', coalesce((select jsonb_agg(jsonb_build_object('id', m.id, 'line_date', m.line_date, 'cents', m.cents, 'kind', m.kind, 'rule', m.rule, 'auto', m.auto, 'confirmed_at', m.confirmed_at,
          'payment_id', m.payment_id, 'reversed', m.reversed_at is not null,
          'payment_reversed', m.payment_id is not null and exists (select 1 from centre_payments x where x.reverses_payment_id = m.payment_id and x.org_id = p_org),
          'household', (select h.name from households h where h.id = m.household_id and h.org_id = p_org),
          'invoices', coalesce((select jsonb_agg(i.number_text order by i.issue_date, i.number_seq) from centre_payment_allocations a join centre_invoices i on i.id = a.invoice_id and i.org_id = p_org
                                 where a.payment_id = m.payment_id and a.org_id = p_org and a.cents > 0), '[]'::jsonb)) order by m.confirmed_at desc)
        from (select * from statement_matches where org_id = p_org order by confirmed_at desc limit 200) m), '[]'::jsonb),
    'batches', coalesce((select jsonb_agg(jsonb_build_object('id', b.id, 'account', b.account_label, 'date_from', b.date_from, 'date_to', b.date_to, 'lines', b.n_lines, 'new', b.n_new,
          'duplicates', b.n_duplicate, 'skipped', b.n_skipped, 'auto', b.n_auto, 'review', b.n_review, 'imported_at', b.imported_at) order by b.imported_at desc)
        from (select * from statement_batches where org_id = p_org order by imported_at desc limit 50) b), '[]'::jsonb),
    'payers', coalesce((select jsonb_agg(jsonb_build_object('id', p.id, 'payer', p.payer_key, 'household', h.name, 'times_used', p.times_used, 'last_used', p.last_used) order by p.last_used desc)
        from statement_payer_links p join households h on h.id = p.household_id and h.org_id = p_org where p.org_id = p_org), '[]'::jsonb),
    'mappings', coalesce((select jsonb_agg(jsonb_build_object('id', x.id, 'name', x.name, 'version', x.version, 'mapping', x.mapping) order by x.name)
        from (select distinct on (name) * from statement_mappings where org_id = p_org order by name, version desc) x), '[]'::jsonb),
    'open_invoices', coalesce((select jsonb_agg(jsonb_build_object('id', i.id, 'number', i.number_text, 'household', h.name, 'household_id', h.id, 'balance_cents', b.balance_cents, 'due_date', i.due_date) order by i.issue_date, i.number_seq)
        from centre_invoices i left join households h on h.id = centre_invoice_household(i.id) and h.org_id = p_org,
             lateral centre_balance_rows(p_org, array[i.id]) b
        where i.org_id = p_org and i.status = 'issued' and i.kind <> 'credit_note' and b.balance_cents > 0), '[]'::jsonb));
end $$;

create or replace function public.tutor_my_requests() returns jsonb
language plpgsql security definer set search_path = public as $$
-- B13-FIX: slot_weekday = the day the weekly slot has NOW (weekday is the day asked for)
declare me uuid := auth.uid(); o record; rows jsonb; today date;
begin
  if me is null then raise exception 'NOT_FOUND' using errcode = 'P0001'; end if;
  if not exists (select 1 from memberships m join organisations x on x.id = m.org_id and x.kind = 'centre' where m.user_id = me and m.role = 'tutor' and m.status = 'active') then
    raise exception 'NOT_FOUND' using errcode = 'P0001'; end if;
  for o in select m.org_id from memberships m join organisations x on x.id = m.org_id and x.kind = 'centre' where m.user_id = me and m.role = 'tutor' and m.status = 'active' loop
    perform public.schedule_requests_expire(o.org_id);
  end loop;
  select min((now() at time zone x.timezone)::date) into today from memberships m join organisations x on x.id = m.org_id and x.kind = 'centre' where m.user_id = me and m.role = 'tutor' and m.status = 'active';
  select coalesce(jsonb_agg(jsonb_build_object(
           'request_id', r.id, 'org_id', r.org_id, 'org_name', org.trading_name, 'kind', r.kind, 'status', r.status,
           'created_at', r.created_at, 'expires_at', r.expires_at, 'decided_at', r.decided_at,
           'reason', r.reason, 'decision_reason', case when r.status in ('declined', 'no_longer_possible', 'expired', 'cancelled') then r.decision_reason end, 'decision_code', r.decision_code,
           'student_id', r.student_id, 'student_name', s.name, 'subject', coalesce(r.payload->>'subject', l.subject, sl.subject),
           'lesson_id', r.lesson_id, 'slot_id', r.slot_id, 'lesson_date', l.lesson_date, 'start_time', l.start_time, 'end_time', l.end_time,
           'new_date', r.payload->>'date', 'new_start', r.payload->>'start', 'new_end', r.payload->>'end',
           'weekday', coalesce(r.payload->>'weekday', sl.weekday::text), 'slot_weekday', sl.weekday, 'slot_start', sl.start_time, 'slot_end', sl.end_time,
           'from_date', r.payload->>'from', 'to_date', r.payload->>'to',
           'link', case when r.kind = 'link' then r.payload->>'link' end, 'link_scope', case when r.kind = 'link' then case when r.payload->>'lesson' is not null then 'lesson' else 'student' end end
         ) order by (r.status = 'pending') desc, r.created_at desc, r.id), '[]'::jsonb)
    into rows
    from schedule_requests r
    join memberships m on m.id = r.membership_id and m.org_id = r.org_id and m.user_id = me and m.role = 'tutor' and m.status = 'active'
    join organisations org on org.id = r.org_id and org.kind = 'centre'
    left join students s on s.id = r.student_id and s.org_id = r.org_id
    left join lessons l on l.id = r.lesson_id and l.org_id = r.org_id
    left join recurring_slots sl on sl.id = r.slot_id and sl.org_id = r.org_id
   where r.status = 'pending' or r.created_at >= now() - interval '30 days';
  return jsonb_build_object('today', today, 'rows', rows);
end $$;

create or replace function public.staff_schedule_requests(p_org uuid, p_status text default 'pending') returns jsonb
language plpgsql security definer set search_path = public as $$
-- B13-FIX: slot_weekday = the day the weekly slot has NOW (weekday is the day asked for)
declare today date := staff_attendance_gate(p_org, false); st text := coalesce(nullif(p_status, ''), 'pending'); rows jsonb; npend int; can boolean := org_can(p_org, 'manage_timetable');
begin
  if not can then raise exception 'NOT_ALLOWED: your account can''t see timetable requests at this centre' using errcode = '42501'; end if;
  if st not in ('pending', 'answered', 'all') then raise exception 'BAD_STATUS: pending, answered or all' using errcode = 'P0001'; end if;
  perform public.schedule_requests_expire(p_org);
  select count(*)::int into npend from schedule_requests r where r.org_id = p_org and r.status = 'pending';
  select coalesce(jsonb_agg(jsonb_build_object(
           'request_id', r.id, 'kind', r.kind, 'status', r.status, 'can_decide', (r.status = 'pending'),
           'tutor_id', r.membership_id, 'tutor_name', case when t.id is null or t.status = 'disabled' then 'Former tutor' else coalesce(t.display_name, 'Tutor') end,
           'student_id', r.student_id, 'student_name', s.name, 'subject', coalesce(r.payload->>'subject', l.subject, sl.subject),
           'lesson_id', r.lesson_id, 'slot_id', r.slot_id, 'lesson_date', l.lesson_date, 'start_time', l.start_time, 'end_time', l.end_time, 'cancelled_now', (l.status = 'cancelled'),
           'new_date', r.payload->>'date', 'new_start', r.payload->>'start', 'new_end', r.payload->>'end',
           'weekday', coalesce(r.payload->>'weekday', sl.weekday::text), 'slot_weekday', sl.weekday, 'slot_start', sl.start_time, 'slot_end', sl.end_time,
           'from_date', r.payload->>'from', 'to_date', r.payload->>'to',
           'link', case when r.kind = 'link' then r.payload->>'link' end, 'link_scope', case when r.kind = 'link' then case when r.payload->>'lesson' is not null then 'lesson' else 'student' end end,
           'reason', r.reason, 'decision_reason', r.decision_reason, 'decision_code', r.decision_code,
           'created_at', r.created_at, 'expires_at', r.expires_at, 'decided_at', r.decided_at,
           'decided_by_name', d.display_name
         ) order by (r.status = 'pending') desc, case when r.status = 'pending' then r.created_at end asc, r.created_at desc, r.id), '[]'::jsonb)
    into rows
    from (select * from schedule_requests y
           where y.org_id = p_org and case st when 'pending' then y.status = 'pending'
                                              when 'answered' then y.status <> 'pending' and y.created_at >= now() - interval '60 days'
                                              else (y.status = 'pending' or y.created_at >= now() - interval '60 days') end
           order by (y.status = 'pending') desc, y.created_at desc, y.id limit 100) r
    left join memberships t on t.id = r.membership_id and t.org_id = r.org_id
    left join memberships d on d.user_id = r.decided_by and d.org_id = r.org_id
    left join students s on s.id = r.student_id and s.org_id = r.org_id
    left join lessons l on l.id = r.lesson_id and l.org_id = r.org_id
    left join recurring_slots sl on sl.id = r.slot_id and sl.org_id = r.org_id;
  return jsonb_build_object('today', today, 'pending', npend, 'can_decide', can, 'status', st, 'rows', rows);
end $$;

create or replace function public.tutor_slot_change_do(p_slot uuid, p_from date, p_weekday int, p_start time, p_end time, p_reason text, p_in_notice boolean default false) returns jsonb
language plpgsql security definer set search_path = public as $$
-- B13-FIX: also says WHICH lessons stay (up to 5: date, start, why)
declare cx jsonb := public.tutor_slot_ctx(p_slot, p_from, false, coalesce(p_in_notice, false)); org uuid := (cx->>'org')::uuid; mem uuid := (cx->>'mem')::uuid; tz text := cx->>'tz';
        today date := (cx->>'today')::date; eff date := (cx->>'eff')::date; sl recurring_slots; st students; why text := nullif(trim(coalesce(p_reason, '')), ''); mins int;
        clash text; hol text; new_id uuid; x lessons; ids uuid[]; mv uuid[] := '{}'; wk date; tgt date; before_j jsonb := '[]'::jsonb; after_j jsonb := '[]'::jsonb; kept int := 0; kept_j jsonb; amt numeric;
begin
  perform pg_advisory_xact_lock(hashtextextended('tutor_own:' || mem::text, 0));
  perform pg_advisory_xact_lock(hashtextextended('staff_generate_lessons:' || org::text, 0));         -- the generator's lock: a change and a "Create lessons" never interleave
  select * into sl from recurring_slots where id = p_slot for update;
  if not found or not sl.active then raise exception 'NOT_FOUND' using errcode = 'P0001'; end if;
  if sl.stopped_from is not null and sl.stopped_from <= eff then raise exception 'SLOT_STOPPED: this weekly slot stops before that day' using errcode = 'P0001'; end if;
  perform public.tutor_own_limit_check(org, cx->'gate');
  if why is not null and length(why) > 300 then raise exception 'TOO_LONG: keep the reason under 300 characters' using errcode = 'P0001'; end if;
  if p_weekday is null or p_weekday < 0 or p_weekday > 6 then raise exception 'BAD_SLOT: pick a day of the week' using errcode = 'P0001'; end if;
  if p_start is null or p_end is null then raise exception 'BAD_TIME: give a start and an end time' using errcode = 'P0001'; end if;
  mins := (extract(epoch from (p_end - p_start)) / 60)::int;
  if mins <= 0 then raise exception 'BAD_TIME: the lesson must end after it starts' using errcode = 'P0001'; end if;
  if mins < 15 or mins > 480 then raise exception 'BAD_TIME: a lesson lasts 15 minutes to 8 hours' using errcode = 'P0001'; end if;
  if p_weekday = sl.weekday and p_start = sl.start_time and p_end = sl.end_time then
    raise exception 'NO_CHANGE: the weekly slot is already at that day and time' using errcode = 'P0001'; end if;
  select * into st from students where id = sl.student_id and org_id = org;
  if st.end_date is not null and eff > st.end_date then raise exception 'STUDENT_ENDED: %''s lessons have ended', st.name using errcode = 'P0001'; end if;
  select s.name into clash from recurring_slots y join students s on s.id = y.student_id and s.org_id = y.org_id
   where y.org_id = org and y.active and y.id <> p_slot and (y.stopped_from is null or y.stopped_from > eff) and y.student_id = sl.student_id
     and y.weekday = p_weekday and y.start_time < p_end and y.end_time > p_start limit 1;
  if clash is not null then raise exception 'SLOT_CLASH: % already has a weekly lesson at that time', clash using errcode = 'P0001'; end if;
  select s.name into clash from recurring_slots y join students s on s.id = y.student_id and s.org_id = y.org_id
   where y.org_id = org and y.active and y.id <> p_slot and (y.stopped_from is null or y.stopped_from > eff) and y.taught_by = mem
     and y.weekday = p_weekday and y.start_time < p_end and y.end_time > p_start order by y.start_time, y.id limit 1;
  if clash is not null then raise exception 'TUTOR_CLASH: you already teach % at that time every week. Pick another time', clash using errcode = 'P0001'; end if;

  -- the lessons that move: this tutor's own, from p_from, still to come, nobody has marked / paid / invoiced / cancelled them
  select coalesce(array_agg(l.id order by l.lesson_date, l.id), '{}') into ids from lessons l
   where l.org_id = org and l.slot_id = p_slot and l.taught_by = mem and l.lesson_date >= eff and coalesce(l.slot_date, l.lesson_date) >= eff
     and ((l.lesson_date + l.start_time) at time zone tz) > now() and public.lesson_change_blocker(l.id) is null;
  perform 1 from lessons y where y.id = any(ids) order by y.id for update;
  for x in select * from lessons y where y.id = any(ids) order by y.lesson_date, y.id loop
    wk := coalesce(x.slot_date, x.lesson_date); wk := wk - (extract(isodow from wk)::int - 1);          -- the Monday of the week this lesson belongs to
    tgt := wk + p_weekday;
    if tgt < eff then continue; end if;                                                                   -- its new day would fall before the change starts: it stays where it is
    if ((tgt + p_start) at time zone tz) <= now() then raise exception 'BAD_DATE: the new time for % has already passed. Start the change from a later day', to_char(tgt, 'Dy DD Mon') using errcode = 'P0001'; end if;
    select h.name into hol from holidays h where h.org_id = org and h.branch_id is null and tgt between h.starts_on and h.ends_on order by h.starts_on, h.name limit 1;
    if hol is not null then raise exception 'HOLIDAY: % is a holiday at this centre (%). Start the change from a later day', hol, to_char(tgt, 'Dy DD Mon') using errcode = 'P0001'; end if;
    select s.name into clash from lessons y join students s on s.id = y.student_id and s.org_id = y.org_id
     where y.org_id = org and y.taught_by = mem and not (y.id = any(ids)) and y.status <> 'cancelled' and y.lesson_date = tgt and y.start_time < p_end and y.end_time > p_start order by y.start_time, y.id limit 1;
    if clash is not null then raise exception 'CLASH: you already teach % at that time on %. Start the change from a later day', clash, to_char(tgt, 'Dy DD Mon') using errcode = 'P0001'; end if;
    if exists (select 1 from lessons y where y.org_id = org and y.student_id = x.student_id and not (y.id = any(ids)) and y.status <> 'cancelled' and y.lesson_date = tgt and y.start_time < p_end and y.end_time > p_start) then
      raise exception 'ALREADY_THERE: % already has a lesson at that time on %. Start the change from a later day', st.name, to_char(tgt, 'Dy DD Mon') using errcode = 'P0001'; end if;
  end loop;

  -- all clear: the old slot stops on p_from, the new one starts on it
  update recurring_slots set stopped_from = eff, active = (eff > today) where id = p_slot;      -- not flagged: staff see the NEW slot (and the moved lessons) in the Tutor changes list
  insert into recurring_slots(tutor_id, org_id, student_id, weekday, start_time, end_time, subject, rate, level, split, active, taught_by, price_pending, created_by_tutor,
                              starts_on, stopped_from, changed_by_tutor_at, changed_by_tutor, changed_by_tutor_what, changed_by_tutor_reason)
  values (sl.tutor_id, org, sl.student_id, p_weekday, p_start, p_end, sl.subject, sl.rate, sl.level, sl.split, true, mem, sl.price_pending, sl.created_by_tutor,
          eff, sl.stopped_from, now(), mem, 'changed', why)
  returning id into new_id;
  for x in select * from lessons y where y.id = any(ids) order by y.lesson_date, y.id loop
    wk := coalesce(x.slot_date, x.lesson_date); wk := wk - (extract(isodow from wk)::int - 1); tgt := wk + p_weekday;
    if tgt < eff then kept := kept + 1; continue; end if;
    amt := case when (p_end - p_start) <> (x.end_time - x.start_time)
                then round(round(x.rate * (extract(epoch from (p_end - p_start)) / 3600)::numeric, 2) / greatest(coalesce(x.split, 1), 1), 2) else x.amount end;
    before_j := before_j || jsonb_build_object('lesson_id', x.id, 'lesson_date', x.lesson_date, 'start_time', x.start_time, 'end_time', x.end_time, 'postponed', x.postponed, 'status', x.status);
    update lessons set lesson_date = tgt, slot_date = tgt, start_time = p_start, end_time = p_end, slot_id = new_id, postponed = false, amount = amt,
           changed_by_tutor_at = now(), changed_by_tutor = mem, changed_by_tutor_what = 'moved', changed_by_tutor_reason = coalesce(why, 'Weekly slot changed'),
           changed_from_date = x.lesson_date, changed_from_start = x.start_time
     where id = x.id;
    mv := mv || x.id;
  end loop;
  select coalesce(jsonb_agg(jsonb_build_object('lesson_id', y.id, 'lesson_date', y.lesson_date, 'start_time', y.start_time, 'end_time', y.end_time, 'postponed', y.postponed, 'status', y.status) order by y.lesson_date, y.id), '[]'::jsonb)
    into after_j from lessons y where y.id = any(mv);
  select count(*) into kept from lessons l where l.org_id = org and l.slot_id = p_slot and l.lesson_date >= eff and l.status <> 'cancelled';      -- still on the old slot: marked, paid, invoiced, started, or not this tutor's
  select coalesce(jsonb_agg(jsonb_build_object('date', k.lesson_date, 'start', k.start_time, 'why', k.why) order by k.lesson_date, k.start_time), '[]'::jsonb) into kept_j
    from (select l.lesson_date, l.start_time,
                 case lower(coalesce(public.lesson_change_blocker(l.id), '')) when 'marked' then 'marked' when 'paid' then 'paid' when 'invoiced' then 'invoiced'
                      else case when ((l.lesson_date + l.start_time) at time zone tz) <= now() then 'started' else 'other' end end as why
            from lessons l where l.org_id = org and l.slot_id = p_slot and l.lesson_date >= eff and l.status <> 'cancelled' order by l.lesson_date, l.start_time limit 5) k;
  insert into audit_log(org_id, actor, action, table_name, row_id, before, after)
  values (org, auth.uid(), 'tutor_slot_change', 'recurring_slots', p_slot::text,
          jsonb_build_object('lessons', before_j, 'weekday', sl.weekday, 'start', sl.start_time, 'end', sl.end_time),
          jsonb_build_object('lessons', after_j, 'reason', why, 'what', 'moved', 'via_slot', true, 'new_slot_id', new_id, 'from', eff, 'weekday', p_weekday, 'start', p_start, 'end', p_end,
                             'student_id', sl.student_id, 'lessons_kept', kept, 'in_notice', coalesce(p_in_notice, false)));
  return jsonb_build_object('slot_id', new_id, 'old_slot_id', p_slot, 'from', eff, 'lessons_moved', array_length(mv, 1), 'lessons_kept', kept, 'kept_list', kept_j, 'awaiting_centre', sl.price_pending);
end $$;

create or replace function public.tutor_slot_stop_do(p_slot uuid, p_from date, p_reason text, p_in_notice boolean default false) returns jsonb
language plpgsql security definer set search_path = public as $$
-- B13-FIX: also says WHICH lessons stay (up to 5: date, start, why)
declare cx jsonb := public.tutor_slot_ctx(p_slot, p_from, true, coalesce(p_in_notice, false)); org uuid := (cx->>'org')::uuid; mem uuid := (cx->>'mem')::uuid; tz text := cx->>'tz';
        today date := (cx->>'today')::date; eff date := (cx->>'eff')::date; sl recurring_slots; why text := nullif(trim(coalesce(p_reason, '')), ''); ids uuid[]; x lessons;
        before_j jsonb := '[]'::jsonb; after_j jsonb := '[]'::jsonb; kept int; kept_j jsonb;
begin
  perform pg_advisory_xact_lock(hashtextextended('tutor_own:' || mem::text, 0));
  perform pg_advisory_xact_lock(hashtextextended('staff_generate_lessons:' || org::text, 0));
  select * into sl from recurring_slots where id = p_slot for update;
  if not found or not sl.active then raise exception 'NOT_FOUND' using errcode = 'P0001'; end if;
  if why is not null and length(why) > 300 then raise exception 'TOO_LONG: keep the reason under 300 characters' using errcode = 'P0001'; end if;
  if sl.stopped_from is not null and sl.stopped_from <= eff then return jsonb_build_object('stopped', 0, 'stop_from', sl.stopped_from, 'lessons_cancelled', 0, 'lessons_kept', 0); end if;
  perform public.tutor_own_limit_check(org, cx->'gate');
  select coalesce(array_agg(l.id order by l.lesson_date, l.id), '{}') into ids from lessons l
   where l.org_id = org and l.slot_id = p_slot and l.taught_by = mem and l.lesson_date >= eff and coalesce(l.slot_date, l.lesson_date) >= eff
     and ((l.lesson_date + l.start_time) at time zone tz) > now() and public.lesson_change_blocker(l.id) is null;
  perform 1 from lessons y where y.id = any(ids) order by y.id for update;
  update recurring_slots set stopped_from = eff, active = (eff > today), changed_by_tutor_at = now(), changed_by_tutor = mem, changed_by_tutor_what = 'stopped', changed_by_tutor_reason = why
   where id = p_slot;
  for x in select * from lessons y where y.id = any(ids) order by y.lesson_date, y.id loop
    before_j := before_j || jsonb_build_object('lesson_id', x.id, 'lesson_date', x.lesson_date, 'start_time', x.start_time, 'end_time', x.end_time, 'postponed', x.postponed, 'status', x.status);
    update lessons set status = 'cancelled', compensation = 0, changed_by_tutor_at = now(), changed_by_tutor = mem, changed_by_tutor_what = 'cancelled',
           changed_by_tutor_reason = coalesce(why, 'Weekly slot stopped'), changed_from_date = x.lesson_date, changed_from_start = x.start_time
     where id = x.id;
  end loop;
  select coalesce(jsonb_agg(jsonb_build_object('lesson_id', y.id, 'lesson_date', y.lesson_date, 'start_time', y.start_time, 'end_time', y.end_time, 'postponed', y.postponed, 'status', y.status) order by y.lesson_date, y.id), '[]'::jsonb)
    into after_j from lessons y where y.id = any(ids);
  select count(*) into kept from lessons l where l.org_id = org and l.slot_id = p_slot and l.lesson_date >= eff and l.status <> 'cancelled';
  select coalesce(jsonb_agg(jsonb_build_object('date', k.lesson_date, 'start', k.start_time, 'why', k.why) order by k.lesson_date, k.start_time), '[]'::jsonb) into kept_j
    from (select l.lesson_date, l.start_time,
                 case lower(coalesce(public.lesson_change_blocker(l.id), '')) when 'marked' then 'marked' when 'paid' then 'paid' when 'invoiced' then 'invoiced'
                      else case when ((l.lesson_date + l.start_time) at time zone tz) <= now() then 'started' else 'other' end end as why
            from lessons l where l.org_id = org and l.slot_id = p_slot and l.lesson_date >= eff and l.status <> 'cancelled' order by l.lesson_date, l.start_time limit 5) k;
  insert into audit_log(org_id, actor, action, table_name, row_id, before, after)
  values (org, auth.uid(), 'tutor_slot_stop', 'recurring_slots', p_slot::text,
          jsonb_build_object('lessons', before_j, 'weekday', sl.weekday, 'start', sl.start_time, 'end', sl.end_time),
          jsonb_build_object('lessons', after_j, 'reason', why, 'what', 'cancelled', 'via_slot', true, 'from', eff, 'student_id', sl.student_id, 'lessons_kept', kept, 'in_notice', coalesce(p_in_notice, false)));
  return jsonb_build_object('stopped', 1, 'stop_from', eff, 'lessons_cancelled', coalesce(array_length(ids, 1), 0), 'lessons_kept', kept, 'kept_list', kept_j);
end $$;

-- An invoice for new lessons or a deposit can only be ISSUED to a family that has students, and a deposit / per-student invoice only to the family its student is in NOW.
-- Credit notes, late fees and opening invoices are about money documents that already exist, so they may belong to a family with nobody left in it (e.g. after a merge or a move).
create or replace function public.centre_invoice_family_guard() returns trigger
language plpgsql security definer set search_path = public as $$
-- B13-FIX
begin
  if new.status = 'issued' and old.status = 'draft' and new.kind in ('lesson', 'deposit') and new.household_id is not null then
    if not exists (select 1 from students s where s.org_id = new.org_id and s.household_id = new.household_id)
       or (new.student_id is not null and not exists (select 1 from students s where s.id = new.student_id and s.org_id = new.org_id and s.household_id = new.household_id)) then
      raise exception 'FAMILY_EMPTY: this draft belongs to a family that has no students (or no longer has this student). Discard it and run the invoice run again.' using errcode = '42501';
    end if;
  end if;
  return new;
end $$;
revoke all on function public.centre_invoice_family_guard() from public, anon, authenticated;
drop trigger if exists centre_invoice_family_guard on public.centre_invoices;
create trigger centre_invoice_family_guard before update on public.centre_invoices for each row
  when (old.status = 'draft' and new.status = 'issued') execute function public.centre_invoice_family_guard();

-- Clean-up of drafts that were already left behind by an earlier move (they would now be refused at issue time): voided with the same reason. Issued documents are never touched.
update public.centre_invoices i set status = 'void', void_reason = 'Family changed: run the invoice run again', voided_at = now()
 where i.status = 'draft' and i.kind in ('lesson', 'deposit') and i.household_id is not null
   and (not exists (select 1 from public.students s where s.org_id = i.org_id and s.household_id = i.household_id)
        or (i.student_id is not null and not exists (select 1 from public.students s where s.id = i.student_id and s.org_id = i.org_id and s.household_id = i.household_id)));

revoke all on function public.family_merge_undo_blocked(uuid, uuid) from public, anon, authenticated;
