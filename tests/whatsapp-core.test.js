"use strict";
// WhatsApp, the pure part (assets/js/whatsapp-core.js) and its agreement with db/migration_whatsapp.sql. Run: node --test tests/*.test.js
const test = require("node:test"), assert = require("node:assert"), fs = require("node:fs"), path = require("node:path");
const W = require("../assets/js/whatsapp-core.js");
const SQL = fs.readFileSync(path.join(__dirname, "../db/migration_whatsapp.sql"), "utf8");

// ---------------------------------------------------------------- agreement with the database
test("the {fields} each message type may use are the same list as wa_allowed_fields() in the database", () => {
  const body = /function public\.wa_allowed_fields[\s\S]*?\$\$;/.exec(SQL)[0];
  const found = {};
  for (const m of body.matchAll(/when '(\w+)'\s+then array\[([^\]]+)\]/g)) found[m[1]] = m[2].split(",").map((x) => x.trim().replace(/'/g, ""));
  assert.deepStrictEqual(Object.keys(found).sort(), Object.keys(W.ALLOWED).sort());
  for (const k of Object.keys(W.ALLOWED)) assert.deepStrictEqual(found[k], W.ALLOWED[k], k);
  assert.deepStrictEqual(W.KINDS.slice().sort(), Object.keys(W.ALLOWED).sort());
});
test("our default template names and field order are the same as wa_tpl_default() in the database", () => {
  const body = /function public\.wa_tpl_default[\s\S]*?\$\$;/.exec(SQL)[0];
  const found = {};
  for (const m of body.matchAll(/when '(\w+)'\s+then '(\{[^']+\})'::jsonb/g)) found[m[1]] = JSON.parse(m[2]);
  for (const k of W.KINDS.concat("test")) { assert.ok(found[k], k); assert.strictEqual(found[k].name, W.TEMPLATES[k].name, k); assert.deepStrictEqual(found[k].vars, W.TEMPLATES[k].vars, k); }
});
test("defaults: every message OFF, and the numbers are the database's (wa_cfg)", () => {
  const D = W.DEFAULTS;
  assert.strictEqual(D.enabled, false); assert.strictEqual(D.test_mode, false); assert.strictEqual(D.invoice.mode, "off");
  for (const k of ["lesson_reminder", "overdue", "staff_alert"]) assert.strictEqual(D[k].enabled, false, k);
  assert.strictEqual(D.receipt.enabled, false); assert.strictEqual(D.absence.enabled, false);
  const cfg = /function public\.wa_cfg[\s\S]*?\$\$;/.exec(SQL)[0];
  assert.match(cfg, /'\{whatsapp,lesson_reminder,hours_before\}'\)::int, 24\)/); assert.strictEqual(D.lesson_reminder.hours_before, 24);
  assert.match(cfg, /first_after_days\}'\)::int, 3\)/); assert.match(cfg, /repeat_days\}'\)::int, 7\)/); assert.match(cfg, /max_count\}'\)::int, 3\)/);
  assert.deepStrictEqual([D.overdue.first_after_days, D.overdue.repeat_days, D.overdue.max_count], [3, 7, 3]);
  assert.match(cfg, /daily_cap\}'\)::int, 100\)/); assert.match(cfg, /per_hour\}'\)::int, 30\)/); assert.deepStrictEqual([D.daily_cap, D.per_hour], [100, 30]);
  assert.match(cfg, /'21:00'/); assert.match(cfg, /'08:00'/); assert.deepStrictEqual(D.quiet_hours, { enabled: true, from: "21:00", to: "08:00" });
  assert.match(cfg, /'invoice_mode',\s+coalesce\(s#>>'\{whatsapp,invoice,mode\}', 'off'\)/);
});
test("retry delays and attempts are the database's (15 minutes, 1 hour, 6 hours; 3 attempts)", () => {
  assert.deepStrictEqual(W.RETRY_MINUTES, [15, 60, 360]); assert.strictEqual(W.MAX_ATTEMPTS, 3);
  assert.match(SQL, /case q\.attempts when 1 then 15 when 2 then 60 else 360 end/); assert.match(SQL, /if p_outcome = 'retry' and q\.attempts >= 3 then p_outcome := 'failed'/);
});
test("phone numbers and masking give the same answers as the SQL test (wa_phone_wa / wa_mask)", () => {
  const v = [["9123 4567", "6591234567"], ["+65 9123 4567", "6591234567"], ["0065 91234567", "6591234567"], ["+44 7700 900123", "447700900123"], ["1234", null], [null, null], ["abc", null], ["+123", null]];
  for (const [i, o] of v) assert.strictEqual(W.waNumber(i), o, String(i));
  assert.strictEqual(W.maskPhone("+65 9123 4567"), "+65****567"); assert.strictEqual(W.maskPhone("nope"), "***"); assert.strictEqual(W.maskPhone(null), "***");
  for (const k of ["+65 9123 4567", "6591234567", "+447700900123"]) assert.ok(!W.maskPhone(k).includes(String(W.waNumber(k)).slice(2, 9)), "a masked number hides the middle");
  assert.ok(W.validStaffNumber("") && W.validStaffNumber("+6591234567") && W.validStaffNumber("+12345678") && W.validStaffNumber("+123456789012345"));
  for (const bad of ["91234567", "+0123456789", "+1234567", "+1234567890123456", "+65 9123 4567", "+65-91234567"]) assert.ok(!W.validStaffNumber(bad), bad);
});

