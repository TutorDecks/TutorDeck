// Tutor page logic with no DOM and no network: how lessons are grouped, what each row says, why a lesson is locked, and what
// the database's refusal codes mean in plain words. Used by assets/js/tutor.js and unit-tested in tests/tutor-core.test.js.
// The database (tutor_my_lessons / tutor_mark_attendance) is the authority on what a tutor may do; this only explains it.
(function (root, factory) {
  if (typeof module === "object" && module.exports) module.exports = factory(require("./centre-streams-core.js"));
  else root.TutorCore = factory(root.CentreStreams);
})(typeof self !== "undefined" ? self : this, function (CS) {
  "use strict";
  var MO = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"];
  var WD = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"];

  // "2026-11-24" + n days → "2026-11-27" (calendar arithmetic only, no timezone involved)
  function addDays(iso, n) {
    var d = new Date(iso + "T00:00:00Z"); d.setUTCDate(d.getUTCDate() + n);
    return d.toISOString().slice(0, 10);
  }
  function parts(iso) { var d = new Date(iso + "T00:00:00Z"); return { wd: WD[d.getUTCDay()], d: d.getUTCDate(), m: MO[d.getUTCMonth()], y: d.getUTCFullYear() }; }
  function dateLabel(iso, today) {
    if (iso === today) return "Today";
    if (iso === addDays(today, 1)) return "Tomorrow";
    if (iso === addDays(today, -1)) return "Yesterday";
    var p = parts(iso); return p.wd + " " + p.d + " " + p.m;
  }
  // "16:00:00" → "4:00 pm"
  function timeLabel(t) {
    var m = /^(\d{1,2}):(\d{2})/.exec(String(t || "")); if (!m) return "";
    var h = Number(m[1]), ap = h >= 12 ? "pm" : "am"; h = h % 12 || 12;
    return h + ":" + m[2] + " " + ap;
  }
  function timeRange(l) { return timeLabel(l.start_time) + (l.end_time ? " – " + timeLabel(l.end_time) : ""); }

  var STAFF_SET = { late_cancelled: "Late cancellation", cancelled_early: "Cancelled in time" };

  // What the row's badge says. tone: ok (teal) · warn (amber) · muted (grey) · action (needs you, shown as a call to act)
  function chip(l, today) {
    if (l.status === "cancelled") return { text: "Cancelled", tone: "muted" };
    if (l.attendance === "attended") return { text: "Attended", tone: "ok" };
    if (l.attendance === "absent") return { text: "Absent", tone: "muted" };
    if (STAFF_SET[l.attendance]) return { text: STAFF_SET[l.attendance], tone: "muted" };
    if (l.lesson_date > today) return { text: "Upcoming", tone: "muted" };
    if (l.can_mark) return l.lesson_date === today ? { text: "Mark", tone: "action" } : { text: "To mark", tone: "warn" };
    if (!l.can_note) return { text: "Ask an admin", tone: "warn" };           // too long ago for a tutor to change
    return { text: "Admin marks", tone: "muted" };                              // this centre's admins set attendance
  }

  // Why a tutor can't set attendance on this lesson (null if they can). Order mirrors the database's checks.
  function lockReason(l, today) {
    if (l.can_mark) return null;
    if (l.status === "cancelled") return "This lesson was cancelled.";
    if (l.lesson_date > today) return "You can mark a lesson from its day onward.";
    if (!l.can_note) return "That's too long ago to change here. Please ask an admin.";
    if (l.attendance) return STAFF_SET[l.attendance] ? "Already marked as \"" + STAFF_SET[l.attendance].toLowerCase() + "\" by someone else. Ask an admin to change it." : "Someone else already marked this lesson. Ask an admin to change it.";
    return "At this centre an admin marks attendance. You can still add notes.";
  }

  // Remarks reminder: only for lessons whose notes can still be written and have no remarks yet.
  function remarksDue(l, nowMs) {
    if (!l.remarks_due_at || !l.can_note || (l.remarks && String(l.remarks).trim())) return null;
    var due = Date.parse(l.remarks_due_at); if (!isFinite(due)) return null;
    return { overdue: due < nowMs, at: due };
  }

  // Sections, in the order the page shows them. Within each, lessons stay in the order the database gave (date, time, name).
  //   To mark  = earlier days still waiting for attendance (oldest first, so the longest-waiting is on top)
  //   Today    = everything dated today
  //   Coming up = later days
  //   Earlier  = earlier days that are done, locked or cancelled (newest first)
  function group(rows, today) {
    var g = { toMark: [], today: [], upcoming: [], earlier: [] };
    (rows || []).forEach(function (l) {
      if (l.lesson_date === today) g.today.push(l);
      else if (l.lesson_date > today) g.upcoming.push(l);
      else if (l.can_mark && !l.attendance && l.status !== "cancelled") g.toMark.push(l);
      else g.earlier.push(l);
    });
    g.earlier.reverse();
    return [
      { key: "toMark", title: "To mark", rows: g.toMark },
      { key: "today", title: "Today", rows: g.today },
      { key: "upcoming", title: "Coming up", rows: g.upcoming },
      { key: "earlier", title: "Earlier", rows: g.earlier }
    ].filter(function (s) { return s.rows.length; });
  }

  // The database's refusals start with a code ("TOO_OLD: …"); say it kindly. Anything unknown gets a generic line and is never shown raw.
  var ERRORS = {
    NOT_FOUND: "That lesson isn't assigned to you any more. Pull to refresh.",
    TOO_EARLY: "You can mark a lesson from its day onward.",
    TOO_OLD: "That lesson is too old to change here. Please ask an admin.",
    CANCELLED: "That lesson was cancelled.",
    ADMIN_ONLY: "At this centre an admin marks attendance. Your notes were not saved either, so please try again without changing attendance.",
    ALREADY_MARKED: "Someone else already marked this lesson. Ask an admin to change it.",
    BAD_VALUE: "That isn't something you can mark at this centre.",
    CHARGE_REQUIRED: "Please enter the charge for this lesson, or 0 if the family isn't charged.",
    BAD_CHARGE: "The charge must be an amount from 0 up to the lesson's own price, with at most 2 decimals.",
    CHARGE_ADMIN_ONLY: "At this centre an admin enters the charge for absent or cancelled lessons.",
    TRIAL_ADMIN_ONLY: "At this centre an admin flags trial lessons.",
    REMARKS_REQUIRED: "This centre needs remarks before a lesson is marked as attended. Please add them and save again.",
    TOO_LONG: "Please keep each note under 2000 characters.",
    BAD_RANGE: "Something went wrong loading your lessons. Please try again."
  };
  function errorText(err) {
    var m = /^([A-Z_]+)(?::|$)/.exec(String((err && err.message) || ""));
    return (m && ERRORS[m[1]]) || "We couldn't save that just now. Please try again.";
  }

  // The attendance choices this tutor is offered: attended / absent always, and the two cancellations only when the centre lets tutors mark them.
  function attendanceOptions(l) {
    var o = [{ value: "attended", label: "Attended" }, { value: "absent", label: "Absent" }];
    if (l.can_cancel) o.push({ value: "cancelled_early", label: "Cancelled in time" }, { value: "late_cancelled", label: "Late cancellation" });
    return o;
  }

  // The charge (compensation) for an absent or cancelled lesson: a number, 0 if the family isn't charged. "25", "12.5", "S$12.50", "0" are fine.
  var CHARGE_VALUES = ["absent", "cancelled_early", "late_cancelled"];
  function parseCharge(text) {
    var t = String(text == null ? "" : text).trim().replace(/^S?\$\s*/i, "");
    if (!/^\d+(\.\d{1,2})?$/.test(t)) return { ok: false };
    return { ok: true, value: Number(t) };
  }
  // Does this centre make the tutor type a charge for this choice?
  function needsCharge(l, attendance) { return !!l.tutor_sets_compensation && CHARGE_VALUES.indexOf(attendance) >= 0; }
  // Only for absent / cancelled choices when the ADMIN sets the charge: tell the tutor what happens next.
  function adminChargeNote(l, attendance) { return !l.tutor_sets_compensation && CHARGE_VALUES.indexOf(attendance) >= 0; }

  // Which fields to send: attendance only if it changed, a note only if its text changed (null = leave it alone in the database)
  function changes(l, form) {
    var out = { attendance: null, topics: null, homework: null, remarks: null, trial: null, compensation: null, chargeError: false }, any = false;
    if (form.attendance && form.attendance !== l.attendance) { out.attendance = form.attendance; any = true; }
    ["topics", "homework", "remarks"].forEach(function (k) {
      var was = String(l[k] || "").trim(), now = String(form[k] == null ? "" : form[k]).trim();
      if (now !== was) { out[k] = now; any = true; }
    });
    if (l.can_flag_trial && form.trial != null && !!form.trial !== !!l.trial) { out.trial = !!form.trial; any = true; }
    // the charge: required whenever the attendance changes to an absent / cancelled choice (and the centre has tutors type it); otherwise only if they typed one
    if (needsCharge(l, form.attendance || l.attendance)) {
      var typed = String(form.compensation == null ? "" : form.compensation).trim();
      if (out.attendance !== null || typed !== "") {
        var c = parseCharge(typed);
        if (!c.ok) out.chargeError = true; else { out.compensation = c.value; any = true; }
      }
    }
    out.any = any;
    return out;
  }

  // ================= T6 step 1: the read-only Schedule (tutor_my_schedule / tutor_my_slots). No money anywhere in these rows. =================
  var WD_LONG = ["Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday"];
  // the Monday of the week that holds this date ("2026-11-26" → "2026-11-23")
  function weekStart(iso) { var d = new Date(iso + "T00:00:00Z"), k = (d.getUTCDay() + 6) % 7; return addDays(iso, -k); }
  function weekTitle(start, today) {
    var cur = weekStart(today);
    if (start === cur) return "This week";
    if (start === addDays(cur, 7)) return "Next week";
    if (start === addDays(cur, -7)) return "Last week";
    var a = parts(start), b = parts(addDays(start, 6));
    return a.d + " " + a.m + " – " + b.d + " " + b.m;
  }
  // The days of one range that have something to show, in date order: { date, holidays: [names], lessons: [...] }.
  // A day with a whole-centre holiday is listed even with no lesson (a grey band); a lesson on a holiday keeps its row.
  function scheduleDays(data, from, to) {
    var days = {}, order = [];
    function day(d) { if (!days[d]) { days[d] = { date: d, holidays: [], lessons: [] }; order.push(d); } return days[d]; }
    ((data && data.holidays) || []).forEach(function (h) {
      for (var d = h.starts_on < from ? from : h.starts_on, end = h.ends_on > to ? to : h.ends_on, n = 0; d <= end && n < 70; d = addDays(d, 1), n++) {
        var x = day(d); if (x.holidays.indexOf(h.name) < 0) x.holidays.push(h.name);
      }
    });
    ((data && data.lessons) || []).forEach(function (l) { day(l.lesson_date).lessons.push(l); });
    return order.sort().map(function (d) { return days[d]; });
  }
  // The badge on a schedule row (one word) and the small facts under the name. Nothing here says anything about money.
  function scheduleChip(l) {
    if (l.pending_request) return { text: "Waiting for approval", tone: "warn" };           // T6 step 6: I asked, an admin hasn't answered yet
    if (l.cancelled) return { text: "Cancelled", tone: "muted" };
    if (l.attendance === "attended") return { text: "Attended", tone: "ok" };
    if (l.attendance === "absent") return { text: "Absent", tone: "muted" };
    if (STAFF_SET[l.attendance]) return { text: STAFF_SET[l.attendance], tone: "muted" };
    if (l.postponed) return { text: "Moved", tone: "muted" };
    if (l.covering) return { text: "Covering", tone: "muted" };
    if (l.trial) return { text: "Trial", tone: "muted" };
    if (l.awaiting_centre) return { text: "To confirm", tone: "muted" };
    return null;
  }
  // "Sec 2 · G2 · Maths": the class as the tutor sees it (Year · Stream · Subject, empty parts skipped). l: a row of tutor_my_lessons / tutor_my_schedule.
  // The stream is a plain label the centre typed; it is never money. Old rows with the stream still in the subject text print it once, in its place.
  function classText(l) { return CS.classLine({ subject: l && l.subject, stream: l && l.stream }, { level: l && l.student_level }, null); }
  function scheduleFacts(l, withCentre) {
    var f = [l.student_level, CS.streamSubject(l)];                                   // Year, then "Stream · Subject" (STD3)
    if (l.trial) f.push("Trial");
    if (l.covering) f.push("Covering for another tutor");
    if (l.postponed) f.push("Moved from its usual day");
    if (withCentre) f.push(l.org_name);
    return f.filter(Boolean);
  }
  // The note under the week, in plain words, for what THIS centre lets a tutor do. `org` is the centre's entry of tutor_my_schedule (may be missing).
  // admin_only = ask an admin. tutors_direct = tap a lesson, with the centre's notice and what is left of the month's changes. tutors_propose = the same taps, but each one is a request.
  function editNote(editing, org) {
    var e = editing || "admin_only", o = org || {};
    var more = [];
    if (e === "tutors_propose") {                                              // T6 step 6: the same buttons, but each one sends a request
      var ask = [];
      if (o.can_postpone) ask.push("move"); if (o.can_cancel) ask.push("cancel");
      var extra = [];
      if (o.can_one_off) extra.push("add a one-off lesson");
      if (o.can_slots) extra.push("change your weekly slots");
      if (o.can_generate) extra.push("create your lessons");
      if (o.can_link) extra.push("set the online link");
      if (!ask.length && !extra.length) return "Your centre has not switched on requests by tutors yet. Ask an admin to change a lesson.";
      var n = o.min_notice_hours == null ? 24 : o.min_notice_hours;
      var t = "At your centre you ask and an admin approves: nothing changes until they do. " +
              (ask.length ? "You can ask to " + ask.join(" or ") + " your own lessons: tap a lesson. " : "") +
              (extra.length ? (ask.length ? "You can also ask to " : "You can ask to ") + extra.join(", ").replace(/, ([^,]*)$/, " or $1") + ". " : "") +
              (n > 0 ? "A change must be at least " + n + " hour" + (n === 1 ? "" : "s") + " before the lesson starts. " : "");
      if (o.changes_left != null) t += "You can ask for " + o.changes_left + " more change" + (o.changes_left === 1 ? "" : "s") + " this month (waiting requests count).";
      return t.trim();
    }
    if (e === "tutors_direct") {
      if (o.can_one_off) more.push("add a one-off lesson");
      if (o.can_slots) more.push("keep your own weekly slots");
      if (o.can_generate) more.push("create your lessons from them");
    }
    if (e === "tutors_direct" && (o.can_postpone || o.can_cancel || more.length)) {
      var what = o.can_postpone && o.can_cancel ? "move or cancel" : o.can_postpone ? "move" : o.can_cancel ? "cancel" : "";
      var n = o.min_notice_hours == null ? 24 : o.min_notice_hours;
      var t = (what ? "You can " + what + " your own lessons: tap a lesson. " : "") +
              (more.length ? (what ? "You can also " : "You can ") + more.join(", ").replace(/, ([^,]*)$/, " and $1") + ". " : "") +
              (n > 0 ? "A change must be at least " + n + " hour" + (n === 1 ? "" : "s") + " before it starts. " : "") +
              "Your centre is told about every change.";
      if (what && !more.length) t = t.replace("A change must", "It must");
      if (o.changes_left != null) t += " You can make " + o.changes_left + " more change" + (o.changes_left === 1 ? "" : "s") + " this month.";
      return t;
    }
    if (e === "tutors_direct") return "Your centre has not switched on changes by tutors yet. Ask an admin to change a lesson.";
    return "Your centre handles changes: ask an admin.";
  }
  // The refusals of the three change functions. Most say it in fixed words; four carry a detail the database knows (the hours, the number, the holiday, the
  // student) so those use the database's own plain sentence. Anything unknown gets one generic line and is never shown raw.
  var CHANGE_FIXED = {
    NOT_FOUND: "That lesson isn't one of yours any more. Pull to refresh.",
    NOT_ALLOWED: "At your centre the admins change the timetable. Please ask them.",
    SWITCH_OFF: "Your centre doesn't let tutors do that. Please ask an admin.",
    ALREADY_MARKED: "That lesson is already marked, so only an admin can change it.",
    CANCELLED: "That lesson was cancelled.",
    LOCKED: "Your centre has already closed that lesson, so only an admin can change it.",
    NOT_MOVED: "That lesson is already at its usual time.",
    NO_SLOT: "That lesson has no usual time to go back to. Please ask an admin.",
    SLOT_CHANGED: "The usual time for that lesson has changed. Please ask an admin.",
    PAST: "That lesson has already started, so it can't be changed here.",
    REASON_REQUIRED: "Please say why, in a few words. Your centre keeps it on record.",
    TOO_LONG: "Please keep the reason under 300 characters.",
    BAD_DATE: "Please pick a date and a start time that are still to come, within the next year.",
    BAD_TIME: "That start time would run past midnight. Please pick an earlier one.",
    NO_CHANGE: "That lesson is already at that time.",
    ALREADY_PENDING: "You have already asked for this and an admin hasn't answered yet. Take that request back first if you want to change it.",
    ALREADY_DECIDED: "An admin has already answered that request. Please refresh.",
    GROUP_NOT_YOURS: "That lesson is part of a class that includes lessons that aren't yours. Please ask an admin."
  };
  var CHANGE_DETAIL = { TOO_LATE: 1, LIMIT: 1, HOLIDAY: 1, CLASH: 1 };
  function changeCode(err) { var m = /^([A-Z_]+)(?::|$)/.exec(String((err && err.message) || "")); return m ? m[1] : ""; }
  function changeErrorText(err) {
    var msg = String((err && err.message) || ""), c = changeCode(err);
    if (CHANGE_DETAIL[c]) {
      var rest = msg.slice(c.length + 1).trim().replace(/\s*\(it is part of a class that changes together\)\s*$/, "");
      if (rest) return rest.charAt(0).toUpperCase() + rest.slice(1) + (/[.!?]$/.test(rest) ? "" : ".");
    }
    var base = CHANGE_FIXED[c];
    if (base && /\(it is part of a class that changes together\)/.test(msg)) base += " (This lesson is part of a class that changes together.)";
    return base || "We couldn't change that just now. Please try again.";
  }
  // Why a lesson shows no change button when the centre HAS switched changes on (the code the database sent as change_block).
  function blockText(code, org) {
    var n = org && org.min_notice_hours != null ? org.min_notice_hours : 24;
    var t = { TOO_LATE: "It starts in less than " + n + " hour" + (n === 1 ? "" : "s") + ", so only an admin can change it.", PAST: "It has already started.",
      ALREADY_MARKED: "It is already marked, so only an admin can change it.", CANCELLED: "It was cancelled.", LOCKED: "Your centre has already closed it, so only an admin can change it.", LIMIT: "You have made all the changes your centre allows this month. Ask an admin.", NOT_FOUND: "Ask an admin to assign this student to you before you can change this lesson." };
    return t[code] || "";
  }
  // "16:30" + 90 minutes = "18:00"; null when it would pass midnight or the input isn't a time. Used to preview a move (the length never changes).
  function endTime(start, minutes) {
    var m = /^(\d{1,2}):(\d{2})/.exec(String(start || ""));
    if (!m || !(minutes > 0)) return null;
    var tot = (+m[1]) * 60 + (+m[2]) + (+minutes);
    if (tot >= 24 * 60) return null;
    return ("0" + Math.floor(tot / 60)).slice(-2) + ":" + ("0" + (tot % 60)).slice(-2);
  }
  function rangeLabel(a, b) { var x = parts(a), y = parts(b); return x.d + " " + x.m + " – " + y.d + " " + y.m; }
  function weekdayName(i) { return WD_LONG[i] || ""; }
  // my weekly slots, one entry per class (a group class shares a session_key), in week order
  function slotList(rows) {
    var out = [], by = {};
    (rows || []).forEach(function (r) {
      var k = r.session_key || r.slot_id;
      if (!by[k]) { by[k] = { key: k, slot_id: r.slot_id, org_id: r.org_id, weekday: r.weekday, start_time: r.start_time, end_time: r.end_time, subject: r.subject, stream: r.stream || "", org_name: r.org_name, students: [],
                              can_change: !!r.can_change, is_group: !!r.is_group, awaiting_centre: !!r.awaiting_centre, pending_request: r.pending_request || null, pending_kind: r.pending_kind || null,
                              starts_on: r.starts_on || null, stopped_from: r.stopped_from || null, change_notice_days: r.change_notice_days, stop_notice_days: r.stop_notice_days, inside_notice: r.inside_notice }; out.push(by[k]); }
      by[k].students.push({ id: r.student_id, name: r.student_name, level: r.student_level });
    });
    return out.sort(function (a, b) { return a.weekday - b.weekday || (a.start_time < b.start_time ? -1 : a.start_time > b.start_time ? 1 : 0); });
  }
  function scheduleErrorText(err) {
    var m = /^([A-Z_]+)(?::|$)/.exec(String((err && err.message) || ""));
    if (m && m[1] === "NOT_FOUND") return "This page is for tutors at a centre. If you should have lessons here, ask your centre's admin.";
    return "Your schedule isn't available right now. Please try again in a few minutes.";
  }


  // ================= T6 steps 3 and 4: add a lesson, keep my weekly slots, Create lessons. Nothing here asks for, shows or sends anything about money. =================
  // The refusals of tutor_add_lesson / tutor_save_slot / tutor_stop_slot / tutor_generate_lessons. A fixed sentence for each code; the ones that carry a detail the
  // database knows (the notice, the holiday, the student) use the database's own plain sentence. Unknown words are never shown raw.
  var OWN_FIXED = {
    NOT_FOUND: "That isn't one of your students or slots any more. Please refresh the page.",
    NOT_ALLOWED: "At your centre the admins change the timetable. Please ask them.",
    SWITCH_OFF: "Your centre doesn't let tutors do that. Please ask an admin.",
    LIMIT: "You have made all the changes your centre allows this month. Please ask an admin.",
    STUDENT_ENDED: "That student's lessons have ended.",
    BAD_DATE: "Please pick a day and a start time that are still to come, within the next year.",
    BAD_TIME: "Please pick a start and an end time on the same day. A lesson lasts 15 minutes to 8 hours.",
    BAD_SLOT: "Please pick a day of the week.",
    TOO_LONG: "That text is too long. Please shorten it.",
    TOO_LATE: "That is too soon. Please pick a later time, or ask an admin.",
    HOLIDAY: "That day is a holiday at your centre. Please pick another day.",
    ALREADY_THERE: "That student already has a lesson at that time.",
    CLASH: "You already teach someone at that time. Please pick another time.",
    SLOT_CLASH: "That student already has a weekly lesson at that time.",
    TUTOR_CLASH: "You already teach someone at that time every week. Please pick another time.",
    GROUP_CLASS: "This is a group class. Please ask an admin to change it.",
    ALREADY_PENDING: "You have already asked for this and an admin hasn't answered yet. Take that request back first if you want to change it.",
    ALREADY_DECIDED: "An admin has already answered that request. Please refresh.",
    NOTHING_TO_DO: "There are no new lessons to create in those dates.",
    NO_CHANGE: "It is already like that.",
    BAD_LINK: "Please paste a link that starts with https:// and has no spaces (500 characters at most).",
    CANCELLED: "That lesson was cancelled.",
    PAST: "That lesson is over, so its link can't be changed.",
    BAD_RANGE: "Please pick an end day from today up to 62 days ahead.",
    NOTICE: "That is closer than your centre's notice. Please pick a later day, or ask an admin.",
    SLOT_STOPPED: "That weekly slot already stops before that day."
  };
  var OWN_DETAIL = { NOTICE: 1, LIMIT: 1, STUDENT_ENDED: 1, BAD_DATE: 1, BAD_TIME: 1, TOO_LONG: 1, TOO_LATE: 1, HOLIDAY: 1, ALREADY_THERE: 1, CLASH: 1, SLOT_CLASH: 1, TUTOR_CLASH: 1, BAD_RANGE: 1 };
  function ownErrorText(err) {
    var msg = String((err && err.message) || ""), m = /^([A-Z_]+)(?::|$)/.exec(msg), c = m ? m[1] : "";
    if (OWN_DETAIL[c]) {
      var rest = msg.slice(c.length + 1).trim();
      if (rest) return rest.charAt(0).toUpperCase() + rest.slice(1) + (/[.!?]$/.test(rest) ? "" : ".");
    }
    return OWN_FIXED[c] || "We couldn't save that just now. Please try again.";
  }
  function mins(a, b) {
    var x = /^(\d{1,2}):(\d{2})/.exec(String(a || "")), y = /^(\d{1,2}):(\d{2})/.exec(String(b || ""));
    return x && y ? (+y[1]) * 60 + (+y[2]) - ((+x[1]) * 60 + (+x[2])) : null;
  }
  // The checks the screen does BEFORE asking the database (so a typo never costs a round trip; the database checks everything again).
  // Returns { error: "plain words" } or { args } named exactly as the function's arguments.
  function checkTimes(start, end) {
    var n = mins(start, end);
    if (n == null) return "Please pick a start and an end time.";
    if (n <= 0) return "A lesson must end after it starts.";
    if (n < 15 || n > 480) return "A lesson lasts 15 minutes to 8 hours.";
    return null;
  }
  function addLessonCheck(f, today) {
    f = f || {};
    if (!f.student) return { error: "Please choose a student." };
    if (!/^\d{4}-\d{2}-\d{2}$/.test(String(f.date || ""))) return { error: "Please pick a day." };
    if (f.date < today) return { error: "That day has already passed." };
    if (f.date > addDays(today, 365)) return { error: "Please pick a day within the next year." };
    var te = checkTimes(f.start, f.end); if (te) return { error: te };
    var subj = String(f.subject || "").trim(), note = String(f.note || "").trim();
    if (subj.length > 60) return { error: "Please keep the subject under 60 characters." };
    if (note.length > 300) return { error: "Please keep the note under 300 characters." };
    return { args: { p_student: f.student, p_date: f.date, p_start: f.start, p_end: f.end, p_subject: subj || null, p_note: note || null } };
  }
  function slotCheck(f) {
    f = f || {};
    if (!f.slot && !f.student) return { error: "Please choose a student." };
    var wd = Number(f.weekday);
    if (f.weekday === "" || f.weekday == null || !(wd >= 0 && wd <= 6) || wd !== Math.floor(wd)) return { error: "Please pick a day of the week." };
    var te = checkTimes(f.start, f.end); if (te) return { error: te };
    var subj = String(f.subject || "").trim();
    if (subj.length > 60) return { error: "Please keep the subject under 60 characters." };
    return { args: { p_slot: f.slot || null, p_student: f.slot ? null : f.student, p_weekday: wd, p_start: f.start, p_end: f.end, p_subject: subj || null } };
  }
  // "Create lessons": from today to the chosen last day, at most 62 days. Default 4 weeks.
  function generateEnd(today) { return addDays(today, 27); }
  function generateCheck(f, today) {
    var to = String((f && f.to) || "");
    if (!/^\d{4}-\d{2}-\d{2}$/.test(to)) return { error: "Please pick the last day." };
    if (to < today) return { error: "The last day can't be in the past." };
    if (to > addDays(today, 62)) return { error: "Please pick a last day within 62 days from today." };
    return { args: { p_org: f && f.org, p_from: today, p_to: to } };
  }
  // What a press of "Create lessons" did, in plain words (the database's counts). No money word.
  function generateSummary(r) {
    r = r || {};
    var c = r.created || 0, out = [];
    out.push(c === 0 ? "No new lessons were needed." : c + " new lesson" + (c === 1 ? "" : "s") + " created.");
    if (r.skipped) out.push(r.skipped + " " + (r.skipped === 1 ? "was" : "were") + " already there.");
    if (r.holidays) out.push(r.holidays + " holiday day" + (r.holidays === 1 ? " was" : "s were") + " skipped.");
    if (r.too_soon) out.push(r.too_soon + " " + (r.too_soon === 1 ? "starts" : "start") + " too soon for your centre's notice, or already started, so " + (r.too_soon === 1 ? "was" : "were") + " left out.");
    if (r.ended) out.push(r.ended + " for students whose lessons have ended " + (r.ended === 1 ? "was" : "were") + " left out.");
    if (r.not_assigned) out.push(r.not_assigned + " for students not assigned to you " + (r.not_assigned === 1 ? "was" : "were") + " left out.");
    if (r.awaiting_centre) out.push("Your centre will confirm the details of " + r.awaiting_centre + " of them.");
    return out.join(" ");
  }
  var AWAITING_NOTE = "Your centre will confirm the details of this one.";
  // the students for the pickers: only those the database listed for me, by name; one centre's students when I belong to several
  function studentOptions(rows, orgId) {
    return (rows || []).filter(function (r) { return !orgId || r.org_id === orgId; }).map(function (r) { return { id: r.student_id, org_id: r.org_id, name: r.name, level: r.level || "", subject: r.subject || "", awaiting_centre: !!r.awaiting_centre }; });
  }
  function weekdayOptions() { return WD_LONG.map(function (n, i) { return { value: i, label: n }; }); }

  return { ownErrorText: ownErrorText, addLessonCheck: addLessonCheck, slotCheck: slotCheck, generateEnd: generateEnd, generateCheck: generateCheck, generateSummary: generateSummary,
           studentOptions: studentOptions, weekdayOptions: weekdayOptions, AWAITING_NOTE: AWAITING_NOTE, weekStart: weekStart, weekTitle: weekTitle, scheduleDays: scheduleDays, scheduleChip: scheduleChip, scheduleFacts: scheduleFacts, classText: classText, streamSubject: function (r) { return CS.streamSubject(r); }, editNote: editNote,
           weekdayName: weekdayName, rangeLabel: rangeLabel, slotList: slotList, scheduleErrorText: scheduleErrorText, changeErrorText: changeErrorText, blockText: blockText, endTime: endTime, addDays: addDays, dateLabel: dateLabel, timeLabel: timeLabel, timeRange: timeRange, chip: chip, lockReason: lockReason,
           remarksDue: remarksDue, attendanceOptions: attendanceOptions, parseCharge: parseCharge, needsCharge: needsCharge, adminChargeNote: adminChargeNote, group: group, errorText: errorText, changes: changes };
});
