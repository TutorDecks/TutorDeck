// The handlers behind the ONE WhatsApp route (api/whatsapp.js). Files starting with "_" are not routes on Vercel. One route, not four: Vercel's Hobby plan allows twelve
// serverless functions and the site already has eleven, so staff actions, Meta's webhook and the job share a single function (vercel.json rewrites give them tidy addresses:
// /api/whatsapp-webhook, /api/whatsapp-cron, /api/whatsapp-send).
//
// STAFF ACTIONS  POST /api/whatsapp?a=<action>   Authorization: Bearer <TutorDeck access token>   body { org_id, ... }
//   send            send what is due for this centre now (anyone who may see the WhatsApp screen; the database decides what may go)
//   secret          the OWNER saves the access token / app secret / verify token: { org_id, kind, value }. Encrypted here, never read back.
//   secret_remove   the OWNER removes one: { org_id, kind }
//   templates       ask Meta which of this centre's templates are approved and tell the database
//   test            the OWNER sends the approved test template to their own number: { org_id, to } (the number is used once and never stored)
// WEBHOOK        /api/whatsapp-webhook?c=<the centre's webhook key>   GET = Meta's verify handshake (the centre's own verify token), POST = delivery reports and replies
//                (X-Hub-Signature-256 is checked with that centre's own app secret; STOP clears the family's consent). Always 200 to a valid call.
// JOB            /api/whatsapp-cron   Authorization: Bearer $CRON_SECRET: plan reminders, refresh template status, send. Also run once a day by api/email-cron.js (Hobby has two crons).
// WHO may do what is decided in the database, as the caller (wa_status / wa_connect_gate start with the same gate as every other screen). The browser never sends a number, a
// template or any text for a family: everything comes out of the database. Nothing here logs a number, a token or a message.
"use strict";
const crypto = require("crypto");
const B = require("./_billing-lib");
const L = require("./_gcal-lib");
const A = require("./_whatsapp-lib");
const R = require("./_whatsapp-run");
const W = require("../assets/js/whatsapp-core.js");

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const SECRET_KINDS = ["access_token", "app_secret", "verify_token"];
const jwtOf = (req) => String(req.headers.authorization || "").replace(/^Bearer\s+/i, "");
const q = (req) => new URL(req.url || "/", "http://x").searchParams;
const gateStatus = (st) => (st.status === 400 || st.status === 403 || st.status === 404 ? 404 : 502);

