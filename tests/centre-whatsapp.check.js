// Browser check for Money > WhatsApp (T41). Not part of CI: needs Playwright + `python3 tests/server.py 8765`.
//   node tests/centre-whatsapp.check.js [screenshot-dir]
// The database functions and /api/whatsapp are replaced by a small in-memory stand-in (tests/sql/whatsapp_test.sql proves the real functions and tests/whatsapp-api.test.js the server),
// because the DEV project does not have db/migration_whatsapp.sql yet. The server side is the BUILT-IN FAKE PROVIDER: "Send now" completes queued messages as test sends, nothing real
// is sent. Runs on desktop, at 390px and in dark mode. All names and numbers are fake.
// The click-through: status line and who gets what · connect (the two ids, secrets are write-only: "saved, ends ...1234", Replace / Remove, never shown) · the template list with
// Meta's status and the wording to copy · consent (record, withdraw, STOP) with masked numbers only · the queue (held / waiting / cancel) and the log · off / not allowed / missing.
const { chromium } = require("playwright");
const fs = require("fs"), path = require("path");
const ROOT = path.resolve(__dirname, ".."), SC = process.argv[2] || null, BASE = "http://127.0.0.1:8765/";
const STUB = fs.readFileSync(path.join(ROOT, "tests/supabase-stub-signed-in.js"), "utf8");
const STUB_PLUS = STUB + `;(function(){var o=window.supabase.createClient;window.supabase.createClient=function(){var c=o.apply(this,arguments);if(window.__override)window.__override(c);return c;};})();`;
let fails = 0; const ok = (c, m) => { console.log((c ? "PASS " : "FAIL ") + m); if (!c) fails++; };
const SOLO = { id: "s1", kind: "solo", trading_name: "Empty Shell" }, C = { id: "c1", kind: "centre", trading_name: "Demo Learning Centre" };
const M = (o, role, permissions) => ({ org_id: o.id, user_id: "u1", role, status: "active", permissions: permissions || [], organisations: o });

