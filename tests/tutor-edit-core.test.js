// node --test tests/   — T6.5: the pure logic behind "change or stop my weekly slot from a day" and "tap to contact the parent" (assets/js/tutor-edit-core.js)
"use strict";
const test = require("node:test");
const assert = require("node:assert/strict");
const E = require("../assets/js/tutor-edit-core.js");
const TODAY = "2026-12-01";                                     // a Tuesday

test("rules: the centre's numbers, or the database's defaults (7, 14, request); stop is never below change", () => {
  assert.deepEqual(E.rules({}), { change_days: 7, stop_days: 14, inside: "request" });
  assert.deepEqual(E.rules({ change_notice_days: 3, stop_notice_days: 10, inside_notice: "refuse" }), { change_days: 3, stop_days: 10, inside: "refuse" });
  assert.equal(E.rules({ change_notice_days: 20 }).stop_days, 20, "a missing stop notice can't be below the change notice");
  assert.equal(E.rules({ inside_notice: "banana" }).inside, "request");
  assert.equal(E.rules(null).change_days, 7);
});

test("earliest day and inside the notice: exactly the notice is allowed, one day less is inside", () => {
  const r = E.rules({ change_notice_days: 7, stop_notice_days: 14 });
  assert.equal(E.earliest("change", TODAY, r), "2026-12-08");
  assert.equal(E.earliest("stop", TODAY, r), "2026-12-15");
  assert.equal(E.isInside("change", "2026-12-08", TODAY, r), false);
  assert.equal(E.isInside("change", "2026-12-07", TODAY, r), true);
  assert.equal(E.isInside("stop", "2026-12-14", TODAY, r), true);
  assert.equal(E.isInside("stop", "2026-12-15", TODAY, r), false);
  const none = E.rules({ change_notice_days: 0, stop_notice_days: 0 });
  assert.equal(E.isInside("change", TODAY, TODAY, none), false, "zero days: today is fine");
  assert.equal(E.earliest("change", "2026-12-28", r), "2027-01-04", "across a year end");
});

test("outcome: now, request or refused, for each centre choice", () => {
  const ask = E.rules({ inside_notice: "request" }), no = E.rules({ inside_notice: "refuse" });
  assert.equal(E.outcome("change", "2026-12-20", TODAY, ask, false), "now");
  assert.equal(E.outcome("change", "2026-12-20", TODAY, ask, true), "request", "a centre where tutors always ask: a request even outside the notice");
  assert.equal(E.outcome("change", "2026-12-03", TODAY, ask, false), "request", "inside the notice and requests allowed");
  assert.equal(E.outcome("change", "2026-12-03", TODAY, no, false), "refused", "inside the notice and requests not allowed");
  assert.equal(E.outcome("change", "2026-12-03", TODAY, no, true), "refused", "refuse wins even at a centre that asks");
});

