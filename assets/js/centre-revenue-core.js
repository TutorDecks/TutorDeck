// Centre Money > Revenue (REV1) page logic with no DOM and no network: which month to open, the five numbers, the chart's series and the breakdown tables.
// Used by assets/js/centre-revenue.js and unit-tested in tests/centre-revenue-core.test.js. The database works out every figure (db/migration_rev1_revenue.sql:
// centre_revenue); this file only shapes the answer for the screen. All amounts are whole cents: maths here is integer addition/subtraction only, formatting is
// Money.format (assets/js/money.js); months come from CentreMoneyCore (assets/js/centre-money-core.js), so nothing is forked.
(function (root, factory) {
  if (typeof module === "object" && module.exports) module.exports = factory(require("./money.js"), require("./centre-money-core.js"));
  else root.CentreRevenueCore = factory(root.Money, root.CentreMoneyCore);
})(typeof self !== "undefined" ? self : this, function (Money, CM) {
  "use strict";
  var SHORT = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"];

  function int(v) { var n = Number(v); return Number.isFinite(n) ? Math.round(n) : 0; }
  function intOrNull(v) { return v === null || v === undefined ? null : int(v); }
  function shortMonth(iso, withYear) { return SHORT[+iso.slice(5, 7) - 1] + (withYear ? " " + iso.slice(2, 4) : ""); }

  // The month to open with. Lessons are usually invoiced after the month ends, so on a fresh month with nothing invoiced yet the month that
  // just ended is the one worth looking at (only when the owner did not pick a month themselves).
  function openMonth(data, picked) {
    if (picked || !data || !Array.isArray(data.series) || data.series.length < 2) return null;
    if (data.month !== data.this_month) return null;
    var last = data.series[data.series.length - 1], before = data.series[data.series.length - 2];
    return int(last.invoiced_cents) === 0 && int(before.invoiced_cents) !== 0 ? before.month : null;
  }

  // The five numbers of the chosen month. pay / margin are null when this login may not see tutor pay.
  function summary(data) {
    var s = (data && data.summary) || {}, d = (data && data.deposits) || {};
    var invoiced = int(s.invoiced_cents) - int(s.credited_cents), collected = int(s.collected_cents);
    var pay = data && data.can_see_pay ? intOrNull(s.tutor_pay_cents) : null;
    var outstanding = int(s.outstanding_cents), overdue = Math.min(int(s.overdue_cents), outstanding);
    return {
      invoiced: invoiced, invoicedGross: int(s.invoiced_cents), credited: int(s.credited_cents), invoices: int(s.invoices),
      collected: collected, outstanding: outstanding, overdue: overdue, notYetDue: outstanding - overdue, overdueInvoices: int(s.overdue_invoices),
      pay: pay, margin: pay === null ? null : collected - pay,
      depositsReceived: int(d.received_cents), depositsHeld: int(d.held_cents)
    };
  }

  // The chart: twelve months ending with the chosen one. Values in whole dollars for the axis (Chart.js), cents kept for the tooltip.
  function chart(data) {
    var rows = (data && data.series) || [], pay = !!(data && data.can_see_pay);
    return {
      months: rows.map(function (r) { return r.month; }),
      labels: rows.map(function (r, i) { return shortMonth(r.month, i === 0 || r.month.slice(5, 7) === "01"); }),
      invoiced: rows.map(function (r) { return int(r.invoiced_cents); }),
      collected: rows.map(function (r) { return int(r.collected_cents); }),
      pay: pay ? rows.map(function (r) { return int(r.tutor_pay_cents); }) : null,
      quiet: rows.map(function (r) { return !int(r.invoiced_cents) && !int(r.collected_cents) && !int(r.tutor_pay_cents); }),   // months with nothing at all: no tutor-pay point (no line along the floor)
      chosen: rows.length - 1,
      empty: rows.every(function (r) { return !int(r.invoiced_cents) && !int(r.collected_cents) && !(pay && int(r.tutor_pay_cents)); })
    };
  }
  function dollars(cents) { return cents / 100; }

  // Whole-number shares that add up to exactly 100 (largest remainder), so a table's share column never reads 99% or 101%.
  function shares(values) {
    var total = values.reduce(function (a, v) { return a + Math.max(0, v); }, 0);
    if (!total) return values.map(function () { return 0; });
    var raw = values.map(function (v) { return Math.max(0, v) * 100 / total; }), out = raw.map(Math.floor);
    var left = 100 - out.reduce(function (a, v) { return a + v; }, 0);
    raw.map(function (v, i) { return { i: i, r: v - Math.floor(v) }; }).sort(function (a, b) { return b.r - a.r || a.i - b.i; })
       .slice(0, left).forEach(function (x) { out[x.i] += 1; });
    return out;
  }
  // A breakdown table: rows in the order the database gave (largest first), a share column and a total row.
  //   kind: "subject" | "year" | "tutor"
  function table(data, kind) {
    var key = { subject: "by_subject", year: "by_year", tutor: "by_tutor" }[kind];
    var list = (data && data[key]) || [], pay = !!(data && data.can_see_pay);
    var rows = list.map(function (r) {
      var label = kind === "subject" ? r.subject : kind === "year" ? r.year : r.name;
      return {
        label: label || (kind === "subject" ? "No subject" : kind === "year" ? "No year set" : "Former tutor"),
        lessons: int(kind === "tutor" ? r.lessons_taught : r.lessons), students: kind === "year" ? int(r.students) : null,
        cents: int(r.invoiced_cents), pay: kind === "tutor" && pay ? int(r.pay_cents) : null, share: 0
      };
    });
    var sh = shares(rows.map(function (r) { return r.cents; }));
    rows.forEach(function (r, i) { r.share = sh[i]; });
    var total = rows.reduce(function (t, r) {
      t.lessons += r.lessons; t.cents += r.cents; if (r.students !== null) t.students += r.students; if (r.pay !== null) t.pay += r.pay; return t;
    }, { label: "Total", lessons: 0, students: kind === "year" ? 0 : null, cents: 0, pay: kind === "tutor" && pay ? 0 : null, share: rows.length ? 100 : 0 });
    return { rows: rows, total: total, empty: !rows.length };
  }

  function money(c) { return Money.format(int(c)); }
  function marginText(s) {
    if (s.margin === null) return "";
    if (!s.collected && !s.pay) return "Nothing collected or paid out this month.";
    if (!s.collected) return "No money collected yet this month.";
    return Math.round(s.margin * 100 / s.collected) + "% of what was collected";
  }
  function outstandingText(s) {
    if (!s.outstanding) return s.invoices ? "All paid" : "Nothing invoiced";
    return s.overdue ? money(s.overdue) + " overdue" + (s.overdueInvoices ? " (" + s.overdueInvoices + " " + CM.plural(s.overdueInvoices, "invoice", "invoices") + ")" : "") : "None overdue";
  }
  function depositsText(s) {
    return "Refundable deposits are not revenue and are left out above: " + money(s.depositsReceived) + " received this month · " + money(s.depositsHeld) + " held for families today.";
  }
  function errorText(err) {
    var m = (err && err.message) || "";
    if (/NOT_ALLOWED/.test(m)) return "Revenue needs the “View revenue” permission. Ask the centre owner.";
    if (/NOT_FOUND/.test(m)) return "This centre doesn’t exist, or you aren’t an owner or staff member there.";
    if (/BAD_MONTH/.test(m)) return "Choose a month between 2000 and next year.";
    return CM.errorText(err);
  }

  return { shortMonth: shortMonth, openMonth: openMonth, summary: summary, chart: chart, dollars: dollars, shares: shares, table: table, money: money,
           marginText: marginText, outstandingText: outstandingText, depositsText: depositsText, errorText: errorText };
});
