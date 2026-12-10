// WhatsApp (Meta Cloud API) helpers for the centres' OWN WhatsApp Business accounts (T41). Files starting with "_" are not routes on Vercel.
//
// SECRETS. A centre's access token, app secret and webhook verify token are encrypted HERE (AES-256-GCM) before they reach the database, with a key that lives only in
// the Vercel environment variable WHATSAPP_SECRET_KEY (32 random bytes, base64). The database stores ciphertext + a key id + the last four characters ("saved, ends ...1234") and
// nothing in the browser can ever read it back. The ciphertext is bound to its centre and its kind (GCM "additional data"), so a copied row can't be opened as another centre's.
// Nothing here logs a token, a key, a number or a message body. Counts and short codes only.
//   WHATSAPP_SECRET_KEY        base64, exactly 32 bytes (openssl rand -base64 32). Production and Preview use DIFFERENT keys (Preview talks to the DEV project).
//   WHATSAPP_SECRET_KEY_ID     optional label for that key (default "k1"); a new key gets a new id when you rotate.
//   WHATSAPP_SECRET_KEY_PREV / WHATSAPP_SECRET_KEY_PREV_ID   optional: the old key, so secrets saved with it still open while you re-save them (rotation).
//   WHATSAPP_TEST_ALLOW        Preview / local only: numbers (digits, comma separated) a non-production deploy may message. Production sends to any consented number.
//   WHATSAPP_PROVIDER=fake     optional: every send goes to the built-in fake provider (nothing leaves the server); a centre's "test mode" setting does the same for that centre.
//   WHATSAPP_GRAPH_VERSION     optional, default from assets/js/whatsapp-core.js (Meta retires a version after about two years).
"use strict";
const crypto = require("crypto");
const W = require("../assets/js/whatsapp-core.js");

const b64u = (b) => Buffer.from(b).toString("base64").replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
const unb64u = (s) => Buffer.from(String(s).replace(/-/g, "+").replace(/_/g, "/"), "base64");
const isProduction = (env) => (env || process.env).VERCEL_ENV === "production";

// ---------------------------------------------------------------- the key
function keyFrom(b64) {
  if (!b64) return null;
  const k = Buffer.from(String(b64).trim(), "base64");
  return k.length === 32 ? k : null;
}
function keyring(env) {
  env = env || process.env;
  const cur = keyFrom(env.WHATSAPP_SECRET_KEY), prev = keyFrom(env.WHATSAPP_SECRET_KEY_PREV);
  const ring = {};
  if (cur) ring[String(env.WHATSAPP_SECRET_KEY_ID || "k1")] = cur;
  if (prev) ring[String(env.WHATSAPP_SECRET_KEY_PREV_ID || "k0")] = prev;
  return { current: cur ? String(env.WHATSAPP_SECRET_KEY_ID || "k1") : null, ring };
}
const keyConfigured = (env) => !!keyring(env).current;

// "v1.<iv>.<ciphertext+tag>" — ASCII, 20+ characters (the database checks the length)
function seal(plain, org, kind, env) {
  const kr = keyring(env);
  if (!kr.current) throw Object.assign(new Error("no_key"), { code: "no_key" });
  const iv = crypto.randomBytes(12);
  const c = crypto.createCipheriv("aes-256-gcm", kr.ring[kr.current], iv);
  c.setAAD(Buffer.from(String(org) + ":" + String(kind)));
  const ct = Buffer.concat([c.update(String(plain), "utf8"), c.final(), c.getAuthTag()]);
  return { cipher: "v1." + b64u(iv) + "." + b64u(ct), key_id: kr.current, last4: last4(plain) };
}
function open(cipher, keyId, org, kind, env) {
  const kr = keyring(env), key = kr.ring[String(keyId)];
  if (!key) throw Object.assign(new Error("no_key"), { code: "no_key" });
  const m = /^v1\.([A-Za-z0-9_-]+)\.([A-Za-z0-9_-]+)$/.exec(String(cipher || ""));
  if (!m) throw Object.assign(new Error("bad_cipher"), { code: "bad_cipher" });
  const iv = unb64u(m[1]), all = unb64u(m[2]);
  if (iv.length !== 12 || all.length < 17) throw Object.assign(new Error("bad_cipher"), { code: "bad_cipher" });
  try {
    const d = crypto.createDecipheriv("aes-256-gcm", key, iv);
    d.setAAD(Buffer.from(String(org) + ":" + String(kind)));
    d.setAuthTag(all.slice(all.length - 16));
    return Buffer.concat([d.update(all.slice(0, all.length - 16)), d.final()]).toString("utf8");
  } catch (e) { throw Object.assign(new Error("bad_cipher"), { code: "bad_cipher" }); }
}
// the last four characters the screen may show; only characters the database accepts in the tail
function last4(plain) { return String(plain == null ? "" : plain).slice(-4).replace(/[^A-Za-z0-9_.-]/g, ""); }

