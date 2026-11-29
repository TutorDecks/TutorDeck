// Browser check for the tutor's Schedule page (T6 step 1: read only; step 2: Move / Put back / Cancel when the centre allows it; steps 3-4: Add a lesson, my weekly
// slots (add / change / stop) and Create lessons when the centre allows them). Not part of CI:
// needs Playwright + `python3 tests/server.py 8765`.
//   node tests/tutor-schedule.check.js [screenshot-dir]
// The database is stubbed (tutor_my_schedule / tutor_my_slots answer from the scenario); the real isolation between tutors and the
// "no money" rule are proved by tests/sql/tutor_schedule_test.sql on a real Postgres.
const { chromium } = require("playwright");
const fs = require("fs"), path = require("path");
const ROOT = path.resolve(__dirname, ".."), SC = process.argv[2] || null, BASE = "http://127.0.0.1:8765/";
const STUB = fs.readFileSync(path.join(ROOT, "tests/supabase-stub-signed-in.js"), "utf8");
const AXE = (() => { try { return fs.readFileSync(path.join(ROOT, "tests/node_modules/axe-core/axe.min.js"), "utf8"); } catch (e) { return null; } })();
let fails = 0; const ok = (c, m) => { console.log((c ? "PASS " : "FAIL ") + m); if (!c) fails++; };
async function axeCheck(page, tag) {
  if (!AXE) return console.log("skip accessibility (npm install in tests/ to enable)");
  await page.evaluate(AXE);
  const v = await page.evaluate(() => axe.run(document, { runOnly: ["wcag2a", "wcag2aa", "best-practice"] }).then((r) => r.violations.filter((x) => x.impact === "serious" || x.impact === "critical").map((x) => x.id + " (" + x.nodes.length + ") e.g. " + x.nodes[0].target.join(" "))));
  ok(v.length === 0, tag + ": accessibility" + (v.length ? " " + v.join("; ") : ""));
}
const STUB_PLUS = STUB + `;(function(){var o=window.supabase.createClient;window.supabase.createClient=function(){var c=o.apply(this,arguments);if(window.__override)window.__override(c);return c;};})();`;

