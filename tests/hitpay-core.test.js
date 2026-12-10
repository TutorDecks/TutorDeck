"use strict";
// PAY1: the pure rules (assets/js/hitpay-core.js) and the server helpers that need no network (api/_hitpay-lib.js): amounts in integer cents, which environment a site may use, every
// plain-language error, the checklist, the encryption (its OWN key, bound to centre and kind), HitPay's webhook signature, and the built-in fake provider. Run: node --test tests/*.test.js
const test = require("node:test"), assert = require("node:assert"), crypto = require("crypto");
const H = require("../assets/js/hitpay-core.js"), P = require("../api/_hitpay-lib.js"), W = require("../api/_whatsapp-lib.js");

const ORG = "11111111-1111-1111-1111-111111111111", ORG2 = "22222222-2222-2222-2222-222222222222";
const KEY = crypto.randomBytes(32).toString("base64"), KEY2 = crypto.randomBytes(32).toString("base64");
const E = (over) => Object.assign({ PAYMENTS_SECRET_KEY: KEY }, over || {});

test("amounts: integer cents to HitPay's decimal string and back, no floating point anywhere", () => {
  assert.equal(H.centsToAmount(12345), "123.45"); assert.equal(H.centsToAmount(5), "0.05"); assert.equal(H.centsToAmount(100), "1.00"); assert.equal(H.centsToAmount(99999999999), "999999999.99");
  for (const bad of [0, -1, 1.5, NaN, Infinity, "100", null, undefined]) assert.throws(() => H.centsToAmount(bad), /bad_amount/, String(bad));
  assert.equal(H.amountToCents("123.45"), 12345); assert.equal(H.amountToCents("123.4"), 12340); assert.equal(H.amountToCents("123"), 12300); assert.equal(H.amountToCents(10), 1000); assert.equal(H.amountToCents(0.3), 30);
  assert.equal(H.amountToCents("0.05"), 5); assert.equal(H.amountToCents(" 7.50 "), 750);
  for (const bad of ["", "abc", "1.234", "-5", "1e3", "12,5", null, undefined, {}, "1.", ".5"]) assert.equal(H.amountToCents(bad), null, JSON.stringify(bad));
  for (const c of [1, 7, 29, 30, 99, 100, 101, 12345, 100000000]) assert.equal(H.amountToCents(H.centsToAmount(c)), c, "round trip " + c);
});

test("environments: the live site takes live only; test sites take sandbox or the fake provider only (test money never reaches a real ledger)", () => {
  assert.deepEqual(H.ENVIRONMENTS, ["live", "sandbox", "fake"]);
  assert.equal(H.environmentAllowed(true, "live"), true); assert.equal(H.environmentAllowed(true, "sandbox"), false); assert.equal(H.environmentAllowed(true, "fake"), false);
  assert.equal(H.environmentAllowed(false, "live"), false); assert.equal(H.environmentAllowed(false, "sandbox"), true); assert.equal(H.environmentAllowed(false, "fake"), true);
  assert.equal(H.environmentAllowed(false, "moon"), false); assert.equal(H.environmentAllowed(true, undefined), false);
  assert.equal(P.environmentAllowed({ VERCEL_ENV: "production" }, "live"), true); assert.equal(P.environmentAllowed({ VERCEL_ENV: "production" }, "fake"), false);
  assert.equal(P.environmentAllowed({ VERCEL_ENV: "preview" }, "live"), false); assert.equal(P.environmentAllowed({}, "sandbox"), true);
  for (const e of H.ENVIRONMENTS) assert.ok(H.ENV_LABEL[e], "label for " + e);
});

