// Year ladder for "Move up a year" (Students page). Pure: no DOM, no database.
//
//   TDYearLadder.nextYear("Sec 2 G3") -> { status:"next", from:"Sec 2 G3", to:"Sec 3 G3", track:"sec", year:2 }
//   status is "next" (to = the new text), "top" (last year of the ladder, to = null) or "unrecognised" (to = null).
//
// The text in students.level is free typing. We find ONE year token in it (Pri/Primary/P 1-6, Sec/Secondary/S 1-5,
// JC/J 1-2, any case, optional space or dot), change only that digit, and keep every other character exactly as typed,
// so stream words (G1/G2/G3, Core, Express, NA ...) and the tutor's own style ("Sec2", "S2", "Secondary 2") survive.
// Top of range, by owner decision: Pri 6, Sec 4 and Sec 5, JC 2. Those are never moved automatically.
(function (root, factory) {
  if (typeof module === "object" && module.exports) module.exports = factory();
  else root.TDYearLadder = factory();
})(typeof self !== "undefined" ? self : this, function () {
  "use strict";
  var LADDER = { pri: { name: "Pri", max: 6, top: 6 }, sec: { name: "Sec", max: 5, top: 4 }, jc: { name: "JC", max: 2, top: 2 } };
  // a year word, then its digit; the word must start the text or follow a non-letter/digit (so "ES2" or "Maths 2" don't match)
  var RE = /(^|[^a-z0-9])(primary|pri|p|secondary|sec|s|junior\s*college|jc|j)\s*\.?\s*(\d)(?!\d)/gi;
  function trackOf(word) {
    var w = word.toLowerCase().replace(/\s+/g, "");
    if (w === "primary" || w === "pri" || w === "p") return "pri";
    if (w === "secondary" || w === "sec" || w === "s") return "sec";
    return "jc";
  }
  // -> { track, year, digitIndex } or null (nothing found, two different year words, or a year outside the ladder)
  function parse(text) {
    var t = String(text == null ? "" : text), found = [], m;
    RE.lastIndex = 0;
    while ((m = RE.exec(t))) found.push({ track: trackOf(m[2]), year: +m[3], digitIndex: m.index + m[0].length - 1 });
    if (found.length !== 1) return null;
    var f = found[0], lad = LADDER[f.track];
    if (f.year < 1 || f.year > lad.max) return null;
    return f;
  }
  function nextYear(text) {
    var from = text == null ? "" : String(text), p = parse(from);
    if (!p) return { status: "unrecognised", from: from, to: null, track: null, year: null };
    if (p.year >= LADDER[p.track].top) return { status: "top", from: from, to: null, track: p.track, year: p.year };
    return { status: "next", from: from, to: from.slice(0, p.digitIndex) + (p.year + 1) + from.slice(p.digitIndex + 1), track: p.track, year: p.year };
  }
  return { LADDER: LADDER, parse: parse, nextYear: nextYear };
});
