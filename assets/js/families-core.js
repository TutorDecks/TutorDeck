// Family tools (Students → Families) logic with no DOM and no network: the words on the confirmation screens, who should survive a merge, the early checks
// that the database repeats, and what its refusals mean in plain words. Used by assets/js/families.js and unit-tested in tests/families-core.test.js.
// The database (db/migration_family_tools.sql) decides everything; nothing here is a rule, only a courtesy so a mistake is caught before the round trip.
(function (root, factory) {
  if (typeof module === "object" && module.exports) module.exports = factory();
  else root.FamiliesCore = factory();
})(typeof self !== "undefined" ? self : this, function () {
  "use strict";
  var PAGE_SIZE = 25;

  function trim(s) { return String(s == null ? "" : s).trim(); }
  function plural(n, one, many) { return n + " " + (n === 1 ? one : many); }
  function money(cents) {
    var c = Math.round(Number(cents) || 0), neg = c < 0; c = Math.abs(c);
    return (neg ? "-" : "") + "S$" + Math.floor(c / 100).toLocaleString("en-SG") + "." + ("0" + (c % 100)).slice(-2);
  }
  // "12", "12.5", "S$ 1,200.50" → cents; anything else → null (never guesses)
  function parseCents(text) {
    var s = trim(text).replace(/^S?\$\s*/i, "").replace(/,/g, "");
    if (!/^\d+(\.\d{1,2})?$/.test(s)) return null;
    var parts = s.split("."), c = parseInt(parts[0], 10) * 100 + (parts[1] ? parseInt((parts[1] + "0").slice(0, 2), 10) : 0);
    return c > 0 && c <= 100000000 ? c : null;
  }

  // a reason, as typed: required for a merge / split back / credit move; optional for a move or a split
  function checkReason(text, required) {
    var r = trim(text);
    if (!r && required) return { ok: false, error: "Say why (a few words are enough)." };
    if (r.length > 300) return { ok: false, error: "That reason is too long (300 characters at most)." };
    return { ok: true, value: r || null };
  }

  // which family of two should survive a merge: the one with more students; then the one holding more credit; then the first. → "a" | "b"
  function suggestSurvivor(a, b) {
    var na = (a && a.students || []).length, nb = (b && b.students || []).length;
    if (na !== nb) return na > nb ? "a" : "b";
    var ca = Number(a && a.credit_cents) || 0, cb = Number(b && b.credit_cents) || 0;
    if (ca !== cb) return ca > cb ? "a" : "b";
    return "a";
  }

  function names(list) { return (list || []).map(function (s) { return s.name || s; }).join(", "); }

  // What the merge confirmation lists (rule 4): everything that will move, and what stays. preview = family_merge_preview's answer.
  function mergeLines(p) {
    if (!p) return [];
    var w = p.will_move || {}, i = p.impacts || {}, keep = p.keep || {}, ab = p.absorb || {}, out = [];
    out.push({ k: "students", text: plural(w.students || 0, "student", "students") + (ab.students && ab.students.length ? " (" + names(ab.students) + ")" : "") + ((w.students || 0) === 1 ? " moves" : " move") + " to " + (keep.name || "the surviving family") });
    out.push({ k: "guardians", text: plural(w.guardians || 0, "parent or guardian", "parents and guardians") + ((w.guardians || 0) === 1 ? " moves" : " move") + " too" + (w.billing_contacts ? ", " + plural(w.billing_contacts, "billing contact", "billing contacts") + " kept" : "") });
    var bn = w.billing_contact_names || [], kn = w.keep_billing_contact_names || [];
    if (bn.length) out.push({ k: "billing", text: "Billing contact" + (bn.length === 1 ? "" : "s") + " " + bn.join(", ") + (bn.length === 1 ? " keeps" : " keep") + " the billing flag" + (kn.length ? " and sits next to " + kn.join(", ") + ", who " + (kn.length === 1 ? "is" : "are") + " already a billing contact of " : " in ") + (keep.name || "the surviving family") });
    out.push({ k: "credit", text: "Family credit " + money(w.credit_cents || 0) + " is added to " + money((keep.credit_cents) || 0) + ", giving " + money((p.after || {}).credit_cents || 0) });
    out.push({ k: "deposits", text: "Deposits held " + money(w.deposits_held_cents || 0) + " count under the merged family (total " + money((p.after || {}).deposits_held_cents || 0) + ")" });
    out.push({ k: "open", text: plural(w.open_invoices || 0, "unpaid invoice", "unpaid invoices") + " of " + (ab.name || "the other family") + " " + ((w.open_invoices || 0) === 1 ? "keeps its" : "keep their") + " number and its original family, and can still be paid" });
    if (i.drafts_to_void) out.push({ k: "drafts", text: plural(i.drafts_to_void, "draft invoice", "draft invoices") + " of these families will be cancelled so the next invoice run makes new ones" });
    return out;
  }
  // What the move / split confirmation lists. preview = family_move_preview's answer.
  function moveLines(p, toName) {
    if (!p) return [];
    var i = p.impacts || {}, out = [], st = (p.students || []).map(function (s) { return s.name; }).join(", ");
    out.push({ k: "students", text: st + (toName ? " will join " + toName : " will become a new family") });
    out.push({ k: "stay", text: (i.issued_invoices_stay || 0) ? plural(i.issued_invoices_stay, "issued invoice", "issued invoices") + " stay with the old family, unchanged" : "Nothing already issued changes" });
    if (i.deposits_stay_cents) out.push({ k: "deposit", text: "A deposit of " + money(i.deposits_stay_cents) + " stays with the family that paid it" });
    if (i.drafts_to_void) out.push({ k: "drafts", text: plural(i.drafts_to_void, "draft invoice", "draft invoices") + " of the families involved will be cancelled so the next invoice run makes new ones" });
    return out;
  }

  // the split form: at least one student, not everybody, and a name
  function checkSplit(form) {
    var all = (form.students || []).length, picked = (form.selected || []).length, name = trim(form.name);
    if (!picked) return { ok: false, error: "Choose the students who will form the new family." };
    if (picked >= all) return { ok: false, error: "Leave at least one student in the original family (to put everyone in another family, use Move)." };
    if (!name) return { ok: false, error: "Give the new family a name." };
    if (name.length > 120) return { ok: false, error: "That family name is too long (120 characters at most)." };
    return { ok: true };
  }
  function suggestName(students, guardians) {
    var g = (guardians || [])[0], s = (students || [])[0];
    if (g && trim(g.name)) return trim(g.name) + " family";
    return s ? trim(s.name) + "’s family" : "";
  }

  var EVENT_LABEL = { move: "Student moved", merge: "Families merged", split: "Family split", merge_undo: "Merge split back", credit_transfer: "Credit moved" };
  function eventTitle(e) {
    var base = EVENT_LABEL[e.kind] || "Change";
    if (e.kind === "merge" && e.undone) return base + " (split back later)";
    return base;
  }
  function eventDetail(e) {
    var bits = [];
    if (e.students) bits.push(plural(e.students, "student", "students"));
    if (e.guardians) bits.push(plural(e.guardians, "contact", "contacts"));
    if (e.cents) bits.push(money(e.cents));
    return bits.join(" · ");
  }

  // "Possibly the same family" in words (never shows the number: only its last three digits)
  function hintText(h) {
    var f = (h && h.families) || [];
    return f.map(function (x) { return x.name; }).join(" and ") + " share a phone number ending …" + (h.phone_end || "");
  }

  // "Family credit S$40.00 (S$0.00 free: reserved by an approved refund)": the free part only when something is reserved
  function creditLine(f) {
    f = f || {};
    var total = f.credit_cents || 0, res = f.credit_reserved_cents || 0;
    return money(total) + (res > 0 ? " (" + money(f.credit_free_cents != null ? f.credit_free_cents : Math.max(total - res, 0)) + " free: " + money(res) + " reserved by an approved refund)" : "");
  }
  // The badge on the Families button: what the number counts
  function hintBadge(n) { return n ? plural(n, "possible match", "possible matches") : ""; }
  // A merged-away family in the list
  function mergedNote(f) { return f && f.merged_into ? "Merged into " + (f.merged_into_name || "another family") : ""; }
  // The database's refusals in plain words.
  function errorText(err) {
    var m = String((err && err.message) || err || "");
    if (/NOT_ALLOWED/.test(m)) { var n = /NOT_ALLOWED:\s*(.+)$/.exec(m); return n ? n[1].charAt(0).toUpperCase() + n[1].slice(1) + (/[.!?]$/.test(n[1]) ? "" : ".") : "Your account can’t manage students at this centre."; }
    if (/NOT_FOUND/.test(m)) return "That family or student isn’t available any more. Refresh and try again.";
    if (/STALE/.test(m)) return "This family changed while you were looking. Close this and open it again.";
    if (/UNDO_BLOCKED/.test(m)) return "These families can’t be split back any more: the merged family was invoiced, paid or changed after the merge. Use Split to separate students instead.";
    if (/ALREADY_UNDONE/.test(m)) return "This merge was already split back.";
    if (/REFUND_PENDING/.test(m)) return "A refund of this family’s credit is waiting for approval. Finish or cancel it first.";
    if (/CREDIT_SHORT/.test(m)) return "That family doesn’t have that much credit free to move.";
    if (/SPLIT_ALL/.test(m)) return "Leave at least one student in the original family.";
    if (/MERGED_AWAY/.test(m)) return "That family was merged into another family and can’t be chosen. Choose the family it was merged into.";
    if (/REASON_REQUIRED/.test(m)) return "Say why (a few words are enough).";
    var coded = /(?:BAD_VALUE|BAD_SEARCH|BAD_FILTER):\s*(.+)$/.exec(m);
    if (coded) return coded[1].charAt(0).toUpperCase() + coded[1].slice(1) + (/[.!?]$/.test(coded[1]) ? "" : ".");
    if (/Failed to fetch|NetworkError|network/i.test(m)) return "Couldn’t reach the server. Check your connection and try again.";
    return m || "Something went wrong.";
  }
  function isMissing(err) { return !!err && (err.code === "42883" || err.code === "PGRST202" || /does not exist|Could not find the function/i.test(err.message || "")); }

  return { PAGE_SIZE: PAGE_SIZE, money: money, parseCents: parseCents, checkReason: checkReason, suggestSurvivor: suggestSurvivor, mergeLines: mergeLines, moveLines: moveLines,
           checkSplit: checkSplit, suggestName: suggestName, eventTitle: eventTitle, eventDetail: eventDetail, hintText: hintText, creditLine: creditLine, hintBadge: hintBadge, mergedNote: mergedNote, errorText: errorText, isMissing: isMissing, plural: plural };
});
