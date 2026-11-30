-- FAMILY TOOLS tests (db/migration_family_tools.sql): add / move / merge / split / split back / credit transfer, the "possibly the same family" hints,
-- what stays with the old family, permissions (tutor, parent, switched-off, outsider, solo, staff without manage_students), idempotence, orphan clean-up,
-- audit without raw numbers, append-only history, the data export catalogue, and that solo tutors' simple household is untouched.
-- Runs after migration_family_tools.sql in the same throwaway database (reuses the t.* helpers). Made-up centres and people; phone numbers are invented.
\set ON_ERROR_STOP on
set client_min_messages = notice;
grant usage on schema t to anon; grant select on t.ids to anon; grant execute on all functions in schema t to anon;   -- test helpers only

insert into auth.users(id, email) values
  ('00000000-0000-0000-0000-0000fa4d0001', 'fam.owner@centre.test'),  ('00000000-0000-0000-0000-0000fa4d0002', 'fam.desk@centre.test'),
  ('00000000-0000-0000-0000-0000fa4d0003', 'fam.cash@centre.test'),   ('00000000-0000-0000-0000-0000fa4d0004', 'fam.billing@centre.test'),
  ('00000000-0000-0000-0000-0000fa4d0005', 'fam.tutor@centre.test'),  ('00000000-0000-0000-0000-0000fa4d0006', 'fam.parent@centre.test'),
  ('00000000-0000-0000-0000-0000fa4d0007', 'fam.off@centre.test'),    ('00000000-0000-0000-0000-0000fa4d0008', 'fam.outsider@centre.test'),
  ('00000000-0000-0000-0000-0000fa4d0009', 'fam.owner2@centre.test'), ('00000000-0000-0000-0000-0000fa4d000a', 'fam.solo@centre.test');
\set o1 '00000000-0000-0000-0000-0000fa4d0001'
\set desk '00000000-0000-0000-0000-0000fa4d0002'
\set cash '00000000-0000-0000-0000-0000fa4d0003'
\set bill '00000000-0000-0000-0000-0000fa4d0004'
\set tut '00000000-0000-0000-0000-0000fa4d0005'
\set par '00000000-0000-0000-0000-0000fa4d0006'
\set off '00000000-0000-0000-0000-0000fa4d0007'
\set out '00000000-0000-0000-0000-0000fa4d0008'
\set o2 '00000000-0000-0000-0000-0000fa4d0009'
\set solo '00000000-0000-0000-0000-0000fa4d000a'

create table if not exists t.texts(k text primary key, v text);
create function t.put_text(p text, v text) returns text language sql as $$ insert into t.texts values (p, v) on conflict (k) do update set v = excluded.v returning v $$;
create function t.text(p text) returns text language sql stable as $$ select v from t.texts where k = p $$;
grant select, insert, update on t.texts to authenticated, anon;
grant execute on function t.put_text(text, text), t.text(text) to authenticated, anon;
create temp table td as select (now() at time zone 'Asia/Singapore')::date as today;
grant select on td to authenticated, anon;

create function pg_temp.settings() returns jsonb language sql as $$
  select jsonb_set(jsonb_set(jsonb_set(t.centre_settings(), '{profile,invoice_prefix}', '"FAM"'),
         '{invoicing}', '{"grouping":"family","due_days":7,"review_before_sending":true}'::jsonb),
         '{payments}', '{"modes":["manual_paynow"],"paynow":{"type":"uen","id":"200812345K"},"partial_payments":true,"overpayments":"credit"}'::jsonb) $$;
create function pg_temp.as_(p text) returns void language sql as $$ select set_config('request.jwt.claims', json_build_object('sub', p, 'role', 'authenticated')::text, false) $$;
create function pg_temp.refused(p_user text, p_sql text, p_expect text, p_msg text) returns void language plpgsql as $$
declare m text := 'allowed';
begin
  perform pg_temp.as_(p_user);
  set role authenticated;
  begin execute p_sql; exception when others then m := sqlerrm; end;
  reset role;
  if m not like p_expect || '%' then raise exception 'FAIL: % (got "%", expected "%...")', p_msg, m, p_expect; end if;
  raise notice 'PASS refused: % (%)', p_msg, m;
end $$;
-- run as a user and return the jsonb answer
create function pg_temp.j(p_user text, p_sql text) returns jsonb language plpgsql as $$
declare r jsonb;
begin perform pg_temp.as_(p_user); set role authenticated; execute 'select to_jsonb(x) from (select ' || p_sql || ' as v) x' into r; reset role; return r->'v'; end $$;
-- an ISSUED invoice for a family (and a student), sub = before GST
create function pg_temp.inv(k text, org uuid, owner uuid, hh uuid, stu uuid, sub bigint) returns uuid language plpgsql as $$
declare iid uuid := gen_random_uuid(); g record; tdy date := (select today from td);
begin
  perform pg_temp.as_(owner::text);
  select * into g from centre_invoice_gst(org, sub, tdy);
  insert into centre_invoices(id, org_id, kind, household_id, student_id, period_start, period_end, gst_registered, gst_rate_bp, gst_inclusive, net_cents, gst_cents, total_cents)
  values (iid, org, 'lesson', hh, stu, date_trunc('month', tdy)::date - 31, date_trunc('month', tdy)::date - 1, g.gst_registered, g.gst_rate_bp, g.gst_inclusive, g.net_cents, g.gst_cents, g.total_cents);
  insert into centre_invoice_lines(org_id, invoice_id, position, student_id, description, qty, unit_cents) values (org, iid, 1, stu, 'Maths lessons', 1, sub);
  update centre_invoices set status = 'issued', issue_date = tdy - 5, due_date = tdy + 7 where centre_invoices.id = iid;
  perform t.put(k, iid);
  return iid;
