"use strict";
// The WhatsApp options in the wizard / Settings (assets/js/org-settings.js) and their agreement with the database validator (db/migration_whatsapp.sql). Run: node --test tests/*.test.js
const test = require("node:test"), assert = require("node:assert"), fs = require("node:fs"), path = require("node:path");
const S = require("../assets/js/org-settings.js"), W = require("../assets/js/whatsapp-core.js");
const SQL = fs.readFileSync(path.join(__dirname, "../db/migration_whatsapp.sql"), "utf8");
const field = (p) => S.STEPS.flatMap((s) => s.fields).find((f) => f.path === p);
const base = () => { const s = S.defaults("centre"); s.profile.trading_name = "X"; return s; };
const bad = (mutate, start) => { const s = base(); s.whatsapp.enabled = true; if (start) start(s); mutate(s); return S.validate(s).join(" | "); };

test("the options live in the Invoicing step, as one headed group, and every option has a default", () => {
  const step = S.STEPS.find((s) => s.id === "invoicing");
  assert.ok(step.fields.some((f) => f.type === "group" && f.label === "WhatsApp messages"));
  const waFields = S.STEPS.flatMap((s) => s.fields).filter((f) => f.path && f.path.indexOf("whatsapp.") === 0);
  assert.ok(waFields.length >= 25);
  for (const f of waFields) { assert.ok(step.fields.includes(f), f.path + " is in the Invoicing step"); assert.notStrictEqual(S.get(S.defaults("centre"), f.path), undefined, f.path + " has a default"); assert.ok(!f.soon, f.path + " is built, not 'coming soon'"); }
});
test("defaults: everything OFF, valid, and the other options hidden until WhatsApp is switched on", () => {
  const s = base();
  assert.deepStrictEqual(S.validate(s), []);
  for (const p of ["whatsapp.enabled", "whatsapp.test_mode", "whatsapp.lesson_reminder.enabled", "whatsapp.overdue.enabled", "whatsapp.receipt.enabled", "whatsapp.absence.enabled", "whatsapp.staff_alert.enabled"]) assert.strictEqual(S.get(s, p), false, p);
  assert.strictEqual(S.get(s, "whatsapp.invoice.mode"), "off");
  assert.deepStrictEqual(S.get(s, "whatsapp"), Object.assign({}, S.get(s, "whatsapp"), { daily_cap: 100, per_hour: 30 }));
  assert.ok(S.isVisible(field("whatsapp.enabled"), s) && !S.isVisible(field("whatsapp.lesson_reminder.enabled"), s) && !S.isVisible(field("whatsapp.daily_cap"), s) && !S.isVisible(field("whatsapp.templates.invoice.name"), s));
  s.whatsapp.enabled = true;
  assert.ok(S.isVisible(field("whatsapp.lesson_reminder.enabled"), s) && S.isVisible(field("whatsapp.daily_cap"), s) && S.isVisible(field("whatsapp.templates.invoice.name"), s));
  assert.ok(!S.isVisible(field("whatsapp.lesson_reminder.hours_before"), s) && !S.isVisible(field("whatsapp.overdue.first_after_days"), s) && !S.isVisible(field("whatsapp.staff_alert.number"), s) && S.isVisible(field("whatsapp.quiet_hours.from"), s));
  s.whatsapp.lesson_reminder.enabled = true; s.whatsapp.overdue.enabled = true; s.whatsapp.staff_alert.enabled = true; s.whatsapp.quiet_hours.enabled = false;
  assert.ok(S.isVisible(field("whatsapp.lesson_reminder.hours_before"), s) && S.isVisible(field("whatsapp.overdue.max_count"), s) && S.isVisible(field("whatsapp.staff_alert.number"), s) && !S.isVisible(field("whatsapp.quiet_hours.from"), s));
});
test("the invoice option: every value is in the wizard and in the database validator", () => {
  assert.deepStrictEqual(field("whatsapp.invoice.mode").options.map((o) => o[0]).sort(), ["auto_on_issue", "off", "staff_send"]);
  assert.match(SQL, /s#>>'\{whatsapp,invoice,mode\}' not in \('off','staff_send','auto_on_issue'\)/);
  assert.deepStrictEqual(W.INVOICE_MODES, ["off", "staff_send", "auto_on_issue"]);
  for (const mode of W.INVOICE_MODES) { const t = base(); t.whatsapp.invoice.mode = mode; assert.deepStrictEqual(S.validate(t), [], mode); }
  assert.match(bad((s) => { s.whatsapp.invoice.mode = "sometimes"; }), /pick an option/);
});
test("each switch is a yes/no and a non-boolean is refused", () => {
  for (const p of ["enabled", "test_mode"]) assert.strictEqual(field("whatsapp." + p).type, "toggle");
  for (const p of ["lesson_reminder.enabled", "overdue.enabled", "receipt.enabled", "absence.enabled", "staff_alert.enabled", "staff_alert.on_move", "staff_alert.on_cancel", "staff_alert.on_add", "quiet_hours.enabled"]) {
    assert.strictEqual(field("whatsapp." + p).type, "toggle", p);
    const [a, b] = p.split("."); assert.match(bad((s) => { s.whatsapp[a][b] = "yes"; }), /yes or no/, p);
    assert.match(SQL, new RegExp("'\\{whatsapp," + a + "," + b + "\\}'"), p + " is checked by the database too");
  }
  assert.match(bad((s) => { s.whatsapp.enabled = "yes"; }), /yes or no/); assert.match(bad((s) => { s.whatsapp.test_mode = 1; }), /yes or no/);
});
test("the same ranges as the database, both edges of each", () => {
  const rows = [...SQL.matchAll(/\('\{whatsapp,([a-z_,]+)\}', (\d+), (\d+), '([^']+)'\)/g)];
  assert.strictEqual(rows.length, 6);
  for (const [, p, lo, hi] of rows) {
    const path = p.split(","), set = (v) => (s) => { let o = s.whatsapp; for (let i = 0; i < path.length - 1; i++) o = o[path[i]]; o[path[path.length - 1]] = v; };
    assert.strictEqual(bad(set(+lo)), "", p + " low edge"); assert.strictEqual(bad(set(+hi)), "", p + " high edge");
    assert.notStrictEqual(bad(set(+lo - 1)), "", p + " below"); assert.notStrictEqual(bad(set(+hi + 1)), "", p + " above");
    assert.notStrictEqual(bad(set("5")), "", p + " a string is not a number"); assert.ok(field("whatsapp." + p.replace(/,/g, ".")), p + " is in the wizard");
  }
});
test("quiet hours and the staff number follow the database's patterns", () => {
  assert.match(SQL, /\^\(\[01\]\[0-9\]\|2\[0-3\]\):\[0-5\]\[0-9\]\$/);
  for (const t of ["00:00", "21:00", "23:59", "08:30"]) assert.strictEqual(bad((s) => { s.whatsapp.quiet_hours.from = t; }), "", t);
  for (const t of ["24:00", "8:00", "21:60", "21", "ab:cd", ""]) assert.match(bad((s) => { s.whatsapp.quiet_hours.to = t; }), /Quiet hours/, JSON.stringify(t));
  assert.match(SQL, /\^\\\+\[1-9\]\[0-9\]\{7,14\}\$/);
  for (const n of ["", "+6591234567", "+12345678", "+123456789012345"]) assert.strictEqual(bad((s) => { s.whatsapp.staff_alert.number = n; }), "", JSON.stringify(n));
  for (const n of ["91234567", "+0123456789", "+1234567", "+1234567890123456", "+65 9123 4567"]) assert.match(bad((s) => { s.whatsapp.staff_alert.number = n; }), /staff alert number/, n);
});
test("the wording: names, languages and the fields of each template", () => {
  for (const k of W.KINDS) for (const part of ["name", "language", "vars"]) assert.ok(field("whatsapp.templates." + k + "." + part), k + "." + part);
  assert.strictEqual(field("whatsapp.templates.invoice.vars").type, "words");
  assert.strictEqual(bad((s) => { s.whatsapp.templates.invoice = { name: "centre_invoice_v2", language: "en_GB", vars: ["name", "amount", "link"] }; }), "");
  assert.match(bad((s) => { s.whatsapp.templates.invoice.name = "Bad Name"; }), /small letters/);
  assert.match(bad((s) => { s.whatsapp.templates.invoice.language = "english"; }), /language/);
  assert.match(bad((s) => { s.whatsapp.templates.invoice.vars = ["name", "bogus"]; }), /can only use/);
  assert.match(bad((s) => { s.whatsapp.templates.staff_alert.vars = ["amount"]; }), /can only use/);
  assert.match(bad((s) => { s.whatsapp.templates.lesson_reminder.vars = new Array(9).fill("name"); }), /0–8/);
  assert.match(SQL, /A WhatsApp template language looks like/); assert.match(SQL, /\^\[a-z0-9_\]\{0,80\}\$/);
});
test("WhatsApp invoice messages need the shareable invoice link (like email), only when they are on", () => {
  const link = (mut) => bad((s) => { s.invoicing.delivery.share_link = false; mut(s); });
  assert.match(link((s) => { s.whatsapp.invoice.mode = "staff_send"; }), /shareable invoice link/);
  assert.match(link((s) => { s.whatsapp.overdue.enabled = true; }), /shareable invoice link/);
  assert.strictEqual(link((s) => { s.whatsapp.receipt.enabled = true; }), "", "receipts and lesson notices carry no link");
  assert.strictEqual(link((s) => { s.whatsapp.enabled = false; s.whatsapp.invoice.mode = "staff_send"; }), "", "WhatsApp off: the link may be off");
});
test("settings saved before WhatsApp existed stay valid, and the review step can show a list of fields", () => {
  const s = base(); delete s.whatsapp; assert.deepStrictEqual(S.validate(s), []);
  assert.strictEqual(S.display(field("whatsapp.templates.invoice.vars"), ["name", "link"]), "name, link"); assert.strictEqual(S.display(field("whatsapp.templates.invoice.vars"), []), "—");
});
test("the settings screen can read and write a list of words", () => {
  const html = fs.readFileSync(path.join(__dirname, "../assets/js/org.js"), "utf8");
  assert.match(html, /t === "words"/); assert.match(html, /f\.type === "words"/);
});
