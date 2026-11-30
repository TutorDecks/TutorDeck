-- B13-FIX tests (db/migration_b13_fix.sql, the LAST link of the chain): findings of the bundle-12 test (T59).
--   1. a student's DEPOSIT draft goes with the lesson draft when the student's family changes (preview count, void, offered again under the new family, Approve all);
--      the issue guard (no lesson / deposit invoice to a family without students; credit notes still allowed)
--   2/10. slot_weekday on the request cards, decision_reason to the tutor        4. WhatsApp connection: the ids and "ends ..." hints for the OWNER only
--   5. the log shows a test send's fake message id        6. test sends count towards the hourly / daily caps
--   7/8. merge: billing contacts named, the merged card counts the absorbed family's unpaid invoices, Split back only while possible, merged-away families listed; free credit on the card
--   9. Statements never offers a paid invoice        12. a slot change / stop says WHICH lessons stay
-- Runs after migration_b13_fix.sql in the same throwaway database (reuses the t.* helpers). Made-up centres and people; every phone number is invented.
\set ON_ERROR_STOP on
set client_min_messages = notice;
grant usage on schema t to anon; grant select on t.ids to anon; grant execute on all functions in schema t to anon;   -- test helpers only

insert into auth.users(id, email) values
  ('00000000-0000-0000-0000-0000b13d0001', 'b13.owner@centre.test'),  ('00000000-0000-0000-0000-0000b13d0002', 'b13.bill@centre.test'),
  ('00000000-0000-0000-0000-0000b13d0003', 'b13.desk@centre.test'),   ('00000000-0000-0000-0000-0000b13d0004', 'b13.paym@centre.test'),
  ('00000000-0000-0000-0000-0000b13d0005', 'b13.tutor@centre.test'),  ('00000000-0000-0000-0000-0000b13d0006', 'b13.owner2@centre.test'),
  ('00000000-0000-0000-0000-0000b13d0007', 'b13.owner3@centre.test'),  ('00000000-0000-0000-0000-0000b13d0008', 'b13.owner4@centre.test');
\set o1 '00000000-0000-0000-0000-0000b13d0001'
\set bill '00000000-0000-0000-0000-0000b13d0002'
\set desk '00000000-0000-0000-0000-0000b13d0003'
\set paym '00000000-0000-0000-0000-0000b13d0004'
\set tut '00000000-0000-0000-0000-0000b13d0005'
\set o2 '00000000-0000-0000-0000-0000b13d0006'
\set o3 '00000000-0000-0000-0000-0000b13d0007'
\set o4 '00000000-0000-0000-0000-0000b13d0008'

create temp table td as select (now() at time zone 'Asia/Singapore')::date as today, date_trunc('month', (now() at time zone 'Asia/Singapore')::date - interval '1 month')::date as m;
grant select on td to authenticated, anon;

create function pg_temp.settings() returns jsonb language sql as $$
  select jsonb_set(jsonb_set(jsonb_set(jsonb_set(t.centre_settings(), '{profile,invoice_prefix}', '"BTN"'),
         '{billing}', jsonb_build_object('model', 'postpaid_lessons', 'deposit', '{"mode":"fixed","percent_bp":5000,"taxable":false,"due":"with_first_invoice","waived_by":"owner"}'::jsonb,
                                          'one_off_fees', '{"registration_cents":0,"deposit_cents":12000,"materials_cents":0}'::jsonb, 'absences', '{"mode":"charged","notice_hours":24}'::jsonb)),
         '{invoicing}', '{"grouping":"family","due_days":7,"review_before_sending":true,"delivery":{"share_link":true}}'::jsonb),
         '{payments}', '{"modes":["manual_paynow","statement_matching"],"paynow":{"type":"uen","id":"201912345A"},"partial_payments":true,"overpayments":"credit"}'::jsonb) $$;
-- run as a user (signed in), return the jsonb answer; errors come back as {"err": "..."}
create function pg_temp.call(p_user text, p_sql text) returns jsonb language plpgsql as $$
declare r jsonb;
begin
  perform set_config('request.jwt.claims', json_build_object('sub', p_user, 'role', 'authenticated')::text, false);
  perform set_config('role', 'authenticated', true);
  begin execute p_sql into r; exception when others then r := jsonb_build_object('err', sqlerrm); end;
  perform set_config('role', 'postgres', true);
  return r;
end $$;
create function pg_temp.refused(p_user text, p_sql text, p_expect text, p_msg text) returns void language plpgsql as $$
declare m text := 'allowed';
begin
  perform set_config('request.jwt.claims', json_build_object('sub', p_user, 'role', 'authenticated')::text, false);
  perform set_config('role', 'authenticated', true);
  begin execute p_sql; exception when others then m := sqlerrm; end;
  perform set_config('role', 'postgres', true);
  if m not like p_expect || '%' then raise exception 'FAIL: % (got "%", expected "%...")', p_msg, m, p_expect; end if;
  raise notice 'PASS refused: % (%)', p_msg, m;
