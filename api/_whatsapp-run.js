// Sending the WhatsApp queue — shared by api/_whatsapp-api.js (staff pressed Send / opened the screen) and the daily / hourly job. Files starting with "_" are not routes on Vercel.
//
// Every rule about WHO may be messaged WHEN lives in the database (db/migration_whatsapp.sql): wa_claim() keeps to each centre's daily and hourly caps and quiet hours, checks
// everything AGAIN at this moment (consent, paid since, cancelled, template approved, connected) and hands out only what may go. This file: takes a small batch, writes each
// message as an approved TEMPLATE message (assets/js/whatsapp-core.js buildMessage(): never free text), sends it to Meta with THAT centre's own token, and tells the database what
// happened (wa_complete()).
//   * A non-production deploy only messages numbers in WHATSAPP_TEST_ALLOW; any other message is closed as "blocked_preview". Test mode (a centre setting) and WHATSAPP_PROVIDER=fake use
//     the built-in fake provider: nothing leaves the server, the log says "test_sent".
//   * A message is never sent twice: it is "sending" in the database from the moment it is handed out, and only completed once.
//   * Meta refuses a centre's token: that centre's run STOPS (its other messages go back for two hours); other centres carry on. Nothing is marked bad because of it.
//   * Nothing here logs a number, a token or a message. Counts only.
"use strict";
const B = require("./_billing-lib");
const L = require("./_gcal-lib");
const E = require("./_email-run");
const A = require("./_whatsapp-lib");
const W = require("../assets/js/whatsapp-core.js");

const BATCH = 10;
const STAGGER_MS = 80;                      // a gentle stream, not a burst
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const serviceKey = () => process.env.SUPABASE_SERVICE_ROLE_KEY || "";
const configured = () => !!(B.SUPABASE_URL && serviceKey());
const rpc = E.rpc;
const linkOrigin = E.linkOrigin;

// the centre's access token, opened (null when it isn't saved or can't be opened with this deploy's key)
async function accessToken(org, cache, env) {
  if (cache.has(org)) return cache.get(org);
  let tok = null;
  try {
    const row = await rpc("wa_secret_read", { p_org: org, p_kind: "access_token" });
    if (row && row.cipher) tok = A.open(row.cipher, row.key_id, org, "access_token", env);
  } catch (e) { tok = null; }
  cache.set(org, tok);
  return tok;
}

// Send what is due. opts: { org (uuid | null = every centre), origin, budgetMs, max, env, fetchImpl, sleep }.  Returns counts only.
async function drain(opts) {
  opts = opts || {};
  const env = opts.env || process.env, started = Date.now(), budget = opts.budgetMs || 20000, maxTotal = opts.max || 100;
  const out = { claimed: 0, sent: 0, test: 0, retried: 0, failed: 0, invalid: 0, blocked: 0, stopped: null };
  const tokens = new Map(), halted = new Set();
  const complete = (it, outcome, detail, messageId, delay) =>
    rpc("wa_complete", { p_queue: it.queue_id, p_outcome: outcome, p_detail: detail || null, p_message_id: messageId || null, p_to: it.to, p_delay_minutes: delay || null });
  while (out.claimed < maxTotal && Date.now() - started < budget) {
    const items = await rpc("wa_claim", { p_org: opts.org || null, p_max: Math.min(BATCH, maxTotal - out.claimed) });
    if (!Array.isArray(items) || !items.length) break;
    out.claimed += items.length;
    for (let i = 0; i < items.length; i++) {
      const it = items[i];
      if (halted.has(it.org_id)) { await complete(it, "retry", "token_invalid", null, 120); out.retried++; continue; }
      if (!it.test_mode && !A.forcedFake(env) && !A.numberAllowed(it.to, env)) { await complete(it, "blocked_preview"); out.blocked++; continue; }
      let res, fake = !!it.test_mode || A.forcedFake(env);
      if (fake) res = A.fakeSend(it);
      else {
        const tok = await accessToken(it.org_id, tokens, env);
        if (!tok) { await complete(it, "retry", "token_invalid", null, 120); out.retried++; halted.add(it.org_id); out.stopped = "no_token"; continue; }
        res = await A.sendMessage(it.phone_number_id, tok, W.buildMessage(it, opts.origin), { fetchImpl: opts.fetchImpl, env });
      }
      const c = W.classifyMeta(res.status, res.json);
      if (c.fatal) { await complete(it, "retry", c.detail, null, c.delayMinutes || 120); out.retried++; halted.add(it.org_id); out.stopped = "meta_fatal"; continue; }
      if (c.outcome === "sent") { await complete(it, fake ? "test_sent" : "sent", null, c.messageId); if (fake) out.test++; else out.sent++; }
      else if (c.outcome === "retry") { await complete(it, "retry", c.detail, null, c.delayMinutes); out.retried++; }
      else if (c.outcome === "invalid") { await complete(it, "invalid", c.detail); out.invalid++; }
      else { await complete(it, "failed", c.detail); out.failed++; }
      if (i < items.length - 1 && !fake) await (opts.sleep || sleep)(STAGGER_MS);
    }
  }
  return out;
}

// Ask Meta for the status of a centre's templates and tell the database. opts.kinds = the message types to look at (default: the ones switched on, plus the test message when
// opts.withTest). Returns the statuses only.
async function checkTemplates(org, opts) {
  opts = opts || {};
  const env = opts.env || process.env;
  const conn = await rpc("wa_conn_for_org", { p_org: org });
  if (!conn) return { ok: false, error: "no_connection" };
  const tok = await accessToken(org, new Map(), env);
  if (!tok) return { ok: false, error: "no_token" };
  const plan = (await rpc("wa_template_plan", { p_org: org })) || [];
  const want = plan.filter((t) => opts.kinds ? opts.kinds.indexOf(t.kind) >= 0 : (t.enabled || (opts.withTest && t.kind === "test")));
  const out = {};
  for (const t of want) {
    const r = await A.fetchTemplates(conn.business_account_id, tok, t.name, { fetchImpl: opts.fetchImpl, env });
    let status = "missing", detail = null;
    if (r.error) { status = "unchecked"; detail = r.error.code === 190 ? "token_invalid" : "meta_" + String(r.error.code || r.status); }
    else if (r.list) {
      const hit = r.list.filter((x) => x.name === t.name && String(x.language) === String(t.language))[0];
      if (hit) { status = W.templateStatus(hit.status); detail = hit.rejected_reason && hit.rejected_reason !== "NONE" ? String(hit.rejected_reason).toLowerCase().replace(/_/g, " ").slice(0, 100) : null; }
      else if (r.list.some((x) => x.name === t.name)) { status = "missing"; detail = "language"; }
    } else { status = "unchecked"; detail = r.status ? "http_" + r.status : "network"; }
    out[t.kind] = { status, detail };
    if (status !== "unchecked") await rpc("wa_template_upsert", { p_org: org, p_kind: t.kind, p_meta_name: t.name, p_language: t.language, p_status: status, p_detail: detail });
  }
  return { ok: true, statuses: out };
}

module.exports = { configured, serviceKey, rpc, linkOrigin, accessToken, drain, checkTemplates, BATCH };
