"use strict";
// WhatsApp, server side: api/_whatsapp-lib.js (encryption, allow-list, signature), api/_whatsapp-run.js (drain), api/_whatsapp-api.js (staff actions, Meta's webhook, the job)
// and api/email-cron.js riding the job, with Supabase and Meta's Graph API replaced by an in-memory fake (no network, no real keys, no real message). Run: node --test tests/*.test.js
process.env.SUPABASE_URL = "https://fake.supabase.test"; process.env.SUPABASE_SERVICE_ROLE_KEY = "service_fake_key_for_tests";
const test = require("node:test"), assert = require("node:assert"), crypto = require("crypto"), { Readable } = require("stream");
const A = require("../api/_whatsapp-lib.js"), R = require("../api/_whatsapp-run.js"), H = require("../api/_whatsapp-api.js"), route = require("../api/whatsapp.js"), emailCron = require("../api/email-cron.js");

const KEY = crypto.randomBytes(32).toString("base64"), CRON = "cron-secret-0123456789abcdef";
const ORG = "11111111-1111-1111-1111-111111111111", ORG2 = "22222222-2222-2222-2222-222222222222", HOOK = "0123456789abcdef0123456789abcdef";
const TOKEN = "EAAFAKETOKENFORTESTSONLY0123456789abcd", APPSECRET = "app-secret-FAKE-0123456789abcdef", VERIFY = "verify-FAKE-0123456789abcd";
let calls, claims, owner, rpcFail, graph, secrets, templatePlan, activeOrgs, testMode, plan, hookRow;
function reset() {
  calls = []; claims = []; owner = true; rpcFail = {}; testMode = false; plan = { lessons: 0, overdue: 0 }; activeOrgs = [{ org_id: ORG }];
  secrets = {}; hookRow = { org_id: ORG, phone_number_id: "100000000000001" };
  templatePlan = [{ kind: "invoice", name: "td_invoice_issued", language: "en", enabled: true, status: "unchecked", checked_at: null }, { kind: "test", name: "td_test_message", language: "en", enabled: false, status: "unchecked", checked_at: null }];
  graph = (url, opt) => url.indexOf("/message_templates") > 0 ? { status: 200, body: { data: [{ name: "td_invoice_issued", language: "en", status: "APPROVED" }, { name: "td_test_message", language: "en", status: "PENDING" }] } }
    : { status: 200, body: { messages: [{ id: "wamid.G" + calls.length }] } };
  process.env.WHATSAPP_SECRET_KEY = KEY; process.env.CRON_SECRET = CRON; delete process.env.VERCEL_ENV; delete process.env.WHATSAPP_TEST_ALLOW; delete process.env.WHATSAPP_PROVIDER; delete process.env.WHATSAPP_SECRET_KEY_PREV;
  secrets[ORG + ":access_token"] = Object.assign({}, A.seal(TOKEN, ORG, "access_token"));
  secrets[ORG + ":app_secret"] = Object.assign({}, A.seal(APPSECRET, ORG, "app_secret"));
  secrets[ORG + ":verify_token"] = Object.assign({}, A.seal(VERIFY, ORG, "verify_token"));
}
const item = (n, over) => Object.assign({ queue_id: "00000000-0000-0000-0000-00000000000" + n, org_id: ORG, kind: "invoice", attempt: 1, to: "659123456" + n, phone_number_id: "100000000000001", test_mode: false,
  template: { name: "td_invoice_issued", language: "en" }, var_order: ["name", "centre", "number", "amount", "due_date", "link"],
  fields: { name: "Mrs Tan", centre: "Alpha Tuition", number: "INV-" + n, amount_cents: 10000, due_date: "2026-12-07", days_overdue: 0, token: "aaaaaaaa-bbbb-cccc-dddd-00000000000" + n } }, over || {});
