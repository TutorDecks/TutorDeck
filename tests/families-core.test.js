// Unit tests for assets/js/families-core.js: the words on the family confirmation screens, who survives a merge, the early checks and the plain-words errors.
const test = require("node:test");
const assert = require("node:assert");
const FC = require("../assets/js/families-core.js");

test("money and parseCents never guess", () => {
  assert.strictEqual(FC.money(0), "S$0.00");
  assert.strictEqual(FC.money(12050), "S$120.50");
  assert.strictEqual(FC.money(-5), "-S$0.05");
  assert.strictEqual(FC.parseCents("50"), 5000);
  assert.strictEqual(FC.parseCents("S$ 1,200.5"), 120050);
  assert.strictEqual(FC.parseCents("0.99"), 99);
  for (const bad of ["", "abc", "1.234", "-5", "0", "0.00", "1e3", "100000001"]) assert.strictEqual(FC.parseCents(bad), null, bad);
});

test("reason: required where the database requires it, optional elsewhere, capped at 300", () => {
  assert.deepStrictEqual(FC.checkReason("  ", true).ok, false);
  assert.deepStrictEqual(FC.checkReason("", false), { ok: true, value: null });
  assert.deepStrictEqual(FC.checkReason("  same household ", true), { ok: true, value: "same household" });
  assert.strictEqual(FC.checkReason("x".repeat(301), false).ok, false);
  assert.strictEqual(FC.checkReason("x".repeat(300), true).ok, true);
});

test("the suggested survivor: more students, then more credit, then the first", () => {
  assert.strictEqual(FC.suggestSurvivor({ students: [1, 2] }, { students: [1] }), "a");
  assert.strictEqual(FC.suggestSurvivor({ students: [1] }, { students: [1, 2] }), "b");
  assert.strictEqual(FC.suggestSurvivor({ students: [1], credit_cents: 0 }, { students: [1], credit_cents: 500 }), "b");
  assert.strictEqual(FC.suggestSurvivor({ students: [1] }, { students: [1] }), "a");
  assert.strictEqual(FC.suggestSurvivor(null, null), "a");
});

const preview = {
  keep: { name: "Lim Family", credit_cents: 2000, students: [{ name: "Ann" }] },
  absorb: { name: "Tan Family", students: [{ name: "Ben" }, { name: "Bo" }] },
  will_move: { students: 2, guardians: 2, billing_contacts: 1, credit_cents: 3000, deposits_held_cents: 12000, open_invoices: 1 },
  after: { credit_cents: 5000, deposits_held_cents: 12000 },
  impacts: { drafts_to_void: 2 }
};
test("the merge confirmation lists everything that will move (rule 4)", () => {
  const t = FC.mergeLines(preview).map((l) => l.text).join("\n");
  assert.match(t, /2 students \(Ben, Bo\) move to Lim Family/);
  assert.match(t, /2 parents and guardians move too, 1 billing contact kept/);
  assert.match(t, /S\$30\.00 is added to S\$20\.00, giving S\$50\.00/);
  assert.match(t, /Deposits held S\$120\.00/);
  assert.match(t, /1 unpaid invoice of Tan Family keeps its number and its original family/);
  assert.match(t, /2 draft invoices .* cancelled/);
  assert.deepStrictEqual(FC.mergeLines(null), []);
  const none = FC.mergeLines({ ...preview, impacts: { drafts_to_void: 0 } }).map((l) => l.k);
  assert.ok(!none.includes("drafts"), "no drafts line when there are none");
});

test("the move confirmation says what stays with the old family", () => {
  const p = { students: [{ name: "Amy" }], impacts: { issued_invoices_stay: 2, deposits_stay_cents: 12000, drafts_to_void: 1 } };
  const t = FC.moveLines(p, "Ong Family").map((l) => l.text).join("\n");
  assert.match(t, /Amy will join Ong Family/);
  assert.match(t, /2 issued invoices stay with the old family, unchanged/);
  assert.match(t, /deposit of S\$120\.00 stays with the family that paid it/);
  assert.match(t, /1 draft invoice of the families involved will be cancelled/);
  assert.match(FC.moveLines({ students: [{ name: "Amy" }], impacts: {} }, null).map((l) => l.text).join("\n"), /Amy will become a new family[\s\S]*Nothing already issued changes/);
});

test("split form: someone must go, someone must stay, and the family needs a name", () => {
  const stu = [{ id: 1 }, { id: 2 }];
  assert.strictEqual(FC.checkSplit({ students: stu, selected: [], name: "X" }).ok, false);
  assert.strictEqual(FC.checkSplit({ students: stu, selected: [1, 2], name: "X" }).ok, false);
  assert.strictEqual(FC.checkSplit({ students: stu, selected: [1], name: "  " }).ok, false);
  assert.strictEqual(FC.checkSplit({ students: stu, selected: [1], name: "x".repeat(121) }).ok, false);
  assert.strictEqual(FC.checkSplit({ students: stu, selected: [1], name: "New" }).ok, true);
  assert.strictEqual(FC.suggestName([{ name: "Alan Lim" }], [{ name: "Mr Lim" }]), "Mr Lim family");
  assert.strictEqual(FC.suggestName([{ name: "Alan Lim" }], []), "Alan Lim’s family");
  assert.strictEqual(FC.suggestName([], []), "");
});

