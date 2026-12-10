-- STD3 tests (db/migration_std3_centre.sql): Year · Stream · Subject for centres.
-- Runs in the same throwaway database as the other tests (reuses the t.* helpers) with the whole chain applied, year_stream included.
-- Builds its own centre and made-up people. Proves: the setting (every value accepted, every bad one refused, off enforced), the cleaning helpers,
-- the staff slot form (add / keep / clear), copies of a slot or lesson keep the stream (generate), staff and tutor lists return it and ONLY it
-- (no money column joins the tutor functions), past lessons, the parent-facing wording (invoice line, WhatsApp blank).
\set ON_ERROR_STOP on
set client_min_messages = notice;

insert into auth.users(id, email) values
  ('00000000-0000-0000-0000-00000000c701', 'st3.owner@centre.test'),  ('00000000-0000-0000-0000-00000000c702', 'st3.staff@centre.test'),
  ('00000000-0000-0000-0000-00000000c703', 'st3.tutor@centre.test'),  ('00000000-0000-0000-0000-00000000c704', 'st3.desk@centre.test');
set role authenticated; select t.as('00000000-0000-0000-0000-00000000c701');
select t.put('st3', org_create_centre('St3 Centre', t.centre_settings()));
reset role; select set_config('request.jwt.claims', '', false);
insert into memberships(org_id, user_id, display_name, role, permissions, status) values
  (t.id('st3'), '00000000-0000-0000-0000-00000000c702', 'Staff Sue', 'staff', array['manage_timetable'], 'active'),
  (t.id('st3'), '00000000-0000-0000-0000-00000000c704', 'Desk Dan',  'staff', array['manage_students'], 'active'),
  (t.id('st3'), '00000000-0000-0000-0000-00000000c703', 'Tutor Tom',  'tutor', '{}', 'active');
select t.put('mt', (select id from memberships where org_id = t.id('st3') and user_id = '00000000-0000-0000-0000-00000000c703'));
create temp table sd as select (now() at time zone 'Asia/Singapore')::date as today, (extract(isodow from (now() at time zone 'Asia/Singapore')::date)::int - 1) as wd;
grant select on sd to authenticated, anon;
insert into students(id, tutor_id, org_id, name, level) values
  ('00000000-0000-0000-0000-00000000c7a1', '00000000-0000-0000-0000-00000000c701', t.id('st3'), 'Kid One', 'Sec 2'),
  ('00000000-0000-0000-0000-00000000c7a2', '00000000-0000-0000-0000-00000000c701', t.id('st3'), 'Kid Two', 'Sec 4 G3'),
  ('00000000-0000-0000-0000-00000000c7a3', '00000000-0000-0000-0000-00000000c701', t.id('st3'), 'Kid Three', 'Pri 5');
create function pg_temp.call(p_user text, p_sql text) returns text language plpgsql as $$
declare m text;
begin
  perform set_config('request.jwt.claims', json_build_object('sub', p_user, 'role', 'authenticated')::text, false);
  begin execute 'set role authenticated'; execute p_sql; m := 'allowed'; exception when others then m := sqlerrm; end;
  execute 'reset role'; return m;
end $$;
create function pg_temp.expect(p_got text, p_expect text, p_msg text) returns void language plpgsql as $$
begin
  if p_got not like p_expect || '%' then raise exception 'FAIL: % (got "%", expected "%...")', p_msg, p_got, p_expect; end if;
  raise notice 'PASS: % (%)', p_msg, p_got;
end $$;
-- the centre's settings with the stream rule set to a value (as of today) through the real save function, as the owner
create function pg_temp.set_mode(p_mode text, p_own text default null) returns text language plpgsql as $$
declare s jsonb := jsonb_set(t.centre_settings(), '{lessons}', '{"backfill_allowed_days":60}'); m text;
begin
  s := jsonb_set(s, '{classes}', jsonb_build_object('stream_mode', p_mode) || case when p_own is null then '{}'::jsonb else jsonb_build_object('own_streams', p_own) end);
  perform set_config('request.jwt.claims', json_build_object('sub', '00000000-0000-0000-0000-00000000c701', 'role', 'authenticated')::text, false);
  begin execute 'set role authenticated'; perform org_save_settings(t.id('st3'), s, current_date); m := 'saved'; exception when others then m := sqlerrm; end;
  execute 'reset role'; return m;
end $$;