const json = (code, obj) => ({ ok: code < 400, status: code, json: async () => obj, text: async () => (obj == null ? "" : JSON.stringify(obj)) });
global.fetch = async (url, opt) => {
  opt = opt || {}; const u = String(url), body = opt.body ? JSON.parse(opt.body) : null;
  calls.push({ m: opt.method || "GET", u, body, headers: opt.headers || {} });
  if (u.endsWith("/auth/v1/user")) return opt.headers.Authorization === "Bearer good" ? json(200, { id: "user-1" }) : json(401, {});
  if (u.indexOf("https://graph.facebook.com/") === 0) { const g = graph(u, opt, body); return json(g.status, g.body); }
  if (u.indexOf("/rest/v1/organisations?") > 0) return json(200, [{ trading_name: "Alpha Tuition" }]);
  const m = /\/rest\/v1\/rpc\/([a-z_0-9]+)$/.exec(u);
  if (m) {
    const name = m[1], asCaller = opt.headers.Authorization === "Bearer good";
    if (rpcFail[name]) return json(rpcFail[name], { code: "x" });
    if (name === "wa_status") return asCaller ? json(200, { enabled: true, queued: 2 }) : json(403, {});
    if (name === "wa_connect_gate") return asCaller && owner ? json(200, true) : json(403, {});
    if (name === "wa_plan") return json(200, plan);
    if (name === "wa_claim") return json(200, claims.length ? claims.shift() : []);
    if (name === "wa_complete") return json(200, true);
    if (name === "wa_secret_read") return json(200, secrets[body.p_org + ":" + body.p_kind] ? { cipher: secrets[body.p_org + ":" + body.p_kind].cipher, key_id: secrets[body.p_org + ":" + body.p_kind].key_id } : null);
    if (name === "wa_secret_save") { secrets[body.p_org + ":" + body.p_kind] = { cipher: body.p_cipher, key_id: body.p_key_id }; return json(200, { ok: true, ends: body.p_last4 ? "..." + body.p_last4 : "" }); }
    if (name === "wa_secret_remove") { delete secrets[body.p_org + ":" + body.p_kind]; return json(200, { ok: true, removed: 1 }); }
    if (name === "wa_conn_for_org") return json(200, body.p_org === ORG || body.p_org === ORG2 ? { phone_number_id: "100000000000001", business_account_id: "200000000000002" } : null);
    if (name === "wa_template_plan") return json(200, templatePlan);
    if (name === "wa_template_upsert") return json(200, true);
    if (name === "wa_test_mode") return json(200, testMode);
    if (name === "wa_note_test") return json(200, true);
    if (name === "wa_conn_lookup") return json(200, body.p_hook_key === HOOK ? hookRow : null);
    if (name === "wa_mark_delivery") return json(200, true);
    if (name === "wa_optout") return json(200, 1);
    if (name === "wa_active_orgs") return json(200, activeOrgs);
    throw new Error("unexpected rpc " + name);
  }
  throw new Error("unexpected fetch " + u);
};
const noSleep = async () => {};
const rpcs = (name) => calls.filter((c) => c.u.endsWith("/rpc/" + name));
const graphCalls = () => calls.filter((c) => c.u.indexOf("https://graph.facebook.com/") === 0);
const sends = () => graphCalls().filter((c) => c.m === "POST");
const completes = () => rpcs("wa_complete").map((c) => c.body);
function res() { const r = { headers: {}, setHeader(k, v) { r.headers[k] = v; }, end(b) { r.raw = b || ""; try { r.body = b ? JSON.parse(b) : null; } catch (e) { r.body = null; } } }; return r; }
function call(handler, method, body, headers, url) {
  const raw = typeof body === "string" ? body : JSON.stringify(body || {});
  const req = Readable.from([Buffer.from(raw)]); req.method = method; req.url = url || "/api/whatsapp?a=send";
  req.headers = Object.assign({ authorization: "Bearer good", host: "tutordeck.vercel.app" }, headers || {}); const r = res(); return handler(req, r).then(() => r);
}
function captureLogs(fn) {
  const out = [], l = console.log, e = console.error; console.log = (...a) => out.push(a.join(" ")); console.error = (...a) => out.push(a.join(" "));
  return fn().then((r) => { console.log = l; console.error = e; return { r, out: out.join("\n") }; }, (x) => { console.log = l; console.error = e; throw x; });
}
const staff = (action, body, headers) => call(route, "POST", Object.assign({ org_id: ORG }, body || {}), headers, "/api/whatsapp?a=" + action);
const sign = (raw, secret) => "sha256=" + crypto.createHmac("sha256", secret || APPSECRET).update(raw).digest("hex");

