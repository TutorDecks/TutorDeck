// REV1: the pure logic of Money > Revenue (assets/js/centre-revenue-core.js). The figures come from centre_revenue (tests/sql/rev1_revenue_test.sql);
// this checks how the screen shapes them: the month it opens on, the five numbers, the chart's series, the tables' shares and totals, client view safety.
const test = require("node:test");
const assert = require("node:assert");
const fs = require("fs");
const path = require("path");
const R = require("../assets/js/centre-revenue-core.js");

function series(vals, end) {     // vals: [[invoiced, collected, pay], …] ending with `end`
  const out = []; let y = +end.slice(0, 4), m = +end.slice(5, 7) - vals.length + 1;
  vals.forEach((v) => { while (m < 1) { m += 12; y -= 1; } out.push({ month: y + "-" + String(m).padStart(2, "0") + "-01", invoiced_cents: v[0], collected_cents: v[1], tutor_pay_cents: v[2] }); m += 1; if (m > 12) { m = 1; y += 1; } });
  return out;
}
const pitchLike = {
  today: "2026-12-10", month: "2026-11-01", this_month: "2026-12-01", can_see_pay: true,
  series: series([[0, 0, 0], [0, 0, 0], [0, 0, 0], [0, 0, 0], [0, 0, 0], [0, 0, 0], [0, 0, 0], [0, 0, 0], [0, 0, 0], [0, 0, 0], [1273600, 0, 0], [1714775, 1183725, 0]], "2026-11-01"),
  summary: { invoiced_cents: 1714775, credited_cents: 0, invoices: 20, collected_cents: 1183725, tutor_pay_cents: 0, outstanding_cents: 301900, overdue_cents: 0, overdue_invoices: 0 },
  deposits: { received_cents: 288000, held_cents: 288000 },
  by_subject: [{ subject: "English", lessons: 95, invoiced_cents: 593350 }, { subject: "Math", lessons: 48, invoiced_cents: 264450 }, { subject: null, lessons: 1, invoiced_cents: 100 }],
  by_year: [{ year: "IB 1", students: 4, lessons: 20, invoiced_cents: 314500 }, { year: "Sec 4", students: 6, lessons: 38, invoiced_cents: 284625 }],
  by_tutor: [{ membership_id: "a", name: "Priscilla Wan", lessons_taught: 64, invoiced_cents: 403175, pay_cents: 131600 }, { membership_id: "b", name: null, lessons_taught: 0, invoiced_cents: 0, pay_cents: 2000 }]
};

test("the month it opens on: this month, unless nothing is invoiced yet and last month has invoices", () => {
  const fresh = { month: "2026-12-01", this_month: "2026-12-01", series: series([[100, 0, 0], [0, 50, 0]], "2026-12-01") };
  assert.strictEqual(R.openMonth(fresh, false), "2026-11-01");
  assert.strictEqual(R.openMonth(fresh, true), null, "a month the owner picked is kept");
  assert.strictEqual(R.openMonth({ ...fresh, series: series([[100, 0, 0], [5, 0, 0]], "2026-12-01") }, false), null, "this month already has invoices");
  assert.strictEqual(R.openMonth({ ...fresh, series: series([[0, 0, 0], [0, 0, 0]], "2026-12-01") }, false), null, "a brand-new centre stays on this month");
  assert.strictEqual(R.openMonth({ ...fresh, month: "2026-10-01" }, false), null, "not this month: nothing to switch");
  assert.strictEqual(R.openMonth(null, false), null);
});

test("the five numbers: invoiced net of credit notes, margin = collected − tutor pay, overdue never above outstanding", () => {
  const s = R.summary({ can_see_pay: true, summary: { invoiced_cents: 11500, credited_cents: 1000, invoices: 2, collected_cents: 4700, tutor_pay_cents: 5000, outstanding_cents: 6500, overdue_cents: 1000, overdue_invoices: 1 }, deposits: { received_cents: 4500, held_cents: 4500 } });
  assert.deepStrictEqual(s, { invoiced: 10500, invoicedGross: 11500, credited: 1000, invoices: 2, collected: 4700, outstanding: 6500, overdue: 1000, notYetDue: 5500, overdueInvoices: 1,
                              pay: 5000, margin: -300, depositsReceived: 4500, depositsHeld: 4500 });
  assert.strictEqual(R.summary({ can_see_pay: true, summary: { outstanding_cents: 100, overdue_cents: 900 } }).overdue, 100);
  const p = R.summary(pitchLike);
  assert.strictEqual(p.margin, 1183725, "pitch data, November: no pay run yet that month");
  assert.strictEqual(R.money(p.invoiced), "S$17,147.75");
});

