// T6.5 — a tutor changes or stops their own weekly slot from a day, with notice; tap to contact a parent.
// Logic with no DOM and no network, unit-tested in tests/tutor-edit-core.test.js. The database (tutor_slot_change / tutor_slot_stop,
// db/migration_tutor_edit_slots.sql) is the authority: it checks every rule again. This only helps the screen not to ask for what the rules refuse,
// and says in plain words what will happen. Nothing here reads, shows or sends anything about money.
(function (root, factory) {
  if (typeof module === "object" && module.exports) module.exports = factory();
  else root.TutorEditCore = factory();
})(typeof self !== "undefined" ? self : this, function () {
  "use strict";
  var MO = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"];
  var WD = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"];
  var WD_LONG = ["Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday"];     // 0 = Monday, as the database counts
  var DEFAULTS = { change_days: 7, stop_days: 14, inside: "request" };                             // what the database assumes for a missing setting

  function ymd(iso) { var m = /^(\d{4})-(\d{2})-(\d{2})$/.exec(String(iso || "")); return m ? { y: +m[1], m: +m[2], d: +m[3] } : null; }
  function utc(iso) { var p = ymd(iso); return p ? Date.UTC(p.y, p.m - 1, p.d) : NaN; }
  function addDays(iso, n) { var t = utc(iso); if (isNaN(t)) return ""; var d = new Date(t + n * 86400000); return d.toISOString().slice(0, 10); }
  function diffDays(a, b) { return Math.round((utc(b) - utc(a)) / 86400000); }                      // b - a, in whole days
  function dayLabel(iso) { var t = utc(iso); if (isNaN(t)) return ""; var d = new Date(t); return WD[d.getUTCDay()] + " " + d.getUTCDate() + " " + MO[d.getUTCMonth()]; }
  function weekdayName(i) { return WD_LONG[i] || ""; }
  function timeMins(t) { var m = /^(\d{1,2}):(\d{2})/.exec(String(t || "")); return m ? (+m[1]) * 60 + (+m[2]) : null; }
  function hhmm(t) { var m = /^(\d{1,2}):(\d{2})/.exec(String(t || "")); return m ? ("0" + m[1]).slice(-2) + ":" + m[2] : ""; }
  function plural(n, one, many) { return n + " " + (n === 1 ? one : many); }

  // The centre's notice rules, as tutor_my_schedule / tutor_my_slots give them (a centre row or a slot row). A missing value means the database's default.
  function rules(o) {
    o = o || {};
    var ch = Number.isInteger(o.change_notice_days) ? o.change_notice_days : DEFAULTS.change_days;
    var st = Number.isInteger(o.stop_notice_days) ? o.stop_notice_days : DEFAULTS.stop_days;
    return { change_days: ch, stop_days: Math.max(st, ch), inside: o.inside_notice === "refuse" ? "refuse" : "request" };
  }
  function needDays(kind, r) { r = r || rules(); return kind === "stop" ? r.stop_days : r.change_days; }
  // The earliest day the notice allows, and whether a day is inside the notice.
  function earliest(kind, today, r) { return addDays(today, needDays(kind, r)); }
  function isInside(kind, from, today, r) { return diffDays(today, from) < needDays(kind, r); }

  // What happens if the tutor asks for this day: now | request | refused (and whether the centre asks every time: `proposes`)
  function outcome(kind, from, today, r, proposes) {
    var inside = isInside(kind, from, today, r);
    if (inside) return r.inside === "request" ? "request" : "refused";
    return proposes ? "request" : "now";
  }
  // The line under the day picker: the notice in plain words and what happens inside it.
  function noticeNote(kind, today, r, proposes) {
    var n = needDays(kind, r), what = kind === "stop" ? "stop" : "change", e = earliest(kind, today, r);
    var out = "Your centre needs " + plural(n, "day", "days") + "' notice to " + what + " a weekly slot, so the earliest day is " + dayLabel(e) + ".";
    if (n === 0) out = "Your centre doesn't need notice to " + what + " a weekly slot.";
    if (n > 0) out += r.inside === "request" ? " A closer day is sent to an admin as a request." : " A closer day can't be chosen here: please ask an admin.";
    if (proposes) out += " Every change at your centre is sent to an admin to approve.";
    return out;
  }
  function checkTimes(start, end) {
    var a = timeMins(start), b = timeMins(end);
    if (a === null || b === null) return "Please give a start and an end time.";
    if (b <= a) return "Please pick an end time after the start time.";
    if (b - a < 15 || b - a > 480) return "A lesson lasts 15 minutes to 8 hours.";
    return null;
  }

  // The form for a change. f = { slot, cur: {weekday, start, end}, from, weekday, start, end, reason }. Returns { error } or { args, outcome }.
  function changeCheck(f, today, r, proposes) {
    f = f || {}; r = r || rules();
    if (!f.slot) return { error: "Please choose a weekly slot." };
    if (!ymd(f.from)) return { error: "Please pick the day the change starts." };
    if (f.from < today) return { error: "Please pick today or a day to come." };
    if (diffDays(today, f.from) > 365) return { error: "Please pick a day within the next year." };
    var wd = Number(f.weekday);
    if (f.weekday === "" || f.weekday == null || !(wd >= 0 && wd <= 6) || wd !== Math.floor(wd)) return { error: "Please pick a day of the week." };
    var te = checkTimes(f.start, f.end); if (te) return { error: te };
    var why = String(f.reason || "").trim();
    if (why.length > 300) return { error: "Please keep the reason under 300 characters." };
    var c = f.cur;
    if (c && Number(c.weekday) === wd && hhmm(c.start) === hhmm(f.start) && hhmm(c.end) === hhmm(f.end)) return { error: "That is the day and time it already has. Change the day, the start time or the length." };
    var oc = outcome("change", f.from, today, r, proposes);
    if (oc === "refused") return { error: noticeNote("change", today, r, proposes), outcome: oc };
    return { args: { p_slot: f.slot, p_from: f.from, p_weekday: wd, p_start: hhmm(f.start), p_end: hhmm(f.end), p_reason: why || null }, outcome: oc };
  }
  function stopCheck(f, today, r, proposes) {
    f = f || {}; r = r || rules();
    if (!f.slot) return { error: "Please choose a weekly slot." };
    if (!ymd(f.from)) return { error: "Please pick the day the weekly slot stops." };
    if (f.from < today) return { error: "Please pick today or a day to come." };
    if (diffDays(today, f.from) > 365) return { error: "Please pick a day within the next year." };
    var why = String(f.reason || "").trim();
    if (why.length > 300) return { error: "Please keep the reason under 300 characters." };
    var oc = outcome("stop", f.from, today, r, proposes);
    if (oc === "refused") return { error: noticeNote("stop", today, r, proposes), outcome: oc };
    return { args: { p_slot: f.slot, p_from: f.from, p_reason: why || null }, outcome: oc };
  }

  // "1 lesson stays as it is: Mon 8 Dec 4:00 pm, already marked." Says WHICH lessons stay (the database sends up to five) and why; older answers have only the count.
  var KEPT_WHY = { marked: "already marked", paid: "already paid", invoiced: "already invoiced", started: "already started", cancelled: "cancelled", not_yours: "another tutor's lesson", other: "not moved" };
  function clock(t) { var m = /^(\d{1,2}):(\d{2})/.exec(String(t || "")); if (!m) return ""; var h = +m[1]; return (h % 12 || 12) + ":" + m[2] + " " + (h < 12 ? "am" : "pm"); }
  function keptText(d) {
    var n = d.lessons_kept || 0, list = d.kept_list || [], head = plural(n, "lesson stays", "lessons stay") + " as " + (n === 1 ? "it is" : "they are");
    if (!list.length) return head + " (marked, paid or already started).";
    var bits = list.map(function (k) { var w = KEPT_WHY[k.why] || KEPT_WHY.other; return dayLabel(k.date) + " " + clock(k.start) + (n === 1 ? ", " + w : " (" + w + ")"); });
    return head + ": " + bits.join(", ") + (n > list.length ? " and " + (n - list.length) + " more" : "") + ".";
  }
  // What the database answered, in plain words, for the toast.
  function changeResult(d) {
    d = d || {};
    var out = "Weekly slot changed from " + dayLabel(d.from) + ".";
    if (d.lessons_moved) out += " " + plural(d.lessons_moved, "coming lesson was", "coming lessons were") + " moved.";
    if (d.lessons_kept) out += " " + keptText(d);
    if (d.awaiting_centre) out += " Your centre will confirm the details.";
    return out;
  }
  function stopResult(d) {
    d = d || {};
    if (!d.stopped) return "That weekly slot was already stopped.";
    var out = "Weekly slot stops from " + dayLabel(d.stop_from) + ".";
    if (d.lessons_cancelled) out += " " + plural(d.lessons_cancelled, "coming lesson was", "coming lessons were") + " cancelled, with no charge to the family.";
    if (d.lessons_kept) out += " " + keptText(d);
    return out;
  }
  // What a weekly slot says about its dates: "From Mon 7 Dec", "Until Sun 6 Dec" (the day before it stops) or "".
  function slotRange(slot, today) {
    if (!slot) return "";
    var out = [];
    if (slot.starts_on && slot.starts_on > today) out.push("From " + dayLabel(slot.starts_on));
    if (slot.stopped_from && slot.stopped_from > today) out.push("Until " + dayLabel(addDays(slot.stopped_from, -1)));
    return out.join(" · ");
  }
  // the facts about a slot's change dates, for the sheet; both lines only when the slot is split
  function slotNote(slot, today) {
    var r = slotRange(slot, today);
    if (!r) return "";
    if (slot.starts_on && slot.starts_on > today) return "This is the new time. It starts on " + dayLabel(slot.starts_on) + "; until then the old one runs.";
    return "This is the old time. It runs until " + dayLabel(addDays(slot.stopped_from, -1)) + "; after that the new one takes over.";
  }

  // ---- the parent's number: show it, and (only when the centre chose tap to contact and the database says so) the WhatsApp and call buttons.
  // The database decides whether a number comes at all (parent_contact) and whether the buttons are allowed (parent_contact_tap): this never shows more.
  function digits(contact) { var s = String(contact || "").trim(); var plus = /^\+/.test(s); var d = s.replace(/\D/g, ""); return { plus: plus, d: d }; }
  // an international number without the +, for wa.me; a Singapore 8-digit number (starts 3, 6, 8 or 9) gets 65; null when it can't be read as a phone number
  function international(contact) {
    var x = digits(contact), d = x.d;
    if (x.plus) return d.length >= 8 && d.length <= 15 ? d : null;
    if (d.indexOf("00") === 0) { d = d.slice(2); return d.length >= 8 && d.length <= 15 ? d : null; }
    if (/^[3689]\d{7}$/.test(d)) return "65" + d;
    if (/^65[3689]\d{7}$/.test(d)) return d;
    return null;
  }
  function telHref(contact) { var n = international(contact); if (n) return "tel:+" + n; var d = digits(contact).d; return d.length >= 5 ? "tel:" + (digits(contact).plus ? "+" : "") + d : null; }
  function waHref(contact) { var n = international(contact); return n ? "https://wa.me/" + n : null; }
  // l = a lesson row with parent_contact / parent_contact_tap. Returns null when there is no number; links only when the database allowed the buttons.
  function contactInfo(l) {
    var c = l && l.parent_contact; if (!c || !String(c).trim()) return null;
    var out = { text: String(c).trim(), tel: telHref(c), wa: null };
    if (l.parent_contact_tap === true) out.wa = waHref(c);
    out.tap = l.parent_contact_tap === true;
    return out;
  }

  // One "Parent" row for a lesson sheet (the html string; `esc` is the page's own escaper). The number is the call link it has always been; the WhatsApp and Call buttons
  // appear only when the database sent parent_contact_tap = true, so a centre that did not choose "tap to contact" sees exactly what it saw before.
  function contactRow(l, esc) {
    var c = contactInfo(l); if (!c) return "";
    esc = esc || function (x) { return String(x); };
    var num = c.tel ? '<a href="' + esc(c.tel) + '">' + esc(c.text) + '</a>' : esc(c.text);
    var btns = c.tap && (c.wa || c.tel) ? '<span class="tt-tapbtns">' + (c.wa ? '<a class="tt-tapbtn" href="' + esc(c.wa) + '" target="_blank" rel="noopener noreferrer">WhatsApp</a>' : '') + (c.tel ? '<a class="tt-tapbtn" href="' + esc(c.tel) + '">Call</a>' : '') + '</span>' : '';
    return '<div><span>Parent</span><span>' + num + btns + '</span></div>';
  }

  return { DEFAULTS: DEFAULTS, contactRow: contactRow, rules: rules, needDays: needDays, earliest: earliest, isInside: isInside, outcome: outcome, noticeNote: noticeNote, changeCheck: changeCheck, stopCheck: stopCheck,
           changeResult: changeResult, stopResult: stopResult, slotRange: slotRange, slotNote: slotNote, dayLabel: dayLabel, addDays: addDays, diffDays: diffDays, weekdayName: weekdayName,
           international: international, telHref: telHref, waHref: waHref, contactInfo: contactInfo, hhmm: hhmm };
});