// ---------------------------------------------------------------- encryption
test("secrets: sealed with AES-256-GCM, opened only for the same centre and kind, tamper-proof, and the ciphertext shows nothing", () => {
  reset();
  const s = A.seal(TOKEN, ORG, "access_token");
  assert.match(s.cipher, /^v1\.[A-Za-z0-9_-]{16}\.[A-Za-z0-9_-]+$/); assert.ok(s.cipher.length >= 20 && s.cipher.length <= 4000, "fits the database's length check");
  assert.ok(!s.cipher.includes(TOKEN) && !s.cipher.includes(TOKEN.slice(0, 8)) && !Buffer.from(s.cipher.split(".")[2].replace(/-/g, "+").replace(/_/g, "/"), "base64").includes(TOKEN.slice(0, 8)), "no plaintext in it");
  assert.strictEqual(s.key_id, "k1"); assert.strictEqual(s.last4, TOKEN.slice(-4)); assert.match(s.last4, /^[A-Za-z0-9_.-]{0,4}$/, "the database accepts this tail");
  assert.strictEqual(A.open(s.cipher, s.key_id, ORG, "access_token"), TOKEN);
  assert.throws(() => A.open(s.cipher, s.key_id, ORG2, "access_token"), /bad_cipher/, "another centre can't open it");
  assert.throws(() => A.open(s.cipher, s.key_id, ORG, "app_secret"), /bad_cipher/, "nor as another kind");
  const parts = s.cipher.split("."); const flipped = parts[0] + "." + parts[1] + "." + (parts[2][0] === "A" ? "B" : "A") + parts[2].slice(1);
  assert.throws(() => A.open(flipped, s.key_id, ORG, "access_token"), /bad_cipher/, "a changed byte is caught");
  assert.throws(() => A.open("garbage", "k1", ORG, "access_token"), /bad_cipher/); assert.throws(() => A.open(s.cipher, "k9", ORG, "access_token"), /no_key/);
  assert.notStrictEqual(A.seal(TOKEN, ORG, "access_token").cipher, s.cipher, "a fresh nonce every time");
  assert.strictEqual(A.last4("abc def!"), "def", "only characters the database accepts"); assert.strictEqual(A.last4(""), "");
});
test("secrets: no key = nothing can be sealed; a bad key is not a key; rotation keeps the old key readable", () => {
  reset();
  delete process.env.WHATSAPP_SECRET_KEY; assert.strictEqual(A.keyConfigured(), false); assert.throws(() => A.seal("x".repeat(20), ORG, "access_token"), /no_key/);
  process.env.WHATSAPP_SECRET_KEY = Buffer.alloc(16).toString("base64"); assert.strictEqual(A.keyConfigured(), false, "16 bytes is not a key");
  process.env.WHATSAPP_SECRET_KEY = "not base64 at all!!"; assert.strictEqual(A.keyConfigured(), false);
  const oldKey = crypto.randomBytes(32).toString("base64"), newKey = crypto.randomBytes(32).toString("base64");
  process.env.WHATSAPP_SECRET_KEY = oldKey; const old = A.seal(TOKEN, ORG, "access_token");
  process.env.WHATSAPP_SECRET_KEY = newKey; process.env.WHATSAPP_SECRET_KEY_ID = "k2"; process.env.WHATSAPP_SECRET_KEY_PREV = oldKey; process.env.WHATSAPP_SECRET_KEY_PREV_ID = "k1";
  assert.strictEqual(A.open(old.cipher, "k1", ORG, "access_token"), TOKEN, "old secrets open with the previous key");
  assert.strictEqual(A.seal(TOKEN, ORG, "access_token").key_id, "k2", "new ones use the new key");
  delete process.env.WHATSAPP_SECRET_KEY_ID; delete process.env.WHATSAPP_SECRET_KEY_PREV; delete process.env.WHATSAPP_SECRET_KEY_PREV_ID;
});
test("a non-production deploy only messages numbers on its allow-list; production messages any consented number", () => {
  reset();
  assert.strictEqual(A.numberAllowed("6591234567", {}), false); assert.strictEqual(A.numberAllowed("6591234567", { VERCEL_ENV: "preview" }), false);
  assert.strictEqual(A.numberAllowed("6591234567", { VERCEL_ENV: "production" }), true);
  const env = { VERCEL_ENV: "preview", WHATSAPP_TEST_ALLOW: "+65 9123 4567, 6580000001" };
  assert.ok(A.numberAllowed("6591234567", env) && A.numberAllowed("6580000001", env) && !A.numberAllowed("6580000002", env) && !A.numberAllowed("", env) && !A.numberAllowed(null, env));
  assert.ok(A.forcedFake({ WHATSAPP_PROVIDER: "fake" }) && A.forcedFake({ WHATSAPP_PROVIDER: "FAKE" }) && !A.forcedFake({}) && !A.forcedFake({ WHATSAPP_PROVIDER: "meta" }));
});
test("the webhook signature: the right secret passes, a wrong secret, a changed body or no header fails", () => {
  const raw = Buffer.from('{"entry":[]}');
  assert.ok(A.verifySignature(raw, sign(raw), APPSECRET)); assert.ok(!A.verifySignature(raw, sign(raw, "other-secret"), APPSECRET)); assert.ok(!A.verifySignature(Buffer.from('{"entry":[1]}'), sign(raw), APPSECRET));
  assert.ok(!A.verifySignature(raw, "", APPSECRET) && !A.verifySignature(raw, null, APPSECRET) && !A.verifySignature(raw, "sha256=zz", APPSECRET) && !A.verifySignature(raw, sign(raw), "") && !A.verifySignature(raw, sign(raw).replace("sha256=", "sha1="), APPSECRET));
  assert.ok(A.sameText("abc", "abc") && !A.sameText("abc", "abd") && !A.sameText("abc", "abcd"));
});
test("the fake provider answers like Meta and sends nothing", () => { const a = A.fakeSend(), b = A.fakeSend(); assert.strictEqual(a.status, 200); assert.ok(a.json.messages[0].id.startsWith("fake.") && a.json.messages[0].id !== b.json.messages[0].id); });

