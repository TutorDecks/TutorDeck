// Browser check for Money > Online pay and the family's "Pay online" button (PAY1). Not part of CI: needs Playwright + `python3 tests/server.py 8765`.
//   node tests/centre-online.check.js [screenshot-dir]
// The database functions and /api/hitpay* are replaced by a small in-memory stand-in (tests/sql/pay1_test.sql proves the real functions and tests/hitpay-api.test.js the server),
// because the DEV project does not have db/migration_pay1_hitpay.sql yet. The "provider" is the BUILT-IN FAKE: nothing leaves the machine and nothing is charged.
// Runs on desktop, at 390px and in dark mode. All names and numbers are fake.
// The click-through: the owner connects (environment, write-only secrets: "saved, ends ...1234", never shown) · staff see the status but nothing to change · the list and "dealt with" ·
// not allowed / missing database function · the family's page: Pay online appears only when offered, a test payment turns the invoice to paid by itself, plain errors, the sandbox redirect.
const { chromium } = require("playwright");
const fs = require("fs"), path = require("path");
const ROOT = path.resolve(__dirname, ".."), SC = process.argv[2] || null, BASE = "http://127.0.0.1:8765/";
const STUB = fs.readFileSync(path.join(ROOT, "tests/supabase-stub-signed-in.js"), "utf8"), OUT = fs.readFileSync(path.join(ROOT, "tests/supabase-stub-signed-out.js"), "utf8");
const HOOKUP = `;(function(){var o=window.supabase.createClient;window.supabase.createClient=function(){var c=o.apply(this,arguments);if(window.__override)window.__override(c);return c;};})();`;
let fails = 0; const ok = (c, m) => { console.log((c ? "PASS " : "FAIL ") + m); if (!c) fails++; };
const SOLO = { id: "s1", kind: "solo", trading_name: "Empty Shell" }, C = { id: "c1", kind: "centre", trading_name: "Demo Learning Centre" };
const M = (o, role, permissions) => ({ org_id: o.id, user_id: "u1", role, status: "active", permissions: permissions || [], organisations: o });
const TOKEN = "11111111-1111-4111-8111-111111111111";

