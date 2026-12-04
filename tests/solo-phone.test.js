// SOLO-FIX static guards (the real phone behaviour is in tests/solo-phone.check.js, which needs a browser).
const test = require("node:test"), assert = require("node:assert"), fs = require("fs"), path = require("path");
const read = (f) => fs.readFileSync(path.join(__dirname, "..", f), "utf8");
test("calendar: a window resize must not close the pop-over while a field in it has focus (phone keyboard)", () => {
  const js = read("assets/js/calendar.js");
  assert.ok(!/addEventListener\(\s*"resize"\s*,\s*hidePopover\s*\)/.test(js), "resize must not call hidePopover directly");
  assert.match(js, /addEventListener\("resize",\s*onPopResize\)/);
  assert.match(js, /function popHasFocus\(\)/);
});
test("subject picker: one subject is a subject + level row, suggestions are chips, no native datalist", () => {
  const js = read("assets/js/app.js"), i = js.indexOf("function subjectPicker"), body = js.slice(i, js.indexOf("function ", i + 30 + 3000));
  assert.match(body, /msub-one/);
  assert.match(body, /removeAttribute\("list"\)/);
  assert.match(body, /msub-chip/);
});
test("the level is no longer hidden under More details on the lesson forms", () => {
  for (const f of ["planner.html", "ledger.html", "calendar.html"]) assert.ok(!/<summary>More details <small>[^<]*level/i.test(read(f)), f);
});
test("student edit-lesson form has a level input and saves subject + level together", () => {
  assert.match(read("student.html"), /id="l-level"/);
  assert.match(read("assets/js/student.js"), /lPick\.fields\(\)/);
});
