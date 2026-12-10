"use strict";
// PAY1, server side: api/_hitpay-api.js (the family's link, HitPay's webhook, the owner's actions, the test-site simulation) and its wiring (api/gcal.js + vercel.json), with Supabase and
// HitPay replaced by an in-memory fake: no network, no real key, no real money. Run: node --test tests/*.test.js
process.env.SUPABASE_URL = "https://fake.supabase.test"; process.env.SUPABASE_SERVICE_ROLE_KEY = "service_fake_key_for_tests";
const test = require("node:test"), assert = require("node:assert"), crypto = require("crypto"), fs = require("fs"), path = require("path"), { Readable } = require("stream");
const P = require("../api/_hitpay-lib.js"), A = require("../api/_hitpay-api.js"), gcal = require("../api/gcal.js");
const ROOT = path.join(__dirname, "..");

const KEY = crypto.randomBytes(32).toString("base64");
const ORG = "11111111-1111-1111-1111-111111111111", INV = "33333333-3333-3333-3333-333333333333", TOKEN = "44444444-4444-4444-4444-444444444444", HOOK = "0123456789abcdef0123456789abcdef";
const APIKEY = "hp-sandbox-FAKEKEY-0123456789", SALT = "hp-salt-FAKE-0123456789abcdef";
let calls, db, gate, hitpay, fail, info, owner;
function reset(over) {
  calls = []; fail = {}; owner = true;
  db = { secrets: {}, reserved: null, finalised: null, failed: null, completes: [], notes: [], checks: [], envSet: null, removed: false };
  info = { org_id: ORG, invoice_id: INV, number: "INV-0042", balance_cents: 12345, household_id: "h1", available: true, reason: null, environment: "sandbox", methods: ["paynow_online"], centre_name: "Alpha Tuition", today: "2026-12-10" };
  hitpay = { create: { status: 201, body: { id: "hp-req-1", url: "https://securecheckout.sandbox.hit-pay.com/payment-request/@a/hp-req-1/checkout", status: "pending" } },
             get: { status: 200, body: { id: "hp-req-1", status: "completed", amount: "123.45", currency: "sgd", payments: [{ id: "hp-pay-1", status: "succeeded", amount: "123.45", currency: "sgd" }] } }, list: { status: 200, body: { data: [] } } };
  process.env.PAYMENTS_SECRET_KEY = KEY; delete process.env.VERCEL_ENV; delete process.env.HITPAY_PROVIDER; delete process.env.PAYMENTS_SECRET_KEY_PREV; delete process.env.HITPAY_API_BASE;
  Object.assign(process.env, over || {});
  const s1 = P.seal(APIKEY, ORG, "api_key"), s2 = P.seal(SALT, ORG, "webhook_salt");
  db.secrets[ORG + ":api_key"] = { cipher: s1.cipher, key_id: s1.key_id }; db.secrets[ORG + ":webhook_salt"] = { cipher: s2.cipher, key_id: s2.key_id };
  gate = { token: () => info, staff: () => info };
}
const json = (code, obj) => ({ ok: code < 400, status: code, json: async () => obj, text: async () => (obj == null ? "" : JSON.stringify(obj)) });
global.fetch = async (url, opt) => {
  opt = opt || {}; const u = String(url), body = opt.body && typeof opt.body === "string" && opt.body[0] === "{" ? JSON.parse(opt.body) : opt.body || null;
  calls.push({ m: opt.method || "GET", u, body, headers: opt.headers || {} });
  if (u.endsWith("/auth/v1/user")) return opt.headers.Authorization === "Bearer good" ? json(200, { id: "user-1" }) : json(401, {});
  if (u.indexOf("https://api.sandbox.hit-pay.com/") === 0 || u.indexOf("https://api.hit-pay.com/") === 0) {
    if (opt.headers["X-BUSINESS-API-KEY"] !== APIKEY) return json(401, {});
    if (u.endsWith("/v1/payment-requests") && opt.method === "POST") return json(hitpay.create.status, hitpay.create.body);
    if (u.indexOf("/v1/payment-requests?") > 0) return json(hitpay.list.status, hitpay.list.body);
    if (/\/v1\/payment-requests\/[^/]+$/.test(u)) return json(hitpay.get.status, hitpay.get.body);
  }
  const m = /\/rest\/v1\/rpc\/([a-z_0-9]+)$/.exec(u);
  if (m) {
    const name = m[1], asCaller = opt.headers.Authorization === "Bearer good", b = body || {};
    if (fail[name]) return json(fail[name], { code: "x" });
    if (name === "pay_token_gate") return json(200, b.p_token === TOKEN ? gate.token() : null);
    if (name === "pay_staff_link_gate") return asCaller && b.p_invoice === INV ? json(200, gate.staff()) : json(403, {});
    if (name === "pay_connect_gate") return asCaller && owner ? json(200, true) : json(403, {});
    if (name === "pay_connection_set") { db.envSet = b.p_environment; return json(200, { configured: true, environment: b.p_environment }); }
    if (name === "pay_connection_remove") { db.removed = true; return json(200, { ok: true }); }
    if (name === "pay_connection_get") return json(200, { configured: true, connected: true, environment: info.environment });
    if (name === "pay_note_check") { db.checks.push(b.p_result); return json(200, true); }
    if (name === "pay_request_reserve") { db.reserved = b; return json(200, db.reserve ? db.reserve : { id: "req-uuid-1", amount_cents: info.balance_cents, reuse: false }); }
    if (name === "pay_request_finalise") { db.finalised = b; return json(200, true); }
    if (name === "pay_request_fail") { db.failed = b; return json(200, true); }
    if (name === "pay_secret_read") return json(200, db.secrets[b.p_org + ":" + b.p_kind] || null);
    if (name === "pay_secret_save") { db.secrets[b.p_org + ":" + b.p_kind] = { cipher: b.p_cipher, key_id: b.p_key_id }; return json(200, { ok: true, ends: b.p_last4 ? "..." + b.p_last4 : "" }); }
    if (name === "pay_secret_remove") { delete db.secrets[b.p_org + ":" + b.p_kind]; return json(200, { ok: true }); }
    if (name === "pay_conn_lookup") return json(200, b.p_hook_key === HOOK ? { org_id: ORG, environment: info.environment } : null);
    if (name === "pay_event_note") { db.notes.push(b); return json(200, true); }
    if (name === "pay_gateway_complete") { db.completes.push(b); return json(200, db.completeOut || { ok: true, recorded: true, payment_id: "pay-1" }); }
    throw new Error("unexpected rpc " + name);
  }
  throw new Error("unexpected fetch " + u);
};
const rpcs = (name) => calls.filter((c) => c.u.endsWith("/rpc/" + name));
const hpCalls = () => calls.filter((c) => /api(\.sandbox)?\.hit-pay\.com/.test(c.u));
function res() { const r = { headers: {}, setHeader(k, v) { r.headers[k] = v; }, end(b) { r.raw = b || ""; try { r.body = b ? JSON.parse(b) : null; } catch (e) { r.body = null; } } }; return r; }
function call(handler, method, body, headers, url) {
  const raw = typeof body === "string" ? body : Buffer.isBuffer(body) ? body : JSON.stringify(body || {});
  const req = Readable.from([Buffer.from(raw)]); req.method = method; req.url = url;
  req.headers = Object.assign({ authorization: "Bearer good", host: "tutordeck.vercel.app" }, headers || {}); const r = res(); return handler(req, r).then(() => r);
}
function captureLogs(fn) {
  const out = [], l = console.log, e = console.error; console.log = (...a) => out.push(a.join(" ")); console.error = (...a) => out.push(a.join(" "));
  return fn().then((r) => { console.log = l; console.error = e; return { r, out: out.join("\n") }; }, (x) => { console.log = l; console.error = e; throw x; });
}
const route = (req, res) => gcal(req, res);          // the real wiring: api/gcal.js hands a=hitpay to the handlers
const link = (body, headers) => call(A.handle, "POST", body, headers, "/api/gcal?a=hitpay&h=link");
const owner_ = (action, body, headers) => call(A.handle, "POST", Object.assign({ org_id: ORG }, body || {}), headers, "/api/gcal?a=hitpay&h=" + action);
const event = (over) => Buffer.from(JSON.stringify(Object.assign({ id: "hp-req-1", status: "completed", amount: "123.45", currency: "SGD", reference_number: "req-uuid-1", payments: [{ id: "hp-pay-1", status: "succeeded", amount: "123.45", currency: "sgd" }] }, over || {})));
const hook = (raw, sig, key) => call(A.handle, "POST", raw, { "hitpay-signature": sig === undefined ? P.sign(raw, SALT) : sig, authorization: "" }, "/api/gcal?a=hitpay&h=webhook&c=" + (key || HOOK));