// ---------------------------------------------------------------- staff actions
async function staff(req, res, action) {
  if (req.method !== "POST") return L.send(res, 405, { error: "method" });
  if (!R.configured()) return L.send(res, 503, { error: "not_configured" });
  const jwt = jwtOf(req), user = await L.getUser(jwt);
  if (!user) return L.send(res, 401, { error: "signed_out" });
  const b = await L.readBody(req), org = String(b.org_id || "");
  if (!UUID.test(org)) return L.send(res, 400, { error: "org" });
  const env = process.env;
  try {
    if (action === "secret" || action === "secret_remove") {
      if (!A.keyConfigured(env)) return L.send(res, 503, { error: "not_configured" });
      const kind = String(b.kind || "");
      if (SECRET_KINDS.indexOf(kind) < 0) return L.send(res, 400, { error: "bad_value" });
      const gate = await L.db(jwt, "POST", "rpc/wa_connect_gate", { p_org: org });          // the OWNER only (the database decides)
      if (!gate.ok) return L.send(res, gateStatus(gate) === 404 ? 403 : 502, { error: gateStatus(gate) === 404 ? "not_allowed" : "send_failed" });
      if (action === "secret_remove") {
        await R.rpc("wa_secret_remove", { p_org: org, p_actor: user.id, p_kind: kind });
        return L.send(res, 200, { ok: true, kind, saved: false });
      }
      const value = typeof b.value === "string" ? b.value.trim() : "";
      if (value.length < 8 || value.length > 600 || /\s/.test(value)) return L.send(res, 400, { error: "bad_value" });
      const sealed = A.seal(value, org, kind, env);
      const r = await R.rpc("wa_secret_save", { p_org: org, p_actor: user.id, p_kind: kind, p_cipher: sealed.cipher, p_key_id: sealed.key_id, p_last4: sealed.last4 });
      console.log("whatsapp secret", org, kind);                                            // ids only: never the value or the ciphertext
      return L.send(res, 200, { ok: true, kind, saved: true, ends: r && r.ends });
    }
    // the rest start with the screen's own gate (a centre owner, or staff with a permission; everyone else gets "not found")
    const st = await L.db(jwt, "POST", "rpc/wa_status", { p_org: org });
    if (!st.ok) return L.send(res, gateStatus(st) === 404 ? 404 : 502, { error: gateStatus(st) === 404 ? "not_found" : "status_failed" });
    if (action === "send") {
      try { await R.rpc("wa_plan", { p_org: org, p_dry: false }); } catch (e) { /* planned again at the next run; sending what is queued matters more */ }
      const out = await R.drain({ org, origin: R.linkOrigin(req), budgetMs: 20000, max: 60 });
      const after = await L.db(jwt, "POST", "rpc/wa_status", { p_org: org });
      console.log("whatsapp-send", org, out.claimed, out.sent);
      return L.send(res, 200, Object.assign({ ok: true, queue: after.ok ? after.data : st.data }, out));
    }
    if (action === "templates") {
      // test mode (or a test site) never talks to Meta: say so plainly instead of pretending a check happened
      if (!!(await R.rpc("wa_test_mode", { p_org: org })) || A.forcedFake(env)) return L.send(res, 200, { ok: true, test_mode: true, statuses: {} });
      const r = await R.checkTemplates(org, { withTest: true, env });
      if (!r.ok) return L.send(res, 200, { ok: false, error: r.error });
      return L.send(res, 200, { ok: true, statuses: r.statuses });
    }
    if (action === "test") {
      const gate = await L.db(jwt, "POST", "rpc/wa_connect_gate", { p_org: org });
      if (!gate.ok) return L.send(res, 403, { error: "not_allowed" });
      const to = W.waNumber(b.to);
      if (!to) return L.send(res, 400, { error: "bad_number" });
      const testMode = !!(await R.rpc("wa_test_mode", { p_org: org }));
      let outcome, words, detail = null, mid = null;
      if (testMode || A.forcedFake(env)) {
        outcome = "test_sent"; mid = A.fakeSend().json.messages[0].id;
        words = "Test mode is on, so nothing was really sent. Turn test mode off in the settings to send a real message to your phone.";
      } else if (!A.numberAllowed(to, env)) {
        outcome = "failed"; detail = "preview";
        words = "This is a test site: it only messages numbers on its allowed list, never a real phone.";
      } else {
        const conn = await R.rpc("wa_conn_for_org", { p_org: org });
        if (!conn) return L.send(res, 200, { ok: false, error: "no_connection", words: W.errorText("no_connection") });
        const tok = await R.accessToken(org, new Map(), env);
        if (!tok) return L.send(res, 200, { ok: false, error: "no_token", words: W.errorText("no_token") });
        const o = await L.db(jwt, "GET", "organisations?select=trading_name&id=eq." + org);
        const centre = (o.ok && o.data && o.data[0] && o.data[0].trading_name) || "your centre";
        const msg = W.buildMessage({ to, template: { name: W.TEMPLATES.test.name, language: W.TEMPLATES.test.language }, var_order: W.TEMPLATES.test.vars, fields: { centre } }, null);
        const r = await A.sendMessage(conn.phone_number_id, tok, msg, { env });
        const c = W.classifyMeta(r.status, r.json);
        outcome = c.outcome === "sent" ? "sent" : "failed"; detail = c.detail; mid = c.messageId || null;
        words = c.outcome === "sent" ? "Sent. Check your phone: you should get “Hello from " + centre + "” within a minute." : c.words;
        if (c.detail === "template_missing" || c.detail === "bad_request") words += " (The test message uses the template “" + W.TEMPLATES.test.name + "”: create and submit it in Meta first, then wait for it to be approved.)";
      }
      await R.rpc("wa_note_test", { p_org: org, p_actor: user.id, p_to: to, p_outcome: outcome, p_detail: detail, p_message_id: mid });
      return L.send(res, 200, { ok: outcome !== "failed", outcome, words, detail });
    }
    return L.send(res, 400, { error: "action" });
  } catch (e) {
    console.error("whatsapp", action, e && e.code || e && e.status || "error");
    return L.send(res, 502, { error: "send_failed" });
  }
}