// ---------------------------------------------------------------- who may a non-production deploy message
// Production sends to any consented number. Everything else (previews, the DEV project, local) only to numbers in WHATSAPP_TEST_ALLOW. Same idea as the email allow-list.
function numberAllowed(to, env) {
  env = env || process.env;
  if (isProduction(env)) return true;
  const d = String(to || "").replace(/[^0-9]/g, "");
  if (!d) return false;
  return String(env.WHATSAPP_TEST_ALLOW || "").split(",").map((x) => x.replace(/[^0-9]/g, "")).filter(Boolean).some((a) => a === d);
}
const forcedFake = (env) => String((env || process.env).WHATSAPP_PROVIDER || "").toLowerCase() === "fake";

// ---------------------------------------------------------------- Meta's Graph API
const graphBase = (env) => "https://graph.facebook.com/" + String((env || process.env).WHATSAPP_GRAPH_VERSION || W.GRAPH_VERSION).replace(/[^a-z0-9.]/gi, "");
async function graph(method, path, token, body, opts) {
  opts = opts || {};
  const f = opts.fetchImpl || fetch, env = opts.env || process.env;
  const headers = { Authorization: "Bearer " + token, Accept: "application/json" };
  if (body) headers["Content-Type"] = "application/json";
  let status = 0, json = null;
  try {
    const r = await f(graphBase(env) + path, { method, headers, body: body ? JSON.stringify(body) : undefined });
    status = r.status; try { json = await r.json(); } catch (e) { json = null; }
  } catch (e) { status = 0; }
  return { status, json };
}
// POST /{phone-number-id}/messages with a template message built by assets/js/whatsapp-core.js buildMessage()
const sendMessage = (phoneNumberId, token, message, opts) => graph("POST", "/" + encodeURIComponent(phoneNumberId) + "/messages", token, message, opts);
// GET the template(s) of a business account by name → [{ name, status, language, rejected_reason }]
async function fetchTemplates(wabaId, token, name, opts) {
  const r = await graph("GET", "/" + encodeURIComponent(wabaId) + "/message_templates?limit=50&fields=name,status,language,rejected_reason&name=" + encodeURIComponent(name), token, null, opts);
  return { status: r.status, list: r.json && Array.isArray(r.json.data) ? r.json.data : null, error: r.json && r.json.error ? r.json.error : null };
}

// ---------------------------------------------------------------- the built-in fake provider (tests, test mode, previews with WHATSAPP_PROVIDER=fake): nothing leaves the server
let fakeCounter = 0;
function fakeSend() { fakeCounter += 1; return { status: 200, json: { messaging_product: "whatsapp", messages: [{ id: "fake." + Date.now().toString(36) + "." + fakeCounter }] } }; }

// ---------------------------------------------------------------- the webhook's signature: X-Hub-Signature-256 = "sha256=" + HMAC-SHA256(raw body, app secret)
function verifySignature(raw, header, appSecret) {
  if (!appSecret || !header) return false;
  const m = /^sha256=([0-9a-f]{64})$/i.exec(String(header).trim());
  if (!m) return false;
  const want = crypto.createHmac("sha256", appSecret).update(raw).digest();
  const got = Buffer.from(m[1], "hex");
  return got.length === want.length && crypto.timingSafeEqual(got, want);
}
function sameText(a, b) { const x = Buffer.from(String(a)), y = Buffer.from(String(b)); return x.length === y.length && crypto.timingSafeEqual(x, y); }

module.exports = { keyring, keyConfigured, seal, open, last4, numberAllowed, forcedFake, isProduction, graphBase, graph, sendMessage, fetchTemplates, fakeSend, verifySignature, sameText };