end $$;
-- a DRAFT lesson invoice for the current month
create function pg_temp.draft(k text, org uuid, owner uuid, hh uuid, stu uuid) returns uuid language plpgsql as $$
declare iid uuid := gen_random_uuid(); tdy date := (select today from td);
begin
  perform pg_temp.as_(owner::text);
  insert into centre_invoices(id, org_id, kind, household_id, student_id, period_start, period_end, gst_registered, gst_rate_bp, gst_inclusive, net_cents, gst_cents, total_cents)
  values (iid, org, 'lesson', hh, stu, date_trunc('month', tdy)::date, date_trunc('month', tdy)::date + 27, false, 0, false, 1000, 0, 1000);
  insert into centre_invoice_lines(org_id, invoice_id, position, student_id, description, qty, unit_cents) values (org, iid, 1, coalesce(stu, (select s.id from students s where s.household_id = hh limit 1)), 'Maths lessons', 1, 1000);
  perform t.put(k, iid);
  return iid;
end $$;
create function pg_temp.pay(p_user uuid, p_org uuid, p_hh uuid, p_amt bigint, p_ids uuid[]) returns jsonb language plpgsql as $$
begin perform pg_temp.as_(p_user::text); return centre_record_payment(p_org, p_hh, 'cash', p_amt, (select today from td), null, p_ids, null, null); end $$;
-- a fingerprint of everything the old family's records hold (documents, payments, credit rows other than family_transfer, deposits): must NOT change on a move
create function pg_temp.fp(p_org uuid, p_hh uuid) returns text language sql security definer as $$
  select md5(coalesce((select string_agg(i::text, '|' order by i.id) from centre_invoices i where i.org_id = p_org and i.household_id = p_hh and i.number_seq is not null), '') ||
             coalesce((select string_agg(p::text, '|' order by p.id) from centre_payments p where p.org_id = p_org and p.household_id = p_hh), '') ||
             coalesce((select string_agg(c::text, '|' order by c.id) from centre_family_credit c where c.org_id = p_org and c.household_id = p_hh and c.kind <> 'family_transfer'), '') ||
             coalesce((select string_agg(d::text, '|' order by d.id) from centre_deposits d where d.org_id = p_org and d.household_id = p_hh), '')) $$;
create function pg_temp.hh_of(p_stu uuid) returns uuid language sql security definer as $$ select household_id from students where id = p_stu $$;
create function pg_temp.st(p_status text, p_id uuid) returns text language sql security definer as $$ select status || ':' || coalesce(void_reason, '') from centre_invoices where id = p_id $$;
create function pg_temp.credit(p_org uuid, p_hh uuid) returns bigint language sql security definer as $$ select centre_credit_balance(p_org, p_hh) $$;
grant execute on all functions in schema pg_temp to public;

-- ===================================================================== the world
select t.put('solo_org', org_personal(:'solo'));
set role authenticated; select pg_temp.as_(:'o1');
select t.put('f1', org_create_centre('Family Test Centre', pg_temp.settings()));
select org_save_settings(t.id('f1'), pg_temp.settings(), date '2000-01-01');
select pg_temp.as_(:'o2');
select t.put('f2', org_create_centre('Other Family Centre', jsonb_set(pg_temp.settings(), '{profile,invoice_prefix}', '"OTH"')));
reset role; select set_config('request.jwt.claims', '', false);
insert into memberships(org_id, user_id, display_name, role, permissions, status) values
  (t.id('f1'), :'desk', 'Front Desk',    'staff',  array['manage_students'], 'active'),
  (t.id('f1'), :'cash', 'Cashier Cy',    'staff',  array['manage_students', 'record_payments'], 'active'),
  (t.id('f1'), :'bill', 'Billing Bea',   'staff',  array['issue_invoices'], 'active'),
  (t.id('f1'), :'tut',  'Tutor Tia',     'tutor',  '{}', 'active'),
  (t.id('f1'), :'par',  'Parent Pia',    'parent', '{}', 'active'),
  (t.id('f1'), :'off',  'Switched off',  'staff',  array['manage_students', 'record_payments'], 'disabled');
select t.put('hG', gen_random_uuid()), t.put('g1', gen_random_uuid());
select t.put('hA', gen_random_uuid()), t.put('hB', gen_random_uuid()), t.put('hC', gen_random_uuid()), t.put('hD', gen_random_uuid()), t.put('hE', gen_random_uuid()), t.put('hX', gen_random_uuid());
insert into households(id, org_id, name) values
  (t.id('hA'), t.id('f1'), 'Lim Family'), (t.id('hB'), t.id('f1'), 'Tan Family'), (t.id('hC'), t.id('f1'), 'Ong Family'), (t.id('hD'), t.id('f1'), 'Goh Family'),
  (t.id('hE'), t.id('f1'), 'Eng Family'), (t.id('hX'), t.id('f2'), 'Elsewhere Family'), (t.id('hG'), t.id('f1'), 'Gee Family');
select t.put('a1', gen_random_uuid()), t.put('a2', gen_random_uuid()), t.put('a3', gen_random_uuid()), t.put('b1', gen_random_uuid()), t.put('c1', gen_random_uuid()),
       t.put('d1', gen_random_uuid()), t.put('e1', gen_random_uuid()), t.put('x1', gen_random_uuid());
