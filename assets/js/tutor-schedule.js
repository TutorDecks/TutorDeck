// Schedule — a centre tutor's own week and weekly slots (T6). The page calls database functions only and never reads a table: tutor_my_schedule and
// tutor_my_slots to look, and (T6 step 2, only when the centre has switched it on) tutor_postpone_lesson, tutor_revert_lesson and tutor_cancel_lesson to
// move a lesson, put it back, or cancel it in advance; (T6 steps 5-6) tutor_set_link for the online lesson link, tutor_my_requests and tutor_cancel_request, and at a centre that
// asks ("tutors_propose") EVERY one of the calls below returns {requested: true} instead of acting: the screen then says "request sent" and shows it under My requests; (T6 steps 3-4, each only when the centre has switched it on) tutor_my_students, tutor_add_lesson,
// tutor_save_slot, tutor_stop_slot and tutor_generate_lessons to add a one-off lesson, keep my own weekly slots and press "Create lessons". Nothing here returns, shows or sends anything about money: a move keeps the lesson's length, and a
// cancel is "no charge to the family" decided by the database. Every button shown comes from the database's own answer (can_postpone / can_revert /
// can_cancel, can_one_off / can_slots / can_generate, a slot's can_change), so the screen can't offer what the rules refuse. Pure logic lives in assets/js/tutor-core.js (unit-tested).
(function () {
  "use strict";
  var $ = function (id) { return document.getElementById(id); };
  var esc = function (s) { return String(s == null ? "" : s).replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;").replace(/"/g, "&quot;"); };
  var TC = window.TutorCore, TEC = window.TutorEditCore, TCAL = window.TutorCalendar, RC = window.TutorRequestsCore, reqs = [], reqById = {}, today = "", start = "", data = null, byId = {}, manyOrgs = false, editing = "admin_only", opener = null, seq = 0, cur = null, busy = false,
      slotRows = [], slotById = {}, students = null;
  var view = "list", sel = "", HP = 58;     // UX1/UX2: "list" | "cal" (the week) | "month" (remembered per user), the day shown on a phone's calendar, pixels per hour
  var mdata = null, mstart = "", mseq = 0, persW = [], persM = [];   // UX2: the month's lessons, the month shown (its 1st), and the times of the person's OWN solo lessons (week / month) for clash warnings
  function isPhone() { return !!(window.matchMedia && window.matchMedia("(max-width:820px)").matches); }
  var WD1 = ["M", "T", "W", "T", "F", "S", "S"], WD3 = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"];
  function calPhone() { return view === "cal" && isPhone(); }
  // UX2: does this lesson overlap one of the person's OWN (solo) lessons? Only the times of those are ever loaded: no student, no price (loadPersonal).
  function clashes(l) { return TCAL.clashesPersonal(l, persW) || TCAL.clashesPersonal(l, persM); }
  function warnHtml() { return '<span class="tt-warn">\u26a0 ' + esc(TCAL.PERSONAL_CLASH) + '</span>'; }
  async function loadPersonal(from, to) {
    // Only a login that has its own students AND teaches here ("both"), only the date, time and state of its own lessons, never a student or an amount.
    try {
      if (TL.roleMode() !== "both") return [];
      var solo = (TL.orgs() || []).filter(function (o) { return o && o.kind === "solo"; })[0];
      if (!solo || !window.OrgScope) return [];
      var q = window.OrgScope.scope(window.sb.from("lessons").select("lesson_date,start_time,end_time,status"), solo);
      var r = await q.gte("lesson_date", from).lte("lesson_date", to);
      if (r.error) return [];
      return (r.data || []).map(TCAL.personalSlot).filter(Boolean);
    } catch (e) { return []; }
  }
  function orgOf(l) { return ((data && data.orgs) || []).filter(function (o) { return o.org_id === (l && l.org_id); })[0] || ((data && data.orgs) || [])[0] || {}; }
  function hhmm(t) { return String(t || "").slice(0, 5); }
  function proposesFor(o) { return !!(o && o.proposes); }
  function firstOrg() { return ((data && data.orgs) || [])[0] || {}; }
  function sendLabel(base) { return proposesFor(firstOrg()) ? "Send request" : base; }
  var ASK_HINT = '<p class="tt-hint">An admin will look at your request. Nothing changes until they approve it.</p>';
  // the database answered {requested: true}: nothing was changed, a request is waiting
  function wasRequested(r) { return !!(r && r.data && r.data.requested); }

  function chev() { return '<svg class="tt-chev" width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" aria-hidden="true"><path d="m9 18 6-6-6-6"/></svg>'; }

  function row(l) {
    var c = TC.scheduleChip(l), t = TC.timeLabel(l.start_time).split(" ");
    return '<button type="button" class="tt-row" data-id="' + esc(l.lesson_id) + '">' +
      '<span class="tt-time"><b>' + esc(t[0] || "") + '</b><small>' + esc(t[1] || "") + '</small></span>' +
      '<span class="tt-main"><span class="tt-name">' + esc(l.student_name) + '</span><span class="tt-sub">' + esc(TC.scheduleFacts(l, manyOrgs).join(" · ") || "Lesson") + '</span>' + (clashes(l) ? warnHtml() : '') + '</span>' +
      (c ? '<span class="tt-chip ' + c.tone + '">' + esc(c.text) + '</span>' : '') + chev() + '</button>';
  }

  // The title above the list / grid: the week (list, and the desktop grid) or the one day on show (a phone's calendar).
  function renderTitle() {
    if (view === "month") {
      var n = 0; if (mdata) TCAL.monthGrid(mdata, mstart, persM).forEach(function (w) { w.days.forEach(function (d) { if (d.inMonth) n += d.count; }); });
      $("sc-title").innerHTML = esc(TCAL.monthTitle(mstart)) + '<small>' + (mdata ? n + ' lesson' + (n === 1 ? '' : 's') : 'Loading\u2026') + '</small>';
      $("sc-prev").setAttribute("aria-label", "Previous month"); $("sc-next").setAttribute("aria-label", "Next month"); return;
    }
    var end = TC.addDays(start, 6);
    if (calPhone() && sel) { $("sc-title").innerHTML = esc(TC.dateLabel(sel, today)) + '<small>' + esc(TC.weekTitle(start, today) + " · " + TC.rangeLabel(start, end)) + '</small>'; }
    else $("sc-title").innerHTML = esc(TC.weekTitle(start, today)) + '<small>' + esc(TC.rangeLabel(start, end)) + '</small>';
    var step = calPhone() ? "day" : "week";
    $("sc-prev").setAttribute("aria-label", "Previous " + step); $("sc-next").setAttribute("aria-label", "Next " + step);
  }

  function renderWeek() {
    var end = TC.addDays(start, 6), days = TC.scheduleDays(data, start, end), n = 0, html = "";
    (data.lessons || []).forEach(function (l) { if (!l.cancelled) n++; });
    renderTitle();
    $("sc-sum").innerHTML = '<b>' + n + '</b> lesson' + (n === 1 ? "" : "s") + ' this ' + (start === TC.weekStart(today) ? "week" : "page");
    if (!days.length) { $("sc-week").innerHTML = '<div class="card"><div class="tt-empty">No lessons this week.</div></div>'; return; }
    html = '<div class="card tt-list">';
    days.forEach(function (d) {
      html += '<div class="tt-day' + (d.holidays.length ? ' hol' : '') + '">' + esc(TC.dateLabel(d.date, today)) +
              (d.holidays.length ? '<span>' + esc(d.holidays.join(", ")) + ' · holiday</span>' : '') + '</div>';
      d.lessons.forEach(function (l) { html += row(l); });
    });
    $("sc-week").innerHTML = html + '</div>';
  }


  // ---- Calendar view: a week grid (days across, time down); on a phone one day at a time under a Mon-Sun strip. Same chips, same sheet, no money. ----
  function evHtml(b, top, h, narrow) {
    var l = b.l, c = TCAL.chip(l), key = c ? c.key : "upcoming", st = TCAL.state(l), t0 = TCAL.hhmm(b.startMin);
    var warn = clashes(l), label = TC.timeRange(l) + ", " + l.student_name + (TC.classText({ subject: l.subject, stream: l.stream }) ? ", " + TC.classText({ subject: l.subject, stream: l.stream }) : "") + (c ? ", " + c.text : "") + (manyOrgs ? ", " + l.org_name : "") + (warn ? ", " + TCAL.PERSONAL_CLASH : "");
    var w = 100 / b.lanes, sub = TC.classText(l);
    return '<button type="button" class="sc-ev k-' + key + (h < 52 ? " tight" : "") + (narrow ? " narrow" : "") + (warn ? " clash" : "") + '" data-id="' + esc(l.lesson_id) + '" aria-label="' + esc(label) + '" ' +
      'style="top:' + top + 'px;height:' + Math.max(h - 2, 16) + 'px;left:calc(' + (b.lane * w) + '% + 1px);width:calc(' + w + '% - 2px)">' +
      '<span class="e-n"><span class="e-t">' + esc(TC.timeLabel(t0 + ":00").replace(" ", "")) + '</span> ' + esc(l.student_name) + (warn ? '<span class="e-w" title="' + esc(TCAL.PERSONAL_CLASH) + '"> \u26a0</span>' : '') + '</span>' +
      (sub ? '<span class="e-s">' + esc(sub) + '</span>' : '') + (c ? '<span class="e-c">' + (st.key === "attended" ? "✓ " : "") + esc(c.text) + '</span>' : '') + '</button>';
  }
  function colHtml(day, bd, today2, narrow) {
    var evs = TCAL.layoutDay(day.lessons).map(function (b) { return evHtml(b, (b.startMin - bd.start) / 60 * HP, (b.endMin - b.startMin) / 60 * HP, narrow || b.lanes > 2); }).join("");
    return '<div class="sc-col' + (day.date === today2 ? " today" : "") + (day.holidays.length ? " hol" : "") + '" data-date="' + day.date + '">' + evs + '</div>';
  }
  function renderCal() {
    var days = TCAL.week(data, start), all = data.lessons || [], bd = TCAL.bounds(all), hrs = (bd.end - bd.start) / 60, gutter = "", phone = isPhone(), html = "";
    for (var h = 0; h < hrs; h++) gutter += '<div class="sc-hr">' + esc(TC.timeLabel(TCAL.hhmm(bd.start + h * 60) + ":00").replace(":00 ", " ")) + '</div>';
    var style = '--hp:' + HP + 'px;height:' + (hrs * HP) + 'px';
    if (phone) {
      var one = days.filter(function (d) { return d.date === sel; })[0] || days[0];
      html += '<div class="sc-strip" role="group" aria-label="Days of this week">' + days.map(function (d, di) {
        var n = d.lessons.filter(function (l) { return !l.cancelled; }).length, dots = "";
        for (var i = 0; i < Math.min(n, 3); i++) dots += "<i></i>";
        return '<button type="button" class="sc-sd' + (d.date === one.date ? " on" : "") + (d.date === today ? " today" : "") + (d.holidays.length ? " hol" : "") + '" data-day="' + d.date + '" aria-pressed="' + (d.date === one.date) + '" aria-label="' +
          esc(TC.dateLabel(d.date, today) + (n ? ", " + n + " lesson" + (n === 1 ? "" : "s") : "") + (d.holidays.length ? ", holiday" : "")) + '"><span>' + WD1[di] + '</span><b>' + Number(d.date.slice(8)) + '</b><span class="sc-dots">' + dots + '</span></button>';
      }).join("") + '</div>';
      if (one.holidays.length) html += '<div class="sc-holband">' + esc(one.holidays.join(", ")) + ' · holiday</div>';
      // B10-FIX F6: the empty-day line sits ABOVE the hour grid (it used to follow it, down where the round buttons float on a phone)
      if (!one.lessons.length) html += '<div class="sc-none">No lessons on ' + esc(TC.dateLabel(one.date, today)) + '. Swipe or tap another day.</div>';
      html += '<div class="sc-cbody"><div class="sc-hours" style="' + style + '">' + gutter + '</div><div class="sc-cols" style="' + style + '">' + colHtml(one, bd, today) + '</div></div>';
    } else {
      html += '<div class="sc-chead"><div class="sc-gut"></div>' + days.map(function (d, di) {
        return '<div class="sc-dh' + (d.date === today ? " today" : "") + (d.holidays.length ? " hol" : "") + '">' + WD3[di] + '<b>' + Number(d.date.slice(8)) + '</b>' +
          (d.holidays.length ? '<small title="' + esc(d.holidays.join(", ")) + '">' + esc(d.holidays[0]) + '</small>' : '') + '</div>';
      }).join("") + '</div><div class="sc-cbody"><div class="sc-hours" style="' + style + '">' + gutter + '</div><div class="sc-cols" style="' + style + '">' + days.map(function (d) { return colHtml(d, bd, today); }).join("") + '</div></div>';
      if (!all.length) html += '<div class="sc-none">No lessons this week.</div>';
    }
    $("sc-cal").innerHTML = html;
  }
  // ---- Month view (UX2): a month grid of lesson counts. Desktop: up to three chips per day; phone: a number and a count. Tapping a day opens that day. ----
  function monthCell(d, phone) {
    var live = d.lessons.filter(function (l) { return !l.cancelled; }), label = TC.dateLabel(d.date, today) + (d.count ? ", " + d.count + " lesson" + (d.count === 1 ? "" : "s") : ", no lessons") +
      (d.clash ? ", " + d.clash + " clash" + (d.clash === 1 ? "" : "es") + " with a personal lesson" : "") + (d.holidays.length ? ", " + d.holidays.join(", ") + " (holiday)" : "");
    var body = '<span class="sm-n">' + Number(d.date.slice(8)) + '</span>';
    if (phone) {
      body += (d.count ? '<span class="sm-c' + (d.clash ? " clash" : "") + '">' + d.count + '</span>' : '');
    } else {
      body += (d.clash ? '<span class="sm-w" title="' + esc(TCAL.PERSONAL_CLASH) + '">\u26a0</span>' : '') + '<span class="sm-chips">' + live.slice(0, 3).map(function (l) {
        var c = TCAL.chip(l), t = TC.timeLabel(l.start_time).replace(":00", "").replace(" ", "").toLowerCase();
        return '<span class="sm-chip k-' + (c ? c.key : "upcoming") + (TCAL.clashesPersonal(l, persM) ? " clash" : "") + '">' + esc(t) + ' ' + esc(l.student_name) + '</span>';
      }).join("") + (live.length > 3 ? '<span class="sm-more">+' + (live.length - 3) + ' more</span>' : '') + '</span>';
    }
    return '<button type="button" class="sm-day' + (d.inMonth ? "" : " out") + (d.date === today ? " today" : "") + (d.holidays.length ? " hol" : "") + (d.clash ? " clash" : "") + '" data-day="' + d.date + '" aria-label="' + esc(label) + '">' + body + '</button>';
  }
  function renderMonth() {
    var host = $("sc-month"); if (!mdata) { host.innerHTML = '<div class="sc-none">Loading\u2026</div>'; return; }
    var phone = isPhone(), g = TCAL.monthGrid(mdata, mstart, persM), n = 0;
    g.forEach(function (w) { w.days.forEach(function (d) { if (d.inMonth) n += d.count; }); });
    $("sc-sum").innerHTML = '<b>' + n + '</b> lesson' + (n === 1 ? "" : "s") + ' in ' + esc(TCAL.monthTitle(mstart).split(" ")[0]);
    host.innerHTML = '<div class="sm-head" aria-hidden="true">' + WD3.map(function (w) { return '<span>' + (phone ? w.charAt(0) : w) + '</span>'; }).join("") + '</div>' +
      g.map(function (w) { return '<div class="sm-week">' + w.days.map(function (d) { return monthCell(d, phone); }).join("") + '</div>'; }).join("") +
      (n ? "" : '<div class="sc-none">No lessons this month.</div>');
    renderTitle();
  }
  async function loadMonth() {
    var mine = ++mseq, rg = TCAL.monthRange(mstart);
    var both = await Promise.all([window.sb.rpc("tutor_my_schedule", { p_from: rg.from, p_to: rg.to }), loadPersonal(rg.from, rg.to)]);
    if (mine !== mseq) return;
    var r = both[0]; if (r.error) { mdata = null; return fail(r.error); }
    mdata = r.data || { lessons: [], holidays: [], orgs: [] }; persM = both[1];
    (mdata.lessons || []).forEach(function (l) { byId[l.lesson_id] = l; });
    if (view === "month") renderMonth();
  }
  function openDay(date) {       // a tap on a day of the month: that day, in the calendar (a phone shows that one day, a desktop that week)
    sel = date; start = TC.weekStart(date); view = "cal"; try { TL.store.set("tutor_sched_view", "cal"); } catch (e) {}
    applyView(); go(start);
  }
  function applyView() {
    var cal = view === "cal", month = view === "month";
    [["list", "sc-v-list"], ["cal", "sc-v-cal"], ["month", "sc-v-month"]].forEach(function (x) { var on = view === x[0]; $(x[1]).classList.toggle("on", on); $(x[1]).setAttribute("aria-pressed", String(on)); });
    $("sc-week").hidden = view !== "list"; $("sc-cal").hidden = !cal; $("sc-month").hidden = !month;
    if (month) { if (!mstart) mstart = TCAL.monthStart(sel || today); if (!mdata || mdata.from !== TCAL.monthRange(mstart).from) { mdata = null; renderMonth(); renderTitle(); loadMonth(); } else renderMonth(); return; }
    if (data) { if (cal) { sel = TCAL.pickDay(start, today, sel); renderCal(); } renderTitle(); }
  }
  function setView(v) { view = v; try { TL.store.set("tutor_sched_view", v); } catch (e) {} applyView(); }
  // Prev / next: a week at a time, or (a phone's calendar) a day at a time, moving into the next week when it has to.
  function step(n) {
    if (view === "month") { mstart = TCAL.addMonths(mstart, n); mdata = null; applyView(); return; }
    if (!calPhone()) { go(TC.addDays(start, 7 * n)); return; }
    sel = TC.addDays(sel || start, n);
    var ws = TC.weekStart(sel);
    if (ws !== start) go(ws); else { renderCal(); renderTitle(); }
  }

  function renderSlots(rows) {
    slotRows = rows || []; slotById = {};
    var list = TC.slotList(rows);
    if (!list.length) { $("sc-slots").innerHTML = '<div class="card"><div class="tt-empty">You have no weekly slots yet. ' + (anyOrg("can_slots") ? 'Tap "Add a weekly slot" to make one.' : 'When your centre gives you a regular class, it will appear here.') + '</div></div>'; return; }
    $("sc-slots").innerHTML = '<div class="card tt-list sc-slot">' + list.map(function (s) {
      slotById[s.slot_id] = s;
      var names = s.students.map(function (x) { return x.name + (x.level ? " (" + x.level + ")" : ""); }).join(", ");
      var t = TC.timeLabel(s.start_time).split(" ");
      var inner = '<span class="sc-wd">' + esc(TC.weekdayName(s.weekday).slice(0, 3)) + '</span>' +
        '<span class="tt-time"><b>' + esc(t[0] || "") + '</b><small>' + esc(t[1] || "") + '</small></span>' +
        '<span class="tt-main"><span class="tt-name">' + esc(names) + '</span><span class="tt-sub">' + esc([TC.timeRange(s), TC.streamSubject(s), s.is_group ? "Group class" : null, manyOrgs ? s.org_name : null, TEC.slotRange(s, today)].filter(Boolean).join(" · ")) + '</span></span>' +
        (s.pending_request ? '<span class="tt-chip warn">Waiting for approval</span>' : s.awaiting_centre ? '<span class="tt-chip muted">To confirm</span>' : '');
      return s.can_change ? '<button type="button" class="sc-tap" data-slot="' + esc(s.slot_id) + '">' + inner + chev() + '</button>' : '<div class="sc-row">' + inner + '</div>';
    }).join("") + '</div>';
  }
  function anyOrg(flag) { return ((data && data.orgs) || []).some(function (o) { return o[flag]; }); }
  // the three buttons the centre has switched on (each is the database's own answer)
  function renderActions() {
    var one = anyOrg("can_one_off"), sl = anyOrg("can_slots"), gen = anyOrg("can_generate");
    $("sc-add").hidden = !one; $("sc-add-slot").hidden = !sl; $("sc-generate").hidden = !gen; $("sc-slot-acts").hidden = !(sl || gen);
  }

  function note() { var n = $("sc-note"); n.textContent = TC.editNote(editing, ((data && data.orgs) || [])[0]); n.hidden = false; }

  function openSheet(l, trigger) {
    if (trigger) opener = trigger;
    cur = l;
    $("ts-title").textContent = l.student_name;
    $("ts-sub").textContent = TC.dateLabel(l.lesson_date, today) + " · " + TC.timeRange(l);
    var c = TC.scheduleChip(l), url = /^https:\/\/\S+$/.test(l.online_link || "") ? l.online_link : null, o = orgOf(l), P = proposesFor(o), wait = l.pending_request, wr = wait && reqById[wait.request_id];
    var lessonOpen = !l.cancelled && !wait && l.lesson_date >= today;
    var acts = wait ? "" : (l.can_postpone ? '<button type="button" class="tt-opt" data-act="move">' + (P ? "Ask to move" : "Move") + '</button>' : '') +
               (l.can_revert ? '<button type="button" class="tt-opt" data-act="revert">' + (P ? "Ask to put back to usual time" : "Put back to usual time") + '</button>' : '') +
               (l.can_cancel ? '<button type="button" class="tt-opt danger" data-act="cancel">' + (P ? "Ask to cancel lesson" : "Cancel lesson") + '</button>' : '') +
               (lessonOpen && o.can_link ? '<button type="button" class="tt-opt" data-do="link-lesson">' + (P ? "Ask to set the link of this lesson" : "Set the link of this lesson") + '</button>' +
                 '<button type="button" class="tt-opt" data-do="link-student">' + (P ? "Ask to set " : "Set ") + esc(l.student_name) + '\'s usual link</button>' : '');
    var why = !acts && !wait && o.can_edit && l.change_block ? TC.blockText(l.change_block, o) : "";
    $("ts-body").innerHTML = '<div class="tt-facts">' +
      (TC.classText(l) ? '<div><span>Class</span><span>' + esc(TC.classText(l)) + '</span></div>' : '') +
      '<div><span>Length</span><span>' + esc(l.minutes) + ' minutes</span></div>' +
      (manyOrgs ? '<div><span>Centre</span><span>' + esc(l.org_name) + '</span></div>' : '') +
      TEC.contactRow(l, esc) +
      (url ? '<div><span>Online link</span><span><a href="' + esc(url) + '" target="_blank" rel="noopener noreferrer">Join the lesson</a></span></div>' : '') +
      (wait ? '<div><span>Your request</span><span>' + esc(wr ? RC.ask(wr) : "Waiting for an admin") + '</span></div>' : '') +
      (c ? '<div><span>Status</span><span>' + esc(c.text) + '</span></div>' : '') +
      (clashes(l) ? '<div class="tt-clash"><span>Clash</span><span class="tt-warn">\u26a0 ' + esc(TCAL.PERSONAL_CLASH) + '</span></div>' : '') +
      (l.trial ? '<div><span>Trial</span><span>This is a trial lesson</span></div>' : '') +
      (l.covering ? '<div><span>Covering</span><span>You are covering this lesson for another tutor</span></div>' : '') +
      (l.postponed ? '<div><span>Moved</span><span>This lesson was moved from its usual day</span></div>' : '') +
      (l.holiday ? '<div><span>Holiday</span><span>' + esc(l.holiday) + '</span></div>' : '') +
      (l.awaiting_centre ? '<div><span>To confirm</span><span>' + esc(TC.AWAITING_NOTE) + '</span></div>' : '') +
      '</div>' +
      (wait ? '<p class="tt-hint">Your request is waiting for an admin. You can change this lesson again once they have answered, or take your request back.</p>' +
              '<div class="msg err" id="ts-msg" role="alert" aria-live="assertive"></div><button type="button" class="btn" id="ts-do" data-do="req-cancel" data-req="' + esc(wait.request_id) + '" style="width:100%;min-height:46px">Take my request back</button>' :
      acts ? (l.class_size > 1 ? '<p class="tt-hint">This lesson is part of a class of ' + esc(l.class_size) + '. A change here changes the whole class.</p>' : '') +
              '<div class="tt-opts" id="ts-actions">' + acts + '</div><p class="tt-note">' + esc(TC.editNote(editing, o)) + '</p>'
            : '<p class="tt-note">' + esc(why || TC.editNote(editing, o)) + '</p>');
    $("tt-sheet").classList.add("on"); document.body.classList.add("sheet-lock");
    setTimeout(function () { try { $("ts-close").focus({ preventScroll: true }); } catch (e) {} }, 60);
  }

  // The form for one change. The reason is required (the centre keeps it); a move keeps the lesson's length, so only the day and start are asked.
  var FORM = {
    move:   { title: "Move this lesson", go: "Move lesson", cls: "btn-primary" },
    revert: { title: "Put this lesson back to its usual time", go: "Put back", cls: "btn-primary" },
    cancel: { title: "Cancel this lesson", go: "Cancel lesson", cls: "btn-danger" }
  };
  function showForm(act) {
    var l = cur, f = FORM[act], P = proposesFor(orgOf(l)), html = '<p class="tt-ro"><small>' + esc(P ? f.title.replace(/^(\w)/, function (c) { return "Ask to " + c.toLowerCase(); }) : f.title) + '</small>' + esc(l.student_name) + ' · ' + esc(TC.dateLabel(l.lesson_date, today)) + ' · ' + esc(TC.timeRange(l)) + '</p>';
    if (act === "move") {
      html += '<label class="tt-lbl" for="ts-date">New day</label><input class="tt-in" type="date" id="ts-date" min="' + esc(today) + '" value="' + esc(l.lesson_date) + '">' +
              '<label class="tt-lbl" for="ts-start" style="margin-top:12px">New start time</label><input class="tt-in" type="time" id="ts-start" value="' + esc(hhmm(l.start_time)) + '">' +
              '<p class="tt-hint" id="ts-end"></p>';
    } else if (act === "revert") {
      html += '<p class="tt-hint">It goes back to the day and time it normally has. Your centre is told.</p>';
    } else {
      html += '<p class="tt-hint">The family is not charged for a lesson you cancel in advance. Your centre is told and decides what happens next.</p>';
    }
    html += '<label class="tt-lbl" for="ts-reason">Why? (your centre sees this)</label><textarea class="tt-ta" id="ts-reason" maxlength="300" rows="3"></textarea>' +
            (l.class_size > 1 ? '<p class="tt-hint">This changes the whole class of ' + esc(l.class_size) + '.</p>' : '') + (P ? ASK_HINT : '') +
            '<div class="msg err" id="ts-msg" role="alert" aria-live="assertive"></div>' +
            '<button class="btn ' + f.cls + '" id="ts-go" type="button" data-act="' + act + '" style="width:100%;min-height:46px;margin-bottom:8px">' + esc(P ? "Send request" : f.go) + '</button>' +
            '<button class="btn" id="ts-back" type="button" style="width:100%;min-height:46px">Back</button>';
    $("ts-body").innerHTML = html;
    if (act === "move") { endHint(); $("ts-date").addEventListener("input", endHint); $("ts-start").addEventListener("input", endHint); }
    setTimeout(function () { var first = act === "move" ? $("ts-date") : $("ts-reason"); try { first.focus({ preventScroll: true }); } catch (e) {} }, 30);
  }
  function endHint() {
    var h = $("ts-end"); if (!h) return;
    var e = TC.endTime($("ts-start").value, cur.minutes);
    h.textContent = e ? "It stays " + cur.minutes + " minutes: it will end at " + TC.timeLabel(e + ":00") + "." : "That start time would run past midnight.";
  }
  async function submit(act) {
    if (busy) return;                                           // one press, one request
    var msg = $("ts-msg"), reason = ($("ts-reason").value || "").trim(), r, args = { p_lesson: cur.lesson_id, p_reason: reason }, fn;
    msg.textContent = "";
    if (reason.length < 3) { msg.textContent = TC.changeErrorText({ message: "REASON_REQUIRED" }); $("ts-reason").focus(); return; }
    if (act === "move") {
      args.p_date = $("ts-date").value; args.p_start = $("ts-start").value;
      if (!args.p_date || !args.p_start) { msg.textContent = TC.changeErrorText({ message: "BAD_DATE" }); return; }
      if (args.p_date < today) { msg.textContent = TC.changeErrorText({ message: "BAD_DATE" }); return; }
      if (!TC.endTime(args.p_start, cur.minutes)) { msg.textContent = TC.changeErrorText({ message: "BAD_TIME" }); return; }
      fn = "tutor_postpone_lesson";
    } else fn = act === "revert" ? "tutor_revert_lesson" : "tutor_cancel_lesson";
    busy = true; $("ts-go").disabled = true; $("ts-back").disabled = true;
    try { r = await window.sb.rpc(fn, args); } catch (e) { r = { error: e }; }
    busy = false;
    if (r.error) {
      msg.textContent = TC.changeErrorText(r.error);
      var g = $("ts-go"), b = $("ts-back"); if (g) g.disabled = false; if (b) b.disabled = false;
      loadWeek();                                               // the lesson may have changed under us: refresh the buttons behind this sheet
      return;
    }
    if (wasRequested(r)) { closeSheet(); TL.toast(RC.sentText(r.data)); loadWeek(); loadReqs(); return; }
    var d = r.data || {}, said = act === "cancel" ? "Lesson cancelled. The family isn't charged, and your centre has been told."
      : (act === "revert" ? "Put back to " : "Moved to ") + TC.dateLabel(d.lesson_date, today) + ", " + TC.timeLabel(d.start_time) + ".";
    closeSheet(); TL.toast(said); loadWeek();
  }
  function closeSheet() {
    $("tt-sheet").classList.remove("on"); document.body.classList.remove("sheet-lock");
    if (opener && document.body.contains(opener)) { try { opener.focus({ preventScroll: true }); } catch (e) {} }
  }

  function fail(err) {
    $("sc-sum").textContent = ""; $("sc-title").textContent = "";
    $("sc-week").innerHTML = '<div class="card"><div class="tt-empty">' + esc(TC.scheduleErrorText(err)) + '</div></div>';
    $("sc-week").hidden = false; $("sc-cal").hidden = true; $("sc-seg").hidden = true;
    $("sc-slots").innerHTML = ""; $("sc-note").hidden = true; $("sc-slots").previousElementSibling.hidden = true;
    ["sc-prev", "sc-next", "sc-today"].forEach(function (i) { $(i).disabled = true; });
  }

  async function loadWeek() {
    var mine = ++seq;
    var got = await Promise.all([window.sb.rpc("tutor_my_schedule", { p_from: start, p_to: TC.addDays(start, 6) }), loadPersonal(start, TC.addDays(start, 6))]);
    var r = got[0];
    if (mine !== seq) return;                                   // a newer week was asked for meanwhile
    if (r.error) return fail(r.error);
    persW = got[1];
    data = r.data || { lessons: [], holidays: [], orgs: [] }; byId = {};
    var orgs = {}; (data.lessons || []).forEach(function (l) { byId[l.lesson_id] = l; orgs[l.org_id] = 1; });
    manyOrgs = (data.orgs || []).length > 1;
    editing = (data.orgs && data.orgs[0] && data.orgs[0].timetable_editing) || "admin_only";
    sel = TCAL.pickDay(start, today, sel);
    renderWeek(); if (view === "cal") renderCal(); if (view === "month" && mdata) renderMonth(); note(); renderActions();
  }
  async function loadSlots() {
    var r = await window.sb.rpc("tutor_my_slots");
    if (r.error) { $("sc-slots").innerHTML = '<div class="card"><div class="tt-empty">' + esc(TC.scheduleErrorText(r.error)) + '</div></div>'; return; }
    renderSlots(r.data || []); renderActions();
  }
  function go(newStart) { start = newStart; $("sc-week").setAttribute("aria-busy", "true"); loadWeek().then(function () { $("sc-week").removeAttribute("aria-busy"); }); }


  // ================= T6 steps 3-4: add a lesson, my weekly slots, Create lessons =================
  // Every field here is plain: a student, a day, times, a subject, a note. There is no field for money anywhere; the database copies the student's usual details
  // (or the centre confirms them) and the answer only says "your centre will confirm the details" when that is so.
  function sheetOpen(title, sub, html, trigger) {
    if (trigger) opener = trigger;
    $("ts-title").textContent = title; $("ts-sub").textContent = sub || ""; $("ts-body").innerHTML = html;
    $("tt-sheet").classList.add("on"); document.body.classList.add("sheet-lock");
  }
  async function loadStudents() {
    if (students) return students;
    var r = await window.sb.rpc("tutor_my_students");
    if (r.error) throw r.error;
    students = r.data || []; return students;
  }
  function orgIds(flag) { return ((data && data.orgs) || []).filter(function (o) { return o[flag]; }).map(function (o) { return o.org_id; }); }
  function picker(id, flag, chosen) {
    var ids = orgIds(flag), list = TC.studentOptions(students).filter(function (x) { return ids.indexOf(x.org_id) >= 0; });
    var orgName = {}; ((data && data.orgs) || []).forEach(function (o) { orgName[o.org_id] = o.name; });
    if (!list.length) return null;
    return '<select class="tt-in" id="' + id + '">' + (list.length > 1 && !chosen ? '<option value="">Choose a student…</option>' : '') + list.map(function (x) {
      return '<option value="' + esc(x.id) + '" data-org="' + esc(x.org_id) + '" data-subject="' + esc(x.subject) + '" data-await="' + (x.awaiting_centre ? "1" : "") + '"' + (chosen === x.id ? " selected" : "") + '>' +
        esc(x.name + (x.level ? " (" + x.level + ")" : "") + (manyOrgs ? " · " + (orgName[x.org_id] || "") : "")) + '</option>';
    }).join("") + '</select>';
  }
  var NO_STUDENTS = '<p class="tt-hint">No students are assigned to you yet, so there is nobody to add. Ask an admin to assign your students.</p><button class="btn" type="button" data-do="close" style="width:100%;min-height:46px">Close</button>';
  function formButtons(go, label, extra) {
    return '<div class="msg err" id="ts-msg" role="alert" aria-live="assertive"></div>' +
      '<button class="btn btn-primary" id="ts-do" type="button" data-do="' + go + '" style="width:100%;min-height:46px;margin-bottom:8px">' + esc(label) + '</button>' + (extra || "") +
      '<button class="btn" type="button" data-do="close" style="width:100%;min-height:46px">Cancel</button>';
  }
  function timeFields(idA, idB, a, b) {
    return '<div class="tt-row2 tt-gap"><div><label class="tt-lbl" for="' + idA + '">Starts</label><input class="tt-in" type="time" id="' + idA + '" value="' + esc(hhmm(a)) + '"></div>' +
           '<div><label class="tt-lbl" for="' + idB + '">Ends</label><input class="tt-in" type="time" id="' + idB + '" value="' + esc(hhmm(b)) + '"></div></div>';
  }
  function autoEnd(startId, endId) {
    var st = $(startId), en = $(endId);
    st.addEventListener("input", function () { var e = TC.endTime(st.value, 60); if (e && (!en.value || en.value <= st.value)) en.value = e; });
  }
  async function showAdd(trigger) {
    sheetOpen("Add a lesson", "One lesson, for one of your students", '<p class="tt-hint">Loading your students…</p>', trigger);
    try { await loadStudents(); } catch (e) { $("ts-body").innerHTML = '<div class="msg err" role="alert">' + esc(TC.ownErrorText(e)) + '</div>'; return; }
    var sel = picker("ad-stu", "can_one_off");
    if (!sel) { $("ts-body").innerHTML = NO_STUDENTS; return; }
    $("ts-body").innerHTML = '<label class="tt-lbl" for="ad-stu">Student</label>' + sel +
      '<div class="tt-gap"><label class="tt-lbl" for="ad-date">Day</label><input class="tt-in" type="date" id="ad-date" min="' + esc(today) + '" value="' + esc(TC.addDays(today, 1)) + '"></div>' +
      timeFields("ad-start", "ad-end", "", "") +
      '<div class="tt-gap"><label class="tt-lbl" for="ad-subj">Subject (optional)</label><input class="tt-in" type="text" id="ad-subj" maxlength="60"></div>' +
      '<div class="tt-gap"><label class="tt-lbl" for="ad-note">Note for your centre (optional)</label><textarea class="tt-ta" id="ad-note" maxlength="300" rows="2" style="margin-bottom:6px"></textarea></div>' +
      '<p class="tt-hint" id="ad-hint"></p>' + (proposesFor(firstOrg()) ? ASK_HINT : '') + formButtons("add-go", sendLabel("Add lesson"));
    function hint() {
      var o = $("ad-stu").selectedOptions[0];
      $("ad-hint").textContent = o && o.value ? (o.getAttribute("data-await") ? TC.AWAITING_NOTE + " " : "") + "It can't be a trial or a group class, and it must start at least " + noticeText() + " from now." : "";
      $("ad-subj").placeholder = (o && o.getAttribute("data-subject")) || "";
    }
    $("ad-stu").addEventListener("change", hint); hint(); autoEnd("ad-start", "ad-end");
    setTimeout(function () { try { $("ad-stu").focus({ preventScroll: true }); } catch (e) {} }, 30);
  }
  function noticeText() {
    var o = ((data && data.orgs) || [])[0] || {}, n = o.min_notice_hours == null ? 24 : o.min_notice_hours;
    return n > 0 ? n + " hour" + (n === 1 ? "" : "s") : "a moment";
  }
  async function doAdd() {
    if (busy) return;
    var msg = $("ts-msg"), c = TC.addLessonCheck({ student: $("ad-stu").value, date: $("ad-date").value, start: $("ad-start").value, end: $("ad-end").value, subject: $("ad-subj").value, note: $("ad-note").value }, today);
    msg.textContent = "";
    if (c.error) { msg.textContent = c.error; return; }
    busy = true; $("ts-do").disabled = true;
    var r; try { r = await window.sb.rpc("tutor_add_lesson", c.args); } catch (e) { r = { error: e }; }
    busy = false;
    if (r.error) { msg.textContent = TC.ownErrorText(r.error); var g = $("ts-do"); if (g) g.disabled = false; return; }
    if (wasRequested(r)) { closeSheet(); students = null; TL.toast(RC.sentText(r.data)); loadWeek(); loadReqs(); return; }
    var d = r.data || {}; closeSheet(); students = null;
    TL.toast("Lesson added for " + TC.dateLabel(d.lesson_date, today) + "." + (d.awaiting_centre ? " " + TC.AWAITING_NOTE : ""));
    go(TC.weekStart(d.lesson_date || today));
  }

  // one weekly slot: add (no id) or change (an id; the student can't change)
  var slotCur = null;
  async function showSlot(slot, trigger) {
    slotCur = slot || null;
    sheetOpen(slot ? "Change this weekly slot" : "Add a weekly slot", slot ? slot.students.map(function (x) { return x.name; }).join(", ") : "Every week, for one of your students", '<p class="tt-hint">Loading…</p>', trigger);
    var who;
    if (slot) who = '<p class="tt-ro"><small>Student</small>' + esc(slot.students.map(function (x) { return x.name + (x.level ? " (" + x.level + ")" : ""); }).join(", ")) + '</p>';
    else {
      try { await loadStudents(); } catch (e) { $("ts-body").innerHTML = '<div class="msg err" role="alert">' + esc(TC.ownErrorText(e)) + '</div>'; return; }
      var sel = picker("sl-stu", "can_slots");
      if (!sel) { $("ts-body").innerHTML = NO_STUDENTS; return; }
      who = '<label class="tt-lbl" for="sl-stu">Student</label>' + sel;
    }
    var wd = TC.weekdayOptions().map(function (o) { return '<option value="' + o.value + '"' + (slot && slot.weekday === o.value ? " selected" : "") + '>' + esc(o.label) + '</option>'; }).join("");
    var rl = slot ? TEC.rules(slot) : null, P = proposesFor(firstOrg());
    var from = slot ? '<div class="tt-gap"><label class="tt-lbl" for="sl-from">Starting from</label><input class="tt-in" type="date" id="sl-from" min="' + esc(today) + '" max="' + esc(TEC.addDays(today, 365)) + '" value="' + esc(TEC.earliest("change", today, rl)) + '"></div>' : "";
    $("ts-body").innerHTML = who + from + '<div class="tt-gap"><label class="tt-lbl" for="sl-wd">Day of the week</label><select class="tt-in" id="sl-wd">' + (slot ? "" : '<option value="">Choose a day…</option>') + wd + '</select></div>' +
      timeFields("sl-start", "sl-end", slot ? slot.start_time : "", slot ? slot.end_time : "") +
      (slot ? '<div class="tt-gap"><label class="tt-lbl" for="sl-why">Reason (optional)</label><input class="tt-in" type="text" id="sl-why" maxlength="300" placeholder="For example: exam week"></div>' :
              '<div class="tt-gap"><label class="tt-lbl" for="sl-subj">Subject (optional)</label><input class="tt-in" type="text" id="sl-subj" maxlength="60" value=""></div>') +
      '<p class="tt-hint" id="sl-note">' + (slot ? esc(TEC.noticeNote("change", today, rl, P)) : "Press Create lessons afterwards to make the lessons for the coming weeks.") + '</p>' +
      (slot ? '<p class="tt-hint">The change starts on that day. Lessons before it, and any lesson already marked, paid or invoiced, stay as they are; the later ones move to the new day and time.</p>' : '') +
      '<div class="msg err" id="ts-msg" role="alert" aria-live="assertive"></div>' +
      (P ? ASK_HINT : '') + '<button class="btn btn-primary" id="ts-do" type="button" data-do="slot-go" style="width:100%;min-height:46px;margin-bottom:8px">' + (slot ? esc(slotGoLabel(slot, TEC.earliest("change", today, rl))) : sendLabel("Add weekly slot")) + '</button>' +
      '<button class="btn" type="button" data-do="close" style="width:100%;min-height:46px;margin-bottom:8px">Cancel</button>' +
      (slot ? '<button class="btn tt-stop" type="button" data-do="slot-stop" style="width:100%;min-height:46px;margin-bottom:8px">Stop this weekly slot</button>' : "");
    if (slot) { var fe = $("sl-from"); fe.addEventListener("input", function () { var b = $("ts-do"); if (b) b.textContent = slotGoLabel(slotCur, fe.value); }); }
    autoEnd("sl-start", "sl-end");
    setTimeout(function () { try { (slot ? $("sl-wd") : $("sl-stu")).focus({ preventScroll: true }); } catch (e) {} }, 30);
  }
  // the button says what will happen: change now, send a request (the centre always asks, or the day is inside the notice)
  function slotGoLabel(slot, from) {
    var rl = TEC.rules(slot), oc = /^\d{4}-\d{2}-\d{2}$/.test(from || "") ? TEC.outcome("change", from, today, rl, proposesFor(firstOrg())) : "now";
    return oc === "request" ? "Send request" : "Save change";
  }
  async function doSlot() {
    if (busy) return;
    var msg = $("ts-msg"), c, fn = "tutor_save_slot";
    if (slotCur) {
      c = TEC.changeCheck({ slot: slotCur.slot_id, cur: { weekday: slotCur.weekday, start: slotCur.start_time, end: slotCur.end_time }, from: $("sl-from").value, weekday: $("sl-wd").value, start: $("sl-start").value, end: $("sl-end").value, reason: $("sl-why").value },
                          today, TEC.rules(slotCur), proposesFor(firstOrg()));
      fn = "tutor_slot_change";
    } else c = TC.slotCheck({ slot: null, student: $("sl-stu") && $("sl-stu").value, weekday: $("sl-wd").value, start: $("sl-start").value, end: $("sl-end").value, subject: $("sl-subj").value });
    msg.textContent = "";
    if (c.error) { msg.textContent = c.error; return; }
    busy = true; $("ts-do").disabled = true;
    var r; try { r = await window.sb.rpc(fn, c.args); } catch (e) { r = { error: e }; }
    busy = false;
    if (r.error) { msg.textContent = TC.ownErrorText(r.error); var g = $("ts-do"); if (g) g.disabled = false; return; }
    if (wasRequested(r)) { closeSheet(); students = null; TL.toast(RC.sentText(r.data)); loadSlots(); loadReqs(); return; }
    var d = r.data || {}; closeSheet(); students = null;
    TL.toast(d.added ? "Weekly slot added." + (d.awaiting_centre ? " " + TC.AWAITING_NOTE : "") : TEC.changeResult(d));
    loadSlots(); loadWeek();
  }
  function showSlotStop() {
    var sl = slotCur, rl = TEC.rules(sl), P = proposesFor(firstOrg());
    $("ts-title").textContent = "Stop this weekly slot?";
    $("ts-body").innerHTML = '<p class="tt-ro"><small>Weekly slot</small>' + esc(sl.students.map(function (x) { return x.name; }).join(", ") + " · " + TC.weekdayName(sl.weekday) + " " + TC.timeRange(sl)) + '</p>' +
      '<div class="tt-gap"><label class="tt-lbl" for="st-from">Stops from</label><input class="tt-in" type="date" id="st-from" min="' + esc(today) + '" max="' + esc(TEC.addDays(today, 365)) + '" value="' + esc(TEC.earliest("stop", today, rl)) + '"></div>' +
      '<div class="tt-gap"><label class="tt-lbl" for="st-why">Reason (optional)</label><input class="tt-in" type="text" id="st-why" maxlength="300"></div>' +
      '<p class="tt-hint">' + esc(TEC.noticeNote("stop", today, rl, P)) + '</p>' +
      '<p class="tt-hint">From that day no lessons are made. Its coming lessons that nobody has marked, paid or invoiced are cancelled, with no charge to the family. Lessons before that day stay. You can add the slot again later.</p>' +
      '<div class="msg err" id="ts-msg" role="alert" aria-live="assertive"></div>' +
      (P ? ASK_HINT : '') +
      '<button class="btn btn-danger" id="ts-do" type="button" data-do="slot-stop-go" style="width:100%;min-height:46px;margin-bottom:8px">' + (P || TEC.isInside("stop", TEC.earliest("stop", today, rl), today, rl) ? "Send request to stop it" : "Stop weekly slot") + '</button>' +
      '<button class="btn" type="button" data-do="slot-back" style="width:100%;min-height:46px">Back</button>';
    var fe = $("st-from"); fe.addEventListener("input", function () { var b = $("ts-do"); if (b && /^\d{4}-\d{2}-\d{2}$/.test(fe.value)) b.textContent = TEC.outcome("stop", fe.value, today, rl, P) === "request" ? "Send request to stop it" : "Stop weekly slot"; });
  }
  async function doSlotStop() {
    if (busy) return;
    var c = TEC.stopCheck({ slot: slotCur.slot_id, from: $("st-from").value, reason: $("st-why").value }, today, TEC.rules(slotCur), proposesFor(firstOrg()));
    if (c.error) { $("ts-msg").textContent = c.error; return; }
    busy = true; $("ts-do").disabled = true;
    var r; try { r = await window.sb.rpc("tutor_slot_stop", c.args); } catch (e) { r = { error: e }; }
    busy = false;
    if (r.error) { $("ts-msg").textContent = TC.ownErrorText(r.error); var g = $("ts-do"); if (g) g.disabled = false; return; }
    if (wasRequested(r)) { closeSheet(); TL.toast(RC.sentText(r.data)); loadSlots(); loadReqs(); return; }
    closeSheet(); TL.toast(TEC.stopResult(r.data)); loadSlots(); loadWeek();
  }

  // Create lessons: today to the chosen last day, for my own slots
  function showGenerate(trigger) {
    var os = ((data && data.orgs) || []).filter(function (o) { return o.can_generate; });
    sheetOpen("Create lessons", "From your weekly slots", (os.length > 1 ? '<label class="tt-lbl" for="gn-org">Centre</label><select class="tt-in" id="gn-org">' + os.map(function (o) { return '<option value="' + esc(o.org_id) + '">' + esc(o.name) + '</option>'; }).join("") + '</select><div class="tt-gap"></div>' : "") +
      '<label class="tt-lbl" for="gn-to">Make lessons up to and including</label><input class="tt-in" type="date" id="gn-to" min="' + esc(today) + '" max="' + esc(TC.addDays(today, 62)) + '" value="' + esc(TC.generateEnd(today)) + '">' +
      '<p class="tt-hint">This makes the lessons of your own weekly slots, from today to that day (62 days at most). Pressing it again never makes the same lesson twice. Holidays and students whose lessons have ended are left out.</p>' +
      (proposesFor(os[0]) ? ASK_HINT : '') + formButtons("gen-go", proposesFor(os[0]) ? "Send request" : "Create lessons"), trigger);
    setTimeout(function () { try { $("gn-to").focus({ preventScroll: true }); } catch (e) {} }, 30);
  }
  async function doGenerate() {
    if (busy) return;
    var os = ((data && data.orgs) || []).filter(function (o) { return o.can_generate; }), org = $("gn-org") ? $("gn-org").value : (os[0] && os[0].org_id), msg = $("ts-msg");
    var c = TC.generateCheck({ org: org, to: $("gn-to").value }, today); msg.textContent = "";
    if (c.error) { msg.textContent = c.error; return; }
    busy = true; $("ts-do").disabled = true;
    var r; try { r = await window.sb.rpc("tutor_generate_lessons", c.args); } catch (e) { r = { error: e }; }
    busy = false;
    if (r.error) { msg.textContent = TC.ownErrorText(r.error); var g = $("ts-do"); if (g) g.disabled = false; return; }
    if (wasRequested(r)) { closeSheet(); TL.toast(RC.sentText(r.data)); loadReqs(); return; }
    $("ts-title").textContent = "Lessons created";
    $("ts-body").innerHTML = '<div class="tt-done">' + esc(TC.generateSummary(r.data)) + '</div><button class="btn btn-primary" type="button" data-do="close" style="width:100%;min-height:46px">Done</button>';
    loadWeek(); loadSlots();
  }
  function openSlotSheet(slot, trigger) {
    if (trigger) opener = trigger;
    var t = TC.timeRange(slot);
    sheetOpen(slot.students.map(function (x) { return x.name; }).join(", "), TC.weekdayName(slot.weekday) + " · " + t,
      '<div class="tt-facts"><div><span>Every</span><span>' + esc(TC.weekdayName(slot.weekday)) + '</span></div><div><span>Time</span><span>' + esc(t) + '</span></div>' +
      (slot.stream ? '<div><span>Stream</span><span>' + esc(slot.stream) + '</span></div>' : '') +
      (slot.subject ? '<div><span>Subject</span><span>' + esc(slot.subject) + '</span></div>' : '') +
      (TEC.slotRange(slot, today) ? '<div><span>Dates</span><span>' + esc(TEC.slotRange(slot, today)) + '</span></div>' : '') +
      (slot.awaiting_centre ? '<div><span>To confirm</span><span>' + esc(TC.AWAITING_NOTE) + '</span></div>' : '') +
      (slot.pending_request ? '<div><span>Your request</span><span>' + esc(reqById[slot.pending_request] ? RC.ask(reqById[slot.pending_request]) : "Waiting for an admin") + '</span></div>' : '') + '</div>' +
      (!slot.pending_request && slot.stopped_from && slot.stopped_from > today ? '<p class="tt-hint">' + esc(TEC.slotNote(slot, today)) + ' To change it again, open the new time.</p>' : '') +
      (slot.pending_request ? '<p class="tt-hint">Your request is waiting for an admin. You can change this slot again once they have answered, or take your request back.</p>' +
          '<div class="msg err" id="ts-msg" role="alert" aria-live="assertive"></div><button type="button" class="btn" id="ts-do" data-do="req-cancel" data-req="' + esc(slot.pending_request) + '" style="width:100%;min-height:46px">Take my request back</button>' :
        slot.stopped_from && slot.stopped_from > today ? '' :
        '<div class="tt-opts"><button type="button" class="tt-opt" data-do="slot-edit">' + (proposesFor(firstOrg()) ? "Ask to change" : "Change") + '</button><button type="button" class="tt-opt danger" data-do="slot-stop">' + (proposesFor(firstOrg()) ? "Ask to stop" : "Stop") + '</button></div>'));
    slotCur = slot;
  }
  // ---- T6 steps 5-6: the online link, and my requests
  var linkScope = "lesson";
  function showLink(scope) {
    var l = cur, P = proposesFor(orgOf(l)); linkScope = scope;
    var now = scope === "lesson" ? (l.lesson_link || "") : (l.student_link || "");
    $("ts-title").textContent = scope === "lesson" ? "Online link for this lesson" : l.student_name + "'s usual online link";
    $("ts-body").innerHTML = '<p class="tt-ro"><small>' + (scope === "lesson" ? "Only this lesson" : "Every lesson of " + esc(l.student_name) + " without a link of its own") + '</small>' +
      esc(l.student_name) + ' · ' + esc(TC.dateLabel(l.lesson_date, today)) + ' · ' + esc(TC.timeRange(l)) + '</p>' +
      '<label class="tt-lbl" for="lk-url">Link</label><input class="tt-in" type="url" inputmode="url" id="lk-url" maxlength="500" placeholder="https://" autocomplete="off" value="' + esc(now) + '">' +
      '<p class="tt-hint">Paste the meeting link. It must start with https://. Leave it empty to remove it' + (scope === "lesson" ? ", and the lesson uses the usual link again" : "") + '.</p>' + (P ? ASK_HINT : '') +
      '<div class="msg err" id="ts-msg" role="alert" aria-live="assertive"></div>' +
      '<button class="btn btn-primary" id="ts-do" type="button" data-do="link-go" style="width:100%;min-height:46px;margin-bottom:8px">' + (P ? "Send request" : "Save link") + '</button>' +
      '<button class="btn" type="button" data-do="link-back" style="width:100%;min-height:46px">Back</button>';
    setTimeout(function () { try { $("lk-url").focus({ preventScroll: true }); } catch (e) {} }, 30);
  }
  async function doLink() {
    if (busy) return;
    var msg = $("ts-msg"), c = RC.linkCheck($("lk-url").value), l = cur; msg.textContent = "";
    if (c.error) { msg.textContent = c.error; return; }
    busy = true; $("ts-do").disabled = true;
    var args = linkScope === "lesson" ? { p_student: null, p_lesson: l.lesson_id, p_link: c.link } : { p_student: l.student_id, p_lesson: null, p_link: c.link }, r;
    try { r = await window.sb.rpc("tutor_set_link", args); } catch (e) { r = { error: e }; }
    busy = false;
    if (r.error) { msg.textContent = TC.ownErrorText(r.error); var g = $("ts-do"); if (g) g.disabled = false; return; }
    closeSheet();
    if (wasRequested(r)) { TL.toast(RC.sentText(r.data)); loadReqs(); loadWeek(); return; }
    TL.toast(r.data && r.data.changed === false ? "That is already the link." : (c.link ? "Link saved." : "Link removed."));
    loadWeek();
  }
  async function loadReqs() {
    var r; try { r = await window.sb.rpc("tutor_my_requests"); } catch (e) { r = { error: e }; }
    if (r.error) { reqs = []; reqById = {}; renderReqs(); return; }
    reqs = (r.data && r.data.rows) || []; reqById = {}; reqs.forEach(function (x) { reqById[x.request_id] = x; });
    renderReqs();
  }
  function renderReqs() {
    var any = ((data && data.orgs) || []).some(function (o) { return o.proposes; }), h = $("sc-reqs-h"), box = $("sc-reqs");
    h.hidden = !(any || reqs.length);
    if (!reqs.length) { box.innerHTML = any ? '<div class="card"><div class="tt-empty">You have not asked for anything yet. Tap a lesson to ask for a change.</div></div>' : ""; return; }
    box.innerHTML = '<div class="card tt-list sc-slot">' + reqs.map(function (r) {
      var st = RC.status(r, false);
      return '<button type="button" class="sc-tap" data-req="' + esc(r.request_id) + '"><span class="tt-main"><span class="tt-name">' + esc(RC.headline(r, false)) + '</span><span class="tt-sub">' +
        esc(RC.ask(r) + (r.status === "pending" ? " · " + RC.expires(r, today) : "")) + '</span>' + (RC.listNote(r) ? '<span class="tt-sub tt-why">' + esc(RC.listNote(r)) + '</span>' : '') + '</span><span class="tt-chip ' + esc(st.tone) + '">' + esc(st.text) + '</span>' + chev() + '</button>';
    }).join("") + '</div>';
  }
  function openReqSheet(r, trigger) {
    if (trigger) opener = trigger;
    var st = RC.status(r, false), nowTxt = RC.now(r), out = RC.outcome(r);
    sheetOpen(RC.headline(r, false), st.text, '<div class="tt-facts"><div><span>You asked</span><span>' + esc(RC.ask(r)) + '</span></div>' +
      (nowTxt ? '<div><span>Now</span><span>' + esc(nowTxt.replace(/^Now /, "")) + '</span></div>' : '') +
      (manyOrgs ? '<div><span>Centre</span><span>' + esc(r.org_name) + '</span></div>' : '') +
      (r.reason ? '<div><span>Your reason</span><span>' + esc(r.reason) + '</span></div>' : '') +
      '<div><span>When</span><span>' + esc(RC.asked(r, today) + (r.status === "pending" ? " · " + RC.expires(r, today) : "")) + '</span></div></div>' +
      (out ? '<p class="tt-note">' + esc(out) + '</p>' : '') +
      '<div class="msg err" id="ts-msg" role="alert" aria-live="assertive"></div>' +
      (r.status === "pending" ? '<button type="button" class="btn" id="ts-do" data-do="req-cancel" data-req="' + esc(r.request_id) + '" style="width:100%;min-height:46px;margin-bottom:8px">Take my request back</button>' : '') +
      '<button type="button" class="btn" data-do="close" style="width:100%;min-height:46px">Close</button>');
  }
  async function doReqCancel(id) {
    if (busy || !id) return;
    busy = true; var b = $("ts-do"); if (b) b.disabled = true;
    var r; try { r = await window.sb.rpc("tutor_cancel_request", { p_request: id }); } catch (e) { r = { error: e }; }
    busy = false;
    if (r.error) { var m = $("ts-msg"); if (m) m.textContent = TC.changeErrorText(r.error); if (b) b.disabled = false; loadReqs(); loadWeek(); loadSlots(); return; }
    closeSheet(); TL.toast("Request taken back. Nothing was changed."); loadReqs(); loadWeek(); loadSlots();
  }
  function doAction(a, el) {
    if (a === "req-cancel") return doReqCancel(el && el.getAttribute("data-req"));
    if (a === "link-lesson") return showLink("lesson");
    if (a === "link-student") return showLink("student");
    if (a === "link-back") return openSheet(cur);
    if (a === "link-go") return doLink();
    if (a === "close") return closeSheet();
    if (a === "add-go") return doAdd();
    if (a === "slot-go") return doSlot();
    if (a === "slot-edit") return showSlot(slotCur);
    if (a === "slot-back") return showSlot(slotCur);
    if (a === "slot-stop") return showSlotStop();
    if (a === "slot-stop-go") return doSlotStop();
    if (a === "gen-go") return doGenerate();
  }

  function init() {
    today = TL.todayISO(); start = TC.weekStart(today); sel = today;
    try { var sv = TL.store.get("tutor_sched_view"); view = sv === "cal" || sv === "month" ? sv : "list"; } catch (e) {}
    var asked = (/[?&]d=(\d{4}-\d{2}-\d{2})(?:&|$)/.exec(location.search) || [])[1];      // /tutor-schedule?d=2026-11-24 opens the week of that day (the solo calendar links here)
    if (asked) { start = TC.weekStart(asked); sel = asked; }
    $("sc-prev").addEventListener("click", function () { step(-1); });
    $("sc-next").addEventListener("click", function () { step(1); });
    $("sc-today").addEventListener("click", function () { if (view === "month") { mstart = TCAL.monthStart(today); sel = today; mdata = null; applyView(); return; } sel = today; if (TC.weekStart(today) !== start) go(TC.weekStart(today)); else { if (view === "cal") renderCal(); renderTitle(); } });
    $("sc-v-list").addEventListener("click", function () { setView("list"); });
    $("sc-v-cal").addEventListener("click", function () { setView("cal"); });
    $("sc-v-month").addEventListener("click", function () { mstart = TCAL.monthStart(sel || today); setView("month"); });
    $("sc-month").addEventListener("click", function (e) { var d = e.target.closest(".sm-day"); if (d) openDay(d.getAttribute("data-day")); });
    window.addEventListener("resize", function () { if (data && view === "cal") { renderCal(); renderTitle(); } if (view === "month" && mdata) renderMonth(); });
    $("sc-week").addEventListener("click", function (e) { var b = e.target.closest(".tt-row"); if (b && byId[b.getAttribute("data-id")]) openSheet(byId[b.getAttribute("data-id")], b); });
    $("sc-add").addEventListener("click", function () { showAdd(this); });
    $("sc-add-slot").addEventListener("click", function () { showSlot(null, this); });
    $("sc-generate").addEventListener("click", function () { showGenerate(this); });
    $("sc-reqs").addEventListener("click", function (e) { var b = e.target.closest("[data-req]"); if (b && reqById[b.getAttribute("data-req")]) openReqSheet(reqById[b.getAttribute("data-req")], b); });
    $("sc-slots").addEventListener("click", function (e) { var b = e.target.closest(".sc-tap"); if (b && slotById[b.getAttribute("data-slot")]) openSlotSheet(slotById[b.getAttribute("data-slot")], b); });
    $("sc-cal").addEventListener("click", function (e) {
      var d = e.target.closest(".sc-sd"); if (d) { sel = d.getAttribute("data-day"); renderCal(); renderTitle(); return; }
      var b = e.target.closest(".sc-ev"); if (b && byId[b.getAttribute("data-id")]) openSheet(byId[b.getAttribute("data-id")], b);
    });
    (function () {                                                    // phone: swipe the day sideways (the grid scrolls only up and down)
      var x0 = null, y0 = null, host = $("sc-cal");
      host.addEventListener("touchstart", function (e) { if (e.touches.length > 1 || !calPhone() || e.target.closest(".sc-strip")) { x0 = null; return; } x0 = e.touches[0].clientX; y0 = e.touches[0].clientY; }, { passive: true });
      host.addEventListener("touchend", function (e) {
        if (x0 === null) return; var t = e.changedTouches[0], dx = t.clientX - x0, dy = t.clientY - y0; x0 = null;
        if (Math.abs(dx) > 60 && Math.abs(dx) > Math.abs(dy) * 1.5) step(dx < 0 ? 1 : -1);
      }, { passive: true });
    })();
    $("ts-close").addEventListener("click", closeSheet);
    $("ts-body").addEventListener("click", function (e) {
      var dd = e.target.closest("[data-do]"); if (dd) { doAction(dd.getAttribute("data-do"), dd); return; }
      var a = e.target.closest("[data-act]"), back = e.target.closest("#ts-back");
      if (back) { if (!busy) openSheet(cur); return; }
      if (!a) return;
      if (a.id === "ts-go") submit(a.getAttribute("data-act")); else showForm(a.getAttribute("data-act"));
    });
    $("tt-sheet").addEventListener("click", function (e) { if (e.target === $("tt-sheet")) closeSheet(); });
    document.addEventListener("keydown", function (e) { if (e.key === "Escape" && $("tt-sheet").classList.contains("on")) closeSheet(); });
    applyView();
    loadWeek().then(function () { if (data) { loadSlots(); loadReqs(); } });
    try { TL.detectRole(); } catch (e) {}
  }
  TL.requireAuth("tutor-schedule", init);
})();
