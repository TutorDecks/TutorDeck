-- B9-FIX tests (db/migration_b9_fix.sql): D1 who may START a deposit refund (every value of billing.deposit.refund_started_by), D3 who is listed as a tutor in
-- Add past lessons, F11 the "already on the timetable" message names the lesson, F4 the enabled probe, F13 the money-access probe.
-- Runs after migration_b9_fix.sql in the same throwaway database (reuses the t.* helpers). Made-up centre and people.
\set ON_ERROR_STOP on
set client_min_messages = notice;
grant usage on schema t to anon; grant select on t.ids to anon; grant execute on all functions in schema t to anon;   -- test helpers only

insert into auth.users(id, email) values
  ('00000000-0000-0000-0000-00000000f901', 'b9f.owner@centre.test'),   ('00000000-0000-0000-0000-00000000f902', 'b9f.billing@centre.test'),
  ('00000000-0000-0000-0000-00000000f903', 'b9f.cashier@centre.test'), ('00000000-0000-0000-0000-00000000f904', 'b9f.desk@centre.test'),
  ('00000000-0000-0000-0000-00000000f905', 'b9f.tutor@centre.test'),   ('00000000-0000-0000-0000-00000000f906', 'b9f.teachstaff@centre.test'),
  ('00000000-0000-0000-0000-00000000f907', 'b9f.revenue@centre.test'), ('00000000-0000-0000-0000-00000000f908', 'b9f.solo@centre.test');
\set o1 '00000000-0000-0000-0000-00000000f901'
\set bill '00000000-0000-0000-0000-00000000f902'
\set cash '00000000-0000-0000-0000-00000000f903'
\set desk '00000000-0000-0000-0000-00000000f904'
\set tut '00000000-0000-0000-0000-00000000f905'
\set tstaff '00000000-0000-0000-0000-00000000f906'
\set rev '00000000-0000-0000-0000-00000000f907'
\set solo '00000000-0000-0000-0000-00000000f908'

create temp table td as select (now() at time zone 'Asia/Singapore')::date as today;
grant select on td to authenticated, anon;
create function pg_temp.settings() returns jsonb language sql as $$
  select jsonb_set(jsonb_set(t.centre_settings(), '{profile,invoice_prefix}', '"INV"'),
         '{billing}', jsonb_build_object('model', 'postpaid_lessons', 'deposit', '{"mode":"fixed","percent_bp":5000,"taxable":false,"due":"with_first_invoice","waived_by":"owner"}'::jsonb,
           'one_off_fees', jsonb_build_object('registration_cents', 0, 'deposit_cents', 12000, 'materials_cents', 0), 'absences', '{"mode":"charged","notice_hours":24}'::jsonb)) $$;
create function pg_temp.startrule(p_val text) returns void language plpgsql as $$
declare cur jsonb;
begin
  perform t.as('00000000-0000-0000-0000-00000000f901');
  cur := org_settings_on(t.id('b9'), current_date);
  if p_val is null then cur := cur #- '{billing,deposit,refund_started_by}'; else cur := jsonb_set(cur, '{billing,deposit,refund_started_by}', to_jsonb(p_val), true); end if;
  perform org_save_settings(t.id('b9'), cur, current_date);
end $$;
create function pg_temp.can(p_user text) returns boolean language plpgsql security definer as $$   -- the helper is internal (not granted to browsers), so the test calls it as the table owner
begin perform t.as(p_user); return centre_deposit_can_start(t.id('b9'), (select today from td)); end $$;
create function pg_temp.req(p_user text) returns text language plpgsql as $$
declare m text := 'allowed';
begin
  perform t.as(p_user);
  begin perform centre_deposit_refund_request(t.id('b9_stu'), 1000, 0, 0, null, 'Pat', 'Left', null); exception when others then m := sqlerrm; end;
  return m;