// ---------------------------------------------------------------- the drain
const prod = { VERCEL_ENV: "production" };
test("drain: a claimed message goes to Meta as a template message with THAT centre's token and phone number id, and is reported sent with Meta's id", async () => {
  reset(); claims = [[item(1)]];
  const out = await R.drain({ origin: "https://www.tutordeck.com.sg", env: Object.assign({}, process.env, prod), sleep: noSleep });
  assert.strictEqual(out.sent, 1); assert.strictEqual(sends().length, 1);
  const g = sends()[0];
  assert.strictEqual(g.u, "https://graph.facebook.com/v23.0/100000000000001/messages"); assert.strictEqual(g.headers.Authorization, "Bearer " + TOKEN);
  assert.strictEqual(g.body.type, "template"); assert.strictEqual(g.body.to, "6591234561"); assert.strictEqual(g.body.template.name, "td_invoice_issued");
  assert.strictEqual(g.body.template.components[0].parameters[5].text, "https://www.tutordeck.com.sg/pay?t=aaaaaaaa-bbbb-cccc-dddd-000000000001");
  assert.deepStrictEqual(completes()[0], { p_queue: "00000000-0000-0000-0000-000000000001", p_outcome: "sent", p_detail: null, p_message_id: "wamid.G" + (calls.indexOf(g) + 1), p_to: "6591234561", p_delay_minutes: null });
});
test("drain: a preview or local deploy never messages a real number (only the allow-list); production does", async () => {
  reset(); claims = [[item(1), item(2)]];
  let out = await R.drain({ env: { VERCEL_ENV: "preview", WHATSAPP_TEST_ALLOW: "6591234562", WHATSAPP_SECRET_KEY: KEY }, sleep: noSleep });
  assert.deepStrictEqual([out.blocked, out.sent], [1, 1]); assert.strictEqual(sends().length, 1); assert.strictEqual(sends()[0].body.to, "6591234562");
  assert.deepStrictEqual(completes().map((c) => c.p_outcome), ["blocked_preview", "sent"]);
  reset(); claims = [[item(1)]]; out = await R.drain({ env: { WHATSAPP_SECRET_KEY: KEY }, sleep: noSleep });
  assert.strictEqual(out.blocked, 1); assert.strictEqual(sends().length, 0, "no allow-list, no send, and no Graph call at all");
});
test("drain: test mode (a centre's setting) and WHATSAPP_PROVIDER=fake use the fake provider: nothing reaches Meta, the log says test_sent", async () => {
  reset(); claims = [[item(1, { test_mode: true }), item(2)]];
  let out = await R.drain({ env: Object.assign({}, process.env, prod), sleep: noSleep });
  assert.deepStrictEqual([out.test, out.sent], [1, 1]); assert.strictEqual(sends().length, 1, "only the non-test message reached Graph");
  assert.deepStrictEqual(completes().map((c) => c.p_outcome), ["test_sent", "sent"]); assert.ok(completes()[0].p_message_id.startsWith("fake."));
  reset(); claims = [[item(1), item(2)]]; out = await R.drain({ env: { VERCEL_ENV: "production", WHATSAPP_PROVIDER: "fake" }, sleep: noSleep });
  assert.strictEqual(out.test, 2); assert.strictEqual(graphCalls().length, 0); assert.strictEqual(rpcs("wa_secret_read").length, 0, "the token isn't even read");
});
test("drain: every Meta answer is classified: retry with the right delay, failed, not on WhatsApp", async () => {
  const answers = [[{ status: 500, body: {} }, "retry", "http_500"], [{ status: 400, body: { error: { code: 130429 } } }, "retry", "rate_limit"], [{ status: 400, body: { error: { code: 131026 } } }, "invalid", "not_on_whatsapp"],
    [{ status: 400, body: { error: { code: 132001 } } }, "failed", "template_missing"], [{ status: 400, body: { error: { code: 131049 } } }, "failed", "meta_declined"]];
  for (const [ans, outcome, detail] of answers) {
    reset(); claims = [[item(1)]]; graph = () => ans;
    await R.drain({ env: Object.assign({}, process.env, prod), sleep: noSleep });
    const c = completes()[0]; assert.strictEqual(c.p_outcome, outcome, detail); assert.strictEqual(c.p_detail, detail);
  }
  reset(); claims = [[item(1)]]; graph = () => { throw new Error("network down"); };
  const gf = global.fetch; global.fetch = async (u, o) => { if (String(u).indexOf("graph.facebook.com") > 0) throw new Error("network down"); return gf(u, o); };
  await R.drain({ env: Object.assign({}, process.env, prod), sleep: noSleep }); global.fetch = gf;
  assert.deepStrictEqual([completes()[0].p_outcome, completes()[0].p_detail], ["retry", "network"]);
});
test("drain: Meta refusing one centre's token stops THAT centre (its other messages go back for two hours); another centre carries on", async () => {
  reset(); secrets[ORG2 + ":access_token"] = A.seal("EAAOTHERCENTRETOKEN0123456789abcdef", ORG2, "access_token");
  claims = [[item(1), item(2), item(3, { org_id: ORG2 })]];
  graph = (u, o, b) => (o.headers.Authorization === "Bearer " + TOKEN ? { status: 401, body: { error: { code: 190 } } } : { status: 200, body: { messages: [{ id: "wamid.OK" }] } });
  const out = await R.drain({ env: Object.assign({}, process.env, prod), sleep: noSleep });
  assert.deepStrictEqual([out.retried, out.sent, out.stopped], [2, 1, "meta_fatal"]); assert.strictEqual(sends().length, 2, "the second ORG message never reached Meta");
  assert.deepStrictEqual(completes().map((c) => [c.p_outcome, c.p_delay_minutes]), [["retry", 120], ["retry", 120], ["sent", null]]);
});
test("drain: no token saved (or it can't be opened) → retry in two hours, nothing sent, nothing marked bad", async () => {
  reset(); delete secrets[ORG + ":access_token"]; claims = [[item(1)]];
  let out = await R.drain({ env: Object.assign({}, process.env, prod), sleep: noSleep }); assert.deepStrictEqual([out.retried, out.stopped], [1, "no_token"]); assert.strictEqual(sends().length, 0); assert.strictEqual(completes()[0].p_delay_minutes, 120);
  reset(); secrets[ORG + ":access_token"] = A.seal(TOKEN, ORG2, "access_token"); claims = [[item(1)]];     // a ciphertext made for another centre
  out = await R.drain({ env: Object.assign({}, process.env, prod), sleep: noSleep }); assert.strictEqual(out.retried, 1); assert.strictEqual(sends().length, 0);
  reset(); delete process.env.WHATSAPP_SECRET_KEY; claims = [[item(1)]];
  out = await R.drain({ env: Object.assign({}, process.env, prod), sleep: noSleep }); assert.strictEqual(out.retried, 1, "a deploy without the key can't open tokens"); assert.strictEqual(sends().length, 0);
});
test("drain: respects max and the time budget; claims in small batches", async () => {
  reset(); claims = [[item(1), item(2), item(3)], [item(4), item(5)], [item(6)]];
  const out = await R.drain({ env: Object.assign({}, process.env, prod), sleep: noSleep, max: 3 }); assert.strictEqual(out.claimed, 3);
  assert.ok(rpcs("wa_claim").every((c) => c.body.p_max <= R.BATCH && c.body.p_max >= 1));
  reset(); const t = await R.drain({ env: Object.assign({}, process.env, prod), sleep: noSleep, budgetMs: -1 }); assert.strictEqual(t.claimed, 0);
});
test("drain: nothing it logs holds a token, a number, a link or a message", async () => {
  reset(); claims = [[item(1), item(2)]]; graph = () => ({ status: 400, body: { error: { code: 131026 } } });
  const { out } = await captureLogs(() => R.drain({ env: Object.assign({}, process.env, prod), sleep: noSleep }));
  for (const bad of [TOKEN, "6591234561", "aaaaaaaa", "Mrs Tan", "Bearer"]) assert.ok(!out.includes(bad), "log has " + bad);
});

