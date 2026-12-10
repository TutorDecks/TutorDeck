-- PAY1 tests: parents pay a centre invoice online through the centre's OWN HitPay account (db/migration_pay1_hitpay.sql).
-- Covers: who may see / connect / disconnect (owner only; staff with and without record_payments, tutors, parents, other centres, anonymous never), WRITE-ONLY secrets (no role can select them;
-- no screen function, audit row or the export shows more than "ends ...1234"), when the family's page may offer "Pay online" (every reason it may not), one open link per invoice and
-- its reuse, the money path (a confirmed payment becomes the SAME rows centre_record_payment writes: integer cents, append-only, the invoice itself untouched), an invoice can be paid ONCE,
-- a replayed / duplicated webhook never records twice, another centre's request is refused, a wrong amount or an already-paid invoice waits for a person (never a second payment),
-- the append-only guards, and the export catalogue. Runs last in the chain (after b14_fix); reuses the t.* helpers when they exist and defines them when run alone.
-- All names and numbers are FAKE (@example.test, invented ids).
\set ON_ERROR_STOP on
set client_min_messages = notice;

create schema if not exists t;
grant usage on schema t to authenticated, service_role, anon;
create table if not exists t.ids (k text primary key, v uuid);
grant all on t.ids to authenticated, service_role, anon;
create or replace function t.id(p text) returns uuid language sql stable as $$ select v from t.ids where k = p $$;
create or replace function t.put(p text, v uuid) returns uuid language sql as $$ insert into t.ids values (p, v) on conflict (k) do update set v = excluded.v returning v $$;
create or replace function t.ok(c boolean, msg text) returns void language plpgsql as $$
begin if c is distinct from true then raise exception 'FAIL: %', msg; end if; raise notice 'PASS %', msg; end $$;
create or replace function t.as(u text) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated')::text, false) $$;
create or replace function t.centre_settings() returns jsonb language sql as $$ select '{
  "schema_version":1,"preset":"centre",
  "profile":{"gst_registered":true,"gst_rate_bp":900,"gst_inclusive":false,"invoice_prefix":"TEST","next_invoice_number":1},
  "calendar":{},"billing":{"model":"prepaid_packages"},"invoicing":{"grouping":"family"},
  "payments":{"modes":["manual_paynow"]},"lessons":{},"tutor_pay":{"mode":"report","payable_when":"parent_paid"},"data":{}}'::jsonb $$;
grant execute on all functions in schema t to authenticated, service_role, anon;

insert into auth.users(id, email) values
  ('00000000-0000-0000-0000-00000000b101', 'pay.owner@centre.test'), ('00000000-0000-0000-0000-00000000b102', 'pay.paym@centre.test'),
  ('00000000-0000-0000-0000-00000000b103', 'pay.bill@centre.test'),  ('00000000-0000-0000-0000-00000000b104', 'pay.rev@centre.test'),
  ('00000000-0000-0000-0000-00000000b105', 'pay.tutor@centre.test'), ('00000000-0000-0000-0000-00000000b106', 'pay.parent@centre.test'),
  ('00000000-0000-0000-0000-00000000b107', 'pay.owner2@centre.test'), ('00000000-0000-0000-0000-00000000b108', 'pay.owner3@centre.test')
on conflict (id) do nothing;
\set o1 '00000000-0000-0000-0000-00000000b101'
\set paym '00000000-0000-0000-0000-00000000b102'
\set bill '00000000-0000-0000-0000-00000000b103'
\set rev '00000000-0000-0000-0000-00000000b104'
\set tut '00000000-0000-0000-0000-00000000b105'
\set par '00000000-0000-0000-0000-00000000b106'
\set o2 '00000000-0000-0000-0000-00000000b107'
\set o3 '00000000-0000-0000-0000-00000000b108'

create temp table td as select (now() at time zone 'Asia/Singapore')::date as today;
grant select on td to authenticated, anon;

-- ------------------------------------------------------------------ helpers
create function pg_temp.settings(p_modes jsonb, p_hitpay jsonb default '{"paynow":true,"cards":false}', p_fees text default 'absorb', p_share boolean default true, p_overpay text default 'credit') returns jsonb language sql as $$
  select t.centre_settings()
         || jsonb_build_object('payments', jsonb_build_object('modes', p_modes, 'hitpay', p_hitpay, 'gateway_fees', p_fees, 'partial_payments', true, 'overpayments', p_overpay))
         || jsonb_build_object('invoicing', jsonb_build_object('grouping', 'family', 'due_days', 7, 'delivery', jsonb_build_object('share_link', p_share)))
         || jsonb_build_object('profile', (t.centre_settings()->'profile') || '{"reply_to_email":"office@centre.test","trading_name":"Pay Centre"}'::jsonb) $$;
create function pg_temp.cfg(p_org uuid, p_settings jsonb) returns void language plpgsql as $$
begin
  insert into org_settings(org_id, version, schema_version, effective_from, settings)
  values (p_org, (select coalesce(max(version), 0) + 1 from org_settings where org_id = p_org), 1, (select today from td), p_settings);
end $$;
create function pg_temp.inv(p_org uuid, p_hh uuid, p_stu uuid, p_total bigint, p_issue date, p_due date) returns uuid language plpgsql as $$
declare i uuid := gen_random_uuid();
begin
  insert into centre_invoices(id, org_id, kind, household_id, student_id, period_start, period_end)
  values (i, p_org, 'lesson', p_hh, p_stu, date_trunc('month', p_issue)::date, (date_trunc('month', p_issue) + interval '1 month - 1 day')::date);
  insert into centre_invoice_lines(org_id, invoice_id, position, description, qty, unit_cents) values (p_org, i, 1, 'Lessons', 1, p_total);
  update centre_invoices set status = 'issued', issue_date = p_issue, due_date = p_due, net_cents = p_total, total_cents = p_total where id = i;
  return i;
end $$;
create function pg_temp.fam(p_org text, p_key text, p_owner uuid) returns void language plpgsql as $$
declare hid uuid := gen_random_uuid(); sid uuid := gen_random_uuid();
begin
  insert into households(id, org_id, name) values (hid, t.id(p_org), 'Family ' || p_key);
  insert into students(id, tutor_id, org_id, name, household_id) values (sid, p_owner, t.id(p_org), 'Kid ' || p_key, hid);
  perform t.put(p_org || '_h_' || p_key, hid); perform t.put(p_org || '_s_' || p_key, sid);
end $$;
-- a fresh issued invoice for a family, in cents
create function pg_temp.ai(p_org text, p_key text, p_cents bigint, p_name text) returns uuid language plpgsql as $$
declare i uuid;
begin
  i := pg_temp.inv(t.id(p_org), t.id(p_org || '_h_' || p_key), t.id(p_org || '_s_' || p_key), p_cents, (select today from td) - 3, (select today from td) + 4);
  perform t.put(p_name, i); return i;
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
create function pg_temp.anon(p_sql text) returns jsonb language plpgsql as $$
declare r jsonb;
begin
  perform set_config('request.jwt.claims', '', false);
  perform set_config('role', 'anon', true);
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
create function pg_temp.srv(p_sql text) returns jsonb language plpgsql as $$
declare r jsonb;
begin
  perform set_config('request.jwt.claims', '', false);
  perform set_config('role', 'service_role', true);
  execute p_sql into r;
  perform set_config('role', 'postgres', true);
  return r;
