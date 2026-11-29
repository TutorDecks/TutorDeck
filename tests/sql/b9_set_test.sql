-- B9-SET tests (db/migration_b9_set.sql): every setting the invoice run reads follows the settings in force TODAY (the day the draft is created), not those of the
-- invoice month's 1st. The centre's first settings version is OLD (in force on the 1st of last month); each step saves a NEW version today, then runs the preview or the run.
-- With the old functions every assertion below that says "today's" would see the version of the 1st and fail. Same throwaway database; made-up centre and people.
\set ON_ERROR_STOP on
set client_min_messages = notice;
grant usage on schema t to anon; grant select on t.ids to anon; grant execute on all functions in schema t to anon;   -- test helpers only

insert into auth.users(id, email) values ('00000000-0000-0000-0000-0000000b9a01', 'b9.owner@centre.test'), ('00000000-0000-0000-0000-0000000b9a02', 'b9.owner2@centre.test');
\set o1 '00000000-0000-0000-0000-0000000b9a01'
\set o2 '00000000-0000-0000-0000-0000000b9a02'

create temp table td as select (now() at time zone 'Asia/Singapore')::date as today, date_trunc('month', (now() at time zone 'Asia/Singapore')::date - interval '1 month')::date as m;
grant select on td to authenticated, anon;
-- settings: billing / invoicing / profile patches over a baseline (postpaid, family, trials free, no sibling discount, no fees, review before sending, 7 days, GST 9% exclusive)
create function pg_temp.settings(p_billing jsonb default '{}', p_invoicing jsonb default '{}', p_profile jsonb default '{}') returns jsonb language sql as $$
  select jsonb_set(jsonb_set(jsonb_set(t.centre_settings(), '{profile}', (t.centre_settings()->'profile') || '{"invoice_prefix":"INV"}'::jsonb || p_profile),
         '{billing}', jsonb_build_object('model', 'postpaid_lessons', 'trials', '{"charged":false}'::jsonb, 'sibling_discount', '{"type":"none"}'::jsonb,
            'deposit', '{"mode":"none","percent_bp":5000,"taxable":false,"due":"with_first_invoice","waived_by":"owner"}'::jsonb,
            'one_off_fees', '{"registration_cents":0,"materials_cents":0,"deposit_cents":0}'::jsonb) || p_billing),
         '{invoicing}', jsonb_build_object('grouping', 'family', 'due_days', 7, 'review_before_sending', true) || p_invoicing) $$;
create function pg_temp.save(p_settings jsonb) returns int language plpgsql as $$
begin perform t.as('00000000-0000-0000-0000-0000000b9a01'); return org_save_settings(t.id('b9'), p_settings, (select today from td)); end $$;
create function pg_temp.pv() returns jsonb language plpgsql as $$
begin perform t.as('00000000-0000-0000-0000-0000000b9a01'); return centre_invoice_run_preview(t.id('b9'), (select m from td)); end $$;
create function pg_temp.run() returns jsonb language plpgsql as $$
begin perform t.as('00000000-0000-0000-0000-0000000b9a01'); return centre_invoice_run_create_drafts(t.id('b9'), (select m from td)); end $$;
create function pg_temp.mk(p_org uuid, p_stu uuid, p_day int, p_trial boolean default false, p_status text default 'done', p_comp numeric default null) returns void language plpgsql as $$
begin
  insert into lessons(id, tutor_id, org_id, student_id, lesson_date, start_time, end_time, rate, amount, status, attendance, compensation, trial, subject)
  values (gen_random_uuid(), '00000000-0000-0000-0000-0000000b9a01', p_org, p_stu, (select m from td) + (p_day - 1), '16:00', '17:00', 50, 50, p_status,
          case when p_status = 'cancelled' then 'late_cancelled' else 'attended' end, p_comp, p_trial, 'Math');
