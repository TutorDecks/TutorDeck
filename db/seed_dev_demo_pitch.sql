-- =====================================================================================================
-- PITCH DEMO CENTRE FOR THE DEV DATABASE ONLY (project tuzxsqkfzrjssnpcoale). NEVER run this on the live project.
-- "Bright Path Learning Centre": a fictional tuition centre for showing TutorDeck to other centres. Everything is invented
-- (@example.test logins, +65 8000 xxxx numbers, made-up names). The "Test version · dummy data only" tab stays on.
--   bp.owner@example.test    owner                         bp.admin@example.test   staff (every staff permission)
--   bp.tutor1 … bp.tutor5@example.test   the five tutors   password for all seven:  Demo-Pass-2026
-- ~58 students in 25 families (Pri 5 to Sec 4 and JC 1/IB 1), 5 tutors, a weekly timetable and ~8 weeks of lessons around TODAY,
-- invoices (issued, paid, part-paid, overdue, drafts), deposits, make-up credits, a trial, pending charges, a tutor pay run and a few
-- WhatsApp messages in test mode. Dates are generated from today in the centre's time zone, so re-run it before a pitch to make it current.
--
-- Needs: the whole migration chain up to b14_fix AND db/seed_dev_demo.sql (the base demo logins). It REFUSES (writes nothing) otherwise.
-- Safe to run again: PART 1 first removes the previous Bright Path centre (found by its fixed owner login id, never by name alone) and the
-- seven demo logins, and nothing outside that centre. The other demo centre is never touched.
-- Guide: docs/pitch/DEMO-SCRIPT.md.   Pack for the SQL editor: docs/orchestrator/dev-apply-pack-pitch.sql (this file in parts).
-- Every DELETE has a WHERE (the Supabase API refuses one without).
-- =====================================================================================================

-- ==== PART 1 of 6: guard, remove the previous Bright Path centre, logins, centre, settings, tutors ====
do $p1$
declare
  owner_id  constant uuid := '00000000-0000-0000-0000-00000000b101';
  admin_id  constant uuid := '00000000-0000-0000-0000-00000000b102';
  c uuid; old_c uuid; r record; n int; today date := (now() at time zone 'Asia/Singapore')::date;
  settings constant jsonb := $bpjson${"schema_version":1,"preset":"centre","profile":{"legal_name":"Bright Path Learning Centre Pte. Ltd.","trading_name":"Bright Path Learning Centre","uen":"","address":"1 Example Road, Singapore 000000","logo_path":null,"brand_color":"#0F766E","gst_registered":false,"gst_number":"","gst_rate_bp":900,"gst_inclusive":false,"timezone":"Asia/Singapore","currency":"SGD","invoice_prefix":"BPL","next_invoice_number":1,"reply_to_email":"hello@example.test"},"calendar":{"skip_holidays":true},"billing":{"starts_from":"","model":"postpaid_lessons","fixed_period":"month","pay_per_lesson_grouping":"lesson","low_balance_credits":2,"credit_expiry_days":0,"credits":{"rule":"one_per_missed","earn_absences":"notice_only","earn_tutor_cancel":"staff_decide","earn_holiday":false,"grant_by":"manage_timetable","book_by":"manage_timetable","makeup_price":"free"},"absences":{"mode":"charged_unless_notice","notice_hours":24},"makeups":{"allowed":true,"per_period":2,"uses_credit":false},"proration":"by_remaining","sibling_discount":{"type":"none","percent_bp":1000,"fixed_cents":500},"adhoc_discounts":true,"one_off_fees":{"registration_cents":0,"deposit_cents":6000,"materials_cents":0},"trials":{"charged":false},"deposit":{"mode":"fixed","percent_bp":5000,"taxable":false,"due":"with_first_invoice","waived_by":"owner","top_up":false,"release":"admin_decides","forfeit_notice_days":0,"set_off_unpaid":false,"final_month":false,"refund_approved_by":"owner","refund_started_by":"issue_invoices"},"late_fee":{"enabled":true,"repeat":"once","type":"fixed","amount_cents":1000,"percent_bp":500,"after_days":7,"cap_cents":0,"show_as":"own_invoice","waived_by":"owner"}},"invoicing":{"grouping":"family","generate":{"mode":"day_of_month","day":1,"days_before":7},"due_days":7,"review_before_sending":true,"delivery":{"share_link":true},"whatsapp_template":"Hi {name}, this is {centre}. Invoice {number} for {amount} is due on {due_date}.\nYou can see it and pay by PayNow here: {link}\nThank you!"},"email":{"mode":"off","receipts":false,"late_fee_notice":false,"reminders":{"enabled":false,"first_after_days":3,"repeat_days":7,"max_count":3},"daily_cap":200,"per_hour":60,"templates":{"invoice":{"subject":"","body":""},"receipt":{"subject":"","body":""},"reminder":{"subject":"","body":""},"late_fee":{"subject":"","body":""}}},"whatsapp":{"enabled":true,"test_mode":true,"lesson_reminder":{"enabled":true,"hours_before":24},"invoice":{"mode":"staff_send"},"overdue":{"enabled":true,"first_after_days":3,"repeat_days":7,"max_count":3},"receipt":{"enabled":false},"absence":{"enabled":false},"staff_alert":{"enabled":false,"number":"","on_move":true,"on_cancel":true,"on_add":true},"quiet_hours":{"enabled":true,"from":"21:00","to":"08:00"},"daily_cap":100,"per_hour":30,"templates":{"lesson_reminder":{"name":"","language":"","vars":[]},"invoice":{"name":"","language":"","vars":[]},"overdue":{"name":"","language":"","vars":[]},"receipt":{"name":"","language":"","vars":[]},"absence":{"name":"","language":"","vars":[]},"staff_alert":{"name":"","language":"","vars":[]}}},"payments":{"modes":["manual_paynow"],"paynow":{"type":"uen","id":"T00XX0000A"},"statement_bank":"custom","statement":{"auto_confirm":"exact_only","window_before_days":7,"window_after_days":90},"hitpay":{"paynow":true,"cards":false},"gateway_fees":"absorb","partial_payments":true,"overpayments":"credit"},"lessons":{"class_type":"both","timetable_editing":"admin_only","tutors_edit":{"postpone":true,"cancel":false,"weekly_slots":false,"generate":false,"one_off":false,"link":false},"min_notice_hours":24,"max_changes_per_month":0,"request_expiry_days":14,"notify_family":"list_for_admin","attendance_by":"tutor","attendance_window_days":14,"backfill_allowed_days":31,"cancellations_marked_by":"admin","compensation_entered_by":"admin","trials_flagged_by":"admin","remarks":{"required":false,"deadline_hours":24,"visibility":"admin_only"},"missed_remarks_reminders":true,"replacement_tutors":true,"auto_assign_tutors":true,"tutors_see_parent_contact":false},"tutor_edit":{"change_notice_days":7,"stop_notice_days":14,"inside_notice":"request"},"tutors":{"may_contact_parents":"off","leave_min_notice_days":0,"leave_requires_pay_settled":"warn"},"tutor_pay":{"mode":"full","payable_when":"parent_paid","rate_model":"per_hour","percent_base":"billed_after_discounts","part_payments":"after_full","cancelled_lessons":"pay_if_charged","group_count":"attended","adjustments":true,"cycle":{"cutoff_day":31,"pay_day":7},"payout_method":"manual_list","tutors_see_own_pay":"per_lesson_and_total"},"data":{}}$bpjson$;
