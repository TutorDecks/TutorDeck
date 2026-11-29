// B11-POLISH: (1) every "reason" dialog keeps itself open and says "Say why" INSIDE the dialog; (2) the Timetable says why "Add past lessons" is gone at limit 0.
const test = require("node:test"), assert = require("node:assert/strict"), fs = require("node:fs");
const src = (f) => fs.readFileSync(require.resolve("../assets/js/" + f), "utf8");
const TT = require("../assets/js/centre-timetable-core.js");

test("the shared dialog supports `required`: the red line sits inside, stays open, clears on typing", () => {
  const s = src("app.js");
  assert.match(s, /class="td-dlg-err" role="alert" hidden/);
  assert.match(s, /function tryYes\(\) \{ if \(errP && !inp\.value\.trim\(\)\) \{ errP\.textContent = o\.required; errP\.hidden = false; inp\.focus\(\); return; \} done\(true\); \}/);
  assert.match(s, /inp\.addEventListener\("input", function \(\) \{ errP\.hidden = true; \}\)/);
  assert.match(s, /yesB\.addEventListener\("click", tryYes\)/);
  assert.match(s, /if \(!yesB\.disabled\) tryYes\(\)/, "Enter in the box goes through the same check");
});

test("every reason dialog passes `required` (reverse payment, waive deposit, discard draft, cancel refund, waive late fee, reverse tutor payment, undo match)", () => {
  for (const f of ["centre-payments.js", "centre-deposits.js", "centre-money.js", "centre-refunds.js", "centre-late-fees.js", "centre-tutor-pay.js", "statements.js"]) {
    const m = src(f).match(/TL\.prompt\(\{ required: "Say why\. The reason is kept in the record\."/g);
    assert.ok(m && m.length >= 1, f + " asks for a reason inside the dialog");
  }
  // the only other prompts are not reasons (first invoice number, room name, account deletion)
  for (const f of ["centre-money.js"]) assert.equal((src(f).match(/TL\.prompt\(/g) || []).length, 2);
});

test("limit 0 note: owner and non-owner wording, exactly as agreed", () => {
  assert.equal(TT.pastOffNote(true), "Adding past lessons is switched off. The owner can switch it on in Centre settings, under Lessons.");
  assert.equal(TT.pastOffNote(false), "Adding past lessons is switched off. Ask the centre owner to switch it on.");
});

test("the note is on both Timetable screens, shown only when the button is hidden", () => {
  const h = fs.readFileSync(require.resolve("../centre-timetable.html"), "utf8");
  assert.match(h, /id="tt-past-off"[^>]*hidden/); assert.match(h, /id="sl-past-off"[^>]*hidden/);
  assert.match(src("centre-timetable.js"), /n\.hidden = on \|\| !res\.can_edit/);
  assert.match(src("centre-slots.js"), /n\.hidden = on \|\| !canEdit/);
});
