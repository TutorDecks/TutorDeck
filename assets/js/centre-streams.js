// Centre screens: the optional Stream field (chips + a box for your own) on the weekly-slot form and the past-lesson form.
// Which chips a centre offers is the centre's own setting (classes.stream_mode / own_streams, read as of today through org_settings_on, which every
// member of the centre may call). The words, cleaning and labels come from assets/js/centre-streams-core.js, which reuses the solo helper.
(function () {
  "use strict";
  var CS = window.CentreStreams;
  var esc = function (s) { return String(s == null ? "" : s).replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;").replace(/"/g, "&quot;"); };
  var cache = {}, TTL = 60 * 1000;

  // → Promise<{mode, list}>. A failed read falls back to the standard list (the database still enforces "off").
  function load(orgId) {
    var hit = cache[orgId];
    if (hit && Date.now() - hit.at < TTL) return Promise.resolve(hit.offer);
    var day = window.TL && TL.todayISO ? TL.todayISO() : new Date().toISOString().slice(0, 10);
    return Promise.resolve(window.sb.rpc("org_settings_on", { p_org: orgId, p_day: day })).then(function (r) {
      var offer = CS.offer(r && !r.error ? r.data : null);
      cache[orgId] = { at: Date.now(), offer: offer };
      return offer;
    }, function () { return CS.offer(null); });
  }

  // The field's markup (hidden until fill() knows the centre allows streams). prefix = "sf" or "pf".
  function fieldHtml(prefix) {
    return '<div class="field cs-field" id="' + prefix + '-stream-f" hidden><label for="' + prefix + '-stream">Stream <span class="opt">Optional</span></label>' +
      '<div class="cs-chips" id="' + prefix + '-stream-chips" role="group" aria-label="Stream"></div>' +
      '<input id="' + prefix + '-stream" class="cs-input" type="text" maxlength="20" autocomplete="off" placeholder="or type your own" data-cs-prefix="' + prefix + '">' +
      '<div class="sl-err" id="' + prefix + '-e-stream" role="alert" hidden></div></div>';
  }
  function chips(prefix) { return document.getElementById(prefix + "-stream-chips"); }
  function box(prefix) { return document.getElementById(prefix + "-stream"); }
  function mark(prefix) {
    var b = box(prefix), c = chips(prefix); if (!b || !c) return;
    var v = CS.streamArg(b.value);
    Array.prototype.forEach.call(c.querySelectorAll("button"), function (x) { x.setAttribute("aria-pressed", String(!!v && x.getAttribute("data-cs").toLowerCase() === v.toLowerCase())); });
  }
  // offer = {mode, list}; value = the stream already on the slot / lesson ("" for none). Shows the field unless the centre has streams off.
  function fill(prefix, offer, value) {
    var wrap = document.getElementById(prefix + "-stream-f"), b = box(prefix), c = chips(prefix);
    if (!wrap || !b || !c) return false;
    if (offer.mode === "off") { wrap.hidden = true; b.value = ""; return false; }
    var list = offer.list.slice();
    if (value && list.map(function (x) { return x.toLowerCase(); }).indexOf(String(value).toLowerCase()) < 0) list.push(value);   // a value that is not on the list stays visible
    c.innerHTML = list.map(function (x) { return '<button type="button" data-cs="' + esc(x) + '" data-cs-prefix="' + prefix + '" aria-pressed="false">' + esc(x) + '</button>'; }).join("");
    b.value = value || ""; wrap.hidden = false; mark(prefix);
    return true;
  }
  // → { shown, value } (value "" = none). A hidden field never sends a stream, so the database keeps what the row has.
  function read(prefix) {
    var wrap = document.getElementById(prefix + "-stream-f"), b = box(prefix);
    return { shown: !!(wrap && !wrap.hidden && b), value: b ? String(b.value || "") : "" };
  }
  function showError(prefix, msg) { var e = document.getElementById(prefix + "-e-stream"); if (e) { e.hidden = !msg; e.textContent = msg || ""; } }

  document.addEventListener("click", function (e) {
    var t = e.target.closest ? e.target.closest("button[data-cs]") : null; if (!t) return;
    var prefix = t.getAttribute("data-cs-prefix"), b = box(prefix); if (!b) return;
    var same = CS.streamArg(b.value) && CS.streamArg(b.value).toLowerCase() === t.getAttribute("data-cs").toLowerCase();
    b.value = same ? "" : t.getAttribute("data-cs");
    mark(prefix); showError(prefix, "");
    b.dispatchEvent(new Event("input", { bubbles: true }));
  });
  document.addEventListener("input", function (e) {
    var t = e.target; if (t && t.classList && t.classList.contains("cs-input")) { mark(t.getAttribute("data-cs-prefix")); showError(t.getAttribute("data-cs-prefix"), ""); }
  });

  window.CentreStreamsUI = { load: load, fieldHtml: fieldHtml, fill: fill, read: read, showError: showError };
})();
