// A tutor leaves a centre (T24c.5): the screens. Three small pieces used by three pages, all drawn with the app's own dialogs:
//   LeaveCentre.end / cancel / decline(orgId, member, leave, done)   People tab: "End membership" (last day, what happens, reason, notice and pay tick), take an end back, answer a request
//   LeaveCentre.needsCard(orgId, host)                               Timetable: the lessons and weekly slots that lost their tutor because someone is leaving
//   LeaveCentre.tutorCard(host)                                      the tutor's own page: ask to leave, or see the last day they were given
// Every decision is the database's (db/migration_leave_centre.sql); this file words the answers (assets/js/leave-centre-core.js, unit-tested) and calls the functions
// staff_leave_preview / staff_leave_start / staff_leave_cancel / staff_leave_decline / staff_needs_tutor / tutor_leave_state / tutor_leave_request / tutor_leave_withdraw.
(function () {
  "use strict";
  var C = window.LeaveCentreCore;
  function esc(s) { return String(s == null ? "" : s).replace(/[&<>"']/g, function (c) { return { "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]; }); }
  function el(html) { var d = document.createElement("div"); d.innerHTML = html; return d.firstElementChild; }
  function todayLocal() { var d = new Date(); return new Date(d.getTime() - d.getTimezoneOffset() * 60000).toISOString().slice(0, 10); }
  function linesHtml(lines) { return lines.map(function (l) { return '<li class="lv-' + l.tone + '">' + esc(l.text) + '</li>'; }).join(""); }

  // ---------------------------------------------------------------- End membership
  async function end(orgId, member, leave, done) {
    var first = await window.sb.rpc("staff_leave_preview", { p_org: orgId, p_member: member.id, p_last_day: todayLocal() });
    if (first.error) { TL.alert({ title: "Can’t end this membership", message: C.errorText(first.error) }); return; }
    var p = first.data, today = p.today;
    var wish = leave && leave.state === "requested" ? leave.requested_last_day : "";
    var day = wish && wish >= today ? wish : C.addDays(today, Math.max(0, +p.min_notice_days || 0));
    var body = el('<div class="lv-body">' +
      '<div class="lv-field"><label for="lv-day">Last day</label><input type="date" id="lv-day" min="' + esc(today) + '" value="' + esc(day) + '"></div>' +
      '<p class="lv-hint" id="lv-wish" ' + (wish ? "" : "hidden") + '></p>' +
      '<ul class="lv-lines" id="lv-prev" aria-live="polite"></ul>' +
      '<div class="lv-field"><label for="lv-reason">Why is the membership ending?</label><input type="text" id="lv-reason" maxlength="300" autocomplete="off" placeholder="For example: moving abroad"></div>' +
      '<div class="lv-field" id="lv-ovr-row" hidden><label for="lv-ovr">The notice is short. Why go ahead?</label><input type="text" id="lv-ovr" maxlength="300" autocomplete="off"></div>' +
      '<label class="lv-check" id="lv-ack-row" hidden><input type="checkbox" id="lv-ack"> <span>I know this tutor’s pay is not settled. I will deal with it.</span></label>' +
      '<p class="lv-miss" id="lv-miss" role="status"></p></div>');
    if (wish) body.querySelector("#lv-wish").textContent = (member.name || "The tutor") + " asked for " + C.dayLabel(wish, today) + (leave.note ? ": “" + leave.note + "”" : "") + ".";
    var q = function (id) { return body.querySelector(id); }, cur = p, seq = 0, busy = false;
    function form() { return { last_day: q("#lv-day").value, reason: q("#lv-reason").value, override: q("#lv-ovr").value, ack: q("#lv-ack").checked }; }
    function paint() {
      q("#lv-prev").innerHTML = linesHtml(C.previewLines(cur));
      q("#lv-ovr-row").hidden = !cur.notice_short;
      q("#lv-ack-row").hidden = !(cur.pay && cur.pay.unsettled && !cur.blocked);
      var pr = C.problems(cur, form());
      q("#lv-miss").textContent = busy ? "Checking…" : pr.length ? pr[0] : "";
      body.dispatchEvent(new Event("change", { bubbles: true }));
    }
    async function refresh() {
      var d = q("#lv-day").value, my = ++seq;
      if (!d || d < today) { cur = Object.assign({}, cur, { last_day: d }); paint(); return; }
      busy = true; paint();
      var r = await window.sb.rpc("staff_leave_preview", { p_org: orgId, p_member: member.id, p_last_day: d });
      if (my !== seq) return;
      busy = false;
      if (r.error) { q("#lv-miss").textContent = C.errorText(r.error); return; }
      cur = r.data; paint();
    }
    var timer = null;
    q("#lv-day").addEventListener("input", function () { clearTimeout(timer); timer = setTimeout(refresh, 250); });
    ["#lv-reason", "#lv-ovr", "#lv-ack"].forEach(function (id) { q(id).addEventListener("input", paint); q(id).addEventListener("change", paint); });
    if (day !== todayLocal()) await refresh(); else paint();
    var ok = await TL.confirm({ title: "End " + (member.name || "this tutor") + "’s membership", message: "", body: body, confirmText: "End membership", cancelText: "Cancel", danger: true, keepOnBackdrop: true,
      focus: "#lv-reason", canConfirm: function () { return !busy && C.problems(cur, form()).length === 0; } });
    if (!ok) return;
    var f = form();
    var r = await window.sb.rpc("staff_leave_start", { p_org: orgId, p_member: member.id, p_last_day: f.last_day, p_reason: f.reason.trim(), p_override_reason: f.override.trim() || null, p_ack_pay: !!f.ack });
    if (r.error) { await TL.alert({ title: "Nothing was changed", message: C.errorText(r.error) }); return; }
    var n = r.data && r.data.lessons_unassigned || 0;
    TL.toast("Last day set: " + C.dayLabel(f.last_day, today) + (n ? " · " + C.plural(n, "lesson needs", "lessons need") + " a tutor" : ""));
    if (done) done();
  }

  async function cancel(orgId, member, leave, done) {
    var ok = await TL.confirm({ title: "Take back " + (member.name || "the tutor") + "’s last day?", message: "They stay on at the centre. Lessons that were left without a tutor and haven’t been given to someone else go back to them.", confirmText: "Take it back", cancelText: "Keep it" });
    if (!ok) return;
    var r = await window.sb.rpc("staff_leave_cancel", { p_org: orgId, p_leave: leave.leave_id, p_note: null });
    if (r.error) { await TL.alert({ title: "Nothing was changed", message: C.errorText(r.error) }); return; }
    TL.toast("Last day taken back"); if (done) done();
  }

  async function decline(orgId, member, leave, done) {
    var note = await TL.prompt({ title: "Decline " + (member.name || "the tutor") + "’s request?", message: "They stay on. You can add a note for the record (optional).", placeholder: "Note (optional)", confirmText: "Decline request" });
    if (note === null) return;
    var r = await window.sb.rpc("staff_leave_decline", { p_org: orgId, p_leave: leave.leave_id, p_note: note || null });
    if (r.error) { await TL.alert({ title: "Nothing was changed", message: C.errorText(r.error) }); return; }
    TL.toast("Request declined"); if (done) done();
  }

  // ---------------------------------------------------------------- Needs a tutor (Timetable)
  async function needsCard(orgId, host) {
    if (!host) return;
    var r = await window.sb.rpc("staff_needs_tutor", { p_org: orgId });
    if (r.error || !r.data) { host.innerHTML = ""; return; }
    var v = C.needsView(r.data, 5);
    if (!v) { host.innerHTML = ""; return; }
    var base = "centre-timetable?id=" + encodeURIComponent(orgId);
    host.innerHTML = '<div class="card lv-needs"><h2>' + esc(v.title) + '</h2><p>' + esc(v.summary) + '</p><ul>' + v.rows.map(function (x) {
      var href = x.kind === "lesson" ? base + "&date=" + encodeURIComponent(x.date) + "&view=day&f=notutor" : base + "&mode=slots";
      return '<li><a href="' + esc(href) + '"><span>' + esc(x.text) + '</span><small>' + esc(x.sub) + '</small></a></li>';
    }).join("") + '</ul>' + (v.more ? '<p class="lv-more">and ' + v.more + ' more</p>' : '') +
      '<a class="btn" href="' + esc(base + "&f=notutor&view=next14") + '">Show lessons without a tutor</a></div>';
  }

  // ---------------------------------------------------------------- the tutor's card
  async function tutorCard(host) {
    if (!host) return;
    var r = await window.sb.rpc("tutor_leave_state");
    if (r.error || !Array.isArray(r.data) || !r.data.length) { host.style.display = "none"; return; }
    host.style.display = "";
    host.innerHTML = '<h2>Leaving a centre</h2>' + r.data.map(function (s, i) {
      var v = C.tutorView(s), act = v.kind === "none" ? '<button class="btn" type="button" data-ask="' + i + '">Ask to leave</button>' : v.kind === "requested" ? '<button class="btn" type="button" data-wd="' + i + '">Withdraw my request</button>' : "";
      return '<div class="lv-t"><p>' + esc(v.text) + '</p>' + act + '</div>';
    }).join("");
    Array.prototype.forEach.call(host.querySelectorAll("[data-ask]"), function (b) { b.addEventListener("click", function () { ask(r.data[+b.dataset.ask], host); }); });
    Array.prototype.forEach.call(host.querySelectorAll("[data-wd]"), function (b) { b.addEventListener("click", async function () {
      var s = r.data[+b.dataset.wd], w = await window.sb.rpc("tutor_leave_withdraw", { p_org: s.org_id });
      if (w.error) { TL.alert({ message: C.errorText(w.error) }); return; }
      TL.toast("Request withdrawn"); tutorCard(host);
    }); });
  }
  async function ask(s, host) {
    var body = el('<div class="lv-body"><div class="lv-field"><label for="lv-rday">The day you’d like to be your last</label><input type="date" id="lv-rday" min="' + esc(s.today) + '"></div>' +
      '<div class="lv-field"><label for="lv-rnote">A message for the centre (optional)</label><input type="text" id="lv-rnote" maxlength="300" autocomplete="off"></div>' +
      '<p class="lv-hint">Only the centre can end your membership. Nothing changes until they confirm. Your own students and your own account are not affected.</p><p class="lv-miss" id="lv-rmiss" role="status"></p></div>');
    var day = function () { return body.querySelector("#lv-rday").value; };
    var ok = await TL.confirm({ title: "Ask to leave " + s.centre, message: "", body: body, confirmText: "Send request", cancelText: "Cancel", keepOnBackdrop: true,
      canConfirm: function () { var pr = C.requestProblem(day(), s.today); body.querySelector("#lv-rmiss").textContent = day() ? pr : ""; return !pr; } });
    if (!ok) return;
    var r = await window.sb.rpc("tutor_leave_request", { p_org: s.org_id, p_last_day: day(), p_note: body.querySelector("#lv-rnote").value.trim() || null });
    if (r.error) { await TL.alert({ title: "Nothing was sent", message: C.errorText(r.error) }); return; }
    TL.toast("Request sent"); tutorCard(host);
  }

  window.LeaveCentre = { end: end, cancel: cancel, decline: decline, needsCard: needsCard, tutorCard: tutorCard };
})();
