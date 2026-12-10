// Centre home for owners and staff (T3 step 1). One database call, staff_home(org), returns COUNTS ONLY (no money, no names);
// which sections come back is decided by the person's permissions in the database, this page only draws what it got.
// Students, Attendance and Timetable are their own pages now (centre-students, centre-attendance, centre-timetable); an old ?tab= link goes there.
//   centre?id=<centre>               Home
(function () {
  "use strict";
  var $ = function (id) { return document.getElementById(id); };
  function esc(s) { return String(s == null ? "" : s).replace(/[&<>"']/g, function (c) { return { "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]; }); }
  function missing(err) { return err && (err.code === "42883" || err.code === "PGRST202" || /does not exist|Could not find/i.test(err.message || "")); }
  function card(inner) { $("ch").innerHTML = '<div class="card panel ch-empty">' + inner + '</div>'; }

  // What each coming tab will be (plain words, from the T3 plan). `need` = the staff_home section a person needs to see the tab at all.
  var SOON = {
    attendance: { title: "Attendance", need: "timetable", lead: "Mark today’s lessons, and correct a mark when something was wrong.",
                  items: ["See which lessons still need a mark", "Mark attended or absent, with remarks", "Correct a mark, with a reason that is kept on record"] }
  };

  function tile(n, label, todo, href) {
    if (n == null) return "";                                        // not allowed to see this one: leave it out, don't show a 0
    var inner = '<span class="n">' + n + '</span><span class="l">' + esc(label) + '</span>', cls = 'card ch-tile' + (todo ? " todo" : "") + (todo && n === 0 ? " zero" : "");
    return href ? '<a class="' + cls + ' ch-link" href="' + esc(href) + '">' + inner + '</a>' : '<div class="' + cls + '">' + inner + '</div>';
  }
  function plural(n, one, many) { return n === 1 ? one : many; }

  // T6 step 2: lessons a tutor moved, put back or cancelled in the last 7 days (staff_tutor_changes; needs manage_timetable). No money in it.
  function changesBlock(ch, h) {
    var tcc = window.TutorChangesCore, rows = (ch && ch.rows) || [];
    if (!tcc || !rows.length) return "";
    return '<div class="ch-h">Tutor changes</div><div class="card ch-list" id="ch-changes">' + rows.slice(0, 50).map(function (r) {
      var href = "centre-timetable?id=" + encodeURIComponent(h.org_id) + (r.kind === "slot" || r.kind === "run" || !r.lesson_date ? "&view=next14" : "&date=" + encodeURIComponent(r.lesson_date) + "&view=day");
      var cc = tcc.confirmChip(r);
      return '<a class="ch-chg" href="' + esc(href) + '"><span class="ch-chg-main"><span class="ch-chg-t">' + esc(tcc.headline(r)) + '</span><span class="ch-chg-d">' + esc(tcc.detail(r)) +
        (r.reason ? ' · “' + esc(r.reason) + '”' : '') + '</span></span><span class="ch-chg-r">' +
        (cc ? '<span class="ch-chip">' + esc(cc.text) + '</span>' : '') + (r.tell_family && r.kind !== "run" ? '<span class="ch-chip">Tell the family</span>' : '') + '<span class="ch-ago">' + esc(tcc.ago(r, ch.today)) + '</span></span></a>';
    }).join("") + '</div><p class="ch-note">' + esc(tcc.homeNote(ch.tell_family)) + '</p>';
  }

  // T6 step 6: what tutors ask for at a centre where "tutors ask, an admin approves". staff_schedule_requests(org) (needs manage_timetable) carries no money.
  var RC = window.TutorRequestsCore, orgId = null, busyReq = false, st = { h: null, changes: null, rq: null };
  function reqCard(r, today, canDecide) {
    var st = RC.status(r, true), nowTxt = RC.now(r), pending = r.status === "pending";
    return '<div class="card ch-req" data-req="' + esc(r.request_id) + '"><div class="ch-req-top"><span class="ch-req-t">' + esc(RC.headline(r, true)) + '</span><span class="ch-chip ' + (pending ? "" : "quiet") + '">' + esc(st.text) + '</span></div>' +
      (nowTxt ? '<div class="ch-req-d">' + esc(nowTxt) + '</div>' : '') + '<div class="ch-req-d">' + esc(RC.ask(r)) + '</div>' +   // B14-FIX: "Now every Friday 4:00 pm" first, then what is asked
      (r.reason ? '<div class="ch-req-d">“' + esc(r.reason) + '”</div>' : '') +
      '<div class="ch-req-d ch-req-m">' + esc(RC.asked(r, today) + (pending ? " · " + RC.expires(r, today) : "")) + '</div>' +
      (pending && canDecide ? '<div class="ch-req-a"><button type="button" class="btn btn-primary" data-approve="' + esc(r.request_id) + '">Approve</button><button type="button" class="btn" data-decline="' + esc(r.request_id) + '">Decline</button></div>'
                            : '<div class="ch-req-d">' + esc(RC.staffOutcome(r)) + '</div>') +
      '<div class="msg err ch-req-msg" role="alert" aria-live="assertive"></div></div>';
  }
  function waitingBlock(rq, h, all) {
    var rows = ((rq && rq.rows) || []).filter(function (r) { return r.status === "pending"; }), n = rows.length;
    if (!n && !all) return "";
    var shown = all ? rows : rows.slice(0, 5), can = rq && rq.can_decide;
    return '<div class="ch-h">Waiting for you' + (n ? ' · ' + n : '') + '</div>' +
      (n ? shown.map(function (r) { return reqCard(r, rq.today, can); }).join("") + (!all && n > shown.length ? '<a class="ch-more" href="centre?id=' + encodeURIComponent(h.org_id) + '&tab=requests">See all ' + n + ' requests</a>' :
            (!all ? '<a class="ch-more" href="centre?id=' + encodeURIComponent(h.org_id) + '&tab=requests">Open the requests list</a>' : '')) + '<p class="ch-note">' + esc(RC.homeNote(n)) + '</p>'
         : '<div class="card panel"><p class="ch-note" style="margin:0">' + esc(RC.homeNote(0)) + '</p></div>');
  }
  function requestsPage(h, rq) {
    var answered = ((rq && rq.rows) || []).filter(function (r) { return r.status !== "pending"; });
    $("ch").innerHTML = '<p class="ch-date"><a href="centre?id=' + encodeURIComponent(h.org_id) + '">← Home</a> · Requests · ' + esc(h.org_name) + '</p>' + waitingBlock(rq, h, true) +
      '<div class="ch-h">Answered in the last 60 days</div>' + (answered.length ? answered.map(function (r) { return reqCard(r, rq.today, false); }).join("") :
        '<div class="card panel"><p class="ch-note" style="margin:0">Nothing has been answered yet.</p></div>');
  }
  async function loadRq(status) {
    try { var r = await window.sb.rpc("staff_schedule_requests", { p_org: orgId, p_status: status || "pending" }); return !r.error && r.data ? r.data : null; } catch (e) { return null; }
  }
  async function refreshRequests(page) {
    var rq = await loadRq(page ? "all" : "pending"); st.rq = rq;
    if (page) requestsPage(st.h, rq || { rows: [], today: st.h.today, can_decide: false }); else home(st.h, st.changes, rq);
  }
  function cardOf(id) { return document.querySelector('.ch-req[data-req="' + (window.CSS && CSS.escape ? CSS.escape(id) : id) + '"]'); }
  async function decide(id, decision, reason) {
    if (busyReq) return; busyReq = true;
    var card = cardOf(id), msg = card && card.querySelector(".ch-req-msg"); if (card) card.querySelectorAll("button").forEach(function (b) { b.disabled = true; });
    var r; try { r = await window.sb.rpc("staff_decide_request", { p_request: id, p_decision: decision, p_reason: reason || null }); } catch (e) { r = { error: e }; }
    busyReq = false;
    if (r.error) { if (msg) msg.textContent = RC.decideErrorText(r.error); if (card) card.querySelectorAll("button").forEach(function (b) { b.disabled = false; }); return; }
    var d = r.data || {};
    TL.toast(decision === "decline" && d.status === "declined" && !d.already ? "Declined. The tutor will see your reason." : RC.approveResult(d));
    var page = /[?&]tab=requests\b/.test(location.search);
    if (decision === "approve" && d.status === "approved" && !d.already && st.h.can.timetable) { try { var cr = await window.sb.rpc("staff_tutor_changes", { p_org: orgId }); if (!cr.error && cr.data) st.changes = cr.data; } catch (e) {} }
    refreshRequests(page);
  }
  function declineForm(id) {
    var card = cardOf(id), a = card && card.querySelector(".ch-req-a"); if (!a) return;
    a.outerHTML = '<div class="ch-req-a ch-req-form"><label class="ch-req-l" for="dr-' + esc(id) + '">Why? The tutor reads this</label><textarea class="ch-req-ta" id="dr-' + esc(id) + '" maxlength="300" rows="2"></textarea>' +
      '<div class="ch-req-fb"><button type="button" class="btn btn-primary" data-decline-go="' + esc(id) + '">Send decline</button><button type="button" class="btn" data-decline-no="' + esc(id) + '">Back</button></div></div>';
    var t = document.getElementById("dr-" + id); if (t) t.focus();
  }
  function wire() {
    $("ch").addEventListener("click", function (e) {
      var t = e.target.closest("[data-approve],[data-decline],[data-decline-go],[data-decline-no]"); if (!t) return;
      if (t.hasAttribute("data-approve")) decide(t.getAttribute("data-approve"), "approve");
      else if (t.hasAttribute("data-decline")) declineForm(t.getAttribute("data-decline"));
      else if (t.hasAttribute("data-decline-no")) refreshRequests(/[?&]tab=requests\b/.test(location.search));
      else { var id = t.getAttribute("data-decline-go"), why = ((document.getElementById("dr-" + id) || {}).value || "").trim(), m = cardOf(id).querySelector(".ch-req-msg");
             if (why.length < 3) { m.textContent = RC.decideErrorText({ message: "REASON_REQUIRED" }); return; } decide(id, "decline", why); }
    });
  }

  function home(h, changes, rq) {
    var tt = h.can.timetable, out = [];
    out.push('<p class="ch-date">' + esc(new Date(h.today + "T00:00:00").toLocaleDateString("en-SG", { weekday: "long", day: "numeric", month: "long" })) + ' · ' + esc(h.org_name) + '</p>');
    if (tt) {
      out.push('<div class="ch-h">Today</div><div class="ch-grid">' +
        tile(h.today_lessons, plural(h.today_lessons, "lesson today", "lessons today")) +
        tile(h.today_marked, "marked") +
        tile(h.today_to_mark, "still to mark", true) + '</div>');
      out.push('<div class="ch-h">Needs attention</div><div class="ch-grid">' +
        tile(h.unmarked_past, plural(h.unmarked_past, "past lesson not marked", "past lessons not marked"), true) +
        tile(h.no_tutor_14d, plural(h.no_tutor_14d, "lesson with no tutor, next 14 days", "lessons with no tutor, next 14 days"), true, "centre-timetable?id=" + encodeURIComponent(h.org_id) + "&view=next14&f=notutor") +
        (h.can.charges ? tile(h.pending_charges, plural(h.pending_charges, "charge to confirm", "charges to confirm"), true, "centre-attendance?id=" + encodeURIComponent(h.org_id) + "&tab=charges") : "") + '</div>');
    } else if (h.can.charges) {
      out.push('<div class="ch-h">Needs attention</div><div class="ch-grid">' + tile(h.pending_charges, plural(h.pending_charges, "charge to confirm", "charges to confirm"), true, "centre-attendance?id=" + encodeURIComponent(h.org_id) + "&tab=charges") + '</div>');
    }
    if (tt && RC) { var wb = waitingBlock(rq, h, false); if (wb) out.push(wb); }
    if (tt) { var cb = changesBlock(changes, h); if (cb) out.push(cb); }
    var more = (h.can.students ? tile(h.students_active, plural(h.students_active, "active student", "active students")) : "") +
               (tt ? tile(h.trials_this_month, plural(h.trials_this_month, "trial lesson this month", "trial lessons this month"), false, "centre-attendance?id=" + encodeURIComponent(h.org_id) + "&f=trial&view=month") : "");
    if (more) out.push('<div class="ch-h">At a glance</div><div class="ch-grid">' + more + '</div>');
    if (!tt && !h.can.students && !h.can.charges)
      out.push('<div class="card panel"><p class="ch-note" style="margin:0">Your account doesn’t have any centre screens switched on yet. Ask the centre owner to give you access to students or the timetable.</p></div>');
    else out.push('<p class="ch-note">Only counts are shown here, never money or contact details.</p>');
    $("ch").innerHTML = out.join("");
  }

  function soon(h, tab) {
    var s = SOON[tab];
    if (!s || !h.can[s.need]) {
      return card('<h2 style="font-size:17px;font-weight:800;margin:0 0 6px">Not available to you</h2><p class="ch-note">' +
        (s ? "Your account doesn’t include this screen." : "That page doesn’t exist.") + '</p><p style="margin:12px 0 0"><a class="btn btn-primary" href="centre?id=' + encodeURIComponent(h.org_id) + '">Back to Home</a></p>');
    }
    $("ch").innerHTML = '<div class="card ch-soon"><span class="ch-pill">Coming next</span><h2>' + esc(s.title) + '</h2><p>' + esc(s.lead) +
      '</p><ul>' + s.items.map(function (i) { return "<li>" + esc(i) + "</li>"; }).join("") + '</ul>' +
      '<a class="btn btn-primary" href="centre?id=' + encodeURIComponent(h.org_id) + '">Back to Home</a></div>';
  }

  async function init() {
    var q = new URLSearchParams(location.search), id = q.get("id"), tab = (q.get("tab") || "").toLowerCase();
    var cur = TL.org ? TL.org() : null;
    if (!id) id = cur && cur.kind === "centre" ? cur.id : null;
    if (!id) { location.replace("home"); return; }                                    // a solo login has no centre home
    if (cur && cur.kind === "centre" && cur.id === id && cur.role === "tutor") { location.replace("tutor"); return; }   // tutors have My lessons only
    var r = await window.sb.rpc("staff_home", { p_org: id });
    if (r.error) {
      if (missing(r.error)) return card('<h2 style="font-size:17px;font-weight:800;margin:0 0 6px">Not switched on yet</h2><p class="ch-note">The centre home needs <b>db/migration_staff_home.sql</b> run first.</p>');
      if (/NOT_FOUND/.test(r.error.message || "")) return card('<h2 style="font-size:17px;font-weight:800;margin:0 0 6px">Centre not available</h2><p class="ch-note">This centre doesn’t exist, or you aren’t an owner or staff member there.</p><p style="margin:12px 0 0"><a class="btn" href="org">Your centres</a></p>');
      return card('<p class="msg err" style="margin:0">' + esc(r.error.message || "Something went wrong.") + '</p>');
    }
    var h = r.data || {};
    if (h.status === "setup") {                                                        // a centre still being set up goes on with its wizard
      if (cur && cur.role === "owner") { location.replace("org?id=" + encodeURIComponent(id)); return; }
      return card('<h2 style="font-size:17px;font-weight:800;margin:0 0 6px">Still being set up</h2><p class="ch-note">The owner is still setting this centre up. Tutor changes and tutors’ requests are shown here once the owner has finished the set-up and launched the centre; until then there is nothing to decide. Check back soon.</p>');
    }
    h.can = h.can || {};
    if (tab === "timetable") { location.replace("centre-timetable?id=" + encodeURIComponent(id)); return; }   // (T3 step 6) an old link or bookmark; any owner / staff may look
    if (tab === "money" && h.can.charges) { location.replace("centre-money?id=" + encodeURIComponent(id)); return; }   // (T4 S2) the invoice run; "charges" = may issue invoices
    if (tab === "people") { location.replace("centre-people?id=" + encodeURIComponent(id)); return; }   // (T3.9) an old link or bookmark; the page itself checks the permission
    if (tab === "students" && h.can.students) { location.replace("centre-students?id=" + encodeURIComponent(id)); return; }   // (T3 step 2) an old link or bookmark
    if (tab === "attendance" && (h.can.timetable || h.can.charges)) { location.replace("centre-attendance?id=" + encodeURIComponent(id)); return; }   // (T3 step 3) an old link or bookmark
    orgId = id; st.h = h; wire();
    if (tab === "requests" && h.can.timetable && RC) { var rqa = await loadRq("all"); st.rq = rqa; return requestsPage(h, rqa || { rows: [], today: h.today, can_decide: false }); }
    if (tab) return soon(h, tab);
    var changes = null;                                                                // the Tutor changes list; if it can't be read the Home simply has none
    if (h.can.timetable) { try { var cr = await window.sb.rpc("staff_tutor_changes", { p_org: id }); if (!cr.error && cr.data) changes = cr.data; } catch (e) { changes = null; } }
    var rq = null; if (h.can.timetable && RC) rq = await loadRq("pending");          // "Waiting for you": nothing shows if the request functions aren't there yet
    st.changes = changes; st.rq = rq;
    home(h, changes, rq);
  }
  TL.requireAuth("centre", init);
})();
