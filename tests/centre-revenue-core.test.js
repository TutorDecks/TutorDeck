// Unit tests for assets/js/centre-revenue-core.js (the owner-only Revenue page): months, the chart series, the month's figures, notes, breakdown rows, errors.
const test = require("node:test");
const assert = require("node:assert/strict");
const R = require("../assets/js/centre-revenue-core.js");

test("months: valid, shifted across years, labelled", () => {
  assert.ok(R.validMonth("2026-12"));
  assert.ok(!R.validMonth("2026-13") && !R.validMonth("2026-1") && !R.validMonth(null) && !R.validMonth("2026-12-01"));
  assert.equal(R.shiftMonth("2026-12", 1), "2027-01");
  assert.equal(R.shiftMonth("2026-01", -1), "2025-12");
  assert.equal(R.shiftMonth("2026-05", -13), "2025-04");
  assert.equal(R.monthLabel("2026-11"), "November 2026");
  assert.equal(R.shortLabel("2026-11"), "Nov");
  assert.equal(R.shortLabel("2027-01"), "Jan 27");
  assert.equal(R.fromQuery("?id=x&month=2026-07"), "2026-07");
  assert.equal(R.fromQuery("?id=x&month=junk"), null);
});

test("margin percentage: one decimal, no trailing .0, empty when nothing was invoiced", () => {
  assert.equal(R.pct(5417), "54.2%");
  assert.equal(R.pct(5000), "50%");
  assert.equal(R.pct(-1250), "-12.5%");
  assert.equal(R.pct(null), "");
});

test("chart series: dollars per month, in order", () => {
  const s = R.series([{ month: "2026-10", invoiced_cents: 12345, collected_cents: 100, tutor_pay_cents: 5000 }, { month: "2026-11", invoiced_cents: 0, collected_cents: 0, tutor_pay_cents: 0 }]);
  assert.deepEqual(s.months, ["2026-10", "2026-11"]);
  assert.deepEqual(s.labels, ["Oct", "Nov"]);
  assert.deepEqual(s.invoiced, [123.45, 0]);
  assert.deepEqual(s.collected, [1, 0]);
  assert.deepEqual(s.pay, [50, 0]);
  assert.ok(R.hasAny([{ invoiced_cents: 0, collected_cents: 0, tutor_pay_cents: 1 }]));
  assert.ok(!R.hasAny([{ invoiced_cents: 0, collected_cents: 0, tutor_pay_cents: 0 }]) && !R.hasAny(null));
});

test("figures: five in order, money formatted, outstanding and a negative margin in the owed colour", () => {
  const f = R.figures({ invoiced_cents: 1200000, collected_cents: 1050000, tutor_pay_cents: 550000, margin_cents: 650000, margin_bp: 5417, outstanding_cents: 600000, invoices_owing: 2 });
  assert.deepEqual(f.map((x) => x.key), ["invoiced", "collected", "pay", "outstanding", "margin"]);
  assert.equal(f[0].value, "S$12,000.00");
  assert.equal(f[1].tone, "paid");
  assert.equal(f[3].tone, "owed");
  assert.equal(f[3].note, "2 invoices owing at month end");
  assert.equal(f[4].note, "54.2% of invoiced");
  assert.equal(f[4].tone, "");
  const g = R.figures({ invoiced_cents: 0, tutor_pay_cents: 500, margin_cents: -500, margin_bp: null, outstanding_cents: 0, invoices_owing: 0 });
  assert.equal(g[4].tone, "owed");
  assert.equal(g[4].note, "nothing invoiced");
  assert.equal(g[3].note, "nothing owing at month end");
  assert.equal(g[3].tone, "");
  assert.equal(R.figures({ outstanding_cents: 100, invoices_owing: 1 })[3].note, "1 invoice owing at month end");
});

test("notes: tutor pay switched off, lessons with no pay yet", () => {
  assert.deepEqual(R.notes({ tutor_pay_mode: "full", selected: { unpriced_lessons: 0 } }), []);
  assert.match(R.notes({ tutor_pay_mode: "off", selected: {} })[0], /not worked out/);
  assert.match(R.notes({ tutor_pay_mode: "report", selected: {} })[0], /not worked out/);
  assert.match(R.notes({ tutor_pay_mode: "full", selected: { unpriced_lessons: 1 } })[0], /^1 lesson this month has no tutor pay yet/);
  assert.match(R.notes({ tutor_pay_mode: "full", selected: { unpriced_lessons: 3 } })[0], /^3 lessons this month have/);
});

test("breakdown rows: labels, empty labels named, margin, bar share of the biggest", () => {
  const bd = { subject: [{ label: "Maths", lessons: 2, billed_cents: 9000, tutor_pay_cents: 3000 }, { label: "", lessons: 1, billed_cents: 3000, tutor_pay_cents: 4000 }],
               tutor: [{ label: "", no_tutor: true, lessons: 1, billed_cents: 0, tutor_pay_cents: 0 }] };
  const r = R.rows(bd, "subject");
  assert.equal(r[0].label, "Maths");
  assert.equal(r[0].sub, "2 lessons · tutor pay S$30.00");
  assert.equal(r[0].billed, "S$90.00");
  assert.equal(r[0].margin, "S$60.00");
  assert.equal(r[0].share, 100);
  assert.equal(r[1].label, "No subject");
  assert.ok(r[1].none && r[1].marginNegative);
  assert.equal(r[1].sub, "1 lesson · tutor pay S$40.00");
  assert.equal(r[1].share, 33);
  assert.equal(R.rows(bd, "tutor")[0].label, "No tutor");
  assert.equal(R.rows(bd, "tutor")[0].share, 0);
  assert.deepEqual(R.rows(bd, "year"), []);
  assert.deepEqual(R.rows(null, "subject"), []);
  assert.equal(R.rows(bd, "nonsense")[0].label, "Maths");
});

test("errors in plain words", () => {
  assert.equal(R.errorText({ message: "NOT_ALLOWED: only the centre owner can see revenue and margin" }), "Only the centre owner can see revenue and margin.");
  assert.match(R.errorText({ message: "NOT_FOUND" }), /aren’t its owner/);
  assert.ok(R.isMissing({ code: "PGRST202" }));
  assert.ok(!R.isMissing({ message: "NOT_FOUND" }));
});
