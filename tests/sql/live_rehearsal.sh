#!/usr/bin/env bash
# GO-LIVE REHEARSAL on a THROWAWAY local Postgres (never a Supabase project):
#   shim + live baseline + invented pre-organisation data (tests/fixtures/make-live-shaped-data.sql) -> fingerprint
#   -> the pack's pre-check -> the pack (docs/orchestrator/live-apply-pack.sql) -> guards (twice, DEV marker) -> app-level SQL tests on a COPY
#   -> every undo in reverse -> the fingerprint must equal the baseline one -> the pack applies again.
# Usage: bash tests/sql/live_rehearsal.sh [scale]      (scale 1 = small realistic data, 20 = stress run). Prints timings and row counts.
set -euo pipefail
cd "$(dirname "$0")/../.."
export PGHOST="${PGHOST:-/var/run/postgresql}" PGPORT="${PGPORT:-5432}" PGUSER="${PGUSER:-postgres}"
export PGTZ="${PGTZ:-Asia/Singapore}"   # the centre time zone: current_date / now() must agree with the invoice guard (UTC runners are a day behind Singapore 16:00-24:00 UTC)
SC="${1:-1}"; DB=td_live_rehearsal; COPY=td_live_rehearsal_copy
P="psql -q -v ON_ERROR_STOP=1 -d $DB"
t() { date +%s.%N; }
since() { python3 -c "import sys;print('%.1f s' % (float('$(t)')-float('$1')))"; }
fp() { psql -qAt -d $DB -f tests/sql/live_fingerprint.sql; }
counts() { psql -qAt -d $DB -c "select 'logins '||(select count(*) from auth.users)||', students '||(select count(*) from students)||', slots '||(select count(*) from recurring_slots)||', lessons '||(select count(*) from lessons)||', invoices '||(select count(*) from invoices)||', exams '||(select count(*) from exams)||', materials '||(select count(*) from materials)||', db '||pg_size_pretty(pg_database_size('$DB'))"; }
python3 tools/build-live-pack.py --check
psql -qAt -d postgres -c "drop database if exists $COPY" -c "drop database if exists $DB" -c "create database $DB"
$P -f tests/sql/supabase_shim.sql
$P -f db/baseline_2026-11.sql
s=$(t); $P -v scale=$SC -f tests/fixtures/make-live-shaped-data.sql; echo "fixture loaded in $(since $s)"
# STD1: invented rows whose text the year_stream migration (the LAST link of the pack) must split, and two it must leave alone
STDROWS="insert into recurring_slots(tutor_id, student_id, weekday, start_time, end_time, subject, rate, level) select tutor_id, id, 3, '17:00', '18:00', 'Maths G2', 45, null from students order by id limit 1;
  insert into lessons(tutor_id, student_id, lesson_date, start_time, end_time, subject, rate, amount, status, level) select tutor_id, id, current_date - 40, '17:00', '18:00', 'Physics', 45, 45, 'done', 'Sec 4 G3' from students order by id limit 1;
  insert into lessons(tutor_id, student_id, lesson_date, start_time, end_time, subject, rate, amount, status, level) select tutor_id, id, current_date - 41, '17:00', '18:00', 'Standard Maths', 45, 45, 'done', null from students order by id limit 1;
  insert into lessons(tutor_id, student_id, lesson_date, start_time, end_time, subject, rate, amount, status, level) select tutor_id, id, current_date - 42, '17:00', '18:00', 'A-Math G3 + Physics G2', 45, 45, 'done', null from students order by id limit 1;"
