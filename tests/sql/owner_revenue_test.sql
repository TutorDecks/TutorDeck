-- OWNER REVENUE tests: centre_owner_revenue (db/migration_owner_revenue.sql). The 12-month series (invoiced before GST minus credit notes, collected,
-- tutor pay earned incl. bonuses), the chosen month's outstanding and margin, the breakdown by subject / year / tutor, deposits left out, a future month
-- brought back to this month, and WHO may call it: the owner only (staff with View revenue / Run tutor pay, tutors, other owners, solo, anonymous are refused).
-- Runs after b14_fix_test.sql in the same throwaway database (reuses the t.* helpers). All names are FAKE. Dates are relative to today.
\set ON_ERROR_STOP on
set client_min_messages = notice;

insert into auth.users(id, email) values
  ('00000000-0000-0000-0000-00000000eaa1', 'or.owner@centre.test'), ('00000000-0000-0000-0000-00000000eaa2', 'or.staff@centre.test'),
  ('00000000-0000-0000-0000-00000000eaa3', 'or.tia@centre.test'),   ('00000000-0000-0000-0000-00000000eaa4', 'or.tom@centre.test'),
  ('00000000-0000-0000-0000-00000000eaa5', 'or.owner2@centre.test'), ('00000000-0000-0000-0000-00000000eaa6', 'or.solo@centre.test');
\set o1 '00000000-0000-0000-0000-00000000eaa1'
\set stf '00000000-0000-0000-0000-00000000eaa2'
\set tia '00000000-0000-0000-0000-00000000eaa3'
\set tom '00000000-0000-0000-0000-00000000eaa4'
\set o2 '00000000-0000-0000-0000-00000000eaa5'
\set solo '00000000-0000-0000-0000-00000000eaa6'

-- month M = last month (every lesson on days 3-20, so the month is long enough); M-1 the month before
select date_trunc('month', current_date - interval '1 month')::date as mm \gset
select (:'mm'::date - interval '1 month')::date as mp \gset

create function pg_temp.call(p_user text, p_sql text) returns jsonb language plpgsql as $$
declare r jsonb;
begin
  perform set_config('request.jwt.claims', json_build_object('sub', p_user, 'role', 'authenticated')::text, false);
  perform set_config('role', 'authenticated', true);
  execute p_sql into r;
  perform set_config('role', 'postgres', true);
  return r;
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
grant execute on all functions in schema pg_temp to public;

create function pg_temp.settings() returns jsonb language sql as $$
  select jsonb_set(t.centre_settings(), '{profile,gst_registered}', 'false') || jsonb_build_object(
    'billing', jsonb_build_object('model', 'postpaid_lessons'), 'invoicing', jsonb_build_object('grouping', 'family', 'due_days', 7),
    'tutor_pay', jsonb_build_object('mode', 'full', 'payable_when', 'taught', 'rate_model', 'per_lesson', 'percent_base', 'billed_after_discounts',
                 'part_payments', 'after_full', 'cancelled_lessons', 'pay_if_charged', 'group_count', 'attended', 'adjustments', true,
                 'cycle', jsonb_build_object('cutoff_day', 31, 'pay_day', 7))) $$;

set role authenticated; select t.as(:'o1');
select t.put('R', org_create_centre('Revenue Centre R', pg_temp.settings()));
select t.as(:'o2');
select t.put('R2', org_create_centre('Revenue Centre R2', pg_temp.settings()));
reset role; select set_config('request.jwt.claims', '', false);
insert into org_settings(org_id, version, schema_version, effective_from, settings)
values (t.id('R'), (select coalesce(max(version), 0) + 1 from org_settings where org_id = t.id('R')), 1, '2000-01-01', pg_temp.settings());
insert into memberships(org_id, user_id, display_name, role, permissions, status, employment_type) values
  (t.id('R'), :'stf', 'Staff Sam', 'staff', array['view_revenue', 'run_tutor_pay', 'issue_invoices', 'record_payments'], 'active', null),
  (t.id('R'), :'tia', 'Tutor Tia', 'tutor', '{}', 'active', 'freelancer'),
  (t.id('R'), :'tom', 'Tutor Tom', 'tutor', '{}', 'active', 'freelancer');