test("no pay visibility: pay and margin are null, never 0 (and never guessed)", () => {
  const s = R.summary({ can_see_pay: false, summary: { collected_cents: 4700, tutor_pay_cents: 5000 } });
  assert.strictEqual(s.pay, null); assert.strictEqual(s.margin, null);
  assert.strictEqual(R.marginText(s), "");
  assert.strictEqual(R.chart({ can_see_pay: false, series: pitchLike.series }).pay, null);
  const t = R.table({ ...pitchLike, can_see_pay: false }, "tutor");
  assert.ok(t.rows.every((r) => r.pay === null) && t.total.pay === null);
});

test("the chart: twelve months, short labels with the year on the first bar and on January, cents kept whole", () => {
  const c = R.chart(pitchLike);
  assert.strictEqual(c.labels.length, 12);
  assert.strictEqual(c.labels[0], "Dec 25");
  assert.strictEqual(c.labels[1], "Jan 26");
  assert.strictEqual(c.labels[11], "Nov");
  assert.strictEqual(c.chosen, 11);
  assert.deepStrictEqual(c.invoiced.slice(10), [1273600, 1714775]);
  assert.ok(c.invoiced.every(Number.isInteger) && c.collected.every(Number.isInteger));
  assert.strictEqual(c.empty, false);
  assert.strictEqual(R.chart({ series: series([[0, 0, 0]], "2026-01-01") }).empty, true);
  assert.strictEqual(R.dollars(1714775), 17147.75);
});

test("shares are whole numbers that add up to 100", () => {
  assert.deepStrictEqual(R.shares([1, 1, 1]), [34, 33, 33]);
  assert.deepStrictEqual(R.shares([0, 0]), [0, 0]);
  assert.deepStrictEqual(R.shares([5, -5]), [100, 0]);
  for (const v of [[593350, 264450, 100], [1, 2, 3, 4, 5, 6, 7], [999, 1]]) assert.strictEqual(R.shares(v).reduce((a, b) => a + b, 0), 100);
});

test("breakdown tables: labels for missing names, totals, shares", () => {
  const s = R.table(pitchLike, "subject");
  assert.deepStrictEqual(s.rows.map((r) => r.label), ["English", "Math", "No subject"]);
  assert.strictEqual(s.total.cents, 857900); assert.strictEqual(s.total.lessons, 144); assert.strictEqual(s.total.share, 100);
  assert.strictEqual(s.rows.reduce((a, r) => a + r.share, 0), 100);
  const y = R.table(pitchLike, "year");
  assert.strictEqual(y.total.students, 10);
  const t = R.table(pitchLike, "tutor");
  assert.strictEqual(t.rows[1].label, "Former tutor");
  assert.strictEqual(t.total.pay, 133600);
  assert.strictEqual(R.table({}, "year").empty, true);
});

test("plain words", () => {
  assert.strictEqual(R.outstandingText({ outstanding: 0, invoices: 3 }), "All paid");
  assert.strictEqual(R.outstandingText({ outstanding: 0, invoices: 0 }), "Nothing invoiced");
  assert.strictEqual(R.outstandingText({ outstanding: 500, overdue: 0 }), "None overdue");
  assert.strictEqual(R.outstandingText({ outstanding: 500, overdue: 200, overdueInvoices: 1 }), "S$2.00 overdue (1 invoice)");
  assert.strictEqual(R.marginText({ margin: 900, collected: 1000, pay: 100 }), "90% of what was collected");
  assert.match(R.depositsText({ depositsReceived: 6000, depositsHeld: 12000 }), /not revenue.*S\$60\.00 received.*S\$120\.00 held/);
  assert.match(R.errorText({ message: "NOT_ALLOWED: x" }), /View revenue/);
  assert.match(R.errorText({ message: "NOT_FOUND" }), /aren’t an owner or staff/);
});

test("every amount the screen prints goes through Money.format (S$…), which Client view masks", () => {
  for (const c of [0, 5, 123456, -300]) assert.match(R.money(c), /^-?S\$\d/);
  const src = fs.readFileSync(path.join(__dirname, "../assets/js/centre-revenue.js"), "utf8");
  assert.doesNotMatch(src, /toFixed\(/, "no hand-made money strings in the page script");
  assert.match(src, /td:clientview/, "the page redraws (chart hidden) when Client view changes");
});
