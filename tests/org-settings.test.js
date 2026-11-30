// node --test tests/   — settings schema: defaults are valid, matches the database's checks, edge cases.
"use strict";
const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const S = require("../assets/js/org-settings.js");
const SQL = fs.readFileSync(require.resolve("../db/migration_org_foundation.sql"), "utf8");
const MONEY = fs.readFileSync(require.resolve("../db/migration_money_settings.sql"), "utf8");   // T4 S0: the replacement validator
const field = (path) => S.STEPS.flatMap((s) => s.fields).find((f) => f.path === path);
const MOVES = fs.readFileSync(require.resolve("../db/migration_tutor_moves.sql"), "utf8");   // T6 step 2: the validator that knows the tutor-editing options
const LINKP = fs.readFileSync(require.resolve("../db/migration_tutor_link_propose.sql"), "utf8");   // T6 steps 5-6: the validator that also knows request_expiry_days
const OWN = fs.readFileSync(require.resolve("../db/migration_tutor_own_lessons.sql"), "utf8");   // T6 step 2: the validator that knows the tutor-editing options
const CREDITS = fs.readFileSync(require.resolve("../db/migration_makeup_credits.sql"), "utf8");   // T18 step 4: the validator that knows the make-up credit options   // T6 step 2: the validator that knows the tutor-editing options
const PAST = fs.readFileSync(require.resolve("../db/migration_past_lessons.sql"), "utf8");
const LEAVE = fs.readFileSync(require.resolve("../db/migration_leave_centre.sql"), "utf8");   // T24c.5: the validator that also knows the two tutors.* leave settings
const B9FIX = fs.readFileSync(require.resolve("../db/migration_b9_fix.sql"), "utf8");   // B9-FIX D1: the validator that also knows billing.deposit.refund_started_by   // T3.10: the validator that knows lessons.backfill_allowed_days
const PAYOUT_SQL = fs.readFileSync(require.resolve("../db/migration_payout_permission.sql"), "utf8");

test("defaults are valid once named, for both presets", () => {
  for (const preset of ["centre", "solo"]) {
    const s = S.defaults(preset);
    s.profile.trading_name = "Test";
    assert.deepEqual(S.validate(s), [], preset);
  }
  assert.ok(S.validate(S.defaults("centre")).some((m) => /trading name/.test(m)));
});

test("payout default is 'after the parent has paid' (owner's rule)", () => {
  assert.equal(S.defaults("centre").tutor_pay.payable_when, "parent_paid");
});

test("every wizard step 1–10 exists, in order", () => {
  assert.deepEqual(S.STEPS.map((s) => s.n), [1, 2, 3, 4, 5, 6, 7, 8, 9, 10]);
  for (const st of S.STEPS) for (const f of st.fields) if (f.type !== "note" && f.type !== "group") assert.notEqual(S.get(S.defaults(), f.path), undefined, f.path + " has a default");
});