// ---------------------------------------------------------------- staff actions
test("secret: the OWNER's token is encrypted before it reaches the database, and is never returned", async () => {
  reset(); secrets = {};
  const { r, out } = await captureLogs(() => staff("secret", { kind: "access_token", value: TOKEN }));
  assert.strictEqual(r.statusCode === undefined ? 200 : r.statusCode, 200); assert.deepStrictEqual(r.body, { ok: true, kind: "access_token", saved: true, ends: "..." + TOKEN.slice(-4) });
  const save = rpcs("wa_secret_save")[0].body;
  assert.strictEqual(save.p_actor, "user-1"); assert.strictEqual(save.p_kind, "access_token"); assert.ok(!JSON.stringify(save).includes(TOKEN) && !JSON.stringify(save).includes(TOKEN.slice(0, 10)), "the database never receives the token");
  assert.strictEqual(A.open(save.p_cipher, save.p_key_id, ORG, "access_token"), TOKEN);
  assert.ok(!r.raw.includes(TOKEN) && !out.includes(TOKEN) && !out.includes(save.p_cipher), "not in the answer, not in the logs");
  assert.ok(rpcs("wa_connect_gate").length === 1 && calls.indexOf(rpcs("wa_connect_gate")[0]) < calls.indexOf(rpcs("wa_secret_save")[0]), "the owner gate runs first, as the caller");
});
test("secret: not the owner → refused and nothing is written; bad values, unknown kinds, signed out, no key", async () => {
  reset(); owner = false; secrets = {};
  let r = await staff("secret", { kind: "access_token", value: TOKEN }); assert.strictEqual(r.statusCode, 403); assert.strictEqual(r.body.error, "not_allowed"); assert.strictEqual(rpcs("wa_secret_save").length, 0);
  owner = true;
  for (const v of ["short", "has a space in the middle", "x".repeat(601), "", null, 12345678, { a: 1 }]) { r = await staff("secret", { kind: "access_token", value: v }); assert.strictEqual(r.statusCode, 400, JSON.stringify(v)); }
  r = await staff("secret", { kind: "master_key", value: TOKEN }); assert.strictEqual(r.statusCode, 400);
  r = await staff("secret", { kind: "access_token", value: TOKEN }, { authorization: "Bearer nobody" }); assert.strictEqual(r.statusCode, 401);
  r = await call(route, "POST", { org_id: "not-a-uuid", kind: "access_token", value: TOKEN }, null, "/api/whatsapp?a=secret"); assert.strictEqual(r.statusCode, 400);
  r = await call(route, "GET", {}, null, "/api/whatsapp?a=secret"); assert.strictEqual(r.statusCode, 405);
  delete process.env.WHATSAPP_SECRET_KEY; r = await staff("secret", { kind: "access_token", value: TOKEN }); assert.strictEqual(r.statusCode, 503); assert.strictEqual(rpcs("wa_secret_save").length, 0, "without the key nothing is stored in the clear");
});
test("secret_remove: the owner can; others can't", async () => {
  reset(); let r = await staff("secret_remove", { kind: "verify_token" }); assert.deepStrictEqual(r.body, { ok: true, kind: "verify_token", saved: false }); assert.strictEqual(rpcs("wa_secret_remove")[0].body.p_actor, "user-1");
  reset(); owner = false; r = await staff("secret_remove", { kind: "verify_token" }); assert.strictEqual(r.statusCode, 403); assert.strictEqual(rpcs("wa_secret_remove").length, 0);
});
test("send: plans, sends what is due for this centre, and answers with counts and the queue", async () => {
  reset(); claims = [[item(1)]]; process.env.VERCEL_ENV = "production";
  const { r, out } = await captureLogs(() => staff("send")); delete process.env.VERCEL_ENV;
  assert.strictEqual(r.body.ok, true); assert.strictEqual(r.body.sent, 1); assert.deepStrictEqual(r.body.queue, { enabled: true, queued: 2 });
  assert.strictEqual(rpcs("wa_plan")[0].body.p_org, ORG); assert.strictEqual(rpcs("wa_claim")[0].body.p_org, ORG, "only this centre's messages");
  assert.ok(!out.includes("6591234561") && !out.includes(TOKEN), "counts and ids only");
});
test("send: a caller without access gets 'not found' and nothing is sent; unknown actions", async () => {
  reset(); claims = [[item(1)]];
  let r = await staff("send", {}, { authorization: "Bearer nobody" }); assert.strictEqual(r.statusCode, 401); assert.strictEqual(rpcs("wa_claim").length, 0);
  const gf = global.fetch; global.fetch = async (u, o) => (String(u).endsWith("/rpc/wa_status") ? json(400, {}) : gf(u, o));
  r = await staff("send"); global.fetch = gf; assert.strictEqual(r.statusCode, 404); assert.strictEqual(rpcs("wa_claim").length, 0);
  r = await call(route, "POST", { org_id: ORG }, null, "/api/whatsapp?a=nope"); assert.strictEqual(r.statusCode, 404);
  r = await call(route, "GET", {}, null, "/api/whatsapp"); assert.strictEqual(r.statusCode, 404);
});
test("templates: Meta's answer is written to the database for every message type that is switched on (and the test message)", async () => {
  reset();
  const r = await staff("templates");
  assert.strictEqual(r.body.ok, true); assert.deepStrictEqual(r.body.statuses, { invoice: { status: "approved", detail: null }, test: { status: "pending", detail: null } });
  assert.deepStrictEqual(rpcs("wa_template_upsert").map((c) => [c.body.p_kind, c.body.p_meta_name, c.body.p_language, c.body.p_status]), [["invoice", "td_invoice_issued", "en", "approved"], ["test", "td_test_message", "en", "pending"]]);
  const g = graphCalls()[0]; assert.strictEqual(g.m, "GET"); assert.match(g.u, /\/200000000000002\/message_templates\?.*name=td_invoice_issued/); assert.strictEqual(g.headers.Authorization, "Bearer " + TOKEN);
});
test("templates: in test mode nothing is asked of Meta and the answer says so (B13)", async () => {
  reset(); testMode = true;
  const r = await staff("templates");
  assert.strictEqual(r.body.ok, true); assert.strictEqual(r.body.test_mode, true); assert.deepStrictEqual(r.body.statuses, {});
  assert.strictEqual(graphCalls().length, 0, "no call to Meta in test mode"); assert.strictEqual(rpcs("wa_template_upsert").length, 0);
  testMode = false;
});
test("templates: a rejected template says why; a template not in the account is 'missing'; a refused token leaves it unchecked; no token = a clear error", async () => {
  reset(); graph = () => ({ status: 200, body: { data: [{ name: "td_invoice_issued", language: "en", status: "REJECTED", rejected_reason: "INCORRECT_CATEGORY" }] } });
  let r = await staff("templates"); assert.deepStrictEqual(r.body.statuses.invoice, { status: "rejected", detail: "incorrect category" }); assert.strictEqual(r.body.statuses.test.status, "missing");
  reset(); graph = () => ({ status: 200, body: { data: [{ name: "td_invoice_issued", language: "en_GB", status: "APPROVED" }] } });
  r = await staff("templates"); assert.deepStrictEqual(r.body.statuses.invoice, { status: "missing", detail: "language" });
  reset(); graph = () => ({ status: 401, body: { error: { code: 190 } } }); r = await staff("templates");
  assert.deepStrictEqual(r.body.statuses.invoice, { status: "unchecked", detail: "token_invalid" }); assert.strictEqual(rpcs("wa_template_upsert").length, 0, "an unreachable Meta doesn't overwrite what we knew");
  reset(); delete secrets[ORG + ":access_token"]; r = await staff("templates"); assert.deepStrictEqual(r.body, { ok: false, error: "no_token" });
});
test("test message: the owner's own number gets the test template; the number is never kept or logged; the answer is in plain words", async () => {
  reset(); process.env.VERCEL_ENV = "production";
  const { r, out } = await captureLogs(() => staff("test", { to: "+65 9123 4567" })); delete process.env.VERCEL_ENV;
  assert.strictEqual(r.body.ok, true); assert.strictEqual(r.body.outcome, "sent"); assert.match(r.body.words, /Check your phone/);
  const g = sends()[0]; assert.strictEqual(g.body.to, "6591234567"); assert.strictEqual(g.body.template.name, "td_test_message"); assert.deepStrictEqual(g.body.template.components[0].parameters, [{ type: "text", text: "Alpha Tuition" }]);
  const note = rpcs("wa_note_test")[0].body; assert.strictEqual(note.p_outcome, "sent"); assert.strictEqual(note.p_actor, "user-1");
  assert.ok(!out.includes("9123") && !r.raw.includes("9123"), "no number in the logs or the answer");
});
test("test message: Meta's trouble comes back in words (not approved yet, token expired, number not allowed)", async () => {
  process.env.VERCEL_ENV = "production";
  for (const [code, re] of [[132001, /create and submit it in Meta first/], [190, /not valid any more/], [131030, /allowed list/], [131042, /billing problem/]]) {
    reset(); process.env.VERCEL_ENV = "production"; graph = () => ({ status: 400, body: { error: { code } } });
    const r = await staff("test", { to: "+6591234567" }); assert.strictEqual(r.body.ok, false); assert.match(r.body.words, re, String(code)); assert.strictEqual(rpcs("wa_note_test")[0].body.p_outcome, "failed");
  }
  delete process.env.VERCEL_ENV;
});
test("test message: test mode and previews send nothing real; a bad number or a non-owner is refused", async () => {
  reset(); testMode = true; process.env.VERCEL_ENV = "production"; let r = await staff("test", { to: "+6591234567" });
  assert.strictEqual(r.body.outcome, "test_sent"); assert.match(r.body.words, /nothing was really sent/); assert.strictEqual(graphCalls().length, 0); delete process.env.VERCEL_ENV;
  reset(); r = await staff("test", { to: "+6591234567" }); assert.match(r.body.words, /only messages numbers on its allowed list/); assert.strictEqual(graphCalls().length, 0, "a preview never messages a real phone");
  reset(); process.env.WHATSAPP_TEST_ALLOW = "6591234567"; r = await staff("test", { to: "+6591234567" }); assert.strictEqual(sends().length, 1, "an allow-listed number may be tested from a preview"); delete process.env.WHATSAPP_TEST_ALLOW;
  reset(); r = await staff("test", { to: "hello" }); assert.strictEqual(r.statusCode, 400); assert.strictEqual(r.body.error, "bad_number");
  reset(); owner = false; r = await staff("test", { to: "+6591234567" }); assert.strictEqual(r.statusCode, 403); assert.strictEqual(graphCalls().length, 0);
});