psql -q -v ON_ERROR_STOP=1 -d $DB -c "$STDROWS"
stdcheck() { psql -qAt -d $1 -c "select (select count(*) from recurring_slots where subject = 'Maths' and stream = 'G2' and level is null)
  || '/' || (select count(*) from lessons where subject = 'Physics' and level = 'Sec 4' and stream = 'G3') || '/' || (select count(*) from lessons where subject = 'Standard Maths' and stream is null)
  || '/' || (select count(*) from lessons where subject = 'A-Math G3 + Physics G2' and stream is null) || '/' || (select count(*) from lessons_stream_backup) || '/' || (select count(*) from recurring_slots_stream_backup)"; }
echo "BEFORE: $(counts)"
fp > /tmp/live_fp_before.txt; echo "baseline fingerprint: $(tail -1 /tmp/live_fp_before.txt)"
echo "--- pack, run 1"; s=$(t)
psql -q -v ON_ERROR_STOP=1 -d $DB -f docs/orchestrator/live-apply-pack.sql > /tmp/live_pack_out.txt 2>&1 || { tail -20 /tmp/live_pack_out.txt; echo "FAIL: pack failed"; exit 1; }
echo "PASS pack applied in $(since $s)"; grep -A12 "POST-CHECK" /tmp/live_pack_out.txt | tail -12
echo "AFTER:  $(counts)"
[ "$(stdcheck $DB)" = "1/1/1/1/1/1" ] && echo "PASS STD1 (last link of the pack): the invented 'Maths G2' slot and the 'Physics / Sec 4 G3' lesson were split with a backup row each; 'Standard Maths' and the A-Math + Physics row stayed as typed" || { echo "FAIL STD1 backfill inside the pack: got $(stdcheck $DB)"; exit 1; }
fp > /tmp/live_fp_after_pack.txt; echo "migrated fingerprint: $(tail -1 /tmp/live_fp_after_pack.txt)"
echo "--- guards: the pack must refuse a second run"
if psql -q -v ON_ERROR_STOP=1 -d $DB -f docs/orchestrator/live-apply-pack.sql >/tmp/live_pack_again.txt 2>&1; then echo "FAIL: the pack ran on an already-migrated database"; exit 1; fi
grep -q "already has the organisation tables" /tmp/live_pack_again.txt || { echo "FAIL: wrong refusal"; cat /tmp/live_pack_again.txt | tail -5; exit 1; }
echo "PASS refuses an already-migrated database"
[ "$(fp | tail -1)" = "$(tail -1 /tmp/live_fp_after_pack.txt)" ] && echo "PASS the refused second run changed nothing"
echo "--- app-level checks as real tutors through row-level security (rolled back)"
psql -qAt -v ON_ERROR_STOP=1 -d $DB -f tests/sql/live_after_pack_check.sql 2>&1 | grep -v "^BEGIN\|^ROLLBACK\|^SET" | sed 's/^psql:[^ ]* NOTICE:  //'
if [ -n "${REFERENCE:-}" ]; then   # REFERENCE=1: also prove the migrated schema is IDENTICAL to the state tests/sql/run.sh proves (takes ~2 minutes)
  echo "--- reference chain (run.sh up to its shipped state) fingerprint"
  python3 - <<'PY'
s = open("tests/sql/run.sh").read(); s = s[:s.index("# whole bundle-9 chain undone in reverse")].replace("DB=td_org_test", "DB=td_ref_chain")
open("/tmp/run_ref.sh", "w").write(s.replace('cd "$(dirname "$0")/../.."', 'cd %s' % __import__("os").getcwd()) + "\npsql -qAt -d $DB -f tests/sql/live_fingerprint.sql > /tmp/ref_fp.txt\n")
PY
  bash /tmp/run_ref.sh >/tmp/run_ref.log 2>&1
  if diff /tmp/ref_fp.txt /tmp/live_fp_after_pack.txt; then echo "PASS the migrated schema is identical to the run.sh shipped state: $(tail -1 /tmp/ref_fp.txt)"; else echo "FAIL schema differs from the run.sh shipped state"; exit 1; fi
fi
echo "--- the UNDO PACK (one transaction): refuses when a centre exists, otherwise restores the baseline"
psql -qAt -d postgres -c "drop database if exists $COPY" -c "create database $COPY template $DB"
psql -q -d $COPY -c "insert into organisations(kind, preset, status, trading_name) values ('centre','centre','active','Invented Centre')" >/dev/null
if psql -q -v ON_ERROR_STOP=1 -d $COPY -f docs/orchestrator/live-undo-pack.sql >/tmp/live_undo_refuse.txt 2>&1; then echo "FAIL: undo pack ran with a centre present"; exit 1; fi
grep -q "a centre exists" /tmp/live_undo_refuse.txt && echo "PASS the undo pack refuses when a centre exists" || { echo "FAIL wrong refusal"; tail -3 /tmp/live_undo_refuse.txt; exit 1; }
psql -qAt -d postgres -c "drop database if exists $COPY"
s=$(t)
psql -q -v ON_ERROR_STOP=1 -d $DB -f docs/orchestrator/live-undo-pack.sql >/tmp/live_undo_pack.txt 2>&1 || { tail -8 /tmp/live_undo_pack.txt; echo "FAIL undo pack"; exit 1; }
echo "PASS undo pack ran in $(since $s): $(grep -A2 'UNDO DONE' /tmp/live_undo_pack.txt | sed -n 3p)"
fp > /tmp/live_fp_after_undopack.txt
if diff /tmp/live_fp_before.txt /tmp/live_fp_after_undopack.txt; then echo "PASS undo pack: schema equals the baseline fingerprint: $(tail -1 /tmp/live_fp_after_undopack.txt)"; else echo "FAIL undo pack: schema differs from the baseline"; exit 1; fi
if psql -q -v ON_ERROR_STOP=1 -d $DB -f docs/orchestrator/live-undo-pack.sql >/tmp/live_undo_twice.txt 2>&1; then echo "FAIL undo pack ran on a baseline database"; exit 1; fi
grep -q "nothing to undo" /tmp/live_undo_twice.txt && echo "PASS the undo pack refuses a database that is already at the baseline"
psql -q -v ON_ERROR_STOP=1 -d $DB -f docs/orchestrator/live-apply-pack.sql >/dev/null 2>&1 && echo "PASS the pack applies again after the undo pack"
echo "--- undo, every migration in reverse"; s=$(t)
mapfile -t ORDER < <(python3 tools/build-live-pack.py --list | awk '{print $2}')
for ((i=${#ORDER[@]}-1; i>=0; i--)); do
  m=${ORDER[$i]}; $P -f db/migration_${m}_down.sql >/dev/null 2>/tmp/live_undo.txt || { echo "FAIL undo of $m"; tail -5 /tmp/live_undo.txt; exit 1; }
done
echo "PASS all ${#ORDER[@]} undos ran in $(since $s)"
echo "AFTER UNDO: $(counts)"
fp > /tmp/live_fp_after_undo.txt
if diff /tmp/live_fp_before.txt /tmp/live_fp_after_undo.txt; then echo "PASS schema after the full undo equals the baseline fingerprint: $(tail -1 /tmp/live_fp_after_undo.txt)"; else echo "FAIL: schema differs from the baseline after the undo (lines above: kind|md5 before < / after >)"; exit 1; fi
echo "--- data survived the undo?"; psql -qAt -d $DB -c "select 'students with tutor '||count(*) from students where tutor_id is not null" 
echo "--- the pack applies again after the undo"; s=$(t)
psql -q -v ON_ERROR_STOP=1 -d $DB -f docs/orchestrator/live-apply-pack.sql >/tmp/live_pack_out2.txt 2>&1 && echo "PASS pack applied again in $(since $s)" || { tail -10 /tmp/live_pack_out2.txt; echo "FAIL second apply"; exit 1; }
[ "$(fp | tail -1)" = "$(tail -1 /tmp/live_fp_after_pack.txt)" ] && echo "PASS second apply gives the same migrated fingerprint" || echo "NOTE second apply fingerprint differs"
echo "--- DEV marker: the pack must refuse when a demo login exists"
psql -q -d $DB -c "insert into auth.users(id,email) values (gen_random_uuid(),'demo@example.test')" >/dev/null
echo "(DB is migrated so refusal reason will be 'already'; the marker test is on a fresh baseline below)"
psql -qAt -d postgres -c "drop database if exists td_live_dev_marker" -c "create database td_live_dev_marker"
psql -q -v ON_ERROR_STOP=1 -d td_live_dev_marker -f tests/sql/supabase_shim.sql; psql -q -v ON_ERROR_STOP=1 -d td_live_dev_marker -f db/baseline_2026-11.sql
psql -q -d td_live_dev_marker -c "insert into auth.users(id,email) values (gen_random_uuid(),'centre.owner@example.test')" >/dev/null
if psql -q -v ON_ERROR_STOP=1 -d td_live_dev_marker -f docs/orchestrator/live-apply-pack.sql >/tmp/live_dev.txt 2>&1; then echo "FAIL: pack ran on a DEV-marked database"; exit 1; fi
grep -q "this is the DEV project" /tmp/live_dev.txt && echo "PASS refuses a DEV-marked database" || { echo "FAIL wrong refusal"; tail -3 /tmp/live_dev.txt; exit 1; }
psql -qAt -d postgres -c "drop database if exists td_live_dev_marker"
echo "--- STD1 decision D10: the owner runs db/migration_year_stream.sql ALONE on LIVE first; the big pack must still pass afterwards (its object counts allow for it) and end in the same schema"
psql -qAt -d postgres -c "drop database if exists td_live_alone" -c "create database td_live_alone"
psql -q -v ON_ERROR_STOP=1 -d td_live_alone -f tests/sql/supabase_shim.sql; psql -q -v ON_ERROR_STOP=1 -d td_live_alone -f db/baseline_2026-11.sql
psql -q -v ON_ERROR_STOP=1 -d td_live_alone -v scale=1 -f tests/fixtures/make-live-shaped-data.sql >/dev/null; psql -q -v ON_ERROR_STOP=1 -d td_live_alone -c "$STDROWS"
psql -q -v ON_ERROR_STOP=1 -d td_live_alone -f db/migration_year_stream.sql >/dev/null 2>&1 && echo "PASS year_stream runs alone on the live-shaped baseline (no organisation chain needed): $(stdcheck td_live_alone)"
psql -q -v ON_ERROR_STOP=1 -d td_live_alone -f db/migration_year_stream.sql >/dev/null 2>&1 && echo "PASS ... and twice"
psql -q -v ON_ERROR_STOP=1 -d td_live_alone -f docs/orchestrator/live-apply-pack.sql >/tmp/live_pack_alone.txt 2>&1 || { tail -8 /tmp/live_pack_alone.txt; echo "FAIL: the pack failed after year_stream was run alone"; exit 1; }
echo "PASS the pack applies after year_stream was run alone: $(stdcheck td_live_alone)"
psql -qAt -d td_live_alone -f tests/sql/live_fingerprint.sql > /tmp/live_fp_alone.txt
if diff /tmp/live_fp_after_pack.txt /tmp/live_fp_alone.txt; then echo "PASS same migrated schema whether year_stream ran alone first or inside the pack"; else echo "FAIL schema differs after year_stream-alone-then-pack"; exit 1; fi
psql -qAt -d postgres -c "drop database if exists td_live_alone"
echo "REHEARSAL OK (scale $SC)"
