// The handlers behind the online-payment addresses. Files starting with "_" are not routes on Vercel. Vercel's Hobby plan allows twelve serverless functions and the site already has twelve, so
// this rides on api/gcal.js exactly as the postal-code lookup does (api/gcal.js: `a === "hitpay"` before the Google checks); vercel.json rewrites give the tidy addresses:
// /api/hitpay-link, /api/hitpay-webhook and /api/hitpay (the owner's actions, ?h=<action>).
//
// LINK         POST /api/hitpay-link   body { token }  (a family, from the secret link on their invoice page: the token is the proof) or { invoice_id } with  Authorization: Bearer <staff token>
//              → makes (or reuses) ONE payment request at the centre's own HitPay account for the invoice's balance now → { ok, url, amount_cents, reuse, environment, methods }.
//              Who may: decided in the database (pay_token_gate / pay_staff_link_gate). The amount is never sent by the browser.
// WEBHOOK      POST /api/hitpay-webhook?c=<the centre's webhook key>   HitPay calls it when a payment request is paid. The signature (Hitpay-Signature = HMAC-SHA256 of the raw body with THIS
//              centre's webhook salt) is checked; then HitPay's own API is asked about the request (second check, and the amount and payment id are taken from HitPay's answer); then the
//              database records the payment ONCE (pay_gateway_complete → the existing centre_record_payment). Always 200 to a valid call; 503 when we couldn't confirm (HitPay retries).
// OWNER        POST /api/hitpay?h=environment|secret|secret_remove|check|disconnect   Authorization: Bearer <owner token>   body { org_id, ... }
//              The owner's API key and webhook salt are encrypted here (PAYMENTS_SECRET_KEY) and never read back. Only the centre OWNER passes pay_connect_gate.
// TEST SITES   POST /api/hitpay?h=fake_pay  body { token }  (non-production only, only for a centre on the built-in fake provider) plays HitPay's webhook through the SAME verification path.
// Nothing here logs a key, a salt, a card number, a name or a body. Ids and short codes only.
"use strict";
const B = require("./_billing-lib");
const L = require("./_gcal-lib");
const E = require("./_email-run");
const P = require("./_hitpay-lib");
const H = require("../assets/js/hitpay-core.js");

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const SECRET_KINDS = ["api_key", "webhook_salt"];
const jwtOf = (req) => String(req.headers.authorization || "").replace(/^Bearer\s+/i, "");
const q = (req) => new URL(req.url || "/", "http://x").searchParams;
const rpc = E.rpc;
const configured = () => !!(B.SUPABASE_URL && process.env.SUPABASE_SERVICE_ROLE_KEY);
const ownerGateStatus = (st) => (st === 400 || st === 403 || st === 404 ? 403 : 502);

async function secretOf(org, kind, env) {
  try { const row = await rpc("pay_secret_read", { p_org: org, p_kind: kind }); return row && row.cipher ? P.open(row.cipher, row.key_id, org, kind, env) : null; } catch (e) { return null; }
}
const reasonStatus = (r) => (r === "paid" || r === "not_issued" ? 409 : 409);

