// Year · Stream · Subject on the solo screens (assets/js/stream-core.js): labels, old rows, saving, and the
// "stream column is not on the database yet" fallback (simulated PostgREST errors).
const test = require("node:test"), assert = require("node:assert"), fs = require("fs"), path = require("path");
const S = require("../assets/js/stream-core.js");
const read = (f) => fs.readFileSync(path.join(__dirname, "..", f), "utf8");
const stu = { level: "Sec 2" };
const L = (row, st, mode, o) => S.classLabel(row, st === undefined ? stu : st, mode, o);

// ------------------------------------------------------------------------------------------------ labels
test("long / short / phone label: Year · Stream · Subject", () => {
  const r = { subject: "Maths", stream: "G2" };
  assert.equal(L(r), "Sec 2 · G2 · Maths");
  assert.equal(L(r, stu, "short"), "S2 · G2 · Maths");
  assert.equal(L(r, stu, "phone"), "S2 · G2 · Maths");
});
test("empty parts are skipped, never leave a dangling separator", () => {
  assert.equal(L({ subject: "Maths" }), "Sec 2 · Maths");
  assert.equal(L({ subject: "Maths", stream: "HL" }, null), "HL · Maths");
  assert.equal(L({ stream: "G2" }, null), "G2");
  assert.equal(L({}, null), "");
  assert.equal(L({ subject: "  ", level: "", stream: "" }, { level: "" }), "");
});
test("the lesson's own (frozen) year wins over the student's current year", () => {
  assert.equal(L({ subject: "Maths", stream: "G2", level: "Sec 2" }, { level: "Sec 3" }), "Sec 2 · G2 · Maths");
  assert.equal(L({ subject: "Maths", stream: "G2" }, { level: "Sec 3" }), "Sec 3 · G2 · Maths");
});
test("short years", () => {
  const sy = S.shortYear;
  assert.equal(sy("Sec 2"), "S2"); assert.equal(sy("Secondary 4"), "S4"); assert.equal(sy("sec3"), "S3");
  assert.equal(sy("Primary 5"), "P5"); assert.equal(sy("Pri 6"), "P6"); assert.equal(sy("P1"), "P1");
  assert.equal(sy("Grade 11"), "Gr 11"); assert.equal(sy("Gr 7"), "Gr 7");
  assert.equal(sy("JC1"), "JC1"); assert.equal(sy("jc 2"), "JC2");
  assert.equal(sy("Sec 3 Express"), "Sec 3…"); assert.equal(sy("Year 9"), "Year 9"); assert.equal(sy(""), "");
});
test("phone label: too long drops the Year first, then cuts the Subject, the Stream always stays", () => {
  const r = { subject: "Additional Mathematics", stream: "Foundation" };
  const out = L(r, { level: "Sec 3 Express" }, "phone", { max: 26 });
  assert.ok(out.length <= 26, out);
  assert.ok(out.startsWith("Foundation · "), out);
  assert.ok(!/Sec|S3/.test(out), "year dropped: " + out);
  const tiny = L(r, stu, "phone", { max: 18 });
  assert.ok(tiny.length <= 18 && tiny.startsWith("Foundation"), tiny);
  assert.match(tiny, /…$/);
  // fits: nothing is dropped
  assert.equal(L({ subject: "Maths", stream: "G2" }, stu, "phone", { max: 26 }), "S2 · G2 · Maths");
});
test("several subjects keep today's text; each part carries its own stream", () => {
  const r = { subject: "A-Math G3 + Physics G2", level: null };
  assert.equal(L(r, { level: "Sec 4" }), "Sec 4 · A-Math G3 + Physics G2");
  assert.deepStrictEqual(S.subjectsOf(r).map((u) => [u.name, u.stream]), [["A-Math", "G3"], ["Physics", "G2"]]);
  assert.equal(S.classParts(r, stu).stream, "");
});