insert into students(id, tutor_id, org_id, name, household_id, created_at) values
  (t.id('a1'), :'o1', t.id('f1'), 'Ann Lim',  t.id('hA'), '2026-01-01'), (t.id('a2'), :'o1', t.id('f1'), 'Alan Lim', t.id('hA'), '2026-01-02'),
  (t.id('a3'), :'o1', t.id('f1'), 'Amy Lim',  t.id('hA'), '2026-01-03'), (t.id('b1'), :'o1', t.id('f1'), 'Ben Tan',  t.id('hB'), '2026-01-04'),
  (t.id('c1'), :'o1', t.id('f1'), 'Cara Ong', t.id('hC'), '2026-01-05'), (t.id('d1'), :'o1', t.id('f1'), 'Gina Goh', t.id('hD'), '2026-01-06'),
  (t.id('g1'), :'o1', t.id('f1'), 'Gigi Gee', t.id('hG'), '2026-01-09'), (t.id('e1'), :'o1', t.id('f1'), 'Evan Eng', t.id('hE'), '2026-01-07'), (t.id('x1'), :'o2', t.id('f2'), 'Ellie Else', t.id('hX'), '2026-01-08');
insert into guardians(org_id, household_id, name, phone, email, billing_contact, created_at) values
  (t.id('f1'), t.id('hA'), 'Mrs Lim', '9123 4567', null, true, '2026-01-01'), (t.id('f1'), t.id('hA'), 'Mr Lim', null, 'mr.lim@example.test', false, '2026-01-02'),
  (t.id('f1'), t.id('hB'), 'Mr Tan', '+65 9123 4567', null, true, '2026-01-04'), (t.id('f1'), t.id('hB'), 'Mdm Tan', '8000 2222', null, false, '2026-01-05'),
  (t.id('f1'), t.id('hC'), 'Mr Ong', '8888 1111', null, true, '2026-01-06'), (t.id('f1'), t.id('hG'), 'Mrs Gee', '8555 0000', null, true, '2026-01-09');
update students set contact = '9123 4567', recipient_name = 'Mrs Lim' where id in (t.id('a1'), t.id('a2'), t.id('a3'));
update students set contact = '+65 9123 4567', recipient_name = 'Mr Tan' where id = t.id('b1');
update students set contact = '8888 1111', recipient_name = 'Mr Ong' where id = t.id('c1');
select count(*) as audit_before from audit_log where org_id = t.id('f1') \gset

-- ===================================================================== permissions: who may call
select pg_temp.refused(:'tut', format($q$ select family_list(%L) $q$, t.id('f1')), 'NOT_FOUND', 'a tutor can''t open the Families view (and has no table access)');
select pg_temp.refused(:'par', format($q$ select family_hints(%L) $q$, t.id('f1')), 'NOT_FOUND', 'a parent can''t see hints');
select pg_temp.refused(:'off', format($q$ select family_list(%L) $q$, t.id('f1')), 'NOT_FOUND', 'switched-off staff get nothing');
select pg_temp.refused(:'out', format($q$ select family_get(%L, %L) $q$, t.id('f1'), t.id('hA')), 'NOT_FOUND', 'an outsider gets NOT_FOUND');
select pg_temp.refused(:'solo', format($q$ select family_list(%L) $q$, t.id('solo_org')), 'NOT_FOUND', 'a solo organisation has no family tools');
select pg_temp.refused(:'bill', format($q$ select family_list(%L) $q$, t.id('f1')), 'NOT_ALLOWED', 'staff without manage_students are refused (list)');
select pg_temp.refused(:'bill', format($q$ select family_move_student(%L, %L, %L, 'x') $q$, t.id('f1'), t.id('a3'), t.id('hC')), 'NOT_ALLOWED', 'staff without manage_students can''t move a student');
select pg_temp.refused(:'bill', format($q$ select family_merge(%L, %L, %L, 'same family') $q$, t.id('f1'), t.id('hA'), t.id('hB')), 'NOT_ALLOWED', 'staff without manage_students can''t merge');
select pg_temp.refused(:'tut', format($q$ select family_merge(%L, %L, %L, 'same family') $q$, t.id('f1'), t.id('hA'), t.id('hB')), 'NOT_FOUND', 'a tutor can''t merge');
select pg_temp.refused(:'tut', format($q$ select family_split(%L, %L, %L, '{}', 'New', 'x') $q$, t.id('f1'), t.id('hA'), array[t.id('a3')]), 'NOT_FOUND', 'a tutor can''t split');
select pg_temp.refused(:'tut', format($q$ select count(*) from family_events $q$), 'permission denied', 'a tutor has no table access to the history');
select pg_temp.refused(:'o1',  format($q$ select count(*) from family_events $q$), 'permission denied', 'not even the owner reads the table directly (functions only)');
select pg_temp.refused(:'o2', format($q$ select family_get(%L, %L) $q$, t.id('f1'), t.id('hA')), 'NOT_FOUND', 'the owner of another centre gets NOT_FOUND');
select pg_temp.refused(:'o2', format($q$ select family_move_student(%L, %L, %L, 'x') $q$, t.id('f2'), t.id('a3'), t.id('hX')), 'NOT_FOUND', 'another centre''s student id is "not found" for this centre');
select pg_temp.refused(:'o2', format($q$ select family_move_student(%L, %L, %L, 'x') $q$, t.id('f2'), t.id('x1'), t.id('hA')), 'NOT_FOUND', 'another centre''s family id is "not found"');
select t.ok(pg_temp.j(:'desk', format('family_list(%L)', t.id('f1')))->>'total' = '6', 'staff with manage_students see the six families (Elsewhere is another centre)');
select t.ok(pg_temp.j(:'o1', format('family_list(%L)', t.id('f1')))->>'total' = '6', 'the owner sees them too');

