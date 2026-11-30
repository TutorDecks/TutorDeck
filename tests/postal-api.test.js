// Postcode → address through our server (OneMap's search answers 401 without a token since late 2026). node --test tests/postal-api.test.js
"use strict";
const test = require("node:test");
const assert = require("node:assert");
const fs = require("fs"), path = require("path");
const ROOT = path.resolve(__dirname, "..");
const O = require("../api/_onemap-lib.js");

function resp(status, body) {
  return { ok: status >= 200 && status < 300, status, json: async () => body, text: async () => JSON.stringify(body) };
}
function env(vars, fn) {
  const keep = {}; for (const k of ["ONEMAP_EMAIL", "ONEMAP_PASSWORD", "ONEMAP_TOKEN"]) { keep[k] = process.env[k]; delete process.env[k]; }
  Object.assign(process.env, vars); O._reset();
  return Promise.resolve().then(fn).finally(() => { for (const k in keep) { if (keep[k] === undefined) delete process.env[k]; else process.env[k] = keep[k]; } O._reset(); });
}
const FOUND = { found: 1, results: [{ ADDRESS: "228 HOUGANG STREET 21 SINGAPORE 530228", POSTAL: "530228" }, { ADDRESS: "228 SERANGOON AVENUE 4 SINGAPORE 550228", POSTAL: "550228" }] };

test("cleanCode keeps exactly six digits", () => {
  assert.strictEqual(O.cleanCode("550228"), "550228");
  assert.strictEqual(O.cleanCode("S 550 228"), "550228");
  assert.strictEqual(O.cleanCode("55022"), null);
  assert.strictEqual(O.cleanCode("5502281"), null);
  assert.strictEqual(O.cleanCode(null), null);
});

test("pickAddress prefers the result with the asked postal code, skips NIL, title-cases", () => {
  assert.deepStrictEqual(O.pickAddress(FOUND, "550228"), { address: "228 Serangoon Avenue 4 Singapore 550228" });
  assert.deepStrictEqual(O.pickAddress({ results: [{ ADDRESS: "NIL", POSTAL: "1" }] }, "1"), null);
  assert.strictEqual(O.pickAddress({ found: 0, results: [] }, "123456"), null);
  assert.strictEqual(O.pickAddress({ message: "Unauthorized" }, "123456"), null);
});

test("not configured without credentials", () => env({}, () => { assert.strictEqual(O.configured(), false); }));

test("token: fetched once with email + password, sent as Authorization, reused while valid", () => env({ ONEMAP_EMAIL: "a@b.c", ONEMAP_PASSWORD: "pw" }, async () => {
  const calls = [];
  const f = async (url, opt) => {
    calls.push([url, opt]);
    if (/getToken/.test(url)) return resp(200, { access_token: "T1", expiry_timestamp: String(Math.floor(Date.now() / 1000) + 3 * 86400) });
    assert.strictEqual(opt.headers.Authorization, "T1");
    return resp(200, FOUND);
  };
  assert.deepStrictEqual(await O.lookup("550228", f), { status: "ok", address: "228 Serangoon Avenue 4 Singapore 550228" });
  await O.lookup("550228", f);
  assert.strictEqual(calls.filter((c) => /getToken/.test(c[0])).length, 1, "token reused");
  const body = JSON.parse(calls[0][1].body);
  assert.deepStrictEqual(body, { email: "a@b.c", password: "pw" });
}));

test("token: refreshed when it is about to expire, and once after a 401", () => env({ ONEMAP_EMAIL: "a@b.c", ONEMAP_PASSWORD: "pw" }, async () => {
  let n = 0, searches = 0;
  const f = async (url, opt) => {
    if (/getToken/.test(url)) { n++; return resp(200, { access_token: "T" + n, expiry_timestamp: String(Math.floor(Date.now() / 1000) + (n === 1 ? 600 : 86400)) }); }
    searches++;
    return opt.headers.Authorization === "T2" ? resp(200, FOUND) : resp(401, { message: "Unauthorized" });
  };
  const r = await O.lookup("550228", f);
  assert.strictEqual(r.status, "ok");
  assert.ok(n >= 2, "a token expiring within the hour is replaced");
}));

