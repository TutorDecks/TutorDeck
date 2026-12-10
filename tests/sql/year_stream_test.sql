-- STD1 tests (db/migration_year_stream.sql, the LAST link of the chain): the `stream` column, the split function (every rule), the backfill, undo, and "nothing else moved".
--   1 the split function, rule by rule, on invented values (+ re-splitting the output changes nothing, + no text is lost or invented)
--   2 the column: 20 characters at most, never '', NULL by default
--   3 the backfill on real rows of both tables: every label, ambiguous rows untouched, other columns untouched, a row that has a stream is skipped, twice = nothing more, the dry run changes nothing
--   4 the undo: untouched rows get their exact old text back, rows edited since / rows with a stream from the new screens keep ALL their text (stream folded into the level box), column and backups gone, undo twice
--   5 solo isolation and row-level security: policies identical before / after, a tutor reaches only own rows, a centre tutor reaches none, nobody reads the backup, the functions are not executable by anon / signed-in users, tutor_my_* answers unchanged
-- Runs after migration_year_stream.sql in the same throwaway database. Invented people, subjects and levels only.
\set ON_ERROR_STOP on
set client_min_messages = notice;

-- ===================================================================== 1. the split function
create temp table cases (k serial primary key, subj text, lvl text, e_subj text, e_lvl text, e_stream text, e_rule text);
insert into cases(subj, lvl, e_subj, e_lvl, e_stream, e_rule) values
  -- LEVEL_IS_STREAM
  ('Maths', 'G2', 'Maths', null, 'G2', 'LEVEL_IS_STREAM'),
  ('Maths', 'g3', 'Maths', null, 'G3', 'LEVEL_IS_STREAM'),
  ('Science', 'hl', 'Science', null, 'HL', 'LEVEL_IS_STREAM'),
  ('Physics', '  SL ', 'Physics', null, 'SL', 'LEVEL_IS_STREAM'),
  ('Math', 'H2', 'Math', null, 'H2', 'LEVEL_IS_STREAM'),
  ('English', 'Core', 'English', null, 'Core', 'LEVEL_IS_STREAM'),
  ('English', 'extended', 'English', null, 'Extended', 'LEVEL_IS_STREAM'),
  ('English', 'FOUNDATION', 'English', null, 'Foundation', 'LEVEL_IS_STREAM'),
  ('Maths', 'Standard', 'Maths', null, 'Standard', 'LEVEL_IS_STREAM'),
  ('Standard Maths', 'G2', 'Standard Maths', null, 'G2', 'LEVEL_IS_STREAM'),          -- a word inside the subject stays as typed
  -- LEVEL_YEAR_PLUS_STREAM
  ('Maths', 'Sec 4 G3', 'Maths', 'Sec 4', 'G3', 'LEVEL_YEAR_PLUS_STREAM'),
  ('Maths', 'Sec 4 - G3', 'Maths', 'Sec 4', 'G3', 'LEVEL_YEAR_PLUS_STREAM'),
  ('Maths', 'Sec 4, g2', 'Maths', 'Sec 4', 'G2', 'LEVEL_YEAR_PLUS_STREAM'),
  ('Maths', 'Sec 4 (G3)', 'Maths', 'Sec 4', 'G3', 'LEVEL_YEAR_PLUS_STREAM'),
  ('Chemistry', 'JC1 H2', 'Chemistry', 'JC1', 'H2', 'LEVEL_YEAR_PLUS_STREAM'),
  -- SUBJECT_HAS_STREAM
  ('Math G2', null, 'Math', null, 'G2', 'SUBJECT_HAS_STREAM'),
  ('G2 Math', null, 'Math', null, 'G2', 'SUBJECT_HAS_STREAM'),
  ('Maths HL', null, 'Maths', null, 'HL', 'SUBJECT_HAS_STREAM'),
  ('Physics (SL)', null, 'Physics', null, 'SL', 'SUBJECT_HAS_STREAM'),
  ('Chemistry - H2', null, 'Chemistry', null, 'H2', 'SUBJECT_HAS_STREAM'),
  ('Chemistry: H2', null, 'Chemistry', null, 'H2', 'SUBJECT_HAS_STREAM'),
  ('Chemistry-H2', null, 'Chemistry', null, 'H2', 'SUBJECT_HAS_STREAM'),
  ('(G3) A-Math', null, 'A-Math', null, 'G3', 'SUBJECT_HAS_STREAM'),
  ('A-Math G3', 'Sec 4', 'A-Math', 'Sec 4', 'G3', 'SUBJECT_HAS_STREAM'),                -- the year stays
  ('maths g1', null, 'maths', null, 'G1', 'SUBJECT_HAS_STREAM'),
  ('H2 Math', 'JC1', 'Math', 'JC1', 'H2', 'SUBJECT_HAS_STREAM'),
  ('Biology HL', null, 'Biology', null, 'HL', 'SUBJECT_HAS_STREAM'),
  ('Maths G2', '', 'Maths', '', 'G2', 'SUBJECT_HAS_STREAM'),                            -- an empty level box stays exactly as typed
  -- both boxes carry the same code
  ('Maths G2', 'G2', 'Maths', null, 'G2', 'LEVEL_IS_STREAM+SUBJECT'),
  ('Maths G3', 'Sec 4 G3', 'Maths', 'Sec 4', 'G3', 'LEVEL_YEAR_PLUS_STREAM+SUBJECT'),
  -- AMBIGUOUS_CONFLICT (left as typed)
  ('Maths G2', 'G3', 'Maths G2', 'G3', null, 'AMBIGUOUS_CONFLICT'),
  ('Maths G2', 'Sec 4 G3', 'Maths G2', 'Sec 4 G3', null, 'AMBIGUOUS_CONFLICT'),
  ('G2 Math G3', null, 'G2 Math G3', null, null, 'AMBIGUOUS_CONFLICT'),
  ('Math G2 H2', null, 'Math G2 H2', null, null, 'AMBIGUOUS_CONFLICT'),
  -- AMBIGUOUS_TOKEN_ONLY
  ('G2', null, 'G2', null, null, 'AMBIGUOUS_TOKEN_ONLY'),
  ('G2', 'Sec 3', 'G2', 'Sec 3', null, 'AMBIGUOUS_TOKEN_ONLY'),
  ('HL', 'G2', 'HL', 'G2', null, 'AMBIGUOUS_TOKEN_ONLY'),
  ('G2 -', null, 'G2 -', null, null, 'AMBIGUOUS_TOKEN_ONLY'),
  -- AMBIGUOUS_WORD_IN_SUBJECT (D4: the owner decides)
  ('Standard Maths', null, 'Standard Maths', null, null, 'AMBIGUOUS_WORD_IN_SUBJECT'),
  ('Extended Essay', 'Sec 4', 'Extended Essay', 'Sec 4', null, 'AMBIGUOUS_WORD_IN_SUBJECT'),
  ('Core Maths', 'Sec 3', 'Core Maths', 'Sec 3', null, 'AMBIGUOUS_WORD_IN_SUBJECT'),
  -- MULTI_SKIPPED (D8) and several subjects
  ('A-Math G3 + Physics G2', null, 'A-Math G3 + Physics G2', null, null, 'MULTI_SKIPPED'),
  ('A-Math G3+Physics G2', null, 'A-Math G3+Physics G2', null, null, 'MULTI_SKIPPED'),
  ('Maths + Science', 'G2', 'Maths + Science', 'G2', null, 'MULTI_SKIPPED'),
  ('Maths, Science G2', null, 'Maths, Science G2', null, null, 'AMBIGUOUS_SEVERAL_SUBJECTS'),
  ('Maths/Science HL', null, 'Maths/Science HL', null, null, 'AMBIGUOUS_SEVERAL_SUBJECTS'),
  ('Maths & Science', 'G2', 'Maths & Science', 'G2', null, 'AMBIGUOUS_SEVERAL_SUBJECTS'),
  -- UNCHANGED (nothing recognised, or deliberately not touched)
  ('English', 'Sec 3', 'English', 'Sec 3', null, 'UNCHANGED'),
  ('Maths', 'P5', 'Maths', 'P5', null, 'UNCHANGED'),
  ('PSLE Math', 'P6', 'PSLE Math', 'P6', null, 'UNCHANGED'),
  ('Sociology', null, 'Sociology', null, null, 'UNCHANGED'),                              -- ends in letters that are not a code
  ('Slow Reading', null, 'Slow Reading', null, null, 'UNCHANGED'),                       -- SL needs a separator after it
  ('MathsG2', null, 'MathsG2', null, null, 'UNCHANGED'),                                 -- no separator: not split
  ('Maths G2 Paper 1', null, 'Maths G2 Paper 1', null, null, 'UNCHANGED'),               -- in the middle: not split (safe direction)
  ('H2O Science', null, 'H2O Science', null, null, 'UNCHANGED'),
  ('Maths', 'Sec 4 Core', 'Maths', 'Sec 4 Core', null, 'UNCHANGED'),                     -- a word after a year is not moved (only a level box that IS the word)
  ('Maths', 'Express', 'Maths', 'Express', null, 'UNCHANGED'),
  (null, null, null, null, null, 'UNCHANGED'),
  ('', '', '', '', null, 'UNCHANGED');