// ---------------------------------------------------------------- Meta's webhook
async function secretOf(org, kind, env) {
  try { const row = await R.rpc("wa_secret_read", { p_org: org, p_kind: kind }); return row && row.cipher ? A.open(row.cipher, row.key_id, org, kind, env) : null; } catch (e) { return null; }
}
async function webhook(req, res) {
  const env = process.env, p = q(req), key = String(p.get("c") || "");
  if (!R.configured() || !A.keyConfigured(env)) return L.send(res, 503, { error: "not_configured" });
  const hit = /^[0-9a-f]{16,64}$/i.test(key) ? await R.rpc("wa_conn_lookup", { p_hook_key: key }).catch(() => null) : null;
  if (req.method === "GET") {                                                  // Meta's "verify this address" handshake, with THIS centre's own verify token
    const tok = hit ? await secretOf(hit.org_id, "verify_token", env) : null;
    const given = String(p.get("hub.verify_token") || ""), challenge = String(p.get("hub.challenge") || "");
    if (hit && tok && p.get("hub.mode") === "subscribe" && A.sameText(given, tok) && /^[A-Za-z0-9_.~-]{1,200}$/.test(challenge)) {
      res.statusCode = 200; res.setHeader("Content-Type", "text/plain"); res.setHeader("Cache-Control", "no-store"); return res.end(challenge);
    }
    return L.send(res, 403, { error: "forbidden" });
  }
  if (req.method !== "POST") return L.send(res, 405, { error: "method" });
  const raw = await B.rawBody(req);
  const app = hit ? await secretOf(hit.org_id, "app_secret", env) : null;
  if (!hit || !app || !A.verifySignature(raw, req.headers["x-hub-signature-256"], app)) return L.send(res, 401, { error: "signature" });
  let ev; try { ev = JSON.parse(raw.toString("utf8")); } catch (e) { return L.send(res, 400, { error: "json" }); }
  let delivery = 0, stopped = 0;
  for (const en of (ev && Array.isArray(ev.entry) ? ev.entry : []).slice(0, 20)) {
    for (const ch of (Array.isArray(en.changes) ? en.changes : []).slice(0, 20)) {
      const v = ch && ch.value; if (!v || (v.metadata && String(v.metadata.phone_number_id) !== String(hit.phone_number_id))) continue;     // not this centre's number
      for (const s of (Array.isArray(v.statuses) ? v.statuses : []).slice(0, 100)) {
        const code = s.errors && s.errors[0] && s.errors[0].code != null ? String(s.errors[0].code) : null;
        try { if (await R.rpc("wa_mark_delivery", { p_org: hit.org_id, p_message_id: String(s.id || "").slice(0, 200), p_status: String(s.status || ""), p_code: code })) delivery++; } catch (e) { console.error("whatsapp-webhook", e && e.status || "error"); }
      }
      for (const m of (Array.isArray(v.messages) ? v.messages : []).slice(0, 100)) {
        const text = m.type === "text" && m.text ? m.text.body : m.type === "button" && m.button ? m.button.text : "";
        if (W.isStop(text)) { try { stopped += Number(await R.rpc("wa_optout", { p_org: hit.org_id, p_wa_id: String(m.from || "") })) || 0; } catch (e) { console.error("whatsapp-webhook", e && e.status || "error"); } }
      }
    }
  }
  return L.send(res, 200, { ok: true, delivery, stopped });
}

// ---------------------------------------------------------------- the job
function cronAuthorised(req) {
  const secret = process.env.CRON_SECRET || "";
  if (secret.length < 16) return false;
  const got = Buffer.from(String(req.headers.authorization || "")), want = Buffer.from("Bearer " + secret);
  return got.length === want.length && crypto.timingSafeEqual(got, want);
}
// For every centre that uses WhatsApp: plan the reminders that have come due, refresh the template status of what is switched on (a held message is released when Meta approves its
// template), then send what is due within every cap. dry = count what would be planned and send nothing. Counts only.
async function cronRun(opts) {
  opts = opts || {};
  const out = { dry: !!opts.dry, centres: 0, lessons_planned: 0, overdue_planned: 0, templates_checked: 0, failed_centres: 0, send: null };
  const orgs = (await R.rpc("wa_active_orgs")) || [];
  for (const o of orgs) {
    out.centres++;
    try {
      const plan = await R.rpc("wa_plan", { p_org: o.org_id, p_dry: !!opts.dry });
      out.lessons_planned += Number(plan && plan.lessons) || 0; out.overdue_planned += Number(plan && plan.overdue) || 0;
      if (!opts.dry && A.keyConfigured(opts.env || process.env)) {
        const list = (await R.rpc("wa_template_plan", { p_org: o.org_id })) || [];
        const stale = list.filter((t) => t.enabled && (t.status !== "approved" || !t.checked_at || Date.now() - new Date(t.checked_at).getTime() > 24 * 3600 * 1000)).map((t) => t.kind);
        if (stale.length) { const r = await R.checkTemplates(o.org_id, { kinds: stale, env: opts.env }); if (r.ok) out.templates_checked += stale.length; }
      }
    } catch (e) { out.failed_centres++; }
  }
  if (!opts.dry) out.send = await R.drain({ org: null, origin: opts.origin, budgetMs: opts.budgetMs || 40000, max: opts.max || 200, env: opts.env, fetchImpl: opts.fetchImpl });
  return out;
}
async function cron(req, res) {
  if (req.method !== "GET" && req.method !== "POST") return L.send(res, 405, { error: "method" });
  if (!R.configured() || (process.env.CRON_SECRET || "").length < 16) return L.send(res, 503, { error: "not_configured" });
  if (!cronAuthorised(req)) return L.send(res, 401, { error: "unauthorised" });
  const dry = q(req).get("dry") === "1";
  try {
    const out = await cronRun({ dry, origin: R.linkOrigin(null) });
    console.log("whatsapp-cron", out.centres, out.lessons_planned + out.overdue_planned, out.send ? out.send.sent : 0);
    return L.send(res, 200, out);
  } catch (e) {
    console.error("whatsapp-cron", e && e.status || "error");
    return L.send(res, 502, { error: "job_failed" });
  }
}

async function handle(req, res) {
  const a = q(req).get("a") || "";
  if (a === "webhook") return webhook(req, res);
  if (a === "cron") return cron(req, res);
  if (["send", "secret", "secret_remove", "templates", "test"].indexOf(a) >= 0) return staff(req, res, a);
  return L.send(res, 404, { error: "not_found" });
}

module.exports = { handle, staff, webhook, cron, cronRun, cronAuthorised };