// ---------------------------------------------------------------- the templates a centre copies into Meta
test("every template: utility, a body of at most 1024 characters, as many blanks as fields, neither starting nor ending on a blank, no two blanks touching", () => {
  for (const k of W.KINDS.concat("test")) {
    const t = W.TEMPLATES[k];
    assert.strictEqual(t.category, "UTILITY", k); assert.ok(t.body.length <= 1024, k);
    assert.strictEqual(W.blanksIn(t.body), t.vars.length, k + ": one blank per field");
    assert.deepStrictEqual((t.body.match(/\{\{(\d+)\}\}/g) || []).map((x) => +x.replace(/\D/g, "")), t.vars.map((_, i) => i + 1), k + ": blanks numbered 1..n in order of use");
    assert.strictEqual(t.examples.length, t.vars.length, k + ": an example for every blank (Meta asks for them)");
    assert.ok(!/^\{\{/.test(t.body) && !/\}\}$/.test(t.body.trim()), k + ": Meta rejects a body that starts or ends with a blank");
    assert.ok(!/\}\}\{\{/.test(t.body), k);
    assert.ok(!/\b(sale|discount|offer|promo|free|%\s*off|limited time)\b/i.test(t.body), k + ": no promotional words (Meta would re-class it as Marketing)");
    assert.match(t.name, /^[a-z0-9_]{1,80}$/);
  }
  for (const k of ["lesson_reminder", "invoice", "overdue", "receipt", "absence"]) assert.ok(W.TEMPLATES[k].body.endsWith(W.OPT_OUT), k + " ends with the easy opt-out line (PDPA)");
  assert.ok(!/STOP/.test(W.TEMPLATES.staff_alert.body), "the staff alert goes to staff, not to a family");
});
test("every default field of every template is allowed for that message type", () => {
  for (const k of W.KINDS) for (const f of W.TEMPLATES[k].vars) assert.ok(W.ALLOWED[k].indexOf(f) >= 0, k + " " + f);
  for (const k of W.KINDS) for (const f of W.ALLOWED[k]) assert.ok(W.FIELD_HELP[f], f + " has a plain-words help");
  assert.ok(!W.ALLOWED.staff_alert.some((f) => /amount|number|due|paid|link/.test(f)), "a staff alert can never carry money or an invoice");
});
test("a centre's own template choices: used when made, ours when not; rules checked", () => {
  assert.deepStrictEqual(W.templateFor("invoice", {}), { name: "td_invoice_issued", language: "en", vars: W.TEMPLATES.invoice.vars, custom: false });
  const own = W.templateFor("invoice", { invoice: { name: "mine", language: "en_GB", vars: ["name", "link"] } });
  assert.deepStrictEqual(own, { name: "mine", language: "en_GB", vars: ["name", "link"], custom: true });
  assert.strictEqual(W.templateFor("invoice", { invoice: { name: "", language: "", vars: [] } }).custom, false, "blank = ours");
  assert.strictEqual(W.templateFor("nope"), null);
  assert.deepStrictEqual(W.checkTemplates(null), []); assert.deepStrictEqual(W.checkTemplates({ invoice: { name: "ok_1", language: "en", vars: ["name"] } }), []);
  assert.match(W.checkTemplates({ invoice: { name: "Bad Name" } })[0], /small letters/); assert.match(W.checkTemplates({ invoice: { language: "english" } })[0], /language/);
  assert.match(W.checkTemplates({ invoice: { vars: ["name", "bogus"] } })[0], /can only use/); assert.match(W.checkTemplates({ receipt: { vars: ["link"] } })[0], /can only use/);
  assert.match(W.checkTemplates({ invoice: { vars: new Array(9).fill("name") } })[0], /0–8/); assert.match(W.checkTemplates("x")[0], /malformed/);
});