test("changeCheck: every refusal in plain words, and the arguments of tutor_slot_change", () => {
  const r = E.rules({}), base = { slot: "s1", cur: { weekday: 2, start: "16:00:00", end: "17:00:00" }, from: "2026-12-16", weekday: 3, start: "16:00", end: "17:30", reason: "  Exam week " };
  const ok = E.changeCheck(base, TODAY, r, false);
  assert.deepEqual(ok.args, { p_slot: "s1", p_from: "2026-12-16", p_weekday: 3, p_start: "16:00", p_end: "17:30", p_reason: "Exam week" });
  assert.equal(ok.outcome, "now");
  assert.equal(E.changeCheck(Object.assign({}, base, { reason: "" }), TODAY, r, false).args.p_reason, null);
  assert.match(E.changeCheck(Object.assign({}, base, { slot: "" }), TODAY, r).error, /weekly slot/);
  assert.match(E.changeCheck(Object.assign({}, base, { from: "" }), TODAY, r).error, /day the change starts/);
  assert.match(E.changeCheck(Object.assign({}, base, { from: "2026-11-30" }), TODAY, r).error, /today or a day to come/);
  assert.match(E.changeCheck(Object.assign({}, base, { from: "2028-01-01" }), TODAY, r).error, /next year/);
  assert.match(E.changeCheck(Object.assign({}, base, { weekday: "" }), TODAY, r).error, /day of the week/);
  assert.match(E.changeCheck(Object.assign({}, base, { weekday: 7 }), TODAY, r).error, /day of the week/);
  assert.match(E.changeCheck(Object.assign({}, base, { end: "15:00" }), TODAY, r).error, /after the start/);
  assert.match(E.changeCheck(Object.assign({}, base, { end: "16:10" }), TODAY, r).error, /15 minutes to 8 hours/);
  assert.match(E.changeCheck(Object.assign({}, base, { start: "07:00", end: "16:00" }), TODAY, r).error, /15 minutes to 8 hours/);
  assert.match(E.changeCheck(Object.assign({}, base, { reason: "x".repeat(301) }), TODAY, r).error, /300/);
  assert.match(E.changeCheck(Object.assign({}, base, { weekday: 2, start: "16:00", end: "17:00" }), TODAY, r).error, /already has/, "no change");
  assert.equal(E.changeCheck(Object.assign({}, base, { weekday: 2, start: "16:00", end: "17:30" }), TODAY, r).error, undefined, "a longer lesson is a change");
});