end $$;
create function pg_temp.sc(p text) returns text language plpgsql security definer as $$ declare r text; begin execute p into r; return r; end $$;
create function pg_temp.n(p text) returns int language sql as $$ select pg_temp.sc(p)::int $$;
grant execute on all functions in schema pg_temp to public;
-- the server's three steps for a link, as the service role would do them: reserve → (HitPay answers) → finalise
create function pg_temp.link(p_org text, p_inv text, p_hp text) returns jsonb language plpgsql as $$
declare r jsonb;
begin
  r := pg_temp.srv(format('select pay_request_reserve(%L, %L, %L)', t.id(p_org), t.id(p_inv), null));
  if not (r->>'reuse')::boolean then
    perform pg_temp.srv(format('select to_jsonb(pay_request_finalise(%L, %L, %L))', r->>'id', p_hp, 'https://securecheckout.sandbox.hit-pay.com/payment-request/@x/' || p_hp || '/checkout'));
  end if;
  return r;
end $$;
create function pg_temp.complete(p_org text, p_hp_req text, p_hp_pay text, p_cents bigint, p_status text default 'completed', p_cur text default 'SGD') returns jsonb language sql as $$
  select pg_temp.srv(format('select pay_gateway_complete(%L, %L, %L, %s, %L, %L)', t.id(p_org), p_hp_req, p_hp_pay, p_cents, p_cur, p_status)) $$;
create function pg_temp.balance(p_inv text) returns bigint language sql as $$
  select pg_temp.sc(format('select balance_cents from centre_balance_rows(%L, array[%L::uuid])', (select org_id from centre_invoices where id = t.id(p_inv)), t.id(p_inv)))::bigint $$;
create function pg_temp.payn(p_org text) returns int language sql as $$ select pg_temp.n(format('select count(*) from centre_payments where org_id = %L', t.id(p_org))) $$;

-- ------------------------------------------------------------------ the centres
-- A: HitPay on (PayNow only) · B: another centre with HitPay on · C: HitPay not in the "ways to pay" · D: gateway fees passed on (not built) · E: share links off
select t.as(:'o1'); set role authenticated;
select t.put('A', org_create_centre('Pay Centre A', pg_temp.settings('["manual_paynow","hitpay"]')));
select t.put('C', org_create_centre('Pay Centre C', pg_temp.settings('["manual_paynow"]')));
select t.put('D', org_create_centre('Pay Centre D', pg_temp.settings('["manual_paynow","hitpay"]', '{"paynow":true,"cards":false}', 'pass_on')));
select t.put('E', org_create_centre('Pay Centre E', pg_temp.settings('["manual_paynow","hitpay"]', '{"paynow":true,"cards":false}', 'absorb', false)));
select t.as(:'o2');
select t.put('B', org_create_centre('Pay Centre B', pg_temp.settings('["manual_paynow","hitpay"]')));
reset role; select set_config('request.jwt.claims', '', false);
select t.put('SOLO', org_personal(:'o3'));
insert into memberships(org_id, user_id, display_name, role, permissions, status) values
  (t.id('A'), :'paym', 'Payments Pat', 'staff', array['record_payments'], 'active'),
  (t.id('A'), :'bill', 'Billing Bea',  'staff', array['issue_invoices'], 'active'),
  (t.id('A'), :'rev',  'Revenue Rae',  'staff', array['view_revenue'], 'active'),
  (t.id('A'), :'tut',  'Tutor Tia',    'tutor', '{}', 'active'),
  (t.id('A'), :'par',  'Parent Pia',   'parent', '{}', 'active');

select pg_temp.fam('A', '1', :'o1'); select pg_temp.fam('A', '2', :'o1'); select pg_temp.fam('A', '3', :'o1'); select pg_temp.fam('A', '4', :'o1'); select pg_temp.fam('A', '5', :'o1');
select pg_temp.fam('A', '6', :'o1');
select pg_temp.fam('B', '1', :'o2'); select pg_temp.fam('C', '1', :'o1'); select pg_temp.fam('D', '1', :'o1'); select pg_temp.fam('E', '1', :'o1');

-- ------------------------------------------------------------------ tables: nobody reaches them from a browser
select pg_temp.refused(:'o1', 'select * from pay_secrets', 'permission denied', 'the OWNER can''t select the secrets table');
select pg_temp.refused(:'o1', 'select * from pay_connections', 'permission denied', 'the owner can''t select the connections table');
select pg_temp.refused(:'o1', 'select * from pay_requests', 'permission denied', 'the owner can''t select the requests table');
select pg_temp.refused(:'tut', 'select * from pay_events', 'permission denied', 'a tutor can''t read the log table');
select pg_temp.refused(:'paym', 'select * from pay_requests', 'permission denied', 'staff can''t read the requests table');
select pg_temp.refused(:'par', 'select * from pay_secrets', 'permission denied', 'a parent can''t read the secrets table');
select pg_temp.refused('', 'select * from pay_secrets', 'permission denied', 'anonymous can''t read the secrets table');
select pg_temp.refused(:'o1', format('insert into pay_secrets(org_id, kind, cipher, key_id) values (%L, ''api_key'', ''v1.aaaaaaaaaaaaaaaaaaaa'', ''k1'')', t.id('A')), 'permission denied', 'the owner can''t write the secrets table');
select pg_temp.refused(:'o1', format('select pay_secret_read(%L, ''api_key'')', t.id('A')), 'permission denied', 'no browser role can call pay_secret_read');
select pg_temp.refused(:'o1', format('select pay_secret_save(%L, %L, ''api_key'', ''v1.aaaaaaaaaaaaaaaaaaaa'', ''k1'', ''1234'')', t.id('A'), :'o1'), 'permission denied', 'no browser role can call pay_secret_save');
select pg_temp.refused(:'o1', format('select pay_gateway_complete(%L, ''x'', ''y'', 100, ''SGD'', ''completed'')', t.id('A')), 'permission denied', 'no browser role can call pay_gateway_complete');
select pg_temp.refused(:'o1', format('select pay_request_reserve(%L, %L, null)', t.id('A'), gen_random_uuid()), 'permission denied', 'no browser role can reserve a request');
select pg_temp.refused('', 'select pay_token_gate(gen_random_uuid())', 'permission denied', 'anonymous can''t call the server''s token gate');
select pg_temp.refused('', format('select pay_conn_lookup(%L)', 'abcdefabcdefabcdefabcdef'), 'permission denied', 'anonymous can''t look a centre up by its webhook key');