test("wiring: rides on api/gcal.js (Hobby's 12 functions), three public addresses, no new function, no third cron", () => {
  const v = JSON.parse(fs.readFileSync(path.join(ROOT, "vercel.json"), "utf8"));
  for (const [s, d] of [["/api/hitpay-webhook", "/api/gcal?a=hitpay&h=webhook"], ["/api/hitpay-link", "/api/gcal?a=hitpay&h=link"], ["/api/hitpay", "/api/gcal?a=hitpay"]]) assert.ok(v.rewrites.some((r) => r.source === s && r.destination === d), s);
  const fns = fs.readdirSync(path.join(ROOT, "api")).filter((f) => f.endsWith(".js") && !f.startsWith("_"));
  assert.ok(fns.length <= 12, "api/ has " + fns.length + " functions (Hobby allows 12): " + fns.join(", ")); assert.ok(!fns.some((f) => /^hitpay/.test(f)), "no separate hitpay function");
  assert.equal(v.crons.length, 2, "Hobby: two crons at most");
  const g = fs.readFileSync(path.join(ROOT, "api/gcal.js"), "utf8");
  assert.ok(g.indexOf('a === "hitpay"') > 0 && g.indexOf('a === "hitpay"') < g.indexOf("L.configured()"), "handled before the Google checks");
});

