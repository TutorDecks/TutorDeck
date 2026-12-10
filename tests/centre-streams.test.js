// STD3: the centre side of Year · Stream · Subject. The label rules live in stream-core.js (tested in std-stream.test.js); these tests prove the
// centre pieces: the offer (setting -> chips), the labels the centre screens print, the page wiring, and the settings form.
const test = require("node:test"), assert = require("node:assert/strict"), fs = require("fs");
const CS = require("../assets/js/centre-streams-core.js");
const TDS = require("../assets/js/stream-core.js");
const S = require("../assets/js/org-settings.js");
const read = (p) => fs.readFileSync(require.resolve("../" + p), "utf8");

test("the centre reuses the solo helper: no second copy of the label logic", () => {
  const src = read("assets/js/centre-streams-core.js");
  assert.match(src, /require\("\.\/stream-core\.js"\)/);
  assert.ok(!/RE_SUB_TAIL|RE_YEAR_CODE|splitSubject\s*=/.test(src), "no regex of the solo parser is copied");
  assert.equal(CS.classLine({ subject: "Maths", stream: "G2" }, { level: "Sec 2" }, null), TDS.classLabel({ subject: "Maths", stream: "G2" }, { level: "Sec 2" }, "long"));
});

test("offer: each stream_mode value gives the right chips", () => {
  assert.deepEqual(CS.offer(null), { mode: "standard", list: TDS.DEFAULTS }, "no setting = the standard list");
  assert.deepEqual(CS.offer({}).list, TDS.DEFAULTS);
  assert.equal(TDS.DEFAULTS.length, 12);
  assert.deepEqual(CS.offer({ classes: { stream_mode: "standard" } }), { mode: "standard", list: TDS.DEFAULTS });
  assert.deepEqual(CS.offer({ classes: { stream_mode: "off" } }), { mode: "off", list: [] });
  assert.deepEqual(CS.offer({ classes: { stream_mode: "own", own_streams: "Core, Extended ,, Foundation" } }), { mode: "own", list: ["Core", "Extended", "Foundation"] });
  assert.deepEqual(CS.offer({ classes: { stream_mode: "own", own_streams: "g2, G2, hl" } }).list, ["G2", "HL"], "letter codes upper-cased, no repeats (any case)");
  assert.equal(CS.offer({ classes: { stream_mode: "own", own_streams: " , " } }).mode, "standard", "own with nothing typed falls back to the standard list, never an empty chip row");
  assert.equal(CS.offer({ classes: { stream_mode: "banana" } }).mode, "standard", "a bad mode falls back to standard");
  assert.equal(CS.offer({ classes: { stream_mode: "own", own_streams: Array.from({ length: 40 }, (_, i) => "S" + i).join(",") } }).list.length, 30, "at most 30 chips");
});

test("streamArg / streamError follow the database rules", () => {
  assert.equal(CS.streamArg("  g2 "), "G2"); assert.equal(CS.streamArg("Core"), "Core"); assert.equal(CS.streamArg("   "), null); assert.equal(CS.streamArg(null), null);
  assert.equal(CS.streamError("x".repeat(20)), ""); assert.match(CS.streamError("x".repeat(21)), /20 characters/);
});

test("the lines a centre prints", () => {
  assert.equal(CS.classLine({ subject: "Maths", stream: "G2" }, { level: "Sec 2" }, null), "Sec 2 · G2 · Maths");
  assert.equal(CS.classLine({ subject: "Maths", stream: "G2" }, { level: "Sec 2" }, { classes: { stream_mode: "off" } }), "Sec 2 · Maths", "off: the stream is left out of the text");
  assert.equal(CS.classLine({ subject: "Maths G2", stream: null }, { level: "Sec 2" }, null), "Sec 2 · G2 · Maths", "an old row with the stream in its text prints it once, in the right place");
  assert.equal(CS.classLine({ subject: "A-Math G3 + Physics G2" }, { level: "Sec 4" }, null), "Sec 4 · A-Math G3 + Physics G2");
  assert.equal(CS.subjectWithStream({ subject: "Maths", stream: "G2" }), "Maths G2");
  assert.equal(CS.subjectWithStream({ subject: "Maths G2", stream: "G2" }), "Maths G2", "never twice");
  assert.equal(CS.subjectWithStream({ subject: "Maths" }), "Maths");
  assert.equal(CS.invoiceLine([{ subject: "Maths", stream: "G2" }, { subject: "Maths", stream: "G2" }], { level: "Sec 2" }), "Maths G2 · Sec 2");
  assert.equal(CS.invoiceLine([{ subject: "A-Math", stream: "G2" }, { subject: "E-Math", stream: "G3" }], { level: "Sec 4" }), "A-Math G2, E-Math G3 · Sec 4");
  assert.deepEqual(CS.factRows({ subject: "Maths", stream: "G2", student_level: "Sec 2" }), [["Year", "Sec 2"], ["Stream", "G2"], ["Subject", "Maths"]]);
  assert.deepEqual(CS.factRows({ subject: "Maths", student_level: "Sec 2" }), [["Year", "Sec 2"], ["Subject", "Maths"]], "no stream: no empty row");
  assert.deepEqual(CS.factRows({ subject: "Maths G2", student_level: "Sec 4 G3" }), [["Year", "Sec 4"], ["Stream", "G2"], ["Subject", "Maths"]], "old text is split, not printed twice");
  assert.deepEqual(CS.factRows({}), []);
  assert.equal(CS.streamSubject({ subject: "Maths", stream: "HL" }), "HL · Maths");
  assert.equal(CS.streamSubject({ subject: "Maths" }), "Maths");
  assert.equal(CS.streamSubject({}), "");
});