-- ===================================================================== list, search, hints
select t.ok(jsonb_array_length(pg_temp.j(:'desk', format('family_list(%L, %L)', t.id('f1'), 'lim'))->'rows') = 1, 'search finds a family by its name');
select t.ok(jsonb_array_length(pg_temp.j(:'desk', format('family_list(%L, %L)', t.id('f1'), 'alan'))->'rows') = 1, 'search finds a family by a student''s name');
select t.ok(jsonb_array_length(pg_temp.j(:'desk', format('family_list(%L, %L)', t.id('f1'), 'mr.lim@'))->'rows') = 1, 'search finds a family by a guardian''s email');
select t.ok(jsonb_array_length(pg_temp.j(:'desk', format('family_list(%L, %L)', t.id('f1'), '+65 9123 4567'))->'rows') = 2, 'search by phone digits finds both families that share the number');
select t.ok(jsonb_array_length(pg_temp.j(:'desk', format('family_list(%L, %L)', t.id('f1'), 'zzzz'))->'rows') = 0, 'search with no match: empty');
select t.ok(jsonb_array_length(pg_temp.j(:'desk', format('family_list(%L, %L, 1, 2)', t.id('f1'), null))->'rows') = 2, 'paging: two per page');
select t.ok((pg_temp.j(:'desk', format('family_list(%L)', t.id('f1'))))->'hints' = '1', 'one hint: Lim and Tan share a phone number');
select t.ok((select bool_and((r->>'possibly_same')::boolean = (r->>'name' in ('Lim Family', 'Tan Family'))) from jsonb_array_elements(pg_temp.j(:'desk', format('family_list(%L)', t.id('f1')))->'rows') r), 'only those two families are flagged "possibly the same"');
select t.put_text('hint_key', pg_temp.j(:'desk', format('family_hints(%L)', t.id('f1')))->'hints'->0->>'key');
select t.ok(pg_temp.j(:'desk', format('family_hints(%L)', t.id('f1')))::text !~ '9123', 'a hint never shows the number itself');
select t.ok(pg_temp.j(:'desk', format('family_hints(%L)', t.id('f1')))->'hints'->0->>'phone_end' = '567', 'it shows only the last three digits');
select t.ok(jsonb_array_length(pg_temp.j(:'desk', format('family_hints(%L)', t.id('f1')))->'hints'->0->'families') = 2, 'and the two families');
select pg_temp.refused(:'desk', format($q$ select family_dismiss_hint(%L, 'nonsense') $q$, t.id('f1')), 'NOT_FOUND', 'dismissing a hint that doesn''t exist');
select pg_temp.refused(:'bill', format($q$ select family_dismiss_hint(%L, %L) $q$, t.id('f1'), t.text('hint_key')), 'NOT_ALLOWED', 'staff without manage_students can''t dismiss');
select pg_temp.j(:'desk', format('family_dismiss_hint(%L, %L)', t.id('f1'), t.text('hint_key')));
select t.ok(jsonb_array_length(pg_temp.j(:'desk', format('family_hints(%L)', t.id('f1')))->'hints') = 0 and pg_temp.j(:'desk', format('family_list(%L)', t.id('f1')))->'hints' = '0', 'dismissed: the hint is gone from the list and the count');
select pg_temp.refused(:'desk', format($q$ select family_dismiss_hint(%L, %L) $q$, t.id('f1'), t.text('hint_key')), 'NOT_FOUND', 'dismissing again: nothing to dismiss (no duplicate)');
-- a family with no guardians, and a family with nothing in common, never produce a hint
select t.ok(not exists (select 1 from jsonb_array_elements(pg_temp.j(:'desk', format('family_list(%L)', t.id('f1')))->'rows') r where (r->>'possibly_same')::boolean), 'nobody is flagged after the dismissal');

