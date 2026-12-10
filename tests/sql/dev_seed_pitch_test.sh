#!/usr/bin/env bash
# The pitch demo centre (db/seed_dev_demo_pitch.sql, "Bright Path Learning Centre") on a THROWAWAY database, so it cannot rot.
#   full chain (EVERY migration up to b14_fix + the base demo seed) -> refusals write nothing -> seed -> post-check line -> second run replaces ONLY the Bright Path centre
#   -> the DEV pack (all in one, and part by part) gives the same line -> the demo script's steps work on the data -> a Stripe subscription / a real login stop a re-run.
# Needs the scratch cluster of tests/sql/run.sh (port 54329). PGTZ defaults to Asia/Singapore here (like run.sh).
set -euo pipefail
cd "$(dirname "$0")/../.."
export PGHOST="${PGHOST:-/var/lib/postgresql}" PGPORT="${PGPORT:-54329}" PGUSER="${PGUSER:-postgres}"
export PGTZ="${PGTZ:-Asia/Singapore}"
DB=td_pitch_test; OWNER=00000000-0000-0000-0000-00000000b101; ADMIN=00000000-0000-0000-0000-00000000b102; T1=00000000-0000-0000-0000-00000000b111
pass() { echo "PASS $1"; }
fail() { echo "FAIL $1"; exit 1; }
q() { psql -qAt -v ON_ERROR_STOP=1 -d "${DB_USE:-$DB}" -c "$1"; }
as() { psql -qAt -v ON_ERROR_STOP=1 -d "${DB_USE:-$DB}" -c "select set_config('request.jwt.claims', json_build_object('sub', '$1', 'role', 'authenticated')::text, false)" -c "$2" | tail -n +2; }
runseed() { psql -qAt -v ON_ERROR_STOP=1 -d "${DB_USE:-$DB}" -f "${1:-db/seed_dev_demo_pitch.sql}" 2>&1 | grep -v "skipping" ; }
# everything OUTSIDE the Bright Path centre and its seven logins: the seed may not change any of it
outside() { q "with bp as (select id from organisations where trading_name = 'Bright Path Learning Centre'
                          union select m.org_id from memberships m join auth.users u on u.id = m.user_id where u.email like 'bp.%@example.test')   -- the centre and the seven logins' own solo organisations
  select (select count(*) from students s where s.org_id not in (select id from bp))||'/'||
  (select count(*) from lessons l where l.org_id is distinct from (select id from organisations where trading_name = 'Bright Path Learning Centre'))||'/'||
  (select count(*) from organisations where trading_name <> 'Bright Path Learning Centre' and kind = 'centre')||'/'||
  (select count(*) from auth.users where email not like 'bp.%@example.test')||'/'||
  (select count(*) from audit_log where (org_id is null and action <> 'org_deleted') or org_id not in (select id from bp))||'/'||
  (select count(*) from org_settings where org_id not in (select id from bp))||'/'||
  (select count(*) from organisations where id not in (select id from bp))||'/'||(select count(*) from memberships where org_id not in (select id from bp))"; }

bash tests/sql/build_chain_full.sh $DB >/dev/null 2>&1
BASE=$(outside)

# ---- refusals first (nothing may be written)
for case in nobase realmember; do
  DB_USE=td_pitch_refuse; export DB_USE
  if [ $case = nobase ]; then bash tests/sql/build_chain_full.sh td_pitch_refuse noseed >/dev/null 2>&1; else bash tests/sql/build_chain_full.sh td_pitch_refuse >/dev/null 2>&1; fi
  if [ $case = realmember ]; then
    q "insert into auth.users(id, email) values ('00000000-0000-0000-0000-00000000f001', 'real.person@gmail.com')" >/dev/null
    q "insert into memberships(org_id, user_id, display_name, role, status) select id, '00000000-0000-0000-0000-00000000f001', 'Real Person', 'staff', 'active' from organisations where kind = 'centre' limit 1" >/dev/null
  fi
  B=$(outside); U=$(q "select count(*) from auth.users")
  OUT=$(runseed || true)
  echo "$OUT" | grep -q "REFUSED" || fail "seed refuses ($case): $OUT"
  [ "$(outside)" = "$B" ] && [ "$(q "select count(*) from auth.users")" = "$U" ] && [ "$(q "select count(*) from organisations where trading_name = 'Bright Path Learning Centre'")" = 0 ] || fail "seed wrote something although it refused ($case)"
  pass "seed refuses and writes nothing: $case"
  unset DB_USE
done
psql -qAt -d postgres -c "drop database if exists td_pitch_refuse" >/dev/null