end $$;
create function pg_temp.srv(p_sql text) returns jsonb language plpgsql as $$
declare r jsonb;
begin
  perform set_config('request.jwt.claims', '', false);
  perform set_config('role', 'service_role', true);
  execute p_sql into r;
  perform set_config('role', 'postgres', true);
  return r;
end $$;
create function pg_temp.sc(p text) returns text language plpgsql security definer as $$ declare r text; begin execute p into r; return r; end $$;
create function pg_temp.mk(p_org uuid, p_owner uuid, p_stu uuid, p_day int) returns uuid language plpgsql as $$
declare lid uuid := gen_random_uuid();
begin
  insert into lessons(id, tutor_id, org_id, student_id, lesson_date, start_time, end_time, rate, amount, status, subject)
  values (lid, p_owner, p_org, p_stu, (select m from td) + (p_day - 1), '16:00', '17:00', 50, 50, 'done', 'Math');
  return lid;
end $$;
-- a document with lines, signed in as the owner so the centre's GST settings are read
create function pg_temp.mkinv(k text, org uuid, owner uuid, kind text, hh uuid, cents bigint, credits uuid default null, stu uuid default null) returns uuid language plpgsql as $$
declare id uuid := gen_random_uuid(); g record;
begin
  perform t.as(owner::text);
  select * into g from centre_invoice_gst(org, cents, current_date);
  insert into centre_invoices(id, org_id, kind, household_id, student_id, credits_invoice_id, reason, gst_registered, gst_rate_bp, gst_inclusive, net_cents, gst_cents, total_cents)
  values (id, org, kind, hh, stu, credits, case when kind = 'credit_note' then 'goodwill' end, g.gst_registered, g.gst_rate_bp, g.gst_inclusive, g.net_cents, g.gst_cents, g.total_cents);
  insert into centre_invoice_lines(org_id, invoice_id, position, student_id, description, qty, unit_cents) values (org, id, 1, stu, 'Maths lessons', 1, cents);
  perform t.put(k, id);
  return id;
end $$;
-- issue a draft as the owner (the way the screen does), returning the error text or 'ok'
create function pg_temp.issue(k text, p_user text default null) returns text language plpgsql as $$
declare m text := 'ok';
begin
  perform set_config('request.jwt.claims', json_build_object('sub', coalesce(p_user, '00000000-0000-0000-0000-0000b13d0001'), 'role', 'authenticated')::text, false);
  begin update centre_invoices set status = 'issued', issue_date = current_date, due_date = current_date + 7 where id = t.id(k); exception when others then m := sqlerrm; end;
  return m;
end $$;
create function pg_temp.drafts(p_org uuid, p_hhs uuid[], p_stu uuid[]) returns int language sql security definer as $$
  select count(*)::int from centre_invoices i where i.org_id = p_org and i.status = 'draft' and i.kind in ('lesson', 'deposit') and (i.household_id = any(p_hhs) or i.student_id = any(p_stu)) $$;
grant execute on all functions in schema pg_temp to public;

-- =====================================================================  1. THE MONEY: a student moves to another family with a lesson draft AND a deposit draft
-- the cast: Aw family (Amy, Ben), Dee family (Dee), Chee family (Cal). Every student has lessons last month; the centre asks a fixed deposit of S$120 with the first invoice.
set role authenticated; select t.as(:'o1');
select t.put('bm', org_create_centre('B13 Money Centre', pg_temp.settings()));
select org_save_settings(t.id('bm'), pg_temp.settings(), date '2000-01-01');
reset role; select set_config('request.jwt.claims', '', false);
insert into memberships(org_id, user_id, display_name, role, permissions, status) values
  (t.id('bm'), :'bill', 'Billing Bea', 'staff', array['issue_invoices'], 'active'),
  (t.id('bm'), :'desk', 'Front Desk', 'staff', array['manage_students'], 'active'),
  (t.id('bm'), :'paym', 'Payments Pat', 'staff', array['record_payments'], 'active');
insert into households(id, org_id, name) values
  ('00000000-0000-0000-0000-0000b13e0001', t.id('bm'), 'Aw Family'), ('00000000-0000-0000-0000-0000b13e0002', t.id('bm'), 'Dee Family'), ('00000000-0000-0000-0000-0000b13e0003', t.id('bm'), 'Chee Family');
\set ha '00000000-0000-0000-0000-0000b13e0001'
\set hd '00000000-0000-0000-0000-0000b13e0002'
\set hc '00000000-0000-0000-0000-0000b13e0003'
insert into students(id, tutor_id, org_id, name, household_id, created_at) values
  ('00000000-0000-0000-0000-0000b13f0001', :'o1', t.id('bm'), 'Amy Aw', :'ha', '2026-01-01'), ('00000000-0000-0000-0000-0000b13f0002', :'o1', t.id('bm'), 'Ben Aw', :'ha', '2026-01-02'),
  ('00000000-0000-0000-0000-0000b13f0003', :'o1', t.id('bm'), 'Dee Dee', :'hd', '2026-01-03'), ('00000000-0000-0000-0000-0000b13f0004', :'o1', t.id('bm'), 'Cal Chee', :'hc', '2026-01-04');