-- ===================================================================== money to protect: invoices, payments, credit, deposits, drafts
select set_config('request.jwt.claims', '', false);
select pg_temp.inv('iA', t.id('f1'), :'o1', t.id('hA'), t.id('a1'), 10000);           -- Lim: an issued invoice for Ann (S$100 + GST)
select pg_temp.inv('iA2', t.id('f1'), :'o1', t.id('hA'), t.id('a2'), 5000);           -- Lim: another, for Alan, left unpaid
select pg_temp.inv('iB', t.id('f1'), :'o1', t.id('hB'), t.id('b1'), 8000);            -- Tan: an issued invoice
select pg_temp.inv('iE', t.id('f1'), :'o1', t.id('hE'), t.id('e1'), 3000);            -- Eng: an issued invoice (so Eng can never be deleted)
select pg_temp.pay(:'o1', t.id('f1'), t.id('hA'), 20000, array[t.id('iA')]);          -- Lim pays iA and overpays → credit
select pg_temp.pay(:'o1', t.id('f1'), t.id('hB'), 13000, array[t.id('iB')]);          -- Tan pays iB and overpays → credit
select t.ok(pg_temp.credit(t.id('f1'), t.id('hA')) > 0 and pg_temp.credit(t.id('f1'), t.id('hB')) > 0, 'both families hold some family credit now');
select t.put_text('creditA', pg_temp.credit(t.id('f1'), t.id('hA'))::text), t.put_text('creditB', pg_temp.credit(t.id('f1'), t.id('hB'))::text);
select pg_temp.as_(:'o1');
select centre_deposit_opening_balance(t.id('b1'), 12000, current_date, 'Collected before TutorDeck');
select pg_temp.draft('dA', t.id('f1'), :'o1', t.id('hA'), null);                       -- a draft per family for this month
select pg_temp.draft('dC', t.id('f1'), :'o1', t.id('hC'), null);
select pg_temp.draft('dB', t.id('f1'), :'o1', t.id('hB'), null);
select t.put_text('fpA', pg_temp.fp(t.id('f1'), t.id('hA'))), t.put_text('fpB', pg_temp.fp(t.id('f1'), t.id('hB'))), t.put_text('fpE', pg_temp.fp(t.id('f1'), t.id('hE')));
-- ===================================================================== MOVE (and ADD to an existing family)
select pg_temp.refused(:'desk', format($q$ select family_move_student(%L, %L, %L) $q$, t.id('f1'), t.id('x1'), t.id('hC')), 'NOT_FOUND', 'a student of another centre can''t be moved');
select pg_temp.refused(:'desk', format($q$ select family_move_student(%L, %L, %L) $q$, t.id('f1'), t.id('a3'), t.id('hX')), 'NOT_FOUND', 'a family of another centre can''t be joined');
select pg_temp.refused(:'desk', format($q$ select family_move_student(%L, %L, %L) $q$, t.id('f1'), t.id('a3'), gen_random_uuid()), 'NOT_FOUND', 'an unknown family');
select t.ok(pg_temp.j(:'desk', format('family_move_preview(%L, %L, %L)', t.id('f1'), array[t.id('a3')], t.id('hC')))->'impacts'->>'drafts_to_void' = '2', 'the preview says the two families'' drafts will be voided');
select t.ok(pg_temp.j(:'desk', format('family_move_preview(%L, %L, %L)', t.id('f1'), array[t.id('a1')], t.id('hC')))->'impacts'->>'issued_invoices_stay' = '1', 'the preview counts the issued invoices that stay with the old family');
select t.ok((pg_temp.j(:'desk', format('family_move_student(%L, %L, %L, %L)', t.id('f1'), t.id('a3'), t.id('hC'), 'Lives with their aunt now')))->>'changed' = 'true', 'MOVE: Amy goes to the Ong family');
select t.ok(pg_temp.hh_of(t.id('a3')) = t.id('hC'), 'her student row now points at the Ong family');
select t.ok((select contact = '8888 1111' and recipient_name = 'Mr Ong' from students where id = t.id('a3')), 'her contact fields follow the new family''s main guardian');
select t.ok(pg_temp.st('', t.id('dA')) like 'void:Family changed%' and pg_temp.st('', t.id('dC')) like 'void:Family changed%', 'both families'' lesson drafts are voided with the reason');
select t.ok(pg_temp.st('', t.id('dB')) = 'draft:', 'an unrelated family''s draft is left alone');
select t.ok(pg_temp.fp(t.id('f1'), t.id('hA')) = t.text('fpA'), 'ISSUED invoices, payments, credit and deposit rows of the old family are byte-for-byte unchanged');
select t.ok(pg_temp.j(:'desk', format('family_move_student(%L, %L, %L)', t.id('f1'), t.id('a3'), t.id('hC')))->>'changed' = 'false', 'moving to the family she is already in does nothing (safe to repeat)');
select t.ok((select count(*) from jsonb_array_elements(pg_temp.j(:'desk', format('family_get(%L, %L)', t.id('f1'), t.id('hC')))->'history') h where h->>'kind' = 'move') = 1, 'and it did not log a second event');
select t.ok(pg_temp.j(:'desk', format('family_get(%L, %L)', t.id('f1'), t.id('hA')))->'history'->0->>'reason' = 'Lives with their aunt now', 'the family''s history shows the reason');
-- the only student of a family leaves: the empty family is removed when nothing points at it
select t.ok((pg_temp.j(:'desk', format('family_move_student(%L, %L, %L)', t.id('f1'), t.id('d1'), t.id('hA')))->>'old_family_removed')::boolean, 'Goh had no money rows: the now-empty family is cleaned up');
select t.ok(not exists (select 1 from households where id = t.id('hD')), 'it is gone');
-- ...but a family that carries a money document is never deleted
select t.ok(not (pg_temp.j(:'desk', format('family_move_student(%L, %L, %L)', t.id('f1'), t.id('e1'), t.id('hC')))->>'old_family_removed')::boolean, 'Eng carries an issued invoice: the empty family stays');
select t.ok(exists (select 1 from households where id = t.id('hE')) and pg_temp.fp(t.id('f1'), t.id('hE')) = t.text('fpE'), 'and its invoice still points at it, unchanged');
select t.ok(jsonb_array_length(pg_temp.j(:'desk', format('family_list(%L)', t.id('f1')))->'rows') = 4, 'the Families view hides the empty family (Lim, Tan, Ong, Gee)');
-- an emptied family that has guardians but no money is removed WITH its guardians
select t.ok((pg_temp.j(:'desk', format('family_move_student(%L, %L, %L)', t.id('f1'), t.id('g1'), t.id('hC')))->>'old_family_removed')::boolean, 'Gee had a guardian but no money: the family is removed');
select t.ok(not exists (select 1 from households where id = t.id('hG')) and not exists (select 1 from guardians where household_id = t.id('hG')), 'and its guardian row went with it (no orphan contact left behind)');
-- the voided draft frees the family for a new draft
select pg_temp.draft('dA2', t.id('f1'), :'o1', t.id('hA'), null); select t.ok(true, 'a new draft for the same family and month can be made after the old one was voided');

