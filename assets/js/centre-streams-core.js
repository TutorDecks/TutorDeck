// Centre side of Year · Stream · Subject (STD3). Pure: no DOM, no database client; unit-tested (tests/centre-streams.test.js).
//
// The label and the cleaning rules are NOT repeated here: they come from assets/js/stream-core.js (the solo site's helper).
// This file only adds what is specific to a centre: which stream chips the centre offers (its own setting `classes.stream_mode`
// / `classes.own_streams`), and the text of a lesson / slot as a centre screen shows it.
(function (root, factory) {
  if (typeof module === "object" && module.exports) module.exports = factory(require("./stream-core.js"));
  else root.CentreStreams = factory(root.TDStream);
})(typeof self !== "undefined" ? self : this, function (TDS) {
  "use strict";

  var MAX_OWN = 30;

  // settings: the centre's settings object (org_settings_on) or null. -> { mode: "off"|"standard"|"own", list: [chip text…] }
  // A missing setting is "standard" (the same default as the wizard and the database); a bad mode falls back to "standard";
  // "own" with an empty list falls back to "standard" too, so a form never shows an empty chip row by accident.
  function offer(settings) {
    var c = (settings && settings.classes) || {}, mode = c.stream_mode;
    if (mode !== "off" && mode !== "own" && mode !== "standard") mode = "standard";
    if (mode === "off") return { mode: "off", list: [] };
    if (mode === "own") {
      var own = ownList(c.own_streams);
      if (own.length) return { mode: "own", list: own };
      mode = "standard";
    }
    return { mode: "standard", list: TDS.DEFAULTS.slice() };
  }
  // "Core, Extended ,, Foundation" -> ["Core", "Extended", "Foundation"] (cleaned like any stream, no repeats, at most 30)
  function ownList(text) {
    var seen = {}, out = [];
    String(text == null ? "" : text).split(",").forEach(function (p) {
      var v = TDS.cleanStream(p), k = v.toLowerCase();
      if (v && !seen[k] && out.length < MAX_OWN) { seen[k] = 1; out.push(v); }
    });
    return out;
  }

  // The stream to send to the database from a form value ("" = none). Always cleaned; null when empty.
  function streamArg(v) { var s = TDS.cleanStream(v); return s ? s : null; }
  // Error text for a stream box, or "" when fine (the database checks the same 20 characters).
  function streamError(v) {
    var raw = String(v == null ? "" : v).replace(/\s+/g, " ").trim();
    return raw.length > TDS.MAX.stream ? "The stream is too long (" + TDS.MAX.stream + " characters at most)." : "";
  }

  // One line for a lesson or slot row as the centre screens show it: "Sec 2 · G2 · Maths". row: {subject, stream, level}; student:
  // {level}. Year comes from the student's current year when the row holds none. When the centre has streams switched off the stream
  // is left out of the text (a row that already carries one keeps it in the database).
  function classLine(row, student, settingsOrOffer, mode) {
    var off = settingsOrOffer && (settingsOrOffer.mode ? settingsOrOffer.mode === "off" : offer(settingsOrOffer).mode === "off");
    var r = row || {};
    if (off) r = Object.assign({}, r, { stream: null });
    return TDS.classLabel(r, student || null, mode || "long");
  }
  // The parent-facing "subject" wording ("Maths G2"): the subject name plus its stream, no year. Same text the WhatsApp reminder and the
  // centre invoice line use in the database, so a parent reads the same thing everywhere.
  function subjectWithStream(row) {
    var p = TDS.classParts({ subject: row && row.subject, stream: row && row.stream, level: null }, null);
    return p.subject + (!p.multi && p.stream ? " " + p.stream : "");
  }
  // "Maths G2 · Sec 2" (several lessons: "A-Math G2, E-Math G3 · Sec 4"): one line for an invoice, same builder as the solo ledger.
  function invoiceLine(rows, student) { return TDS.invoiceLine(rows, student); }

  // The facts a lesson / slot sheet lists: [["Year", "Sec 2"], ["Stream", "G2"], ["Subject", "Maths"]] (empty ones left out). row: {subject, stream, student_level}.
  // An old row that still has "G2" in its subject text shows it as a Stream, once.
  function factRows(row) {
    var r = row || {}, p = TDS.classParts({ subject: r.subject, stream: r.stream, level: null }, { level: r.student_level });
    var out = [];
    if (p.year) out.push(["Year", p.year]);
    if (p.stream) out.push(["Stream", p.stream]);
    if (p.subject) out.push(["Subject", p.subject]);
    return out;
  }
  // "G2 · Maths" (the second line of a list row: the year is already next to the student's name)
  function streamSubject(row) {
    var r = row || {}, p = TDS.classParts({ subject: r.subject, stream: r.stream, level: null }, null);
    return [p.stream, p.subject].filter(Boolean).join(" · ");
  }

  return { offer: offer, factRows: factRows, streamSubject: streamSubject, ownList: ownList, streamArg: streamArg, streamError: streamError, classLine: classLine, subjectWithStream: subjectWithStream, invoiceLine: invoiceLine, MAX_OWN: MAX_OWN };
});