-- ===================================================================== 1. the setting: every value accepted, every bad one refused
do $$
declare v text; m text;
begin
  foreach v in array array['standard', 'off'] loop
    m := pg_temp.set_mode(v); perform pg_temp.expect(m, 'saved', 'stream_mode = ' || v || ' is accepted');
  end loop;
  m := pg_temp.set_mode('own', 'Core, Extended , Foundation'); perform pg_temp.expect(m, 'saved', 'stream_mode = own with a list is accepted');
  m := pg_temp.set_mode('maybe'); perform pg_temp.expect(m, 'Unknown rule for streams', 'an unknown mode is refused');
  m := pg_temp.set_mode('own'); perform pg_temp.expect(m, 'Type at least one stream', 'own with no list is refused');
  m := pg_temp.set_mode('own', ' , , '); perform pg_temp.expect(m, 'Your own stream list', 'own with only commas is refused');
  m := pg_temp.set_mode('own', 'Core,,Extended'); perform pg_temp.expect(m, 'Your own stream list', 'an empty name in the list is refused');
  m := pg_temp.set_mode('own', 'A234567890123456789012'); perform pg_temp.expect(m, 'Your own stream list', 'a name over 20 characters is refused');
  m := pg_temp.set_mode('own', 'A234567890123456789X'); perform pg_temp.expect(m, 'saved', 'a name of exactly 20 characters is accepted');
  m := pg_temp.set_mode('own', (select string_agg('S' || g, ',') from generate_series(1, 31) g)); perform pg_temp.expect(m, 'Your own stream list', '31 names are refused');
  m := pg_temp.set_mode('own', (select string_agg('S' || g, ',') from generate_series(1, 30) g)); perform pg_temp.expect(m, 'saved', '30 names are accepted');
  m := pg_temp.set_mode('standard', 'anything, goes'); perform pg_temp.expect(m, 'saved', 'a list kept while the mode is standard is harmless');
end $$;

-- ===================================================================== 2. the cleaning helpers
select t.ok(std3_stream('g2') = 'G2' and std3_stream(' hl ') = 'HL' and std3_stream('sl') = 'SL' and std3_stream('h3') = 'H3', 'letter codes are upper-cased');
select t.ok(std3_stream('  Core   Plus ') = 'Core Plus' and std3_stream('Extended') = 'Extended', 'words keep their case, spaces squeezed');
select t.ok(std3_stream('') is null and std3_stream('   ') is null and std3_stream(null) is null, 'empty means none');
select pg_temp.expect((select m from (select pg_temp.call('00000000-0000-0000-0000-00000000c701', 'select 1') as m) x), 'allowed', 'harness works');
select t.fails($q$ select std3_stream('123456789012345678901') $q$, 'a 21-character stream is refused');
select t.ok(std3_stream('12345678901234567890') = '12345678901234567890', 'exactly 20 characters is fine');
select t.ok(std3_year('Sec 4 G3') = 'Sec 4' and std3_year('Sec 2') = 'Sec 2' and std3_year('G2') = '' and std3_year('Core') = '' and std3_year(null) = '' and std3_year('JC1 HL') = 'JC1', 'the year loses a stream code and keeps the rest');
select t.ok(std3_subject_label('Maths', 'G2') = 'Maths G2' and std3_subject_label('Maths', null) = 'Maths' and std3_subject_label('Maths G2', 'G2') = 'Maths G2'
        and std3_subject_label(null, null) is null and std3_subject_label(null, 'G2') = 'Lesson G2'
        and std3_subject_label('A-Math G3 + Physics G2', 'G1') = 'A-Math G3 + Physics G2' and std3_subject_label('Eng', 'N(A)') = 'Eng N(A)', 'subject + stream wording');

-- ===================================================================== 3. the staff slot form
select pg_temp.set_mode('standard');
select t.as('00000000-0000-0000-0000-00000000c702');
select pg_temp.expect(pg_temp.call('00000000-0000-0000-0000-00000000c702', format($q$ select t.put('slot1', (staff_save_slot(%L::uuid, null, array[%L::uuid], (select (wd + 3) %% 7 from sd), '16:00'::time, '17:00'::time, %L::uuid, 'Maths', 40, ' g2 ')->'slot_ids'->>0)::uuid) $q$,
      t.id('st3'), '00000000-0000-0000-0000-00000000c7a1', t.id('mt'))), 'allowed', 'a slot is added with a stream');
select t.ok((select stream from recurring_slots where id = t.id('slot1')) = 'G2', 'the stream is stored cleaned (G2)');
select t.ok((select level from recurring_slots where id = t.id('slot1')) = 'Sec 2' and (select subject from recurring_slots where id = t.id('slot1')) = 'Maths', 'the year and the subject stay in their own fields');
select pg_temp.expect(pg_temp.call('00000000-0000-0000-0000-00000000c702', format($q$ select staff_save_slot(%L::uuid, %L::uuid, null, (select (wd + 3) %% 7 from sd), '16:00'::time, '17:00'::time, %L::uuid, 'Maths', null) $q$, t.id('st3'), t.id('slot1'), t.id('mt'))),
      'allowed', 'a change without p_stream (an older screen) is accepted');