end $$;
create function pg_temp.call(p_user text, p_sql text) returns jsonb language plpgsql as $$
declare r jsonb;
begin perform t.as(p_user); execute 'select to_jsonb(x) from (select ' || p_sql || ' as v) x' into r; return r->'v'; end $$;
create function pg_temp.gate(p_user text, p_kind text) returns date language plpgsql security definer as $$
begin perform t.as(p_user); return centre_refund_gate(t.id('b9'), p_kind); end $$;
create function pg_temp.rule() returns text language sql security definer as $$ select centre_deposit_start_rule(t.id('b9'), (select today from td)) $$;
grant execute on all functions in schema pg_temp to public;

-- ===================================================================== the world
set role authenticated; select t.as(:'o1');
select t.put('b9', org_create_centre('B9 Fix Centre', pg_temp.settings()));
reset role; select set_config('request.jwt.claims', '', false);
insert into memberships(org_id, user_id, display_name, role, permissions, status) values
  (t.id('b9'), :'bill',   'Billing Bea',   'staff', array['issue_invoices'], 'active'),
  (t.id('b9'), :'cash',   'Cashier Cy',    'staff', array['record_payments'], 'active'),
  (t.id('b9'), :'desk',   'Front Desk',    'staff', array['manage_students'], 'active'),
  (t.id('b9'), :'tut',    'Tutor Tia',     'tutor', '{}', 'active'),
  (t.id('b9'), :'tstaff', 'Staff Teacher', 'staff', array['manage_timetable'], 'active'),
  (t.id('b9'), :'rev',    'Revenue Rex',   'staff', array['view_revenue'], 'active');
select t.put('b9_hh', gen_random_uuid());
insert into households(id, org_id, name) select t.id('b9_hh'), t.id('b9'), 'Pat Family';
select t.put('b9_stu', gen_random_uuid());
insert into students(id, tutor_id, org_id, name, household_id, created_at) values (t.id('b9_stu'), :'o1', t.id('b9'), 'Pat Student', t.id('b9_hh'), '2026-01-01');
select t.put('tia', (select id from memberships where org_id = t.id('b9') and user_id = :'tut'));
select t.put('tst', (select id from memberships where org_id = t.id('b9') and user_id = :'tstaff'));
select t.put('own_m', (select id from memberships where org_id = t.id('b9') and user_id = :'o1' and role = 'owner'));
set role authenticated;

-- ===================================================================== D1: the validator
do $$
declare v text; cur jsonb := pg_temp.settings(); m text;
begin
  perform t.as('00000000-0000-0000-0000-00000000f901');
  foreach v in array array['owner', 'issue_invoices', 'record_payments'] loop
    perform org_validate_settings(jsonb_set(cur, '{billing,deposit,refund_started_by}', to_jsonb(v), true));
    raise notice 'PASS validator accepts refund_started_by = %', v;
  end loop;
  begin perform org_validate_settings(jsonb_set(cur, '{billing,deposit,refund_started_by}', '"anyone"', true)); m := 'allowed'; exception when others then m := sqlerrm; end;
  if m not like 'Unknown deposit refund starter%' then raise exception 'FAIL: a bad value must be refused (got %)', m; end if;
  raise notice 'PASS validator refuses an unknown value (%)', m;
end $$;