test("the route hands a=hitpay to the handlers and nothing else to them", async () => {
  reset();
  const r = await call(route, "POST", { token: TOKEN }, null, "/api/gcal?a=hitpay&h=link");
  assert.equal(r.status || r.body.ok, true); assert.equal(r.body.ok, true);
  const r2 = await call(A.handle, "POST", {}, null, "/api/gcal?a=hitpay&h=nonsense"); assert.equal(r2.body.error, "not_found");
});

test("link: a family's token makes ONE payment request for the invoice balance at the centre's own HitPay account", async () => {
  reset();
  const { r, out } = await captureLogs(() => link({ token: TOKEN }, { authorization: "" }));
  assert.equal(r.body.ok, true); assert.equal(r.body.url, "https://securecheckout.sandbox.hit-pay.com/payment-request/@a/hp-req-1/checkout"); assert.equal(r.body.amount_cents, 12345); assert.equal(r.body.reuse, false); assert.deepEqual(r.body.methods, ["paynow_online"]);
  const hp = hpCalls(); assert.equal(hp.length, 1); assert.equal(hp[0].u, "https://api.sandbox.hit-pay.com/v1/payment-requests"); assert.equal(hp[0].headers["X-BUSINESS-API-KEY"], APIKEY, "the centre's OWN key");
  const f = new URLSearchParams(hp[0].body); assert.equal(f.get("amount"), "123.45"); assert.equal(f.get("reference_number"), "req-uuid-1"); assert.equal(f.get("purpose"), "Invoice INV-0042 · Alpha Tuition"); assert.equal(f.get("redirect_url"), "https://tutordeck.vercel.app/pay?t=" + TOKEN);
  assert.deepEqual(db.reserved, { p_org: ORG, p_invoice: INV, p_by: null }); assert.equal(db.finalised.p_hitpay_request_id, "hp-req-1"); assert.equal(db.failed, null);
  assert.ok(!out.includes(APIKEY) && !out.includes(SALT) && !out.includes(TOKEN) && !/cipher/i.test(out), "no key, salt or token in the logs");
  assert.ok(!hp[0].body.includes("Kid") && !hp[0].body.includes("Mrs"), "no name goes to HitPay");
});
test("link: the amount is never taken from the browser", async () => {
  reset();
  await link({ token: TOKEN, amount_cents: 1, amount: 0.01 }, { authorization: "" });
  assert.equal(new URLSearchParams(hpCalls()[0].body).get("amount"), "123.45"); assert.ok(!("p_amount" in db.reserved) && !("p_amount_cents" in db.reserved));
});
test("link: a second tap reuses the open link (no second HitPay request)", async () => {
  reset(); db.reserve = { id: "req-uuid-1", amount_cents: 12345, reuse: true, checkout_url: "https://securecheckout.sandbox.hit-pay.com/x/checkout" };
  const r = await link({ token: TOKEN }, { authorization: "" });
  assert.equal(r.body.ok, true); assert.equal(r.body.reuse, true); assert.equal(r.body.url, "https://securecheckout.sandbox.hit-pay.com/x/checkout"); assert.equal(hpCalls().length, 0); assert.equal(db.finalised, null);
});
test("link: staff make one for an invoice they may read (the database decides, as the caller); a stranger gets 'not found'", async () => {
  reset();
  const ok = await link({ invoice_id: INV }); assert.equal(ok.body.ok, true); assert.deepEqual(db.reserved, { p_org: ORG, p_invoice: INV, p_by: "user-1" });
  assert.equal(new URLSearchParams(hpCalls()[0].body).has("redirect_url") && new URLSearchParams(hpCalls()[0].body).get("redirect_url"), false, "no redirect for staff (no family token)");
  const staffCall = rpcs("pay_staff_link_gate")[0]; assert.equal(staffCall.headers.Authorization, "Bearer good", "asked AS the caller, not with the service key");
  const out = await link({ invoice_id: INV }, { authorization: "Bearer stranger" }); assert.equal(out.body.error, "signed_out");
  reset(); const no = await link({ invoice_id: "55555555-5555-5555-5555-555555555555" }); assert.equal(no.body.error, "not_found"); assert.equal(hpCalls().length, 0);
  reset(); const bad = await link({ invoice_id: "not-a-uuid" }); assert.equal(bad.body.error, "not_found");
});
test("link: refusals are plain and nothing is sent to HitPay (paid, not connected, fees passed on, wrong token, no input)", async () => {
  for (const reason of ["paid", "not_connected", "not_enabled", "fees", "no_methods", "no_family", "not_issued"]) {
    reset(); info.available = false; info.reason = reason;
    const r = await link({ token: TOKEN }, { authorization: "" }); assert.equal(r.body.error, reason, reason); assert.equal(hpCalls().length, 0); assert.equal(db.reserved, null);
  }
  reset(); const wrong = await link({ token: "66666666-6666-6666-6666-666666666666" }, { authorization: "" }); assert.equal(wrong.body.error, "not_found");
  const junk = await link({ token: "x" }, { authorization: "" }); assert.equal(junk.body.error, "not_found");
  const none = await link({}, { authorization: "" }); assert.equal(none.body.error, "bad_value");
  const get = await call(A.handle, "GET", "", null, "/api/gcal?a=hitpay&h=link"); assert.equal(get.body.error, "method");
});
test("link: the environment must fit the site (a live centre on a test site and a sandbox centre on production are both refused; the forced fake provider works on test sites)", async () => {
  reset(); info.environment = "live";
  assert.equal((await link({ token: TOKEN }, { authorization: "" })).body.error, "environment"); assert.equal(hpCalls().length, 0); assert.equal(db.reserved, null);
  reset({ VERCEL_ENV: "production" }); info.environment = "sandbox";
  assert.equal((await link({ token: TOKEN }, { authorization: "" })).body.error, "environment");
  reset({ VERCEL_ENV: "production" }); info.environment = "fake";
  assert.equal((await link({ token: TOKEN }, { authorization: "" })).body.error, "environment", "the fake provider is never used in production");
  reset({ VERCEL_ENV: "production" }); info.environment = "live"; hitpay.create.body.url = "https://securecheckout.hit-pay.com/payment-request/@a/hp-req-1/checkout";
  const live = await link({ token: TOKEN }, { authorization: "" }); assert.equal(live.body.ok, true); assert.ok(hpCalls()[0].u.startsWith("https://api.hit-pay.com/"), "live address in production");
  reset({ HITPAY_PROVIDER: "fake" }); info.environment = "sandbox";
  const fake = await link({ token: TOKEN }, { authorization: "" }); assert.equal(fake.body.ok, true); assert.match(fake.body.url, /^https:\/\/fake\.hitpay\.test\/checkout\/fake_/); assert.equal(hpCalls().length, 0, "nothing leaves the server");
  reset(); info.environment = "fake";
  const f2 = await link({ token: TOKEN }, { authorization: "" }); assert.equal(f2.body.ok, true); assert.equal(hpCalls().length, 0); assert.match(db.finalised.p_hitpay_request_id, /^fake_/);
});
test("link: HitPay trouble closes the request and says so in words (down, refused, wrong key); the amount is never charged", async () => {
  for (const [status, err] of [[500, "provider_down"], [422, "provider_refused"], [401, "bad_key"]]) {
    reset(); hitpay.create = { status, body: {} };
    const r = await link({ token: TOKEN }, { authorization: "" }); assert.equal(r.body.error, err); assert.equal(db.failed.p_id, "req-uuid-1"); assert.equal(db.finalised, null);
  }
  reset(); db.secrets = {}; const nokey = await link({ token: TOKEN }, { authorization: "" }); assert.equal(nokey.body.error, "not_connected"); assert.ok(db.failed, "the reserved request is closed"); assert.equal(hpCalls().length, 0);
  reset(); fail.pay_request_reserve = 403; const paid = await link({ token: TOKEN }, { authorization: "" }); assert.equal(paid.body.error, "paid");
  reset(); fail.pay_request_reserve = 500; assert.equal((await link({ token: TOKEN }, { authorization: "" })).body.error, "send_failed");
  reset(); delete process.env.PAYMENTS_SECRET_KEY; assert.equal((await link({ token: TOKEN }, { authorization: "" })).body.error, "not_configured");
});