select t.put('R_Tia', id) from memberships where org_id = t.id('R') and user_id = :'tia';
select t.put('R_Tom', id) from memberships where org_id = t.id('R') and user_id = :'tom';
select t.put('R_SOLO', org_personal(:'solo'));

insert into households(id, org_id, name) values (gen_random_uuid(), t.id('R'), 'Family One'), (gen_random_uuid(), t.id('R'), 'Family Two');
select t.put('R_h1', id) from households where org_id = t.id('R') and name = 'Family One';
select t.put('R_h2', id) from households where org_id = t.id('R') and name = 'Family Two';
insert into students(id, tutor_id, org_id, name, household_id, level) values
  (gen_random_uuid(), :'o1', t.id('R'), 'Kid One', t.id('R_h1'), 'Sec 3'), (gen_random_uuid(), :'o1', t.id('R'), 'Kid Two', t.id('R_h2'), 'Sec 1');
select t.put('R_s1', id) from students where org_id = t.id('R') and name = 'Kid One';
select t.put('R_s2', id) from students where org_id = t.id('R') and name = 'Kid Two';

-- lessons: one Maths (Tia, level from the student: Sec 3), one English (Tom, level on the lesson: Sec 1), one Maths in M-1 (Tia), one with no tutor in M
create function pg_temp.les(p_label text, p_stu text, p_tutor text, p_date date, p_subject text, p_level text) returns uuid language plpgsql as $$
declare i uuid := gen_random_uuid();
begin
  insert into lessons(id, tutor_id, org_id, student_id, lesson_date, start_time, end_time, rate, amount, status, attendance, subject, level, taught_by)
  values (i, '00000000-0000-0000-0000-00000000eaa1', t.id('R'), t.id(p_stu), p_date, '10:00', '11:00', 50, 50, 'done', 'attended', p_subject, p_level,
          case when p_tutor is null then null else t.id(p_tutor) end);
  perform t.put(p_label, i); return i;
end $$;
select pg_temp.les('L1', 'R_s1', 'R_Tia', :'mm'::date + 3, 'Maths', null);
select pg_temp.les('L2', 'R_s2', 'R_Tom', :'mm'::date + 5, 'English', 'Sec 1');
select pg_temp.les('L0', 'R_s1', 'R_Tia', :'mp'::date + 4, 'Maths', null);
select pg_temp.les('L3', 'R_s1', null, :'mm'::date + 9, 'Maths', null);

-- rates and a bonus, as the owner
select pg_temp.call(:'o1', format('select centre_tutor_rate_set(%L,%L,null,null,%L,3000,null,%L,%L)', t.id('R'), t.id('R_Tia'), 'per_lesson', :'mp'::date, 'Start'));
select pg_temp.call(:'o1', format('select centre_tutor_rate_set(%L,%L,null,null,%L,2000,null,%L,%L)', t.id('R'), t.id('R_Tom'), 'per_lesson', :'mp'::date, 'Start'));
select pg_temp.call(:'o1', format('select centre_tutor_pay_adjust(%L,%L,500,%L,%L)', t.id('R'), t.id('R_Tom'), :'mm'::date + 15, 'Great month'));

-- invoices (no GST): family 1 in M-1 for L0 (4500), family 1 in M for L1 (5000) + L3 (4000), family 2 in M for L2 (4000)
create function pg_temp.inv(p_label text, p_fam text, p_issue date, p_lessons text[], p_cents bigint[]) returns uuid language plpgsql as $$
declare i uuid := gen_random_uuid(); k int; sub bigint := 0;
begin
  insert into centre_invoices(id, org_id, kind, household_id, period_start, period_end) values (i, t.id('R'), 'lesson', t.id(p_fam), date_trunc('month', p_issue)::date, p_issue);
  for k in 1 .. array_length(p_lessons, 1) loop
    insert into centre_invoice_lines(org_id, invoice_id, position, lesson_id, student_id, description, qty, unit_cents)
    values (t.id('R'), i, k, t.id(p_lessons[k]), (select student_id from lessons where id = t.id(p_lessons[k])), 'Lesson', 1, p_cents[k]);
    sub := sub + p_cents[k];
  end loop;
  update centre_invoices set status = 'issued', issue_date = p_issue, due_date = p_issue + 7, net_cents = sub, gst_cents = 0, total_cents = sub where id = i;
  perform t.put(p_label, i); return i;