test("lookup: 401 twice → failed (never 'not found'); 429 → limited; no results → not_found", () => env({ ONEMAP_EMAIL: "a@b.c", ONEMAP_PASSWORD: "pw" }, async () => {
  const tok = async (url) => resp(200, { access_token: "T", expiry_timestamp: String(Math.floor(Date.now() / 1000) + 86400) });
  assert.deepStrictEqual(await O.lookup("550228", async (u, o) => /getToken/.test(u) ? tok(u) : resp(401, { message: "Unauthorized" })), { status: "failed" });
  O._reset();
  assert.deepStrictEqual(await O.lookup("550228", async (u, o) => /getToken/.test(u) ? tok(u) : resp(429, {})), { status: "limited" });
  O._reset();
  assert.deepStrictEqual(await O.lookup("999999", async (u, o) => /getToken/.test(u) ? tok(u) : resp(200, { found: 0, results: [] })), { status: "not_found" });
  O._reset();
  await assert.rejects(O.lookup("550228", async (u) => resp(404, { error: "User is not registered in system." })), (e) => e.code === "auth_failed");
}));

test("route: rides on api/gcal.js via a rewrite; Vercel Hobby's 12-function limit is kept", () => {
  const v = JSON.parse(fs.readFileSync(path.join(ROOT, "vercel.json"), "utf8"));
  assert.ok(v.rewrites.some((r) => r.source === "/api/postal" && r.destination === "/api/gcal?a=postal"));
  const fns = fs.readdirSync(path.join(ROOT, "api")).filter((f) => f.endsWith(".js") && !f.startsWith("_"));
  assert.ok(fns.length <= 12, "api/ has " + fns.length + " functions (Hobby allows 12): " + fns.join(", "));
  assert.ok(!fs.existsSync(path.join(ROOT, "api/postal.js")), "no separate api/postal.js function");
  const g = fs.readFileSync(path.join(ROOT, "api/gcal.js"), "utf8");
  assert.ok(/a === "postal"\) return Postal\(req, res\)/.test(g) && g.indexOf('a === "postal"') < g.indexOf("L.configured()"), "postal is handled before the Google checks");
});

test("handler: GET only, signed-in only, six-digit code, maps outcomes to status codes", () => env({ ONEMAP_EMAIL: "a@b.c", ONEMAP_PASSWORD: "pw" }, async () => {
  const L = require("../api/_gcal-lib.js");
  const realUser = L.getUser, realLookup = O.lookup;
  const run = async (req) => { let out = {}; const res = { setHeader() {}, end(b) { out.body = JSON.parse(b); } }; await require("../api/_postal-run.js")(req, res); out.status = res.statusCode; return out; };
  try {
    L.getUser = async (jwt) => (jwt === "good" ? { id: "u1" } : null);
    assert.strictEqual((await run({ method: "POST", headers: {}, query: { code: "550228" } })).status, 405);
    assert.strictEqual((await run({ method: "GET", headers: {}, query: { code: "550228" } })).status, 401);
    assert.strictEqual((await run({ method: "GET", headers: { authorization: "Bearer good" }, query: { code: "55" } })).status, 400);
    O.lookup = async () => ({ status: "ok", address: "1 Test Road" });
    assert.deepStrictEqual(await run({ method: "GET", headers: { authorization: "Bearer good" }, query: { code: "550228" } }), { status: 200, body: { address: "1 Test Road" } });
    O.lookup = async () => ({ status: "not_found" });
    assert.strictEqual((await run({ method: "GET", headers: { authorization: "Bearer good" }, query: { code: "999999" } })).status, 404);
    O.lookup = async () => ({ status: "failed" });
    assert.strictEqual((await run({ method: "GET", headers: { authorization: "Bearer good" }, query: { code: "550228" } })).status, 502);
  } finally { L.getUser = realUser; O.lookup = realLookup; }
}));

test("browser: TL.postalLookup calls /api/postal with the sign-in token and never blames the code for a broken lookup", () => {
  const s = fs.readFileSync(path.join(ROOT, "assets/js/app.js"), "utf8");
  const fn = s.slice(s.indexOf("async function postalLookup"), s.indexOf("// Wire the in-field search icon"));
  assert.ok(/fetch\("\/api\/postal\?code=" \+ code, \{ headers: \{ Authorization: "Bearer " \+ jwt \} \}\)/.test(fn));
  assert.ok(!/onemap\.gov\.sg/.test(fn), "the browser no longer calls OneMap directly");
  assert.ok(/r\.status === 404\) return \{ error: "No address found/.test(fn), "only a real 404 says 'No address found'");
});
