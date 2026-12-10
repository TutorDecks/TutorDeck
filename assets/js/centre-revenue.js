// Centre Revenue (owner only): the last 12 months of invoiced, collected and tutor pay as a chart, the chosen month's outstanding amount and margin,
// and a breakdown by subject, year and tutor. One database call, centre_owner_revenue(org, month) (db/migration_owner_revenue.sql), which refuses
// anyone but the centre's owner; this page never touches a table. assets/js/centre-revenue-core.js words the answer.
//   centre-revenue?id=<centre>[&month=yyyy-mm][&by=subject|year|tutor]
(function () {
  "use strict";
  var $ = function (id) { return document.getElementById(id); };
  var esc = function (s) { return String(s == null ? "" : s).replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;").replace(/"/g, "&quot;"); };
  var RC = window.CentreRevenueCore;
  var orgId = null, month = null, thisMonth = null, by = "subject", data = null, chart = null, seq = 0;

  function localMonth() { var d = new Date(); return new Date(d.getTime() - d.getTimezoneOffset() * 60000).toISOString().slice(0, 7); }
  function css(name, fallback) { try { return getComputedStyle(document.documentElement).getPropertyValue(name).trim() || fallback; } catch (e) { return fallback; } }
  function syncUrl() {
    var q = "?id=" + encodeURIComponent(orgId) + (month && month !== thisMonth ? "&month=" + month : "") + (by !== "subject" ? "&by=" + by : "");
    try { history.replaceState(null, "", location.pathname + q); } catch (e) {}
  }
  function nav() {
    $("rv-when").textContent = month ? RC.monthLabel(month) : "Loading…";
    $("rv-next").disabled = !month || (thisMonth && month >= thisMonth);
  }
  function block(inner) { $("rv-body").innerHTML = '<div class="card rv-block">' + inner + '</div>'; }

  function figuresHtml(r) {
    return '<div class="rv-figs">' + RC.figures(r.selected).map(function (f) {
      return '<div class="card kpi rv-fig ' + f.tone + (f.key === "margin" ? " rv-wide" : "") + '"><div class="label">' + esc(f.label) + '</div><div class="val">' + esc(f.value) +
        '</div><div class="note">' + esc(f.note) + '</div></div>';
    }).join("") + '</div>';
  }
  function notesHtml(r) { return RC.notes(r).map(function (t) { return '<p class="rv-note warn">' + esc(t) + '</p>'; }).join(""); }
  function chartHtml(r) {
    return '<section class="card rv-chart" aria-labelledby="rv-h-chart"><h2 class="rv-h" id="rv-h-chart">Last 12 months</h2>' +
      (RC.hasAny(r.months) ? '<div class="rv-canvas"><canvas id="rv-canvas" role="img" aria-label="' + esc(chartSummary(r)) + '"></canvas></div>' +
        '<p class="rv-note">Tap a month to see its figures. Invoiced is before GST; collected is money received, so it includes GST.</p>'
        : '<p class="rv-note">Nothing invoiced, collected or earned in these 12 months yet.</p>') + '</section>';
  }
  function chartSummary(r) {
    var s = r.selected || {};
    return "Invoiced, collected and tutor pay for the 12 months to " + RC.monthLabel(r.month) + ". " + RC.monthLabel(r.month) + ": invoiced " + RC.money(s.invoiced_cents) +
      ", collected " + RC.money(s.collected_cents) + ", tutor pay " + RC.money(s.tutor_pay_cents) + ".";
  }
  function breakdownHtml(r) {
    var bd = r.breakdown || {}, list = RC.rows(bd, by);
    return '<section class="rv-sec" aria-labelledby="rv-h-bd"><h2 class="rv-h" id="rv-h-bd">Lessons in ' + esc(RC.monthLabel(r.month)) + ' by</h2>' +
      '<div class="rv-seg" role="radiogroup" aria-label="Break down by">' + RC.DIMS.map(function (d) {
        return '<button type="button" role="radio" class="rv-segb" data-by="' + d.id + '" aria-checked="' + (d.id === by) + '"' + (d.id === by ? '' : ' tabindex="-1"') + '>' + esc(d.label) + '</button>';
      }).join("") + '</div>' +
      (list.length ? '<div class="card rv-list">' + list.map(function (x) {
        return '<div class="rv-row"><span class="rv-main"><span class="rv-name' + (x.none ? ' none' : '') + '">' + esc(x.label) + '</span><span class="rv-sub">' + esc(x.sub) + '</span>' +
          '<span class="rv-bar" aria-hidden="true"><span style="width:' + x.share + '%"></span></span></span>' +
          '<span class="rv-amts"><span class="rv-amt">' + esc(x.billed) + '</span><span class="rv-sub' + (x.marginNegative ? ' owed' : '') + '">margin ' + esc(x.margin) + '</span></span></div>';
      }).join("") + '</div><p class="rv-note">Billed = these lessons’ lines on issued invoices, before discounts and GST. Tutor pay = what their tutors earn for them (bonuses are in the month’s total, not here).</p>'
        : '<div class="card rv-block"><p class="rv-note">No lessons were taught or cancelled in ' + esc(RC.monthLabel(r.month)) + '.</p></div>') + '</section>';
  }

  function drawChart(r) {
    if (chart) { try { chart.destroy(); } catch (e) {} chart = null; }
    var cv = $("rv-canvas"); if (!cv || !window.Chart) return;
    var s = RC.series(r.months), sel = s.months.indexOf(r.month);
    var ink = css("--ink", "#13233F"), teal = css("--accent", "#0F766E"), grey = "#C9C5BC", greySel = "#A9A49A";
    chart = new Chart(cv, {
      data: { labels: s.labels, datasets: [
        { type: "bar", label: "Invoiced", data: s.invoiced, order: 3, maxBarThickness: 30, borderRadius: 3,
          backgroundColor: s.months.map(function (m, i) { return i === sel ? greySel : grey; }) },
        { type: "line", label: "Collected", data: s.collected, order: 1, borderColor: teal, backgroundColor: teal, borderWidth: 2.5, pointRadius: 3, pointHoverRadius: 5, tension: 0.25 },
        { type: "line", label: "Tutor pay", data: s.pay, order: 2, borderColor: ink, backgroundColor: ink, borderWidth: 2, borderDash: [5, 4], pointRadius: 2.5, pointHoverRadius: 5, tension: 0.25 }
      ] },
      options: {
        responsive: true, maintainAspectRatio: false, interaction: { mode: "index", intersect: false },
        onClick: function (e, els) { if (els && els.length) { var m = s.months[els[0].index]; if (m && m !== month) { month = m; syncUrl(); load(); } } },
        plugins: {
          legend: { display: true, position: "bottom", labels: { boxWidth: 12, boxHeight: 12, font: { size: 11 }, padding: 14 } },
          tooltip: { callbacks: { title: function (it) { return it.length ? RC.monthLabel(s.months[it[0].dataIndex]) : ""; },
                                  label: function (c) { return c.dataset.label + ": " + RC.money(Math.round(c.parsed.y * 100)); } } }
        },
        scales: { x: { grid: { display: false } },
                  y: { beginAtZero: true, grid: { color: "#ECE9E2" }, ticks: { callback: function (v) { return "$" + (Math.abs(v) >= 1000 ? (v / 1000) + "k" : v); } } } }
      }
    });
  }

  function draw() {
    var r = data;
    nav();
    $("rv-body").innerHTML = figuresHtml(r) + notesHtml(r) + chartHtml(r) + breakdownHtml(r);
    drawChart(r);
  }

  function fatal(err) {
    if (RC.isMissing(err)) return block('<h2 class="rv-h2">Not switched on yet</h2><p class="rv-note">This page needs <b>db/migration_owner_revenue.sql</b> run first.</p>');
    if (err && err.message === "EMPTY") return block('<h2 class="rv-h2">No figures yet</h2><p class="rv-note">Nothing came back for this centre. Try again in a moment.</p>');
    return block('<h2 class="rv-h2">' + (/NOT_ALLOWED|NOT_FOUND/.test((err && err.message) || "") ? 'Owner only' : 'Couldn’t load revenue') + '</h2><p class="rv-note">' + esc(RC.errorText(err)) + '</p>');
  }
  async function load() {
    var mine = ++seq; nav();
    var r; try { r = await window.sb.rpc("centre_owner_revenue", { p_org: orgId, p_month: month ? month + "-01" : null }); } catch (e) { r = { error: e }; }
    if (mine !== seq) return;
    if (r.error) return fatal(r.error);
    if (!r.data || !r.data.months) return fatal({ message: "EMPTY" });
    data = r.data; month = data.month;
    if (data.is_current) thisMonth = data.month; else if (!thisMonth) thisMonth = localMonth();
    syncUrl(); draw();
  }
  function wire() {
    $("rv-prev").addEventListener("click", function () { month = RC.shiftMonth(month || thisMonth, -1); syncUrl(); load(); });
    $("rv-next").addEventListener("click", function () { if (month < thisMonth) { month = RC.shiftMonth(month, 1); syncUrl(); load(); } });
    $("rv-body").addEventListener("click", function (e) {
      var b = e.target.closest("[data-by]"); if (!b || !data) return;
      by = b.getAttribute("data-by"); syncUrl(); draw(); var f = document.querySelector('[data-by="' + by + '"]'); if (f) f.focus();
    });
    $("rv-body").addEventListener("keydown", function (e) {
      if (!e.target.closest(".rv-seg") || (e.key !== "ArrowRight" && e.key !== "ArrowLeft")) return;
      e.preventDefault(); var ids = RC.DIMS.map(function (d) { return d.id; }), i = ids.indexOf(by);
      by = ids[(i + (e.key === "ArrowRight" ? 1 : ids.length - 1)) % ids.length]; syncUrl(); draw(); var f = document.querySelector('[data-by="' + by + '"]'); if (f) f.focus();
    });
  }
  async function init() {
    var q = new URLSearchParams(location.search), id = q.get("id"), o = TL.org ? TL.org() : null;
    if (!id) id = o && o.kind === "centre" ? o.id : null;
    if (!id) { location.replace("home"); return; }                                                     // a solo login has no centre pages
    if (o && o.kind === "centre" && o.id === id && o.role === "tutor") { location.replace("tutor"); return; }   // tutors never see revenue
    orgId = id; thisMonth = localMonth(); month = RC.fromQuery(location.search) || thisMonth;
    by = RC.DIMS.some(function (d) { return d.id === q.get("by"); }) ? q.get("by") : "subject";
    wire(); load();
  }
  TL.requireAuth("centre-revenue", init);
})();