test("webhook: a correctly signed 'completed' is confirmed with HitPay itself, then recorded ONCE with HitPay's own amount and payment id", async () => {
  reset();
  const raw = event();
  const { r, out } = await captureLogs(() => hook(raw));
  assert.equal(r.body.ok, true); assert.equal(r.body.recorded, true);
  const hp = hpCalls(); assert.equal(hp.length, 1); assert.equal(hp[0].m, "GET"); assert.equal(hp[0].u, "https://api.sandbox.hit-pay.com/v1/payment-requests/hp-req-1"); assert.equal(hp[0].headers["X-BUSINESS-API-KEY"], APIKEY);
  assert.deepEqual(db.completes, [{ p_org: ORG, p_hitpay_request_id: "hp-req-1", p_hitpay_payment_id: "hp-pay-1", p_amount_cents: 12345, p_currency: "SGD", p_status: "completed" }]);
  assert.ok(!out.includes(APIKEY) && !out.includes(SALT) && !/cipher/i.test(out), "no key or salt in the logs");
});
test("webhook: HitPay's own answer wins over the payload (a signed call can't say a bigger or smaller amount)", async () => {
  reset(); hitpay.get.body.payments[0].amount = "1.00";
  await hook(event({ amount: "123.45", payments: [{ id: "forged", status: "succeeded", amount: "123.45" }] }));
  assert.equal(db.completes[0].p_amount_cents, 100); assert.equal(db.completes[0].p_hitpay_payment_id, "hp-pay-1");
});
test("webhook: not paid at HitPay after all → ignored, nothing recorded", async () => {
  reset(); hitpay.get.body.status = "pending"; hitpay.get.body.payments = [];
  const r = await hook(event()); assert.equal(r.body.ignored, true); assert.equal(db.completes.length, 0);
});
test("webhook: bad signatures are refused with 401 and never reach HitPay or the money function", async () => {
  reset();
  const raw = event();
  for (const sig of ["", "0".repeat(64), P.sign(raw, "another-salt"), P.sign(Buffer.from(raw + " "), SALT), "sha256=" + P.sign(raw, SALT), "nonsense"]) {
    const r = await hook(raw, sig); assert.equal(r.body.error, "signature", sig);
  }
  assert.equal(db.completes.length, 0); assert.equal(hpCalls().length, 0); assert.ok(db.notes.every((n) => n.p_kind === "bad_signature") && db.notes.length === 6, "each is noted (the database throttles)");
  const noSalt = (reset(), db.secrets = {}, await hook(event())); assert.equal(noSalt.body.error, "signature", "no salt saved: can't verify, so refused");
});
test("webhook: an unknown or malformed centre key looks exactly like a bad signature", async () => {
  reset();
  for (const k of ["ffffffffffffffffffffffffffffffff", "short", "../../x", "GGGGGGGGGGGGGGGGGGGGGGGG"]) { const r = await hook(event(), undefined, k); assert.equal(r.body.error, "signature", k); }
  assert.equal(db.completes.length, 0); assert.equal(db.notes.length, 0, "an unknown centre has nowhere to log to");
});
test("webhook: another centre's salt does not open this centre (each centre's webhook is verified with its OWN salt)", async () => {
  reset(); const raw = event();
  const other = "someone-elses-salt-0123456789"; const r = await hook(raw, P.sign(raw, other)); assert.equal(r.body.error, "signature"); assert.equal(db.completes.length, 0);
});
test("webhook: when HitPay can't be asked, answer 503 so HitPay retries (never record on trust, never lose the payment)", async () => {
  reset(); hitpay.get = { status: 500, body: {} };
  const r = await hook(event()); assert.equal(r.body.error, "confirm_failed"); assert.equal(db.completes.length, 0); assert.ok(db.notes.some((n) => n.p_kind === "refused"));
  reset(); hitpay.get = { status: 401, body: {} }; assert.equal((await hook(event())).body.error, "confirm_failed");
  reset(); db.secrets[ORG + ":api_key"] = undefined; delete db.secrets[ORG + ":api_key"]; assert.equal((await hook(event())).body.error, "confirm_failed", "no API key to confirm with");
});
test("webhook: the database failing answers 502 (HitPay retries; the database makes the retry safe)", async () => {
  reset(); fail.pay_gateway_complete = 500; const r = await hook(event()); assert.equal(r.body.error, "record_failed");
  reset(); fail.pay_conn_lookup = 500; assert.equal((await hook(event())).body.error, "lookup_failed");
});
test("webhook: duplicates and attention come back as plain flags (the database decides; always 200)", async () => {
  reset(); db.completeOut = { ok: true, recorded: false, duplicate: true }; let r = await hook(event()); assert.equal(r.body.duplicate, true); assert.equal(r.body.recorded, false);
  reset(); db.completeOut = { ok: true, recorded: false, needs_attention: true }; r = await hook(event()); assert.equal(r.body.needs_attention, true);
  reset(); db.completeOut = { ok: false, recorded: false, code: "not_found" }; r = await hook(event()); assert.equal(r.body.recorded, false);
});
test("webhook: a 'failed' payment is passed on as failed (no payment id of HitPay's is invented into a real one)", async () => {
  reset(); const r = await hook(event({ status: "failed", payments: [] }));
  assert.equal(r.body.ok, true); assert.equal(db.completes[0].p_status, "failed"); assert.equal(hpCalls().length, 0);
});
test("webhook: other event statuses, other bodies and wrong methods are ignored or refused without touching money", async () => {
  reset(); assert.equal((await hook(event({ status: "pending" }))).body.ignored, true); assert.equal((await hook(Buffer.from("[]"))).body.ignored, true);
  const notJson = Buffer.from("not json"); assert.equal((await hook(notJson)).body.error, "json");
  const get = await call(A.handle, "GET", "", null, "/api/gcal?a=hitpay&h=webhook&c=" + HOOK); assert.equal(get.body.error, "method");
  assert.equal(db.completes.length, 0);
  reset(); const big = Buffer.alloc(250000, 97); assert.equal((await hook(big)).body.error, "too_large");
});
test("webhook: environment rules (live key on a test site, sandbox on production) refuse the call and say why in the log; the fake provider needs no HitPay", async () => {
  reset(); info.environment = "live"; let r = await hook(event()); assert.equal(r.body.error, "environment"); assert.equal(db.completes.length, 0); assert.ok(db.notes.some((n) => /not allowed on this site/.test(n.p_detail)));
  reset({ VERCEL_ENV: "production" }); info.environment = "sandbox"; r = await hook(event()); assert.equal(r.body.error, "environment");
  reset(); info.environment = "fake"; r = await hook(event({ id: "fake_abc" })); assert.equal(r.body.ok, true); assert.equal(hpCalls().length, 0, "the fake provider never asks HitPay"); assert.equal(db.completes[0].p_hitpay_request_id, "fake_abc"); assert.equal(db.completes[0].p_amount_cents, 12345);
  reset(); assert.equal((await (async () => { delete process.env.PAYMENTS_SECRET_KEY; return hook(event()); })()).body.error, "not_configured");
});
test("webhook: a payment payload without a payment id is refused (nothing recorded)", async () => {
  reset({ HITPAY_PROVIDER: "fake" }); const r = await hook(event({ payments: [] })); assert.equal(r.body.code, "bad_payload"); assert.equal(db.completes.length, 0);
});