-- ------------------------------------------------------------------ the owner's connection screen: who may see it, who may change it
select t.ok((pg_temp.call(:'o1', format('select pay_connection_get(%L)', t.id('A')))->>'connected')::boolean is false, 'a new centre is not connected');
select t.ok((pg_temp.call(:'o1', format('select pay_connection_get(%L)', t.id('A')))->>'can_edit')::boolean, 'the owner can edit');
select t.ok(pg_temp.call(:'paym', format('select pay_connection_get(%L)', t.id('A'))) is not null, 'staff who record payments see the screen');
select t.ok(pg_temp.call(:'bill', format('select pay_connection_get(%L)', t.id('A'))) is not null, 'staff who issue invoices see the screen');
select t.ok((pg_temp.call(:'paym', format('select pay_connection_get(%L)', t.id('A')))->>'can_edit')::boolean is false, 'staff who record payments can NOT edit');
select pg_temp.refused(:'rev', format('select pay_connection_get(%L)', t.id('A')), 'NOT_ALLOWED', 'staff with only "view revenue" see nothing');
select pg_temp.refused(:'tut', format('select pay_connection_get(%L)', t.id('A')), 'NOT_FOUND', 'a tutor has no access at all');
select pg_temp.refused(:'par', format('select pay_connection_get(%L)', t.id('A')), 'NOT_FOUND', 'a parent has no access');
select pg_temp.refused(:'o2', format('select pay_connection_get(%L)', t.id('A')), 'NOT_FOUND', 'another centre''s owner has no access');
select pg_temp.refused(:'o3', format('select pay_connection_get(%L)', t.id('SOLO')), 'NOT_FOUND', 'a solo tutor has no online payment for families');
select pg_temp.refused('', format('select pay_connection_get(%L)', t.id('A')), 'permission denied', 'anonymous: no access');
-- connecting / disconnecting: the OWNER only (staff with record_payments included)
select pg_temp.refused(:'paym', format('select pay_connection_set(%L, ''sandbox'')', t.id('A')), 'NOT_ALLOWED', 'staff WITH record_payments can''t connect');
select pg_temp.refused(:'bill', format('select pay_connection_set(%L, ''sandbox'')', t.id('A')), 'NOT_ALLOWED', 'staff without record_payments can''t connect');
select pg_temp.refused(:'rev', format('select pay_connection_set(%L, ''sandbox'')', t.id('A')), 'NOT_ALLOWED', 'view-revenue staff can''t connect');
select pg_temp.refused(:'tut', format('select pay_connection_set(%L, ''sandbox'')', t.id('A')), 'NOT_FOUND', 'a tutor can''t connect');
select pg_temp.refused(:'o2', format('select pay_connection_set(%L, ''sandbox'')', t.id('A')), 'NOT_FOUND', 'another centre''s owner can''t connect it');
select pg_temp.refused(:'o1', format('select pay_connection_set(%L, ''moon'')', t.id('A')), 'BAD_VALUE', 'an unknown environment is refused');
select pg_temp.refused(:'paym', format('select pay_connection_remove(%L)', t.id('A')), 'NOT_ALLOWED', 'staff WITH record_payments can''t disconnect');
select pg_temp.refused(:'bill', format('select pay_connection_remove(%L)', t.id('A')), 'NOT_ALLOWED', 'staff without record_payments can''t disconnect');
select pg_temp.refused(:'tut', format('select pay_connection_remove(%L)', t.id('A')), 'NOT_FOUND', 'a tutor can''t disconnect');
select t.ok((pg_temp.call(:'o1', format('select to_jsonb(pay_connect_gate(%L))', t.id('A')))::text)::boolean, 'the owner passes the server''s connect gate');
select pg_temp.refused(:'paym', format('select pay_connect_gate(%L)', t.id('A')), 'NOT_ALLOWED', 'staff with record_payments fail the server''s connect gate');
select pg_temp.refused(:'bill', format('select pay_connect_gate(%L)', t.id('A')), 'NOT_ALLOWED', 'staff who issue invoices fail it');
select pg_temp.refused(:'tut', format('select pay_connect_gate(%L)', t.id('A')), 'NOT_FOUND', 'a tutor fails it');
select pg_temp.refused('', format('select pay_connect_gate(%L)', t.id('A')), 'permission denied', 'anonymous fails it');
-- secrets can only be saved FOR the owner of that centre (the server passes the verified user)
select pg_temp.refused(:'o1', format('select pay_secret_save(%L, %L, ''api_key'', ''x'', ''k1'', '''')', t.id('A'), :'o1'), 'permission denied', 'a signed-in browser can''t call the save function');

-- the owner connects (sandbox) -- the server then saves the two secrets for that owner
select t.ok((pg_temp.call(:'o1', format('select pay_connection_set(%L, ''sandbox'')', t.id('A')))->>'configured')::boolean, 'the owner picks the sandbox environment');
select t.ok(pg_temp.call(:'o1', format('select pay_connection_get(%L)', t.id('A')))->>'hook_key' ~ '^[0-9a-f]{32}$', 'the owner sees the webhook key');
select t.ok(pg_temp.call(:'paym', format('select pay_connection_get(%L)', t.id('A')))->>'hook_key' is null, 'staff do NOT see the webhook key (owner only)');
select pg_temp.refused(:'o1', 'select 1 from pay_connections', 'permission denied', 'still no direct table access');
select t.ok((pg_temp.srv(format('select pay_secret_save(%L, %L, ''api_key'', %L, ''k1'', ''beef'')', t.id('A'), :'o1', 'v1.AAAAAAAAAAAAAAAAAAAAAAAA.SECRETCIPHERNOTFORBROWSERS'))->>'ok')::boolean, 'the server saves the encrypted API key for the owner');
select t.ok((pg_temp.call(:'o1', format('select pay_connection_get(%L)', t.id('A')))#>>'{secrets,api_key,ends}') = '...beef', 'the screen shows only "ends ...beef" for the saved key');
select t.ok((pg_temp.call(:'o1', format('select pay_connection_get(%L)', t.id('A')))->>'connected')::boolean is false, 'one secret is not enough: not connected yet');
do $$ begin
  begin perform pg_temp.srv(format('select pay_secret_save(%L, %L, ''api_key'', ''v1.AAAAAAAAAAAAAAAAAAAAAAAA.BBBBBBBB'', ''k1'', ''1234'')', t.id('A'), '00000000-0000-0000-0000-00000000b102')); raise exception 'FAIL staff saved a secret';
  exception when others then if sqlerrm not like 'NOT_ALLOWED%' then raise; end if; end;
  begin perform pg_temp.srv(format('select pay_secret_save(%L, %L, ''api_key'', ''v1.AAAAAAAAAAAAAAAAAAAAAAAA.BBBBBBBB'', ''k1'', ''1234'')', t.id('A'), '00000000-0000-0000-0000-00000000b107')); raise exception 'FAIL another owner saved a secret';
  exception when others then if sqlerrm not like 'NOT_ALLOWED%' then raise; end if; end;
  begin perform pg_temp.srv(format('select pay_secret_save(%L, %L, ''card_number'', ''v1.AAAAAAAAAAAAAAAAAAAAAAAA.BBBBBBBB'', ''k1'', ''1234'')', t.id('A'), '00000000-0000-0000-0000-00000000b101')); raise exception 'FAIL odd kind saved';
  exception when others then if sqlerrm not like 'BAD_VALUE%' then raise; end if; end;
  begin perform pg_temp.srv(format('select pay_secret_save(%L, %L, ''api_key'', ''v1.AAAAAAAAAAAAAAAAAAAAAAAA.BBBBBBBB'', ''k1'', ''1234'')', t.id('C'), '00000000-0000-0000-0000-00000000b101')); raise exception 'FAIL saved before choosing the environment';
  exception when others then if sqlerrm not like 'BAD_VALUE%' then raise; end if; end;
  begin perform pg_temp.srv(format('select pay_secret_save(%L, %L, ''api_key'', ''v1.AAAAAAAAAAAAAAAAAAAAAAAA.BBBBBBBB'', ''k1'', ''1234'')', t.id('B'), '00000000-0000-0000-0000-00000000b101')); raise exception 'FAIL saved for a centre the user does not own';
  exception when others then if sqlerrm not like 'NOT_ALLOWED%' then raise; end if; end;
  raise notice 'PASS only the centre''s own owner can have secrets saved (staff, another owner, an unknown kind, an unconfigured centre and a foreign centre are all refused)';
end $$;
select pg_temp.srv(format('select pay_secret_save(%L, %L, ''webhook_salt'', %L, ''k1'', ''9f3a'')', t.id('A'), :'o1', 'v1.AAAAAAAAAAAAAAAAAAAAAAAA.ANOTHERSECRETCIPHERTEXT'));
select t.ok((pg_temp.call(:'o1', format('select pay_connection_get(%L)', t.id('A')))->>'connected')::boolean, 'both secrets saved: connected');
select t.ok((pg_temp.call(:'paym', format('select pay_connection_get(%L)', t.id('A')))#>>'{secrets,api_key,ends}') = '', 'staff see "saved" but not even the last four characters');
select t.ok((pg_temp.call(:'paym', format('select pay_connection_get(%L)', t.id('A')))#>>'{secrets,api_key,saved}')::boolean, 'staff see that the key is saved');
-- the secret never appears anywhere a screen, an audit row or the export can show it
select t.ok(pg_temp.n(format($q$ select count(*) from audit_log where org_id = %L and (to_jsonb(audit_log)::text like '%%SECRETCIPHER%%' or to_jsonb(audit_log)::text like '%%ANOTHERSECRET%%') $q$, t.id('A'))) = 0, 'no audit row holds any part of a secret');
select t.ok(pg_temp.n(format($q$ select count(*) from audit_log where org_id = %L and action in ('pay_secret_saved', 'pay_connection_set') $q$, t.id('A'))) >= 3, 'saving and connecting are audit-logged');
select t.ok(pg_temp.call(:'o1', format('select pay_connection_get(%L)', t.id('A')))::text !~* 'cipher' and pg_temp.call(:'o1', format('select pay_requests_list(%L)', t.id('A')))::text !~* 'cipher', 'no screen function returns ciphertext');
select t.ok(pg_temp.n(format($q$ select count(*) from org_export_catalog() where tbl in ('pay_secrets', 'pay_connections', 'pay_requests', 'pay_events') and mode = 'exclude' and length(reason) > 30 $q$)) = 4, 'the export lists the four tables as excluded, each with a reason');
select t.ok(pg_temp.n($q$ select count(*) from org_export_catalog() where tbl = 'wa_secrets' and mode = 'exclude' $q$) = 1 and pg_temp.n($q$ select count(*) from org_export_catalog() where tbl = 'family_events' $q$) = 1,
  'the export catalogue still carries WhatsApp''s and the family tools'' rows');
select t.ok(pg_temp.n($q$ select count(*) from information_schema.tables t where t.table_schema = 'public' and exists (select 1 from information_schema.columns c where c.table_schema = 'public' and c.table_name = t.table_name and c.column_name = 'org_id')
   and t.table_name like 'pay\_%' and t.table_name not in (select tbl from org_export_catalog()) $q$) = 0, 'every online-payment table with an org_id is in the export catalogue');

-- ------------------------------------------------------------------ the family's page: when is "Pay online" offered
select pg_temp.ai('A', '1', 12345, 'I1');
select t.put('I1TOK', (pg_temp.call(:'o1', format('select centre_invoice_share_link(%L)', t.id('I1')))->>'token')::uuid);
select t.ok((pg_temp.anon(format('select pay_offer(%L)', t.id('I1TOK')))->>'available')::boolean, 'a connected centre with HitPay on: the family''s page may offer Pay online');
select t.ok(pg_temp.anon(format('select pay_offer(%L)', t.id('I1TOK')))->'methods' = '["paynow_online"]'::jsonb, 'the methods follow the centre''s settings (PayNow only)');
select t.ok((pg_temp.anon(format('select pay_offer(%L)', t.id('I1TOK')))->>'amount_cents')::bigint = 12345 and pg_temp.anon(format('select pay_offer(%L)', t.id('I1TOK')))->>'environment' = 'sandbox', 'the offer carries the balance and the environment, nothing secret');
select t.ok(pg_temp.anon('select pay_offer(gen_random_uuid())') is null and pg_temp.anon('select pay_offer(null)') is null, 'a wrong or empty token gets nothing');
select t.ok((pg_temp.anon(format('select pay_offer(%L)', t.id('I1TOK')))::text !~* 'cipher|salt|api_key|hook'), 'the offer shows no key, salt or webhook address');
-- settings decide: cards on adds card; hitpay off in "ways to pay" turns it off; fees passed on (not built) is honest; share links off hides the page
select pg_temp.cfg(t.id('A'), pg_temp.settings('["manual_paynow","hitpay"]', '{"paynow":true,"cards":true}'));
select t.ok(pg_temp.anon(format('select pay_offer(%L)', t.id('I1TOK')))->'methods' = '["paynow_online","card"]'::jsonb, 'PayNow and cards both on: both offered');
select pg_temp.cfg(t.id('A'), pg_temp.settings('["manual_paynow","hitpay"]', '{"paynow":false,"cards":true}'));
select t.ok(pg_temp.anon(format('select pay_offer(%L)', t.id('I1TOK')))->'methods' = '["card"]'::jsonb, 'cards only: only card');
select pg_temp.cfg(t.id('A'), pg_temp.settings('["manual_paynow","hitpay"]', '{"paynow":false,"cards":false}'));
select t.ok(pg_temp.anon(format('select pay_offer(%L)', t.id('I1TOK')))->>'reason' = 'no_methods' and not (pg_temp.anon(format('select pay_offer(%L)', t.id('I1TOK')))->>'available')::boolean, 'neither method on: nothing to offer');
select pg_temp.cfg(t.id('A'), pg_temp.settings('["manual_paynow"]'));
select t.ok(pg_temp.anon(format('select pay_offer(%L)', t.id('I1TOK')))->>'reason' = 'not_enabled', 'HitPay not among the ways to pay: not offered');
select pg_temp.cfg(t.id('A'), pg_temp.settings('["manual_paynow","hitpay"]', '{"paynow":true,"cards":false}', 'pass_on'));
select t.ok(pg_temp.anon(format('select pay_offer(%L)', t.id('I1TOK')))->>'reason' = 'fees', 'fees "passed on" is not built: online payment stays off rather than silently absorbing the fee');
select pg_temp.cfg(t.id('A'), pg_temp.settings('["manual_paynow","hitpay"]', '{"paynow":true,"cards":false}', 'absorb', false));
select t.ok(pg_temp.anon(format('select pay_offer(%L)', t.id('I1TOK'))) is null, 'share links switched off: the page is not available at all');
select pg_temp.cfg(t.id('A'), pg_temp.settings('["manual_paynow","hitpay"]'));
select t.ok((pg_temp.anon(format('select pay_offer(%L)', t.id('I1TOK')))->>'available')::boolean, 'back to PayNow only, absorbing the fee: offered again');
-- not connected (centre C has HitPay in its settings only after we add it)
select pg_temp.cfg(t.id('C'), pg_temp.settings('["manual_paynow","hitpay"]'));
select pg_temp.ai('C', '1', 5000, 'IC1');
select t.put('ICTOK', (pg_temp.call(:'o1', format('select centre_invoice_share_link(%L)', t.id('IC1')))->>'token')::uuid);
select t.ok(pg_temp.anon(format('select pay_offer(%L)', t.id('ICTOK')))->>'reason' = 'not_connected', 'HitPay on in the settings but never connected: not offered');
-- an expired link is gone
update centre_invoice_share set expires_on = (select today from td) - 1 where invoice_id = t.id('I1');
select t.ok(pg_temp.anon(format('select pay_offer(%L)', t.id('I1TOK'))) is null, 'an expired link offers nothing');
update centre_invoice_share set expires_on = null where invoice_id = t.id('I1');

-- ------------------------------------------------------------------ one open link per invoice, reused; the amount is the balance NOW
select t.put('R1', (pg_temp.link('A', 'I1', 'hp_req_000001')->>'id')::uuid);
select t.ok(pg_temp.n(format('select count(*) from pay_requests where invoice_id = %L and status = ''pending''', t.id('I1'))) = 1, 'one pending request after the first tap');
select t.ok((pg_temp.srv(format('select pay_request_reserve(%L, %L, null)', t.id('A'), t.id('I1')))->>'reuse')::boolean, 'a second tap reuses the same open link');
select t.ok(pg_temp.srv(format('select pay_request_reserve(%L, %L, null)', t.id('A'), t.id('I1')))->>'checkout_url' like 'https://%', 'the reused link is the same checkout address');
select t.ok(pg_temp.n(format('select count(*) from pay_requests where invoice_id = %L', t.id('I1'))) = 1, 'no second row was made');
select t.ok(pg_temp.n(format('select amount_cents from pay_requests where id = %L', t.id('R1'))) = 12345, 'the request holds the invoice balance in integer cents');
select pg_temp.refused(:'o1', format('select pay_request_reserve(%L, %L, null)', t.id('A'), t.id('I1')), 'permission denied', 'a browser can''t reserve (only the server does, after its own gate)');
-- another centre's invoice can't be reserved under this centre
do $$ begin
  begin perform pg_temp.srv(format('select pay_request_reserve(%L, %L, null)', t.id('B'), t.id('I1'))); raise exception 'FAIL reserved another centre''s invoice';
  exception when others then if sqlerrm not like 'NOT_FOUND%' then raise; end if; end;
  raise notice 'PASS a request can''t be reserved for another centre''s invoice';
