"use strict";
// UX1: the centre tutor's week grid and the read-only overlay on the solo calendar. Pure logic, no browser.
const test = require("node:test"), assert = require("node:assert");
const T = require("../assets/js/tutor-calendar-core.js");

const L = (id, date, a, b, extra) => Object.assign({ lesson_id: id, lesson_date: date, start_time: a + ":00", end_time: b + ":00", student_name: "S" + id, subject: "Maths" }, extra || {});

test("weekDays / weekStart: Monday to Sunday", () => {
  assert.deepStrictEqual(T.weekDays("2026-11-23"), ["2026-11-23", "2026-11-24", "2026-11-25", "2026-11-26", "2026-11-27", "2026-11-28", "2026-11-29"]);
  assert.strictEqual(T.weekStart("2026-11-29"), "2026-11-23");
  assert.strictEqual(T.weekStart("2026-11-23"), "2026-11-23");
});
test("chips: the same words as the List view, cancelled beats everything", () => {
  assert.strictEqual(T.chip(L(1, "d", "16:00", "17:00")), null);
  assert.deepStrictEqual(T.chip(L(1, "d", "16:00", "17:00", { cancelled: true, attendance: "attended", postponed: true })), { text: "Cancelled", key: "cancelled" });
  assert.deepStrictEqual(T.chip(L(1, "d", "16:00", "17:00", { attendance: "attended" })), { text: "Attended", key: "attended" });
  assert.deepStrictEqual(T.chip(L(1, "d", "16:00", "17:00", { attendance: "late_cancelled" })), { text: "Late cancellation", key: "absent" });
  assert.deepStrictEqual(T.chip(L(1, "d", "16:00", "17:00", { postponed: true })), { text: "Moved", key: "moved" });
  assert.deepStrictEqual(T.chip(L(1, "d", "16:00", "17:00", { covering: true })), { text: "Covering", key: "covering" });
  assert.deepStrictEqual(T.chip(L(1, "d", "16:00", "17:00", { trial: true })), { text: "Trial", key: "trial" });
  assert.deepStrictEqual(T.chip({ status: "cancelled" }), { text: "Cancelled", key: "cancelled" });   // a tutor_my_lessons row
});
test("layoutDay: overlapping lessons sit side by side, others get the full width", () => {
  const out = T.layoutDay([L(3, "d", "17:00", "18:00"), L(1, "d", "16:00", "17:30"), L(2, "d", "16:30", "17:30")]);
  assert.deepStrictEqual(out.map((b) => [b.l.lesson_id, b.lane, b.lanes]), [[1, 0, 3], [2, 1, 3], [3, 2, 3]], "3 starts at 17:00 while 1 and 2 still run");
  const two = T.layoutDay([L(1, "d", "16:00", "17:00"), L(2, "d", "16:30", "17:30"), L(3, "d", "17:00", "18:00")]);
  assert.deepStrictEqual(two.map((b) => [b.l.lesson_id, b.lane, b.lanes]), [[1, 0, 2], [2, 1, 2], [3, 0, 2]]);
  const alone = T.layoutDay([L(1, "d", "09:00", "10:00"), L(2, "d", "10:00", "11:00")]);
  assert.deepStrictEqual(alone.map((b) => [b.lane, b.lanes]), [[0, 1], [0, 1]]);
  assert.strictEqual(T.layoutDay([L(1, "d", "09:00", "09:00")])[0].endMin, 9 * 60 + 60, "a zero-length lesson is drawn one hour long");
});
test("bounds: whole hours around the lessons, at least six, 15:00-21:00 when empty", () => {
  assert.deepStrictEqual(T.bounds([]), { start: 900, end: 1260 });
  assert.deepStrictEqual(T.bounds([L(1, "d", "16:30", "18:00")]), { start: 960, end: 1320 });
  assert.deepStrictEqual(T.bounds([L(1, "d", "08:00", "09:00"), L(2, "d", "20:30", "22:15")]), { start: 480, end: 1380 });
  assert.deepStrictEqual(T.bounds([L(1, "d", "22:00", "23:30")]), { start: 1080, end: 1440 }, "never past midnight");
});
test("week: every day listed, holidays across the range, lessons sorted", () => {
  const data = { holidays: [{ name: "Deepavali", starts_on: "2026-11-24", ends_on: "2026-11-25" }, { name: "Away", starts_on: "2026-11-20", ends_on: "2026-11-23" }],
                 lessons: [L(2, "2026-11-24", "17:00", "18:00"), L(1, "2026-11-24", "15:00", "16:00"), L(3, "2026-12-30", "15:00", "16:00")] };
  const w = T.week(data, "2026-11-23");
  assert.strictEqual(w.length, 7);
  assert.deepStrictEqual(w[0].holidays, ["Away"]);
  assert.deepStrictEqual(w[1].holidays, ["Deepavali"]);
  assert.deepStrictEqual(w[2].holidays, ["Deepavali"]);
  assert.deepStrictEqual(w[1].lessons.map((l) => l.lesson_id), [1, 2]);
  assert.strictEqual(w.reduce((n, d) => n + d.lessons.length, 0), 2, "a lesson outside the week is not drawn");
});
test("pickDay: remembered day, else today, else Monday", () => {
  assert.strictEqual(T.pickDay("2026-11-23", "2026-11-25", "2026-11-27"), "2026-11-27");
  assert.strictEqual(T.pickDay("2026-11-23", "2026-11-25", "2026-12-27"), "2026-11-25");
  assert.strictEqual(T.pickDay("2026-11-30", "2026-11-25", null), "2026-11-30");
});
test("overlay block: facts only, labelled with the centre, no money field at all", () => {
  const row = { lesson_id: "x1", org_id: "o1", org_name: "Demo Centre", student_name: "Mei", student_level: "Sec 3", subject: "Physics", lesson_date: "2026-11-24",
                start_time: "16:00:00", end_time: "17:30:00", status: "scheduled", attendance: null, trial: false };
  const b = T.overlayBlock(row);
  assert.deepStrictEqual([b.kind, b.state, b.dateISO, b.startMin, b.endMin, b.name, b.centre], ["centre", "centre", "2026-11-24", 960, 1050, "Mei", "Demo Centre"]);
  assert.strictEqual(T.overlayLabel(b), "Demo Centre · Physics");
  assert.ok(!Object.keys(b).some((k) => /amount|rate|paid|price|compens|cents|fee/i.test(k)), Object.keys(b).join());
  assert.strictEqual(T.overlayBlock(Object.assign({}, row, { status: "cancelled" })).cancelled, true);
  assert.strictEqual(T.overlayBlock(Object.assign({}, row, { attendance: "attended" })).tag, "Attended");
});
test("overlay toggle: only for a both-role tutor on their solo calendar", () => {
  const solo = { id: "s1", kind: "solo" }, centre = { id: "c1", kind: "centre", role: "tutor" };
  assert.strictEqual(T.overlayAvailable("both", solo), true);
  assert.strictEqual(T.overlayAvailable("both", { id: null, kind: "solo" }), true);
  assert.strictEqual(T.overlayAvailable("solo", solo), false, "a solo tutor with no centre never sees it");
  assert.strictEqual(T.overlayAvailable(null, solo), false);
  assert.strictEqual(T.overlayAvailable("tutor-only", solo), false);
  assert.strictEqual(T.overlayAvailable("both", centre), false);
});