// ---------------------------------------------------------------- Meta's webhook
const hookUrl = (extra) => "/api/whatsapp?a=webhook&c=" + HOOK + (extra || "");
test("webhook GET: Meta's handshake passes only with THAT centre's own verify token", async () => {
  reset();
  let r = await call(route, "GET", null, {}, hookUrl("&hub.mode=subscribe&hub.verify_token=" + VERIFY + "&hub.challenge=12345")); assert.strictEqual(r.raw, "12345"); assert.strictEqual(r.statusCode, 200);
  for (const u of [hookUrl("&hub.mode=subscribe&hub.verify_token=wrong&hub.challenge=1"), hookUrl("&hub.mode=subscribe&hub.challenge=1"), hookUrl("&hub.mode=unsubscribe&hub.verify_token=" + VERIFY + "&hub.challenge=1"),
    "/api/whatsapp?a=webhook&c=" + "f".repeat(32) + "&hub.mode=subscribe&hub.verify_token=" + VERIFY + "&hub.challenge=1", "/api/whatsapp?a=webhook&hub.mode=subscribe&hub.verify_token=" + VERIFY + "&hub.challenge=1",
    hookUrl("&hub.mode=subscribe&hub.verify_token=" + VERIFY + "&hub.challenge=%3Cscript%3E")]) { r = await call(route, "GET", null, {}, u); assert.strictEqual(r.statusCode, 403, u); assert.ok(!r.raw.includes("script")); }
  delete secrets[ORG + ":verify_token"]; r = await call(route, "GET", null, {}, hookUrl("&hub.mode=subscribe&hub.verify_token=" + VERIFY + "&hub.challenge=1")); assert.strictEqual(r.statusCode, 403, "no verify token saved: nobody can pass");
});
const event = (over) => JSON.stringify({ entry: [{ changes: [{ value: Object.assign({ metadata: { phone_number_id: "100000000000001" }, statuses: [{ id: "wamid.AAA111", status: "delivered" }, { id: "wamid.BBB222", status: "failed", errors: [{ code: 131026 }] }],
  messages: [{ from: "6591234567", type: "text", text: { body: "STOP" } }, { from: "6580000001", type: "text", text: { body: "see you at 4" } }] }, over || {}) }] }] });