\set amy '00000000-0000-0000-0000-0000b13f0001'
\set ben '00000000-0000-0000-0000-0000b13f0002'
\set dee '00000000-0000-0000-0000-0000b13f0003'
\set cal '00000000-0000-0000-0000-0000b13f0004'
insert into guardians(id, org_id, household_id, name, phone, billing_contact, created_at) values
  ('00000000-0000-0000-0000-0000b13a0001', t.id('bm'), :'ha', 'Mrs Aw', '+65 8000 4101', true, now() - interval '3 days'),
  ('00000000-0000-0000-0000-0000b13a0002', t.id('bm'), :'hd', 'Mr Dee', '+65 8000 4102', true, now() - interval '3 days'),
  ('00000000-0000-0000-0000-0000b13a0003', t.id('bm'), :'hc', 'Mr Chee', '+65 8000 4103', true, now() - interval '3 days'),
  ('00000000-0000-0000-0000-0000b13a0004', t.id('bm'), :'hc', 'Mrs Chee', '+65 8000 4104', false, now() - interval '2 days');
select pg_temp.mk(t.id('bm'), :'o1', :'amy', 3), pg_temp.mk(t.id('bm'), :'o1', :'amy', 4), pg_temp.mk(t.id('bm'), :'o1', :'ben', 3), pg_temp.mk(t.id('bm'), :'o1', :'dee', 3), pg_temp.mk(t.id('bm'), :'o1', :'dee', 4), pg_temp.mk(t.id('bm'), :'o1', :'cal', 3);
-- an ISSUED invoice of the Dee family (kept: issued money never moves) and of the Chee family (the unpaid one the merge test counts later). Their period is NEXT month so they don't count as "a first invoice".
select pg_temp.mkinv('ISS_D', t.id('bm'), :'o1', 'lesson', :'hd', 3000, null, :'dee');
update centre_invoices set period_start = (select m from td) + interval '1 month', period_end = (select m from td) + interval '2 months - 1 day' where id = t.id('ISS_D');
select pg_temp.issue('ISS_D');
select pg_temp.mkinv('ISS_C', t.id('bm'), :'o1', 'lesson', :'hc', 2500, null, :'cal');
update centre_invoices set period_start = (select m from td) + interval '1 month', period_end = (select m from td) + interval '2 months - 1 day' where id = t.id('ISS_C');
select pg_temp.issue('ISS_C');

select t.ok(pg_temp.call(:'o1', format('select centre_invoice_run_create_drafts(%L, %L)', t.id('bm'), (select m from td))) ->> 'deposits' = '4', 'the run makes four deposit drafts (Amy, Ben, Dee, Cal: each a first invoice)');
select t.ok((select count(*) = 3 from centre_invoices where org_id = t.id('bm') and kind = 'lesson' and status = 'draft'), 'and three family lesson drafts (Aw, Dee, Chee)');
select t.ok((select count(*) = 4 from centre_invoices where org_id = t.id('bm') and kind = 'deposit' and status = 'draft'), 'four deposit drafts exist');
create temp table before_ids as select id, kind, household_id, student_id from centre_invoices where org_id = t.id('bm') and status = 'draft';

-- the preview counts EVERY draft that will be cancelled, deposit drafts included: Aw lesson + Dee lesson + the deposits of Amy, Ben (Aw family) and Dee (the student) = 5
select t.ok((pg_temp.call(:'desk', format('select family_move_preview(%L, %L, %L)', t.id('bm'), array[:'dee']::uuid[], :'ha')) -> 'impacts' ->> 'drafts_to_void')::int = 5, 'the confirmation counts five drafts (2 lesson + 3 deposit), not just the lesson drafts');
select t.ok((pg_temp.call(:'desk', format('select family_move_preview(%L, %L, %L)', t.id('bm'), array[:'dee']::uuid[], :'ha')) -> 'impacts' ->> 'issued_invoices_stay')::int >= 1, 'it also says the issued invoices stay where they are');

select t.ok((pg_temp.call(:'desk', format('select family_move_student(%L, %L, %L, %L)', t.id('bm'), :'dee', :'ha', 'sisters')) ->> 'drafts_voided')::int = 5, 'the move voids all five drafts');
select t.ok(pg_temp.drafts(t.id('bm'), array[:'ha', :'hd']::uuid[], array[:'dee']::uuid[]) = 0, 'no lesson or deposit draft is left on the old family, the new family or the student');
select t.ok((select count(*) = 5 from centre_invoices where org_id = t.id('bm') and status = 'void' and void_reason = 'Family changed: run the invoice run again' and id in (select id from before_ids)), 'each is void with the reason "Family changed: run the invoice run again"');
select t.ok(pg_temp.drafts(t.id('bm'), array[:'hc']::uuid[], '{}') = 2, 'an unrelated family''s drafts (Chee: lesson + deposit) are left alone');
select t.ok((select status = 'issued' and household_id = :'hd' from centre_invoices where id = t.id('ISS_D')), 'the ISSUED invoice stays issued, on the family it was issued to');

