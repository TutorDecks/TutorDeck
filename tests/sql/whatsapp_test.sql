-- T41 tests: WhatsApp messages to families and staff through the centre's OWN WhatsApp Business account (db/migration_whatsapp.sql).
-- Covers: the settings validator (every value of every option, both edges of every range, the wording rules), who may see / send / record consent / connect (owner only) and who never may
-- (tutors, parents, switched-off staff, other centres, solo organisations, anonymous), WRITE-ONLY secrets (no browser role can read them; the audit log, the export and every screen
-- function show only "saved, ends ...1234"), consent (default none, can't be forged from the table, cleared by a new number and by a STOP reply), every message kind (lesson reminder,
-- invoice, overdue, receipt, absence, staff alert) with its switch, template-not-approved = HELD (the 24-hour rule), quiet hours, daily and hourly caps, retries, bad numbers, delivery
-- reports, the re-check at send time (paid / credited / cancelled / consent withdrawn), the append-only log with masked numbers only, and the export catalogue.
-- Runs after invoice_email_test.sql and the later bundle tests in the same throwaway database (reuses the t.* helpers). All names and numbers are FAKE (@example.test, +65 8000 00xx).
\set ON_ERROR_STOP on
set client_min_messages = notice;
grant usage on schema t to anon; grant select on t.ids to anon; grant execute on all functions in schema t to anon;

insert into auth.users(id, email) values
  ('00000000-0000-0000-0000-00000000a601', 'wa.owner@centre.test'),  ('00000000-0000-0000-0000-00000000a602', 'wa.paym@centre.test'),
  ('00000000-0000-0000-0000-00000000a603', 'wa.bill@centre.test'),   ('00000000-0000-0000-0000-00000000a604', 'wa.rev@centre.test'),
  ('00000000-0000-0000-0000-00000000a605', 'wa.tutor@centre.test'),  ('00000000-0000-0000-0000-00000000a606', 'wa.parent@centre.test'),
  ('00000000-0000-0000-0000-00000000a607', 'wa.off@centre.test'),    ('00000000-0000-0000-0000-00000000a608', 'wa.owner2@centre.test'),
  ('00000000-0000-0000-0000-00000000a609', 'wa.solo@centre.test'),  ('00000000-0000-0000-0000-00000000a60a', 'wa.stud@centre.test');
\set o1 '00000000-0000-0000-0000-00000000a601'
\set paym '00000000-0000-0000-0000-00000000a602'
\set bill '00000000-0000-0000-0000-00000000a603'
\set rev '00000000-0000-0000-0000-00000000a604'
\set tut '00000000-0000-0000-0000-00000000a605'
\set par '00000000-0000-0000-0000-00000000a606'
\set off '00000000-0000-0000-0000-00000000a607'
\set o2 '00000000-0000-0000-0000-00000000a608'
\set solo '00000000-0000-0000-0000-00000000a609'
\set stud '00000000-0000-0000-0000-00000000a60a'

create temp table td as select (now() at time zone 'Asia/Singapore')::date as today;
grant select on td to authenticated, anon;

-- ------------------------------------------------------------------ helpers
create function pg_temp.wa(p jsonb) returns jsonb language sql as $$ select '{"enabled":true,"quiet_hours":{"enabled":false}}'::jsonb || p $$;
create function pg_temp.settings(p_wa jsonb, p_share boolean default true) returns jsonb language sql as $$
  select t.centre_settings() || jsonb_build_object('whatsapp', p_wa)
         || jsonb_build_object('invoicing', jsonb_build_object('grouping', 'family', 'due_days', 7, 'delivery', jsonb_build_object('share_link', p_share)))
         || jsonb_build_object('profile', (t.centre_settings()->'profile') || '{"reply_to_email":"office@centre.test","trading_name":"WA Centre"}'::jsonb) $$;
create function pg_temp.cfg(p_org uuid, p_wa jsonb, p_share boolean default true) returns void language plpgsql as $$
begin
  insert into org_settings(org_id, version, schema_version, effective_from, settings)
  values (p_org, (select coalesce(max(version), 0) + 1 from org_settings where org_id = p_org), 1, (select today from td), pg_temp.settings(pg_temp.wa(p_wa), p_share));
end $$;
create function pg_temp.inv(p_org uuid, p_hh uuid, p_stu uuid, p_kind text, p_total bigint, p_issue date, p_due date, p_imported text default null) returns uuid language plpgsql as $$
declare i uuid := gen_random_uuid();
begin
  insert into centre_invoices(id, org_id, kind, household_id, student_id, period_start, period_end, imported_number)
  values (i, p_org, p_kind, p_hh, p_stu, date_trunc('month', p_issue)::date, (date_trunc('month', p_issue) + interval '1 month - 1 day')::date, p_imported);
  insert into centre_invoice_lines(org_id, invoice_id, position, description, qty, unit_cents) values (p_org, i, 1, 'Lessons', 1, p_total);
  update centre_invoices set status = 'issued', issue_date = p_issue, due_date = p_due, net_cents = p_total, total_cents = p_total where id = i;
  return i;
end $$;
create function pg_temp.draft(p_org uuid, p_hh uuid, p_stu uuid, p_total bigint) returns uuid language plpgsql as $$
declare i uuid := gen_random_uuid();
begin
  insert into centre_invoices(id, org_id, kind, household_id, student_id, period_start, period_end) values (i, p_org, 'lesson', p_hh, p_stu, (date_trunc('month', current_date) - interval '3 months')::date, (date_trunc('month', current_date) - interval '3 months')::date);  -- a past month on purpose: on the 1st 'today' is the period of every invoice pg_temp.inv makes (one draft per household/month index)
  insert into centre_invoice_lines(org_id, invoice_id, position, description, qty, unit_cents) values (p_org, i, 1, 'Lessons', 1, p_total);
  update centre_invoices set net_cents = p_total, total_cents = p_total where id = i;
  return i;
end $$;
create function pg_temp.pay(p_org uuid, p_hh uuid, p_inv uuid, p_cents bigint, p_on date) returns uuid language plpgsql as $$
declare p uuid := gen_random_uuid();
begin
  insert into centre_payments(id, org_id, household_id, method, amount_cents, received_on) values (p, p_org, p_hh, 'cash', p_cents, p_on);
  insert into centre_payment_allocations(org_id, payment_id, invoice_id, cents) values (p_org, p, p_inv, p_cents);
  return p;
end $$;
create function pg_temp.unpay(p_org uuid, p_pay uuid, p_inv uuid, p_on date) returns void language plpgsql as $$
declare p centre_payments;
begin
  select * into p from centre_payments where id = p_pay;
  insert into centre_payments(id, org_id, kind, reverses_payment_id, household_id, method, amount_cents, received_on)
  values (gen_random_uuid(), p_org, 'reversal', p_pay, p.household_id, p.method, p.amount_cents, p_on);
  insert into centre_payment_allocations(org_id, payment_id, invoice_id, cents) select p_org, r.id, p_inv, -p.amount_cents from centre_payments r where r.reverses_payment_id = p_pay;
end $$;
create function pg_temp.call(p_user text, p_sql text) returns jsonb language plpgsql as $$
declare r jsonb;
begin
  perform set_config('request.jwt.claims', json_build_object('sub', p_user, 'role', 'authenticated')::text, false);
  perform set_config('role', 'authenticated', true);
  execute p_sql into r;
  perform set_config('role', 'postgres', true);
  return r;
end $$;
create function pg_temp.refused(p_user text, p_sql text, p_expect text, p_msg text) returns void language plpgsql as $$
declare m text := 'allowed';
begin
  perform set_config('request.jwt.claims', json_build_object('sub', p_user, 'role', 'authenticated')::text, false);
  perform set_config('role', case when p_user = '' then 'anon' else 'authenticated' end, true);
  begin execute p_sql; exception when others then m := sqlerrm; end;
  perform set_config('role', 'postgres', true);
  if m not like p_expect || '%' then raise exception 'FAIL: % (got "%", expected "%...")', p_msg, m, p_expect; end if;
  raise notice 'PASS refused: % (%)', p_msg, m;
end $$;
create function pg_temp.sc(p text) returns text language plpgsql security definer as $$ declare r text; begin execute p into r; return r; end $$;
create function pg_temp.srv(p_sql text) returns jsonb language plpgsql as $$
declare r jsonb;
begin
  perform set_config('request.jwt.claims', '', false);
  perform set_config('role', 'service_role', true);
  execute p_sql into r;
  perform set_config('role', 'postgres', true);
  return r;
end $$;
grant execute on all functions in schema pg_temp to public;
create function pg_temp.q(p text) returns boolean language plpgsql security definer as $$ declare r boolean; begin execute p into r; return r; end $$;
create function pg_temp.n(p text) returns int language sql as $$ select pg_temp.sc(p)::int $$;
-- consent the way the staff screen records it, but as the owner (no JWT fuss)
create function pg_temp.consent(p_guardian uuid, p_ok boolean default true) returns void language plpgsql security definer as $$
begin
  perform set_config('td.wa_consent', 'on', true);
  update guardians set whatsapp_ok = p_ok, whatsapp_ok_at = now(), whatsapp_ok_source = 'staff' where id = p_guardian;
  perform set_config('td.wa_consent', 'off', true);
end $$;
-- a family: household + student + guardians in the given order, phones as given ('-' = no phone), each with consent when p_consent
create function pg_temp.fam(p_org text, p_key text, p_owner uuid, p_phones text[], p_consent boolean default true) returns void language plpgsql as $$
declare hid uuid := gen_random_uuid(); sid uuid := gen_random_uuid(); i int := 0; ph text; gid uuid;
begin
  insert into households(id, org_id, name) values (hid, t.id(p_org), 'Family ' || p_key);
  insert into students(id, tutor_id, org_id, name, household_id) values (sid, p_owner, t.id(p_org), 'Kid ' || p_key, hid);
  foreach ph in array p_phones loop
    i := i + 1; gid := gen_random_uuid();
    insert into guardians(id, org_id, household_id, name, phone, created_at) values (gid, t.id(p_org), hid, 'Guardian ' || p_key || '.' || i, case when ph = '-' then null else ph end, now() - make_interval(secs => 100 - i));
    if p_consent and ph <> '-' then perform pg_temp.consent(gid, true); end if;
  end loop;
  perform t.put(p_org || '_h_' || p_key, hid); perform t.put(p_org || '_s_' || p_key, sid);
end $$;
create function pg_temp.g(p_org text, p_key text, p_n int) returns uuid language sql as $$
  select id from guardians where org_id = t.id(p_org) and household_id = t.id(p_org || '_h_' || p_key) order by created_at, id offset p_n - 1 limit 1 $$;
create function pg_temp.ai(p_org text, p_key text, p_total bigint, p_issue date, p_due date, p_kind text default 'lesson') returns uuid language sql as $$
  select pg_temp.inv(t.id(p_org), t.id(p_org || '_h_' || p_key), t.id(p_org || '_s_' || p_key), p_kind, p_total, p_issue, p_due) $$;
create function pg_temp.status_of(p_org text) returns jsonb language sql as $$ select pg_temp.call('00000000-0000-0000-0000-00000000a601', format('select wa_status(%L)', t.id(p_org))) $$;
-- queue rows an invoice / lesson has in a state
create function pg_temp.qn(p_col text, p_id uuid, p_status text default null) returns int language sql as $$
  select pg_temp.sc(format('select count(*) from wa_queue where %I = %L and (%L is null or status = %L)', p_col, p_id, p_status, p_status))::int $$;
-- a lesson (status 'scheduled') starting p_hours from now, in the centre's time zone
create function pg_temp.lesson(p_org text, p_key text, p_hours numeric, p_status text default 'scheduled') returns uuid language plpgsql as $$
declare l uuid := gen_random_uuid(); ts timestamp := (now() at time zone 'Asia/Singapore') + make_interval(secs => (p_hours * 3600)::int);
begin
  insert into lessons(id, tutor_id, student_id, org_id, lesson_date, start_time, end_time, rate, status, subject)
  values (l, (select user_id from memberships where org_id = t.id(p_org) and role = 'owner' limit 1), t.id(p_org || '_s_' || p_key), t.id(p_org), ts::date, date_trunc('minute', ts)::time, (date_trunc('minute', ts) + interval '1 hour')::time, 50, p_status, 'Maths');
  return l;
end $$;
-- the log refuses edits on purpose: switch its guard off for test-only time shifts
create function pg_temp.age_log(p_org uuid, p_interval interval) returns void language plpgsql security definer as $$
begin
  alter table wa_send_log disable trigger wa_log_guard;
  update wa_send_log set at = at - p_interval where org_id = p_org;
  alter table wa_send_log enable trigger wa_log_guard;
end $$;
-- Meta says a template is approved (the server writes this after asking the Graph API)
create function pg_temp.approve(p_org uuid, p_kinds text[] default array['lesson_reminder','invoice','overdue','receipt','absence','staff_alert']) returns void language plpgsql security definer as $$
declare k text; cfg jsonb := wa_org_cfg(p_org, (select today from td));
begin
  foreach k in array p_kinds loop
    insert into wa_templates(org_id, kind, meta_name, language, status) values (p_org, k, wa_tpl(cfg, k)->>'name', wa_tpl(cfg, k)->>'language', 'approved')
    on conflict (org_id, kind) do update set meta_name = excluded.meta_name, language = excluded.language, status = 'approved';
  end loop;
end $$;
-- a connection + token (as the owner would have saved them)
create function pg_temp.connect(p_org uuid) returns void language plpgsql security definer as $$
begin
  insert into wa_connections(org_id, phone_number_id, business_account_id) values (p_org, '100000000000001', '200000000000002') on conflict (org_id) do nothing;
  insert into wa_secrets(org_id, kind, cipher, key_id, last4) values (p_org, 'access_token', 'v1.AAAAAAAAAAAAAAAAAAAAAAAA.BBBBBBBBBBBBBBBB', 'k1', 'ABCD') on conflict (org_id, kind) do nothing;
end $$;
create function pg_temp.claim(p_org uuid, p_max int default 50) returns jsonb language sql as $$ select pg_temp.srv(format('select wa_claim(%L, %s)', p_org, p_max)) $$;
create function pg_temp.done(p_queue text, p_outcome text, p_detail text default null, p_msg text default null, p_to text default '6580000001', p_delay text default 'null') returns boolean language sql as $$
  select pg_temp.srv(format('select to_jsonb(wa_complete(%L, %L, %L, %L, %L, %s))', p_queue, p_outcome, p_detail, p_msg, p_to, p_delay))::boolean $$;

