// A tutor leaves a centre (T24c.5): the wording and the checks of the "End membership" flow, the "needs a tutor" list, the tutor's "Request to leave" card and the
// "pay at a centre I left" page. No DOM and no network: assets/js/leave-centre.js draws it and tests/leave-centre-core.test.js checks it.
// The database (db/migration_leave_centre.sql) decides everything that matters (who may end whom, the notice rule, the pay rule); this file only words the answers
// and keeps the Confirm button off until the form agrees with what the database will accept.
(function (root, factory) {
  if (typeof module === "object" && module.exports) module.exports = factory();
  else root.LeaveCentreCore = factory();
})(typeof self !== "undefined" ? self : this, function () {
  "use strict";
  var MON = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"];
  function plural(n, one, many) { return n + " " + (n === 1 ? one : many); }
  function isoOk(s) { return typeof s === "string" && /^\d{4}-\d{2}-\d{2}$/.test(s); }
  // "14 Dec" (the year is added when it isn't the year of `today`)
  function dayLabel(iso, today) {
    if (!isoOk(iso)) return "";
    var y = +iso.slice(0, 4), m = +iso.slice(5, 7), d = +iso.slice(8, 10);
    return d + " " + MON[m - 1] + (isoOk(today) && +today.slice(0, 4) !== y ? " " + y : "");
  }
  function addDays(iso, n) { var t = new Date(iso + "T00:00:00Z"); t.setUTCDate(t.getUTCDate() + n); return t.toISOString().slice(0, 10); }
  function daysBetween(a, b) { return Math.round((Date.parse(b + "T00:00:00Z") - Date.parse(a + "T00:00:00Z")) / 86400000); }
  function money(c) { var n = Math.round(+c || 0), neg = n < 0; n = Math.abs(n); return (neg ? "−" : "") + "S$" + Math.floor(n / 100).toLocaleString("en-SG") + "." + ("0" + (n % 100)).slice(-2); }

  // ---- the People tab: one short status per person from their newest leave record -------------------------------------------------------------------
  // leave = a row of staff_leave_people: { state: requested|scheduled|ended, last_day, requested_last_day }. member = a row of staff_people (status active|invited|disabled|ended).
  // → { key, label } or null (nothing to say). The badge shows e.g. "Leaves on 14 Dec", "Left on 14 Dec", "Asked to leave on 14 Dec".
  function leaveStatus(member, leave, today) {
    if (leave && leave.state === "scheduled") return { key: "leaving", label: (leave.last_day < today ? "Left on " : "Leaves on ") + dayLabel(leave.last_day, today) };
    if (leave && leave.state === "ended") return { key: "left", label: "Left on " + dayLabel(leave.last_day, today) };
    if (leave && leave.state === "requested") return { key: "asked", label: "Asked to leave on " + dayLabel(leave.requested_last_day, today) };
    if (member && member.status === "ended") return { key: "left", label: "Left" };
    return null;
  }
  // what the row offers: end (an active tutor with nothing open), cancel (an end that is waiting), answer (a request)
  function rowAction(member, leave) {
    if (!member || member.role !== "tutor") return null;
    if (leave && leave.state === "requested" && member.status === "active") return "answer";
    if (leave && leave.state === "scheduled" && member.status === "active") return "cancel";
    if (member.status === "active") return "end";
    return null;
  }

  // ---- the End membership dialog ------------------------------------------------------------------------------------------------------------------
  // p = staff_leave_preview. Returns the lines that say what will happen, each { tone: "info" | "warn" | "bad", text }.
  function previewLines(p) {
    if (!p) return [];
    var out = [], n = +p.future_lessons || 0, s = +p.weekly_slots || 0, a = +p.assigned_students || 0, un = +p.unmarked_past || 0, last = dayLabel(p.last_day, p.today);
    out.push({ tone: "info", text: "Access ends after " + last + ". Until then nothing changes for " + (p.member && p.member.name ? p.member.name : "the tutor") + "." });
    out.push({ tone: n ? "warn" : "info", text: n ? plural(n, "lesson", "lessons") + " after " + last + " will have no tutor. Nothing is deleted or cancelled: you will find them under “Needs a tutor” on the Timetable." : "No lessons after " + last + " need a new tutor." });
    if (s) out.push({ tone: "info", text: plural(s, "weekly slot", "weekly slots") + " will lose this tutor from the day after. The slots stay, ready for a new tutor." });
    if (a) out.push({ tone: "info", text: plural(a, "student link", "student links") + " (assigned tutor) will end on " + last + ", and stay in the history." });
    if (un) out.push({ tone: "warn", text: plural(un, "past lesson", "past lessons") + " " + (un === 1 ? "was" : "were") + " never marked. Staff can still mark " + (un === 1 ? "it" : "them") + "." });
    out.push({ tone: "info", text: "Past lessons, attendance, notes and pay history stay at the centre under their name." });
    var pay = p.pay || {};
    if (pay.tracked && pay.unsettled) {
      if (pay.visible) {
        var bits = [];
        if (pay.outstanding_cents > 0) bits.push(money(pay.outstanding_cents) + " due and not yet paid");
        if (pay.held_cents > 0) bits.push(money(pay.held_cents) + " held" + (pay.held_lessons ? " (" + plural(pay.held_lessons, "lesson", "lessons") + ")" : "") + " until parents pay");
        if (pay.waiting_invoice) bits.push(plural(pay.waiting_invoice, "lesson", "lessons") + " not invoiced yet");
        if (pay.waiting_charge) bits.push(plural(pay.waiting_charge, "lesson", "lessons") + " waiting for a charge to be typed");
        if (pay.no_rate) bits.push(plural(pay.no_rate, "lesson", "lessons") + " with no pay rate");
        out.push({ tone: p.blocked ? "bad" : "warn", text: "Pay still to settle: " + (bits.length ? bits.join("; ") : "see Tutor pay") + ". Nothing is paid automatically." });
      } else out.push({ tone: p.blocked ? "bad" : "warn", text: "Tutor pay for this person is not settled yet. Ask someone who runs tutor pay for the amounts. Nothing is paid automatically." });
      if (p.blocked) out.push({ tone: "bad", text: "This centre does not allow ending a membership while tutor pay is unsettled. Settle it in Tutor pay first." });
    }
    return out;
  }
  // The form: { last_day, reason, override, ack }. → the things still missing (empty = the button may be pressed).
  function problems(p, f) {
    var out = [], today = p && p.today;
    f = f || {};
    if (!p) return ["Choose the last day."];
    if (!isoOk(f.last_day) || f.last_day < today) out.push("Choose today or a later day as the last day.");
    if (!String(f.reason || "").trim()) out.push("Say why the membership is ending.");
    if (p.blocked) out.push("Tutor pay must be settled first.");
    if (p.notice_short && !String(f.override || "").trim()) out.push("The notice is shorter than the centre asks for (" + plural(p.min_notice_days, "day", "days") + "). Type why you are going ahead.");
    if (p.pay && p.pay.unsettled && !p.blocked && !f.ack) out.push("Tick the box to confirm you know the pay is not settled.");
    return out;
  }
  function errorText(err) {
    var m = String((err && err.message) || err || "");
    if (/NOT_ALLOWED/.test(m)) return "Your account can’t end a tutor’s membership. Ask the centre owner to give you “Manage tutors”.";
    if (/NOT_FOUND/.test(m)) return "That person isn’t available. Refresh the page and try again.";
    var k = m.match(/^(PAY_UNSETTLED|PAY_NOT_ACKNOWLEDGED|NOTICE_SHORT|REASON_NEEDED|BAD_DATE|NOT_ACTIVE|ALREADY_SCHEDULED|ALREADY_OPEN|NOT_SCHEDULED|NOT_REQUESTED|TOO_LONG|TUTOR_LEAVING|TUTOR_LEFT|USE_LEAVE_FLOW):\s*(.*)$/);
    if (k) return k[2] ? k[2].replace(/^./, function (c) { return c.toUpperCase(); }) : k[1];
    return m || "Something went wrong. Refresh and try again.";
  }
  function isMissing(err) { return !!err && (err.code === "42883" || err.code === "PGRST202" || /does not exist|Could not find/i.test(err.message || "")); }

  // ---- "Needs a tutor" on the Timetable ---------------------------------------------------------------------------------------------------------
  // d = staff_needs_tutor. → null when there is nothing to show, else { title, rows: [{ id, href params, label }], more }
  var WD = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"];
  function timeLabel(t) { return String(t || "").slice(0, 5); }
  function needsView(d, max) {
    if (!d || !((d.lessons_total | 0) || (d.slots_total | 0))) return null;
    max = max || 5;
    var rows = (d.lessons || []).slice(0, max).map(function (r) {
      return { kind: "lesson", date: r.date, text: dayLabel(r.date, d.today) + " " + timeLabel(r.start_time) + " · " + (r.student_name || "Student"), sub: "was " + (r.former_tutor || "a tutor who left") };
    });
    var slots = (d.slots || []).slice(0, Math.max(0, max - rows.length)).map(function (r) {
      return { kind: "slot", text: "Every " + WD[(+r.weekday) % 7] + " " + timeLabel(r.start_time) + " · " + (r.student_name || "Student"), sub: "weekly slot, was " + (r.former_tutor || "a tutor who left") };
    });
    var parts = [];
    if (d.lessons_total) parts.push(plural(d.lessons_total | 0, "lesson", "lessons"));
    if (d.slots_total) parts.push(plural(d.slots_total | 0, "weekly slot", "weekly slots"));
    var shown = rows.length + slots.length, total = (d.lessons_total | 0) + (d.slots_total | 0);
    return { title: "Needs a tutor", summary: parts.join(" and ") + " lost their tutor because someone is leaving.", rows: rows.concat(slots), more: Math.max(0, total - shown) };
  }

  // ---- the tutor's own card ---------------------------------------------------------------------------------------------------------------------
  // s = one row of tutor_leave_state: { centre, state: none|requested|scheduled, last_day, requested_last_day, today }
  function tutorView(s) {
    if (!s) return null;
    if (s.state === "scheduled") return { kind: "scheduled", text: "Your last day at " + s.centre + " is " + dayLabel(s.last_day, s.today) + ". You keep your lessons and your access until then. Your own students and account are not affected." };
    if (s.state === "requested") return { kind: "requested", text: "You asked to leave " + s.centre + " on " + dayLabel(s.requested_last_day, s.today) + ". The centre will confirm or get in touch." };
    return { kind: "none", text: "Leaving " + s.centre + "? Ask the centre to end your membership. Only the centre can end it. Your own students and your own account are not affected." };
  }
  function requestProblem(day, today) {
    if (!isoOk(day)) return "Choose the day you would like to be your last.";
    if (day < today) return "Choose today or a later day.";
    if (daysBetween(today, day) > 366) return "That is more than a year away.";
    return "";
  }

  // ---- "Pay at a centre I left" --------------------------------------------------------------------------------------------------------------------
  function pastPayIntro(c, today) {
    return "You left " + c.org_name + " on " + dayLabel(c.left_on, today) + ". You can see your own pay there until " + dayLabel(c.view_until, today) + ". Figures are estimates until the centre records the pay run.";
  }
  function pastMonth(m) {
    if (!m) return null;
    var lines = [["Carried over from earlier", m.carry_cents], ["Earned this period", m.earned_cents], ["Bonuses and deductions", m.adjustments_cents]].filter(function (x) { return +x[1]; })
      .map(function (x) { return { label: x[0], value: money(x[1]) }; });
    return { total: money(m.total_cents), lines: lines, pending: m.pending_lessons | 0, final: !!m.run_recorded, lessons: m.lessons | 0 };
  }
  return { dayLabel: dayLabel, addDays: addDays, daysBetween: daysBetween, money: money, plural: plural, leaveStatus: leaveStatus, rowAction: rowAction, previewLines: previewLines, problems: problems,
           errorText: errorText, isMissing: isMissing, needsView: needsView, tutorView: tutorView, requestProblem: requestProblem, pastPayIntro: pastPayIntro, pastMonth: pastMonth };
});
