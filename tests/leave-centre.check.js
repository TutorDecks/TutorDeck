// Browser check (T24c.5, a tutor leaves a centre): the People tab (End membership dialog, badges, a request, taking an end back), the Timetable's "Needs a tutor" card,
// the tutor's own "Ask to leave" card, and "Pay at a centre you left". Not part of CI: needs Playwright + `python3 tests/server.py 8765`.
//   node tests/leave-centre.check.js [screenshot-dir]
// The database is a small stand-in (tests/sql/leave_centre_test.sql proves the real rules). Here we check the SCREENS at 390px and on desktop, light and dark.
const { chromium } = require("playwright");
const fs = require("fs"), path = require("path");
const ROOT = path.resolve(__dirname, ".."), SC = process.argv[2] || null, BASE = "http://127.0.0.1:8765/";
const STUB = fs.readFileSync(path.join(ROOT, "tests/supabase-stub-signed-in.js"), "utf8");
const STUB_PLUS = STUB + `;(function(){var o=window.supabase.createClient;window.supabase.createClient=function(){var c=o.apply(this,arguments);if(window.__override)window.__override(c);return c;};})();`;
let fails = 0; const ok = (c, m) => { console.log((c ? "PASS " : "FAIL ") + m); if (!c) fails++; };
const SOLO = { id: "s1", kind: "solo", trading_name: "Empty Shell" }, C = { id: "c1", kind: "centre", trading_name: "Demo Learning Centre" };
const M = (o, role, permissions) => ({ org_id: o.id, user_id: "u1", role, status: "active", permissions: permissions || [], organisations: o });

