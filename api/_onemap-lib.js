// OneMap (Singapore Land Authority) address search, server side. Since late 2026 the search API answers 401 {"message":"Unauthorized"} without a token,
// so the browser can no longer call it directly (TL.postalLookup now calls /api/postal). Tokens come from POST /api/auth/post/getToken with the
// account's email + password, are valid for 3 days and do NOT renew themselves, so this module keeps one in memory and fetches a fresh one before it expires
// (or once more after a 401). Env (Vercel, server only): ONEMAP_EMAIL + ONEMAP_PASSWORD (preferred), or ONEMAP_TOKEN (a pasted token: works for at most
// 3 days, for a quick test only). Never send these to the browser. Docs: https://www.onemap.gov.sg/apidocs/authentication and /apidocs/search
"use strict";

const BASE = "https://www.onemap.gov.sg";
const MARGIN_S = 60 * 60;          // treat a token as expired an hour early

function configured() {
  return !!((process.env.ONEMAP_EMAIL && process.env.ONEMAP_PASSWORD) || process.env.ONEMAP_TOKEN);
}

// "550 228", "S550228", "550228 " → "550228"; anything that isn't exactly six digits → null
function cleanCode(v) {
  const d = String(v == null ? "" : v).replace(/\D/g, "");
  return d.length === 6 ? d : null;
}

function titleCase(s) {
  return String(s || "").toLowerCase().replace(/\b([a-z])/g, (m, c) => c.toUpperCase());
}

// OneMap's answer → { address } or null. Prefers the result whose POSTAL is the code asked for; ignores "NIL" addresses.
function pickAddress(data, code) {
  const list = (data && Array.isArray(data.results)) ? data.results : [];
  const ok = list.filter((r) => r && r.ADDRESS && String(r.ADDRESS).indexOf("NIL") === -1);
  const best = ok.filter((r) => String(r.POSTAL || "") === code)[0] || ok[0];
  return best ? { address: titleCase(best.ADDRESS) } : null;
}

let cache = { token: null, exp: 0 };        // exp = unix seconds
function now() { return Math.floor(Date.now() / 1000); }
function _reset() { cache = { token: null, exp: 0 }; }   // tests

async function getToken(fetchFn, force) {
  const f = fetchFn || fetch;
  if (!force && cache.token && cache.exp - MARGIN_S > now()) return cache.token;
  if (process.env.ONEMAP_EMAIL && process.env.ONEMAP_PASSWORD) {
    const r = await f(BASE + "/api/auth/post/getToken", { method: "POST", headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ email: process.env.ONEMAP_EMAIL, password: process.env.ONEMAP_PASSWORD }) });
    if (!r.ok) throw Object.assign(new Error("onemap_auth_" + r.status), { code: "auth_failed" });
    const d = await r.json().catch(() => ({}));
    if (!d || !d.access_token) throw Object.assign(new Error("onemap_auth_empty"), { code: "auth_failed" });
    const exp = parseInt(d.expiry_timestamp, 10);
    cache = { token: d.access_token, exp: isFinite(exp) && exp > 0 ? exp : now() + 3 * 24 * 3600 };
    return cache.token;
  }
  if (process.env.ONEMAP_TOKEN) return process.env.ONEMAP_TOKEN;
  throw Object.assign(new Error("onemap_not_configured"), { code: "not_configured" });
}

// → { status: "ok", address } | { status: "not_found" } | { status: "limited" } | { status: "failed" }
async function lookup(code, fetchFn) {
  const f = fetchFn || fetch;
  const url = BASE + "/api/common/elastic/search?searchVal=" + code + "&returnGeom=N&getAddrDetails=Y&pageNum=1";
  for (let attempt = 0; attempt < 2; attempt++) {
    const token = await getToken(f, attempt > 0);
    const r = await f(url, { headers: { Authorization: token } });
    if (r.status === 401 || r.status === 403) { if (attempt === 0 && process.env.ONEMAP_EMAIL) continue; return { status: "failed" }; }
    if (r.status === 429) return { status: "limited" };
    if (!r.ok) return { status: "failed" };
    const d = await r.json().catch(() => null);
    const a = pickAddress(d, code);
    return a ? { status: "ok", address: a.address } : { status: "not_found" };
  }
  return { status: "failed" };
}

module.exports = { configured, cleanCode, titleCase, pickAddress, getToken, lookup, _reset };
