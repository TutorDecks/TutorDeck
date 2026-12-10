// The DEV apply pack is generated from tests/sql/run.sh by tools/build-dev-pack.py: this fails if someone changes a migration or
// the run order and forgets to rebuild it (python3 tools/build-dev-pack.py).
const test = require("node:test");
const assert = require("node:assert");
const { spawnSync } = require("node:child_process");
const path = require("node:path");

test("docs/orchestrator/dev-apply-pack.sql is up to date", () => {
  const r = spawnSync("python3", [path.join(__dirname, "../tools/build-dev-pack.py"), "--check"]);
  assert.strictEqual(r.status, 0, "rebuild it: python3 tools/build-dev-pack.py");
});

test("docs/orchestrator/dev-apply-pack-b8.sql is up to date", () => {
  const r = spawnSync("python3", [path.join(__dirname, "../tools/build-dev-pack-b8.py"), "--check"]);
  assert.strictEqual(r.status, 0, "rebuild it: python3 tools/build-dev-pack-b8.py");
});

test("docs/orchestrator/dev-apply-pack-b9.sql is up to date, is DEV-only and carries the three migrations of bundle 9 verbatim, in chain order", () => {
  const fs = require("fs");
  const r = spawnSync("python3", [path.join(__dirname, "../tools/build-dev-pack-b9.py"), "--check"]);
  assert.strictEqual(r.status, 0, "rebuild it: python3 tools/build-dev-pack-b9.py");
  const sql = fs.readFileSync(path.join(__dirname, "../docs/orchestrator/dev-apply-pack-b9.sql"), "utf8");
  assert.match(sql, /PRE-CHECK/); assert.match(sql, /POST-CHECK/); assert.match(sql, /STOP: this database has no organisation tables/);
  let at = -1;
  for (const m of ["b9_set", "b9_fix", "ux2_export"]) {
    const body = fs.readFileSync(path.join(__dirname, "../db/migration_" + m + ".sql"), "utf8").trim();
    const p = sql.indexOf(body);
    assert.ok(p > at, m + " is in the pack, verbatim, after the one before it");
    at = p;
  }
  assert.doesNotMatch(sql, /\bdelete\s+from\b|\bdrop\s+table\s+(?!(if\s+exists\s+)?pg_temp\.)/i); // only the function-local temp table is ever dropped
  for (const gone of ["dev-apply-pack-b9fix.sql", "dev-apply-pack-ux2.sql"]) assert.ok(!fs.existsSync(path.join(__dirname, "../docs/orchestrator/" + gone)), gone + " was folded into the one pack");
});

test("docs/orchestrator/dev-apply-pack-b10.sql is up to date, is DEV-only and carries migration_b10_fix verbatim", () => {
  const fs = require("fs");
  const r = spawnSync("python3", [path.join(__dirname, "../tools/build-dev-pack-b10.py"), "--check"]);
  assert.strictEqual(r.status, 0, "rebuild it: python3 tools/build-dev-pack-b10.py");
  const sql = fs.readFileSync(path.join(__dirname, "../docs/orchestrator/dev-apply-pack-b10.sql"), "utf8");
  assert.match(sql, /PRE-CHECK/); assert.match(sql, /POST-CHECK/); assert.match(sql, /STOP: this database has no organisation tables/);
  assert.ok(sql.includes(fs.readFileSync(path.join(__dirname, "../db/migration_b10_fix.sql"), "utf8").trim()), "the migration is in the pack verbatim");
  assert.doesNotMatch(sql, /\bdelete\s+from\b|\bdrop\s+table\b/i);
});

