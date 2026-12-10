-- REV1 tests: centre_revenue (Money > Revenue). Runs after std3_centre_test.sql in the same throwaway database (reuses the t.* helpers).
-- Builds its own centre and made-up people. Checks: the owner sees the right totals; credit notes are subtracted; deposits, drafts, void documents,
-- opening balances, internal moves (family credit) and cancelled lessons with an empty charge are not counted; reversals are; breakdowns by subject,
-- year and tutor; tutor pay only for callers who may see pay; tutors, parents, switched-off staff, staff without view_revenue, other centres, solo
-- owners and anonymous callers are refused.
\set ON_ERROR_STOP on
set client_min_messages = notice;

insert into auth.users(id, email) values
  ('00000000-0000-0000-0000-0000000ae101', 'rev.owner@centre.test'),  ('00000000-0000-0000-0000-0000000ae102', 'rev.viewer@centre.test'),
  ('00000000-0000-0000-0000-0000000ae103', 'rev.invoices@centre.test'), ('00000000-0000-0000-0000-0000000ae104', 'rev.tutor1@centre.test'),
  ('00000000-0000-0000-0000-0000000ae105', 'rev.tutor2@centre.test'),  ('00000000-0000-0000-0000-0000000ae106', 'rev.parent@centre.test'),
  ('00000000-0000-0000-0000-0000000ae107', 'rev.off@centre.test'),     ('00000000-0000-0000-0000-0000000ae108', 'rev.other@centre.test'),
  ('00000000-0000-0000-0000-0000000ae109', 'rev.paystaff@centre.test')
on conflict do nothing;
\set own  '00000000-0000-0000-0000-0000000ae101'
\set view '00000000-0000-0000-0000-0000000ae102'
\set invs '00000000-0000-0000-0000-0000000ae103'
\set tu1  '00000000-0000-0000-0000-0000000ae104'
\set tu2  '00000000-0000-0000-0000-0000000ae105'
\set par  '00000000-0000-0000-0000-0000000ae106'
\set off  '00000000-0000-0000-0000-0000000ae107'
\set oth  '00000000-0000-0000-0000-0000000ae108'
\set pays '00000000-0000-0000-0000-0000000ae109'

-- the month under test is LAST month (so payments in it are in the past); "now" is this month
create temp table rv(m date, cm date);
insert into rv select (date_trunc('month', current_date) - interval '1 month')::date, date_trunc('month', current_date)::date;
grant select on rv to public;

set role authenticated; select t.as(:'own');
select t.put('rc', org_create_centre('Revenue Centre', jsonb_set(t.centre_settings(), '{profile,gst_registered}', 'false')));
select t.as(:'oth');
select t.put('rx', org_create_centre('Other Revenue Centre', jsonb_set(t.centre_settings(), '{profile,gst_registered}', 'false')));
reset role; select set_config('request.jwt.claims', '', false);
insert into memberships(org_id, user_id, display_name, role, permissions, status) values
  (t.id('rc'), :'view', 'Viewer Vic',    'staff', array['view_revenue'], 'active'),
  (t.id('rc'), :'invs', 'Invoices Ida',  'staff', array['issue_invoices', 'record_payments'], 'active'),
  (t.id('rc'), :'pays', 'Pay Pam',       'staff', array['view_revenue', 'run_tutor_pay'], 'active'),
  (t.id('rc'), :'tu1',  'Tutor Tan',     'tutor', '{}', 'active'),
  (t.id('rc'), :'tu2',  'Tutor Lim',     'tutor', '{}', 'active'),
  (t.id('rc'), :'par',  'Parent Pat',    'parent', '{}', 'active'),
  (t.id('rc'), :'off',  'Off Olly',      'staff', array['view_revenue', 'run_tutor_pay'], 'disabled');
select t.put('m1', (select id from memberships where org_id = t.id('rc') and user_id = :'tu1'));
select t.put('m2', (select id from memberships where org_id = t.id('rc') and user_id = :'tu2'));

insert into households(id, org_id, name) values
  ('00000000-0000-0000-0000-0000000ae201', t.id('rc'), 'Family One'), ('00000000-0000-0000-0000-0000000ae202', t.id('rc'), 'Family Two'),
  ('00000000-0000-0000-0000-0000000ae203', t.id('rx'), 'Family Elsewhere');