select t.ok((select stream from recurring_slots where id = t.id('slot1')) = 'G2', 'and keeps the stream (null means keep)');
select pg_temp.expect(pg_temp.call('00000000-0000-0000-0000-00000000c702', format($q$ select staff_save_slot(%L::uuid, %L::uuid, null, (select (wd + 3) %% 7 from sd), '16:00'::time, '17:00'::time, %L::uuid, 'Maths', null, 'Core') $q$, t.id('st3'), t.id('slot1'), t.id('mt'))),
      'allowed', 'a change sets another stream');
select t.ok((select stream from recurring_slots where id = t.id('slot1')) = 'Core', 'Core stored as typed');
select pg_temp.expect(pg_temp.call('00000000-0000-0000-0000-00000000c702', format($q$ select staff_save_slot(%L::uuid, %L::uuid, null, (select (wd + 3) %% 7 from sd), '16:00'::time, '17:00'::time, %L::uuid, 'Maths', null, '') $q$, t.id('st3'), t.id('slot1'), t.id('mt'))),
      'allowed', 'an empty stream clears it');
select t.ok((select stream from recurring_slots where id = t.id('slot1')) is null, 'cleared');
select pg_temp.expect(pg_temp.call('00000000-0000-0000-0000-00000000c702', format($q$ select staff_save_slot(%L::uuid, %L::uuid, null, (select (wd + 3) %% 7 from sd), '16:00'::time, '17:00'::time, %L::uuid, 'Maths', null, '123456789012345678901') $q$, t.id('st3'), t.id('slot1'), t.id('mt'))),
      'BAD_STREAM', 'a 21-character stream is refused');
select pg_temp.expect(pg_temp.call('00000000-0000-0000-0000-00000000c704', format($q$ select staff_save_slot(%L::uuid, null, array[%L::uuid], 2, '10:00'::time, '11:00'::time, null, 'Maths', 40, 'G1') $q$, t.id('st3'), '00000000-0000-0000-0000-00000000c7a1')),
      'NOT_ALLOWED', 'the stream does not widen who may edit the timetable (manage_timetable still needed)');
-- own list: the list only decides the chips; a typed stream outside it is still kept
select pg_temp.set_mode('own', 'Core, Extended');
select pg_temp.expect(pg_temp.call('00000000-0000-0000-0000-00000000c702', format($q$ select staff_save_slot(%L::uuid, %L::uuid, null, (select (wd + 3) %% 7 from sd), '16:00'::time, '17:00'::time, %L::uuid, 'Maths', null, 'IP') $q$, t.id('st3'), t.id('slot1'), t.id('mt'))),
      'allowed', 'own list: a stream that is not on the list is still accepted (the list is the chips)');
select t.ok((select stream from recurring_slots where id = t.id('slot1')) = 'IP', 'and stored');
-- off: a typed stream is refused, clearing is allowed, the old value stays when an older screen omits it
select pg_temp.set_mode('off');
select pg_temp.expect(pg_temp.call('00000000-0000-0000-0000-00000000c702', format($q$ select staff_save_slot(%L::uuid, %L::uuid, null, (select (wd + 3) %% 7 from sd), '16:00'::time, '17:00'::time, %L::uuid, 'Maths', null, 'HL') $q$, t.id('st3'), t.id('slot1'), t.id('mt'))),
      'STREAMS_OFF', 'off: a typed stream is refused');
select pg_temp.expect(pg_temp.call('00000000-0000-0000-0000-00000000c702', format($q$ select staff_save_slot(%L::uuid, %L::uuid, null, (select (wd + 3) %% 7 from sd), '16:00'::time, '17:00'::time, %L::uuid, 'Maths', null) $q$, t.id('st3'), t.id('slot1'), t.id('mt'))),
      'allowed', 'off: a change that sends no stream is accepted');
select t.ok((select stream from recurring_slots where id = t.id('slot1')) = 'IP', 'off: the stream already there is kept, never wiped');
select pg_temp.expect(pg_temp.call('00000000-0000-0000-0000-00000000c702', format($q$ select staff_save_slot(%L::uuid, %L::uuid, null, (select (wd + 3) %% 7 from sd), '16:00'::time, '17:00'::time, %L::uuid, 'Maths', null, '') $q$, t.id('st3'), t.id('slot1'), t.id('mt'))),
      'allowed', 'off: clearing is still allowed');