-- ===================================================================== D1: every value
select pg_temp.startrule(null);
select t.ok(pg_temp.rule() = 'issue_invoices', 'no value saved = the guide''s default, owner + staff who issue invoices');
select t.ok(pg_temp.can(:'o1') and pg_temp.can(:'bill') and not pg_temp.can(:'cash') and not pg_temp.can(:'desk') and not pg_temp.can(:'rev') and not pg_temp.can(:'tut'), 'default: owner and billing may start; cashier, desk, revenue, tutor may not');
select t.ok(pg_temp.req(:'bill') like 'NO_DEPOSIT%', 'default: billing-only staff pass the gate (the next refusal is "no deposit")');
select t.ok(pg_temp.req(:'cash') like 'NOT_ALLOWED%ask for a deposit refund (the owner or a staff member who issues invoices can at this centre)%', 'default: the cashier is refused in words that match the setting');
select t.ok((pg_temp.call(:'bill', format('centre_deposit_status(%L::uuid)', t.id('b9'))) is not null), 'default: billing-only staff can open the Deposits tab');
select t.ok((pg_temp.call(:'cash', format('centre_deposit_status(%L::uuid)', t.id('b9'))) is not null), 'default: the cashier can still open it (record payments)');
select t.ok(pg_temp.call(:'desk', format('centre_money_access(%L::uuid)', t.id('b9'))) = '{"issue_invoices": false, "record_payments": false, "view_revenue": false, "deposit_refund_start": false}'::jsonb, 'F13: a front desk with no money permission gets all false from centre_money_access');
select t.ok((pg_temp.call(:'bill', format('centre_money_access(%L::uuid)', t.id('b9')))->>'issue_invoices')::boolean and (pg_temp.call(:'bill', format('centre_money_access(%L::uuid)', t.id('b9')))->>'deposit_refund_start')::boolean, 'F13: billing sees issue_invoices and deposit_refund_start true');

select pg_temp.startrule('owner');
select t.ok(pg_temp.rule() = 'owner', 'owner only: the rule reads back');
select t.ok(pg_temp.can(:'o1') and not pg_temp.can(:'bill') and not pg_temp.can(:'cash'), 'owner only: only the owner may start');
select t.ok(pg_temp.req(:'bill') like 'NOT_ALLOWED%only the owner can at this centre%', 'owner only: billing is refused, in words that say only the owner');
select t.ok(pg_temp.req(:'o1') like 'NO_DEPOSIT%', 'owner only: the owner passes the gate');

select pg_temp.startrule('record_payments');
select t.ok(pg_temp.can(:'o1') and pg_temp.can(:'cash') and not pg_temp.can(:'bill') and not pg_temp.can(:'desk') and not pg_temp.can(:'rev'), 'record payments: owner and the cashier may start; billing may not');
select t.ok(pg_temp.req(:'cash') like 'NO_DEPOSIT%', 'record payments: the cashier passes the gate');
select t.ok(pg_temp.req(:'bill') like 'NOT_ALLOWED%owner or a staff member who records payments can at this centre%', 'record payments: billing is refused with matching words');
select t.ok((pg_temp.call(:'cash', format('centre_money_access(%L::uuid)', t.id('b9')))->>'deposit_refund_start')::boolean, 'record payments: the cashier sees deposit_refund_start true');
-- billing staff can still APPROVE per the (unchanged) approval setting: the approval gate is the old one
select t.ok(pg_temp.gate(:'bill', 'deposit') is not null, 'approving, paying and cancelling a deposit refund still belong to the owner and billing staff (unchanged)');

select pg_temp.startrule('issue_invoices');
select t.ok(pg_temp.can(:'bill') and not pg_temp.can(:'cash'), 'issue invoices set explicitly: same as the default');
-- the rule is read as of TODAY: switching back is immediate
select pg_temp.startrule('owner'); select t.ok(not pg_temp.can(:'bill'), 'a change applies from now on'); select pg_temp.startrule('issue_invoices');

-- ===================================================================== D3: who is listed as a tutor in Add past lessons
select t.ok(not exists (select 1 from jsonb_array_elements(pg_temp.call(:'o1', format('staff_past_lessons_options(%L::uuid, %L::uuid)', t.id('b9'), t.id('b9_stu')))->'tutors') e where e->>'name' in ('Billing Bea', 'Cashier Cy', 'Front Desk', 'Staff Teacher', 'Revenue Rex')),
   'D3: staff who never taught here are not listed');
