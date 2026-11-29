-- B10-FIX F1 tests (db/migration_b10_fix.sql): the Statements queue gives every suggested invoice its family (household_id + name), so "Which family paid?" can appear.
-- One S$60 bank line, three families that each owe exactly S$60 (rule C: amount only, several invoices), plus a family with a second invoice of another amount.
-- Runs after migration_b10_fix.sql in the same throwaway database (reuses the t.* helpers). Made-up centre and people.
\set ON_ERROR_STOP on
set client_min_messages = notice;
grant usage on schema t to anon; grant select on t.ids to anon; grant execute on all functions in schema t to anon;

insert into auth.users(id, email) values ('00000000-0000-0000-0000-00000000fa01', 'b10.owner@centre.test'), ('00000000-0000-0000-0000-00000000fa02', 'b10.paym@centre.test'), ('00000000-0000-0000-0000-00000000fa03', 'b10.bill@centre.test');
\set bill '00000000-0000-0000-0000-00000000fa03'
\set o1 '00000000-0000-0000-0000-00000000fa01'
\set paym '00000000-0000-0000-0000-00000000fa02'
\set ha '00000000-0000-0000-0000-00000000fb01'
\set hb '00000000-0000-0000-0000-00000000fb02'
\set hc '00000000-0000-0000-0000-00000000fb03'
\set sa '00000000-0000-0000-0000-00000000fc01'
\set sb '00000000-0000-0000-0000-00000000fc02'
\set sc '00000000-0000-0000-0000-00000000fc03'

create temp table td as select (now() at time zone 'Asia/Singapore')::date as today;
grant select on td to authenticated, anon;
create function pg_temp.settings() returns jsonb language sql as $$
  select jsonb_set(jsonb_set(jsonb_set(jsonb_set(jsonb_set(t.centre_settings(), '{profile,invoice_prefix}', '"BTN"'), '{profile,gst_registered}', 'false'),
         '{invoicing}', '{"grouping":"family","due_days":7,"review_before_sending":true,"delivery":{"share_link":true}}'::jsonb),
         '{payments}', jsonb_build_object('modes', '["manual_paynow","statement_matching"]'::jsonb, 'paynow', '{"type":"uen","id":"201912345A"}'::jsonb, 'partial_payments', true, 'overpayments', 'credit')),
         '{billing}', '{"model":"postpaid_lessons"}'::jsonb) $$;
create function pg_temp.inv(k text, org uuid, owner uuid, hh uuid, stu uuid, sub bigint) returns uuid language plpgsql as $$
declare iid uuid := gen_random_uuid(); g record; tdy date := (select today from td);
begin
  perform t.as(owner::text);
  select * into g from centre_invoice_gst(org, sub, tdy);
  insert into centre_invoices(id, org_id, kind, household_id, student_id, period_start, period_end, gst_registered, gst_rate_bp, gst_inclusive, net_cents, gst_cents, total_cents)
  values (iid, org, 'lesson', hh, stu, date_trunc('month', tdy)::date, date_trunc('month', tdy)::date + 27, g.gst_registered, g.gst_rate_bp, g.gst_inclusive, g.net_cents, g.gst_cents, g.total_cents);
  insert into centre_invoice_lines(org_id, invoice_id, position, student_id, description, qty, unit_cents) values (org, iid, 1, stu, 'Maths lessons', 1, sub);
  update centre_invoices set status = 'issued', issue_date = tdy, due_date = tdy + 7 where centre_invoices.id = iid;
  perform t.put(k, iid);
  return iid;
end $$;
create function pg_temp.numtext(k text) returns text language sql as $$ select number_text from centre_invoices where id = t.id(k) $$;
create temp table qq(j jsonb); grant all on qq to authenticated;
grant execute on all functions in schema pg_temp to public;

set role authenticated; select t.as(:'o1');
select t.put('c', org_create_centre('B10 Centre', pg_temp.settings()));
select org_save_settings(t.id('c'), pg_temp.settings(), date '2000-01-01');
reset role; select set_config('request.jwt.claims', '', false);
insert into memberships(org_id, user_id, display_name, role, permissions, status) values (t.id('c'), :'paym', 'Payments Pat', 'staff', array['record_payments'], 'active'), (t.id('c'), :'bill', 'Invoices Ivy', 'staff', array['issue_invoices'], 'active');
insert into households(id, org_id, name) values (:'ha', t.id('c'), 'Alpha Family'), (:'hb', t.id('c'), 'Beta Family'), (:'hc', t.id('c'), 'Gamma Family');
insert into students(id, tutor_id, org_id, name, household_id) values
  (:'sa', :'o1', t.id('c'), 'Amy Alpha', :'ha'), (:'sb', :'o1', t.id('c'), 'Ben Beta', :'hb'), (:'sc', :'o1', t.id('c'), 'Cy Gamma', :'hc');