// ---------------------------------------------------------------- the family's (or staff's) "Pay online" link
async function link(req, res) {
  if (req.method !== "POST") return L.send(res, 405, { error: "method" });
  const env = process.env;
  if (!configured() || !P.keyConfigured(env)) return L.send(res, 503, { error: "not_configured" });
  const b = await L.readBody(req);
  let info = null, by = null;
  try {
    if (b.token != null) {
      if (!UUID.test(String(b.token))) return L.send(res, 404, { error: "not_found" });
      info = await rpc("pay_token_gate", { p_token: String(b.token) });
    } else if (b.invoice_id != null) {
      if (!UUID.test(String(b.invoice_id))) return L.send(res, 404, { error: "not_found" });
      const jwt = jwtOf(req), user = await L.getUser(jwt);
      if (!user) return L.send(res, 401, { error: "signed_out" });
      const g = await L.db(jwt, "POST", "rpc/pay_staff_link_gate", { p_invoice: String(b.invoice_id) });      // AS the caller: the database decides who may read this invoice
      if (!g.ok) return L.send(res, g.status === 400 || g.status === 403 || g.status === 404 ? 404 : 502, { error: g.status === 400 || g.status === 403 || g.status === 404 ? "not_found" : "send_failed" });
      info = g.data; by = user.id;
    } else return L.send(res, 400, { error: "bad_value" });
    if (!info) return L.send(res, 404, { error: "not_found" });
    if (!info.available) return L.send(res, reasonStatus(info.reason), { error: info.reason || "not_connected" });
    if (!P.environmentAllowed(env, info.environment) && !(P.effectiveEnvironment(env, info.environment) === "fake" && !P.isProduction(env))) return L.send(res, 409, { error: "environment" });
    const eff = P.effectiveEnvironment(env, info.environment);
    let r;
    try { r = await rpc("pay_request_reserve", { p_org: info.org_id, p_invoice: info.invoice_id, p_by: by }); }
    catch (e) { return L.send(res, e && e.status === 403 ? 409 : 502, { error: e && e.status === 403 ? "paid" : "send_failed" }); }
    const out = (url, reuse) => L.send(res, 200, { ok: true, url, reuse: !!reuse, amount_cents: r.amount_cents, environment: info.environment, methods: info.methods });
    if (r.reuse) return out(r.checkout_url, true);
    let created;
    if (eff === "fake") created = P.fakeCreate();
    else {
      const key = await secretOf(info.org_id, "api_key", env);
      if (!key) { await rpc("pay_request_fail", { p_id: r.id, p_detail: "no usable key" }); return L.send(res, 503, { error: "not_connected" }); }
      const origin = E.linkOrigin(req);
      created = await P.createPaymentRequest(key, eff, { amount_cents: r.amount_cents, methods: info.methods, reference: r.id, purpose: H.purposeText(info.number, info.centre_name),
        redirect_url: b.token && origin ? origin + "/pay?t=" + String(b.token) : null }, { env });
    }
    if (!created.ok) { await rpc("pay_request_fail", { p_id: r.id, p_detail: created.error }); return L.send(res, 502, { error: created.error }); }
    await rpc("pay_request_finalise", { p_id: r.id, p_hitpay_request_id: created.id, p_checkout_url: created.url });
    console.log("hitpay-link", info.org_id, r.id, eff);                                // ids only
    return out(created.url, false);
  } catch (e) {
    console.error("hitpay-link", e && e.code || e && e.status || "error");
    return L.send(res, 502, { error: "send_failed" });
  }
}

