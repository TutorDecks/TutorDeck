-- B14-FIX tests (db/migration_b14_fix.sql, the LAST link of the chain): findings of the bundle-13 test (T60).
--   2. a weekly-slot change / stop says WHICH lessons stay, by ONE definition: every kind of lesson is produced (moved, cancelled-by-stop, and stays: cancelled / marked / paid / invoiced / started / not yours / other)
--   3. billing contacts from the Families card (manage-students staff; same flag as the Email tab; audited)     4. the hourly / daily cap from a CLEAN hour, in test mode and for real
--   5. the Deposits tab names the student's CURRENT family on a discarded draft     6. a merged-away family is refused wherever a family is chosen
-- Runs after migration_b14_fix.sql in the same throwaway database (reuses the t.* helpers). Made-up centres and people; every phone number is invented.
\set ON_ERROR_STOP on
set client_min_messages = notice;
grant usage on schema t to anon; grant select on t.ids to anon; grant execute on all functions in schema t to anon;   -- test helpers only

insert into auth.users(id, email) values
  ('00000000-0000-0000-0000-0000b14d0001', 'b14.owner@centre.test'),  ('00000000-0000-0000-0000-0000b14d0002', 'b14.bill@centre.test'),
  ('00000000-0000-0000-0000-0000b14d0003', 'b14.desk@centre.test'),   ('00000000-0000-0000-0000-0000b14d0005', 'b14.tutor@centre.test'),
  ('00000000-0000-0000-0000-0000b14d0006', 'b14.owner2@centre.test'), ('00000000-0000-0000-0000-0000b14d0007', 'b14.owner3@centre.test'),
  ('00000000-0000-0000-0000-0000b14d0008', 'b14.owner4@centre.test'), ('00000000-0000-0000-0000-0000b14d0009', 'b14.tutor2@centre.test');
\set o1 '00000000-0000-0000-0000-0000b14d0001'
\set bill '00000000-0000-0000-0000-0000b14d0002'
\set desk '00000000-0000-0000-0000-0000b14d0003'
\set tut '00000000-0000-0000-0000-0000b14d0005'
\set o2 '00000000-0000-0000-0000-0000b14d0006'
\set o3 '00000000-0000-0000-0000-0000b14d0007'
\set o4 '00000000-0000-0000-0000-0000b14d0008'
\set tut2 '00000000-0000-0000-0000-0000b14d0009'

create temp table td as select (now() at time zone 'Asia/Singapore')::date as today, date_trunc('month', (now() at time zone 'Asia/Singapore')::date - interval '1 month')::date as m;
grant select on td to authenticated, anon;

create function pg_temp.settings() returns jsonb language sql as $$
  select jsonb_set(jsonb_set(jsonb_set(jsonb_set(t.centre_settings(), '{profile,invoice_prefix}', '"BTN"'),
         '{billing}', jsonb_build_object('model', 'postpaid_lessons', 'deposit', '{"mode":"fixed","percent_bp":5000,"taxable":false,"due":"with_first_invoice","waived_by":"owner"}'::jsonb,
                                          'one_off_fees', '{"registration_cents":0,"deposit_cents":12000,"materials_cents":0}'::jsonb, 'absences', '{"mode":"charged","notice_hours":24}'::jsonb)),
         '{invoicing}', '{"grouping":"family","due_days":7,"review_before_sending":true,"delivery":{"share_link":true}}'::jsonb),
         '{payments}', '{"modes":["manual_paynow","statement_matching"],"paynow":{"type":"uen","id":"201912345A"},"partial_payments":true,"overpayments":"credit"}'::jsonb) $$;
-- run as a user (signed in), return the jsonb answer; errors come back as {"err": "..."}
create function pg_temp.call(p_user text, p_sql text) returns jsonb language plpgsql as $$
declare r jsonb;
begin
  perform set_config('request.jwt.claims', json_build_object('sub', p_user, 'role', 'authenticated')::text, false);
  perform set_config('role', 'authenticated', true);
  begin execute p_sql into r; exception when others then r := jsonb_build_object('err', sqlerrm); end;
  perform set_config('role', 'postgres', true);
  return r;