test("history wording and the hint never show a phone number", () => {
  assert.strictEqual(FC.eventTitle({ kind: "merge" }), "Families merged");
  assert.strictEqual(FC.eventTitle({ kind: "merge", undone: true }), "Families merged (split back later)");
  assert.strictEqual(FC.eventTitle({ kind: "credit_transfer" }), "Credit moved");
  assert.strictEqual(FC.eventDetail({ students: 1, guardians: 2, cents: 150 }), "1 student · 2 contacts · S$1.50");
  const txt = FC.hintText({ phone_end: "567", families: [{ name: "Lim Family" }, { name: "Tan Family" }] });
  assert.strictEqual(txt, "Lim Family and Tan Family share a phone number ending …567");
  assert.ok(!/\d{4}/.test(txt));
});

test("every database refusal has plain words", () => {
  const say = (m) => FC.errorText({ message: m });
  assert.match(say("NOT_FOUND"), /isn’t available any more/);
  assert.match(say("NOT_ALLOWED: your account can't manage students at this centre"), /^Your account can't manage students at this centre\.$/);
  assert.match(say("STALE: this family changed"), /changed while you were looking/);
  assert.match(say("UNDO_BLOCKED: nope"), /can’t be split back any more/);
  assert.match(say("ALREADY_UNDONE: x"), /already split back/);
  assert.match(say("REFUND_PENDING: x"), /refund .* waiting for approval/);
  assert.match(say("CREDIT_SHORT: that family has 5 cents"), /doesn’t have that much credit/);
  assert.match(say("SPLIT_ALL: x"), /at least one student/);
  assert.match(say("REASON_REQUIRED: x"), /Say why/);
  assert.strictEqual(say("BAD_VALUE: choose two different families"), "Choose two different families.");
  assert.match(say("Failed to fetch"), /Couldn’t reach the server/);
  assert.strictEqual(FC.isMissing({ code: "42883" }), true);
  assert.strictEqual(FC.isMissing({ message: "Could not find the function public.family_list" }), true);
  assert.strictEqual(FC.isMissing({ message: "NOT_FOUND" }), false);
});

test("B13: the merge confirmation names the billing contacts that move", () => {
  const p = { ...preview, will_move: { ...preview.will_move, billing_contact_names: ["Mr Chee"], keep_billing_contact_names: ["Mrs Aw"] } };
  const l = FC.mergeLines(p).find((x) => x.k === "billing");
  assert.ok(l, "a billing line");
  assert.match(l.text, /Billing contact Mr Chee keeps the billing flag and sits next to Mrs Aw, who is already a billing contact of Lim Family/);
  assert.ok(!FC.mergeLines(preview).some((x) => x.k === "billing"), "nothing named = no line (older answers)");
  assert.match(FC.mergeLines({ ...preview, will_move: { ...preview.will_move, billing_contact_names: ["A", "B"], keep_billing_contact_names: [] } }).find((x) => x.k === "billing").text, /Billing contacts A, B keep the billing flag in Lim Family/);
});
test("B13: the card says how much family credit is free, the badge says what it counts, a merged family says where it went", () => {
  assert.strictEqual(FC.creditLine({ credit_cents: 4000, credit_reserved_cents: 4000, credit_free_cents: 0 }), "S$40.00 (S$0.00 free: S$40.00 reserved by an approved refund)");
  assert.strictEqual(FC.creditLine({ credit_cents: 4000, credit_reserved_cents: 1500, credit_free_cents: 2500 }), "S$40.00 (S$25.00 free: S$15.00 reserved by an approved refund)");
  assert.strictEqual(FC.creditLine({ credit_cents: 4000, credit_reserved_cents: 0, credit_free_cents: 4000 }), "S$40.00");
  assert.strictEqual(FC.creditLine({ credit_cents: 0 }), "S$0.00");
  assert.strictEqual(FC.hintBadge(0), ""); assert.strictEqual(FC.hintBadge(1), "1 possible match"); assert.strictEqual(FC.hintBadge(3), "3 possible matches");
  assert.strictEqual(FC.mergedNote({ merged_into: "x", merged_into_name: "Mohan Family" }), "Merged into Mohan Family"); assert.strictEqual(FC.mergedNote({ merged_into: null }), "");
});

test("B14-FIX F6: a merged-away family is refused in plain words", () => {
  const t = FC.errorText({ message: "MERGED_AWAY: that family was merged into another family and can no longer be chosen. Choose the family it was merged into" });
  assert.match(t, /merged into another family and can’t be chosen/);
  assert.doesNotMatch(t, /MERGED_AWAY|NOT_FOUND/);
});