test("webhook POST: a correctly signed report marks delivery and a STOP clears consent; nothing else changes anything", async () => {
  reset(); const raw = event();
  const { r, out } = await captureLogs(() => call(route, "POST", raw, { "x-hub-signature-256": sign(raw) }, hookUrl()));
  assert.strictEqual(r.statusCode, 200); assert.deepStrictEqual(r.body, { ok: true, delivery: 2, stopped: 1 });
  assert.deepStrictEqual(rpcs("wa_mark_delivery").map((c) => [c.body.p_org, c.body.p_message_id, c.body.p_status, c.body.p_code]), [[ORG, "wamid.AAA111", "delivered", null], [ORG, "wamid.BBB222", "failed", "131026"]]);
  assert.deepStrictEqual(rpcs("wa_optout").map((c) => c.body), [{ p_org: ORG, p_wa_id: "6591234567" }], "only the STOP, only that number, only this centre");
  assert.ok(!out.includes("6591234567"));
});
test("webhook POST: a wrong signature, a missing one, another centre's secret, or an unknown address changes nothing", async () => {
  reset(); const raw = event();
  for (const h of [{ "x-hub-signature-256": sign(raw, "someone-else") }, {}, { "x-hub-signature-256": sign(raw.replace("STOP", "stop")) }]) { const r = await call(route, "POST", raw, h, hookUrl()); assert.strictEqual(r.statusCode, 401); }
  const r2 = await call(route, "POST", raw, { "x-hub-signature-256": sign(raw) }, "/api/whatsapp?a=webhook&c=" + "e".repeat(32)); assert.strictEqual(r2.statusCode, 401);
  const r3 = await call(route, "POST", raw, { "x-hub-signature-256": sign(raw) }, "/api/whatsapp?a=webhook"); assert.strictEqual(r3.statusCode, 401);
  assert.strictEqual(rpcs("wa_mark_delivery").length + rpcs("wa_optout").length, 0);
  const bad = "{not json"; const r4 = await call(route, "POST", bad, { "x-hub-signature-256": sign(bad) }, hookUrl()); assert.strictEqual(r4.statusCode, 400);
  delete secrets[ORG + ":app_secret"]; const r5 = await call(route, "POST", raw, { "x-hub-signature-256": sign(raw) }, hookUrl()); assert.strictEqual(r5.statusCode, 401, "no app secret saved: nothing can be trusted");
});
test("webhook POST: a report for ANOTHER phone number id is ignored; only STOP words stop; the method matters", async () => {
  reset(); let raw = event({ metadata: { phone_number_id: "999999999999" } }); let r = await call(route, "POST", raw, { "x-hub-signature-256": sign(raw) }, hookUrl());
  assert.deepStrictEqual(r.body, { ok: true, delivery: 0, stopped: 0 });
  raw = JSON.stringify({ entry: [{ changes: [{ value: { metadata: { phone_number_id: "100000000000001" }, messages: [{ from: "6591234567", type: "text", text: { body: "please do not stop lessons" } }, { from: "6591234568", type: "image" }, { from: "6591234569", type: "button", button: { text: "Stop" } }] } }] }] });
  r = await call(route, "POST", raw, { "x-hub-signature-256": sign(raw) }, hookUrl()); assert.strictEqual(r.body.stopped, 1); assert.deepStrictEqual(rpcs("wa_optout").map((c) => c.body.p_wa_id), ["6591234569"]);
  r = await call(route, "DELETE", "", {}, hookUrl()); assert.strictEqual(r.statusCode, 405);
  reset(); delete process.env.WHATSAPP_SECRET_KEY; r = await call(route, "GET", null, {}, hookUrl("&hub.mode=subscribe&hub.verify_token=x&hub.challenge=1")); assert.strictEqual(r.statusCode, 503);
});