// ---- the setting: the form and the database agree on every value ----
const SQL = read("db/migration_std3_centre.sql");
const field = (p) => S.STEPS.flatMap((s) => s.fields).find((f) => f.path === p);
test("classes.stream_mode: the same three values in the form and in the database; default standard; built, not 'soon'", () => {
  const f = field("classes.stream_mode");
  assert.ok(f && !f.soon && !(f.soonOptions || []).length, "built");
  const m = SQL.match(/\{classes,stream_mode\}' not in \(([^)]*)\)/);
  assert.ok(m, "the validator checks it");
  assert.deepEqual(f.options.map((x) => x[0]).sort(), m[1].match(/'([a-z_]+)'/g).map((x) => x.slice(1, -1)).sort());
  assert.deepEqual(f.options.map((x) => x[0]).sort(), ["off", "own", "standard"]);
  assert.equal(S.get(S.defaults("centre"), "classes.stream_mode"), "standard");
  assert.match(SQL, /\{classes,stream_mode\}'\) #>> '\{classes,stream_mode\}'|stream_mode\}', 'standard'\)/, "the database assumes standard when the key is missing");
  assert.ok(f.label && f.help, "label and help");
  assert.equal(S.fieldGroup("classes.stream_mode"), "now", "a process rule: it applies today");
});
test("classes.stream_mode / own_streams: every value is accepted by the form's check, every bad one refused", () => {
  const ok = (cl) => { const s = S.defaults("centre"); s.profile.trading_name = "T"; s.classes = cl; return S.validate(s); };
  for (const v of ["standard", "off"]) assert.deepEqual(ok({ stream_mode: v, own_streams: "" }), [], v);
  assert.deepEqual(ok({ stream_mode: "own", own_streams: "Core, Extended" }), []);
  assert.deepEqual(ok({ stream_mode: "own", own_streams: "x".repeat(20) }), [], "20 characters");
  assert.ok(ok({ stream_mode: "nope" }).length, "unknown mode");
  assert.ok(ok({ stream_mode: "own", own_streams: "" }).some((m) => /at least one stream/.test(m)), "own with no list");
  assert.ok(ok({ stream_mode: "own", own_streams: "Core,,Extended" }).length, "empty name");
  assert.ok(ok({ stream_mode: "own", own_streams: "x".repeat(21) }).length, "21 characters");
  assert.ok(ok({ stream_mode: "own", own_streams: Array.from({ length: 31 }, (_, i) => "S" + i).join(",") }).length, "31 names");
  assert.deepEqual(ok({ stream_mode: "own", own_streams: Array.from({ length: 30 }, (_, i) => "S" + i).join(",") }), [], "30 names");
  const old = S.defaults("centre"); old.profile.trading_name = "T"; delete old.classes; assert.deepEqual(S.validate(old), [], "settings saved before this stay valid");
});
test("own_streams shows only when the mode is own", () => {
  const f = field("classes.own_streams"); assert.ok(f && f.show);
  assert.equal(f.show({ classes: { stream_mode: "own" } }), true); assert.equal(f.show({ classes: { stream_mode: "standard" } }), false); assert.equal(f.show({}), false);
});
test("the database numbers match the form: 30 names, 20 characters", () => {
  assert.match(SQL, />\s*30 then/); assert.match(SQL, /> 20\)/); assert.match(SQL, /std3_stream[\s\S]*char_length\(v\) > 20/);
  assert.equal(CS.MAX_OWN, 30); assert.equal(TDS.MAX.stream, 20);
});

// ---- wiring: every page that loads a centre or tutor script has stream-core.js and the centre helper in the right order ----
test("pages that use app.js load stream-core.js before it (app.js needs TDStream), and the centre pages that print a class load the centre helper", () => {
  for (const f of fs.readdirSync(require("path").join(__dirname, "..")).filter((x) => x.endsWith(".html"))) {
    const h = read(f);
    if (!/assets\/js\/app\.js/.test(h)) continue;
    const a = h.indexOf("assets/js/stream-core.js"), b = h.indexOf("assets/js/app.js");
    assert.ok(a > -1 && a < b, f + " loads stream-core.js before app.js");
  }
  for (const f of ["centre-timetable.html", "centre-attendance.html", "tutor.html", "tutor-schedule.html"]) {
    const h = read(f), a = h.indexOf("assets/js/stream-core.js"), b = h.indexOf("assets/js/centre-streams-core.js");
    assert.ok(b > a && a > -1, f + " loads centre-streams-core.js after stream-core.js");
  }
});