// ---------------------------------------------------------------- HitPay's webhook (and the test-site simulation of it, through the same checks)
// { status, body } — pure of req/res so the fake provider can reuse it
async function processEvent(conn, raw, signature, opts) {
  opts = opts || {};
  const env = opts.env || process.env, org = conn.org_id;
  const salt = await secretOf(org, "webhook_salt", env);
  if (!salt || !P.verifySignature(raw, signature, salt)) { await rpc("pay_event_note", { p_org: org, p_kind: "bad_signature", p_detail: "signature did not match" }).catch(() => {}); return { status: 401, body: { error: "signature" } }; }
  let ev; try { ev = JSON.parse(Buffer.from(raw).toString("utf8")); } catch (e) { return { status: 400, body: { error: "json" } }; }
  if (!ev || typeof ev !== "object" || !ev.id) return { status: 200, body: { ok: true, ignored: true } };
  const status = String(ev.status || "").toLowerCase();
  if (status !== "completed" && status !== "failed") return { status: 200, body: { ok: true, ignored: true } };
  const reqId = String(ev.id).slice(0, 100);
  if (status === "failed") {
    const out = await rpc("pay_gateway_complete", { p_org: org, p_hitpay_request_id: reqId, p_hitpay_payment_id: "failed:" + reqId, p_amount_cents: 1, p_currency: "SGD", p_status: "failed" });
    return { status: 200, body: { ok: true, recorded: false, code: out && out.code } };
  }
  const eff = P.effectiveEnvironment(env, conn.environment);
  const evPay = (Array.isArray(ev.payments) ? ev.payments : []).filter((x) => x && ["succeeded", "completed"].indexOf(String(x.status).toLowerCase()) >= 0)[0] || null;
  let payId = evPay ? String(evPay.id) : null, amountStr = evPay ? evPay.amount : ev.amount, currency = String((evPay && evPay.currency) || ev.currency || "SGD").toUpperCase();
  if (eff !== "fake") {
    // the second check: ask HitPay itself. A signature proves the call came from HitPay's webhook; this proves the request is really paid and says how much, from HitPay's own books.
    const key = await secretOf(org, "api_key", env);
    const g = key ? await P.getPaymentRequest(key, eff, reqId, { env, fetchImpl: opts.fetchImpl }) : { ok: false, error: "no_key" };
    if (!g.ok) { await rpc("pay_event_note", { p_org: org, p_kind: "refused", p_detail: "could not confirm with HitPay: " + g.error }).catch(() => {}); return { status: 503, body: { error: "confirm_failed" } }; }
    if (g.status !== "completed") return { status: 200, body: { ok: true, ignored: true, code: "not_completed" } };
    if (g.payment) { payId = g.payment.id; amountStr = g.payment.amount; currency = g.payment.currency || g.currency || currency; } else { amountStr = g.amount; currency = g.currency || currency; }
  }
  const cents = H.amountToCents(amountStr);
  if (!payId || cents == null) { await rpc("pay_event_note", { p_org: org, p_kind: "refused", p_detail: "payload without a payment id or amount" }).catch(() => {}); return { status: 200, body: { ok: true, recorded: false, code: "bad_payload" } }; }
  const out = await rpc("pay_gateway_complete", { p_org: org, p_hitpay_request_id: reqId, p_hitpay_payment_id: payId.slice(0, 100), p_amount_cents: cents, p_currency: currency, p_status: "completed" });
  console.log("hitpay-webhook", org, reqId, out && out.recorded ? "recorded" : out && out.duplicate ? "duplicate" : out && out.needs_attention ? "attention" : "refused");
  return { status: 200, body: { ok: true, recorded: !!(out && out.recorded), duplicate: !!(out && out.duplicate), needs_attention: !!(out && out.needs_attention) } };
}
async function webhook(req, res) {
  if (req.method !== "POST") return L.send(res, 405, { error: "method" });
  const env = process.env, key = String(q(req).get("c") || "");
  if (!configured() || !P.keyConfigured(env)) return L.send(res, 503, { error: "not_configured" });
  const raw = await B.rawBody(req);
  if (raw.length > 200000) return L.send(res, 413, { error: "too_large" });
  let conn = null;
  try { conn = /^[0-9a-f]{16,64}$/i.test(key) ? await rpc("pay_conn_lookup", { p_hook_key: key }) : null; } catch (e) { return L.send(res, 502, { error: "lookup_failed" }); }
  if (!conn) return L.send(res, 401, { error: "signature" });                                 // an unknown key looks exactly like a bad signature
  if (!P.environmentAllowed(env, conn.environment) && !(P.effectiveEnvironment(env, conn.environment) === "fake" && !P.isProduction(env))) {
    await rpc("pay_event_note", { p_org: conn.org_id, p_kind: "refused", p_detail: "environment " + conn.environment + " is not allowed on this site" }).catch(() => {});
    return L.send(res, 403, { error: "environment" });
  }
  try {
    const out = await processEvent(conn, raw, req.headers["hitpay-signature"], { env });
    return L.send(res, out.status, out.body);
  } catch (e) {
    console.error("hitpay-webhook", e && e.status || "error");
    return L.send(res, 502, { error: "record_failed" });                                    // HitPay retries a non-2xx; the database makes the retry safe
  }
}

