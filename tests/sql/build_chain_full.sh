#!/usr/bin/env bash
# Builds a THROWAWAY database = shim + live baseline + EVERY up migration in the shipped order (CLAUDE.md "Migration order"), then the demo seed
# db/seed_dev_demo.sql. Used by dev_seed_pitch_test.sh. Never a Supabase project.   usage: build_chain_full.sh [dbname] [seed|noseed]
set -euo pipefail
cd "$(dirname "$0")/../.."
export PGHOST="${PGHOST:-/var/lib/postgresql}" PGPORT="${PGPORT:-54329}" PGUSER="${PGUSER:-postgres}"
export PGTZ="${PGTZ:-Asia/Singapore}"
DB="${1:-td_pitch_test}"; SEED="${2:-seed}"
P="psql -q -v ON_ERROR_STOP=1 -d $DB"
psql -qAt -d postgres -c "drop database if exists $DB" -c "create database $DB"
$P -f tests/sql/supabase_shim.sql
$P -f db/baseline_2026-11.sql
for m in org_foundation billing attendance tutor_access org_delete function_lockdown org_separation staff_home staff_students staff_attendance \
         staff_charges staff_trials staff_timetable staff_slots staff_reassign reassign_link tutor_schedule money_settings centre_money centre_invoice_run \
         centre_payments payment_fix invites fee_050 centre_billing_method centre_billing_start tutor_profile tutor_payout payout_permission \
         centre_deposits centre_refunds centre_late_fees centre_credit_undo slot_changes tutor_moves b5_fix tutor_own_lessons import centre_tutor_pay \
         statement_matching invoice_email makeup_credits tutor_link_propose past_lessons tutor_own_pay org_export b8_fix b9_set b9_fix ux2_export b10_fix \
         whatsapp tutor_edit_slots leave_centre family_tools b13_fix b14_fix; do
  $P -f db/migration_$m.sql >/dev/null
done
if [ "$SEED" = noseed ]; then echo "full chain ready in $DB (no demo seed)"; exit 0; fi
$P -f tests/sql/pack_shim.sql >/dev/null
$P -f db/seed_dev_demo.sql >/dev/null
echo "full chain ready in $DB"