end $$;
-- the money of the family invoice in the preview (subtotal in cents) and how many invoices are ready
create function pg_temp.sub(p jsonb) returns bigint language sql as $$ select coalesce((p#>>'{totals,subtotal_cents}')::bigint, 0) $$;
create function pg_temp.nready(p jsonb) returns int language sql as $$ select coalesce((p#>>'{totals,ready}')::int, 0) $$;
create function pg_temp.nlines(p jsonb, k text) returns int language sql as $$
  select count(*)::int from jsonb_array_elements(p->'ready') r, jsonb_array_elements(r->'lines') l where l->>'kind' = k $$;
create function pg_temp.refused(p_user text, p_sql text, p_expect text, p_msg text) returns void language plpgsql as $$
declare m text := 'allowed';
begin
  perform set_config('request.jwt.claims', json_build_object('sub', p_user, 'role', 'authenticated')::text, false);
  begin execute p_sql; exception when others then m := sqlerrm; end;
  if m not like p_expect || '%' then raise exception 'FAIL: % (got "%", expected "%...")', p_msg, m, p_expect; end if;
  raise notice 'PASS refused: % (%)', p_msg, m;
end $$;
grant execute on all functions in schema pg_temp to public;

-- ===================================================================== the world: OLD first version (in force on the 1st of last month), then a new version each step
set role authenticated; select t.as(:'o1');
select t.put('b9', org_create_centre('B9 Centre', pg_temp.settings()));
reset role; select set_config('request.jwt.claims', '', false);
update organisations set status = 'active' where id = t.id('b9');
alter table org_settings disable trigger user;
update org_settings set effective_from = (select m from td) - 5 where org_id = t.id('b9') and version = 1;
alter table org_settings enable trigger user;
-- Ann + Bea are sisters (Ann is the older child); Tri has only a trial lesson
insert into households(id, org_id, name) values ('00000000-0000-0000-0000-00000000b9c1', t.id('b9'), 'Sister Family'), ('00000000-0000-0000-0000-00000000b9c2', t.id('b9'), 'Trial Family');
insert into students(id, tutor_id, org_id, name, household_id, created_at) values
  ('00000000-0000-0000-0000-00000000b9d1', :'o1', t.id('b9'), 'Ann Test', '00000000-0000-0000-0000-00000000b9c1', '2026-01-01'),
  ('00000000-0000-0000-0000-00000000b9d2', :'o1', t.id('b9'), 'Bea Test', '00000000-0000-0000-0000-00000000b9c1', '2026-02-01'),
  ('00000000-0000-0000-0000-00000000b9d3', :'o1', t.id('b9'), 'Tri Test', '00000000-0000-0000-0000-00000000b9c2', '2026-03-01');
-- Ann: three attended lessons (3 x 5000) and one cancelled-but-charged lesson whose compensation was typed as S$20.00 when it was marked; Bea: two lessons; Tri: one trial lesson
select pg_temp.mk(t.id('b9'), '00000000-0000-0000-0000-00000000b9d1', 3); select pg_temp.mk(t.id('b9'), '00000000-0000-0000-0000-00000000b9d1', 4); select pg_temp.mk(t.id('b9'), '00000000-0000-0000-0000-00000000b9d1', 5);
select pg_temp.mk(t.id('b9'), '00000000-0000-0000-0000-00000000b9d1', 6, false, 'cancelled', 20);
select pg_temp.mk(t.id('b9'), '00000000-0000-0000-0000-00000000b9d2', 3); select pg_temp.mk(t.id('b9'), '00000000-0000-0000-0000-00000000b9d2', 4);
select pg_temp.mk(t.id('b9'), '00000000-0000-0000-0000-00000000b9d3', 3, true);
set role authenticated;

-- ===================================================================== 0. with only the OLD version in force
create temp table p0 as select pg_temp.pv() as j;
grant select on p0 to authenticated;
select t.eq((select pg_temp.nready(j) from p0), 1, '0: baseline: one family invoice ready (sisters together)');
select t.eq((select pg_temp.sub(j) from p0), 27000, '0: baseline: 3 x S$50 + S$20 compensation + 2 x S$50 = S$270.00');
select t.eq((select (j#>>'{totals,not_marked}')::int from p0), 0, '0: nothing unmarked');
select t.eq((select (j->>'due_days')::int from p0), 7, '0: due in 7 days');
select t.eq((select (j#>'{ready,0,free_trials}')::int from p0) + (select count(*)::int from jsonb_array_elements((select j from p0)->'held_back')), 0, '0: (the trial student has no invoice at all)');

-- ===================================================================== 1. grouping: invoice per student (saved today)
select pg_temp.save(pg_temp.settings('{}', '{"grouping":"student"}'));
create temp table p1 as select pg_temp.pv() as j; grant select on p1 to authenticated;
select t.eq((select pg_temp.nready(j) from p1), 2, '1: grouping saved today = per student: today''s rule, two invoices (the 1st''s version said one per family)');
select t.ok((select j->>'grouping' = 'student' from p1), '1: the screen says so');

-- ===================================================================== 2. trials charged
select pg_temp.save(pg_temp.settings('{"trials":{"charged":true}}'));
create temp table p2 as select pg_temp.pv() as j; grant select on p2 to authenticated;
select t.eq((select pg_temp.nready(j) from p2), 2, '2: trials charged today: the trial student gets an invoice too');
select t.eq((select pg_temp.sub(j) from p2), 32000, '2: S$270 + S$50 trial lesson');

-- ===================================================================== 3. registration fee and 4. materials fee
select pg_temp.save(pg_temp.settings('{"one_off_fees":{"registration_cents":1000,"materials_cents":0,"deposit_cents":0}}'));
create temp table p3 as select pg_temp.pv() as j; grant select on p3 to authenticated;
select t.eq((select pg_temp.nlines(j, 'registration') from p3), 2, '3: registration fee saved today: one line per child (Ann and Bea; the trial-only child pays none)');
select t.eq((select pg_temp.sub(j) from p3), 29000, '3: S$270 + 2 x S$10');
select pg_temp.save(pg_temp.settings('{"one_off_fees":{"registration_cents":0,"materials_cents":500,"deposit_cents":0}}'));
create temp table p4 as select pg_temp.pv() as j; grant select on p4 to authenticated;
select t.eq((select pg_temp.nlines(j, 'materials') from p4), 2, '4: materials fee saved today: one line per child');
select t.eq((select pg_temp.sub(j) from p4), 28000, '4: S$270 + 2 x S$5');

-- ===================================================================== 5. sibling discount (percent, fixed): the second child only
select pg_temp.save(pg_temp.settings('{"sibling_discount":{"type":"percent","percent_bp":1000}}'));
create temp table p5 as select pg_temp.pv() as j; grant select on p5 to authenticated;
select t.eq((select pg_temp.nlines(j, 'sibling_discount') from p5), 1, '5: sibling discount (10%) saved today: one discount line');
select t.eq((select pg_temp.sub(j) from p5), 26000, '5: S$270 - 10% of Bea''s S$100 (Ann, the older child, pays full)');
select pg_temp.save(pg_temp.settings('{"sibling_discount":{"type":"fixed","fixed_cents":200}}'));
create temp table p5b as select pg_temp.pv() as j; grant select on p5b to authenticated;
select t.eq((select pg_temp.sub(j) from p5b), 26600, '5: fixed S$2 off each of Bea''s 2 lessons: S$270 - S$4');

-- ===================================================================== 6. billing model not built yet: the run refuses, today's model decides
select pg_temp.save(pg_temp.settings('{"model":"prepaid_packages"}'));
create temp table p6 as select pg_temp.pv() as j; grant select on p6 to authenticated;
select t.ok((select not (j->>'built')::boolean and j->>'message' like 'Prepaid packages are coming soon%' from p6), '6: a model saved today that is not built yet is what the screen reports');
reset role; select t.as(:'o1'); set role authenticated;
select pg_temp.refused(:'o1', format('set role authenticated; select centre_invoice_run_create_drafts(%L, %L)', t.id('b9'), (select m from td)), 'NOT_BUILT', '6: and Create drafts refuses it'); reset role; set role authenticated;

-- ===================================================================== 7. due days and GST at draft time (these two were already today's: kept)
select pg_temp.save(pg_temp.settings('{}', '{"due_days":14}', '{"gst_registered":false}'));
create temp table p7 as select pg_temp.pv() as j; grant select on p7 to authenticated;
select t.eq((select (j->>'due_days')::int from p7), 14, '7: due days saved today are shown (the 1st''s version said 7)');
select t.eq((select (j#>>'{totals,total_cents}')::bigint from p7), 27000, '7: not GST-registered today: no GST on the invoice (the draft takes today''s GST flag)');
select pg_temp.save(pg_temp.settings('{}', '{"due_days":14}', '{"gst_registered":true,"gst_rate_bp":900}'));
create temp table p7b as select pg_temp.pv() as j; grant select on p7b to authenticated;
select t.eq((select (j#>>'{totals,total_cents}')::bigint from p7b), 29430, '7: registered at 9% today: S$270 + S$24.30 GST');

-- ===================================================================== 8. review before sending, due days, GST, fees: the real run, today's settings, then an issued invoice never moves
select pg_temp.save(pg_temp.settings('{"one_off_fees":{"registration_cents":1000,"materials_cents":0,"deposit_cents":0}}', '{"grouping":"student","due_days":14,"review_before_sending":false}', '{"gst_registered":false}'));
create temp table r8 as select pg_temp.run() as j; grant select on r8 to authenticated;
select t.eq((select (j->>'created')::int from r8), 2, '8: the run makes two invoices (per student, saved today)');
select t.eq((select (j->>'issued')::int from r8), 2, '8: review before sending OFF today: both are issued straight away (the 1st''s version said review first)');
reset role;
select t.eq((select count(*)::int from centre_invoices where org_id = t.id('b9') and kind = 'lesson' and status = 'issued' and due_date = issue_date + 14), 2, '8: due 14 days after issue (today''s setting)');
select t.eq((select count(*)::int from centre_invoices where org_id = t.id('b9') and kind = 'lesson' and status = 'issued' and gst_registered = false and gst_cents = 0), 2, '8: GST flag as at draft time, copied onto the invoice');
select t.eq((select total_cents from centre_invoices where student_id = '00000000-0000-0000-0000-00000000b9d1' and kind = 'lesson'), 18000, '8: Ann: 3 x S$50 + her recorded S$20 compensation + S$10 registration (the lesson''s own recorded money is kept)');
select t.eq((select total_cents from centre_invoices where student_id = '00000000-0000-0000-0000-00000000b9d2' and kind = 'lesson'), 11000, '8: Bea: 2 x S$50 + S$10 registration');
select t.eq((select count(*)::int from centre_invoices where org_id = t.id('b9') and status = 'issued' and number_text like 'INV-%'), 2, '8: numbered');
-- an issued invoice never changes when the settings change afterwards
set role authenticated;
select pg_temp.save(pg_temp.settings('{"one_off_fees":{"registration_cents":2500,"materials_cents":900,"deposit_cents":0},"sibling_discount":{"type":"percent","percent_bp":5000}}', '{"grouping":"family","due_days":30,"review_before_sending":true}', '{"gst_registered":true,"gst_rate_bp":900}'));
create temp table r9 as select pg_temp.run() as j; grant select on r9 to authenticated;
select t.eq((select (j->>'created')::int from r9), 0, '9: a new setting does not re-bill anything already invoiced');
reset role;
select t.eq((select sum(total_cents)::int from centre_invoices where org_id = t.id('b9') and kind = 'lesson' and status = 'issued'), 29000, '9: the two issued invoices still total S$290.00');
select t.eq((select count(*)::int from centre_invoices where org_id = t.id('b9') and kind = 'lesson' and status = 'issued' and due_date = issue_date + 14 and gst_cents = 0), 2, '9: and keep their own due date and GST');
select t.eq((select count(*)::int from centre_invoice_lines l join centre_invoices i on i.id = l.invoice_id where i.org_id = t.id('b9') and l.lesson_id is not null), 6, '9: six lesson lines, none rewritten');

-- ===================================================================== 10. what stays as it was: late fees (post-issue) and deposits
select t.ok((select bool_or(prosrc like '%org_settings_on(p_org, inv.due_date)%') from pg_proc where pronamespace = 'public'::regnamespace and proname = 'centre_late_fee_scan'), '10: late fees still read the settings in force on the invoice''s DUE date');
select t.ok((select prosrc like '%coalesce(org_settings_on(p_org, p_today), org_settings_on(p_org, p_ms))%' from pg_proc where pronamespace = 'public'::regnamespace and proname = 'centre_deposit_run_candidates'), '10: deposits still follow today (B5-FIX)');
select t.ok((select prosrc like '%B9-SET%' and prosrc like '%coalesce(org_settings_on(p_org, p_today), org_settings_on(p_org, ms))%' from pg_proc where pronamespace = 'public'::regnamespace and proname = 'centre_invoice_run_rows'), '10: the run''s lines read today first');
select t.ok((select prosrc like '%B9-SET%' and prosrc not like '%org_settings_on(p_org, ms), org_settings_on(p_org, today)%' from pg_proc where pronamespace = 'public'::regnamespace and proname in ('centre_invoice_run_preview') limit 1), '10: the preview reads today first');
select t.ok((select prosrc like '%B9-SET%' and prosrc not like '%org_settings_on(p_org, ms), org_settings_on(p_org, today)%' from pg_proc where pronamespace = 'public'::regnamespace and proname in ('centre_invoice_run_create_drafts') limit 1), '10: Create drafts reads today first');

-- ===================================================================== 11. a settings version that starts LATER than today is not read yet (the 1st's and today's are the only ones in force)
set role authenticated;
select org_save_settings(t.id('b9'), pg_temp.settings('{}', '{"grouping":"student"}'), (select (date_trunc('month', today) + interval '1 month')::date from td));
select t.as(:'o1');
create temp table p11 as select pg_temp.pv() as j; grant select on p11 to authenticated;
select t.ok((select j->>'grouping' = 'family' from p11), '11: a version that starts next month is not in force today, so the run ignores it');
reset role;
select 'b9_set_test: all assertions done' as result;
