-- T24c.5 tests (db/migration_leave_centre.sql): a tutor leaves a centre. Runs after the migration in the same throwaway database (reuses the t.* helpers). Made-up people only.
-- Covers: who may end / ask, the last day and notice setting (every value), the pay rule (every value), unassigned lessons (never deleted, never cancelled, money untouched),
-- the flip to 'ended' and zero access afterwards, two-centre and solo-account safety, coming back (same membership), the 12-month "my past pay", audit masking, undo.
\set ON_ERROR_STOP on
set client_min_messages = notice;
grant usage on schema t to anon; grant select on t.ids to anon; grant execute on all functions in schema t to anon;

\set own  '00000000-0000-0000-0000-0a24c500ee01'
\set stf  '00000000-0000-0000-0000-0a24c500ee02'
\set stx  '00000000-0000-0000-0000-0a24c500ee03'
\set tu1  '00000000-0000-0000-0000-0a24c500ee11'
\set tu2  '00000000-0000-0000-0000-0a24c500ee12'
\set tub  '00000000-0000-0000-0000-0a24c500ee13'
\set own2 '00000000-0000-0000-0000-0a24c500ee21'
\set str  '00000000-0000-0000-0000-0a24c500ee31'
insert into auth.users(id, email) values (:'own', 'lv.owner@centre.test'), (:'stf', 'lv.staff@centre.test'), (:'stx', 'lv.staffx@centre.test'), (:'tu1', 'lv.tutor1@centre.test'),
  (:'tu2', 'lv.tutor2@centre.test'), (:'tub', 'lv.both@centre.test'), (:'own2', 'lv.owner2@centre.test'), (:'str', 'lv.stranger@centre.test');

create temp table td as select (now() at time zone 'Asia/Singapore')::date as today;
grant select on td to authenticated, anon;
create function pg_temp.d(n int) returns date language sql as $$ select (select today from td) + n $$;
create function pg_temp.base(p_tp jsonb, p_tutors jsonb) returns jsonb language sql as $$
  select jsonb_set(t.centre_settings(), '{profile,gst_registered}', 'false') || jsonb_build_object(
    'tutor_pay', jsonb_build_object('mode', 'full', 'payable_when', 'taught', 'rate_model', 'per_lesson', 'cancelled_lessons', 'pay_if_charged', 'adjustments', true,
                 'cycle', jsonb_build_object('cutoff_day', 31, 'pay_day', 7)) || p_tp) || case when p_tutors is null then '{}'::jsonb else jsonb_build_object('tutors', p_tutors) end $$;
create function pg_temp.cfg(p_org uuid, p_tp jsonb, p_tutors jsonb) returns void language plpgsql as $$
begin
  insert into org_settings(org_id, version, schema_version, effective_from, settings)
  values (p_org, (select coalesce(max(version), 0) + 1 from org_settings where org_id = p_org), 1, '2000-01-01', pg_temp.base(p_tp, p_tutors));
  insert into org_settings(org_id, version, schema_version, effective_from, settings)
  values (p_org, (select coalesce(max(version), 0) + 1 from org_settings where org_id = p_org), 1, (select today from td), pg_temp.base(p_tp, p_tutors));