begin
  -- ---------------------------------------------------------------- 1. guard: this must be the DEV demo database
  if to_regclass('public.organisations') is null or to_regclass('public.memberships') is null or to_regclass('public.wa_connections') is null or to_regclass('public.makeup_credits') is null then
    raise exception 'REFUSED: this database has no organisation / WhatsApp / make-up credit tables. The pitch seed is for the DEV project after bundle 14''s pack.'; end if;
  if not exists (select 1 from pg_proc where pronamespace = 'public'::regnamespace and proname = 'family_must_exist' and prosrc like '%B14-FIX%') then
    raise exception 'REFUSED: bundle 14 (b14_fix) is not on this database. Apply the DEV packs first.'; end if;
  select count(*) into n from organisations o
   where o.kind = 'centre'
     and exists (select 1 from memberships m join auth.users u on u.id = m.user_id where m.org_id = o.id and m.role = 'owner' and m.status = 'active' and u.email = 'centre.owner@example.test')
     and exists (select 1 from memberships m join auth.users u on u.id = m.user_id where m.org_id = o.id and m.role = 'tutor' and m.status = 'active' and u.email = 'tutor.one@example.test');
  if n = 0 then raise exception 'REFUSED: the base demo (db/seed_dev_demo.sql: centre.owner@ / tutor.one@example.test) is not on this database. This is not the DEV demo database.'; end if;
  if exists (select 1 from organisations o where o.kind = 'centre' and exists (select 1 from memberships m join auth.users u on u.id = m.user_id where m.org_id = o.id and u.email not like '%@example.test')) then
    raise exception 'REFUSED: a centre on this database has a member whose login is not an @example.test address. This does not look like the DEV demo database.'; end if;

  -- ---------------------------------------------------------------- 2. remove the previous Bright Path centre (only the one this seed made)
  select o.id into old_c from organisations o
   where o.kind = 'centre' and o.trading_name = 'Bright Path Learning Centre' and exists (select 1 from memberships m where m.org_id = o.id and m.user_id = owner_id and m.role = 'owner');
  if old_c is not null then
    if exists (select 1 from memberships m join auth.users u on u.id = m.user_id where m.org_id = old_c and u.email not like '%@example.test') then
      raise exception 'REFUSED: the Bright Path centre has a member whose login is not an @example.test address.'; end if;
    if exists (select 1 from org_subscriptions x where x.org_id = old_c and x.stripe_subscription_id is not null) then
      raise exception 'REFUSED: the Bright Path centre has a Stripe subscription.'; end if;
    -- the way the app removes a whole organisation: a transaction-local flag unlocks the append-only tables for THIS organisation's rows only
    perform set_config('td.deleting_org', old_c::text, true);
    perform set_config('td.skip_audit', '1', true);
    delete from organisations where id = old_c;                      -- cascades through every table with an on-delete-cascade key
    for r in select * from org_owned_columns() loop                   -- whatever has no key to organisations (audit log, …)
      execute format('delete from public.%I where %I = $1', r.tbl, r.col) using old_c;
    end loop;
    perform set_config('td.deleting_org', '', true);
    perform set_config('td.skip_audit', '', true);
    raise notice 'The previous Bright Path centre (%) was removed.', old_c;
  end if;
  -- (each login's own solo organisation goes with the login: the sign-up safety net, org_before_user_delete)
  delete from auth.identities where user_id in (select id from auth.users where email like 'bp.%@example.test' and id::text like '00000000-0000-0000-0000-00000000b1%');
  delete from auth.users where email like 'bp.%@example.test' and id::text like '00000000-0000-0000-0000-00000000b1%';

  -- ---------------------------------------------------------------- 3. the seven logins (confirmed email logins; the sign-up trigger gives each a profile)
  for r in select * from (values ('00000000-0000-0000-0000-00000000b101'::uuid, 'bp.owner@example.test', 'Bright Path Owner'), ('00000000-0000-0000-0000-00000000b102', 'bp.admin@example.test', 'Bright Path Admin'),
      ('00000000-0000-0000-0000-00000000b111', 'bp.tutor1@example.test', 'Priscilla Wan'), ('00000000-0000-0000-0000-00000000b112', 'bp.tutor2@example.test', 'Daniel Koh'),
      ('00000000-0000-0000-0000-00000000b113', 'bp.tutor3@example.test', 'Aisha Rahman'), ('00000000-0000-0000-0000-00000000b114', 'bp.tutor4@example.test', 'Jeremy Tay'),
      ('00000000-0000-0000-0000-00000000b115', 'bp.tutor5@example.test', 'Sharon Ow')) v(id, email, name) loop
    insert into auth.users(instance_id, id, aud, role, email, encrypted_password, email_confirmed_at, confirmation_token, recovery_token, email_change_token_new,
        email_change, email_change_token_current, reauthentication_token, phone_change, phone_change_token, raw_app_meta_data, raw_user_meta_data, created_at, updated_at)
    values ('00000000-0000-0000-0000-000000000000', r.id, 'authenticated', 'authenticated', r.email, extensions.crypt('Demo-Pass-2026', extensions.gen_salt('bf')), now(),
        '', '', '', '', '', '', '', '', '{"provider":"email","providers":["email"]}', jsonb_build_object('full_name', r.name, 'email_verified', true), now(), now());
    insert into auth.identities(id, user_id, identity_data, provider, provider_id, last_sign_in_at, created_at, updated_at)
    values (gen_random_uuid(), r.id, jsonb_build_object('sub', r.id::text, 'email', r.email, 'email_verified', true, 'phone_verified', false), 'email', r.id::text, now(), now(), now());
  end loop;

  -- ---------------------------------------------------------------- 4. the centre (launched), its settings, staff and tutors
  perform set_config('request.jwt.claims', json_build_object('sub', owner_id, 'role', 'authenticated')::text, false);
  c := public.org_create_centre('Bright Path Learning Centre', settings);
  -- The past invoices, late fees and tutor pay read the settings in force on THEIR dates, so the same settings are also saved with an old start day.
  -- A centre that is still in "setup" (which it is, right after org_create_centre) is the only state that allows a back-dated save.
  perform org_save_settings(c, settings, today - 200);
  update organisations set status = 'active', setup_step = 10 where id = c;
  insert into memberships(org_id, user_id, display_name, role, permissions, status)
    select c, u.id, v.name, v.role, coalesce(v.perms, '{}'::text[]), 'active'
    from (values ('bp.admin@example.test', 'Bright Path Admin', 'staff', array['manage_timetable','manage_students','manage_tutors','issue_invoices','record_payments','view_revenue','run_tutor_pay','view_audit_log']),
                 ('bp.tutor1@example.test', 'Priscilla Wan', 'tutor', null::text[]), ('bp.tutor2@example.test', 'Daniel Koh', 'tutor', null),
                 ('bp.tutor3@example.test', 'Aisha Rahman', 'tutor', null), ('bp.tutor4@example.test', 'Jeremy Tay', 'tutor', null),
                 ('bp.tutor5@example.test', 'Sharon Ow', 'tutor', null)) v(email, name, role, perms)
    join auth.users u on u.email = v.email;

  -- ---------------------------------------------------------------- 5. tutor pay rates (per hour, from long ago; each with a reason)
  for r in select m.id as mid, case u.email when 'bp.tutor1@example.test' then 2800 when 'bp.tutor2@example.test' then 3200 when 'bp.tutor3@example.test' then 3200
                                           when 'bp.tutor4@example.test' then 4000 else 4200 end as cents
             from memberships m join auth.users u on u.id = m.user_id where m.org_id = c and m.role = 'tutor' loop
    perform centre_tutor_rate_set(c, r.mid, null, null, 'per_hour', r.cents, null, today - 200, 'Starting rate (demo)');
  end loop;
  perform set_config('request.jwt.claims', '', false);
  raise notice 'Bright Path Learning Centre created (%).', c;
end $p1$;

-- ==== PART 2 of 6: 25 families and 58 students (Pri 5 to Sec 4, JC 1, IB 1; streams G1-G3) ====
do $p2$
declare
  owner_id constant uuid := '00000000-0000-0000-0000-00000000b101';
  c uuid; r record; fam record; i int := 0; f int; k int; fam_size int[] := array[1,1,1,1,1,1, 2,2,2,2,2,2,2, 3,3,3,3,3,3,3,3,3,3, 4,4];
  surnames text[] := array['Tan','Lim','Lee','Ng','Wong','Chua','Ong','Goh','Teo','Koh','Chong','Yeo','Sim','Ho','Low','Tay','Soh','Chew','Pillai','Rahman','Ismail','Nair','Menon','Gill','Hassan'];
  given text[] := array['Ethan','Chloe','Aiden','Mei Ling','Ravi','Sophie','Daniel','Priya','Hao Yu','Nur Aisyah','Isaac','Grace','Jun Wei','Emma','Marcus','Zara','Wei Jie','Olivia','Arjun','Kayla',
    'Ryan','Siti','Jia Hui','Noah','Anya','Darren','Farah','Lucas','Shu Min','Imran','Hannah','Kai Xiang','Tara','Jonathan','Ananya','Zachary','Natalie','Haziq','Bernice','Dylan',
    'Rachel','Aaron','Sofia','Gabriel','Lin Yi','Kavya','Matthew','Alicia','Jayden','Mira','Elijah','Yu Xuan','Rohan','Clara','Benjamin','Dhruv','Amelia','Zhi Hao'];
  levels text[] := array['Pri 5','Pri 5','Pri 5','Pri 5','Pri 5','Pri 5','Pri 5','Pri 5',
    'Pri 6','Pri 6','Pri 6','Pri 6','Pri 6','Pri 6','Pri 6','Pri 6','Pri 6',
    'Sec 1 G3','Sec 1 G3','Sec 1 G3','Sec 1 G3','Sec 1 G3','Sec 1 G2','Sec 1 G2','Sec 1 G1',
    'Sec 2 G3','Sec 2 G3','Sec 2 G3','Sec 2 G3','Sec 2 G2','Sec 2 G2','Sec 2 G2','Sec 2 G1',
    'Sec 3 G3','Sec 3 G3','Sec 3 G3','Sec 3 G3','Sec 3 G2','Sec 3 G2','Sec 3 G2','Sec 3 G2',
    'Sec 4 G3','Sec 4 G3','Sec 4 G3','Sec 4 G3','Sec 4 G3','Sec 4 G2','Sec 4 G2','Sec 4 G2','Sec 4 G1',
    'JC 1','JC 1','JC 1','JC 1','IB 1','IB 1','IB 1','IB 1'];
  hid uuid; gj jsonb; res jsonb; sname text; lvl text; nm text; ph text; sid uuid;
begin
  select o.id into c from organisations o where o.kind = 'centre' and o.trading_name = 'Bright Path Learning Centre'
     and exists (select 1 from memberships m where m.org_id = o.id and m.user_id = owner_id and m.role = 'owner');
  if c is null then raise exception 'REFUSED: PART 1 has not been run (no Bright Path centre).'; end if;
  if exists (select 1 from memberships m join auth.users u on u.id = m.user_id where m.org_id = c and u.email not like '%@example.test') then
    raise exception 'REFUSED: the Bright Path centre has a member whose login is not an @example.test address.'; end if;
  if exists (select 1 from students where org_id = c) then raise exception 'REFUSED: the students are already there (run PART 1 again to start over).'; end if;
  perform set_config('request.jwt.claims', json_build_object('sub', owner_id, 'role', 'authenticated')::text, false);
  for f in 1..25 loop
    sname := surnames[f]; hid := null;
    for k in 1..fam_size[f] loop
      i := i + 1;
      lvl := levels[((i * 11) % 58) + 1];                                        -- 11 and 58 share no factor: every level is used once, siblings land on different years
      nm := given[i] || ' ' || sname;
      if hid is null then
        ph := '+65 8000 ' || lpad((4000 + f * 7)::text, 4, '0');
        gj := jsonb_build_array(jsonb_build_object('name', 'Mrs ' || sname, 'relation', 'Mother', 'phone', ph, 'email', lower(replace(sname, ' ', '')) || '.family' || f || '@example.test'));
        if f % 3 = 0 then gj := gj || jsonb_build_array(jsonb_build_object('name', 'Mr ' || sname, 'relation', 'Father', 'phone', '+65 8000 ' || lpad((4500 + f * 7)::text, 4, '0'))); end if;
        res := staff_save_student(c, null, nm, lvl, null, null, 'The ' || sname || ' family', gj);
        hid := (res->>'household_id')::uuid;
      else
        res := staff_save_student(c, null, nm, lvl, null, hid, null, null);
      end if;
    end loop;
  end loop;
  perform set_config('request.jwt.claims', '', false);
  raise notice 'Students created: %.', (select count(*) from students where org_id = c);
end $p2$;

-- ==== PART 3 of 6: five tutors' weekly timetable (1-to-1 and small classes) and ~10 weeks of lessons (8 to 11 back, 2 ahead) ====
do $p3$
declare
  owner_id constant uuid := '00000000-0000-0000-0000-00000000b101';
  c uuid; today date; r record; k int; a int; v_wd int; v_st int; v_dur int; ok boolean; subj text; subs text[]; tid uuid; cls_subject text; tr text; rate numeric; res jsonb;
  tm uuid[5]; sids uuid[]; n int; nslots int; gen_from date;
begin
  select o.id into c from organisations o where o.kind = 'centre' and o.trading_name = 'Bright Path Learning Centre'
     and exists (select 1 from memberships m where m.org_id = o.id and m.user_id = owner_id and m.role = 'owner');
  if c is null then raise exception 'REFUSED: PART 1 has not been run (no Bright Path centre).'; end if;
  if exists (select 1 from memberships m join auth.users u on u.id = m.user_id where m.org_id = c and u.email not like '%@example.test') then
    raise exception 'REFUSED: the Bright Path centre has a member whose login is not an @example.test address.'; end if;
  if not exists (select 1 from students where org_id = c) then raise exception 'REFUSED: PART 2 has not been run (no students).'; end if;
  if exists (select 1 from recurring_slots where org_id = c) then raise exception 'REFUSED: the timetable is already there (run PART 1 again to start over).'; end if;
  select o.timezone into strict r from organisations o where o.id = c;
  today := (now() at time zone r.timezone)::date;
  -- eight weeks back; but in the last days of a month that would leave the month before last without a single lesson (no history to invoice), so go back to its middle if that is earlier
  gen_from := least(today - 56, ((date_trunc('month', today) - interval '2 months')::date) + 14);
  perform set_config('request.jwt.claims', json_build_object('sub', owner_id, 'role', 'authenticated')::text, false);

  -- the five tutors in a fixed order (tutor1 … tutor5)
  for k in 1..5 loop
    select m.id into tid from memberships m join auth.users u on u.id = m.user_id where m.org_id = c and u.email = 'bp.tutor' || k || '@example.test';
    tm[k] := tid;
  end loop;

  create temp table bp_stu on commit drop as
    select row_number() over (order by s.name)::int as i, s.id as sid, s.name, s.level,
           case when s.level like 'Pri%' then 'pri' when s.level like 'Sec%' then 'sec' when s.level like 'JC%' then 'jc' else 'ib' end as track,
           case s.level when 'Pri 5' then 40 when 'Pri 6' then 45 when 'Sec 1 G3' then 48 when 'Sec 1 G2' then 48 when 'Sec 1 G1' then 48 when 'Sec 2 G3' then 48 when 'Sec 2 G2' then 48 when 'Sec 2 G1' then 48
             when 'Sec 3 G3' then 55 when 'Sec 4 G3' then 55 when 'JC 1' then 72 when 'IB 1' then 85 else 50 end::numeric as rate
      from students s where s.org_id = c;
  create temp table bp_busy(tm int, wd int, st int, et int) on commit drop;       -- a tutor's booked minutes
  create temp table bp_sbusy(sid uuid, wd int, st int, et int) on commit drop;    -- a student's booked minutes
  create temp table bp_inclass(sid uuid primary key) on commit drop;

  -- ---------------------------------------------------------------- small classes (one slot row per student, tied by a session key)
  for r in select * from (values
      ('Pri 6 Math class', 'Pri 6', 'Math', 2, 5, 600, 660, 45),                 -- Saturday 10:00, tutor 2
      ('Pri 5 English class', 'Pri 5', 'English', 1, 5, 540, 600, 40),           -- Saturday 09:00, tutor 1
      ('Sec 4 E Math class', 'Sec 4 G3', 'E Math', 4, 5, 720, 810, 55),          -- Saturday 12:00, tutor 4
      ('JC 1 H2 Math class', 'JC 1', 'H2 Math', 4, 6, 600, 720, 72)) v(label, lvl, subject, tutor, weekday, st, et, rate) loop
    select array_agg(x.sid) into sids from (select b.sid from bp_stu b where b.level = r.lvl order by b.i limit 4) x;
    res := staff_save_slot(c, null, sids, r.weekday, make_time(r.st / 60, r.st % 60, 0), make_time(r.et / 60, r.et % 60, 0), tm[r.tutor], r.subject, r.rate::numeric);
    insert into bp_busy values (r.tutor, r.weekday, r.st, r.et);
    insert into bp_sbusy select x, r.weekday, r.st, r.et from unnest(sids) x;
    insert into bp_inclass select x from unnest(sids) x;
  end loop;

  -- ---------------------------------------------------------------- 1-to-1 lessons: one subject each, and every third student takes a second subject
  for r in select * from bp_stu order by i loop
    nslots := case when r.sid in (select sid from bp_inclass) then (case when r.i % 3 = 0 then 1 else 0 end) else 1 + (case when r.i % 3 = 0 then 1 else 0 end) end;
    if r.track = 'pri' then subs := array['Math','English','Science','Chinese'];
    elsif r.level in ('Sec 3 G3', 'Sec 4 G3') then subs := array['E Math','A Math','Physics','Chemistry','English'];
    elsif r.track = 'sec' and r.level in ('Sec 1 G1', 'Sec 2 G1', 'Sec 4 G1') then subs := array['Math','English'];
    elsif r.track = 'sec' then subs := array['Math','English','Science'];
    elsif r.track = 'jc' then subs := array['H2 Math','H2 Chemistry','H2 Physics','H1 Economics'];
    else subs := array['Math AA HL','Chemistry SL','Physics HL','English B SL']; end if;
    for k in 1..nslots loop
      subj := subs[1 + ((r.i + k * 2) % array_length(subs, 1))];
      -- the tutor who teaches this kind of subject at this level
      tr := case when subj in ('English','English B SL') and r.track in ('sec','ib') then (case when r.i % 3 = 0 then '1' else '5' end) when subj = 'H1 Economics' then '5'
                 when subj in ('English','Chinese') then '1' when subj = 'Math' and r.track = 'pri' then '2' when subj = 'Math' and (r.level like 'Sec 1%' or r.level like 'Sec 2%') then '2'
                 when subj in ('Science','Physics','Chemistry','H2 Chemistry','H2 Physics','Chemistry SL','Physics HL') and r.track in ('pri') then '3'
                 when subj in ('Science','Physics','Chemistry','H2 Chemistry','H2 Physics','Chemistry SL','Physics HL') then '3'
                 else '4' end;
      tid := tm[tr::int];
      v_dur := case r.track when 'pri' then 60 when 'sec' then 90 else 120 end;
      ok := false; a := 0;
      while not ok and a < 400 loop
        v_wd := (r.i * 2 + k * 3 + a) % 7;
        v_st := case when v_wd < 5 then 16 * 60 + ((r.i + a) % 8) * 30 else 9 * 60 + ((r.i + a) % 12) * 30 end;
        if (v_wd < 5 and v_st + v_dur <= 21 * 60 + 30) or (v_wd >= 5 and v_st + v_dur <= 18 * 60) then
          ok := not exists (select 1 from bp_busy b where b.tm = tr::int and b.wd = v_wd and b.st < v_st + v_dur and b.et > v_st)
            and not exists (select 1 from bp_sbusy b where b.sid = r.sid and b.wd = v_wd and b.st < v_st + v_dur and b.et > v_st);
        end if;
        a := a + 1;
      end loop;
      if not ok then raise exception 'No free time found for % (%): tutor %, busy % rows, track %, dur %', r.name, subj, tr, (select count(*) from bp_busy b where b.tm = tr::int), r.track, v_dur; end if;
      res := staff_save_slot(c, null, array[r.sid], v_wd, make_time(v_st / 60, v_st % 60, 0), make_time((v_st + v_dur) / 60, (v_st + v_dur) % 60, 0), tid, subj, r.rate);
      insert into bp_busy values (tr::int, v_wd, v_st, v_st + v_dur);
      insert into bp_sbusy values (r.sid, v_wd, v_st, v_st + v_dur);
    end loop;
  end loop;

  -- ---------------------------------------------------------------- six students joined 12 days ago (their lessons start then; three of them get a trial lesson in PART 4)
  update students set start_date = today - 12 where id in (select sid from bp_stu where i % 10 = 4);
  update recurring_slots set starts_on = today - 12 where org_id = c and student_id in (select sid from bp_stu where i % 10 = 4);
  update students set start_date = least(today - 70, gen_from - 14) where org_id = c and start_date is null;

  -- ---------------------------------------------------------------- the lessons: 8 weeks back to 2 weeks ahead (the app's own generator core; the staff screen refuses past days)
  res := staff_generate_core(c, gen_from, today + 14, true, null);
  raise notice 'Slots: %, lessons: %.', (select count(*) from recurring_slots where org_id = c), (select count(*) from lessons where org_id = c);
  perform set_config('request.jwt.claims', '', false);
end $p3$;

-- ==== PART 4 of 6: attendance: attended, absences with a charge, cancelled in time (make-up credit), late cancellations, trials, charges still pending ====
do $p4$
declare
  owner_id constant uuid := '00000000-0000-0000-0000-00000000b101';
  c uuid; today date; r record; l record; res jsonb; n int; h int; price bigint; remarks text[] := array['Fractions revision done', 'Practised past-year paper questions', 'Good progress on algebra', 'Worked on essay structure', 'Revised the chapter on forces',
    'Focused on comprehension skills', 'Completed the topical worksheet', 'Reviewed mistakes from the last test'];
begin
  select o.id, (now() at time zone o.timezone)::date into c, today from organisations o where o.kind = 'centre' and o.trading_name = 'Bright Path Learning Centre'
     and exists (select 1 from memberships m where m.org_id = o.id and m.user_id = owner_id and m.role = 'owner');
  if c is null then raise exception 'REFUSED: PART 1 has not been run (no Bright Path centre).'; end if;
  if exists (select 1 from memberships m join auth.users u on u.id = m.user_id where m.org_id = c and u.email not like '%@example.test') then
    raise exception 'REFUSED: the Bright Path centre has a member whose login is not an @example.test address.'; end if;
  if not exists (select 1 from lessons where org_id = c) then raise exception 'REFUSED: PART 3 has not been run (no lessons).'; end if;
  if exists (select 1 from lessons where org_id = c and attendance is not null) then raise exception 'REFUSED: attendance is already marked (run PART 1 again to start over).'; end if;
  perform set_config('request.jwt.claims', json_build_object('sub', owner_id, 'role', 'authenticated')::text, false);

  -- ---------------------------------------------------------------- two students stopped 25 days ago (their later lessons are not part of the story)
  for r in select x.sid from (select s.id as sid, row_number() over (order by s.name) as i from students s where s.org_id = c) x where x.i in (9, 33) loop
    delete from lessons where org_id = c and student_id = r.sid and lesson_date > today - 25;
    res := staff_set_student_end(c, r.sid, today - 25);
  end loop;

  -- ---------------------------------------------------------------- three of the students who joined 12 days ago have a TRIAL lesson first (never billed)
  for r in select x.sid from (select s.id as sid, row_number() over (order by s.name) as i from students s where s.org_id = c and s.start_date = today - 12) x where x.i <= 3 loop
    select id into l from lessons where org_id = c and student_id = r.sid order by lesson_date, start_time limit 1;
    res := staff_set_trial(l.id, true);
  end loop;

  -- ---------------------------------------------------------------- the two charges still PENDING: absent lessons nobody has priced yet (they hold their family's next invoice back)
  for l in select x.id from (select distinct on (le.student_id) le.id, le.lesson_date, abs(hashtext(le.id::text)) as hh from lessons le
                              where le.org_id = c and le.lesson_date between today - 3 and today - 1 and not le.trial and le.attendance is null
                                and exists (select 1 from students s where s.id = le.student_id and s.start_date <= today - 40)
                              order by le.student_id, le.id) x order by x.hh limit 2 loop
    res := staff_mark_attendance(l.id, 'absent', 'Family said the child was unwell; charge to be decided');
  end loop;

  -- ---------------------------------------------------------------- everything up to 4 days ago is marked (the last days stay open for the tutors' phones)
  for l in select id, student_id, start_time, end_time, amount, rate, lesson_date, trial from lessons
            where org_id = c and lesson_date <= today - 4 and attendance is null order by lesson_date, start_time, id loop
    h := abs(hashtext(l.id::text)) % 100;
    if l.trial or h < 92 then
      res := staff_mark_attendance(l.id, 'attended', case when h % 5 = 0 then remarks[1 + (h % array_length(remarks, 1))] else null end);
    elsif h < 95 then                                                       -- absent, the family is charged half the lesson
      res := staff_mark_attendance(l.id, 'absent', 'Absent without notice');
      price := lesson_price_cents(l.amount, l.rate, l.start_time, l.end_time);
      res := staff_set_charge(l.id, price / 2, 'Half the lesson charged (centre policy)');
    elsif h < 98 then                                                       -- cancelled in time: nothing to pay, the family earns a make-up credit
      res := staff_mark_attendance(l.id, 'cancelled_early', 'Family gave notice');
      res := staff_set_charge(l.id, 0, 'Cancelled in time');
    else                                                                    -- cancelled late: the full lesson is charged
      res := staff_mark_attendance(l.id, 'late_cancelled', 'Cancelled on the day');
      price := lesson_price_cents(l.amount, l.rate, l.start_time, l.end_time);
      res := staff_set_charge(l.id, price, 'Late cancellation: full lesson charged');
    end if;
  end loop;

  perform set_config('request.jwt.claims', '', false);
  -- (signed out first: only a server job, no person, may touch the who-and-when stamps) the seed marks everything NOW, but in the story each lesson was marked the evening it was taught: tutor pay and the reports read the day a lesson was marked
  update lessons set attendance_marked_at = (lesson_date + end_time) at time zone (select timezone from organisations where id = c) + interval '20 minutes',
                     remarks_at = case when remarks_at is null then null else (lesson_date + end_time) at time zone (select timezone from organisations where id = c) + interval '20 minutes' end
   where org_id = c and attendance_marked_at is not null and lesson_date <= today - 4;

  raise notice 'Marked lessons: %, make-up credits: %, pending charges: %.', (select count(*) from lessons where org_id = c and attendance is not null),
    (select count(*) from makeup_credits where org_id = c), (select count(*) from lessons where org_id = c and attendance in ('absent', 'cancelled_early', 'late_cancelled') and compensation_cents is null);
end $p4$;

-- ==== PART 5 of 6: money: two months of invoices (issued with past dates), payments, one overdue, one part-paid, drafts waiting, late fees, one tutor pay run ====
-- Made through the app's own functions as the owner (numbers BPL-1…, GST, guards and audit are the app's). One place differs on purpose, as in the other money seed:
-- a past invoice is issued with the guard's own draft -> issued UPDATE with issue_date / due_date given (no app function issues "as of last month").
do $p5$
declare
  owner_id constant uuid := '00000000-0000-0000-0000-00000000b101';
  c uuid; today date; cm date; pm date; ppm date; r record; i_l record; ids uuid[]; amt bigint; res jsonb; hh uuid; n int; pf date; pt date; lst jsonb; t jsonb; out_c bigint; k int := 0; paid_on date;
begin
  select o.id, (now() at time zone o.timezone)::date into c, today from organisations o where o.kind = 'centre' and o.trading_name = 'Bright Path Learning Centre'
     and exists (select 1 from memberships m where m.org_id = o.id and m.user_id = owner_id and m.role = 'owner');
  if c is null then raise exception 'REFUSED: PART 1 has not been run (no Bright Path centre).'; end if;
  if exists (select 1 from memberships m join auth.users u on u.id = m.user_id where m.org_id = c and u.email not like '%@example.test') then
    raise exception 'REFUSED: the Bright Path centre has a member whose login is not an @example.test address.'; end if;
  if exists (select 1 from org_subscriptions x where x.org_id = c and x.stripe_subscription_id is not null) then raise exception 'REFUSED: the centre has a Stripe subscription.'; end if;
  if not exists (select 1 from lessons where org_id = c and attendance is not null) then raise exception 'REFUSED: PART 4 has not been run (no marked lessons).'; end if;
  if exists (select 1 from centre_invoices where org_id = c) then raise exception 'REFUSED: the invoices are already there (run PART 1 again to start over).'; end if;
  cm := date_trunc('month', today)::date; pm := (cm - interval '1 month')::date; ppm := (cm - interval '2 months')::date;
  perform set_config('request.jwt.claims', json_build_object('sub', owner_id, 'role', 'authenticated')::text, false);

  create temp table bp_hh on commit drop as
    select row_number() over (order by h.name)::int as h, h.id as hid, h.name from households h where h.org_id = c;

  -- ---------------------------------------------------------------- 1. the invoice runs for the two past months, then issued with past dates
  res := centre_invoice_run_create_drafts(c, ppm);
  update centre_invoices set status = 'issued', issue_date = pm + 2, due_date = pm + 9 where org_id = c and status = 'draft' and period_start = ppm;
  res := centre_invoice_run_create_drafts(c, pm);
  -- every fifth family is left as a DRAFT (the owner reviews and issues those live); the rest are issued 3 days ago, due in 4
  update centre_invoices set status = 'issued', issue_date = today - 3, due_date = today + 4
   where org_id = c and status = 'draft' and period_start = pm
     and household_id in (select hid from bp_hh where h % 5 <> 0)
     and (student_id is null or student_id in (select s.id from students s where s.household_id in (select hid from bp_hh where h % 5 <> 0)));

  -- ---------------------------------------------------------------- 2. payments (the app's own function, the owner signed in)
  -- two months ago: everybody pays in full, except family 2 (nothing: OVERDUE) and family 5 (the deposit and half the lesson invoice: PART-PAID).
  for r in select * from bp_hh order by h loop
    select id, total_cents, issue_date into i_l from centre_invoices where org_id = c and kind = 'lesson' and status = 'issued' and household_id = r.hid and period_start = ppm;
    if i_l.id is null or r.h = 2 then continue; end if;
    ids := array(select id from centre_invoices where org_id = c and status = 'issued' and household_id = r.hid and period_start = ppm);
    select sum(total_cents) into amt from centre_invoices where id = any(ids);
    if r.h = 5 then amt := amt - i_l.total_cents / 2 - i_l.total_cents % 2; end if;                  -- half of the lesson invoice is left to pay
    res := centre_record_payment(c, r.hid, case when r.h % 3 = 0 then 'bank' else 'manual_paynow' end, amt, i_l.issue_date + 1 + (r.h % 5), 'PAYNOW-' || lpad(r.h::text, 3, '0'),
                                 ids, (select 'Mrs ' || split_part(replace(r.name, 'The ', ''), ' ', 1)), 'Demo payment');
  end loop;
  -- last month: most issued families have paid; families 2, 5, 7 and 11 are issued and waiting (2 and 5 keep slow-paying); family 12 pays S$20 too much = family credit
  for r in select * from bp_hh where h % 5 <> 0 and h not in (2, 5, 7, 11) order by h loop
    select id, total_cents, issue_date into i_l from centre_invoices where org_id = c and kind = 'lesson' and status = 'issued' and household_id = r.hid and period_start = pm;
    if i_l.id is null then continue; end if;
    ids := array(select id from centre_invoices where org_id = c and status = 'issued' and household_id = r.hid and period_start = pm);
    select sum(total_cents) into amt from centre_invoices where id = any(ids);
    if r.h = 12 then amt := amt + 2000; end if;
    res := centre_record_payment(c, r.hid, case when r.h % 3 = 0 then 'bank' else 'manual_paynow' end, amt, i_l.issue_date + 1 + (r.h % 3), 'PAYNOW-N' || lpad(r.h::text, 3, '0'),
                                 ids, (select 'Mrs ' || split_part(replace(r.name, 'The ', ''), ' ', 1)), 'Demo payment');
  end loop;

  -- ---------------------------------------------------------------- 3. late fee proposals for the overdue invoices (the app's own list makes them; nothing is approved: the owner does that live)
  res := centre_late_fee_list(c);

  -- ---------------------------------------------------------------- 4. ONE TUTOR PAY RUN for last month: four tutors paid, the fifth is waiting. Pay follows the parent's payment (lessons of unpaid families are held).
  select x.p_from, x.p_to into pf, pt from centre_tutor_period(pm, 31) x;
  lst := centre_tutor_pay_list(c, pt);
  for t in select e from jsonb_array_elements(lst->'tutors') e order by e->>'name' loop
    k := k + 1;
    out_c := coalesce((t->>'outstanding_cents')::bigint, 0);
    if k <= 4 and out_c > 0 then
      res := centre_tutor_pay_record(c, (t->>'membership_id')::uuid, pm, out_c, least(today, cm + 6), case when k % 2 = 0 then 'bank' else 'paynow' end, 'DEMO-PAYRUN-' || to_char(pm, 'YYMM'), 'Demo pay run');
    end if;
  end loop;

  perform set_config('request.jwt.claims', '', false);
  raise notice 'Invoices: % issued, % drafts; payments: %; late-fee proposals: %; tutor payments: %.',
    (select count(*) from centre_invoices where org_id = c and status = 'issued'), (select count(*) from centre_invoices where org_id = c and status = 'draft'),
    (select count(*) from centre_payments where org_id = c), (select count(*) from centre_late_fees where org_id = c), (select count(*) from tutor_pay_payments where org_id = c);
end $p5$;

-- ==== PART 6 of 6: a make-up lesson booked with a credit, WhatsApp in TEST MODE (nothing is really sent), then the post-check ====
do $p6$
declare
  owner_id constant uuid := '00000000-0000-0000-0000-00000000b101';
  c uuid; today date; g record; n int := 0; inv uuid[]; res jsonb; q jsonb; m jsonb; cr record; d int; booked boolean := false; cnt int := 0;
begin
  select o.id, (now() at time zone o.timezone)::date into c, today from organisations o where o.kind = 'centre' and o.trading_name = 'Bright Path Learning Centre'
     and exists (select 1 from memberships m where m.org_id = o.id and m.user_id = owner_id and m.role = 'owner');
  if c is null then raise exception 'REFUSED: PART 1 has not been run (no Bright Path centre).'; end if;
  if exists (select 1 from memberships m join auth.users u on u.id = m.user_id where m.org_id = c and u.email not like '%@example.test') then
    raise exception 'REFUSED: the Bright Path centre has a member whose login is not an @example.test address.'; end if;
  if not exists (select 1 from centre_invoices where org_id = c) then raise exception 'REFUSED: PART 5 has not been run (no invoices).'; end if;
  if exists (select 1 from wa_connections where org_id = c) then raise exception 'REFUSED: PART 6 has already been run (run PART 1 again to start over).'; end if;
  perform set_config('request.jwt.claims', json_build_object('sub', owner_id, 'role', 'authenticated')::text, false);

  -- ---------------------------------------------------------------- 1. one make-up lesson booked with a credit (the others stay open)
  for cr in select mc.id, mc.student_id from makeup_credits mc where mc.org_id = c and mc.status = 'open' order by mc.created_at, mc.id limit 4 loop
    exit when booked;
    for d in 2..9 loop
      begin
        res := staff_book_makeup(cr.id, today + d, time '20:30', time '21:30', null);
        booked := true; exit;
      exception when others then null;                  -- that day does not fit (clash, holiday): try the next
      end;
    end loop;
  end loop;

  -- ---------------------------------------------------------------- 2. WhatsApp in test mode: a made-up connection (digits only), three in four parents have said yes, six invoice messages
  res := wa_connection_set(c, '100000000000001', '200000000000001');
  for g in select id from guardians where org_id = c order by created_at, id loop
    n := n + 1;
    if n % 4 <> 0 then perform wa_set_consent(c, g.id, true); end if;
  end loop;
  select coalesce(array_agg(x.id), '{}') into inv from (select i.id from centre_invoices i, lateral centre_balance_rows(c, array[i.id]) b
                                                       where i.org_id = c and i.status = 'issued' and i.kind = 'lesson' and b.balance_cents > 0 order by i.due_date, i.id limit 6) x;       -- unpaid ones
  res := wa_enqueue_invoices(c, inv, false);
  -- the sender (api/whatsapp.js) normally does this: claim the queue and report each message. In test mode nothing leaves the building: the outcome is "test_sent".
  q := wa_claim(c, 4);
  for m in select e from jsonb_array_elements(q) e loop
    perform wa_complete((m->>'queue_id')::uuid, 'test_sent', null, 'test-' || cnt::text, '+' || (m->>'to'));
    cnt := cnt + 1;
  end loop;
  perform wa_note_test(c, owner_id, '+6580000000', 'test_sent', 'Test message from the connection check', 'test-0');

  perform set_config('request.jwt.claims', '', false);
  raise notice 'Make-up booked: %; WhatsApp test messages sent: %, still queued: %.', booked, cnt, (select count(*) from wa_queue where org_id = c and status = 'queued');
end $p6$;

-- ==== POST-CHECK (read-only): one line, "SEED PITCH | OK | …" or "SEED PITCH | FAILED - <what is missing>" ====
with ctx as (
  select o.id as c, (now() at time zone o.timezone)::date as today from organisations o
   where o.kind = 'centre' and o.trading_name = 'Bright Path Learning Centre'
     and exists (select 1 from memberships m where m.org_id = o.id and m.user_id = '00000000-0000-0000-0000-00000000b101' and m.role = 'owner') limit 1
), bal as (
  select i.id, i.kind, i.due_date, i.household_id, b.paid_cents, b.balance_cents
    from centre_invoices i, ctx, lateral centre_balance_rows(ctx.c, array[i.id]) b where i.org_id = ctx.c and i.status = 'issued' and i.kind in ('lesson', 'deposit')
), pay as (
  select x.state from ctx, lateral centre_tutor_pay_rows(ctx.c, (date_trunc('month', ctx.today) - interval '1 month')::date, (date_trunc('month', ctx.today) - interval '1 day')::date) x
), chk as (
  select
    (select count(*) from students s, ctx where s.org_id = ctx.c) as students,
    (select count(*) from households h, ctx where h.org_id = ctx.c) as families,
    (select count(*) from memberships m, ctx where m.org_id = ctx.c and m.role = 'tutor') as tutors,
    (select count(*) from memberships m, ctx where m.org_id = ctx.c and m.role = 'staff') as staff,
    (select count(distinct level) from students s, ctx where s.org_id = ctx.c) as levels,
    (select count(*) from (select student_id from recurring_slots r, ctx where r.org_id = ctx.c and r.active group by student_id having count(distinct subject) > 1) x) as multi_subject,
    (select count(*) from lessons l, ctx where l.org_id = ctx.c and l.lesson_date between ctx.today - 56 and ctx.today + 14) as lessons,
    (select count(*) from lessons l, ctx where l.org_id = ctx.c and l.attendance = 'attended') as attended,
    (select count(*) from lessons l, ctx where l.org_id = ctx.c and l.attendance = 'absent' and l.compensation_cents > 0) as absent_charged,
    (select count(*) from lessons l, ctx where l.org_id = ctx.c and l.attendance in ('absent', 'cancelled_early', 'late_cancelled') and l.compensation_cents is null) as pending_charges,
    (select count(*) from lessons l, ctx where l.org_id = ctx.c and l.trial) as trials,
    (select count(*) from lessons l, ctx where l.org_id = ctx.c and l.attendance is null and l.lesson_date <= ctx.today) as to_mark,
    (select count(*) from makeup_credits mc, ctx where mc.org_id = ctx.c) as credits, (select count(*) from makeup_credits mc, ctx where mc.org_id = ctx.c and mc.status = 'booked') as credits_booked,
    (select count(*) from bal where kind = 'lesson') as lesson_invoices, (select count(*) from bal where kind = 'deposit') as deposit_invoices,
    (select count(*) from bal where kind = 'lesson' and balance_cents = 0) as paid_full, (select count(*) from bal where kind = 'lesson' and paid_cents > 0 and balance_cents > 0) as part_paid,
    (select count(*) from bal, ctx where kind = 'lesson' and balance_cents > 0 and due_date < ctx.today) as overdue, (select count(*) from bal, ctx where kind = 'lesson' and balance_cents > 0 and due_date >= ctx.today) as issued_waiting,
    (select count(*) from centre_invoices i, ctx where i.org_id = ctx.c and i.status = 'draft' and i.kind = 'lesson') as drafts,
    (select count(*) from centre_late_fees f, ctx where f.org_id = ctx.c and f.status = 'proposed') as late_fee_proposals,
    (select coalesce(sum(f.cents), 0) from centre_family_credit f, ctx where f.org_id = ctx.c) as family_credit_cents,
    (select count(*) from tutor_pay_payments p, ctx where p.org_id = ctx.c and p.kind = 'payment') as tutor_payments,
    (select count(*) from pay where state in ('held', 'part', 'waiting_invoice')) as pay_held,
    (select count(*) from wa_send_log w, ctx where w.org_id = ctx.c and w.result in ('test_sent', 'sent')) as wa_test_sent,
    (select count(*) from wa_queue w, ctx where w.org_id = ctx.c and w.status = 'queued') as wa_queued,
    (select (settings #>> '{whatsapp,test_mode}') || '/' || (settings #>> '{tutor_pay,payable_when}') from org_settings, ctx where org_id = ctx.c order by effective_from desc, version desc limit 1) as flags
)
select case when (select c from ctx) is null then 'SEED PITCH | FAILED - the Bright Path centre was not found (run PART 1)'
  when students < 55 or families < 24 or tutors <> 5 or staff < 1 or levels < 12 or multi_subject < 5 then 'SEED PITCH | FAILED - students ' || students || ', families ' || families || ', tutors ' || tutors || ', staff ' || staff || ', levels ' || levels || ', multi-subject ' || multi_subject
  when lessons < 400 or attended < 300 or absent_charged < 1 or pending_charges <> 2 or trials < 1 or to_mark < 5 then 'SEED PITCH | FAILED - lessons ' || lessons || ', attended ' || attended || ', absences charged ' || absent_charged || ', pending charges ' || pending_charges || ', trials ' || trials || ', to mark ' || to_mark
  when credits < 3 or credits_booked < 1 then 'SEED PITCH | FAILED - make-up credits ' || credits || ', booked ' || credits_booked
  when lesson_invoices < 40 or deposit_invoices < 20 or paid_full < 20 or part_paid < 1 or overdue < 1 or issued_waiting < 1 or drafts < 3 or late_fee_proposals < 1 then 'SEED PITCH | FAILED - invoices ' || lesson_invoices || ', deposits ' || deposit_invoices || ', paid ' || paid_full || ', part-paid ' || part_paid || ', overdue ' || overdue || ', waiting ' || issued_waiting || ', drafts ' || drafts || ', late-fee proposals ' || late_fee_proposals
  when tutor_payments < 3 or pay_held < 1 then 'SEED PITCH | FAILED - tutor payments ' || tutor_payments || ', held lessons ' || pay_held
  when wa_test_sent < 1 or flags is distinct from 'true/parent_paid' then 'SEED PITCH | FAILED - WhatsApp test messages ' || wa_test_sent || ', settings ' || coalesce(flags, 'none')
  else 'SEED PITCH | OK | students=' || students || ' families=' || families || ' tutors=' || tutors || ' staff=' || staff || ' levels=' || levels || ' multi-subject=' || multi_subject
    || ' | lessons=' || lessons || ' attended=' || attended || ' absent-charged=' || absent_charged || ' pending-charges=' || pending_charges || ' trials=' || trials || ' to-mark=' || to_mark
    || ' | makeup-credits=' || credits || ' booked=' || credits_booked
    || ' | invoices lesson=' || lesson_invoices || ' deposit=' || deposit_invoices || ' paid=' || paid_full || ' part-paid=' || part_paid || ' overdue=' || overdue || ' waiting=' || issued_waiting || ' drafts=' || drafts || ' late-fee-proposals=' || late_fee_proposals || ' family-credit-cents=' || family_credit_cents
    || ' | tutor-pay payments=' || tutor_payments || ' held-lessons=' || pay_held
    || ' | whatsapp test-sent=' || wa_test_sent || ' queued=' || wa_queued || ' | settings=' || flags end as seed_result
from chk;