-- ===================================================================== SPLIT
select pg_temp.refused(:'desk', format($q$ select family_split(%L, %L, %L, '{}', 'New family', null) $q$, t.id('f1'), t.id('hA'), array[t.id('a1'), t.id('a2'), t.id('d1')]), 'SPLIT_ALL', 'splitting everyone out leaves nobody: refused');
select pg_temp.refused(:'desk', format($q$ select family_split(%L, %L, %L, '{}', 'New family', null) $q$, t.id('f1'), t.id('hA'), array[t.id('b1')]), 'NOT_FOUND', 'a student that isn''t in this family can''t be split out of it');
select pg_temp.refused(:'desk', format($q$ select family_split(%L, %L, %L, '{}', '  ', null) $q$, t.id('f1'), t.id('hA'), array[t.id('a2')]), 'BAD_VALUE', 'the new family needs a name');
select pg_temp.refused(:'desk', format($q$ select family_split(%L, %L, '{}', '{}', 'New', null) $q$, t.id('f1'), t.id('hA')), 'BAD_VALUE', 'and at least one student');
select pg_temp.refused(:'desk', format($q$ select family_split(%L, %L, %L, %L, 'New', null) $q$, t.id('f1'), t.id('hA'), array[t.id('a2')], array[gen_random_uuid()]), 'NOT_FOUND', 'a guardian that isn''t in this family can''t go with them');
select t.put('mr_lim', (select id from guardians where org_id = t.id('f1') and name = 'Mr Lim'));
select t.ok((pg_temp.j(:'desk', format('family_split(%L, %L, %L, %L, %L, %L)', t.id('f1'), t.id('hA'), array[t.id('a2')], array[t.id('mr_lim')], 'Lim (Alan)', 'Parents separated')))->>'students' = '1', 'SPLIT: Alan and Mr Lim become a new family');
select t.put('hN', (select household_id from students where id = t.id('a2')));
select t.ok(pg_temp.hh_of(t.id('a2')) = t.id('hN') and pg_temp.hh_of(t.id('a1')) = t.id('hA'), 'Alan is in the new family, Ann stays');
select t.ok((select household_id = t.id('hN') from guardians where id = t.id('mr_lim')) and (select count(*) = 1 from guardians where household_id = t.id('hA')), 'Mr Lim went with him; Mrs Lim stays');
select t.ok((select name = 'Lim (Alan)' and org_id = t.id('f1') from households where id = t.id('hN')), 'the new family has the given name, in the same centre');
select t.ok((select contact is null and recipient_name = 'Mr Lim' from students where id = t.id('a2')), 'Alan''s contact fields now follow Mr Lim (who has an email but no phone)');
select t.ok(pg_temp.fp(t.id('f1'), t.id('hA')) = t.text('fpA'), 'the old family''s documents are untouched by the split');
select t.ok(pg_temp.j(:'desk', format('family_get(%L, %L)', t.id('f1'), t.id('hN')))->'history'->0->>'kind' = 'split', 'the new family''s history starts with the split');

-- ===================================================================== MERGE
select pg_temp.refused(:'desk', format($q$ select family_merge(%L, %L, %L, '  ') $q$, t.id('f1'), t.id('hA'), t.id('hB')), 'REASON_REQUIRED', 'a merge needs a reason');
select pg_temp.refused(:'desk', format($q$ select family_merge(%L, %L, %L, 'same') $q$, t.id('f1'), t.id('hA'), t.id('hA')), 'BAD_VALUE', 'a family can''t be merged into itself');
select pg_temp.refused(:'desk', format($q$ select family_merge(%L, %L, %L, 'same') $q$, t.id('f1'), t.id('hA'), t.id('hX')), 'NOT_FOUND', 'a family of another centre can''t be merged');
select pg_temp.refused(:'desk', format($q$ select family_merge(%L, %L, %L, 'same', '{"students": 9}') $q$, t.id('f1'), t.id('hA'), t.id('hB')), 'STALE', 'a confirmation that no longer matches the family is refused');
select pg_temp.refused(:'desk', format($q$ select family_merge(%L, %L, %L, 'same', jsonb_build_object('credit_cents', 1)) $q$, t.id('f1'), t.id('hA'), t.id('hB')), 'STALE', 'and so is one with a different credit total');
select t.ok(pg_temp.j(:'desk', format('family_merge_preview(%L, %L, %L)', t.id('f1'), t.id('hA'), t.id('hB')))->'will_move'->>'students' = '1', 'the preview lists the students that will move');
select t.ok((pg_temp.j(:'desk', format('family_merge_preview(%L, %L, %L)', t.id('f1'), t.id('hA'), t.id('hB')))->'after'->>'credit_cents')::bigint = t.text('creditA')::bigint + t.text('creditB')::bigint, 'the preview shows the credit summed');
select t.ok((pg_temp.j(:'desk', format('family_merge_preview(%L, %L, %L)', t.id('f1'), t.id('hA'), t.id('hB')))->'will_move'->>'deposits_held_cents')::bigint = 12000, 'the preview shows the open deposit (S$120)');
select t.ok(pg_temp.j(:'desk', format('family_merge_preview(%L, %L, %L)', t.id('f1'), t.id('hA'), t.id('hB')))->'will_move'->>'guardians' = '2' and pg_temp.j(:'desk', format('family_merge_preview(%L, %L, %L)', t.id('f1'), t.id('hA'), t.id('hB')))->'will_move'->>'billing_contacts' = '1', 'and the guardians and billing contacts');
select t.put_text('mergeA', pg_temp.j(:'desk', format('family_merge(%L, %L, %L, %L, %L)', t.id('f1'), t.id('hA'), t.id('hB'), 'Same household, two records', jsonb_build_object('students', 1, 'credit_cents', t.text('creditB')::bigint)))::text);
select t.ok(t.text('mergeA')::jsonb->>'students' = '1' and (t.text('mergeA')::jsonb->>'credit_cents')::bigint = t.text('creditB')::bigint, 'MERGE: Tan into Lim moves one student and the credit');
select t.put('evM', (t.text('mergeA')::jsonb->>'event_id')::uuid);
select t.ok(pg_temp.hh_of(t.id('b1')) = t.id('hA'), 'Ben is now in the Lim family');
select t.ok((select merged_into = t.id('hA') from households where id = t.id('hB')), 'the Tan family row stays, marked as merged into Lim');
select t.ok(pg_temp.credit(t.id('f1'), t.id('hA')) = t.text('creditA')::bigint + t.text('creditB')::bigint and pg_temp.credit(t.id('f1'), t.id('hB')) = 0, 'family credit is SUMMED under the survivor and the absorbed family holds none');
select t.ok(pg_temp.fp(t.id('f1'), t.id('hB')) = t.text('fpB'), 'Tan''s issued invoice, payments, deposit and credit rows keep the Tan family id, unchanged');
select t.ok((select household_id = t.id('hB') from centre_invoices where id = t.id('iB')), 'the issued invoice''s family id is still Tan');
select t.ok((pg_temp.j(:'desk', format('family_get(%L, %L)', t.id('f1'), t.id('hA')))->'family'->>'deposits_held_cents')::bigint = 12000, 'the open deposit counts under the survivor');
select t.ok((select count(*) = 2 and bool_and(household_id = t.id('hA')) from guardians where id in (select unnest(guardian_ids) from family_events where id = t.id('evM'))), 'the guardians moved too');
select t.ok((select billing_contact from guardians where org_id = t.id('f1') and name = 'Mr Tan'), 'a billing-contact flag moves with its guardian');
select t.ok((select name = 'Mrs Lim' from guardians where household_id = t.id('hA') order by created_at, id limit 1), 'the survivor''s own first guardian stays the main contact');
select t.ok(pg_temp.st('', t.id('dB')) like 'void:Family changed%', 'the absorbed family''s lesson draft is voided too');
select t.ok(jsonb_array_length(pg_temp.j(:'desk', format('family_list(%L)', t.id('f1')))->'rows') = 3, 'the Families view no longer lists the absorbed family (Lim, Lim (Alan), Ong)');
select pg_temp.refused(:'desk', format($q$ select family_merge(%L, %L, %L, 'again') $q$, t.id('f1'), t.id('hA'), t.id('hB')), 'NOT_FOUND', 'merging an absorbed family again: NOT_FOUND (a repeat does nothing wrong)');
select pg_temp.refused(:'desk', format($q$ select family_move_student(%L, %L, %L) $q$, t.id('f1'), t.id('c1'), t.id('hB')), 'NOT_FOUND', 'nobody can be moved into an absorbed family');
select t.ok(pg_temp.j(:'desk', format('family_get(%L, %L)', t.id('f1'), t.id('hA')))->'absorbed'->0->>'name' = 'Tan Family', 'the survivor lists the family it absorbed');