end $$;
create function pg_temp.refused(p_user text, p_sql text, p_expect text, p_msg text) returns void language plpgsql as $$
declare m text := 'allowed';
begin
  perform set_config('request.jwt.claims', json_build_object('sub', p_user, 'role', 'authenticated')::text, false);
  perform set_config('role', 'authenticated', true);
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
create function pg_temp.mk(p_org uuid, p_owner uuid, p_stu uuid, p_day int) returns uuid language plpgsql as $$
declare lid uuid := gen_random_uuid();
begin
  insert into lessons(id, tutor_id, org_id, student_id, lesson_date, start_time, end_time, rate, amount, status, subject)
  values (lid, p_owner, p_org, p_stu, (select m from td) + (p_day - 1), '16:00', '17:00', 50, 50, 'done', 'Math');
  return lid;
end $$;
-- a document with lines, signed in as the owner so the centre's GST settings are read
create function pg_temp.mkinv(k text, org uuid, owner uuid, kind text, hh uuid, cents bigint, credits uuid default null, stu uuid default null) returns uuid language plpgsql as $$
declare id uuid := gen_random_uuid(); g record;
begin
  perform t.as(owner::text);
  select * into g from centre_invoice_gst(org, cents, current_date);
  insert into centre_invoices(id, org_id, kind, household_id, student_id, credits_invoice_id, reason, gst_registered, gst_rate_bp, gst_inclusive, net_cents, gst_cents, total_cents)
  values (id, org, kind, hh, stu, credits, case when kind = 'credit_note' then 'goodwill' end, g.gst_registered, g.gst_rate_bp, g.gst_inclusive, g.net_cents, g.gst_cents, g.total_cents);
  insert into centre_invoice_lines(org_id, invoice_id, position, student_id, description, qty, unit_cents) values (org, id, 1, stu, 'Maths lessons', 1, cents);
  perform t.put(k, id);
  return id;
end $$;
-- issue a draft as the owner (the way the screen does), returning the error text or 'ok'
create function pg_temp.issue(k text, p_user text default null) returns text language plpgsql as $$
declare m text := 'ok';
begin
  perform set_config('request.jwt.claims', json_build_object('sub', coalesce(p_user, '00000000-0000-0000-0000-0000b13d0001'), 'role', 'authenticated')::text, false);
  begin update centre_invoices set status = 'issued', issue_date = current_date, due_date = current_date + 7 where id = t.id(k); exception when others then m := sqlerrm; end;
  return m;
end $$;
create function pg_temp.drafts(p_org uuid, p_hhs uuid[], p_stu uuid[]) returns int language sql security definer as $$
  select count(*)::int from centre_invoices i where i.org_id = p_org and i.status = 'draft' and i.kind in ('lesson', 'deposit') and (i.household_id = any(p_hhs) or i.student_id = any(p_stu)) $$;

create function pg_temp.wd(p_wd int, p_n int) returns date language sql stable as $$
  select d from (select (now() at time zone 'Asia/Singapore')::date + p_n + g as d from generate_series(0, 6) g) x where extract(isodow from d)::int - 1 = p_wd $$;
create function pg_temp.consent(p_guardian uuid) returns void language plpgsql security definer as $$
begin
  perform set_config('td.wa_consent', 'on', true);
  update guardians set whatsapp_ok = true, whatsapp_ok_at = now(), whatsapp_ok_source = 'staff' where id = p_guardian;
  perform set_config('td.wa_consent', 'off', true);
end $$;
create function pg_temp.wacfg(p_org uuid, p_path text[], p_val jsonb) returns void language plpgsql security definer as $$
begin
  insert into org_settings(org_id, version, schema_version, effective_from, settings)
  select p_org, (select max(version) + 1 from org_settings where org_id = p_org), 1, (select today from td), jsonb_set((select x.settings from org_settings x where x.org_id = p_org order by x.version desc limit 1), p_path, p_val, true);
end $$;
grant execute on all functions in schema pg_temp to public;

-- =====================================================================  2. WHICH LESSONS STAY (one definition, every kind of lesson)
set role authenticated; select t.as(:'o3');
select t.put('bt', org_create_centre('B14 Tutor Centre', t.centre_settings()));
reset role; select set_config('request.jwt.claims', '', false);
insert into memberships(org_id, user_id, display_name, role, permissions, status) values
  (t.id('bt'), :'tut', 'Tutor Tia', 'tutor', '{}', 'active'), (t.id('bt'), :'tut2', 'Tutor Tom', 'tutor', '{}', 'active');