end $$;
-- the staff gate (the server asks AS the caller): staff who issue or record see it, others don't
select t.ok((pg_temp.call(:'bill', format('select pay_staff_link_gate(%L)', t.id('I1')))->>'available')::boolean, 'staff who issue invoices may make a Pay online link');
select t.ok((pg_temp.call(:'paym', format('select pay_staff_link_gate(%L)', t.id('I1')))->>'available')::boolean, 'staff who record payments may too');
select pg_temp.refused(:'rev', format('select pay_staff_link_gate(%L)', t.id('I1')), 'NOT_ALLOWED', 'view-revenue staff may not');
select pg_temp.refused(:'tut', format('select pay_staff_link_gate(%L)', t.id('I1')), 'NOT_FOUND', 'a tutor may not');
select pg_temp.refused(:'par', format('select pay_staff_link_gate(%L)', t.id('I1')), 'NOT_FOUND', 'a parent may not');
select pg_temp.refused(:'o2', format('select pay_staff_link_gate(%L)', t.id('I1')), 'NOT_FOUND', 'another centre''s owner may not');
select pg_temp.refused('', format('select pay_staff_link_gate(%L)', t.id('I1')), 'permission denied', 'anonymous may not');
select t.ok(pg_temp.srv(format('select pay_token_gate(%L)', t.id('I1TOK')))->>'invoice_id' = t.id('I1')::text, 'the server''s token gate finds the invoice for a valid link');
select t.ok(pg_temp.srv('select to_jsonb(pay_token_gate(gen_random_uuid()))') = 'null'::jsonb or pg_temp.srv('select pay_token_gate(gen_random_uuid())') is null, 'a made-up token finds nothing');

