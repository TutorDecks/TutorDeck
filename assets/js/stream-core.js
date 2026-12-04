// Year · Stream · Subject (solo site). Pure: no DOM, no database client, safe to unit-test in Node.
//
//   Year    = the student's school year ("Sec 2"), kept in students.level; a lesson / slot may hold a frozen copy in .level.
//   Stream  = G1 G2 G3 SL HL H1 H2 H3 Core Extended Foundation Standard (+ the tutor's own), in the NEW column `stream`.
//   Subject = the name only ("Maths"). Several subjects keep today's text encoding: "A-Math G3 + Physics G2".
//
// Two jobs live here:
//   1. LABELS   classParts / classLabel / invoiceLine — one place that decides what a row looks like, for rows that
//               already have `stream` AND for old rows that still hold "G2" inside level or subject (never twice).
//   2. COLUMN   createGuard — the `stream` column ships separately (db/migration_year_stream.sql). Until it is on the
//               database the pages must keep working: selects retry without it, writes fold the stream back into the old
//               `level` text, and the miss is remembered so it costs one failed request, not one per query.
(function (root, factory) {
  if (typeof module === "object" && module.exports) module.exports = factory();
  else root.TDStream = factory();
})(typeof self !== "undefined" ? self : this, function () {
  "use strict";

  var DEFAULTS = ["G1", "G2", "G3", "SL", "HL", "H1", "H2", "H3", "Core", "Extended", "Foundation", "Standard"];
  var MAX = { stream: 20, year: 40, subject: 60 };
  var CODE = "(?:G[1-3]|H[1-3]|SL|HL)";
  var WORD = "(?:Core|Extended|Foundation|Standard)";
  var RE_CODE_ONLY = new RegExp("^" + CODE + "$", "i");
  var RE_STREAM_ONLY = new RegExp("^(?:" + CODE + "|" + WORD + ")$", "i");
  var RE_YEAR_CODE = new RegExp("^(.+?)\\s+(" + CODE + ")$", "i");           // "Sec 4 G3"
  var RE_SUB_LEAD = new RegExp("^(" + CODE + ")[\\s:\\-]+(\\S.*)$", "i");     // "G2 Math"
  var RE_SUB_TAIL = new RegExp("^(\\S.*?)[\\s:\\-]*\\(?(" + CODE + ")\\)?$", "i"); // "Math G2", "Physics (SL)"
  var RE_PLUS = /\s+\+\s+/;

  function s(v) { return v == null ? "" : String(v); }
  function squash(v) { return s(v).replace(/\s+/g, " ").trim(); }
  function isCode(v) { return RE_CODE_ONLY.test(s(v).trim()); }
  function canon(v) {                       // chip casing: letter codes upper-case, words as typed
    v = squash(v); return isCode(v) ? v.toUpperCase() : v;
  }
  function cleanStream(v) { return canon(v).slice(0, MAX.stream).trim(); }
  function cleanYear(v) { return squash(v).slice(0, MAX.year); }
  function cleanSubject(v) { return squash(v).slice(0, MAX.subject); }
  function orNull(v) { return v ? v : null; }

  // ---- one subject, old text -> {name, stream} -------------------------------------------------------------------
  // Only letter CODES are pulled out of a subject ("Maths G2"); words like Core/Standard stay (owner decision D4).
  function splitSubject(text) {
    var t = squash(text), m;
    if (!t) return { name: "", stream: "" };
    if (RE_CODE_ONLY.test(t)) return { name: t, stream: "" };          // the subject IS just a code: leave it
    if ((m = RE_SUB_LEAD.exec(t))) return { name: squash(m[2]), stream: m[1].toUpperCase() };
    if ((m = RE_SUB_TAIL.exec(t)) && !/[\s\-:]$/.test(m[1])) return { name: squash(m[1]), stream: m[2].toUpperCase() };
    return { name: t, stream: "" };
  }
  // ---- a level box, old text -> {year, stream} -------------------------------------------------------------------
  function splitLevel(text) {
    var t = squash(text), m;
    if (!t) return { year: "", stream: "" };
    if (RE_STREAM_ONLY.test(t)) return { year: "", stream: canon(t) };   // "G2" or "Core" typed in the level box
    if ((m = RE_YEAR_CODE.exec(t))) return { year: m[1], stream: m[2].toUpperCase() };
    return { year: t, stream: "" };
  }
  // A year text with any stream code stripped ("Sec 4 G3" -> "Sec 4"; "G2" -> "").
  function yearOnly(text) { return splitLevel(text).year; }

  // ---- the parts of one row ---------------------------------------------------------------------------------------
  // row: {subject, level, stream}; student: {level} (optional; supplies the year when the row holds none).
  // -> { year, stream, subject, subjects:[{name, stream}], multi }
  //    `subject` is the display text: the plain name, or "A-Math G3 + Physics G2" for several.
  function subjectsOf(row) {
    var txt = squash(row && row.subject); if (!txt) return [];
    var parts = txt.split(RE_PLUS).map(squash).filter(Boolean);
    if (parts.length > 1) {                                            // several: each part carries its own stream in the text
      return parts.map(function (p) { var x = splitSubject(p); return { name: x.name || p, stream: x.stream, g: x.stream }; });
    }
    var col = cleanStream(row && row.stream), x = splitSubject(parts[0]), name = x.name || parts[0], st = col;
    if (col) { if (x.stream && x.stream.toUpperCase() !== col.toUpperCase()) name = parts[0]; }   // a different code in the text: keep the text, never lose it
    else st = x.stream || splitLevel(row && row.level).stream;
    return [{ name: name, stream: st, g: st }];
  }
  function classParts(row, student) {
    row = row || {};
    var subs = subjectsOf(row), multi = subs.length > 1, lv = splitLevel(row.level);
    var stream = multi ? "" : (subs[0] ? subs[0].stream : (cleanStream(row.stream) || lv.stream));
    var year = lv.year || yearOnly(student && student.level);          // frozen copy first, else the student's current year
    var subject = multi ? subs.map(function (u) { return u.name + (u.stream ? " " + u.stream : ""); }).join(" + ") : (subs[0] ? subs[0].name : "");
    return { year: year, stream: stream, subject: subject, subjects: subs, multi: multi };
  }

  // ---- labels --------------------------------------------------------------------------------------------------------
  function shortYear(y) {                                              // Sec 2 -> S2, Primary 5 -> P5, Grade 11 -> Gr 11
    y = squash(y); var m;
    if (!y) return "";
    if ((m = /^(?:secondary|sec|s)\s*\.?\s*(\d)$/i.exec(y))) return "S" + m[1];
    if ((m = /^(?:primary|pri|p)\s*\.?\s*(\d)$/i.exec(y))) return "P" + m[1];
    if ((m = /^(?:grade|gr|g)\s*\.?\s*(\d{1,2})$/i.exec(y)) && !/^g\s*[1-3]$/i.test(y)) return "Gr " + m[1];
    if (/^(?:jc|j)\s*\.?\s*\d$/i.test(y)) return y.replace(/\s+/g, "").toUpperCase();
    return y.length > 6 ? y.slice(0, 5) + "…" : y;
  }
  function cut(t, n) { t = s(t); return n > 0 && t.length > n ? t.slice(0, Math.max(1, n - 1)).trim() + "…" : t; }
  // mode "long"  -> "Sec 2 · G2 · Maths"
  //      "short" -> "S2 · G2 · Maths"
  //      "phone" -> short, and when it still exceeds opts.max (default 26): drop the Year, then cut the Subject; the Stream stays.
  function classLabel(row, student, mode, opts) {
    var p = classParts(row, student), sep = " · ";
    mode = mode || "long";
    var y = mode === "long" ? p.year : shortYear(p.year);
    function join(a) { return a.filter(Boolean).join(sep); }
    var out = join([y, p.stream, p.subject]);
    if (mode !== "phone") return out;
    var max = (opts && opts.max) || 26;
    if (out.length <= max) return out;
    out = join([p.stream, p.subject]);
    if (out.length <= max) return out;
    var room = max - (p.stream ? p.stream.length + sep.length : 0);
    return join([p.stream, cut(p.subject, room)]);
  }

  // ---- markup: one builder for every screen that SHOWS a class (owner feedback: several subjects must look like one) --------
  // Each subject is followed by its OWN stream pill; the year follows once, in grey. Single and several subjects share the
  // same pieces, so they cannot drift apart:
  //   <span class="cls-one"><span class="cls-sub">Maths</span> <span class="cls-pill">G2</span></span> … <span class="cls-yr">Sec 2</span>
  // opts: phone (short year S2), noYear, noStream (subject names only, e.g. a table with its own Stream column), plain (no bold),
  //       esc (override), streamOnly (just the pills, same order, a muted dash for a subject with none).
  function escHtml(v) { return s(v).replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;").replace(/"/g, "&quot;"); }
  function pill(st) { return '<span class="cls-pill">' + escHtml(st) + '</span>'; }
  function classHtml(row, student, opts) {
    opts = opts || {};
    var p = classParts(row, student), subs = p.subjects, one = [], out = [], y;
    if (opts.streamOnly) {
      var pills = subs.map(function (u) { return u.stream ? pill(u.stream) : '<span class="muted">—</span>'; });
      if (!pills.length && p.stream) pills = [pill(p.stream)];
      return pills.join(" ");
    }
    subs.forEach(function (u) {
      var name = '<span class="' + (opts.plain ? "cls-nm" : "cls-sub") + '">' + escHtml(u.name) + '</span>';
      one.push('<span class="cls-one">' + name + (u.stream && !opts.noStream ? " " + pill(u.stream) : "") + '</span>');
    });
    if (!subs.length && p.stream && !opts.noStream) one.push('<span class="cls-one">' + pill(p.stream) + '</span>');
    if (opts.noStream && one.length > 1) one = [one.join('<span class="cls-sep">,</span> ')];   // names only: a grey comma keeps them apart
    out = out.concat(one);
    y = opts.phone ? shortYear(p.year) : p.year;
    if (y && !opts.noYear) out.push('<span class="cls-yr">' + escHtml(y) + '</span>');
    return out.join(" ");
  }

  // ---- invoice / ledger line (owner decision D1): "Maths G2 · Sec 2", "A-Math G2, E-Math G3 · Sec 4" -----------------
  // rows: lessons (or slots); student: {level}. Built from the fields; an old row that still has "G2" in its text
  // gives the same line as a migrated one, and the stream is never printed twice.
  function invoiceLine(rows, student) {
    var seen = {}, names = [], years = [], yseen = {};
    (rows || []).forEach(function (r) {
      var p = classParts(r, student);
      p.subjects.forEach(function (u) {
        var t = u.name + (u.stream ? " " + u.stream : ""), k = t.toLowerCase();
        if (t && !seen[k]) { seen[k] = 1; names.push(t); }
      });
      if (!p.subjects.length && p.stream) { var k2 = p.stream.toLowerCase(); if (!seen[k2]) { seen[k2] = 1; names.push(p.stream); } }
      var yk = p.year.toLowerCase(); if (p.year && !yseen[yk]) { yseen[yk] = 1; years.push(p.year); }
    });
    return [names.join(", "), years.join(" / ")].filter(Boolean).join(" · ");
  }

  // ---- saving -------------------------------------------------------------------------------------------------------
  // Fields to write for one subject / several. list: [{name, stream}]. Mirrors the old subjectFields.
  function subjectFields(list) {
    list = (list || []).map(function (u) { return { name: cleanSubject(u.name), stream: cleanStream(u.stream != null ? u.stream : u.g) }; }).filter(function (u) { return u.name; });
    if (!list.length) return { subject: null, stream: null };
    if (list.length === 1) return { subject: list[0].name, stream: orNull(list[0].stream) };
    return { subject: list.map(function (u) { return u.name + (u.stream ? " " + u.stream : ""); }).join(" + "), stream: null };
  }
  // The old shape, used while the column is missing: single stream goes back into `level` ("Sec 2 G2" / "G2"), which every
  // old page and this file's own parser read correctly.
  function foldStream(row) {
    var out = Object.assign({}, row), st = cleanStream(out.stream);
    delete out.stream;
    if (st) {
      var yr = yearOnly(out.level);
      out.level = (yr ? yr + " " : "") + st;
    }
    return out;
  }
  // The payload to send. on = "the stream column is believed to exist". hadStream = the stored row has a stream now
  // (so clearing it must send null; otherwise an empty stream is simply not written).
  function prepareWrite(row, on, hadStream) {
    var out = Object.assign({}, row), st = cleanStream(out.stream);
    if (!on) return foldStream(out);
    if (st) out.stream = st; else if (hadStream) out.stream = null; else delete out.stream;
    return out;
  }

  // ---- the column may not exist yet ---------------------------------------------------------------------------------------
  // PostgREST says either {code:"42703", message:"column lessons.stream does not exist"} (a select / filter) or
  // {code:"PGRST204", message:"Could not find the 'stream' column of 'lessons' in the schema cache"} (an insert / update).
  function isMissingStreamError(err) {
    if (!err) return false;
    var msg = s(err.message) + " " + s(err.details) + " " + s(err.hint), code = s(err.code);
    if (!/\bstream\b/i.test(msg)) return false;
    return code === "42703" || code === "PGRST204" || /does not exist|schema cache|could not find/i.test(msg);
  }
  // store: {get():string|null, set(v)} (optional). The flag lives ten minutes so a migration run mid-session is picked up.
  function createGuard(store, now) {
    now = now || Date.now;
    var TTL = 10 * 60 * 1000, mem = null;
    function missing() {
      if (mem != null) return now() - mem < TTL;
      var v = null; try { v = store && store.get(); } catch (e) {}
      if (v && now() - Number(v) < TTL) { mem = Number(v); return true; }
      return false;
    }
    function mark() { mem = now(); try { store && store.set(String(mem)); } catch (e) {} }
    // build(on) -> thenable of {data, error}. Runs with the column on; if the server says it is missing, remembers that
    // and runs build(false) once. A different error is returned untouched.
    function run(build) {
      var on = !missing();
      return Promise.resolve(build(on)).then(function (res) {
        if (on && res && res.error && isMissingStreamError(res.error)) { mark(); return Promise.resolve(build(false)); }
        return res;
      });
    }
    return {
      missing: missing, mark: mark, run: run,
      cols: function (c) { return missing() ? c : c + ",stream"; },
      prepare: function (row, hadStream) { return prepareWrite(row, !missing(), hadStream); }
    };
  }

  return {
    DEFAULTS: DEFAULTS, MAX: MAX,
    cleanStream: cleanStream, cleanYear: cleanYear, cleanSubject: cleanSubject, isCode: isCode,
    splitSubject: splitSubject, splitLevel: splitLevel, yearOnly: yearOnly,
    subjectsOf: subjectsOf, classParts: classParts, classLabel: classLabel, classHtml: classHtml, shortYear: shortYear, invoiceLine: invoiceLine,
    subjectFields: subjectFields, foldStream: foldStream, prepareWrite: prepareWrite,
    isMissingStreamError: isMissingStreamError, createGuard: createGuard
  };
});
