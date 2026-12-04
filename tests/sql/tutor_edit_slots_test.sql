-- T6.5 tests: a tutor changes or stops their own weekly slot from a day, with notice (db/migration_tutor_edit_slots.sql).
-- Covers: the new settings (tutor_edit.change_notice_days / stop_notice_days / inside_notice, tutors.may_contact_parents): every value accepted, every wrong value refused, stop >= change;
-- who may act (assigned tutor of THIS slot only; never a colleague's slot, a group class, an unassigned student, another centre, a solo tutor, a parent, admin_only, switch off);
-- a change moves the untouched future lessons from the day (same week, notes kept) and never touches past / marked / paid / cancelled / invoiced lessons; a stop cancels the untouched ones with no
-- charge; notice: inside it the action is a REQUEST (inside_notice = request) or a refusal (refuse), approval runs it for real without the notice, every other rule is re-checked;
-- the monthly limit; holidays and clashes refuse the whole change; the generator follows starts_on / stopped_from; the old tutor_save_slot / tutor_stop_slot follow the same rules;
-- the parent's number: the whole matrix of tutors_see_parent_contact x tutors.may_contact_parents x assigned, in tutor_my_schedule AND tutor_my_lessons; no money in anything a tutor reads.
-- Runs LAST (after b10_fix) in the same throwaway database as the other tests (reuses the t.* helpers). All names are FAKE.
\set ON_ERROR_STOP on
set client_min_messages = notice;
-- this test picks the centre's clock from the UTC hour (mid-day there whatever the run time): the SESSION stays on UTC so current_date means what that arithmetic assumes (run.sh defaults PGTZ to Asia/Singapore)
set timezone = 'UTC';
grant usage on schema t to anon; grant select on t.ids to anon; grant execute on all functions in schema t to anon;   -- test helpers only

insert into auth.users(id, email) values
  ('00000000-0000-0000-0000-000000b60001', 'te.owner@centre.test'),  ('00000000-0000-0000-0000-000000b60002', 'te.staff@centre.test'),
  ('00000000-0000-0000-0000-000000b60004', 'te.tutor1@centre.test'), ('00000000-0000-0000-0000-000000b60005', 'te.tutor2@centre.test'),
  ('00000000-0000-0000-0000-000000b60006', 'te.solo@centre.test'),   ('00000000-0000-0000-0000-000000b60008', 'te.parent@centre.test'),
  ('00000000-0000-0000-0000-000000b60009', 'te.owner2@centre.test'), ('00000000-0000-0000-0000-000000b6000a', 'te.tutor4@centre.test');
\set OWNER '00000000-0000-0000-0000-000000b60001'
\set STAFF '00000000-0000-0000-0000-000000b60002'
\set T1 '00000000-0000-0000-0000-000000b60004'
\set T2 '00000000-0000-0000-0000-000000b60005'
\set SOLO '00000000-0000-0000-0000-000000b60006'
\set PARENT '00000000-0000-0000-0000-000000b60008'
\set OWNER2 '00000000-0000-0000-0000-000000b60009'
\set T4 '00000000-0000-0000-0000-000000b6000a'

create temp table td as select (12 - extract(hour from (now() at time zone 'UTC')))::int as k0;
create temp table tz as
  select case when k > 0 then 'Etc/GMT-' || k when k < 0 then 'Etc/GMT+' || (-k) else 'Etc/GMT' end as name from (select ((k0 + 12 + 24) % 24) - 12 as k from td) x;
grant select on td, tz to authenticated, anon;

set role authenticated; select t.as(:'OWNER');
select t.put('te', org_create_centre('Edit Slots Centre', t.centre_settings()));
select t.as(:'OWNER2');
select t.put('te2', org_create_centre('Other Edit Centre', t.centre_settings()));
reset role; select set_config('request.jwt.claims', '', false);
select org_personal(:'SOLO');
update organisations set timezone = (select name from tz) where id = t.id('te');
insert into memberships(org_id, user_id, display_name, role, permissions, status) values
  (t.id('te'), :'STAFF',  'Staff Sam',   'staff', array['manage_timetable'], 'active'),
  (t.id('te'), :'T1',     'Tutor One',   'tutor', '{}', 'active'),
  (t.id('te'), :'T2',     'Tutor Two',   'tutor', '{}', 'active'),
  (t.id('te'), :'PARENT', 'A Parent',    'parent', '{}', 'active'),
  (t.id('te2'), :'T4',    'Tutor Four elsewhere', 'tutor', '{}', 'active');
select t.put('m1', (select id from memberships where org_id = t.id('te') and user_id = :'T1'));
select t.put('m2', (select id from memberships where org_id = t.id('te') and user_id = :'T2'));

insert into students(id, tutor_id, org_id, name, level, contact) values
  ('00000000-0000-0000-0000-000000b60101', :'OWNER', t.id('te'), 'Ann',  'P1', '91110001'),
  ('00000000-0000-0000-0000-000000b60102', :'OWNER', t.id('te'), 'Ben',  'P2', '91110002'),
  ('00000000-0000-0000-0000-000000b60103', :'OWNER', t.id('te'), 'Cal (not assigned)', 'P3', '91110003'),
  ('00000000-0000-0000-0000-000000b60104', :'OWNER', t.id('te'), 'Dee',  'P4', '91110004'),
  ('00000000-0000-0000-0000-000000b60105', :'OWNER', t.id('te'), 'Eli (no number)', 'P5', null),
  ('00000000-0000-0000-0000-000000b601f1', :'OWNER2', t.id('te2'), 'Kid elsewhere', 'P1', '91119999');
insert into student_tutors(org_id, student_id, membership_id) values
  (t.id('te'), '00000000-0000-0000-0000-000000b60101', t.id('m1')), (t.id('te'), '00000000-0000-0000-0000-000000b60102', t.id('m2')),
  (t.id('te'), '00000000-0000-0000-0000-000000b60104', t.id('m1')), (t.id('te'), '00000000-0000-0000-0000-000000b60105', t.id('m1'));
\set A '00000000-0000-0000-0000-000000b60101'
\set B '00000000-0000-0000-0000-000000b60102'
\set C '00000000-0000-0000-0000-000000b60103'
\set D '00000000-0000-0000-0000-000000b60104'
\set E '00000000-0000-0000-0000-000000b60105'

-- ---- helpers (session-local)
create function pg_temp.lday(n int) returns date language sql stable as $$ select ((now() at time zone (select name from tz))::date + n) $$;
-- the first date at least n days from the centre's today that falls on weekday w (0 = Monday)
create function pg_temp.nextwd(w int, n int) returns date language sql stable as $$
  select d from (select pg_temp.lday(n) + g as d from generate_series(0, 6) g) x where extract(isodow from d)::int - 1 = w $$;
create function pg_temp.settings(p_owner text, p_lessons jsonb, p_extra jsonb default '{}') returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims', json_build_object('sub', p_owner, 'role', 'authenticated')::text, false);
  set local role authenticated;
  perform org_save_settings(t.id('te'), jsonb_set(jsonb_set(t.centre_settings() || p_extra, '{billing,model}', '"postpaid_lessons"'), '{lessons}', p_lessons), current_date);
  reset role;
end $$;
create function pg_temp.call(p_user text, p_sql text) returns text language plpgsql as $$
declare r text;
begin
  perform set_config('request.jwt.claims', case when p_user is null then '' else json_build_object('sub', p_user, 'role', 'authenticated')::text end, false);
  set local role authenticated;
  begin execute p_sql into r; exception when others then r := 'ERR:' || sqlerrm; end;
  reset role;
  return r;
end $$;
create function pg_temp.expect(p_user text, p_sql text, p_expect text, p_msg text) returns text language plpgsql as $$
declare r text := pg_temp.call(p_user, p_sql);
begin
  if p_expect = 'ok' then
    if r like 'ERR:%' then raise exception 'FAIL: % (refused: %)', p_msg, r; end if;
  elsif r is null or r not like 'ERR:' || p_expect || '%' then
    raise exception 'FAIL: % (got "%", expected "%...")', p_msg, r, p_expect; end if;
  raise notice 'PASS %: %', case when p_expect = 'ok' then 'allowed' else 'refused ' || p_expect end, p_msg;
  return r;
end $$;
create table pg_temp.said(txt text);
create function pg_temp.say(p text) returns text language plpgsql as $$ begin insert into pg_temp.said values (p); return p; end $$;
grant all on pg_temp.said to public;
create function pg_temp.keys(j jsonb) returns setof text language sql as $$
  with recursive r(v, k) as (
    select j, null::text
    union all
    select c.value, c.key from r, lateral (
      select e.key, e.value from jsonb_each(case when jsonb_typeof(r.v) = 'object' then r.v else '{}'::jsonb end) e
      union all
      select null::text, a.value from jsonb_array_elements(case when jsonb_typeof(r.v) = 'array' then r.v else '[]'::jsonb end) a) c)
  select k from r where k is not null $$;
-- a slot (superuser insert = what the staff screens make) for tutor one: tag, student, weekday, start, end
create function pg_temp.mkslot(p_tag text, p_student text, p_wd int, p_start text, p_end text, p_mem text default null, p_key uuid default null) returns uuid language plpgsql as $$
declare id uuid;
begin
  perform set_config('request.jwt.claims', '', false);
  insert into recurring_slots(tutor_id, org_id, student_id, weekday, start_time, end_time, subject, rate, level, split, active, taught_by, session_key)
  values ('00000000-0000-0000-0000-000000b60001', t.id('te'), p_student::uuid, p_wd, p_start::time, p_end::time, 'Maths', 40.00, 'P1', 1, true, coalesce(p_mem::uuid, t.id('m1')), p_key)
  returning recurring_slots.id into id;
  perform t.put(p_tag, id);
  return id;
end $$;
-- the slot's lesson on a date (superuser insert, as the generator makes it)
create function pg_temp.mklesson(p_tag text, p_slot uuid, p_date date, p_mem text default null) returns uuid language plpgsql as $$
declare id uuid; s recurring_slots;
begin
  perform set_config('request.jwt.claims', '', false);
  select * into s from recurring_slots where recurring_slots.id = p_slot;
  insert into lessons(tutor_id, org_id, student_id, slot_id, lesson_date, slot_date, start_time, end_time, subject, rate, amount, status, taught_by)
  values (s.tutor_id, s.org_id, s.student_id, s.id, p_date, p_date, s.start_time, s.end_time, 'Maths', 40.00, 40.00, 'scheduled', coalesce(p_mem::uuid, s.taught_by))
  returning lessons.id into id;
  perform t.put(p_tag, id);
  return id;
end $$;
create function pg_temp.lk(p_id uuid) returns lessons language sql as $$ select l from lessons l where l.id = p_id $$;
create function pg_temp.sl(p_id uuid) returns recurring_slots language sql as $$ select s from recurring_slots s where s.id = p_id $$;
create function pg_temp.audits(p_action text) returns int language sql as $$ select count(*)::int from audit_log where action = p_action $$;
-- run org_validate_settings on a document built from the valid base with one path set; true = accepted
create function pg_temp.vok(p_path text[], p_val jsonb) returns boolean language plpgsql as $$
begin
  perform org_validate_settings(jsonb_set(t.centre_settings(), p_path, p_val, true));
  return true;
exception when others then return false;
end $$;
create function pg_temp.vok2(p_doc jsonb) returns boolean language plpgsql as $$
begin perform org_validate_settings(t.centre_settings() || p_doc); return true; exception when others then return false; end $$;

-- =====================================================================  the settings
select t.ok(pg_temp.vok2('{}'), 'a document without the new sections is still valid (every key optional)');
select t.ok(pg_temp.vok2('{"tutor_edit":{"change_notice_days":0,"stop_notice_days":0,"inside_notice":"request"}}'), 'zero days of notice is allowed');
select t.ok(pg_temp.vok2('{"tutor_edit":{"change_notice_days":7,"stop_notice_days":14,"inside_notice":"refuse"}}'), 'inside_notice = refuse is accepted');
select t.ok(pg_temp.vok2('{"tutor_edit":{"change_notice_days":180,"stop_notice_days":180}}'), '180 days is the largest notice');
select t.ok(not pg_temp.vok2('{"tutor_edit":{"change_notice_days":181,"stop_notice_days":181}}'), 'more than 180 days is refused');
select t.ok(not pg_temp.vok2('{"tutor_edit":{"change_notice_days":-1}}'), 'a negative notice is refused');
select t.ok(not pg_temp.vok2('{"tutor_edit":{"change_notice_days":7.5}}'), 'a fractional notice is refused');
select t.ok(not pg_temp.vok2('{"tutor_edit":{"change_notice_days":"7"}}'), 'notice as text is refused');
select t.ok(not pg_temp.vok2('{"tutor_edit":{"change_notice_days":10,"stop_notice_days":9}}'), 'stopping needs at least as much notice as changing (10 vs 9 refused)');
select t.ok(pg_temp.vok2('{"tutor_edit":{"change_notice_days":10,"stop_notice_days":10}}'), 'equal notice is fine');
select t.ok(not pg_temp.vok2('{"tutor_edit":{"change_notice_days":20}}'), 'a change notice above the default stop notice (14) without a stop notice is refused');
select t.ok(not pg_temp.vok2('{"tutor_edit":{"inside_notice":"maybe"}}'), 'an unknown inside_notice value is refused');
select t.ok(not pg_temp.vok2('{"tutor_edit":"request"}'), 'tutor_edit must be an object');
select t.ok(pg_temp.vok2('{"tutors":{"may_contact_parents":"off"}}') and pg_temp.vok2('{"tutors":{"may_contact_parents":"tap_to_contact"}}'), 'both values of tutors.may_contact_parents are accepted');
select t.ok(not pg_temp.vok2('{"tutors":{"may_contact_parents":"phone"}}'), 'an unknown may_contact_parents value is refused');
select t.ok(not pg_temp.vok2('{"tutors":"on"}'), 'tutors must be an object');

-- defaults when the keys are missing: 7 days, 14 days, request, off
select t.ok(public.tutor_edit_rules(t.id('te'), current_date) = '{"change_days":7,"stop_days":14,"inside":"request","tap":"off"}'::jsonb, 'missing keys mean 7 days, 14 days, request, off');

-- =====================================================================  setup: a slot every Wednesday (weekday 2), four lessons
select pg_temp.settings(:'OWNER', '{"timetable_editing":"tutors_direct","tutors_edit":{"weekly_slots":true,"postpone":true,"cancel":true}}',
                        '{"tutor_edit":{"change_notice_days":7,"stop_notice_days":14,"inside_notice":"refuse"},"tutors":{"may_contact_parents":"off"}}');
select t.ok(public.tutor_edit_rules(t.id('te'), current_date) = '{"change_days":7,"stop_days":14,"inside":"refuse","tap":"off"}'::jsonb, 'the saved values are read back');
select pg_temp.mkslot('S1', :'A', 2, '16:00', '17:00');
select pg_temp.mklesson('L0', t.id('S1'), pg_temp.nextwd(2, 8) - 14);     -- a PAST lesson of the slot
select pg_temp.mklesson('L1', t.id('S1'), pg_temp.nextwd(2, 8));
select pg_temp.mklesson('L2', t.id('S1'), pg_temp.nextwd(2, 8) + 7);
select pg_temp.mklesson('L3', t.id('S1'), pg_temp.nextwd(2, 8) + 14);
select pg_temp.mklesson('L4', t.id('S1'), pg_temp.nextwd(2, 8) + 21);
update lessons set topics = 'fractions', online_link = 'https://meet.example.com/ann' where id = t.id('L1');
update lessons set attendance = 'attended', status = 'done' where id = t.id('L2');                    -- MARKED: stays
update lessons set paid = true where id = t.id('L3');                                                   -- PAID: stays
-- (L4 is untouched and free)
-- a colleague's slot, a group class, an unassigned student's slot, another centre's slot
select pg_temp.mkslot('S2', :'B', 3, '10:00', '11:00', t.id('m2')::text);
select pg_temp.mkslot('SG', :'A', 4, '10:00', '11:00', null, gen_random_uuid());
select pg_temp.mkslot('SC', :'C', 5, '10:00', '11:00');
update recurring_slots set org_id = org_id where id = t.id('S1');

-- =====================================================================  who may act
select pg_temp.expect(:'T2', format('select tutor_slot_change(%L, %L, 3, ''16:00'', ''17:00'')', t.id('S1'), pg_temp.nextwd(2, 8)), 'NOT_FOUND', 'a colleague can''t change my slot');
select pg_temp.expect(:'T1', format('select tutor_slot_change(%L, %L, 4, ''10:00'', ''11:00'')', t.id('S2'), pg_temp.nextwd(2, 8)), 'NOT_FOUND', 'I can''t change a colleague''s slot');
select pg_temp.expect(:'T1', format('select tutor_slot_change(%L, %L, 4, ''10:00'', ''11:00'')', t.id('SC'), pg_temp.nextwd(2, 8)), 'NOT_FOUND', 'a slot of a student not assigned to me is not mine to change');
select pg_temp.expect(:'T1', format('select tutor_slot_change(%L, %L, 3, ''10:00'', ''11:00'')', t.id('SG'), pg_temp.nextwd(2, 8)), 'GROUP_CLASS', 'a group class is for admins');
select pg_temp.expect(:'T1', format('select tutor_slot_stop(%L, %L)', t.id('SG'), pg_temp.nextwd(2, 15)), 'GROUP_CLASS', 'a group class can''t be stopped by a tutor');
select pg_temp.expect(:'T4', format('select tutor_slot_change(%L, %L, 3, ''16:00'', ''17:00'')', t.id('S1'), pg_temp.nextwd(2, 8)), 'NOT_FOUND', 'a tutor of another centre');
select pg_temp.expect(:'SOLO', format('select tutor_slot_change(%L, %L, 3, ''16:00'', ''17:00'')', t.id('S1'), pg_temp.nextwd(2, 8)), 'NOT_FOUND', 'a solo tutor');
select pg_temp.expect(:'PARENT', format('select tutor_slot_change(%L, %L, 3, ''16:00'', ''17:00'')', t.id('S1'), pg_temp.nextwd(2, 8)), 'NOT_FOUND', 'a parent');
select pg_temp.expect(:'STAFF', format('select tutor_slot_change(%L, %L, 3, ''16:00'', ''17:00'')', t.id('S1'), pg_temp.nextwd(2, 8)), 'NOT_FOUND', 'staff use the staff screens, not the tutor function');
select pg_temp.expect(null, format('select tutor_slot_change(%L, %L, 3, ''16:00'', ''17:00'')', t.id('S1'), pg_temp.nextwd(2, 8)), 'NOT_FOUND', 'nobody signed in');
select pg_temp.expect(:'T1', format('select tutor_slot_change(%L, null, 3, ''16:00'', ''17:00'')', gen_random_uuid()), 'NOT_FOUND', 'a slot that does not exist');
select pg_temp.settings(:'OWNER', '{"timetable_editing":"tutors_direct","tutors_edit":{"weekly_slots":false}}');
select pg_temp.expect(:'T1', format('select tutor_slot_change(%L, %L, 3, ''16:00'', ''17:00'')', t.id('S1'), pg_temp.nextwd(2, 8)), 'SWITCH_OFF', 'the weekly-slots switch is off');
select pg_temp.expect(:'T1', format('select tutor_slot_stop(%L, %L)', t.id('S1'), pg_temp.nextwd(2, 15)), 'SWITCH_OFF', 'the switch is off for stopping too');
select pg_temp.settings(:'OWNER', '{"timetable_editing":"admin_only","tutors_edit":{"weekly_slots":true}}');
select pg_temp.expect(:'T1', format('select tutor_slot_change(%L, %L, 3, ''16:00'', ''17:00'')', t.id('S1'), pg_temp.nextwd(2, 8)), 'NOT_ALLOWED', 'admin_only: refused');
select pg_temp.expect(:'T1', format('select tutor_slot_stop(%L, %L)', t.id('S1'), pg_temp.nextwd(2, 15)), 'NOT_ALLOWED', 'admin_only: stop refused');
select t.ok((select weekday = 2 and stopped_from is null from recurring_slots where id = t.id('S1')) and (select count(*) = 0 from recurring_slots where org_id = t.id('te') and starts_on is not null), 'nothing changed by any of the refusals');
select pg_temp.settings(:'OWNER', '{"timetable_editing":"tutors_direct","tutors_edit":{"weekly_slots":true,"postpone":true,"cancel":true}}',
                        '{"tutor_edit":{"change_notice_days":7,"stop_notice_days":14,"inside_notice":"refuse"},"tutors":{"may_contact_parents":"off"}}');

-- =====================================================================  the notice (inside_notice = refuse)
select pg_temp.expect(:'T1', format('select tutor_slot_change(%L, %L, 3, ''16:00'', ''17:00'')', t.id('S1'), pg_temp.lday(3)), 'NOTICE', 'a change 3 days away needs 7 days'' notice: refused in plain words');
select t.ok(pg_temp.call(:'T1', format('select tutor_slot_change(%L, %L, 3, ''16:00'', ''17:00'')', t.id('S1'), pg_temp.lday(3))) like '%needs 7 days notice%earliest day is%', 'the refusal says how many days and the earliest day');
select pg_temp.expect(:'T1', format('select tutor_slot_change(%L, %L, 3, ''16:00'', ''17:00'')', t.id('S1'), pg_temp.lday(6)), 'NOTICE', '6 days is not 7');
select pg_temp.expect(:'T1', format('select tutor_slot_stop(%L, %L)', t.id('S1'), pg_temp.lday(10)), 'NOTICE', 'stopping needs 14 days: 10 days away is refused');
select pg_temp.expect(:'T1', format('select tutor_slot_stop(%L, %L)', t.id('S1'), pg_temp.lday(13)), 'NOTICE', '13 days is not 14');
select pg_temp.expect(:'T1', format('select tutor_slot_change(%L, %L, 3, ''16:00'', ''17:00'')', t.id('S1'), pg_temp.lday(-1)), 'BAD_DATE', 'a day that has passed');
select pg_temp.expect(:'T1', format('select tutor_slot_change(%L, %L, 3, ''16:00'', ''17:00'')', t.id('S1'), pg_temp.lday(400)), 'BAD_DATE', 'more than a year away');
select pg_temp.mkslot('S0', :'E', 6, '05:00', '06:00');
select pg_temp.expect(:'T1', format('select tutor_slot_change(%L, null, 5, ''05:00'', ''06:00'')', t.id('S0')), 'ok', 'no date = the earliest day the notice allows');
select t.ok((select stopped_from = pg_temp.lday(7) from recurring_slots where id = t.id('S0')), 'which is today + 7 days');
select t.ok(pg_temp.audits('tutor_slot_change') = 1, 'one audit row for that change');

-- =====================================================================  a change from a day (direct): Wednesday -> Thursday, 16:00-17:30
select pg_temp.nextwd(2, 8) as w1 \gset
select pg_temp.expect(:'T1', format('select tutor_slot_change(%L, %L, 3, ''16:00'', ''17:30'', ''Exam week'')', t.id('S1'), :'w1'), 'ok', 'a change from the first Wednesday, 8 days away (7 needed): applied at once') as r1 \gset
select pg_temp.say(:'r1');
select t.ok((:'r1'::jsonb->>'lessons_moved')::int = 2 and (:'r1'::jsonb->>'lessons_kept')::int = 2, 'two lessons moved (L1, L4); two stay (L2 marked, L3 paid): ' || :'r1');
select t.put('S1b', (:'r1'::jsonb->>'slot_id')::uuid);
select t.ok((select stopped_from = :'w1'::date and active from recurring_slots where id = t.id('S1')), 'the old slot stops on that day (and is still active until then)');
select t.ok((select starts_on = :'w1'::date and weekday = 3 and start_time = '16:00' and end_time = '17:30' and active and stopped_from is null and rate = 40.00 and subject = 'Maths' and taught_by = t.id('m1') and student_id = :'A'::uuid
              from recurring_slots where id = t.id('S1b')), 'the new slot starts that day with the new day and length, and the same student, tutor, subject and rate');
select t.ok((select lesson_date = :'w1'::date + 1 and start_time = '16:00' and end_time = '17:30' and slot_id = t.id('S1b') and slot_date = :'w1'::date + 1 and topics = 'fractions' and online_link = 'https://meet.example.com/ann'
              and changed_by_tutor_what = 'moved' and changed_from_date = :'w1'::date and not postponed from lessons where id = t.id('L1')), 'L1 moved a day later and longer, on the new slot, keeping its notes and link, flagged as moved by the tutor');
select t.ok((select amount = 60.00 and rate = 40.00 from lessons where id = t.id('L1')), 'the price of the moved lesson follows the longer length from the student''s own rate (40 x 1.5 = 60)');
select t.ok((select lesson_date = :'w1'::date + 22 and amount = 60.00 from lessons where id = t.id('L4')), 'L4 (untouched) moved too');
select t.ok((select lesson_date = :'w1'::date + 7 and start_time = '16:00' and end_time = '17:00' and attendance = 'attended' and slot_id = t.id('S1') from lessons where id = t.id('L2')), 'the MARKED lesson is exactly where and what it was');
select t.ok((select lesson_date = :'w1'::date + 14 and paid and end_time = '17:00' and amount = 40.00 and slot_id = t.id('S1') from lessons where id = t.id('L3')), 'the PAID lesson is exactly where and what it was');
select t.ok((select lesson_date = :'w1'::date - 14 and end_time = '17:00' and changed_by_tutor_at is null from lessons where id = t.id('L0')), 'the PAST lesson is untouched');
select t.ok((select count(*) = 5 from lessons where org_id = t.id('te') and slot_id in (t.id('S1'), t.id('S1b'))), 'no lesson was made or lost');
select t.ok((select count(*) = 1 and bool_and((after->'lessons') is not null and after->>'what' = 'moved' and (after->>'via_slot')::boolean and jsonb_array_length(after->'lessons') = 2 and jsonb_array_length(before->'lessons') = 2)
              from audit_log where action = 'tutor_slot_change' and row_id = t.id('S1')::text), 'one audit row, in the shape of the other tutor changes (before / after lessons, what = moved)');
select t.ok((select count(*) = 2 from jsonb_array_elements((pg_temp.call(:'STAFF', format('select staff_tutor_changes(%L)', t.id('te'))))::jsonb -> 'rows') r where r->>'kind' = 'lesson' and r->>'what' = 'moved')
        and (select count(*) = 1 from jsonb_array_elements((pg_temp.call(:'STAFF', format('select staff_tutor_changes(%L)', t.id('te'))))::jsonb -> 'rows') r where r->>'kind' = 'slot' and r->>'slot_id' = t.id('S1b')::text and r->>'what' = 'changed'), 'staff see it in the existing Tutor changes list: the two moved lessons and the new slot (and the family is told by staff, not by the system)');
select pg_temp.expect(:'T1', format('select tutor_slot_change(%L, %L, 4, ''16:00'', ''17:30'')', t.id('S1'), :'w1'), 'SLOT_STOPPED', 'the old slot already stops on that day (it has been split)');

-- ---- the generator follows the dates: no lesson on the old slot from its stop day, new ones on Thursdays only
select pg_temp.call(:'STAFF', format('select staff_generate_lessons(%L, %L, %L)', t.id('te'), :'w1'::date, :'w1'::date + 36)) as g1 \gset
select t.ok(not exists (select 1 from lessons where slot_id = t.id('S1') and lesson_date >= :'w1'::date and id not in (t.id('L2'), t.id('L3'))), 'the old slot made no lesson from its stop day');
select t.ok((select count(*) = 4 from lessons where slot_id = t.id('S1b') and id not in (t.id('L1'), t.id('L4'))) and not exists (select 1 from lessons where slot_id = t.id('S1b') and extract(isodow from lesson_date) <> 4), 'the new slot made its missing Thursday lessons, never on another day (generator: ' || :'g1' || ')');
select t.ok((select count(*) = count(distinct lesson_date) from lessons where slot_id = t.id('S1b')), 'and never twice on one day');

-- =====================================================================  a change whose new day falls BEFORE the start day: that lesson stays (Wednesday -> Monday)
reset role; select set_config('request.jwt.claims', '', false);
select pg_temp.mkslot('S3', :'D', 2, '09:00', '10:00');
select pg_temp.mklesson('M1', t.id('S3'), pg_temp.nextwd(2, 8));
select pg_temp.mklesson('M2', t.id('S3'), pg_temp.nextwd(2, 8) + 7);
select pg_temp.nextwd(2, 8) as w3 \gset
select pg_temp.expect(:'T1', format('select tutor_slot_change(%L, %L, 0, ''09:00'', ''10:00'')', t.id('S3'), :'w3'), 'ok', 'Wednesday to Monday from that Wednesday') as r3 \gset
select t.ok((:'r3'::jsonb->>'lessons_moved')::int = 1, 'one moved: ' || :'r3');
select t.ok((select lesson_date = :'w3'::date and slot_id = t.id('S3') and changed_by_tutor_at is null from lessons where id = t.id('M1')), 'the lesson whose Monday would be before the start day stays on its Wednesday (nothing is lost)');
select t.ok((select lesson_date = :'w3'::date + 5 and slot_id <> t.id('S3') from lessons where id = t.id('M2')), 'the next one moves to the Monday of its week');

-- =====================================================================  stop (direct)
select pg_temp.mkslot('S4', :'E', 1, '15:00', '16:00');
select pg_temp.mklesson('P1', t.id('S4'), pg_temp.nextwd(1, 15));
select pg_temp.mklesson('P2', t.id('S4'), pg_temp.nextwd(1, 15) + 7);
select pg_temp.mklesson('P3', t.id('S4'), pg_temp.nextwd(1, 15) + 14);
update lessons set attendance = 'attended', status = 'done' where id = t.id('P2');
select pg_temp.nextwd(1, 15) as w4 \gset
select pg_temp.expect(:'T1', format('select tutor_slot_stop(%L, %L, ''Moving school'')', t.id('S4'), :'w4'), 'ok', 'a stop from 15+ days away is applied at once') as r4 \gset
select pg_temp.say(:'r4');
select t.ok((:'r4'::jsonb->>'stopped')::int = 1 and (:'r4'::jsonb->>'lessons_cancelled')::int = 2 and (:'r4'::jsonb->>'lessons_kept')::int = 1, 'two cancelled (P1, P3), one kept (P2 is marked): ' || :'r4');
select t.ok((select stopped_from = :'w4'::date from recurring_slots where id = t.id('S4')), 'the slot stops on that day');
select t.ok((select status = 'cancelled' and compensation = 0 and changed_by_tutor_what = 'cancelled' and changed_from_date = :'w4'::date from lessons where id = t.id('P1')), 'a cancelled lesson carries no charge (compensation 0) and the tutor-cancel flag');
select t.ok((select status = 'done' and attendance = 'attended' and changed_by_tutor_at is null from lessons where id = t.id('P2')), 'the marked lesson is untouched');
select pg_temp.expect(:'T1', format('select tutor_slot_stop(%L, %L)', t.id('S4'), :'w4'), 'ok', 'pressing stop twice is harmless') as r4b \gset
select t.ok((:'r4b'::jsonb->>'stopped')::int = 0, 'the second press stops nothing');
select t.ok(pg_temp.audits('tutor_slot_stop') = 1, 'and writes no second audit row');

-- =====================================================================  inside the notice: a REQUEST (inside_notice = request)
select pg_temp.settings(:'OWNER', '{"timetable_editing":"tutors_direct","tutors_edit":{"weekly_slots":true,"postpone":true,"cancel":true}}',
                        '{"tutor_edit":{"change_notice_days":7,"stop_notice_days":14,"inside_notice":"request"},"tutors":{"may_contact_parents":"off"}}');
reset role; select set_config('request.jwt.claims', '', false);
-- (n = 0: the window today..today+6 is always INSIDE the 7-day notice; n = 2 reached day 7+ on a Thursday or Friday and flipped the test)
select pg_temp.mkslot('S5', :'A', 4, '11:00', '12:00');
select pg_temp.mklesson('R1', t.id('S5'), pg_temp.nextwd(4, 0));
select pg_temp.mklesson('R2', t.id('S5'), pg_temp.nextwd(4, 0) + 7);
select pg_temp.nextwd(4, 0) as w5 \gset
select pg_temp.expect(:'T1', format('select tutor_slot_change(%L, %L, 0, ''11:00'', ''12:00'', ''Clash with school'')', t.id('S5'), :'w5'), 'ok', 'inside the notice with requests allowed: it is accepted as a request') as q1 \gset
select pg_temp.say(:'q1');
select t.ok((:'q1'::jsonb->>'requested')::boolean and (:'q1'::jsonb->>'in_notice')::boolean, 'the answer says it is a request, asked inside the notice: ' || :'q1');
select t.ok((select weekday = 4 and stopped_from is null from recurring_slots where id = t.id('S5')) and (select lesson_date = :'w5'::date from lessons where id = t.id('R1')), 'NOTHING changed yet');
select t.ok((select kind = 'slot_change' and status = 'pending' and (payload->>'in_notice')::boolean and slot_id = t.id('S5') from schedule_requests where id = (:'q1'::jsonb->>'request_id')::uuid), 'a pending request of the new kind was written, flagged inside the notice');
select pg_temp.expect(:'T1', format('select tutor_slot_change(%L, %L, 1, ''11:00'', ''12:00'')', t.id('S5'), :'w5'), 'ALREADY_PENDING', 'a second request about the same slot waits for the first');
select pg_temp.expect(:'T1', format('select tutor_slot_stop(%L, %L)', t.id('S5'), :'w5'), 'ALREADY_PENDING', 'and so does a stop request for the same slot');
select pg_temp.expect(:'T1', format('select tutor_slot_change(%L, %L, 0, ''11:00'', ''12:00'')', t.id('S5'), pg_temp.lday(-2)), 'BAD_DATE', 'a day that has passed is refused even as a request');
-- staff see it (the existing request screens)
select pg_temp.call(:'STAFF', format('select staff_schedule_requests(%L)', t.id('te'))) as sr \gset
select t.ok((select count(*) = 1 from jsonb_array_elements((:'sr'::jsonb)->'rows') r where r->>'kind' = 'slot_change' and r->>'from_date' = :'w5' and (r->>'weekday')::int = 0 and r->>'student_name' = 'Ann'), 'the staff list shows the request with its day, new weekday and the student');
select pg_temp.expect(:'STAFF', format('select staff_decide_request(%L, ''approve'')', (:'q1'::jsonb->>'request_id')), 'ok', 'staff approve it') as ap1 \gset
select t.ok((:'ap1'::jsonb->>'status') = 'approved', 'approved: ' || :'ap1');
select t.ok((select stopped_from = :'w5'::date from recurring_slots where id = t.id('S5')) and (select count(*) = 1 from recurring_slots where starts_on = :'w5'::date and weekday = 0 and student_id = :'A'::uuid and org_id = t.id('te') and created_by_tutor is null), 'after approval the slot is split on that day, though that is inside the notice');
select t.ok((select lesson_date >= :'w5'::date and extract(isodow from lesson_date) = 1 from lessons where id = t.id('R2')) and (select lesson_date = :'w5'::date from lessons where id = t.id('R1')) , 'R2 moved to Monday; R1 (whose Monday is before the day) stays');
select t.ok((select count(*) = 1 and bool_and((after->>'in_notice')::boolean) from audit_log where action = 'tutor_slot_change' and row_id = t.id('S5')::text), 'the approved change is audited like any other, flagged as asked inside the notice');
select pg_temp.expect(:'STAFF', format('select staff_decide_request(%L, ''approve'')', (:'q1'::jsonb->>'request_id')), 'ok', 'approving again is harmless') as ap2 \gset
select t.ok((:'ap2'::jsonb->>'already')::boolean, 'and applies nothing twice');
-- a stop request inside the notice, declined: nothing happens
reset role; select set_config('request.jwt.claims', '', false);
select pg_temp.mkslot('S6', :'D', 5, '13:00', '14:00');
select pg_temp.mklesson('Q1', t.id('S6'), pg_temp.nextwd(5, 3));
select pg_temp.nextwd(5, 3) as w6 \gset
select pg_temp.expect(:'T1', format('select tutor_slot_stop(%L, %L, ''Leaving'')', t.id('S6'), :'w6'), 'ok', 'a stop inside the 14 days: a request') as q2 \gset
select t.ok((:'q2'::jsonb->>'requested')::boolean, 'it is a request');
select pg_temp.expect(:'STAFF', format('select staff_decide_request(%L, ''decline'', ''We need that lesson'')', (:'q2'::jsonb->>'request_id')), 'ok', 'staff decline it') as dc \gset
select t.ok((select stopped_from is null from recurring_slots where id = t.id('S6')) and (select status = 'scheduled' from lessons where id = t.id('Q1')), 'a declined stop changes nothing');
select pg_temp.call(:'T1', 'select tutor_my_requests()') as mr \gset
select t.ok((select count(*) = 1 from jsonb_array_elements((:'mr'::jsonb)->'rows') r where r->>'kind' = 'slot_stop' and r->>'status' = 'declined' and r->>'decision_reason' = 'We need that lesson'), 'the tutor reads the answer and the reason');
-- a request that no longer works when approved: the lesson was marked meanwhile -> only the marked lesson is skipped (the rules re-run)
select pg_temp.expect(:'T1', format('select tutor_slot_stop(%L, %L, ''Leaving again'')', t.id('S6'), :'w6'), 'ok', 'asked again after the decline') as q3 \gset
reset role; select set_config('request.jwt.claims', '', false);
update lessons set attendance = 'attended', status = 'done' where id = t.id('Q1');
select pg_temp.expect(:'STAFF', format('select staff_decide_request(%L, ''approve'')', (:'q3'::jsonb->>'request_id')), 'ok', 'staff approve; the lesson was marked meanwhile') as ap3 \gset
select t.ok((select status = 'done' from lessons where id = t.id('Q1')) and (select stopped_from = :'w6'::date from recurring_slots where id = t.id('S6')), 'the slot stops, the marked lesson is still there and still marked');

-- a request whose day has passed by the time staff answer applies from today (the change is wanted; the day was only the tutor's best guess)
select pg_temp.settings(:'OWNER', '{"timetable_editing":"tutors_direct","tutors_edit":{"weekly_slots":true}}',
                        '{"tutor_edit":{"change_notice_days":7,"stop_notice_days":14,"inside_notice":"request"}}');
reset role; select set_config('request.jwt.claims', '', false);
select pg_temp.mkslot('S15', :'D', 1, '14:00', '15:00');
select pg_temp.expect(:'T1', format('select tutor_slot_change(%L, %L, 3, ''14:00'', ''15:00'')', t.id('S15'), pg_temp.lday(2)), 'ok', 'asked inside the notice') as q9 \gset
update schedule_requests set payload = jsonb_set(payload, '{from}', to_jsonb(pg_temp.lday(-1)::text)) where id = (:'q9'::jsonb->>'request_id')::uuid;
select pg_temp.expect(:'STAFF', format('select staff_decide_request(%L, ''approve'')', (:'q9'::jsonb->>'request_id')), 'ok', 'staff answer after the day has passed') as ap9 \gset
select t.ok((:'ap9'::jsonb->>'status') = 'approved' and (select stopped_from = pg_temp.lday(0) from recurring_slots where id = t.id('S15')), 'it applies from today, never to the past');

-- =====================================================================  a centre that always asks (tutors_propose): outside the notice too
select pg_temp.settings(:'OWNER', '{"timetable_editing":"tutors_propose","tutors_edit":{"weekly_slots":true}}',
                        '{"tutor_edit":{"change_notice_days":7,"stop_notice_days":14,"inside_notice":"refuse"}}');
reset role; select set_config('request.jwt.claims', '', false);
select pg_temp.mkslot('S7', :'A', 1, '08:00', '09:00');
select pg_temp.mklesson('X1', t.id('S7'), pg_temp.nextwd(1, 20));
select pg_temp.nextwd(1, 20) as w7 \gset
select pg_temp.expect(:'T1', format('select tutor_slot_change(%L, %L, 2, ''08:00'', ''09:00'')', t.id('S7'), :'w7'), 'ok', 'tutors_propose: a change outside the notice is a request') as q4 \gset
select t.ok((:'q4'::jsonb->>'requested')::boolean and not (:'q4'::jsonb->>'in_notice')::boolean and (select weekday = 1 from recurring_slots where id = t.id('S7')), 'a request, not inside the notice, nothing changed');
select pg_temp.expect(:'T1', format('select tutor_slot_change(%L, %L, 3, ''08:00'', ''09:00'')', t.id('S7'), pg_temp.lday(2)), 'NOTICE', 'tutors_propose with inside_notice = refuse: inside the notice is refused, not requested');
select pg_temp.expect(:'STAFF', format('select staff_decide_request(%L, ''approve'')', (:'q4'::jsonb->>'request_id')), 'ok', 'staff approve') as ap4 \gset
select t.ok((select count(*) = 1 from recurring_slots where starts_on = :'w7'::date and weekday = 2 and org_id = t.id('te')), 'applied on approval');

-- =====================================================================  the other rules still hold (tutors_direct, requests allowed)
select pg_temp.settings(:'OWNER', '{"timetable_editing":"tutors_direct","tutors_edit":{"weekly_slots":true},"max_changes_per_month":0}',
                        '{"tutor_edit":{"change_notice_days":0,"stop_notice_days":0,"inside_notice":"request"}}');
reset role; select set_config('request.jwt.claims', '', false);
select pg_temp.mkslot('S8', :'E', 2, '17:00', '18:00');                                     -- Eli's Wednesday slot, the one under test
select pg_temp.mkslot('S9', :'D', 2, '18:00', '19:00');                                     -- the tutor's own other slot, same weekday, right after
select pg_temp.mkslot('S10', :'D', 3, '17:00', '18:00');                                    -- the tutor's Thursday slot
select pg_temp.mklesson('Y1', t.id('S8'), pg_temp.nextwd(2, 10));
select pg_temp.nextwd(2, 10) as w8 \gset
select pg_temp.expect(:'T1', format('select tutor_slot_change(%L, %L, 2, ''17:00'', ''18:00'')', t.id('S8'), :'w8'), 'NO_CHANGE', 'the same day and time is no change');
select pg_temp.expect(:'T1', format('select tutor_slot_change(%L, %L, 2, ''17:30'', ''17:00'')', t.id('S8'), :'w8'), 'BAD_TIME', 'ends before it starts');
select pg_temp.expect(:'T1', format('select tutor_slot_change(%L, %L, 2, ''17:00'', ''17:10'')', t.id('S8'), :'w8'), 'BAD_TIME', 'shorter than 15 minutes');
select pg_temp.expect(:'T1', format('select tutor_slot_change(%L, %L, 2, ''08:00'', ''17:00'')', t.id('S8'), :'w8'), 'BAD_TIME', 'longer than 8 hours');
select pg_temp.expect(:'T1', format('select tutor_slot_change(%L, %L, 7, ''17:00'', ''18:00'')', t.id('S8'), :'w8'), 'BAD_SLOT', 'no such weekday');
select pg_temp.expect(:'T1', format('select tutor_slot_change(%L, %L, 2, ''18:30'', ''19:30'')', t.id('S8'), :'w8'), 'TUTOR_CLASH', 'the tutor already teaches someone else at that time every week');
select pg_temp.expect(:'T1', format('select tutor_slot_change(%L, %L, 2, ''17:00'', ''18:30'', %L)', t.id('S8'), :'w8', repeat('x', 301)), 'TOO_LONG', 'a reason over 300 characters');
-- a holiday on the new day refuses the whole change and changes nothing
reset role; select set_config('request.jwt.claims', '', false);
insert into holidays(org_id, name, starts_on, ends_on) values (t.id('te'), 'Test Holiday', :'w8'::date + 1, :'w8'::date + 1);
select pg_temp.expect(:'T1', format('select tutor_slot_change(%L, %L, 3, ''15:00'', ''16:00'')', t.id('S8'), :'w8'), 'HOLIDAY', 'a move onto a holiday refuses the change');
select t.ok((select weekday = 2 and stopped_from is null from recurring_slots where id = t.id('S8')) and (select lesson_date = :'w8'::date and changed_by_tutor_at is null from lessons where id = t.id('Y1'))
            and not exists (select 1 from recurring_slots where org_id = t.id('te') and starts_on = :'w8'::date and student_id = :'E'::uuid and weekday = 3), 'and nothing was half-done (no new slot, no moved lesson)');
delete from holidays where org_id = t.id('te') and name = 'Test Holiday';
-- a one-off lesson of the tutor's own on the new day and time refuses the change
insert into lessons(tutor_id, org_id, student_id, lesson_date, start_time, end_time, subject, rate, amount, status, taught_by, one_off)
  values (:'OWNER', t.id('te'), :'D', :'w8'::date + 1, '20:00', '21:00', 'Maths', 40, 40, 'scheduled', t.id('m1'), true);
select pg_temp.expect(:'T1', format('select tutor_slot_change(%L, %L, 3, ''20:00'', ''21:00'')', t.id('S8'), :'w8'), 'CLASH', 'a move onto a lesson the tutor already teaches refuses the change');
select t.ok((select weekday = 2 and stopped_from is null from recurring_slots where id = t.id('S8')), 'and nothing changed');
-- the student has a lesson of their own at the new time (another tutor's)
insert into lessons(tutor_id, org_id, student_id, lesson_date, start_time, end_time, subject, rate, amount, status, taught_by, one_off)
  values (:'OWNER', t.id('te'), :'E', :'w8'::date + 2, '19:00', '20:00', 'Maths', 40, 40, 'scheduled', t.id('m2'), true);
select pg_temp.expect(:'T1', format('select tutor_slot_change(%L, %L, 4, ''19:00'', ''19:30'')', t.id('S8'), :'w8'), 'ALREADY_THERE', 'the student already has a lesson at the new time (with someone else)');
-- the student's own other weekly slot
select pg_temp.mkslot('S11', :'E', 6, '10:00', '11:00', t.id('m2')::text);
select pg_temp.expect(:'T1', format('select tutor_slot_change(%L, %L, 6, ''10:30'', ''11:30'')', t.id('S8'), :'w8'), 'SLOT_CLASH', 'the student already has a weekly lesson at that time (another tutor''s slot)');
-- an ended student
reset role; select set_config('request.jwt.claims', '', false);
update students set end_date = :'w8'::date - 1 where id = :'E';
select pg_temp.expect(:'T1', format('select tutor_slot_change(%L, %L, 4, ''17:00'', ''18:00'')', t.id('S8'), :'w8'), 'STUDENT_ENDED', 'a student whose lessons end before the day');
update students set end_date = null where id = :'E';

-- =====================================================================  the monthly limit counts a slot change and a stop
select public.tutor_changes_used(t.id('te'), :'T1'::uuid, (select name from tz)) as used0 \gset
select pg_temp.settings(:'OWNER', format('{"timetable_editing":"tutors_direct","tutors_edit":{"weekly_slots":true},"max_changes_per_month":%s}', :used0 + 2)::jsonb,
                        '{"tutor_edit":{"change_notice_days":0,"stop_notice_days":0,"inside_notice":"request"}}');
select pg_temp.expect(:'T1', format('select tutor_slot_change(%L, %L, 4, ''17:00'', ''18:00'')', t.id('S8'), :'w8'), 'ok', 'change 1 of 2 left this month');
select pg_temp.expect(:'T1', format('select tutor_slot_stop(%L, %L)', t.id('S10'), pg_temp.lday(1)), 'ok', 'stop 2 of 2');
select pg_temp.expect(:'T1', format('select tutor_slot_change(%L, %L, 1, ''18:00'', ''19:00'')', t.id('S9'), pg_temp.lday(1)), 'LIMIT', 'the third is over the monthly limit');
select pg_temp.expect(:'T1', format('select tutor_slot_stop(%L, %L)', t.id('S9'), pg_temp.lday(1)), 'LIMIT', 'a stop too');
select pg_temp.call(:'T1', format('select tutor_my_schedule(%L, %L)', pg_temp.lday(0), pg_temp.lday(20))) as sch \gset
select t.ok((select (o->>'changes_left')::int = 0 from jsonb_array_elements((:'sch'::jsonb)->'orgs') o where o->>'org_id' = t.id('te')::text), 'the screen says no changes are left this month');

-- =====================================================================  the older names follow the same rules
select pg_temp.settings(:'OWNER', '{"timetable_editing":"tutors_direct","tutors_edit":{"weekly_slots":true},"max_changes_per_month":0}',
                        '{"tutor_edit":{"change_notice_days":7,"stop_notice_days":14,"inside_notice":"refuse"}}');
reset role; select set_config('request.jwt.claims', '', false);
select pg_temp.mkslot('S12', :'A', 2, '07:00', '08:00');
select pg_temp.mkslot('S13', :'D', 2, '07:00', '08:00');
select pg_temp.expect(:'T1', format('select tutor_save_slot(%L, null, 3, ''07:00'', ''08:00'')', t.id('S12')), 'ok', 'tutor_save_slot on an existing slot goes through the same rules') as o1 \gset
select t.ok((:'o1'::jsonb->>'from')::date = pg_temp.lday(7) and (select stopped_from = pg_temp.lday(7) from recurring_slots where id = t.id('S12')), 'from the earliest day the notice allows (today + 7)');
select pg_temp.expect(:'T1', format('select tutor_stop_slot(%L)', t.id('S13')), 'ok', 'tutor_stop_slot too') as o2 \gset
select t.ok((:'o2'::jsonb->>'stop_from')::date = pg_temp.lday(14), 'from today + 14');
select pg_temp.expect(:'T1', format('select tutor_save_slot(null, %L, 6, ''20:00'', ''21:00'')', :'A'), 'ok', 'adding a NEW weekly slot is unchanged') as o3 \gset
select t.ok((:'o3'::jsonb->>'added')::boolean, 'it adds a slot');

-- =====================================================================  what the tutor reads
select pg_temp.settings(:'OWNER', '{"timetable_editing":"tutors_direct","tutors_edit":{"weekly_slots":true}}',
                        '{"tutor_edit":{"change_notice_days":5,"stop_notice_days":9,"inside_notice":"request"},"tutors":{"may_contact_parents":"tap_to_contact"}}');
select pg_temp.call(:'T1', format('select tutor_my_schedule(%L, %L)', pg_temp.lday(0), pg_temp.lday(60))) as sch2 \gset
select t.ok((select (o->>'change_notice_days')::int = 5 and (o->>'stop_notice_days')::int = 9 and o->>'inside_notice' = 'request' and o->>'may_contact_parents' = 'tap_to_contact'
               from jsonb_array_elements((:'sch2'::jsonb)->'orgs') o where o->>'org_id' = t.id('te')::text), 'tutor_my_schedule tells the screen the notice rules and the contact setting');
select pg_temp.call(:'T1', 'select jsonb_agg(to_jsonb(s)) from tutor_my_slots() s') as slots \gset
select t.ok((select count(*) > 0 from jsonb_array_elements((:'slots'::jsonb)) s where s->>'starts_on' is not null), 'tutor_my_slots shows the day a new slot starts');
select t.ok((select count(*) > 0 from jsonb_array_elements((:'slots'::jsonb)) s where s->>'stopped_from' is not null), 'and the day an old one stops');
select t.ok((select bool_and((s->>'change_notice_days')::int = 5 and (s->>'stop_notice_days')::int = 9 and s->>'inside_notice' = 'request') from jsonb_array_elements((:'slots'::jsonb)) s), 'with the notice rules');
select t.ok(exists (select 1 from jsonb_array_elements((:'slots'::jsonb)) s where s->>'slot_id' = t.id('S4')::text), 'a slot with a stop day still to come is listed (with that day)');
reset role; select set_config('request.jwt.claims', '', false);
update recurring_slots set stopped_from = pg_temp.lday(0), active = false where id = t.id('S4');
select pg_temp.call(:'T1', 'select jsonb_agg(to_jsonb(s)) from tutor_my_slots() s') as slots2 \gset
select t.ok(not exists (select 1 from jsonb_array_elements((:'slots2'::jsonb)) s where s->>'slot_id' = t.id('S4')::text), 'a slot whose stop day has come is left out');

-- ---------------------------------------------------------------------  the parent's number
-- lessons for A (assigned to tutor one, number 91110001), C (not assigned to anyone, number 91110003), E (assigned, no number)
reset role; select set_config('request.jwt.claims', '', false);
delete from lessons where org_id = t.id('te') and lesson_date between pg_temp.lday(0) and pg_temp.lday(60) and student_id in (:'A', :'C', :'E');
insert into lessons(tutor_id, org_id, student_id, lesson_date, start_time, end_time, subject, rate, amount, status, taught_by) values
  (:'OWNER', t.id('te'), :'A', pg_temp.lday(12), '09:00', '10:00', 'Maths', 40, 40, 'scheduled', t.id('m1')),
  (:'OWNER', t.id('te'), :'C', pg_temp.lday(12), '11:00', '12:00', 'Maths', 40, 40, 'scheduled', t.id('m1')),      -- covering a student not assigned to me
  (:'OWNER', t.id('te'), :'E', pg_temp.lday(12), '13:00', '14:00', 'Maths', 40, 40, 'scheduled', t.id('m1'));
create function pg_temp.contact(p_see boolean, p_tap text, p_student text) returns text language plpgsql as $$
declare r text;
begin
  perform pg_temp.settings('00000000-0000-0000-0000-000000b60001',
          format('{"timetable_editing":"tutors_direct","tutors_edit":{"weekly_slots":true},"tutors_see_parent_contact":%s}', p_see::text)::jsonb,
          format('{"tutors":{"may_contact_parents":"%s"}}', p_tap)::jsonb);
  r := pg_temp.call('00000000-0000-0000-0000-000000b60004', format('select (select jsonb_build_object(''c'', l->>''parent_contact'', ''tap'', l->''parent_contact_tap'') from jsonb_array_elements((tutor_my_schedule(%L, %L))->''lessons'') l where l->>''student_id'' = %L limit 1)::text',
                                                                  pg_temp.lday(10), pg_temp.lday(14), p_student));
  return r;
end $$;
create function pg_temp.contact2(p_see boolean, p_tap text, p_student text) returns text language plpgsql as $$
begin
  perform pg_temp.settings('00000000-0000-0000-0000-000000b60001',
          format('{"timetable_editing":"tutors_direct","tutors_edit":{"weekly_slots":true},"tutors_see_parent_contact":%s}', p_see::text)::jsonb,
          format('{"tutors":{"may_contact_parents":"%s"}}', p_tap)::jsonb);
  return pg_temp.call('00000000-0000-0000-0000-000000b60004', format('select (select jsonb_build_object(''c'', parent_contact, ''tap'', parent_contact_tap)::text from tutor_my_lessons(%L, %L) where student_id = %L limit 1)',
                                                                      pg_temp.lday(10), pg_temp.lday(14), p_student));
end $$;
-- off + switch off = no number (today's behaviour)
select t.ok(pg_temp.contact(false, 'off', :'A')::jsonb = '{"c": null, "tap": false}'::jsonb, 'schedule: switch off, tap off: no number');
select t.ok(pg_temp.contact2(false, 'off', :'A')::jsonb = '{"c": null, "tap": false}'::jsonb, 'my lessons: switch off, tap off: no number');
-- the older switch alone = the number, no tap links (today's behaviour), assigned or not
select t.ok(pg_temp.contact(true, 'off', :'A')::jsonb = '{"c": "91110001", "tap": false}'::jsonb, 'schedule: old switch on, tap off: the number, no tap links (as before)');
select t.ok(pg_temp.contact(true, 'off', :'C')::jsonb = '{"c": "91110003", "tap": false}'::jsonb, 'schedule: old switch on: the number even for a lesson I cover (as before)');
select t.ok(pg_temp.contact2(true, 'off', :'A')::jsonb = '{"c": "91110001", "tap": false}'::jsonb and pg_temp.contact2(true, 'off', :'C')::jsonb = '{"c": "91110003", "tap": false}'::jsonb, 'my lessons: the same as before');
-- tap_to_contact: own assigned students only
select t.ok(pg_temp.contact(false, 'tap_to_contact', :'A')::jsonb = '{"c": "91110001", "tap": true}'::jsonb, 'schedule: tap_to_contact shows the number and the tap flag for my own assigned student, even with the old switch off');
select t.ok(pg_temp.contact(false, 'tap_to_contact', :'C')::jsonb = '{"c": null, "tap": false}'::jsonb, 'schedule: tap_to_contact shows NOTHING for a student who is not assigned to me');
select t.ok(pg_temp.contact(false, 'tap_to_contact', :'E')::jsonb = '{"c": null, "tap": false}'::jsonb, 'schedule: an assigned student with no number: nothing, no tap');
select t.ok(pg_temp.contact(true, 'tap_to_contact', :'A')::jsonb = '{"c": "91110001", "tap": true}'::jsonb, 'schedule: both on: the number and the tap flag');
select t.ok(pg_temp.contact(true, 'tap_to_contact', :'C')::jsonb = '{"c": "91110003", "tap": false}'::jsonb, 'schedule: old switch on + tap on, not assigned: the number as before, but no tap links');
select t.ok(pg_temp.contact2(false, 'tap_to_contact', :'A')::jsonb = '{"c": "91110001", "tap": true}'::jsonb and pg_temp.contact2(false, 'tap_to_contact', :'C')::jsonb = '{"c": null, "tap": false}'::jsonb
        and pg_temp.contact2(true, 'tap_to_contact', :'C')::jsonb = '{"c": "91110003", "tap": false}'::jsonb and pg_temp.contact2(false, 'tap_to_contact', :'E')::jsonb = '{"c": null, "tap": false}'::jsonb, 'my lessons: the same matrix');
-- another tutor never gets it: tutor two has no lessons of A or C; a parent has no function at all
select t.ok(pg_temp.call(:'T2', format('select count(*) from jsonb_array_elements((tutor_my_schedule(%L, %L))->''lessons'') l where l->>''parent_contact'' is not null and l->>''student_id'' <> %L', pg_temp.lday(0), pg_temp.lday(40), :'B'))::int = 0
        and pg_temp.call(:'T2', format('select count(*) from tutor_my_lessons(%L, %L) where parent_contact is not null and student_id <> %L', pg_temp.lday(0), pg_temp.lday(40), :'B'))::int = 0, 'another tutor gets a number only for their own assigned student (Ben), never for Eli whose lesson they cover');
select pg_temp.expect(:'PARENT', format('select tutor_my_schedule(%L, %L)', pg_temp.lday(10), pg_temp.lday(14)), 'NOT_FOUND', 'a parent can''t call it');

-- =====================================================================  no money, no table access, no browser access to the workers
select pg_temp.settings(:'OWNER', '{"timetable_editing":"tutors_direct","tutors_edit":{"weekly_slots":true},"max_changes_per_month":0}',
                        '{"tutor_edit":{"change_notice_days":0,"stop_notice_days":0,"inside_notice":"request"}}');
reset role; select set_config('request.jwt.claims', '', false);
select pg_temp.mkslot('S14', :'A', 0, '06:00', '07:00');
select pg_temp.mklesson('Z1', t.id('S14'), pg_temp.nextwd(0, 3));
select pg_temp.expect(:'T1', format('select tutor_slot_change(%L, %L, 1, ''06:00'', ''07:30'', ''Test'')', t.id('S14'), pg_temp.nextwd(0, 3)), 'ok', 'a change with a longer length') as z1 \gset
select pg_temp.say(:'z1');
select pg_temp.expect(:'T1', format('select tutor_slot_stop(%L, %L)', t.id('S14'), pg_temp.nextwd(0, 3) + 30), 'ok', 'a stop') as z2 \gset
select pg_temp.say(:'z2');
select pg_temp.say(pg_temp.call(:'T1', format('select tutor_my_schedule(%L, %L)', pg_temp.lday(0), pg_temp.lday(40))));
select pg_temp.say(pg_temp.call(:'T1', 'select jsonb_agg(to_jsonb(s)) from tutor_my_slots() s'));
select pg_temp.say(pg_temp.call(:'T1', 'select tutor_my_requests()'));
select t.ok(not exists (select 1 from pg_temp.said s, lateral pg_temp.keys(s.txt::jsonb) k where k ~* '(^|_)(rate|price|amount|paid|compens[a-z]*|charge|fee|cents|cost|balance|invoice)(_|$)'), 'no money key in anything a tutor received from the new or changed functions');
select t.ok((select count(*) >= 6 from pg_temp.said), 'and there were answers to check (' || (select count(*) from pg_temp.said) || ')');
select t.ok(not exists (select 1 from audit_log a, lateral pg_temp.keys(coalesce(a.after, '{}'::jsonb) || coalesce(a.before, '{}'::jsonb)) k
                          where a.action in ('tutor_slot_change', 'tutor_slot_stop') and k ~* '(^|_)(rate|price|amount|paid|compens[a-z]*|charge|fee|cents|cost)(_|$)'), 'the audit rows hold no money');
select t.ok(not has_function_privilege('authenticated', 'tutor_slot_change_do(uuid,date,int,time,time,text,boolean)', 'execute') and not has_function_privilege('authenticated', 'tutor_slot_stop_do(uuid,date,text,boolean)', 'execute')
        and not has_function_privilege('authenticated', 'tutor_slot_ctx(uuid,date,boolean,boolean)', 'execute') and not has_function_privilege('authenticated', 'tutor_edit_rules(uuid,date)', 'execute')
        and not has_function_privilege('anon', 'tutor_slot_change_do(uuid,date,int,time,time,text,boolean)', 'execute') and not has_function_privilege('anon', 'tutor_edit_rules(uuid,date)', 'execute'), 'the workers and helpers can''t be called from a browser');
select t.ok(has_function_privilege('authenticated', 'tutor_slot_change(uuid,date,int,time,time,text)', 'execute') and has_function_privilege('authenticated', 'tutor_slot_stop(uuid,date,text)', 'execute')
        and not has_function_privilege('anon', 'tutor_slot_change(uuid,date,int,time,time,text)', 'execute') and not has_function_privilege('anon', 'tutor_slot_stop(uuid,date,text)', 'execute')
        and has_function_privilege('authenticated', 'tutor_my_lessons(date,date)', 'execute') and not has_function_privilege('anon', 'tutor_my_lessons(date,date)', 'execute')
        and has_function_privilege('authenticated', 'tutor_my_slots()', 'execute') and not has_function_privilege('anon', 'tutor_my_slots()', 'execute'), 'signed-in users may call the tutor functions, anonymous may not');
select t.ok((select count(*) = 6 and bool_and(p.prosecdef and p.proconfig::text like '%search_path=public%') from pg_proc p where p.pronamespace = 'public'::regnamespace
              and p.proname in ('tutor_slot_change', 'tutor_slot_stop', 'tutor_slot_change_do', 'tutor_slot_stop_do', 'tutor_slot_ctx', 'tutor_edit_rules')), 'the new functions are SECURITY DEFINER with a pinned search_path');
select t.ok((select count(*) = 0 from pg_proc p where p.pronamespace = 'public'::regnamespace and p.proname in ('tutor_slot_change', 'tutor_slot_stop') and pg_get_functiondef(p.oid) ~* '\m(rate|price|amount|paid|compensation|fee|cents|invoice)\M'),
            'the two public functions mention no money at all');
-- a tutor has no table access: the slots and lessons tables show nothing
set role authenticated; select t.as(:'T1');
select t.ok((select count(*) from recurring_slots) = 0 and (select count(*) from lessons) = 0, 'a tutor still has no table access');
reset role; select set_config('request.jwt.claims', '', false);
-- the request kinds are the only ones the check allows
select t.ok((select count(*) = 1 from pg_constraint where conrelid = 'public.schedule_requests'::regclass and conname = 'schedule_requests_kind_check' and pg_get_constraintdef(oid) like '%slot_change%' and pg_get_constraintdef(oid) like '%slot_stop%'), 'the request table accepts the two new kinds');
-- no solo organisation was touched
select t.ok((select count(*) = 0 from schedule_requests r join organisations o on o.id = r.org_id where o.kind <> 'centre'), 'no request exists for a solo organisation');