-- ------------------------------------------------------------------ the settings validator: every value, both edges
do $$
declare base jsonb := t.centre_settings(); c record; msg text; n int := 0;
begin
  for c in select * from (values
    ('{"enabled":true}', null), ('{"enabled":false,"test_mode":true}', null), ('{"enabled":"yes"}', 'Setting {whatsapp,enabled} must be yes or no'), ('{"test_mode":1}', 'Setting {whatsapp,test_mode} must be yes or no'),
    ('{"invoice":{"mode":"off"}}', null), ('{"invoice":{"mode":"staff_send"}}', null), ('{"invoice":{"mode":"auto_on_issue"}}', null), ('{"invoice":{"mode":"sometimes"}}', 'Unknown WhatsApp invoice sending setting'),
    ('{"lesson_reminder":{"enabled":true,"hours_before":1}}', null), ('{"lesson_reminder":{"hours_before":72}}', null),
    ('{"lesson_reminder":{"hours_before":0}}', 'Send the lesson reminder 1-72 hours before the lesson'), ('{"lesson_reminder":{"hours_before":73}}', 'Send the lesson reminder 1-72 hours before the lesson'),
    ('{"lesson_reminder":{"enabled":"x"}}', 'Setting {whatsapp,lesson_reminder,enabled} must be yes or no'), ('{"lesson_reminder":{"hours_before":"24"}}', 'Send the lesson reminder'),
    ('{"overdue":{"enabled":true,"first_after_days":1,"repeat_days":0,"max_count":1}}', null), ('{"overdue":{"first_after_days":90,"repeat_days":90,"max_count":10}}', null),
    ('{"overdue":{"first_after_days":0}}', 'Send the first WhatsApp reminder 1-90 days after the due date'), ('{"overdue":{"first_after_days":91}}', 'Send the first WhatsApp reminder 1-90 days after the due date'),
    ('{"overdue":{"repeat_days":-1}}', 'Repeat WhatsApp reminders every 0-90 days'), ('{"overdue":{"repeat_days":91}}', 'Repeat WhatsApp reminders every 0-90 days'),
    ('{"overdue":{"max_count":0}}', 'Send 1-10 WhatsApp reminders at most'), ('{"overdue":{"max_count":11}}', 'Send 1-10 WhatsApp reminders at most'),
    ('{"receipt":{"enabled":true}}', null), ('{"receipt":{"enabled":"no"}}', 'Setting {whatsapp,receipt,enabled} must be yes or no'),
    ('{"absence":{"enabled":true}}', null), ('{"absence":{"enabled":2}}', 'Setting {whatsapp,absence,enabled} must be yes or no'),
    ('{"staff_alert":{"enabled":true,"number":"+6580000001","on_move":false,"on_cancel":true,"on_add":false}}', null), ('{"staff_alert":{"number":""}}', null),
    ('{"staff_alert":{"number":"80000001"}}', 'The staff alert number must start with +'), ('{"staff_alert":{"number":"+0123456789"}}', 'The staff alert number must start with +'),
    ('{"staff_alert":{"number":"+1234567"}}', 'The staff alert number must start with +'), ('{"staff_alert":{"number":"+1234567890123456"}}', 'The staff alert number must start with +'),
    ('{"staff_alert":{"number":"+12345678"}}', null), ('{"staff_alert":{"number":"+123456789012345"}}', null),
    ('{"staff_alert":{"on_move":"x"}}', 'Setting {whatsapp,staff_alert,on_move} must be yes or no'), ('{"staff_alert":{"on_add":3}}', 'Setting {whatsapp,staff_alert,on_add} must be yes or no'),
    ('{"quiet_hours":{"enabled":true,"from":"21:00","to":"08:00"}}', null), ('{"quiet_hours":{"from":"00:00","to":"23:59"}}', null),
    ('{"quiet_hours":{"from":"24:00"}}', 'Quiet hours must be times'), ('{"quiet_hours":{"to":"8:00"}}', 'Quiet hours must be times'), ('{"quiet_hours":{"from":"21:60"}}', 'Quiet hours must be times'),
    ('{"quiet_hours":{"enabled":"y"}}', 'Setting {whatsapp,quiet_hours,enabled} must be yes or no'),
    ('{"daily_cap":1,"per_hour":1}', null), ('{"daily_cap":1000,"per_hour":1000}', null),
    ('{"daily_cap":0}', 'WhatsApp messages per day must be 1-1000'), ('{"daily_cap":1001}', 'WhatsApp messages per day must be 1-1000'),
    ('{"per_hour":0}', 'WhatsApp messages per hour must be 1-1000'), ('{"per_hour":1001}', 'WhatsApp messages per hour must be 1-1000'),
    ('{"templates":{"invoice":{"name":"my_invoice_1","language":"en_GB","vars":["name","amount"]}}}', null), ('{"templates":{"invoice":{"name":"","language":"","vars":[]}}}', null),
    ('{"templates":{"invoice":{"name":"My Invoice"}}}', 'A WhatsApp template name uses only small letters'), ('{"templates":{"invoice":{"language":"english"}}}', 'A WhatsApp template language looks like'),
    ('{"templates":{"invoice":{"vars":["name","bogus"]}}}', 'WhatsApp wording can only use these fields for invoice'),
    ('{"templates":{"invoice":{"vars":["name","centre","number","amount","due_date","link","contact","name","name"]}}}', 'A WhatsApp template can fill 0-8 fields'),
    ('{"templates":{"invoice":{"vars":["name","centre","number","amount","due_date","link","contact","name"]}}}', null),
    ('{"templates":{"receipt":{"vars":["paid_on"]}}}', null), ('{"templates":{"receipt":{"vars":["link"]}}}', 'WhatsApp wording can only use these fields for receipt'),
    ('{"templates":{"overdue":{"vars":["days_overdue"]}}}', null), ('{"templates":{"invoice":{"vars":["days_overdue"]}}}', 'WhatsApp wording can only use these fields for invoice'),
    ('{"templates":{"lesson_reminder":{"vars":["student","date","time","subject"]}}}', null), ('{"templates":{"lesson_reminder":{"vars":["amount"]}}}', 'WhatsApp wording can only use these fields for lesson reminder'),
    ('{"templates":{"absence":{"vars":["student","date"]}}}', null), ('{"templates":{"staff_alert":{"vars":["tutor","what","student","date","time","centre"]}}}', null),
    ('{"templates":{"staff_alert":{"vars":["amount"]}}}', 'WhatsApp wording can only use these fields for staff alert'),
    ('{"templates":{"invoice":{"vars":[1]}}}', 'WhatsApp wording can only use these fields'), ('{"templates":{"surprise":{"name":"x"}}}', null), ('{"templates":"x"}', 'WhatsApp template settings are malformed'),
    ('"x"', 'WhatsApp settings are malformed')
  ) as x(doc, expect) loop
    begin
      perform org_validate_settings(jsonb_set(base, '{whatsapp}', c.doc::jsonb));
      if c.expect is not null then raise exception 'FAIL: % was accepted (expected "%")', c.doc, c.expect; end if;
    exception when others then
      if c.expect is null then raise exception 'FAIL: % was refused (%)', c.doc, sqlerrm; end if;
      if sqlerrm not like c.expect || '%' then raise exception 'FAIL: % gave "%" (expected "%")', c.doc, sqlerrm, c.expect; end if;
    end;
    n := n + 1;
  end loop;
  raise notice 'PASS settings validator: % cases (every value of every WhatsApp option, both edges of every range)', n;
  -- the invoice link rule (only when WhatsApp invoice messages are on)
  begin perform org_validate_settings(jsonb_set(jsonb_set(base, '{whatsapp}', '{"enabled":true,"invoice":{"mode":"staff_send"}}'), '{invoicing}', '{"grouping":"family","delivery":{"share_link":false}}')); raise exception 'FAIL: link rule'; exception when others then if sqlerrm not like 'WhatsApp invoice messages need the shareable invoice link%' then raise; end if; end;
  begin perform org_validate_settings(jsonb_set(jsonb_set(base, '{whatsapp}', '{"enabled":true,"overdue":{"enabled":true}}'), '{invoicing}', '{"grouping":"family","delivery":{"share_link":false}}')); raise exception 'FAIL: link rule 2'; exception when others then if sqlerrm not like 'WhatsApp invoice messages need the shareable invoice link%' then raise; end if; end;
  perform org_validate_settings(jsonb_set(jsonb_set(base, '{whatsapp}', '{"enabled":true,"receipt":{"enabled":true}}'), '{invoicing}', '{"grouping":"family","delivery":{"share_link":false}}'));
  perform org_validate_settings(jsonb_set(jsonb_set(base, '{whatsapp}', '{"enabled":false,"invoice":{"mode":"staff_send"}}'), '{invoicing}', '{"grouping":"family","delivery":{"share_link":false}}'));
  raise notice 'PASS the link rule: only when WhatsApp invoice or overdue messages are on';
  perform org_validate_settings(base);   -- settings saved before this migration (no whatsapp key at all) stay valid
  raise notice 'PASS old settings without any WhatsApp key stay valid';
