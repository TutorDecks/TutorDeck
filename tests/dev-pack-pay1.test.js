"use strict";
// PAY1's DEV pack (docs/orchestrator/dev-apply-pack-pay1.sql): up to date, DEV-only, carries the migration verbatim, post-check covers every function and table. node --test tests/*.test.js
const test = require("node:test"), assert = require("node:assert"), fs = require("fs"), path = require("path"), { spawnSync } = require("child_process");
const R = (p) => fs.readFileSync(path.join(__dirname, "..", p), "utf8");
test("dev-apply-pack-pay1.sql is up to date, DEV-only, carries migration_pay1_hitpay verbatim, and its post-check names every function and table", () => {
  assert.strictEqual(spawnSync("python3", [path.join(__dirname, "../tools/build-dev-pack-pay1.py"), "--check"]).status, 0, "rebuild it: python3 tools/build-dev-pack-pay1.py");
  const sql = R("docs/orchestrator/dev-apply-pack-pay1.sql"), mig = R("db/migration_pay1_hitpay.sql");
  assert.match(sql, /PRE-CHECK/); assert.match(sql, /POST-CHECK/); assert.match(sql, /STOP: this database has no organisation tables/);
  assert.ok(sql.includes(mig.trim()), "the migration is in the pack verbatim");
  assert.doesNotMatch(sql, /\bdrop\s+table\b/i);
  assert.ok(fs.existsSync(path.join(__dirname, "../docs/orchestrator/dev-apply-pack-pay1.md")), "the plain-words page exists");
  const post = sql.slice(sql.indexOf("POST-CHECK (read-only"));
  for (const m of mig.matchAll(/create or replace function public\.(pay_[a-z_]+)\(/g)) if (!/guard$|^pay_log$/.test(m[1])) assert.ok(post.includes("'" + m[1] + "'") || post.includes("proname='" + m[1] + "'"), m[1] + " is in the post-check");
  for (const t of ["pay_connections", "pay_secrets", "pay_requests", "pay_events"]) assert.ok(post.includes("public." + t), t);
});