test("docs/orchestrator/dev-apply-pack-b12.sql is up to date, is DEV-only and carries the four migrations of bundle 12 verbatim, in chain order", () => {
  const fs = require("fs");
  const r = spawnSync("python3", [path.join(__dirname, "../tools/build-dev-pack-b12.py"), "--check"]);
  assert.strictEqual(r.status, 0, "rebuild it: python3 tools/build-dev-pack-b12.py");
  const sql = fs.readFileSync(path.join(__dirname, "../docs/orchestrator/dev-apply-pack-b12.sql"), "utf8");
  assert.match(sql, /PRE-CHECK/); assert.match(sql, /POST-CHECK/); assert.match(sql, /STOP: this database has no organisation tables/);
  let at = -1;
  for (const m of ["whatsapp", "tutor_edit_slots", "leave_centre", "family_tools"]) {
    const body = fs.readFileSync(path.join(__dirname, "../db/migration_" + m + ".sql"), "utf8").trim();
    const i = sql.indexOf(body);
    assert.ok(i > at, m + " is in the pack verbatim, after the one before it");
    at = i;
  }
  assert.doesNotMatch(sql, /\bdrop\s+table\b/i);
  assert.ok(fs.existsSync(path.join(__dirname, "../docs/orchestrator/dev-apply-pack-b12.md")), "the plain-words page exists");
  for (const f of ["whatsapp", "tutor-edit-slots", "leave-centre", "family-tools"]) {
    assert.ok(!fs.existsSync(path.join(__dirname, "../docs/orchestrator/dev-apply-pack-" + f + ".sql")), "the separate " + f + " pack is gone");
  }
});

test("b9 pack: the can_start marker names centre_deposit_start_rule (where the text really lives)", () => {
  const fs = require("fs");
  const sql = fs.readFileSync(path.join(__dirname, "../docs/orchestrator/dev-apply-pack-b9.sql"), "utf8");
  assert.ok(sql.includes("proname='centre_deposit_can_start' and prosrc like '%centre_deposit_start_rule%'"));
  assert.ok(!sql.includes("proname='centre_deposit_can_start' and prosrc like '%refund_started_by%'"));
});

test("docs/orchestrator/dev-apply-pack-b13.sql is up to date, is DEV-only and carries migration_b13_fix verbatim", () => {
  const fs = require("fs");
  const r = spawnSync("python3", [path.join(__dirname, "../tools/build-dev-pack-b13.py"), "--check"]);
  assert.strictEqual(r.status, 0, "rebuild it: python3 tools/build-dev-pack-b13.py");
  const sql = fs.readFileSync(path.join(__dirname, "../docs/orchestrator/dev-apply-pack-b13.sql"), "utf8");
  assert.match(sql, /PRE-CHECK/); assert.match(sql, /POST-CHECK/); assert.match(sql, /STOP: this database has no organisation tables/);
  assert.ok(sql.includes(fs.readFileSync(path.join(__dirname, "../db/migration_b13_fix.sql"), "utf8").trim()), "the migration is in the pack verbatim");
  assert.doesNotMatch(sql, /\bdelete\s+from\b|\bdrop\s+table\b/i);
  assert.ok(fs.existsSync(path.join(__dirname, "../docs/orchestrator/dev-apply-pack-b13.md")), "the plain-words page exists");
  // every function the post-check looks at carries the marker INSIDE its own body (a marker in a comment elsewhere would pass a stale function)
  const mig = fs.readFileSync(path.join(__dirname, "../db/migration_b13_fix.sql"), "utf8");
  for (const f of ["family_stale_drafts", "family_card", "family_get", "wa_connection_get", "wa_claim", "stmt_queue", "tutor_slot_change_do", "family_merge_undo_blocked"]) {
    const at = mig.indexOf("create or replace function public." + f + "("), o = mig.indexOf("$$", at), c = mig.indexOf("$$", o + 2);
    assert.ok(at >= 0 && mig.slice(o, c).includes("B13-FIX"), f + " carries the B13-FIX marker in its own body");
  }
});