-- ------------------------------------------------------------------ THE MONEY: a confirmed payment becomes the same rows "Record payment" writes
create temp table before_pay as select pg_temp.payn('A') as n, (select count(*) from centre_payment_allocations where org_id = t.id('A')) as allocs, (select count(*) from centre_invoices where org_id = t.id('A')) as invs,
  (select total_cents from centre_invoices where id = t.id('I1')) as total, (select md5(to_jsonb(i)::text) from centre_invoices i where id = t.id('I1')) as inv_md5;
grant select on before_pay to public;
select t.ok(pg_temp.complete('A', 'hp_req_000001', 'hp_pay_000001', 12345)->>'recorded' = 'true', 'HitPay says paid: the payment is recorded');
select t.ok(pg_temp.payn('A') = (select n from before_pay) + 1, 'exactly one payment row was added');
select t.ok(pg_temp.n(format('select count(*) from centre_payment_allocations where org_id = %L', t.id('A'))) = (select allocs from before_pay) + 1, 'exactly one allocation row was added');
select t.ok(pg_temp.n(format($q$ select count(*) from centre_payments p join centre_payment_allocations a on a.payment_id = p.id and a.org_id = p.org_id
   where p.org_id = %L and p.kind = 'payment' and p.method = 'other' and p.amount_cents = 12345 and p.reference = 'HitPay hp_pay_000001' and p.household_id = %L and a.invoice_id = %L and a.cents = 12345 and p.received_on = %L $q$,
   t.id('A'), t.id('A_h_1'), t.id('I1'), (select today from td))) = 1, 'the payment is the ordinary kind: method other, reference "HitPay <payment id>", the invoice''s family, integer cents, today in the centre''s time');