test("enums agree with org_validate_settings() in the migration", () => {
  const enumOf = (re) => (SQL.match(re) || [, ""])[1].match(/'([a-z_]+)'/g).map((x) => x.slice(1, -1)).sort();
  const opts = (path) => S.STEPS.flatMap((s) => s.fields).find((f) => f.path === path).options.map((o) => o[0]).sort();
  assert.deepEqual(opts("billing.model"), enumOf(/\{billing,model\}' not in \(([^)]*)\)/));
  assert.deepEqual(opts("tutor_pay.mode"), enumOf(/\{tutor_pay,mode\}' not in \(([^)]*)\)/));
  assert.deepEqual(opts("tutor_pay.payable_when"), enumOf(/\{tutor_pay,payable_when\}' not in \(([^)]*)\)/));
  assert.deepEqual(opts("invoicing.grouping"), enumOf(/\{invoicing,grouping\}' not in \(([^)]*)\)/));
  assert.deepEqual(opts("payments.modes"), enumOf(/\{payments,modes\}' \?\| array\[([^\]]*)\]/));
  assert.deepEqual(opts("lessons.attendance_by"), enumOf(/\{lessons,attendance_by\}' not in \(([^)]*)\)/));
  assert.deepEqual(opts("lessons.cancellations_marked_by"), enumOf(/\{lessons,cancellations_marked_by\}' not in \(([^)]*)\)/));
  assert.deepEqual(opts("lessons.compensation_entered_by"), enumOf(/\{lessons,compensation_entered_by\}' not in \(([^)]*)\)/));
  assert.deepEqual(opts("lessons.trials_flagged_by"), enumOf(/\{lessons,trials_flagged_by\}' not in \(([^)]*)\)/));
});

test("staff permissions agree with org_invite() and org_update_member() in the latest migration", () => {
  // the catalogue is checked in two places in db/migration_payout_permission.sql (invite and update); both must equal the JS list
  const lists = [...PAYOUT_SQL.matchAll(/where x not in \(([^)]*)\)/g)].map((m) => m[1].match(/'([a-z_]+)'/g).map((x) => x.slice(1, -1)).sort());
  assert.equal(lists.length, 2);
  const js = S.STAFF_PERMISSIONS.map((p) => p.key).sort();
  for (const l of lists) assert.deepEqual(js, l);
  // the first migration's list is the older catalogue: every name in it is still valid
  const old = SQL.match(/where x not in \(([^)]*)\)/)[1].match(/'([a-z_]+)'/g).map((x) => x.slice(1, -1));
  for (const k of old) assert.ok(js.includes(k), k + " must stay valid");
  assert.ok(js.includes("view_payout_details"));
});

test("validation catches bad values", () => {
  const s = S.defaults(); s.profile.trading_name = "X";
  s.profile.gst_registered = true; s.profile.gst_number = "";
  s.payments.modes = [];
  s.invoicing.generate.day = 31;
  s.billing.model = "barter";
  s.billing.one_off_fees.deposit_cents = 12.5;
  const e = S.validate(s).join(" | ");
  for (const want of [/GST registration/, /at least one way/, /1–28/, /Default billing model/, /Deposit amount must be a whole number/]) assert.match(e, want);
});

test("billing changes start next cycle; profile changes today; never back-dated", () => {
  const a = S.defaults(); a.profile.trading_name = "X";
  const b = JSON.parse(JSON.stringify(a)); b.profile.address = "1 Road";
  assert.equal(S.effectiveFrom(a, b, "2026-11-23"), "2026-11-23");
  const c = JSON.parse(JSON.stringify(a)); c.billing.model = "prepaid_packages";
  assert.equal(S.effectiveFrom(a, c, "2026-11-23"), "2026-12-01");
  assert.equal(S.effectiveFrom(a, c, "2026-12-31"), "2027-01-01");
});

test("stored older settings gain new keys without losing values", () => {
  const stored = { schema_version: 1, preset: "solo", profile: { trading_name: "Mine", invoice_prefix: "BM" }, payments: { modes: ["manual_paynow"] } };
  const s = S.withDefaults(stored);
  assert.equal(s.profile.invoice_prefix, "BM");
  assert.equal(s.profile.gst_rate_bp, 900);
  assert.equal(s.tutor_pay.mode, "off");           // solo preset default
  assert.deepEqual(s.payments.modes, ["manual_paynow"]);
});

test("settings nothing reads yet are marked soon, with help text (T18a, updated by T18 step 4)", () => {
  const fields = {};
  S.STEPS.forEach((st) => st.fields.forEach((f) => { fields[f.path] = f; }));
  // still unbuilt: prepaid-package warnings and the per-period limit (the make-up credit options themselves are built: see the T18-4 tests below)
  assert.equal(fields["billing.low_balance_credits"].soon, true);
  assert.equal(fields["billing.low_balance_credits"].help, "Warnings and limits for prepaid packages come in a later update.");
  assert.equal(fields["billing.makeups.per_period"].soon, true);
  assert.match(fields["billing.makeups.per_period"].help, /later update/);
  // the two old toggles are replaced by the credit options and are no longer offered
  assert.ok(!fields["billing.makeups.allowed"] && !fields["billing.makeups.uses_credit"], "the old makeup toggles are gone from the form");
  // built in T3 step 7: staff_generate_lessons skips whole-centre holidays when this is on (SQL tests: staff_slots_test.sql), so it is no longer "soon"
  assert.ok(!fields["calendar.skip_holidays"].soon);
  assert.match(fields["calendar.skip_holidays"].help, /Create lessons/);
  // saved values stay valid
  const s = S.defaults("centre"); s.profile.trading_name = "T";
  s.billing.makeups = { allowed: false, per_period: 5, uses_credit: true };
  s.calendar.skip_holidays = false;
  assert.deepEqual(S.validate(s), []);
});

// ---------------------------------------------------------------------------------------------------- T4 S0: centre money options
const ENUMS = ["tutor_pay.rate_model", "tutor_pay.percent_base", "tutor_pay.part_payments", "tutor_pay.cancelled_lessons", "tutor_pay.group_count",
  "billing.deposit.mode", "billing.deposit.due", "billing.deposit.waived_by", "billing.deposit.release", "billing.deposit.refund_approved_by",
  "billing.late_fee.repeat", "billing.late_fee.type", "billing.late_fee.show_as", "billing.late_fee.waived_by", "lessons.class_type"];
const BOOLS = ["billing.deposit.taxable", "billing.deposit.top_up", "billing.deposit.set_off_unpaid", "billing.deposit.final_month", "billing.trials.charged"];
const INTS = { "billing.deposit.percent_bp": [0, 10000], "billing.deposit.forfeit_notice_days": [0, 90], "billing.late_fee.percent_bp": [0, 10000],
  "billing.late_fee.after_days": [0, 365], "billing.late_fee.cap_cents": [0, 100000000], "billing.late_fee.amount_cents": [0, 100000000],
  "billing.one_off_fees.deposit_cents": [0, 100000000], "profile.next_invoice_number": [1, 999999999] };

test("T4 S0: every new choice has the same values in the form and in db/migration_money_settings.sql", () => {
  for (const path of ENUMS) {
    const key = path.replace(/\./g, ",");
    const m = MONEY.match(new RegExp("\\{" + key + "\\}' not in \\(([^)]*)\\)"));
    assert.ok(m, path + " is checked in the migration");
    const sql = m[1].match(/'([a-z_0-9]+)'/g).map((x) => x.slice(1, -1)).sort();
    assert.deepEqual(field(path).options.map((o) => o[0]).sort(), sql, path);
    assert.ok(field(path).options.some((o) => o[0] === S.get(S.defaults(), path)), path + " default is one of the options");
  }
});

test("T4 S0: every new yes/no and number has the same limits in the form and in the migration", () => {
  for (const b of BOOLS) assert.ok(MONEY.includes("'{" + b.replace(/\./g, ",") + "}'"), b + " is checked in the migration");
  for (const [path, [lo, hi]] of Object.entries(INTS)) {
    const re = new RegExp("\\('\\{" + path.replace(/\./g, ",") + "\\}', (\\d+), (\\d+),");
    const m = MONEY.match(re);
    assert.ok(m, path + " is checked in the migration");
    assert.deepEqual([+m[1], +m[2]], [lo, hi], path);
    const v = S.get(S.defaults(), path);
    assert.ok(Number.isInteger(v) && v >= lo && v <= hi, path + " default is inside its limits");
  }
  for (const b of BOOLS) assert.equal(typeof S.get(S.defaults(), b), "boolean", b);
});

test("T4 S0/S4/S6: trial, percentage-pay and the unbuilt deposit options are 'coming soon' until their step ships (honesty)", () => {
  const soonPaths = ["billing.trials.charged",
    "billing.deposit.top_up",
    "billing.deposit.set_off_unpaid", "billing.deposit.final_month"];
  for (const p of soonPaths) assert.equal(field(p).soon, true, p + " must be soon");
  // T4 S7: tutor rates, the pay list, percentage pay, held-until-paid and adjustments are built; bank-file payout is not (tutors seeing their own pay: S7b, below)
  for (const p of ["tutor_pay.mode", "tutor_pay.payable_when", "tutor_pay.rate_model", "tutor_pay.percent_base", "tutor_pay.part_payments", "tutor_pay.cancelled_lessons",
    "tutor_pay.group_count", "tutor_pay.rates_note", "tutor_pay.adjustments", "tutor_pay.cycle.cutoff_day", "tutor_pay.cycle.pay_day", "tutor_pay.tutors_see_own_pay"]) assert.ok(!field(p).soon, p + " is built in S7 / S7b");
  for (const k of ["mode", "rate_model", "part_payments"]) assert.ok(!(field("tutor_pay." + k).soonOptions || []).length, "tutor_pay." + k + " has no unbuilt option left");
  assert.deepEqual(field("tutor_pay.payout_method").soonOptions, ["bank_file"], "only the manual list is built; the bank file waits for the owner's bank");
  assert.ok(field("billing.deposit.due").soonOptions.includes("before_first_lesson"));
  // the sub-headings carry the same badge and say what is missing (the deposit heading is live from S4: it says what is still to come)
  for (const g of S.STEPS.flatMap((s) => s.fields).filter((f) => f.type === "group" && f.label !== "WhatsApp messages")) { if (g.label !== "Refundable deposit" && g.label !== "Late fees") assert.equal(g.soon, true, g.label); assert.match(g.help, /later update/); }
  // T4 S6: every late-fee option is built (proposals a person approves or waives); only "a line on the next invoice" is still to come
  for (const p of ["billing.late_fee.enabled", "billing.late_fee.repeat", "billing.late_fee.type", "billing.late_fee.amount_cents", "billing.late_fee.percent_bp", "billing.late_fee.after_days",
    "billing.late_fee.cap_cents", "billing.late_fee.show_as", "billing.late_fee.waived_by"]) assert.ok(!field(p).soon, p + " is built in S6");
  assert.deepEqual(field("billing.late_fee.show_as").soonOptions, ["next_invoice_line"], "the own-invoice placement is built; the line on the next invoice is not");
  assert.match(S.STEPS.flatMap((s) => s.fields).find((f) => f.type === "group" && f.label === "Late fees").help, /later update/);
  // T4 S4: what the invoice run now does with deposits is NOT 'soon'
  for (const p of ["billing.deposit.mode", "billing.one_off_fees.deposit_cents", "billing.deposit.percent_bp", "billing.deposit.taxable", "billing.deposit.due", "billing.deposit.waived_by"]) assert.ok(!field(p).soon, p + " is built in S4");
  // T4 S5: release, the forfeit notice and who approves a refund are built (refunds, family credit, keeping a deposit)
  for (const p of ["billing.deposit.release", "billing.deposit.forfeit_notice_days", "billing.deposit.refund_approved_by"]) assert.ok(!field(p).soon, p + " is built in S5");
  // the fixed amount is only asked for in fixed mode, the percentage only in percent mode
  const d = S.defaults("centre");
  d.billing.deposit.mode = "none"; assert.ok(!field("billing.one_off_fees.deposit_cents").show(d) && !field("billing.deposit.percent_bp").show(d));
  d.billing.deposit.mode = "fixed"; assert.ok(field("billing.one_off_fees.deposit_cents").show(d) && !field("billing.deposit.percent_bp").show(d));
  d.billing.deposit.mode = "percent_first_month"; assert.ok(!field("billing.one_off_fees.deposit_cents").show(d) && field("billing.deposit.percent_bp").show(d));
  // options that already work are not marked soon by accident
  for (const p of ["lessons.class_type", "profile.next_invoice_number", "billing.one_off_fees.registration_cents"]) assert.ok(!field(p).soon, p);
});

test("T4 S0: the defaults are the owner's rules", () => {
  const d = S.defaults("centre");
  assert.equal(d.billing.deposit.refund_approved_by, "owner");            // staff request, the owner approves
  assert.equal(d.billing.deposit.taxable, false);                         // a refundable deposit is not taxed when received
  assert.equal(d.billing.deposit.due, "with_first_invoice");
  assert.equal(d.billing.deposit.mode, "none");
  assert.equal(d.tutor_pay.percent_base, "billed_after_discounts");       // after discounts, before GST
  assert.equal(d.tutor_pay.part_payments, "after_full");                  // payable only when the invoice line is fully paid
  assert.equal(d.billing.late_fee.show_as, "own_invoice");               // a default must be something that is built
  assert.equal(d.billing.trials.charged, false);
  assert.equal(d.lessons.class_type, "both");                            // nothing changes for existing centres
});

test("T4 S0: percentages and notice periods are checked (a bad percent is refused)", () => {
  const ok = () => { const s = S.defaults(); s.profile.trading_name = "T"; return s; };
  const bad = (mut, want) => { const s = ok(); mut(s); assert.match(S.validate(s).join(" | "), want); };
  bad((s) => { s.billing.deposit.mode = "percent_first_month"; s.billing.deposit.percent_bp = 0; }, /Deposit percentage must be between 0\.01% and 100%/);
  bad((s) => { s.billing.deposit.mode = "percent_first_month"; s.billing.deposit.percent_bp = 10001; }, /Deposit percentage/);
  bad((s) => { s.billing.deposit.percent_bp = 10001; }, /Deposit percentage can't be over 100%/);
  bad((s) => { s.billing.deposit.forfeit_notice_days = 91; }, /Deposit notice must be 0–90/);
  bad((s) => { s.billing.late_fee.type = "percent"; s.billing.late_fee.percent_bp = 0; }, /Late fee percentage must be between 0\.01% and 100%/);
  bad((s) => { s.billing.late_fee.after_days = 366; }, /grace period must be 0–365/);
  bad((s) => { s.billing.deposit.mode = "tax_it"; }, /Deposit: pick an option/);
  bad((s) => { s.tutor_pay.rate_model = "per_minute"; }, /Pay rate: pick an option/);
  for (const mut of [(s) => { s.billing.deposit.mode = "percent_first_month"; s.billing.deposit.percent_bp = 5000; },
    (s) => { s.billing.deposit.mode = "percent_first_month"; s.billing.deposit.percent_bp = 1; },
    (s) => { s.billing.deposit.mode = "percent_first_month"; s.billing.deposit.percent_bp = 10000; },
    (s) => { s.billing.late_fee.type = "percent"; s.billing.late_fee.percent_bp = 500; s.billing.late_fee.after_days = 365; },
    (s) => { s.tutor_pay.rate_model = "percent_of_fee"; }]) { const s = ok(); mut(s); assert.deepEqual(S.validate(s), []); }
});

test("T4 S0: 1-to-1 centres don't see group-only options; group and both centres do", () => {
  const f = field("tutor_pay.group_count"), rm = field("tutor_pay.rate_model");
  const s = S.defaults("centre");
  for (const ct of ["both", "group"]) { s.lessons.class_type = ct; assert.equal(S.isVisible(f, s), true, ct); assert.ok(S.visibleOptions(rm, s).some((o) => o[0] === "per_student_lesson"), ct); }
  s.lessons.class_type = "one_to_one";
  assert.equal(S.isVisible(f, s), false);
  assert.ok(!S.visibleOptions(rm, s).some((o) => o[0] === "per_student_lesson"));
  assert.ok(S.visibleOptions(rm, s).some((o) => o[0] === "percent_of_fee"));
  s.tutor_pay.rate_model = "per_student_lesson";                                 // an already-saved choice is never hidden from its owner
  assert.ok(S.visibleOptions(rm, s).some((o) => o[0] === "per_student_lesson"));
  // fields that are not group-only are unaffected
  assert.equal(S.isVisible(field("billing.deposit.mode"), s), true);
});

test("T4 S0: settings saved before these options still load and validate (new keys come from the defaults)", () => {
  const stored = { schema_version: 1, preset: "centre", profile: { trading_name: "Old Centre", invoice_prefix: "OC", next_invoice_number: 41 },
    billing: { model: "prepaid_packages", late_fee: { enabled: true, amount_cents: 1500, after_days: 10 }, one_off_fees: { deposit_cents: 20000 } },
    tutor_pay: { mode: "full", rate_model: "per_student_lesson" }, payments: { modes: ["manual_paynow"] } };
  const s = S.withDefaults(stored);
  assert.equal(s.billing.late_fee.enabled, true); assert.equal(s.billing.late_fee.amount_cents, 1500); assert.equal(s.billing.late_fee.after_days, 10);
  assert.equal(s.billing.one_off_fees.deposit_cents, 20000); assert.equal(s.profile.next_invoice_number, 41);
  assert.equal(s.billing.late_fee.repeat, "once"); assert.equal(s.billing.deposit.mode, "none"); assert.equal(s.lessons.class_type, "both");
  assert.deepEqual(S.validate(s), []);
});

test("T4 S0: billing and pay changes (including the new options) start next cycle; class type applies today", () => {
  const a = S.defaults(); a.profile.trading_name = "X";
  const b = JSON.parse(JSON.stringify(a)); b.billing.deposit.mode = "fixed";
  assert.equal(S.effectiveFrom(a, b, "2026-11-26"), "2026-12-01");
  const c = JSON.parse(JSON.stringify(a)); c.lessons.class_type = "one_to_one";
  assert.equal(S.effectiveFrom(a, c, "2026-11-26"), "2026-11-26");
});

// ---------------------------------------------------------------------------------------------------- T3.9: assigned tutors follow a weekly slot
test("T3.9: 'a weekly slot adds its tutor to the student' is a setting: default on, built (not soon), and a yes/no the database reads as of today", () => {
  const fields = {};
  S.STEPS.forEach((st) => st.fields.forEach((f) => { fields[f.path] = f; }));
  const f = fields["lessons.auto_assign_tutors"];
  assert.ok(f, "the field exists in the wizard");
  assert.equal(f.type, "toggle", "a yes/no (no enum: the SQL treats a missing or non-boolean value as on)");
  assert.ok(!f.soon, "it is built (db/migration_slot_changes.sql, tests/sql/slot_changes_test.sql), so it is not marked soon");
  assert.match(f.help, /nobody is taken off/i);
  assert.strictEqual(S.defaults("centre").lessons.auto_assign_tutors, true, "default on");
  assert.strictEqual(S.defaults("solo").lessons.auto_assign_tutors, true);
  const s = S.defaults("centre"); s.profile.trading_name = "T"; s.lessons.auto_assign_tutors = false;
  assert.deepEqual(S.validate(s), [], "off is valid");
  // an older saved document without the key is still valid (the SQL reads a missing key as on)
  const old = S.defaults("centre"); old.profile.trading_name = "T"; delete old.lessons.auto_assign_tutors;
  assert.deepEqual(S.validate(old), []);
});

// ---- T6 step 2: tutors change their own lessons (db/migration_tutor_moves.sql)
test("T6.2: 'who edits the timetable' has the same values in the form and in the database; the old tutors_own is gone", () => {
  const sqlVals = (re) => MOVES.match(re)[1].match(/'([a-z_]+)'/g).map((x) => x.slice(1, -1)).sort();
  const f = field("lessons.timetable_editing");
  assert.deepEqual(f.options.map((x) => x[0]).sort(), sqlVals(/\{lessons,timetable_editing\}' not in \(([^)]*)\)/));
  assert.deepEqual(f.options.map((x) => x[0]).sort(), ["admin_only", "tutors_direct", "tutors_propose"]);
  assert.ok(!f.options.some((x) => x[0] === "tutors_own"), "tutors_own is renamed");
  assert.ok(!(f.soonOptions || []).length, "T6.4: asking-for-approval is built, so nothing in the list is marked soon");
  assert.equal(S.get(S.defaults("centre"), "lessons.timetable_editing"), "admin_only");
  assert.equal(S.get(S.defaults("solo"), "lessons.timetable_editing"), "admin_only");
});

test("T6.2: notify_family has the same values in the form and in the database, default list_for_admin", () => {
  const sql = MOVES.match(/\{lessons,notify_family\}' not in \(([^)]*)\)/)[1].match(/'([a-z_]+)'/g).map((x) => x.slice(1, -1)).sort();
  assert.deepEqual(field("lessons.notify_family").options.map((x) => x[0]).sort(), sql);
  assert.equal(S.get(S.defaults(), "lessons.notify_family"), "list_for_admin");
  assert.ok(!field("lessons.notify_family").soon && !(field("lessons.notify_family").soonOptions || []).length, "the in-app list is built, so nothing here is marked soon");
});

test("T6.2: the six switches: all built by T6.4; every switch is a yes/no in the database", () => {
  const sw = ["postpone", "cancel", "weekly_slots", "generate", "one_off", "link"];
  for (const k of sw) {
    assert.ok(MOVES.includes("'{lessons,tutors_edit," + k + "}'"), k + " is validated in the migration");
    assert.equal(typeof S.get(S.defaults(), "lessons.tutors_edit." + k), "boolean", k);
  }
  for (const k of sw) assert.ok(!field("lessons.tutors_edit." + k).soon, k + " is built");
  // the defaults the form starts from are the ones the database assumes for a missing key (postpone on, cancel off)
  assert.equal(S.get(S.defaults(), "lessons.tutors_edit.postpone"), true);
  assert.equal(S.get(S.defaults(), "lessons.tutors_edit.cancel"), false);
  assert.match(MOVES, /tutors_edit,postpone\}'\)::boolean, true\)/);
  assert.match(MOVES, /tutors_edit,cancel\}'\)::boolean, false\)/);
});

test("T6.3: one_off, weekly_slots and generate are built, off by default in the form AND in the database, and each is a yes/no the validator already checks", () => {
  for (const k of ["one_off", "weekly_slots", "generate"]) {
    assert.equal(S.get(S.defaults(), "lessons.tutors_edit." + k), false, k + " starts off in the form");
    assert.ok(!field("lessons.tutors_edit." + k).soon, k + " is built");
    assert.ok(MOVES.includes("'{lessons,tutors_edit," + k + "}'"), k + " is validated");
  }
  assert.match(OWN, /\(cfg #>> array\['lessons', 'tutors_edit', p_switch\]\)::boolean, false\)/, "a missing switch means off in the database too");
  for (const k of ["one_off", "weekly_slots", "generate"]) assert.ok(OWN.includes("'" + k + "'"), k + " is read by the new functions");
  assert.ok(!field("lessons.tutors_edit.link").soon, "T6.4: the online link switch is built");
  assert.equal(S.get(S.defaults(), "lessons.tutors_edit.link"), false, "and off by default");
  assert.match(LINKP, /'link'\) then 'set the online lesson link'|when 'link' then 'set the online lesson link'/, "the database knows the link switch");
  assert.match(LINKP, /p_switch not in \('one_off', 'weekly_slots', 'generate', 'link'\)/, "and reads it like the others");
});

test("T6.4: request_expiry_days is the same in the form and in the database (1-90, default 14), shown only when tutors ask", () => {
  assert.equal(S.get(S.defaults(), "lessons.request_expiry_days"), 14);
  assert.match(LINKP, /\{lessons,request_expiry_days\}/);
  assert.match(LINKP, /between 1 and 90/);
  assert.match(LINKP, /request_expiry_days\}'\)::int, 14\)/, "the database default is the form default");
  const sFor = (mode) => { const s = S.defaults("centre"); s.lessons.timetable_editing = mode; return s; };
  assert.equal(S.isVisible(field("lessons.request_expiry_days"), sFor("admin_only")), false);
  assert.equal(S.isVisible(field("lessons.request_expiry_days"), sFor("tutors_direct")), false, "direct centres have no requests");
  assert.equal(S.isVisible(field("lessons.request_expiry_days"), sFor("tutors_propose")), true);
  const ok = () => { const s = S.defaults(); s.profile.trading_name = "T"; return s; };
  for (const v of [0, 91, -1, 1.5]) { const s = ok(); s.lessons.request_expiry_days = v; assert.match(S.validate(s).join(" | "), /A request must wait 1.90 days/, String(v)); }
  for (const v of [1, 14, 90]) { const s = ok(); s.lessons.request_expiry_days = v; assert.deepEqual(S.validate(s), [], String(v)); }
  const old = S.withDefaults({ schema_version: 1, preset: "centre", profile: { trading_name: "Old" }, lessons: { timetable_editing: "tutors_propose" } });
  assert.equal(old.lessons.request_expiry_days, 14, "settings saved before this load with 14 days");
  assert.ok(!(field("lessons.request_expiry_days").soon), "built, not soon");
});

test("T6.2: the limits are the same in the form and in the database, and the defaults are the owner's (24 hours, no limit)", () => {
  for (const [path, key, lo, hi] of [["lessons.min_notice_hours", "min_notice_hours", 0, 168], ["lessons.max_changes_per_month", "max_changes_per_month", 0, 500]]) {
    const m = MOVES.match(new RegExp("\\('\\{lessons," + key + "\\}', (\\d+), (\\d+),"));
    assert.ok(m, path + " is checked in the migration");
    assert.deepEqual([+m[1], +m[2]], [lo, hi], path);
  }
  assert.equal(S.get(S.defaults(), "lessons.min_notice_hours"), 24);
  assert.equal(S.get(S.defaults(), "lessons.max_changes_per_month"), 0);
  assert.match(MOVES, /min_notice_hours\}'\)::int, 24\)/);
  assert.match(MOVES, /max_changes_per_month\}'\)::int, 0\)/);
  const ok = () => { const s = S.defaults(); s.profile.trading_name = "T"; return s; };
  for (const [k, v, want] of [["min_notice_hours", 169, /Notice before a tutor/], ["min_notice_hours", -1, /Notice before a tutor|whole number/], ["min_notice_hours", 1.5, /Notice before a tutor|whole number/],
    ["max_changes_per_month", 501, /Changes per tutor per month/], ["max_changes_per_month", -2, /Changes per tutor per month|whole number/]]) {
    const s = ok(); s.lessons[k] = v; assert.match(S.validate(s).join(" | "), want, k + "=" + v);
  }
  for (const [k, v] of [["min_notice_hours", 0], ["min_notice_hours", 168], ["max_changes_per_month", 0], ["max_changes_per_month", 500]]) {
    const s = ok(); s.lessons[k] = v; assert.deepEqual(S.validate(s), [], k + "=" + v);
  }
});

test("T6.2: the switches and limits show only when tutors may change lessons; settings saved before this load with the defaults", () => {
  const s = S.defaults("centre");
  const paths = ["lessons.tutors_edit.postpone", "lessons.tutors_edit.cancel", "lessons.tutors_edit.weekly_slots", "lessons.min_notice_hours", "lessons.max_changes_per_month", "lessons.notify_family"];
  for (const p of paths) assert.equal(S.isVisible(field(p), s), false, p + " hidden while admin_only");
  s.lessons.timetable_editing = "tutors_direct";
  for (const p of paths) assert.equal(S.isVisible(field(p), s), true, p + " shown for tutors_direct");
  const old = S.withDefaults({ schema_version: 1, preset: "centre", profile: { trading_name: "Old" }, lessons: { attendance_by: "admin" } });
  assert.equal(old.lessons.timetable_editing, "admin_only"); assert.equal(old.lessons.min_notice_hours, 24); assert.equal(old.lessons.tutors_edit.postpone, true);
  assert.deepEqual(S.validate(old), []);
  assert.equal(S.effectiveFrom(S.defaults(), Object.assign(S.defaults(), { lessons: Object.assign({}, S.defaults().lessons, { timetable_editing: "tutors_direct" }) }), "2026-11-26"), "2026-11-26", "a process rule applies today");
});
// ---------------------------------------------------------------- T33 I1: "billing starts from"
test("billing.starts_from: in the wizard, empty by default, validated like the database", () => {
  const f = S.STEPS.flatMap((s) => s.fields).find((x) => x.path === "billing.starts_from");
  assert.ok(f && f.type === "date" && !f.soon, "a real (not 'soon') date field in the billing step");
  assert.equal(S.STEPS.find((st) => st.fields.includes(f)).id, "billing");
  assert.equal(S.defaults("centre").billing.starts_from, "");
  assert.equal(S.defaults("solo").billing.starts_from, "");
  const mk = (v) => { const s = S.defaults(); s.profile.trading_name = "X"; s.billing.starts_from = v; return S.validate(s); };
  assert.deepEqual(mk(""), []); assert.deepEqual(mk("2026-12-01"), []); assert.deepEqual(mk("2020-01-01"), []); assert.deepEqual(mk("2100-01-01"), []);
  for (const bad of ["2026-13-01", "2026-02-30", "01/12/2026", "2026-1-1", "tomorrow", 20261201, "2019-12-31", "2100-01-02"]) assert.ok(mk(bad).some((m) => /Billing starts from/.test(m)), "refused: " + bad);
  // the database refuses the same values (migration_import.sql, org_validate_settings)
  const sql = fs.readFileSync(require.resolve("../db/migration_import.sql"), "utf8");
  assert.match(sql, /\{billing,starts_from\}/); assert.match(sql, /2020-01-01/); assert.match(sql, /2100-01-01/);
  assert.match(sql, /\^\[0-9\]\{4\}-\[0-9\]\{2\}-\[0-9\]\{2\}\$/);
});
test("billing.starts_from is a billing setting: a change applies from the next cycle, never back-dated", () => {
  const a = S.defaults(); a.profile.trading_name = "X"; const b = JSON.parse(JSON.stringify(a)); b.billing.starts_from = "2026-12-01";
  assert.equal(S.effectiveFrom(a, b, "2026-11-23"), "2026-12-01");
  assert.equal(S.display({ type: "date" }, ""), "—"); assert.equal(S.display({ type: "date" }, "2026-12-01"), "2026-12-01");
});
test("the migration's settings check keeps every other rule of the original (nothing was loosened)", () => {
  const sql = fs.readFileSync(require.resolve("../db/migration_import.sql"), "utf8"), orig = SQL;
  for (const re of [/\{billing,model\}' not in \(([^)]*)\)/, /\{tutor_pay,mode\}' not in \(([^)]*)\)/, /\{tutor_pay,payable_when\}' not in \(([^)]*)\)/, /\{invoicing,grouping\}' not in \(([^)]*)\)/,
                    /\{lessons,attendance_by\}' not in \(([^)]*)\)/, /\{lessons,cancellations_marked_by\}' not in \(([^)]*)\)/, /\{lessons,compensation_entered_by\}' not in \(([^)]*)\)/, /\{lessons,trials_flagged_by\}' not in \(([^)]*)\)/, /\{payments,modes\}' \?\| array\[([^\]]*)\]/])
    assert.equal((sql.match(re) || [])[1], (orig.match(re) || [])[1], String(re));
});
// ---------------------------------------------------------------------------------------------------- T34: bank statement matching options
const STMT = fs.readFileSync(require.resolve("../db/migration_statement_matching.sql"), "utf8");
test("T34: the statement options have the same values and limits in the form and in db/migration_statement_matching.sql", () => {
  const enumOf = (key) => { const m = STMT.match(new RegExp("\\{" + key + "\\}' not in \\(([^)]*)\\)")); assert.ok(m, key + " is checked in the migration"); return m[1].match(/'([A-Za-z_]+)'/g).map((x) => x.slice(1, -1)).sort(); };
  assert.deepEqual(field("payments.statement.auto_confirm").options.map((o) => o[0]).sort(), enumOf("payments,statement,auto_confirm"));
  assert.deepEqual(field("payments.statement_bank").options.map((o) => o[0]).sort(), enumOf("payments,statement_bank"));
  assert.ok(STMT.includes("between 0 and 30") && STMT.includes("between 0 and 365"), "the two windows have the limits 0-30 and 0-365 in the migration");
  const d = S.defaults();
  assert.equal(d.payments.statement.auto_confirm, "exact_only", "default: the plan's recommendation");
  assert.equal(d.payments.statement.window_before_days, 7); assert.equal(d.payments.statement.window_after_days, 90);
  assert.equal(d.payments.statement_bank, "custom", "the default bank is the one that works");
  assert.ok(field("payments.statement.auto_confirm").options.some((o) => o[0] === d.payments.statement.auto_confirm));
});

test("T34: statement matching is switched on only where it works: custom columns yes, the three banks 'coming soon'", () => {
  assert.ok(!(field("payments.modes").soonOptions || []).includes("statement_matching"), "matching itself is built");
  assert.deepEqual(field("payments.statement_bank").soonOptions.sort(), ["DBS", "OCBC", "UOB"]);
  assert.ok(!field("payments.statement_bank").soon, "the field is live (custom works)");
  assert.ok(!field("payments.statement_bank").soonOptions.includes(S.defaults().payments.statement_bank), "the default is not a 'coming soon' option");
  for (const p of ["payments.statement.auto_confirm", "payments.statement.window_before_days", "payments.statement.window_after_days"]) assert.ok(!field(p).soon, p + " is built");
  const s = S.defaults(); assert.equal(field("payments.statement.auto_confirm").show(s), false, "hidden while matching is not switched on");
  s.payments.modes = ["manual_paynow", "statement_matching"]; assert.equal(field("payments.statement.auto_confirm").show(s), true);
});

test("T34: every value of the statement options is accepted and a wrong one refused (the form's twin of org_validate_settings)", () => {
  const ok = () => { const s = S.defaults(); s.profile.trading_name = "T"; return s; };
  for (const v of ["exact_only", "never"]) { const s = ok(); s.payments.statement.auto_confirm = v; assert.deepEqual(S.validate(s), [], v); }
  for (const v of [0, 30]) { const s = ok(); s.payments.statement.window_before_days = v; assert.deepEqual(S.validate(s), [], "before " + v); }
  for (const v of [0, 365]) { const s = ok(); s.payments.statement.window_after_days = v; assert.deepEqual(S.validate(s), [], "after " + v); }
  const bad = (mut, want) => { const s = ok(); mut(s); assert.match(S.validate(s).join(" | "), want); };
  bad((s) => { s.payments.statement.auto_confirm = "always"; }, /Pick how matched payments are confirmed/);
  bad((s) => { s.payments.statement.window_before_days = 31; }, /0–30/); bad((s) => { s.payments.statement.window_before_days = -1; }, /0–30/);
  bad((s) => { s.payments.statement.window_after_days = 366; }, /0–365/); bad((s) => { s.payments.statement.window_after_days = 1.5; }, /0–365/);
  const old = ok(); delete old.payments.statement; assert.deepEqual(S.validate(old), [], "settings saved before this still pass");
});

// ---------------------------------------------------------------- family emails (T7.3)
const EMAIL_SQL = fs.readFileSync(require.resolve("../db/migration_invoice_email.sql"), "utf8");
test("email options: every value of every option is in the wizard and in the database validator", () => {
  const f = (p) => field(p);
  assert.deepEqual(f("email.mode").options.map((o) => o[0]).sort(), ["auto_on_issue", "off", "staff_send"]);
  assert.match(EMAIL_SQL, /s#>>'\{email,mode\}' not in \('off','staff_send','auto_on_issue'\)/);
  for (const p of ["email.receipts", "email.late_fee_notice", "email.reminders.enabled"]) assert.equal(f(p).type, "toggle", p);
  for (const p of ["email.reminders.first_after_days", "email.reminders.repeat_days", "email.reminders.max_count", "email.daily_cap", "email.per_hour"]) assert.ok(f(p), p);
  for (const k of ["invoice", "receipt", "reminder", "late_fee"]) { assert.equal(f("email.templates." + k + ".subject").type, "text"); assert.equal(f("email.templates." + k + ".body").type, "textarea"); }
  assert.ok(!f("invoicing.delivery.email") && !f("invoicing.reminders.enabled"), "the old 'coming soon' placeholders are gone");
  for (const p of ["email.mode", "email.receipts", "email.reminders.enabled", "email.daily_cap", "email.templates.invoice.body"]) assert.ok(!f(p).soon, p + " is built, so it is not marked soon");
});
test("email options: defaults are OFF, valid, and the other options are hidden until email is switched on", () => {
  const s = S.defaults("centre"); s.profile.trading_name = "X";
  assert.equal(s.email.mode, "off"); assert.deepEqual(S.validate(s), []);
  assert.ok(!S.isVisible(field("email.receipts"), s) && !S.isVisible(field("email.daily_cap"), s) && S.isVisible(field("email.mode"), s));
  s.email.mode = "staff_send";
  assert.ok(S.isVisible(field("email.receipts"), s) && S.isVisible(field("email.daily_cap"), s) && !S.isVisible(field("email.reminders.first_after_days"), s));
  s.email.reminders.enabled = true;
  assert.ok(S.isVisible(field("email.reminders.first_after_days"), s) && S.isVisible(field("email.reminders.max_count"), s));
  for (const mode of ["off", "staff_send", "auto_on_issue"]) { const t = S.defaults("centre"); t.profile.trading_name = "X"; t.email.mode = mode; assert.deepEqual(S.validate(t), [], mode); }
});
test("email options: the same ranges as the database (both edges), wording rules, and the link requirement", () => {
  const bad = (mutate) => { const s = S.defaults("centre"); s.profile.trading_name = "X"; s.email.mode = "staff_send"; mutate(s); return S.validate(s).join(" | "); };
  for (const [path, lo, hi] of [["first_after_days", 1, 90], ["repeat_days", 0, 90], ["max_count", 1, 10]]) {
    assert.equal(bad((s) => { s.email.reminders[path] = lo; }), "", path + " low edge"); assert.equal(bad((s) => { s.email.reminders[path] = hi; }), "", path + " high edge");
    assert.notEqual(bad((s) => { s.email.reminders[path] = lo - 1; }), "", path + " below"); assert.notEqual(bad((s) => { s.email.reminders[path] = hi + 1; }), "", path + " above");
  }
  for (const p of ["daily_cap", "per_hour"]) { assert.equal(bad((s) => { s.email[p] = 1; }), ""); assert.equal(bad((s) => { s.email[p] = 300; }), ""); assert.notEqual(bad((s) => { s.email[p] = 0; }), ""); assert.notEqual(bad((s) => { s.email[p] = 301; }), ""); }
  assert.match(bad((s) => { s.email.mode = "sometimes"; }), /pick an option/);
  assert.match(bad((s) => { s.email.receipts = "yes"; }), /yes or no/);
  assert.match(bad((s) => { s.email.templates.invoice.body = "Hi {nam}"; }), /can only use/);
  assert.match(bad((s) => { s.email.templates.receipt.subject = "x".repeat(121); }), /too long/);
  assert.equal(bad((s) => { s.email.templates.receipt.subject = "x".repeat(120); s.email.templates.reminder.body = "y".repeat(1000); }), "");
  assert.match(bad((s) => { s.invoicing.delivery.share_link = false; }), /needs the shareable invoice link/);
  const off = S.defaults("centre"); off.profile.trading_name = "X"; off.invoicing.delivery.share_link = false; assert.deepEqual(S.validate(off), [], "with email off the link may be off");
  // the database repeats every one of these
  for (const [p, lo, hi] of [["{email,reminders,first_after_days}", 1, 90], ["{email,reminders,repeat_days}", 0, 90], ["{email,reminders,max_count}", 1, 10], ["{email,daily_cap}", 1, 300], ["{email,per_hour}", 1, 300]])
    assert.ok(EMAIL_SQL.includes("('" + p + "', " + lo + ", " + hi + ","), p);
});
test("email options: they apply today (not from the next billing cycle) and old stored settings gain them", () => {
  const a = S.defaults("centre"); a.profile.trading_name = "X"; const b = JSON.parse(JSON.stringify(a)); b.email.mode = "auto_on_issue"; b.email.reminders.enabled = true;
  assert.equal(S.effectiveFrom(a, b, "2026-11-23"), "2026-11-23");
  const old = S.withDefaults({ schema_version: 1, preset: "centre", profile: { trading_name: "Old" }, invoicing: { grouping: "family", delivery: { email: false, share_link: true }, reminders: { enabled: false, schedule: [-3, 0, 7] } } });
  assert.equal(old.email.mode, "off"); assert.equal(old.email.daily_cap, 200); assert.deepEqual(S.validate(old), []);
});

// ---- T18 step 4: make-up credits (db/migration_makeup_credits.sql, tests/sql/makeup_credits_test.sql)
test("T18-4: every make-up credit choice has the same values in the form and in the database, with a default that is one of them", () => {
  const sqlVals = (key) => CREDITS.match(new RegExp("\\{" + key + "\\}' not in \\(([^)]*)\\)"))[1].match(/'([a-z_]+)'/g).map((x) => x.slice(1, -1)).sort();
  const want = { "rule": ["none", "one_per_missed"], "earn_absences": ["all_missed", "none", "notice_and_late", "notice_only"], "earn_tutor_cancel": ["automatic", "staff_decide"],
    "grant_by": ["manage_timetable", "owner"], "book_by": ["manage_timetable", "owner"], "makeup_price": ["free", "if_missed_not_charged"] };
  for (const [k, vals] of Object.entries(want)) {
    const path = "billing.credits." + k, f = field(path);
    assert.deepEqual(f.options.map((o) => o[0]).sort(), sqlVals("billing,credits," + k), path + " matches the database");
    assert.deepEqual(f.options.map((o) => o[0]).sort(), vals, path);
    assert.ok(f.options.some((o) => o[0] === S.get(S.defaults("centre"), path)), path + " default is one of the options");
    assert.ok(!f.soon && !(f.soonOptions || []).length, path + " is built: nothing 'coming soon' in it");
  }
  assert.ok(CREDITS.includes("'{billing,credits,earn_holiday}'") || CREDITS.includes("{billing,credits,earn_holiday}"), "earn_holiday is checked in the migration");
  assert.equal(typeof S.get(S.defaults("centre"), "billing.credits.earn_holiday"), "boolean");
  assert.equal(field("billing.credits.earn_holiday").type, "toggle"); assert.ok(!field("billing.credits.earn_holiday").soon);
});

test("B8-FIX F6: trial lessons never earn credits is a FIXED rule: there is no earn_trials setting (owner 2026-11-28)", () => {
  assert.equal(S.FIELDS ? S.FIELDS.some((f) => f.path === "billing.credits.earn_trials") : false, false);
  assert.equal("earn_trials" in S.defaults("centre").billing.credits, false);
  const B8 = fs.readFileSync(require.resolve("../db/migration_b8_fix.sql"), "utf8");
  assert.doesNotMatch(B8, /earn_trials/);
  assert.match(B8, /coalesce\(l\.trial, false\) then return/);
});

test("T18-4: the defaults are the owner's decisions: one missed lesson = one credit, notice only, tutor cancel is a staff decision, holidays no, never expires, free make-up", () => {
  const d = S.defaults("centre");
  assert.deepEqual(d.billing.credits, { rule: "one_per_missed", earn_absences: "notice_only", earn_tutor_cancel: "staff_decide", earn_holiday: false, grant_by: "manage_timetable", book_by: "manage_timetable", makeup_price: "free" });
  assert.equal(d.billing.credit_expiry_days, 0, "credits never expire by default");
  assert.deepEqual(S.validate(Object.assign(S.defaults("centre"), { profile: Object.assign({}, d.profile, { trading_name: "T" }) })), []);
});

test("T18-4: credit expiry has the same limits in the form and in the database, and is built (not 'soon')", () => {
  const m = CREDITS.match(/\{billing,credit_expiry_days\}[^\n]*\n[^\n]*between (\d+) and (\d+)/);
  assert.ok(m, "the limits are in the migration"); assert.deepEqual([+m[1], +m[2]], [0, 3650]);
  const f = field("billing.credit_expiry_days");
  assert.ok(!f.soon, "built"); assert.equal(f.type, "days");
  assert.match(f.help, /last day/);
});

test("T18-4: the credit options appear only while credits are on, and the tutor never has an option", () => {
  const on = S.defaults("centre"), off = S.defaults("centre"); off.billing.credits.rule = "none";
  for (const k of ["earn_absences", "earn_tutor_cancel", "earn_holiday", "makeup_price", "grant_by", "book_by"]) {
    const f = field("billing.credits." + k);
    assert.equal(f.show(on), true, k + " shown when credits are on"); assert.equal(f.show(off), false, k + " hidden when credits are off");
  }
  assert.equal(field("billing.credit_expiry_days").show(off), false);
  assert.equal(field("billing.credits.rule").show, undefined, "the rule itself is always shown");
  for (const k of ["grant_by", "book_by"]) assert.ok(!field("billing.credits." + k).options.some((o) => /tutor/i.test(o[0])), "no tutor value in " + k);
  assert.match(field("billing.credits.book_by").help, /Tutors never/);
  // a centre that saved before this existed gets the new keys filled in, not an error
  const old = S.defaults("centre"); delete old.billing.credits;
  const filled = S.withDefaults(old, "centre"); assert.equal(filled.billing.credits.rule, "one_per_missed");
});

test("T18-4: the copy never promises what is not built and never shows a price", () => {
  for (const k of ["rule", "earn_absences", "earn_tutor_cancel", "earn_holiday", "makeup_price", "grant_by", "book_by"]) {
    const f = field("billing.credits." + k), text = [f.label, f.help || ""].concat((f.options || []).map((o) => o[1])).join(" ");
    assert.doesNotMatch(text, /coming soon|later update|S\$/i, k);
  }
});

test("T3.10: staff add past lessons: lessons.backfill_allowed_days has the same range in the form and in the database, default 31, 0 = off", () => {
  const m = PAST.match(/\{lessons,backfill_allowed_days\}'[\s\S]*?\(v#>>'\{\}'\)::bigint between (\d+) and (\d+)/);
  assert.ok(m, "the range is checked in the migration");
  assert.deepEqual([+m[1], +m[2]], [0, 366]);
  assert.match(PAST, /lessons,backfill_allowed_days\}'\)::int, 31\)/, "the plan reads a missing key as 31");
  assert.equal(S.get(S.defaults(), "lessons.backfill_allowed_days"), 31);
  const f = field("lessons.backfill_allowed_days");
  assert.ok(f && f.type === "number" && !f.soon, "it is a built number field, not marked soon");
  const ok = () => { const s = S.defaults(); s.profile.trading_name = "T"; return s; };
  for (const v of [-1, 367, 1.5, 1e9]) { const s = ok(); s.lessons.backfill_allowed_days = v; assert.match(S.validate(s).join(" | "), /Days staff may add past lessons/, "value " + v); }
  for (const v of [0, 1, 31, 366]) { const s = ok(); s.lessons.backfill_allowed_days = v; assert.deepEqual(S.validate(s), [], "value " + v); }
  assert.equal(S.withDefaults({ schema_version: 1, preset: "centre", profile: { trading_name: "Old" }, lessons: {} }).lessons.backfill_allowed_days, 31, "settings saved before this load with 31");
  assert.match(PAST, /Days staff may add past lessons must be 0-366/, "the database says the same words");
});
// ---------------------------------------------------------------------------------------------------- T4 S7b: tutors see their own pay
const OWNPAY = fs.readFileSync(require.resolve("../db/migration_tutor_own_pay.sql"), "utf8");
test("T4 S7b: tutor_pay.tutors_see_own_pay has the same three values in the form and in db/migration_tutor_own_pay.sql, and defaults to each lesson and total", () => {
  const m = OWNPAY.match(/\{tutor_pay,tutors_see_own_pay\}' not in \(([^)]*)\)/);
  assert.ok(m, "checked in the migration");
  const sql = m[1].match(/'([a-z_]+)'/g).map((x) => x.slice(1, -1)).sort();
  assert.deepEqual(field("tutor_pay.tutors_see_own_pay").options.map((o) => o[0]).sort(), sql);
  assert.deepEqual(sql, ["monthly_total", "off", "per_lesson_and_total"]);
  assert.equal(S.get(S.defaults("centre"), "tutor_pay.tutors_see_own_pay"), "per_lesson_and_total", "owner's default");
  assert.equal(field("tutor_pay.tutors_see_own_pay").soon, undefined, "built, not 'soon'");
  assert.ok(!(field("tutor_pay.tutors_see_own_pay").soonOptions || []).length);
  assert.equal(S.get(S.defaults("centre"), "tutor_pay.tutor_visibility"), undefined, "the old 'soon' tutor_visibility choice is gone");
  assert.ok(!S.STEPS.flatMap((s) => s.fields).some((f) => f.path === "tutor_pay.tutor_visibility"));
});
test("T4 S7b: the choice is only offered when pay is worked out in full, and saves cleanly", () => {
  const f = field("tutor_pay.tutors_see_own_pay"), s = S.defaults("centre"); s.profile.trading_name = "X";
  s.tutor_pay.mode = "report"; assert.equal(f.show(s), false);
  s.tutor_pay.mode = "off"; assert.equal(f.show(s), false);
  s.tutor_pay.mode = "full"; assert.equal(f.show(s), true);
  for (const v of ["off", "monthly_total", "per_lesson_and_total"]) { s.tutor_pay.tutors_see_own_pay = v; assert.deepEqual(S.validate(s), [], v); }
  assert.ok(/never the family's fee/.test(f.help) && /pending/.test(f.help), "the help says what a tutor never sees");
});
test("T4 S7b: changing who sees their own pay takes effect today (a process rule), other pay changes still wait for the next cycle", () => {
  const a = S.defaults("centre"); a.profile.trading_name = "X";
  const b = JSON.parse(JSON.stringify(a)); b.tutor_pay.tutors_see_own_pay = "off";
  assert.equal(S.effectiveFrom(a, b, "2026-11-26"), "2026-11-26");
  const c = JSON.parse(JSON.stringify(a)); c.tutor_pay.payable_when = "taught";
  assert.equal(S.effectiveFrom(a, c, "2026-11-26"), "2026-12-01");
  const d = JSON.parse(JSON.stringify(b)); d.tutor_pay.payable_when = "taught";
  assert.equal(S.effectiveFrom(a, d, "2026-11-26"), "2026-12-01", "both changed: the money change still waits");
});

test("B9-SET: the invoice run reads the settings in force TODAY (the day the draft is created); the wizard says so and the migration agrees (owner 2026-11-29)", () => {
  assert.match(S.APPLIES_NOTE, /every invoice created from the day they start/);
  assert.match(S.APPLIES_NOTE, /already issued never change/);
  assert.match(S.APPLIES_NOTE, /keeps the price it was marked with/);
  const B9 = fs.readFileSync(require.resolve("../db/migration_b9_set.sql"), "utf8");
  const code = B9.split("\n").filter((l) => !/^\s*--/.test(l)).join("\n");
  // the three functions of the invoice run read today first, the 1st only as the fallback
  for (const fn of ["centre_invoice_run_rows", "centre_invoice_run_preview", "centre_invoice_run_create_drafts"]) assert.match(code, new RegExp("function public\\." + fn + "\\("), fn + " is replaced");
  assert.equal((code.match(/coalesce\(org_settings_on\(p_org, p_today\), org_settings_on\(p_org, ms\)\)/g) || []).length, 1, "rows: today first");
  assert.equal((code.match(/coalesce\(org_settings_on\(p_org, today\), org_settings_on\(p_org, ms\)\)/g) || []).length, 2, "preview and create drafts: today first");
  assert.doesNotMatch(code, /org_settings_on\(p_org, ms\), org_settings_on\(p_org, (today|p_today)\)/, "no read starts from the month's 1st any more");
  assert.equal((B9.match(/B9-SET/g) || []).length >= 4, true, "every replaced function carries the marker the DEV pack checks");
  // the undo hands the old functions back (the 1st first)
  const D = fs.readFileSync(require.resolve("../db/migration_b9_set_down.sql"), "utf8");
  assert.doesNotMatch(D, /B9-SET/);
  assert.equal((D.match(/org_settings_on\(p_org, ms\), org_settings_on\(p_org, (today|p_today)\)/g) || []).length, 3);
  // what stays on its own date: late fees read the settings of the invoice's due date; deposits (B5-FIX) already read today
  const LF = fs.readFileSync(require.resolve("../db/migration_centre_late_fees.sql"), "utf8");
  assert.match(LF, /org_settings_on\(p_org, inv\.due_date\)/);
  // the save message and the Launch dialog show the sentence
  const ORG = fs.readFileSync(require.resolve("../assets/js/org.js"), "utf8");
  assert.equal((ORG.match(/S\.APPLIES_NOTE/g) || []).length, 2);
  // the settings a run reads are exactly the ones the form saves in the billing / invoicing sections (a typo would make the wizard promise something the run ignores)
  for (const p of ["billing.model", "invoicing.grouping", "invoicing.review_before_sending", "invoicing.due_days", "billing.trials.charged", "billing.sibling_discount.type", "billing.one_off_fees.registration_cents", "billing.one_off_fees.materials_cents"])
    assert.ok(S.get(S.defaults("centre"), p) !== undefined, p + " is a real centre setting");
});

test("settings page groups: every field lands in exactly one group and the group follows the cycle rule (owner 2026-11-29)", () => {
  const seen = new Map();
  S.STEPS.forEach((st) => {
    const sp = S.splitFields(st.fields || []);
    const all = (st.fields || []);
    assert.equal(sp.now.length + sp.cycle.length, all.length, st.id + ": nothing lost, nothing doubled");
    all.forEach((f) => { assert.equal([sp.now, sp.cycle].filter((g) => g.includes(f)).length, 1, st.id + ": " + (f.path || f.label) + " is in exactly one group"); });
    sp.now.concat(sp.cycle).filter((f) => f.path).forEach((f) => {
      const cyc = S.CYCLE_SECTIONS.includes(f.path.split(".")[0]) && f.path !== "tutor_pay.tutors_see_own_pay";
      assert.equal(sp.cycle.includes(f), cyc, f.path + " is in the " + (cyc ? "next month" : "now") + " group");
      assert.equal(S.fieldGroup(f.path), cyc ? "cycle" : "now"); seen.set(f.path, cyc ? "cycle" : "now");
    });
  });
  assert.ok(seen.size > 100);
  assert.equal(seen.get("billing.deposit.mode") || seen.get("billing.model"), "cycle"); assert.equal(seen.get("profile.address"), "now"); assert.equal(seen.get("tutor_pay.tutors_see_own_pay"), "now");
  // a group Save never carries the other group's edits
  const base = S.defaults("centre"); base.profile.trading_name = "X";
  const d = JSON.parse(JSON.stringify(base)); d.profile.address = "1 Road"; d.billing.model = "prepaid_packages"; d.tutor_pay.tutors_see_own_pay = "off"; d.tutor_pay.mode = "report";
  const now = S.groupPlan("now", base, null, base, d, "2026-11-29");
  assert.equal(now.length, 1); assert.equal(now[0].effective, "2026-11-29");
  assert.equal(now[0].settings.profile.address, "1 Road"); assert.equal(now[0].settings.tutor_pay.tutors_see_own_pay, "off");
  assert.equal(now[0].settings.billing.model, base.billing.model, "next-month edits are not in today's version"); assert.equal(now[0].settings.tutor_pay.mode, base.tutor_pay.mode);
  const cyc = S.groupPlan("cycle", base, null, base, d, "2026-11-29");
  assert.equal(cyc.length, 1); assert.equal(cyc[0].effective, "2026-12-01");
  assert.equal(cyc[0].settings.billing.model, "prepaid_packages"); assert.equal(cyc[0].settings.tutor_pay.mode, "report");
  assert.equal(cyc[0].settings.profile.address, base.profile.address, "today's edits are not in the next-month version"); assert.equal(cyc[0].settings.tutor_pay.tutors_see_own_pay, base.tutor_pay.tutors_see_own_pay);
  // a "now" save while a later version waits updates both, so the pending change does not undo it on the 1st
  const pend = JSON.parse(JSON.stringify(base)); pend.billing.model = "prepaid_packages";
  const both = S.groupPlan("now", pend, "2026-12-01", base, d, "2026-11-29");
  assert.equal(both.length, 2); assert.equal(both[0].effective, "2026-11-29"); assert.equal(both[1].effective, "2026-12-01");
  assert.equal(both[0].settings.billing.model, base.billing.model); assert.equal(both[1].settings.billing.model, "prepaid_packages");
  assert.equal(both[1].settings.profile.address, "1 Road");
  // pending note
  const f = { path: "billing.model", options: [["postpaid_lessons", "Postpaid"], ["prepaid_packages", "Prepaid"]] };
  const pv = S.pendingValue(f, base, pend, "2026-12-01", "2026-11-29");
  assert.deepEqual(pv, { value: "prepaid_packages", from: "2026-12-01" }); assert.equal(S.shortDay("2026-12-01"), "1 Dec");
  assert.equal(S.pendingValue(f, base, base, "2026-12-01", "2026-11-29"), null);
  assert.equal(S.groupChanged("now", base, base), false); assert.equal(S.groupChanged("cycle", base, d), true);
});

test("one Save per tab: the plan is the now part + the next-month part, never mixing values (owner 2026-11-29)", () => {
  const base = S.defaults("centre"); base.profile.trading_name = "X";
  const d = JSON.parse(JSON.stringify(base)); d.profile.address = "1 Road"; d.billing.model = "prepaid_packages";
  // both parts changed: today's version has the "now" edit only, the 1st's version has both
  const both = S.tabPlan(base, null, base, d, "2026-11-29");
  assert.equal(both.length, 2);
  assert.equal(both[0].effective, "2026-11-29"); assert.equal(both[0].settings.profile.address, "1 Road"); assert.equal(both[0].settings.billing.model, base.billing.model, "no next-month value in today's version");
  assert.equal(both[1].effective, "2026-12-01"); assert.equal(both[1].settings.billing.model, "prepaid_packages"); assert.equal(both[1].settings.profile.address, "1 Road", "from the 1st both hold");
  // only one part changed: only that version is written
  const dn = JSON.parse(JSON.stringify(base)); dn.profile.address = "2 Road";
  const onlyNow = S.tabPlan(base, null, base, dn, "2026-11-29"); assert.equal(onlyNow.length, 1); assert.equal(onlyNow[0].effective, "2026-11-29");
  const dc = JSON.parse(JSON.stringify(base)); dc.billing.model = "prepaid_packages";
  const onlyCyc = S.tabPlan(base, null, base, dc, "2026-11-29"); assert.equal(onlyCyc.length, 1); assert.equal(onlyCyc[0].effective, "2026-12-01"); assert.equal(onlyCyc[0].settings.profile.address, base.profile.address);
  assert.equal(S.tabPlan(base, null, base, base, "2026-11-29").length, 0, "nothing changed = nothing written");
  // a change already waiting for the 1st: a "now" save updates the waiting version too, and a next-month edit on top does not leave two versions on the same day
  const pend = JSON.parse(JSON.stringify(base)); pend.billing.model = "prepaid_packages";
  const dd = JSON.parse(JSON.stringify(pend)); dd.profile.address = "3 Road"; dd.billing.deposit.mode = "fixed";
  const w = S.tabPlan(pend, "2026-12-01", base, dd, "2026-11-29");
  assert.equal(w.length, 2); assert.equal(w[0].effective, "2026-11-29"); assert.equal(w[0].settings.billing.model, base.billing.model); assert.equal(w[0].settings.billing.deposit.mode, base.billing.deposit.mode);
  assert.equal(w[1].effective, "2026-12-01"); assert.equal(w[1].settings.billing.model, "prepaid_packages"); assert.equal(w[1].settings.billing.deposit.mode, "fixed"); assert.equal(w[1].settings.profile.address, "3 Road");
  // the safety net is still there for mixed saves from old pages (setup / Launch)
  assert.equal(S.savePlan(base, base, d, "2026-11-29", false).length, 2);
});

test("B9-FIX D1: who may start a deposit refund is a centre setting; the form and the database have the same three values, default as the guide says", () => {
  const f = field("billing.deposit.refund_started_by");
  assert.ok(f && !f.soon, "built, not marked soon");
  const m = B9FIX.match(/\{billing,deposit,refund_started_by\}' not in \(([^)]*)\)/);
  assert.ok(m, "the validator checks it");
  const sql = m[1].match(/'([a-z_]+)'/g).map((x) => x.slice(1, -1)).sort();
  assert.deepEqual(f.options.map((x) => x[0]).sort(), sql);
  assert.deepEqual(sql, ["issue_invoices", "owner", "record_payments"]);
  assert.equal(S.get(S.defaults(), "billing.deposit.refund_started_by"), "issue_invoices");
  assert.ok(B9FIX.includes("refund_approved_by"), "the cumulative validator still carries the approval rule");
});

// ---- T6.5: a tutor changes or stops their own weekly slot from a day, with notice; tutors tap to contact parents (db/migration_tutor_edit_slots.sql, tests/sql/tutor_edit_slots_test.sql)
const TEDIT = fs.readFileSync(require.resolve("../db/migration_tutor_edit_slots.sql"), "utf8");
test("T6.5: the two selects have the same values in the form and in the database, and each value is accepted by the form", () => {
  const sqlVals = (re) => TEDIT.match(re)[1].match(/'([a-z_]+)'/g).map((x) => x.slice(1, -1)).sort();
  assert.deepEqual(field("tutor_edit.inside_notice").options.map((x) => x[0]).sort(), sqlVals(/\{tutor_edit,inside_notice\}' not in \(([^)]*)\)/));
  assert.deepEqual(field("tutors.may_contact_parents").options.map((x) => x[0]).sort(), sqlVals(/\{tutors,may_contact_parents\}' not in \(([^)]*)\)/));
  assert.deepEqual(field("tutor_edit.inside_notice").options.map((x) => x[0]).sort(), ["refuse", "request"]);
  assert.deepEqual(field("tutors.may_contact_parents").options.map((x) => x[0]).sort(), ["off", "tap_to_contact"]);
  for (const [path, vals] of [["tutor_edit.inside_notice", ["request", "refuse"]], ["tutors.may_contact_parents", ["off", "tap_to_contact"]]]) {
    for (const v of vals) { const s = S.defaults("centre"); s.profile.trading_name = "T"; S.set(s, path, v); assert.deepEqual(S.validate(s), [], path + " = " + v); }
    const bad = S.defaults("centre"); bad.profile.trading_name = "T"; S.set(bad, path, "nope"); assert.ok(S.validate(bad).length, path + " = nope is refused");
  }
});
test("T6.5: defaults are 7 days, 14 days, request, off, and the database assumes the same when a key is missing", () => {
  const d = S.defaults("centre");
  assert.equal(S.get(d, "tutor_edit.change_notice_days"), 7);
  assert.equal(S.get(d, "tutor_edit.stop_notice_days"), 14);
  assert.equal(S.get(d, "tutor_edit.inside_notice"), "request");
  assert.equal(S.get(d, "tutors.may_contact_parents"), "off");
  assert.equal(S.get(d, "lessons.tutors_see_parent_contact"), false, "the older switch keeps its default");
  assert.match(TEDIT, /change_notice_days\}', ''\)::int, 7\)/);
  assert.match(TEDIT, /stop_notice_days\}', ''\)::int, 14\)/);
  assert.match(TEDIT, /inside_notice\}', 'request'\)/);
  assert.match(TEDIT, /may_contact_parents\}', 'off'\)/);
});
test("T6.5: the notice limits are 0-180 whole days and a stop needs at least the change notice, in the form and in the database", () => {
  const mk = (ch, st) => { const s = S.defaults("centre"); s.profile.trading_name = "T"; s.tutor_edit.change_notice_days = ch; s.tutor_edit.stop_notice_days = st; return S.validate(s); };
  assert.deepEqual(mk(0, 0), []); assert.deepEqual(mk(180, 180), []); assert.deepEqual(mk(7, 14), []); assert.deepEqual(mk(10, 10), []);
  assert.ok(mk(181, 181).length, "181 is too many"); assert.ok(mk(-1, 5).length, "negative"); assert.ok(mk(7.5, 14).length, "fraction");
  assert.ok(mk(10, 9).some((m) => /at least as many days/.test(m)), "stop below change is refused in plain words");
  assert.match(TEDIT, /between 0 and 180/);
  assert.match(TEDIT, /Stopping a weekly slot needs at least as many days of notice as changing it/);
});
test("T6.5: the new fields have labels and help, are built (not soon), and show only when tutors may change their weekly slots", () => {
  for (const p of ["tutor_edit.change_notice_days", "tutor_edit.stop_notice_days", "tutor_edit.inside_notice", "tutors.may_contact_parents"]) {
    const f = field(p); assert.ok(f, p); assert.ok(f.label && f.help, p + " has a label and help"); assert.ok(!f.soon && !(f.soonOptions || []).length, p + " is built");
  }
  const off = S.defaults("centre"), on = S.defaults("centre"); on.lessons.timetable_editing = "tutors_direct"; on.lessons.tutors_edit.weekly_slots = true;
  const direct = S.defaults("centre"); direct.lessons.timetable_editing = "tutors_direct";
  for (const p of ["tutor_edit.change_notice_days", "tutor_edit.stop_notice_days", "tutor_edit.inside_notice"]) {
    assert.ok(!field(p).show(off), p + " is hidden when only admins edit"); assert.ok(!field(p).show(direct), p + " is hidden while the weekly-slots switch is off"); assert.ok(field(p).show(on), p + " shows when tutors may change their weekly slots");
  }
  const tutorsOwn = S.STEPS.flatMap((s) => s.fields).find((f) => f.path === "lessons.timetable_editing");
  assert.ok(!(tutorsOwn.soonOptions || []).length && tutorsOwn.options.some((x) => x[0] === "tutors_direct"), "tutors editing their own lessons is a built option, not 'soon'");
  assert.match(field("tutors.may_contact_parents").help, /assigned to that tutor/);
});

test("T24c.5: a tutor leaving is a centre setting: the form and the database have the same values, the defaults are the owner's, every value is accepted and every bad one refused", () => {
  const n = field("tutors.leave_min_notice_days"), p = field("tutors.leave_requires_pay_settled");
  assert.ok(n && p && !n.soon && !p.soon, "both built, not marked soon");
  const m = LEAVE.match(/\{tutors,leave_requires_pay_settled\}' not in \(([^)]*)\)/);
  assert.ok(m, "the validator checks the pay rule");
  const sql = m[1].match(/'([a-z_]+)'/g).map((x) => x.slice(1, -1)).sort();
  assert.deepEqual(p.options.map((x) => x[0]).sort(), sql);
  assert.deepEqual(sql, ["block", "warn"]);
  assert.match(LEAVE, /\('\{tutors,leave_min_notice_days\}', 0, 365,/, "the database range is 0-365 like the form");
  assert.equal(S.get(S.defaults(), "tutors.leave_min_notice_days"), 0);
  assert.equal(S.get(S.defaults(), "tutors.leave_requires_pay_settled"), "warn");
  assert.ok(LEAVE.includes("refund_approved_by") && LEAVE.includes("refund_started_by"), "the cumulative validator still carries b9_fix's rules");
  const d = () => S.defaults();
  for (const v of ["warn", "block"]) { const s = d(); s.tutors.leave_requires_pay_settled = v; assert.deepEqual(S.validate(s).filter((x) => /leaving/i.test(x)), [], v); }
  for (const v of [0, 1, 7, 365]) { const s = d(); s.tutors.leave_min_notice_days = v; assert.deepEqual(S.validate(s).filter((x) => /leaving/i.test(x)), [], String(v)); }
  for (const v of [-1, 366, 1.5, "7"]) { const s = d(); s.tutors.leave_min_notice_days = v; assert.ok(S.validate(s).some((x) => /Notice for a tutor leaving/.test(x)), String(v)); }
  { const s = d(); s.tutors.leave_requires_pay_settled = "maybe"; assert.ok(S.validate(s).some((x) => /pay unsettled/.test(x))); }
  { const s = d(); delete s.tutors; assert.deepEqual(S.validate(s).filter((x) => /leaving/i.test(x)), [], "settings saved before this stay valid"); }
  assert.ok(S.fieldGroup("tutors.leave_min_notice_days") === "now" && S.fieldGroup("tutors.leave_requires_pay_settled") === "now", "a process rule: it applies today, not from next month");
});