// ------------------------------------------------------------------------------------------------ old rows, never twice
test("old rows: G2 inside the subject, the level box or both still read as one stream, once", () => {
  assert.equal(L({ subject: "Maths G2" }), "Sec 2 · G2 · Maths");           // stream in the subject text
  assert.equal(L({ subject: "G2 Maths" }), "Sec 2 · G2 · Maths");
  assert.equal(L({ subject: "Physics (SL)" }), "Sec 2 · SL · Physics");
  assert.equal(L({ subject: "Maths", level: "G2" }), "Sec 2 · G2 · Maths");  // today's solo shape: the level box holds the stream
  assert.equal(L({ subject: "Maths", level: "Sec 4 G3" }, { level: "Sec 3" }), "Sec 4 · G3 · Maths");
  assert.equal(L({ subject: "Maths G2", level: "G2" }), "Sec 2 · G2 · Maths");   // both: still once
  assert.equal(L({ subject: "Maths G2", stream: "G2" }), "Sec 2 · G2 · Maths");  // migrated but text not yet cleaned: once
  assert.equal(L({ subject: "Maths G2", stream: "G2", level: "G2" }), "Sec 2 · G2 · Maths");
  assert.equal(L({ subject: "Maths", stream: "g2" }), "Sec 2 · G2 · Maths");     // chip casing
  assert.equal(L({ subject: "Maths", level: "Core" }), "Sec 2 · Core · Maths");  // a word, but alone in the level box
});
test("words inside a subject stay as typed (decision D4); a student's year with a stream code is not doubled", () => {
  assert.equal(L({ subject: "Standard Maths" }, null), "Standard Maths");
  assert.equal(L({ subject: "Extended Essay" }, null), "Extended Essay");
  assert.equal(L({ subject: "Maths" }, { level: "Sec 4 G3" }), "Sec 4 · Maths");   // the student's own G3 is not a lesson stream
  assert.equal(L({ subject: "G2" }, null), "G2");                                   // a subject that is only a code stays
  assert.equal(L({ subject: "Sociology" }, null), "Sociology");
  assert.equal(L({ subject: "PSLE Math" }, null), "PSLE Math");
});
test("a different code in the text than in the column is kept visible rather than dropped", () => {
  const p = S.classParts({ subject: "Maths G3", stream: "G2" }, null);
  assert.equal(p.stream, "G2"); assert.equal(p.subject, "Maths G3");
});

// ------------------------------------------------------------------------------------------------ invoice line (D1)
test("invoice line: 'Maths G2 · Sec 2', several subjects, old and new rows give the same text", () => {
  assert.equal(S.invoiceLine([{ subject: "Maths", stream: "G2", level: "Sec 2" }], stu), "Maths G2 · Sec 2");
  assert.equal(S.invoiceLine([{ subject: "Maths G2", level: "Sec 2" }], stu), "Maths G2 · Sec 2");
  assert.equal(S.invoiceLine([{ subject: "Maths", level: "G2" }], stu), "Maths G2 · Sec 2");
  assert.equal(S.invoiceLine([{ subject: "Maths", stream: "G2" }, { subject: "Maths G2", level: "G2" }, { subject: "Maths", stream: "G2" }], stu), "Maths G2 · Sec 2");
  assert.equal(S.invoiceLine([{ subject: "A-Math", stream: "G2" }, { subject: "E-Math", stream: "G3" }], { level: "Sec 4" }), "A-Math G2, E-Math G3 · Sec 4");
  assert.equal(S.invoiceLine([{ subject: "A-Math G3 + Physics G2" }], { level: "Sec 4" }), "A-Math G3, Physics G2 · Sec 4");
  assert.equal(S.invoiceLine([{ subject: "English" }], { level: "" }), "English");
  assert.equal(S.invoiceLine([], stu), "");
  assert.equal(S.invoiceLine([{ subject: "Maths", level: "Sec 2" }, { subject: "Maths", level: "Sec 3" }], null), "Maths · Sec 2 / Sec 3");
});