select t.ok(pg_temp.n(format('select count(*) from centre_payments where org_id = %L and recorded_by = %L', t.id('A'), :'o1')) >= 1, 'it is recorded under the centre''s owner (the audit says it came from the gateway)');
select t.ok(pg_temp.balance('I1') = 0 and (select md5(to_jsonb(i)::text) from centre_invoices i where id = t.id('I1')) = (select inv_md5 from before_pay), 'the invoice is paid in full and the issued invoice row itself is byte-for-byte unchanged');
select t.ok(pg_temp.n(format($q$ select count(*) from pay_requests where id = %L and status = 'completed' and payment_id is not null and hitpay_payment_id = 'hp_pay_000001' and completed_at is not null $q$, t.id('R1'))) = 1, 'the request is completed and points at the payment');
select t.ok(pg_temp.n(format($q$ select count(*) from audit_log where org_id = %L and action in ('centre_payment_record', 'pay_gateway_recorded') and row_id in (%L, (select payment_id::text from pay_requests where id = %L)) $q$, t.id('A'), t.id('R1')::text, t.id('R1'))) >= 2,
  'both the ordinary payment audit row and the gateway audit row exist');
select t.ok(pg_temp.anon(format('select pay_offer(%L)', t.id('I1TOK')))->>'reason' = 'paid' and not (pg_temp.anon(format('select pay_offer(%L)', t.id('I1TOK')))->>'available')::boolean, 'the family''s page now says paid: no second Pay online');
-- the claims are put back: the service role has no user again after the money path
-- an invoice can be paid ONCE: no new link, and a second payment id can't create a second payment
do $$ begin
  begin perform pg_temp.srv(format('select pay_request_reserve(%L, %L, null)', t.id('A'), t.id('I1'))); raise exception 'FAIL a paid invoice got a new link';
  exception when others then if sqlerrm not like 'NOT_ALLOWED: that invoice is already paid%' then raise; end if; end;
  raise notice 'PASS a paid invoice can''t get another payment link';
end $$;
-- replay: the same webhook again, three times
select t.ok((pg_temp.complete('A', 'hp_req_000001', 'hp_pay_000001', 12345)->>'duplicate')::boolean, 'a replayed webhook is recognised as a duplicate');
select pg_temp.complete('A', 'hp_req_000001', 'hp_pay_000001', 12345); select pg_temp.complete('A', 'hp_req_000001', 'hp_pay_000001', 12345);
select t.ok(pg_temp.payn('A') = (select n from before_pay) + 1, 'three replays: still exactly one payment');
select t.ok((pg_temp.complete('A', 'hp_req_000001', 'hp_pay_000001', 12345)->>'recorded')::boolean is false, 'a duplicate reports recorded = false');
select t.ok(pg_temp.n(format($q$ select count(*) from pay_events where org_id = %L and kind = 'duplicate' $q$, t.id('A'))) >= 3, 'every replay is in the log');
-- a different HitPay payment id on the same, already settled request: never a second payment, flagged for a person
select t.ok((pg_temp.complete('A', 'hp_req_000001', 'hp_pay_000099', 12345)->>'needs_attention')::boolean, 'a second payment id on a settled request is flagged');
select t.ok(pg_temp.payn('A') = (select n from before_pay) + 1, 'and still no second payment row');
-- the same payment id presented for another request of the same centre
select pg_temp.ai('A', '2', 8000, 'I2'); select pg_temp.link('A', 'I2', 'hp_req_000002');
select t.ok((pg_temp.complete('A', 'hp_req_000002', 'hp_pay_000001', 8000)->>'duplicate')::boolean and pg_temp.balance('I2') = 8000, 'one HitPay payment id can never pay two invoices');

-- another centre's request: refused, nothing recorded, in B's own log
select pg_temp.ai('B', '1', 7000, 'IB1');
insert into pay_connections(org_id, environment, saved_by) values (t.id('B'), 'sandbox', :'o2') on conflict do nothing;
insert into pay_secrets(org_id, kind, cipher, key_id, last4) values (t.id('B'), 'api_key', 'v1.BBBBBBBBBBBBBBBBBBBBBBBB.CCCCCCCC', 'k1', 'aaaa'), (t.id('B'), 'webhook_salt', 'v1.BBBBBBBBBBBBBBBBBBBBBBBB.DDDDDDDD', 'k1', 'bbbb') on conflict do nothing;
select pg_temp.link('B', 'IB1', 'hp_req_00000b');
select t.ok(pg_temp.complete('B', 'hp_req_000002', 'hp_pay_0000b1', 8000)->>'code' = 'not_found' and pg_temp.balance('I2') = 8000, 'centre B''s webhook can''t pay centre A''s invoice (refused, nothing recorded)');
select t.ok(pg_temp.n(format($q$ select count(*) from pay_events where org_id = %L and kind = 'refused' and detail = 'request of another centre' $q$, t.id('B'))) = 1, 'the refusal is logged on the centre that sent it');
select t.ok(pg_temp.complete('A', 'hp_req_00000b', 'hp_pay_0000b2', 7000)->>'code' = 'not_found' and pg_temp.balance('IB1') = 7000, 'and the other way round');
select t.ok(pg_temp.complete('A', 'hp_req_does_not_exist', 'hp_pay_0000b3', 100)->>'code' = 'not_found', 'an unknown request id is refused');
select t.ok(pg_temp.complete('A', '', 'hp_pay_0000b4', 100)->>'code' = 'bad_payload' and pg_temp.complete('A', 'hp_req_000002', '', 100)->>'code' = 'bad_payload', 'a payload without ids is refused');
select t.ok(pg_temp.complete('B', 'hp_req_00000b', 'hp_pay_0000b5', 7000)->>'recorded' = 'true' and pg_temp.balance('IB1') = 0, 'centre B''s own payment is recorded for B');