test("docs/orchestrator/dev-apply-pack-b14.sql is up to date, is DEV-only and carries migration_b14_fix verbatim", () => {
  const fs = require("fs");
  const r = spawnSync("python3", [path.join(__dirname, "../tools/build-dev-pack-b14.py"), "--check"]);
  assert.strictEqual(r.status, 0, "rebuild it: python3 tools/build-dev-pack-b14.py");
  const sql = fs.readFileSync(path.join(__dirname, "../docs/orchestrator/dev-apply-pack-b14.sql"), "utf8");
  assert.match(sql, /PRE-CHECK/); assert.match(sql, /POST-CHECK/); assert.match(sql, /STOP: this database has no organisation tables/);
  assert.ok(sql.includes(fs.readFileSync(path.join(__dirname, "../db/migration_b14_fix.sql"), "utf8").trim()), "the migration is in the pack verbatim");
  assert.doesNotMatch(sql, /\bdelete\s+from\b|\bdrop\s+table\b/i);
  assert.ok(fs.existsSync(path.join(__dirname, "../docs/orchestrator/dev-apply-pack-b14.md")), "the plain-words page exists");
  // every function the post-check looks at carries the marker INSIDE its own body (a marker in a comment elsewhere would pass a stale function)
  const mig = fs.readFileSync(path.join(__dirname, "../db/migration_b14_fix.sql"), "utf8");
  for (const f of ["tutor_slot_kept", "tutor_slot_change_do", "tutor_slot_stop_do", "centre_deposit_status", "family_must_exist", "family_set_billing_contacts"]) {
    const at = mig.indexOf("create or replace function public." + f + "("), o = mig.indexOf("$$", at), c = mig.indexOf("$$", o + 2);
    assert.ok(at >= 0 && mig.slice(o, c).includes("B14-FIX"), f + " carries the B14-FIX marker in its own body");
  }
});

test("docs/orchestrator/dev-apply-pack-std3.sql is up to date, is DEV-only and carries migration_std3_centre verbatim", () => {
  const fs = require("fs");
  const r = spawnSync("python3", [path.join(__dirname, "../tools/build-dev-pack-std3.py"), "--check"]);
  assert.strictEqual(r.status, 0, "rebuild it: python3 tools/build-dev-pack-std3.py");
  const sql = fs.readFileSync(path.join(__dirname, "../docs/orchestrator/dev-apply-pack-std3.sql"), "utf8");
  assert.match(sql, /PRE-CHECK/); assert.match(sql, /POST-CHECK/); assert.match(sql, /STOP: this database has no organisation tables/);
  assert.ok(sql.includes(fs.readFileSync(path.join(__dirname, "../db/migration_std3_centre.sql"), "utf8").trim()), "the migration is in the pack verbatim");
  assert.doesNotMatch(sql, /\bdrop\s+table\b/i);
  // the only DELETE is the one already inside the copied tutor_slot_change_do (it has its WHERE and its blocker check); the pack adds none of its own
  const dels = (t) => (t.match(/\bdelete\s+from\b/gi) || []).length;
  assert.strictEqual(dels(sql), dels(fs.readFileSync(path.join(__dirname, "../db/migration_std3_centre.sql"), "utf8")), "the pack adds no DELETE of its own");
  assert.ok(fs.existsSync(path.join(__dirname, "../docs/orchestrator/dev-apply-pack-std3.md")), "the plain-words page exists");
});

test("docs/orchestrator/dev-apply-pack-rev1.sql is up to date, is DEV-only, carries migration_rev1_revenue verbatim and ends with the one-line REV1 post-check", () => {
  const fs = require("fs");
  const r = spawnSync("python3", [path.join(__dirname, "../tools/build-dev-pack-rev1.py"), "--check"]);
  assert.strictEqual(r.status, 0, "rebuild it: python3 tools/build-dev-pack-rev1.py");
  const sql = fs.readFileSync(path.join(__dirname, "../docs/orchestrator/dev-apply-pack-rev1.sql"), "utf8");
  assert.match(sql, /PRE-CHECK/); assert.match(sql, /STOP: this database has no organisation tables/);
  assert.ok(sql.includes(fs.readFileSync(path.join(__dirname, "../db/migration_rev1_revenue.sql"), "utf8").trim()), "the migration is in the pack verbatim");
  assert.doesNotMatch(sql, /\b(drop\s+table|delete\s+from|update\s+\w+\s+set|insert\s+into)\b/i, "the pack writes no data");
  assert.match(sql.trim().split("\n").slice(-3).join("\n"), /'REV1 \| OK/, "the last query is the one-line REV1 post-check");
  assert.ok(fs.existsSync(path.join(__dirname, "../docs/orchestrator/dev-apply-pack-rev1.md")), "the plain-words page exists");
});