select t.ok((select stream from recurring_slots where id = t.id('slot1')) is null, 'off: cleared');
select pg_temp.set_mode('standard');
update recurring_slots set stream = 'G3' where id = t.id('slot1');

-- ===================================================================== 4. copies keep the stream: generate, add a student to a class
select t.as('00000000-0000-0000-0000-00000000c702'); set role authenticated;
select staff_generate_lessons(t.id('st3'));
reset role;
select t.ok((select count(*) from lessons where org_id = t.id('st3') and slot_id = t.id('slot1')) > 0, 'the generator made lessons from the slot');
select t.ok((select count(*) from lessons where org_id = t.id('st3') and slot_id = t.id('slot1') and stream is distinct from 'G3') = 0, 'every generated lesson carries the slot''s stream (G3)');
select t.ok((select count(*) from lessons where org_id = t.id('st3') and slot_id = t.id('slot1') and level = 'Sec 2' and subject = 'Maths') > 0, 'with the year and subject as before');
select pg_temp.expect(pg_temp.call('00000000-0000-0000-0000-00000000c702', format($q$ select staff_slot_student(%L::uuid, %L::uuid, %L::uuid, 'add', null, false) $q$, t.id('st3'), t.id('slot1'), '00000000-0000-0000-0000-00000000c7a3')), 'allowed', 'a student is added to the class');
select t.ok((select count(*) from recurring_slots where org_id = t.id('st3') and student_id = '00000000-0000-0000-0000-00000000c7a3' and stream = 'G3' and subject = 'Maths') = 1, 'the new class member''s slot has the stream too');

-- ===================================================================== 5. staff lists return it
select t.as('00000000-0000-0000-0000-00000000c702'); set role authenticated;
select t.ok((select r->>'stream' from jsonb_array_elements(staff_slots(t.id('st3'))->'rows') r where r->>'subject' = 'Maths' limit 1) = 'G3', 'staff_slots returns the stream');
select t.ok((select count(*) from jsonb_array_elements(staff_timetable(t.id('st3'), (select today from sd), (select today + 14 from sd))->'rows') r where r->>'stream' = 'G3') > 0, 'staff_timetable returns the stream on each lesson');
select t.ok((select count(*) from jsonb_array_elements(staff_lessons(t.id('st3'), (select today from sd), (select today + 14 from sd))->'rows') r where r->>'stream' = 'G3') > 0, 'staff_lessons returns the stream');
reset role;

-- ===================================================================== 6. tutor screens: the stream is a plain label, nothing about money is added
select t.as('00000000-0000-0000-0000-00000000c703');
update lessons set taught_by = t.id('mt') where org_id = t.id('st3') and slot_id = t.id('slot1');
select t.put('lt', (select id from lessons where org_id = t.id('st3') and slot_id = t.id('slot1') order by lesson_date limit 1));
set role authenticated;
select t.ok((select stream from tutor_my_lessons((select today from sd), (select today + 21 from sd)) where lesson_id = t.id('lt')) = 'G3', 'tutor_my_lessons returns the stream');
select t.ok((select r->>'stream' from jsonb_array_elements(tutor_my_schedule((select today from sd), (select today + 21 from sd))->'lessons') r where r->>'lesson_id' = t.id('lt')::text) = 'G3', 'tutor_my_schedule returns the stream');
select t.ok((select count(*) from tutor_my_slots() where stream = 'G3') > 0, 'tutor_my_slots returns the stream');
reset role;
select t.ok(not exists (select 1 from unnest((select proargnames from pg_proc where oid = 'public.tutor_my_lessons(date,date)'::regprocedure)) n
                         where n ~* '(rate|amount|paid|price|fee|cents|invoice|compensation_cents|pay)'), 'tutor_my_lessons still has no money column (names checked)');
select t.ok((select proargnames from pg_proc where oid = 'public.tutor_my_lessons(date,date)'::regprocedure)[array_length((select proargnames from pg_proc where oid = 'public.tutor_my_lessons(date,date)'::regprocedure), 1)] = 'stream', 'the new column is the LAST one');
select pg_temp.expect(pg_temp.call('00000000-0000-0000-0000-00000000c703', format($q$ select staff_save_slot(%L::uuid, null, array[%L::uuid], 1, '10:00'::time, '11:00'::time, null, 'Maths', 40, 'G1') $q$, t.id('st3'), '00000000-0000-0000-0000-00000000c7a1')), 'NOT_FOUND', 'a tutor still cannot call the staff slot function');
select t.fails($q$ set role authenticated; select std3_stream('g2') $q$, 'the helpers are not callable from a browser');
reset role;