function override(cfg) {
  var NOW = new Date().toISOString();
  function fresh() {
    return { env: cfg.env || null, secrets: cfg.secrets || {}, checks: 0, paid: false, linked: false, rows: cfg.rows || [{ id: "r1", invoice_id: "i1", number: "INV-12", family: "Lim Family", amount_cents: 12000, status: "completed", environment: "fake", created_at: NOW, completed_at: NOW, attention: null, resolved_at: null, resolved_note: null, by_family: true },
      { id: "r2", invoice_id: "i2", number: "INV-13", family: "Tan Family", amount_cents: 5000, status: "needs_attention", environment: "fake", created_at: NOW, completed_at: null, attention: "The payment arrived but could not be recorded: INV-13 is already paid in full", resolved_at: null, resolved_note: null, by_family: true },
      { id: "r3", invoice_id: "i3", number: "INV-14", family: "Ong Family", amount_cents: 7000, status: "pending", environment: "fake", created_at: NOW, completed_at: null, attention: null, resolved_at: null, resolved_note: null, by_family: false }] };
  }
  function S() { try { return JSON.parse(localStorage.getItem("__co") || "null") || fresh(); } catch (e) { return fresh(); } }
  function save(s) { localStorage.setItem("__co", JSON.stringify(s)); }
  function res(d, e) { return Promise.resolve({ data: d == null ? null : d, error: e ? { message: e } : null }); }
  function conn(s) {
    var own = cfg.role === "owner", sec = {};
    ["api_key", "webhook_salt"].forEach(function (k) { sec[k] = s.secrets[k] ? (own ? { saved: true, ends: "..." + s.secrets[k], saved_at: NOW } : { saved: true, ends: "" }) : { saved: false }; });
    var ready = !!s.env && !!s.secrets.api_key && !!s.secrets.webhook_salt;
    return { configured: !!s.env, connected: ready, environment: s.env, hook_key: own && s.env ? "0123456789abcdef0123456789abcdef" : null, secrets: sec, can_edit: own, enabled_in_settings: cfg.settingsOn !== false, paynow: true, cards: false, fees: cfg.fees || "absorb",
      last_check_at: s.checks ? NOW : null, last_check_result: s.checks ? "ok" : null, counts: { pending: s.rows.filter(function (r) { return r.status === "pending"; }).length, completed: s.rows.filter(function (r) { return r.status === "completed"; }).length, needs_attention: s.rows.filter(function (r) { return r.status === "needs_attention" && !r.resolved_at; }).length } };
  }
  window.__calls = []; window.__api = [];
  // what /api/hitpay* does to the pretend state (the Node side calls these from its route handlers)
  window.__serve = function (action, body) {
    var s = S(); window.__api.push([action, body && (body.kind || body.environment || (body.token ? "token" : null))]);
    if (cfg.apiDown) return { status: 503, body: { error: "not_configured" } };
    if (action === "environment") { s.env = body.environment; save(s); return { status: 200, body: { ok: true, environment: s.env } }; }
    if (action === "secret") { s.secrets[body.kind] = String(body.value).slice(-4); save(s); return { status: 200, body: { ok: true, kind: body.kind, saved: true, ends: "..." + String(body.value).slice(-4) } }; }
    if (action === "secret_remove") { delete s.secrets[body.kind]; save(s); return { status: 200, body: { ok: true, saved: false } }; }
    if (action === "check") { s.checks++; save(s); return { status: 200, body: { ok: true, result: "ok", words: "HitPay accepted your key." } }; }
    if (action === "disconnect") { s.env = null; s.secrets = {}; save(s); return { status: 200, body: { ok: true } }; }
    if (action === "link") { if (cfg.linkError) return { status: 502, body: { error: cfg.linkError } }; s.linked = true; save(s); return { status: 200, body: { ok: true, url: cfg.checkout || "https://fake.hitpay.test/checkout/fake_demo1", reuse: false, amount_cents: 9900, environment: cfg.offer && cfg.offer.environment || "fake", methods: ["paynow_online"] } }; }
    if (action === "fake_pay") { if (!s.linked) return { status: 404, body: { error: "not_found" } }; s.paid = true; save(s); return { status: 200, body: { ok: true, recorded: true } }; }
    return { status: 400, body: { error: "action" } };
  };
  window.__override = function (c) {
    var from = c.from.bind(c), rpc = c.rpc.bind(c);
    c.rpc = function (nm, a) {
      window.__calls.push([nm, a]);
      if (nm === "staff_home") return res({ org_id: "c1", org_name: "Demo Learning Centre", status: "active", today: NOW.slice(0, 10), can: { students: true, timetable: true, charges: true }, students_active: 4, today_lessons: 0, today_marked: 0, today_to_mark: 0, unmarked_past: 0, no_tutor_14d: 0, pending_charges: 0, trials_this_month: 0 });
      var s = S();
      if (nm === "centre_invoice_public") {
        if (a.p_token !== "11111111-1111-4111-8111-111111111111") return res(null);
        var bal = s.paid ? 0 : 9900;
        return res({ centre: { name: "Demo Learning Centre", brand_color: "#0F766E", logo_url: null, uen: "201912345A", gst_number: null },
          invoice: { number: "INV-1", bill_to: "Lim Family", issue_date: NOW.slice(0, 10), due_date: NOW.slice(0, 10), gst_registered: false, gst_rate_bp: 0, net_cents: 9900, gst_cents: 0, total_cents: 9900, credited_cents: 0, paid_cents: s.paid ? 9900 : 0, balance_cents: bal, pay_status: s.paid ? "paid" : "issued",
            lines: [{ student_name: "Sophie Lim", description: "Math · Tue 3 Nov, 4:00pm", qty: 2, unit_cents: 4950, line_cents: 9900 }] },
          paynow: cfg.manual === false || s.paid ? null : { type: "uen", id: "201912345A", reference: "INV-1", amount_cents: 9900 }, expires_on: null });
      }
      if (nm === "pay_offer") return cfg.noOffer ? res(null, "Could not find the function public.pay_offer") : res(cfg.offer ? Object.assign({}, cfg.offer, { amount_cents: 9900 }) : null);
      if (!/^pay_/.test(nm)) { if (/^(centre_|email_|wa_)/.test(nm)) return res(null, "Could not find the function public." + nm); return rpc(nm, a); }
      if (cfg.missing) return res(null, "Could not find the function public." + nm);
      if (cfg.denied) return res(null, "NOT_ALLOWED: your account can't see online payments at this centre");
      if (nm === "pay_connection_get") return res(conn(s));
      if (nm === "pay_requests_list") return res({ rows: s.rows, events: [{ at: NOW, kind: "completed", detail: "12000c recorded", request_id: "r1" }, { at: NOW, kind: "needs_attention", detail: "already paid", request_id: "r2" }] });
      if (nm === "pay_request_resolve") { s.rows.forEach(function (r) { if (r.id === a.p_request) { r.resolved_at = NOW; r.resolved_note = a.p_note; } }); save(s); return res({ ok: true }); }
      return res(null, "unexpected " + nm);
    };
    c.from = function (t) {
      if (t !== "memberships") return from(t);
      var o = {}; ["select", "eq", "order", "neq", "in", "is", "limit"].forEach(function (m) { o[m] = function () { return o; }; });
      o.maybeSingle = o.single = function () { return Promise.resolve({ data: (cfg.members || [])[0] || null, error: null }); };
      o.then = function (r, j) { return Promise.resolve({ data: cfg.members || [], error: null }).then(r, j); };
      return o;
    };
  };
}
const blocked = [];
async function open(browser, cfg, opt) {
  opt = opt || {};
  const ctx = await browser.newContext({ viewport: opt.phone ? { width: 390, height: 780 } : { width: 1280, height: 800 }, permissions: ["clipboard-read", "clipboard-write"] });
  await ctx.addInitScript((t) => { try { if (t) localStorage.setItem("td_theme", t); } catch (e) {} }, opt.dark ? "dark" : "");
  await ctx.route(/^(?!http:\/\/127\.0\.0\.1).*/, (r) => { blocked.push(r.request().url()); r.fulfill({ status: 200, contentType: "text/html", body: "<title>HitPay checkout (stand-in)</title>" }); });
  const page = await ctx.newPage(), errs = [], posts = [];
  page.on("pageerror", (e) => errs.push(String(e)));
  page.on("console", (m) => { if (m.type() === "error" && !/Failed to load resource|net::ERR/.test(m.text())) errs.push(m.text()); });
  await page.route("**/assets/vendor/supabase-2.118.0.js", (r) => r.fulfill({ body: (opt.out ? OUT : STUB) + HOOKUP, contentType: "application/javascript" }));
  await page.route(/\/api\/hitpay(-link|-webhook)?(\?|$)/, async (r) => {
    const u = new URL(r.request().url()), action = u.pathname.endsWith("-link") ? "link" : (u.searchParams.get("h") || ""), body = JSON.parse(r.request().postData() || "{}");
    posts.push({ action, body, auth: r.request().headers()["authorization"] || null });
    const out = await page.evaluate(([a, b]) => window.__serve(a, b), [action, body]);
    r.fulfill({ status: out.status, contentType: "application/json", body: JSON.stringify(out.body) });
  });
  await page.addInitScript(override, cfg);
  return { ctx, page, errs, posts };
}
const text = (page, sel) => page.locator(sel).innerText();
const noScroll = (page) => page.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth + 1);
const shot = async (page, name) => { if (SC) { await page.waitForTimeout(350); await page.screenshot({ path: path.join(SC, name + ".png"), fullPage: true }); } };
const owner = { members: [M(SOLO, "owner"), M(C, "owner")], role: "owner" };
const staff = { members: [M(SOLO, "owner"), M(C, "staff", ["record_payments"])], role: "staff" };
const URL_ = BASE + "centre-money.html?id=c1&tab=online";