// ---------------------------------------------------------------- building the message
const ITEM = { to: "6591234567", kind: "invoice", template: { name: "td_invoice_issued", language: "en" }, var_order: W.TEMPLATES.invoice.vars,
  fields: { name: "Mrs Tan", centre: "Bright\nTuition", number: "INV-42", amount_cents: 24000, due_date: "2026-12-07", token: "abc-123", days_overdue: 0 } };
test("the message is a TEMPLATE message with the values in the centre's chosen order, and never free text", () => {
  const m = W.buildMessage(ITEM, "https://tutordeck.vercel.app/");
  assert.strictEqual(m.type, "template"); assert.strictEqual(m.messaging_product, "whatsapp"); assert.strictEqual(m.to, "6591234567");
  assert.deepStrictEqual(m.template.name, "td_invoice_issued"); assert.deepStrictEqual(m.template.language, { code: "en" });
  assert.deepStrictEqual(m.template.components[0].parameters.map((p) => p.text), ["Mrs Tan", "Bright Tuition", "INV-42", "S$240.00", "7 Dec 2026", "https://tutordeck.vercel.app/pay?t=abc-123"]);
  assert.ok(!("text" in m) && !JSON.stringify(m).includes('"body":'), "no free-text body anywhere");
  const own = W.buildMessage(Object.assign({}, ITEM, { var_order: ["link", "name"], template: { name: "mine", language: "en_GB" } }), "https://x.test");
  assert.deepStrictEqual(own.template.components[0].parameters.map((p) => p.text), ["https://x.test/pay?t=abc-123", "Mrs Tan"]);
  assert.deepStrictEqual(W.buildMessage(Object.assign({}, ITEM, { var_order: [] }), "https://x.test").template.components, undefined, "a template with no blanks has no components");
});
test("values are made safe for Meta: no newlines or tabs, no runs of spaces, never empty, never huge", () => {
  assert.strictEqual(W.cleanParam("a\nb\t c   d"), "a b c d"); assert.strictEqual(W.cleanParam(""), "-"); assert.strictEqual(W.cleanParam(null), "-"); assert.strictEqual(W.cleanParam("   "), "-");
  assert.ok(W.cleanParam("x".repeat(5000)).length <= W.MAX_PARAM);
  assert.ok(!/[\n\t]/.test(W.buildMessage(ITEM, "https://x.test").template.components[0].parameters.map((p) => p.text).join("|")));
});
test("the values: dates, times, money", () => {
  assert.strictEqual(W.dateShort("2026-12-02"), "Wed 2 Dec"); assert.strictEqual(W.dateShort("nope"), ""); assert.strictEqual(W.dateLong("2026-12-07"), "7 Dec 2026");
  assert.strictEqual(W.timeText("16:00"), "4:00 pm"); assert.strictEqual(W.timeText("09:05"), "9:05 am"); assert.strictEqual(W.timeText("00:30"), "12:30 am"); assert.strictEqual(W.timeText("12:00"), "12:00 pm"); assert.strictEqual(W.timeText(""), "");
  assert.strictEqual(W.money(24000), "S$240.00"); assert.strictEqual(W.money(123456789), "S$1,234,567.89"); assert.strictEqual(W.money(5), "S$0.05");
  const v = W.fieldValues({ fields: { what: "moved back", tutor: "Mr Lim", student: "Amy", date: "2026-12-02", time: "16:00", centre: "BT" } });
  assert.deepStrictEqual([v.tutor, v.what, v.student, v.date, v.time, v.centre], ["Mr Lim", "moved back", "Amy", "Wed 2 Dec", "4:00 pm", "BT"]);
  assert.strictEqual(W.fieldValues({ fields: {} }).name, "there", "a missing name reads naturally");
  assert.strictEqual(W.fieldValues({ fields: { token: "t" } }, null).link, "", "no link without an address to point at");
});
test("a preview fills the blanks with the values (what the family reads)", () => {
  const t = W.previewText("receipt", { name: "Mrs Tan", centre: "BT", amount: "S$10.00", paid_on: "5 Dec 2026", number: "INV-1" });
  assert.strictEqual(t, "Hi Mrs Tan, BT has received your payment of S$10.00 on 5 Dec 2026 (invoice INV-1). Thank you! Reply STOP to stop these messages.");
});