function override(cfg) {
  var TODAY = "2026-11-30";
  var PEOPLE = [
    { id: "m0", name: "Olivia Owner", role: "owner", status: "active", invited: false, you: true },
    { id: "m1", name: "Tina Tutor", role: "tutor", status: "active", invited: false, you: false },
    { id: "m2", name: "Tom Tutor", role: "tutor", status: "active", invited: false, you: false },
    { id: "m3", name: "Wen Waiting", role: "tutor", status: "active", invited: false, you: false },
    { id: "m4", name: "Gone Gabe", role: "tutor", status: "ended", invited: false, you: false }
  ];
  var LEAVES = [
    { member_id: "m2", leave_id: "L2", state: "scheduled", last_day: "2026-12-14" },
    { member_id: "m3", leave_id: "L3", state: "requested", requested_last_day: "2026-12-20", note: "new job in January" },
    { member_id: "m4", leave_id: "L4", state: "ended", last_day: "2026-11-10" }
  ];
  window.__calls = [];
  window.__override = function (c) {
    var from = c.from.bind(c), rpc = c.rpc.bind(c);
    function preview(a) {
      var p = cfg.preview || {};
      return { today: TODAY, member: { id: a.p_member, name: "Tina Tutor", status: "active" }, last_day: a.p_last_day, notice_days: 14, min_notice_days: p.min || 0, notice_short: !!(p.min && a.p_last_day < "2026-12-10"),
        future_lessons: 12, weekly_slots: 2, assigned_students: 3, unmarked_past: 1, blocked: !!p.block,
        pay: { tracked: true, visible: !p.hidden, unsettled: !!p.pay, rule: p.block ? "block" : "warn", outstanding_cents: p.hidden ? null : 2000, held_cents: p.hidden ? null : 500, held_lessons: 1, waiting_invoice: 0, waiting_charge: 0, no_rate: 0 }, open: null };
    }
    c.rpc = function (nm, a) {
      window.__calls.push([nm, a]);
      var R = function (d) { return Promise.resolve({ data: d, error: null }); }, E = function (m) { return Promise.resolve({ data: null, error: { message: m } }); };
      if (nm === "staff_home") return R({ org_id: "c1", org_name: "Demo Learning Centre", status: "active", today: TODAY, can: { students: true, timetable: true, charges: false }, students_active: 3, today_lessons: 0, today_marked: 0, today_to_mark: 0, unmarked_past: 0, no_tutor_14d: 0, pending_charges: 0, trials_this_month: 0 });
      if (nm === "staff_people") return R({ today: TODAY, centre: "Demo Learning Centre", can_users: true, rows: PEOPLE });
      if (nm === "staff_leave_people") return cfg.noLeave ? Promise.resolve({ data: null, error: { code: "PGRST202", message: "Could not find the function public.staff_leave_people" } }) : R({ today: TODAY, rows: LEAVES, needs_lessons: 9, needs_slots: 2 });
      if (nm === "staff_leave_preview") return R(preview(a));
      if (nm === "staff_leave_start") return cfg.startError ? E(cfg.startError) : R({ leave_id: "LX", last_day: a.p_last_day, lessons_unassigned: 12, weekly_slots: 2, access_ends_on: "2026-12-15" });
      if (nm === "staff_leave_cancel" || nm === "staff_leave_decline") return R({ ok: true });
      if (nm === "staff_needs_tutor") return R({ today: TODAY, lessons_total: 9, slots_total: 2,
        lessons: [1, 2, 3, 4, 5, 6].map(function (i) { return { lesson_id: "l" + i, date: "2026-12-1" + i, start_time: "16:00:00", end_time: "17:00:00", student_name: "Kid " + i, subject: "Math", former_tutor: "Tom Tutor", last_day: "2026-12-14" }; }),
        slots: [{ slot_id: "s1", weekday: 2, start_time: "16:00:00", end_time: "17:00:00", student_name: "Kid 1", former_tutor: "Tom Tutor", last_day: "2026-12-14" }] });
      if (nm === "tutor_my_profile") return R([{ membership_id: "tm1", org_id: "c1", org_name: "Demo Learning Centre", display_name: "Tina Tutor", phone: null, email: "tina@example.test" }]);
      if (nm === "tutor_my_payout") return R([]);
      if (nm === "tutor_leave_state") return R(cfg.tutorState || [{ org_id: "c1", centre: "Demo Learning Centre", today: TODAY, state: "none", last_day: null, requested_last_day: null, note: null }]);
      if (nm === "tutor_leave_request" || nm === "tutor_leave_withdraw") return R({ ok: true });
      if (nm === "tutor_ended_pay_centres") return R(cfg.ended === false ? [] : [{ org_id: "c1", org_name: "Demo Learning Centre", left_on: "2026-11-20", view_until: "2027-11-20", pay_view: cfg.payView || "per_lesson_and_total" }]);
      if (nm === "tutor_ended_pay_month") return R([{ org_id: "c1", org_name: "Demo Learning Centre", period_from: "2026-11-01", period_to: "2026-11-30", pay_view: "per_lesson_and_total", lessons: 2, earned_cents: 4000, adjustments_cents: -500, carry_cents: 0, total_cents: 3500, pending_lessons: 1, run_recorded: false }]);
      if (nm === "tutor_ended_pay_lessons") return R([{ org_id: "c1", lesson_id: "x1", lesson_date: "2026-11-05", pay_state: "amount", pay_cents: 2000 }, { org_id: "c1", lesson_id: "x2", lesson_date: "2026-11-12", pay_state: "pending", pay_cents: null }]);
      return rpc(nm, a);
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
  const ctx = await browser.newContext(opt.phone ? { viewport: { width: 390, height: 844 }, isMobile: true } : { viewport: { width: 1280, height: 800 } });
  await ctx.addInitScript((t) => { try { if (t) localStorage.setItem("td_theme", t); } catch (e) {} }, opt.dark ? "dark" : "");
  // the role is remembered on the FIRST page only: a page that corrects it must not be overruled by this script
  if (opt.role) await ctx.addInitScript((r) => { try { if (localStorage.getItem("td:u1:role") === null && !sessionStorage.getItem("seeded")) { sessionStorage.setItem("seeded", "1"); localStorage.setItem("td:u1:role", JSON.stringify({ v: r, at: Date.now() })); } } catch (e) {} }, opt.role);
  await ctx.route(/^(?!http:\/\/127\.0\.0\.1).*/, (r) => r.abort());
  const page = await ctx.newPage(), errs = [];
  page.on("pageerror", (e) => errs.push(String(e)));
  page.on("console", (m) => { if (m.type() === "error" && !/Failed to load resource|net::ERR/.test(m.text())) errs.push(m.text()); });
  await page.route("**/assets/vendor/supabase-2.118.0.js", (r) => r.fulfill({ body: STUB_PLUS, contentType: "application/javascript" }));
  await page.addInitScript(override, cfg);
  return { ctx, page, errs };
}
const shot = async (page, name) => { if (SC) { fs.mkdirSync(SC, { recursive: true }); await page.screenshot({ path: path.join(SC, name + ".png"), fullPage: true }); } };
// the app focuses the first field 30 ms after a dialog opens; wait for that, or a fast fill() can land in the wrong field
const dlg = async (page) => { await page.waitForSelector(".td-dlg-box"); await page.waitForTimeout(90); };
const noScroll = (page) => page.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth + 1);
const calls = (page, n) => page.evaluate((n) => (window.__calls || []).filter((c) => c[0] === n).map((c) => c[1]), n);

(async () => {
  const browser = await chromium.launch();
  const owner = { members: [M(SOLO, "owner"), M(C, "owner")] };
  for (const [name, phone, dark] of [["desktop-light", false, false], ["phone-light", true, false], ["phone-dark", true, true]]) {
    const tag = name + ": ";
    // ================= People tab
    let { ctx, page, errs } = await open(browser, owner, { phone, dark });
    await page.goto(BASE + "centre-people.html?id=c1"); await page.waitForSelector(".pp-row"); await page.waitForTimeout(300);
    const txt = await page.locator("#pp").innerText();
    ok(/Leaves on 14 Dec/.test(txt), tag + "a scheduled end shows 'Leaves on 14 Dec'");
    ok(/Asked to leave on 20 Dec/.test(txt) && /new job in January/.test(txt), tag + "a request shows 'Asked to leave on 20 Dec' and the tutor's message");
    ok(/Left on 10 Nov/.test(txt), tag + "a tutor who left shows 'Left on 10 Nov'");
    ok(/9 lessons and 2 weekly slots need a tutor/.test(txt), tag + "the People tab says how many lessons and slots need a tutor");
    ok(/1 left/.test(txt), tag + "the summary counts the person who left");
    const btn = await page.locator(".pp-act").allInnerTexts();
    ok(btn.join("|") === "End membership|Take back the last day|Choose a last day|Decline", tag + "buttons: End (Tina), Take back (Tom), Choose a last day + Decline (Wen), none for the one who left: " + btn.join("|"));
    ok(await noScroll(page), tag + "no sideways scroll on the People tab");
    await shot(page, "people-" + name);
    // End membership: Tina
    await page.locator(".pp-row", { hasText: "Tina Tutor" }).locator('[data-act="end"]').click();
    await dlg(page); await page.waitForTimeout(300);
    const yes = page.locator(".td-dlg [data-yes]");
    ok(await yes.isDisabled(), tag + "End membership stays off until there is a reason");
    const d1 = await page.locator(".td-dlg").innerText();
    ok(/12 lessons after \d+ \w+ will have no tutor/.test(d1) && /Nothing is deleted or cancelled/.test(d1) && /2 weekly slots/.test(d1) && /3 student links/.test(d1), tag + "the dialog says what happens, with counts");
    ok(!/S\$/.test(d1), tag + "pay is settled in this scenario: no pay warning");
    await shot(page, "end-dialog-" + name);
    await page.fill("#lv-reason", "moving abroad");
    ok(await yes.isEnabled(), tag + "a reason turns it on");
    await page.fill("#lv-day", "2026-12-18"); await page.waitForTimeout(500);
    ok((await calls(page, "staff_leave_preview")).some((x) => x.p_last_day === "2026-12-18"), tag + "choosing another day asks the database for a new preview");
    await yes.click(); await page.waitForTimeout(400);
    const st = await calls(page, "staff_leave_start");
    ok(st.length === 1 && st[0].p_member === "m1" && st[0].p_last_day === "2026-12-18" && st[0].p_reason === "moving abroad" && st[0].p_ack_pay === false && st[0].p_override_reason === null, tag + "one call with the member, the day and the reason: " + JSON.stringify(st[0]));
    ok(errs.length === 0, tag + "no page errors: " + errs.join("; "));
    // take back + decline
    await page.locator(".pp-row", { hasText: "Tom Tutor" }).locator('[data-act="cancel"]').click();
    await dlg(page); await page.locator(".td-dlg [data-yes]").click(); await page.waitForTimeout(300);
    ok((await calls(page, "staff_leave_cancel")).some((x) => x.p_leave === "L2"), tag + "taking the last day back calls the database");
    await page.locator(".pp-row", { hasText: "Wen Waiting" }).locator('[data-act="decline"]').click();
    await dlg(page); await page.fill(".td-dlg-in", "please stay"); await page.locator(".td-dlg [data-yes]").click(); await page.waitForTimeout(300);
    ok((await calls(page, "staff_leave_decline")).some((x) => x.p_leave === "L3" && x.p_note === "please stay"), tag + "declining sends the note");
    await ctx.close();

    // the request: "Choose a last day" opens the same dialog with their wish and message
    ({ ctx, page, errs } = await open(browser, owner, { phone, dark }));
    await page.goto(BASE + "centre-people.html?id=c1"); await page.waitForSelector(".pp-row");
    await page.locator(".pp-row", { hasText: "Wen Waiting" }).locator('[data-act="end"]').click();
    await dlg(page); await page.waitForTimeout(300);
    ok((await page.inputValue("#lv-day")) === "2026-12-20" && /asked for 20 Dec/.test(await page.locator("#lv-wish").innerText()) && /new job in January/.test(await page.locator("#lv-wish").innerText()), tag + "their wished day and message are filled in");
    await ctx.close();

    // the notice rule + the pay tick (both settings values), same dialog
    for (const [label, pv] of [["warn", { min: 14, pay: true }], ["block", { pay: true, block: true }], ["hidden", { pay: true, hidden: true }]]) {
      ({ ctx, page, errs } = await open(browser, Object.assign({ preview: pv }, owner), { phone, dark }));
      await page.goto(BASE + "centre-people.html?id=c1"); await page.waitForSelector(".pp-row");
      await page.locator(".pp-row", { hasText: "Tina Tutor" }).locator('[data-act="end"]').click();
      await dlg(page); await page.waitForTimeout(400);
      const dd = await page.locator(".td-dlg").innerText(), yy = page.locator(".td-dlg [data-yes]");
      await page.fill("#lv-reason", "reason");
      if (label === "warn") {
        ok(/S\$20\.00 due and not yet paid/.test(dd) && /S\$5\.00 held/.test(dd), tag + "warn: the pay still owed is listed");
        await page.fill("#lv-day", "2026-12-02"); await page.waitForTimeout(500);
        ok(await page.locator("#lv-ovr-row").isVisible() && await yy.isDisabled(), tag + "warn: a short notice asks for a reason first");
        await page.fill("#lv-ovr", "family emergency"); ok(await yy.isDisabled(), tag + "warn: still off until the pay tick");
        await page.check("#lv-ack"); ok(await yy.isEnabled(), tag + "warn: notice reason + pay tick turn it on");
        await yy.click(); await page.waitForTimeout(300);
        const s = (await calls(page, "staff_leave_start"))[0];
        ok(s && s.p_ack_pay === true && s.p_override_reason === "family emergency", tag + "the tick and the notice reason are sent: " + JSON.stringify(s));
      } else if (label === "block") {
        ok(/does not allow ending a membership/.test(dd) && await yy.isDisabled() && !(await page.locator("#lv-ack-row").isVisible()), tag + "block: it says so, offers no tick, and the button stays off " + JSON.stringify([/does not allow ending a membership/.test(dd), await yy.isDisabled(), await page.locator("#lv-ack-row").isVisible()]) + dd.replace(/\s+/g, " ").slice(0, 200));
      } else {
        ok(!/S\$/.test(dd) && /not settled yet/.test(dd), tag + "someone who may not see pay gets the warning without amounts");
      }
      ok(await noScroll(page), tag + label + ": no sideways scroll with the dialog open");
      if (label === "warn") await shot(page, "end-dialog-pay-" + name);
      ok(errs.length === 0, tag + label + ": no page errors: " + errs.join("; "));
      await ctx.close();
    }
    // an error from the database is shown, nothing else happens
    ({ ctx, page, errs } = await open(browser, Object.assign({ startError: "PAY_UNSETTLED: this centre doesn't allow ending a membership while tutor pay is unsettled. Settle it in Tutor pay first" }, owner), { phone, dark }));
    await page.goto(BASE + "centre-people.html?id=c1"); await page.waitForSelector(".pp-row");
    await page.locator(".pp-row", { hasText: "Tina Tutor" }).locator('[data-act="end"]').click(); await dlg(page); await page.fill("#lv-reason", "x"); await page.waitForTimeout(300);
    await page.locator(".td-dlg [data-yes]").click(); await page.waitForTimeout(400);
    ok(/This centre doesn't allow ending a membership/.test(await page.locator(".td-dlg").innerText()), tag + "a refusal from the database is shown in plain words");
    await ctx.close();

    // ================= the leave functions are missing: the People tab is just as before
    ({ ctx, page, errs } = await open(browser, Object.assign({ noLeave: true }, owner), { phone, dark }));
    await page.goto(BASE + "centre-people.html?id=c1"); await page.waitForSelector(".pp-row");
    ok((await page.locator(".pp-act").count()) === 0 && errs.length === 0, tag + "without the migration the People tab has no leave buttons and no errors " + (await page.locator(".pp-act").count()) + errs.join(";"));
    await ctx.close();

    // ================= Timetable: Needs a tutor
    ({ ctx, page, errs } = await open(browser, owner, { phone, dark }));
    await page.goto(BASE + "centre-timetable.html?id=c1"); await page.waitForSelector(".lv-needs"); await page.waitForTimeout(300);
    const nt = await page.locator(".lv-needs").innerText();
    ok(/Needs a tutor/.test(nt) && /9 lessons and 2 weekly slots/.test(nt) && /was Tom Tutor/.test(nt) && /and 6 more/.test(nt), tag + "the Timetable lists what needs a tutor: " + nt.replace(/\s+/g, " ").slice(0, 120));
    ok((await page.locator(".lv-needs li a").count()) === 5, tag + "five rows, then 'and N more'");
    ok(/f=notutor/.test(await page.locator(".lv-needs li a").first().getAttribute("href")), tag + "a row opens that day with the 'no tutor' filter");
    ok(await noScroll(page), tag + "no sideways scroll on the Timetable");
    await shot(page, "timetable-" + name);
    await ctx.close();

    // ================= the tutor's own card
    const tutor = { members: [M(SOLO, "owner"), M(C, "tutor")] };
    ({ ctx, page, errs } = await open(browser, tutor, { phone, dark, role: "both" }));
    await page.goto(BASE + "tutor-settings.html"); await page.waitForSelector("#lv-card h2", { state: "visible" }); await page.waitForTimeout(300);
    ok(/Only the centre can end it/.test(await page.locator("#lv-card").innerText()), tag + "the tutor is told only the centre can end it");
    await shot(page, "tutor-card-" + name);
    await page.locator("#lv-card [data-ask]").click(); await dlg(page);
    const ask = page.locator(".td-dlg [data-yes]");
    ok(await ask.isDisabled(), tag + "Send request stays off until a day is chosen");
    await page.fill("#lv-rday", "2026-12-20"); await page.fill("#lv-rnote", "new job");
    ok(await ask.isEnabled(), tag + "a day turns it on");
    await ask.click(); await page.waitForTimeout(300);
    const rq = await calls(page, "tutor_leave_request");
    ok(rq.length === 1 && rq[0].p_org === "c1" && rq[0].p_last_day === "2026-12-20" && rq[0].p_note === "new job", tag + "the request is sent: " + JSON.stringify(rq[0]));
    ok(await noScroll(page) && errs.length === 0, tag + "no sideways scroll, no errors: " + errs.join("; "));
    await ctx.close();
    for (const [lbl, st, re] of [["requested", [{ org_id: "c1", centre: "Demo Learning Centre", today: "2026-11-30", state: "requested", requested_last_day: "2026-12-20" }], /You asked to leave Demo Learning Centre on 20 Dec/],
                                  ["scheduled", [{ org_id: "c1", centre: "Demo Learning Centre", today: "2026-11-30", state: "scheduled", last_day: "2026-12-14" }], /Your last day at Demo Learning Centre is 14 Dec/]]) {
      ({ ctx, page, errs } = await open(browser, Object.assign({ tutorState: st }, tutor), { phone, dark, role: "both" }));
      await page.goto(BASE + "tutor-settings.html"); await page.waitForSelector("#lv-card h2", { state: "visible" });
      ok(re.test(await page.locator("#lv-card").innerText()), tag + lbl + ": the tutor sees their own state");
      await ctx.close();
    }

    // ================= Pay at a centre you left
    ({ ctx, page, errs } = await open(browser, { members: [M(SOLO, "owner")] }, { phone, dark }));
    await page.goto(BASE + "settings.html"); await page.waitForSelector("#past-pay-card", { state: "visible" });
    ok(/12 months/.test(await page.locator("#past-pay-card").innerText()), tag + "Settings links to the past pay for 12 months");
    await page.goto(BASE + "past-pay.html"); await page.waitForSelector(".mp-total"); await page.waitForTimeout(300);
    const pt = await page.locator("#pp2-body").innerText();
    ok(/You left Demo Learning Centre on 20 Nov/.test(pt) && /until 20 Nov 2027/.test(pt) && /S\$35\.00/.test(pt) && /Pending/.test(pt) && /S\$20\.00/.test(pt), tag + "past pay: who, until when, the month's total and the lessons: " + pt.replace(/\s+/g, " ").slice(0, 160));
    ok(!/\b(fee|rate|invoice|family|parent)\b/i.test(pt), tag + "no fee, rate, invoice or family on the page");
    ok(await noScroll(page) && errs.length === 0, tag + "no sideways scroll, no errors: " + errs.join("; "));
    await shot(page, "past-pay-" + name);
    ok(await page.locator('[data-step="-1"]').isDisabled(), tag + "the month can't go back before the month they left");
    await ctx.close();
    ({ ctx, page, errs } = await open(browser, { members: [M(SOLO, "owner")], ended: false }, { phone, dark }));
    await page.goto(BASE + "settings.html"); await page.waitForTimeout(800);
    ok(!(await page.locator("#past-pay-card").isVisible()), tag + "no past-pay card when there is nothing to look back on");
    await ctx.close();
    // ================= a tutor who left, with a remembered "tutor-only" menu, is sent to their own Home (not left on an empty lessons page)
    ({ ctx, page, errs } = await open(browser, { members: [M(SOLO, "owner")] }, { phone, dark, role: "tutor-only" }));
    await page.goto(BASE + "tutor.html"); await page.waitForFunction(() => !/tutor(\.html)?$/.test(location.pathname), null, { timeout: 8000 }).catch(() => {});
    ok(!/tutor(\.html)?$/.test(new URL(page.url()).pathname), tag + "an ended tutor with a stale 'tutor-only' menu leaves the empty lessons page: " + page.url());
    await ctx.close();
  }
  await browser.close();
  console.log(fails ? "\n" + fails + " FAILED" : "\nAll checks passed");
  process.exit(fails ? 1 : 0);
})();