test("changeCheck / stopCheck inside the notice: a request when the centre allows it, a refusal naming the earliest day when it doesn't", () => {
  const ask = E.rules({ inside_notice: "request" }), no = E.rules({ inside_notice: "refuse" }), f = { slot: "s1", from: "2026-12-03", weekday: 3, start: "16:00", end: "17:00" };
  assert.equal(E.changeCheck(f, TODAY, ask, false).outcome, "request");
  assert.ok(E.changeCheck(f, TODAY, ask, false).args);
  const refused = E.changeCheck(f, TODAY, no, false);
  assert.equal(refused.args, undefined);
  assert.match(refused.error, /needs 7 days' notice to change a weekly slot/);
  assert.match(refused.error, /earliest day is Tue 8 Dec/);
  assert.match(refused.error, /ask an admin/);
  const stopRefused = E.stopCheck({ slot: "s1", from: "2026-12-10" }, TODAY, no, false);
  assert.match(stopRefused.error, /needs 14 days' notice to stop a weekly slot/);
  assert.match(stopRefused.error, /Tue 15 Dec/);
  const stopReq = E.stopCheck({ slot: "s1", from: "2026-12-10", reason: " leaving " }, TODAY, ask, false);
  assert.deepEqual(stopReq.args, { p_slot: "s1", p_from: "2026-12-10", p_reason: "leaving" });
  assert.equal(stopReq.outcome, "request");
  assert.equal(E.stopCheck({ slot: "s1", from: "2026-12-15" }, TODAY, no, false).outcome, "now");
  assert.match(E.stopCheck({ slot: "s1", from: "" }, TODAY, ask).error, /stops/);
  assert.match(E.stopCheck({ slot: "s1", from: "2026-11-01" }, TODAY, ask).error, /today or a day to come/);
});

test("noticeNote: the notice in words, the singular, zero days, the centre that always asks", () => {
  assert.match(E.noticeNote("change", TODAY, E.rules({ change_notice_days: 1 }), false), /1 day' notice/);
  assert.match(E.noticeNote("change", TODAY, E.rules({ change_notice_days: 0, stop_notice_days: 0 }), false), /doesn't need notice to change/);
  assert.match(E.noticeNote("stop", TODAY, E.rules({}), false), /closer day is sent to an admin as a request/);
  assert.match(E.noticeNote("stop", TODAY, E.rules({ inside_notice: "refuse" }), false), /can't be chosen here/);
  assert.match(E.noticeNote("change", TODAY, E.rules({}), true), /sent to an admin to approve/);
  for (const t of [E.noticeNote("change", TODAY, E.rules({}), true), E.changeResult({ from: "2026-12-08", lessons_moved: 2, lessons_kept: 1 }), E.stopResult({ stopped: 1, stop_from: "2026-12-15", lessons_cancelled: 2 })])
    assert.ok(!/\$|price|rate|fee|amount|paid|charge[^d]|cents/i.test(t.replace(/no charge to the family/, "").replace(/\(marked, paid or already started\)/, "")), "no money word: " + t);
});

test("results in words", () => {
  assert.equal(E.changeResult({ from: "2026-12-08", lessons_moved: 1, lessons_kept: 0 }), "Weekly slot changed from Tue 8 Dec. 1 coming lesson was moved.");
  assert.match(E.changeResult({ from: "2026-12-08", lessons_moved: 3, lessons_kept: 2 }), /3 coming lessons were moved\. 2 lessons stay as they are \(marked, paid or already started\)\./);
  assert.match(E.changeResult({ from: "2026-12-08", lessons_moved: 0, lessons_kept: 1, awaiting_centre: true }), /1 lesson stays as it is.*confirm the details/);
  assert.match(E.stopResult({ stopped: 1, stop_from: "2026-12-15", lessons_cancelled: 2, lessons_kept: 1 }), /stops from Tue 15 Dec\. 2 coming lessons were cancelled, with no charge to the family\. 1 lesson stays/);
  assert.equal(E.stopResult({ stopped: 0 }), "That weekly slot was already stopped.");
  assert.equal(E.stopResult({ stopped: 1, stop_from: "2026-12-15", lessons_cancelled: 0 }), "Weekly slot stops from Tue 15 Dec.");
});

test("slotRange / slotNote: the dates a split slot runs between", () => {
  assert.equal(E.slotRange({}, TODAY), "");
  assert.equal(E.slotRange({ starts_on: "2026-12-08" }, TODAY), "From Tue 8 Dec");
  assert.equal(E.slotRange({ stopped_from: "2026-12-08" }, TODAY), "Until Mon 7 Dec");
  assert.equal(E.slotRange({ starts_on: "2026-11-01", stopped_from: null }, TODAY), "", "a start day that has passed says nothing");
  assert.equal(E.slotRange({ starts_on: "2026-12-08", stopped_from: "2027-01-05" }, TODAY), "From Tue 8 Dec · Until Mon 4 Jan");
  assert.match(E.slotNote({ starts_on: "2026-12-08" }, TODAY), /new time.*starts on Tue 8 Dec/);
  assert.match(E.slotNote({ stopped_from: "2026-12-08" }, TODAY), /old time.*until Mon 7 Dec/);
  assert.equal(E.slotNote({}, TODAY), "");
});

test("phone numbers: Singapore numbers get 65, + and 00 are kept, anything that isn't a phone number gets no link", () => {
  assert.equal(E.international("9111 0001"), "6591110001");
  assert.equal(E.international("+65 9111-0001"), "6591110001");
  assert.equal(E.international("6591110001"), "6591110001");
  assert.equal(E.international("0065 9111 0001"), "6591110001");
  assert.equal(E.international("+44 20 7946 0958"), "442079460958");
  assert.equal(E.international("81110001"), "6581110001");
  assert.equal(E.international("61110001"), "6561110001");
  assert.equal(E.international("31110001"), "6531110001");
  assert.equal(E.international("11110001"), null, "8 digits starting 1 is not a Singapore number");
  assert.equal(E.international("mum@example.test"), null);
  assert.equal(E.international(""), null); assert.equal(E.international(null), null);
  assert.equal(E.waHref("9111 0001"), "https://wa.me/6591110001");
  assert.equal(E.waHref("mum"), null);
  assert.equal(E.telHref("9111 0001"), "tel:+6591110001");
  assert.equal(E.telHref("12345"), "tel:12345", "a short local number still gets a call link");
  assert.equal(E.telHref("ab"), null);
});

test("contactInfo: nothing without a number; the call link as before; WhatsApp only when the database allowed the buttons (parent_contact_tap)", () => {
  assert.equal(E.contactInfo({ parent_contact: null, parent_contact_tap: false }), null);
  assert.equal(E.contactInfo({}), null);
  assert.equal(E.contactInfo({ parent_contact: "  " }), null);
  const plain = E.contactInfo({ parent_contact: "91110001", parent_contact_tap: false });
  assert.deepEqual(plain, { text: "91110001", tel: "tel:+6591110001", wa: null, tap: false });
  const old = E.contactInfo({ parent_contact: "91110001" });
  assert.equal(old.wa, null, "a screen reading an older answer never shows WhatsApp");
  const tap = E.contactInfo({ parent_contact: "9111 0001", parent_contact_tap: true });
  assert.deepEqual(tap, { text: "9111 0001", tel: "tel:+6591110001", wa: "https://wa.me/6591110001", tap: true });
  const email = E.contactInfo({ parent_contact: "mum@example.test", parent_contact_tap: true });
  assert.equal(email.wa, null); assert.equal(email.tel, null); assert.equal(email.text, "mum@example.test");
});

test("B13: the toast says WHICH lessons stay, and why", () => {
  assert.equal(E.changeResult({ from: "2026-12-08", lessons_moved: 0, lessons_kept: 1, kept_list: [{ date: "2026-12-07", start: "16:00:00", why: "marked" }] }),
    "Weekly slot changed from Tue 8 Dec. 1 lesson stays as it is: Mon 7 Dec 4:00 pm, already marked.");
  assert.match(E.changeResult({ from: "2026-12-08", lessons_moved: 2, lessons_kept: 2, kept_list: [{ date: "2026-12-14", start: "16:00:00", why: "marked" }, { date: "2026-12-21", start: "09:30:00", why: "paid" }] }),
    /2 lessons stay as they are: Mon 14 Dec 4:00 pm \(already marked\), Mon 21 Dec 9:30 am \(already paid\)\./);
  assert.match(E.stopResult({ stopped: 1, stop_from: "2026-12-15", lessons_cancelled: 1, lessons_kept: 7, kept_list: [{ date: "2026-12-14", start: "12:00:00", why: "started" }] }), /7 lessons stay as they are: Mon 14 Dec 12:00 pm \(already started\) and 6 more\./);
  assert.match(E.changeResult({ from: "2026-12-08", lessons_moved: 0, lessons_kept: 2 }), /2 lessons stay as they are \(marked, paid or already started\)\./, "an older answer without the list keeps the old wording");
});

test("B14-FIX F2: a cancelled lesson that stays is named 'cancelled', a lesson of another tutor 'another tutor's lesson'", () => {
  assert.equal(E.changeResult({ from: "2026-12-08", lessons_moved: 2, lessons_kept: 1, kept_list: [{ date: "2026-12-08", start: "16:00:00", why: "cancelled" }] }),
    "Weekly slot changed from Tue 8 Dec. 2 coming lessons were moved. 1 lesson stays as it is: Tue 8 Dec 4:00 pm, cancelled.");
  assert.match(E.changeResult({ from: "2026-12-08", lessons_moved: 0, lessons_kept: 3, kept_list: [{ date: "2026-12-08", start: "16:00:00", why: "cancelled" }, { date: "2026-12-15", start: "16:00:00", why: "not_yours" }, { date: "2026-12-22", start: "16:00:00", why: "paid" }] }),
    /3 lessons stay as they are: Tue 8 Dec 4:00 pm \(cancelled\), Tue 15 Dec 4:00 pm \(another tutor's lesson\), Tue 22 Dec 4:00 pm \(already paid\)\./);
  assert.match(E.stopResult({ stopped: 1, stop_from: "2026-12-15", lessons_cancelled: 1, lessons_kept: 1, kept_list: [{ date: "2026-12-22", start: "09:30:00", why: "cancelled" }] }), /1 coming lesson was cancelled, with no charge to the family\. 1 lesson stays as it is: Tue 22 Dec 9:30 am, cancelled\./);
});