select t.ok(exists (select 1 from jsonb_array_elements(pg_temp.call(:'o1', format('staff_past_lessons_options(%L::uuid, %L::uuid)', t.id('b9'), t.id('b9_stu')))->'tutors') e where e->>'name' = 'Tutor Tia'), 'D3: tutors are always listed');
select t.ok(not exists (select 1 from jsonb_array_elements(pg_temp.call(:'o1', format('staff_past_lessons_options(%L::uuid, %L::uuid)', t.id('b9'), t.id('b9_stu')))->'tutors') e where e->'id' = to_jsonb(t.id('own_m'))), 'D3: the owner is not listed until they teach');
reset role; select set_config('request.jwt.claims', '', false);
insert into lessons(tutor_id, org_id, student_id, lesson_date, start_time, end_time, rate, amount, status, taught_by, subject)
  values (:'o1', t.id('b9'), t.id('b9_stu'), (select today - 20 from td), '16:00', '17:30', 60, 90, 'done', t.id('own_m'), 'Math');
insert into recurring_slots(tutor_id, org_id, student_id, weekday, start_time, end_time, subject, rate, level, split, taught_by)
  values (:'o1', t.id('b9'), t.id('b9_stu'), 2, '10:00', '11:00', 'Math', 60, 'S4', 1, t.id('tst'));
set role authenticated;
select t.ok(exists (select 1 from jsonb_array_elements(pg_temp.call(:'o1', format('staff_past_lessons_options(%L::uuid, %L::uuid)', t.id('b9'), t.id('b9_stu')))->'tutors') e where e->'id' = to_jsonb(t.id('own_m'))), 'D3: the owner is listed once they have taught a lesson here');
select t.ok(exists (select 1 from jsonb_array_elements(pg_temp.call(:'o1', format('staff_past_lessons_options(%L::uuid, %L::uuid)', t.id('b9'), t.id('b9_stu')))->'tutors') e where e->>'name' = 'Staff Teacher'), 'D3: a staff member with a weekly slot is listed');

-- ===================================================================== F11: the message names the lesson
select t.ok((pg_temp.call(:'o1', format($q$staff_past_lessons_preview(%L::uuid, %L::uuid, %L::uuid, jsonb_build_array(jsonb_build_object('date', %L, 'start', '16:00', 'end', '17:30')), false, false)$q$,
   t.id('b9'), t.id('b9_stu'), t.id('own_m'), (select today - 20 from td)))#>>'{rows,0,message}') like 'Already on the timetable: %16:00 to 17:30%Nothing to add.', 'F11: the refusal says which lesson is already there (time) and that there is nothing to add');
select t.ok((pg_temp.call(:'o1', format($q$staff_past_lessons_preview(%L::uuid, %L::uuid, %L::uuid, jsonb_build_array(jsonb_build_object('date', %L, 'start', '16:00', 'end', '17:30')), false, false)$q$,
   t.id('b9'), t.id('b9_stu'), t.id('own_m'), (select today - 20 from td)))#>>'{rows,0,code}') = 'THERE', 'F11: the code is still THERE');

-- ===================================================================== F4: the enabled probe (limit 0 = switched off)
select t.ok((pg_temp.call(:'o1', format('staff_past_lessons_enabled(%L::uuid)', t.id('b9')))->>'enabled')::boolean, 'F4: enabled by default (31 days)');
do $$
declare cur jsonb;
begin
  perform t.as('00000000-0000-0000-0000-00000000f901');
  cur := jsonb_set(org_settings_on(t.id('b9'), current_date), '{lessons,backfill_allowed_days}', '0', true);
  perform org_save_settings(t.id('b9'), cur, current_date);
end $$;
select t.ok(not (pg_temp.call(:'tstaff', format('staff_past_lessons_enabled(%L::uuid)', t.id('b9')))->>'enabled')::boolean, 'F4: limit 0 = not enabled (the button is hidden)');
select t.ok((pg_temp.call(:'tstaff', format('staff_past_lessons_enabled(%L::uuid)', t.id('b9')))->>'allowed_days')::int = 0, 'F4: allowed_days is 0');
