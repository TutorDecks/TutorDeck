// Centre Money > Online pay (PAY1): connect the centre's OWN HitPay account so a family can pay an invoice online (PayNow QR or card), and watch what happened to each payment link.
// Staff-facing; the database decides who sees it (pay_connection_get starts with the gate: owner and staff who issue invoices / record payments; only the OWNER may change anything).
// Every read goes through database functions (pay_connection_get / pay_requests_list / pay_request_resolve); this page never touches a table.
// SECRETS ARE WRITE-ONLY: the HitPay API key and the webhook salt are typed here, go straight to our server (POST /api/hitpay?h=secret), are encrypted there and are never sent back: the
// screen only ever learns "saved, ends ...1234". The page keeps no copy once it is sent. TutorDeck never holds the centre's money: HitPay pays the centre, and HitPay's fee is the centre's.
// Wording and rules live in assets/js/hitpay-core.js and db/migration_pay1_hitpay.sql. Shares the tabs, the message line and the side sheet with assets/js/centre-money.js (window.CentreMoneyUI).
(function () {
  "use strict";
  var $ = function (id) { return document.getElementById(id); };
  var H = window.HitPayCore, UI = null, esc = function (s) { return String(s == null ? "" : s).replace(/[&<>"']/g, function (c) { return { "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]; }); };
  var orgId = null, conn = null, list = null, built = false, busy = false, seq = 0, waits = 0, note = null;

  function rpc(name, args) { return window.sb.rpc(name, args); }
  function toast(t) { try { TL.toast(t, "ok"); } catch (e) {} }
  function say(t, bad) { if (UI) UI.say(t, !!bad); }
  function isProduction() { var c = window.TLENG_CONFIG; return !!(c && c.ENV && c.ENV !== "dev"); }
  function allowedEnvs() { return H.ENVIRONMENTS.filter(function (e) { return H.environmentAllowed(isProduction(), e); }); }
  function isOwner() { return !!(conn && conn.can_edit); }
  function when(iso) { if (!iso) return ""; try { return new Date(iso).toLocaleString("en-SG", { timeZone: "Asia/Singapore", day: "numeric", month: "short", hour: "numeric", minute: "2-digit", hour12: false }); } catch (e) { return String(iso).slice(0, 16).replace("T", " "); } }
  function money(c) { return window.Money ? window.Money.format(c) : "S$" + (c / 100).toFixed(2); }
  async function api(action, body) {
    var s = await window.sb.auth.getSession(), jwt = s && s.data && s.data.session && s.data.session.access_token;
    if (!jwt) return { ok: false, status: 401, data: null };
    try {
      var r = await fetch("/api/hitpay?h=" + action, { method: "POST", headers: { "Content-Type": "application/json", Authorization: "Bearer " + jwt }, body: JSON.stringify(Object.assign({ org_id: orgId }, body || {})) });
      var d = null; try { d = await r.json(); } catch (e) {}
      return { ok: r.ok, status: r.status, data: d };
    } catch (e) { return { ok: false, status: 0, data: null }; }
  }

  // ---------------------------------------------------------------- the frame
  function frame() {
    $("cm-online").innerHTML = '<div class="card cm-sum" id="co-sum"><div class="cm-sum-s">Loading…</div></div><div id="co-compare"></div><div id="co-conn"></div><div id="co-list"></div>';
    $("co-conn").addEventListener("click", onConn);
    $("co-list").addEventListener("click", function (e) { var b = e.target.closest("[data-resolve]"); if (b) resolve(b.dataset.resolve, b); });
    $("co-conn").addEventListener("change", function (e) { if (e.target.name === "co-env") setEnv(e.target.value); });
    built = true;
  }

  // ---------------------------------------------------------------- the summary
  function drawSummary() {
    var c = conn, ok = c.connected && c.enabled_in_settings && c.fees === "absorb" && (c.paynow || c.cards), h = '<div class="cm-sum-t">Online pay (HitPay)</div>';
    h += '<div class="cm-sum-s">' + (ok ? "Families can pay online" : c.connected ? "Connected, but not switched on" : "Not connected") + '</div>';
    h += '<p class="cm-note">A family opens the invoice link you sent them and presses <b>Pay online</b> to pay by PayNow QR or card at HitPay. The payment is recorded on the invoice by itself. The money goes from the family to <b>your own HitPay account</b> and then to your bank: TutorDeck never holds it. HitPay’s own charge for each payment is billed to you by HitPay.</p>';
    if (c.environment && c.environment !== "live") h += '<p class="cm-note warn">Test mode (' + esc(H.ENV_LABEL[c.environment]) + '): payments made here are not real and are recorded only on this test site.</p>';
    if (c.connected && !c.enabled_in_settings) h += '<p class="cm-note warn">It is not switched on yet: in <a href="' + esc("org?id=" + encodeURIComponent(orgId) + "#payments") + '">Settings > How parents pay</a> tick <b>HitPay</b> among the ways to pay, then choose PayNow and/or cards.</p>';
    if (c.connected && c.enabled_in_settings && c.fees !== "absorb") h += '<p class="cm-note warn">Your settings pass HitPay’s fees on to families, which isn’t built yet, so Pay online stays off. Set “Gateway fees” to “Absorbed by the centre” in <a href="' + esc("org?id=" + encodeURIComponent(orgId) + "#payments") + '">Settings > How parents pay</a>.</p>';
    if (c.connected && c.enabled_in_settings && !c.paynow && !c.cards) h += '<p class="cm-note warn">Neither PayNow nor cards is ticked in <a href="' + esc("org?id=" + encodeURIComponent(orgId) + "#payments") + '">Settings > How parents pay</a>, so there is nothing to offer yet.</p>';
    var k = c.counts || {};
    h += '<p class="cm-note">Waiting for a family: <b>' + (k.pending || 0) + '</b> · Paid online: <b>' + (k.completed || 0) + '</b> · Need a person: <b>' + (k.needs_attention || 0) + '</b></p>';
    $("co-sum").innerHTML = h;
  }

  // ---------------------------------------------------------------- which way should parents pay? (plain and honest; no fee figures, HitPay's own price list is linked)
  function drawCompare() {
    var K = H.COMPARE, li = function (a, cls) { return a.map(function (x) { return '<li class="' + cls + '">' + esc(x) + '</li>'; }).join(""); };
    var col = function (o) { return '<div class="co-way"><b>' + esc(o.head) + '</b><ul class="co-ul">' + li(o.good, "yes") + li(o.bad, "no") + '</ul></div>'; };
    $("co-compare").innerHTML = '<section class="cm-sec"><h2 class="cm-h">' + esc(K.title) + '</h2><div class="card cm-block"><div class="co-ways">' + col(K.a) + col(K.b) + '</div>' +
      '<p class="cm-note">' + esc(K.fee) + ' ' + esc(K.both) + ' ' + esc(K.price) + ' <a href="' + esc(H.PRICING_URL) + '" target="_blank" rel="noopener noreferrer">HitPay pricing</a></p></div></section>';
  }

  // ---------------------------------------------------------------- connect your own account
  function secretRow(k) {
    var info = ((conn && conn.secrets) || {})[k] || { saved: false }, lab = H.SECRETS[k], owner = isOwner();
    var h = '<div class="cw-sec" data-k="' + k + '"><div class="cw-sec-t"><b>' + esc(lab[0]) + '</b> ' +
      (info.saved ? '<span class="cm-chip ok">Saved' + (info.ends ? ", ends " + esc(info.ends) : "") + '</span>' : '<span class="cm-chip warn">Not saved</span>') + '</div><p class="cm-note">Find it in ' + esc(lab[1]) + '.</p>';
    if (owner) {
      if (info.saved) h += '<div class="cm-acts"><button type="button" class="btn" data-replace="' + k + '">Replace</button><button type="button" class="btn quiet" data-remove="' + k + '">Remove</button></div>';
      h += '<div class="cw-new" ' + (info.saved ? 'hidden' : '') + '><label class="st-lab" for="co-in-' + k + '">' + (info.saved ? "New value" : "Paste it here") + '</label>' +
        '<input id="co-in-' + k + '" type="password" autocomplete="off" autocapitalize="off" spellcheck="false" inputmode="text" class="cw-in" placeholder="Pasted here once, then hidden for good">' +
        '<div class="cm-acts"><button type="button" class="btn btn-primary" data-save="' + k + '">Save</button></div></div>';
    }
    return h + '</div>';
  }
  function drawConn() {
    var owner = isOwner(), c = conn, hook = c.hook_key ? H.webhookUrl(location.origin, c.hook_key) : "";
    var h = '<section class="cm-sec"><h2 class="cm-h">Your HitPay account</h2><div class="card cm-block">';
    h += '<p class="cm-note">Payments go through <b>your own</b> HitPay account (hitpayapp.com). Your API key and webhook salt are encrypted and can never be read back, by you or by us.</p>';
    if (!owner) { h += '<p class="cm-note">' + (c.connected ? "HitPay is connected. " : "HitPay is not connected yet. ") + 'Only the centre owner can see or change the HitPay connection.</p>'; }
    else {
      h += '<ol class="co-check">' + H.checklist(c).map(function (x) { return '<li class="' + (x.done ? "done" : "") + '"><span aria-hidden="true">' + (x.done ? "✓" : "○") + '</span> ' + esc(x.text) + (x.done ? ' <span class="sr-only">(done)</span>' : '') + '</li>'; }).join("") + '</ol>';
      var envs = allowedEnvs();
      h += '<div class="cw-sec"><div class="cw-sec-t"><b>Environment</b></div><p class="cm-note">' + (isProduction() ? "This is the live site: use your real HitPay account." : "This is a test site: use HitPay’s sandbox (a free test account) or the built-in test provider. Real accounts only work on the live site.") + '</p>' +
        '<div class="co-envs" role="radiogroup" aria-label="Environment">' + envs.map(function (e) { return '<label class="co-env"><input type="radio" name="co-env" value="' + e + '"' + (c.environment === e ? " checked" : "") + '> ' + esc(H.ENV_LABEL[e]) + '</label>'; }).join("") + '</div></div>';
      if (c.configured) {
        h += secretRow("api_key") + secretRow("webhook_salt");
        if (hook) {
          h += '<div class="cw-sec"><div class="cw-sec-t"><b>Webhook address for HitPay</b> ' + (c.secrets && c.secrets.webhook_salt && c.secrets.webhook_salt.saved ? '<span class="cm-chip ok">Ready</span>' : '<span class="cm-chip warn">Needs the webhook salt</span>') + '</div>' +
            '<p class="cm-note">In HitPay: Developers > Webhooks > New. Name it “TutorDeck”, paste this address, tick the event <b>payment_request.completed</b>, save, then copy the webhook’s <b>salt</b> into the box above. This is how HitPay tells us a family has paid.</p>' +
            '<input type="text" readonly class="cw-in" id="co-hook" value="' + esc(hook) + '" aria-label="Webhook address"><div class="cm-acts"><button type="button" class="btn" id="co-copy">Copy the address</button></div></div>';
        }
        h += '<div class="cw-sec"><div class="cw-sec-t"><b>Check the connection</b>' + (c.last_check_at ? ' <span class="cm-chip ' + (c.last_check_result === "ok" ? "ok" : "warn") + '">' + (c.last_check_result === "ok" ? "OK" : "Not OK") + ", " + esc(when(c.last_check_at)) + '</span>' : '') + '</div>' +
          '<p class="cm-note">Asks HitPay whether it accepts your key. Nothing is charged.</p><div class="cm-acts"><button type="button" class="btn" id="co-check"' + (c.connected ? "" : " disabled") + '>Check the connection</button>' +
          '<button type="button" class="btn quiet" id="co-off">Disconnect HitPay</button></div><div class="cm-msg' + (note ? (note.ok ? " ok" : " err") : "") + '" id="co-check-msg" role="status" aria-live="polite">' + esc(note ? note.t : "") + '</div></div>';
      }
      h += '<details class="cw-guide"><summary>How do I connect? (step by step)</summary>' + guideHtml() + '</details>';
    }
    $("co-conn").innerHTML = h + '</div></section>';
  }
  function guideHtml() {
    return '<ol class="cw-steps">' +
      '<li><b>Open a HitPay account</b> for your centre at hitpayapp.com (Singapore business; they verify it before real payments work). To try things first, make a free <b>sandbox</b> account at dashboard.sandbox.hit-pay.com.</li>' +
      '<li>In HitPay, switch on the payment methods you want under <b>Settings > Payment methods</b> (PayNow, cards).</li>' +
      '<li>Under <b>Developers > API Keys</b>, copy your <b>API key</b>. Pick the environment above, then paste the key into its box and press Save.</li>' +
      '<li>Under <b>Developers > Webhooks > New</b> paste the address shown above, tick <b>payment_request.completed</b>, save, then copy the webhook’s <b>salt</b> into the box above.</li>' +
      '<li>Press <b>Check the connection</b>. Then in Settings > How parents pay tick <b>HitPay</b>, choose PayNow and/or cards, and keep “Gateway fees” on “Absorbed by the centre”.</li>' +
      '<li>Make a small test: open an invoice link as a family and press Pay online. Refunds, if you ever need one, are made in your HitPay dashboard (and recorded here as a reversal by hand).</li></ol>' +
      '<p class="cm-note">HitPay charges <b>you</b> its fee on every payment (PayNow and cards are priced differently: see HitPay’s own price list). Parents are charged the invoice amount only. Online payment pays a whole invoice at a time: a family can’t pay part of one here.</p>';
  }
  async function onConn(e) {
    var b = e.target.closest("button"); if (!b || busy) return;
    if (b.id === "co-copy") { var el = $("co-hook"); el.select(); try { await navigator.clipboard.writeText(el.value); } catch (x) { document.execCommand && document.execCommand("copy"); } toast("Address copied"); return; }
    if (b.id === "co-check") return check(b);
    if (b.id === "co-off") return disconnect(b);
    if (b.dataset.replace) { var box = b.closest(".cw-sec").querySelector(".cw-new"); box.hidden = false; var inp = box.querySelector("input"); if (inp) inp.focus(); return; }
    if (b.dataset.save) return saveSecret(b.dataset.save, b);
    if (b.dataset.remove) return removeSecret(b.dataset.remove, b);
  }
  async function setEnv(v) {
    if (busy) return; busy = true;
    var r = await api("environment", { environment: v });
    busy = false;
    if (!r.ok) { await load(); return say(H.errorText(r.data && r.data.error), true); }
    toast("Saved"); await load("Environment saved. Now save your HitPay key and webhook salt for it.");
  }
  async function saveSecret(k, b) {
    var inp = $("co-in-" + k), v = inp ? inp.value.trim() : "";
    if (!H.secretLooksRight(v)) return say("That doesn’t look like a " + H.SECRETS[k][0].toLowerCase() + ": paste the whole value, with no spaces.", true);
    busy = true; b.disabled = true; say("Saving it safely…", false);
    var r = await api("secret", { kind: k, value: v });
    if (inp) inp.value = "";                                             // gone from the page the moment it was sent
    busy = false; b.disabled = false;
    if (r.status === 503) return say(H.errorText("not_configured"), true);
    if (!r.ok) return say(H.errorText(r.data && r.data.error), true);
    toast("Saved"); await load(H.SECRETS[k][0] + " saved" + (r.data && r.data.ends ? " (ends " + r.data.ends + ")" : "") + ". It can’t be shown again, only replaced or removed.");
  }
  async function removeSecret(k, b) {
    if (!(await TL.confirm({ title: "Remove the " + H.SECRETS[k][0].toLowerCase() + "?", message: "Online payment stops until you save a new one. Payment links already open will be closed.", confirmText: "Remove" }))) return;
    busy = true; b.disabled = true;
    var r = await api("secret_remove", { kind: k });
    busy = false; b.disabled = false;
    if (!r.ok) return say(H.errorText(r.data && r.data.error), true);
    await load(H.SECRETS[k][0] + " removed.");
  }
  async function check(b) {
    busy = true; b.disabled = true; say("Asking HitPay…", false);
    var r = await api("check");
    busy = false;
    note = r.ok && r.data ? { ok: !!r.data.ok, t: r.data.words || "" } : { ok: false, t: H.errorText(r.data && r.data.error) };
    await load(null);
  }
  async function disconnect(b) {
    if (!(await TL.confirm({ title: "Disconnect HitPay?", message: "Your key and salt are deleted here, open payment links are closed and families stop seeing Pay online. Payments already received stay recorded. Your HitPay account itself is untouched.", confirmText: "Disconnect" }))) return;
    busy = true; b.disabled = true;
    var r = await api("disconnect");
    busy = false;
    if (!r.ok) { b.disabled = false; return say(H.errorText(r.data && r.data.error), true); }
    note = null; await load("HitPay is disconnected.");
  }

  // ---------------------------------------------------------------- what happened to each link
  function drawList() {
    var rows = (list && list.rows) || [], ev = (list && list.events) || [];
    var h = '<section class="cm-sec"><h2 class="cm-h">Payment links</h2><div class="card cm-block">';
    if (!rows.length) h += '<p class="cm-note">No payment link has been made yet. When a family presses Pay online, it appears here.</p>';
    rows.forEach(function (r) {
      var s = H.statusWord(r.status), attn = r.status === "needs_attention" && !r.resolved_at;
      h += '<div class="co-row"><div class="co-main"><b>' + esc(r.number || "") + '</b> · ' + esc(r.family || "") + '<div class="cm-note">' + esc(money(r.amount_cents)) + ' · ' + esc(when(r.created_at)) + (r.by_family ? " · started by the family" : " · started by staff") + (r.environment !== "live" ? " · test" : "") + '</div>' +
        (r.attention ? '<div class="cm-note warn">' + esc(r.attention) + '</div>' : '') + (r.resolved_note ? '<div class="cm-note">Dealt with: ' + esc(r.resolved_note) + '</div>' : '') + '</div>' +
        '<div class="co-side"><span class="cm-chip ' + esc(s[1] || "") + '">' + esc(r.resolved_at ? "Dealt with" : s[0]) + '</span>' + (attn ? '<button type="button" class="btn" data-resolve="' + esc(r.id) + '">Mark as dealt with</button>' : '') + '</div></div>';
    });
    h += '</div></section>';
    if (ev.length) h += '<details class="cw-guide"><summary>Recent events (' + ev.length + ')</summary><ul class="co-ev">' + ev.map(function (e) { return '<li><b>' + esc(e.kind.replace(/_/g, " ")) + '</b> ' + esc(e.detail || "") + ' <span class="cm-note">' + esc(when(e.at)) + '</span></li>'; }).join("") + '</ul></details>';
    $("co-list").innerHTML = h;
  }
  async function resolve(id, b) {
    var t = await TL.prompt({ required: "Say how it was dealt with.", title: "Mark it as dealt with?", message: "Say how it was dealt with (for example: checked in HitPay, matched by hand). It is kept in the record.", placeholder: "How it was dealt with", confirmText: "Mark as dealt with" });
    if (!t || !String(t).trim()) return;
    b.disabled = true; var r = await rpc("pay_request_resolve", { p_org: orgId, p_request: id, p_note: t.trim() });
    if (r.error) { b.disabled = false; return say(String(r.error.message || "").replace(/^(BAD_VALUE|NOT_ALLOWED|NOT_FOUND):\s*/, "") || "Couldn’t save that.", true); }
    await load("Marked as dealt with.");
  }

  // ---------------------------------------------------------------- loading
  async function load(msg) {
    var mine = ++seq;
    var all = await Promise.all([rpc("pay_connection_get", { p_org: orgId }), rpc("pay_requests_list", { p_org: orgId, p_limit: 60, p_only_attention: false })]);
    if (mine !== seq) return;
    if (all[0].error) return fail(all[0].error);
    conn = all[0].data; list = all[1].data || { rows: [], events: [] };
    if (!conn || typeof conn !== "object") { $("cm-online").innerHTML = '<div class="card cm-block"><h2 class="cm-h2">Couldn’t load Online pay</h2><p class="cm-note">Refresh the page and try again.</p></div>'; return; }
    drawSummary(); drawCompare(); drawConn(); drawList();
    if (msg) say(msg, false);
  }
  function fail(err) {
    var m = (err && err.message) || "";
    if (err && (err.code === "42883" || err.code === "PGRST202" || /could not find the function|does not exist/i.test(m))) { $("cm-online").innerHTML = '<div class="card cm-block"><h2 class="cm-h2">Not switched on yet</h2><p class="cm-note">Online pay needs <b>db/migration_pay1_hitpay.sql</b> on this database. Ask whoever looks after TutorDeck to apply it.</p></div>'; return; }
    if (/NOT_FOUND/.test(m)) { $("cm-online").innerHTML = '<div class="card cm-block"><h2 class="cm-h2">Centre not available</h2><p class="cm-note">This centre doesn’t exist, or you aren’t an owner or staff member there.</p></div>'; return; }
    if (/NOT_ALLOWED/.test(m)) { $("cm-online").innerHTML = '<div class="card cm-block"><h2 class="cm-h2">Online pay isn’t switched on for your account</h2><p class="cm-note">Ask the centre owner to give you the “Issue invoices” or “Record payments” permission.</p></div>'; return; }
    say("Couldn’t load Online pay just now. Try again.", true);
  }
  function show() {
    UI = window.CentreMoneyUI; orgId = UI.orgId();
    if (!built) frame();
    if (!orgId || orgId === "null" || orgId === "undefined") {
      $("co-sum").innerHTML = '<div class="cm-sum-s">Loading your centre…</div>';
      if (waits++ < 40) setTimeout(show, 250); else $("co-sum").innerHTML = '<div class="cm-sum-t">Couldn’t load your centre</div><p class="cm-note">Refresh the page and try again.</p>';
      return;
    }
    waits = 0; load();
    return true;
  }
  window.CentreOnline = { show: show, refresh: function () { return built ? load() : null; } };
})();