// ---------------------------------------------------------------- Meta's answers
test("a good answer is 'sent' and carries Meta's message id", () => {
  const c = W.classifyMeta(200, { messages: [{ id: "wamid.ABC" }] }); assert.deepStrictEqual([c.outcome, c.messageId], ["sent", "wamid.ABC"]);
  assert.notStrictEqual(W.classifyMeta(200, {}).outcome, "sent", "a 200 with no message id is not a send");
});
test("every error code means the right thing: retry, fail, or the number is not on WhatsApp; fatal ones stop that centre's run", () => {
  const err = (code) => W.classifyMeta(400, { error: { code } });
  assert.strictEqual(err(131026).outcome, "invalid"); assert.strictEqual(err(131026).detail, "not_on_whatsapp");
  for (const code of [190, 10, 200, 131042, 133010]) { const c = err(code); assert.ok(c.fatal, code + " is fatal"); assert.strictEqual(c.outcome, "retry"); assert.strictEqual(c.delayMinutes, 120); }
  for (const code of [130429, 131056, 131048]) assert.deepStrictEqual([err(code).outcome, !!err(code).fatal], ["retry", false], String(code));
  for (const code of [100, 131030, 131047, 132000, 132001, 132005, 132007, 132012, 132015, 132016]) assert.strictEqual(err(code).outcome, "failed", String(code));
  assert.strictEqual(W.classifyMeta(401, null).fatal, true); assert.strictEqual(W.classifyMeta(403, null).fatal, true);
  assert.deepStrictEqual([W.classifyMeta(429, null).outcome, W.classifyMeta(500, null).outcome, W.classifyMeta(0, null).outcome, W.classifyMeta(0, null).detail], ["retry", "retry", "retry", "network"]);
  assert.strictEqual(W.classifyMeta(404, null).outcome, "failed");
  for (const code of Object.keys(W.ERRORS)) assert.ok(W.ERRORS[code].words.length > 20, code + " has plain words");
});
test("template statuses from Meta", () => {
  for (const [m, s] of [["APPROVED", "approved"], ["REJECTED", "rejected"], ["PAUSED", "paused"], ["DISABLED", "disabled"], ["PENDING", "pending"], ["IN_APPEAL", "pending"], ["pending_deletion", "disabled"], ["", "pending"]]) assert.strictEqual(W.templateStatus(m), s, m);
  for (const s of ["unchecked", "pending", "approved", "rejected", "paused", "disabled", "missing"]) assert.ok(W.TEMPLATE_WORDS[s], s);
  const sqlStatuses = /status\s+text not null check \(status in \(([^)]+)\)\)\s*,\s*detail/.exec(SQL)[1].replace(/'/g, "").split(",").map((x) => x.trim());
  assert.deepStrictEqual(sqlStatuses.sort(), Object.keys(W.TEMPLATE_WORDS).sort());
});
test("a parent's STOP", () => {
  for (const t of ["STOP", "stop", " Stop. ", "Stop!", "unsubscribe", "opt out", "optout", "STOP ALL", "berhenti"]) assert.ok(W.isStop(t), t);
  for (const t of ["please don't stop the lessons", "stopping by at 4", "yes", "", null, "cancel lesson", "STOP the tutor changing"]) assert.ok(!W.isStop(t), String(t));
});