select t.put('tia', (select id from memberships where org_id = t.id('bt') and user_id = :'tut'));
select t.put('tom', (select id from memberships where org_id = t.id('bt') and user_id = :'tut2'));
select t.as(:'o3'); set role authenticated;
select org_save_settings(t.id('bt'), jsonb_set(jsonb_set(t.centre_settings() || '{"tutor_edit":{"change_notice_days":0,"stop_notice_days":0,"inside_notice":"request"},"tutors":{"may_contact_parents":"off"}}', '{billing,model}', '"postpaid_lessons"'),
  '{lessons}', '{"timetable_editing":"tutors_direct","tutors_edit":{"weekly_slots":true,"postpone":true,"cancel":true}}'), current_date);
reset role; select set_config('request.jwt.claims', '', false);
insert into students(id, tutor_id, org_id, name) values ('00000000-0000-0000-0000-0000b14f0021', :'o3', t.id('bt'), 'Kept Kid'), ('00000000-0000-0000-0000-0000b14f0022', :'o3', t.id('bt'), 'Stop Kid');
insert into student_tutors(org_id, student_id, membership_id) values (t.id('bt'), '00000000-0000-0000-0000-0000b14f0021', t.id('tia')), (t.id('bt'), '00000000-0000-0000-0000-0000b14f0022', t.id('tia'));
-- slot A: Tuesdays 16:00, taught by Tia. The change starts on a Tuesday (E = pg_temp.wd(1, 15)) and moves the slot to MONDAYS, so the lesson ON that Tuesday would land before the change day.
insert into recurring_slots(id, tutor_id, org_id, student_id, weekday, start_time, end_time, subject, rate, level, split, active, taught_by) values
  ('00000000-0000-0000-0000-0000b14c0001', :'o3', t.id('bt'), '00000000-0000-0000-0000-0000b14f0021', 1, '16:00', '17:00', 'Maths', 40, 'P1', 1, true, t.id('tia'));
-- eight lessons, one a week from E: L0 other (its new day would be before E), L1 cancelled, L2 marked, L3 paid, L4 invoiced, L5 another tutor's, L6 and L7 free (these MOVE)
insert into lessons(id, tutor_id, org_id, student_id, slot_id, lesson_date, slot_date, start_time, end_time, subject, rate, amount, status, taught_by)
select ('00000000-0000-0000-0000-0000b14d10' || lpad(n::text, 2, '0'))::uuid, :'o3', t.id('bt'), '00000000-0000-0000-0000-0000b14f0021', '00000000-0000-0000-0000-0000b14c0001',
       pg_temp.wd(1, 15) + 7 * n, pg_temp.wd(1, 15) + 7 * n, '16:00', '17:00', 'Maths', 40, 40, 'scheduled', case when n = 5 then t.id('tom') else t.id('tia') end
  from generate_series(0, 7) n;