// ------------------------------------------------------------------------------------------------ cleaning + saving
test("cleaning: trim, collapse spaces, letter codes upper-cased, words as typed, max lengths", () => {
  assert.equal(S.cleanStream("  g2 "), "G2"); assert.equal(S.cleanStream("hl"), "HL"); assert.equal(S.cleanStream("Core"), "Core");
  assert.equal(S.cleanStream("N(A)"), "N(A)"); assert.equal(S.cleanStream("my  own   one"), "my own one");
  assert.equal(S.cleanStream("x".repeat(30)).length, 20); assert.equal(S.cleanStream(null), "");
  assert.equal(S.cleanYear("y".repeat(50)).length, 40); assert.equal(S.cleanSubject("s".repeat(80)).length, 60);
  assert.equal(S.DEFAULTS.join(" "), "G1 G2 G3 SL HL H1 H2 H3 Core Extended Foundation Standard");
});
test("subjectFields: one subject -> subject + stream columns; several -> text encoding, stream null", () => {
  assert.deepStrictEqual(S.subjectFields([{ name: "Maths", stream: "g2" }]), { subject: "Maths", stream: "G2" });
  assert.deepStrictEqual(S.subjectFields([{ name: "Maths", stream: "" }]), { subject: "Maths", stream: null });
  assert.deepStrictEqual(S.subjectFields([{ name: "A-Math", g: "G3" }, { name: "Physics", stream: "G2" }]), { subject: "A-Math G3 + Physics G2", stream: null });
  assert.deepStrictEqual(S.subjectFields([]), { subject: null, stream: null });
  assert.deepStrictEqual(S.subjectFields([{ name: " ", stream: "G2" }]), { subject: null, stream: null });
});
test("prepareWrite: stream only written when non-empty (null only to clear a stored one); off -> folded into level", () => {
  const row = { subject: "Maths", level: "Sec 2", stream: "G2" };
  assert.deepStrictEqual(S.prepareWrite(row, true, false), { subject: "Maths", level: "Sec 2", stream: "G2" });
  assert.ok(!("stream" in S.prepareWrite({ subject: "Maths", level: "Sec 2", stream: "" }, true, false)), "empty + nothing stored: no key at all");
  assert.ok(!("stream" in S.prepareWrite({ subject: "Maths", stream: null }, true, false)));
  assert.strictEqual(S.prepareWrite({ subject: "Maths", stream: "" }, true, true).stream, null, "clearing a stored stream sends null");
  assert.deepStrictEqual(S.prepareWrite(row, false, false), { subject: "Maths", level: "Sec 2 G2" });   // old shape, still readable
  assert.deepStrictEqual(S.prepareWrite({ subject: "Maths", level: null, stream: "G2" }, false, false), { subject: "Maths", level: "G2" });
  assert.deepStrictEqual(S.prepareWrite({ subject: "Maths", level: "Sec 2", stream: "" }, false, false), { subject: "Maths", level: "Sec 2" });
  // the folded shape reads back as the same label
  assert.equal(L(S.prepareWrite(row, false), null), "Sec 2 · G2 · Maths");
});

// ------------------------------------------------------------------------------------------------ the column is missing (PostgREST)
// A tiny stand-in for supabase-js talking to a database WITHOUT the stream column, with the same errors PostgREST sends.
function fakeDb(hasColumn) {
  const calls = [];
  const rows = [];
  const missingSel = (t) => ({ code: "42703", details: null, hint: null, message: `column ${t}.stream does not exist` });
  const missingWrite = (t) => ({ code: "PGRST204", details: null, hint: null, message: `Could not find the 'stream' column of '${t}' in the schema cache` });
  return {
    calls, rows,
    select(table, cols) {
      calls.push(["select", cols]);
      if (!hasColumn && /\bstream\b/.test(cols)) return Promise.resolve({ data: null, error: missingSel(table) });
      return Promise.resolve({ data: rows.map((r) => Object.assign({}, r)), error: null });
    },
    insert(table, row) {
      calls.push(["insert", Object.keys(row)]);
      if (!hasColumn && "stream" in row) return Promise.resolve({ data: null, error: missingWrite(table) });
      rows.push(row); return Promise.resolve({ data: null, error: null });
    },
    update(table, row) {
      calls.push(["update", Object.keys(row)]);
      if (!hasColumn && "stream" in row) return Promise.resolve({ data: null, error: missingWrite(table) });
      Object.assign(rows[0] || {}, row); return Promise.resolve({ data: null, error: null });
    }
  };
}
const mem = () => { let v = null; return { get: () => v, set: (x) => { v = x; } }; };