insert into students(id, tutor_id, org_id, name, household_id, level) values
  ('00000000-0000-0000-0000-0000000ae301', :'own', t.id('rc'), 'Ana Sec', '00000000-0000-0000-0000-0000000ae201', 'Sec 2 G3'),
  ('00000000-0000-0000-0000-0000000ae302', :'own', t.id('rc'), 'Ben Pri', '00000000-0000-0000-0000-0000000ae202', 'Pri 5'),
  ('00000000-0000-0000-0000-0000000ae303', :'own', t.id('rc'), 'Cal Sec', '00000000-0000-0000-0000-0000000ae202', 'Sec 2 G1'),
  ('00000000-0000-0000-0000-0000000ae304', :'oth', t.id('rx'), 'Dee Else', '00000000-0000-0000-0000-0000000ae203', 'Sec 2 G3');
-- last month's lessons: L1 Maths (Ana, Tan), L2 English (Ben, Lim), L3 Maths (Cal, Tan): L1+L3 are ONE class session; L4 cancelled with an EMPTY charge
-- (Ben, Lim: never invoiced); L5 Science (Ben, Lim) only on a DRAFT; L6 a lesson of the other centre
insert into lessons(id, tutor_id, org_id, student_id, lesson_date, start_time, end_time, rate, amount, status, subject, taught_by, session_id, compensation) values
  ('00000000-0000-0000-0000-0000000ae401', :'own', t.id('rc'), '00000000-0000-0000-0000-0000000ae301', (select m from rv) + 3, '16:00', '17:00', 50, 50, 'done', 'Maths',   t.id('m1'), '00000000-0000-0000-0000-0000000ae4ff', null),
  ('00000000-0000-0000-0000-0000000ae402', :'own', t.id('rc'), '00000000-0000-0000-0000-0000000ae302', (select m from rv) + 4, '16:00', '17:00', 40, 40, 'done', 'English', t.id('m2'), null, null),
  ('00000000-0000-0000-0000-0000000ae403', :'own', t.id('rc'), '00000000-0000-0000-0000-0000000ae303', (select m from rv) + 3, '16:00', '17:00', 30, 30, 'done', 'Maths',   t.id('m1'), '00000000-0000-0000-0000-0000000ae4ff', null),
  ('00000000-0000-0000-0000-0000000ae404', :'own', t.id('rc'), '00000000-0000-0000-0000-0000000ae302', (select m from rv) + 5, '16:00', '17:00', 40, 40, 'cancelled', 'English', t.id('m2'), null, null),
  ('00000000-0000-0000-0000-0000000ae405', :'own', t.id('rc'), '00000000-0000-0000-0000-0000000ae302', (select m from rv) + 6, '16:00', '17:00', 25, 25, 'done', 'Science', t.id('m2'), null, null),
  ('00000000-0000-0000-0000-0000000ae406', :'oth', t.id('rx'), '00000000-0000-0000-0000-0000000ae304', (select m from rv) + 3, '16:00', '17:00', 99, 99, 'done', 'Maths',   null, null, null);

-- a document with lines (not GST-registered: total = sum of the lines), then issued with chosen dates (the guard keeps the given issue date)
create function pg_temp.doc(k text, org uuid, kind text, hh uuid, period date, cents bigint[], lessons uuid[], credits uuid default null) returns uuid
language plpgsql as $$
declare id uuid := gen_random_uuid(); i int; tot bigint := (select sum(c) from unnest(cents) c);
begin
  insert into centre_invoices(id, org_id, kind, household_id, credits_invoice_id, period_start, period_end, reason, imported_number, gst_registered, gst_rate_bp, gst_inclusive, net_cents, gst_cents, total_cents)
  values (id, org, kind, hh, credits, period, (period + interval '1 month' - interval '1 day')::date, case when kind = 'credit_note' then 'goodwill' end,
          case when kind = 'opening' then 'OLD-' || k end, false, 0, false, tot, 0, tot);
  for i in 1 .. array_length(cents, 1) loop
    insert into centre_invoice_lines(org_id, invoice_id, position, lesson_id, description, qty, unit_cents) values (org, id, i, lessons[i], 'Line ' || i, 1, cents[i]);
  end loop;
  perform t.put(k, id); return id;