-- ===================================================================== 7. past lessons
select t.as('00000000-0000-0000-0000-00000000c702');
select pg_temp.expect(pg_temp.call('00000000-0000-0000-0000-00000000c702', format($q$ select staff_add_past_lessons(%L::uuid, %L::uuid, %L::uuid, %L::jsonb, 'forgot to log') $q$, t.id('st3'), '00000000-0000-0000-0000-00000000c7a2', t.id('mt'),
     jsonb_build_array(jsonb_build_object('date', (select today - 5 from sd), 'start', '15:00', 'end', '16:00', 'rate', '45', 'subject', 'E-Math', 'stream', 'g3')))), 'allowed', 'a past lesson with a stream is added');
select t.ok((select stream from lessons where org_id = t.id('st3') and student_id = '00000000-0000-0000-0000-00000000c7a2' and subject = 'E-Math') = 'G3', 'it is stored cleaned (G3)');
select pg_temp.set_mode('off');
select pg_temp.expect(pg_temp.call('00000000-0000-0000-0000-00000000c702', format($q$ select staff_add_past_lessons(%L::uuid, %L::uuid, %L::uuid, %L::jsonb, 'forgot to log') $q$, t.id('st3'), '00000000-0000-0000-0000-00000000c7a2', t.id('mt'),
     jsonb_build_array(jsonb_build_object('date', (select today - 6 from sd), 'start', '15:00', 'end', '16:00', 'rate', '45', 'subject', 'E-Math', 'stream', 'G3')))), 'STREAMS_OFF', 'off: a past lesson with a typed stream is refused');
select pg_temp.set_mode('standard');

-- ===================================================================== 8. what parents read
select t.ok(std3_subject_label('Maths', 'G3') = 'Maths G3', 'the WhatsApp {subject} blank is built with this wording');
select t.ok(pg_get_functiondef('public.wa_claim(uuid,integer)'::regprocedure) like '%std3_subject_label(l.subject, l.stream)%', 'wa_claim fills the subject blank with subject + stream');
select t.ok(pg_get_functiondef('public.centre_invoice_run_rows(uuid,date,date)'::regprocedure) like '%std3_subject_label(b.subj, b.strm)%', 'the centre invoice line is built from subject + stream, then the year');

-- the centre invoice line, from real rows (the owner's login supplies the settings, as the invoice run does)
insert into lessons(tutor_id, org_id, student_id, lesson_date, start_time, end_time, subject, stream, level, rate, split, amount, status, paid, one_off, attendance)
values ('00000000-0000-0000-0000-00000000c701', t.id('st3'), '00000000-0000-0000-0000-00000000c7a1', date_trunc('month', current_date)::date - 10, '15:00', '16:00', 'Maths', 'G2', 'Sec 2', 50, 1, 50, 'done', false, true, 'attended'),
       ('00000000-0000-0000-0000-00000000c701', t.id('st3'), '00000000-0000-0000-0000-00000000c7a2', date_trunc('month', current_date)::date - 9, '15:00', '16:00', 'E-Math', null, 'Sec 4 G3', 50, 1, 50, 'done', false, true, 'attended'),
       ('00000000-0000-0000-0000-00000000c701', t.id('st3'), '00000000-0000-0000-0000-00000000c7a3', date_trunc('month', current_date)::date - 8, '15:00', '16:00', 'Science', null, null, 50, 1, 50, 'done', false, true, 'attended');
select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-00000000c701","role":"authenticated"}', false);
select t.ok((select description from centre_invoice_run_rows(t.id('st3'), (date_trunc('month', current_date) - interval '1 month')::date, current_date) where line_kind = 'lesson' and student_name = 'Kid One') like 'Maths G2 · Sec 2 · %',
            'an invoice line reads "Maths G2 · Sec 2 · date, time" (subject + stream, then the year)');
select t.ok((select description from centre_invoice_run_rows(t.id('st3'), (date_trunc('month', current_date) - interval '1 month')::date, current_date) where line_kind = 'lesson' and student_name = 'Kid Two') like 'E-Math G3 · Sec 4 · %',
            'an old row that still has the stream in its year text gives the same line as a migrated one, the stream printed once');
select t.ok((select description from centre_invoice_run_rows(t.id('st3'), (date_trunc('month', current_date) - interval '1 month')::date, current_date) where line_kind = 'lesson' and student_name = 'Kid Three') like 'Science · Pri 5 · %',
            'a lesson with no stream and no year of its own takes the student''s year, and no stream is invented');
select set_config('request.jwt.claims', '', false);