test("isMissingStreamError recognises both PostgREST shapes and nothing else", () => {
  assert.ok(S.isMissingStreamError({ code: "42703", message: "column lessons.stream does not exist" }));
  assert.ok(S.isMissingStreamError({ code: "PGRST204", message: "Could not find the 'stream' column of 'recurring_slots' in the schema cache" }));
  assert.ok(S.isMissingStreamError({ message: 'column "stream" of relation "lessons" does not exist' }));
  assert.ok(!S.isMissingStreamError(null));
  assert.ok(!S.isMissingStreamError({ code: "42703", message: "column lessons.charge_note does not exist" }), "another missing column is not ours");
  assert.ok(!S.isMissingStreamError({ code: "23505", message: "duplicate key value violates unique constraint" }));
  assert.ok(!S.isMissingStreamError({ code: "42501", message: "new row violates row-level security policy for table \"stream_notes\"" }));
});
test("column MISSING: a select that asks for stream retries without it, once, and returns the rows", async () => {
  const db = fakeDb(false); db.rows.push({ id: 1, subject: "Maths", level: "G2" });
  const g = S.createGuard(mem());
  const res = await g.run((on) => db.select("lessons", "id,subject,level" + (on ? ",stream" : "")));
  assert.equal(res.error, null); assert.equal(res.data.length, 1);
  assert.deepStrictEqual(db.calls.map((c) => c[1]), ["id,subject,level,stream", "id,subject,level"]);
  assert.ok(g.missing());
  assert.equal(L(res.data[0], { level: "Sec 2" }), "Sec 2 · G2 · Maths", "old row still labelled correctly");
  // remembered: the next query does not even try
  db.calls.length = 0;
  await g.run((on) => db.select("lessons", g.cols("id,subject,level")));
  assert.deepStrictEqual(db.calls.map((c) => c[1]), ["id,subject,level"]);
});
test("column MISSING: an insert with a stream saves in the old shape (stream folded into level), nothing is lost", async () => {
  const db = fakeDb(false), g = S.createGuard(mem());
  const row = { subject: "Maths", level: "Sec 2", stream: "G2", lesson_date: "2026-12-07" };
  const res = await g.run((on) => db.insert("lessons", S.prepareWrite(row, on, false)));
  assert.equal(res.error, null);
  assert.equal(db.rows.length, 1);
  assert.ok(!("stream" in db.rows[0]));
  assert.equal(db.rows[0].level, "Sec 2 G2");
  assert.equal(L(db.rows[0], { level: "Sec 2" }), "Sec 2 · G2 · Maths");
  assert.deepStrictEqual(db.calls.map((c) => c[0]), ["insert", "insert"]);       // failed once, then the folded retry
});
test("column MISSING: a write WITHOUT a stream never touches the column, so it never fails and never retries", async () => {
  const db = fakeDb(false), g = S.createGuard(mem());
  const res = await g.run((on) => db.insert("recurring_slots", S.prepareWrite({ subject: "English", level: "Sec 2", stream: "" }, on, false)));
  assert.equal(res.error, null);
  assert.equal(db.calls.length, 1); assert.deepStrictEqual(db.calls[0][1], ["subject", "level"]);
});
test("column MISSING: an update with a stream retries folded; a different error is returned untouched, no retry", async () => {
  const db = fakeDb(false); db.rows.push({ id: 1 });
  const g = S.createGuard(mem());
  const up = await g.run((on) => db.update("lessons", S.prepareWrite({ subject: "Maths", level: null, stream: "HL" }, on, false)));
  assert.equal(up.error, null); assert.equal(db.rows[0].level, "HL");
  const other = { code: "23514", message: "new row for relation \"lessons\" violates check constraint" };
  let n = 0; const res = await S.createGuard(mem()).run(() => { n++; return Promise.resolve({ data: null, error: other }); });
  assert.equal(n, 1); assert.strictEqual(res.error, other);
});
test("column PRESENT: stream goes through as a column on read and write, no fallback, no folding", async () => {
  const db = fakeDb(true), g = S.createGuard(mem());
  await g.run((on) => db.insert("lessons", S.prepareWrite({ subject: "Maths", level: "Sec 2", stream: "g2" }, on, false)));
  assert.deepStrictEqual(db.rows[0], { subject: "Maths", level: "Sec 2", stream: "G2" });
  const res = await g.run((on) => db.select("lessons", "id,subject,level" + (on ? ",stream" : "")));
  assert.equal(res.error, null); assert.ok(!g.missing());
  assert.deepStrictEqual(db.calls.map((c) => c[0]), ["insert", "select"]);
  assert.equal(L(res.data[0], { level: "Sec 3" }), "Sec 2 · G2 · Maths");
});
test("the missing flag is remembered across page loads for ten minutes, then forgotten (a migration mid-session)", async () => {
  let t = 1000; const store = mem();
  const g1 = S.createGuard(store, () => t); g1.mark();
  const g2 = S.createGuard(store, () => t + 60 * 1000);       // next page, one minute later
  assert.ok(g2.missing()); assert.equal(g2.cols("id"), "id");
  const g3 = S.createGuard(store, () => t + 11 * 60 * 1000);  // eleven minutes later: try again
  assert.ok(!g3.missing()); assert.equal(g3.cols("id"), "id,stream");
  // a broken store (private mode) must not throw
  const bad = S.createGuard({ get() { throw new Error("x"); }, set() { throw new Error("x"); } });
  assert.ok(!bad.missing()); bad.mark(); assert.ok(bad.missing());
});