update lessons set status = 'cancelled', compensation = 0 where id = '00000000-0000-0000-0000-0000b14d1001';
update lessons set attendance = 'attended', status = 'done' where id = '00000000-0000-0000-0000-0000b14d1002';
update lessons set paid = true where id = '00000000-0000-0000-0000-0000b14d1003';
insert into invoices(tutor_id, org_id, student_id, invoice_no, data) values (:'o3', t.id('bt'), '00000000-0000-0000-0000-0000b14f0021', 'B14-1', jsonb_build_object('lesson_ids', jsonb_build_array('00000000-0000-0000-0000-0000b14d1004')));
select t.ok((select count(*) = 8 from lessons where slot_id = '00000000-0000-0000-0000-0000b14c0001'), 'eight lessons of the slot, one of every kind');
create temp table chg as select pg_temp.call(:'tut', format('select tutor_slot_change(%L, %L, 0, ''16:00'', ''17:00'', null)', '00000000-0000-0000-0000-0000b14c0001', pg_temp.wd(1, 15))) as j;
select t.ok((select j->>'err' is null from chg), 'the change goes through (' || (select coalesce(j->>'err', 'ok') from chg) || ')');
select t.ok((select (j->>'lessons_moved')::int = 2 from chg), 'it MOVES two lessons: the two free ones of this tutor (L6, L7)');
select t.ok((select count(*) = 2 from lessons where id in ('00000000-0000-0000-0000-0000b14d1006', '00000000-0000-0000-0000-0000b14d1007') and slot_id <> '00000000-0000-0000-0000-0000b14c0001' and extract(isodow from lesson_date) = 1), 'and they now sit on Mondays, on the new slot');
select t.ok((select (j->>'lessons_kept')::int = 6 from chg), 'six lessons STAY: the cancelled one is counted now (it was left out before)');
select t.ok((select j->'kept_why' = '{"other":1,"paid":1,"marked":1,"invoiced":1,"cancelled":1,"not_yours":1}'::jsonb from chg), 'one of each reason: other, cancelled, marked, paid, invoiced, not_yours');
select t.ok((select jsonb_array_length(j->'kept_list') = 5 from chg), 'the toast names the first five');
select t.ok((select array_agg(e->>'why' order by ord) = array['other','cancelled','marked','paid','invoiced'] from chg, jsonb_array_elements(j->'kept_list') with ordinality as x(e, ord)), 'in date order: other, cancelled, marked, paid, invoiced');
select t.ok((select (j#>>'{kept_list,1,date}')::date = pg_temp.wd(1, 15) + 7 and j#>>'{kept_list,1,start}' = '16:00:00' and j#>>'{kept_list,1,why}' = 'cancelled' from chg), 'the cancelled lesson is named with its date, its start time and "cancelled"');
select t.ok((select status = 'cancelled' and slot_id = '00000000-0000-0000-0000-0000b14c0001' and lesson_date = pg_temp.wd(1, 15) + 7 from lessons where id = '00000000-0000-0000-0000-0000b14d1001'), 'the cancelled lesson itself is untouched');
select t.ok((select (after->>'lessons_kept')::int = 6 from audit_log where action = 'tutor_slot_change' and org_id = t.id('bt') order by id desc limit 1), 'the audit row carries the same kept count');

select set_config('request.jwt.claims', '', false);      -- the helper left the tutor signed in: marking by hand below is a server job
-- a STOP from today, on its own slot: S0 already started today, S1 free (the stop cancels it), S2 cancelled earlier, S3 marked
insert into recurring_slots(id, tutor_id, org_id, student_id, weekday, start_time, end_time, subject, rate, level, split, active, taught_by) values
  ('00000000-0000-0000-0000-0000b14c0002', :'o3', t.id('bt'), '00000000-0000-0000-0000-0000b14f0022', extract(isodow from (select today from td))::int - 1, '16:00', '17:00', 'Maths', 40, 'P1', 1, true, t.id('tia'));
insert into lessons(id, tutor_id, org_id, student_id, slot_id, lesson_date, slot_date, start_time, end_time, subject, rate, amount, status, taught_by)
select ('00000000-0000-0000-0000-0000b14d20' || lpad(n::text, 2, '0'))::uuid, :'o3', t.id('bt'), '00000000-0000-0000-0000-0000b14f0022', '00000000-0000-0000-0000-0000b14c0002',
       (select today from td) + 7 * n, (select today from td) + 7 * n, case when n = 0 then '00:00'::time else '16:00'::time end, case when n = 0 then '00:30'::time else '17:00'::time end, 'Maths', 40, 40, 'scheduled', t.id('tia')
  from generate_series(0, 3) n;
update lessons set status = 'cancelled', compensation = 0 where id = '00000000-0000-0000-0000-0000b14d2002';
update lessons set attendance = 'attended', status = 'done' where id = '00000000-0000-0000-0000-0000b14d2003';
create temp table stp as select pg_temp.call(:'tut', format('select tutor_slot_stop(%L, %L)', '00000000-0000-0000-0000-0000b14c0002', (select today from td))) as j;
select t.ok((select j->>'err' is null and (j->>'lessons_cancelled')::int = 1 from stp), 'the stop cancels ONE lesson: the free one (' || (select coalesce(j->>'err', 'ok') from stp) || ')');
select t.ok((select status = 'cancelled' and compensation = 0 from lessons where id = '00000000-0000-0000-0000-0000b14d2001'), 'cancelled with no charge');
select t.ok((select (j->>'lessons_kept')::int = 3 and j->'kept_why' = '{"started":1,"cancelled":1,"marked":1}'::jsonb from stp), 'three lessons STAY: started, cancelled (earlier) and marked; the one the stop just cancelled is not "kept"');
select t.ok((select array_agg(e->>'why' order by ord) = array['started','cancelled','marked'] from stp, jsonb_array_elements(j->'kept_list') with ordinality as x(e, ord)), 'named in date order: started, cancelled, marked');
select t.ok((select count(*) = 0 from stp, jsonb_array_elements(j->'kept_list') k where (k->>'date')::date = (select today from td) + 7), 'and the lesson the stop cancelled is not among them');

-- =====================================================================  3/5/6. families: billing contacts, the Deposits tab, merged-away families
set role authenticated; select t.as(:'o1');
select t.put('bm', org_create_centre('B14 Money Centre', pg_temp.settings()));
select org_save_settings(t.id('bm'), pg_temp.settings(), date '2000-01-01');
reset role; select set_config('request.jwt.claims', '', false);
insert into memberships(org_id, user_id, display_name, role, permissions, status) values
  (t.id('bm'), :'bill', 'Billing Bea', 'staff', array['issue_invoices'], 'active'), (t.id('bm'), :'desk', 'Front Desk', 'staff', array['manage_students'], 'active');
insert into households(id, org_id, name) values
  ('00000000-0000-0000-0000-0000b14e0001', t.id('bm'), 'Aw Family'), ('00000000-0000-0000-0000-0000b14e0002', t.id('bm'), 'Dee Family'), ('00000000-0000-0000-0000-0000b14e0003', t.id('bm'), 'Chee Family');
\set ha '00000000-0000-0000-0000-0000b14e0001'
\set hd '00000000-0000-0000-0000-0000b14e0002'
\set hc '00000000-0000-0000-0000-0000b14e0003'
insert into students(id, tutor_id, org_id, name, household_id, created_at) values
  ('00000000-0000-0000-0000-0000b14f0001', :'o1', t.id('bm'), 'Amy Aw', :'ha', '2026-01-01'), ('00000000-0000-0000-0000-0000b14f0003', :'o1', t.id('bm'), 'Dee Dee', :'hd', '2026-01-03'),
  ('00000000-0000-0000-0000-0000b14f0004', :'o1', t.id('bm'), 'Cal Chee', :'hc', '2026-01-04');
\set amy '00000000-0000-0000-0000-0000b14f0001'
\set dee '00000000-0000-0000-0000-0000b14f0003'
\set cal '00000000-0000-0000-0000-0000b14f0004'
insert into guardians(id, org_id, household_id, name, email, phone, billing_contact, created_at) values
  ('00000000-0000-0000-0000-0000b14a0001', t.id('bm'), :'ha', 'Mrs Aw', 'mrs.aw@family.test', '+65 8000 4201', true, now() - interval '3 days'),
  ('00000000-0000-0000-0000-0000b14a0005', t.id('bm'), :'ha', 'Mr Aw', 'mr.aw@family.test', '+65 8000 4205', false, now() - interval '2 days'),
  ('00000000-0000-0000-0000-0000b14a0002', t.id('bm'), :'hd', 'Mr Dee', 'mr.dee@family.test', '+65 8000 4202', true, now() - interval '3 days'),
  ('00000000-0000-0000-0000-0000b14a0003', t.id('bm'), :'hc', 'Mr Chee', 'mr.chee@family.test', '+65 8000 4203', false, now() - interval '3 days'),
  ('00000000-0000-0000-0000-0000b14a0004', t.id('bm'), :'hc', 'Mrs Chee', 'mrs.chee@family.test', '+65 8000 4204', false, now() - interval '2 days');
select pg_temp.mk(t.id('bm'), :'o1', :'amy', 3), pg_temp.mk(t.id('bm'), :'o1', :'dee', 3), pg_temp.mk(t.id('bm'), :'o1', :'dee', 4), pg_temp.mk(t.id('bm'), :'o1', :'cal', 3);

-- 5. the Deposits tab. The run drafts a deposit per student; the Dee student moves to the Aw family; the discarded draft must name the Aw family (and say it was raised for Dee).
select t.ok(pg_temp.call(:'o1', format('select centre_invoice_run_create_drafts(%L, %L)', t.id('bm'), (select m from td))) ->> 'deposits' = '3', 'the run makes three deposit drafts (Amy, Dee, Cal)');
select t.ok((select e->>'state' = 'draft' and e->>'household_name' = 'Dee Family' and e->>'was_household_name' is null from (select jsonb_array_elements(pg_temp.call(:'o1', format('select centre_deposit_status(%L)', t.id('bm')))->'rows') e) x where e->>'student_id' = :'dee'), 'before the move: Dee''s draft is under the Dee family, nothing to say about a former family');
select t.ok(pg_temp.call(:'desk', format('select family_move_student(%L, %L, %L, %L)', t.id('bm'), :'dee', :'ha', 'sisters')) ->> 'err' is null, 'the student moves to the Aw family');
create temp table dep as select e from (select jsonb_array_elements(pg_temp.call(:'o1', format('select centre_deposit_status(%L)', t.id('bm')))->'rows') e) x where e->>'student_id' = :'dee';
select t.ok((select e->>'state' = 'discarded' from dep), 'right after the move the deposit draft is discarded');
select t.ok((select e->>'household_name' = 'Aw Family' and e->>'household_id' = :'ha' from dep), 'and the row names the student''s CURRENT family (Aw Family), not the old one');
select t.ok((select e->>'was_household_name' = 'Dee Family' from dep), 'the old family is only a note: was_household_name = Dee Family');
select t.ok((select e->>'state' = 'draft' and e->>'household_name' = 'Chee Family' and e->>'was_household_name' is null from (select jsonb_array_elements(pg_temp.call(:'o1', format('select centre_deposit_status(%L)', t.id('bm')))->'rows') e) x where e->>'student_id' = :'cal'), 'a student who did not move still shows their own family');
select t.ok((pg_temp.call(:'o1', format('select centre_invoice_run_create_drafts(%L, %L)', t.id('bm'), (select m from td))) ->> 'deposits')::int >= 1, 'the next run raises Dee''s deposit again (and Amy''s: the move cancelled the Aw family''s drafts too)');
select t.ok((select e->>'state' = 'draft' and e->>'household_name' = 'Aw Family' and e->>'was_household_name' is null from (select jsonb_array_elements(pg_temp.call(:'o1', format('select centre_deposit_status(%L)', t.id('bm')))->'rows') e) x where e->>'student_id' = :'dee'), 'and then it is a draft under the Aw family');

-- 3. billing contacts from the Families card
select t.ok((pg_temp.call(:'desk', format('select family_set_billing_contacts(%L, %L, %L)', t.id('bm'), :'ha', array['00000000-0000-0000-0000-0000b14a0005']::uuid[])) ->> 'changed')::int = 2, 'front desk (manage students) makes Mr Aw the billing contact: two flags change (Mrs Aw off, Mr Aw on)');
select t.ok((select billing_contact from guardians where id = '00000000-0000-0000-0000-0000b14a0005') and not (select billing_contact from guardians where id = '00000000-0000-0000-0000-0000b14a0001'), 'it is the same guardians.billing_contact flag');
select t.ok((select (g->>'billing_contact')::boolean and (g->>'receives')::boolean from jsonb_array_elements(pg_temp.call(:'o1', format('select email_household_contacts(%L, %L)', t.id('bm'), :'ha'))->'guardians') g where g->>'name' = 'Mr Aw'), 'the Email tab''s own function sees Mr Aw as the one who receives the emails');
select t.ok((select (g->>'billing_contact')::boolean from jsonb_array_elements(pg_temp.call(:'desk', format('select family_get(%L, %L)', t.id('bm'), :'ha'))->'guardians') g where g->>'name' = 'Mr Aw'), 'the Families card shows the flag');
select t.ok((select count(*) = 1 from audit_log where org_id = t.id('bm') and action = 'family_billing_contacts' and (after->>'changed')::int = 2 and after::text not like '%Aw%' and after::text not like '%@%'), 'one audit row, ids and counts only (no names, no addresses)');
select pg_temp.refused(:'bill', format('select family_set_billing_contacts(%L, %L, %L)', t.id('bm'), :'ha', array['00000000-0000-0000-0000-0000b14a0001']::uuid[]), 'NOT_ALLOWED', 'staff without manage-students permission can''t');
select pg_temp.refused(:'tut', format('select family_set_billing_contacts(%L, %L, %L)', t.id('bm'), :'ha', array['00000000-0000-0000-0000-0000b14a0001']::uuid[]), 'NOT_FOUND', 'a stranger can''t');
select pg_temp.refused(:'desk', format('select family_set_billing_contacts(%L, %L, %L)', t.id('bm'), :'ha', array['00000000-0000-0000-0000-0000b14a0003']::uuid[]), 'NOT_FOUND', 'a guardian of ANOTHER family can''t be made its billing contact');
create temp table clr as select pg_temp.call(:'desk', format('select family_set_billing_contacts(%L, %L, %L)', t.id('bm'), :'ha', '{}'::uuid[])) as j;
select t.ok((select (j->>'changed')::int = 1 from clr) and not exists (select 1 from guardians where household_id = :'ha' and billing_contact), 'an empty list clears them (back to "the first guardian")');
-- the merge confirmation can now name a billing contact
select pg_temp.call(:'desk', format('select family_set_billing_contacts(%L, %L, %L)', t.id('bm'), :'hc', array['00000000-0000-0000-0000-0000b14a0003']::uuid[]));
select t.ok(pg_temp.call(:'desk', format('select family_merge_preview(%L, %L, %L)', t.id('bm'), :'ha', :'hc')) -> 'will_move' -> 'billing_contact_names' = '["Mr Chee"]'::jsonb, 'the merge confirmation names the billing contact that moves: Mr Chee');

-- 6. merged-away families
select t.ok(pg_temp.call(:'desk', format('select family_merge(%L, %L, %L, %L)', t.id('bm'), :'ha', :'hc', 'same family')) ->> 'err' is null, 'Chee is merged into Aw');
select pg_temp.refused(:'desk', format('select family_merge_preview(%L, %L, %L)', t.id('bm'), :'hd', :'hc'), 'MERGED_AWAY', 'a merged-away family can''t be the family to merge');
select pg_temp.refused(:'desk', format($q$ select family_merge(%L, %L, %L, 'again') $q$, t.id('bm'), :'hc', :'hd'), 'MERGED_AWAY', 'nor the family that stays');
select pg_temp.refused(:'desk', format('select family_move_student(%L, %L, %L, %L)', t.id('bm'), :'amy', :'hc', 'x'), 'MERGED_AWAY', 'nor a family a student moves to');
select pg_temp.refused(:'desk', format('select family_set_billing_contacts(%L, %L, %L)', t.id('bm'), :'hc', '{}'::uuid[]), 'MERGED_AWAY', 'nor a family whose billing contacts are set');
select pg_temp.refused(:'desk', format('select family_merge_preview(%L, %L, %L)', t.id('bm'), :'ha', gen_random_uuid()), 'NOT_FOUND', 'a family that does not exist is still plain NOT_FOUND');
select t.ok((pg_temp.call(:'desk', format('select family_get(%L, %L)', t.id('bm'), :'hc')) -> 'family' ->> 'merged_into') = :'ha', 'the merged-away family can still be OPENED (read only), so its card and history stay reachable');
select t.ok((select exists (select 1 from jsonb_array_elements(pg_temp.call(:'desk', format('select family_list(%L)', t.id('bm')))->'rows') r where r->>'id' = :'hc' and r->>'merged_into' = :'ha')), 'the list still says it is merged (the picker filters on merged_into)');

-- =====================================================================  4. THE CAPS from a CLEAN hour: cap 1 sends one and holds the second, in test mode and for real
create function pg_temp.cap_centre(p_key text, p_owner uuid, p_test boolean, p_n int) returns void language plpgsql as $$
declare org uuid; hh uuid; stu uuid; gid uuid; i int;
begin
  perform set_config('request.jwt.claims', json_build_object('sub', p_owner, 'role', 'authenticated')::text, false);
  perform set_config('role', 'authenticated', true);
  perform t.put(p_key, org_create_centre('B14 Cap ' || p_key, t.centre_settings() || jsonb_build_object('whatsapp', jsonb_build_object('enabled', true, 'test_mode', p_test, 'invoice', '{"mode":"auto_on_issue"}'::jsonb,
          'per_hour', 1, 'daily_cap', 50, 'quiet_hours', '{"enabled":false}'::jsonb), 'invoicing', '{"grouping":"family","due_days":7,"delivery":{"share_link":true}}'::jsonb)));
  perform set_config('role', 'postgres', true);
  org := t.id(p_key);
  for i in 1..2 loop
    hh := gen_random_uuid(); stu := gen_random_uuid(); gid := gen_random_uuid();
    insert into households(id, org_id, name) values (hh, org, 'Cap Family ' || i);
    insert into students(id, tutor_id, org_id, name, household_id) values (stu, p_owner, org, 'Cap Kid ' || i, hh);
    insert into guardians(id, org_id, household_id, name, phone) values (gid, org, hh, 'Cap Parent ' || i, '8000 43' || p_n || i);
    perform pg_temp.consent(gid);
    perform pg_temp.mkinv(p_key || i, org, p_owner, 'lesson', hh, 3000, null, stu);
    perform pg_temp.issue(p_key || i, p_owner::text);
  end loop;
  perform set_config('request.jwt.claims', '', false);
end $$;
grant execute on function pg_temp.cap_centre(text, uuid, boolean, int) to public;
create function pg_temp.cap_run(p_key text, p_owner uuid, p_outcome text) returns void language plpgsql as $$
declare org uuid := t.id(p_key); c jsonb; q uuid; n int;
begin
  perform t.ok((select count(*) = 2 from wa_queue where org_id = org and status = 'queued'), p_key || ': two messages are waiting, nothing sent this hour yet (a clean hour)');
  c := pg_temp.srv(format('select wa_claim(%L, 5)', org));
  perform t.ok(jsonb_array_length(c) = 1, p_key || ': cap 1 an hour: the first claim sends ONE of the two');
  q := (c->0->>'queue_id')::uuid;
  perform t.ok(jsonb_array_length(pg_temp.srv(format('select wa_claim(%L, 5)', org))) = 0, p_key || ': and the second is HELD while the first is still being sent');
  perform t.ok(pg_temp.srv(format('select to_jsonb(wa_complete(%L, %L, null, %L, %L))', q, p_outcome, 'wamid.CAP' || p_key, '+6580004300'))::boolean, p_key || ': the first is recorded as ' || p_outcome);
  perform t.ok(jsonb_array_length(pg_temp.srv(format('select wa_claim(%L, 5)', org))) = 0, p_key || ': once it is in the log the second is still held (the cap counts it)');
  perform t.ok((select count(*) = 1 from wa_queue where org_id = org and status = 'queued'), p_key || ': the held message is still waiting, not lost');
  c := pg_temp.call(p_owner::text, format('select wa_status(%L)', org));
  perform t.ok((c->>'sent_today')::int = 1 and (c->>'remaining_today')::int = 49, p_key || ': "sent today" counts it (1 sent, 49 left of 50)');
  perform pg_temp.wacfg(org, '{whatsapp,per_hour}', '5');
  perform t.ok(jsonb_array_length(pg_temp.srv(format('select wa_claim(%L, 5)', org))) = 1, p_key || ': with room under the cap the held message is claimed (the cap, nothing else, was holding it)');
end $$;
grant execute on function pg_temp.cap_run(text, uuid, text) to public;
select pg_temp.cap_centre('cap_t', :'o2', true, 1);
select pg_temp.cap_run('cap_t', :'o2', 'test_sent');
-- for real: a connection, a token and an approved template, test mode off
select pg_temp.cap_centre('cap_r', :'o4', false, 2);
select pg_temp.srv(format('select wa_secret_save(%L, %L, %L, %L, %L, %L)', t.id('cap_r'), :'o4', 'access_token', 'v1.QUJDREVGR0hJSktMTU5PUA.cGF5bG9hZC1jaXBoZXJ0ZXh0LWZha2U', 'k1', '9XyZ'));
select pg_temp.call(:'o4', format('select wa_connection_set(%L, %L, %L)', t.id('cap_r'), '100000000000011', '200000000000012'));
select wa_template_upsert(t.id('cap_r'), 'invoice', wa_tpl_default('invoice')->>'name', 'en', 'approved');
select pg_temp.cap_run('cap_r', :'o4', 'sent');
select t.ok((select count(*) = 1 from wa_send_log where org_id = t.id('cap_r') and result = 'sent'), 'for real: exactly one real send is in the log');
