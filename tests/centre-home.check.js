// Browser check for the centre Home and the centre menu (T3 step 1). Not part of CI: needs Playwright + `python3 tests/server.py 8765`.
//   node tests/centre-home.check.js [screenshot-dir]
// Made-up Supabase stand-in: the person's memberships and the answer of staff_home() are replaced per scenario.
const { chromium } = require("playwright");
const fs = require("fs"), path = require("path");
const ROOT = path.resolve(__dirname, ".."), SC = process.argv[2] || null, BASE = "http://127.0.0.1:8765/";
const STUB = fs.readFileSync(path.join(ROOT, "tests/supabase-stub-signed-in.js"), "utf8");
const STUB_PLUS = STUB + `;(function(){var o=window.supabase.createClient;window.supabase.createClient=function(){var c=o.apply(this,arguments);if(window.__override)window.__override(c);return c;};})();`;
let fails = 0; const ok = (c, m) => { console.log((c ? "PASS " : "FAIL ") + m); if (!c) fails++; };

const SOLO = { id: "s1", kind: "solo", trading_name: "Empty Shell" }, C = { id: "c1", kind: "centre", trading_name: "Demo Learning Centre" };
const M = (o, role, permissions) => ({ org_id: o.id, user_id: "u1", role, status: "active", permissions: permissions || [], organisations: o });
const TODAY = new Date().toISOString().slice(0, 10);
const FULL = { org_id: "c1", org_name: "Demo Learning Centre", status: "active", today: TODAY, can: { students: true, timetable: true, charges: true },
  students_active: 8, today_lessons: 6, today_marked: 1, today_to_mark: 5, unmarked_past: 3, no_tutor_14d: 0, trials_this_month: 0, pending_charges: 1 };
