"use strict";
// T24c.5: the pure logic of "a tutor leaves a centre" (assets/js/leave-centre-core.js): wording, the Confirm rules, the lists. The database rules are in tests/sql/leave_centre_test.sql.
const test = require("node:test"), assert = require("node:assert"), fs = require("fs"), path = require("path");
const L = require("../assets/js/leave-centre-core.js");
const TODAY = "2026-11-30";
const preview = (o) => Object.assign({ today: TODAY, last_day: "2026-12-14", member: { id: "m1", name: "Tina Tutor", status: "active" }, notice_days: 14, min_notice_days: 0, notice_short: false,
  future_lessons: 0, weekly_slots: 0, assigned_students: 0, unmarked_past: 0, blocked: false, pay: { tracked: false, visible: true, unsettled: false, rule: "warn" } }, o || {});

test("day labels: no year in the current year, the year otherwise", () => {
  assert.equal(L.dayLabel("2026-12-14", TODAY), "14 Dec");
  assert.equal(L.dayLabel("2027-01-03", TODAY), "3 Jan 2027");
  assert.equal(L.dayLabel("nonsense", TODAY), "");
  assert.equal(L.addDays("2026-12-31", 1), "2027-01-01");
  assert.equal(L.daysBetween("2026-11-30", "2026-12-14"), 14);
});
test("money is whole cents with the S$ sign", () => {
  assert.equal(L.money(2000), "S$20.00"); assert.equal(L.money(5), "S$0.05"); assert.equal(L.money(123456), "S$1,234.56"); assert.equal(L.money(-250), "−S$2.50");
});
test("the People badge says 'Leaves on', 'Left on' or 'Asked to leave on'", () => {
  const act = { role: "tutor", status: "active" };
  assert.deepEqual(L.leaveStatus(act, { state: "scheduled", last_day: "2026-12-14" }, TODAY), { key: "leaving", label: "Leaves on 14 Dec" });
  assert.equal(L.leaveStatus(act, { state: "scheduled", last_day: "2026-11-20" }, TODAY).label, "Left on 20 Nov", "a last day that has passed (flip not run yet) already reads as left");
  assert.equal(L.leaveStatus({ role: "tutor", status: "ended" }, { state: "ended", last_day: "2026-11-20" }, TODAY).label, "Left on 20 Nov");
  assert.equal(L.leaveStatus(act, { state: "requested", requested_last_day: "2026-12-20" }, TODAY).label, "Asked to leave on 20 Dec");
  assert.equal(L.leaveStatus({ role: "tutor", status: "ended" }, null, TODAY).label, "Left");
  assert.equal(L.leaveStatus(act, null, TODAY), null);
});
test("the row action: end an active tutor, cancel a waiting end, answer a request; nothing for staff, owners, invited or ended", () => {
  assert.equal(L.rowAction({ role: "tutor", status: "active" }, null), "end");
  assert.equal(L.rowAction({ role: "tutor", status: "active" }, { state: "scheduled" }), "cancel");
  assert.equal(L.rowAction({ role: "tutor", status: "active" }, { state: "requested" }), "answer");
  for (const m of [{ role: "staff", status: "active" }, { role: "owner", status: "active" }, { role: "tutor", status: "invited" }, { role: "tutor", status: "ended" }, { role: "tutor", status: "disabled" }])
    assert.equal(L.rowAction(m, null), null, JSON.stringify(m));
  assert.equal(L.rowAction({ role: "tutor", status: "ended" }, { state: "ended" }), null);
});
test("the preview says plainly what happens, with counts", () => {
  const t = L.previewLines(preview({ future_lessons: 12, weekly_slots: 2, assigned_students: 3, unmarked_past: 1 })).map((x) => x.text).join("\n");
  assert.match(t, /Access ends after 14 Dec/); assert.match(t, /12 lessons after 14 Dec will have no tutor/); assert.match(t, /Nothing is deleted or cancelled/);
  assert.match(t, /2 weekly slots/); assert.match(t, /3 student links/); assert.match(t, /1 past lesson was never marked/); assert.match(t, /pay history stay at the centre/);
  const none = L.previewLines(preview()).map((x) => x.text).join("\n");
  assert.match(none, /No lessons after 14 Dec need a new tutor/);
  assert.doesNotMatch(none, /weekly slot|student link|never marked/);
});
test("pay: amounts for someone who may see pay, a plain warning for someone who may not, a stop when the centre blocks", () => {
  const pay = { tracked: true, visible: true, unsettled: true, rule: "warn", outstanding_cents: 2000, held_cents: 500, held_lessons: 2, waiting_invoice: 1, waiting_charge: 0, no_rate: 0 };
  const a = L.previewLines(preview({ pay })).map((x) => x.text).join("\n");
  assert.match(a, /S\$20\.00 due and not yet paid/); assert.match(a, /S\$5\.00 held \(2 lessons\) until parents pay/); assert.match(a, /1 lesson not invoiced yet/); assert.match(a, /Nothing is paid automatically/);
  const b = L.previewLines(preview({ pay: Object.assign({}, pay, { visible: false, outstanding_cents: null, held_cents: null }) })).map((x) => x.text).join("\n");
  assert.doesNotMatch(b, /S\$/); assert.match(b, /not settled yet/);
  const c = L.previewLines(preview({ blocked: true, pay: Object.assign({}, pay, { rule: "block" }) }));
  assert.ok(c.some((x) => x.tone === "bad" && /does not allow ending/.test(x.text)));
  assert.deepEqual(L.previewLines(preview({ pay: { tracked: true, unsettled: false } })).filter((x) => /Pay still/.test(x.text)), []);
});
test("Confirm rules: a reason, a real last day, the notice override, the pay tick (every combination)", () => {
  const ok = { last_day: "2026-12-14", reason: "moving", override: "", ack: false };
  assert.deepEqual(L.problems(preview(), ok), []);
  assert.match(L.problems(preview(), Object.assign({}, ok, { reason: "  " }))[0], /Say why/);
  assert.match(L.problems(preview(), Object.assign({}, ok, { last_day: "2026-11-29" }))[0], /today or a later day/);
  assert.match(L.problems(preview(), Object.assign({}, ok, { last_day: "" }))[0], /today or a later day/);
  const short = preview({ notice_short: true, min_notice_days: 7 });
  assert.match(L.problems(short, ok)[0], /shorter than the centre asks for \(7 days\)/);
  assert.deepEqual(L.problems(short, Object.assign({}, ok, { override: "family emergency" })), []);
  const unsettled = preview({ pay: { tracked: true, visible: true, unsettled: true, rule: "warn" } });
  assert.match(L.problems(unsettled, ok)[0], /Tick the box/);
  assert.deepEqual(L.problems(unsettled, Object.assign({}, ok, { ack: true })), []);
  const blocked = preview({ blocked: true, pay: { tracked: true, visible: true, unsettled: true, rule: "block" } });
  assert.ok(L.problems(blocked, Object.assign({}, ok, { ack: true })).some((x) => /must be settled first/.test(x)), "block: the tick is no way round it");
  assert.match(L.problems(null, ok)[0], /Choose the last day/);
});
test("database errors come back as plain sentences", () => {
  assert.match(L.errorText({ message: "NOT_ALLOWED: nope" }), /Manage tutors/);
  assert.equal(L.errorText({ message: "NOTICE_SHORT: this centre asks for 7 days' notice. Type a reason to go ahead anyway" }), "This centre asks for 7 days' notice. Type a reason to go ahead anyway");
  assert.equal(L.errorText({ message: "PAY_UNSETTLED: this centre doesn't allow ending a membership while tutor pay is unsettled. Settle it in Tutor pay first" }).startsWith("This centre doesn't allow"), true);
  assert.equal(L.errorText({ message: "boom" }), "boom");
  assert.ok(L.isMissing({ code: "PGRST202" }) && L.isMissing({ message: "function public.staff_leave_people does not exist" }) && !L.isMissing({ message: "other" }));
});
test("the needs-a-tutor card: counts, a few rows, 'and N more'; nothing when empty", () => {
  assert.equal(L.needsView(null), null);
  assert.equal(L.needsView({ lessons_total: 0, slots_total: 0, lessons: [], slots: [] }), null);
  const d = { today: TODAY, lessons_total: 9, slots_total: 2, lessons: [1, 2, 3, 4].map((i) => ({ date: "2026-12-1" + i, start_time: "16:00:00", student_name: "Kid " + i, former_tutor: "Tina Tutor" })),
    slots: [{ weekday: 2, start_time: "16:00:00", student_name: "Kid 1", former_tutor: "Tina Tutor" }, { weekday: 4, start_time: "17:00:00", student_name: "Kid 2", former_tutor: "Tina Tutor" }] };
  const v = L.needsView(d, 5);
  assert.equal(v.rows.length, 5); assert.equal(v.more, 6); assert.match(v.summary, /9 lessons and 2 weekly slots/);
  assert.equal(v.rows[0].text, "11 Dec 16:00 · Kid 1"); assert.equal(v.rows[4].text, "Every Tue 16:00 · Kid 1"); assert.match(v.rows[0].sub, /was Tina Tutor/);
});
test("the tutor's card: scheduled, asked, or the plain invitation to ask", () => {
  assert.match(L.tutorView({ centre: "Demo", state: "scheduled", last_day: "2026-12-14", today: TODAY }).text, /last day at Demo is 14 Dec/);
  assert.equal(L.tutorView({ centre: "Demo", state: "requested", requested_last_day: "2026-12-20", today: TODAY }).kind, "requested");
  assert.match(L.tutorView({ centre: "Demo", state: "none", today: TODAY }).text, /Only the centre can end it\. Your own students and your own account are not affected/);
  assert.equal(L.tutorView(null), null);
  assert.equal(L.requestProblem("2026-12-14", TODAY), ""); assert.match(L.requestProblem("2026-11-01", TODAY), /today or a later day/); assert.match(L.requestProblem("", TODAY), /Choose the day/);
  assert.match(L.requestProblem("2028-01-01", TODAY), /more than a year/);
});
test("past pay: the sentence says until when; the month has no fee or family words", () => {
  const t = L.pastPayIntro({ org_name: "Demo", left_on: "2026-11-20", view_until: "2027-11-20" }, TODAY);
  assert.match(t, /You left Demo on 20 Nov\. You can see your own pay there until 20 Nov 2027/);
  const m = L.pastMonth({ carry_cents: 0, earned_cents: 4000, adjustments_cents: -500, total_cents: 3500, pending_lessons: 1, run_recorded: false, lessons: 2 });
  assert.equal(m.total, "S$35.00"); assert.deepEqual(m.lines.map((x) => x.label), ["Earned this period", "Bonuses and deductions"]); assert.equal(m.final, false);
  assert.doesNotMatch(JSON.stringify(m) + t, /fee|rate|invoice|family|parent/i);
  assert.equal(L.pastMonth(null), null);
});
test("the app's role detection treats an ended membership as not a centre tutor (it asks for ACTIVE rows and checks again)", () => {
  const app = fs.readFileSync(path.join(__dirname, "../assets/js/app.js"), "utf8");
  const body = app.slice(app.indexOf("async function detectRole()"), app.indexOf("// The only pages a tutor-only login may open"));
  assert.match(body, /\.eq\("status", "active"\)/);
  assert.match(body, /r\.status === "active"/, "and the rows are checked again on this side");
  const oc = require("../assets/js/org-current.js");
  const list = oc.list([{ org_id: "c1", role: "tutor", status: "ended", permissions: [], organisations: { id: "c1", kind: "centre", trading_name: "Gone Centre" } }, { org_id: "s1", role: "owner", status: "active", permissions: [], organisations: { id: "s1", kind: "solo", trading_name: "Mine" } }]);
  assert.deepEqual(list.map((o) => o.id), ["s1"], "the centre they left drops out of the organisation switcher");
});
