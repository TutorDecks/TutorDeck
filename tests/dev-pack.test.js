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

test("docs/orchestrator/dev-apply-pack-b9.sql is up to date", () => {
  const r = spawnSync("python3", [path.join(__dirname, "../tools/build-dev-pack-b9.py"), "--check"]);
  assert.strictEqual(r.status, 0, "rebuild it: python3 tools/build-dev-pack-b9.py");
});

test("docs/orchestrator/dev-apply-pack-ux2.sql is up to date, is DEV-only and holds the one migration", () => {
  const r = spawnSync("python3", [path.join(__dirname, "../tools/build-dev-pack-ux2.py"), "--check"]);
  assert.strictEqual(r.status, 0, "rebuild it: python3 tools/build-dev-pack-ux2.py");
  const sql = require("fs").readFileSync(path.join(__dirname, "../docs/orchestrator/dev-apply-pack-ux2.sql"), "utf8");
  assert.match(sql, /PRE-CHECK/); assert.match(sql, /POST-CHECK/); assert.match(sql, /STOP: this database has no organisation tables/);
  assert.ok(sql.includes(require("fs").readFileSync(path.join(__dirname, "../db/migration_ux2_export.sql"), "utf8").trim()), "the pack carries the migration verbatim");
  assert.doesNotMatch(sql, /\bdelete\s+from\b|\bdrop\s+table\b/i);
});
