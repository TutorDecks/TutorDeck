// The LIVE apply pack (docs/orchestrator/live-apply-pack.sql) is generated from tests/sql/run.sh by tools/build-live-pack.py.
// This fails if someone changes a migration or the run order and forgets to rebuild it (python3 tools/build-live-pack.py),
// or if the pack loses one of its safety guards. The pack itself is rehearsed by tests/sql/live_rehearsal.sh (needs Postgres).
const test = require("node:test");
const assert = require("node:assert");
const { spawnSync } = require("node:child_process");
const fs = require("fs");
const path = require("path");
const root = path.join(__dirname, "..");
const pack = () => fs.readFileSync(path.join(root, "docs/orchestrator/live-apply-pack.sql"), "utf8");
const order = () => {
  const seen = [];
  for (const l of fs.readFileSync(path.join(root, "tests/sql/run.sh"), "utf8").split("\n")) {
    const m = l.match(/^\$P -f db\/migration_([a-z0-9_]+)\.sql\b/);
    if (m && !m[1].endsWith("_down") && !seen.includes(m[1])) seen.push(m[1]);
  }
  return seen;
};

test("live-apply-pack.sql is up to date", () => {
  const r = spawnSync("python3", [path.join(root, "tools/build-live-pack.py"), "--check"]);
  assert.strictEqual(r.status, 0, "rebuild it: python3 tools/build-live-pack.py\n" + r.stdout + r.stderr);
});

test("the pack carries every migration of run.sh verbatim, in run.sh order, each with an undo file", () => {
  const sql = pack(); let at = -1;
  const list = order();
  assert.ok(list.length >= 51, "run.sh lists " + list.length + " migrations");
  assert.strictEqual(list[0], "org_foundation");
  for (const m of list) {
    const body = fs.readFileSync(path.join(root, "db/migration_" + m + ".sql"), "utf8").trim();
    const p = sql.indexOf(body, at + 1);
    assert.ok(p > at, m + " is in the pack, verbatim, after the one before it");
    at = p;
    assert.ok(fs.existsSync(path.join(root, "db/migration_" + m + "_down.sql")), m + " has an undo file");
  }
});

test("the pack is ONE transaction with a guard that refuses DEV, an already-migrated database and a non-baseline database", () => {
  const sql = pack();
  assert.strictEqual((sql.match(/^begin;$/gm) || []).length, 1);
  assert.strictEqual((sql.match(/^commit;$/gm) || []).length, 1);
  assert.ok(sql.indexOf("(1) PRE-CHECK") < sql.indexOf("\nbegin;") && sql.indexOf("\nbegin;") < sql.indexOf("$guard$") && sql.indexOf("$guard$") < sql.indexOf("MIGRATION 1 of"));
  assert.ok(sql.indexOf("MIGRATION 51 of") < sql.indexOf("$post$") && sql.indexOf("$post$") < sql.indexOf("\ncommit;"), "post-check runs before COMMIT");
  assert.match(sql, /email ilike '%@example\.test'/);
  assert.match(sql, /this is the DEV project/);
  assert.match(sql, /already has the organisation tables/);
  assert.match(sql, /this is not the live baseline/);
  assert.match(sql, /POST-CHECK FAILED: row counts changed/);
  const stripped = sql.replace(/\nbegin;\n/, "\n").replace(/\ncommit;\n/, "\n");
  assert.doesNotMatch(stripped, /^\s*(begin|commit|rollback)\s*;\s*$/im, "a migration must not open or close a transaction inside the pack");
});

test("the pack holds no secrets, no real names and no prices beyond what the migrations define", () => {
  const sql = pack();
  assert.doesNotMatch(sql, /sk_live|sk_test|service_role_key|eyJhbGciOi/i);
  assert.doesNotMatch(sql, /rnjvswkejbrhbaytutai|tuzxsqkfzrjssnpcoale/, "the pack must not name a project: the guard works on the data, not on an id");
});

test("the rehearsal fixture is invented data and cannot trip the DEV guard", () => {
  const f = fs.readFileSync(path.join(root, "tests/fixtures/make-live-shaped-data.sql"), "utf8");
  assert.doesNotMatch(f, /@example\.test/);
  assert.match(f, /@rehearsal\.invalid/);
});

test("the LIVE undo pack runs every undo file in reverse, in one transaction, and refuses DEV and any centre", () => {
  const sql = fs.readFileSync(path.join(root, "docs/orchestrator/live-undo-pack.sql"), "utf8");
  const list = order().reverse(); let at = -1;
  for (const m of list) {
    const body = fs.readFileSync(path.join(root, "db/migration_" + m + "_down.sql"), "utf8").trim();
    const p = sql.indexOf(body, at + 1);
    assert.ok(p > at, m + " undo is in the pack, in reverse order");
    at = p;
  }
  assert.strictEqual((sql.match(/^begin;$/gm) || []).length, 1);
  assert.strictEqual((sql.match(/^commit;$/gm) || []).length, 1);
  assert.match(sql, /this is the DEV project/); assert.match(sql, /a centre exists/); assert.match(sql, /UNDO POST-CHECK FAILED: row counts changed/);
});