// ---------------------------------------------------------------- UX2: clashes and the month grid
const C = (id, date, a, b, extra) => T.overlayBlock(Object.assign({ lesson_id: id, lesson_date: date, start_time: a + ":00", end_time: b + ":00", student_name: "C" + id, org_name: "Bright Centre", subject: "Maths" }, extra || {}));
const solo = (date, a, b) => ({ dateISO: date, startMin: T.toMin(a), endMin: T.toMin(b) });
test("overlaps: touching ends do not clash, a shared minute does", () => {
  assert.strictEqual(T.overlaps(960, 1020, 1020, 1080), false, "16:00-17:00 then 17:00-18:00");
  assert.strictEqual(T.overlaps(960, 1021, 1020, 1080), true);
  assert.strictEqual(T.overlaps(960, 1200, 1000, 1010), true, "one inside the other");
});
test("span writes a time range the way people say it", () => {
  assert.strictEqual(T.span(960, 1020), "4:00–5:00pm");
  assert.strictEqual(T.span(690, 750), "11:30am–12:30pm");
  assert.strictEqual(T.span(540, 600), "9:00–10:00am");
  assert.strictEqual(T.span(0, 60), "12:00–1:00am");
});
test("a solo lesson clashes with a centre lesson only on the same day, overlapping, and not cancelled", () => {
  const centre = [C(1, "2026-11-24", "16:00", "17:00"), C(2, "2026-11-24", "18:00", "19:00", { status: "cancelled" }), C(3, "2026-11-25", "16:00", "17:00")];
  assert.deepStrictEqual(T.centreClashesFor(solo("2026-11-24", "16:30", "17:30"), centre).map((c) => c.lessonId), [1]);
  assert.deepStrictEqual(T.centreClashesFor(solo("2026-11-24", "17:00", "18:00"), centre), [], "touching is not a clash");
  assert.deepStrictEqual(T.centreClashesFor(solo("2026-11-24", "18:30", "18:45"), centre), [], "the overlapping centre lesson is cancelled");
  assert.deepStrictEqual(T.centreClashesFor(solo("2026-11-26", "16:00", "17:00"), centre), [], "another day");
  assert.deepStrictEqual(T.centreClashesFor(null, centre), []);
});
test("the warning on a solo block names the time and the centre", () => {
  const c = [C(1, "2026-11-24", "16:00", "17:00")];
  assert.strictEqual(T.clashWithCentre(T.centreClashesFor(solo("2026-11-24", "16:30", "17:30"), c)), "Clashes with a centre lesson 4:00–5:00pm at Bright Centre");
  const two = [C(1, "2026-11-24", "16:00", "17:00"), C(2, "2026-11-24", "17:00", "18:00")];
  assert.strictEqual(T.clashWithCentre(T.centreClashesFor(solo("2026-11-24", "16:30", "17:30"), two)), "Clashes with 2 centre lessons, the first 4:00–5:00pm at Bright Centre");
  assert.strictEqual(T.clashWithCentre([]), "");
});
test("personalSlot keeps only date and time: no student, no money; cancelled lessons are dropped", () => {
  const p = T.personalSlot({ lesson_date: "2026-11-24", start_time: "16:30:00", end_time: "17:30:00", status: "done", student_id: "x", amount: 90, rate: 45, paid: true, student_name: "Secret" });
  assert.deepStrictEqual(p, { dateISO: "2026-11-24", startMin: 990, endMin: 1050 });
  assert.strictEqual(JSON.stringify(p).match(/Secret|paid|student|amount|rate/), null);
  assert.strictEqual(T.personalSlot({ lesson_date: "2026-11-24", start_time: "16:30", end_time: "17:30", status: "cancelled" }), null);
  assert.strictEqual(T.personalSlot({ lesson_date: "2026-11-24", start_time: "16:30", end_time: "16:30" }).endMin, 990 + 60, "no end time: an hour");
});
test("a centre-schedule lesson clashes with a personal lesson; the words never name the solo student", () => {
  const mine = [T.personalSlot({ lesson_date: "2026-11-24", start_time: "16:30", end_time: "17:30", status: "done" })];
  assert.strictEqual(T.clashesPersonal(L(1, "2026-11-24", "16:00", "17:00"), mine), true);
  assert.strictEqual(T.clashesPersonal(L(1, "2026-11-24", "17:30", "18:30"), mine), false);
  assert.strictEqual(T.clashesPersonal(L(1, "2026-11-24", "16:00", "17:00", { cancelled: true }), mine), false, "a cancelled centre lesson never clashes");
  assert.strictEqual(T.clashesPersonal(L(1, "2026-11-25", "16:00", "17:00"), mine), false);
  assert.strictEqual(T.clashesPersonal(L(1, "2026-11-24", "16:00", "17:00"), []), false);
  assert.match(T.PERSONAL_CLASH, /personal lesson/); assert.doesNotMatch(T.PERSONAL_CLASH, /\d/);
});
test("months: ranges are whole Monday-Sunday weeks, titles and stepping", () => {
  assert.deepStrictEqual(T.monthRange("2026-11-15"), { from: "2026-10-26", to: "2026-12-06", weeks: 6 });
  assert.deepStrictEqual(T.monthRange("2026-02-01"), { from: "2026-01-26", to: "2026-03-01", weeks: 5 });
  assert.strictEqual(T.monthRange("2027-02-10").weeks, 4, "Feb 2027 starts on a Monday and has 28 days");
  assert.strictEqual(T.addMonths("2026-12-01", 1), "2027-01-01"); assert.strictEqual(T.addMonths("2026-01-01", -1), "2025-12-01");
  assert.strictEqual(T.monthTitle("2026-11-01"), "November 2026"); assert.strictEqual(T.monthStart("2026-11-29"), "2026-11-01");
});
test("monthGrid: counts lessons per day (cancelled not counted), marks days outside the month, holidays and clashes", () => {
  const data = { lessons: [L(1, "2026-11-24", "16:00", "17:00"), L(2, "2026-11-24", "17:00", "18:00", { cancelled: true }), L(3, "2026-11-24", "19:00", "20:00"), L(4, "2026-12-01", "16:00", "17:00")], holidays: [{ name: "Deepavali", starts_on: "2026-11-08", ends_on: "2026-11-08" }] };
  const mine = [{ dateISO: "2026-11-24", startMin: 16 * 60 + 30, endMin: 17 * 60 }];
  const g = T.monthGrid(data, "2026-11-10", mine), days = [].concat.apply([], g.map((w) => w.days));
  assert.strictEqual(g.length, 6); assert.ok(g.every((w) => w.days.length === 7));
  const d24 = days.find((d) => d.date === "2026-11-24");
  assert.deepStrictEqual([d24.count, d24.clash, d24.inMonth], [2, 1, true]);
  assert.strictEqual(days.find((d) => d.date === "2026-12-01").inMonth, false, "the grid shows the next month's first days dimmed");
  assert.strictEqual(days.find((d) => d.date === "2026-11-08").holidays[0], "Deepavali");
  assert.strictEqual(days[0].date, "2026-10-26");
});
