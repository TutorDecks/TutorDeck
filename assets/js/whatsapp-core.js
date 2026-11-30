// WhatsApp messages to families and staff — the pure part (T41). Used by the server (api/_whatsapp-run.js, api/_whatsapp-api.js) to BUILD each template message and read
// Meta's answers, and by the Money > WhatsApp screen (assets/js/centre-whatsapp.js) to word what the database says. No network, no secrets, no DOM:
// tests/whatsapp-core.test.js covers every function. The rules themselves (who gets what, caps, quiet hours, consent, retries) live in db/migration_whatsapp.sql;
// this file must agree with it (the field lists, the default template names and field order, the masking, the retry delays: the tests compare them with the SQL file).
//
// How it works in one paragraph: each CENTRE has its own WhatsApp Business account (Meta Cloud API). Meta only lets a business start a conversation with an APPROVED TEMPLATE, a
// fixed text with numbered blanks {{1}} {{2}} ... The centre creates each template in its own Meta account (the exact names, wording and examples are below: TEMPLATES), and
// TutorDeck fills the blanks with {fields} the centre chooses (whatsapp.templates.<kind>.vars). We never send free text: that is Meta's 24-hour rule, built in.
(function (root, factory) {
  if (typeof module === "object" && module.exports) module.exports = factory();
  else root.WhatsAppCore = factory();
})(typeof self !== "undefined" ? self : this, function () {
  "use strict";

  var KINDS = ["lesson_reminder", "invoice", "overdue", "receipt", "absence", "staff_alert"];
  var KIND_TEXT = { lesson_reminder: "Lesson reminder", invoice: "Invoice", overdue: "Overdue reminder", receipt: "Receipt", absence: "Lesson cancelled", staff_alert: "Staff alert", test: "Test message", reply: "Reply from a parent" };
  var INVOICE_MODES = ["off", "staff_send", "auto_on_issue"];
  // the {fields} a centre may put into each template's blanks (same lists as wa_allowed_fields() in the database)
  var ALLOWED = {
    lesson_reminder: ["name", "student", "date", "time", "subject", "centre", "contact"],
    absence: ["name", "student", "date", "time", "subject", "centre", "contact"],
    invoice: ["name", "centre", "number", "amount", "due_date", "link", "contact"],
    overdue: ["name", "centre", "number", "amount", "due_date", "link", "contact", "days_overdue"],
    receipt: ["name", "centre", "number", "amount", "paid_on", "contact"],
    staff_alert: ["tutor", "what", "student", "date", "time", "centre"]
  };
  var FIELD_HELP = {
    name: "the parent’s name", student: "the student’s name", date: "the lesson date (Mon 2 Dec)", time: "the lesson time (4:00 pm)", subject: "the lesson’s subject", centre: "your centre’s name",
    contact: "your reply-to email", number: "the invoice number", amount: "the amount (owed, or paid for a receipt)", due_date: "the due date", link: "the secure invoice link",
    paid_on: "the day a payment was received", days_overdue: "days past the due date", tutor: "the tutor’s name", what: "what happened (moved, moved back, cancelled, added)"
  };
  var MAX_VARS = 8;
  var MAX_PARAM = 1000;
  var RETRY_MINUTES = [15, 60, 360];
  var MAX_ATTEMPTS = 3;
  var GRAPH_VERSION = "v23.0";               // Meta keeps a version for about two years; WHATSAPP_GRAPH_VERSION (Vercel) overrides it without a code change
  var DEFAULTS = { enabled: false, test_mode: false, lesson_reminder: { enabled: false, hours_before: 24 }, invoice: { mode: "off" },
    overdue: { enabled: false, first_after_days: 3, repeat_days: 7, max_count: 3 }, receipt: { enabled: false }, absence: { enabled: false },
    staff_alert: { enabled: false, number: "", on_move: true, on_cancel: true, on_add: true }, quiet_hours: { enabled: true, from: "21:00", to: "08:00" }, daily_cap: 100, per_hour: 30 };

  // ------------------------------------------------------------------ the templates a centre creates in its own Meta account
  // category UTILITY (a message about something the family already has with us). Never promotional wording: Meta re-classes those as Marketing, which costs more and
  // needs the parent's separate marketing opt-in. Every body ends with the opt-out line (Singapore PDPA: an easy way to stop).
  var OPT_OUT = "Reply STOP to stop these messages.";
  var TEMPLATES = {
    lesson_reminder: { name: "td_lesson_reminder", category: "UTILITY", language: "en", vars: ["name", "student", "date", "time", "centre"],
      body: "Hi {{1}}, a reminder that {{2}}’s lesson is on {{3}} at {{4}}. See you then! {{5}}. " + OPT_OUT,
      examples: ["Mrs Tan", "Amy", "Mon 2 Dec", "4:00 pm", "Bright Tuition"], when: "before each lesson" },
    invoice: { name: "td_invoice_issued", category: "UTILITY", language: "en", vars: ["name", "centre", "number", "amount", "due_date", "link"],
      body: "Hi {{1}}, {{2}} has issued invoice {{3}} for {{4}}, due on {{5}}. You can see it and pay by PayNow here: {{6}} . " + OPT_OUT,
      examples: ["Mrs Tan", "Bright Tuition", "INV-0042", "S$240.00", "7 Dec 2026", "https://example.test/pay?t=abc123"], when: "when an invoice is issued" },
    overdue: { name: "td_invoice_overdue", category: "UTILITY", language: "en", vars: ["name", "centre", "number", "amount", "due_date", "link"],
      body: "Hi {{1}}, a friendly reminder from {{2}}: invoice {{3}} for {{4}} was due on {{5}}. You can see it and pay here: {{6}} . If you have already paid, thank you! " + OPT_OUT,
      examples: ["Mrs Tan", "Bright Tuition", "INV-0042", "S$240.00", "7 Dec 2026", "https://example.test/pay?t=abc123"], when: "when an invoice is overdue" },
    receipt: { name: "td_payment_receipt", category: "UTILITY", language: "en", vars: ["name", "centre", "amount", "paid_on", "number"],
      body: "Hi {{1}}, {{2}} has received your payment of {{3}} on {{4}} (invoice {{5}}). Thank you! " + OPT_OUT,
      examples: ["Mrs Tan", "Bright Tuition", "S$240.00", "5 Dec 2026", "INV-0042"], when: "when a payment is recorded" },
    absence: { name: "td_lesson_cancelled", category: "UTILITY", language: "en", vars: ["name", "student", "date", "time", "centre"],
      body: "Hi {{1}}, {{2}}’s lesson on {{3}} at {{4}} has been cancelled. Please contact {{5}} if you have any questions. " + OPT_OUT,
      examples: ["Mrs Tan", "Amy", "Mon 2 Dec", "4:00 pm", "Bright Tuition"], when: "when a lesson is cancelled" },
    staff_alert: { name: "td_staff_alert", category: "UTILITY", language: "en", vars: ["tutor", "what", "student", "date", "time", "centre"],
      body: "Schedule change: {{1}} {{2}} a lesson for {{3}} on {{4}} at {{5}} ({{6}}).",
      examples: ["Mr Lim", "moved", "Amy", "Mon 2 Dec", "4:00 pm", "Bright Tuition"], when: "when a tutor moves, cancels or adds a lesson (goes to your staff number, not to families)" },
    test: { name: "td_test_message", category: "UTILITY", language: "en", vars: ["centre"],
      body: "Hello from {{1}}. This is a test message to check that WhatsApp is connected. You do not need to reply.", examples: ["Bright Tuition"], when: "the “send a test message” button" }
  };

  // The template a centre's settings point at for a message type: its own name / language / field order where it made one, else ours. (Same as wa_tpl() in the database.)
  function templateFor(kind, saved) {
    var d = TEMPLATES[kind]; if (!d) return null;
    var s = (saved && saved[kind]) || {};
    var vars = Array.isArray(s.vars) && s.vars.length ? s.vars : d.vars;
    return { name: s.name || d.name, language: s.language || d.language, vars: vars, custom: !!(s.name || s.language || (Array.isArray(s.vars) && s.vars.length)) };
  }
  // the problems with a centre's template choices (same rules as org_validate_settings())
  function checkTemplates(saved) {
    var e = [];
    if (saved == null) return e;
    if (typeof saved !== "object" || Array.isArray(saved)) return ["WhatsApp template settings are malformed."];
    KINDS.forEach(function (k) {
      var t = saved[k]; if (t == null) return;
      if (typeof t !== "object" || Array.isArray(t)) { e.push("WhatsApp template settings are malformed."); return; }
      var label = KIND_TEXT[k].toLowerCase();
      if (t.name != null && !/^[a-z0-9_]{0,80}$/.test(String(t.name))) e.push("The " + label + " template name uses only small letters, numbers and underscores.");
      if (t.language != null && !/^([a-z]{2}(_[A-Z]{2})?)?$/.test(String(t.language))) e.push("The " + label + " template language looks like en or en_GB.");
      if (t.vars != null) {
        if (!Array.isArray(t.vars) || t.vars.length > MAX_VARS) e.push("The " + label + " template can fill 0–" + MAX_VARS + " fields.");
        else t.vars.forEach(function (v) { if (ALLOWED[k].indexOf(v) < 0) e.push("The " + label + " template can only use " + ALLOWED[k].join(", ") + " (not “" + v + "”)."); });
      }
    });
    return e;
  }

  // ------------------------------------------------------------------ numbers (same rules as wa_phone_wa() / wa_mask() in the database)
  function waNumber(p) {
    var raw = String(p == null ? "" : p), d = raw.replace(/[^0-9]/g, ""), plus = /^\s*\+/.test(raw);
    if (!d) return null;
    if (plus) return d.length >= 8 && d.length <= 15 ? d : null;
    if (d.slice(0, 2) === "00") { var r = d.slice(2); return r.length >= 8 && r.length <= 15 ? r : null; }
    if (d.length === 8 && "3689".indexOf(d.charAt(0)) >= 0) return "65" + d;
    if (d.length >= 9 && d.length <= 15 && d.charAt(0) !== "0") return d;
    return null;
  }
  function maskPhone(p) { var d = waNumber(p); return d ? "+" + d.slice(0, 2) + "****" + d.slice(-3) : "***"; }
  function validStaffNumber(p) { return p === "" || /^\+[1-9][0-9]{7,14}$/.test(String(p)); }

  // ------------------------------------------------------------------ formatting of the values that fill the blanks
  var MONTHS = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"], DAYS = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"];
  function dateShort(iso) {            // "Mon 2 Dec"
    var m = /^(\d{4})-(\d{2})-(\d{2})/.exec(String(iso || "")); if (!m) return "";
    var d = new Date(Date.UTC(+m[1], +m[2] - 1, +m[3]));
    return DAYS[d.getUTCDay()] + " " + (+m[3]) + " " + MONTHS[+m[2] - 1];
  }
  function dateLong(iso) { var m = /^(\d{4})-(\d{2})-(\d{2})/.exec(String(iso || "")); return m ? (+m[3]) + " " + MONTHS[+m[2] - 1] + " " + m[1] : ""; }
  function timeText(hhmm) {            // "16:00" → "4:00 pm"
    var m = /^(\d{1,2}):(\d{2})/.exec(String(hhmm || "")); if (!m) return "";
    var h = +m[1], ap = h >= 12 ? "pm" : "am"; h = h % 12; if (h === 0) h = 12;
    return h + ":" + m[2] + " " + ap;
  }
  function money(c) {
    c = Math.round(Number(c) || 0);
    var neg = c < 0, a = Math.abs(c), d = Math.floor(a / 100), cents = a % 100;
    return (neg ? "-" : "") + "S$" + String(d).replace(/\B(?=(\d{3})+(?!\d))/g, ",") + "." + (cents < 10 ? "0" : "") + cents;
  }
  // Meta refuses newlines, tabs and runs of more than four spaces inside a template value, and an empty value
  function cleanParam(v) {
    var s = String(v == null ? "" : v).replace(/[\r\n\t]+/g, " ").replace(/ {2,}/g, " ").trim();
    if (s.length > MAX_PARAM) s = s.slice(0, MAX_PARAM - 1) + "…";
    return s || "-";
  }
  var WHAT = { moved: "moved", "moved back": "moved back", cancelled: "cancelled", added: "added" };
  // every {field} a claimed message can fill, as text. `item` is one entry of wa_claim(); `origin` is where the invoice links point.
  function fieldValues(item, origin) {
    var f = item.fields || {}, base = String(origin || "").replace(/\/+$/, "");
    return {
      name: f.name || "there", student: f.student || "", date: dateShort(f.date), time: timeText(f.time), subject: f.subject || "", centre: f.centre || "", contact: f.contact || "",
      number: f.number || "", amount: f.amount_cents != null ? money(f.amount_cents) : "", due_date: dateLong(f.due_date), paid_on: dateLong(f.paid_on),
      days_overdue: f.days_overdue != null ? String(f.days_overdue) : "", link: f.token && base ? base + "/pay?t=" + encodeURIComponent(f.token) : "", tutor: f.tutor || "", what: WHAT[f.what] || f.what || ""
    };
  }
  // the ordered values for the template's {{1}}, {{2}} ...
  function paramsFor(item, origin) {
    var vals = fieldValues(item, origin);
    return (item.var_order || []).map(function (k) { return cleanParam(vals[k]); });
  }
  // the exact body POSTed to Meta (type "template": never free text)
  function buildMessage(item, origin) {
    var params = paramsFor(item, origin), t = item.template || {};
    var tpl = { name: t.name, language: { code: t.language || "en" } };
    if (params.length) tpl.components = [{ type: "body", parameters: params.map(function (p) { return { type: "text", text: p }; }) }];
    return { messaging_product: "whatsapp", recipient_type: "individual", to: String(item.to), type: "template", template: tpl };
  }
  // the template body with the values filled in (what the family reads; used by the screens' previews)
  function previewText(kind, values, saved) {
    var t = templateFor(kind, saved), d = TEMPLATES[kind];
    var body = d.body, order = t.vars;
    return body.replace(/\{\{(\d+)\}\}/g, function (m, n) { var k = order[+n - 1]; return k && values && values[k] != null ? values[k] : m; });
  }
  // the number of {{n}} in a body (what a centre's own template must have as many fields as)
  function blanksIn(body) { var m = String(body || "").match(/\{\{\d+\}\}/g); return m ? m.length : 0; }

  // ------------------------------------------------------------------ Meta's answers
  // Meta's error codes → what to do, in plain words. https://developers.facebook.com/docs/whatsapp/cloud-api/support/error-codes
  var ERRORS = {
    190: { outcome: "retry", fatal: true, detail: "token_invalid", words: "Meta says the access token is not valid any more (expired or removed). Create a new permanent token in Meta and press Replace next to the access token." },
    10: { outcome: "retry", fatal: true, detail: "no_permission", words: "Meta says this token has no permission to send from this number. Check the token belongs to a system user with the whatsapp_business_messaging permission." },
    200: { outcome: "retry", fatal: true, detail: "no_permission", words: "Meta says this token has no permission for this WhatsApp account. Check the token belongs to a system user with access to it." },
    100: { outcome: "failed", detail: "bad_request", words: "Meta did not accept the request. The phone number id or the business account id is probably wrong; check both against WhatsApp > API setup in Meta." },
    131009: { outcome: "failed", detail: "bad_parameter", words: "Meta did not accept a value in the message. Check the template fields you chose." },
    131026: { outcome: "invalid", detail: "not_on_whatsapp", words: "That number can’t receive WhatsApp messages (not on WhatsApp, or it blocked business messages)." },
    131030: { outcome: "failed", detail: "not_allowed_number", words: "Meta only lets a test number message numbers you added to its allowed list. Add this number under WhatsApp > API setup > To, or finish setting up your own number." },
    131042: { outcome: "retry", fatal: true, detail: "payment_problem", words: "Meta can’t send because of a billing problem on your WhatsApp account. Check the payment method in Meta Business settings." },
    131047: { outcome: "failed", detail: "reengagement", words: "Meta only allows approved templates after 24 hours of silence; this one wasn’t accepted." },
    131048: { outcome: "retry", detail: "spam_limit", words: "Meta is limiting your messages because of spam reports. They will be tried again later." },
    131049: { outcome: "failed", detail: "meta_declined", words: "Meta chose not to deliver this message to that number (it limits how many businesses can message one person)." },
    131053: { outcome: "failed", detail: "media", words: "Meta could not use the media in the message." },
    131056: { outcome: "retry", detail: "pair_rate", words: "Too many messages to the same number just now. It will be tried again later." },
    132000: { outcome: "failed", detail: "template_params", words: "The template expects a different number of fields than we sent. Your template in Meta and the “fields in order” here must match." },
    132001: { outcome: "failed", detail: "template_missing", words: "Meta can’t find a template with that name and language. Check the name and language in the settings and in Meta." },
    132005: { outcome: "failed", detail: "template_too_long", words: "The filled-in template is too long for Meta." },
    132007: { outcome: "failed", detail: "template_policy", words: "Meta blocked the template because of its content policy." },
    132012: { outcome: "failed", detail: "template_params", words: "A field value doesn’t match what the template expects (check the order of the fields)." },
    132015: { outcome: "failed", detail: "template_paused", words: "Meta has paused this template because of quality problems. Fix it in Meta, then check the templates here again." },
    132016: { outcome: "failed", detail: "template_disabled", words: "Meta has disabled this template. Create a new one in Meta and use its name here." },
    130429: { outcome: "retry", detail: "rate_limit", words: "You have reached Meta’s sending rate limit. It will be tried again later." },
    133010: { outcome: "retry", fatal: true, detail: "number_not_registered", words: "Your WhatsApp number is not registered with Meta yet. Finish adding the number in Meta (WhatsApp > API setup)." },
    133016: { outcome: "retry", detail: "register_limit", words: "Meta is limiting number registration. Try again later." }
  };
  // The outcome of one POST to /messages. body = Meta's JSON.  → { outcome, detail, fatal?, delayMinutes?, messageId?, words }
  function classifyMeta(status, body) {
    var s = Number(status) || 0, err = body && body.error ? body.error : null, code = err && err.code != null ? Number(err.code) : null, sub = err && err.error_data && err.error_data.details ? String(err.error_data.details) : "";
    if (s >= 200 && s < 300 && body && body.messages && body.messages[0] && body.messages[0].id) return { outcome: "sent", detail: null, messageId: String(body.messages[0].id), words: "Sent." };
    if (code != null && ERRORS[code]) { var e = ERRORS[code]; return { outcome: e.outcome, detail: e.detail, fatal: !!e.fatal, delayMinutes: e.fatal ? 120 : undefined, words: e.words }; }
    if (s === 401) return { outcome: "retry", fatal: true, detail: "http_401", delayMinutes: 120, words: ERRORS[190].words };
    if (s === 403) return { outcome: "retry", fatal: true, detail: "http_403", delayMinutes: 120, words: ERRORS[10].words };
    if (s === 429) return { outcome: "retry", detail: "http_429", delayMinutes: 60, words: ERRORS[130429].words };
    if (s >= 500 || s === 0) return { outcome: "retry", detail: s ? "http_" + s : "network", words: "Meta didn’t answer properly. It will be tried again." };
    return { outcome: "failed", detail: "http_" + s, words: "Meta refused the message" + (sub ? " (" + String(sub).slice(0, 120) + ")" : "") + "." };
  }
  // what a template's status means (Meta: APPROVED | PENDING | REJECTED | PAUSED | DISABLED | IN_APPEAL | PENDING_DELETION ...)
  function templateStatus(metaStatus) {
    var s = String(metaStatus || "").toUpperCase();
    if (s === "APPROVED") return "approved";
    if (s === "REJECTED") return "rejected";
    if (s === "PAUSED") return "paused";
    if (s === "DISABLED" || s === "PENDING_DELETION" || s === "DELETED") return "disabled";
    if (s === "PENDING" || s === "IN_APPEAL" || s === "PENDING_APPEAL" || s === "LIMIT_EXCEEDED") return "pending";
    return "pending";
  }
  var TEMPLATE_WORDS = { unchecked: "Not checked yet", pending: "Waiting for Meta to approve it", approved: "Approved", rejected: "Rejected by Meta", paused: "Paused by Meta", disabled: "Disabled by Meta", missing: "Not found in your Meta account" };
  // a parent's reply that means "stop sending me these"
  function isStop(text) { return /^\s*(stop|stop all|stopall|unsubscribe|opt ?out|berhenti)\s*[.!]*\s*$/i.test(String(text == null ? "" : text)); }

  // ------------------------------------------------------------------ the queue and the log, in words
  var STATUS_TEXT = { queued: "Waiting", held: "Held", sending: "Sending", sent: "Sent", failed: "Failed", cancelled: "Cancelled", skipped: "Not sent" };
  var RESULT_TEXT = { sent: "Sent", retry: "Will try again", failed: "Failed", delivered: "Delivered", read: "Read", failed_delivery: "Not delivered", stopped: "Asked us to stop", blocked_preview: "Blocked (test site)",
    test_sent: "Test (not really sent)", held: "Held", skipped: "Not sent", cancelled: "Cancelled" };
  var REASONS = {
    no_consent: "No WhatsApp consent recorded for this parent", no_phone: "No phone number WhatsApp can use", bad_number: "The number can’t receive WhatsApp (fix it to try again)", no_contact: "The family has no parent or guardian",
    no_recipient: "The parent was removed", no_staff_number: "No staff number chosen", whatsapp_off: "WhatsApp was switched off", lesson_reminder_off: "Lesson reminders were switched off", invoice_off: "WhatsApp invoices were switched off",
    overdue_off: "Overdue reminders were switched off", receipt_off: "Receipts were switched off", absence_off: "Cancellation notices were switched off", staff_alert_off: "That staff alert was switched off",
    paid: "The invoice is already paid", void: "The invoice was voided or fully credited", not_issued: "The invoice is not issued", not_billable: "That kind of invoice isn’t messaged", no_household: "The invoice has no family", not_found: "Not found",
    reversed: "The payment was reversed", lesson_gone: "The lesson was deleted", lesson_changed: "The lesson changed, so the message wasn’t needed", no_link: "The shareable invoice link is switched off",
    cancelled_by_staff: "Cancelled by staff", opted_out: "The parent asked us to stop", stuck: "The send got stuck", preview: "A test site never sends to real numbers",
    not_connected: "WhatsApp isn’t connected yet (needs the ids and the access token)", template_not_checked: "The template hasn’t been checked with Meta yet", template_pending: "Meta hasn’t approved the template yet",
    template_rejected: "Meta rejected the template", template_paused: "Meta paused the template", template_disabled: "Meta disabled the template", template_missing: "The template wasn’t found in your Meta account",
    not_on_whatsapp: "That number isn’t on WhatsApp", too_soon: "Already sent in the last 10 minutes", daily_limit: "Already sent 3 times today", already_sent: "Already sent",
    token_invalid: "The access token isn’t valid (replace it)", no_permission: "The token has no permission", bad_request: "Meta rejected the ids", template_params: "The template’s fields don’t match", template_policy: "Meta’s content policy blocked it",
    payment_problem: "Meta billing problem", rate_limit: "Meta’s rate limit", network: "No answer from Meta", meta_declined: "Meta chose not to deliver it", not_allowed_number: "Not on the test number’s allowed list", template_too_long: "The template is too long"
  };
  function reasonText(code) { if (!code) return ""; if (REASONS[code]) return REASONS[code]; var m = /^http_(\d+)$/.exec(code); return m ? "Meta answered " + m[1] : String(code).replace(/_/g, " "); }
  // What "Check templates with Meta" tells the person, in plain words. d = the server's answer ({ ok, test_mode, statuses: { kind: { status, detail } } }).
  function templateCheckWords(d) {
    d = d || {};
    if (d.test_mode) return { text: "Test mode: nothing is checked with Meta.", ok: false };
    var st = d.statuses || {}, kinds = Object.keys(st);
    if (!kinds.length) return { text: "Nothing to check yet: switch a message type on first.", ok: false };
    var unchecked = kinds.filter(function (k) { return st[k].status === "unchecked"; });
    if (unchecked.length === kinds.length) {
      var c = String(st[unchecked[0]].detail || ""), m = /^meta_(\d+)$/.exec(c), h = /^http_(\d+)$/.exec(c);
      var why = c === "token_invalid" ? "Meta did not accept the access token (it is not valid any more). Replace the access token, then check again."
        : m ? "Meta answered with error " + m[1] + ", so the templates could not be checked."
        : h ? "Meta answered " + h[1] + ", so the templates could not be checked."
        : c === "network" ? "There was no answer from Meta, so the templates could not be checked. Try again in a moment."
        : "Meta did not give an answer, so the templates could not be checked.";
      return { text: why, ok: false };
    }
    var ok = kinds.filter(function (k) { return st[k].status === "approved"; }).length, bad = kinds.length - ok;
    return { text: "Checked with Meta: " + ok + " approved" + (bad ? ", " + bad + " need attention (see below)." : "."), ok: bad === 0 };
  }
  function plural(n, one, many) { return n + " " + (n === 1 ? one : many || one + "s"); }
  function queueLine(s) {
    if (!s) return "";
    var parts = [];
    var q = s.queued || 0;
    if (q === 0) parts.push("Nothing waiting");
    else parts.push(q + " waiting" + (s.sends_over_days > 1 ? ", sends over " + s.sends_over_days + " days" : ""));
    if (s.held) parts.push(s.held + " held");
    parts.push(s.sent_today + " sent today" + (s.daily_cap ? " (limit " + s.daily_cap + ")" : ""));
    return parts.join(" · ");
  }
  function sentLine(r) {
    if (!r) return "";
    var bits = [];
    if (r.sent) bits.push(plural(r.sent, "message") + " sent");
    if (r.test) bits.push(plural(r.test, "test message") + " (nothing was really sent)");
    if (r.retried) bits.push(r.retried + " will be tried again");
    if (r.failed) bits.push(r.failed + " failed");
    if (r.invalid) bits.push(plural(r.invalid, "number") + " can’t receive WhatsApp");
    if (r.blocked) bits.push(r.blocked + " blocked because this is a test site");
    if (r.held) bits.push(r.held + " held");
    var line = bits.length ? bits.join(", ") + "." : "Nothing was ready to send.";
    if (r.stopped === "meta_" + 401 || r.stopped === "meta_fatal") line += " Meta refused our access token, so sending stopped. Replace the access token.";
    return line;
  }
  var SEND_ERRORS = { not_configured: "Sending isn’t set up on this site yet (the encryption key is missing). Your messages are safe in the queue.", not_found: "That centre wasn’t found.",
    not_allowed: "Only the centre owner can do that.", no_connection: "Save the phone number id and business account id first.", no_token: "Save the access token first.", send_failed: "Couldn’t send just now. The messages are still queued.",
    bad_number: "That doesn’t look like a phone number. Use the country code, like +65 9123 4567.", bad_value: "That value doesn’t look right.", signed_out: "Please sign in again.", template_unchecked: "That message type has no approved template yet." };
  function errorText(code) { return SEND_ERRORS[code] || "Something went wrong. Try again."; }

  return { KINDS: KINDS, KIND_TEXT: KIND_TEXT, INVOICE_MODES: INVOICE_MODES, ALLOWED: ALLOWED, FIELD_HELP: FIELD_HELP, MAX_VARS: MAX_VARS, MAX_PARAM: MAX_PARAM, RETRY_MINUTES: RETRY_MINUTES, MAX_ATTEMPTS: MAX_ATTEMPTS,
    GRAPH_VERSION: GRAPH_VERSION, DEFAULTS: DEFAULTS, TEMPLATES: TEMPLATES, OPT_OUT: OPT_OUT, templateFor: templateFor, checkTemplates: checkTemplates, waNumber: waNumber, maskPhone: maskPhone, validStaffNumber: validStaffNumber,
    dateShort: dateShort, dateLong: dateLong, timeText: timeText, money: money, cleanParam: cleanParam, fieldValues: fieldValues, paramsFor: paramsFor, buildMessage: buildMessage, previewText: previewText, blanksIn: blanksIn,
    ERRORS: ERRORS, classifyMeta: classifyMeta, templateStatus: templateStatus, TEMPLATE_WORDS: TEMPLATE_WORDS, isStop: isStop, STATUS_TEXT: STATUS_TEXT, RESULT_TEXT: RESULT_TEXT, REASONS: REASONS, reasonText: reasonText,
    plural: plural, queueLine: queueLine, sentLine: sentLine, templateCheckWords: templateCheckWords, errorText: errorText };
});
