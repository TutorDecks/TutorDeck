// Pay at a centre you left (T24c.5): a tutor's OWN past pay, read-only, for 12 months after their last day. Three database functions and nothing else
// (tutor_ended_pay_centres / _month / _lessons): only the tutor's own figures, as estimates until the centre records the pay run, never a fee, a rate, an
// invoice or a family. A lesson whose pay is still held says "Pending" with no amount. Wording: assets/js/leave-centre-core.js and tutor-pay-core.js.
(function () {
  "use strict";
  var $ = function (id) { return document.getElementById(id); };
  var esc = function (s) { return String(s == null ? "" : s).replace(/[&<>"']/g, function (c) { return { "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]; }); };
  var C = window.LeaveCentreCore, P = window.TutorPayCore, centres = [], months = {}, today = "";

  function say(html) { $("pp2-body").innerHTML = '<div class="card mp-card"><div class="mp-empty">' + html + '</div></div>'; }
  function startMonth(c) { return c.left_on.slice(0, 7) + "-01"; }
  function lastMonth(c) { var m = today.slice(0, 7) + "-01"; return m < startMonth(c) ? startMonth(c) : m; }

  async function draw(c) {
    var host = document.getElementById("c-" + c.org_id), m = months[c.org_id], body = "";
    var intro = '<p class="pp2-intro">' + esc(C.pastPayIntro(c, today)) + '</p>';
    if (c.pay_view === "off") { host.innerHTML = '<div class="mp-org">' + esc(c.org_name) + '</div>' + intro + '<div class="mp-empty">This centre doesn’t show tutors their own pay.</div>'; return; }
    var rm = await window.sb.rpc("tutor_ended_pay_month", { p_org: c.org_id, p_month: m });
    if (rm.error || !rm.data || !rm.data[0]) { host.innerHTML = '<div class="mp-org">' + esc(c.org_name) + '</div>' + intro + '<div class="mp-empty">Your pay for this centre isn’t available right now.</div>'; return; }
    var r = rm.data[0], v = C.pastMonth(r);
    body += '<div class="mp-nav"><button class="mp-step" data-step="-1" type="button" aria-label="Previous month"' + (m <= startMonth(c) ? " disabled" : "") + '>&lsaquo;</button><b>' + esc(P.monthLabel(m)) + '</b>' +
            '<button class="mp-step" data-step="1" type="button" aria-label="Next month"' + (m >= lastMonth(c) ? " disabled" : "") + '>&rsaquo;</button></div>';
    body += '<div class="mp-total">' + esc(v.total) + '</div><div class="mp-period">' + esc(P.periodLabel(r.period_from, r.period_to)) + '</div><span class="mp-est' + (v.final ? " final" : "") + '">' + esc(P.estimateNote(v.final)) + '</span>';
    if (v.lines.length) body += '<ul class="mp-lines">' + v.lines.map(function (l) { return '<li><span>' + esc(l.label) + '</span><span>' + esc(l.value) + '</span></li>'; }).join("") + '</ul>';
    if (v.pending > 0) body += '<div class="mp-pend">' + esc(P.pendingWord(v.pending)) + '</div>';
    if (c.pay_view === "per_lesson_and_total") {
      var rl = await window.sb.rpc("tutor_ended_pay_lessons", { p_org: c.org_id, p_month: m });
      var rows = rl.error ? [] : (rl.data || []);
      if (rows.length) body += '<div class="mp-sub">Lessons</div>' + rows.map(function (x) {
        return '<div class="mp-les"><span class="d">' + esc(C.dayLabel(x.lesson_date, today)) + '</span><span class="n">Lesson</span><span class="a' + (x.pay_state === "pending" ? " pending" : "") + '">' + (x.pay_state === "pending" ? "Pending" : esc(C.money(x.pay_cents))) + '</span></div>';
      }).join("");
    }
    host.innerHTML = '<div class="mp-org">' + esc(c.org_name) + '</div>' + intro + body;
    Array.prototype.forEach.call(host.querySelectorAll("[data-step]"), function (b) { b.addEventListener("click", function () { months[c.org_id] = P.addMonths(months[c.org_id], +b.dataset.step); draw(c); }); });
  }

  async function init() {
    today = TL.todayISO();
    var r = await window.sb.rpc("tutor_ended_pay_centres");
    if (r.error) { say(esc(C.isMissing(r.error) ? "Not switched on yet." : "Your past pay isn’t available right now. Please try again in a few minutes.")); return; }
    centres = r.data || [];
    if (!centres.length) { say("You have no pay to look back on. Pay stays visible for 12 months after you leave a centre."); return; }
    $("pp2-body").innerHTML = centres.map(function (c) { months[c.org_id] = lastMonth(c); return '<section class="card mp-card" id="c-' + esc(c.org_id) + '"></section>'; }).join("");
    centres.forEach(draw);
  }
  TL.requireAuth("settings", init);
})();