function override(cfg) {
  window.__calls = [];
  window.__override = function (c) {
    var iso = function (n) { var d = new Date(); d.setDate(d.getDate() + n); var p = function (x) { return (x < 10 ? "0" : "") + x; }; return d.getFullYear() + "-" + p(d.getMonth() + 1) + "-" + p(d.getDate()); };
    var L = function (id, off, o) { return Object.assign({ lesson_id: id, org_id: "o2", org_name: "Test Tuition", student_id: "s" + id, student_name: "Pupil " + id, student_level: "P5", parent_contact: null,
      lesson_date: iso(off), start_time: "16:00:00", end_time: "17:00:00", minutes: 60, subject: "Math", trial: false, attendance: null, status: "scheduled", cancelled: false,
      postponed: false, covering: false, online_link: null, lesson_link: null, student_link: null, pending_request: null, holiday: null, can_postpone: false, can_revert: false, can_cancel: false, change_block: null, class_size: 0, awaiting_centre: false, added_by_you: false }, o || {}); };
    var lessons = (cfg.lessons || []).map(function (x) { return L(x[0], x[1], x[2]); });
    var origRpc = c.rpc.bind(c), origFrom = c.from.bind(c);
    c.rpc = function (n, a) {
      window.__calls.push([n, a]);
      if (n === "tutor_my_schedule") {
        if (cfg.notFound) return Promise.resolve({ data: null, error: { message: "NOT_FOUND" } });
        if (cfg.rpcError) return Promise.resolve({ data: null, error: { message: "boom" } });
        var inr = lessons.filter(function (l) { return l.lesson_date >= a.p_from && l.lesson_date <= a.p_to; }).sort(function (x, y) { return x.lesson_date < y.lesson_date ? -1 : x.lesson_date > y.lesson_date ? 1 : x.start_time < y.start_time ? -1 : 0; });
        var hol = (cfg.holidays || []).map(function (h) { return { org_id: "o2", name: h[2], starts_on: iso(h[0]), ends_on: iso(h[1]) }; }).filter(function (h) { return h.starts_on <= a.p_to && h.ends_on >= a.p_from; });
        return Promise.resolve({ data: { today: iso(0), from: a.p_from, to: a.p_to, orgs: [{ org_id: "o2", name: "Test Tuition", today: iso(0), timetable_editing: cfg.editing || "admin_only", can_edit: !!(cfg.canPostpone || cfg.canCancel), can_postpone: !!cfg.canPostpone, can_cancel: !!cfg.canCancel,
          can_one_off: !!cfg.canOneOff, proposes: !!cfg.proposes, can_link: !!cfg.canLink, requests_pending: (cfg.requests || []).filter(function (q) { return q.status === "pending"; }).length, can_slots: !!cfg.canSlots, can_generate: !!cfg.canGenerate,
          min_notice_hours: 24, max_changes_per_month: cfg.changesLeft == null ? 0 : 5, changes_left: cfg.changesLeft == null ? null : cfg.changesLeft }], lessons: inr, holidays: hol }, error: null });
      }
      if (n === "tutor_postpone_lesson" || n === "tutor_revert_lesson" || n === "tutor_cancel_lesson") {
        if (cfg.changeError) return Promise.resolve({ data: null, error: { message: cfg.changeError } });
        if (cfg.proposes) return Promise.resolve({ data: { requested: true, request_id: "rqnew", kind: "x", status: "pending" }, error: null });
        return new Promise(function (res) { setTimeout(function () { res({ data: { lesson_id: a.p_lesson, lessons: 1, what: n === "tutor_cancel_lesson" ? "cancelled" : n === "tutor_revert_lesson" ? "reverted" : "moved",
          lesson_date: a.p_date || iso(2), start_time: (a.p_start || "15:00") + ":00", end_time: "16:00:00", cancelled: n === "tutor_cancel_lesson" }, error: null }); }, 150); });
      }
      if (n === "tutor_my_slots") return Promise.resolve({ data: (cfg.slots || []).map(function (s, i) { return { slot_id: "sl" + i, org_id: "o2", org_name: "Test Tuition", weekday: s[0], start_time: s[1], end_time: s[2], subject: s[3], student_id: "x" + i, student_name: s[4], student_level: s[5], session_key: s[6] || null, timetable_editing: cfg.editing || "admin_only", can_change: !!s[7], is_group: !!s[6], awaiting_centre: !!s[8] }; }), error: null });
      if (n === "tutor_my_students") return Promise.resolve({ data: cfg.students || [], error: null });
      if (n === "tutor_add_lesson" || n === "tutor_save_slot" || n === "tutor_stop_slot" || n === "tutor_generate_lessons") {
        if (cfg.ownError) return Promise.resolve({ data: null, error: { message: cfg.ownError } });
        if (cfg.proposes) return Promise.resolve({ data: { requested: true, request_id: "rqnew", kind: "x", status: "pending" }, error: null });
        return new Promise(function (res) { setTimeout(function () { res({ error: null, data:
          n === "tutor_add_lesson" ? { lesson_id: "new1", lesson_date: a.p_date, start_time: a.p_start + ":00", end_time: a.p_end + ":00", awaiting_centre: !!cfg.awaiting }
          : n === "tutor_save_slot" ? { slot_id: a.p_slot || "slnew", added: !a.p_slot, lessons_left: a.p_slot ? 2 : 0, awaiting_centre: !!cfg.awaiting }
          : n === "tutor_stop_slot" ? { stopped: 1, lessons_left: 2 }
          : { from: a.p_from, to: a.p_to, created: 7, skipped: 3, holidays: 1, ended: 0, too_soon: 1, not_assigned: 0, awaiting_centre: cfg.awaiting ? 2 : 0, slots: 2 } }); }, 150); });
      }
      if (n === "tutor_my_requests") return cfg.requestsError ? Promise.resolve({ data: null, error: { message: "boom" } }) : Promise.resolve({ data: { today: iso(0), rows: cfg.requests || [] }, error: null });
      if (n === "tutor_set_link") {
        if (cfg.linkError) return Promise.resolve({ data: null, error: { message: cfg.linkError } });
        return Promise.resolve({ data: cfg.proposes ? { requested: true, request_id: "rqlink", kind: "link", status: "pending" } : { changed: true, scope: a.p_lesson ? "lesson" : "student", online_link: a.p_link || null }, error: null });
      }
      if (n === "tutor_cancel_request") return Promise.resolve({ data: { request_id: a.p_request, status: "cancelled", already: false }, error: null });
      if (n === "tutor_my_lessons") return Promise.resolve({ data: [], error: null });
      return origRpc(n, a);
    };
    c.from = function (t) {
      if (t === "memberships" && cfg.role) { var q = { select: function () { return q; }, eq: function () { return q; }, then: function (r, j) { return Promise.resolve({ data: cfg.role.memberships, error: null }).then(r, j); } }; return q; }
      if (t === "students" && cfg.role && cfg.role.studentCount != null) { var s = { select: function () { return s; }, then: function (r, j) { return Promise.resolve({ data: [], count: cfg.role.studentCount, error: null }).then(r, j); } }; return s; }
      return origFrom(t);
    };
  };
}
async function open(browser, vp, theme, cfg, url) {
  const ctx = await browser.newContext(vp === "phone" ? { viewport: { width: 390, height: 844 }, isMobile: true, deviceScaleFactor: 2 } : { viewport: { width: 1100, height: 900 } });
  await ctx.addInitScript((t) => { try { localStorage.setItem("td_theme", t); } catch (e) {} }, theme);
  await ctx.route(/^(?!http:\/\/127\.0\.0\.1).*/, (r) => r.abort());
  const page = await ctx.newPage(); const errs = [];
  await page.route("**/assets/vendor/supabase-2.118.0.js", (r) => r.fulfill({ body: STUB_PLUS, contentType: "application/javascript" }));
  await page.addInitScript(override, cfg);
  page.on("pageerror", (e) => errs.push(e.message));
  page.on("console", (m) => { if (m.type() === "error" && !/Failed to load resource/.test(m.text())) errs.push("console: " + m.text()); });
  await page.goto(BASE + url, { waitUntil: "load" }); await page.waitForTimeout(1300);
  return { ctx, page, errs };
}
// B10-FIX F6: on a phone the round buttons (Client-view eye, dark switch, +) float over the page. Whatever the page's last line is, it must be able to scroll clear of them.
//   node tests/fab-room.check.js        (needs Playwright + `python3 tests/server.py 8765`)
const dow = (new Date().getDay() + 6) % 7;
const CFG = { lessons: [["n", 20 - dow, { student_name: "Far pupil" }]], holidays: [], slots: [] };
async function measure(page) {
  await page.evaluate(() => window.scrollTo(0, document.documentElement.scrollHeight)); await page.waitForTimeout(400);
  return page.evaluate(() => {
    const fabs = Array.prototype.slice.call(document.querySelectorAll(".cv-fab,.td-fab,.cal-fab,.th-fab")).filter((e) => e.offsetParent !== null || getComputedStyle(e).position === "fixed");
    const top = Math.min.apply(null, fabs.map((e) => e.getBoundingClientRect().top).concat([window.innerHeight]));
    const main = document.querySelector(".content") || document.querySelector(".main");
    let last = null; main.querySelectorAll("*").forEach((e) => { const r = e.getBoundingClientRect(); if (r.height > 0 && r.width > 0 && getComputedStyle(e).visibility !== "hidden" && (!last || r.bottom > last.bottom)) last = { bottom: r.bottom, cls: e.className || e.tagName }; });
    return { fabTop: top, lastBottom: last ? last.bottom : 0, lastCls: last ? String(last.cls) : "", fabs: fabs.length, scrollable: document.documentElement.scrollHeight > window.innerHeight + 2 };
  });
}
(async () => {
  const b = await chromium.launch();
  for (const [url, theme] of [["tutor-schedule", "light"], ["tutor-schedule", "dark"], ["tutor", "light"]]) {
    const { ctx, page } = await open(b, "phone", theme, CFG, url);
    if (url === "tutor-schedule") { await page.click("#sc-v-cal"); await page.waitForTimeout(400); }
    const m = await measure(page);
    ok(m.fabs > 0, url + "/" + theme + ": the floating buttons are on the page (" + m.fabs + ")");
    ok(!m.scrollable || m.lastBottom <= m.fabTop - 4, url + "/" + theme + ": scrolled to the end, the last line (" + m.lastCls + ", bottom " + Math.round(m.lastBottom) + ") ends above the buttons (top " + Math.round(m.fabTop) + ")");
    await ctx.close();
  }
  // at rest (scrolled to the top): the empty-day line of the Schedule week must not sit under a button
  { const { ctx, page } = await open(b, "phone", "light", { lessons: [], holidays: [], slots: [] }, "tutor-schedule");
    await page.click("#sc-v-cal"); await page.waitForTimeout(400);
    const m0 = await measure(page);
    ok(m0.scrollable ? m0.lastBottom <= m0.fabTop - 4 : true, "tutor-schedule Week: scrolled to the end, the empty-day line ends above the buttons (bottom " + Math.round(m0.lastBottom) + ", buttons " + Math.round(m0.fabTop) + ", " + m0.lastCls + ")");
    await page.evaluate(() => window.scrollTo(0, 0)); await page.waitForTimeout(200);
    const r = await page.evaluate(() => {
      const el = document.querySelector(".sc-none"); if (!el) return null; const a = el.getBoundingClientRect();
      const hit = Array.prototype.slice.call(document.querySelectorAll(".cv-fab,.td-fab,.cal-fab,.th-fab")).filter((f) => { const c = f.getBoundingClientRect(); return !(c.right < a.left || c.left > a.right || c.bottom < a.top || c.top > a.bottom); });
      return { n: hit.length, top: a.top, bottom: a.bottom, vh: window.innerHeight };
    });
    ok(r && r.n === 0, "tutor-schedule: the \"No lessons on…\" line is not under a button at rest (" + JSON.stringify(r) + ")");
    await ctx.close(); }
  await b.close();
  console.log(fails ? fails + " FAILED" : "all passed"); process.exit(fails ? 1 : 0);
})();