# ---- the seed
OUT=$(runseed); LINE=$(echo "$OUT" | grep '^SEED PITCH |' | tail -1)
echo "$LINE"
echo "$LINE" | grep -q '^SEED PITCH | OK' || fail "post-check line is not OK: $OUT"
pass "post-check says SEED PITCH | OK"
[ "$(outside)" = "$BASE" ] || fail "the seed changed something outside the Bright Path centre ($BASE vs $(outside))"
pass "nothing outside the Bright Path centre changed"
for want in 'students=58' 'families=25' 'tutors=5' 'pending-charges=2' 'booked=1' 'late-fee-proposals=' 'whatsapp test-sent='; do echo "$LINE" | grep -qF "$want" || fail "post-check misses: $want"; done
[ "$(q "select count(*) from auth.users where email like 'bp.%@example.test'")" = 7 ] || fail "seven bp logins"
[ "$(q "select count(*) from auth.users where email like 'bp.%@example.test' and email not like '%@example.test'")" = 0 ] || fail "only @example.test logins"
pass "58 students in 25 families, 5 tutors, seven example.test logins"
C=$(q "select id from organisations where trading_name = 'Bright Path Learning Centre'")
[ "$(q "select count(*) from students where org_id = '$C' and level !~ '^(Pri [56]|Sec [1-4] G[123]|JC 1|IB 1)$'")" = 0 ] || fail "levels are Year (+ stream)"
[ "$(q "select count(*) from recurring_slots where org_id = '$C' and subject in ('H2 Math','H2 Chemistry','H2 Physics','Math AA HL','Chemistry SL')")" -ge 4 ] || fail "JC H2 / IB HL SL subjects"
[ "$(q "select count(*) from lessons where org_id = '$C' and lesson_date < current_date - 50")" -ge 20 ] && [ "$(q "select count(*) from lessons where org_id = '$C' and lesson_date > current_date + 10")" -ge 20 ] || fail "lessons span eight weeks back and two ahead"
pass "levels (Year + stream), JC / IB subjects, eight weeks back to two weeks ahead"
# the money story
[ "$(q "select count(*) from centre_invoices where org_id = '$C' and status = 'issued' and kind = 'lesson' and number_text ~ '^BPL-[0-9]+$'")" -ge 40 ] || fail "invoices use the BPL prefix"
[ "$(q "select count(*) = max(number_seq) from centre_invoices where org_id = '$C' and number_seq is not null")" = t ] || fail "numbers are gap-free"
[ "$(q "select count(*) from centre_invoices where org_id = '$C' and status = 'issued' and issue_date > current_date")" = 0 ] || fail "no invoice is issued in the future"
pass "invoices: BPL prefix, gap-free numbers, none issued in the future"

# ---- a second run replaces ONLY the Bright Path centre
OLD=$C
OUT2=$(runseed); echo "$OUT2" | grep -q '^SEED PITCH | OK' || fail "second run: post-check not OK: $OUT2"
echo "$OUT2" | grep -q "was removed" || fail "second run did not remove the previous centre"
C=$(q "select id from organisations where trading_name = 'Bright Path Learning Centre'")
[ "$C" != "$OLD" ] || fail "second run kept the old centre"
[ "$(q "select count(*) from organisations where trading_name = 'Bright Path Learning Centre'")" = 1 ] || fail "exactly one Bright Path centre after the second run"
[ "$(q "select count(*) from students where org_id = '$OLD'") $(q "select count(*) from audit_log where org_id = '$OLD'") $(q "select count(*) from centre_invoices where org_id = '$OLD'")" = "0 0 0" ] || fail "the old centre left rows behind"
[ "$(outside)" = "$BASE" ] || fail "the second run changed something outside the Bright Path centre ($BASE vs $(outside))"
[ "$(q "select count(*) from auth.users where email like 'bp.%@example.test'")" = 7 ] || fail "still seven bp logins"
[ "$(q "select count(*) from students where org_id = '$C'")" = 58 ] || fail "58 students again"
pass "running the seed again removes the old Bright Path centre completely and nothing else"

# ---- the DEV pack: the same line, all in one and part by part
python3 tools/build-dev-pack-pitch.py --check || fail "the pack is out of date: python3 tools/build-dev-pack-pitch.py"
LINE=$(runseed docs/orchestrator/dev-apply-pack-pitch.sql | grep '^SEED PITCH |' | tail -1)
echo "$LINE" | grep -q 'SEED PITCH | OK' || fail "the one-paste pack does not end OK: $LINE"
pass "the one-paste pack ends SEED PITCH | OK"
for n in 1 2 3 4 5 6; do OUT=$(runseed docs/orchestrator/dev-apply-pack-pitch/part-$n.sql) || fail "part $n failed: $OUT"; done
echo "$OUT" | grep -q 'SEED PITCH | OK' || fail "part by part does not end OK: $OUT"
[ "$(outside)" = "$BASE" ] || fail "the pack changed something outside the Bright Path centre"
pass "the six part files, run in order, end SEED PITCH | OK"
OUT=$(runseed docs/orchestrator/dev-apply-pack-pitch/part-3.sql 2>&1 || true); echo "$OUT" | grep -q "REFUSED" || fail "a part run twice must refuse, not duplicate: $OUT"
[ "$(q "select count(*) from students where org_id = (select id from organisations where trading_name = 'Bright Path Learning Centre')")" = 58 ] || fail "a refused part changed something"
pass "a part run out of order or twice refuses and changes nothing"
C=$(q "select id from organisations where trading_name = 'Bright Path Learning Centre'")

