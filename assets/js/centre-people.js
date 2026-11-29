// People tab for centre owners and staff (T3.9): the centre's people on one list (owner, staff, tutors) with role, status and invite state, and a link
// to the existing Users and permissions screen where things are changed. One database call, staff_people(org); the database decides who sees whom
// (the owner sees everyone, staff with Manage tutors see the tutors) and never returns an email, phone, pay or money. This page only draws it.
// Wording and grouping: assets/js/centre-people-core.js (unit-tested).
(function () {
  "use strict";
  var P = window.CentrePeopleCore, $ = function (id) { return document.getElementById(id); };
  function esc(s) { return String(s == null ? "" : s).replace(/[&<>"']/g, function (c) { return { "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]; }); }
  function card(inner) { $("pp").innerHTML = '<div class="card panel pp-empty">' + inner + '</div>'; }

  var LC = window.LeaveCentreCore, LV = window.LeaveCentre, leaves = {}, leaveOn = false, orgNow = null, today = "";
  var ACTS = { end: [["end", "End membership"]], cancel: [["cancel", "Take back the last day"]], answer: [["end", "Choose a last day"], ["decline", "Decline"]] };
  function rowHtml(r) {
    var st = P.statusOf(r), inv = P.inviteLine(r), lv = LC && leaves[r.id] || null, ls = LC ? LC.leaveStatus(r, lv, today) : null, act = LC && leaveOn ? LC.rowAction(r, lv) : null;
    return '<div class="pp-row"><div class="pp-name">' + esc(r.name) + (r.you ? '<span class="pp-you">You</span>' : "") + '</div>' +
      '<div class="pp-meta"><span>' + esc(P.roleLabel(r.role)) + '</span>' + (ls ? "" : '<span class="pp-badge ' + st.key + '">' + esc(st.label) + '</span>') +
      (ls ? '<span class="pp-badge ' + ls.key + '">' + esc(ls.label) + '</span>' : "") + '</div>' +
      (inv ? '<div class="pp-inv">' + esc(inv) + '</div>' : "") +
      (lv && lv.state === "requested" && lv.note ? '<div class="pp-inv">“' + esc(lv.note) + '”</div>' : "") +
      (act && ACTS[act] ? '<div class="pp-acts">' + ACTS[act].map(function (a) { return '<button type="button" class="pp-act" data-act="' + a[0] + '" data-id="' + esc(r.id) + '">' + esc(a[1]) + '</button>'; }).join("") + '</div>' : "") + '</div>';
  }
  function draw(id, d) {
    var rows = d.rows || [], out = ['<p class="pp-sum">' + esc(d.centre || "Your centre") + ' · ' + esc(P.summary(rows)) + '</p>'];
    if (d.needs && (d.needs.lessons || d.needs.slots) && LC) out.push('<div class="card pp-needs"><p>' + esc(LC.plural(d.needs.lessons, "lesson", "lessons") + (d.needs.slots ? " and " + LC.plural(d.needs.slots, "weekly slot", "weekly slots") : "") + " need a tutor because someone is leaving.") + '</p><a class="btn" href="centre-timetable?id=' + encodeURIComponent(id) + '&f=notutor&view=next14">See them on the Timetable</a></div>');
    P.group(rows).forEach(function (g) { out.push('<div class="pp-h">' + esc(g.title) + '</div><div class="card pp-list">' + g.rows.map(rowHtml).join("") + '</div>'); });
    if (!rows.length) out.push('<div class="card panel pp-empty"><p class="pp-note">No one has been added yet.</p></div>');
    out.push('<div class="card pp-link"><p>' + (d.can_users ? "Add people, change what staff can do, switch someone off or resend an invite on the Users and permissions screen." : "Resend invites to tutors on the Users and permissions screen.") +
      '</p><a class="btn btn-primary" href="org?id=' + encodeURIComponent(id) + '#users">Users and permissions</a></div>');
    out.push('<p class="pp-note">This list shows names, roles and invite status only: no contact details and no pay.</p>');
    $("pp").innerHTML = out.join("");
    Array.prototype.forEach.call($("pp").querySelectorAll(".pp-act"), function (b) {
      b.addEventListener("click", function () {
        var m = rows.filter(function (x) { return x.id === b.dataset.id; })[0], lv = leaves[b.dataset.id];
        if (!m || !LV) return;
        var again = function () { init(); };
        if (b.dataset.act === "end") LV.end(id, m, lv, again); else if (b.dataset.act === "cancel") LV.cancel(id, m, lv, again); else LV.decline(id, m, lv, again);
      });
    });
  }
  async function init() {
    var q = new URLSearchParams(location.search), id = q.get("id"), cur = TL.org ? TL.org() : null;
    if (!id) id = cur && cur.kind === "centre" ? cur.id : null;
    if (!id) { location.replace("home"); return; }
    if (cur && cur.kind === "centre" && cur.id === id && cur.role === "tutor") { location.replace("tutor"); return; }
    var r = await window.sb.rpc("staff_people", { p_org: id });
    if (r.error) {
      if (P.isMissing(r.error)) return card('<h2 style="font-size:17px;font-weight:800;margin:0 0 6px">Not switched on yet</h2><p class="pp-note">The People list needs <b>db/migration_slot_changes.sql</b> run first.</p>');
      return card('<p class="msg err" style="margin:0">' + esc(P.errorText(r.error)) + '</p><p style="margin:12px 0 0"><a class="btn" href="centre?id=' + encodeURIComponent(id) + '">Back to Home</a></p>');
    }
    if (!r.data || !Array.isArray(r.data.rows)) return card('<p class="msg err" style="margin:0">Couldn’t load the people list. Refresh and try again.</p>');
    // T24c.5: who is leaving / has left (a second call; a centre without the leave functions simply shows no leave features)
    leaves = {}; leaveOn = false; today = r.data.today || ""; orgNow = id;
    if (LC && window.LeaveCentre) {
      var lp = await window.sb.rpc("staff_leave_people", { p_org: id });
      if (!lp.error && lp.data) { leaveOn = true; (lp.data.rows || []).forEach(function (x) { leaves[x.member_id] = x; }); r.data.needs = { lessons: lp.data.needs_lessons | 0, slots: lp.data.needs_slots | 0 }; today = lp.data.today || today; }
    }
    draw(id, r.data);
  }
  TL.requireAuth("centre-people", init);
})();