test("the forced fake provider applies on test sites only", () => {
  assert.equal(P.effectiveEnvironment({ HITPAY_PROVIDER: "fake" }, "sandbox"), "fake");
  assert.equal(P.effectiveEnvironment({ HITPAY_PROVIDER: "FAKE", VERCEL_ENV: "preview" }, "live"), "fake");
  assert.equal(P.effectiveEnvironment({ HITPAY_PROVIDER: "fake", VERCEL_ENV: "production" }, "live"), "live", "production ignores it");
  assert.equal(P.effectiveEnvironment({}, "sandbox"), "sandbox");
});

test("the webhook address carries the centre's own key; the purpose never carries a name", () => {
  assert.equal(H.webhookUrl("https://www.tutordeck.com.sg/", "abc123"), "https://www.tutordeck.com.sg/api/hitpay-webhook?c=abc123");
  assert.equal(H.purposeText("INV-0042", "Alpha Tuition"), "Invoice INV-0042 · Alpha Tuition"); assert.equal(H.purposeText("INV-1"), "Invoice INV-1");
  assert.ok(H.purposeText("x".repeat(400), "y").length <= 255);
});

test("every error code the API can answer has a plain sentence; unknown codes still say nothing was charged", () => {
  for (const c of ["not_configured", "signed_out", "not_allowed", "not_found", "bad_value", "bad_environment", "environment", "not_connected", "not_enabled", "fees", "no_methods", "paid", "not_issued", "no_family", "provider_down", "provider_refused", "send_failed", "bad_key"]) {
    const t = H.errorText(c); assert.ok(t.length > 20 && /[.!]$/.test(t), c); assert.ok(!/undefined|\[object|error code/i.test(t), c);
  }
  assert.match(H.errorText("provider_down"), /Nothing was charged/); assert.match(H.errorText("whatever"), /Nothing was charged/);
  assert.match(H.whyNot("fees"), /pass card fees on/); assert.equal(H.whyNot("paid"), null); assert.equal(H.whyNot("not_connected"), null);
});

test("status words for the staff list and the owner's checklist", () => {
  for (const s of ["pending", "completed", "failed", "expired", "cancelled", "needs_attention"]) assert.ok(H.statusWord(s)[0], s);
  assert.equal(H.statusWord("completed")[1], "ok"); assert.equal(H.statusWord("needs_attention")[1], "warn"); assert.deepEqual(H.statusWord("???"), ["", ""]);
  const none = H.checklist({}); assert.equal(none.length, 4); assert.ok(none.every((x) => !x.done));
  const all = H.checklist({ configured: true, secrets: { api_key: { saved: true }, webhook_salt: { saved: true } }, enabled_in_settings: true, fees: "absorb", paynow: true, cards: false });
  assert.ok(all.every((x) => x.done), "everything done");
  assert.equal(H.checklist({ configured: true, secrets: { api_key: { saved: true }, webhook_salt: { saved: true } }, enabled_in_settings: true, fees: "pass_on", paynow: true })[3].done, false, "fees passed on is not ready");
  assert.equal(H.checklist({ configured: true, secrets: {}, enabled_in_settings: true, fees: "absorb", paynow: false, cards: false })[3].done, false, "no method is not ready");
  assert.equal(H.secretLooksRight("abcdefgh"), true); assert.equal(H.secretLooksRight("short"), false); assert.equal(H.secretLooksRight("has space 1234"), false); assert.equal(H.secretLooksRight("x".repeat(601)), false); assert.equal(H.secretLooksRight(null), false);
});

test("secrets: encrypted with PAYMENTS_SECRET_KEY (not the WhatsApp key), bound to centre and kind, rotatable", () => {
  assert.equal(P.keyConfigured({}), false); assert.equal(P.keyConfigured(E()), true); assert.equal(P.keyConfigured({ WHATSAPP_SECRET_KEY: KEY }), false, "the WhatsApp key is not a payments key");
  assert.equal(P.keyConfigured({ PAYMENTS_SECRET_KEY: "short" }), false);
  const s = P.seal("hp-live-KEY-1234567890abcd", ORG, "api_key", E());
  assert.match(s.cipher, /^v1\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+$/); assert.ok(s.cipher.length >= 20); assert.equal(s.key_id, "k1"); assert.equal(s.last4, "abcd"); assert.ok(!s.cipher.includes("1234567890"));
  assert.equal(P.open(s.cipher, s.key_id, ORG, "api_key", E()), "hp-live-KEY-1234567890abcd");
  assert.throws(() => P.open(s.cipher, s.key_id, ORG2, "api_key", E()), /bad_cipher/, "another centre can't open it");
  assert.throws(() => P.open(s.cipher, s.key_id, ORG, "webhook_salt", E()), /bad_cipher/, "another kind can't open it");
  assert.throws(() => P.open(s.cipher, s.key_id, ORG, "api_key", E({ PAYMENTS_SECRET_KEY: KEY2 })), /no_key|bad_cipher/, "another key can't open it");
  assert.throws(() => P.seal("x", ORG, "api_key", {}), /no_key/);
  // the WhatsApp helper uses another key name and another "additional data": a payments cipher never opens as a WhatsApp secret and vice versa
  const wa = W.seal("wa-token-0123456789", ORG, "api_key", { WHATSAPP_SECRET_KEY: KEY });
  assert.throws(() => P.open(wa.cipher, wa.key_id, ORG, "api_key", E()), /bad_cipher/);
  assert.throws(() => W.open(s.cipher, s.key_id, ORG, "api_key", { WHATSAPP_SECRET_KEY: KEY }), /bad_cipher/);
  // rotation: sealed with the old key, opened while the new one is current
  const old = P.seal("old-secret-value-zzzz", ORG, "webhook_salt", E({ PAYMENTS_SECRET_KEY_ID: "k1" }));
  const rot = { PAYMENTS_SECRET_KEY: KEY2, PAYMENTS_SECRET_KEY_ID: "k2", PAYMENTS_SECRET_KEY_PREV: KEY, PAYMENTS_SECRET_KEY_PREV_ID: "k1" };
  assert.equal(P.open(old.cipher, old.key_id, ORG, "webhook_salt", rot), "old-secret-value-zzzz"); assert.equal(P.seal("n-e-w-secret", ORG, "webhook_salt", rot).key_id, "k2");
});

test("HitPay's webhook signature: HMAC-SHA256 of the raw body with the webhook's salt, hex, constant-time", () => {
  const salt = "salt-FAKE-0123456789abcdef", raw = Buffer.from(JSON.stringify({ id: "abc", status: "completed", amount: "123.45" }));
  const good = crypto.createHmac("sha256", salt).update(raw).digest("hex");
  assert.equal(P.sign(raw, salt), good); assert.equal(P.verifySignature(raw, good, salt), true); assert.equal(P.verifySignature(raw, good.toUpperCase(), salt), true, "hex case doesn't matter"); assert.equal(P.verifySignature(raw, " " + good + " ", salt), true);
  assert.equal(P.verifySignature(Buffer.from(raw + " "), good, salt), false, "one byte changed");
  assert.equal(P.verifySignature(raw, good, salt + "x"), false, "another salt");
  assert.equal(P.verifySignature(raw, "sha256=" + good, salt), false, "not Meta's format");
  for (const bad of [undefined, null, "", "zz", good.slice(1), good + "0", "0".repeat(64)]) assert.equal(P.verifySignature(raw, bad, salt), false, String(bad));
  assert.equal(P.verifySignature(raw, good, ""), false); assert.equal(P.verifySignature(raw, good, null), false);
  assert.equal(P.verifySignature(raw, good, salt), true, "unchanged by the failures above");
});

test("the fake provider: a link nobody can visit, unique ids, nothing leaves the server", async () => {
  const a = P.fakeCreate(), b = P.fakeCreate();
  assert.ok(a.ok && b.ok && a.id !== b.id); assert.match(a.url, /^https:\/\/fake\.hitpay\.test\/checkout\/fake_[A-Za-z0-9]+$/); assert.match(a.id, /^fake_[A-Za-z0-9]+$/);
  assert.equal(P.apiBase("live", {}), "https://api.hit-pay.com"); assert.equal(P.apiBase("sandbox", {}), "https://api.sandbox.hit-pay.com");
  assert.equal(P.apiBase("sandbox", { HITPAY_API_BASE: "https://mock.example.test" }), "https://mock.example.test"); assert.equal(P.apiBase("live", { HITPAY_API_BASE: "https://mock.example.test", VERCEL_ENV: "production" }), "https://api.hit-pay.com", "production ignores the override");
  assert.equal(P.apiBase("sandbox", { HITPAY_API_BASE: "http://insecure.test" }), "https://api.sandbox.hit-pay.com", "only https overrides");
});

test("createPaymentRequest sends exactly what HitPay documents: form body, the centre's key in X-BUSINESS-API-KEY, cents as a decimal string, one payment, our request id as the reference", async () => {
  let seen;
  const fetchImpl = async (url, opt) => { seen = { url, opt }; return { status: 201, json: async () => ({ id: "hp-req-1", url: "https://securecheckout.sandbox.hit-pay.com/payment-request/@x/hp-req-1/checkout", status: "pending" }) }; };
  const r = await P.createPaymentRequest("KEY-123456789", "sandbox", { amount_cents: 12345, methods: ["paynow_online", "card"], reference: "req-uuid", purpose: "Invoice INV-1", redirect_url: "https://tutordeck.vercel.app/pay?t=x" }, { fetchImpl, env: {} });
  assert.deepEqual(r, { ok: true, id: "hp-req-1", url: "https://securecheckout.sandbox.hit-pay.com/payment-request/@x/hp-req-1/checkout" });
  assert.equal(seen.url, "https://api.sandbox.hit-pay.com/v1/payment-requests"); assert.equal(seen.opt.method, "POST");
  assert.equal(seen.opt.headers["X-BUSINESS-API-KEY"], "KEY-123456789"); assert.equal(seen.opt.headers["Content-Type"], "application/x-www-form-urlencoded");
  const f = new URLSearchParams(seen.opt.body);
  assert.equal(f.get("amount"), "123.45"); assert.equal(f.get("currency"), "SGD"); assert.deepEqual(f.getAll("payment_methods[]"), ["paynow_online", "card"]); assert.equal(f.get("reference_number"), "req-uuid");
  assert.equal(f.get("allow_repeated_payments"), "false"); assert.equal(f.get("expires_after"), "24 hours"); assert.equal(f.get("redirect_url"), "https://tutordeck.vercel.app/pay?t=x"); assert.ok(!f.has("webhook"), "no per-request webhook: the owner's registered endpoint is used");
  const fail = (status, json) => P.createPaymentRequest("K", "live", { amount_cents: 100, methods: ["card"], reference: "r" }, { fetchImpl: async () => ({ status, json: async () => json }), env: {} });
  assert.deepEqual(await fail(401, {}), { ok: false, error: "bad_key" }); assert.deepEqual(await fail(403, {}), { ok: false, error: "bad_key" });
  assert.deepEqual(await fail(500, {}), { ok: false, error: "provider_down" }); assert.deepEqual(await fail(422, { message: "The given data was invalid." }), { ok: false, error: "provider_refused" });
  assert.deepEqual(await fail(200, { id: "x", url: "http://not-https" }), { ok: false, error: "provider_refused" }, "a non-https checkout address is refused");
  assert.deepEqual(await P.createPaymentRequest("K", "live", { amount_cents: 100, methods: ["card"], reference: "r" }, { fetchImpl: async () => { throw new Error("net"); }, env: {} }), { ok: false, error: "provider_down" });
  await assert.rejects(() => P.createPaymentRequest("K", "live", { amount_cents: 0, methods: [], reference: "r" }, { fetchImpl, env: {} }), /bad_amount/);
});

test("getPaymentRequest reads HitPay's own answer (status, amount, the succeeded payment); checkKey reads the cheapest list", async () => {
  const body = { id: "hp-req-1", status: "completed", amount: "123.45", currency: "sgd", reference_number: "req-uuid", payments: [{ id: "p-failed", status: "failed", amount: "123.45" }, { id: "p-ok", status: "succeeded", amount: "123.45", currency: "sgd" }] };
  let url;
  const g = await P.getPaymentRequest("K", "sandbox", "hp-req-1", { fetchImpl: async (u) => { url = u; return { status: 200, json: async () => body }; }, env: {} });
  assert.equal(url, "https://api.sandbox.hit-pay.com/v1/payment-requests/hp-req-1");
  assert.deepEqual(g, { ok: true, id: "hp-req-1", status: "completed", amount: "123.45", currency: "SGD", reference: "req-uuid", payment: { id: "p-ok", amount: "123.45", currency: "SGD" } });
  assert.equal((await P.getPaymentRequest("K", "live", "x", { fetchImpl: async () => ({ status: 200, json: async () => ({ id: "x", status: "pending", amount: "1.00" }) }), env: {} })).payment, null);
  assert.equal((await P.getPaymentRequest("K", "live", "x", { fetchImpl: async () => ({ status: 404, json: async () => ({}) }), env: {} })).error, "provider_refused");
  assert.equal((await P.getPaymentRequest("K", "live", "x", { fetchImpl: async () => ({ status: 503, json: async () => ({}) }), env: {} })).error, "provider_down");
  assert.equal((await P.getPaymentRequest("K", "live", "../etc", { fetchImpl: async (u) => { url = u; return { status: 404, json: async () => ({}) }; }, env: {} })).ok, false); assert.ok(!url.includes("../"), "the id is encoded into the path");
  assert.deepEqual(await P.checkKey("K", "live", { fetchImpl: async () => ({ status: 200, json: async () => ({}) }), env: {} }), { ok: true });
  assert.equal((await P.checkKey("K", "live", { fetchImpl: async () => ({ status: 401, json: async () => ({}) }), env: {} })).error, "bad_key");
});

// ---- the wizard options PAY1 builds (assets/js/org-settings.js) and the database function that reads them (db/migration_pay1_hitpay.sql pay_cfg)
const S = require("../assets/js/org-settings.js"), fs = require("fs");
const field = (path) => S.STEPS.flatMap((s) => s.fields).find((f) => f.path === path);
const MIG = fs.readFileSync(require.resolve("../db/migration_pay1_hitpay.sql"), "utf8");
test("the wizard: HitPay is a built option (not 'soon'), the two method toggles are built, passing the fee on is the one 'soon' value", () => {
  assert.ok(!(field("payments.modes").soonOptions || []).includes("hitpay"), "HitPay is built");
  assert.ok((field("payments.modes").soonOptions || []).includes("stripe"), "Stripe is not");
  for (const p of ["payments.hitpay.paynow", "payments.hitpay.cards"]) { assert.ok(!field(p).soon, p + " is built"); assert.equal(field(p).type, "toggle"); }
  assert.deepEqual(field("payments.gateway_fees").soonOptions, ["pass_on"]);
  assert.deepEqual(field("payments.gateway_fees").options.map((x) => x[0]), ["absorb", "pass_on"]);
  assert.ok(field("payments.gateway_fees").help.length > 30);
  const d = S.defaults("centre"); assert.equal(d.payments.gateway_fees, "absorb"); assert.equal(d.payments.hitpay.paynow, true); assert.equal(d.payments.hitpay.cards, false);
  const hide = (modes) => { const s = S.defaults("centre"); s.payments.modes = modes; return field("payments.hitpay.paynow").show(s); };
  assert.equal(hide(["manual_paynow"]), false, "hidden until HitPay is ticked"); assert.equal(hide(["manual_paynow", "hitpay"]), true);
});
test("the database reads exactly the settings the wizard writes (every value: absorb / pass_on / anything else; each method toggle; the modes list)", () => {
  assert.ok(MIG.includes("s#>'{payments,modes}'") && MIG.includes("modes ? 'hitpay'"), "reads payments.modes for hitpay");
  assert.ok(MIG.includes("s#>>'{payments,hitpay,paynow}'") && MIG.includes("s#>>'{payments,hitpay,cards}'"), "reads the two toggles");
  assert.ok(MIG.includes("s#>>'{payments,gateway_fees}' when 'pass_on' then 'pass_on' else 'absorb'"), "pass_on is recognised; anything else is the safe default 'absorb'");
  for (const m of H.ENVIRONMENTS) assert.ok(MIG.includes("'" + m + "'"), "the database knows the environment " + m);
  assert.ok(MIG.includes("check (environment in ('live', 'sandbox', 'fake'))"));
  for (const k of Object.keys(H.SECRETS)) assert.ok(MIG.includes("'" + k + "'"), "the database knows the secret kind " + k);
  for (const k of ["paynow_online", "card"]) assert.ok(MIG.includes("'" + k + "'::text") , "the method code " + k + " is the one the API sends");
  for (const k of Object.keys(H.METHOD_LABEL)) assert.ok(MIG.includes("'" + k + "'"), k);
});
test("the migration is safe for Supabase's API layer (no DELETE or UPDATE without a WHERE) and never copies centre_record_payment's logic", () => {
  for (const stmt of MIG.split(";")) {
    const t = stmt.replace(/--.*$/gm, " ").replace(/'[^']*'/g, "''");
    if (/\b(delete\s+from|update\s+[a-z_.]+\s+set)\b/i.test(t) && !/\bwhere\b/i.test(t)) assert.fail("no WHERE: " + t.slice(0, 120));
  }
  assert.ok(/centre_record_payment\(p_org, null, 'other'/.test(MIG), "it CALLS the existing function");
  assert.ok(!/insert into centre_payments/i.test(MIG) && !/insert into centre_payment_allocations/i.test(MIG), "it never writes the payment rows itself");
});

test("the 'Which way should parents pay?' card: both ways are described, the fee sentence and the pricing link are there, and NO fee figure is hard-coded", () => {
  const K = H.COMPARE, all = JSON.stringify(K) + " " + fs.readFileSync(require.resolve("../assets/js/centre-online.js"), "utf8").split("drawCompare")[1].slice(0, 1500);
  assert.equal(K.title, "Which way should parents pay?");
  assert.ok(K.a.good.length === 3 && K.a.bad.length === 3 && K.b.good.length >= 2 && K.b.bad.length >= 1);
  assert.match(K.a.bad.join(" "), /own HitPay account/); assert.match(K.a.bad.join(" "), /processing fee/); assert.match(K.a.bad.join(" "), /payout schedule/);
  assert.match(K.b.good.join(" "), /PayNow QR/); assert.match(K.b.good.join(" "), /No gateway fee/); assert.match(K.b.bad.join(" "), /not matched automatically/);
  assert.match(K.fee, /charged by HitPay to the centre/); assert.match(K.fee, /TutorDeck takes no cut/); assert.match(K.both, /use both/);
  assert.equal(H.PRICING_URL, "https://hitpayapp.com/pricing"); assert.match(all, /HitPay pricing/);
  assert.ok(!/\d+(\.\d+)?\s*%|S\$\s*\d|\$\s*\d|\d+\s*cents?\b/i.test(JSON.stringify(K).replace(H.PRICING_URL, "")), "no percentage or amount in the card text");
  assert.ok(!/%/.test(all.replace(/%[sd]/g, "")), "no percent sign in the card code");
});