// ------------------------------------------------------------------------------------------------ "Move up a year" stays untouched
test("Move up a year: still only changes level; the ladder ignores stream words and the slot update never names stream", () => {
  const L2 = require("../assets/js/year-ladder.js");
  assert.equal(L2.nextYear("Sec 2 G3").to, "Sec 3 G3");
  const js = read("assets/js/students.js");
  const i = js.indexOf('from("recurring_slots").update({level:r.plan.to})');
  assert.ok(i > 0, "slot follow-up still updates level only");
  assert.ok(!/update\(\{[^}]*stream/.test(js), "students.js never writes stream");
});

// ------------------------------------------------------------------------------------------------ wiring guards
test("every page that loads app.js loads stream-core.js first (app.js needs window.TDStream)", () => {
  for (const f of fs.readdirSync(path.join(__dirname, "..")).filter((x) => x.endsWith(".html"))) {
    const h = read(f), a = h.search(/assets\/js\/app\.js/);
    if (a < 0) continue;
    const s = h.search(/assets\/js\/stream-core\.js/);
    assert.ok(s >= 0 && s < a, f + " must load stream-core.js before app.js");
  }
  const cal = read("calendar.html");
  assert.ok(cal.indexOf("stream-core.js") < cal.indexOf("gcal-core.js"), "gcal-core reads TDStream");
});
test("no page asks the database for `stream` except inside TL.sg.run (so a missing column can never break a page)", () => {
  const dir = path.join(__dirname, "..", "assets/js");
  for (const f of fs.readdirSync(dir).filter((x) => x.endsWith(".js") && x !== "stream-core.js")) {
    const js = read("assets/js/" + f);
    for (const m of js.matchAll(/\.select\([^)]*stream[^)]*\)/g)) {
      assert.match(m[0], /on\?",stream"/, f + ": " + m[0].slice(0, 90));
    }
  }
  const api = read("api/gcal.js");
  assert.match(api, /isMissingStreamError/);
});
test("the stream column is never written by a page when empty: every write path goes through prepareWrite", () => {
  for (const f of ["planner.js", "ledger.js", "calendar.js", "student.js"]) assert.match(read("assets/js/" + f), /TL\.sg\.(payload|run)/, f);
});
test("Google Calendar text: 'Year:' and 'Stream:' lines, title 'name · Subject Stream', old and new rows give the same event", () => {
  const G = require("../assets/js/gcal-core.js");
  const ctx = { names: { 7: "Ann" }, locs: {}, levels: { 7: "Sec 2" }, owner: "o" };
  const base = { id: 1, student_id: 7, lesson_date: "2026-12-07", start_time: "16:00:00", end_time: "17:00:00", amount: 50, paid: false, status: "scheduled" };
  const a = G.gEvent(Object.assign({ subject: "Maths", stream: "G2", level: "Sec 2" }, base), ctx);
  const b = G.gEvent(Object.assign({ subject: "Maths G2", level: null }, base), ctx);        // old: stream in the text
  const c = G.gEvent(Object.assign({ subject: "Maths", level: "G2" }, base), ctx);           // old: stream in the level box
  assert.equal(a.summary, "Ann · Maths G2");
  assert.deepStrictEqual([a.summary, a.description], [b.summary, b.description]);
  assert.deepStrictEqual([a.summary, a.description], [c.summary, c.description]);
  assert.match(a.description, /^Year: Sec 2\nStream: G2\nAmount: S\$50/);
  const plain = G.gEvent(Object.assign({ subject: "English", level: null }, base), { names: { 7: "Ann" }, locs: {}, owner: "o" });
  assert.equal(plain.summary, "Ann · English"); assert.ok(!/Stream|Year/.test(plain.description));
});