-- the run offers the deposit again, under the NEW family, with the same frozen amount
create temp table run2 as select pg_temp.call(:'o1', format('select centre_invoice_run_create_drafts(%L, %L)', t.id('bm'), (select m from td))) as j;
select t.ok((select (j->>'deposits')::int = 3 from run2), 'the next run raises the deposit drafts again: Amy, Ben and Dee (Cal''s was never voided)');
select t.ok((select household_id = :'ha' and total_cents = 12000 and status = 'draft' from centre_invoices where student_id = :'dee' and kind = 'deposit' and status <> 'void'), 'Dee''s deposit draft is under the Aw family now, S$120.00');
select t.ok((select count(*) = 0 from centre_invoices where kind in ('lesson', 'deposit') and status = 'draft' and household_id = :'hd'), 'nothing is drafted for the Dee family any more');
select t.ok((select e->>'state' = 'draft' from (select jsonb_array_elements(pg_temp.call(:'o1', format('select centre_deposit_status(%L)', t.id('bm')))->'rows') e) x where e->>'student_id' = :'dee'), 'the Deposits tab offers it again (state: draft)');

-- Approve all issues the new drafts, to the right families, and nothing goes to the empty Dee family
select t.ok((pg_temp.call(:'o1', format('select centre_invoice_approve_all(%L, %L)', t.id('bm'), (select m from td))) ->> 'issued')::int = 6, 'Approve all issues the six drafts: the Aw and Chee lesson invoices and the four deposits');
select t.ok((select count(*) = 0 from centre_invoices where org_id = t.id('bm') and household_id = :'hd' and status = 'issued' and id <> t.id('ISS_D')), 'nothing new was issued to the empty Dee family');
select t.ok(not exists (select 1 from centre_invoices where org_id = t.id('bm') and status = 'draft' and kind in ('lesson', 'deposit')), 'no draft is left after Approve all');

-- THE GUARD: a lesson or deposit invoice can't be issued to a family without students, or to a family that no longer holds its student
select pg_temp.mkinv('G1', t.id('bm'), :'o1', 'lesson', :'hd', 1000, null, null);
select t.ok(pg_temp.issue('G1') like 'FAMILY_EMPTY%', 'a lesson draft for the (now empty) Dee family is refused at issue time');
select pg_temp.mkinv('G2', t.id('bm'), :'o1', 'lesson', :'ha', 1000, null, :'cal');
select t.ok(pg_temp.issue('G2') like 'FAMILY_EMPTY%', 'a draft for the Aw family naming Cal (who is in the Chee family) is refused');
select pg_temp.mkinv('G3', t.id('bm'), :'o1', 'lesson', :'ha', 1000, null, :'dee');
select t.ok(pg_temp.issue('G3') = 'ok', 'a draft for the Aw family naming Dee (who is in it now) issues fine');
-- credit notes are about documents that already exist: allowed even for the empty family
select pg_temp.mkinv('CN1', t.id('bm'), :'o1', 'credit_note', :'hd', 1000, t.id('ISS_D'), :'dee');
select t.ok(pg_temp.issue('CN1') = 'ok', 'a credit note for the empty Dee family still issues (it corrects an invoice that exists)');
select t.ok((select count(*) = 0 from centre_invoices where id in (t.id('G1'), t.id('G2')) and status <> 'draft'), 'the two refused drafts are still drafts (nothing was issued, no number was used)');
-- old data: a draft that an earlier move left behind is cleaned up by the migration's UPDATE (re-run it: idempotent)
select pg_temp.mkinv('OLD2', t.id('bm'), :'o1', 'lesson', :'hd', 1000, null, null);
update centre_invoices set status = 'void', void_reason = 'Family changed: run the invoice run again', voided_at = now()
 where status = 'draft' and kind in ('lesson', 'deposit') and household_id is not null
   and (not exists (select 1 from students s where s.org_id = centre_invoices.org_id and s.household_id = centre_invoices.household_id)
        or (student_id is not null and not exists (select 1 from students s where s.id = centre_invoices.student_id and s.org_id = centre_invoices.org_id and s.household_id = centre_invoices.household_id)));
select t.ok((select status = 'void' from centre_invoices where id = t.id('OLD2')), 'the clean-up rule voids a stale draft of an empty family');
select t.ok((select count(*) = 0 from centre_invoices where status = 'draft' and kind in ('lesson', 'deposit') and household_id = :'ha'), 'and leaves a draft of a family with students alone');

