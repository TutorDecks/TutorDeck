// Centre Money > Revenue (REV1): month-by-month bars (invoiced, collected) with tutor pay as a line, the chosen month's five numbers and three breakdowns
// (subject, year, tutor). Read-only: one database function, centre_revenue (db/migration_rev1_revenue.sql), decides who may see what and works out every figure;
// assets/js/centre-revenue-core.js shapes the answer. This page writes nothing. Chart.js is loaded only when the tab is first opened.
//   centre-money?id=<centre>&tab=revenue[&month=yyyy-mm]
// Client view: every amount is printed as S$… and app.js masks it; the chart (a canvas, which the mask can't reach) is hidden while Client view is on.
(function () {
  "use strict";
  var $ = function (id) { return document.getElementById(id); };
  var R = window.CentreRevenueCore, CM = window.CentreMoneyCore, UI = function () { return window.CentreMoneyUI; };
  var month = null, picked = false, data = null, seq = 0, chart = null, built = false, chartLib = null;

  function esc(s) { return UI().esc(s); }
  function money(c) { return R.money(c); }
  function isClient() { return !!(window.TL && TL.isClient && TL.isClient()) || document.body.classList.contains("client-view"); }
  function css(name, fallback) { var v = getComputedStyle(document.documentElement).getPropertyValue(name).trim(); return v || fallback; }
  function alpha(hex, a) {
    var h = hex.replace("#", ""); if (h.length === 3) h = h.replace(/(.)/g, "$1$1");
    if (!/^[0-9a-f]{6}$/i.test(h)) return hex;
    return "rgba(" + parseInt(h.slice(0, 2), 16) + "," + parseInt(h.slice(2, 4), 16) + "," + parseInt(h.slice(4, 6), 16) + "," + a + ")";
  }
  function loadChartLib() {
    if (window.Chart) return Promise.resolve();
    if (chartLib) return chartLib;
    chartLib = new Promise(function (ok, bad) {
      var s = document.createElement("script"); s.src = "assets/vendor/chart-4.6.1.umd.js"; s.onload = ok; s.onerror = bad; document.head.appendChild(s);
    });
    return chartLib;
  }

  function frame() {
    $("cm-rev").innerHTML =
      '<div class="cm-nav"><button class="btn" id="rv-prev" type="button" aria-label="Previous month">&lsaquo;</button>' +
      '<div class="cm-when" id="rv-when" role="status" aria-live="polite">Loading…</div>' +
      '<button class="btn" id="rv-next" type="button" aria-label="Next month">&rsaquo;</button></div>' +
      '<div id="rv-body"><div class="card cm-block"><p class="cm-note">Loading revenue…</p></div></div>';
    $("rv-prev").addEventListener("click", function () { go(CM.shiftMonth(month, -1)); });
    $("rv-next").addEventListener("click", function () { go(CM.shiftMonth(month, 1)); });
    $("rv-body").addEventListener("click", function (e) { var b = e.target.closest("[data-month]"); if (b) go(b.getAttribute("data-month")); });
    window.addEventListener("td:clientview", function () { if (data) drawChart(); });
    window.addEventListener("td:theme", function () { if (data) drawChart(); });
    built = true;
  }
  function go(m) { month = m; picked = true; load(); }
  function nav() {
    $("rv-when").textContent = month ? CM.monthLabel(month) : "Loading…";
    $("rv-next").disabled = !data || month >= data.this_month;
  }
  function syncUrl() {
    try { history.replaceState(null, "", location.pathname + "?id=" + encodeURIComponent(UI().orgId()) + "&tab=revenue" + (picked && month ? "&month=" + month.slice(0, 7) : "")); } catch (e) {}
  }

  async function load() {
    var mine = ++seq;
    if (month) nav();
    var r = await window.sb.rpc("centre_revenue", { p_org: UI().orgId(), p_month: month });
    if (mine !== seq) return;
    if (r.error) {
      data = null;
      if (CM.isMissing(r.error)) return block("Not switched on yet", "Revenue needs <b>db/migration_rev1_revenue.sql</b> run first.");
      return block("Revenue isn’t available", esc(R.errorText(r.error)));
    }
    var other = R.openMonth(r.data, picked);
    if (other) { month = other; picked = false; return load(); }
    data = r.data; month = data.month;
    nav(); draw(); syncUrl();
  }
  function block(title, html) {
    $("rv-when").textContent = month ? CM.monthLabel(month) : "Revenue";
    $("rv-body").innerHTML = '<div class="card cm-block"><h2 class="cm-h2">' + esc(title) + '</h2><p class="cm-note">' + html + '</p></div>';
  }

  // ---------------------------------------------------------------- drawing
  function kpi(id, label, value, sub, tone) {
    return '<div class="card rv-k' + (tone ? " " + tone : "") + '" id="' + id + '"><div class="rv-kl">' + esc(label) + '</div><div class="rv-kv">' + esc(value) + '</div>' +
      (sub ? '<div class="rv-ks">' + sub + '</div>' : '') + '</div>';
  }
  function kpisHtml(s) {
    var out = kpi("rv-inv", "Invoiced", money(s.invoiced), esc(s.invoices + " " + CM.plural(s.invoices, "invoice", "invoices")) + (s.credited ? " · " + esc(money(s.credited)) + " credited" : ""), "") +
      kpi("rv-col", "Collected", money(s.collected), "Money received this month", "ok") +
      kpi("rv-out", "Outstanding", money(s.outstanding), '<span class="' + (s.overdue ? "rv-owed" : "") + '">' + esc(R.outstandingText(s)) + '</span>', s.overdue ? "owed" : "") +
      (s.pay === null ? kpi("rv-pay", "Tutor pay", "Hidden", "Needs the “Run tutor pay” permission", "wide full") : kpi("rv-pay", "Tutor pay", money(s.pay), "Paid out to tutors this month", "wide")) +
      (s.margin === null ? "" : kpi("rv-mar", "Gross margin", money(s.margin), esc("Collected − tutor pay · " + R.marginText(s)), "wide full" + (s.margin < 0 ? " owed" : "")));
    return '<div class="rv-kpis">' + out + '</div>';
  }
  function tableHtml(id, title, t, cols) {
    if (t.empty) return '<section class="cm-sec" aria-labelledby="' + id + '-h"><h2 class="cm-h" id="' + id + '-h">' + esc(title) + '</h2><div class="card cm-block"><p class="cm-note">No invoiced lessons in this month.</p></div></section>';
    function cells(r, tag) {
      return cols.map(function (c, i) {
        var v = c.v(r); return '<' + tag + (i ? ' class="r"' : '') + (tag === "th" && i === 0 && r !== null ? ' scope="row"' : '') + '>' + esc(v == null ? "" : v) + '</' + tag + '>';
      }).join("");
    }
    return '<section class="cm-sec" aria-labelledby="' + id + '-h"><h2 class="cm-h" id="' + id + '-h">' + esc(title) + ' <span class="cm-n">' + t.rows.length + '</span></h2>' +
      '<div class="card rv-tw"><table class="rv-tbl" id="' + id + '"><thead><tr>' + cols.map(function (c, i) { return '<th scope="col"' + (i ? ' class="r"' : '') + '>' + esc(c.h) + '</th>'; }).join("") + '</tr></thead><tbody>' +
      t.rows.map(function (r) { return '<tr>' + cells(r, "td") + '</tr>'; }).join("") +
      '</tbody><tfoot><tr>' + cells(t.total, "td") + '</tr></tfoot></table></div></section>';
  }
  function draw() {
    var s = R.summary(data), pay = !!data.can_see_pay;
    var subj = R.table(data, "subject"), yr = R.table(data, "year"), tu = R.table(data, "tutor");
    var tutorCols = [{ h: "Tutor", v: function (r) { return r.label; } }, { h: "Taught", v: function (r) { return r.lessons; } }, { h: "Invoiced", v: function (r) { return money(r.cents); } }];
    if (pay) tutorCols.push({ h: "Pay", v: function (r) { return money(r.pay); } });
    $("rv-body").innerHTML = kpisHtml(s) +
      '<div class="card rv-chart"><h2 class="cm-h2" id="rv-ch">' + (pay ? "Invoiced, collected and tutor pay" : "Invoiced and collected") + ', 12 months to ' + esc(CM.monthLabel(month)) + '</h2>' +
      '<div class="rv-cw" id="rv-cw"><canvas id="rv-canvas" role="img" aria-labelledby="rv-ch" aria-describedby="rv-cdesc"></canvas></div>' +
      '<p class="cm-note rv-cv" id="rv-cvnote" hidden>The chart is hidden while Client view is on.</p>' +
      '<p class="sr-only" id="rv-cdesc">' + esc(chartText()) + '</p>' +
      '<p class="cm-foot">Tap a month to see its figures.</p></div>' +
      '<p class="cm-note" id="rv-dep">' + esc(R.depositsText(s)) + '</p>' +
      tableHtml("rv-subj", "By subject", subj, [{ h: "Subject", v: function (r) { return r.label; } }, { h: "Lessons", v: function (r) { return r.lessons; } }, { h: "Invoiced", v: function (r) { return money(r.cents); } }, { h: "Share", v: function (r) { return r.share + "%"; } }]) +
      tableHtml("rv-year", "By year", yr, [{ h: "Year", v: function (r) { return r.label; } }, { h: "Students", v: function (r) { return r.students; } }, { h: "Lessons", v: function (r) { return r.lessons; } }, { h: "Invoiced", v: function (r) { return money(r.cents); } }]) +
      tableHtml("rv-tut", "By tutor", tu, tutorCols) +
      '<details class="card rv-how"><summary>How these figures are worked out</summary><ul>' +
        '<li><b>Invoiced</b>: issued lesson invoices for the month’s lessons, plus late fees charged in the month, minus credit notes. Drafts don’t count, and a cancelled lesson whose charge is still empty isn’t on any invoice yet.</li>' +
        '<li><b>Collected</b>: money families paid in the month (by the date received), minus reversed payments. Paying from family credit or a deposit is not new money, so it isn’t counted.</li>' +
        '<li><b>Outstanding</b>: what is still owed today on the month’s invoices; the overdue part is past its due date.</li>' +
        (pay ? '<li><b>Tutor pay</b>: what you recorded as paid to tutors in the month (Tutor pay page).</li><li><b>Gross margin</b>: collected minus tutor pay. Rent and other costs aren’t in TutorDeck, so this is not profit.</li>' : '') +
        '<li><b>Breakdowns</b>: the month’s invoiced lessons before discounts, GST and credit notes. Year is the year part of the student’s level.</li>' +
        '<li>Refundable deposits and balances carried over from a previous system are not revenue and are left out.</li></ul></details>';
    drawChart();
  }
  function chartText() {
    var c = R.chart(data);
    return c.months.map(function (m, i) {
      return CM.monthLabel(m) + ": invoiced " + money(c.invoiced[i]) + ", collected " + money(c.collected[i]) + (c.pay ? ", tutor pay " + money(c.pay[i]) : "");
    }).join("; ");
  }
  function drawChart() {
    var wrap = $("rv-cw"), note = $("rv-cvnote");
    if (!wrap) return;
    if (chart) { chart.destroy(); chart = null; }
    var hide = isClient();
    wrap.hidden = hide; note.hidden = !hide;
    if (hide) return;
    loadChartLib().then(function () {
      if (!$("rv-canvas") || isClient()) return;
      if (chart) { chart.destroy(); chart = null; }
      var c = R.chart(data), font = { family: css("--sans", "Manrope, sans-serif") }, muted = css("--muted", "#5E6676"), accent = css("--accent", "#0F766E"), ink = css("--ink", "#13233F"), line = css("--line", "#E8E5DE");
      var dim = function (col, i) { return i === c.chosen ? col : alpha(col, 0.45); };
      var sets = [
        { type: "bar", label: "Invoiced", data: c.invoiced.map(R.dollars), backgroundColor: c.invoiced.map(function (_, i) { return dim(muted, i); }), borderRadius: 4, maxBarThickness: 22, order: 2 },
        { type: "bar", label: "Collected", data: c.collected.map(R.dollars), backgroundColor: c.collected.map(function (_, i) { return dim(accent, i); }), borderRadius: 4, maxBarThickness: 22, order: 2 }
      ];
      if (c.pay) sets.push({ type: "line", label: "Tutor pay", data: c.pay.map(function (v, i) { return c.quiet[i] ? null : R.dollars(v); }), borderColor: ink, backgroundColor: ink, borderWidth: 2, pointRadius: 4, pointHoverRadius: 6, tension: 0, spanGaps: false, order: 1 });
      chart = new Chart($("rv-canvas"), {
        data: { labels: c.labels, datasets: sets },
        options: {
          responsive: true, maintainAspectRatio: false, interaction: { mode: "index", intersect: false },
          onClick: function (e, els) { var i = els && els.length ? els[0].index : null; if (i !== null && c.months[i] && c.months[i] !== month) go(c.months[i]); },
          plugins: {
            legend: { display: true, position: "bottom", labels: { boxWidth: 12, boxHeight: 12, color: muted, font: { family: font.family, size: 12 }, padding: 14, sort: function (a, b) { return a.datasetIndex - b.datasetIndex; } } },
            tooltip: { callbacks: { title: function (it) { return CM.monthLabel(c.months[it[0].dataIndex]); },
                                    label: function (it) { var arr = it.dataset.label === "Invoiced" ? c.invoiced : it.dataset.label === "Collected" ? c.collected : c.pay; return it.dataset.label + ": " + money(arr[it.dataIndex]); } } }
          },
          scales: {
            x: { grid: { display: false }, ticks: { color: muted, font: { family: font.family, size: 11 }, maxRotation: 0, autoSkip: true } },
            y: { beginAtZero: true, grid: { color: line }, border: { display: false },
                 ticks: { color: muted, font: { family: font.family, size: 11 }, maxTicksLimit: 5, callback: function (v) { return "S$" + (Math.abs(v) >= 1000 ? Math.round(v / 100) / 10 + "k" : v); } } }
          }
        }
      });
    }, function () { wrap.innerHTML = '<p class="cm-note">The chart couldn’t load. The figures below are complete.</p>'; });
  }

  window.CentreRevenue = {
    show: function () {
      if (!built) {
        frame();
        var st = CM.fromQuery(location.search); if (st.month) { month = st.month; picked = true; }
        load();
      } else { syncUrl(); if (data) drawChart(); }
    }
  };
})();
