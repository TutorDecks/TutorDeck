// HitPay helpers for the centres' OWN HitPay accounts (PAY1). Files starting with "_" are not routes on Vercel. Same pattern as the WhatsApp helpers (api/_whatsapp-lib.js), which this
// file REUSES for the encryption itself (AES-256-GCM, key ring, rotation) so there is one secret scheme in the code base, but with its OWN key:
//
// SECRETS. A centre's HitPay API key and webhook salt are encrypted HERE before they reach the database, with a key that lives only in the Vercel environment variable
// PAYMENTS_SECRET_KEY (32 random bytes, base64: `openssl rand -base64 32`). It is NOT the WhatsApp key (a leak of one never opens the other). The database stores ciphertext + a key id + the
// last four characters ("saved, ends ...1234"); nothing in the browser can read it back. The ciphertext is bound to its centre and to "hitpay:<kind>" (GCM additional data), so a copied row
// can't be opened as another centre's or as another kind of secret. Nothing here logs a key, a salt, a card number, a name or a body. Ids and short codes only.
//   PAYMENTS_SECRET_KEY        base64, exactly 32 bytes. Production and Preview use DIFFERENT keys (Preview talks to the DEV project).
//   PAYMENTS_SECRET_KEY_ID     optional label for that key (default "k1"); a new key gets a new id when you rotate.
//   PAYMENTS_SECRET_KEY_PREV / PAYMENTS_SECRET_KEY_PREV_ID   optional: the old key, so secrets saved with it still open while you re-save them (rotation).
//   HITPAY_PROVIDER=fake       optional, non-production only: every centre uses the built-in fake provider (nothing leaves the server).
//   HITPAY_API_BASE            optional override of HitPay's address (tests only; ignored in production).
"use strict";
const crypto = require("crypto");
const A = require("./_whatsapp-lib");
const H = require("../assets/js/hitpay-core.js");

const isProduction = (env) => (env || process.env).VERCEL_ENV === "production";

// ---------------------------------------------------------------- the key (the WhatsApp helper, fed the PAYMENTS_* variables)
function keyEnv(env) {
  env = env || process.env;
  return { WHATSAPP_SECRET_KEY: env.PAYMENTS_SECRET_KEY, WHATSAPP_SECRET_KEY_ID: env.PAYMENTS_SECRET_KEY_ID, WHATSAPP_SECRET_KEY_PREV: env.PAYMENTS_SECRET_KEY_PREV, WHATSAPP_SECRET_KEY_PREV_ID: env.PAYMENTS_SECRET_KEY_PREV_ID };
}
const keyConfigured = (env) => A.keyConfigured(keyEnv(env));
const seal = (plain, org, kind, env) => A.seal(plain, org, "hitpay:" + kind, keyEnv(env));
const open = (cipher, keyId, org, kind, env) => A.open(cipher, keyId, org, "hitpay:" + kind, keyEnv(env));
const last4 = A.last4;

// ---------------------------------------------------------------- which environment may this deployment use
// production = real HitPay accounts only; everything else (previews, the DEV project, local) = sandbox or the fake provider only. Test money never reaches a real ledger and a real key is never used on a test site.
const environmentAllowed = (env, environment) => H.environmentAllowed(isProduction(env), environment);
// what a request really talks to: the forced fake provider wins on test sites
function effectiveEnvironment(env, environment) {
  env = env || process.env;
  if (!isProduction(env) && String(env.HITPAY_PROVIDER || "").toLowerCase() === "fake") return "fake";
  return environment;
}