(async () => {
  const browser = await chromium.launch();
  for (const mode of ["desktop", "phone", "dark"]) {
    const tag = "[" + mode + "] ";
    // ---------------------------------------------------------------- the owner connects
    {
      const { ctx, page, errs, posts } = await open(browser, Object.assign({}, owner), { phone: mode === "phone", dark: mode === "dark" });
      await page.goto(URL_); await page.waitForSelector("#co-conn .cw-sec");
      ok(await page.getAttribute("#cm-tab-online", "aria-selected") === "true" && /Online pay/.test(await text(page, "#cm-tab-online")), tag + "there is an Online pay tab and it opens from ?tab=online");
      ok(/Online pay \(HitPay\)/.test(await text(page, "#co-sum")) && /Not connected/.test(await text(page, "#co-sum")), tag + "the summary says it is not connected yet");
      ok(/your own HitPay account/.test(await text(page, "#co-sum")) && /never holds it/.test(await text(page, "#co-sum")) && /billed to you by HitPay/.test(await text(page, "#co-sum")), tag + "it says plainly: your account, TutorDeck never holds the money, HitPay's fee is the centre's");
      ok(/Which way should parents pay\?/i.test(await text(page, "#co-compare")) && /not matched automatically/.test(await text(page, "#co-compare")) && /takes no cut/.test(await text(page, "#co-compare")) && await page.locator('#co-compare a[href="https://hitpayapp.com/pricing"]').count() === 1, tag + "the comparison card is there, honest, with HitPay's pricing link");
      ok(await page.locator(".co-ways").evaluate((e) => getComputedStyle(e).gridTemplateColumns.split(" ").length) === (mode === "phone" ? 1 : 2), tag + "the two ways sit side by side on a wide screen and stack on a phone");
      const radios = await page.locator('input[name="co-env"]').evaluateAll((els) => els.map((e) => e.value));
      ok(radios.join() === "sandbox,fake", tag + "a test site offers only sandbox and the built-in test provider (never live): " + radios.join());
      ok(await page.locator("#co-conn .co-check li").count() === 4 && await page.locator("#co-conn .co-check li.done").count() === 1, tag + "the checklist shows four steps; only the settings one is already done");
      ok(await page.locator("#co-conn [data-save]").count() === 0, tag + "the key boxes appear only after an environment is chosen");
      await page.check('input[name="co-env"][value="fake"]'); await page.waitForSelector('[data-save="api_key"]');
      ok(posts.some((p) => p.action === "environment" && p.body.environment === "fake") && await page.locator('input[name="co-env"][value="fake"]').isChecked(), tag + "choosing the environment is saved through the server");
      ok(await page.locator('#co-conn input[type="password"]').count() === 2 && (await page.locator('#co-conn input[type="password"]').evaluateAll((els) => els.every((e) => e.value === ""))), tag + "both secrets are password boxes, empty");
      await page.fill("#co-in-api_key", "short"); await page.click('[data-save="api_key"]');
      ok(/doesn’t look like/.test(await text(page, "#cm-msg")) && posts.filter((p) => p.action === "secret").length === 0, tag + "a too-short value is refused before it is sent");
      await page.fill("#co-in-api_key", "hp-test-FAKEKEY-0000ab12"); await page.click('[data-save="api_key"]'); await page.waitForFunction(() => /ends \.\.\.ab12/.test(document.querySelector("#co-conn").innerText));
      ok(posts.filter((p) => p.action === "secret" && p.body.kind === "api_key").length === 1, tag + "the key goes to the server, once");
      ok(/Saved, ends \.\.\.ab12/.test(await text(page, "#co-conn")) && !(await text(page, "#co-conn")).includes("FAKEKEY"), tag + "it shows 'Saved, ends ...ab12' and never the key");
      ok(await page.locator('#co-conn input[type="password"]').evaluateAll((els) => els.every((e) => e.value === "")), tag + "and the box is empty again");
      await page.fill("#co-in-webhook_salt", "hp-salt-FAKE-0000cd34"); await page.click('[data-save="webhook_salt"]'); await page.waitForFunction(() => /ends \.\.\.cd34/.test(document.querySelector("#co-conn").innerText));
      const conn = await text(page, "#co-conn");
      ok(/Webhook address for HitPay/.test(conn) && (await page.inputValue("#co-hook")) === "http://127.0.0.1:8765/api/hitpay-webhook?c=0123456789abcdef0123456789abcdef", tag + "the webhook address for HitPay shows, with the centre's own key");
      ok(await page.locator("#co-conn .co-check li.done").count() === 4, tag + "all four steps tick off once connected and switched on in the settings");
      ok(/Families can pay online/.test(await text(page, "#co-sum")), tag + "the summary now says families can pay online");
      ok(/Test mode/.test(await text(page, "#co-sum")) && /not real/.test(await text(page, "#co-sum")), tag + "test mode is said out loud");
      ok(!/v1\.|cipher|FAKEKEY|FAKE-0000/.test(await text(page, "#cm-online")), tag + "no secret-looking text anywhere on the tab");
      await page.click("#co-copy"); ok(await page.evaluate(() => navigator.clipboard.readText()) === "http://127.0.0.1:8765/api/hitpay-webhook?c=0123456789abcdef0123456789abcdef", tag + "'Copy the address' copies it");
      await page.click("#co-check"); await page.waitForFunction(() => /HitPay accepted your key/.test(document.querySelector("#co-check-msg").innerText));
      ok(posts.some((p) => p.action === "check") && /OK/.test(await text(page, "#co-conn")), tag + "'Check the connection' asks the server and says the result in words");
      await page.click('[data-replace="api_key"]'); ok(await page.locator("#co-in-api_key").isVisible(), tag + "Replace opens the box");
      await page.click('[data-remove="webhook_salt"]'); await page.waitForSelector(".td-dlg"); await page.click(".td-dlg .btn-primary, .td-dlg [data-ok]"); await page.waitForFunction(() => /Needs the webhook salt/.test(document.querySelector("#co-conn").innerText));
      ok(posts.some((p) => p.action === "secret_remove"), tag + "removing a secret asks first, then removes it");
      // the list
      const list = await text(page, "#co-list");
      ok(/INV-12/.test(list) && /Lim Family/.test(list) && /Paid and recorded/.test(list) && /Needs a person/.test(list) && /already paid in full/.test(list) && /Waiting for the family/.test(list), tag + "the list says what happened to each link, in words");
      ok(await page.locator('[data-resolve]').count() === 1, tag + "only the one that needs a person has a button");
      await page.click('[data-resolve="r2"]'); await page.waitForSelector(".td-dlg");
      ok(/Say how it was dealt with/.test(await text(page, ".td-dlg")), tag + "a note is asked for before anything is saved");
      await page.fill(".td-dlg input, .td-dlg textarea", "checked in HitPay"); await page.click(".td-dlg .btn-primary, .td-dlg [data-ok]"); await page.waitForFunction(() => /Dealt with: checked in HitPay/.test(document.querySelector("#co-list").innerText));
      ok(await page.locator('[data-resolve]').count() === 0, tag + "once dealt with, the button goes");
      ok(await page.locator("#cm-online .btn-primary").count() >= 1, tag + "there is a clear primary action on the tab");
      await shot(page, "online-owner-" + mode);
      ok(errs.length === 0, tag + "no console errors " + errs.join("|"));
      ok(await noScroll(page), tag + "no sideways scroll");
      await page.click("#co-off"); await page.waitForSelector(".td-dlg"); await page.click(".td-dlg .btn-primary, .td-dlg [data-ok]"); await page.waitForFunction(() => /disconnected/i.test(document.querySelector("#cm-msg").innerText));
      ok(posts.some((p) => p.action === "disconnect") && await page.locator("#co-conn [data-save]").count() === 0, tag + "Disconnect asks first, then removes the connection");
      await ctx.close();
    }
    // ---------------------------------------------------------------- settings not switched on / fees passed on
    {
      const { ctx, page } = await open(browser, Object.assign({}, owner, { env: "fake", secrets: { api_key: "ab12", webhook_salt: "cd34" }, settingsOn: false }), { phone: mode === "phone", dark: mode === "dark" });
      await page.goto(URL_); await page.waitForSelector("#co-conn .cw-sec");
      ok(/Connected, but not switched on/.test(await text(page, "#co-sum")) && /Settings > How parents pay/.test(await text(page, "#co-sum")), tag + "connected but off in the settings: it says where to switch it on");
      await ctx.close();
      const b = await open(browser, Object.assign({}, owner, { env: "fake", secrets: { api_key: "ab12", webhook_salt: "cd34" }, fees: "pass_on" }), { phone: mode === "phone", dark: mode === "dark" });
      await b.page.goto(URL_); await b.page.waitForSelector("#co-conn .cw-sec");
      ok(/pass HitPay’s fees on to families/.test(await text(b.page, "#co-sum")) && !/Families can pay online/.test(await text(b.page, "#co-sum")), tag + "fees passed on (not built): honest, and not 'families can pay online'");
      await b.ctx.close();
    }
    // ---------------------------------------------------------------- staff: see, don't change
    {
      const { ctx, page, errs } = await open(browser, Object.assign({}, staff, { env: "fake", secrets: { api_key: "ab12", webhook_salt: "cd34" } }), { phone: mode === "phone", dark: mode === "dark" });
      await page.goto(URL_); await page.waitForSelector("#co-list .co-row");
      const t = await text(page, "#cm-online");
      ok(/Only the centre owner can see or change the HitPay connection/.test(t) && await page.locator("#co-conn input, #co-conn button, #co-conn .co-env").count() === 0, tag + "staff see the status but nothing to change");
      ok(!/\.\.\.ab12|0123456789abcdef|hitpay-webhook/.test(t), tag + "staff don't see the key's last four characters or the webhook address");
      ok(/INV-12/.test(t) && await page.locator("[data-resolve]").count() === 1, tag + "staff see the list (and may mark one dealt with: the database checks the permission)");
      ok(errs.length === 0 && await noScroll(page), tag + "no errors, no sideways scroll");
      await ctx.close();
    }
    // ---------------------------------------------------------------- not allowed / not applied
    {
      const d = await open(browser, Object.assign({}, owner, { denied: true }), { phone: mode === "phone", dark: mode === "dark" });
      await d.page.goto(URL_); await d.page.waitForSelector("#cm-online .cm-h2");
      ok(/isn’t switched on for your account/.test(await text(d.page, "#cm-online")), tag + "not allowed: it says so and who to ask"); await d.ctx.close();
      const m = await open(browser, Object.assign({}, owner, { missing: true }), { phone: mode === "phone", dark: mode === "dark" });
      await m.page.goto(URL_); await m.page.waitForSelector("#cm-online .cm-h2");
      ok(/Not switched on yet/.test(await text(m.page, "#cm-online")) && /migration_pay1_hitpay/.test(await text(m.page, "#cm-online")), tag + "a database without the migration says so"); await m.ctx.close();
    }
    // ---------------------------------------------------------------- the family's page
    const offer = (over) => Object.assign({ available: true, reason: null, environment: "fake", methods: ["paynow_online"] }, over || {});
    {
      const { ctx, page, errs, posts } = await open(browser, { offer: offer() }, { phone: mode === "phone", dark: mode === "dark", out: true });
      await page.goto(BASE + "pay.html?t=" + TOKEN); await page.waitForSelector(".pv-online");
      ok(/Pay online/.test(await text(page, ".pv-online")) && /Pay S\$99\.00 online/.test(await text(page, ".pv-online .btn")) && /PayNow through HitPay/.test(await text(page, ".pv-online")), tag + "family page: a Pay online card with the exact amount and the method");
      ok(/Test payment: no real money moves/.test(await text(page, ".pv-online")), tag + "a test environment says so");
      ok(/Or pay with PayNow directly/.test(await text(page, "main")) && await page.locator(".pv-qr").count() === 1, tag + "the centre's own PayNow QR is still there as the second choice");
      ok(await page.locator(".pv-online .btn-primary").count() === 1, tag + "one primary action on the page");
      await shot(page, "pay-online-" + mode);
      await page.click(".pv-online .btn-primary"); await page.waitForSelector(".pv-online button.pv-go:not(.btn-primary)");
      ok(posts.length === 1 && posts[0].action === "link" && JSON.stringify(posts[0].body) === JSON.stringify({ token: TOKEN }) && posts[0].auth === null, tag + "pressing it asks the server for a link with ONLY the secret token (no amount, no sign-in)");
      ok(/Simulate the payment \(test only\)/.test(await text(page, ".pv-online")), tag + "the built-in test provider has no checkout page: a clearly labelled test button");
      await page.click(".pv-online button.pv-go:not(.btn-primary)"); await page.waitForFunction(() => /Paid in full/.test(document.querySelector("main").innerText), null, { timeout: 15000 });
      ok(posts.some((p) => p.action === "fake_pay") && !(await page.locator(".pv-online").count()) && await page.locator(".pv-qr").count() === 0, tag + "the test payment turns the page to 'Paid in full' by itself, no Pay online and no QR left");
      ok(/Paid\s*-?S\$99\.00/.test((await text(page, "main")).replace(/\n/g, "")) && /Amount due\s*S\$0\.00/.test((await text(page, "main")).replace(/\n/g, "")), tag + "the invoice shows paid 99.00 and nothing due");
      ok(errs.length === 0 && await noScroll(page), tag + "family page: no console errors, no sideways scroll " + errs.join("|"));
      await ctx.close();
    }
    {   // not offered / older database / wrong environment / fees: the page is exactly what it was
      for (const [label, cfg] of [["the centre hasn't connected HitPay (no offer)", { offer: null }], ["an older database without PAY1", { noOffer: true }], ["a live centre on a test site", { offer: offer({ environment: "live" }) }], ["unavailable: not connected", { offer: offer({ available: false, reason: "not_connected" }) }]]) {
        const { ctx, page, posts } = await open(browser, cfg, { phone: mode === "phone", dark: mode === "dark", out: true });
        await page.goto(BASE + "pay.html?t=" + TOKEN); await page.waitForSelector(".pv-qr");
        ok(await page.locator(".pv-online").count() === 0 && /Pay with PayNow/.test(await text(page, "main")) && !/Or pay with PayNow directly/.test(await text(page, "main")) && posts.length === 0, tag + "no Pay online when: " + label);
        await ctx.close();
      }
      const f = await open(browser, { offer: offer({ available: false, reason: "fees" }) }, { phone: mode === "phone", dark: mode === "dark", out: true });
      await f.page.goto(BASE + "pay.html?t=" + TOKEN); await f.page.waitForSelector(".pv-qr");
      ok(/pass card fees on to families/.test(await text(f.page, "main")) && await f.page.locator(".pv-online").count() === 0, tag + "fees passed on: a plain sentence, no button"); await f.ctx.close();
      const n = await open(browser, { offer: offer(), manual: false }, { phone: mode === "phone", dark: mode === "dark", out: true });
      await n.page.goto(BASE + "pay.html?t=" + TOKEN); await n.page.waitForSelector(".pv-online");
      ok(!/Please pay Demo Learning Centre/.test(await text(n.page, "main")) && await n.page.locator(".pv-qr").count() === 0, tag + "a centre with no manual PayNow and online on: just the one card, no repeated 'please pay' words"); await n.ctx.close();
    }
    {   // plain errors, and the real redirect for a sandbox / live account
      const e = await open(browser, { offer: offer(), linkError: "provider_down" }, { phone: mode === "phone", dark: mode === "dark", out: true });
      await e.page.goto(BASE + "pay.html?t=" + TOKEN); await e.page.waitForSelector(".pv-online"); await e.page.click(".pv-online .btn-primary"); await e.page.waitForFunction(() => /HitPay isn’t answering/.test(document.querySelector(".pv-online").innerText));
      ok(/Nothing was charged/.test(await text(e.page, ".pv-online")) && await e.page.locator(".pv-online .btn-primary").isEnabled(), tag + "HitPay down: a plain sentence, nothing charged, the button works again"); await shot(e.page, "pay-online-error-" + mode); await e.ctx.close();
      const r = await open(browser, { offer: offer({ environment: "sandbox" }), checkout: "https://securecheckout.sandbox.hit-pay.com/payment-request/@demo/abc/checkout" }, { phone: mode === "phone", dark: mode === "dark", out: true });
      await r.page.goto(BASE + "pay.html?t=" + TOKEN); await r.page.waitForSelector(".pv-online"); await r.page.click(".pv-online .btn-primary");
      await r.page.waitForURL(/securecheckout\.sandbox\.hit-pay\.com/);
      ok(/payment-request\/@demo\/abc\/checkout/.test(r.page.url()) && blocked.some((u) => /securecheckout\.sandbox\.hit-pay\.com/.test(u)), tag + "a sandbox / live account sends the family to HitPay's own checkout page (stood in here)"); await r.ctx.close();
      // coming back from HitPay before the webhook has arrived: the page says it is confirming and updates by itself
      const b = await open(browser, { offer: offer({ environment: "sandbox" }) }, { phone: mode === "phone", dark: mode === "dark", out: true });
      await b.page.goto(BASE + "pay.html?t=" + TOKEN + "&reference=abc&status=completed"); await b.page.waitForSelector(".pv-online");
      ok(/confirming your payment with HitPay/.test(await text(b.page, ".pv-online")), tag + "back from HitPay: 'we’re confirming your payment', and it won't ask to pay again unprompted");
      await b.page.evaluate(() => { var s = JSON.parse(localStorage.getItem("__co") || "{}"); s.paid = true; localStorage.setItem("__co", JSON.stringify(s)); });
      await b.page.waitForFunction(() => /Paid in full/.test(document.querySelector("main").innerText), null, { timeout: 15000 });
      ok(true, tag + "…and when the webhook lands the page turns to 'Paid in full' by itself"); await b.ctx.close();
    }
  }
  await browser.close();
  console.log(fails ? "\n" + fails + " FAILED" : "\nALL PASSED");
  process.exit(fails ? 1 : 0);
})();
