// Static guards for the pitch demo centre seed (db/seed_dev_demo_pitch.sql, "Bright Path Learning Centre") and its DEV pack.
// The database test is tests/sql/dev_seed_pitch_test.sh (run at the end of tests/sql/run.sh).
const test = require("node:test"), assert = require("node:assert"), fs = require("fs"), path = require("path"), { spawnSync } = require("child_process");
const root = path.join(__dirname, "..");
const read = (f) => fs.readFileSync(path.join(root, f), "utf8");
const strip = (s) => s.replace(/--[^\n]*/g, "").replace(/\/\*[\s\S]*?\*\//g, "");
const SEED = "db/seed_dev_demo_pitch.sql";

test("the pitch seed never mentions the LIVE project, refuses outside the DEV demo database and checks every member is an @example.test login", () => {
  const s = read(SEED);
  assert.doesNotMatch(s, /rnjvswkejbrhbaytutai/, "mentions the live project");
  assert.match(s, /REFUSED/);
  assert.match(s, /centre\.owner@example\.test/, "does not look for the base demo logins");
  assert.match(s, /not like '%@example\.test'/, "does not check that every member is an @example.test login");
  assert.match(s, /stripe_subscription_id is not null/, "does not refuse a centre with a Stripe subscription");
  assert.match(s, /to_regclass\('public\.organisations'\) is null/, "does not refuse a database without organisation tables");
  // every part finds the centre by the fixed owner login id and refuses when it is missing
  const parts = s.split(/-- ==== PART \d of 6/).slice(1);
  assert.strictEqual(parts.length, 6);
  for (const [i, p] of parts.entries()) {
    assert.match(p, /00000000-0000-0000-0000-00000000b101/, "part " + (i + 1) + " does not use the fixed owner login id");
    assert.match(p, /REFUSED/, "part " + (i + 1) + " has no refusal");
  }
});

test("every UPDATE and DELETE in the pitch seed has a WHERE (the Supabase API refuses one without)", () => {
  const bad = [];
  const text = strip(read(SEED)).replace(/\$(p\d|bpjson)\$/g, ";");
  for (const raw of text.split(";")) {
    const st = raw.trim().replace(/\s+/g, " ");
    if (!/^(delete from|update \S+ set)/i.test(st)) continue;
    if (!/\bwhere\b/i.test(st)) bad.push(st.slice(0, 100));
  }
  assert.deepStrictEqual(bad, []);
});

test("the pitch seed only deletes its own centre: scoped by the previous centre's id or the seven bp logins, and the audit unlock is set for that organisation only", () => {
  const s = strip(read(SEED));
  assert.match(s, /set_config\('td\.deleting_org', old_c::text, true\)/);
  const dels = s.split(";").map((x) => x.trim().replace(/\s+/g, " ")).filter((x) => /^delete from/i.test(x));
  for (const d of dels) assert.match(d, /old_c|bp\.%@example\.test|org_id = c|using old_c/, "an unscoped delete: " + d.slice(0, 100));
  assert.doesNotMatch(s, /delete from (students|lessons|centre_invoices|audit_log)\b[^;]*where true/i);
  assert.match(s, /like 'bp\.%@example\.test'/);
});

test("the pitch seed ends with a one-line post-check and the logins are the seven documented ones", () => {
  const s = read(SEED);
  assert.match(s, /'SEED PITCH \| OK/);
  assert.match(s, /'SEED PITCH \| FAILED/);
  for (const e of ["bp.owner", "bp.admin", "bp.tutor1", "bp.tutor2", "bp.tutor3", "bp.tutor4", "bp.tutor5"]) assert.ok(s.includes(e + "@example.test"), e);
  assert.doesNotMatch(s, /@(gmail|yahoo|hotmail|outlook)\./i, "a real mail provider in a fixture");
  assert.doesNotMatch(s.replace(/\+65 ?8000 ?/g, ""), /\+65 ?[89]\d{3} ?\d{4}/, "a phone number that is not a +65 8000 one");
});

test("the settings embedded in the pitch seed equal the app's own defaults with the pitch changes, and pass the app's own validation", () => {
  const S = require("../assets/js/org-settings.js");
  const m = read(SEED).match(/\$bpjson\$([\s\S]*?)\$bpjson\$/);
  assert.ok(m, "settings literal not found");
  const embedded = JSON.parse(m[1]);
  assert.deepStrictEqual(S.validate(embedded), []);
  assert.strictEqual(embedded.profile.trading_name, "Bright Path Learning Centre");
  assert.strictEqual(embedded.tutor_pay.mode, "full");
  assert.strictEqual(embedded.tutor_pay.payable_when, "parent_paid");
  assert.strictEqual(embedded.whatsapp.test_mode, true, "WhatsApp must stay in test mode in the pitch centre");
  // every key of today's defaults is still there (a settings key added later makes this fail: rebuild the literal)
  (function walk(def, got, p) {
    for (const k of Object.keys(def)) {
      if (def[k] && typeof def[k] === "object" && !Array.isArray(def[k])) { assert.ok(got && got[k] !== undefined, "missing " + p + k); walk(def[k], got[k], p + k + "."); }
      else assert.ok(got && k in got, "missing " + p + k);
    }
  })(S.defaults("centre"), embedded, "");
});

test("docs/orchestrator/dev-apply-pack-pitch*.sql is up to date, carries the seed verbatim and has a plain-words page", () => {
  const r = spawnSync("python3", [path.join(root, "tools/build-dev-pack-pitch.py"), "--check"]);
  assert.strictEqual(r.status, 0, "rebuild it: python3 tools/build-dev-pack-pitch.py (" + (r.stdout || "") + ")");
  const pack = read("docs/orchestrator/dev-apply-pack-pitch.sql");
  assert.match(pack, /PRE-CHECK/);
  const body = read(SEED).slice(read(SEED).indexOf("-- ==== PART 1 of 6"));
  assert.ok(pack.includes(body.trim()), "the seed is in the pack verbatim");
  for (let i = 1; i <= 6; i++) assert.ok(fs.existsSync(path.join(root, "docs/orchestrator/dev-apply-pack-pitch/part-" + i + ".sql")), "part " + i);
  assert.ok(fs.existsSync(path.join(root, "docs/orchestrator/dev-apply-pack-pitch.md")), "the plain-words page exists");
  for (let i = 1; i <= 6; i++) assert.ok(fs.statSync(path.join(root, "docs/orchestrator/dev-apply-pack-pitch/part-" + i + ".sql")).size < 200000, "a part is small enough for one tool call");
});

test("tests/sql/build_chain_full.sh lists only migrations that exist, in the order CLAUDE.md gives, and run.sh runs the pitch test", () => {
  const chain = read("tests/sql/build_chain_full.sh");
  const list = (chain.match(/for m in ([\s\S]*?); do/) || [])[1];
  assert.ok(list, "migration list not found");
  const names = list.replace(/\\\n/g, " ").split(/\s+/).filter(Boolean);
  assert.ok(names.length >= 55, "the whole chain");
  for (const n of names) assert.ok(fs.existsSync(path.join(root, "db", "migration_" + n + ".sql")), "missing db/migration_" + n + ".sql");
  assert.strictEqual(names[names.length - 1], "b14_fix");
  assert.match(read("tests/sql/run.sh"), /bash tests\/sql\/dev_seed_pitch_test\.sh/);
});

test("the pitch docs exist and carry no secret, no real contact and no LIVE project id", () => {
  for (const f of ["docs/pitch/DEMO-SCRIPT.md", "docs/pitch/ONE-PAGER.md", "docs/orchestrator/dev-apply-pack-pitch.md"]) {
    assert.ok(fs.existsSync(path.join(root, f)), f);
    const t = read(f);
    assert.doesNotMatch(t, /rnjvswkejbrhbaytutai/, f + " names the live project");
    assert.doesNotMatch(t, /sk_(live|test)_|eyJ[A-Za-z0-9]{20,}|service_role\s*[:=]/, f + " looks like it holds a secret");
  }
});