do $$
declare r record; bad int := 0; rules int; n int;
begin
  for r in select c.*, s.o_subject, s.o_level, s.o_stream, s.o_rule from cases c cross join lateral public.std_split_class(c.subj, c.lvl) s order by c.k loop
    if r.o_subject is distinct from r.e_subj or r.o_level is distinct from r.e_lvl or r.o_stream is distinct from r.e_stream or r.o_rule is distinct from r.e_rule then
      raise warning 'case %: (%, %) gave (%, %, %, %), expected (%, %, %, %)', r.k, r.subj, r.lvl, r.o_subject, r.o_level, r.o_stream, r.o_rule, r.e_subj, r.e_lvl, r.e_stream, r.e_rule;
      bad := bad + 1;
    end if;
  end loop;
  if bad > 0 then raise exception 'FAIL: % split cases wrong', bad; end if;
  select count(*), count(distinct e_rule) into n, rules from cases;
  raise notice 'PASS the split function gives the expected result on all % invented cases (% different rule labels)', n, rules;
  -- re-splitting a result changes nothing (a second backfill pass can never move anything again)
  select count(*) into bad from cases c cross join lateral public.std_split_class(c.subj, c.lvl) s cross join lateral public.std_split_class(s.o_subject, s.o_level) s2 where s2.o_stream is not null;
  if bad > 0 then raise exception 'FAIL: % results can be split a second time', bad; end if;
  raise notice 'PASS re-splitting any result finds nothing more';
  -- no text is lost and none invented: the letters and digits of subject + level are exactly those of subject + level + stream (a code typed in BOTH boxes is kept once)
  select count(*) into bad from cases c cross join lateral public.std_split_class(c.subj, c.lvl) s
   where s.o_stream is not null and (
     (select array_agg(ch order by ch) from regexp_split_to_table(lower(regexp_replace(coalesce(c.subj, '') || coalesce(c.lvl, ''), '[^[:alnum:]]', '', 'g')), '') ch where ch <> '')
     is distinct from
     (select array_agg(ch order by ch) from regexp_split_to_table(lower(regexp_replace(coalesce(s.o_subject, '') || coalesce(s.o_level, '') || s.o_stream || case when s.o_rule like '%+SUBJECT' then s.o_stream else '' end, '[^[:alnum:]]', '', 'g')), '') ch where ch <> ''));
  if bad > 0 then raise exception 'FAIL: % results lose or invent letters', bad; end if;
  raise notice 'PASS no result loses or invents a letter or digit';
  select count(*) into bad from cases c cross join lateral public.std_split_class(c.subj, c.lvl) s where s.o_rule like 'AMBIGUOUS%' and (s.o_subject is distinct from c.subj or s.o_level is distinct from c.lvl or s.o_stream is not null);
  if bad > 0 then raise exception 'FAIL: an ambiguous row was changed'; end if;
  raise notice 'PASS ambiguous and skipped rows come back exactly as typed (byte for byte)';
  if (select count(distinct e_rule) from cases) <> 11 then raise exception 'FAIL: the corpus misses a rule'; end if;