// ---------------------------------------------------------------- HitPay's API (https://docs.hitpayapp.com/apis/guide/online-payments)
function apiBase(environment, env) {
  env = env || process.env;
  if (!isProduction(env) && env.HITPAY_API_BASE && /^https:\/\/[a-z0-9.-]+$/i.test(env.HITPAY_API_BASE)) return env.HITPAY_API_BASE;
  return environment === "live" ? "https://api.hit-pay.com" : "https://api.sandbox.hit-pay.com";
}
async function call(method, path, apiKey, environment, form, opts) {
  opts = opts || {};
  const f = opts.fetchImpl || fetch, env = opts.env || process.env;
  const headers = { "X-BUSINESS-API-KEY": apiKey, "X-Requested-With": "XMLHttpRequest", Accept: "application/json" };
  if (form) headers["Content-Type"] = "application/x-www-form-urlencoded";
  let status = 0, json = null;
  try {
    const r = await f(apiBase(environment, env) + path, { method, headers, body: form ? form.toString() : undefined });
    status = r.status; try { json = await r.json(); } catch (e) { json = null; }
  } catch (e) { status = 0; }
  return { status, json };
}
// A payment request for exactly this many cents. The checkout page is HitPay's; the family pays there (PayNow QR or card).
// reference_number = OUR request id (never a name); allow_repeated_payments=false so one link pays once.
async function createPaymentRequest(apiKey, environment, p, opts) {
  const form = new URLSearchParams();
  form.set("amount", H.centsToAmount(p.amount_cents));
  form.set("currency", "SGD");
  (p.methods || []).forEach((m) => form.append("payment_methods[]", m));
  form.set("reference_number", String(p.reference));
  form.set("purpose", String(p.purpose || "").slice(0, 255));
  if (p.redirect_url) form.set("redirect_url", String(p.redirect_url).slice(0, 1000));
  form.set("allow_repeated_payments", "false");
  form.set("expires_after", String(p.expires_after || "24 hours"));
  const r = await call("POST", "/v1/payment-requests", apiKey, environment, form, opts);
  const j = r.json || {};
  if (r.status === 0 || r.status >= 500) return { ok: false, error: "provider_down" };
  if (r.status === 401 || r.status === 403) return { ok: false, error: "bad_key" };
  if (r.status < 200 || r.status >= 300 || !j.id || typeof j.url !== "string" || !/^https:\/\//.test(j.url)) return { ok: false, error: "provider_refused" };
  return { ok: true, id: String(j.id), url: j.url };
}
// HitPay's own view of a payment request (the server asks this after a signed webhook, as a second check: the amount and the payment id come from HitPay, not from the call we were sent)
async function getPaymentRequest(apiKey, environment, id, opts) {
  const r = await call("GET", "/v1/payment-requests/" + encodeURIComponent(id), apiKey, environment, null, opts);
  const j = r.json || {};
  if (r.status === 0 || r.status >= 500) return { ok: false, error: "provider_down" };
  if (r.status === 401 || r.status === 403) return { ok: false, error: "bad_key" };
  if (r.status < 200 || r.status >= 300 || !j.id) return { ok: false, error: "provider_refused" };
  const pays = Array.isArray(j.payments) ? j.payments : [];
  const paid = pays.filter((x) => x && String(x.status).toLowerCase() === "succeeded" || x && String(x.status).toLowerCase() === "completed")[0] || null;
  return { ok: true, id: String(j.id), status: String(j.status || "").toLowerCase(), amount: j.amount, currency: String(j.currency || "").toUpperCase(),
    reference: j.reference_number == null ? null : String(j.reference_number), payment: paid ? { id: String(paid.id), amount: paid.amount, currency: String(paid.currency || j.currency || "").toUpperCase() } : null };
}
// "does this key work?": the cheapest read HitPay offers
async function checkKey(apiKey, environment, opts) {
  const r = await call("GET", "/v1/payment-requests?per_page=1", apiKey, environment, null, opts);
  if (r.status === 0 || r.status >= 500) return { ok: false, error: "provider_down" };
  if (r.status === 401 || r.status === 403) return { ok: false, error: "bad_key" };
  return r.status >= 200 && r.status < 300 ? { ok: true } : { ok: false, error: "provider_refused" };
}

// ---------------------------------------------------------------- the built-in fake provider (tests, test sites): nothing leaves the server
let fakeCounter = 0;
function fakeCreate() { fakeCounter += 1; const id = "fake_" + Date.now().toString(36) + fakeCounter + crypto.randomBytes(3).toString("hex"); return { ok: true, id, url: "https://fake.hitpay.test/checkout/" + id }; }

// ---------------------------------------------------------------- the webhook's signature: Hitpay-Signature = HMAC-SHA256(raw JSON body, the webhook endpoint's salt), hex
// (https://docs.hitpayapp.com/apis/guide/events#validating-webhook). Compared in constant time.
function sign(raw, salt) { return crypto.createHmac("sha256", String(salt)).update(raw).digest("hex"); }
function verifySignature(raw, header, salt) {
  if (!salt || !header) return false;
  const h = String(header).trim().toLowerCase();
  if (!/^[0-9a-f]{64}$/.test(h)) return false;
  const want = Buffer.from(sign(raw, salt), "hex"), got = Buffer.from(h, "hex");
  return got.length === want.length && crypto.timingSafeEqual(got, want);
}

module.exports = { keyEnv, keyConfigured, seal, open, last4, isProduction, environmentAllowed, effectiveEnvironment, apiBase, createPaymentRequest, getPaymentRequest, checkKey, fakeCreate, sign, verifySignature };
