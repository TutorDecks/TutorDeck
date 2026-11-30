// Centre Money > WhatsApp (T41): connect the centre's OWN WhatsApp Business account, see which message templates Meta has approved, record each parent's consent, and watch the
// queue, the send log and numbers that don't work. Staff-facing, gated like Email (the database decides who may see it: wa_status starts with the gate).
// Every read and write goes through database functions (wa_status / wa_connection_get / _set / wa_templates_list / wa_queue_list / _cancel / wa_log_list / wa_consent_list /
// wa_set_consent / wa_bad_list / wa_clear_bad / wa_enqueue_unsent); this page never touches a table and never sees a whole phone number (only +65****234).
// SECRETS ARE WRITE-ONLY: the access token, app secret and verify token are typed here, go straight to our server (POST /api/whatsapp?a=secret), are encrypted there and are
// never sent back: the screen only ever learns "saved, ends ...1234". A saved secret can be replaced or removed, never shown. The page keeps no copy once it is sent.
// Sending itself is the server's job (POST /api/whatsapp?a=send). Wording and rules live in assets/js/whatsapp-core.js and db/migration_whatsapp.sql.
// Shares the tabs, the message line and the side sheet with assets/js/centre-money.js (window.CentreMoneyUI).
(function () {
  "use strict";
  var $ = function (id) { return document.getElementById(id); };
  var W = window.WhatsAppCore, UI = null, esc = function (s) { return String(s == null ? "" : s).replace(/[&<>"']/g, function (c) { return { "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]; }); };
  var testNote = null, orgId = null, st = null, conn = null, tpls = [], queue = [], log = [], bad = [], consent = [], qFilter = "waiting", cFilter = "all", cQuery = "", built = false, busy = false, seq = 0, waits = 0;

  function rpc(name, args) { return window.sb.rpc(name, args); }
  function toast(t) { try { TL.toast(t, "ok"); } catch (e) {} }
  function when(iso) { if (!iso) return ""; try { return new Date(iso).toLocaleString("en-SG", { timeZone: "Asia/Singapore", day: "numeric", month: "short", hour: "numeric", minute: "2-digit", hour12: false }); } catch (e) { return String(iso).slice(0, 16).replace("T", " "); } }
  async function api(action, body) {
    var s = await window.sb.auth.getSession(), jwt = s && s.data && s.data.session && s.data.session.access_token;
    if (!jwt) return { ok: false, status: 401, data: null };
    try {
      var r = await fetch("/api/whatsapp?a=" + action, { method: "POST", headers: { "Content-Type": "application/json", Authorization: "Bearer " + jwt }, body: JSON.stringify(Object.assign({ org_id: orgId }, body || {})) });
      var d = null; try { d = await r.json(); } catch (e) {}
      return { ok: r.ok, status: r.status, data: d };
    } catch (e) { return { ok: false, status: 0, data: null }; }
  }
  function say(t, bad_) { if (UI) UI.say(t, !!bad_); }
  function origin() { return location.origin; }
  function isOwner() { return !!(conn && conn.can_edit); }

  // ---------------------------------------------------------------- the frame
  function frame() {
    $("cm-wa").innerHTML = '<div class="card cm-sum" id="cw-sum"><div class="cm-sum-s">Loading…</div></div><div id="cw-conn"></div><div id="cw-tpl"></div><div id="cw-consent"></div><div id="cw-bad"></div><div id="cw-queue"></div><div id="cw-log"></div>';
    $("cw-sum").addEventListener("click", function (e) { if (e.target.closest("#cw-now")) pressNow(); else if (e.target.closest("#cw-all")) queueAll(); });
    $("cw-conn").addEventListener("click", onConn);
    $("cw-tpl").addEventListener("click", function (e) { if (e.target.closest("#cw-check")) checkTemplates(e.target.closest("#cw-check")); });
    $("cw-consent").addEventListener("click", onConsent);
    $("cw-consent").addEventListener("input", function (e) { if (e.target.id === "cw-q") { cQuery = e.target.value; clearTimeout(frame.t); frame.t = setTimeout(loadConsent, 300); } });
    $("cw-bad").addEventListener("click", function (e) { var b = e.target.closest("[data-clear]"); if (b) clearBad(b.dataset.clear, b); });
    $("cw-queue").addEventListener("click", function (e) {
      var f = e.target.closest("[data-f]"); if (f) { qFilter = f.dataset.f; drawQueue(); return; }
      var c = e.target.closest("[data-cancel]"); if (c) cancelOne(c.dataset.cancel, c);
    });
    built = true;
  }

  // ---------------------------------------------------------------- the summary
  function onOff(v) { return v ? "on" : "off"; }
  function drawSummary() {
    var s = st, h = '<div class="cm-sum-t">WhatsApp</div>';
    if (!s.enabled) {
      h += '<div class="cm-sum-s">WhatsApp is off</div><p class="cm-note">Nothing is sent. Families keep getting invoices the way you share them now. To use WhatsApp, connect your centre’s own WhatsApp Business account below, then switch it on in the invoicing settings.</p>';
    } else {
      h += '<div class="cm-sum-s">' + esc(W.queueLine(s)) + '</div>';
      if (s.test_mode) h += '<p class="cm-note warn">Test mode is on: nothing is really sent (messages show as “test” in the log). Turn it off in the settings when you are connected.</p>';
      var sw = s.switches || {};
      h += '<p class="cm-note">Lesson reminders: <b>' + onOff(sw.lesson_reminder) + '</b> · Invoices: <b>' + (s.invoice_mode === "off" ? "off" : s.invoice_mode === "staff_send" ? "a person sends" : "automatic") + '</b> · Overdue reminders: <b>' + onOff(sw.overdue) +
        '</b> · Receipts: <b>' + onOff(sw.receipt) + '</b> · Cancellations: <b>' + onOff(sw.absence) + '</b> · Staff alert: <b>' + onOff(sw.staff_alert) + '</b>. Up to ' + s.daily_cap + ' a day and ' + s.per_hour + ' an hour.</p>';
      if (s.quiet_now) h += '<p class="cm-note">It is quiet hours now: messages to families wait until they end.</p>';
      h += '<p class="cm-note">' + W.plural(s.consented, "parent has", "parents have") + ' agreed to WhatsApp; ' + W.plural(s.not_consented, "parent hasn’t", "parents haven’t") + ' yet (they get nothing until you record their consent below).' +
        (s.stopped_7d ? ' ' + W.plural(s.stopped_7d, "parent", "parents") + ' replied STOP this week.' : '') + '</p>';
      if (!s.test_mode && (!s.ready_to_send)) h += '<p class="cm-note err">Not connected yet: messages are held until the phone number id, the business account id and the access token are saved below.</p>';
      if (s.plan_now && (s.plan_now.lessons || s.plan_now.overdue)) h += '<p class="cm-note">Next run: ' + [s.plan_now.lessons ? W.plural(s.plan_now.lessons, "lesson reminder") : "", s.plan_now.overdue ? W.plural(s.plan_now.overdue, "overdue reminder") : ""].filter(Boolean).join(" and ") + '.</p>';
      h += '<div class="cm-acts">';
      h += '<button type="button" class="btn btn-primary" id="cw-now">Send now</button>';      // always: it plans the lesson / overdue reminders that are due first, then sends what is queued
      if (s.invoice_mode === "staff_send") h += '<button type="button" class="btn" id="cw-all">Queue all unsent invoices</button>';
      h += '</div>';
      if (!s.share_link) h += '<p class="cm-note err">The shareable invoice link is switched off, so invoice messages can’t be sent.</p>';
      if (s.failed_24h) h += '<p class="cm-note warn">' + W.plural(s.failed_24h, "message") + ' failed in the last day (see the send log below).</p>';
    }
    h += '<div class="cm-acts"><a class="btn" href="' + esc("org?id=" + encodeURIComponent(orgId) + "#invoicing") + '">Change WhatsApp settings</a></div>';
    $("cw-sum").innerHTML = h;
  }

  // ---------------------------------------------------------------- connect your own account
  var SECRET_LABELS = { access_token: ["Access token", "A permanent token for a system user in your Meta Business account (Business settings > System users > Generate token, with the whatsapp_business_messaging and whatsapp_business_management permissions)."],
    app_secret: ["App secret", "Meta developers > your app > Settings > Basic > App secret. TutorDeck uses it to check that replies and delivery reports really come from Meta."],
    verify_token: ["Webhook verify token", "Any password you choose (or press “Make one”). You paste the same value into Meta when you set up the webhook, so Meta can check our address."] };
  function secretRow(k) {
    var info = ((conn && conn.secrets) || {})[k] || { saved: false }, lab = SECRET_LABELS[k], owner = isOwner();
    var h = '<div class="cw-sec" data-k="' + k + '"><div class="cw-sec-t"><b>' + esc(lab[0]) + '</b> ' +
      (info.saved ? '<span class="cm-chip ok">Saved' + (info.ends ? ", ends " + esc(info.ends) : "") + '</span>' : '<span class="cm-chip warn">Not saved</span>') + '</div><p class="cm-note">' + esc(lab[1]) + '</p>';
    if (owner) {
      if (info.saved) h += '<div class="cm-acts"><button type="button" class="btn" data-replace="' + k + '">Replace</button><button type="button" class="btn quiet" data-remove="' + k + '">Remove</button></div>';
      h += '<div class="cw-new" ' + (info.saved ? 'hidden' : '') + '><label class="st-lab" for="cw-in-' + k + '">' + (info.saved ? "New value" : "Paste it here") + '</label>' +
        '<input id="cw-in-' + k + '" type="password" autocomplete="off" autocapitalize="off" spellcheck="false" inputmode="text" class="cw-in" placeholder="Pasted here once, then hidden for good">' +
        '<div class="cm-acts">' + (k === "verify_token" ? '<button type="button" class="btn" data-make="' + k + '">Make one</button>' : '') + '<button type="button" class="btn btn-primary" data-save="' + k + '">Save</button></div></div>';
    }
    return h + '</div>';
  }
  function drawConn() {
    if (!conn) { $("cw-conn").innerHTML = ""; return; }
    var owner = isOwner(), hook = conn.hook_key ? origin() + "/api/whatsapp-webhook?c=" + conn.hook_key : "";
    var h = '<section class="cm-sec"><h2 class="cm-h">Your WhatsApp account</h2><div class="card cm-block">';
    h += '<p class="cm-note">Messages are sent from <b>your own</b> WhatsApp Business number, through your own Meta account. You pay Meta directly for the conversations; TutorDeck never holds your account or its money. Your access keys are encrypted and can never be read back, by you or by us.</p>';
    if (!owner) h += '<p class="cm-note">' + (conn.connected ? 'WhatsApp is connected. ' : 'WhatsApp is not connected yet. ') + 'Only the centre owner can see or change the WhatsApp connection.</p>';
    else if (conn.connected) h += '<p class="cm-note">Phone number id <b>' + esc(conn.phone_number_id) + '</b> · Business account id <b>' + esc(conn.business_account_id) + '</b></p>';
    if (owner) {
      h += '<div class="st-two"><div><label class="st-lab" for="cw-pid">Phone number id</label><input id="cw-pid" type="text" inputmode="numeric" autocomplete="off" value="' + esc(conn.phone_number_id || "") + '"></div>' +
        '<div><label class="st-lab" for="cw-wid">WhatsApp business account id</label><input id="cw-wid" type="text" inputmode="numeric" autocomplete="off" value="' + esc(conn.business_account_id || "") + '"></div></div>' +
        '<div class="cm-acts"><button type="button" class="btn btn-primary" id="cw-ids">Save the two ids</button></div>' +
        '<p class="cm-note">Both are in Meta: developers.facebook.com > your app > WhatsApp > API setup.</p>';
    }
    if (owner) h += secretRow("access_token") + secretRow("app_secret") + secretRow("verify_token");
    if (owner && hook) {
      h += '<div class="cw-sec"><div class="cw-sec-t"><b>Webhook address for Meta</b> ' + (conn.ready_for_replies ? '<span class="cm-chip ok">Ready</span>' : '<span class="cm-chip warn">Needs the app secret and verify token</span>') + '</div>' +
        '<p class="cm-note">In Meta: WhatsApp > Configuration > Webhook > Edit. Callback URL = the address below; Verify token = the one you saved here. Then subscribe to <b>messages</b>. This is how a parent’s STOP reply switches their messages off and how delivery reports reach us.</p>' +
        '<input type="text" readonly class="cw-in" id="cw-hook" value="' + esc(hook) + '" aria-label="Webhook address"><div class="cm-acts"><button type="button" class="btn" id="cw-copy">Copy the address</button></div></div>';
    }
    if (owner && conn.connected) {
      h += '<div class="cw-sec"><div class="cw-sec-t"><b>Send a test message to my own number</b></div><p class="cm-note">Sends the approved test template “' + esc(W.TEMPLATES.test.name) + '” to the number you type. The number is used once and not saved.' +
        (conn.last_test_at ? ' Last test: ' + esc(when(conn.last_test_at)) + ' (' + esc(String(conn.last_test_result || "").split(":")[0]) + ').' : '') + '</p>' +
        '<label class="st-lab" for="cw-to">Your WhatsApp number (with +65)</label><input id="cw-to" type="tel" inputmode="tel" autocomplete="off" placeholder="+65 9123 4567">' +
        '<div class="cm-acts"><button type="button" class="btn btn-primary" id="cw-test">Send the test message</button></div><div class="cm-msg' + (testNote ? (testNote.ok ? " ok" : " err") : "") + '" id="cw-test-msg" role="status" aria-live="polite">' + esc(testNote ? testNote.t : "") + '</div></div>';
    }
    if (owner) h += '<details class="cw-guide"><summary>How do I connect? (step by step)</summary>' + guideHtml() + '</details>';
    $("cw-conn").innerHTML = h + '</div></section>';
  }
  function guideHtml() {
    return '<ol class="cw-steps">' +
      '<li><b>Create a Meta Business account</b> at business.facebook.com for your centre, and verify the business (Business settings > Security centre). A verified business gets higher sending limits.</li>' +
      '<li><b>Make a Meta developer app</b> (developers.facebook.com > Create app > type “Business”) and add the <b>WhatsApp</b> product. Connect it to your business account.</li>' +
      '<li><b>Register your centre’s number</b> under WhatsApp > API setup > Add phone number. It must not be on the regular WhatsApp app. Copy the <b>Phone number id</b> and the <b>WhatsApp business account id</b> shown there into the boxes above.</li>' +
      '<li><b>Create a permanent access token</b>: Business settings > Users > System users > Add (admin) > Add assets (your app and your WhatsApp account, full control) > Generate token, ticking whatsapp_business_messaging and whatsapp_business_management. Paste it above. (The temporary token on the API setup page expires in 24 hours: don’t use it.)</li>' +
      '<li><b>Create each message template</b> (WhatsApp Manager > Message templates > Create). For each one below: category <b>Utility</b>, language <b>English</b>, the exact name and body, and the example values. Meta usually answers within minutes. Copy them exactly, or choose your own names and fields in the settings.</li>' +
      '<li><b>Set up the webhook</b> using the address and verify token above, and subscribe to “messages”. Paste your <b>App secret</b> above.</li>' +
      '<li>Press <b>Check templates with Meta</b>, then <b>Send the test message</b>. When the test arrives, switch WhatsApp on in the invoicing settings, then record each parent’s consent below.</li></ol>' +
      '<p class="cm-note">Singapore’s PDPA: only message parents who agreed. Record their consent below (we keep who and when); every message ends with “Reply STOP to stop these messages”, and a STOP reply switches that parent off at once. Don’t use WhatsApp for marketing: these are account messages only.</p>';
  }
  async function onConn(e) {
    var b = e.target.closest("button"); if (!b || busy) return;
    if (b.id === "cw-copy") { var el = $("cw-hook"); el.select(); try { await navigator.clipboard.writeText(el.value); toast("Address copied"); } catch (x) { document.execCommand && document.execCommand("copy"); toast("Address copied"); } return; }
    if (b.id === "cw-ids") return saveIds(b);
    if (b.id === "cw-test") return sendTest(b);
    if (b.dataset.replace) { var box = b.closest(".cw-sec").querySelector(".cw-new"); box.hidden = false; var inp = box.querySelector("input"); if (inp) inp.focus(); return; }
    if (b.dataset.make) { var i2 = $("cw-in-" + b.dataset.make), a = new Uint8Array(16); crypto.getRandomValues(a); i2.type = "text"; i2.value = Array.prototype.map.call(a, function (x) { return ("0" + x.toString(16)).slice(-2); }).join(""); say("A verify token was made. Press Save, then paste the same value into Meta. It is shown only now.", false); return; }
    if (b.dataset.save) return saveSecret(b.dataset.save, b);
    if (b.dataset.remove) return removeSecret(b.dataset.remove, b);
  }
  async function saveIds(b) {
    busy = true; b.disabled = true;
    var r = await rpc("wa_connection_set", { p_org: orgId, p_phone_number_id: $("cw-pid").value, p_business_account_id: $("cw-wid").value });
    busy = false; b.disabled = false;
    if (r.error) return say(String(r.error.message || "").replace(/^BAD_VALUE:\s*/, "").replace(/^NOT_ALLOWED:\s*/, "") || "Couldn’t save.", true);
    toast("Saved"); await load("The two ids are saved.");
  }
  async function saveSecret(k, b) {
    var inp = $("cw-in-" + k), v = inp ? inp.value.trim() : "";
    if (v.length < 8 || /\s/.test(v)) return say("That doesn’t look like a " + SECRET_LABELS[k][0].toLowerCase() + ": paste the whole value, with no spaces.", true);
    busy = true; b.disabled = true; say("Saving it safely…", false);
    var r = await api("secret", { kind: k, value: v });
    if (inp) inp.value = "";                                             // gone from the page the moment it was sent
    busy = false; b.disabled = false;
    if (r.status === 503) return say("Saving secrets isn’t set up on this site yet (the encryption key is missing in the server settings).", true);
    if (!r.ok) return say(W.errorText(r.data && r.data.error), true);
    toast("Saved"); await load(SECRET_LABELS[k][0] + " saved" + (r.data && r.data.ends ? " (ends " + r.data.ends + ")" : "") + ". It can’t be shown again, only replaced or removed.");
  }
  async function removeSecret(k, b) {
    if (!(await TL.confirm({ title: "Remove the " + SECRET_LABELS[k][0].toLowerCase() + "?", message: "WhatsApp messages stop (they wait, held) until you save a new one.", confirmText: "Remove" }))) return;
    busy = true; b.disabled = true;
    var r = await api("secret_remove", { kind: k });
    busy = false; b.disabled = false;
    if (!r.ok) return say(W.errorText(r.data && r.data.error), true);
    await load(SECRET_LABELS[k][0] + " removed.");
  }
  async function sendTest(b) {
    var to = $("cw-to").value, m = $("cw-test-msg");
    if (!W.waNumber(to)) { m.textContent = W.errorText("bad_number"); m.className = "cm-msg err"; return; }
    busy = true; b.disabled = true; m.textContent = "Sending…"; m.className = "cm-msg";
    var r = await api("test", { to: to });
    busy = false; b.disabled = false; $("cw-to").value = "";                 // used once, never kept
    var d = r.data || {};
    m.textContent = d.words || (d.error ? W.errorText(d.error) : "Couldn’t send just now."); m.className = "cm-msg " + (d.ok ? "ok" : "err");
    testNote = { t: m.textContent, ok: !!d.ok };                        // the screen redraws after a test: keep the answer on it
    load();
  }

  // ---------------------------------------------------------------- templates
  function statusChip(s) { var tone = s === "approved" ? "ok" : (s === "rejected" || s === "paused" || s === "disabled" || s === "missing") ? "bad" : s === "pending" ? "warn" : ""; return '<span class="cm-chip ' + tone + '">' + esc(W.TEMPLATE_WORDS[s] || s) + '</span>'; }
  function drawTpl() {
    var h = '<section class="cm-sec"><h2 class="cm-h">Message templates</h2><div class="card cm-block"><p class="cm-note">WhatsApp only lets a business start a conversation with a template that Meta has approved. Create each one in your Meta account (details under “Show the wording”), then press Check. A message whose template isn’t approved yet is <b>held</b>, never sent.</p>' +
      '<div class="cm-list cw-tpls">' + tpls.map(function (t) {
        var d = W.TEMPLATES[t.kind];
        return '<div class="cw-t"><div class="cw-t-h"><span class="cm-main"><span class="cm-name">' + esc(W.KIND_TEXT[t.kind]) + (t.custom ? ' <span class="cm-tag">own wording</span>' : '') + '</span><span class="cm-sub">' + esc(t.name) + ' · ' + esc(t.language) +
          (t.detail ? ' · ' + esc(W.reasonText(t.detail)) : '') + '</span></span>' + statusChip(t.status) + '</div>' +
          '<details class="cw-guide"><summary>Show the wording to copy into Meta</summary><p class="cm-note"><b>Name:</b> ' + esc(t.name) + ' · <b>Category:</b> Utility · <b>Language:</b> ' + esc(t.language === "en" ? "English" : t.language) + '</p>' +
          '<p class="cm-note cw-body">' + esc(d.body) + '</p><p class="cm-note"><b>Blanks, in order:</b> ' + t.vars.map(function (v, i) { return "{{" + (i + 1) + "}} = " + esc(W.FIELD_HELP[v] || v); }).join("; ") + '. <b>Examples for Meta:</b> ' + d.examples.map(esc).join(" | ") + '. Sent ' + esc(d.when) + '.</p></details></div>';
      }).join("") + '</div>';
    if (isOwner() && conn && conn.connected && (conn.secrets.access_token || {}).saved) h += '<div class="cm-acts"><button type="button" class="btn btn-primary" id="cw-check">Check templates with Meta</button></div>';
    $("cw-tpl").innerHTML = h + '</div></section>';
  }
  async function checkTemplates(b) {
    if (busy) return; busy = true; b.disabled = true; say("Asking Meta…", false);
    var r = await api("templates");
    busy = false; b.disabled = false;
    if (!r.ok || !r.data || r.data.ok === false) return say(r.data && r.data.error === "no_token" ? "Save the access token first." : r.data && r.data.error === "no_connection" ? "Save the phone number id and business account id first." : "Couldn’t reach Meta just now.", true);
    var tw = W.templateCheckWords(r.data);
    await load(tw.text); if (tw.ok) toast("Templates checked");
  }

  // ---------------------------------------------------------------- consent
  function drawConsent() {
    var FILT = [["all", "All"], ["yes", "Agreed"], ["no", "Not yet"], ["bad", "Number problems"]];
    var h = '<section class="cm-sec"><h2 class="cm-h">Who has agreed to WhatsApp <span class="cm-n">' + consent.length + '</span></h2><div class="card cm-block"><p class="cm-note">Tick a parent only after they have said yes to WhatsApp messages from your centre (a form, a chat, in person). We keep who recorded it and when. A parent who replies STOP is switched off automatically. A different phone number needs a new yes.</p>' +
      '<input id="cw-q" type="search" placeholder="Find a parent or family" value="' + esc(cQuery) + '" aria-label="Find a parent or family"><div class="cm-filters" role="group" aria-label="Show">' +
      FILT.map(function (f) { return '<button type="button" class="cm-f" data-cf="' + f[0] + '" aria-pressed="' + (cFilter === f[0]) + '">' + f[1] + '</button>'; }).join("") + '</div></div>';
    if (!consent.length) h += '<div class="card cm-block"><p class="cm-note">Nobody here. Parents appear when their phone number is saved in the student’s family details.</p></div>';
    else h += '<div class="card cm-list">' + consent.map(function (c) {
      var sub = [c.to_masked, c.ok ? "agreed " + when(c.ok_at) + (c.source === "stop_reply" ? "" : c.by ? " (recorded by " + c.by + ")" : "") : c.source === "stop_reply" ? "replied STOP " + when(c.ok_at) : "not asked yet", !c.usable ? "not a usable number" : ""].filter(Boolean).join(" · ");
      return '<div class="cm-row' + (c.bad ? " held" : "") + '"><span class="cm-main"><span class="cm-name">' + esc(c.name || "Parent") + (c.family ? " · " + esc(c.family) : "") + '</span><span class="cm-sub' + (c.bad ? " warn" : "") + '">' + esc(sub) + '</span></span>' +
        (c.usable ? '<button type="button" class="btn cm-act" data-consent="' + esc(c.guardian_id) + '" data-to="' + (c.ok ? "0" : "1") + '" aria-label="' + (c.ok ? "Withdraw consent for " : "Record consent for ") + esc(c.name || "this parent") + '">' + (c.ok ? "Withdraw" : "Record consent") + '</button>' : '') + '</div>';
    }).join("") + '</div>';
    $("cw-consent").innerHTML = h + '</section>';
    var q = $("cw-q"); if (q && document.activeElement && document.activeElement.id === "cw-q") { /* keep typing */ }
  }
  async function onConsent(e) {
    var f = e.target.closest("[data-cf]"); if (f) { cFilter = f.dataset.cf; return loadConsent(); }
    var b = e.target.closest("[data-consent]"); if (!b || busy) return;
    var on = b.dataset.to === "1";
    if (on && !(await TL.confirm({ title: "Record consent?", message: "Only do this if this parent has agreed to receive WhatsApp messages from your centre. Your name and the time are kept.", confirmText: "Yes, they agreed" }))) return;
    busy = true; b.disabled = true;
    var r = await rpc("wa_set_consent", { p_org: orgId, p_guardian: b.dataset.consent, p_ok: on });
    busy = false;
    if (r.error) { b.disabled = false; return say(String(r.error.message || "").replace(/^(BAD_VALUE|NOT_ALLOWED):\s*/, "") || "Couldn’t save.", true); }
    toast(on ? "Consent recorded" : "Consent withdrawn"); await load();
  }
  async function loadConsent() {
    var r = await rpc("wa_consent_list", { p_org: orgId, p_filter: cFilter, p_q: cQuery || null, p_limit: 100 });
    if (r.error) return say("Couldn’t load the consent list.", true);
    consent = r.data || []; var had = document.activeElement && document.activeElement.id === "cw-q", pos = had ? $("cw-q").selectionStart : 0; drawConsent();
    if (had) { var q = $("cw-q"); q.focus(); try { q.setSelectionRange(pos, pos); } catch (x) {} }
  }

  // ---------------------------------------------------------------- numbers that don't work, the queue, the log
  function drawBad() {
    if (!bad.length) { $("cw-bad").innerHTML = ""; return; }
    $("cw-bad").innerHTML = '<section class="cm-sec"><h2 class="cm-h">Numbers that don’t work <span class="cm-n">' + bad.length + '</span></h2><p class="cm-note">Meta said these can’t receive WhatsApp. Nothing is sent to them until the number is corrected in the family details (that clears it by itself and needs a new yes), or you press “Fixed”.</p><div class="card cm-list">' + bad.map(function (b) {
      return '<div class="cm-row held"><span class="cm-main"><span class="cm-name">' + esc(b.family || "Family") + (b.name ? " · " + esc(b.name) : "") + '</span><span class="cm-sub warn">' + esc(b.to_masked) + (b.since ? " · " + esc(when(b.since)) : "") + '</span></span><button type="button" class="btn cm-act" data-clear="' + esc(b.guardian_id) + '">Fixed</button></div>';
    }).join("") + '</div></section>';
  }
  var QF = [["waiting", "Waiting"], ["held", "Held"], ["sent", "Sent"], ["problems", "Not sent"], ["all", "All"]];
  function inFilter(q) { return qFilter === "all" ? true : qFilter === "waiting" ? (q.status === "queued" || q.status === "sending") : qFilter === "held" ? q.status === "held" : qFilter === "sent" ? q.status === "sent" : (q.status === "failed" || q.status === "skipped" || q.status === "cancelled"); }
  function chip(s) { var tone = s === "sent" ? "ok" : s === "failed" ? "bad" : (s === "skipped" || s === "cancelled" || s === "held") ? "warn" : ""; return '<span class="cm-chip ' + tone + '">' + esc(W.STATUS_TEXT[s] || s) + '</span>'; }
  function kindLine(q) { return W.KIND_TEXT[q.kind] + (q.kind === "overdue" && q.reminder_no ? " " + q.reminder_no : "") + (q.what ? " (" + q.what + ")" : ""); }
  function drawQueue() {
    var rows = queue.filter(inFilter);
    var h = '<section class="cm-sec"><h2 class="cm-h">Messages <span class="cm-n">' + rows.length + '</span></h2><div class="cm-filters" role="group" aria-label="Show">' + QF.map(function (f) { return '<button type="button" class="cm-f" data-f="' + f[0] + '" aria-pressed="' + (qFilter === f[0]) + '">' + f[1] + '</button>'; }).join("") + '</div>';
    if (!rows.length) h += '<div class="card cm-block"><p class="cm-note">' + (qFilter === "waiting" ? "Nothing is waiting to be sent." : "Nothing here yet.") + '</p></div>';
    else h += '<div class="card cm-list">' + rows.map(function (q) {
      var sub = [q.to_masked && q.to_masked !== "***" ? q.to_masked : "", q.reason ? W.reasonText(q.reason) : "", q.automatic ? "automatic" : (q.by ? (q.status === "sent" ? "sent by " : "queued by ") + q.by : ""), when(q.requested_at)].filter(Boolean).join(" · ");
      return '<div class="cm-row' + (q.status === "held" ? " held" : "") + '"><span class="cm-main"><span class="cm-name">' + esc(kindLine(q)) + (q.invoice_number ? ' · <span class="cm-no">' + esc(q.invoice_number) + '</span>' : '') + (q.family ? " · " + esc(q.family) : "") +
        '</span><span class="cm-sub' + (q.status === "failed" ? " warn" : "") + '">' + esc(sub) + '</span></span>' + chip(q.status) + ((q.status === "queued" || q.status === "held") ? '<button type="button" class="btn cm-act" data-cancel="' + esc(q.id) + '" aria-label="Cancel this message">Cancel</button>' : '') + '</div>';
    }).join("") + '</div>';
    $("cw-queue").innerHTML = h + '</section>';
  }
  function drawLog() {
    var h = '<section class="cm-sec"><h2 class="cm-h">Send log <span class="cm-n">' + log.length + '</span></h2>';
    if (!log.length) h += '<div class="card cm-block"><p class="cm-note">Nothing has been sent yet. Every message is written here: what, when, the number (hidden but for its country code and last three digits), and what happened.</p></div>';
    else h += '<div class="card cm-list">' + log.map(function (l) {
      var tone = l.result === "sent" || l.result === "delivered" || l.result === "read" ? "ok" : (l.result === "failed" || l.result === "failed_delivery") ? "bad" : (l.result === "retry" || l.result === "skipped" || l.result === "cancelled" || l.result === "held" || l.result === "stopped") ? "warn" : "";
      var sub = [l.to_masked && l.to_masked !== "***" ? l.to_masked : "", l.detail ? W.reasonText(l.detail) : "", l.result === "test_sent" ? (l.message_id ? "test message " + l.message_id : "test message") : "", l.attempt > 1 ? "try " + l.attempt : "", l.automatic ? "automatic" : (l.by || ""), when(l.at)].filter(Boolean).join(" · ");
      return '<div class="cm-row cm-static"><span class="cm-main"><span class="cm-name">' + esc(W.KIND_TEXT[String(l.template || l.kind).split(":")[0]] || l.kind) + (String(l.template || "").indexOf(":custom") > -1 ? ' <span class="cm-tag">own template</span>' : '') +
        (l.invoice_number ? ' · <span class="cm-no">' + esc(l.invoice_number) + '</span>' : '') + '</span><span class="cm-sub">' + esc(sub) + '</span></span><span class="cm-chip ' + tone + '">' + esc(W.RESULT_TEXT[l.result] || l.result) + '</span></div>';
    }).join("") + '</div>';
    $("cw-log").innerHTML = h + '<p class="cm-foot">Messages are WhatsApp templates sent from your own number. The log keeps only the country code and the last three digits of each number.</p></section>';
  }

  // ---------------------------------------------------------------- loading
  async function load(msg) {
    var mine = ++seq;
    var all = await Promise.all([rpc("wa_status", { p_org: orgId }), rpc("wa_connection_get", { p_org: orgId }), rpc("wa_templates_list", { p_org: orgId }), rpc("wa_queue_list", { p_org: orgId, p_limit: 120 }),
      rpc("wa_log_list", { p_org: orgId, p_limit: 60 }), rpc("wa_bad_list", { p_org: orgId }), rpc("wa_consent_list", { p_org: orgId, p_filter: cFilter, p_q: cQuery || null, p_limit: 100 })]);
    if (mine !== seq) return;
    if (all[0].error) return fail(all[0].error);
    st = all[0].data; conn = all[1].data; tpls = all[2].data || []; queue = all[3].data || []; log = all[4].data || []; bad = all[5].data || []; consent = all[6].data || [];
    if (!st || typeof st !== "object") { $("cm-wa").innerHTML = '<div class="card cm-block"><h2 class="cm-h2">Couldn’t load WhatsApp</h2><p class="cm-note">Refresh the page and try again.</p></div>'; return; }
    drawSummary(); drawConn(); drawTpl(); drawConsent(); drawBad(); drawQueue(); drawLog();
    if (msg) say(msg, false);
  }
  function fail(err) {
    var m = (err && err.message) || "";
    if (err && (err.code === "42883" || err.code === "PGRST202" || /could not find the function|does not exist/i.test(m))) { $("cm-wa").innerHTML = '<div class="card cm-block"><h2 class="cm-h2">Not switched on yet</h2><p class="cm-note">WhatsApp needs <b>db/migration_whatsapp.sql</b> to be run on this database first.</p></div>'; return; }
    if (/NOT_FOUND/.test(m)) { $("cm-wa").innerHTML = '<div class="card cm-block"><h2 class="cm-h2">Centre not available</h2><p class="cm-note">This centre doesn’t exist, or you aren’t an owner or staff member there.</p></div>'; return; }
    if (/NOT_ALLOWED/.test(m)) { $("cm-wa").innerHTML = '<div class="card cm-block"><h2 class="cm-h2">WhatsApp isn’t switched on for your account</h2><p class="cm-note">Ask the centre owner to give you the “Issue invoices”, “Record payments” or “Manage students” permission.</p></div>'; return; }
    say("Couldn’t load WhatsApp just now. Try again.", true);
  }
  function show() {
    UI = window.CentreMoneyUI; orgId = UI.orgId();
    if (!built) frame();
    if (!orgId || orgId === "null" || orgId === "undefined") {
      $("cw-sum").innerHTML = '<div class="cm-sum-s">Loading your centre…</div>';
      if (waits++ < 40) setTimeout(show, 250); else $("cw-sum").innerHTML = '<div class="cm-sum-t">Couldn’t load your centre</div><p class="cm-note">Refresh the page and try again.</p>';
      return;
    }
    waits = 0;
    load().then(function () { if (st && st.enabled && st.queued > 0 && st.remaining_today > 0 && !st.quiet_now) sendNow(true); });
  }

  // ---------------------------------------------------------------- the buttons
  async function sendNow(quiet) {
    var r = await api("send");
    if (r.status === 503) { if (!quiet) say("Sending isn’t set up on this site yet. Your messages are safe in the queue.", true); return null; }
    if (!r.ok) { if (!quiet) say("Couldn’t send just now. The messages are still queued and will go in the next run.", true); return null; }
    if (!quiet) say(W.sentLine(r.data), false);
    if (quiet && r.data && (r.data.sent || r.data.test)) load();
    return r.data;
  }
  async function pressNow() {
    if (busy) return; busy = true; var b = $("cw-now"); if (b) b.disabled = true;
    var r = await sendNow(false); busy = false; await load(r ? W.sentLine(r) : null);
  }
  async function queueAll() {
    if (busy) return;
    if (!(await TL.confirm({ title: "Queue all unsent invoices?", message: "Every issued invoice from the last 45 days that hasn’t been sent on WhatsApp yet goes to its family’s billing contact, if they have agreed to WhatsApp. A long list is sent over several days.", confirmText: "Queue them" }))) return;
    busy = true; var b = $("cw-all"); if (b) b.disabled = true;
    var r = await rpc("wa_enqueue_unsent", { p_org: orgId, p_period: null });
    busy = false;
    if (r.error) { if (b) b.disabled = false; return say(String(r.error.message || "").replace(/^(BAD_VALUE|NOT_ALLOWED):\s*/, "") || "Couldn’t queue them.", true); }
    var d = r.data || {};
    await load(d.queued ? W.plural(d.queued, "message") + " queued." + (d.skipped ? " " + W.plural(d.skipped, "invoice") + " couldn’t be queued (often: the parent hasn’t agreed to WhatsApp yet)." : "") : "Nothing was queued" + (d.skipped ? ": " + W.plural(d.skipped, "invoice") + " couldn’t be (often: the parent hasn’t agreed to WhatsApp yet)." : "."));
    if (d.queued) sendNow(true);
  }
  async function cancelOne(id, b) {
    if (!(await TL.confirm({ title: "Cancel this message?", message: "It won’t be sent.", confirmText: "Cancel it" }))) return;
    b.disabled = true; var r = await rpc("wa_queue_cancel", { p_org: orgId, p_ids: [id] });
    if (r.error) { b.disabled = false; return say("Couldn’t cancel it.", true); }
    await load("Cancelled.");
  }
  async function clearBad(id, b) { b.disabled = true; var r = await rpc("wa_clear_bad", { p_org: orgId, p_guardian: id }); if (r.error) { b.disabled = false; return say("Couldn’t clear it.", true); } await load("Marked as fixed."); }

  window.CentreWhatsApp = { show: show, refresh: function () { return built ? load() : null; } };
})();