// ------------------------------------------------------------------------------------------------ one look for 1 and 2+ subjects
// Owner feedback: a student with several subjects must look like one with a single subject: each subject followed by its OWN
// stream pill, the year once in grey. classHtml is the one builder every screen uses.
const H = (row, st, o) => S.classHtml(row, st === undefined ? stu : st, o);
const PILL = (t) => `<span class="cls-pill">${t}</span>`, ONE = (n, p) => `<span class="cls-one"><span class="cls-sub">${n}</span>${p ? " " + PILL(p) : ""}</span>`, YR = (y) => `<span class="cls-yr">${y}</span>`;
const one = { subject: "Maths", stream: "G2" }, two = { subject: "A-Math G3 + Physics G2" };
test("markup: one subject = name + its pill + year once; two subjects = the same pieces twice, year still once", () => {
  assert.equal(H(one), ONE("Maths", "G2") + " " + YR("Sec 2"));
  assert.equal(H(two, { level: "Sec 4" }), ONE("A-Math", "G3") + " " + ONE("Physics", "G2") + " " + YR("Sec 4"));
  assert.equal((H(two).match(/cls-yr/g) || []).length, 1);
});
test("markup: every pill is the same element, in the same class, for one and for several subjects", () => {
  const pills = (h) => h.match(/<span class="cls-pill">[^<]*<\/span>/g);
  assert.deepStrictEqual(pills(H(one)), [PILL("G2")]);
  assert.deepStrictEqual(pills(H(two)), [PILL("G3"), PILL("G2")]);
  assert.ok(!/G3 \+|\+/.test(H(two).replace(/<[^>]*>/g, "")), "no '+ ' text encoding leaks into the display");
});
test("markup: a subject with no stream has no pill; a mixed pair keeps each pill with its own subject", () => {
  assert.equal(H({ subject: "English" }), ONE("English", "") + " " + YR("Sec 2"));
  assert.equal(H({ subject: "A-Math G3 + English" }), ONE("A-Math", "G3") + " " + ONE("English", "") + " " + YR("Sec 2"));
});
test("markup: old rows (stream inside the subject or the level box) look the same as migrated ones, for one and for several", () => {
  assert.equal(H({ subject: "Maths G2" }), H(one));
  assert.equal(H({ subject: "Maths", level: "G2" }), H(one));
  assert.equal(H({ subject: "Maths", stream: "G2", level: "Sec 2" }), H(one));
});
test("markup phone: the year is short (S2), pills unchanged, one and several alike", () => {
  assert.equal(H(one, undefined, { phone: true }), ONE("Maths", "G2") + " " + YR("S2"));
  assert.equal(H(two, { level: "Sec 4" }, { phone: true }), ONE("A-Math", "G3") + " " + ONE("Physics", "G2") + " " + YR("S4"));
});
test("markup options: noYear, plain, noStream and streamOnly (records table columns)", () => {
  assert.ok(!/cls-yr/.test(H(two, undefined, { noYear: true })));
  assert.match(H(one, undefined, { plain: true }), /cls-nm/);
  assert.equal(H(two, undefined, { noStream: true, noYear: true }), '<span class="cls-one"><span class="cls-sub">A-Math</span></span><span class="cls-sep">,</span> <span class="cls-one"><span class="cls-sub">Physics</span></span>');
  assert.equal(H(one, undefined, { streamOnly: true }), PILL("G2"));
  assert.equal(H(two, undefined, { streamOnly: true }), PILL("G3") + " " + PILL("G2"));
  assert.equal(H({ subject: "A-Math G3 + English" }, undefined, { streamOnly: true }), PILL("G3") + ' <span class="muted">—</span>');
});
test("markup escapes the tutor's own words", () => {
  assert.ok(!/<img/.test(H({ subject: "<img src=x onerror=1>", stream: "G2" })));
  assert.match(H({ subject: "Maths", stream: "A&B" }), /A&amp;B/);
});
test("text labels for 1 and 2+ subjects: long / short / phone, stream kept, year dropped first on a phone", () => {
  assert.equal(L(one, stu, "long"), "Sec 2 · G2 · Maths");
  assert.equal(L(two, { level: "Sec 4" }, "long"), "Sec 4 · A-Math G3 + Physics G2");
  assert.equal(L(one, stu, "short"), "S2 · G2 · Maths");
  assert.equal(L(two, { level: "Sec 4" }, "short"), "S4 · A-Math G3 + Physics G2");
  assert.equal(L(one, stu, "phone"), "S2 · G2 · Maths");
  assert.equal(L(two, { level: "Sec 4" }, "phone", { max: 40 }), "S4 · A-Math G3 + Physics G2");
  assert.equal(L(two, { level: "Sec 4" }, "phone", { max: 26 }), "A-Math G3 + Physics G2");     // year dropped first, both streams stay
});
test("invoice line and Google Calendar title stay as decided (D1): the display change does not touch them", () => {
  assert.equal(S.invoiceLine([{ subject: "Maths", stream: "G2" }], stu), "Maths G2 · Sec 2");
  assert.equal(S.invoiceLine([{ subject: "A-Math G2 + E-Math G3" }], { level: "Sec 4" }), "A-Math G2, E-Math G3 · Sec 4");
  const G = require("../assets/js/gcal-core.js"), ctx = { names: { 7: "Ann" }, locs: {}, levels: { 7: "Sec 4" }, owner: "o" };
  const base = { id: 1, student_id: 7, lesson_date: "2026-12-07", start_time: "16:00:00", end_time: "17:00:00", amount: 50, paid: false, status: "scheduled" };
  assert.equal(G.gEvent(Object.assign({ subject: "A-Math G3 + Physics G2" }, base), ctx).summary, "Ann · A-Math G3 + Physics G2");
});
test("every screen that shows a class uses classHtml (no hand-built pill markup left)", () => {
  for (const f of ["calendar.js", "planner.js", "ledger.js", "student.js"]) {
    const src = read("assets/js/" + f);
    assert.match(src, /classHtml/, f);
    assert.ok(!/class="cls-pill"/.test(src), f + " builds its own pill");
  }
});