-- ===================================================================== SPLIT BACK (undo a merge)
select pg_temp.refused(:'desk', format($q$ select family_merge_undo(%L, %L, '') $q$, t.id('f1'), t.id('evM')), 'REASON_REQUIRED', 'splitting back needs a reason too');
select pg_temp.refused(:'bill', format($q$ select family_merge_undo(%L, %L, 'oops') $q$, t.id('f1'), t.id('evM')), 'NOT_ALLOWED', 'staff without manage_students can''t');
select pg_temp.refused(:'desk', format($q$ select family_merge_undo(%L, %L, 'oops') $q$, t.id('f1'), gen_random_uuid()), 'NOT_FOUND', 'an unknown event');
select t.ok((pg_temp.j(:'desk', format('family_merge_undo(%L, %L, %L)', t.id('f1'), t.id('evM'), 'They are two families after all')))->>'students' = '1', 'SPLIT BACK: nothing happened to Lim since, so it works');
select t.ok(pg_temp.hh_of(t.id('b1')) = t.id('hB') and (select merged_into is null from households where id = t.id('hB')), 'Ben is back in the Tan family and Tan is a normal family again');
select t.ok(pg_temp.credit(t.id('f1'), t.id('hA')) = t.text('creditA')::bigint and pg_temp.credit(t.id('f1'), t.id('hB')) = t.text('creditB')::bigint, 'each family''s credit is what it was');
select t.ok((select count(*) = 2 and bool_and(household_id = t.id('hB')) from guardians where org_id = t.id('f1') and name in ('Mr Tan', 'Mdm Tan')), 'the guardians are back');
select t.ok(pg_temp.fp(t.id('f1'), t.id('hB')) = t.text('fpB') and pg_temp.fp(t.id('f1'), t.id('hA')) = t.text('fpA'), 'documents, payments and deposits are still exactly as they were');
select pg_temp.refused(:'desk', format($q$ select family_merge_undo(%L, %L, 'again') $q$, t.id('f1'), t.id('evM')), 'ALREADY_UNDONE', 'a merge can be split back only once');
select t.ok((select count(*) = 1 from family_events where reverses_id = t.id('evM')) and (select count(*) from family_events where kind = 'merge' and id = t.id('evM')) = 1, 'the merge stays in the history; the split-back is a new row');
select t.ok(exists (select 1 from jsonb_array_elements(pg_temp.j(:'desk', format('family_get(%L, %L)', t.id('f1'), t.id('hA')))->'history') h where h->>'kind' = 'merge' and (h->>'undone')::boolean and not (h->>'can_undo')::boolean), 'the history marks the merge as undone');
-- merge again, then something happens to the survivor: invoiced afterwards → no split back
select t.put('evM2', (pg_temp.j(:'desk', format('family_merge(%L, %L, %L, %L)', t.id('f1'), t.id('hA'), t.id('hB'), 'Merged again'))->>'event_id')::uuid);
select pg_temp.draft('dA3', t.id('f1'), :'o1', t.id('hA'), null); select pg_temp.refused(:'desk', format($q$ select family_merge_undo(%L, %L, 'oops') $q$, t.id('f1'), t.id('evM2')), 'UNDO_BLOCKED', 'invoiced after the merge: it can''t be split back');
select t.ok(pg_temp.hh_of(t.id('b1')) = t.id('hA'), 'and nothing moved when it was refused');