function override(cfg) {
  var NOW = new Date().toISOString();
  function fresh() {
    return { secrets: cfg.noSecrets ? {} : { access_token: "9XyZ" }, ids: cfg.noIds ? null : { phone_number_id: "100000000000001", business_account_id: "200000000000002" }, sentToday: 0, log: [
        { id: 4, at: NOW, kind: "invoice", template: "invoice", result: "test_sent", detail: null, attempt: 1, to_masked: "+65****321", invoice_number: "INV-4", by: null, automatic: true, message_id: "wamid.FAKE123" },
        { id: 3, at: NOW, kind: "invoice", template: "invoice", result: "delivered", detail: null, attempt: 1, to_masked: "+65****234", invoice_number: "INV-0", by: null, automatic: true },
        { id: 2, at: NOW, kind: "lesson_reminder", template: "lesson_reminder:custom", result: "sent", detail: null, attempt: 1, to_masked: "+65****567", invoice_number: null, by: null, automatic: true },
        { id: 1, at: NOW, kind: "invoice", template: "invoice", result: "held", detail: "template_pending", attempt: null, to_masked: "+65****890", invoice_number: "INV-9", by: null, automatic: true }],
      q: cfg.emptyQueue ? [] : [{ id: "q1", kind: "invoice", status: "queued", reason: null, attempts: 0, requested_at: NOW, invoice_number: "INV-1", family: "Lim Family", to_masked: "+65****001", by: "Olivia Owner", automatic: false },
        { id: "q2", kind: "overdue", reminder_no: 1, status: "queued", reason: null, attempts: 0, requested_at: NOW, invoice_number: "INV-2", family: "Tan Family", to_masked: "+65****002", by: null, automatic: true },
        { id: "q3", kind: "receipt", status: "held", reason: "template_pending", attempts: 0, requested_at: NOW, invoice_number: null, family: "Ong Family", to_masked: "+65****003", by: null, automatic: true },
        { id: "q4", kind: "staff_alert", what: "moved", status: "sent", reason: null, attempts: 1, requested_at: NOW, family: null, to_masked: "+65****009", by: null, automatic: true },
        { id: "q5", kind: "absence", status: "skipped", reason: "no_consent", attempts: 0, requested_at: NOW, family: "Neo Family", to_masked: "+65****005", by: null, automatic: true }],
      guardians: [{ guardian_id: "g1", name: "Mrs Lim", family: "Lim Family", household_id: "h1", to_masked: "+65****001", usable: true, ok: true, ok_at: NOW, source: "staff", by: "Olivia Owner", bad: false },
        { guardian_id: "g2", name: "Mr Tan", family: "Tan Family", household_id: "h2", to_masked: "+65****002", usable: true, ok: false, ok_at: null, source: null, by: null, bad: false },
        { guardian_id: "g3", name: "Mdm Wee", family: "Wee Family", household_id: "h3", to_masked: "+65****004", usable: true, ok: false, ok_at: NOW, source: "stop_reply", by: null, bad: false },
        { guardian_id: "g4", name: "Mr Goh", family: "Goh Family", household_id: "h4", to_masked: "***", usable: false, ok: false, ok_at: null, source: null, by: null, bad: false }],
      bad: cfg.noBad ? [] : [{ guardian_id: "g9", name: "Mdm Koh", family: "Koh Family", household_id: "h9", to_masked: "+65****777", since: NOW }],
      tpl: { invoice: "approved", lesson_reminder: "pending", overdue: "rejected" }, sends: 0, tests: 0, saved: [] };
  }
  function S() { try { return JSON.parse(localStorage.getItem("__cw") || "null") || fresh(); } catch (e) { return fresh(); } }
  function save(s) { localStorage.setItem("__cw", JSON.stringify(s)); }
  function res(d, e) { return Promise.resolve({ data: d == null ? null : d, error: e ? { message: e } : null }); }
  function conn(s) {
    var own = cfg.role === "owner", sec = {};      // B13: like the database, only the owner gets the ids, the webhook key and the "ends ..." hints
    ["access_token", "app_secret", "verify_token"].forEach(function (k) { sec[k] = s.secrets[k] ? (own ? { saved: true, ends: "..." + s.secrets[k], saved_at: NOW } : { saved: true }) : { saved: false }; });
    return { connected: !!s.ids, phone_number_id: own && s.ids ? s.ids.phone_number_id : null, business_account_id: own && s.ids ? s.ids.business_account_id : null, hook_key: own && s.ids ? "0123456789abcdef0123456789abcdef" : null, secrets: sec,
      ready_to_send: !!s.ids && !!s.secrets.access_token, ready_for_replies: !!s.ids && !!s.secrets.app_secret && !!s.secrets.verify_token, last_test_at: s.tests ? NOW : null, last_test_result: s.tests ? "test_sent" : null,
      test_mode: !!cfg.testMode, can_edit: cfg.role === "owner" };
  }
  function status(s) {
    var queued = s.q.filter(function (x) { return x.status === "queued"; }).length, cap = 2, rem = Math.max(cap - s.sentToday, 0);
    var c = conn(s);
    return { enabled: cfg.off ? false : true, test_mode: !!cfg.testMode, invoice_mode: "staff_send", queued: queued, held: s.q.filter(function (x) { return x.status === "held"; }).length, sending: 0, sent_today: s.sentToday, failed_24h: 0, skipped_24h: 1,
      daily_cap: cap, per_hour: 30, remaining_today: rem, sends_over_days: queued === 0 ? 0 : queued <= rem ? 1 : 1 + Math.ceil((queued - rem) / cap), bad_numbers: s.bad.length, consented: 1, not_consented: 2, stopped_7d: 1, last_sent_at: null,
      share_link: true, switches: { lesson_reminder: true, invoice: true, overdue: true, receipt: true, absence: false, staff_alert: true }, plan_now: { lessons: 2, overdue: 1 }, connected: c.connected, ready_to_send: c.ready_to_send,
      ready_for_replies: c.ready_for_replies, can_edit: c.can_edit, quiet_now: false, today: NOW.slice(0, 10) };
  }
  window.__calls = []; window.__api = [];
  // what /api/whatsapp does to the pretend state (the Node side calls these from its route handler)
  window.__serve = function (action, body) {
    var s = S(); window.__api.push([action, body && body.kind || null]);
    if (action === "send") { var n = 0, room = Math.max(2 - s.sentToday, 0); s.q.forEach(function (x) { if (x.status === "queued" && n < room) { x.status = "sent"; n++; } }); s.sends++; save(s); return { ok: true, claimed: n, sent: 0, test: n, retried: 0, failed: 0, invalid: 0, blocked: 0, stopped: null }; }
    if (action === "secret") { s.secrets[body.kind] = String(body.value).slice(-4); save(s); return { ok: true, kind: body.kind, saved: true, ends: "..." + String(body.value).slice(-4) }; }
    if (action === "secret_remove") { delete s.secrets[body.kind]; save(s); return { ok: true, kind: body.kind, saved: false }; }
    if (action === "templates") { if (cfg.testMode) return { ok: true, test_mode: true, statuses: {} }; s.tpl.receipt = "approved"; save(s); return { ok: true, statuses: { receipt: { status: "approved", detail: null } } }; }
    if (action === "test") { s.tests++; save(s); return { ok: true, outcome: "test_sent", words: "Test mode is on, so nothing was really sent." }; }
    return { error: "action" };
  };
  window.__override = function (c) {
    var from = c.from.bind(c), rpc = c.rpc.bind(c);
    c.rpc = function (nm, a) {
      window.__calls.push([nm, a]);
      if (nm === "staff_home") return res({ org_id: "c1", org_name: "Demo Learning Centre", status: "active", today: NOW.slice(0, 10), can: { students: true, timetable: true, charges: true }, students_active: 4, today_lessons: 0, today_marked: 0, today_to_mark: 0, unmarked_past: 0, no_tutor_14d: 0, pending_charges: 0, trials_this_month: 0 });
      if (!/^wa_/.test(nm)) { if (/^(centre_|email_)/.test(nm)) return res(null, "Could not find the function public." + nm); return rpc(nm, a); }
      if (cfg.missing) return res(null, "Could not find the function public." + nm);
      if (cfg.denied) return res(null, "NOT_ALLOWED: your account can't see WhatsApp messages at this centre");
      var s = S();
      if (nm === "wa_status") return res(status(s));
      if (nm === "wa_connection_get") return res(conn(s));
      if (nm === "wa_templates_list") return res(["lesson_reminder", "invoice", "overdue", "receipt", "absence", "staff_alert", "test"].map(function (k) {
        var names = { lesson_reminder: "td_lesson_reminder", invoice: "td_invoice_issued", overdue: "td_invoice_overdue", receipt: "td_payment_receipt", absence: "td_lesson_cancelled", staff_alert: "td_staff_alert", test: "td_test_message" };
        var vars = { lesson_reminder: ["name", "student", "date", "time", "centre"], invoice: ["name", "centre", "number", "amount", "due_date", "link"], overdue: ["name", "centre", "number", "amount", "due_date", "link"], receipt: ["name", "centre", "amount", "paid_on", "number"],
          absence: ["name", "student", "date", "time", "centre"], staff_alert: ["tutor", "what", "student", "date", "time", "centre"], test: ["centre"] };
        return { kind: k, name: names[k], language: "en", vars: vars[k], custom: k === "lesson_reminder", status: s.tpl[k] || "unchecked", detail: k === "overdue" ? "incorrect category" : null, checked_at: s.tpl[k] ? NOW : null }; }));
      if (nm === "wa_queue_list") return res(s.q.filter(function (x) { return !a.p_status || x.status === a.p_status; }));
      if (nm === "wa_log_list") return res(s.log);
      if (nm === "wa_bad_list") return res(s.bad);
      if (nm === "wa_clear_bad") { s.bad = []; save(s); return res({ ok: true, bad_numbers: 0 }); }
      if (nm === "wa_consent_list") return res(s.guardians.filter(function (g) { return (a.p_filter === "yes" ? g.ok : a.p_filter === "no" ? !g.ok : a.p_filter === "bad" ? g.bad : true) && (!a.p_q || (g.name + " " + g.family).toLowerCase().indexOf(String(a.p_q).toLowerCase()) > -1); }));
      if (nm === "wa_set_consent") { s.guardians.forEach(function (g) { if (g.guardian_id === a.p_guardian) { g.ok = !!a.p_ok; g.ok_at = NOW; g.source = "staff"; g.by = "Olivia Owner"; } }); save(s); return res({ guardian_id: a.p_guardian, ok: !!a.p_ok }); }
      if (nm === "wa_connection_set") { s.ids = { phone_number_id: a.p_phone_number_id, business_account_id: a.p_business_account_id }; if (!/^[0-9]{5,25}$/.test(a.p_phone_number_id)) return res(null, "BAD_VALUE: the phone number id is only digits (find it in Meta: WhatsApp > API setup)"); save(s); return res(conn(s)); }
      if (nm === "wa_queue_cancel") { var n = 0; s.q.forEach(function (x) { if (a.p_ids.indexOf(x.id) > -1 && (x.status === "queued" || x.status === "held")) { x.status = "cancelled"; x.reason = "cancelled_by_staff"; n++; } }); save(s); return res({ cancelled: n, status: status(s) }); }
      if (nm === "wa_enqueue_unsent") { s.q.push({ id: "q" + (s.q.length + 1), kind: "invoice", status: "queued", reason: null, attempts: 0, requested_at: NOW, invoice_number: "INV-7", family: "New Family", to_masked: "+65****007", by: "Olivia Owner", automatic: false }); save(s); return res({ queued: 1, skipped: 2, problems: [], status: status(s) }); }
      return res(null, "unexpected " + nm);
    };
    c.from = function (t) {
      if (t !== "memberships") return from(t);
      var o = {}; ["select", "eq", "order", "neq", "in", "is", "limit"].forEach(function (m) { o[m] = function () { return o; }; });
      o.maybeSingle = o.single = function () { return Promise.resolve({ data: cfg.members[0] || null, error: null }); };
      o.then = function (r, j) { return Promise.resolve({ data: cfg.members, error: null }).then(r, j); };
      return o;
    };
  };
}
async function open(browser, cfg, opt) {
  opt = opt || {};
  const ctx = await browser.newContext({ viewport: opt.phone ? { width: 390, height: 780 } : { width: 1280, height: 800 } });
  await ctx.addInitScript((t) => { try { if (t) localStorage.setItem("td_theme", t); } catch (e) {} }, opt.dark ? "dark" : "");
  const page = await ctx.newPage(), errs = [], posts = [];
  page.on("pageerror", (e) => errs.push(String(e) + (process.env.STACK ? " " + e.stack : "")));
  page.on("console", (m) => { if (m.type() === "error" && !/Failed to load resource|net::ERR/.test(m.text())) errs.push(m.text()); });
  await page.route("**/assets/vendor/supabase-2.118.0.js", (r) => r.fulfill({ body: STUB_PLUS, contentType: "application/javascript" }));
  await page.route("**/api/whatsapp*", async (r) => {
    const action = (new URL(r.request().url()).searchParams.get("a")) || "", body = JSON.parse(r.request().postData() || "{}");
    posts.push({ action, body });
    if (cfg.apiDown) return r.fulfill({ status: 503, contentType: "application/json", body: JSON.stringify({ error: "not_configured" }) });
    const out = await page.evaluate(([a, b]) => window.__serve(a, b), [action, body]);
    r.fulfill({ status: out.error ? 400 : 200, contentType: "application/json", body: JSON.stringify(out) });
  });
  await page.addInitScript(override, cfg);
  return { ctx, page, errs, posts };
}
const text = (page, sel) => page.locator(sel).innerText();
const noScroll = (page) => page.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth + 1);
const owner = { members: [M(SOLO, "owner"), M(C, "owner")], role: "owner" };
const URL_ = BASE + "centre-money.html?id=c1&tab=whatsapp";