end $$;

-- ===================================================================== people and rows
insert into auth.users(id, email) values
  ('00000000-0000-0000-0000-0000057d0001', 'std.a@solo.test'), ('00000000-0000-0000-0000-0000057d0002', 'std.b@solo.test');
\set A '00000000-0000-0000-0000-0000057d0001'
\set B '00000000-0000-0000-0000-0000057d0002'
create temp table stu (k text primary key, id uuid);
insert into stu values ('a', gen_random_uuid()), ('b', gen_random_uuid());
insert into public.students(id, tutor_id, name, level) select id, case k when 'a' then :'A'::uuid else :'B'::uuid end, 'Pupil ' || k, 'Sec 2' from stu;
create temp table ids (k int primary key, lid uuid, sid uuid);                         -- one lesson and one slot per corpus case, all tutor A's
insert into ids select k, gen_random_uuid(), gen_random_uuid() from cases;
insert into public.recurring_slots(id, tutor_id, student_id, weekday, start_time, end_time, subject, level, rate)
  select i.sid, :'A'::uuid, (select id from stu where k = 'a'), 1, '15:00', '16:00', c.subj, c.lvl, 40 + c.k from cases c join ids i using (k);
insert into public.lessons(id, tutor_id, student_id, slot_id, lesson_date, start_time, end_time, subject, level, rate, amount, status, paid, compensation, topics, remarks)
  select i.lid, :'A'::uuid, (select id from stu where k = 'a'), i.sid, date '2026-03-02' + c.k, '15:00', '16:00', c.subj, c.lvl, 40 + c.k, 45 + c.k,
         case when c.k % 3 = 0 then 'cancelled' else 'done' end, c.k % 2 = 0, case when c.k % 3 = 0 then 5 end, 'topic ' || c.k, 'remark ' || c.k from cases c join ids i using (k);