test("owner actions: only the owner passes the gate; the environment follows the site; a key is encrypted here and never echoed", async () => {
  reset();
  const r = await owner_("environment", { environment: "sandbox" }); assert.equal(r.body.ok, true); assert.equal(db.envSet, "sandbox");
  reset(); assert.equal((await owner_("environment", { environment: "live" })).body.error, "bad_environment"); assert.equal(db.envSet, null);
  reset({ VERCEL_ENV: "production" }); assert.equal((await owner_("environment", { environment: "sandbox" })).body.error, "bad_environment"); assert.equal((await owner_("environment", { environment: "fake" })).body.error, "bad_environment"); assert.equal((await owner_("environment", { environment: "live" })).body.ok, true);
  reset(); owner = false;
  for (const [a, b] of [["environment", { environment: "sandbox" }], ["secret", { kind: "api_key", value: "abcdefgh12345" }], ["secret_remove", { kind: "api_key" }], ["check", {}], ["disconnect", {}]]) { const x = await owner_(a, b); assert.equal(x.body.error, "not_allowed", a); }
  assert.equal(db.envSet, null); assert.equal(rpcs("pay_secret_save").length, 0); assert.equal(rpcs("pay_secret_remove").length, 0); assert.equal(db.removed, false);
  reset(); assert.equal((await owner_("secret", { kind: "api_key", value: "abcdefgh12345" }, { authorization: "Bearer stranger" })).body.error, "signed_out");
  assert.equal((await owner_("secret", { kind: "api_key", value: "abcdefgh12345" }, { authorization: "" })).body.error, "signed_out");
  reset(); assert.equal((await call(A.handle, "POST", { org_id: "nope" }, null, "/api/gcal?a=hitpay&h=secret")).body.error, "bad_value");
});
test("owner actions: saving a secret seals it (AES-256-GCM, this centre and kind only), logs ids only, and returns only 'ends'", async () => {
  reset(); db.secrets = {};
  const { r, out } = await captureLogs(() => owner_("secret", { kind: "api_key", value: "  hp-live-VERYSECRET-9876  " }));
  assert.deepEqual(r.body, { ok: true, kind: "api_key", saved: true, ends: "...9876" });
  const saved = rpcs("pay_secret_save")[0].body; assert.match(saved.p_cipher, /^v1\./); assert.ok(!saved.p_cipher.includes("VERYSECRET")); assert.equal(saved.p_last4, "9876"); assert.equal(saved.p_actor, "user-1"); assert.equal(saved.p_kind, "api_key");
  assert.equal(P.open(saved.p_cipher, saved.p_key_id, ORG, "api_key"), "hp-live-VERYSECRET-9876"); assert.throws(() => P.open(saved.p_cipher, saved.p_key_id, ORG, "webhook_salt"), /bad_cipher/);
  assert.ok(!out.includes("VERYSECRET") && !out.includes(saved.p_cipher), "never logged"); assert.ok(!JSON.stringify(r.body).includes("VERYSECRET"), "never echoed");
  for (const bad of ["", "short", "has a space in it", "x".repeat(601), 123, null]) { const x = await owner_("secret", { kind: "api_key", value: bad }); assert.equal(x.body.error, "bad_value", String(bad)); }
  assert.equal((await owner_("secret", { kind: "card_number", value: "abcdefgh12345" })).body.error, "bad_value");
  assert.equal((await owner_("secret_remove", { kind: "api_key" })).body.saved, false); assert.equal(db.secrets[ORG + ":api_key"], undefined);
  reset(); delete process.env.PAYMENTS_SECRET_KEY; assert.equal((await owner_("secret", { kind: "api_key", value: "abcdefgh12345" })).body.error, "not_configured");
  assert.equal((await owner_("disconnect", {})).body.ok, true); assert.equal(db.removed, true);
});
test("owner actions: 'check' asks HitPay with the saved key and records only the result word", async () => {
  reset(); let r = await owner_("check", {}); assert.equal(r.body.ok, true); assert.equal(r.body.result, "ok"); assert.deepEqual(db.checks, ["ok"]); assert.equal(hpCalls().length, 1); assert.match(hpCalls()[0].u, /\/v1\/payment-requests\?per_page=1$/);
  reset(); hitpay.list = { status: 401, body: {} }; r = await owner_("check", {}); assert.equal(r.body.ok, false); assert.equal(r.body.result, "bad_key"); assert.match(r.body.words, /didn’t accept that key/); assert.deepEqual(db.checks, ["bad_key"]);
  reset(); info.environment = "fake"; r = await owner_("check", {}); assert.equal(r.body.ok, true); assert.equal(hpCalls().length, 0, "the fake provider has nothing to ask");
  reset(); info.environment = "live"; r = await owner_("check", {}); assert.equal(r.body.result, "environment"); assert.equal(hpCalls().length, 0);
});

