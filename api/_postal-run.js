// Singapore postal code → address — GET /api/postal?code=550228   Authorization: Bearer <TutorDeck access token>
// Not a function of its own (Vercel Hobby allows 12 and all are used): vercel.json rewrites /api/postal to /api/gcal?a=postal, and api/gcal.js hands it here.
// Used by the magnifier in the student Location field (TL.postalLookup in assets/js/app.js). OneMap's search now needs a token, which must stay on the
// server, so the browser asks here instead of calling OneMap. Signed-in TutorDeck users only (keeps our OneMap quota for our own users).
// Answers: 200 { address } | 400 { error: "code" } | 401 signed_out | 404 not_found | 405 | 429 limited | 502 lookup_failed | 503 not_configured
// Env (Vercel, server only): ONEMAP_EMAIL + ONEMAP_PASSWORD (see api/_onemap-lib.js), plus the usual SUPABASE_URL for the sign-in check.
"use strict";
const L = require("./_gcal-lib");
const O = require("./_onemap-lib");

module.exports = async function (req, res) {
  if (req.method !== "GET") return L.send(res, 405, { error: "method" });
  if (!O.configured()) return L.send(res, 503, { error: "not_configured" });
  const jwt = String(req.headers.authorization || "").replace(/^Bearer\s+/i, "");
  const user = await L.getUser(jwt).catch(() => null);
  if (!user) return L.send(res, 401, { error: "signed_out" });
  const q = (req.query && req.query.code) || new URL(req.url, "http://x").searchParams.get("code");
  const code = O.cleanCode(q);
  if (!code) return L.send(res, 400, { error: "code" });
  try {
    const r = await O.lookup(code);
    if (r.status === "ok") return L.send(res, 200, { address: r.address });
    if (r.status === "not_found") return L.send(res, 404, { error: "not_found" });
    if (r.status === "limited") return L.send(res, 429, { error: "limited" });
    return L.send(res, 502, { error: "lookup_failed" });
  } catch (e) {
    return L.send(res, e && e.code === "not_configured" ? 503 : 502, { error: e && e.code === "not_configured" ? "not_configured" : "lookup_failed" });
  }
};