-- ===================================================================== CREDIT TRANSFER (explicit, with a reason)
select pg_temp.refused(:'desk', format($q$ select family_transfer_credit(%L, %L, %L, 100, 'x') $q$, t.id('f1'), t.id('hA'), t.id('hC')), 'NOT_ALLOWED', 'staff who manage students but don''t record payments can''t move credit');
select pg_temp.refused(:'cash', format($q$ select family_transfer_credit(%L, %L, %L, 100, '') $q$, t.id('f1'), t.id('hA'), t.id('hC')), 'REASON_REQUIRED', 'a reason is required');
select pg_temp.refused(:'cash', format($q$ select family_transfer_credit(%L, %L, %L, 0, 'x') $q$, t.id('f1'), t.id('hA'), t.id('hC')), 'BAD_VALUE', 'zero is not an amount');
select pg_temp.refused(:'cash', format($q$ select family_transfer_credit(%L, %L, %L, 99999999, 'x') $q$, t.id('f1'), t.id('hA'), t.id('hC')), 'CREDIT_SHORT', 'you can''t move more credit than the family holds');
select pg_temp.refused(:'cash', format($q$ select family_transfer_credit(%L, %L, %L, 100, 'x') $q$, t.id('f1'), t.id('hA'), t.id('hB')), 'NOT_FOUND', 'an absorbed family can''t receive credit');
select t.ok((pg_temp.j(:'cash', format('family_transfer_credit(%L, %L, %L, 100, %L)', t.id('f1'), t.id('hA'), t.id('hC'), 'Paid for the wrong child')))->>'cents' = '100' and pg_temp.credit(t.id('f1'), t.id('hC')) = 100, 'a staff member who records payments moves S$1.00 of credit');
select t.ok((pg_temp.j(:'o1', format('family_transfer_credit(%L, %L, %L, 50, %L)', t.id('f1'), t.id('hA'), t.id('hC'), 'Top up')))->>'to_balance_cents' = '150', 'the owner can too, and the receiving family''s balance shows');

select t.ok((pg_temp.j(:'o1', format('centre_family_credit_status(%L, %L)', t.id('f1'), t.id('hC')))->>'balance_cents')::bigint = 150, 'the existing credit screen reads the new ledger rows (balance S$1.50)');
-- ===================================================================== audit, append-only, export, solo
select set_config('request.jwt.claims', '', false);
select t.ok((select count(*) from audit_log where org_id = t.id('f1') and action like 'family\_%' and action <> 'family_hint_dismissed') >= 7, 'every action wrote an audit row');
select t.ok(not exists (select 1 from audit_log where org_id = t.id('f1') and action like 'family\_%' and ((coalesce(before::text, '') || coalesce(after::text, '')) ~ '(9123|8888|8000|\+65|@)' or (coalesce(before::text, '') || coalesce(after::text, '')) ~* '(mr\.lim|lives with|separated|wrong child|aunt|grandparents)')), 'the audit rows hold no phone number, no email and no typed reason');
select t.ok(not exists (select 1 from audit_log where org_id = t.id('f1') and table_name = 'guardians' and action in ('update', 'delete') and at > now() - interval '1 hour'), 'moving guardians left no row copy with their numbers in the audit log');
select t.ok((select count(*) from audit_log where org_id = t.id('f1') and table_name = 'students' and action = 'update' and before->>'household_id' is distinct from after->>'household_id' and at > now() - interval '1 hour') = 0, 'moving students left no row copy either (the summary row has the ids)');
select t.ok(exists (select 1 from audit_log where org_id = t.id('f1') and action = 'centre_family_credit' or (org_id = t.id('f1') and table_name = 'centre_family_credit' and (after->>'kind') = 'family_transfer')), 'the money ledger rows are audited as always');
do $$ declare m text := 'allowed'; begin
  begin update family_events set reason = 'changed' where org_id = t.id('f1'); exception when others then m := sqlerrm; end;
  if m not like '%append-only%' then raise exception 'FAIL: history must be append-only (got %)', m; end if;
  m := 'allowed';
  begin delete from family_events where org_id = t.id('f1'); exception when others then m := sqlerrm; end;
  if m not like '%append-only%' then raise exception 'FAIL: history can''t be deleted (got %)', m; end if;
  raise notice 'PASS the family history can''t be changed or deleted';
end $$;
select t.ok((select count(*) from org_export_catalog() where tbl = 'family_events' and mode = 'include') = 1 and (select count(*) from org_export_catalog() where tbl = 'family_hint_dismissals' and mode = 'exclude' and reason is not null) = 1, 'the export catalogue lists family_events (included) and the dismissals (excluded, with a reason)');
select t.ok((select 'merged_into' = any(cols) from org_export_catalog() where tbl = 'households'), 'households export carries merged_into');
select t.ok(not exists (select 1 from information_schema.columns c where c.table_schema = 'public' and c.column_name = 'org_id' and c.table_name not in (select tbl from org_export_catalog()) and c.table_name in (select table_name from information_schema.tables where table_schema = 'public' and table_type = 'BASE TABLE')), 'every table with an org_id is in the catalogue');
-- solo tutors' simple household: the old automatic grouping is untouched
select t.ok((select count(*) from households where org_id = t.id('solo_org')) >= 0, 'solo organisation reachable');
insert into students(tutor_id, org_id, name, contact) values (:'solo', t.id('solo_org'), 'Sib One', '9777 0001'), (:'solo', t.id('solo_org'), 'Sib Two', '+65 9777 0001');
select t.ok((select count(distinct household_id) from students where org_id = t.id('solo_org') and name like 'Sib %') = 1, 'solo siblings with the same phone still land in ONE household automatically');
select t.ok((select merged_into is null from households where org_id = t.id('solo_org') limit 1), 'no solo household was touched');
select pg_temp.refused(:'solo', format($q$ select family_merge(%L, gen_random_uuid(), gen_random_uuid(), 'x') $q$, t.id('solo_org')), 'NOT_FOUND', 'a solo tutor can''t use the family tools');
select '== family tools tests passed ==' as done;