test("test-site simulation: 'fake_pay' plays HitPay's webhook through the same signature check and the same database function; never in production, never for a real HitPay centre", async () => {
  const fakeUrl = "https://fake.hitpay.test/checkout/fake_abc123";
  reset(); info.environment = "fake"; db.reserve = { id: "req-uuid-1", amount_cents: 12345, reuse: true, checkout_url: fakeUrl };
  const fp = (body) => call(A.handle, "POST", body || { token: TOKEN }, { authorization: "" }, "/api/gcal?a=hitpay&h=fake_pay");
  let r = await fp(); assert.equal(r.body.ok, true); assert.equal(r.body.recorded, true);
  assert.equal(db.completes.length, 1); assert.equal(db.completes[0].p_hitpay_request_id, "fake_abc123"); assert.equal(db.completes[0].p_amount_cents, 12345); assert.match(db.completes[0].p_hitpay_payment_id, /^fakepay_/); assert.equal(hpCalls().length, 0);
  reset({ VERCEL_ENV: "production" }); info.environment = "fake"; db.reserve = { id: "r", amount_cents: 1, reuse: true, checkout_url: fakeUrl }; assert.equal((await fp()).body.error, "not_found"); assert.equal(db.completes.length, 0);
  reset(); info.environment = "sandbox"; db.reserve = { id: "r", amount_cents: 1, reuse: true, checkout_url: fakeUrl }; assert.equal((await fp()).body.error, "not_found", "a sandbox centre can't be 'paid' by the fake"); assert.equal(db.completes.length, 0);
  reset(); info.environment = "fake"; db.reserve = { id: "r", amount_cents: 1, reuse: false }; assert.equal((await fp()).body.error, "not_found", "only a link that was really made");
  reset(); info.environment = "fake"; assert.equal((await fp({ token: "66666666-6666-6666-6666-666666666666" })).body.error, "not_found"); assert.equal((await fp({ token: "x" })).body.error, "not_found");
  reset(); info.environment = "fake"; db.reserve = { id: "r", amount_cents: 1, reuse: true, checkout_url: fakeUrl }; db.secrets = {}; assert.equal((await fp()).body.error, "not_connected");
});