-- tutor B owns rows too (they must never move for A, and the backfill treats them like anyone's)
insert into public.lessons(id, tutor_id, student_id, lesson_date, start_time, end_time, subject, level, rate, amount, status)
  values ('00000000-0000-0000-0000-0000057d00b1', :'B'::uuid, (select id from stu where k = 'b'), '2026-03-02', '10:00', '11:00', 'Maths G2', 'Sec 2', 40, 40, 'done');
-- rows that ALREADY have a stream (written by the new screens): the backfill must skip them even though their text looks splittable
insert into public.lessons(id, tutor_id, student_id, lesson_date, start_time, end_time, subject, level, stream, rate, amount, status)
  values ('00000000-0000-0000-0000-0000057d00c1', :'A'::uuid, (select id from stu where k = 'a'), '2026-04-01', '10:00', '11:00', 'Maths G2', 'Sec 2', 'HL', 40, 40, 'done');
create temp table before_other as
  select id, md5(row(tutor_id, student_id, slot_id, lesson_date, start_time, end_time, rate, amount, status, paid, compensation, topics, remarks, org_id, taught_by)::text) h from public.lessons where tutor_id in (:'A'::uuid, :'B'::uuid);
create temp table before_other_s as
  select id, md5(row(tutor_id, student_id, weekday, start_time, end_time, rate, active, org_id)::text) h from public.recurring_slots where tutor_id in (:'A'::uuid, :'B'::uuid);
create temp table pol_before as select md5(string_agg(tablename || '.' || policyname || '.' || cmd || '.' || coalesce(qual, '') || '.' || coalesce(with_check, ''), ';' order by tablename, policyname)) h from pg_policies where tablename in ('lessons', 'recurring_slots');

-- ===================================================================== 2. the column
do $$
declare m text;
begin
  if (select count(*) from public.lessons where tutor_id in ('00000000-0000-0000-0000-0000057d0001', '00000000-0000-0000-0000-0000057d0002') and stream is not null) <> 1 then raise exception 'FAIL: stream is not NULL by default'; end if;
  raise notice 'PASS stream is NULL unless set';
  begin update public.lessons set stream = repeat('x', 21) where id = '00000000-0000-0000-0000-0000057d00c1'; exception when check_violation then m := 'refused'; end;
  if m is distinct from 'refused' then raise exception 'FAIL: 21 characters accepted'; end if;
  m := null;
  begin update public.recurring_slots set stream = '' where id = (select sid from ids where k = 1); exception when check_violation then m := 'refused'; end;
  if m is distinct from 'refused' then raise exception 'FAIL: an empty stream accepted'; end if;
  update public.lessons set stream = repeat('x', 20) where id = '00000000-0000-0000-0000-0000057d00c1';
  update public.lessons set stream = 'HL' where id = '00000000-0000-0000-0000-0000057d00c1';
  raise notice 'PASS stream: 20 characters fine, 21 refused, empty refused (both tables)';
end $$;

-- ===================================================================== 3. the backfill
create temp table snap_l as select id, subject, level, stream from public.lessons where tutor_id in (:'A'::uuid, :'B'::uuid);
create temp table snap_s as select id, subject, level, stream from public.recurring_slots where tutor_id in (:'A'::uuid, :'B'::uuid);
-- the dry run counts and changes nothing
create temp table dry as select * from public.std_backfill_streams(true);
do $$
declare n int; expected int;
begin
  select count(*) into expected from cases c cross join lateral public.std_split_class(c.subj, c.lvl) s where s.o_stream is not null;
  select coalesce(sum(d.n), 0) into n from dry d where d.tbl = 'lessons';
  -- tutor B's invented lesson also counts, so the dry run is the corpus + 1; it also counts any older rows of the chain's other tests (they hold no code), so check "at least"
  if n < expected + 1 then raise exception 'FAIL: the dry run counts % lesson rows, expected at least %', n, expected + 1; end if;
  if exists (select 1 from snap_l s join public.lessons l using (id) where s.subject is distinct from l.subject or s.level is distinct from l.level or s.stream is distinct from l.stream) then raise exception 'FAIL: the dry run changed a lesson'; end if;
  if exists (select 1 from snap_s s join public.recurring_slots l using (id) where s.subject is distinct from l.subject or s.level is distinct from l.level or s.stream is distinct from l.stream) then raise exception 'FAIL: the dry run changed a slot'; end if;
  if (select count(*) from public.lessons_stream_backup) <> 0 then raise exception 'FAIL: the dry run wrote backup rows'; end if;
  raise notice 'PASS the dry run counts what would change (% lesson rows) and changes nothing', n;
end $$;
create temp table run1 as select * from public.std_backfill_streams(false);
do $$
declare bad int; n int;
begin
  -- every corpus row, both tables, exactly as the function says
  select count(*) into bad from cases c join ids i using (k) join public.lessons l on l.id = i.lid cross join lateral public.std_split_class(c.subj, c.lvl) s
   where l.subject is distinct from s.o_subject or l.level is distinct from s.o_level or l.stream is distinct from s.o_stream;
  if bad > 0 then raise exception 'FAIL: % lesson rows are not what the split says', bad; end if;
  select count(*) into bad from cases c join ids i using (k) join public.recurring_slots l on l.id = i.sid cross join lateral public.std_split_class(c.subj, c.lvl) s
   where l.subject is distinct from s.o_subject or l.level is distinct from s.o_level or l.stream is distinct from s.o_stream;
  if bad > 0 then raise exception 'FAIL: % slot rows are not what the split says', bad; end if;
  raise notice 'PASS every invented lesson and slot row holds exactly the expected subject / level / stream';
  -- ambiguous, multi-subject and unchanged rows: untouched, no backup
  select count(*) into bad from cases c join ids i using (k) join public.lessons l on l.id = i.lid
   where c.e_stream is null and (l.subject is distinct from c.subj or l.level is distinct from c.lvl or l.stream is not null or exists (select 1 from public.lessons_stream_backup b where b.row_id = l.id));
  if bad > 0 then raise exception 'FAIL: % ambiguous / unchanged rows were touched or backed up', bad; end if;
  raise notice 'PASS ambiguous, multi-subject and unchanged rows are exactly as typed and have no backup row';
  -- a row that already had a stream is skipped
  if (select (subject, level, stream)::text from public.lessons where id = '00000000-0000-0000-0000-0000057d00c1') <> '("Maths G2","Sec 2",HL)' then raise exception 'FAIL: a row that already had a stream was changed'; end if;
  raise notice 'PASS a row that already has a stream is skipped';
  -- tutor B's row moved too (the backfill is for everyone), and keeps its owner
  if (select (subject, level, stream)::text from public.lessons where id = '00000000-0000-0000-0000-0000057d00b1') <> '(Maths,"Sec 2",G2)' then raise exception 'FAIL: tutor B''s lesson was not split'; end if;
  -- nothing but subject / level / stream moved
  select count(*) into bad from before_other b join public.lessons l using (id) where md5(row(l.tutor_id, l.student_id, l.slot_id, l.lesson_date, l.start_time, l.end_time, l.rate, l.amount, l.status, l.paid, l.compensation, l.topics, l.remarks, l.org_id, l.taught_by)::text) <> b.h;
  if bad > 0 then raise exception 'FAIL: % lessons changed a column other than subject / level / stream (money, status, owner, date ...)', bad; end if;
  select count(*) into bad from before_other_s b join public.recurring_slots l using (id) where md5(row(l.tutor_id, l.student_id, l.weekday, l.start_time, l.end_time, l.rate, l.active, l.org_id)::text) <> b.h;
  if bad > 0 then raise exception 'FAIL: % slots changed another column', bad; end if;
  raise notice 'PASS only subject, level and stream moved (rates, amounts, status, paid, dates, owners and organisations are byte-identical)';
  -- a backup row for every changed row, with the old text
  select count(*) into bad from public.lessons l join public.lessons_stream_backup b on b.row_id = l.id where l.stream is not null and (select (subject, level) from snap_l where id = l.id) is distinct from (b.old_subject, b.old_level);
  select count(*) into n from public.lessons l where l.stream is not null and l.id not in (select row_id from public.lessons_stream_backup) and l.id <> '00000000-0000-0000-0000-0000057d00c1';
  if bad > 0 or n > 0 then raise exception 'FAIL: backup rows missing or wrong (% wrong, % missing)', bad, n; end if;
  raise notice 'PASS every changed row has a backup row with its old subject and level';
end $$;
-- run again: nothing more happens
create temp table run2 as select * from public.std_backfill_streams(false);
do $$
declare bad int;
begin
  if (select count(*) from run2) <> 0 then raise exception 'FAIL: a second backfill still found rows'; end if;
  select count(*) into bad from snap_l s join public.lessons l using (id) where l.stream is null and (s.subject is distinct from l.subject or s.level is distinct from l.level);
  if bad > 0 then raise exception 'FAIL: the second run changed rows'; end if;
  raise notice 'PASS running the backfill twice changes nothing the second time';
end $$;

-- ===================================================================== 5a. policies and who can reach what (before the undo, with the data in place)
insert into public.lessons(id, tutor_id, student_id, lesson_date, start_time, end_time, subject, rate, amount, status, stream)
  values ('00000000-0000-0000-0000-0000057d00a2', :'A'::uuid, (select id from stu where k = 'a'), '2026-05-01', '10:00', '11:00', 'Maths', 40, 40, 'done', 'G1');
create function pg_temp.as_user(p_user text) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims', json_build_object('sub', p_user, 'role', 'authenticated')::text, false);
  perform set_config('role', 'authenticated', true);
end $$;
create function pg_temp.back() returns void language plpgsql as $$ begin perform set_config('role', 'postgres', true); perform set_config('request.jwt.claims', '', false); end $$;
do $$
declare n int; m text; centre_tutor uuid; ok_ctr int;
begin
  -- solo tutor B: sees only own rows (and only own stream), can write own stream, cannot touch A's
  perform pg_temp.as_user('00000000-0000-0000-0000-0000057d0002');
  select count(*) into n from public.lessons where stream is not null;
  if n <> 1 then perform pg_temp.back(); raise exception 'FAIL: tutor B sees % rows with a stream, expected only own 1', n; end if;
  update public.lessons set stream = 'G2' where id = '00000000-0000-0000-0000-0000057d00b1';   -- (same value: the undo test below needs the row as the backfill left it)
  update public.lessons set stream = 'ZZ' where id = '00000000-0000-0000-0000-0000057d00a2';
  get diagnostics n = row_count;
  if n <> 0 then perform pg_temp.back(); raise exception 'FAIL: tutor B changed tutor A''s lesson stream'; end if;
  begin insert into public.lessons(tutor_id, student_id, lesson_date, start_time, end_time, subject, rate, amount, status, stream)
        values ('00000000-0000-0000-0000-0000057d0001', (select id from stu where k = 'a'), '2026-05-02', '10:00', '11:00', 'Maths', 40, 40, 'done', 'G2'); m := 'allowed';
  exception when others then m := 'refused'; end;
  if m <> 'refused' then perform pg_temp.back(); raise exception 'FAIL: tutor B wrote a lesson with a stream into tutor A''s account'; end if;
  begin perform 1 from public.lessons_stream_backup; m := 'readable'; exception when insufficient_privilege then m := 'denied'; end;
  if m <> 'denied' then perform pg_temp.back(); raise exception 'FAIL: a signed-in tutor can read the backup table (%)', m; end if;
  begin perform 1 from public.recurring_slots_stream_backup; m := 'readable'; exception when insufficient_privilege then m := 'denied'; end;
  if m <> 'denied' then perform pg_temp.back(); raise exception 'FAIL: a signed-in tutor can read the slot backup table'; end if;
  begin perform count(*) from public.std_backfill_streams(false); m := 'allowed'; exception when insufficient_privilege then m := 'denied'; end;
  if m <> 'denied' then perform pg_temp.back(); raise exception 'FAIL: a signed-in tutor can run the backfill'; end if;
  perform pg_temp.back();
  -- solo tutor A sees own rows
  perform pg_temp.as_user('00000000-0000-0000-0000-0000057d0001');
  select count(*) into n from public.lessons where stream is not null;
  perform pg_temp.back();
  if n < 5 then raise exception 'FAIL: tutor A sees only % own rows with a stream', n; end if;
  raise notice 'PASS solo tutors: own rows only (read and write), no write into another account, the backup tables and the backfill are closed to signed-in users';
  -- a centre tutor still has NO table access: a centre lesson with a stream stays invisible to them
  select mm.user_id into centre_tutor from public.memberships mm where mm.org_id = t.id('centre') and mm.role = 'tutor' and mm.status = 'active' and mm.user_id is not null
    and not exists (select 1 from public.lessons l where l.tutor_id = mm.user_id) and not exists (select 1 from public.recurring_slots r where r.tutor_id = mm.user_id)   -- a tutor with no solo rows of their own (was a random pick: flaky)
    order by mm.user_id limit 1;
  if centre_tutor is null then raise exception 'FAIL (test setup): no active centre tutor in the chain'; end if;
  insert into public.lessons(id, tutor_id, org_id, student_id, lesson_date, start_time, end_time, subject, rate, amount, status, stream, taught_by)
    select '00000000-0000-0000-0000-0000057d00d1', (select m.user_id from public.memberships m where m.org_id = o.id and m.role = 'owner' limit 1), o.id, (select id from public.students where org_id = o.id limit 1), '2026-05-03', '10:00', '11:00', 'Maths', 55, 55, 'scheduled', 'Core',
           (select id from public.memberships where user_id = centre_tutor and org_id = o.id limit 1)
    from public.organisations o where o.id = t.id('centre');
  perform pg_temp.as_user(centre_tutor::text);
  select count(*) into n from public.lessons;
  select count(*) into ok_ctr from public.recurring_slots;
  perform pg_temp.back();
  if n <> 0 or ok_ctr <> 0 then raise exception 'FAIL: a centre tutor can read % lessons / % slots directly', n, ok_ctr; end if;
  raise notice 'PASS a centre tutor still has no table access (a centre lesson with a stream is invisible to them)';
  delete from public.lessons where id = '00000000-0000-0000-0000-0000057d00d1';
  -- the functions are closed to anon and to signed-in users
  if has_function_privilege('anon', 'public.std_backfill_streams(boolean)', 'execute') or has_function_privilege('authenticated', 'public.std_backfill_streams(boolean)', 'execute')
     or has_function_privilege('anon', 'public.std_split_class(text,text)', 'execute') or has_function_privilege('authenticated', 'public.std_split_class(text,text)', 'execute') then
    raise exception 'FAIL: a std_ function is executable by anon / signed-in users';
  end if;
  -- the centre tutor's functions still answer with an explicit column list that has no stream (bundle 3 adds it on purpose)
  if exists (select 1 from pg_proc p where p.pronamespace = 'public'::regnamespace and p.proname in ('tutor_my_lessons', 'tutor_my_requests', 'tutor_my_pay', 'tutor_my_pay_month')
                and (pg_get_function_result(p.oid) ilike '%stream%')) then
    raise exception 'FAIL: a tutor_my_* function now returns stream (this bundle must not change them)';
  end if;
  raise notice 'PASS the std_ functions are closed to anon / signed-in users and tutor_my_* answers are unchanged';
  delete from public.lessons where id = '00000000-0000-0000-0000-0000057d00a2';
end $$;

-- ===================================================================== 4. the undo
-- rows edited after the migration, and rows made by the new screens, to prove no typed text is lost
update public.lessons set topics = 'edited after' where id = (select lid from ids where k = 12);                         -- ('Maths','Sec 4 G3'): still restorable, only a non-text column moved
update public.lessons set subject = 'Maths (edited)' where id = (select lid from ids where k = 1);                       -- subject edited after the move: must keep it, stream folded
update public.lessons set level = 'Sec 3' where id = (select lid from ids where k = 2);                                  -- level edited after the move
insert into public.lessons(id, tutor_id, student_id, lesson_date, start_time, end_time, subject, level, stream, rate, amount, status)
  values ('00000000-0000-0000-0000-0000057d00e1', :'A'::uuid, (select id from stu where k = 'a'), '2026-06-01', '10:00', '11:00', 'Maths', 'Sec 2', 'G2', 40, 40, 'done'),
         ('00000000-0000-0000-0000-0000057d00e2', :'A'::uuid, (select id from stu where k = 'a'), '2026-06-02', '10:00', '11:00', 'Maths', null, 'Extended', 40, 40, 'done'),
         ('00000000-0000-0000-0000-0000057d00e3', :'A'::uuid, (select id from stu where k = 'a'), '2026-06-03', '10:00', '11:00', 'Maths', '  ', 'HL', 40, 40, 'done');
insert into public.recurring_slots(id, tutor_id, student_id, weekday, start_time, end_time, subject, level, stream, rate)
  values ('00000000-0000-0000-0000-0000057d00f1', :'A'::uuid, (select id from stu where k = 'a'), 2, '10:00', '11:00', 'Maths', 'Sec 2', 'G1', 40);
create temp table at_undo as select id, subject, level, stream from public.lessons where tutor_id in (:'A'::uuid, :'B'::uuid);
create temp table at_undo_s as select id, subject, level, stream from public.recurring_slots where tutor_id in (:'A'::uuid, :'B'::uuid);
\i db/migration_year_stream_down.sql
do $$
declare bad int; r record;
begin
  if exists (select 1 from information_schema.columns where table_schema = 'public' and table_name in ('lessons', 'recurring_slots') and column_name = 'stream') then raise exception 'FAIL: the stream column is still there after the undo'; end if;
  if to_regclass('public.lessons_stream_backup') is not null or to_regclass('public.recurring_slots_stream_backup') is not null then raise exception 'FAIL: a backup table survived the undo'; end if;
  if to_regprocedure('public.std_split_class(text,text)') is not null or to_regprocedure('public.std_backfill_streams(boolean)') is not null then raise exception 'FAIL: a function survived the undo'; end if;
  -- untouched rows: the ORIGINAL text, byte for byte (compare with the corpus)
  select count(*) into bad from cases c join ids i using (k) join public.lessons l on l.id = i.lid
   where i.k not in (1, 2) and (l.subject is distinct from c.subj or l.level is distinct from c.lvl);
  if bad > 0 then raise exception 'FAIL: % lesson rows did not get their original text back', bad; end if;
  select count(*) into bad from cases c join ids i using (k) join public.recurring_slots l on l.id = i.sid where l.subject is distinct from c.subj or l.level is distinct from c.lvl;
  if bad > 0 then raise exception 'FAIL: % slot rows did not get their original text back', bad; end if;
  if (select (subject, level)::text from public.lessons where id = '00000000-0000-0000-0000-0000057d00b1') <> '("Maths G2","Sec 2")' then raise exception 'FAIL: tutor B''s row did not get its text back'; end if;
  raise notice 'PASS the undo gives every untouched row its original subject and level back, byte for byte (both tables)';
  -- edited / new rows keep all their text
  if (select (subject, level)::text from public.lessons where id = (select lid from ids where k = 1)) <> '("Maths (edited)",G2)' then raise exception 'FAIL: an edited subject was lost or the stream was not folded'; end if;
  if (select (subject, level)::text from public.lessons where id = (select lid from ids where k = 2)) <> '(Maths,"Sec 3 G3")' then raise exception 'FAIL: an edited level was lost'; end if;
  if (select (subject, level)::text from public.lessons where id = '00000000-0000-0000-0000-0000057d00e1') <> '(Maths,"Sec 2 G2")' then raise exception 'FAIL: year + stream not folded'; end if;
  if (select (subject, level)::text from public.lessons where id = '00000000-0000-0000-0000-0000057d00e2') <> '(Maths,Extended)' then raise exception 'FAIL: a stream with no level not folded'; end if;
  if (select (subject, level)::text from public.lessons where id = '00000000-0000-0000-0000-0000057d00e3') <> '(Maths,HL)' then raise exception 'FAIL: a blank level was not replaced by the stream'; end if;
  if (select (subject, level)::text from public.recurring_slots where id = '00000000-0000-0000-0000-0000057d00f1') <> '(Maths,"Sec 2 G1")' then raise exception 'FAIL: a slot with a stream was not folded'; end if;
  if (select (subject, level)::text from public.lessons where id = '00000000-0000-0000-0000-0000057d00c1') <> '("Maths G2","Sec 2 HL")' then raise exception 'FAIL: a row made by the new screens lost its stream'; end if;
  raise notice 'PASS rows edited after the move or made by the new screens keep ALL their text (the stream is folded into the level box)';
  -- nothing else moved in the undo (money, dates, owners)
  select count(*) into bad from before_other b join public.lessons l using (id) where md5(row(l.tutor_id, l.student_id, l.slot_id, l.lesson_date, l.start_time, l.end_time, l.rate, l.amount, l.status, l.paid, l.compensation, l.topics, l.remarks, l.org_id, l.taught_by)::text) <> b.h
    and l.id <> (select lid from ids where k = 12);
  if bad > 0 then raise exception 'FAIL: the undo changed another column of % lessons', bad; end if;
  raise notice 'PASS the undo moved nothing but subject and level';
end $$;
\i db/migration_year_stream_down.sql
do $$ begin raise notice 'PASS the undo runs twice without error'; end $$;

-- ===================================================================== and forward again (the shipped state), twice
\i db/migration_year_stream.sql
\i db/migration_year_stream.sql
do $$
declare bad int;
begin
  select count(*) into bad from cases c join ids i using (k) join public.lessons l on l.id = i.lid cross join lateral public.std_split_class(c.subj, c.lvl) s
   where i.k not in (1, 2, 12) and (l.subject is distinct from s.o_subject or l.level is distinct from s.o_level or l.stream is distinct from s.o_stream);
  if bad > 0 then raise exception 'FAIL: % lesson rows differ after undo + migrate again', bad; end if;
  -- the rows the new screens wrote before the undo came back as old-style text ("Sec 2 G2" in the level box): the SECOND migration reads them like any old row
  if (select (subject, level, stream)::text from public.lessons where id = '00000000-0000-0000-0000-0000057d00e1') <> '(Maths,"Sec 2",G2)' then raise exception 'FAIL: migrate-again did not split a folded row'; end if;
  if (select (subject, level, stream)::text from public.lessons where id = '00000000-0000-0000-0000-0000057d00e3') <> '(Maths,,HL)' then raise exception 'FAIL: migrate-again on a stream-only level'; end if;
  if (select h from pol_before) is distinct from (select md5(string_agg(tablename || '.' || policyname || '.' || cmd || '.' || coalesce(qual, '') || '.' || coalesce(with_check, ''), ';' order by tablename, policyname)) from pg_policies where tablename in ('lessons', 'recurring_slots')) then
    raise exception 'FAIL: the row-level security policies of lessons / recurring_slots changed (migration, undo, migration)';
  end if;
  raise notice 'PASS undo + migrate again works (a folded row is split again), and the policies of lessons and recurring_slots are identical before, after the undo and after the second migration';
end $$;
