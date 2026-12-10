// Centre Revenue page logic with no DOM and no network (owner-only revenue chart): months, the chart's series, the month's figures and the
// breakdown rows in plain words. Used by assets/js/centre-revenue.js and unit-tested in tests/centre-revenue-core.test.js.
// The database decides every number (db/migration_owner_revenue.sql: centre_owner_revenue); this file only words the answer. Amounts are whole cents.
(function (root, factory) {
  if (typeof module === "object" && module.exports) module.exports = factory(require("./money.js"));
  else root.CentreRevenueCore = factory(root.Money);
})(typeof self !== "undefined" ? self : this, function (Money) {
  "use strict";
  var MONTHS = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"];
  var DIMS = [{ id: "subject", label: "Subject", none: "No subject" }, { id: "year", label: "Year", none: "No year" }, { id: "tutor", label: "Tutor", none: "No tutor" }];

  function n(x) { var v = Number(x); return isFinite(v) ? v : 0; }
  function money(c) { return Money.format(n(c)); }
  function plural(k, a, b) { return k === 1 ? a : b; }

  // ---- months ("YYYY-MM") ----
  function validMonth(s) { return typeof s === "string" && /^\d{4}-(0[1-9]|1[0-2])$/.test(s); }
  function shiftMonth(s, k) {
    var y = +s.slice(0, 4), m = +s.slice(5, 7) - 1 + k;
    y += Math.floor(m / 12); m = ((m % 12) + 12) % 12;
    return y + "-" + (m < 9 ? "0" : "") + (m + 1);
  }
  function monthLabel(s) { return MONTHS[+s.slice(5, 7) - 1] + " " + s.slice(0, 4); }
  function shortLabel(s) { return MONTHS[+s.slice(5, 7) - 1].slice(0, 3) + (s.slice(5, 7) === "01" ? " " + s.slice(2, 4) : ""); }   // "Jan 26" marks a new year
  function fromQuery(search) { var m = new URLSearchParams(search || "").get("month"); return validMonth(m) ? m : null; }

  // a margin in basis points as a percentage with one decimal ("54.2%"); null = no invoicing that month
  function pct(bp) { return bp == null ? "" : (Math.round(n(bp) / 10) / 10).toFixed(1).replace(/\.0$/, "") + "%"; }

  // the chart: 12 months, dollars (Chart.js plots numbers, the tooltip formats them back)
  function series(months) {
    var m = months || [];
    return {
      months: m.map(function (x) { return x.month; }),
      labels: m.map(function (x) { return shortLabel(x.month); }),
      invoiced: m.map(function (x) { return n(x.invoiced_cents) / 100; }),
      collected: m.map(function (x) { return n(x.collected_cents) / 100; }),
      pay: m.map(function (x) { return n(x.tutor_pay_cents) / 100; })
    };
  }
  function hasAny(months) { return (months || []).some(function (x) { return n(x.invoiced_cents) || n(x.collected_cents) || n(x.tutor_pay_cents); }); }

  // the chosen month's figures, in the order the page shows them. tone: "" | "paid" (collected) | "owed" (outstanding, a negative margin)
  function figures(sel) {
    var s = sel || {}, margin = n(s.margin_cents);
    return [
      { key: "invoiced", label: "Invoiced", value: money(s.invoiced_cents), note: "before GST, less credit notes", tone: "" },
      { key: "collected", label: "Collected", value: money(s.collected_cents), note: "money received this month", tone: "paid" },
      { key: "pay", label: "Tutor pay", value: money(s.tutor_pay_cents), note: "earned for this month’s lessons", tone: "" },
      { key: "outstanding", label: "Outstanding", value: money(s.outstanding_cents),
        note: n(s.invoices_owing) ? n(s.invoices_owing) + " " + plural(n(s.invoices_owing), "invoice", "invoices") + " owing at month end" : "nothing owing at month end",
        tone: n(s.outstanding_cents) > 0 ? "owed" : "" },
      { key: "margin", label: "Margin", value: money(margin), note: s.margin_bp == null ? "nothing invoiced" : pct(s.margin_bp) + " of invoiced", tone: margin < 0 ? "owed" : "" }
    ];
  }

  // notes under the figures: what the numbers leave out
  function notes(r) {
    var out = [], s = (r && r.selected) || {};
    if (r && r.tutor_pay_mode && r.tutor_pay_mode !== "full") out.push("Tutor pay is not worked out at this centre (Centre settings › Tutor pay), so it shows as S$0.00 and the margin is the whole invoiced amount.");
    if (n(s.unpriced_lessons)) out.push(n(s.unpriced_lessons) + " " + plural(n(s.unpriced_lessons), "lesson this month has", "lessons this month have") + " no tutor pay yet (no rate, or waiting for a charge or an invoice). They count as S$0.00 until they do.");
    return out;
  }

  function dim(id) { return DIMS.filter(function (d) { return d.id === id; })[0] || DIMS[0]; }
  // one breakdown list: label (or "No subject" …), "3 lessons · tutor pay S$x", billed, margin, and its share of what was billed (for the bar)
  function rows(bd, id) {
    var d = dim(id), list = (bd && bd[d.id]) || [], top = list.reduce(function (a, x) { return Math.max(a, n(x.billed_cents)); }, 0);
    return list.map(function (x) {
      var billed = n(x.billed_cents), pay = n(x.tutor_pay_cents), margin = billed - pay;
      return { label: x.label ? String(x.label) : d.none, none: !x.label, lessons: n(x.lessons),
               sub: n(x.lessons) + " " + plural(n(x.lessons), "lesson", "lessons") + " · tutor pay " + money(pay),
               billed: money(billed), margin: money(margin), marginNegative: margin < 0, share: top > 0 ? Math.max(0, Math.round(billed * 100 / top)) : 0 };
    });
  }

  function errorText(err) {
    var m = (err && err.message) || "";
    if (/NOT_ALLOWED/.test(m)) return "Only the centre owner can see revenue and margin.";
    if (/NOT_FOUND/.test(m)) return "This centre doesn’t exist, or you aren’t its owner.";
    return m || "Something went wrong. Please try again.";
  }
  function isMissing(err) { return !!err && (err.code === "42883" || err.code === "PGRST202" || /Could not find the function|does not exist/i.test(err.message || "")); }

  return { MONTHS: MONTHS, DIMS: DIMS, money: money, validMonth: validMonth, shiftMonth: shiftMonth, monthLabel: monthLabel, shortLabel: shortLabel,
           fromQuery: fromQuery, pct: pct, series: series, hasAny: hasAny, figures: figures, notes: notes, rows: rows, errorText: errorText, isMissing: isMissing };
});
