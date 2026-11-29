-- INVENTED data in the PRE-ORGANISATION shape (db/baseline_2026-11.sql), for the go-live rehearsal ONLY (tests/sql/live_rehearsal.sh).
-- No real names, phones or emails: logins end in @rehearsal.invalid (NOT the demo-login domain DEV uses: the live pack refuses a database with demo logins, because that is DEV).
-- psql -v scale=1 -f ... : scale multiplies the number of students per tutor and lesson weeks (scale=1 is a small realistic set, 20 is a stress run).
\if :{?scale}
\else
\set scale 1
\endif
select set_config('td.scale', :'scale', false) \gset
do $$
declare
  sc int := current_setting('td.scale')::int;
  names text[] := array['Aster','Birch','Cedar','Dune','Ember','Fern'];
  uid uuid; sid uuid; slot uuid; i int; j int; k int; d date;
begin
  for i in 1..6 loop
    uid := ('aaaaaaaa-0000-0000-0000-00000000000' || i)::uuid;
    insert into auth.users(id, email, created_at) values (uid, lower(names[i]) || '.tutor@rehearsal.invalid', now() - (i * 40 || ' days')::interval);  -- the sign-up trigger creates the profile
    update public.profiles set full_name = names[i] || ' Tutor', business_name = case when i % 2 = 0 then names[i] || ' Learning' end,
           invoice_prefix = case when i % 2 = 0 then upper(left(names[i],2)) else 'INV' end,
           paynow_type = 'mobile', paynow_id = '8' || lpad((1000000 + i)::text, 7, '0') where id = uid;
    for j in 1..(case when i = 6 then 5 else 4 + i * 2 end) * sc loop            -- tutor 6 has exactly 5 students (the free limit)
      sid := gen_random_uuid();
      insert into public.students(id, tutor_id, name, level, contact, recipient_name, kind, active, end_date, created_at, location, pay_by_bank)
      values (sid, uid, 'Student ' || i || '-' || j, (array['P4','P5','P6','Sec 1','Sec 3','JC1'])[1 + (j % 6)],
              case when j % 5 = 0 then null else '9' || lpad((2000000 + i * 1000 + (j / 2))::text, 7, '0') end,    -- siblings share a phone, some have none
              case when j % 3 = 0 then 'Parent ' || i || '-' || j end, case when j % 7 = 0 then 'pair' else 'individual' end,
              j % 9 <> 0, case when j % 9 = 0 then current_date - 30 end, now() - (j * 5 || ' days')::interval, case when j % 4 = 0 then 'Online' end, j % 8 = 0);
      slot := gen_random_uuid();
      insert into public.recurring_slots(id, tutor_id, student_id, weekday, start_time, end_time, subject, rate, active, level)
      values (slot, uid, sid, j % 7, make_time(15 + j % 4, 0, 0), make_time(16 + j % 4, 0, 0), (array['Math','Science','English'])[1 + j % 3], 40 + (j % 5) * 5, j % 9 <> 0, 'P6');
      for k in 0..(11 * sc) loop                                                      -- weekly lessons, past 12 weeks (x scale)
        d := current_date - (k * 7);
        insert into public.lessons(tutor_id, student_id, slot_id, lesson_date, start_time, end_time, subject, rate, amount, status, paid, paid_date, compensation, one_off, remarks, slot_date)
        values (uid, sid, slot, d, make_time(15 + j % 4, 0, 0), make_time(16 + j % 4, 0, 0), 'Math', 40 + (j % 5) * 5, 40 + (j % 5) * 5,
                case when k % 11 = 5 then 'cancelled' else 'done' end, k > 3 and k % 4 <> 0, case when k > 3 and k % 4 <> 0 then d + 3 end,
                case when k % 11 = 5 and j % 2 = 0 then 20 end, k = 7 and j % 4 = 0, case when k = 2 then 'Good progress' end, d);
      end loop;
      if j % 3 = 0 then
        insert into public.lessons(tutor_id, student_id, lesson_date, start_time, end_time, subject, rate, amount, status, one_off)   -- an ad-hoc lesson with no slot
        values (uid, sid, current_date - 2, '10:00', '11:00', 'Math', 50, 50, 'scheduled', true);
      end if;
      if j % 2 = 0 then
        insert into public.exams(tutor_id, student_id, subject, exam_date, topics, assessment_type, score, max_score)
        values (uid, sid, 'Math', current_date + 20 + j, 'Fractions', 'Mid-year', case when j % 4 = 0 then 62 end, 100);
      end if;
      if j % 3 = 1 then
        insert into public.invoices(tutor_id, student_id, invoice_no, issued_date, total, status, data, paid_date)
        values (uid, sid, 'INV-' || lpad((i * 1000 + j)::text, 5, '0'), current_date - 20, 180, case when j % 2 = 0 then 'paid' else 'issued' end,
                '{"html":"<p>invented invoice</p>","lesson_ids":[]}', case when j % 2 = 0 then current_date - 10 end);
      end if;
    end loop;
    for j in 1..3 loop
      insert into public.materials(owner_id, subject, level, topic, title, file_path, size_bytes) values (uid, 'Math', 'P6', 'Topic ' || j, 'Worksheet ' || j, uid || '/w' || j || '.pdf', 1000 * j);
    end loop;
    if i = 1 then insert into public.gcal_links(tutor_id, google_email, refresh_enc) values (uid, 'aster.cal@rehearsal.invalid', 'ZmFrZQ=='); end if;
    insert into public.client_errors(tutor_id, kind, message) values (uid, 'js', 'invented error ' || i) on conflict do nothing;
  end loop;
  -- one more login that never created anything (a sign-up with no data) and one with a profile but no students
  insert into auth.users(id, email, created_at) values ('bbbbbbbb-0000-0000-0000-000000000001', 'idle.tutor@rehearsal.invalid', now() - interval '3 days');
end $$;