select pg_temp.inv('A1', t.id('c'), :'o1', :'ha', :'sa', 6000);
select pg_temp.inv('B1', t.id('c'), :'o1', :'hb', :'sb', 6000);
select pg_temp.inv('C1', t.id('c'), :'o1', :'hc', :'sc', 6000);
select pg_temp.inv('C2', t.id('c'), :'o1', :'hc', :'sc', 2500);

set role authenticated; select t.as(:'paym');
select stmt_import(t.id('c'), 'Main', null, jsonb_build_array(jsonb_build_object('date', to_char((select today from td), 'YYYY-MM-DD'), 'cents', 6000, 'ref', 'PAYNOW', 'payer', 'SOMEONE', 'bank_ref', 'B10-1')));
insert into qq select stmt_queue(t.id('c'));
reset role; select set_config('request.jwt.claims', '', false);

with l as (select jsonb_array_elements(j->'review') r from qq), v as (select jsonb_array_elements(r->'invoices') i, r from l)
select t.ok((select count(*) from l) = 1 and (select (r->>'rule') = 'amount_only' from l), 'the S$60 line is one amount-only suggestion');
select t.ok((select count(*) from (select jsonb_array_elements(jsonb_array_elements(j->'review')->'invoices') i from qq) x) = 3, 'it suggests exactly the three S$60 invoices (not C2 of S$25)');
select t.ok((select count(distinct i->>'household_id') from (select jsonb_array_elements(jsonb_array_elements(j->'review')->'invoices') i from qq) x) = 3, 'three DIFFERENT household ids ride on the suggested invoices');
select t.ok((select array_agg(i->>'household' order by i->>'household') from (select jsonb_array_elements(jsonb_array_elements(j->'review')->'invoices') i from qq) x) = array['Alpha Family','Beta Family','Gamma Family'], 'each suggested invoice carries its family name');
select t.ok((select (i->>'household_id')::uuid = :'hc' and i->>'household' = 'Gamma Family' from (select jsonb_array_elements(jsonb_array_elements(j->'review')->'invoices') i from qq) x where i->>'number' = pg_temp.numtext('C1')), 'C1 belongs to Gamma Family, id and name');
select t.ok((select bool_and(i->>'household_id' is not null) from (select jsonb_array_elements(j->'open_invoices') i from qq) x) and (select count(*) from (select jsonb_array_elements(j->'open_invoices') i from qq) x) = 4, 'the open-invoice list carries household_id for all four invoices');

-- ===================================================================== F8: the stale "refund approval is back to the owner approves" notice clears itself
insert into org_notifications(org_id, user_id, kind, title, body) values
  (t.id('c'), :'o1', 'four_eyes_fallback', 'Refund approval is back to “the owner approves”', 'test'),
  (t.id('c'), :'paym', 'four_eyes_fallback', 'Refund approval is back to “the owner approves”', 'someone else''s notice'),
  (t.id('c'), :'o1', 'other_kind', 'Something else', 'must stay');
set role authenticated; select t.as(:'o1');
select t.ok(org_notice_tidy(t.id('c')) = 0, 'while the setting is still "owner approves" the notice stays (it is true)');
select org_save_settings(t.id('c'), jsonb_set(jsonb_set(org_settings_on(t.id('c'), current_date + 1), '{billing,deposit}', '{"mode":"none"}'::jsonb, true), '{billing,deposit,refund_approved_by}', '"four_eyes"', true), current_date);
select t.ok(org_notice_tidy(t.id('c')) = 1, 'once the setting is four_eyes again and the second approvers exist, the owner''s notice is marked read');
select t.ok(org_notice_tidy(t.id('c')) = 0, 'and it is idempotent');
reset role; select set_config('request.jwt.claims', '', false);
select t.ok((select read_at is null from org_notifications where user_id = :'paym' and kind = 'four_eyes_fallback'), 'another person''s notice is untouched');
select t.ok((select read_at is null from org_notifications where user_id = :'o1' and kind = 'other_kind'), 'other kinds of notice are untouched');
select t.ok((select count(*) from org_notifications where org_id = t.id('c')) = 3, 'nothing is deleted');
set role authenticated; select t.as('00000000-0000-0000-0000-00000000ffff');
do $$ declare m text := 'allowed'; begin begin perform org_notice_tidy((select v from t.ids where k = 'c')); exception when others then m := sqlerrm; end; if m not like 'NOT_FOUND%' then raise exception 'FAIL: a stranger may tidy (%)', m; end if; raise notice 'PASS refused: a stranger gets NOT_FOUND'; end $$;
reset role; select set_config('request.jwt.claims', '', false);