// ---------------------------------------------------------------- words on the screens
test("the queue line and the send line", () => {
  assert.strictEqual(W.queueLine({ queued: 0, held: 0, sent_today: 3, daily_cap: 100, sends_over_days: 0 }), "Nothing waiting · 3 sent today (limit 100)");
  assert.strictEqual(W.queueLine({ queued: 12, held: 2, sent_today: 0, daily_cap: 5, sends_over_days: 3 }), "12 waiting, sends over 3 days · 2 held · 0 sent today (limit 5)");
  assert.strictEqual(W.sentLine({ sent: 2, retried: 1, failed: 0 }), "2 messages sent, 1 will be tried again.");
  assert.match(W.sentLine({ test: 3 }), /nothing was really sent/); assert.strictEqual(W.sentLine({}), "Nothing was ready to send.");
  assert.match(W.sentLine({ sent: 1, stopped: "meta_fatal" }), /Replace the access token/);
  assert.match(W.sentLine({ invalid: 2, blocked: 1 }), /can’t receive WhatsApp.*blocked because this is a test site/);
});
test("every reason code the database writes has words (no raw codes on the screen)", () => {
  const codes = new Set();
  for (const m of SQL.matchAll(/(?:why|hold|reason)\s*:=\s*'([a-z_]+)'/g)) codes.add(m[1]);
  for (const m of SQL.matchAll(/'(no_consent|no_phone|bad_number|no_contact|no_recipient|no_staff_number|opted_out|cancelled_by_staff|lesson_gone|lesson_changed|not_connected|template_not_checked|stuck|preview|reversed|no_link|not_found)'/g)) codes.add(m[1]);
  for (const c of codes) assert.ok(W.REASONS[c], "reason " + c + " has words");
  for (const c of ["paid", "void", "not_issued", "not_billable", "no_household"]) assert.ok(W.REASONS[c], c);
  for (const s of ["unchecked", "pending", "rejected", "paused", "disabled", "missing"]) if (s !== "unchecked") assert.ok(W.REASONS["template_" + s], "template_" + s);
  assert.strictEqual(W.reasonText("http_503"), "Meta answered 503"); assert.strictEqual(W.reasonText(""), ""); assert.strictEqual(W.reasonText("some_new_code"), "some new code");
  for (const r of ["sent", "retry", "failed", "delivered", "read", "failed_delivery", "stopped", "blocked_preview", "test_sent", "held", "skipped", "cancelled"]) assert.ok(W.RESULT_TEXT[r], r);
  const logResults = /result\s+text not null check \(result in \(([^)]+)\)\)/.exec(SQL)[1].replace(/'/g, "").split(",").map((x) => x.trim());
  assert.deepStrictEqual(logResults.sort(), Object.keys(W.RESULT_TEXT).sort());
  const qs = /status\s+text not null default 'queued' check \(status in \(([^)]+)\)\)/.exec(SQL)[1].replace(/'/g, "").split(",").map((x) => x.trim());
  assert.deepStrictEqual(qs.sort(), Object.keys(W.STATUS_TEXT).sort());
});
test("error text for the buttons", () => { for (const c of ["not_configured", "no_connection", "no_token", "bad_number", "not_allowed"]) assert.ok(W.errorText(c).length > 20, c); assert.match(W.errorText("zzz"), /Try again/); });

test("B13: Check templates with Meta says what happened, in plain words", () => {
  const W = require("../assets/js/whatsapp-core.js");
  assert.strictEqual(W.templateCheckWords({ ok: true, test_mode: true, statuses: {} }).text, "Test mode: nothing is checked with Meta.");
  assert.strictEqual(W.templateCheckWords({ ok: true, test_mode: true }).ok, false);
  assert.match(W.templateCheckWords({ ok: true, statuses: { invoice: { status: "unchecked", detail: "token_invalid" }, test: { status: "unchecked", detail: "token_invalid" } } }).text, /did not accept the access token/);
  assert.match(W.templateCheckWords({ ok: true, statuses: { invoice: { status: "unchecked", detail: "meta_100" } } }).text, /Meta answered with error 100/);
  assert.match(W.templateCheckWords({ ok: true, statuses: { invoice: { status: "unchecked", detail: "http_503" } } }).text, /Meta answered 503/);
  assert.match(W.templateCheckWords({ ok: true, statuses: { invoice: { status: "unchecked", detail: "network" } } }).text, /no answer from Meta/);
  const good = W.templateCheckWords({ ok: true, statuses: { invoice: { status: "approved" }, test: { status: "approved" } } });
  assert.strictEqual(good.text, "Checked with Meta: 2 approved."); assert.strictEqual(good.ok, true);
  const mix = W.templateCheckWords({ ok: true, statuses: { invoice: { status: "approved" }, test: { status: "missing" } } });
  assert.match(mix.text, /1 approved, 1 need attention/); assert.strictEqual(mix.ok, false);
  assert.match(W.templateCheckWords({ ok: true, statuses: {} }).text, /Nothing to check yet/);
});