const FRONT = Object.assign({}, FULL, { can: { students: true, timetable: false, charges: false }, today_lessons: null, today_marked: null, today_to_mark: null, unmarked_past: null, no_tutor_14d: null, trials_this_month: null, pending_charges: null });
function override(cfg) {
  window.__override = function (c) {
    var from = c.from.bind(c), rpc = c.rpc.bind(c);
    c.rpc = function (n, a) { window.__calls = window.__calls || []; window.__calls.push([n, a]);
      if (n === "staff_tutor_changes") return Promise.resolve(cfg.changesError ? { data: null, error: { message: "NOT_ALLOWED: no" } } : { data: cfg.changes || null, error: null });
      if (n === "staff_schedule_requests") { if (cfg.requestsError) return Promise.resolve({ data: null, error: { message: "boom" } });
        var list = (cfg.requests || []).filter(function (r) { return a.p_status === "all" || r.status === "pending"; });
        return Promise.resolve({ data: { today: cfg.requestsToday, pending: (cfg.requests || []).filter(function (r) { return r.status === "pending"; }).length, can_decide: cfg.canDecide !== false, status: a.p_status, rows: list }, error: null }); }
      if (n === "staff_decide_request") { if (cfg.decideError) return Promise.resolve({ data: null, error: { message: cfg.decideError } });
        var q = (cfg.requests || []).filter(function (r) { return r.request_id === a.p_request; })[0];
        if (q && a.p_decision === "approve") q.status = cfg.approveStatus || "approved"; if (q && a.p_decision === "decline") { q.status = "declined"; q.decision_reason = a.p_reason; }
        return Promise.resolve({ data: { request_id: a.p_request, status: q ? q.status : "approved", already: false, reason: "The lesson has been marked since the request was made" }, error: null }); }
      if (n === "staff_home") return Promise.resolve(cfg.home.error ? { data: null, error: cfg.home.error } : { data: cfg.home, error: null }); return rpc(n, a); };
    c.from = function (t) {
      if (t === "students") {
        var q = from(t), sel = q.select;
        q.select = function (cols, opt) {
          if (!(opt && opt.head)) return sel.apply(q, arguments);
          var o = {}; ["eq", "neq", "in", "is"].forEach(function (m) { o[m] = function () { return o; }; });
          o.then = function (r, j) { return Promise.resolve({ data: null, count: 0, error: null }).then(r, j); };
          return o;
        };
        return q;
      }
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
  await ctx.route(/^(?!http:\/\/127\.0\.0\.1).*/, (r) => r.abort());
  const page = await ctx.newPage(), errs = [];
  page.on("pageerror", (e) => errs.push(String(e)));
  page.on("console", (m) => { if (m.type() === "error" && !/Failed to load resource|net::ERR/.test(m.text())) errs.push(m.text()); });
  await page.route("**/assets/vendor/supabase-2.118.0.js", (r) => r.fulfill({ body: STUB_PLUS, contentType: "application/javascript" }));
  await page.addInitScript(override, cfg);
  return { ctx, page, errs };
}
const txt = (page) => page.locator("#content").innerText();
const tabs = (page, phone) => page.locator(phone ? ".tabbar a" : ".tn-links a").filter({ visible: true }).allInnerTexts().then((a) => a.map((x) => x.replace(/\s*\n?\s*soon\s*\(coming next\)/i, "").replace(/\s*soon$/i, "").trim()));

(async () => {
  const browser = await chromium.launch();
  for (const mode of ["desktop", "phone", "dark"]) {
    const phone = mode === "phone";
    // owner: solo shell is hidden, Home lands on the centre page with the counts
    { const { ctx, page, errs } = await open(browser, { members: [M(SOLO, "owner"), M(C, "owner")], home: FULL }, { phone, dark: mode === "dark" });
      await page.goto(BASE + "home"); await page.waitForURL(/centre\?id=c1/); await page.waitForSelector(".tile, .ch-tile");
      const t = await txt(page);
      ok(/6\s*\n?\s*lessons today/.test(t) && /5\s*\n?\s*still to mark/.test(t) && /8\s*\n?\s*active students/.test(t), mode + " owner: Home shows the demo counts");
      ok(/1\s*\n?\s*charge to confirm/.test(t) && /3\s*\n?\s*past lessons not marked/.test(t), mode + " owner: pending items shown");
      ok(!/S\$|\$\d/.test(t), mode + " owner: no money on the page");
      ok((await tabs(page, phone)).slice(0, 4).join("|") === "Home|Timetable|Students|Attendance" || (phone && (await tabs(page, true)).slice(0, 4).join("|") === "Home|Timetable|Students|Attendance"), mode + " owner: tabs Home · Timetable · Students · Attendance (got " + (await tabs(page, phone)).join("|") + ")");
      ok(await page.locator(".soon-pill").filter({ visible: true }).count() === 0, mode + " owner: no tab is marked soon (all four are built)");
      ok(await page.locator(".org-sw").count() === 0, mode + " owner: no chip for an empty solo shell");
      if (SC) await page.screenshot({ path: path.join(SC, "home-" + mode + ".png"), fullPage: false });
      // coming-next tab: a real page, not a dead link
      await page.goto(BASE + "centre.html?id=c1&tab=timetable"); await page.waitForURL(/centre-timetable/);
      ok(true, mode + " owner: an old ?tab=timetable link goes to the Timetable page");
      await page.goto(BASE + "centre?id=c1&tab=nonsense"); await page.waitForSelector(".ch-empty");
      ok(/doesn.t exist|Not available/.test(await txt(page)), mode + " owner: an unknown tab gets a plain message");
      if (phone) { await page.locator("#tl-more").click(); const sheet = await page.locator("#tl-sheet").innerText();
        ok(/Centre settings/.test(sheet) && /Your centres/.test(sheet), "phone: More holds Centre settings and Your centres"); if (SC) await page.screenshot({ path: path.join(SC, "more-phone.png") }); }
      ok(errs.length === 0, mode + " owner: no console errors " + errs.join("|")); await ctx.close(); }
  }
  // full staff: same as owner
  { const { ctx, page, errs } = await open(browser, { members: [M(SOLO, "owner"), M(C, "staff", ["manage_timetable", "manage_students", "issue_invoices"])], home: FULL });
    await page.goto(BASE + "home"); await page.waitForURL(/centre\?id=c1/); await page.waitForSelector(".ch-tile");
    ok((await tabs(page)).join("|") === "Home|Timetable|Students|Attendance|Money", "staff (full, with Issue invoices): five tabs, Money included (T4 S2)");
    ok(/6\s*\n?\s*lessons today/.test(await txt(page)), "staff (full): sees the same counts as the owner");
    ok(await page.locator(".org-sw").count() === 0, "staff: empty solo shell hidden, lands in the centre");
    ok(errs.length === 0, "staff (full): no console errors " + errs.join("|")); await ctx.close(); }
  // T6 step 2: the Tutor changes list on Home (staff_tutor_changes), at phone width, light and dark; the notify_family setting; empty; unreadable; not for front desk
  const D = (n) => { const d = new Date(Date.now() - new Date().getTimezoneOffset() * 60000); d.setUTCDate(d.getUTCDate() + n); return d.toISOString().slice(0, 10); };
  const row = (id, what, tutor, student, over) => Object.assign({ lesson_id: id, what, changed_at: new Date().toISOString(), reason: "unwell", tutor_id: "m1", tutor_name: tutor, student_id: "s" + id, student_name: student, subject: "Math",
    lesson_date: D(3), start_time: "16:00:00", end_time: "17:00:00", from_date: D(1), from_start: "15:00:00", cancelled: what === "cancelled", tell_family: true }, over || {});
  const CH = { today: TODAY, days: 7, tell_family: true, rows: [row("a", "moved", "Tutor One", "Aiden Tan"), row("b", "cancelled", "Tutor Two", "Bea Lim", { reason: "has a clash" }), row("c", "reverted", "Tutor One", "Cal Ong", { changed_at: new Date(Date.now() - 2 * 86400000).toISOString() })] };
  for (const dark of [false, true]) {
    const tag = "tutor changes " + (dark ? "dark" : "light") + ": ";
    const { ctx, page, errs } = await open(browser, { members: [M(SOLO, "owner"), M(C, "owner")], home: FULL, changes: CH }, { phone: true, dark });
    await page.goto(BASE + "centre?id=c1"); await page.waitForSelector("#ch-changes");
    const t = (await page.locator("#ch").innerText()).replace(/\s+/g, " ");
    ok(/Tutor changes/i.test(t) && /Tutor One moved Aiden Tan/.test(t) && /Tutor Two cancelled Bea Lim/.test(t) && /Tutor One put Cal Ong back to the usual time/.test(t), tag + "the three changes are listed in plain words");
    ok(await page.locator(".ch-chip", { hasText: "Tell the family" }).count() === 3 && /today/.test(t) && /2 days ago/.test(t), tag + "each says to tell the family, and how long ago");
    ok(/has a clash/.test(t) && /\(cancelled\)/.test(t), tag + "the reason and the cancelled lesson are shown");
    ok((await page.locator("#ch-changes a").first().getAttribute("href")).startsWith("centre-timetable?id=c1&date=" + D(3) + "&view=day"), tag + "a row opens that day on the Timetable");
    ok(!/S\$|\$\d|price|\brate\b|\bpaid\b|charge/i.test(t.replace(/charges? to confirm/g, "").replace(/at no charge to them/, "")), tag + "no money in the list");
    ok(await page.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth + 1), tag + "no sideways scroll at 390px");
    if (SC) await page.screenshot({ path: path.join(SC, "tutor-changes-home-" + (dark ? "dark" : "light") + ".png"), fullPage: true });
    ok(errs.length === 0, tag + "no console errors " + errs.join("|")); await ctx.close();
  }
  { const { ctx, page } = await open(browser, { members: [M(SOLO, "owner"), M(C, "owner")], home: FULL, changes: Object.assign({}, CH, { tell_family: false, rows: CH.rows.map((r) => Object.assign({}, r, { tell_family: false })) }) }, { phone: true });
    await page.goto(BASE + "centre?id=c1"); await page.waitForSelector("#ch-changes");
    ok(await page.locator(".ch-chip").count() === 0 && /listed for your information/.test(await page.locator("#ch").innerText()), "notify_family off: the list is still there, but nothing says to tell the family"); await ctx.close(); }
  // T6 steps 3-4: a lesson a tutor ADDED, a weekly slot, and one line per "Create lessons" press
  { const rows = [row("n1", "added", "Tutor One", "Aiden Tan", { kind: "lesson", awaiting_centre: true, from_date: null, from_start: null, reason: null }),
                  { kind: "slot", slot_id: "sl1", what: "added", changed_at: new Date().toISOString(), tutor_id: "m1", tutor_name: "Tutor One", student_id: "s1", student_name: "Aiden Tan", subject: "Math", weekday: 1, start_time: "16:00:00", end_time: "17:00:00", awaiting_centre: false, tell_family: true },
                  { kind: "run", what: "generated", changed_at: new Date().toISOString(), tutor_id: "m2", tutor_name: "Tutor Two", created: 11, from_date: D(0), to_date: D(27), awaiting_centre: false, tell_family: true }];
    const { ctx, page, errs } = await open(browser, { members: [M(SOLO, "owner"), M(C, "owner")], home: FULL, changes: { today: TODAY, days: 7, tell_family: true, rows } }, { phone: true });
    await page.goto(BASE + "centre?id=c1"); await page.waitForSelector("#ch-changes");
    const t = (await page.locator("#ch-changes").innerText()).replace(/\s+/g, " ");
    ok(/Tutor One added a lesson for Aiden Tan/.test(t) && /Tutor One added a weekly slot for Aiden Tan/.test(t) && /Tutor Two created 11 lessons from their weekly slots/.test(t) && /Every Tuesday 4:00 pm – 5:00 pm/.test(t), "tutor changes: an added lesson, a slot and a press are each one plain line");
    ok(await page.locator(".ch-chip", { hasText: "Price to confirm" }).count() === 1 && await page.locator(".ch-chip", { hasText: "Tell the family" }).count() === 2, "only the lesson whose details the centre must confirm says 'Price to confirm'; a press has no 'tell the family' (the lessons it made are the tutor's own slots)");
    const hrefs = await page.locator("#ch-changes a").evaluateAll((e) => e.map((x) => x.getAttribute("href")));
    ok(hrefs[0].includes("&date=" + D(3) + "&view=day") && hrefs[1].endsWith("&view=next14") && hrefs[2].endsWith("&view=next14") && hrefs.every((h) => !/undefined|null/.test(h)), "a lesson opens its day; a slot and a press open the next two weeks: " + hrefs.join(" "));
    ok(await page.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth + 1) && errs.length === 0, "no sideways scroll at 390px, no console errors " + errs.join("|")); await ctx.close(); }
  { const { ctx, page } = await open(browser, { members: [M(SOLO, "owner"), M(C, "owner")], home: FULL, changes: { today: TODAY, days: 7, tell_family: true, rows: [] } }, { phone: true });
    await page.goto(BASE + "centre?id=c1"); await page.waitForSelector(".ch-tile");
    ok(await page.locator("#ch-changes").count() === 0 && !/Tutor changes/.test(await page.locator("#ch").innerText()), "no changes: no 'Tutor changes' section at all"); await ctx.close(); }
  { const { ctx, page, errs } = await open(browser, { members: [M(SOLO, "owner"), M(C, "owner")], home: FULL, changesError: true }, { phone: true });
    await page.goto(BASE + "centre?id=c1"); await page.waitForSelector(".ch-tile");
    ok(await page.locator("#ch-changes").count() === 0 && /lessons today/.test(await page.locator("#ch").innerText()) && errs.length === 0, "if the list can't be read the Home is unchanged, with no error"); await ctx.close(); }
  { const { ctx, page } = await open(browser, { members: [M(SOLO, "owner"), M(C, "staff", ["manage_students"])], home: FRONT, changes: CH }, { phone: true });
    await page.goto(BASE + "centre?id=c1"); await page.waitForSelector(".ch-tile");
    ok((await page.evaluate(() => (window.__calls || []).filter((c) => c[0] === "staff_tutor_changes").length)) === 0 && await page.locator("#ch-changes").count() === 0, "front desk (no timetable permission): the list isn't asked for and isn't shown"); await ctx.close(); }
  // front desk: Students only
  for (const phone of [false, true]) {
    const { ctx, page, errs } = await open(browser, { members: [M(SOLO, "owner"), M(C, "staff", ["manage_students"])], home: FRONT }, { phone });
    await page.goto(BASE + "home"); await page.waitForURL(/centre\?id=c1/); await page.waitForSelector(".ch-tile");
    const t = await txt(page);
    ok((await tabs(page, phone)).slice(0, 2).join("|") === "Home|Timetable" && (await tabs(page, phone)).filter((x) => /Attendance/.test(x)).length === 0, "front desk" + (phone ? " (phone)" : "") + ": menu is Home · Timetable · Students (view-only Timetable, no Attendance)");
    ok(/8\s*\n?\s*active students/.test(t) && !/lessons today|still to mark|not marked|charge/.test(t), "front desk" + (phone ? " (phone)" : "") + ": only the student count, nothing about lessons or charges");
    await page.goto(BASE + "centre.html?id=c1&tab=attendance"); await page.waitForSelector(".ch-empty");
    ok(/Not available to you/.test(await txt(page)), "front desk: typing the Attendance address gives a plain 'not available'");
    if (SC && !phone) { await page.goto(BASE + "centre?id=c1"); await page.waitForSelector(".ch-tile"); await page.screenshot({ path: path.join(SC, "home-frontdesk.png") }); }
    ok(errs.length === 0, "front desk: no console errors " + errs.join("|")); await ctx.close(); }
  // errors: not found, and the migration missing
  { const { ctx, page } = await open(browser, { members: [M(SOLO, "owner"), M(C, "owner")], home: { error: { message: "NOT_FOUND" } } });
    await page.goto(BASE + "centre?id=c1"); await page.waitForSelector(".ch-empty"); ok(/Centre not available/.test(await txt(page)), "NOT_FOUND: friendly message"); await ctx.close(); }
  { const { ctx, page } = await open(browser, { members: [M(SOLO, "owner"), M(C, "owner")], home: { error: { code: "PGRST202", message: "Could not find the function" } } });
    await page.goto(BASE + "centre?id=c1"); await page.waitForSelector(".ch-empty"); ok(/Not switched on yet/.test(await txt(page)), "migration missing: plain message"); await ctx.close(); }
  // tutor only: sent to My lessons; solo only: sent Home
  { const { ctx, page } = await open(browser, { members: [M(SOLO, "owner"), M(C, "tutor")], home: FULL });
    await page.goto(BASE + "centre?id=c1"); await page.waitForTimeout(1500); ok(/\/tutor/.test(page.url()), "a centre tutor opening the centre page goes to My lessons (" + page.url() + ")"); await ctx.close(); }
  { const { ctx, page } = await open(browser, { members: [M(SOLO, "owner")], home: FULL });
    await page.goto(BASE + "centre"); await page.waitForTimeout(1500); ok(/\/home/.test(page.url()), "a solo login opening the centre page goes Home (" + page.url() + ")");
    await page.waitForSelector(".topnav"); ok((await tabs(page)).includes("Dashboard") || (await tabs(page)).includes("Home"), "solo menu unchanged"); await ctx.close(); }
  // T6 step 6: "Waiting for you" on Home and the Requests list (staff_schedule_requests / staff_decide_request), phone width, light and dark
  const RQ = (id, o) => Object.assign({ request_id: id, kind: "postpone", status: "pending", tutor_name: "Tutor One", student_name: "Aiden Tan", subject: "Math", lesson_date: D(5), start_time: "16:00:00", end_time: "17:00:00",
    new_date: D(9), new_start: "17:00:00", reason: "Away that day", created_at: new Date().toISOString(), expires_at: new Date(Date.now() + 12 * 864e5).toISOString(), can_decide: true }, o || {});
  const REQS = () => [RQ("q1"), RQ("q2", { kind: "cancel", student_name: "Bea Lim", reason: "Family trip" }), RQ("q3", { kind: "link", student_name: "Cal Ong", link: "https://meet.example.com/x", link_scope: "student", reason: null }),
    RQ("q4", { status: "approved", decided_by_name: "Staff Sam", student_name: "Dee Koh" }), RQ("q5", { status: "declined", decided_by_name: "Staff Sam", decision_reason: "We need it", student_name: "Eve Ng" })];
  for (const dark of [false, true]) {
    const tag = "requests " + (dark ? "dark" : "light") + ": ";
    const { ctx, page, errs } = await open(browser, { members: [M(SOLO, "owner"), M(C, "owner")], home: FULL, requests: REQS(), requestsToday: TODAY }, { phone: true, dark });
    await page.goto(BASE + "centre?id=c1"); await page.waitForSelector(".ch-req");
    let t = (await page.locator("#ch").innerText()).replace(/\s+/g, " ");
    ok(/Waiting for you · 3/i.test(t) && /Tutor One asks to move Aiden Tan/.test(t) && /Move to /.test(t) && /Tutor One asks to cancel Bea Lim/.test(t) && /Set the online link for this student/.test(t) && /Away that day/.test(t), tag + "Home shows the three waiting requests in plain words");
    ok(await page.locator(".ch-req").count() === 3 && !/Dee Koh|Eve Ng/.test(t), tag + "answered ones are not on Home");
    ok(await page.locator("[data-approve]").count() === 3 && await page.locator("[data-decline]").count() === 3, tag + "each has Approve and Decline");
    ok(!/S\$|\$\d|price|\brate\b|\bpaid\b/i.test(t), tag + "no money on the list");
    ok(await page.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth + 1), tag + "no sideways scroll at 390px");
    if (SC) await page.screenshot({ path: path.join(SC, "requests-home-" + (dark ? "dark" : "light") + ".png"), fullPage: true });
    // decline needs a reason
    await page.locator('[data-decline="q1"]').click();
    await page.locator('[data-decline-go="q1"]').click();
    ok(/say why/i.test(await page.locator('.ch-req[data-req="q1"] .ch-req-msg').innerText()) && !(await page.evaluate(() => (window.__calls || []).some((c) => c[0] === "staff_decide_request"))), tag + "declining without a reason is refused on the page");
    await page.locator("#dr-q1").fill("We need that lesson to go ahead"); await page.locator('[data-decline-go="q1"]').click(); await page.waitForTimeout(500);
    const dec = await page.evaluate(() => window.__calls.filter((c) => c[0] === "staff_decide_request").map((c) => c[1]));
    ok(dec.length === 1 && dec[0].p_request === "q1" && dec[0].p_decision === "decline" && dec[0].p_reason === "We need that lesson to go ahead", tag + "decline sends the reason: " + JSON.stringify(dec[0]));
    ok(await page.locator(".ch-req").count() === 2 && /Declined\. The tutor will see your reason/.test(await page.locator("body").innerText()), tag + "the declined one leaves the list and the toast says so");
    await page.locator('[data-approve="q2"]').click(); await page.waitForTimeout(500);
    const ap = await page.evaluate(() => window.__calls.filter((c) => c[0] === "staff_decide_request").map((c) => c[1]));
    ok(ap.length === 2 && ap[1].p_decision === "approve" && ap[1].p_reason === null && await page.locator(".ch-req").count() === 1 && /Approved\. The change has been made/.test(await page.locator("body").innerText()), tag + "approve sends one call and says the change was made");
    // the full list
    await page.goto(BASE + "centre?id=c1&tab=requests"); await page.waitForSelector(".ch-req");
    t = (await page.locator("#ch").innerText()).replace(/\s+/g, " ");
    ok(/Waiting for you/i.test(t) && /Answered in the last 60 days/i.test(t) && /Approved by Staff Sam/.test(t) && /Declined by Staff Sam: We need it/.test(t), tag + "the Requests list shows waiting and answered, with who answered");
    ok(errs.length === 0, tag + "no console errors " + errs.join("|")); await ctx.close();
  }
  { // an approval that can no longer be done says why; a stale answer is plain
    const { ctx, page } = await open(browser, { members: [M(SOLO, "owner"), M(C, "owner")], home: FULL, requests: REQS(), requestsToday: TODAY, approveStatus: "no_longer_possible" }, { phone: true });
    await page.goto(BASE + "centre?id=c1"); await page.waitForSelector(".ch-req"); await page.locator('[data-approve="q1"]').click(); await page.waitForTimeout(500);
    ok(/This can.t be done any more: the lesson has been marked since the request was made\. Nothing was changed/.test(await page.locator("body").innerText()), "approve that no longer applies: says why and that nothing was changed"); await ctx.close(); }
  { const { ctx, page } = await open(browser, { members: [M(SOLO, "owner"), M(C, "owner")], home: FULL, requests: REQS(), requestsToday: TODAY, decideError: "ALREADY_DECIDED: this request has already been approved" }, { phone: true });
    await page.goto(BASE + "centre?id=c1"); await page.waitForSelector(".ch-req"); await page.locator('[data-approve="q1"]').click(); await page.waitForTimeout(400);
    ok(/already answered/.test(await page.locator('.ch-req[data-req="q1"] .ch-req-msg').innerText()) && !/ALREADY_DECIDED/.test(await page.locator("#ch").innerText()), "ALREADY_DECIDED is shown in plain words, and the buttons come back"); await ctx.close(); }
  // B14-FIX F1: a slot-change card says what is NOW first ("Now every Friday ..."), then what is asked ("Change the weekly slot to every Saturday ...")
  for (const dark of [false, true]) { const tag = "slot-change card " + (dark ? "dark" : "light") + ": ";
    const SC = RQ("q9", { kind: "slot_change", slot_id: "sl1", weekday: 5, slot_weekday: 4, slot_start: "16:00:00", slot_end: "17:00:00", new_start: "16:00:00", new_end: "17:00:00", from_date: D(20), lesson_date: null, reason: null });
    const { ctx, page } = await open(browser, { members: [M(SOLO, "owner"), M(C, "owner")], home: FULL, requests: [SC], requestsToday: TODAY }, { phone: true, dark });
    await page.goto(BASE + "centre?id=c1"); await page.waitForSelector(".ch-req");
    const ct = (await page.locator('.ch-req[data-req="q9"]').innerText()).replace(/\s+/g, " "), a = ct.indexOf("Now every Friday"), b = ct.indexOf("Change the weekly slot to every Saturday");
    ok(a >= 0 && b >= 0 && a < b, tag + "'Now every Friday ...' comes BEFORE 'Change the weekly slot to every Saturday ...' (" + ct.slice(0, 160) + ")"); await ctx.close(); }
  { const { ctx, page } = await open(browser, { members: [M(SOLO, "owner"), M(C, "owner")], home: FULL, requests: [], requestsToday: TODAY }, { phone: true });
    await page.goto(BASE + "centre?id=c1"); await page.waitForSelector(".ch-tile");
    ok(await page.locator(".ch-req").count() === 0 && !/Waiting for you/.test(await page.locator("#ch").innerText()), "no requests: Home shows no empty 'Waiting for you' block"); await ctx.close(); }
  { const { ctx, page } = await open(browser, { members: [M(SOLO, "owner"), M(C, "owner")], home: FULL, requestsError: true }, { phone: true });
    await page.goto(BASE + "centre?id=c1"); await page.waitForSelector(".ch-tile");
    ok(await page.locator(".ch-req").count() === 0, "if the requests can't be read (older database) Home still works"); await ctx.close(); }
  await browser.close();
  console.log(fails ? fails + " FAILED" : "all passed"); process.exit(fails ? 1 : 0);
})();
