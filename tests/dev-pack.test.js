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

test("b9 pack: the can_start marker names centre_deposit_start_rule (where the text really lives)", () => {
  const fs = require("fs");
  const sql = fs.readFileSync(path.join(__dirname, "../docs/orchestrator/dev-apply-pack-b9.sql"), "utf8");
  assert.ok(sql.includes("proname='centre_deposit_can_start' and prosrc like '%centre_deposit_start_rule%'"));
  assert.ok(!sql.includes("proname='centre_deposit_can_start' and prosrc like '%refund_started_by%'"));
});

test("docs/orchestrator/dev-apply-pack-family-tools.sql is up to date, is DEV-only and carries migration_family_tools verbatim (it deletes only an empty, unreferenced household)", () => {
  const fs = require("fs");
  const r = spawnSync("python3", [path.join(__dirname, "../tools/build-dev-pack-family-tools.py"), "--check"]);
  assert.strictEqual(r.status, 0, "rebuild it: python3 tools/build-dev-pack-family-tools.py");
  const sql = fs.readFileSync(path.join(__dirname, "../docs/orchestrator/dev-apply-pack-family-tools.sql"), "utf8");
  assert.match(sql, /PRE-CHECK/); assert.match(sql, /POST-CHECK/); assert.match(sql, /STOP: this database has no organisation tables/);
  assert.ok(sql.includes(fs.readFileSync(path.join(__dirname, "../db/migration_family_tools.sql"), "utf8").trim()), "the migration is in the pack verbatim");
  assert.doesNotMatch(sql, /\bdrop\s+table\b/i);
  assert.strictEqual((sql.match(/\bdelete\s+from\b/gi) || []).length, 1, "exactly one delete statement in the whole pack");
});