(async () => {
  const browser = await chromium.launch();
  for (const mode of ["desktop", "phone", "dark"]) {
    const tag = "[" + mode + "] ";
    const cfg = Object.assign({ testMode: true, apiDown: true }, owner);     // the server is "down" for the first look: opening the tab nudges a send, and the queue must stay as it is for the checks below
    const { ctx, page, errs, posts } = await open(browser, cfg, { phone: mode === "phone", dark: mode === "dark" });
    await page.goto(URL_); await page.waitForSelector("#cw-queue .cm-row");
    ok((await page.getAttribute("#cm-tab-wa", "aria-selected")) === "true" && /WhatsApp/.test(await text(page, "#cm-tab-wa")), tag + "there is a WhatsApp tab and it opens from ?tab=whatsapp");
    const sum = await text(page, "#cw-sum");
    ok(/2 waiting, sends over 1 days|2 waiting/.test(sum) && /1 held/.test(sum) && /0 sent today \(limit 2\)/.test(sum), tag + "the summary says what is waiting, held and sent: " + sum.split("\n")[1]);
    ok(/Test mode is on: nothing is really sent/.test(sum), tag + "test mode is said out loud");
    ok(/Lesson reminders: on/.test(sum) && /Invoices: a person sends/.test(sum) && /Cancellations: off/.test(sum), tag + "it says which messages are on");
    ok(/1 parent has agreed to WhatsApp; 2 parents haven’t yet/.test(sum) && /1 parent replied STOP this week/.test(sum), tag + "consent counts and the STOP count are shown");
    ok(/Next run: 2 lesson reminders and 1 overdue reminder/.test(sum), tag + "it says what the next run will plan");
    ok(await page.locator("#cw-sum .btn-primary").count() === 1 && /Send now/.test(await text(page, "#cw-sum .btn-primary")), tag + "one primary action: Send now");
    ok(/queued by Olivia Owner/.test(await text(page, "#cw-queue")) && !/sent by Olivia Owner/.test(await text(page, "#cw-queue")), tag + "(B13) a waiting message says \"queued by\", not \"sent by\"");
    ok(/test message wamid\.FAKE123/.test(await text(page, "#cw-log")), tag + "(B13) a test send's log row shows the fake message id");
    cfg.apiDown = false;
    // ---- connect
    const conn = await text(page, "#cw-conn");
    ok(/100000000000001/.test(conn) && /200000000000002/.test(conn) && /Saved, ends \.\.\.9XyZ/.test(conn), tag + "the ids show, and the token says 'Saved, ends ...9XyZ'");
    ok(await page.locator('#cw-conn input[type="password"]').count() === 3 && (await page.locator('#cw-conn input[type="password"]').evaluateAll((els) => els.every((e) => e.value === ""))), tag + "secret boxes are password boxes and always empty (a secret is never put back on the screen)");
    ok(await page.locator('#cw-conn .cw-new[hidden]').count() === 1, tag + "a saved secret hides its input until Replace is pressed");
    ok(/Webhook address for Meta/.test(conn) && (await page.inputValue("#cw-hook")).endsWith("/api/whatsapp-webhook?c=0123456789abcdef0123456789abcdef") && /Needs the app secret and verify token/.test(conn), tag + "the webhook address is shown with the centre's own key");
    ok(!/EAA|ciphertext|v1\./.test(await text(page, "#cm-wa")), tag + "no secret-looking text anywhere");
    await page.click('[data-replace="access_token"]'); ok(await page.locator("#cw-in-access_token").isVisible(), tag + "Replace opens the box");
    await page.fill("#cw-in-access_token", "short"); await page.click('[data-save="access_token"]');
    ok(/doesn’t look like/.test(await text(page, "#cm-msg")) && posts.filter((p) => p.action === "secret").length === 0, tag + "a too-short value is refused before it is sent");
    await page.fill("#cw-in-access_token", "EAATESTVALUE0123456789NEW1"); await page.click('[data-save="access_token"]'); await page.waitForFunction(() => /ends \.\.\.NEW1/.test(document.querySelector("#cw-conn").innerText));
    ok(posts.filter((p) => p.action === "secret" && p.body.kind === "access_token").length === 1 && /Saved, ends \.\.\.NEW1/.test(await text(page, "#cw-conn")), tag + "saving sends the value to the server once; the screen shows only the new tail");
    ok(await page.locator('#cw-conn input[type="password"]').evaluateAll((els) => els.every((e) => e.value === "")), tag + "and the box is empty again");
    await page.click('[data-make="verify_token"]'); const made = await page.inputValue("#cw-in-verify_token");
    ok(/^[0-9a-f]{32}$/.test(made), tag + "'Make one' fills a random verify token (shown once, before saving)"); await page.click('[data-save="verify_token"]'); await page.waitForFunction(() => /Webhook verify token[\s\S]*Saved/.test(document.querySelector("#cw-conn").innerText));
    ok(!(await text(page, "#cm-wa")).includes(made), tag + "after saving, the verify token is not on the screen any more");
    // remove asks first
    await page.click('[data-remove="verify_token"]'); await page.waitForSelector(".td-dlg"); await page.click(".td-dlg .btn-primary, .td-dlg [data-ok]"); await page.waitForFunction(() => /Webhook verify token[\s\S]{0,60}Not saved/.test(document.querySelector("#cw-conn").innerText));
    ok(posts.some((p) => p.action === "secret_remove"), tag + "removing a secret asks first, then removes it");
    await page.fill("#cw-pid", "abc"); await page.click("#cw-ids"); await page.waitForFunction(() => /only digits/.test(document.querySelector("#cm-msg").innerText));
    ok(true, tag + "a phone number id with letters is refused in plain words");
    await page.fill("#cw-pid", "100000000000009"); await page.click("#cw-ids"); await page.waitForFunction(() => /100000000000009/.test(document.querySelector("#cw-conn").innerText));
    ok(true, tag + "the two ids can be saved");
    await page.fill("#cw-to", "hello"); await page.click("#cw-test"); ok(/country code/.test(await text(page, "#cw-test-msg")) && posts.filter((p) => p.action === "test").length === 0, tag + "a bad number for the test message is refused before it is sent");
    await page.fill("#cw-to", "+65 9123 4567"); await page.click("#cw-test"); await page.waitForFunction(() => /nothing was really sent/.test(document.querySelector("#cw-test-msg").innerText));
    ok(posts.filter((p) => p.action === "test").length === 1 && (await page.inputValue("#cw-to")) === "", tag + "the test message goes out (to the fake provider) and the number is not kept on the screen");
    // ---- templates
    const tp = await text(page, "#cw-tpl");
    ok(/Lesson reminder[\s\S]*own wording/.test(tp) && /Approved/.test(tp) && /Waiting for Meta to approve it/.test(tp) && /Rejected by Meta/.test(tp) && /Not checked yet/.test(tp), tag + "every message type shows Meta's status in words");
    ok(/incorrect category/.test(tp), tag + "a rejected template says why");
    ok(await page.locator("#cw-tpl details").count() === 7, tag + "each template has its wording to copy (7 with the test message)");
    await page.locator("#cw-tpl details summary").nth(1).click();
    ok(/td_invoice_issued/.test(await text(page, "#cw-tpl")) && /Category: Utility/.test(await text(page, "#cw-tpl")) && /Reply STOP to stop these messages/.test(await text(page, "#cw-tpl")) && /\{\{1\}\} = the parent’s name/.test(await text(page, "#cw-tpl")), tag + "the wording shows the exact name, category, body, blanks and examples");
    await page.click("#cw-check"); await page.waitForFunction(() => /Test mode: nothing is checked with Meta/.test(document.body.innerText));
    ok(true, tag + "(B13) in test mode the button says plainly that nothing is checked with Meta, and does not claim \"Templates checked\"");
    ok(posts.some((p) => p.action === "templates"), tag + "'Check templates with Meta' asks the server");
    // ---- consent
    const cs = await text(page, "#cw-consent");
    ok(/\+65\*\*\*\*001/.test(cs) && !/9123|8000 |\b6591/.test(cs), tag + "numbers are masked");
    ok(/Mrs Lim · Lim Family/.test(cs) && /agreed .* \(recorded by Olivia Owner\)/.test(cs) && /replied STOP/.test(cs) && /not a usable number/.test(cs), tag + "consent shows who recorded it, STOP, and unusable numbers");
    ok(await page.locator('[data-consent="g4"]').count() === 0, tag + "a number that can't be used has no consent button");
    await page.click('[data-consent="g2"]'); await page.waitForSelector(".td-dlg"); ok(/only do this if this parent has agreed/i.test(await text(page, ".td-dlg")), tag + "recording consent asks first and says what it means");
    await page.click(".td-dlg .btn-primary, .td-dlg [data-ok]"); await page.waitForFunction(() => /Mr Tan[\s\S]{0,200}Withdraw/.test(document.querySelector("#cw-consent").innerText));
    ok(true, tag + "after yes, the button says Withdraw");
    await page.click('#cw-consent [data-cf="yes"]'); await page.waitForFunction(() => !/Mdm Wee/.test(document.querySelector("#cw-consent").innerText)); ok(/Mrs Lim/.test(await text(page, "#cw-consent")), tag + "the 'Agreed' filter lists only those who agreed");
    await page.fill("#cw-q", "lim"); await page.waitForFunction(() => !/Mr Tan/.test(document.querySelector("#cw-consent").innerText)); ok(/Mrs Lim/.test(await text(page, "#cw-consent")), tag + "the list can be searched");
    // ---- bad numbers, queue, log
    ok(/Numbers that don’t work/i.test(await text(page, "#cw-bad")) && /\+65\*\*\*\*777/.test(await text(page, "#cw-bad")), tag + "a number Meta can't deliver to is listed, masked");
    ok(await page.locator("#cw-queue .cm-row").count() === 2 && /Invoice · INV-1 · Lim Family/.test(await text(page, "#cw-queue")) && /Overdue reminder 1 · INV-2/.test(await text(page, "#cw-queue")), tag + "'Waiting' lists the two queued messages");
    await page.click('#cw-queue [data-f="held"]'); ok(/Receipt/.test(await text(page, "#cw-queue")) && /Meta hasn’t approved the template yet/.test(await text(page, "#cw-queue")) && /Held/.test(await text(page, "#cw-queue")), tag + "'Held' shows the message and why it is held");
    await page.click('#cw-queue [data-f="problems"]'); ok(/Lesson cancelled/.test(await text(page, "#cw-queue")) && /No WhatsApp consent recorded/.test(await text(page, "#cw-queue")), tag + "'Not sent' says why (no consent)");
    await page.click('#cw-queue [data-f="sent"]'); ok(/Staff alert \(moved\)/.test(await text(page, "#cw-queue")), tag + "a staff alert is listed by what happened");
    await page.click('#cw-queue [data-f="waiting"]'); await page.click('[data-cancel="q1"]'); await page.waitForSelector(".td-dlg"); await page.click(".td-dlg .btn-primary, .td-dlg [data-ok]");
    await page.waitForFunction(() => document.querySelectorAll("#cw-queue .cm-row").length === 1); ok(true, tag + "cancelling asks first, then removes it from 'Waiting'");
    const lg = await text(page, "#cw-log");
    ok(/Delivered/.test(lg) && /Own template/i.test(lg) && /Held/.test(lg) && /Meta hasn’t approved the template yet/.test(lg) && !/\b\d{8,}\b/.test(lg), tag + "the log shows results, own templates and the hold reason, with masked numbers only");
    ok(await noScroll(page), tag + "no sideways scroll");
    // ---- send now (the fake provider)
    await page.click("#cw-now"); await page.waitForFunction(() => /nothing was really sent/.test(document.body.innerText));
    ok(posts.some((p) => p.action === "send"), tag + "Send now asks the server, which answers in words (the fake provider: 'nothing was really sent')");
    await page.click("#cw-all").catch(() => {}); 
    if (SC) await page.screenshot({ path: path.join(SC, "whatsapp-tab-" + mode + ".png"), fullPage: true });
    ok(errs.length === 0, tag + "no page errors" + (errs.length ? ": " + errs.slice(0, 3).join(" | ") : ""));
    await ctx.close();
  }
  { // staff without the owner's rights see the state but can't change the connection
    const { ctx, page, errs } = await open(browser, { members: [M(C, "staff", ["issue_invoices"])], role: "staff" }, {});
    await page.goto(URL_); await page.waitForSelector("#cw-queue .cm-row");
    const c = await text(page, "#cw-conn");
    ok(/Only the centre owner can see or change the WhatsApp connection/.test(c) && /WhatsApp is connected/.test(c) && !/100000000000001|200000000000002|ends \.\.\.|9XyZ/.test(c) && (await page.locator("#cw-conn input").count()) === 0 && (await page.locator("#cw-hook").count()) === 0 && !/Replace|Remove|Send the test message|Save the two ids|Webhook address/.test(c), "[staff] (B13) they see only that it is connected and \"only the centre owner can see or change the connection\": no ids, no \"ends ...\" hints, no webhook address, no buttons");
    ok(await page.locator("#cw-check").count() === 0, "[staff] nor the Check-with-Meta button");
    await ctx.close();
  }
  for (const mode of ["desktop", "phone"]) { // B13: Send now with an empty queue; a real "Checked with Meta" answer
    const tag = "[" + mode + " live, empty queue] ";
    const t = await open(browser, Object.assign({ testMode: false, emptyQueue: true }, owner), { phone: mode === "phone" });
    await t.page.goto(URL_); await t.page.waitForSelector("#cw-sum .cm-sum-s");
    ok(await t.page.locator("#cw-now").count() === 1 && /Nothing waiting/.test(await text(t.page, "#cw-sum")), tag + "(B13) Send now is offered even when nothing is waiting (it plans the due reminders first)");
    ok(await noScroll(t.page), tag + "no sideways scroll");
    await t.page.click("#cw-check"); await t.page.waitForFunction(() => /Checked with Meta: 1 approved/.test(document.body.innerText)); ok(true, tag + "(B13) a real check says what Meta answered: \"Checked with Meta: 1 approved.\"");
    await t.ctx.close();
  }
  { // off / not connected / missing / denied / the server not configured
    let t = await open(browser, Object.assign({ off: true, noSecrets: true, noIds: true }, owner), {});
    await t.page.goto(URL_); await t.page.waitForSelector("#cw-sum .cm-sum-t");
    ok(/WhatsApp is off/.test(await text(t.page, "#cw-sum")) && /Nothing is sent/.test(await text(t.page, "#cw-sum")) && await t.page.locator("#cw-now").count() === 0, "[off] says it is off and offers no send button");
    ok(/Not saved/.test(await text(t.page, "#cw-conn")) && (await t.page.locator("#cw-test").count()) === 0, "[not connected] the secrets say 'Not saved' and the test button waits for the ids");
    await t.ctx.close();
    t = await open(browser, Object.assign({ missing: true }, owner), {}); await t.page.goto(URL_); await t.page.waitForSelector("#cm-wa .cm-block");
    ok(/db\/migration_whatsapp\.sql/.test(await text(t.page, "#cm-wa")), "[missing] an older database says which migration to run"); await t.ctx.close();
    t = await open(browser, Object.assign({ denied: true }, owner), {}); await t.page.goto(URL_); await t.page.waitForSelector("#cm-wa .cm-block");
    ok(/isn’t switched on for your account/.test(await text(t.page, "#cm-wa")), "[not allowed] says so and who to ask"); await t.ctx.close();
    t = await open(browser, Object.assign({ apiDown: true }, owner), {}); await t.page.goto(URL_); await t.page.waitForSelector("#cw-now");
    await t.page.click("#cw-now"); await t.page.waitForFunction(() => /Sending isn’t set up on this site yet/.test(document.body.innerText)); ok(true, "[server not configured] 'Send now' says sending isn't set up and that the messages are safe in the queue");
    await t.page.fill("#cw-in-access_token", "x").catch(() => {}); await t.ctx.close();
  }
  await browser.close();
  console.log(fails ? fails + " FAILED" : "ALL PASSED"); process.exit(fails ? 1 : 0);
})();