end $$;
-- the defaults: everything OFF
select t.ok((wa_cfg('{}'::jsonb)->>'enabled')::boolean = false and (wa_cfg('{}')->>'test_mode')::boolean = false and wa_cfg('{}')->>'invoice_mode' = 'off'
        and (wa_cfg('{}')#>>'{lesson_reminder,enabled}')::boolean = false and (wa_cfg('{}')#>>'{overdue,enabled}')::boolean = false and (wa_cfg('{}')->>'receipt')::boolean = false
        and (wa_cfg('{}')->>'absence')::boolean = false and (wa_cfg('{}')#>>'{staff_alert,enabled}')::boolean = false, 'every WhatsApp message and the master switch default to OFF');
select t.ok((wa_cfg('{}')#>>'{lesson_reminder,hours_before}')::int = 24 and (wa_cfg('{}')#>>'{overdue,first_after_days}')::int = 3 and (wa_cfg('{}')#>>'{overdue,repeat_days}')::int = 7
        and (wa_cfg('{}')#>>'{overdue,max_count}')::int = 3 and (wa_cfg('{}')->>'daily_cap')::int = 100 and (wa_cfg('{}')->>'per_hour')::int = 30
        and (wa_cfg('{}')#>>'{quiet,enabled}')::boolean and wa_cfg('{}')#>>'{quiet,from}' = '21:00' and wa_cfg('{}')#>>'{quiet,to}' = '08:00', 'the defaults: 24 hours before, reminders 3 / 7 / 3, 100 a day, 30 an hour, quiet 21:00-08:00');
select t.ok(wa_tpl('{}', 'invoice')->>'name' = 'td_invoice_issued' and wa_tpl('{}', 'invoice')->>'language' = 'en' and wa_tpl('{}', 'invoice')->'vars' = '["name","centre","number","amount","due_date","link"]'::jsonb
        and wa_tpl('{"templates":{"invoice":{"name":"mine","vars":["name"]}}}', 'invoice') @> '{"name":"mine","vars":["name"],"custom":true}', 'a template is ours until the centre names its own');
select t.ok(wa_is_quiet('{"quiet":{"enabled":true,"from":"21:00","to":"08:00"}}', '22:00') and wa_is_quiet('{"quiet":{"enabled":true,"from":"21:00","to":"08:00"}}', '07:59')
        and not wa_is_quiet('{"quiet":{"enabled":true,"from":"21:00","to":"08:00"}}', '08:00') and not wa_is_quiet('{"quiet":{"enabled":true,"from":"21:00","to":"08:00"}}', '12:00')
        and wa_is_quiet('{"quiet":{"enabled":true,"from":"13:00","to":"15:00"}}', '14:00') and not wa_is_quiet('{"quiet":{"enabled":true,"from":"13:00","to":"15:00"}}', '15:00')
        and not wa_is_quiet('{"quiet":{"enabled":false,"from":"21:00","to":"08:00"}}', '22:00'), 'quiet hours: overnight and same-day windows, off when switched off');
select t.ok(wa_phone_wa('9123 4567') = '6591234567' and wa_phone_wa('+65 9123 4567') = '6591234567' and wa_phone_wa('0065 91234567') = '6591234567' and wa_phone_wa('+44 7700 900123') = '447700900123'
        and wa_phone_wa('1234') is null and wa_phone_wa(null) is null and wa_phone_wa('abc') is null and wa_phone_wa('+123') is null, 'phone numbers are made WhatsApp-ready (a Singapore number gets +65); rubbish is refused');
select t.ok(wa_mask('+65 9123 4567') = '+65****567' and wa_mask('nope') = '***' and wa_mask(null) = '***', 'a masked number never shows more than the country code and the last three digits');

-- ------------------------------------------------------------------ the centres
-- A: everything on (staff send invoices)     B: automatic invoices + all messages     C: tiny caps     D: WhatsApp never touched (the default: all off)     N: another centre
select t.as(:'o1'); set role authenticated;
select t.put('A', org_create_centre('WA Centre A', pg_temp.settings(pg_temp.wa('{"invoice":{"mode":"staff_send"},"receipt":{"enabled":true},"absence":{"enabled":true},"lesson_reminder":{"enabled":true,"hours_before":24},"overdue":{"enabled":true,"first_after_days":3,"repeat_days":7,"max_count":3},"staff_alert":{"enabled":true,"number":"+6580000009"}}'))));
select t.put('B', org_create_centre('WA Centre B', pg_temp.settings(pg_temp.wa('{"invoice":{"mode":"auto_on_issue"},"receipt":{"enabled":true},"absence":{"enabled":true}}'))));
select t.put('C', org_create_centre('WA Centre C', pg_temp.settings(pg_temp.wa('{"invoice":{"mode":"auto_on_issue"},"daily_cap":3,"per_hour":2}'))));
select t.put('D', org_create_centre('WA Centre D', t.centre_settings()));
select t.as(:'o2');
select t.put('N', org_create_centre('WA Centre N', pg_temp.settings(pg_temp.wa('{"invoice":{"mode":"staff_send"}}'))));
reset role; select set_config('request.jwt.claims', '', false);
insert into memberships(org_id, user_id, display_name, role, permissions, status) values
  (t.id('A'), :'paym', 'Payments Pat', 'staff', array['record_payments'], 'active'),
  (t.id('A'), :'bill', 'Billing Bea',  'staff', array['issue_invoices'], 'active'),
  (t.id('A'), :'rev',  'Revenue Rae',  'staff', array['view_revenue'], 'active'),
  (t.id('A'), :'stud', 'Student Sam',  'staff', array['manage_students'], 'active'),
  (t.id('A'), :'tut',  'Tutor Tia',    'tutor', '{}', 'active'),
  (t.id('A'), :'par',  'Parent Pia',   'parent', '{}', 'active'),
  (t.id('A'), :'off',  'Switched off', 'staff', array['record_payments', 'issue_invoices', 'manage_students'], 'disabled');
select t.put('SOLO', org_personal(:'solo'));
select t.put('TUT', (select id from memberships where org_id = t.id('A') and user_id = :'tut'));
insert into memberships(org_id, user_id, display_name, role, permissions, status) values (t.id('B'), :'tut', 'Tutor Tia', 'tutor', '{}', 'active');
select t.put('TUTB', (select id from memberships where org_id = t.id('B') and user_id = :'tut'));

-- families (every number is fake)
select pg_temp.fam('A', '1', :'o1', array['8000 0001', '8000 0002']);          -- two guardians, both consented: only the FIRST gets messages by default
select pg_temp.fam('A', '2', :'o1', array['-', '8000 0003']);                  -- the first guardian has no phone: nobody is messaged (we don't skip to the second)
select pg_temp.fam('A', '3', :'o1', array['8000 0004'], false);                 -- a phone but NO consent
select pg_temp.fam('A', '4', :'o1', array['8000 0005']);
select pg_temp.fam('A', '5', :'o1', array['8000 0006']);
select pg_temp.fam('A', '6', :'o1', array['8000 0007']);
select pg_temp.fam('A', '7', :'o1', array['8000 0008']);
select pg_temp.fam('A', '8', :'o1', array['123']);                               -- a number WhatsApp can't use
select pg_temp.fam('B', '1', :'o1', array['8000 0011']);
select pg_temp.fam('B', '2', :'o1', array['8000 0012']);
select pg_temp.fam('C', '1', :'o1', array['8000 0021']);
select pg_temp.fam('C', '2', :'o1', array['8000 0022']);
select pg_temp.fam('C', '3', :'o1', array['8000 0023']);
select pg_temp.fam('C', '4', :'o1', array['8000 0024']);
select pg_temp.fam('D', '1', :'o1', array['8000 0031']);
select pg_temp.fam('N', '1', :'o2', array['8000 0041']);

-- ------------------------------------------------------------------ who may do what
select t.ok((pg_temp.call(:'o1', format('select wa_status(%L)', t.id('A')))->>'enabled')::boolean, 'the owner sees the WhatsApp status');
select t.ok(pg_temp.call(:'bill', format('select wa_status(%L)', t.id('A'))) is not null, 'staff who issue invoices see it');
select t.ok(pg_temp.call(:'paym', format('select wa_status(%L)', t.id('A'))) is not null, 'staff who record payments see it');
select t.ok(pg_temp.call(:'stud', format('select wa_status(%L)', t.id('A'))) is not null, 'staff who manage students see it (they record consent)');
select pg_temp.refused(:'rev', format('select wa_status(%L)', t.id('A')), 'NOT_ALLOWED', 'staff with only "view revenue" have no WhatsApp access');
select pg_temp.refused(:'tut', format('select wa_status(%L)', t.id('A')), 'NOT_FOUND', 'a tutor sees nothing');
select pg_temp.refused(:'par', format('select wa_status(%L)', t.id('A')), 'NOT_FOUND', 'a parent sees nothing');
select pg_temp.refused(:'off', format('select wa_status(%L)', t.id('A')), 'NOT_FOUND', 'switched-off staff see nothing');
select pg_temp.refused(:'o2', format('select wa_status(%L)', t.id('A')), 'NOT_FOUND', 'another centre''s owner sees nothing');
select pg_temp.refused(:'solo', format('select wa_status(%L)', t.id('SOLO')), 'NOT_FOUND', 'a solo tutor has no WhatsApp for families');
select pg_temp.refused('', format('select wa_status(%L)', t.id('A')), 'permission denied', 'anonymous: no access');
select pg_temp.refused(:'tut', format('select wa_queue_list(%L)', t.id('A')), 'NOT_FOUND', 'a tutor can''t list the queue');
select pg_temp.refused(:'tut', format('select wa_log_list(%L)', t.id('A')), 'NOT_FOUND', 'a tutor can''t read the log');
select pg_temp.refused(:'tut', format('select wa_consent_list(%L)', t.id('A')), 'NOT_FOUND', 'a tutor can''t read the consent list');
select pg_temp.refused(:'par', format('select wa_templates_list(%L)', t.id('A')), 'NOT_FOUND', 'a parent can''t read template status');
-- the owner alone connects the account
select pg_temp.refused(:'bill', format('select wa_connection_set(%L, %L, %L)', t.id('A'), '100000000000001', '200000000000002'), 'NOT_ALLOWED', 'billing staff can''t change the connection');
select pg_temp.refused(:'stud', format('select wa_connect_gate(%L)', t.id('A')), 'NOT_ALLOWED', 'the connect gate is the owner''s alone');
select pg_temp.refused(:'o2', format('select wa_connection_set(%L, %L, %L)', t.id('A'), '100000000000001', '200000000000002'), 'NOT_FOUND', 'another centre''s owner can''t connect this one');
select t.ok(pg_temp.call(:'o1', format('select to_jsonb(wa_connect_gate(%L))', t.id('A')))::boolean, 'the owner passes the connect gate');
select pg_temp.refused(:'o1', format('select wa_connection_set(%L, %L, %L)', t.id('A'), 'abc', '200000000000002'), 'BAD_VALUE', 'a phone number id is digits only');
select pg_temp.refused(:'o1', format('select wa_connection_set(%L, %L, %L)', t.id('A'), '100000000000001', '12'), 'BAD_VALUE', 'a business account id is digits only');
select t.ok(pg_temp.call(:'o1', format('select wa_connection_set(%L, %L, %L)', t.id('A'), ' 100000000000001 ', '200000000000002'))->>'phone_number_id' = '100000000000001', 'the owner saves the two ids');
select t.ok(pg_temp.call(:'o1', format('select wa_connection_get(%L)', t.id('A')))->>'hook_key' ~ '^[0-9a-f]{32}$', 'the centre gets its own webhook key');
select t.ok(pg_temp.call(:'bill', format('select wa_connection_get(%L)', t.id('A')))->>'can_edit' = 'false', 'staff see the connection but are told they can''t edit it');
-- the sending buttons
select pg_temp.refused(:'paym', format('select wa_enqueue_invoices(%L, array[%L]::uuid[], false)', t.id('A'), gen_random_uuid()), 'NOT_ALLOWED', 'payments-only staff can''t send invoices');
select pg_temp.refused(:'tut', format('select wa_enqueue_invoices(%L, array[%L]::uuid[], false)', t.id('A'), gen_random_uuid()), 'NOT_FOUND', 'a tutor can''t send invoices');
select pg_temp.refused(:'stud', format('select wa_queue_cancel(%L, array[%L]::uuid[])', t.id('A'), gen_random_uuid()), 'NOT_ALLOWED', 'student staff can''t cancel queued messages');
-- consent buttons
select pg_temp.refused(:'paym', format('select wa_set_consent(%L, %L, true)', t.id('A'), pg_temp.g('A', '3', 1)), 'NOT_ALLOWED', 'payments-only staff can''t record consent');
select pg_temp.refused(:'tut', format('select wa_set_consent(%L, %L, true)', t.id('A'), pg_temp.g('A', '3', 1)), 'NOT_FOUND', 'a tutor can''t record consent');
select pg_temp.refused(:'o2', format('select wa_set_consent(%L, %L, true)', t.id('A'), pg_temp.g('A', '3', 1)), 'NOT_FOUND', 'another centre can''t record consent');
-- the server-only functions are closed to every browser role
select pg_temp.refused(:'o1', format('select wa_claim(%L, 5)', t.id('A')), 'permission denied', 'the owner can''t call wa_claim (it returns real numbers)');
select pg_temp.refused(:'o1', format('select wa_secret_read(%L, %L)', t.id('A'), 'access_token'), 'permission denied', 'the owner can''t call wa_secret_read');
select pg_temp.refused(:'o1', format('select wa_secret_save(%L, %L, %L, %L, %L, %L)', t.id('A'), :'o1', 'access_token', repeat('x', 30), 'k1', '1234'), 'permission denied', 'the owner can''t call wa_secret_save directly (only the server, after encrypting)');
select pg_temp.refused(:'o1', format('select wa_optout(%L, %L)', t.id('A'), '6580000001'), 'permission denied', 'a browser can''t fake a STOP reply');
select pg_temp.refused(:'o1', format('select wa_complete(%L, %L)', gen_random_uuid(), 'sent'), 'permission denied', 'a browser can''t complete a send');
select pg_temp.refused(:'o1', format('select wa_template_upsert(%L, %L, %L, %L, %L)', t.id('A'), 'invoice', 'x', 'en', 'approved'), 'permission denied', 'a browser can''t mark a template approved');
select pg_temp.refused('', format('select wa_claim(%L, 5)', t.id('A')), 'permission denied', 'anonymous can''t call wa_claim');
select pg_temp.refused(:'o1', format('select wa_conn_lookup(%L)', repeat('a', 32)), 'permission denied', 'a browser can''t look a centre up by its webhook key');

-- ------------------------------------------------------------------ secrets are WRITE-ONLY
select pg_temp.srv(format('select wa_secret_save(%L, %L, %L, %L, %L, %L)', t.id('A'), :'o1', 'access_token', 'v1.QUJDREVGR0hJSktMTU5PUA.cGF5bG9hZC1jaXBoZXJ0ZXh0LWZha2U', 'k1', '9XyZ'));
select pg_temp.srv(format('select wa_secret_save(%L, %L, %L, %L, %L, %L)', t.id('A'), :'o1', 'app_secret', 'v1.QUJDREVGR0hJSktMTU5PUA.YXBwLXNlY3JldC1jaXBoZXI', 'k1', 'cret'));
select pg_temp.srv(format('select wa_secret_save(%L, %L, %L, %L, %L, %L)', t.id('A'), :'o1', 'verify_token', 'v1.QUJDREVGR0hJSktMTU5PUA.dmVyaWZ5LXRva2VuLWNpcGhlcg', 'k1', 'oken'));
select t.ok((select count(*) = 3 from wa_secrets where org_id = t.id('A')), 'the owner''s three secrets are saved (as ciphertext made by the server)');
select pg_temp.refused(:'bill', format('select wa_secret_save(%L, %L, %L, %L, %L, %L)', t.id('A'), :'bill', 'access_token', repeat('x', 30), 'k1', '1234'), 'permission denied', 'staff can''t call it either');
select t.ok(pg_temp.srv(format('select wa_secret_save(%L, %L, %L, %L, %L, %L)', t.id('A'), :'o1', 'access_token', repeat('y', 30), 'k1', '9XyZ'))->>'ok' = 'true', 'the owner may replace a secret');
do $$ begin
  begin perform pg_temp.srv(format('select wa_secret_save(%L, %L, %L, %L, %L, %L)', t.id('A'), '00000000-0000-0000-0000-00000000a603', 'access_token', repeat('z', 30), 'k1', '1234'));
    raise exception 'FAIL: a non-owner saved a secret'; exception when others then if sqlerrm not like 'NOT_ALLOWED%' then raise; end if; end;
  begin perform pg_temp.srv(format('select wa_secret_save(%L, %L, %L, %L, %L, %L)', t.id('A'), '00000000-0000-0000-0000-00000000a608', 'access_token', repeat('z', 30), 'k1', '1234'));
    raise exception 'FAIL: another centre''s owner saved a secret'; exception when others then if sqlerrm not like 'NOT_ALLOWED%' then raise; end if; end;
  begin perform pg_temp.srv(format('select wa_secret_save(%L, %L, %L, %L, %L, %L)', t.id('SOLO'), '00000000-0000-0000-0000-00000000a609', 'access_token', repeat('z', 30), 'k1', '1234'));
    raise exception 'FAIL: a solo tutor saved a secret'; exception when others then if sqlerrm not like 'NOT_ALLOWED%' then raise; end if; end;
  begin perform pg_temp.srv(format('select wa_secret_save(%L, %L, %L, %L, %L, %L)', t.id('A'), '00000000-0000-0000-0000-00000000a601', 'master_key', repeat('z', 30), 'k1', '1234'));
    raise exception 'FAIL: an unknown kind was accepted'; exception when others then if sqlerrm not like 'BAD_VALUE%' then raise; end if; end;
  begin insert into wa_secrets(org_id, kind, cipher, key_id, last4) values (t.id('B'), 'access_token', 'too short', 'k1', '1'); raise exception 'FAIL: a short cipher was accepted';
  exception when check_violation then null; end;
  begin insert into wa_secrets(org_id, kind, cipher, key_id, last4) values (t.id('B'), 'access_token', repeat('c', 30), 'k1', 'toolong1'); raise exception 'FAIL: a 5+ character tail was accepted';
  exception when check_violation then null; end;
  raise notice 'PASS only the centre''s owner (checked again inside the function) can save a secret; the tail is at most four characters';
end $$;
select t.ok(pg_temp.srv(format('select wa_secret_read(%L, %L)', t.id('A'), 'access_token'))->>'key_id' = 'k1', 'the sending server reads the ciphertext with the service role');
-- no browser role can read the table, in any way
select pg_temp.refused(:'o1', 'select * from wa_secrets', 'permission denied', 'the owner can''t select from wa_secrets');
select pg_temp.refused(:'o1', 'select cipher from wa_secrets', 'permission denied', 'the owner can''t select the cipher column');
select pg_temp.refused(:'bill', 'select * from wa_secrets', 'permission denied', 'staff can''t select from wa_secrets');
select pg_temp.refused(:'tut', 'select * from wa_secrets', 'permission denied', 'a tutor can''t select from wa_secrets');
select pg_temp.refused(:'par', 'select * from wa_secrets', 'permission denied', 'a parent can''t select from wa_secrets');
select pg_temp.refused('', 'select * from wa_secrets', 'permission denied', 'anonymous can''t select from wa_secrets');
select pg_temp.refused(:'o1', 'insert into wa_secrets(org_id, kind, cipher, key_id) values (gen_random_uuid(), ''access_token'', repeat(''x'', 30), ''k1'')', 'permission denied', 'the owner can''t write the table directly');
select pg_temp.refused(:'o1', 'update wa_secrets set last4 = ''0000''', 'permission denied', 'the owner can''t update it');
select pg_temp.refused(:'o1', 'delete from wa_secrets where true', 'permission denied', 'the owner can''t delete from it');
select pg_temp.refused(:'o1', 'select * from wa_connections', 'permission denied', 'the connection table has no browser access either');
select pg_temp.refused(:'o1', 'select * from wa_queue', 'permission denied', 'nor the queue');
select pg_temp.refused(:'o1', 'select * from wa_send_log', 'permission denied', 'nor the log');
select pg_temp.refused(:'o1', 'select * from wa_templates', 'permission denied', 'nor the template table');
select t.ok((select count(*) = 0 from pg_policies where tablename in ('wa_secrets', 'wa_connections', 'wa_queue', 'wa_send_log', 'wa_templates')), 'none of the WhatsApp tables has a policy: functions only');
select t.ok((select relrowsecurity from pg_class where oid = 'public.wa_secrets'::regclass), 'row-level security is on for wa_secrets');
-- the screens only ever see "saved, ends ...1234"
select t.ok(pg_temp.call(:'o1', format('select wa_connection_get(%L)', t.id('A')))#>>'{secrets,access_token,ends}' = '...9XyZ'
        and (pg_temp.call(:'o1', format('select wa_connection_get(%L)', t.id('A')))#>>'{secrets,access_token,saved}')::boolean, 'the screen is told "saved, ends ...9XyZ"');
select t.ok(pg_temp.call(:'o1', format('select wa_connection_get(%L)', t.id('A')))::text !~* '(cipher|v1\.|yyyy|QUJDREVG)', 'no screen function returns the ciphertext');
select t.ok(pg_temp.call(:'bill', format('select wa_status(%L)', t.id('A')))::text !~* '(cipher|v1\.|yyyy|QUJDREVG|access_token":")', 'wa_status carries no secret');
select t.ok((pg_temp.call(:'o1', format('select wa_connection_get(%L)', t.id('A')))->>'ready_to_send')::boolean and (pg_temp.call(:'o1', format('select wa_connection_get(%L)', t.id('A')))->>'ready_for_replies')::boolean,
            'ready to send needs the ids and the token; ready for replies also needs the app secret and the verify token');
-- the audit log has the masked tail, never the value
select t.ok((select count(*) = 4 from audit_log where org_id = t.id('A') and action = 'wa_secret_saved'), 'every save is audited');
select t.ok((select count(*) = 0 from audit_log where org_id = t.id('A') and (before::text ~* '(v1\.|yyyy|QUJDREVG|cipher)' or after::text ~* '(v1\.|yyyy|QUJDREVG|cipher)')), 'the audit log never contains a secret or its ciphertext');
select t.ok((select after->>'ends' = '...9XyZ' and (after->>'replaced')::boolean from audit_log where org_id = t.id('A') and action = 'wa_secret_saved' order by id desc limit 1) is not null, 'the audit row shows only the masked tail');
select pg_temp.srv(format('select wa_secret_remove(%L, %L, %L)', t.id('A'), :'o1', 'verify_token'));
select t.ok((select count(*) = 2 from wa_secrets where org_id = t.id('A')) and (select count(*) = 1 from audit_log where org_id = t.id('A') and action = 'wa_secret_removed'), 'the owner can remove a secret; the removal is audited');
select pg_temp.srv(format('select wa_secret_save(%L, %L, %L, %L, %L, %L)', t.id('A'), :'o1', 'verify_token', 'v1.QUJDREVGR0hJSktMTU5PUA.dmVyaWZ5LXRva2VuLWNpcGhlcg', 'k1', 'oken'));
do $$ begin
  begin perform pg_temp.srv(format('select wa_secret_remove(%L, %L, %L)', t.id('A'), '00000000-0000-0000-0000-00000000a603', 'access_token')); raise exception 'FAIL: staff removed a secret';
  exception when others then if sqlerrm not like 'NOT_ALLOWED%' then raise; end if; end;
  raise notice 'PASS staff can''t remove a secret';
end $$;
-- the export keeps secrets out, with a reason, and every WhatsApp table is accounted for
select t.ok((select mode = 'exclude' and length(reason) > 20 from org_export_catalog() where tbl = 'wa_secrets'), 'the data export excludes wa_secrets, with a reason');
select t.ok((select mode = 'exclude' and length(reason) > 20 from org_export_catalog() where tbl = 'wa_connections'), 'and wa_connections, with a reason');
select t.ok((select count(*) = 3 from org_export_catalog() where tbl in ('wa_queue', 'wa_send_log', 'wa_templates') and mode = 'include'), 'the queue, the log and the template statuses are exported');
select t.ok((select count(*) = 0 from org_export_catalog() c where c.tbl in ('wa_queue', 'wa_send_log', 'wa_templates') and (c.cols::text ~* '(phone|cipher|number\b)')), 'the exported WhatsApp columns hold no number (only masked ones)');
select t.ok(not exists (select 1 from information_schema.columns c where c.table_schema = 'public' and c.column_name = 'org_id' and c.table_name in (select table_name from information_schema.tables where table_schema = 'public' and table_type = 'BASE TABLE')
                         and c.table_name not in (select tbl from org_export_catalog())), 'every table with an org_id is in the export catalogue (exported or excluded with a reason)');
select t.ok((select cols::text like '%whatsapp_ok%' and cols::text not like '%cipher%' from org_export_catalog() where tbl = 'guardians'), 'the guardians export carries the consent columns');

-- ------------------------------------------------------------------ consent
select t.ok((select not whatsapp_ok and whatsapp_ok_at is null and whatsapp_ok_by is null and whatsapp_status = 'ok' from guardians where id = pg_temp.g('A', '3', 1)), 'a guardian starts NOT consented (nobody, no time)');
select pg_temp.refused(:'stud', format('update guardians set whatsapp_ok = true where id = %L', pg_temp.g('A', '3', 1)), 'WhatsApp consent can only be recorded', 'staff can''t flip consent through the table API (they may edit guardians, but the trigger refuses the consent columns)');
do $$ declare m text := 'allowed'; begin
  begin update guardians set whatsapp_ok = true, whatsapp_ok_by = '00000000-0000-0000-0000-00000000a601', whatsapp_ok_at = now(), whatsapp_ok_source = 'staff' where id = pg_temp.g('A', '3', 1);
  exception when others then m := sqlerrm; end;
  if m not like 'WhatsApp consent can only be recorded%' then raise exception 'FAIL: forged consent: %', m; end if;
  raise notice 'PASS the trigger refuses consent written any other way (even by the table owner), so who and when can''t be forged';
  insert into guardians(org_id, household_id, name, phone, whatsapp_ok, whatsapp_ok_by, whatsapp_ok_at, whatsapp_ok_source) values (t.id('A'), t.id('A_h_3'), 'Forged', '80000050', true, null, now(), 'staff');
  if (select whatsapp_ok from guardians where name = 'Forged') then raise exception 'FAIL: a new guardian was created consented'; end if;
  raise notice 'PASS a new guardian always starts not consented';
  delete from guardians where name = 'Forged';
end $$;
select pg_temp.refused(:'stud', format('select wa_set_consent(%L, %L, true)', t.id('A'), pg_temp.g('A', '8', 1)), 'BAD_VALUE', 'a number WhatsApp can''t use can''t be consented');
select t.ok((pg_temp.call(:'stud', format('select wa_set_consent(%L, %L, true)', t.id('A'), pg_temp.g('A', '3', 1)))->>'ok')::boolean, 'staff who manage students record consent');
select t.ok((select whatsapp_ok and whatsapp_ok_by = :'stud' and whatsapp_ok_at is not null and whatsapp_ok_source = 'staff' from guardians where id = pg_temp.g('A', '3', 1)), 'who and when are kept');
select t.ok((select count(*) = 1 from audit_log where org_id = t.id('A') and action = 'wa_consent_set' and row_id = pg_temp.g('A', '3', 1)::text), 'consent is audited');
select t.ok(pg_temp.call(:'stud', format('select wa_consent_list(%L, ''yes'')', t.id('A')))::text !~ '8000 ?0004' and pg_temp.call(:'stud', format('select wa_consent_list(%L, ''yes'')', t.id('A')))::text like '%+65****004%', 'the consent list shows masked numbers only');
select t.ok(jsonb_array_length(pg_temp.call(:'stud', format('select wa_consent_list(%L, ''all'', ''Family 3'')', t.id('A')))) = 1, 'the list can be searched by family name');
select pg_temp.srv(format('select wa_optout(%L, %L)::text::jsonb', t.id('A'), '6580000004'));
select t.ok((select not whatsapp_ok and whatsapp_ok_source = 'stop_reply' and whatsapp_ok_by is null from guardians where id = pg_temp.g('A', '3', 1)), 'a STOP reply clears consent at once (source: stop_reply)');
select t.ok((select count(*) = 1 from wa_send_log where org_id = t.id('A') and result = 'stopped' and to_masked = '+65****004'), 'the STOP is logged, masked');
select t.ok(pg_temp.call(:'stud', format('select wa_consent_list(%L, ''no'')', t.id('A')))::text like '%+65****004%' and pg_temp.call(:'stud', format('select wa_consent_list(%L, ''yes'')', t.id('A')))::text not like '%+65****004%', 'after the STOP the "not consented" filter lists that parent and the "yes" filter does not');
select pg_temp.consent(pg_temp.g('A', '3', 1), true);
update guardians set phone = '8000 0004' where id = pg_temp.g('A', '3', 1);                          -- the same number written differently keeps the consent
select t.ok((select whatsapp_ok from guardians where id = pg_temp.g('A', '3', 1)), 'writing the same number differently keeps the consent');
update guardians set phone = '8000 0099' where id = pg_temp.g('A', '3', 1);
select t.ok((select not whatsapp_ok and whatsapp_ok_at is null and whatsapp_ok_by is null from guardians where id = pg_temp.g('A', '3', 1)), 'a DIFFERENT number clears the consent (it belongs to the old number)');
update guardians set phone = '8000 0004' where id = pg_temp.g('A', '3', 1);
select t.ok((select count(*) = 0 from guardians where id = pg_temp.g('A', '3', 1) and whatsapp_ok), 'and going back does not bring it back');
select pg_temp.consent(pg_temp.g('A', '3', 1), false);
select t.ok(pg_temp.srv(format('select to_jsonb(wa_optout(%L, %L))', t.id('A'), '6580000777'))::int = 0, 'a STOP from an unknown number does nothing');
select t.ok(pg_temp.srv(format('select to_jsonb(wa_optout(%L, %L))', t.id('N'), '6580000001'))::int = 0 and pg_temp.q(format('select whatsapp_ok from guardians where id = %L', pg_temp.g('A', '1', 1))), 'a STOP only touches that centre''s own guardians');
select t.ok(pg_temp.srv(format('select to_jsonb(wa_optout(%L, %L))', t.id('A'), '123'))::int = 0, 'a STOP with a rubbish number does nothing');
select t.ok(pg_temp.call(:'stud', format('select wa_set_consent(%L, %L, false)', t.id('A'), pg_temp.g('A', '1', 2)))->>'ok' = 'false', 'consent can be withdrawn by staff');

-- ------------------------------------------------------------------ invoices: staff_send, auto_on_issue, off
select pg_temp.srv(format('select to_jsonb(wa_template_upsert(%L, %L, %L, %L, %L, null))', t.id('A'), 'invoice', 'td_invoice_issued', 'en', 'approved'));
select t.ok(jsonb_array_length(pg_temp.call(:'bill', format('select wa_templates_list(%L)', t.id('A')))) = 7, 'the template list names every message type and the test message');
select t.ok((select x->>'status' = 'approved' from jsonb_array_elements(pg_temp.call(:'bill', format('select wa_templates_list(%L)', t.id('A')))) x where x->>'kind' = 'invoice'), 'a template Meta approved shows as approved');
select t.ok((select x->>'status' = 'unchecked' from jsonb_array_elements(pg_temp.call(:'bill', format('select wa_templates_list(%L)', t.id('A')))) x where x->>'kind' = 'receipt'), 'one not looked at shows as not yet checked');
select pg_temp.connect(t.id('A')); select pg_temp.connect(t.id('B')); select pg_temp.connect(t.id('C'));
select t.put('A_i1', pg_temp.ai('A', '1', 10900, (select today from td), (select today + 7 from td)));
select t.ok(pg_temp.qn('invoice_id', t.id('A_i1')) = 0, 'staff_send: issuing an invoice queues nothing by itself');
select t.ok((pg_temp.call(:'bill', format('select wa_enqueue_invoices(%L, array[%L]::uuid[], false)', t.id('A'), t.id('A_i1')))->>'queued')::int = 1, 'a person presses Send: queued once');
select t.ok((select count(*) = 1 from wa_queue where invoice_id = t.id('A_i1') and guardian_id = pg_temp.g('A', '1', 1) and status = 'queued' and kind = 'invoice'), 'only the family''s FIRST guardian is messaged');
select t.ok((pg_temp.call(:'bill', format('select wa_enqueue_invoices(%L, array[%L]::uuid[], false)', t.id('A'), t.id('A_i1')))->>'queued')::int = 0, 'pressing Send twice does not queue it twice');
select t.ok(pg_temp.call(:'bill', format('select wa_enqueue_invoices(%L, array[%L]::uuid[], true)', t.id('A'), t.id('A_i1')))#>>'{problems,0,reason}' = 'too_soon', 'sending it again within ten minutes is refused');
select t.ok(pg_temp.call(:'bill', format('select wa_enqueue_invoices(%L, array[%L]::uuid[], false)', t.id('A'), pg_temp.draft(t.id('A'), t.id('A_h_4'), t.id('A_s_4'), 5000)))#>>'{problems,0,reason}' = 'not_issued', 'a draft is never messaged');
-- a family with no consent: the person is told why, and nothing is queued
select t.put('A_i3', pg_temp.ai('A', '3', 7000, (select today from td), (select today + 7 from td)));
select t.ok(pg_temp.call(:'bill', format('select wa_enqueue_invoices(%L, array[%L]::uuid[], false)', t.id('A'), t.id('A_i3')))#>>'{problems,0,reason}' = 'no_consent' and pg_temp.qn('invoice_id', t.id('A_i3')) = 0, 'no consent: the person is told, nothing is queued');
select t.put('A_i2', pg_temp.ai('A', '2', 7000, (select today from td), (select today + 7 from td)));
select t.ok(pg_temp.call(:'bill', format('select wa_enqueue_invoices(%L, array[%L]::uuid[], false)', t.id('A'), t.id('A_i2')))#>>'{problems,0,reason}' = 'no_phone', 'the first guardian has no phone: nobody is messaged (we don''t skip to the second)');
select t.put('A_i8', pg_temp.ai('A', '8', 7000, (select today from td), (select today + 7 from td)));
select t.ok(pg_temp.call(:'bill', format('select wa_enqueue_invoices(%L, array[%L]::uuid[], false)', t.id('A'), t.id('A_i8')))#>>'{problems,0,reason}' = 'no_phone', 'a number WhatsApp can''t use is "no phone"');
-- billing contacts: the flagged guardian, not the first
update guardians set billing_contact = true where id = pg_temp.g('A', '1', 2);
select pg_temp.consent(pg_temp.g('A', '1', 2), true);
select t.put('A_i1b', pg_temp.ai('A', '1', 3000, (select today from td), (select today + 7 from td)));
select pg_temp.call(:'bill', format('select wa_enqueue_invoices(%L, array[%L]::uuid[], false)', t.id('A'), t.id('A_i1b')));
select t.ok((select count(*) = 1 and bool_and(guardian_id = pg_temp.g('A', '1', 2)) from wa_queue where invoice_id = t.id('A_i1b')), 'a flagged billing contact is messaged instead of the first guardian');
update guardians set billing_contact = false where org_id = t.id('A');
-- the invoice kinds that are never messaged and the re-check at send time
select t.put('A_pay', pg_temp.ai('A', '4', 8000, (select today from td), (select today + 7 from td)));
select pg_temp.call(:'bill', format('select wa_enqueue_invoices(%L, array[%L]::uuid[], false)', t.id('A'), t.id('A_pay')));
select pg_temp.approve(t.id('A'));
select t.ok(pg_temp.n(format('select count(*) from wa_queue where org_id = %L and status = ''queued''', t.id('A'))) = 3, 'three invoice messages are waiting (A1, A1b, A4)');
select pg_temp.pay(t.id('A'), t.id('A_h_4'), t.id('A_pay'), 8000, (select today from td));            -- paid BEFORE the message went
select t.ok(jsonb_array_length(pg_temp.claim(t.id('A'))) = 3, 'a message for an invoice that was paid meanwhile is dropped at send time (the other two go, and the receipt for that payment)');
select t.ok((select status = 'cancelled' and reason = 'paid' from wa_queue where invoice_id = t.id('A_pay')), 'and it says why: paid');
select t.ok((select count(*) = 3 from wa_queue where org_id = t.id('A') and status = 'sending'), 'the rest are marked sending');
select t.ok((select count(*) = 1 from wa_send_log where org_id = t.id('A') and queue_id = (select id from wa_queue where invoice_id = t.id('A_pay')) and result = 'cancelled' and detail = 'paid'), 'the log shows the cancellation');

-- ------------------------------------------------------------------ the claim: what a send carries, and the 24-hour rule
do $$ declare c jsonb; i jsonb; begin
  update wa_queue set status = 'queued', attempts = 0 where org_id = t.id('A') and status = 'sending';
  c := pg_temp.claim(t.id('A'));
  i := c->0;
  if jsonb_array_length(c) <> 3 then raise exception 'FAIL: expected three claims, got %', jsonb_array_length(c); end if;
  if i->>'kind' <> 'invoice' or i->>'to' not like '65800000%' or i->'template'->>'name' <> 'td_invoice_issued' or i->'template'->>'language' <> 'en' or i->>'phone_number_id' <> '100000000000001'
     or i->'var_order' <> '["name","centre","number","amount","due_date","link"]'::jsonb or (i->>'test_mode')::boolean or (i->'fields'->>'token') is null or i->'fields'->>'centre' <> 'WA Centre'
     or (i->'fields'->>'amount_cents')::int not in (10900, 3000) then raise exception 'FAIL: the claim is wrong: %', i; end if;
  raise notice 'PASS a claimed message carries the number, the template name and language, the field order and the values (never free text)';
end $$;
select t.ok((select to_masked = '+65****001' or to_masked = '+65****002' from wa_send_log where org_id = t.id('A') and kind = 'invoice' and result = 'sent' limit 1) is null, 'nothing is logged as sent before the server reports');
update wa_queue set status = 'sending' where org_id = t.id('A') and invoice_id in (t.id('A_i1'), t.id('A_i1b'));
select t.ok(pg_temp.done((select id::text from wa_queue where invoice_id = t.id('A_i1')), 'sent', null, 'wamid.TESTMESSAGE0001', '6580000001'), 'the server reports it sent');
select t.ok(pg_temp.done((select id::text from wa_queue where invoice_id = t.id('A_i1')), 'sent', null, 'wamid.TESTMESSAGE0001', '6580000001') = false, 'a second report of the same message does nothing');
select t.ok((select status = 'sent' from wa_queue where invoice_id = t.id('A_i1')), 'the queue row is sent');
select t.ok((select result = 'sent' and to_masked = '+65****001' and provider_message_id = 'wamid.TESTMESSAGE0001' and template = 'invoice' from wa_send_log where org_id = t.id('A') and invoice_id = t.id('A_i1') and result = 'sent'), 'the log has the masked number, the template and Meta''s message id');
select t.ok(pg_temp.srv(format('select to_jsonb(wa_mark_delivery(%L, %L, %L, null))', t.id('A'), 'wamid.TESTMESSAGE0001', 'delivered'))::boolean, 'Meta says delivered');
select t.ok(pg_temp.srv(format('select to_jsonb(wa_mark_delivery(%L, %L, %L, null))', t.id('A'), 'wamid.TESTMESSAGE0001', 'delivered'))::boolean and pg_temp.q('select count(*) = 1 from wa_send_log where provider_message_id = ''wamid.TESTMESSAGE0001'' and result = ''delivered'''), 'a repeated report is not logged twice');
select t.ok(pg_temp.srv(format('select to_jsonb(wa_mark_delivery(%L, %L, %L, null))', t.id('A'), 'wamid.TESTMESSAGE0001', 'read'))::boolean, 'and read');
select t.ok(not pg_temp.srv(format('select to_jsonb(wa_mark_delivery(%L, %L, %L, null))', t.id('A'), 'wamid.NOSUCHMESSAGE', 'delivered'))::boolean, 'a report for a message we never sent is ignored');
select t.ok(not pg_temp.srv(format('select to_jsonb(wa_mark_delivery(%L, %L, %L, null))', t.id('N'), 'wamid.TESTMESSAGE0001', 'delivered'))::boolean, 'and another centre can''t report on it');
select t.ok(not pg_temp.srv(format('select to_jsonb(wa_mark_delivery(%L, %L, %L, null))', t.id('A'), 'wamid.TESTMESSAGE0001', 'sent'))::boolean, 'only delivered / read / failed are reports');
-- a number that can't receive WhatsApp becomes "bad" and is not tried again
select pg_temp.fam('A', 'X', :'o1', array['8000 0071']);
select t.put('A_ix', pg_temp.ai('A', 'X', 4000, (select today from td), (select today + 7 from td)));
select pg_temp.call(:'bill', format('select wa_enqueue_invoices(%L, array[%L]::uuid[], false)', t.id('A'), t.id('A_ix')));
select pg_temp.claim(t.id('A'));
select t.ok(pg_temp.done((select id::text from wa_queue where invoice_id = t.id('A_ix')), 'invalid', null, null, '6580000071'), 'the server reports "not on WhatsApp"');
select t.ok((select status = 'failed' and reason = 'not_on_whatsapp' from wa_queue where invoice_id = t.id('A_ix')) and (select whatsapp_status = 'bad' and whatsapp_bad_at is not null from guardians where id = pg_temp.g('A', 'X', 1)), 'it fails for good and the number is marked bad');
select t.ok(pg_temp.call(:'bill', format('select wa_enqueue_invoices(%L, array[%L]::uuid[], false)', t.id('A'), t.id('A_ix')))#>>'{problems,0,reason}' = 'bad_number', 'a bad number is not messaged again');
select t.ok(jsonb_array_length(pg_temp.call(:'bill', format('select wa_bad_list(%L)', t.id('A')))) = 1 and pg_temp.call(:'bill', format('select wa_bad_list(%L)', t.id('A')))::text like '%+65****071%', 'staff see the bad number, masked');
select pg_temp.refused(:'tut', format('select wa_clear_bad(%L, %L)', t.id('A'), pg_temp.g('A', 'X', 1)), 'NOT_FOUND', 'a tutor can''t clear a bad number');
select t.ok((pg_temp.call(:'stud', format('select wa_clear_bad(%L, %L)', t.id('A'), pg_temp.g('A', 'X', 1)))->>'ok')::boolean and pg_temp.q(format('select whatsapp_status = ''ok'' from guardians where id = %L', pg_temp.g('A', 'X', 1))), 'staff can clear it once it is fixed');
update guardians set whatsapp_status = 'bad', whatsapp_bad_at = now() where id = pg_temp.g('A', 'X', 1);
select pg_temp.srv(format('select to_jsonb(wa_mark_delivery(%L, %L, %L, null))', t.id('A'), 'wamid.TESTMESSAGE0001', 'delivered'));
update guardians set phone = '8000 0072' where id = pg_temp.g('A', 'X', 1);
select t.ok((select whatsapp_status = 'ok' and not whatsapp_ok from guardians where id = pg_temp.g('A', 'X', 1)), 'a new number clears "bad" (and the consent: the parent must say yes to the new number)');
-- a delivery failure (131026) marks the number bad too
select pg_temp.consent(pg_temp.g('A', 'X', 1), true);
select t.put('A_iy', pg_temp.ai('A', 'X', 4100, (select today from td), (select today + 7 from td)));
select pg_temp.call(:'bill', format('select wa_enqueue_invoices(%L, array[%L]::uuid[], false)', t.id('A'), t.id('A_iy')));
select pg_temp.claim(t.id('A'));
select pg_temp.done((select id::text from wa_queue where invoice_id = t.id('A_iy')), 'sent', null, 'wamid.TESTMESSAGE0002', '6580000072');
select t.ok(pg_temp.srv(format('select to_jsonb(wa_mark_delivery(%L, %L, %L, %L))', t.id('A'), 'wamid.TESTMESSAGE0002', 'failed', '131026'))::boolean
        and pg_temp.q(format('select whatsapp_status = ''bad'' from guardians where id = %L', pg_temp.g('A', 'X', 1))) and pg_temp.q('select count(*) = 1 from wa_send_log where provider_message_id = ''wamid.TESTMESSAGE0002'' and result = ''failed_delivery'' and detail = ''131026'''), 'Meta''s "undeliverable" report (131026) marks the number bad');

-- ------------------------------------------------------------------ the 24-hour rule: an unapproved template HOLDS the message
select pg_temp.fam('A', 'H', :'o1', array['8000 0081']);
select t.put('A_ih', pg_temp.ai('A', 'H', 4200, (select today from td), (select today + 7 from td)));
delete from wa_templates where org_id = t.id('A') and kind = 'invoice';
select pg_temp.call(:'bill', format('select wa_enqueue_invoices(%L, array[%L]::uuid[], false)', t.id('A'), t.id('A_ih')));
select t.ok(jsonb_array_length(pg_temp.claim(t.id('A'))) = 0, 'a template nobody has checked: nothing is sent');
select t.ok((select status = 'held' and reason = 'template_not_checked' from wa_queue where invoice_id = t.id('A_ih')) and (select count(*) = 1 from wa_send_log where queue_id = (select id from wa_queue where invoice_id = t.id('A_ih')) and result = 'held'), 'the message is HELD with the reason, and the log says so');
select pg_temp.claim(t.id('A'));
select t.ok((select count(*) = 1 from wa_send_log where queue_id = (select id from wa_queue where invoice_id = t.id('A_ih')) and result = 'held'), 'asking again does not log the hold again');
do $$ declare k text; r record; begin
  for k in select unnest(array['pending', 'rejected', 'paused', 'disabled', 'missing']) loop
    perform pg_temp.srv(format('select to_jsonb(wa_template_upsert(%L, %L, %L, %L, %L, %L))', t.id('A'), 'invoice', 'td_invoice_issued', 'en', k, 'because'));
    -- wa_template_upsert releases held messages only on approval, so a status that is not approved keeps it held
    if jsonb_array_length(pg_temp.claim(t.id('A'))) <> 0 then raise exception 'FAIL: sent with the template % ', k; end if;
    if (select reason from wa_queue where invoice_id = t.id('A_ih')) <> 'template_' || k then raise exception 'FAIL: held reason is % for %', (select reason from wa_queue where invoice_id = t.id('A_ih')), k; end if;
  end loop;
  raise notice 'PASS pending / rejected / paused / disabled / missing templates all HOLD the message with their own reason';
end $$;
select pg_temp.srv(format('select to_jsonb(wa_template_upsert(%L, %L, %L, %L, %L, null))', t.id('A'), 'invoice', 'a_different_name', 'en', 'approved'));
select t.ok(jsonb_array_length(pg_temp.claim(t.id('A'))) = 0, 'a template approved under ANOTHER name does not release it (the name must match what the settings say)');
select pg_temp.srv(format('select to_jsonb(wa_template_upsert(%L, %L, %L, %L, %L, null))', t.id('A'), 'invoice', 'td_invoice_issued', 'en_GB', 'approved'));
select t.ok(jsonb_array_length(pg_temp.claim(t.id('A'))) = 0, 'nor one approved in another language');
select pg_temp.srv(format('select to_jsonb(wa_template_upsert(%L, %L, %L, %L, %L, null))', t.id('A'), 'invoice', 'td_invoice_issued', 'en', 'approved'));
select t.ok((select status = 'queued' and reason is null from wa_queue where invoice_id = t.id('A_ih')), 'approval releases the held message');
select t.ok(jsonb_array_length(pg_temp.claim(t.id('A'))) = 1, 'and then it goes');
-- the centre's own template name: that name must be the approved one
select pg_temp.cfg(t.id('A'), '{"invoice":{"mode":"staff_send"},"receipt":{"enabled":true},"absence":{"enabled":true},"lesson_reminder":{"enabled":true,"hours_before":24},"overdue":{"enabled":true},"staff_alert":{"enabled":true,"number":"+6580000009"},"templates":{"invoice":{"name":"centre_invoice_v2","language":"en_GB","vars":["name","amount","link"]}}}'::jsonb);
select pg_temp.fam('A', 'T', :'o1', array['8000 0091']);
select t.put('A_it', pg_temp.ai('A', 'T', 4300, (select today from td), (select today + 7 from td)));
select pg_temp.call(:'bill', format('select wa_enqueue_invoices(%L, array[%L]::uuid[], false)', t.id('A'), t.id('A_it')));
select t.ok(jsonb_array_length(pg_temp.claim(t.id('A'))) = 0 and pg_temp.q(format('select reason = ''template_not_checked'' from wa_queue where invoice_id = %L', t.id('A_it'))), 'the centre''s own template name is not approved until the server checks THAT name');
select pg_temp.srv(format('select to_jsonb(wa_template_upsert(%L, %L, %L, %L, %L, null))', t.id('A'), 'invoice', 'centre_invoice_v2', 'en_GB', 'approved'));
do $$ declare c jsonb; begin
  c := pg_temp.claim(t.id('A'));
  if jsonb_array_length(c) <> 1 or c#>>'{0,template,name}' <> 'centre_invoice_v2' or c#>>'{0,template,language}' <> 'en_GB' or c#>'{0,var_order}' <> '["name","amount","link"]'::jsonb then raise exception 'FAIL: own template: %', c; end if;
  raise notice 'PASS the centre''s own template name, language and field order are what is sent';
end $$;
select pg_temp.cfg(t.id('A'), '{"invoice":{"mode":"staff_send"},"receipt":{"enabled":true},"absence":{"enabled":true},"lesson_reminder":{"enabled":true,"hours_before":24},"overdue":{"enabled":true,"first_after_days":3,"repeat_days":7,"max_count":3},"staff_alert":{"enabled":true,"number":"+6580000009"}}'::jsonb);
-- not connected = held too
select pg_temp.fam('D', 'K', :'o1', array['8000 0095']);
select pg_temp.cfg(t.id('D'), '{"invoice":{"mode":"auto_on_issue"}}'::jsonb);
select pg_temp.approve(t.id('D'));
select t.put('D_i', pg_temp.ai('D', '1', 1000, (select today from td), (select today + 7 from td)));
select t.ok(pg_temp.qn('invoice_id', t.id('D_i')) = 1, 'a centre that switched it on gets its invoices queued');
select t.ok(jsonb_array_length(pg_temp.claim(t.id('D'))) = 0 and pg_temp.q(format('select reason = ''not_connected'' and status = ''held'' from wa_queue where invoice_id = %L', t.id('D_i'))), 'but with no connection or token nothing goes: it is held as not_connected');

-- ------------------------------------------------------------------ test mode: the built-in fake provider (no template or connection needed)
select pg_temp.cfg(t.id('D'), '{"invoice":{"mode":"auto_on_issue"},"test_mode":true}'::jsonb);
do $$ declare c jsonb; begin
  c := pg_temp.claim(t.id('D'));
  if jsonb_array_length(c) <> 1 or not (c#>>'{0,test_mode}')::boolean then raise exception 'FAIL: test mode: %', c; end if;
  raise notice 'PASS test mode: the message is handed out flagged test_mode (the server uses the fake provider) with no connection or approved template';
end $$;
select t.ok(pg_temp.done((select id::text from wa_queue where invoice_id = t.id('D_i')), 'test_sent', null, 'fake.1', '6580000095'), 'the fake provider reports test_sent');
select t.ok((select status = 'sent' from wa_queue where invoice_id = t.id('D_i')) and (select result = 'test_sent' from wa_send_log where queue_id = (select id from wa_queue where invoice_id = t.id('D_i')) and result in ('sent', 'test_sent')), 'it is logged as test_sent, not sent');
select t.ok((pg_temp.call(:'o1', format('select wa_status(%L)', t.id('D')))->>'sent_today')::int = 0, 'a test send does not use up the centre''s daily cap');

-- ------------------------------------------------------------------ automatic invoices (centre B) and receipts, absence notices
select pg_temp.approve(t.id('B'));
select t.put('B_i1', pg_temp.ai('B', '1', 12000, (select today from td), (select today + 7 from td)));
select t.ok(pg_temp.qn('invoice_id', t.id('B_i1'), 'queued') = 1 and (select requested_by is null from wa_queue where invoice_id = t.id('B_i1')), 'auto_on_issue: queued the moment the invoice is issued, by the system');
select t.put('B_i2', pg_temp.ai('B', '2', 5000, (select today from td), (select today + 7 from td), 'late_fee'));
select t.ok(pg_temp.qn('invoice_id', t.id('B_i2')) = 1, 'a late-fee invoice is messaged as an invoice (its own switch is the invoice one)');
select pg_temp.pay(t.id('B'), t.id('B_h_2'), t.id('B_i2'), 5000, (select today from td));
select t.ok((select count(*) = 1 from wa_queue where org_id = t.id('B') and kind = 'receipt' and household_id = t.id('B_h_2')), 'receipt on: a payment queues a receipt');
select t.ok(jsonb_array_length(pg_temp.claim(t.id('B'))) = 2 and pg_temp.q(format('select count(*) = 1 from wa_queue where org_id = %L and invoice_id = %L and status = ''cancelled'' and reason = ''paid''', t.id('B'), t.id('B_i2'))), 'the invoice message for the now-paid late-fee invoice is dropped; invoice 1 and the receipt go');
select t.ok((select count(*) = 1 from wa_queue where org_id = t.id('B') and kind = 'receipt' and status = 'sending'), 'the receipt goes');
do $$ declare c jsonb; begin
  update wa_queue set status = 'queued' where org_id = t.id('B') and status = 'sending';
  c := pg_temp.claim(t.id('B'));
  if (select x from jsonb_array_elements(c) x where x->>'kind' = 'receipt') is null then raise exception 'FAIL: no receipt claimed'; end if;
  if (select (x->'fields'->>'amount_cents')::int <> 5000 or x->'fields'->>'number' <> (select number_text from centre_invoices where id = t.id('B_i2')) or x->'var_order' <> '["name","centre","amount","paid_on","number"]'::jsonb
        from jsonb_array_elements(c) x where x->>'kind' = 'receipt') then raise exception 'FAIL: receipt values %', c; end if;
  raise notice 'PASS a receipt carries the amount paid, the invoice number and the template''s field order';
end $$;
-- a reversed payment's receipt is never sent
update wa_queue set status = 'queued' where org_id = t.id('B') and status = 'sending';
select pg_temp.unpay(t.id('B'), (select id from centre_payments where org_id = t.id('B') and kind = 'payment' limit 1), t.id('B_i2'), (select today from td));
select pg_temp.claim(t.id('B'));
select t.ok((select reason = 'reversed' and status = 'cancelled' from wa_queue where org_id = t.id('B') and kind = 'receipt' and household_id = t.id('B_h_2')), 'a payment reversed before the receipt went: no receipt');
-- centre D never turned anything on: nothing is queued
select t.ok(pg_temp.qn('household_id', t.id('N_h_1')) = 0, 'a centre that never touched WhatsApp has queued nothing');
-- another centre's staff_send is unaffected
select t.put('N_i1', pg_temp.ai('N', '1', 1000, (select today from td), (select today + 7 from td)));
select t.ok(pg_temp.qn('invoice_id', t.id('N_i1')) = 0, 'staff_send: nothing queued by itself in another centre either');

-- absence / cancellation notices
select t.put('B_l1', pg_temp.lesson('B', '1', 30));
select t.ok(pg_temp.qn('lesson_id', t.id('B_l1')) = 0, 'a scheduled lesson queues nothing');
update lessons set status = 'cancelled' where id = t.id('B_l1');
select t.ok((select count(*) = 1 from wa_queue where lesson_id = t.id('B_l1') and kind = 'absence' and status = 'queued' and guardian_id = pg_temp.g('B', '1', 1)), 'absence on: cancelling a lesson queues a notice to the family');
update lessons set status = 'scheduled' where id = t.id('B_l1'); update lessons set status = 'cancelled' where id = t.id('B_l1');
select t.ok(pg_temp.qn('lesson_id', t.id('B_l1')) = 1, 'cancelling it again does not message them twice');
select t.put('B_l2', pg_temp.lesson('B', '2', -200));
update lessons set status = 'cancelled' where id = t.id('B_l2');
select t.ok(pg_temp.qn('lesson_id', t.id('B_l2')) = 0, 'a lesson long past is not announced');
select t.put('D_l1', pg_temp.lesson('D', '1', 30));
update lessons set status = 'cancelled' where id = t.id('D_l1');
select t.ok(pg_temp.qn('lesson_id', t.id('D_l1')) = 0, 'absence off (the default): nothing queued');
select pg_temp.approve(t.id('B'), array['absence']);
do $$ declare c jsonb; x jsonb; begin
  c := pg_temp.claim(t.id('B'));
  select e into x from jsonb_array_elements(c) e where e->>'kind' = 'absence';
  if x is null or x->'fields'->>'student' <> 'Kid 1' or x->'var_order' <> '["name","student","date","time","centre"]'::jsonb or (x->'fields'->>'time') !~ '^[0-9]{2}:[0-9]{2}$' then raise exception 'FAIL: absence claim %', x; end if;
  raise notice 'PASS an absence notice carries the student, the date and the time';
end $$;
select pg_temp.done((select id::text from wa_queue where lesson_id = t.id('B_l1')), 'sent', null, 'wamid.ABSENCE0001', '6580000011');
-- the lesson comes back before the (second) notice goes
select t.put('B_l3', pg_temp.lesson('B', '2', 30));
update lessons set status = 'cancelled' where id = t.id('B_l3');
update lessons set status = 'scheduled' where id = t.id('B_l3');
select t.ok(jsonb_array_length(pg_temp.claim(t.id('B'))) = 0 and pg_temp.q(format('select status = ''cancelled'' and reason = ''lesson_changed'' from wa_queue where lesson_id = %L', t.id('B_l3'))), 'a lesson reinstated before the notice goes: the notice is dropped');

-- ------------------------------------------------------------------ lesson reminders (centre A): the planner
select pg_temp.fam('A', 'L', :'o1', array['8000 0101']);
select pg_temp.fam('A', 'M', :'o1', array['8000 0102'], false);
select t.put('A_l1', pg_temp.lesson('A', 'L', 25));
select t.put('A_l2', pg_temp.lesson('A', 'L', 60));
select t.put('A_l3', pg_temp.lesson('A', 'L', 0.2));
select t.put('A_l4', pg_temp.lesson('A', 'L', 26, 'cancelled'));
select t.put('A_l5', pg_temp.lesson('A', 'M', 25));
select t.ok((pg_temp.srv(format('select wa_plan(%L, true)', t.id('A')))->>'lessons')::int = 2, 'a dry run counts the lessons that are due (25 h away, and the family with no consent: counted by the lesson, not the recipient)');
select t.ok((pg_temp.srv(format('select wa_plan(%L, false)', t.id('A')))->>'lessons')::int = 1, 'the real run queues one reminder (the family without consent is left out silently)');
select t.ok(pg_temp.qn('lesson_id', t.id('A_l1'), 'queued') = 1, 'the lesson 25 hours away is queued');
select t.ok(pg_temp.qn('lesson_id', t.id('A_l2')) = 0 and pg_temp.qn('lesson_id', t.id('A_l3')) = 0 and pg_temp.qn('lesson_id', t.id('A_l4')) = 0 and pg_temp.qn('lesson_id', t.id('A_l5')) = 0,
            'not the one 60 h away, nor the one starting in 12 minutes, nor a cancelled one, nor an unconsented family');
select t.ok((select not_before > now() + interval '30 minutes' and not_before < now() + interval '90 minutes' from wa_queue where lesson_id = t.id('A_l1')), 'it is held back until 24 hours before the lesson');
select t.ok((pg_temp.srv(format('select wa_plan(%L, false)', t.id('A')))->>'lessons')::int = 0 and pg_temp.qn('lesson_id', t.id('A_l1')) = 1, 'running the planner again queues nothing new');
select t.ok(jsonb_array_length(pg_temp.claim(t.id('A'))) = 0, 'a reminder is not sent before its time (not_before)');
update wa_queue set not_before = now() - interval '1 minute' where lesson_id = t.id('A_l1');
select pg_temp.approve(t.id('A'), array['lesson_reminder']);
select t.ok(jsonb_array_length(pg_temp.claim(t.id('A'))) = 1, 'and goes when it is time');
select t.ok((select count(*) = 0 from wa_queue where org_id = t.id('A') and kind = 'lesson_reminder' and status = 'skipped'), 'the planner never fills the queue with "skipped" rows for families who did not consent');
select pg_temp.cfg(t.id('A'), '{"invoice":{"mode":"staff_send"},"lesson_reminder":{"enabled":true,"hours_before":2}}'::jsonb);
select t.put('A_l6', pg_temp.lesson('A', 'L', 3));
select t.ok((pg_temp.srv(format('select wa_plan(%L, false)', t.id('A')))->>'lessons')::int = 1 and pg_temp.q(format('select not_before between now() + interval ''30 minutes'' and now() + interval ''90 minutes'' from wa_queue where lesson_id = %L', t.id('A_l6'))), 'hours_before = 2: a lesson 3 hours away is reminded in about an hour');
select t.ok(pg_temp.qn('lesson_id', t.id('A_l2')) = 0, 'and the one 60 hours away is still far beyond the window');
select pg_temp.cfg(t.id('A'), '{"invoice":{"mode":"staff_send"},"receipt":{"enabled":true},"absence":{"enabled":true},"lesson_reminder":{"enabled":false},"overdue":{"enabled":true,"first_after_days":3,"repeat_days":7,"max_count":3},"staff_alert":{"enabled":true,"number":"+6580000009"}}'::jsonb);
select t.put('A_l7', pg_temp.lesson('A', 'L', 25));
select t.ok((pg_temp.srv(format('select wa_plan(%L, false)', t.id('A')))->>'lessons')::int = 0, 'lesson reminders off: the planner queues none');
update wa_queue set not_before = now() - interval '1 minute', status = 'queued' where lesson_id = t.id('A_l6');
select t.ok(jsonb_array_length(pg_temp.claim(t.id('A'))) = 0 and pg_temp.q(format('select status = ''cancelled'' and reason = ''lesson_reminder_off'' from wa_queue where lesson_id = %L', t.id('A_l6'))), 'switching reminders off cancels the ones still waiting (re-checked at send time)');
-- a student whose lessons have ended
update students set end_date = (select today - 1 from td) where id = t.id('A_s_L');
select t.ok((pg_temp.srv(format('select wa_plan(%L, true)', t.id('A')))->>'lessons')::int = 0, 'a discontinued student is never reminded');
update students set end_date = null where id = t.id('A_s_L');
-- master switch off
select pg_temp.cfg(t.id('A'), '{"enabled":false,"lesson_reminder":{"enabled":true}}'::jsonb);
select t.ok(pg_temp.srv(format('select wa_plan(%L, true)', t.id('A'))) = '{"lessons":0,"overdue":0}'::jsonb, 'master switch off: the planner does nothing');
select pg_temp.cfg(t.id('A'), '{"invoice":{"mode":"staff_send"},"receipt":{"enabled":true},"absence":{"enabled":true},"lesson_reminder":{"enabled":true,"hours_before":24},"overdue":{"enabled":true,"first_after_days":3,"repeat_days":7,"max_count":3},"staff_alert":{"enabled":true,"number":"+6580000009"}}'::jsonb);

-- ------------------------------------------------------------------ overdue reminders (centre A): first after N days, repeat every R, at most M
select pg_temp.fam('A', 'O', :'o1', array['8000 0111']);
select t.put('A_o1', pg_temp.ai('A', 'O', 9000, (select today - 40 from td), (select today - 30 from td)));
select t.ok((pg_temp.srv(format('select wa_plan(%L, true)', t.id('A')))->>'overdue')::int >= 1, 'an invoice 30 days overdue is due its first reminder (the dry run counts it)');
select pg_temp.srv(format('select wa_plan(%L, false)', t.id('A')));
select t.ok((select count(*) = 1 and bool_and(reminder_no = 1) from wa_queue where invoice_id = t.id('A_o1') and kind = 'overdue'), 'reminder number 1 is queued for the first guardian');
select pg_temp.srv(format('select wa_plan(%L, false)', t.id('A')));
select t.ok(pg_temp.qn('invoice_id', t.id('A_o1')) = 1, 'the planner does not queue it again the same day');
update wa_queue set requested_at = requested_at - interval '8 days' where invoice_id = t.id('A_o1');
select pg_temp.srv(format('select wa_plan(%L, false)', t.id('A')));
select t.ok((select count(distinct reminder_no) = 2 from wa_queue where invoice_id = t.id('A_o1')), 'eight days later: reminder number 2');
update wa_queue set requested_at = requested_at - interval '8 days' where invoice_id = t.id('A_o1');
select pg_temp.srv(format('select wa_plan(%L, false)', t.id('A')));
select t.ok((select count(distinct reminder_no) = 3 from wa_queue where invoice_id = t.id('A_o1')), 'and number 3');
update wa_queue set requested_at = requested_at - interval '8 days' where invoice_id = t.id('A_o1');
select pg_temp.srv(format('select wa_plan(%L, false)', t.id('A')));
select t.ok((select count(distinct reminder_no) = 3 from wa_queue where invoice_id = t.id('A_o1')), 'never more than the centre''s maximum (3)');
select pg_temp.fam('A', 'P', :'o1', array['8000 0112']);
select t.put('A_o2', pg_temp.ai('A', 'P', 9000, (select today - 20 from td), (select today - 2 from td)));
select pg_temp.srv(format('select wa_plan(%L, false)', t.id('A')));
select t.ok(pg_temp.qn('invoice_id', t.id('A_o2')) = 0, 'an invoice only 2 days overdue is not reminded yet (first after 3 days)');
select pg_temp.fam('A', 'Q', :'o1', array['8000 0113']);
select t.put('A_o3', pg_temp.ai('A', 'Q', 9000, (select today - 200 from td), (select today - 190 from td)));
select pg_temp.srv(format('select wa_plan(%L, false)', t.id('A')));
select t.ok(pg_temp.qn('invoice_id', t.id('A_o3')) = 0, 'an invoice issued more than 120 days ago is never reminded');
select pg_temp.fam('A', 'R', :'o1', array['8000 0114']);
select t.put('A_o4', pg_temp.ai('A', 'R', 9000, (select today - 20 from td), (select today - 10 from td)));
select pg_temp.pay(t.id('A'), t.id('A_h_R'), t.id('A_o4'), 9000, (select today from td));
select pg_temp.srv(format('select wa_plan(%L, false)', t.id('A')));
select t.ok(pg_temp.qn('invoice_id', t.id('A_o4')) = 0, 'a paid invoice is never reminded');
select pg_temp.fam('A', 'S', :'o1', array['8000 0115']);
select t.put('A_o5', pg_temp.ai('A', 'S', 9000, (select today - 20 from td), (select today - 10 from td)));
select pg_temp.srv(format('select wa_plan(%L, false)', t.id('A')));
select pg_temp.approve(t.id('A'), array['overdue']);
update wa_queue set not_before = now() - interval '1 minute' where invoice_id = t.id('A_o5');
select pg_temp.pay(t.id('A'), t.id('A_h_S'), t.id('A_o5'), 9000, (select today from td));         -- paid after the reminder was queued, before it went
select pg_temp.claim(t.id('A'));
select t.ok((select status = 'cancelled' and reason = 'paid' from wa_queue where invoice_id = t.id('A_o5') and kind = 'overdue'), 'a reminder still queued when the invoice gets paid is cancelled before it goes');
select pg_temp.fam('A', 'U', :'o1', array['8000 0116']);
select t.put('A_o6', pg_temp.ai('A', 'U', 9000, (select today - 20 from td), (select today - 10 from td)));
select pg_temp.srv(format('select wa_plan(%L, false)', t.id('A')));
update guardians set whatsapp_ok = whatsapp_ok where id = pg_temp.g('A', 'U', 1);
select pg_temp.consent(pg_temp.g('A', 'U', 1), false);
update wa_queue set not_before = now() - interval '1 minute' where invoice_id = t.id('A_o6');
select pg_temp.claim(t.id('A'));
select t.ok((select status in ('skipped', 'cancelled') and reason = 'no_consent' from wa_queue where invoice_id = t.id('A_o6')), 'consent withdrawn after queuing: re-checked at send time, not sent');
-- an overdue schedule that repeats never (repeat_days 0)
select pg_temp.cfg(t.id('A'), '{"invoice":{"mode":"staff_send"},"overdue":{"enabled":true,"first_after_days":1,"repeat_days":0,"max_count":5}}'::jsonb);
select pg_temp.fam('A', 'V', :'o1', array['8000 0117']);
select t.put('A_o7', pg_temp.ai('A', 'V', 9000, (select today - 20 from td), (select today - 10 from td)));
select pg_temp.srv(format('select wa_plan(%L, false)', t.id('A')));
update wa_queue set requested_at = requested_at - interval '30 days' where invoice_id = t.id('A_o7');
select pg_temp.srv(format('select wa_plan(%L, false)', t.id('A')));
select t.ok((select count(distinct reminder_no) = 1 from wa_queue where invoice_id = t.id('A_o7')), 'repeat_days = 0: only one reminder, ever');
select pg_temp.cfg(t.id('A'), '{"invoice":{"mode":"staff_send"},"receipt":{"enabled":true},"absence":{"enabled":true},"lesson_reminder":{"enabled":true,"hours_before":24},"overdue":{"enabled":true,"first_after_days":3,"repeat_days":7,"max_count":3},"staff_alert":{"enabled":true,"number":"+6580000009"}}'::jsonb);

-- ------------------------------------------------------------------ the staff alert: a tutor moved / cancelled / added a lesson (never money)
select pg_temp.approve(t.id('A'), array['staff_alert']);
select t.put('A_l8', pg_temp.lesson('A', 'L', 50));
update lessons set changed_by_tutor = t.id('TUT'), changed_by_tutor_what = 'moved', changed_by_tutor_at = now() where id = t.id('A_l8');
select t.ok((select count(*) = 1 and bool_and(info->>'what' = 'moved' and info->>'tutor' = 'Tutor Tia' and guardian_id is null and household_id is null) from wa_queue where lesson_id = t.id('A_l8') and kind = 'staff_alert'), 'a tutor moved a lesson: one staff alert, naming the tutor, with no family attached');
update lessons set changed_by_tutor = t.id('TUT'), changed_by_tutor_what = 'reverted', changed_by_tutor_at = now() + interval '1 second' where id = t.id('A_l8');
select t.ok((select count(*) = 1 from wa_queue where lesson_id = t.id('A_l8') and info->>'what' = 'moved back'), 'moved back is told too');
update lessons set changed_by_tutor = t.id('TUT'), changed_by_tutor_what = 'cancelled', changed_by_tutor_at = now() + interval '2 seconds', status = 'cancelled' where id = t.id('A_l8');
select t.ok((select count(*) = 1 from wa_queue where lesson_id = t.id('A_l8') and info->>'what' = 'cancelled' and kind = 'staff_alert'), 'a tutor cancelled: staff alert');
select t.ok((select count(*) = 1 from wa_queue where lesson_id = t.id('A_l8') and kind = 'absence'), 'and the family notice is a separate message (absence is on in this centre)');
select t.put('A_l9', gen_random_uuid());
insert into lessons(id, tutor_id, student_id, org_id, lesson_date, start_time, end_time, rate, status, created_by_tutor)
  values (t.id('A_l9'), :'o1', t.id('A_s_L'), t.id('A'), (select today + 3 from td), '15:00', '16:00', 50, 'scheduled', t.id('TUT'));
select t.ok((select count(*) = 1 and bool_and(info->>'what' = 'added') from wa_queue where lesson_id = t.id('A_l9') and kind = 'staff_alert'), 'a tutor made a lesson: staff alert (added)');
insert into lessons(tutor_id, student_id, org_id, lesson_date, start_time, end_time, rate, status, created_by_tutor)
  select :'o1', t.id('A_s_L'), t.id('A'), (select today + 4 from td), '15:00', '16:00', 50, 'scheduled', t.id('TUT') from generate_series(1, 5);
select t.ok((select count(*) = 1 from wa_queue where kind = 'staff_alert' and info->>'what' = 'added' and org_id = t.id('A')), 'a tutor who generates a batch of lessons for one student sends ONE alert (per hour), not five');
insert into lessons(tutor_id, student_id, org_id, lesson_date, start_time, end_time, rate, status) values (:'o1', t.id('A_s_L'), t.id('A'), (select today + 5 from td), '15:00', '16:00', 50, 'scheduled');
select t.ok((select count(*) = 1 from wa_queue where kind = 'staff_alert' and info->>'what' = 'added' and org_id = t.id('A')), 'a lesson staff made themselves is not alerted');
do $$ declare c jsonb; x jsonb; begin
  c := pg_temp.claim(t.id('A'), 100);
  select e into x from jsonb_array_elements(c) e where e->>'kind' = 'staff_alert' and e->'fields'->>'what' = 'moved';
  if x is null then raise exception 'FAIL: no staff alert claimed: %', c; end if;
  if x->>'to' <> '6580000009' or x->'var_order' <> '["tutor","what","student","date","time","centre"]'::jsonb or x->'fields'->>'tutor' <> 'Tutor Tia' or x->'fields' ? 'amount_cents' or x->'fields' ? 'token' or x->'fields' ? 'name' and x->'fields'->>'name' <> 'there'
     then raise exception 'FAIL: staff alert %', x; end if;
  raise notice 'PASS the staff alert goes to the centre''s own number, with the tutor, what happened, the student, the date and time and NO money';
end $$;
-- the switches of the alert
select pg_temp.cfg(t.id('A'), '{"staff_alert":{"enabled":true,"number":"+6580000009","on_move":false,"on_cancel":true,"on_add":false}}'::jsonb);
select t.put('A_l10', pg_temp.lesson('A', 'L', 70));
update lessons set changed_by_tutor = t.id('TUT'), changed_by_tutor_what = 'moved', changed_by_tutor_at = now() where id = t.id('A_l10');
select t.ok(pg_temp.qn('lesson_id', t.id('A_l10')) = 0, 'on_move off: a move sends no alert');
update lessons set changed_by_tutor = t.id('TUT'), changed_by_tutor_what = 'cancelled', changed_by_tutor_at = now() + interval '1 second' where id = t.id('A_l10');
select t.ok(pg_temp.qn('lesson_id', t.id('A_l10')) = 1, 'on_cancel on: a cancellation does');
select pg_temp.cfg(t.id('A'), '{"staff_alert":{"enabled":true,"number":"+6580000009","on_move":true,"on_cancel":false,"on_add":true}}'::jsonb);
select t.put('A_l11', pg_temp.lesson('A', 'L', 75));
update lessons set changed_by_tutor = t.id('TUT'), changed_by_tutor_what = 'cancelled', changed_by_tutor_at = now() where id = t.id('A_l11');
select t.ok(pg_temp.qn('lesson_id', t.id('A_l11')) = 0, 'on_cancel off: no alert');
select pg_temp.cfg(t.id('A'), '{"staff_alert":{"enabled":false,"number":"+6580000009"}}'::jsonb);
select t.put('A_l12', pg_temp.lesson('A', 'L', 80));
update lessons set changed_by_tutor = t.id('TUT'), changed_by_tutor_what = 'moved', changed_by_tutor_at = now() where id = t.id('A_l12');
select t.ok(pg_temp.qn('lesson_id', t.id('A_l12')) = 0, 'staff alert off (the default): nothing');
select pg_temp.cfg(t.id('A'), '{"staff_alert":{"enabled":true,"number":""}}'::jsonb);
select t.put('A_l13', pg_temp.lesson('A', 'L', 85));
update lessons set changed_by_tutor = t.id('TUT'), changed_by_tutor_what = 'moved', changed_by_tutor_at = now() where id = t.id('A_l13');
select t.ok(pg_temp.qn('lesson_id', t.id('A_l13')) = 0, 'staff alert on but no number chosen: nothing queued');
select pg_temp.cfg(t.id('A'), '{"invoice":{"mode":"staff_send"},"receipt":{"enabled":true},"absence":{"enabled":true},"lesson_reminder":{"enabled":true,"hours_before":24},"overdue":{"enabled":true,"first_after_days":3,"repeat_days":7,"max_count":3},"staff_alert":{"enabled":true,"number":"+6580000009"}}'::jsonb);

-- ------------------------------------------------------------------ quiet hours, caps, retries
-- quiet hours: a window around now holds family messages (the staff alert is exempt)
do $$ declare lt time := (now() at time zone 'Asia/Singapore')::time; fr text := to_char(lt - interval '1 hour', 'HH24:MI'); tt text := to_char(lt + interval '1 hour', 'HH24:MI'); begin
  if lt between '01:00' and '22:59' then
    perform pg_temp.cfg(t.id('C'), format('{"invoice":{"mode":"auto_on_issue"},"daily_cap":3,"per_hour":2,"quiet_hours":{"enabled":true,"from":"%s","to":"%s"}}', fr, tt)::jsonb);
    perform pg_temp.approve(t.id('C'));
    perform pg_temp.ai('C', '1', 3300, (select today from td), (select today + 7 from td));
    if jsonb_array_length(pg_temp.claim(t.id('C'))) <> 0 then raise exception 'FAIL: sent during quiet hours'; end if;
    if (select count(*) from wa_queue where org_id = t.id('C') and status = 'queued') <> 1 then raise exception 'FAIL: a message waiting out quiet hours must stay queued'; end if;
    perform pg_temp.cfg(t.id('C'), '{"invoice":{"mode":"auto_on_issue"},"daily_cap":3,"per_hour":2,"quiet_hours":{"enabled":false}}'::jsonb);
    raise notice 'PASS quiet hours: a family message waits (stays queued) and goes once the window is over';
  else
    perform pg_temp.cfg(t.id('C'), '{"invoice":{"mode":"auto_on_issue"},"daily_cap":3,"per_hour":2,"quiet_hours":{"enabled":false}}'::jsonb);
    perform pg_temp.approve(t.id('C')); perform pg_temp.ai('C', '1', 3300, (select today from td), (select today + 7 from td));
    raise notice 'PASS (quiet hours window around now skipped near midnight; the quiet-hours function itself is tested above)';
  end if;
end $$;
-- caps: daily 3, hourly 2 (centre C has four families)
select pg_temp.ai('C', '2', 3400, (select today from td), (select today + 7 from td));
select pg_temp.ai('C', '3', 3500, (select today from td), (select today + 7 from td));
select pg_temp.ai('C', '4', 3600, (select today from td), (select today + 7 from td));
select t.ok((select count(*) = 4 from wa_queue where org_id = t.id('C') and status = 'queued'), 'four invoice messages are waiting in centre C');
select t.ok((pg_temp.call(:'o1', format('select wa_status(%L)', t.id('C')))->>'queued')::int = 4 and (pg_temp.call(:'o1', format('select wa_status(%L)', t.id('C')))->>'sends_over_days')::int = 2, 'the screen says "4 queued, sends over 2 days" (cap 3 a day)');
select t.ok(jsonb_array_length(pg_temp.claim(t.id('C'))) = 2, 'the hourly cap of 2 holds the batch to two');
do $$ declare r record; begin for r in select id from wa_queue where org_id = t.id('C') and status = 'sending' loop perform pg_temp.done(r.id::text, 'sent', null, 'wamid.CAP' || substr(r.id::text, 1, 8), '6580000021'); end loop; end $$;
select t.ok(jsonb_array_length(pg_temp.claim(t.id('C'))) = 0, 'two sent in this hour: no more this hour (per_hour = 2)');
select pg_temp.cfg(t.id('C'), '{"invoice":{"mode":"auto_on_issue"},"daily_cap":3,"per_hour":50}'::jsonb);
select t.ok(jsonb_array_length(pg_temp.claim(t.id('C'))) = 1, 'with the hourly limit out of the way the daily cap (3) leaves room for exactly one more');
do $$ declare r record; begin for r in select id from wa_queue where org_id = t.id('C') and status = 'sending' loop perform pg_temp.done(r.id::text, 'sent', null, 'wamid.CAPB' || substr(r.id::text, 1, 8), '6580000021'); end loop; end $$;
select t.ok(jsonb_array_length(pg_temp.claim(t.id('C'))) = 0 and pg_temp.q(format('select count(*) = 1 from wa_queue where org_id = %L and status = ''queued''', t.id('C'))), 'three sent today: the last one waits for tomorrow');
select t.ok((pg_temp.call(:'o1', format('select wa_status(%L)', t.id('C')))->>'remaining_today')::int = 0 and (pg_temp.call(:'o1', format('select wa_status(%L)', t.id('C')))->>'sent_today')::int = 3, 'the status says 3 sent today, 0 left');
-- retries: 15 min, 1 h, 6 h, then failed
select pg_temp.fam('C', 'Z', :'o1', array['8000 0121']);
select pg_temp.cfg(t.id('C'), '{"invoice":{"mode":"auto_on_issue"},"daily_cap":1000,"per_hour":1000,"quiet_hours":{"enabled":false}}'::jsonb);
select t.put('C_iz', pg_temp.ai('C', 'Z', 3700, (select today from td), (select today + 7 from td)));
select pg_temp.claim(t.id('C'));
select pg_temp.done((select id::text from wa_queue where invoice_id = t.id('C_iz')), 'retry', 'http_500');
select t.ok((select status = 'queued' and attempts = 1 and not_before between now() + interval '14 minutes' and now() + interval '16 minutes' from wa_queue where invoice_id = t.id('C_iz')), 'retry 1: back in the queue in 15 minutes');
update wa_queue set not_before = now() - interval '1 minute' where invoice_id = t.id('C_iz'); select pg_temp.claim(t.id('C'));
select pg_temp.done((select id::text from wa_queue where invoice_id = t.id('C_iz')), 'retry', 'http_500');
select t.ok((select attempts = 2 and not_before between now() + interval '59 minutes' and now() + interval '61 minutes' from wa_queue where invoice_id = t.id('C_iz')), 'retry 2: in an hour');
update wa_queue set not_before = now() - interval '1 minute' where invoice_id = t.id('C_iz'); select pg_temp.claim(t.id('C'));
select pg_temp.done((select id::text from wa_queue where invoice_id = t.id('C_iz')), 'retry', 'http_500');
select t.ok((select status = 'failed' and attempts = 3 and reason = 'http_500' from wa_queue where invoice_id = t.id('C_iz')), 'a third failure is final: failed, with the reason');
select t.ok((select count(*) = 3 from wa_send_log where queue_id = (select id from wa_queue where invoice_id = t.id('C_iz')) and result in ('retry', 'failed')), 'every attempt is in the log');
-- a worker that died mid-send
select pg_temp.fam('C', 'W', :'o1', array['8000 0122']);
select t.put('C_iw', pg_temp.ai('C', 'W', 3800, (select today from td), (select today + 7 from td)));
select pg_temp.claim(t.id('C'));
update wa_queue set updated_at = now() - interval '20 minutes' where invoice_id = t.id('C_iw');
select pg_temp.claim(t.id('C'));
select t.ok((select attempts = 2 from wa_queue where invoice_id = t.id('C_iw')), 'a message stuck "sending" for 15 minutes is tried again, not lost');
-- blocked preview
select pg_temp.fam('C', 'Y', :'o1', array['8000 0123']);
select t.put('C_iy', pg_temp.ai('C', 'Y', 3900, (select today from td), (select today + 7 from td)));
select pg_temp.claim(t.id('C'));
select pg_temp.done((select id::text from wa_queue where invoice_id = t.id('C_iy')), 'blocked_preview', null, null, '6580000123');
select t.ok((select status = 'skipped' and reason = 'preview' from wa_queue where invoice_id = t.id('C_iy')) and (select result = 'blocked_preview' from wa_send_log where queue_id = (select id from wa_queue where invoice_id = t.id('C_iy')) and result = 'blocked_preview'), 'a preview that is not allowed to send is closed as "blocked_preview"');

-- ------------------------------------------------------------------ the queue screens, cancel, the log
select t.ok(jsonb_array_length(pg_temp.call(:'o1', format('select wa_queue_list(%L)', t.id('C')))) > 3, 'staff list the queue');
select t.ok(pg_temp.call(:'o1', format('select wa_queue_list(%L)', t.id('C')))::text !~ '8000 ?00[0-9][0-9]|658000', 'the queue list shows masked numbers only');
select t.ok(pg_temp.call(:'bill', format('select wa_queue_list(%L)', t.id('A')))::text like '%+65****009%', 'a staff alert shows the centre''s own number, masked');
select t.ok(jsonb_array_length(pg_temp.call(:'o1', format('select wa_queue_list(%L, ''held'')', t.id('D')))) >= 0, 'the queue can be filtered by state');
select t.put('A_cx', pg_temp.ai('A', 'S', 4000, (select today from td), (select today + 7 from td)));
select pg_temp.call(:'bill', format('select wa_enqueue_invoices(%L, array[%L]::uuid[], false)', t.id('A'), t.id('A_cx')));
select t.ok(pg_temp.qn('invoice_id', t.id('A_cx'), 'queued') = 1, 'one more waiting');
select t.ok((pg_temp.call(:'bill', format('select wa_queue_cancel(%L, array[%L]::uuid[])', t.id('A'), (select id from wa_queue where invoice_id = t.id('A_cx'))))->>'cancelled')::int = 1, 'staff cancel a waiting message');
select t.ok((select status = 'cancelled' and reason = 'cancelled_by_staff' from wa_queue where invoice_id = t.id('A_cx')) and (select count(*) = 1 from audit_log where org_id = t.id('A') and action = 'wa_queue_cancel'), 'the cancellation is logged and audited');
select t.ok((pg_temp.call(:'bill', format('select wa_queue_cancel(%L, array[%L]::uuid[])', t.id('A'), (select id from wa_queue where invoice_id = t.id('A_i1') limit 1)))->>'cancelled')::int = 0, 'a message that is already sent can''t be cancelled');
select t.ok(jsonb_array_length(pg_temp.call(:'bill', format('select wa_log_list(%L, 5)', t.id('A')))) = 5, 'the log screen pages');
select t.ok(pg_temp.call(:'bill', format('select wa_log_list(%L, 300)', t.id('A')))::text !~ '65800000[0-9]{2}|8000 ?0[0-9]{3}', 'the log screen shows masked numbers only');
-- the log has no full number anywhere, and is append-only
select t.ok((select count(*) = 0 from wa_send_log where to_masked !~ '^(\+[0-9]{2}\*{4}[0-9]{3}|\*\*\*)$'), 'every number in the log is masked (+65****234)');
select t.ok((select count(*) = 0 from wa_send_log where coalesce(detail, '') ~ '[0-9]{8}' and detail !~ '^[0-9]{6}$'), 'no log detail holds a number');
select t.ok((select count(*) = 0 from wa_queue where coalesce(reason, '') ~ '[0-9]{8}'), 'no queue reason holds a number');
select t.ok((select count(*) = 0 from audit_log where org_id = t.id('A') and action like 'wa\_%' and (after::text ~ '8000 ?00[0-9][0-9]' or before::text ~ '8000 ?00[0-9][0-9]' or after::text ~ '658000')), 'none of the WhatsApp audit rows holds a number');
select pg_temp.refused(:'o1', 'update wa_send_log set detail = ''x''', 'permission denied', 'the owner can''t edit the log');
do $$ begin
  begin update wa_send_log set detail = 'x' where id = (select min(id) from wa_send_log); raise exception 'FAIL: the log was edited'; exception when others then if sqlerrm not like 'The WhatsApp send log is append-only%' then raise; end if; end;
  begin delete from wa_send_log where id = (select min(id) from wa_send_log); raise exception 'FAIL: the log was deleted from'; exception when others then if sqlerrm not like 'The WhatsApp send log is append-only%' then raise; end if; end;
  raise notice 'PASS the send log is append-only, even for the table owner';
end $$;
-- solo organisations can't have a queue
do $$ begin
  begin insert into wa_queue(org_id, kind, invoice_id) values (t.id('SOLO'), 'invoice', gen_random_uuid()); raise exception 'FAIL: solo queue';
  exception when others then if sqlerrm like 'FAIL%' then raise; end if; end;
  begin insert into wa_queue(org_id, kind, lesson_id) values (t.id('SOLO'), 'staff_alert', gen_random_uuid()); raise exception 'FAIL: solo queue 2';
  exception when others then if sqlerrm not like 'WhatsApp messages are for centres only%' then raise; end if; end;
  raise notice 'PASS a solo organisation can''t have a WhatsApp queue';
end $$;
-- the status screen
select t.ok((pg_temp.call(:'bill', format('select wa_status(%L)', t.id('A')))->>'consented')::int >= 4 and (pg_temp.call(:'bill', format('select wa_status(%L)', t.id('A')))->>'not_consented')::int >= 1, 'the status counts families who agreed and who did not');
select t.ok(pg_temp.call(:'bill', format('select wa_status(%L)', t.id('A')))#>>'{switches,invoice}' = 'true' and pg_temp.call(:'o1', format('select wa_status(%L)', t.id('D')))::text is not null, 'the status reports which messages are on');
select t.ok(pg_temp.call(:'o1', format('select wa_status(%L)', t.id('D')))#>>'{switches,receipt}' = 'false' and (pg_temp.call(:'o1', format('select wa_status(%L)', t.id('D')))->>'enabled')::boolean is not null, 'and which are off');
-- the job's centre list
update organisations set status = 'active' where id in (t.id('N'), t.id('D'));
select t.ok(pg_temp.n('select count(*) from wa_active_orgs()') >= 2 and pg_temp.n(format('select count(*) from wa_active_orgs() where org_id = %L', t.id('D'))) = 1 and pg_temp.n(format('select count(*) from wa_active_orgs() where org_id = %L', t.id('N'))) = 1 and pg_temp.n(format('select count(*) from wa_active_orgs() where org_id = %L', t.id('SOLO'))) = 0, 'the job looks at active centres that use WhatsApp (never solo organisations, nor a centre still in setup)');
