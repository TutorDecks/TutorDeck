#!/usr/bin/env bash
# Runs docs/orchestrator/dev-apply-pack-b12.sql on a THROWAWAY Postgres (never a Supabase project): the chain up to and including b10_fix (what DEV has before this pack),
# then the pack twice. The post-check must say OK with no MISSING line (the markers live in the functions they name); on the database BEFORE the pack the same post-check must fail.
set -euo pipefail
cd "$(dirname "$0")/../.."
export PGHOST="${PGHOST:-/var/lib/postgresql}" PGPORT="${PGPORT:-54329}" PGUSER="${PGUSER:-postgres}" PGTZ="${PGTZ:-Asia/Singapore}"
DB=td_pack12_test
P="psql -q -v ON_ERROR_STOP=1 -d $DB"
psql -qAt -d postgres -c "drop database if exists $DB" -c "create database $DB"
$P -f tests/sql/supabase_shim.sql
$P -f db/baseline_2026-11.sql
for m in org_foundation billing attendance tutor_access org_delete function_lockdown org_separation staff_home staff_students staff_attendance staff_charges staff_trials staff_timetable staff_slots staff_reassign reassign_link tutor_schedule money_settings centre_money centre_invoice_run centre_payments payment_fix invites fee_050 centre_billing_method centre_billing_start tutor_profile tutor_payout payout_permission centre_deposits centre_refunds centre_late_fees centre_credit_undo slot_changes tutor_moves b5_fix tutor_own_lessons import centre_tutor_pay statement_matching invoice_email makeup_credits tutor_link_propose past_lessons tutor_own_pay org_export b8_fix b9_set b9_fix ux2_export b10_fix; do
  $P -f db/migration_$m.sql >/dev/null
done
PACK=docs/orchestrator/dev-apply-pack-b12.sql
sed -n '/^-- #* POST-CHECK/,$p' $PACK > /tmp/b12_post.sql
BEFORE=$(psql -qAt -d $DB -f /tmp/b12_post.sql)
case "$BEFORE" in *"|NOT OK"*) echo "PASS the post-check fails on a database before the pack";; *) echo "FAIL: the post-check did not fail before the pack"; exit 1;; esac
PRE=$(psql -qAt -d $DB -f $PACK | grep -c "PRE-CHECK|OVERALL|ready" || true)
OUT1=$(psql -qAt -v ON_ERROR_STOP=1 -d $DB -f $PACK)
OUT2=$(psql -qAt -v ON_ERROR_STOP=1 -d $DB -f $PACK)      # the second run: safe to run twice
for OUT in "$OUT1" "$OUT2"; do
  if echo "$OUT" | grep -q "MISSING"; then echo "FAIL: pack output has a MISSING line:"; echo "$OUT" | grep MISSING; exit 1; fi
  echo "$OUT" | tail -1 | grep -q "OVERALL|OK - whatsapp, tutor_edit_slots, leave_centre and family_tools" || { echo "FAIL: last line: $(echo "$OUT" | tail -1)"; exit 1; }
done
echo "PASS the b12 pack applies twice, no MISSING, OVERALL OK ($(echo "$OUT1" | grep -c '^POST-CHECK') post-check lines)"
if [ "$PRE" != "1" ]; then echo "FAIL: pre-check was not 'ready' before the pack"; exit 1; fi
echo "PASS pre-check said ready on the chain up to b10_fix"