end $$;
-- run a statement as a user; returns jsonb (the function's result, or the rows as an array)
create function pg_temp.call(p_user text, p_sql text) returns jsonb language plpgsql as $$
declare r jsonb;
begin
  perform set_config('request.jwt.claims', json_build_object('sub', p_user, 'role', 'authenticated')::text, false);
  perform set_config('role', 'authenticated', true);
  execute 'select to_jsonb(q.v) from (' || p_sql || ') as q(v)' into r;
  perform set_config('role', 'postgres', true);
  return r;
exception when others then perform set_config('role', 'postgres', true); raise;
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
create function pg_temp.rows(p_user text, p_fn text) returns jsonb language sql as $$
  select pg_temp.call(p_user, format('select coalesce(jsonb_agg(to_jsonb(x)), %L::jsonb) from %s x', '[]', p_fn)) $$;
create function pg_temp.n(p_sql text) returns bigint language plpgsql as $$ declare r bigint; begin execute p_sql into r; return r; end $$;
create function pg_temp.settle(p_ok boolean, p_msg text) returns void language sql as $$ select t.ok(p_ok, p_msg) $$;
grant execute on all functions in schema pg_temp to public;

-- ===================================================================== the centres and their people
set role authenticated; select t.as(:'own');
select t.put('C', org_create_centre('Leave Centre', pg_temp.base('{}', null)));
select t.as(:'own2');
select t.put('D', org_create_centre('Other Centre', pg_temp.base('{}', null)));
reset role; select set_config('request.jwt.claims', '', false);
insert into memberships(org_id, user_id, display_name, role, permissions, status, employment_type, invited_email) values
  (t.id('C'), :'stf', 'People Pat',  'staff', array['manage_tutors', 'manage_timetable', 'run_tutor_pay'], 'active', null, null),
  (t.id('C'), :'stx', 'Timetable Tim', 'staff', array['manage_timetable'], 'active', null, null),
  (t.id('C'), :'tu1', 'Tutor One',   'tutor', '{}', 'active', 'employee', 'lv.tutor1@centre.test'),
  (t.id('C'), :'tu2', 'Tutor Two',   'tutor', '{}', 'active', 'freelancer', 'lv.tutor2@centre.test'),
  (t.id('C'), :'tub', 'Tutor Both',  'tutor', '{}', 'active', 'employee', 'lv.both@centre.test'),
  (t.id('D'), :'tub', 'Tutor Both',  'tutor', '{}', 'active', 'employee', 'lv.both@centre.test');
select t.put('m1', (select id from memberships where org_id = t.id('C') and user_id = :'tu1'));
select t.put('m2', (select id from memberships where org_id = t.id('C') and user_id = :'tu2'));
select t.put('mb', (select id from memberships where org_id = t.id('C') and user_id = :'tub'));
select t.put('mbd', (select id from memberships where org_id = t.id('D') and user_id = :'tub'));
select t.put('mstf', (select id from memberships where org_id = t.id('C') and user_id = :'stf'));
select pg_temp.cfg(t.id('C'), '{}', null);
select pg_temp.cfg(t.id('D'), '{}', null);
-- the tutor-both person also has a solo organisation with a student of their own (must never be touched)
select t.put('solo_b', org_personal(:'tub'));
insert into students(id, tutor_id, org_id, name) values (gen_random_uuid(), :'tub', t.id('solo_b'), 'Solo Kid');

-- students, an assigned-tutor link, a weekly slot, and lessons
create temp table stu (k text primary key, id uuid);
insert into stu select 's' || g, gen_random_uuid() from generate_series(1, 6) g;
grant select on stu to authenticated;
insert into students(id, tutor_id, org_id, name) select id, :'own', t.id('C'), 'Pupil ' || k from stu;
insert into students(id, tutor_id, org_id, name) values (gen_random_uuid(), :'own2', t.id('D'), 'Pupil D');
insert into student_tutors(org_id, student_id, membership_id) values (t.id('C'), (select id from stu where k = 's1'), t.id('m1')), (t.id('C'), (select id from stu where k = 's2'), t.id('m1'));
insert into recurring_slots(tutor_id, org_id, student_id, weekday, start_time, end_time, subject, rate, level, split, taught_by)
  values (:'own', t.id('C'), (select id from stu where k = 's1'), 2, '16:00', '17:00', 'Math', 50, 'P5', 1, t.id('m1')),
         (:'own', t.id('C'), (select id from stu where k = 's2'), 3, '16:00', '17:00', 'Math', 50, 'P5', 1, t.id('m2'));
create function pg_temp.les(p_label text, p_stu text, p_off int, p_mem text, p_status text default 'scheduled', p_att text default null) returns uuid language plpgsql as $$
declare i uuid := gen_random_uuid();
begin
  insert into lessons(id, tutor_id, org_id, student_id, lesson_date, start_time, end_time, rate, amount, status, attendance, taught_by, subject, paid)
  values (i, '00000000-0000-0000-0000-0a24c500ee01', t.id('C'), (select id from stu where k = p_stu), pg_temp.d(p_off), '16:00', '17:00', 50, 50, p_status, p_att, t.id(p_mem), 'Math', false);
  perform t.put(p_label, i); return i;
end $$;
grant execute on all functions in schema pg_temp to public;
select pg_temp.les('past1', 's1', -10, 'm1', 'done', 'attended');         -- history: marked, pay released
select pg_temp.les('past2', 's2', -3, 'm1');                              -- past, never marked
select pg_temp.les('today1', 's1', 0, 'm1');
select pg_temp.les('f5', 's1', 5, 'm1');                                  -- before the last day we use (day 10)
select pg_temp.les('f12', 's1', 12, 'm1');                                -- after it
select pg_temp.les('f20', 's2', 20, 'm1');
select pg_temp.les('f15c', 's2', 15, 'm1', 'cancelled');                  -- already cancelled: left alone
select pg_temp.les('f13o', 's1', 13, 'm2');                               -- someone else's lesson
select pg_temp.les('b1', 's3', 12, 'mb'); select pg_temp.les('b1past', 's3', -5, 'mb', 'done', 'attended');
insert into lessons(id, tutor_id, org_id, student_id, lesson_date, start_time, end_time, rate, amount, status, taught_by, subject, paid)
  values (gen_random_uuid(), :'own2', t.id('D'), (select id from students where org_id = t.id('D') limit 1), pg_temp.d(12), '16:00', '17:00', 50, 50, 'scheduled', t.id('mbd'), 'Math', false);
-- a rate for Tutor One (so past1 is pay owed), none for Tutor Two (nothing to settle)
select pg_temp.call(:'own', format('select centre_tutor_rate_set(%L, %L, null, null, ''per_lesson'', 2000, null, %L, ''Test rate'')', t.id('C'), t.id('m1'), pg_temp.d(-60)));

-- a hash of every money field in the centre: it must not move through any leave step
create function pg_temp.money() returns text language sql as $$
  select md5(coalesce((select string_agg(l.id::text || l.rate::text || l.amount::text || l.paid::text || l.status || coalesce(l.compensation::text, '') || coalesce(l.attendance, ''), ',' order by l.id)
                         from lessons l where l.org_id = (select v from t.ids where k = 'C')), '') ||
             coalesce((select string_agg(x::text, ',') from (select id, method, amount_cents, percent_bp, effective_from from tutor_pay_rates where org_id = (select v from t.ids where k = 'C') order by id) x), '') ||
             coalesce((select string_agg(x::text, ',') from (select id from tutor_pay_payments where org_id = (select v from t.ids where k = 'C') order by id) x), '') ||
             coalesce((select string_agg(x::text, ',') from (select id, total_cents, status from centre_invoices where org_id = (select v from t.ids where k = 'C') order by id) x), '')) $$;
grant execute on all functions in schema pg_temp to public;
select set_config('td.money0', pg_temp.money(), false);

-- ===================================================================== who may ask what
select pg_temp.refused(:'tu1', format('select staff_leave_preview(%L, %L, %L)', t.id('C'), t.id('m1'), pg_temp.d(10)), 'NOT_FOUND', 'a tutor can''t preview an end');
select pg_temp.refused(:'tu1', format('select staff_leave_start(%L, %L, %L, ''x'')', t.id('C'), t.id('m1'), pg_temp.d(10)), 'NOT_FOUND', 'a tutor can''t end a membership, not even their own');
select pg_temp.refused(:'str', format('select staff_leave_preview(%L, %L, %L)', t.id('C'), t.id('m1'), pg_temp.d(10)), 'NOT_FOUND', 'a stranger can''t');
select pg_temp.refused(:'own2', format('select staff_leave_preview(%L, %L, %L)', t.id('C'), t.id('m1'), pg_temp.d(10)), 'NOT_FOUND', 'another centre''s owner can''t');
select pg_temp.refused(:'stx', format('select staff_leave_preview(%L, %L, %L)', t.id('C'), t.id('m1'), pg_temp.d(10)), 'NOT_ALLOWED', 'staff without Manage tutors are refused');
select pg_temp.refused(:'stx', format('select staff_leave_start(%L, %L, %L, ''x'')', t.id('C'), t.id('m1'), pg_temp.d(10)), 'NOT_ALLOWED', 'staff without Manage tutors can''t end');
select pg_temp.refused('', format('select staff_leave_preview(%L, %L, %L)', t.id('C'), t.id('m1'), pg_temp.d(10)), 'permission denied', 'signed out can''t');
select pg_temp.refused(:'tu1', 'select count(*) from tutor_leaves', 'permission denied', 'no browser can read the leave table');
select pg_temp.refused(:'own', 'select count(*) from tutor_leaves', 'permission denied', 'not even the owner, directly');
select t.fails(format('update memberships set status = ''ended'' where id = %L', t.id('m2')), 'ended set by hand (even with full rights)');
select pg_temp.refused(:'own', format('select org_update_member(%L, null, null, ''ended'')', t.id('m2')), 'USE_LEAVE_FLOW', 'ended can''t be set through org_update_member');
select pg_temp.refused(:'own', format('select staff_leave_preview(%L, %L, %L)', t.id('C'), t.id('mstf'), pg_temp.d(10)), 'NOT_FOUND', 'only tutors can be ended here (not staff)');
select pg_temp.refused(:'own', format('select staff_leave_preview(%L, %L, %L)', t.id('C'), t.id('m1'), pg_temp.d(-1)), 'BAD_DATE', 'a last day in the past is refused');

-- ===================================================================== the preview (counts before anything changes)
select t.put('pv', gen_random_uuid());
create temp table pv(j jsonb); grant all on pv to authenticated;
insert into pv select pg_temp.call(:'stf', format('select staff_leave_preview(%L, %L, %L)', t.id('C'), t.id('m1'), pg_temp.d(10)));
select t.eq((select (j->>'future_lessons')::int from pv), 2, 'preview: two future lessons after the last day (the cancelled one and the other tutor''s are left out)');
select t.eq((select (j->>'weekly_slots')::int from pv), 1, 'preview: one weekly slot');
select t.eq((select (j->>'assigned_students')::int from pv), 2, 'preview: two assigned students');
select t.eq((select (j->>'unmarked_past')::int from pv), 1, 'preview: one past lesson was never marked');
select t.ok((select (j#>>'{pay,unsettled}')::boolean and (j#>>'{pay,visible}')::boolean and (j#>>'{pay,outstanding_cents}')::bigint = 2000 from pv), 'preview: the pay still owed is listed for someone who may see pay');
select t.ok((select j#>>'{pay,rule}' = 'warn' and (j->>'blocked')::boolean = false from pv), 'preview: the default pay rule is warn');
select t.eq(pg_temp.n('select count(*) from lessons where org_id = ''' || t.id('C') || ''' and taught_by is null'), 0, 'preview changed nothing');
-- staff who can end but may not see pay get the yes/no, never the amount
select pg_temp.cfg(t.id('C'), '{}', null);
update memberships set permissions = array['manage_tutors'] where id = t.id('mstf');
select t.ok((select (j#>>'{pay,unsettled}')::boolean and j#>'{pay,outstanding_cents}' = 'null'::jsonb
  from (select pg_temp.call(:'stf', format('select staff_leave_preview(%L, %L, %L)', t.id('C'), t.id('m1'), pg_temp.d(10))) j) q), 'staff without run_tutor_pay see "unsettled" but no amount');
update memberships set permissions = array['manage_tutors', 'manage_timetable', 'run_tutor_pay'] where id = t.id('mstf');

-- ===================================================================== the settings: every value
create function pg_temp.valid(p_tutors jsonb) returns text language plpgsql as $$
begin perform org_validate_settings(pg_temp.base('{}', p_tutors)); return 'ok'; exception when others then return sqlerrm; end $$;
select t.eq(case when pg_temp.valid(null) = 'ok' then 1 else 0 end, 1, 'settings without a tutors section stay valid');
select t.eq(case when pg_temp.valid('{"leave_min_notice_days":0,"leave_requires_pay_settled":"warn"}') = 'ok' then 1 else 0 end, 1, 'notice 0 + warn is valid');
select t.eq(case when pg_temp.valid('{"leave_min_notice_days":365,"leave_requires_pay_settled":"block"}') = 'ok' then 1 else 0 end, 1, 'notice 365 + block is valid');
select t.eq(case when pg_temp.valid('{"leave_min_notice_days":366}') like 'Notice for a tutor leaving%' then 1 else 0 end, 1, 'notice 366 is refused');
select t.eq(case when pg_temp.valid('{"leave_min_notice_days":-1}') like 'Notice for a tutor leaving%' then 1 else 0 end, 1, 'notice -1 is refused');
select t.eq(case when pg_temp.valid('{"leave_min_notice_days":"seven"}') like 'Notice for a tutor leaving%' then 1 else 0 end, 1, 'notice "seven" is refused');
select t.eq(case when pg_temp.valid('{"leave_requires_pay_settled":"maybe"}') like 'Unknown rule for a tutor leaving%' then 1 else 0 end, 1, 'pay rule "maybe" is refused');
select t.eq(case when pg_temp.valid('"x"') like 'Tutor settings are malformed' then 1 else 0 end, 1, 'a tutors section that is not an object is refused');

-- ===================================================================== the pay rule: warn needs a tick, block refuses (both values)
select pg_temp.refused(:'own', format('select staff_leave_start(%L, %L, %L, ''moving away'')', t.id('C'), t.id('m1'), pg_temp.d(10)), 'PAY_NOT_ACKNOWLEDGED', 'warn: unsettled pay needs the tick');
select pg_temp.cfg(t.id('C'), '{}', '{"leave_requires_pay_settled":"block"}');
select pg_temp.refused(:'own', format('select staff_leave_start(%L, %L, %L, ''moving away'', null, true)', t.id('C'), t.id('m1'), pg_temp.d(10)), 'PAY_UNSETTLED', 'block: refused even with the tick');
select pg_temp.cfg(t.id('C'), '{}', '{"leave_requires_pay_settled":"warn"}');
-- the notice rule: 7 days asked, 3 given
select pg_temp.cfg(t.id('C'), '{}', '{"leave_min_notice_days":7,"leave_requires_pay_settled":"warn"}');
select pg_temp.refused(:'own', format('select staff_leave_start(%L, %L, %L, ''moving away'', null, true)', t.id('C'), t.id('m1'), pg_temp.d(3)), 'NOTICE_SHORT', 'notice 7: a last day in 3 days needs a typed reason');
select pg_temp.refused(:'own', format('select staff_leave_start(%L, %L, %L, '''')', t.id('C'), t.id('m1'), pg_temp.d(10)), 'REASON_NEEDED', 'the ending needs a reason');
select pg_temp.cfg(t.id('C'), '{}', '{"leave_min_notice_days":0,"leave_requires_pay_settled":"warn"}');
select t.ok(pg_temp.n('select count(*) from tutor_leaves') = 0, 'nothing was scheduled by the refused attempts');

-- ===================================================================== end a tutor's membership: last day = day 10
create temp table st(j jsonb); grant all on st to authenticated;
insert into st select pg_temp.call(:'stf', format('select staff_leave_start(%L, %L, %L, ''moving abroad'', null, true)', t.id('C'), t.id('m1'), pg_temp.d(10)));
select t.eq((select (j->>'lessons_unassigned')::int from st), 2, 'two lessons after the last day became unassigned');
select t.eq((select (j->>'access_ends_on')::date - pg_temp.d(10) from st), 1, 'access ends the day after the last day');
select t.put('L1', (select (j->>'leave_id')::uuid from st));
select t.ok((select taught_by is null and leave_id = t.id('L1') from lessons where id = t.id('f12')), 'a lesson after the last day is unassigned and says why');
select t.ok((select taught_by is null and leave_id = t.id('L1') from lessons where id = t.id('f20')), 'a far lesson too');
select t.ok((select taught_by = t.id('m1') and leave_id is null from lessons where id = t.id('f5')), 'a lesson before the last day keeps its tutor');
select t.ok((select taught_by = t.id('m1') and leave_id is null from lessons where id = t.id('today1')), 'today''s lesson keeps its tutor');
select t.ok((select taught_by = t.id('m1') and status = 'cancelled' from lessons where id = t.id('f15c')), 'an already cancelled lesson is left alone');
select t.ok((select taught_by = t.id('m2') from lessons where id = t.id('f13o')), 'another tutor''s lesson is untouched');
select t.ok((select taught_by = t.id('m1') and attendance = 'attended' from lessons where id = t.id('past1')), 'past records keep the tutor and the mark');
select t.eq(pg_temp.n('select count(*) from lessons where org_id = ''' || t.id('C') || ''' and status = ''cancelled'''), 1, 'no lesson was cancelled by the leave');
select t.eq(pg_temp.n('select count(*) from lessons where org_id = ''' || t.id('C') || ''''), 10, 'no lesson was deleted');
select t.ok(current_setting('td.money0') = pg_temp.money(), 'no money field of any lesson, rate, payment or invoice changed');
select t.ok((select status = 'active' from memberships where id = t.id('m1')), 'the membership is still active until the last day has passed');
select t.ok(jsonb_array_length(pg_temp.rows(:'tu1', format('tutor_my_lessons(%L::date, %L::date)', pg_temp.d(-30), pg_temp.d(30)))) >= 4, 'the tutor still sees and works their lessons until the last day');
select pg_temp.refused(:'own', format('select staff_leave_start(%L, %L, %L, ''again'', null, true)', t.id('C'), t.id('m1'), pg_temp.d(12)), 'ALREADY_SCHEDULED', 'a second end is refused while one is waiting');
-- the lesson trigger: after the last day the tutor can't be given a lesson (update refused; a generated lesson comes out unassigned)
select pg_temp.refused('', format('update lessons set taught_by = %L where id = %L', t.id('m1'), t.id('f12')), 'permission denied', 'browsers can''t write lessons directly either');
select t.fails(format('update lessons set taught_by = %L where id = %L', t.id('m1'), t.id('f12')), 'giving a lesson after the last day to the leaving tutor');
insert into lessons(org_id, tutor_id, student_id, lesson_date, start_time, end_time, rate, amount, status, taught_by, subject)
  values (t.id('C'), :'own', (select id from stu where k = 's1'), pg_temp.d(30), '16:00', '17:00', 50, 50, 'scheduled', t.id('m1'), 'Math');
select t.ok((select taught_by is null and leave_id = t.id('L1') from lessons where org_id = t.id('C') and lesson_date = pg_temp.d(30) and student_id = (select id from stu where k = 's1')), 'a lesson generated for the tutor after the last day comes out unassigned');
insert into lessons(org_id, tutor_id, student_id, lesson_date, start_time, end_time, rate, amount, status, taught_by, subject)
  values (t.id('C'), :'own', (select id from stu where k = 's1'), pg_temp.d(8), '18:00', '19:00', 50, 50, 'scheduled', t.id('m1'), 'Math');
select t.ok(exists (select 1 from lessons where org_id = t.id('C') and lesson_date = pg_temp.d(8) and taught_by = t.id('m1')), 'a lesson on or before the last day can still be given to the tutor');
select set_config('td.money0', pg_temp.money(), false);                -- the two lessons made above are new rows: measure from here
-- the lists
create temp table nt(j jsonb); grant all on nt to authenticated;
insert into nt select pg_temp.call(:'stx', format('select staff_needs_tutor(%L)', t.id('C')));
select t.eq((select (j->>'lessons_total')::int from nt), 3, 'the needs-a-tutor list counts the three unassigned lessons (timetable staff may look)');
select t.ok((select j#>>'{lessons,0,former_tutor}' = 'Tutor One' and j#>>'{lessons,0,student_name}' is not null from nt), 'each row names the tutor who is leaving and the student');
select pg_temp.refused(:'str', format('select staff_needs_tutor(%L)', t.id('C')), 'NOT_FOUND', 'a stranger can''t read the needs-a-tutor list');
create temp table pp(j jsonb); grant all on pp to authenticated;
insert into pp select pg_temp.call(:'stf', format('select staff_leave_people(%L)', t.id('C')));
select t.ok((select j#>>'{rows,0,state}' = 'scheduled' and (j#>>'{rows,0,last_day}')::date = pg_temp.d(10) from pp), 'the People list shows the scheduled end and its last day');
select pg_temp.refused(:'stx', format('select staff_leave_people(%L)', t.id('C')), 'NOT_ALLOWED', 'timetable-only staff can''t see leave details');
-- cancel the end and put it back
create temp table cn(j jsonb); grant all on cn to authenticated;
insert into cn select pg_temp.call(:'own', format('select staff_leave_cancel(%L, %L)', t.id('C'), t.id('L1')));
select t.eq((select (j->>'restored_lessons')::int from cn), 3, 'cancelling the end gives the lessons back');
select t.ok((select taught_by = t.id('m1') and leave_id is null from lessons where id = t.id('f12')), 'the lesson is the tutor''s again');
select t.ok((select status = 'cancelled' from tutor_leaves where id = t.id('L1')), 'the record says cancelled');
select pg_temp.refused(:'own', format('select staff_leave_cancel(%L, %L)', t.id('C'), t.id('L1')), 'NOT_SCHEDULED', 'a cancelled end can''t be cancelled twice');
-- a second time, this one runs to the end (the pay tick again)
insert into st select pg_temp.call(:'own', format('select staff_leave_start(%L, %L, %L, ''left for good'', null, true)', t.id('C'), t.id('m1'), pg_temp.d(10)));
select t.put('L2', (select id from tutor_leaves where membership_id = t.id('m1') and status = 'scheduled'));
select t.ok((select pay_ack and pay_outstanding_cents = 2000 from tutor_leaves where id = t.id('L2')), 'the record keeps the tick and the pay owed at that moment');

-- ===================================================================== the flip: access ends the day AFTER the last day
select t.eq(td_leave_flip_due(), 0, 'nothing flips while the last day is still ahead');
-- move the clock: the last day was yesterday
update tutor_leaves set last_day = pg_temp.d(-1) where id = t.id('L2');
select t.eq(td_leave_flip_due(t.id('D')), 0, 'a flip for another centre does nothing here');
select t.ok((select status = 'active' from memberships where id = t.id('m1')), 'still active until the check runs');
select t.eq(td_leave_flip_due(), 1, 'the daily check ends the membership');
select t.eq(td_leave_flip_due(), 0, 'and is safe to run again');
select t.ok((select status = 'ended' from memberships where id = t.id('m1')), 'the membership is ended (a status change, the row stays)');
select t.ok((select status = 'ended' and ended_at is not null and slots_unassigned = 1 from tutor_leaves where id = t.id('L2')), 'the leave record says ended, when, and how many slots lost their tutor');
select t.ok((select taught_by is null and leave_id = t.id('L2') and active from recurring_slots where weekday = 2 and org_id = t.id('C')), 'the weekly slot keeps existing, with no tutor and the reason');
select t.ok((select taught_by = t.id('m2') from recurring_slots where weekday = 3 and org_id = t.id('C')), 'another tutor''s slot is untouched');
select t.ok((select not active and until = pg_temp.d(-1) from student_tutors where membership_id = t.id('m1') limit 1), 'the assigned-tutor links ended on the last day (kept as history)');
select t.eq(pg_temp.n('select count(*) from student_tutors where membership_id = ''' || t.id('m1') || ''''), 2, 'the link rows are kept');
select t.ok((select taught_by = t.id('m1') from lessons where id = t.id('past1')) and (select taught_by = t.id('m1') from lessons where id = t.id('past2')), 'past lessons keep their tutor');
select t.eq(pg_temp.n('select count(*) from memberships where org_id = ''' || t.id('C') || ''' and role = ''tutor'''), 3, 'no tutor row was deleted');
select t.ok(current_setting('td.money0') = pg_temp.money(), 'still no money field changed');
select t.ok((select count(*) from audit_log where org_id = t.id('C') and table_name = 'tutor_leaves') >= 4, 'every step is in the audit log');
select t.ok(not exists (select 1 from audit_log where table_name = 'tutor_leaves' and (after::text like '%moving abroad%' or after::text like '%left for good%' or before::text like '%left for good%')), 'the audit copy has no free text ("[redacted]")');
select t.ok(exists (select 1 from audit_log where table_name = 'tutor_leaves' and after->>'reason' = '[redacted]'), 'the reason is masked in the audit log');
-- ===================================================================== an ended tutor has zero access
select t.eq(jsonb_array_length(pg_temp.rows(:'tu1', format('tutor_my_lessons(%L::date, %L::date)', pg_temp.d(-30), pg_temp.d(30)))), 0, 'tutor_my_lessons: no lessons at all for an ended membership');
select pg_temp.refused(:'tu1', format('select tutor_mark_attendance(%L, ''attended'')', t.id('past2')), 'NOT_FOUND', 'tutor_mark_attendance: nothing');
select pg_temp.refused(:'tu1', 'select tutor_my_pay_modes()', 'NOT_FOUND', 'own-pay functions of the active centre: nothing');
select pg_temp.refused(:'tu1', format('select staff_people(%L)', t.id('C')), 'NOT_FOUND', 'the People list: nothing');
select t.eq((select (pg_temp.call(:'tu1', 'select count(*) from lessons'))::text::int), 0, 'no lesson rows through the tables');
select t.eq((select (pg_temp.call(:'tu1', 'select count(*) from students'))::text::int), 0, 'no student rows through the tables');
select t.eq((select (pg_temp.call(:'tu1', 'select count(*) from recurring_slots'))::text::int), 0, 'no slot rows through the tables');
select t.eq((select (pg_temp.call(:'tu1', 'select count(*) from tutor_pay_rates'))::text::int), 0, 'no pay rows through the tables');
select t.ok(pg_temp.call(:'tu1', format('select org_can(%L, ''owner'')', t.id('C')))::text = 'false' and pg_temp.call(:'tu1', format('select coalesce(org_role(%L), ''none'')', t.id('C')))::text = '"none"', 'org_can and org_role say no');
select t.ok(pg_temp.call(:'tu1', 'select org_claim_invites()')::text = '0', 'sign-in still works (nothing to claim, nothing breaks)');
select t.ok(pg_temp.call(:'tu1', format('select status from memberships where org_id = %L and user_id = %L', t.id('C'), :'tu1'))::text = '"ended"', 'they can still read their own membership row (status ended): the app uses it to know they left');
select t.ok(pg_temp.call(:'tu1', 'select count(*) from memberships where status = ''active'' and role = ''tutor''')::text = '0', 'no active tutor membership: detectRole sees no centre tutor (their own solo account is untouched)');
select t.ok(pg_temp.call(:'tu1', format('select count(*) from memberships where org_id = %L', t.id('C')))::text = '1', 'and they see only their own row, never the centre''s people');
select pg_temp.refused(:'tu1', format('select tutor_leave_request(%L, %L)', t.id('C'), pg_temp.d(5)), 'NOT_FOUND', 'an ended tutor can''t ask to leave again');
select pg_temp.refused(:'tu1', format('select tutor_ended_pay_month(%L, null)', t.id('D')), 'NOT_FOUND', 'past pay of a centre they never left: nothing');
-- the owner can still see the whole history under the tutor's name
select t.ok(pg_temp.call(:'own', format('select (select count(*) from lessons where taught_by = %L and org_id = %L) >= 3', t.id('m1'), t.id('C')))::text = 'true', 'the centre still sees the ended tutor''s lessons under their name');
select t.ok(exists (select 1 from jsonb_array_elements(pg_temp.call(:'stf', format('select staff_people(%L)', t.id('C')))->'rows') r where r->>'name' = 'Tutor One' and r->>'status' = 'ended'), 'the People list still lists the tutor, with status ended');
select t.ok(exists (select 1 from jsonb_array_elements(pg_temp.call(:'own', format('select centre_tutor_pay_list(%L, null)', t.id('C')))->'tutors') r where r->>'name' = 'Tutor One'), 'tutor pay still lists the ended tutor, so what is owed can be settled');
-- ===================================================================== my past pay (read-only, 12 months)
select t.ok(pg_temp.rows(:'tu1', 'tutor_ended_pay_centres()')->0->>'org_name' = 'Leave Centre' and (pg_temp.rows(:'tu1', 'tutor_ended_pay_centres()')->0->>'left_on')::date = pg_temp.d(-1), 'my past pay lists the centre and the day I left');
select t.ok((pg_temp.rows(:'tu1', 'tutor_ended_pay_centres()')->0->>'view_until')::date = (pg_temp.d(-1) + interval '12 months')::date, 'and says until when (12 months after the last day)');
select t.ok(pg_temp.rows(:'tu1', format('tutor_ended_pay_month(%L, %L)', t.id('C'), pg_temp.d(-10)))->0->>'org_name' = 'Leave Centre', 'a month of my own pay as an estimate');
select t.ok(exists (select 1 from jsonb_array_elements(pg_temp.rows(:'tu1', format('tutor_ended_pay_lessons(%L, %L)', t.id('C'), pg_temp.d(-10)))) e where (e->>'lesson_id')::uuid = t.id('past1') and e->>'pay_state' = 'amount' and (e->>'pay_cents')::int = 2000), 'each of my lessons with my pay (per_lesson_and_total is the default)');
select t.ok(not exists (select 1 from information_schema.routines r, information_schema.parameters p where r.specific_name = p.specific_name and r.routine_name like 'tutor_ended_pay%' and p.parameter_mode = 'OUT'
   and p.parameter_name ~* '(fee|rate|percent|base|invoice|paid|household|student|amount|family|parent|price)'), 'no declared column of the past-pay functions is a fee, rate, invoice or family');
select pg_temp.cfg(t.id('C'), '{"tutors_see_own_pay":"monthly_total"}', null);
select t.ok(jsonb_array_length(pg_temp.rows(:'tu1', 'tutor_ended_pay_centres()')) = 1 and pg_temp.rows(:'tu1', 'tutor_ended_pay_centres()')->0->>'pay_view' = 'monthly_total', 'the centre''s setting decides: monthly total');
select pg_temp.refused(:'tu1', format('select tutor_ended_pay_lessons(%L, null)', t.id('C')), 'NOT_FOUND', 'monthly total: no per-lesson rows');
select pg_temp.cfg(t.id('C'), '{"tutors_see_own_pay":"off"}', null);
select t.ok(pg_temp.rows(:'tu1', 'tutor_ended_pay_centres()')->0->>'pay_view' = 'off', 'the centre may switch it off: the page says so and shows no figures');
select pg_temp.refused(:'tu1', format('select tutor_ended_pay_month(%L, null)', t.id('C')), 'NOT_FOUND', 'off: refused');
select pg_temp.cfg(t.id('C'), '{}', null);
update tutor_leaves set last_day = pg_temp.d(-400) where id = t.id('L2');
select t.ok(jsonb_array_length(pg_temp.rows(:'tu1', 'tutor_ended_pay_centres()')) = 0, 'after 12 months the window is closed');
select pg_temp.refused(:'tu1', format('select tutor_ended_pay_month(%L, null)', t.id('C')), 'NOT_FOUND', 'and the month function is closed too');
update tutor_leaves set last_day = pg_temp.d(-1) where id = t.id('L2');

-- ===================================================================== two centres + the solo account: leaving one changes nothing in the other
insert into st select pg_temp.call(:'own', format('select staff_leave_start(%L, %L, %L, ''changing centre'', null, true)', t.id('C'), t.id('mb'), pg_temp.d(0)));
select t.put('L3', (select id from tutor_leaves where membership_id = t.id('mb') and status = 'scheduled'));
update tutor_leaves set last_day = pg_temp.d(-1) where id = t.id('L3');
select td_leave_flip_due();
select t.ok((select status = 'ended' from memberships where id = t.id('mb')) and (select status = 'active' from memberships where id = t.id('mbd')), 'the person left centre C and is still an active tutor at centre D');
select t.ok(jsonb_array_length(pg_temp.rows(:'tub', format('tutor_my_lessons(%L::date, %L::date)', pg_temp.d(-30), pg_temp.d(30)))) = 1 and pg_temp.rows(:'tub', format('tutor_my_lessons(%L::date, %L::date)', pg_temp.d(-30), pg_temp.d(30)))->0->>'org_name' = 'Other Centre', 'they still see their centre-D lesson (and only that)');
select t.ok(pg_temp.call(:'tub', 'select count(*) from students')::text = '1', 'their own solo student is still there, and only that one');
select t.ok(pg_temp.call(:'tub', 'select count(*) from memberships where status = ''active''')::text = '2', 'their solo membership and the centre-D membership are active');
select t.ok((select taught_by = t.id('mbd') from lessons where org_id = t.id('D') limit 1), 'the other centre''s lesson kept its tutor');
select t.ok((select taught_by = t.id('mb') from lessons where id = t.id('b1past')), 'the centre-C past lesson keeps the tutor who left');
select t.ok((select count(*) from tutor_leaves where org_id = t.id('D')) = 0, 'nothing was written for centre D');
select t.ok(pg_temp.rows(:'tub', 'tutor_ended_pay_centres()')->0->>'org_name' = 'Leave Centre' and jsonb_array_length(pg_temp.rows(:'tub', 'tutor_ended_pay_centres()')) = 1, 'they can see past pay for C only');
select t.ok(jsonb_array_length(pg_temp.rows(:'tub', 'tutor_my_pay_modes()')) = 1 and pg_temp.rows(:'tub', 'tutor_my_pay_modes()')->0->>'org_name' = 'Other Centre', 'and live pay for D only');

-- ===================================================================== a request: ask, withdraw, decline, confirm
select pg_temp.refused(:'tu2', format('select tutor_leave_request(%L, %L)', t.id('C'), pg_temp.d(-2)), 'BAD_DATE', 'a request needs today or later');
select pg_temp.refused(:'str', format('select tutor_leave_request(%L, %L)', t.id('C'), pg_temp.d(5)), 'NOT_FOUND', 'a stranger can''t ask');
select pg_temp.refused(:'stf', format('select tutor_leave_request(%L, %L)', t.id('C'), pg_temp.d(5)), 'NOT_FOUND', 'staff can''t ask for a tutor''s leave');
select pg_temp.call(:'tu2', format('select tutor_leave_request(%L, %L, %L)', t.id('C'), pg_temp.d(20), 'new job'));
select pg_temp.refused(:'tu2', format('select tutor_leave_request(%L, %L)', t.id('C'), pg_temp.d(21)), 'ALREADY_OPEN', 'one open request at a time');
select t.ok((pg_temp.call(:'tu2', 'select tutor_leave_state()'))#>>'{0,state}' = 'requested' and (pg_temp.call(:'tu2', 'select tutor_leave_state()'))#>>'{0,centre}' = 'Leave Centre', 'the tutor sees their own request');
select t.ok((pg_temp.call(:'tu1', 'select tutor_leave_state()')) = '[]'::jsonb, 'an ended tutor has no centres on the leave screen');
select t.ok(exists (select 1 from jsonb_array_elements(pg_temp.call(:'stf', format('select staff_leave_people(%L)', t.id('C')))->'rows') r where r->>'state' = 'requested' and r->>'note' = 'new job'), 'the People list shows the request');
select pg_temp.call(:'tu2', format('select tutor_leave_withdraw(%L)', t.id('C')));
select t.ok((select status = 'withdrawn' from tutor_leaves where membership_id = t.id('m2')), 'a request can be withdrawn');
select pg_temp.refused(:'tu2', format('select tutor_leave_withdraw(%L)', t.id('C')), 'NOT_FOUND', 'nothing left to withdraw');
select pg_temp.call(:'tu2', format('select tutor_leave_request(%L, %L)', t.id('C'), pg_temp.d(20)));
select t.put('R', (select id from tutor_leaves where membership_id = t.id('m2') and status = 'requested'));
select pg_temp.refused(:'own2', format('select staff_leave_decline(%L, %L)', t.id('C'), t.id('R')), 'NOT_FOUND', 'another centre can''t answer it');
select pg_temp.refused(:'stx', format('select staff_leave_decline(%L, %L)', t.id('C'), t.id('R')), 'NOT_ALLOWED', 'staff without Manage tutors can''t answer it');
select pg_temp.call(:'stf', format('select staff_leave_decline(%L, %L, ''please stay until the exams'')', t.id('C'), t.id('R')));
select t.ok((select status = 'declined' and decided_by = :'stf' from tutor_leaves where id = t.id('R')) and (select status = 'active' from memberships where id = t.id('m2')), 'declined: the tutor stays and the answer is recorded');
select pg_temp.refused(:'stf', format('select staff_leave_decline(%L, %L)', t.id('C'), t.id('R')), 'NOT_REQUESTED', 'it can only be answered once');
select pg_temp.call(:'tu2', format('select tutor_leave_request(%L, %L)', t.id('C'), pg_temp.d(15)));
select t.put('R2', (select id from tutor_leaves where membership_id = t.id('m2') and status = 'requested'));
select pg_temp.call(:'stf', format('select staff_leave_start(%L, %L, %L, ''agreed'')', t.id('C'), t.id('m2'), pg_temp.d(16)));
select t.ok((select status = 'scheduled' and (last_day = pg_temp.d(16)) and requested_last_day = pg_temp.d(15) from tutor_leaves where id = t.id('R2')) and (select count(*) = 1 from tutor_leaves where membership_id = t.id('m2') and status = 'scheduled'), 'confirming the request turns the SAME record into the end (their wish and the chosen day are both kept)');
select t.ok((select (pg_temp.call(:'tu2', 'select tutor_leave_state()'))#>>'{0,state}') = 'scheduled', 'the tutor sees their last day');
select t.ok((select pay_ack = false and pay_outstanding_cents = 0 from tutor_leaves where id = t.id('R2')), 'a tutor with nothing owed needed no tick');

-- ===================================================================== coming back: the SAME membership
select t.eq(pg_temp.n('select count(*) from memberships where org_id = ''' || t.id('C') || ''' and invited_email = ''lv.tutor1@centre.test'''), 1, 'before: one membership for them');
create temp table back(j jsonb); grant all on back to authenticated;
insert into back select pg_temp.call(:'own', format('select org_invite(%L, ''LV.Tutor1@centre.test'', ''Tutor One (back)'', ''tutor'', null, ''freelancer'')', t.id('C')));
select t.ok((select (j#>>'{}')::uuid = t.id('m1') from back), 'the invite gives back the same membership id');
select t.ok((select status = 'active' and user_id = :'tu1' and display_name = 'Tutor One (back)' and employment_type = 'freelancer' from memberships where id = t.id('m1')), 'it is active again for the same login');
select t.eq(pg_temp.n('select count(*) from memberships where org_id = ''' || t.id('C') || ''' and role = ''tutor'' and (user_id = ''' || :'tu1' || ''' or invited_email = ''lv.tutor1@centre.test'')'), 1, 'no duplicate tutor');
select t.ok((select status = 'returned' and returned_at is not null from tutor_leaves where id = t.id('L2')), 'the leave record says returned');
select t.ok((select taught_by = t.id('m1') from lessons where id = t.id('past1')), 'the old lessons are under the same tutor identity');
select t.ok((select count(*) > 0 from jsonb_array_elements(pg_temp.rows(:'tu1', format('tutor_my_lessons(%L::date, %L::date)', pg_temp.d(-30), pg_temp.d(30)))) x where (x->>'lesson_id')::uuid = t.id('past1')), 'they see their own old lessons again');
select pg_temp.refused(:'own', format('select org_invite(%L, ''lv.tutor1@centre.test'', ''X'', ''tutor'', null, ''employee'')', t.id('C')), 'Already invited', 'inviting an active tutor again still says "Already invited"');
select t.ok((select taught_by is null from lessons where id = t.id('f12')), 'lessons that were handed to "no tutor" stay unassigned until staff choose (nothing is taken from anyone)');
select t.ok(pg_temp.call(:'own', format('select org_invite(%L, ''brand.new@centre.test'', ''Brand New'', ''tutor'', null, ''employee'')', t.id('C'))) is not null, 'a normal new invite still works');
select pg_temp.cfg(t.id('C'), '{}', null);
select t.ok(current_setting('td.money0') = pg_temp.money(), 'after everything: not one money field moved');
select t.ok(exists (select 1 from org_export_catalog() where tbl = 'tutor_leaves' and mode = 'include'), 'the data export lists tutor_leaves');