end $$;
create function pg_temp.issue(k text, on_day date, due date) returns void language sql as $$ update centre_invoices set status = 'issued', issue_date = on_day, due_date = due where id = t.id(k) $$;
grant execute on all functions in schema pg_temp to public;

-- I1 Family One: Ana's Maths S$50 + a S$5 discount line = S$45, due long ago (overdue).   I2 Family Two: Ben's English S$40 + Cal's Maths S$30 = S$70, due next week.
select pg_temp.doc('I1', t.id('rc'), 'lesson', '00000000-0000-0000-0000-0000000ae201', (select m from rv), array[5000, -500]::bigint[], array['00000000-0000-0000-0000-0000000ae401', null]::uuid[]);
select pg_temp.issue('I1', (select m from rv) + 1, (select m from rv) + 8);
select pg_temp.doc('I2', t.id('rc'), 'lesson', '00000000-0000-0000-0000-0000000ae202', (select m from rv), array[4000, 3000]::bigint[], array['00000000-0000-0000-0000-0000000ae402', '00000000-0000-0000-0000-0000000ae403']::uuid[]);
select pg_temp.issue('I2', current_date, current_date + 7);
-- D1 a refundable deposit S$60 (not revenue). OP1 an opening balance S$80 (old books, not revenue). DR a draft (Ben's Science). VD a void draft.
select pg_temp.doc('D1', t.id('rc'), 'deposit', '00000000-0000-0000-0000-0000000ae201', (select m from rv), array[6000]::bigint[], array[null]::uuid[]);
select pg_temp.issue('D1', (select m from rv) + 1, (select m from rv) + 8);
select pg_temp.doc('VD', t.id('rc'), 'lesson', '00000000-0000-0000-0000-0000000ae202', (select m from rv), array[9900]::bigint[], array[null]::uuid[]);
update centre_invoices set status = 'void', void_reason = 'test' where id = t.id('VD');
select pg_temp.doc('DR', t.id('rc'), 'lesson', '00000000-0000-0000-0000-0000000ae202', (select m from rv), array[2500]::bigint[], array['00000000-0000-0000-0000-0000000ae405']::uuid[]);
-- CN1: a S$10 credit note on I1 (issued THIS month: it still lowers last month, the month of the invoice it credits). CND: S$15 credit on the deposit (not revenue).
select pg_temp.doc('CN1', t.id('rc'), 'credit_note', '00000000-0000-0000-0000-0000000ae201', (select m from rv), array[1000]::bigint[], array[null]::uuid[], t.id('I1'));
select pg_temp.issue('CN1', current_date, null);
select pg_temp.doc('CND', t.id('rc'), 'credit_note', '00000000-0000-0000-0000-0000000ae201', (select m from rv), array[1500]::bigint[], array[null]::uuid[], t.id('D1'));
select pg_temp.issue('CND', current_date, null);
-- LF: a S$10 late fee on I1, charged today: it counts in THIS month (its period copies I1's, the issue date decides)
select pg_temp.doc('LF', t.id('rc'), 'late_fee', '00000000-0000-0000-0000-0000000ae201', (select m from rv), array[1000]::bigint[], array[null]::uuid[]);
select pg_temp.issue('LF', current_date, current_date + 7);
-- OP1: an OPENING balance of S$80 carried over from the centre's old books (not revenue of any month here)
select pg_temp.doc('OP1', t.id('rc'), 'opening', '00000000-0000-0000-0000-0000000ae202', (select m from rv), array[8000]::bigint[], array[null]::uuid[]);
update centre_invoices set status = 'issued', issue_date = (select m from rv) + 1, due_date = (select m from rv) + 8 where id = t.id('OP1');
-- the other centre: an issued S$99 invoice that must never show up here
select pg_temp.doc('X1', t.id('rx'), 'lesson', '00000000-0000-0000-0000-0000000ae203', (select m from rv), array[9900]::bigint[], array['00000000-0000-0000-0000-0000000ae406']::uuid[]);
select pg_temp.issue('X1', (select m from rv) + 1, (select m from rv) + 8);

-- payments, through the app's own functions (the owner signed in)
select t.as(:'own');
-- P1 last month: S$60 for the deposit D1; P1b the same day: S$20 towards I1
select t.put('P1', (centre_record_payment(t.id('rc'), '00000000-0000-0000-0000-0000000ae201', 'cash', 6000, (select m from rv) + 10, 'P1', array[t.id('D1')], 'Mum', null) ->> 'payment_id')::uuid);
select t.put('P1b', (centre_record_payment(t.id('rc'), '00000000-0000-0000-0000-0000000ae201', 'cash', 2000, (select m from rv) + 10, 'P1b', array[t.id('I1')], 'Mum', null) ->> 'payment_id')::uuid);
-- P2 this month: S$15 on I2; P3 last month S$12 on I2, reversed this month (bounced)
select t.put('P2', (centre_record_payment(t.id('rc'), '00000000-0000-0000-0000-0000000ae202', 'bank', 1500, current_date, 'P2', array[t.id('I2')], 'Dad', null) ->> 'payment_id')::uuid);
select t.put('P3', (centre_record_payment(t.id('rc'), '00000000-0000-0000-0000-0000000ae202', 'bank', 1200, (select m from rv) + 12, 'P3', array[t.id('I2')], 'Dad', null) ->> 'payment_id')::uuid);
select centre_reverse_payment(t.id('P3'), 'bounced');
reset role; select set_config('request.jwt.claims', '', false);
-- P4 an INTERNAL move (paid from family credit, S$5 on I1, last month): it settles I1 but is not cash collected
insert into centre_payments(id, org_id, household_id, method, amount_cents, received_on, reference) values
  ('00000000-0000-0000-0000-0000000ae501', t.id('rc'), '00000000-0000-0000-0000-0000000ae201', 'family_credit', 500, (select m from rv) + 15, 'credit');
insert into centre_payment_allocations(org_id, payment_id, invoice_id, cents) values (t.id('rc'), '00000000-0000-0000-0000-0000000ae501', t.id('I1'), 500);
-- tutor pay: Tan paid S$30 last month; Lim S$20 last month, reversed this month; Lim S$18 this month
insert into tutor_pay_payments(id, org_id, membership_id, tutor_name, period_from, period_to, amount_cents, paid_on, method) values
  ('00000000-0000-0000-0000-0000000ae601', t.id('rc'), t.id('m1'), 'Tutor Tan', (select m from rv) - 31, (select m from rv) - 1, 3000, (select m from rv) + 7, 'bank'),
  ('00000000-0000-0000-0000-0000000ae602', t.id('rc'), t.id('m2'), 'Tutor Lim', (select m from rv) - 31, (select m from rv) - 1, 2000, (select m from rv) + 7, 'bank'),
  ('00000000-0000-0000-0000-0000000ae603', t.id('rc'), t.id('m2'), 'Tutor Lim', (select m from rv), (select m from rv) + 20, 1800, current_date, 'paynow');
insert into tutor_pay_payments(org_id, kind, reverses_payment_id, membership_id, tutor_name, period_from, period_to, amount_cents, paid_on, method) values
  (t.id('rc'), 'reversal', '00000000-0000-0000-0000-0000000ae602', t.id('m2'), 'Tutor Lim', (select m from rv) - 31, (select m from rv) - 1, 2000, current_date, 'bank');

-- the call, as someone
create function pg_temp.rev(p_user text, p_month date default null) returns jsonb language plpgsql as $$
declare r jsonb;
begin
  perform set_config('request.jwt.claims', json_build_object('sub', p_user, 'role', 'authenticated')::text, false);
  execute 'set local role authenticated';
  r := centre_revenue(t.id('rc'), p_month);
  execute 'reset role';
  perform set_config('request.jwt.claims', '', false);
  return r;
end $$;
create function pg_temp.refused(p_user text, p_org uuid, p_expect text, p_msg text) returns void language plpgsql as $$
declare m text := 'allowed';
begin
  perform set_config('request.jwt.claims', case when p_user is null then '' else json_build_object('sub', p_user, 'role', 'authenticated')::text end, false);
  begin
    if p_user is null then execute 'set local role anon'; else execute 'set local role authenticated'; end if;
    perform centre_revenue(p_org, null);
  exception when others then m := sqlerrm; end;
  execute 'reset role';
  perform set_config('request.jwt.claims', '', false);
  if m not like p_expect || '%' then raise exception 'FAIL: % (got "%", expected "%...")', p_msg, m, p_expect; end if;
  raise notice 'PASS refused: %', p_msg;
end $$;
grant execute on all functions in schema pg_temp to public;
create temp table r_last as select pg_temp.rev(:'own', (select m from rv)) as j;
create temp table r_now as select pg_temp.rev(:'own') as j;

-- ===================================================================== 1. the owner, last month
select t.eq((select (j->'summary'->>'invoiced_cents')::bigint from r_last), 11500, 'invoiced: I1 S$45 + I2 S$70 (no deposit, draft, void, opening or other centre)');
select t.eq((select (j->'summary'->>'credited_cents')::bigint from r_last), 1000, 'credit notes against last month''s invoices: S$10 (the deposit''s credit note is left out)');
select t.eq((select (j->'series'->11->>'invoiced_cents')::bigint from r_last), 10500, 'the chart''s invoiced bar = invoiced − credit notes = S$105');
select t.eq((select (j->'summary'->>'invoices')::int from r_last), 2, 'two invoices counted');
select t.eq((select (j->'summary'->>'collected_cents')::bigint from r_last), 4700,
            'collected: P1 + P1b S$80 − the S$45 that paid the deposit (S$60 less its S$15 credit note; the S$15 extra is family credit, still cash in) + P3 S$12 (its reversal is this month); the family-credit move is not cash');
select t.eq((select (j->'summary'->>'outstanding_cents')::bigint from r_last), 6500, 'outstanding today: I1 45−10−20−5 = S$10, I2 70−15 = S$55 (P3 was reversed)');
select t.eq((select (j->'summary'->>'overdue_cents')::bigint from r_last), 1000, 'overdue: only I1 (S$10) is past its due date');
select t.eq((select (j->'summary'->>'overdue_invoices')::int from r_last), 1, 'one overdue invoice');
select t.eq((select (j->'summary'->>'tutor_pay_cents')::bigint from r_last), 5000, 'tutor pay recorded last month: Tan S$30 + Lim S$20 (the reversal is this month)');
select t.eq((select (j->'deposits'->>'received_cents')::bigint from r_last), 4500, 'deposit money received last month, on its own: S$45');
select t.ok((select j->>'month' = to_char((select m from rv), 'YYYY-MM-DD') and jsonb_array_length(j->'series') = 12 and j->'series'->11->>'month' = j->>'month' and (j->>'can_see_pay')::boolean from r_last),
            'twelve months ending with the chosen one; the owner may see pay');
select t.ok((select bool_and((x->>'invoiced_cents')::bigint = 0) from r_last, jsonb_array_elements(j->'series') with ordinality e(x, n) where n < 12), 'nothing in the eleven months before');

-- breakdowns (invoiced lesson lines of last month, before discounts and credit notes)
select t.ok((select j->'by_subject' = '[{"subject":"Maths","lessons":2,"invoiced_cents":8000},{"subject":"English","lessons":1,"invoiced_cents":4000}]'::jsonb from r_last),
            'by subject: Maths S$80 (2 lessons), English S$40; the cancelled lesson with no charge and the draft''s Science are not there');
select t.ok((select j->'by_year' = '[{"year":"Sec 2","students":2,"lessons":2,"invoiced_cents":8000},{"year":"Pri 5","students":1,"lessons":1,"invoiced_cents":4000}]'::jsonb from r_last),
            'by year: "Sec 2 G3" and "Sec 2 G1" are one year (Sec 2); Pri 5');
select t.ok((select j->'by_tutor' = jsonb_build_array(
               jsonb_build_object('membership_id', t.id('m1'), 'name', 'Tutor Tan', 'lessons_taught', 1, 'invoiced_cents', 8000, 'pay_cents', 3000),
               jsonb_build_object('membership_id', t.id('m2'), 'name', 'Tutor Lim', 'lessons_taught', 2, 'invoiced_cents', 4000, 'pay_cents', 2000)) from r_last),
            'by tutor: Tan taught ONE class (two students), S$80 billed, S$30 paid; Lim taught 2 (English, Science), S$40 billed, S$20 paid');

-- ===================================================================== 2. the owner, this month
select t.eq((select (j->'summary'->>'invoiced_cents')::bigint from r_now), 1000, 'this month: only the late fee (S$10) charged today');
select t.eq((select (j->'summary'->>'collected_cents')::bigint from r_now), 300, 'this month: P2 S$15 − P3''s S$12 reversal = S$3');
select t.eq((select (j->'summary'->>'tutor_pay_cents')::bigint from r_now), -200, 'this month: Lim S$18 − the S$20 reversal = −S$2');
select t.eq((select (j->'series'->10->>'invoiced_cents')::bigint from r_now), 10500, 'last month is the bar before');
select t.ok((select j->>'month' = j->>'this_month' and j->>'today' = to_char(current_date, 'YYYY-MM-DD') from r_now), 'no month = this month in the centre''s time zone');

-- ===================================================================== 3. who sees what
select t.ok((select (j->>'can_see_pay')::boolean = false and j->'summary'->'tutor_pay_cents' = 'null'::jsonb and (j->'series'->11->'tutor_pay_cents') = 'null'::jsonb
                    and (select bool_and(x->'pay_cents' = 'null'::jsonb) from jsonb_array_elements(j->'by_tutor') x)
                    and (j->'summary'->>'invoiced_cents')::bigint = 11500
               from (select pg_temp.rev(:'view', (select m from rv)) j) z),
            'staff with view_revenue only: the same revenue, but no tutor pay anywhere');
select t.ok((select (j->>'can_see_pay')::boolean and (j->'summary'->>'tutor_pay_cents')::bigint = 5000 from (select pg_temp.rev(:'pays', (select m from rv)) j) z),
            'staff with view_revenue + run_tutor_pay: tutor pay too');
select pg_temp.refused(:'invs', t.id('rc'), 'NOT_ALLOWED', 'staff who issue invoices but have no view_revenue');
select pg_temp.refused(:'tu1',  t.id('rc'), 'NOT_FOUND', 'a centre tutor gets nothing');
select pg_temp.refused(:'tu2',  t.id('rc'), 'NOT_FOUND', 'another centre tutor gets nothing');
select pg_temp.refused(:'par',  t.id('rc'), 'NOT_FOUND', 'a parent gets nothing');
select pg_temp.refused(:'off',  t.id('rc'), 'NOT_FOUND', 'switched-off staff get nothing');
select pg_temp.refused(:'oth',  t.id('rc'), 'NOT_FOUND', 'the owner of another centre gets nothing');
select pg_temp.refused(:'own',  t.id('rx'), 'NOT_FOUND', 'and this owner gets nothing of the other centre');
select pg_temp.refused(:'own',  org_personal(:'own'), 'NOT_FOUND', 'a solo organisation is not a centre');
select pg_temp.refused('00000000-0000-0000-0000-0000000aeeee', t.id('rc'), 'NOT_FOUND', 'a stranger gets nothing');
select pg_temp.refused(null, t.id('rc'), 'permission denied', 'anonymous callers can''t even call it');
select t.ok(not has_function_privilege('anon', 'public.centre_revenue(uuid, date)', 'execute'), 'anon has no execute right');
select t.ok(has_function_privilege('authenticated', 'public.centre_revenue(uuid, date)', 'execute'), 'signed-in users may call it (the function decides)');
select t.ok((select prosecdef and proconfig::text like '%search_path=public%' and provolatile = 's' from pg_proc where oid = 'public.centre_revenue(uuid, date)'::regprocedure),
            'security definer, search_path pinned, read-only (stable)');
do $$ begin
  perform set_config('request.jwt.claims', json_build_object('sub', '00000000-0000-0000-0000-0000000ae101', 'role', 'authenticated')::text, false);
  begin perform centre_revenue(t.id('rc'), date '1999-12-01'); raise exception 'FAIL: a month before 2000 was accepted';
  exception when others then if sqlerrm not like 'BAD_MONTH%' then raise; end if; end;
  perform set_config('request.jwt.claims', '', false);
  raise notice 'PASS a month before 2000 is refused (BAD_MONTH)';
end $$;

-- ===================================================================== 4. it changed nothing
select t.eq((select count(*) from centre_invoices where org_id = t.id('rc')), 9, 'no document added or removed by reading');
select set_config('request.jwt.claims', '', false);
\echo PASS rev1_revenue_test
