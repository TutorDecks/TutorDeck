// "Move up a year" ladder (assets/js/year-ladder.js): spellings, stream words kept, top of range, not recognised.
const test = require("node:test"), assert = require("node:assert");
const L = require("../assets/js/year-ladder.js");
const to = (s) => L.nextYear(s).to;

test("every common spelling moves up one year and keeps the tutor's own style", () => {
  const cases = [
    ["P1", "P2"], ["P5", "P6"], ["p4", "p5"], ["Pri 1", "Pri 2"], ["Pri5", "Pri6"], ["Pri. 3", "Pri. 4"],
    ["Primary 5", "Primary 6"], ["primary 2", "primary 3"], ["PRIMARY 4", "PRIMARY 5"],
    ["Sec 1", "Sec 2"], ["Sec2", "Sec3"], ["sec 3", "sec 4"], ["Secondary 2", "Secondary 3"], ["Secondary1", "Secondary2"],
    ["S1", "S2"], ["S2", "S3"], ["s 3", "s 4"],
    ["J1", "J2"], ["j 1", "j 2"], ["JC 1", "JC 2"], ["JC1", "JC2"], ["jc1", "jc2"], ["Junior College 1", "Junior College 2"],
    ["  Sec 2  ", "  Sec 3  "],
  ];
  for (const [from, want] of cases) { const r = L.nextYear(from); assert.equal(r.status, "next", from); assert.equal(r.to, want, from); assert.equal(r.from, from); }
});
test("the whole ladder: Pri 1-5, Sec 1-3 and JC 1 have a next year", () => {
  for (let n = 1; n <= 5; n++) assert.equal(to("Pri " + n), "Pri " + (n + 1));
  for (let n = 1; n <= 3; n++) assert.equal(to("Sec " + n), "Sec " + (n + 1));
  assert.equal(to("JC 1"), "JC 2");
});
test("stream and subject-level words stay attached, unchanged", () => {
  assert.equal(to("Sec 2 G3"), "Sec 3 G3");
  assert.equal(to("Sec 1 Express"), "Sec 2 Express");
  assert.equal(to("Sec 2 Core"), "Sec 3 Core");
  assert.equal(to("Sec 3 (NA)"), "Sec 4 (NA)");
  assert.equal(to("Sec2 G1 / G2"), "Sec3 G1 / G2");
  assert.equal(to("Sec 3E"), "Sec 4E");
  assert.equal(to("P5 Foundation"), "P6 Foundation");
  assert.equal(to("G3 Sec 2"), "G3 Sec 3");
  assert.equal(to("Pri 4, Higher Chinese"), "Pri 5, Higher Chinese");
  assert.equal(to("J1 H2"), "J2 H2");
});
test("top of range: Pri 6, Sec 4, Sec 5, JC 2 are not moved (to is null), stream words or not", () => {
  for (const s of ["Pri 6", "P6", "Primary 6", "Sec 4", "Sec4", "S4", "Secondary 4", "Sec 5", "S5", "JC 2", "J2", "JC2", "Sec 4 G3", "Sec 4 Express", "P6 PSLE"]) {
    const r = L.nextYear(s); assert.equal(r.status, "top", s); assert.equal(r.to, null, s); assert.equal(r.from, s);
  }
});
test("not recognised: blank, no year, out of range, ambiguous or look-alike words", () => {
  for (const s of ["", "   ", null, undefined, "G3", "Express", "Year 5", "Grade 5", "Sec", "Pri", "Pri 7", "Sec 6", "Sec 0", "JC 3", "J3",
                   "Sec 12", "Maths 2", "ES2", "Science 3", "Sec 2 / J1", "Pri 5 and Sec 1", "2024", "N Level"]) {
    const r = L.nextYear(s); assert.equal(r.status, "unrecognised", String(s)); assert.equal(r.to, null, String(s));
  }
  assert.equal(L.nextYear(null).from, "");
});
test("parse reports track and year; nextYear does not mutate or throw on odd input", () => {
  assert.deepEqual([L.parse("Secondary 3").track, L.parse("Secondary 3").year], ["sec", 3]);
  assert.deepEqual([L.parse("J1").track, L.parse("J1").year], ["jc", 1]);
  assert.equal(L.parse("hello"), null);
  assert.equal(L.nextYear(123).status, "unrecognised");
});