end $$;
create function pg_temp.pay(p_inv text, p_fam text, p_cents bigint, p_on date) returns uuid language plpgsql as $$
declare p uuid := gen_random_uuid();
begin
  insert into centre_payments(id, org_id, household_id, method, amount_cents, received_on) values (p, t.id('R'), t.id(p_fam), 'cash', p_cents, p_on);
  insert into centre_payment_allocations(org_id, payment_id, invoice_id, cents) values (t.id('R'), p, t.id(p_inv), p_cents);
  return p;
end $$;
select pg_temp.inv('I0', 'R_h1', :'mp'::date + 25, array['L0'], array[4500::bigint]);
select pg_temp.inv('I1', 'R_h1', :'mm'::date + 20, array['L1', 'L3'], array[5000::bigint, 4000]);
select pg_temp.inv('I2', 'R_h2', :'mm'::date + 20, array['L2'], array[4000::bigint]);
select pg_temp.pay('I0', 'R_h1', 4500, :'mm'::date + 2);     -- last month's invoice paid in M: collected in M
select pg_temp.pay('I1', 'R_h1', 6000, :'mm'::date + 22);    -- part of I1 in M
-- a credit note of 1000 on I2 in M
do $$ declare c uuid := gen_random_uuid(); begin
  insert into centre_invoices(id, org_id, kind, household_id, credits_invoice_id, reason) values (c, t.id('R'), 'credit_note', t.id('R_h2'), t.id('I2'), 'Test credit');
  insert into centre_invoice_lines(org_id, invoice_id, position, description, qty, unit_cents) values (t.id('R'), c, 1, 'Credit', 1, 1000);
  update centre_invoices set status = 'issued', issue_date = (select issue_date from centre_invoices where id = t.id('I2')) + 1, net_cents = 1000, total_cents = 1000 where id = c;
end $$;
-- an unissued draft never counts
insert into centre_invoices(org_id, kind, household_id, net_cents, total_cents) values (t.id('R'), 'lesson', t.id('R_h2'), 99900, 99900);

-- ------------------------------------------------------------------ the owner's answer
create temp table rv as select pg_temp.call(:'o1', format('select centre_owner_revenue(%L, %L)', t.id('R'), :'mm')) as j;
grant select on rv to public;
select t.ok((select jsonb_array_length(j->'months') = 12 from rv), 'twelve months come back');
select t.ok((select j->>'month' = to_char(:'mm'::date, 'YYYY-MM') and j->'months'->11->>'month' = to_char(:'mm'::date, 'YYYY-MM') from rv), 'the last month is the chosen month');
select t.eq((select (j->'selected'->>'invoiced_cents')::numeric from rv), 12000, 'invoiced in M = 9000 + 4000 - 1000 credit note (before GST, drafts left out)');
select t.eq((select (j->'months'->10->>'invoiced_cents')::numeric from rv), 4500, 'invoiced in M-1 = 4500');
select t.eq((select (j->'selected'->>'collected_cents')::numeric from rv), 10500, 'collected in M = 4500 + 6000 (by received date)');
select t.eq((select (j->'months'->10->>'collected_cents')::numeric from rv), 0, 'nothing collected in M-1');
select t.eq((select (j->'selected'->>'tutor_pay_cents')::numeric from rv), 5500, 'tutor pay in M = Tia 3000 + Tom 2000 + Tom''s 500 bonus (the no-tutor lesson earns nothing)');
select t.eq((select (j->'months'->10->>'tutor_pay_cents')::numeric from rv), 3000, 'tutor pay in M-1 = Tia 3000');
select t.eq((select (j->'selected'->>'margin_cents')::numeric from rv), 6500, 'margin = invoiced - tutor pay');
select t.eq((select (j->'selected'->>'margin_bp')::numeric from rv), 5417, 'margin 54.17%');
select t.eq((select (j->'selected'->>'outstanding_cents')::numeric from rv), 6000, 'outstanding at the end of M = I1 3000 + I2 3000 (I0 paid)');
select t.eq((select (j->'selected'->>'invoices_owing')::numeric from rv), 2, 'two invoices still owe');
select t.eq((select (j->'selected'->>'unpriced_lessons')::numeric from rv), 0, 'every lesson in M has a rate (the no-tutor one is not a tutor''s)');
select t.ok((select (j->'months'->10->>'outstanding_cents') is null from rv), 'outstanding is only worked out for the chosen month');