-- =====================================================================  7/8. MERGE: the card, the preview, Split back, the list
-- Chee (Mr Chee is a billing contact) is merged into Aw. Chee's ISS_C is still owed.
select t.ok(pg_temp.call(:'desk', format('select family_merge_preview(%L, %L, %L)', t.id('bm'), :'ha', :'hc')) -> 'will_move' -> 'billing_contact_names' = '["Mr Chee"]'::jsonb, 'the merge preview names the billing contact that moves (Mr Chee, not Mrs Chee)');
select t.ok(pg_temp.call(:'desk', format('select family_merge_preview(%L, %L, %L)', t.id('bm'), :'ha', :'hc')) -> 'will_move' -> 'keep_billing_contact_names' = '["Mrs Aw"]'::jsonb, 'and the billing contact the surviving family already has');
select t.ok(pg_temp.call(:'desk', format('select family_merge(%L, %L, %L, %L)', t.id('bm'), :'ha', :'hc', 'same family')) ->> 'err' is null, 'the merge goes through');
create temp table card as select pg_temp.call(:'desk', format('select family_get(%L, %L)', t.id('bm'), :'ha')) as j;
select t.ok((select (j#>>'{family,open_invoices}')::int = (select count(*) from centre_invoices i, lateral centre_balance_rows(t.id('bm'), array[i.id]) b where i.org_id = t.id('bm') and i.household_id in (:'ha', :'hc') and i.status = 'issued' and i.kind <> 'credit_note' and b.balance_cents > 0) from card), 'the merged family counts the unpaid invoices of BOTH families');
select t.ok((select (j#>>'{family,open_invoices}')::int >= 2 from card), 'at least two (the Aw family''s own and Chee''s ISS_C)');
select t.ok((select (j#>>'{family,credit_free_cents}')::bigint = (j#>>'{family,credit_cents}')::bigint - (j#>>'{family,credit_reserved_cents}')::bigint from card), 'the card says how much family credit is free (credit minus what an approved refund holds)');
select t.ok((select bool_or((e->>'can_undo')::boolean) from card, jsonb_array_elements(j->'history') e where e->>'kind' = 'merge'), 'right after the merge Split back is still offered');
-- money moves on the survivor: Split back is no longer offered (and would be refused)
select pg_temp.mkinv('POST', t.id('bm'), :'o1', 'lesson', :'ha', 1500, null, :'amy');
select pg_temp.issue('POST');
select t.ok((select not bool_or((e->>'can_undo')::boolean) from (select pg_temp.call(:'desk', format('select family_get(%L, %L)', t.id('bm'), :'ha')) j) x, jsonb_array_elements(x.j->'history') e where e->>'kind' = 'merge'), 'after the merged family was invoiced, Split back is no longer offered');
select pg_temp.refused(:'desk', format($q$ select family_merge_undo(%L, %L, 'oops') $q$, t.id('bm'), (select id from family_events where org_id = t.id('bm') and kind = 'merge' limit 1)), 'UNDO_BLOCKED', 'and the database agrees: it is refused');
-- the merged-away family is listed, read only
select t.ok((select exists (select 1 from jsonb_array_elements(pg_temp.call(:'desk', format('select family_list(%L)', t.id('bm')))->'rows') r where r->>'id' = :'hc' and r->>'merged_into' = :'ha' and r->>'merged_into_name' = 'Aw Family')), 'the Families list shows the Chee family as merged into the Aw family');
select t.ok((select exists (select 1 from jsonb_array_elements(pg_temp.call(:'desk', format('select family_list(%L)', t.id('bm')))->'rows') r where r->>'id' = :'ha' and r->>'merged_into' is null)), 'the surviving family is listed as before (not merged)');

-- =====================================================================  9. Statements: a paid invoice is never offered under "Which family paid?"
select pg_temp.mkinv('P1', t.id('bm'), :'o1', 'lesson', :'ha', 6000, null, :'amy');
select pg_temp.issue('P1');
select pg_temp.mkinv('P2', t.id('bm'), :'o1', 'lesson', :'ha', 6000, null, :'ben');
select pg_temp.issue('P2');
insert into centre_payments(id, org_id, household_id, method, amount_cents, received_on) values ('00000000-0000-0000-0000-0000b13b0001', t.id('bm'), :'ha', 'cash', 6540, (select today from td));
insert into centre_payment_allocations(org_id, payment_id, invoice_id, cents) values (t.id('bm'), '00000000-0000-0000-0000-0000b13b0001', t.id('P1'), 6540);
set role authenticated; select t.as(:'paym');
select stmt_import(t.id('bm'), 'Main', null, jsonb_build_array(jsonb_build_object('date', to_char((select today from td), 'YYYY-MM-DD'), 'cents', 6000, 'ref', 'PAYNOW', 'payer', 'SOMEONE', 'bank_ref', 'B13-1')));
reset role; select set_config('request.jwt.claims', '', false);
update statement_lines set sugg_invoice_ids = array[t.id('P1'), t.id('P2')] where org_id = t.id('bm');          -- suggest a PAID one next to an owing one
create temp table sq as select pg_temp.call(:'paym', format('select stmt_queue(%L)', t.id('bm'))) as j;
select t.ok((select count(*) = 1 from (select jsonb_array_elements(jsonb_array_elements(j->'review')->'invoices') i from sq) x where (i->>'balance_cents')::bigint > 0), 'the owing invoice is offered');
select t.ok((select count(*) = 0 from (select jsonb_array_elements(jsonb_array_elements(j->'review')->'invoices') i from sq) x where (i->>'balance_cents')::bigint <= 0), 'a paid invoice (S$0.00 left) is not offered');

-- =====================================================================  4/5/6. WhatsApp: owner-only connection, the test message id, test sends count towards the caps
set role authenticated; select t.as(:'o2');
select t.put('bw', org_create_centre('B13 WhatsApp Centre', t.centre_settings() || '{"whatsapp":{"enabled":true,"test_mode":true,"invoice":{"mode":"auto_on_issue"},"per_hour":1,"daily_cap":50,"quiet_hours":{"enabled":false}},
  "invoicing":{"grouping":"family","due_days":7,"delivery":{"share_link":true}}}'::jsonb));
reset role; select set_config('request.jwt.claims', '', false);
insert into memberships(org_id, user_id, display_name, role, permissions, status) values
  (t.id('bw'), :'bill', 'Billing Bea', 'staff', array['issue_invoices'], 'active'), (t.id('bw'), :'desk', 'Front Desk', 'staff', array['manage_students'], 'active');
select pg_temp.srv(format('select wa_secret_save(%L, %L, %L, %L, %L, %L)', t.id('bw'), :'o2', 'access_token', 'v1.QUJDREVGR0hJSktMTU5PUA.cGF5bG9hZC1jaXBoZXJ0ZXh0LWZha2U', 'k1', '9XyZ'));
select pg_temp.call(:'o2', format('select wa_connection_set(%L, %L, %L)', t.id('bw'), '100000000000001', '200000000000002'));
create temp table cown as select pg_temp.call(:'o2', format('select wa_connection_get(%L)', t.id('bw'))) as j;
create temp table cbil as select pg_temp.call(:'bill', format('select wa_connection_get(%L)', t.id('bw'))) as j;
select t.ok((select j->>'phone_number_id' = '100000000000001' and j->>'business_account_id' = '200000000000002' and j->>'hook_key' is not null and j#>>'{secrets,access_token,ends}' = '...9XyZ' and (j->>'can_edit')::boolean from cown), 'the owner sees both ids, the webhook key and the "ends ..." hint');
select t.ok((select (j->>'connected')::boolean and j->>'phone_number_id' is null and j->>'business_account_id' is null and j->>'hook_key' is null from cbil), 'staff learn only that it is connected: no phone number id, no business account id, no webhook key');
select t.ok((select (j#>'{secrets,access_token}') = '{"saved": true}'::jsonb and not (j->>'can_edit')::boolean from cbil), 'staff see "saved" and nothing else of a secret (no "ends ...")');
select t.ok((select (j->>'ready_to_send')::boolean from cbil), 'staff still see whether sending is ready (a yes/no)');
select t.ok((select not exists (select 1 from jsonb_each(j) where value::text like '%100000000000001%' or value::text like '%9XyZ%' or value::text like '%200000000000002%') from cbil), 'no key of the staff answer carries an id or a tail anywhere');
select t.ok((pg_temp.call(:'desk', format('select wa_status(%L)', t.id('bw')))->>'connected')::boolean, 'the status answer (all staff) still says connected yes');

-- 5. the log carries the fake message id of a test send, and nothing for a real one
insert into wa_send_log(org_id, kind, to_masked, template, result, detail, provider_message_id) values
  (t.id('bw'), 'invoice', '+65****101', 'invoice', 'test_sent', null, 'wamid.TESTFAKE1'), (t.id('bw'), 'invoice', '+65****102', 'invoice', 'sent', null, 'wamid.REAL1');
create temp table lg as select pg_temp.call(:'bill', format('select wa_log_list(%L)', t.id('bw'))) as j;
select t.ok((select e->>'message_id' = 'wamid.TESTFAKE1' from lg, jsonb_array_elements(j) e where e->>'result' = 'test_sent'), 'the send log shows the fake message id of a test send');
select t.ok((select e->>'message_id' is null from lg, jsonb_array_elements(j) e where e->>'result' = 'sent'), 'and never a provider id for a real send');
-- 6. caps: the two rows above (one test, one real) are in the last hour: per_hour is 1, so nothing more goes. Clean the real one away to prove a TEST send alone also holds it.
alter table wa_send_log disable trigger wa_log_guard;
delete from wa_send_log where org_id = t.id('bw') and result = 'sent';
alter table wa_send_log enable trigger wa_log_guard;
select t.ok((pg_temp.call(:'bill', format('select wa_status(%L)', t.id('bw')))->>'sent_today')::int = 1, 'a test send counts in "sent today"');
insert into households(id, org_id, name) values ('00000000-0000-0000-0000-0000b13e0011', t.id('bw'), 'WA Family');
insert into students(id, tutor_id, org_id, name, household_id) values ('00000000-0000-0000-0000-0000b13f0011', :'o2', t.id('bw'), 'Wa Kid', '00000000-0000-0000-0000-0000b13e0011');
insert into guardians(id, org_id, household_id, name, phone) values ('00000000-0000-0000-0000-0000b13a0011', t.id('bw'), '00000000-0000-0000-0000-0000b13e0011', 'WA Parent', '8000 4111');
create function pg_temp.consent(p_guardian uuid) returns void language plpgsql security definer as $$
begin
  perform set_config('td.wa_consent', 'on', true);
  update guardians set whatsapp_ok = true, whatsapp_ok_at = now(), whatsapp_ok_source = 'staff' where id = p_guardian;
  perform set_config('td.wa_consent', 'off', true);
end $$;
select pg_temp.consent('00000000-0000-0000-0000-0000b13a0011');
create function pg_temp.wacfg(p_org uuid, p_path text[], p_val jsonb) returns void language plpgsql security definer as $$
begin
  insert into org_settings(org_id, version, schema_version, effective_from, settings)
  select p_org, (select max(version) + 1 from org_settings where org_id = p_org), 1, (select today from td), jsonb_set((select x.settings from org_settings x where x.org_id = p_org order by x.version desc limit 1), p_path, p_val, true);
end $$;
grant execute on function pg_temp.wacfg(uuid, text[], jsonb), pg_temp.consent(uuid) to public;
select pg_temp.mkinv('W1', t.id('bw'), :'o2', 'lesson', '00000000-0000-0000-0000-0000b13e0011', 3000, null, '00000000-0000-0000-0000-0000b13f0011');
select pg_temp.issue('W1', :'o2');
select t.ok((select count(*) = 1 from wa_queue where org_id = t.id('bw') and status = 'queued'), 'the issued invoice is queued for the consenting parent');
select t.ok(jsonb_array_length(pg_temp.srv(format('select wa_claim(%L, 5)', t.id('bw')))) = 0, 'with a test send already in this hour and a limit of one an hour, nothing more is claimed (test sends count)');
select pg_temp.wacfg(t.id('bw'), '{whatsapp,per_hour}', '5');
select t.ok((pg_temp.call(:'bill', format('select wa_status(%L)', t.id('bw')))->>'remaining_today')::int = 49, 'the daily cap of 50 has one used by that test send (49 left)');
select pg_temp.wacfg(t.id('bw'), '{whatsapp,daily_cap}', '1');
select t.ok((pg_temp.call(:'bill', format('select wa_status(%L)', t.id('bw')))->>'remaining_today')::int = 0, 'a daily cap of 1 is used up by that test send');
select t.ok(jsonb_array_length(pg_temp.srv(format('select wa_claim(%L, 5)', t.id('bw')))) = 0, 'and the daily cap holds the queued message too');
select pg_temp.wacfg(t.id('bw'), '{whatsapp,daily_cap}', '50');
select t.ok(jsonb_array_length(pg_temp.srv(format('select wa_claim(%L, 5)', t.id('bw')))) = 1, 'with room under both caps the message is claimed (the caps, not something else, were holding it)');

-- =====================================================================  2/10. the request cards know the slot's CURRENT day
set role authenticated; select t.as(:'o3');
select t.put('bt', org_create_centre('B13 Tutor Centre', t.centre_settings()));
reset role; select set_config('request.jwt.claims', '', false);
insert into memberships(org_id, user_id, display_name, role, permissions, status) values
  (t.id('bt'), :'tut', 'Tutor Tia', 'tutor', '{}', 'active'), (t.id('bt'), :'desk', 'Front Desk', 'staff', array['manage_timetable'], 'active');
select t.put('bt_m', (select id from memberships where org_id = t.id('bt') and user_id = :'tut'));
insert into students(id, tutor_id, org_id, name) values ('00000000-0000-0000-0000-0000b13f0021', :'o3', t.id('bt'), 'Slot Kid');
insert into student_tutors(org_id, student_id, membership_id) values (t.id('bt'), '00000000-0000-0000-0000-0000b13f0021', t.id('bt_m'));
insert into recurring_slots(id, tutor_id, org_id, student_id, weekday, start_time, end_time, subject, rate, level, split, active, taught_by)
values ('00000000-0000-0000-0000-0000b13c0001', :'o3', t.id('bt'), '00000000-0000-0000-0000-0000b13f0021', 1, '16:00', '17:00', 'Maths', 40, 'P1', 1, true, t.id('bt_m'));
insert into schedule_requests(org_id, membership_id, kind, payload, target_key, slot_id, student_id, reason, expires_at, status, decision_code, decision_reason, decided_at)
values (t.id('bt'), t.id('bt_m'), 'slot_change', '{"weekday":3,"start":"16:00","end":"17:00","from":"2099-01-05"}', 'b13-1', '00000000-0000-0000-0000-0000b13c0001', '00000000-0000-0000-0000-0000b13f0021', 'to Thursday', now() + interval '5 days',
        'declined', 'DECLINED', 'Please keep Tuesdays: the room is booked', now());
select t.ok((select r->>'weekday' = '3' and r->>'slot_weekday' = '1' from jsonb_array_elements(pg_temp.call(:'desk', format('select staff_schedule_requests(%L, %L)', t.id('bt'), 'all'))->'rows') r limit 1), 'the staff card has the day asked for (3 = Thursday) AND the slot''s current day (1 = Tuesday)');
select t.ok((select r->>'weekday' = '3' and r->>'slot_weekday' = '1' and r->>'decision_reason' = 'Please keep Tuesdays: the room is booked' from jsonb_array_elements(pg_temp.call(:'tut', 'select tutor_my_requests()')->'rows') r limit 1), 'the tutor''s list has both days, and the staff''s reason for a declined request');

-- =====================================================================  12. a slot change / stop says WHICH lessons stay
select t.as(:'o3'); set role authenticated;
select org_save_settings(t.id('bt'), jsonb_set(jsonb_set(t.centre_settings() || '{"tutor_edit":{"change_notice_days":0,"stop_notice_days":0,"inside_notice":"request"},"tutors":{"may_contact_parents":"off"}}', '{billing,model}', '"postpaid_lessons"'),
  '{lessons}', '{"timetable_editing":"tutors_direct","tutors_edit":{"weekly_slots":true,"postpone":true,"cancel":true}}'), current_date);
reset role; select set_config('request.jwt.claims', '', false);
-- a slot on weekday 1; lessons at +20, +27, +34, +41 days (on its weekday); the first is MARKED, the second PAID, the others free
create function pg_temp.wd(p_wd int, p_n int) returns date language sql stable as $$
  select d from (select (now() at time zone 'Asia/Singapore')::date + p_n + g as d from generate_series(0, 6) g) x where extract(isodow from d)::int - 1 = p_wd $$;
grant execute on function pg_temp.wd(int, int) to public;
insert into lessons(id, tutor_id, org_id, student_id, slot_id, lesson_date, slot_date, start_time, end_time, subject, rate, amount, status, taught_by) values
  ('00000000-0000-0000-0000-0000b13d1001', :'o3', t.id('bt'), '00000000-0000-0000-0000-0000b13f0021', '00000000-0000-0000-0000-0000b13c0001', pg_temp.wd(1, 20), pg_temp.wd(1, 20), '16:00', '17:00', 'Maths', 40, 40, 'scheduled', t.id('bt_m')),
  ('00000000-0000-0000-0000-0000b13d1002', :'o3', t.id('bt'), '00000000-0000-0000-0000-0000b13f0021', '00000000-0000-0000-0000-0000b13c0001', pg_temp.wd(1, 20) + 7, pg_temp.wd(1, 20) + 7, '16:00', '17:00', 'Maths', 40, 40, 'scheduled', t.id('bt_m')),
  ('00000000-0000-0000-0000-0000b13d1003', :'o3', t.id('bt'), '00000000-0000-0000-0000-0000b13f0021', '00000000-0000-0000-0000-0000b13c0001', pg_temp.wd(1, 20) + 14, pg_temp.wd(1, 20) + 14, '16:00', '17:00', 'Maths', 40, 40, 'scheduled', t.id('bt_m')),
  ('00000000-0000-0000-0000-0000b13d1004', :'o3', t.id('bt'), '00000000-0000-0000-0000-0000b13f0021', '00000000-0000-0000-0000-0000b13c0001', pg_temp.wd(1, 20) + 21, pg_temp.wd(1, 20) + 21, '16:00', '17:00', 'Maths', 40, 40, 'scheduled', t.id('bt_m'));
update lessons set attendance = 'attended', status = 'done' where id = '00000000-0000-0000-0000-0000b13d1002';
update lessons set paid = true where id = '00000000-0000-0000-0000-0000b13d1003';
create temp table chg as select pg_temp.call(:'tut', format('select tutor_slot_change(%L, %L, 3, ''16:00'', ''17:00'', null)', '00000000-0000-0000-0000-0000b13c0001', pg_temp.wd(1, 15))) as j;
select t.ok((select j->>'err' is null and (j->>'lessons_moved')::int = 2 and (j->>'lessons_kept')::int = 2 from chg), 'the change moves the two free lessons and two stay (' || (select coalesce(j->>'err', j::text) from chg) || ')');
select t.ok((select jsonb_array_length(j->'kept_list') = 2 from chg), 'it says WHICH lessons stay: two entries');
select t.ok((select (j->'kept_list'->0->>'date')::date = pg_temp.wd(1, 20) + 7 and j->'kept_list'->0->>'start' = '16:00:00' and j->'kept_list'->0->>'why' = 'marked' from chg), 'the first is the marked lesson, with its date and start time');
select t.ok((select j->'kept_list'->1->>'why' = 'paid' from chg), 'the second is the paid one');
-- a stop says the same
create temp table stp as select pg_temp.call(:'tut', format('select tutor_slot_stop(%L, %L)', (select (j->>'slot_id') from chg), pg_temp.wd(3, 15))) as j;
select t.ok((select j->>'err' is null and (j->>'lessons_cancelled')::int = 2 and jsonb_typeof(j->'kept_list') = 'array' from stp), 'a stop answers with a kept_list too (' || (select coalesce(j->>'err', j::text) from stp) || ')');
