// STD bundle 1 (year · stream · subject, database only): the generated paste-in files are current, the preview can only read, the migration has no naked UPDATE/DELETE and touches only
// lessons / recurring_slots. The SQL itself is proven by tests/sql/year_stream_test.sql (bash tests/sql/run.sh).
const test = require("node:test"), assert = require("node:assert"), fs = require("fs"), path = require("path");
const { spawnSync } = require("node:child_process");
const root = path.join(__dirname, "..");
const read = (p) => fs.readFileSync(path.join(root, p), "utf8");
const strip = (s) => s.replace(/--[^\n]*/g, "");

test("the DEV pack and the LIVE preview are up to date (python3 tools/build-dev-pack-std1.py)", () => {
  const r = spawnSync("python3", [path.join(root, "tools/build-dev-pack-std1.py"), "--check"]);
  assert.strictEqual(r.status, 0, "rebuild: python3 tools/build-dev-pack-std1.py");
});

test("the DEV pack carries the migration verbatim, refuses a database without demo logins, and checks markers that live in the functions", () => {
  const sql = read("docs/orchestrator/dev-apply-pack-std1.sql"), mig = read("db/migration_year_stream.sql");
  assert.ok(sql.includes(mig.trim()), "the migration is in the pack verbatim");
  assert.match(sql, /no @example\.test demo logins/);
  assert.match(sql, /prosrc like '%STD1%'/);
  for (const f of ["std_split_class", "std_backfill_streams"]) {
    const body = mig.match(new RegExp("create or replace function public\\." + f + "\\([\\s\\S]*?\\n(?:end \\$f\\$;)"))[0];
    assert.match(body, /-- STD1/, f + " carries the STD1 marker inside its own body");
  }
  assert.ok(fs.existsSync(path.join(root, "docs/orchestrator/dev-apply-pack-std1.md")), "the plain-words page exists");
});

test("the LIVE preview only reads: no insert / update / delete / alter / drop / truncate, only the temporary split function", () => {
  const sql = strip(read("docs/orchestrator/std-live-preview.sql"));
  assert.doesNotMatch(sql, /\b(insert\s+into|update\s+\S+\s+set|delete\s+from|alter\s+table|drop\s+(table|function|column)|truncate|grant|revoke)\b/i);
  assert.strictEqual((sql.match(/create or replace function/gi) || []).length, 1);
  assert.match(sql, /create or replace function pg_temp\.std_split\(/);
  assert.doesNotMatch(sql, /\bpublic\.std_split_class\b/, "it must not depend on the migration being applied");
  assert.doesNotMatch(sql, /\bs\.stream\b|\bl\.stream\b/, "it must also run BEFORE the column exists (it reads it through to_jsonb)");
  assert.match(sql, /order by random\(\)/);
  assert.doesNotMatch(sql, /students[^;]*\bname\b/i);
});

test("the preview's split function IS the migration's (same body, only the name differs)", () => {
  const norm = (s) => s.replace(/public\.std_split_class|pg_temp\.std_split/g, "F").replace(/ set search_path = public, pg_temp/, "").replace(/\s+/g, " ");
  const get = (s) => s.match(/create or replace function (?:public\.std_split_class|pg_temp\.std_split)\([\s\S]*?\nend \$f\$;/)[0];
  assert.strictEqual(norm(get(read("docs/orchestrator/std-live-preview.sql"))), norm(get(read("db/migration_year_stream.sql"))));
});

test("the migration: only lessons / recurring_slots (+ their two backup tables), no policy / trigger / organisation table, every UPDATE has a WHERE, no DELETE", () => {
  const sql = strip(read("db/migration_year_stream.sql"));
  assert.doesNotMatch(sql, /create\s+(policy|trigger)|org_id|public\.(organisations|memberships|org_)/i);
  assert.doesNotMatch(sql, /\bdelete\s+from\b/i);
  for (const m of sql.matchAll(/\bupdate\s+public\.\w+\s+\w*\s*set[\s\S]*?;/gi)) assert.match(m[0], /\bwhere\b/i, "UPDATE without WHERE: " + m[0].slice(0, 80));
  const tables = [...sql.matchAll(/create table if not exists public\.(\w+)/gi)].map((m) => m[1]).sort();
  assert.deepStrictEqual(tables, ["lessons_stream_backup", "recurring_slots_stream_backup"]);
  const down = strip(read("db/migration_year_stream_down.sql"));
  assert.doesNotMatch(down, /\bdelete\s+from\b/i);
  for (const m of down.matchAll(/update public\.%1\$I[\s\S]*?(?:', t\);)/gi)) assert.match(m[0], /\bwhere\b/i);
});

test("the live pack knows year_stream may already be on LIVE (decision D10)", () => {
  const py = read("tools/build-live-pack.py");
  assert.match(py, /ALONE_FIRST = \["year_stream"\]/);
  const e = JSON.parse(read("tools/live-pack-expect.json"));
  assert.ok(e.tables >= 58 && e.functions >= 479, "expected counts include the two backup tables and two functions");
});