// ---------------------------------------------------------------- the job
const cronReq = (url, headers) => call(route, "GET", null, Object.assign({ authorization: "Bearer " + CRON }, headers || {}), url || "/api/whatsapp?a=cron");
test("job: only with the cron secret; a dry run counts and sends nothing", async () => {
  reset(); let r = await cronReq(null, { authorization: "Bearer wrong" }); assert.strictEqual(r.statusCode, 401); r = await cronReq(null, { authorization: "" }); assert.strictEqual(r.statusCode, 401);
  process.env.CRON_SECRET = "short"; r = await cronReq(); assert.strictEqual(r.statusCode, 503); process.env.CRON_SECRET = CRON;
  plan = { lessons: 2, overdue: 1 }; r = await cronReq("/api/whatsapp?a=cron&dry=1");
  assert.deepStrictEqual([r.body.dry, r.body.centres, r.body.lessons_planned, r.body.overdue_planned, r.body.send], [true, 1, 2, 1, null]); assert.strictEqual(rpcs("wa_claim").length, 0); assert.strictEqual(rpcs("wa_plan")[0].body.p_dry, true);
  assert.strictEqual(graphCalls().length, 0, "a dry run doesn't even ask Meta about templates");
});
test("job: plans each centre, refreshes template status for what is switched on, then sends within the caps", async () => {
  reset(); plan = { lessons: 3, overdue: 0 }; claims = [[item(1)]]; process.env.VERCEL_ENV = "production";
  const { r, out } = await captureLogs(() => cronReq()); delete process.env.VERCEL_ENV;
  assert.strictEqual(r.statusCode, 200); assert.deepStrictEqual([r.body.centres, r.body.lessons_planned, r.body.templates_checked, r.body.send.sent, r.body.failed_centres], [1, 3, 1, 1, 0]);
  assert.ok(calls.indexOf(rpcs("wa_plan")[0]) < calls.indexOf(rpcs("wa_template_upsert")[0]) && calls.indexOf(rpcs("wa_template_upsert")[0]) < calls.indexOf(rpcs("wa_claim")[0]), "plan, then templates, then send");
  assert.ok(!out.includes("6591234561") && !out.includes(TOKEN));
});
test("job: an approved template checked in the last day is not asked about again; one failing centre doesn't stop the others", async () => {
  reset(); templatePlan = [{ kind: "invoice", name: "td_invoice_issued", language: "en", enabled: true, status: "approved", checked_at: new Date().toISOString() }];
  await cronReq(); assert.strictEqual(graphCalls().length, 0, "fresh and approved: no call to Meta");
  reset(); templatePlan = [{ kind: "invoice", name: "td_invoice_issued", language: "en", enabled: true, status: "approved", checked_at: new Date(Date.now() - 30 * 3600 * 1000).toISOString() }];
  await cronReq(); assert.strictEqual(graphCalls().length, 1, "older than a day: asked again");
  reset(); activeOrgs = [{ org_id: ORG }, { org_id: ORG2 }]; const gf = global.fetch; let n = 0;
  global.fetch = async (u, o) => (String(u).endsWith("/rpc/wa_plan") && n++ === 0 ? json(500, {}) : gf(u, o));
  const r = await cronReq(); global.fetch = gf; assert.deepStrictEqual([r.body.centres, r.body.failed_centres], [2, 1]);
});
test("the email job also runs WhatsApp (Hobby has two crons): only when the key is set, and its trouble never fails the email job", async () => {
  reset(); process.env.BREVO_API_KEY = "xkeysib-FAKE";
  const gf = global.fetch;
  global.fetch = async (u, o) => { const s = String(u); const m = /\/rpc\/(email_[a-z_0-9]+)$/.exec(s); if (m) return json(200, m[1] === "email_active_orgs" ? [] : m[1] === "email_platform_sent_24h" ? 0 : m[1] === "email_claim" ? [] : 0); return gf(u, o); };
  let r = await call(emailCron, "GET", null, { authorization: "Bearer " + CRON }, "/api/email-cron"); assert.strictEqual(r.statusCode, 200); assert.ok(r.body.whatsapp && r.body.whatsapp.centres === 1, "WhatsApp ran after the emails");
  delete process.env.WHATSAPP_SECRET_KEY; r = await call(emailCron, "GET", null, { authorization: "Bearer " + CRON }, "/api/email-cron"); assert.strictEqual(r.statusCode, 200); assert.ok(!("whatsapp" in r.body), "no key, no WhatsApp run");
  process.env.WHATSAPP_SECRET_KEY = KEY; rpcFail.wa_active_orgs = 500; r = await call(emailCron, "GET", null, { authorization: "Bearer " + CRON }, "/api/email-cron");
  assert.strictEqual(r.statusCode, 200); assert.deepStrictEqual(r.body.whatsapp, { error: "job_failed" }); global.fetch = gf;
});
test("vercel.json: one WhatsApp function, rewrites for the three public addresses (plus the postal-code one), no third cron (Hobby allows two)", () => {
  const v = JSON.parse(require("fs").readFileSync(require("path").join(__dirname, "../vercel.json"), "utf8"));
  assert.strictEqual(v.crons.length, 2, "Hobby: two crons at most"); assert.ok(v.crons.every((c) => !/whatsapp/.test(c.path)), "the WhatsApp job rides the email cron");
  const rw = Object.fromEntries(v.rewrites.map((x) => [x.source, x.destination]));
  assert.deepStrictEqual(rw, { "/api/whatsapp-webhook": "/api/whatsapp?a=webhook", "/api/whatsapp-cron": "/api/whatsapp?a=cron", "/api/whatsapp-send": "/api/whatsapp?a=send", "/api/postal": "/api/gcal?a=postal",
    "/api/hitpay-webhook": "/api/gcal?a=hitpay&h=webhook", "/api/hitpay-link": "/api/gcal?a=hitpay&h=link", "/api/hitpay": "/api/gcal?a=hitpay" });   // PAY1 rides on api/gcal.js too
  assert.ok(v.functions["api/whatsapp.js"].maxDuration >= 30);
  const routes = require("fs").readdirSync(require("path").join(__dirname, "../api")).filter((f) => f.endsWith(".js") && f[0] !== "_");
  assert.ok(routes.length <= 12, "Vercel Hobby: at most 12 serverless functions (found " + routes.length + ")"); assert.ok(routes.includes("whatsapp.js") && !routes.some((f) => /^whatsapp-/.test(f)));
});