-- a wrong amount or currency waits for a person, never recorded
select t.ok((pg_temp.complete('A', 'hp_req_000002', 'hp_pay_000003', 7999)->>'needs_attention')::boolean and pg_temp.balance('I2') = 8000, 'a different amount than the link asked for: nothing recorded, flagged');
select t.ok(pg_temp.n(format($q$ select count(*) from pay_requests where id = (select id from pay_requests where hitpay_request_id = 'hp_req_000002') and status = 'needs_attention' and attention like 'HitPay reported a different amount%%' $q$)) = 1, 'the request says why in plain words');
-- needs attention: who may mark it dealt with
select pg_temp.refused(:'bill', format('select pay_request_resolve(%L, %L, ''done'')', t.id('A'), (select id from pay_requests where hitpay_request_id = 'hp_req_000002')), 'NOT_ALLOWED', 'staff without record_payments can''t mark it dealt with');
select pg_temp.refused(:'paym', format('select pay_request_resolve(%L, %L, '' '')', t.id('A'), (select id from pay_requests where hitpay_request_id = 'hp_req_000002')), 'BAD_VALUE', 'a note is required');
select pg_temp.refused(:'tut', format('select pay_request_resolve(%L, %L, ''x'')', t.id('A'), (select id from pay_requests where hitpay_request_id = 'hp_req_000002')), 'NOT_FOUND', 'a tutor can''t');
select t.ok((pg_temp.call(:'paym', format('select pay_request_resolve(%L, %L, ''checked in the HitPay dashboard'')', t.id('A'), (select id from pay_requests where hitpay_request_id = 'hp_req_000002')))->>'ok')::boolean, 'staff who record payments can mark it dealt with, with a note');
select t.ok((pg_temp.call(:'o1', format('select pay_connection_get(%L)', t.id('A')))#>>'{counts,needs_attention}')::int = 0, 'it leaves the "needs attention" count');
select pg_temp.refused(:'paym', format('select pay_request_resolve(%L, %L, ''again'')', t.id('A'), (select id from pay_requests where hitpay_request_id = 'hp_req_000002')), 'NOT_ALLOWED', 'and can''t be resolved twice');

-- a failed payment closes the request; a currency other than SGD is a mismatch
select pg_temp.ai('A', '3', 3000, 'I3'); select pg_temp.link('A', 'I3', 'hp_req_000003');
select t.ok(pg_temp.complete('A', 'hp_req_000003', 'hp_pay_000004', 3000, 'failed')->>'code' = 'failed' and pg_temp.n(format('select count(*) from pay_requests where hitpay_request_id = ''hp_req_000003'' and status = ''failed''')) = 1, 'a failed payment closes the request and records nothing');
select t.ok(pg_temp.complete('A', 'hp_req_000003', 'hp_pay_000005', 3000, 'pending')->>'code' = 'ignored', 'a status other than completed / failed is ignored');
select t.ok((pg_temp.srv(format('select pay_request_reserve(%L, %L, null)', t.id('A'), t.id('I3')))->>'reuse')::boolean is false, 'after a failure the family can start a new link');
select pg_temp.srv(format('select to_jsonb(pay_request_finalise(%L, ''hp_req_000003b'', ''https://securecheckout.sandbox.hit-pay.com/x/y/checkout''))', (select id from pay_requests where invoice_id = t.id('I3') and status = 'pending')));
select t.ok((pg_temp.complete('A', 'hp_req_000003b', 'hp_pay_000006', 3000, 'completed', 'USD')->>'needs_attention')::boolean and pg_temp.balance('I3') = 3000, 'another currency than SGD: flagged, nothing recorded');

-- the invoice was paid another way while the link was open: the HitPay money must not create a second payment
select pg_temp.ai('A', '4', 4000, 'I4'); select pg_temp.link('A', 'I4', 'hp_req_000004');
select pg_temp.call(:'o1', format('select centre_record_payment(%L, null, ''cash'', 4000, %L, ''by hand'', array[%L::uuid])', t.id('A'), (select today from td), t.id('I4')));
select t.ok(pg_temp.balance('I4') = 0, 'the family paid cash meanwhile: the invoice is paid');
select pg_temp.n(format('select count(*) from centre_payments where org_id = %L', t.id('A'))) as n_before \gset
select t.ok((pg_temp.complete('A', 'hp_req_000004', 'hp_pay_000007', 4000)->>'needs_attention')::boolean, 'then HitPay says paid too: flagged for a person');
select t.ok(pg_temp.payn('A') = :n_before and pg_temp.balance('I4') = 0, 'no second payment was written for an invoice that was already paid');
select t.ok(pg_temp.n(format($q$ select count(*) from pay_requests where hitpay_request_id = 'hp_req_000004' and status = 'needs_attention' and attention like 'The payment arrived but could not be recorded%%already paid%%' $q$)) = 1, 'the flag explains it ("already paid in full")');

-- part-paid meanwhile: the HitPay payment records through the same rules (the overpayment becomes family credit, the invoice is paid)
select pg_temp.ai('A', '5', 10000, 'I5'); select pg_temp.link('A', 'I5', 'hp_req_000005');
select pg_temp.call(:'o1', format('select centre_record_payment(%L, null, ''cash'', 4000, %L, ''part'', array[%L::uuid])', t.id('A'), (select today from td), t.id('I5')));
select t.ok(pg_temp.complete('A', 'hp_req_000005', 'hp_pay_000008', 10000)->>'recorded' = 'true' and pg_temp.balance('I5') = 0, 'a part payment arrived meanwhile: the HitPay payment still records and the invoice is paid');
select t.ok(pg_temp.n(format($q$ select coalesce(sum(cents), 0) from centre_family_credit where org_id = %L and household_id = %L and kind = 'overpayment' $q$, t.id('A'), t.id('A_h_5'))) = 4000, 'the extra 4000 cents is held as family credit exactly as for any overpayment (the centre''s setting)');
-- a link made for 10000 can't be reused once the balance moved (new amount, new link)
select pg_temp.ai('A', '6', 6000, 'I6'); select t.put('R6', (pg_temp.link('A', 'I6', 'hp_req_000006')->>'id')::uuid);
select pg_temp.call(:'o1', format('select centre_record_payment(%L, null, ''cash'', 1000, %L, ''part'', array[%L::uuid])', t.id('A'), (select today from td), t.id('I6')));
select pg_temp.srv(format('select pay_request_reserve(%L, %L, null)', t.id('A'), t.id('I6'))) as r6b \gset
select t.ok(:'r6b'::jsonb->>'reuse' = 'false' and (select status from pay_requests where id = t.id('R6')) = 'cancelled', 'the balance moved: the old link is closed and a fresh one will carry the new amount');
select t.ok((select amount_cents from pay_requests where invoice_id = t.id('I6') and status = 'pending') = 5000, 'the new link asks for the new balance (5000 cents)');
-- a payment on the OLD (cancelled) link is still real money: it records
select t.ok(pg_temp.complete('A', 'hp_req_000006', 'hp_pay_000009', 6000)->>'recorded' = 'true', 'money paid on an older link of the same invoice is still recorded (the extra becomes credit)');
select t.ok(pg_temp.balance('I6') = 0, 'and the invoice is paid');

-- ------------------------------------------------------------------ append-only
select pg_temp.refused(:'o1', 'update pay_requests set amount_cents = 1', 'permission denied', 'no browser can edit a request');
do $$ declare r uuid := t.id('R1'); begin
  begin update pay_requests set amount_cents = 1 where id = r; raise exception 'FAIL amount edited'; exception when others then if sqlerrm not like 'An online-payment request can''t be changed%' then raise; end if; end;
  begin update pay_requests set status = 'pending' where id = r; raise exception 'FAIL reopened'; exception when others then if sqlerrm not like 'A completed online payment is final%' then raise; end if; end;
  begin update pay_requests set hitpay_payment_id = 'other' where id = r; raise exception 'FAIL payment id changed'; exception when others then if sqlerrm not like 'A payment id never changes%' then raise; end if; end;
  begin delete from pay_requests where id = r; raise exception 'FAIL deleted'; exception when others then if sqlerrm not like 'An online-payment request is never deleted%' then raise; end if; end;
  begin update pay_events set detail = 'x' where id = (select max(id) from pay_events); raise exception 'FAIL log edited'; exception when others then if sqlerrm not like 'The online-payment log is append-only%' then raise; end if; end;
  begin delete from pay_events where id = (select max(id) from pay_events); raise exception 'FAIL log deleted'; exception when others then if sqlerrm not like 'The online-payment log is append-only%' then raise; end if; end;
  raise notice 'PASS requests and the log are append-only (amount, ids, status and deletion are all guarded)';
end $$;

-- ------------------------------------------------------------------ log hygiene: a flood of bad signatures is stored once a minute
select t.ok((pg_temp.srv(format('select to_jsonb(pay_event_note(%L, ''bad_signature'', ''signature''))', t.id('A')))::text)::boolean, 'the first bad signature is logged');
select t.ok(not (pg_temp.srv(format('select to_jsonb(pay_event_note(%L, ''bad_signature'', ''signature''))', t.id('A')))::text)::boolean, 'a second one within a minute is not (no log flooding)');
select pg_temp.refused(:'o1', format('select pay_event_note(%L, ''bad_signature'', null)', t.id('A')), 'permission denied', 'a browser can''t write the log');
do $$ begin
  begin perform pg_temp.srv(format('select to_jsonb(pay_event_note(%L, ''completed'', ''forged''))', t.id('A'))); raise exception 'FAIL forged event';
  exception when others then if sqlerrm not like 'BAD_VALUE%' then raise; end if; end;
  raise notice 'PASS the server can''t write a "completed" log line by hand';
end $$;
select t.ok(pg_temp.n(format($q$ select count(*) from pay_events where org_id = %L and (detail ~* 'key|salt|secret|cipher|token' and kind not in ('bad_signature', 'test')) $q$, t.id('A'))) = 0, 'no log line mentions a key, salt or token');

-- ------------------------------------------------------------------ the list the owner sees
select t.ok(jsonb_array_length(pg_temp.call(:'paym', format('select pay_requests_list(%L, 50, false)', t.id('A')))->'rows') >= 6, 'staff see the requests list');
select t.ok(pg_temp.call(:'paym', format('select pay_requests_list(%L, 50, false)', t.id('A')))::text !~* 'cipher|hook_key|v1\.', 'the list holds no secret and no webhook key');
select pg_temp.refused(:'tut', format('select pay_requests_list(%L, 50, false)', t.id('A')), 'NOT_FOUND', 'a tutor can''t see the list');
select pg_temp.refused(:'rev', format('select pay_requests_list(%L, 50, false)', t.id('A')), 'NOT_ALLOWED', 'view-revenue staff can''t see it');
select pg_temp.refused(:'o2', format('select pay_requests_list(%L, 50, false)', t.id('A')), 'NOT_FOUND', 'another centre can''t see it');
select t.ok(jsonb_array_length(pg_temp.call(:'o1', format('select pay_requests_list(%L, 50, true)', t.id('A')))->'rows') = 2, 'the "needs attention" filter lists only the unresolved ones (the other currency and the already-paid invoice; the wrong-amount one was dealt with)');

-- ------------------------------------------------------------------ changing environment / removing the connection closes open links; history stays
select pg_temp.fam('A', '7', :'o1');
select pg_temp.ai('A', '7', 2500, 'I7'); select pg_temp.link('A', 'I7', 'hp_req_000007');
select t.ok((pg_temp.call(:'o1', format('select pay_connection_set(%L, ''live'')', t.id('A')))->>'environment') = 'live', 'the owner switches to live');
select t.ok(pg_temp.n(format($q$ select count(*) from pay_requests where hitpay_request_id = 'hp_req_000007' and status = 'cancelled' $q$)) = 1, 'links made for the old environment are cancelled');
select t.ok(pg_temp.anon(format('select pay_offer(%L)', t.id('I1TOK')))->>'reason' = 'paid', 'the offer follows the invoice (paid)');
select pg_temp.call(:'o1', format('select pay_connection_set(%L, ''sandbox'')', t.id('A')));
select pg_temp.ai('A', '7', 2600, 'I8'); select pg_temp.link('A', 'I8', 'hp_req_000008');
select t.ok((pg_temp.call(:'o1', format('select pay_connection_remove(%L)', t.id('A')))->>'removed')::boolean, 'the owner disconnects');
select t.ok(pg_temp.n(format('select count(*) from pay_secrets where org_id = %L', t.id('A'))) = 0 and pg_temp.n(format('select count(*) from pay_connections where org_id = %L', t.id('A'))) = 0, 'secrets and connection are gone');
select t.ok(pg_temp.n(format($q$ select count(*) from pay_requests where hitpay_request_id = 'hp_req_000008' and status = 'cancelled' $q$)) = 1, 'open links are cancelled');
select t.ok(pg_temp.n(format('select count(*) from pay_requests where org_id = %L and status = ''completed''', t.id('A'))) >= 3, 'the history of completed payments stays');
select t.ok(pg_temp.n(format($q$ select count(*) from audit_log where org_id = %L and action = 'pay_connection_removed' $q$, t.id('A'))) = 1, 'disconnecting is audit-logged');
select pg_temp.ai('A', '7', 2700, 'I9');
select t.put('I9TOK', (pg_temp.call(:'o1', format('select centre_invoice_share_link(%L)', t.id('I9')))->>'token')::uuid);
select t.ok(pg_temp.anon(format('select pay_offer(%L)', t.id('I9TOK')))->>'reason' = 'not_connected', 'after disconnecting, the family''s page offers nothing');
select t.ok(pg_temp.srv(format('select pay_conn_lookup(%L)', 'ffffffffffffffffffffffffffffffff')) is null, 'a made-up webhook key finds no centre');
select t.ok(pg_temp.srv(format('select pay_conn_lookup(%L)', 'short')) is null, 'a short key finds no centre');
select t.ok(pg_temp.srv(format('select pay_conn_lookup(%L)', (select hook_key from pay_connections where org_id = t.id('B'))))->>'org_id' = t.id('B')::text, 'a real webhook key finds its own centre (and the environment)');

select t.ok(pg_temp.n(format($q$ select count(*) from pay_requests r join centre_payments p on p.id = r.payment_id and p.org_id = r.org_id where r.org_id = %L and r.status = 'completed' and r.amount_cents <> p.amount_cents $q$, t.id('A'))) = 0, 'every completed request holds exactly the amount of the payment it made');
\echo PASS pay1_test.sql finished