// ---------------------------------------------------------------- the owner's actions (and the test-site simulation)
async function owner(req, res, action) {
  if (req.method !== "POST") return L.send(res, 405, { error: "method" });
  const env = process.env;
  if (!configured()) return L.send(res, 503, { error: "not_configured" });
  const jwt = jwtOf(req), user = await L.getUser(jwt);
  if (!user) return L.send(res, 401, { error: "signed_out" });
  const b = await L.readBody(req), org = String(b.org_id || "");
  if (!UUID.test(org)) return L.send(res, 400, { error: "bad_value" });
  try {
    const gate = await L.db(jwt, "POST", "rpc/pay_connect_gate", { p_org: org });          // the OWNER only (the database decides)
    if (!gate.ok) return L.send(res, ownerGateStatus(gate.status), { error: ownerGateStatus(gate.status) === 403 ? "not_allowed" : "send_failed" });
    if (action === "environment") {
      const e = String(b.environment || "");
      if (!P.environmentAllowed(env, e)) return L.send(res, 400, { error: "bad_environment" });
      const r = await L.db(jwt, "POST", "rpc/pay_connection_set", { p_org: org, p_environment: e });
      if (!r.ok) return L.send(res, 502, { error: "send_failed" });
      return L.send(res, 200, { ok: true, environment: e });
    }
    if (action === "disconnect") {
      const r = await L.db(jwt, "POST", "rpc/pay_connection_remove", { p_org: org });
      if (!r.ok) return L.send(res, 502, { error: "send_failed" });
      console.log("hitpay disconnect", org);
      return L.send(res, 200, { ok: true });
    }
    if (action === "secret" || action === "secret_remove") {
      if (!P.keyConfigured(env)) return L.send(res, 503, { error: "not_configured" });
      const kind = String(b.kind || "");
      if (SECRET_KINDS.indexOf(kind) < 0) return L.send(res, 400, { error: "bad_value" });
      if (action === "secret_remove") { await rpc("pay_secret_remove", { p_org: org, p_actor: user.id, p_kind: kind }); return L.send(res, 200, { ok: true, kind, saved: false }); }
      const value = typeof b.value === "string" ? b.value.trim() : "";
      if (!H.secretLooksRight(value)) return L.send(res, 400, { error: "bad_value" });
      const sealed = P.seal(value, org, kind, env);
      const r = await rpc("pay_secret_save", { p_org: org, p_actor: user.id, p_kind: kind, p_cipher: sealed.cipher, p_key_id: sealed.key_id, p_last4: sealed.last4 });
      console.log("hitpay secret", org, kind);                                              // ids only: never the value or the ciphertext
      return L.send(res, 200, { ok: true, kind, saved: true, ends: r && r.ends });
    }
    if (action === "check") {
      const info = await L.db(jwt, "POST", "rpc/pay_connection_get", { p_org: org });
      if (!info.ok || !info.data) return L.send(res, 502, { error: "send_failed" });
      const eff = P.effectiveEnvironment(env, info.data.environment);
      let result;
      if (!info.data.environment) result = "not_connected";
      else if (!P.environmentAllowed(env, info.data.environment) && eff !== "fake") result = "environment";
      else if (!info.data.connected) result = "not_connected";
      else if (eff === "fake") result = "ok";
      else {
        const key = await secretOf(org, "api_key", env);
        const c = key ? await P.checkKey(key, eff, { env }) : { ok: false, error: "bad_key" };
        result = c.ok ? "ok" : c.error;
      }
      await rpc("pay_note_check", { p_org: org, p_actor: user.id, p_result: result });
      return L.send(res, 200, { ok: result === "ok", result, words: result === "ok" ? "HitPay accepted your key." : H.errorText(result) });
    }
    return L.send(res, 400, { error: "action" });
  } catch (e) {
    console.error("hitpay", action, e && e.code || e && e.status || "error");
    return L.send(res, 502, { error: "send_failed" });
  }
}

// a test site only: "pay" an invoice of a centre on the built-in fake provider. The webhook is built, signed with that centre's own salt and run through processEvent(): the same checks and
// the same database function as a real HitPay call, so a browser test proves the whole path. Refused in production, and for any centre that is not on the fake provider.
async function fakePay(req, res) {
  if (req.method !== "POST") return L.send(res, 405, { error: "method" });
  const env = process.env;
  if (P.isProduction(env)) return L.send(res, 404, { error: "not_found" });
  if (!configured() || !P.keyConfigured(env)) return L.send(res, 503, { error: "not_configured" });
  const b = await L.readBody(req);
  if (!UUID.test(String(b.token || ""))) return L.send(res, 404, { error: "not_found" });
  try {
    const info = await rpc("pay_token_gate", { p_token: String(b.token) });
    if (!info || P.effectiveEnvironment(env, info.environment) !== "fake") return L.send(res, 404, { error: "not_found" });
    const r = await rpc("pay_request_reserve", { p_org: info.org_id, p_invoice: info.invoice_id, p_by: null });
    const m = /\/checkout\/(fake_[A-Za-z0-9]+)$/.exec(String(r.checkout_url || ""));
    if (!r.reuse || !m) return L.send(res, 409, { error: "not_found" });                 // pay only a link that was really made
    const salt = await secretOf(info.org_id, "webhook_salt", env);
    if (!salt) return L.send(res, 503, { error: "not_connected" });
    const cents = r.amount_cents, amount = H.centsToAmount(cents);
    const raw = Buffer.from(JSON.stringify({ id: m[1], status: "completed", amount, currency: "SGD", reference_number: r.id, payments: [{ id: "fakepay_" + require("crypto").randomBytes(6).toString("hex"), status: "succeeded", amount, currency: "sgd" }] }));
    const out = await processEvent({ org_id: info.org_id, environment: info.environment }, raw, P.sign(raw, salt), { env });
    return L.send(res, out.status, out.body);
  } catch (e) {
    console.error("hitpay-fake", e && e.status || "error");
    return L.send(res, 502, { error: "send_failed" });
  }
}

async function handle(req, res) {
  const a = q(req).get("h") || "";
  if (a === "webhook") return webhook(req, res);
  if (a === "link") return link(req, res);
  if (a === "fake_pay") return fakePay(req, res);
  if (["environment", "secret", "secret_remove", "check", "disconnect"].indexOf(a) >= 0) return owner(req, res, a);
  return L.send(res, 404, { error: "not_found" });
}

module.exports = { handle, link, webhook, owner, fakePay, processEvent };