# ---- the demo script's steps work on this data
# 1. the tutor on the phone: lessons to mark, no money in the answer, mark one
ROWS=$(as $T1 "select count(*) from tutor_my_lessons(current_date - 3, current_date) where attendance is null")
[ "$ROWS" -ge 1 ] || fail "tutor1 has lessons to mark in the last three days ($ROWS)"
LID=$(as $T1 "select lesson_id from tutor_my_lessons(current_date - 3, current_date) where attendance is null order by lesson_date, start_time limit 1")
as $T1 "select tutor_mark_attendance('$LID', 'attended', 'Revised fractions', null, 'Revised fractions', null, null)" >/dev/null || fail "tutor1 marks attendance"
[ "$(q "select attendance from lessons where id = '$LID'")" = attended ] || fail "the mark is saved"
pass "tutor.one sees lessons to mark and marks one attended"
# 2. the owner: this month's invoice run preview, an invoice draft issued, a family pays, the payment is reconciled
as $OWNER "select centre_invoice_run_preview('$C', current_date)" >/dev/null || fail "the invoice run preview works for this month"
D=$(q "select id from centre_invoices where org_id = '$C' and status = 'draft' and kind = 'lesson' order by id limit 1")
[ -n "$D" ] || fail "there is a draft waiting to be issued"
as $OWNER "select centre_invoice_approve('$D')" >/dev/null || true
N=$(q "select coalesce(number_text, '') from centre_invoices where id = '$D'")
[ "$(q "select status from centre_invoices where id = '$D'")" = issued ] || fail "the owner issues a draft ($N)"
pass "invoice run preview, issue a waiting draft ($N)"
U=$(q "select i.id from centre_invoices i, lateral centre_balance_rows('$C', array[i.id]) b where i.org_id = '$C' and i.status = 'issued' and i.kind = 'lesson' and b.balance_cents > 0 and i.due_date >= current_date order by i.due_date, i.id limit 1")
HH=$(q "select household_id from centre_invoices where id = '$U'"); TOT=$(q "select b.balance_cents from centre_balance_rows('$C', array['$U'::uuid]) b")
as $ADMIN "select centre_record_payment('$C', '$HH', 'manual_paynow', $TOT, current_date, 'DEMO-LIVE', array['$U'::uuid], 'Mrs Demo', 'live demo')" >/dev/null || fail "the admin records the parent's payment"
[ "$(q "select b.balance_cents from centre_balance_rows('$C', array['$U'::uuid]) b")" = 0 ] || fail "the invoice is paid after the payment"
pass "the admin records a parent's payment; the invoice shows paid"
# 3. the tutor pay: the fifth tutor is still unpaid for last month and can be paid
LST=$(as $OWNER "select centre_tutor_pay_list('$C', date_trunc('month', current_date)::date - 1)")
UNPAID=$(echo "$LST" | python3 -c "import json,sys; d=json.load(sys.stdin); print(sum(1 for t in d['tutors'] if t['outstanding_cents']>0))")
[ "$UNPAID" -ge 1 ] || fail "one tutor is still waiting to be paid for last month"
pass "the pay run for last month: $UNPAID tutor(s) still to pay, the rest paid"
# 4. a late fee proposal can be approved
FEE=$(q "select id from centre_late_fees where org_id = '$C' and status = 'proposed' order by fee_date limit 1")
as $OWNER "select centre_late_fee_approve('$FEE')" >/dev/null || fail "approve a late fee proposal"
pass "a late fee proposal is approved"
# 5. WhatsApp is in test mode
[ "$(as $OWNER "select wa_status('$C')->>'test_mode'")" = true ] || fail "WhatsApp is in test mode"
pass "WhatsApp is in test mode"

# ---- a re-run is stopped by a Stripe subscription or a real login in the centre (and writes nothing)
q "update org_subscriptions set stripe_subscription_id = 'sub_test_not_real' where org_id = '$C'" >/dev/null
B=$(outside); OUT=$(runseed || true); echo "$OUT" | grep -q "REFUSED" || fail "a re-run is refused when the centre has a Stripe subscription: $OUT"
[ "$(outside)" = "$B" ] && [ "$(q "select count(*) from organisations where id = '$C'")" = 1 ] || fail "the refused re-run changed something"
q "update org_subscriptions set stripe_subscription_id = null where org_id = '$C'" >/dev/null
pass "a re-run is refused (and changes nothing) when the centre has a Stripe subscription"