-- the breakdown (lessons dated in M)
select t.eq((select (j->'breakdown'->>'lessons')::numeric from rv), 3, 'three lessons in M');
select t.eq((select (x->>'billed_cents')::numeric from rv, jsonb_array_elements(j->'breakdown'->'subject') x where x->>'label' = 'Maths'), 9000, 'Maths billed 5000 + 4000');
select t.eq((select (x->>'tutor_pay_cents')::numeric from rv, jsonb_array_elements(j->'breakdown'->'subject') x where x->>'label' = 'Maths'), 3000, 'Maths tutor pay 3000');
select t.eq((select (x->>'margin_cents')::numeric from rv, jsonb_array_elements(j->'breakdown'->'subject') x where x->>'label' = 'English'), 2000, 'English margin 4000 - 2000');
select t.ok((select j->'breakdown'->'subject'->0->>'label' = 'Maths' from rv), 'biggest subject first');
select t.eq((select (x->>'lessons')::numeric from rv, jsonb_array_elements(j->'breakdown'->'year') x where x->>'label' = 'Sec 3'), 2, 'Sec 3 comes from the student when the lesson has no level');
select t.eq((select (x->>'billed_cents')::numeric from rv, jsonb_array_elements(j->'breakdown'->'year') x where x->>'label' = 'Sec 1'), 4000, 'Sec 1 from the lesson''s own level');
select t.eq((select (x->>'tutor_pay_cents')::numeric from rv, jsonb_array_elements(j->'breakdown'->'tutor') x where x->>'label' = 'Tutor Tom'), 2000, 'Tom''s lessons earned 2000 (the bonus is not a lesson)');
select t.ok((select (x->>'no_tutor')::boolean and x->>'label' = '' from rv, jsonb_array_elements(j->'breakdown'->'tutor') x where (x->>'billed_cents')::bigint = 4000 and (x->>'tutor_pay_cents')::bigint = 0), 'a lesson with no tutor is its own row');

-- a future month comes back as this month; the default is this month
select t.ok(pg_temp.call(:'o1', format('select centre_owner_revenue(%L, %L)', t.id('R'), current_date + 400))->>'month' = to_char(current_date, 'YYYY-MM'), 'a future month is brought back to this month');
select t.ok((pg_temp.call(:'o1', format('select centre_owner_revenue(%L)', t.id('R')))->>'is_current')::boolean, 'no month = this month');
select t.ok(pg_temp.call(:'o1', format('select centre_owner_revenue(%L)', t.id('R')))->>'tutor_pay_mode' = 'full', 'the tutor pay mode is reported');

-- ------------------------------------------------------------------ who may call
select pg_temp.refused(:'stf', format('select centre_owner_revenue(%L, %L)', t.id('R'), :'mm'), 'NOT_ALLOWED', 'staff with View revenue and Run tutor pay are refused');
select pg_temp.refused(:'tia', format('select centre_owner_revenue(%L, %L)', t.id('R'), :'mm'), 'NOT_FOUND', 'a tutor is refused');
select pg_temp.refused(:'o2', format('select centre_owner_revenue(%L, %L)', t.id('R'), :'mm'), 'NOT_FOUND', 'another centre''s owner is refused');
select pg_temp.refused(:'solo', format('select centre_owner_revenue(%L, %L)', t.id('R_SOLO'), :'mm'), 'NOT_FOUND', 'a solo organisation is refused');
select pg_temp.refused('', format('select centre_owner_revenue(%L, %L)', t.id('R'), :'mm'), 'permission denied', 'anonymous callers can''t run it');
update memberships set status = 'disabled' where org_id = t.id('R') and user_id = :'stf';
select pg_temp.refused(:'stf', format('select centre_owner_revenue(%L, %L)', t.id('R'), :'mm'), 'NOT_FOUND', 'a switched-off member is refused');
select t.ok(pg_temp.call(:'o2', format('select centre_owner_revenue(%L)', t.id('R2')))->'selected'->>'invoiced_cents' = '0', 'an empty centre answers zeros');
select t.ok((select prosecdef and proconfig is not null from pg_proc where proname = 'centre_owner_revenue'), 'SECURITY DEFINER with a pinned search_path');
\echo PASS owner_revenue
