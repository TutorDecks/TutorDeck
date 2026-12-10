// =====================================================================
// TL core — auth guard + app shell + shared helpers
// Every protected page calls:  TL.requireAuth("dashboard", initFn)
// =====================================================================
window.TL = (function () {
  var OWNER_ID = "ad4e2f4f-90c9-4fd9-8d51-e85b0e0bebb4";  // only this account sees Materials
  var isOwner = false;
  // Navigation is grouped by job. Each group is one tab (bottom bar on phones, sidebar on
  // desktop); its pages show as sub-tabs under the page title.
  var MN = window.Menus;   // menus + icons of every login live in assets/js/menus.js (pure, unit-tested: no two destinations of one menu share an icon)
  var ICONS = MN.ICONS, GROUPS = MN.GROUPS;
  function icon(name, size) {
    var z = size || 20;
    return '<svg class="i" width="' + z + '" height="' + z + '" viewBox="0 0 24 24" fill="none" stroke="currentColor" ' +
           'stroke-width="1.9" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">' + (ICONS[name] || "") + '</svg>';
  }
  function payOn() { try { var o = JSON.parse(store.get("payview") || "null"); return !!(o && o.v === "on" && o.at > Date.now() - 12 * 3600e3); } catch (e) { return false; } }
  function setPayView(on) { try { store.set("payview", JSON.stringify({ v: on ? "on" : "off", at: Date.now() })); } catch (e) {} }
  // Ask the database which of my centres show me my pay (tutor_my_pay_modes). Only for logins that teach at a centre; any doubt = no menu entry.
  async function detectPay(force) {
    var mode = roleMode(), centreTutor = false;
    try { var o = org(); centreTutor = !!(o && o.kind === "centre" && o.role === "tutor"); } catch (e) {}
    if (mode !== "tutor-only" && mode !== "both" && !centreTutor) return false;
    try {
      if (!force) { var c = JSON.parse(store.get("payview") || "null"); if (c && c.at > Date.now() - 12 * 3600e3) return c.v === "on"; }
      var r = await window.sb.rpc("tutor_my_pay_modes");
      if (r.error) return false;                                      // not installed here yet, or not a centre tutor: no entry, nothing breaks
      var on = (r.data || []).some(function (x) { return x.pay_view === "monthly_total" || x.pay_view === "per_lesson_and_total"; });
      setPayView(on); return on;
    } catch (e) { return false; }
  }
  // Secondary destinations: sidebar footer on desktop, "More" sheet on phones.
  var EXTRA = [
    { id: "materials", label: "Materials", href: "https://mugcornersg.com", ic: "materials", ext: true, hint: "Materials on MugCorner (opens in a new tab)" },
    { id: "settings",  label: "Settings",  href: "settings",  ic: "settings" }
  ];
  // A menu entry whose screen isn't built yet (T3 centre tabs): a visible "soon" pill, and the same words for screen readers. The link still goes
  // to a real page that says "Coming next", never a dead end.
  function soonTag(g) { return g && g.soon ? '<em class="soon-pill" aria-hidden="true">soon</em><span class="sr-only"> (coming next)</span>' : ""; }
  // External destinations (e.g. Materials → MugCorner) open in a new tab.
  function extAttr(n) { return n.ext ? ' target="_blank" rel="noopener"' : ""; }
  function groupOf(active, list) {
    list = list || GROUPS;
    for (var i = 0; i < list.length; i++) {
      var g = list[i];
      if ((g.also || []).indexOf(active) > -1) return g;
      for (var j = 0; j < g.pages.length; j++) if (g.pages[j].id === active) return g;
    }
    return null;
  }

  // TutorDeck product mark (same art as assets/img/logo.svg), inline so it never flashes.
  var LOGO = '<svg class="td-logo" viewBox="0 0 32 32" width="32" height="32" aria-hidden="true">' +
    '<rect width="32" height="32" rx="8" fill="#0F766E"/>' +
    '<rect x="10.5" y="6.5" width="14" height="17.5" rx="2.6" fill="#fff" fill-opacity=".42" transform="rotate(9 17.5 15)"/>' +
    '<rect x="8" y="8.5" width="14" height="17.5" rx="2.6" fill="#fff"/>' +
    '<rect x="10.6" y="12.2" width="8.8" height="1.9" rx=".95" fill="#0F766E"/>' +
    '<rect x="10.6" y="16" width="6.2" height="1.9" rx=".95" fill="#0F766E" fill-opacity=".55"/></svg>';
  var DEFAULT_BRAND = "TutorDeck";
  var brandName = DEFAULT_BRAND;   // set per-user from profiles.business_name in requireAuth

  // Two-letter badge from the brand: initials of the first two words
  // ("T-Leng Tuition" → "TL", "Raphael Tuition" → "RT"), else first two letters.
  function monogram(name) {
    if (name === DEFAULT_BRAND) return "TD";
    var w = String(name || "").split(/[\s-]+/).filter(function (t) { return /[A-Za-z0-9]/.test(t); });
    var s = w.length >= 2 ? (w[0][0] + w[1][0]) : (w[0] || "").slice(0, 2);
    return s.toUpperCase() || "TD";
  }

  function esc(s) {
    return String(s == null ? "" : s).replace(/&/g, "&amp;").replace(/</g, "&lt;")
      .replace(/>/g, "&gt;").replace(/"/g, "&quot;");
  }

  // "Raphael Tuition" → "Raphael Tuition's"; a name already ending in s takes just "'".
  function possessive(name) {
    var s = String(name || "");
    return /s$/i.test(s) ? s + "’" : s + "’s";
  }

  // Account avatar: the tutor's own initials ("Alex Tan" → "AT"); without a name, the business monogram.
  function acctInitials() { return helloFull ? monogram(helloFull) : monogram(brandName); }
  function mono() {
    return '<span class="mono">' + esc(monogram(brandName)) + '</span><span><b>' +
           esc(brandName === DEFAULT_BRAND ? brandName : possessive(brandName)) + '</b><small>Dashboard</small></span>';
  }

  function configBanner() {
    if (window.TL_CONFIGURED) return "";
    return '<div class="note-banner">⚙︎ Not connected yet — paste your Supabase ' +
           'URL and anon key into <code>assets/js/config.js</code> to enable sign-in and data.</div>';
  }

  // Build sidebar + topbar around the page's <div id="view">
  function mountShell(active, email, title, sub) {
    var pageId = active;   // the page's own id (the menu may show a centre's items instead, T12c)
    var cur = org(), mn = MN.build(roleMode(), cur, OC ? OC.centreTabs(cur) : [], payOn()), G = mn.groups;   // what each login sees: assets/js/menus.js (UX1)
    var extras = mn.extras.filter(function (n) { return !n.ownerOnly || isOwner; });
    // (T4 S7) Tutor pay: rates, the pay list and the lessons-taught report; only the owner and staff with "Run tutor pay" (tutors never see pay)
    if (mn.kind === "centre" && OC && OC.can(cur, "run_tutor_pay")) extras = [{ id: "orgpay", label: "Tutor pay", href: "centre-tutor-pay?id=" + encodeURIComponent(cur.id), ic: "banknote" }].concat(extras);
    // Revenue: invoiced, collected, tutor pay, margin, outstanding; the centre OWNER only (staff and tutors never see it; the database refuses them too)
    if (mn.kind === "centre" && cur && cur.role === "owner") extras = [{ id: "orgrevenue", label: "Revenue", href: "centre-revenue?id=" + encodeURIComponent(cur.id), ic: "chart" }].concat(extras);
    if (mn.kind === "centre") active = centreActive(active, G, cur);   // T12c: a centre has its own menu
    var grp = groupOf(active, G);
    var xg = extras.filter(function (n) { return n.id === active || (n.also || []).indexOf(active) > -1; })[0];   // an extra can own sub-tabs (UX1)
    var onExtra = !!xg;

    // Desktop top bar: brand · the four groups · Settings/Materials icons + account menu.
    var side = G.map(function (g) {
      return '<a href="' + g.pages[0].href + '" class="' + (grp === g ? "active" : "") + (g.soon ? " is-soon" : "") + '"' +
             (grp === g ? ' aria-current="page"' : "") + '>' + icon(g.ic, 18) + '<span>' + g.label + soonTag(g) + '</span></a>';
    }).join("");
    var sideExtra = extras.map(function (n) {
      return '<a href="' + n.href + '" class="tn-ic' + (n.id === active ? " active" : "") + '" title="' + (n.hint || n.label) +
             '" aria-label="' + (n.hint || n.label) + '"' + extAttr(n) + '>' + icon(n.ic, 19) + '</a>';
    }).join("");
    var initials = acctInitials();

    // Phone bottom bar: the four groups + More.
    var bar = G.map(function (g) {
      return '<a href="' + g.pages[0].href + '" class="' + (grp === g ? "on" : "") + (g.soon ? " is-soon" : "") + '"' +
             (grp === g ? ' aria-current="page"' : "") + '>' + icon(g.ic, 22) + '<span>' + g.label + soonTag(g) + '</span></a>';
    }).join("") +
      '<button type="button" id="tl-more" class="' + (onExtra ? "on" : "") + '" aria-haspopup="dialog" aria-expanded="false">' +
      icon("more", 22) + '<span>More</span></button>';

    // Sub-tabs: the other pages in this group (hidden when the group has one page).
    var subtabs = "";
    var sg = grp && grp.pages.length > 1 ? grp : (xg && xg.pages ? xg : null);
    if (sg && sg.pages.some(function (p) { return p.id === active; })) {
      subtabs = '<nav class="subtabs" aria-label="' + sg.label + '">' + sg.pages.map(function (p) {
        return '<a href="' + p.href + '" class="' + (p.id === active ? "on" : "") + '"' +
               (p.id === active ? ' aria-current="page"' : "") + '>' + p.label + '</a>';
      }).join("") + '</nav>';
    }

    var sheet = '<div class="more-sheet" id="tl-sheet" role="dialog" aria-label="More">' +
      '<div class="ms-grab"></div>' +
      '<div class="ms-brand">' + LOGO + '<span><b>' + esc(brandName) + '</b><small>TutorDeck</small></span></div>' +
      extras.map(function (n) {
        return '<a href="' + n.href + '" class="' + (n.id === active ? "on" : "") + '"' + extAttr(n) + '>' + icon(n.ic) + '<span>' + n.label + (n.ext ? ' <small class="ms-ext">MugCorner ↗</small>' : '') + '</span></a>';
      }).join("") +
      '<div class="ms-who">' + esc(email || "") + '</div>' +
      '<button type="button" class="ms-out" id="tl-signout-m">' + icon("signout") + '<span>Sign out</span></button>' +
      '</div>';

    var view = document.getElementById("view");
    var inner = view.innerHTML;
    var app = document.createElement("div");
    app.className = "app";
    app.innerHTML = `
      <header class="topnav">
        <div class="tn-in">
          <a class="tn-brand" href="home" aria-label="TutorDeck home">${LOGO}<b>TutorDeck</b></a>
          <nav class="tn-links${G.length >= 6 ? " many" : ""}" aria-label="Main">${side}</nav>
          <div class="tn-right">
            ${orgChipHtml("desk")}
            ${sideExtra}
            <div class="tn-acct">
              <button type="button" id="tl-acct" class="tn-avatar" aria-haspopup="true" aria-expanded="false" aria-label="Account" title="${esc(brandName)}">${esc(initials)}</button>
              <div class="tn-menu" id="tl-acct-menu">
                <div class="tn-who"><b>${esc(brandName)}</b>${esc(email || "")}</div>
                <button id="tl-signout">${icon("signout", 16)}<span>Sign out</span></button>
              </div>
            </div>
          </div>
        </div>
      </header>
      <div class="main" role="main">
        <div class="topbar">
          ${orgChipHtml("phone")}
          <div><h1>${title}</h1>${sub ? `<div class="sub">${sub}</div>` : ""}</div>
        </div>
        ${subtabs}
        ${configBanner()}
        <div class="content" id="content">${inner}</div>
      </div>
      <nav class="tabbar${G.length >= 6 ? " many" : ""}" aria-label="Main">${bar}</nav>
      <div class="nav-scrim" id="tl-scrim"></div>
      ${sheet}`;
    document.body.innerHTML = "";
    document.body.appendChild(app);
    try { if (window.TLENG_CONFIG && window.TLENG_CONFIG.showEnvBanner) window.TLENG_CONFIG.showEnvBanner(); } catch (e) {}   // "Test version" tab on non-production builds
    document.getElementById("tl-signout").addEventListener("click", signOut);
    wireOrgSwitcher();
    document.getElementById("tl-signout-m").addEventListener("click", signOut);
    // Desktop account menu
    var acct = document.getElementById("tl-acct"), acctWrap = acct.parentNode;
    acct.addEventListener("click", function (e) { e.stopPropagation(); var o = !acctWrap.classList.contains("open");
      acctWrap.classList.toggle("open", o); acct.setAttribute("aria-expanded", o ? "true" : "false"); });
    document.addEventListener("click", function (e) { if (!acctWrap.contains(e.target)) { acctWrap.classList.remove("open"); acct.setAttribute("aria-expanded", "false"); } });
    // Phone "More" sheet: opens from the bottom; scrim / Esc / a link closes it.
    var more = document.getElementById("tl-more"), scrim = document.getElementById("tl-scrim");
    function setSheet(open) { app.classList.toggle("sheet-open", open); more.setAttribute("aria-expanded", open ? "true" : "false"); }
    more.addEventListener("click", function () { setSheet(!app.classList.contains("sheet-open")); });
    scrim.addEventListener("click", function () { setSheet(false); });
    document.addEventListener("keydown", function (e) { if (e.key === "Escape") { setSheet(false); acctWrap.classList.remove("open"); } });
    // Client view: one floating eye on every page. Tap = hide money instantly (no reload), tap again = show.
    CV_ACTIVE = pageId;
    if (!document.getElementById("td-cv")) {
      var cvb = document.createElement("button");
      cvb.type = "button"; cvb.id = "td-cv"; cvb.className = "cv-fab";
      document.body.appendChild(cvb);
      cvb.addEventListener("click", function (e) { e.stopPropagation(); setClient(!CLIENT); });
    }
    applyClient();
    // Dark mode: a second floating button above the eye. Per device (like Client view); light is the default.
    if (!document.getElementById("td-theme")) {
      var thb = document.createElement("button");
      thb.type = "button"; thb.id = "td-theme"; thb.className = "cv-fab th-fab";
      document.body.appendChild(thb);
      thb.addEventListener("click", function (e) { e.stopPropagation(); setTheme(!isDark()); });
    }
    applyThemeBtn();
    // B9-FIX F9: on phones the round buttons float over the text; while the page is being scrolled they fade (CSS: .fab-scrolling), so what is under them can be read
    var fabTimer = null;
    window.addEventListener("scroll", function () {
      document.documentElement.classList.add("fab-scrolling"); clearTimeout(fabTimer);
      fabTimer = setTimeout(function () { document.documentElement.classList.remove("fab-scrolling"); }, 450);
    }, { passive: true });
    // First-time tip on whichever page a new user opens first (not over the Calendar's own first tip).
    var calTipsPending = active === "calendar" && !store.get("td_tip_cal-filters");
    // Home decides for itself once its cards are drawn (not alongside the setup or Get paid faster card).
    if (!CLIENT && !calTipsPending && active !== "dashboard") setTimeout(cvTip, 700);

    enhanceForms();
    // Phones: a page's main "add" button (marked data-fab) becomes a floating + at bottom right,
    // inside thumb reach. The original button stays in the DOM (hidden on phones) and does the work.
    var fabSrc = document.querySelector("[data-fab]");
    if (fabSrc && !document.getElementById("td-fab")) {
      var fab = document.createElement("button");
      fab.type = "button"; fab.id = "td-fab"; fab.className = "td-fab";
      fab.setAttribute("aria-label", fabSrc.getAttribute("data-fab"));
      fab.innerHTML = '<svg width="24" height="24" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.6" stroke-linecap="round" aria-hidden="true"><path d="M12 5v14M5 12h14"/></svg>';
      fab.addEventListener("click", function (e) { e.stopPropagation(); fabSrc.click(); });
      document.body.appendChild(fab);
    }
    // Tapping the tab you're already on: scroll to the top and tell the page (Calendar jumps to today).
    document.querySelectorAll(".tabbar a.on").forEach(function (a) {
      a.addEventListener("click", function (e) {
        if (pageKey(a.getAttribute("href")) !== pageKey(location.pathname)) return;
        e.preventDefault();
        window.scrollTo({ top: 0, behavior: "smooth" });
        window.dispatchEvent(new CustomEvent("td:tabagain"));
      });
    });
  }

  // Page name from a path or href, so old and clean URLs compare equal:
  // "/calendar", "calendar.html", "/calendar.html?x=1" → "calendar"; "/" or "" → "index".
  function pageKey(p) {
    p = String(p || "").split(/[?#]/)[0].split("/").pop().replace(/\.html$/, "");
    return p || "index";
  }

  // Loading placeholders: elements marked data-sk shimmer until the page first writes into them,
  // so no page ever flashes "Loading…" or "—". Safety net: cleared after 15s whatever happens.
  function skWatch() {
    if (!document.querySelector("[data-sk]") || !window.MutationObserver) return;
    var mo = new MutationObserver(function (recs) {
      recs.forEach(function (r) {
        var t = r.target.nodeType === 3 ? r.target.parentNode : r.target;
        var h = t && t.closest && t.closest("[data-sk]");
        if (h) h.removeAttribute("data-sk");
      });
      if (!document.querySelector("[data-sk]")) mo.disconnect();
    });
    mo.observe(document.body, { childList: true, subtree: true, characterData: true });
    setTimeout(function () { mo.disconnect(); document.querySelectorAll("[data-sk]").forEach(function (e) { e.removeAttribute("data-sk"); }); }, 15000);
  }

  // ---- per-user browser storage ----
  // Several tutors can use the same browser (and a tester signs up next to their own account), so any
  // saved preference or state that belongs to a tutor is keyed by their auth user id: "td:<uid>:<key>".
  // Device-wide on purpose: td_client (Client view hides money on THIS screen). sessionStorage td_stab_<studentId>
  // is already unique per student and per tab.
  var UID = null;
  function skey(k) { return UID ? "td:" + UID + ":" + k : null; }
  var store = {
    get: function (k) { var s = skey(k); if (!s) return null; try { return localStorage.getItem(s); } catch (e) { return null; } },
    set: function (k, v) { var s = skey(k); if (!s) return; try { localStorage.setItem(s, String(v)); } catch (e) {} },
    remove: function (k) { var s = skey(k); if (!s) return; try { localStorage.removeItem(s); } catch (e) {} },
    // remove this tutor's keys that start with prefix ("" = all of this tutor's keys)
    clear: function (prefix) {
      var base = skey(prefix || ""); if (!base) return;
      try { for (var i = localStorage.length - 1; i >= 0; i--) { var k = localStorage.key(i); if (k && k.indexOf(base) === 0) localStorage.removeItem(k); } } catch (e) {}
    }
  };
  // ---- which kind of login is this? ("solo" | "both" | "tutor-only"), remembered on this device for 12 hours ----
  // tutor-only = an active TUTOR membership in a centre and no students of their own (an invited centre tutor, whose empty
  // solo organisation was created at sign-up). Any doubt or error = "solo": the screens people already have never disappear.
  function roleMode() {
    try { var o = JSON.parse(store.get("role") || "null"); if (o && o.v && o.at > Date.now() - 12 * 3600e3) return o.v; } catch (e) {}
    return null;
  }
  function setRole(v) { store.set("role", JSON.stringify({ v: v, at: Date.now() })); }
  // An invited person is linked to the centre by org_claim_invites() (a CONFIRMED email claims its waiting invite). It must run on every page
  // an invited login can land on (T7: it used to run only on /org, so an invited tutor who went straight to /tutor was never linked).
  // At most every 30 minutes per login (a stored time), so it adds no waiting to normal page loads; when it links something, the remembered
  // menu type and organisation list are forgotten so the next lines of requireAuth see the new membership. Any error = nothing to claim.
  async function claimInvites() {
    if ((+store.get("claimed_at") || 0) > Date.now() - 30 * 60e3) return;
    var r = await window.sb.rpc("org_claim_invites");
    store.set("claimed_at", Date.now());                  // also after an error (organisation tables not installed): don't ask again on every page
    if (!r.error && r.data > 0) { store.remove("role"); store.remove("orgs"); }
  }
  async function detectRole() {
    var c = roleMode(); if (c) return c;
    try {
      var m = await window.sb.from("memberships").select("role,status,organisations(kind)").eq("user_id", UID).eq("status", "active");
      if (m.error) { setRole("solo"); return "solo"; }                     // organisation tables not installed here (yet)
      var tutor = (m.data || []).some(function (r) { return r.status === "active" && r.role === "tutor" && r.organisations && r.organisations.kind === "centre"; });   // T24c.5: an ENDED membership is never a centre tutor
      var mode = "solo";
      if (tutor) {
        var st = await window.sb.from("students").select("id", { count: "exact", head: true });
        mode = (!st.error && st.count === 0) ? "tutor-only" : "both";
      }
      setRole(mode); return mode;
    } catch (e) { return null; }
  }
  // The only pages a tutor-only login may open are My lessons and its read-only Schedule (owner's rule, T24 + T6: Settings is for solo, both and centre
  // owner/staff logins, not for a tutor under a centre). Everything else, Settings included, sends them to My lessons.
  // Returns the address to go to, or null to stay. Only a CONFIRMED "tutor-only" ever redirects: "solo", "both", null and
  // anything unexpected stay put, so no solo tutor can be moved by a doubt or an error.
  var TUTOR_ONLY_PAGES = ["tutor", "tutor-schedule", "tutor-settings", "mypay"];   // T24c: their own profile and password page; /settings stays closed. (T4 S7b) Your pay says plainly when the centre doesn't show pay
  function tutorOnlyRedirect(active, mode) {
    if (mode !== "tutor-only") return null;
    if (!active || TUTOR_ONLY_PAGES.indexOf(active) >= 0) return null;
    return "tutor";
  }
  // ======== T12b: the CURRENT ORGANISATION (TL.org) and the organisation switcher ========
  // Everyone works "in" one organisation: their solo one (what every login has today), or a centre they chose with the
  // switcher. Pure choosing logic: assets/js/org-current.js (unit-tested). The list of the person's organisations is read once
  // (one query about every 12 hours, same as roleMode); the CHOICE is stored per user (td:<uid>:org_pick) and applied at once.
  // Any error or doubt = their solo organisation. Step 2 only adds the concept and the chip: no page filters by it yet.
  var OC = window.OrgCurrent || null;
  function orgCache() {
    try { var o = JSON.parse(store.get("orgs") || "null"); if (o && Array.isArray(o.list) && o.at > Date.now() - 12 * 3600e3) return o.list; } catch (e) {}
    return null;
  }
  function orgList() { return orgCache() || []; }
  // → { id, kind, role, name }. On doubt: { id: null, kind: "solo", role: null, name: "" } (id null = "my solo organisation, id unknown").
  function org() {
    try { var c = OC && OC.pick(orgList(), store.get("org_pick")); if (c) return c; } catch (e) {}
    return { id: null, kind: "solo", role: null, name: "" };
  }
  async function detectOrgs() {
    if (!OC) return;
    // Staff tabs follow the staff member's permissions, which are remembered with the list for 12 hours. So for a centre STAFF login the list is
    // read again on every page load (one small query): a permission the owner took away (e.g. Issue invoices → Money tab) disappears at once.
    var cached = orgCache(), refresh = !!cached && cached.some(function (o) { return o.kind === "centre" && o.role === "staff"; });
    if (cached && !refresh) return;
    var list = [];
    try {
      var m = await window.sb.from("memberships").select("org_id,role,status,permissions,organisations(id,kind,trading_name)").eq("user_id", UID).eq("status", "active");
      if (!m.error) {                                 // an error (organisation tables not installed here yet) is remembered as "no organisations" = solo
        list = OC.list(m.data);
        var solo = list.filter(function (o) { return o.kind === "solo"; })[0];
        if (solo && list.some(function (o) { return o.kind === "centre" && (o.role === "owner" || o.role === "staff"); })) {
          // a centre owner or staff member: does their own solo organisation have any students? (error or doubt = yes, keep it)
          if (refresh && !cached.some(function (o) { return o.kind === "solo"; })) list = OC.dropEmptySolo(list, 0);   // the empty solo shell was already left out last time: no second count
          else {
            var st = await window.sb.from("students").select("id", { count: "exact", head: true }).eq("org_id", solo.id);
            list = OC.dropEmptySolo(list, st.error ? null : st.count);
          }
        }
      }
    } catch (e) { if (refresh) return; }
    if (refresh && !list.length) return;                  // the refresh failed or came back empty: keep what we had
    store.set("orgs", JSON.stringify({ list: list, at: Date.now() }));
  }
  function chooseOrg(id) {
    var o = orgList().filter(function (x) { return x.id === id; })[0];
    if (!o) return;
    store.set("org_pick", o.id);
    location.assign(OC.landing(o));
  }
  function orgSwitchOn() { try { return !!(OC && OC.showSwitcher(orgList(), roleMode())); } catch (e) { return false; } }
  // Two chips, one menu each: the top bar (desktop) and the top of the page (phones, where the top bar is hidden). Hidden unless >1 organisation.
  function orgChipHtml(where) {
    if (!orgSwitchOn()) return "";
    var cur = org(), list = orgList();
    return '<div class="org-sw org-sw-' + where + '"><button type="button" class="org-chip" aria-haspopup="true" aria-expanded="false" title="Switch organisation">' +
        '<span class="org-dot ' + (cur.kind === "solo" ? "solo" : "centre") + '"></span><b>' + esc(cur.name || "My tuition") + '</b><svg class="i org-caret" width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="m6 9 6 6 6-6"/></svg></button>' +
      '<div class="org-menu" role="menu"><div class="org-h">Working in</div>' + list.map(function (o) {
        return '<button type="button" role="menuitem" data-org="' + esc(o.id) + '"' + (o.id === cur.id ? ' aria-current="true" class="on"' : "") + '>' +
          '<span class="org-dot ' + (o.kind === "solo" ? "solo" : "centre") + '"></span><span class="org-n">' + esc(o.name || "My tuition") + '</span>' +
          '<small>' + (o.kind === "solo" ? "Your tuition" : o.role === "owner" ? "Centre · owner" : o.role === "staff" ? "Centre · staff" : "Centre · tutor") + '</small></button>';
      }).join("") + '</div></div>';
  }
  function wireOrgSwitcher() {
    var sws = document.querySelectorAll(".org-sw");
    sws.forEach(function (sw) {
      var chip = sw.querySelector(".org-chip");
      chip.addEventListener("click", function (e) {
        e.stopPropagation();
        var o = !sw.classList.contains("open");
        sws.forEach(function (x) { x.classList.remove("open"); x.querySelector(".org-chip").setAttribute("aria-expanded", "false"); });
        sw.classList.toggle("open", o); chip.setAttribute("aria-expanded", o ? "true" : "false");
      });
      sw.querySelectorAll("[data-org]").forEach(function (b) {
        b.addEventListener("click", function () { var id = b.getAttribute("data-org"); if (id === org().id) { sw.classList.remove("open"); return; } chooseOrg(id); });
      });
    });
    if (sws.length) {
      document.addEventListener("click", function () { sws.forEach(function (x) { x.classList.remove("open"); }); });
      document.addEventListener("keydown", function (e) { if (e.key === "Escape") sws.forEach(function (x) { x.classList.remove("open"); }); });
    }
  }
  // ======== end T12b ========

  // ======== T12c: solo pages see ONLY the current solo organisation; centres get their own menu ========
  // Pure logic in assets/js/org-scope.js (unit-tested). Id unknown (organisation tables missing, as on LIVE today), or any error = NO filter,
  // exactly what the pages did before. See docs/orchestrator/T12c-notes.md for every call site.
  var OS = window.OrgScope || null;
  function scope(q) { try { return OS ? OS.scope(q, org()) : q; } catch (e) { return q; } }                 // reads: TL.scope(sb.from("x").select("…")).order(…)
  function orgFields(r) { try { return OS ? OS.fields(r, org()) : r; } catch (e) { return r; } }             // inserts: TL.orgFields({…}) or TL.orgFields([{…}])
  function orgId() { try { return OS ? OS.soloId(org()) : null; } catch (e) { return null; } }
  function inCentre() { try { var o = org(); return !!(o && o.kind === "centre" && o.id); } catch (e) { return false; } }
  function centreRedirect(active) { try { return OS ? OS.centreRedirect(org(), active) : null; } catch (e) { return null; } }
  // Which tab of a centre's menu is "on" for this page (the menus themselves: assets/js/menus.js).
  function centreActive(active, G, o) {
    if (o.role === "tutor") return active;
    var tabQ = (/[?&]tab=([a-z]+)/.exec(location.search) || [])[1] || "";
    return active === "centre-revenue" ? "orgrevenue"                                                                    // the owner's Revenue page lives in the More sheet too
         : active === "centre-tutor-pay" ? "orgpay"                                                                       // (T4 S7) Tutor pay lives in the More sheet, so no main tab is active
         : (active === "centre-students" || active === "centre-attendance" || active === "centre-timetable" || active === "centre-money" || active === "centre-people") ? (G.filter(function (g) { return g.page === active; })[0] || G[0] || {}).id
         : active === "centre" ? (G.filter(function (g) { return (g.tab || "") === tabQ; })[0] || G[0] || {}).id
         : active === "org" ? (/[?&]id=/.test(location.search) ? "orgsettings" : "orglist") : active;
  }
  // ======== end T12c ========

  // Old builds kept these unscoped, so a second account in the same browser inherited the first one's
  // state (e.g. "Not logged" hidden, Google Calendar "connected"). Nobody can tell whose they were — drop them.
  (function dropLegacy() {
    try {
      var old = ["td_onboarded", "tl_cal_hidden", "tl_cal_mode", "tl_dash_mode", "tl_fin_sub", "tl_ledger_mode", "tl_period",
                 "tl_gcal_connected", "tl_gcal_list", "tl_gcal_chosen", "tl_gcal_calendar", "tl_gcal_cals"];
      old.forEach(function (k) { localStorage.removeItem(k); });
      for (var i = localStorage.length - 1; i >= 0; i--) { var k = localStorage.key(i); if (k && k.indexOf("td_tip_") === 0) localStorage.removeItem(k); }
    } catch (e) {}
  })();

  // ---- one-time tips and "setup done", remembered on the ACCOUNT ----
  // Browser storage is per website and per device, so every Vercel preview link, the live site, a phone and a
  // laptop each started fresh and the tips came back. The account's user metadata (Supabase Auth, no table or
  // migration) keeps { td_onboarded, td_tips:{ "cal-log":1, … } }; the browser copy is just a fast cache.
  var acctTips = {};
  function seedFromAccount(user) {
    var md = (user && user.user_metadata) || {};
    acctTips = Object.assign({}, md.td_tips || {});
    Object.keys(acctTips).forEach(function (k) { store.set("td_tip_" + k, "1"); });
    if (md.td_onboarded) store.set("td_onboarded", "1");
    // The session can hold an older copy (e.g. a tip dismissed on the phone a minute ago): refresh once quietly.
    try { window.sb.auth.getUser().then(function (r) {
      var m2 = (r && r.data && r.data.user && r.data.user.user_metadata) || {};
      Object.keys(m2.td_tips || {}).forEach(function (k) {
        acctTips[k] = 1; store.set("td_tip_" + k, "1");
        var open = document.getElementById("td-tip-" + k); if (open) open.remove();
      });
      if (m2.td_onboarded) store.set("td_onboarded", "1");
    }, function () {}); } catch (e) {}
  }
  var acctQ = null;
  function saveToAccount(patch) {
    if (!window.sb || !window.sb.auth || !window.sb.auth.updateUser) return;
    acctQ = Object.assign(acctQ || {}, patch);
    clearTimeout(saveToAccount.t);
    saveToAccount.t = setTimeout(function () {
      var p = acctQ; acctQ = null;
      try { window.sb.auth.updateUser({ data: p }).then(function () {}, function () {}); } catch (e) {}
    }, 400);
  }
  function tipSeen(key) {
    store.set("td_tip_" + key, "1");
    if (acctTips[key]) return;
    acctTips[key] = 1; saveToAccount({ td_tips: Object.assign({}, acctTips) });
  }

  function cvTip() {
    if (CLIENT) return;
    coach("client-view", document.getElementById("td-cv"),
      "<b>Client view</b><br>Student or parent nearby? Tap this eye to hide all money instantly. Tap it again to bring it back.", { above: true });
  }
  // Levels: a student's Level is the year ("Sec 4"); G1/G2/G3 (or IB HL/SL) belongs to each subject and is kept
  // on the weekly slot / lesson. Older data may hold both together ("Sec 4 G3"), so pull them apart here.
  var SUBLVL_RE = /\b(G[1-3]|HL|SL)\b/i;
  function subLevel(s) { var m = SUBLVL_RE.exec(String(s || "")); return m ? m[1].toUpperCase() : ""; }
  function yearLevel(s) { return String(s || "").replace(new RegExp(SUBLVL_RE.source, "gi"), "").replace(/\s{2,}/g, " ").trim(); }
  // ---- Year · Stream · Subject (assets/js/stream-core.js holds the pure rules and has the unit tests) ----
  // Subject = the name; Stream = G1/G2/G3/HL/SL/Core… in the `stream` column; Year = students.level (a slot / lesson may
  // hold a frozen copy in .level). Several subjects in one slot stay in the subject text as "A-Math G3 + Physics G2".
  // subjectsOf -> [{name, stream, g}] (g = stream, kept for the pages that still read .g).
  var TDS = window.TDStream;
  function subjectsOf(row) { return TDS.subjectsOf(row); }
  function subjectText(list) {
    return (list || []).map(function (s) { var g = s.stream != null ? s.stream : s.g; return s.name + (g ? " " + g : ""); }).join(" + ");
  }
  // Columns to save for a list of {name, stream}: {subject, stream}.
  function subjectFields(list) { return TDS.subjectFields(list); }
  // The stream column ships separately (db/migration_year_stream.sql). Until it is on the database these keep every query
  // working: sg.run(build) runs build(on) with the column and, if the database says it is missing, once more without it;
  // sg.write(row, hadStream) is the payload (a stream goes back into `level` while the column is missing); the miss is
  // remembered for ten minutes (TL.store key "nostream"). See README, "Year · Stream · Subject".
  var SG = TDS.createGuard({ get: function () { return store.get("nostream"); }, set: function (v) { store.set("nostream", v); } });
  var sg = {
    run: SG.run, cols: SG.cols, missing: SG.missing,
    write: function (row, hadStream) { return SG.prepare(row, hadStream); },
    // on = the value build() was given, so a retry folds and a first try does not
    payload: function (row, on, hadStream) { return TDS.prepareWrite(row, on, hadStream); }
  };
  // Label for a lesson / slot row in the calendar, ledger, lists. mode: "long" (default) | "short" | "phone" | "auto"
  // ("auto" = phone on a narrow screen, long otherwise).
  function classLabel(row, student, mode, opts) {
    if (mode === "auto") mode = (window.matchMedia && window.matchMedia("(max-width:820px)").matches) ? "phone" : "long";
    return TDS.classLabel(row, student, mode, opts);
  }
  function subjKey(n) { return String(n || "").trim().toLowerCase(); }
  function hasSubject(row, name) {
    var k = subjKey(name); return subjectsOf(row).some(function (s) { return subjKey(s.name) === k; });
  }
  // Notes per subject: [{name, g, topics, homework, remarks}]. A multi-subject lesson keeps them in
  // lessons.subject_notes {"A-Math": {topics, homework, remarks}, …}; its topics/homework/remarks columns hold a
  // combined copy ("A-Math: …\nPhysics: …") so exports and anything older still read sensibly.
  function notesOf(l) {
    l = l || {}; var subs = subjectsOf(l);
    if (subs.length < 2) {
      var s0 = subs[0] || { name: "", g: "" };
      return [{ name: s0.name, g: s0.g, topics: l.topics || "", homework: l.homework || "", remarks: l.remarks || "" }];
    }
    var sn = l.subject_notes && typeof l.subject_notes === "object" ? l.subject_notes : null, byKey = {};
    if (sn) Object.keys(sn).forEach(function (k) { byKey[subjKey(k)] = sn[k] || {}; });
    return subs.map(function (s, i) {
      var n = byKey[subjKey(s.name)] || (!sn && i === 0 ? { topics: l.topics, homework: l.homework, remarks: l.remarks } : {});
      return { name: s.name, g: s.g, topics: n.topics || "", homework: n.homework || "", remarks: n.remarks || "" };
    });
  }
  function noteFor(l, name) {
    var all = notesOf(l); if (!name) return all.length === 1 ? all[0] : null;
    var k = subjKey(name); return all.filter(function (n) { return subjKey(n.name) === k; })[0] || null;
  }
  function hasNote(n) { return !!(n && (n.topics || n.homework || n.remarks)); }
  // Columns to save for edited notes (arr from notesOf / noteEditor.read()).
  function notesPayload(l, arr) {
    if (!arr || arr.length < 2) {
      var a = (arr && arr[0]) || {}, out = { topics: a.topics || null, homework: a.homework || null, remarks: a.remarks || null };
      if (l && l.subject_notes) out.subject_notes = null;
      return out;
    }
    var sn = {}, comb = { topics: [], homework: [], remarks: [] };
    arr.forEach(function (n) {
      sn[n.name] = { topics: n.topics || null, homework: n.homework || null, remarks: n.remarks || null };
      ["topics", "homework", "remarks"].forEach(function (k) { if (n[k]) comb[k].push(n.name + ": " + n[k]); });
    });
    return { subject_notes: sn, topics: comb.topics.join("\n") || null, homework: comb.homework.join("\n") || null, remarks: comb.remarks.join("\n") || null };
  }
  // The most recent earlier lesson of this student with notes for this subject → {date, note} or null.
  function prevNote(lessons, les, name) {
    if (!les) return null;
    var best = null;
    (lessons || []).forEach(function (x) {
      if (x.student_id !== les.student_id || x.id === les.id || !x.lesson_date || x.lesson_date >= les.lesson_date) return;
      if (x.status === "cancelled") return;
      var n = name ? noteFor(x, name) : noteFor(x, ""); if (!hasNote(n)) return;
      if (!best || x.lesson_date > best.date) best = { date: x.lesson_date, note: n };
    });
    return best;
  }
  function shortD(iso) { return new Date(iso + "T00:00:00").toLocaleDateString("en-SG", { day: "numeric", month: "short" }); }
  // Per-subject note fields inside `box` (one group per subject, each with Copy last note).
  // prevFor(name) → {date, note} | null. Returns { read() → arr for notesPayload }.
  function noteEditor(box, les, prevFor) {
    var arr = notesOf(les), id = box.id || "ne";
    box.innerHTML = arr.map(function (n, i) {
      var p = prevFor ? prevFor(n.name) : null;
      return '<div class="ns-group" data-i="' + i + '"><div class="ns-head"><b>' + esc(n.name + (n.g ? " " + n.g : "")) + '</b>' +
        (p ? '<button type="button" class="btn ns-copy" data-i="' + i + '">Copy last · ' + shortD(p.date) + '</button>' : '') + '</div>' +
        '<div class="field"><label for="' + id + '-' + i + '-t">Topics covered</label><input id="' + id + '-' + i + '-t" type="text" value="' + esc(n.topics) + '"></div>' +
        '<div class="field"><label for="' + id + '-' + i + '-h">Homework</label><input id="' + id + '-' + i + '-h" type="text" value="' + esc(n.homework) + '"></div>' +
        '<div class="field"><label for="' + id + '-' + i + '-r">Remarks</label><input id="' + id + '-' + i + '-r" type="text" value="' + esc(n.remarks) + '"></div></div>';
    }).join("");
    box.querySelectorAll(".ns-copy").forEach(function (b) {
      b.addEventListener("click", function () {
        var i = +b.dataset.i, p = prevFor(arr[i].name); if (!p) return;
        document.getElementById(id + "-" + i + "-t").value = p.note.topics || "";
        document.getElementById(id + "-" + i + "-h").value = p.note.homework || "";
        document.getElementById(id + "-" + i + "-r").value = p.note.remarks || "";
        b.textContent = "Copied"; document.getElementById(id + "-" + i + "-t").focus();
      });
    });
    return { read: function () {
      return arr.map(function (n, i) {
        function v(k) { var el = document.getElementById(id + "-" + i + "-" + k); return el ? el.value.trim() : ""; }
        return { name: n.name, g: n.g, topics: v("t"), homework: v("h"), remarks: v("r") };
      });
    } };
  }
  // Subject + Stream (+ optional Year) fields. Wraps a page's existing inputs: with one subject they are a two-input row
  // (Subject | Stream) exactly like the phone hotfix; "+ Add another subject" switches to rows that each carry their own
  // stream (stored as today's "A-Math G3 + Physics G2" text). Stream chips: the 12 standard words plus the tutor's own
  // (saved per tutor with TL.store key "streams"). yearInput is optional: a separate Year box the page keeps in the form.
  // fields() -> {subject, stream[, level]}; the page saves them with TL.sg.write so a missing `stream` column still works.
  function ownStreams() {
    try { var a = JSON.parse(store.get("streams") || "[]"); return Array.isArray(a) ? a.filter(function (x) { return typeof x === "string" && x; }) : []; } catch (e) { return []; }
  }
  function saveOwnStreams(a) { store.set("streams", JSON.stringify(a.slice(0, 30))); }
  function subjectPicker(subjInput, streamInput, yearInput) {
    var TS = window.TDStream;
    var subjField = subjInput.closest(".field") || subjInput.parentNode;
    var streamField = streamInput ? (streamInput.closest(".field") || null) : null;
    var wrap = document.createElement("div"); wrap.className = "msub";
    wrap.innerHTML = '<div class="msub-lbl" style="display:none">Subjects <span>each with its own stream</span></div><div class="msub-rows"></div><div class="msub-sug" role="group" aria-label="Subject suggestions"></div>' +
      '<div class="msub-st" role="group" aria-label="Stream"></div><button type="button" class="link-btn msub-add">+ Add another subject</button>';
    subjField.parentNode.insertBefore(wrap, subjField.nextSibling);
    var rowsEl = wrap.querySelector(".msub-rows"), addBtn = wrap.querySelector(".msub-add"), sugEl = wrap.querySelector(".msub-sug"), stEl = wrap.querySelector(".msub-st"), multi = false;
    // Suggestions come from the page's <datalist> but are shown as tappable chips: a native datalist can't be opened by
    // tapping on Android Chrome (it only shows after typing, and not at all with some keyboards). Typing stays free.
    var dl = subjInput.getAttribute("list"); if (dl) subjInput.removeAttribute("list");
    if (streamInput) streamInput.removeAttribute("list");
    // ONE subject = the same two-field row as several: subject + stream side by side. The inputs keep their ids.
    var oneRow = document.createElement("div"); oneRow.className = "msub-row msub-one";
    subjInput.parentNode.insertBefore(oneRow, subjInput); oneRow.appendChild(subjInput);
    subjInput.classList.add("msub-name"); subjInput.setAttribute("aria-label", "Subject"); subjInput.setAttribute("autocomplete", "off");
    subjInput.maxLength = TS.MAX.subject;
    if (streamInput) {
      oneRow.appendChild(streamInput); streamInput.classList.add("msub-g"); streamInput.placeholder = "Stream"; streamInput.setAttribute("aria-label", "Stream for this subject");
      streamInput.setAttribute("autocomplete", "off"); streamInput.maxLength = TS.MAX.stream;
      if (streamField) streamField.style.display = "none";
      streamInput.addEventListener("change", function () { streamInput.value = TS.cleanStream(streamInput.value); renderSt(); });
      streamInput.addEventListener("input", renderSt);
    }
    var active = subjInput, addingOwn = false;
    function fire(el) { ["input", "change"].forEach(function (n) { el.dispatchEvent(new Event(n, { bubbles: true })); }); }
    function names() {
      var out = [], el = dl && document.getElementById(dl);
      if (el) Array.prototype.forEach.call(el.options || el.querySelectorAll("option"), function (o) { var v = o.value || o.getAttribute("value"); if (v && out.indexOf(v) < 0) out.push(v); });
      return out;
    }
    function allStreams() {
      var own = ownStreams().filter(function (o) { return TS.DEFAULTS.map(function (d) { return d.toLowerCase(); }).indexOf(o.toLowerCase()) < 0; });
      return { std: TS.DEFAULTS, own: own };
    }
    function renderSug() {
      var typed = (active.value || "").trim().toLowerCase();
      var list = names().filter(function (n) { return n.toLowerCase() !== typed && (!typed || n.toLowerCase().indexOf(typed) >= 0); }).slice(0, 8);
      // Rebuild only when the set of chips changed. A blur (the field's own "change") fires between a finger going down on
      // a chip and the click, and replacing the button then would swallow the tap.
      var key = list.join("\u0001");
      if (sugEl.getAttribute("data-k") === key) return;
      sugEl.setAttribute("data-k", key);
      sugEl.innerHTML = list.map(function (n) { return '<button type="button" class="msub-chip" data-sub="' + esc(n) + '">' + esc(n) + '</button>'; }).join("");
      sugEl.style.display = list.length ? "" : "none";
    }
    function renderSt() {
      if (multi || !streamInput) { stEl.style.display = "none"; return; }
      var a = allStreams(), cur = TS.cleanStream(streamInput.value).toLowerCase();
      var key = a.own.join("\u0001") + "|" + (addingOwn ? "A" : "");
      if (stEl.getAttribute("data-k") === key) {
        Array.prototype.forEach.call(stEl.querySelectorAll("[data-st]"), function (c) { c.setAttribute("aria-pressed", String(c.dataset.st.toLowerCase() === cur)); });
        stEl.style.display = ""; return;
      }
      stEl.setAttribute("data-k", key); stEl.style.display = "";
      var h = '<span class="msub-stl">Stream</span>' + a.std.map(function (g) { return '<button type="button" class="msub-chip" data-st="' + esc(g) + '" aria-pressed="' + (g.toLowerCase() === cur) + '">' + esc(g) + '</button>'; }).join("");
      h += a.own.map(function (g) { return '<span class="msub-own"><button type="button" class="msub-chip" data-st="' + esc(g) + '" aria-pressed="' + (g.toLowerCase() === cur) + '">' + esc(g) + '</button><button type="button" class="msub-ownx" data-rm="' + esc(g) + '" aria-label="Remove ' + esc(g) + ' from my streams">×</button></span>'; }).join("");
      h += addingOwn ? '<span class="msub-addown"><input type="text" class="msub-ownin" maxlength="' + TS.MAX.stream + '" placeholder="My own" aria-label="Your own stream"><button type="button" class="msub-chip" data-addown="1">Add</button></span>'
                     : '<button type="button" class="msub-chip msub-plus" data-own="1">+ my own</button>';
      stEl.innerHTML = h;
      var inp = stEl.querySelector(".msub-ownin"); if (inp) inp.focus();
    }
    function addOwn(val) {
      val = TS.cleanStream(val); addingOwn = false;
      if (val) {
        var isStd = TS.DEFAULTS.some(function (d) { return d.toLowerCase() === val.toLowerCase(); });
        if (!isStd) { var o = ownStreams(); if (!o.some(function (x) { return x.toLowerCase() === val.toLowerCase(); })) { o.push(val); saveOwnStreams(o); } }
        streamInput.value = val; fire(streamInput);
      }
      stEl.removeAttribute("data-k"); renderSt();
    }
    sugEl.addEventListener("click", function (e) {
      var b = e.target.closest ? e.target.closest(".msub-chip") : null; if (!b) return;
      if (b.dataset.sub != null) { active.value = b.dataset.sub; fire(active); }
      renderSug();
    });
    stEl.addEventListener("click", function (e) {
      var t = e.target; if (!t || !t.closest) return;
      var b = t.closest("button"); if (!b) return;
      if (b.dataset.rm != null) { saveOwnStreams(ownStreams().filter(function (x) { return x !== b.dataset.rm; })); stEl.removeAttribute("data-k"); renderSt(); return; }
      if (b.dataset.own) { addingOwn = true; stEl.removeAttribute("data-k"); renderSt(); return; }
      if (b.dataset.addown) { addOwn(stEl.querySelector(".msub-ownin").value); return; }
      if (b.dataset.st != null && streamInput) {       // tap again to clear
        streamInput.value = TS.cleanStream(streamInput.value).toLowerCase() === b.dataset.st.toLowerCase() ? "" : b.dataset.st;
        fire(streamInput); renderSt();
      }
    });
    stEl.addEventListener("keydown", function (e) {
      if (e.key === "Enter" && e.target.classList && e.target.classList.contains("msub-ownin")) { e.preventDefault(); addOwn(e.target.value); }
      else if (e.key === "Escape" && addingOwn) { addingOwn = false; stEl.removeAttribute("data-k"); renderSt(); }
    });
    function track(e) { var t = e.target; if (t && t.classList && t.classList.contains("msub-name")) { active = t; renderSug(); } }
    wrap.addEventListener("focusin", track); subjInput.addEventListener("focus", function () { active = subjInput; renderSug(); });
    subjInput.addEventListener("input", renderSug); rowsEl.addEventListener("input", function (e) { if (e.target === active) renderSug(); });
    function streamOptions(sel) {
      var a = allStreams(), list = [""].concat(a.std, a.own);
      if (sel && list.map(function (x) { return x.toLowerCase(); }).indexOf(sel.toLowerCase()) < 0) list.push(sel);
      return list.map(function (g) { return '<option value="' + esc(g) + '"' + (g.toLowerCase() === (sel || "").toLowerCase() ? " selected" : "") + '>' + esc(g || "Stream") + '</option>'; }).join("");
    }
    function rowHtml(s) {
      return '<div class="msub-row"><input type="text" class="msub-name" placeholder="Subject" aria-label="Subject" autocomplete="off" maxlength="' + TS.MAX.subject + '" value="' + esc(s.name || "") + '">' +
        '<select class="msub-g" aria-label="Stream for this subject">' + streamOptions(s.stream || s.g || "") + '</select>' +
        '<button type="button" class="msub-x" aria-label="Remove subject">×</button></div>';
    }
    function rows() {
      return Array.prototype.map.call(rowsEl.querySelectorAll(".msub-row"), function (r) {
        var g = TS.cleanStream(r.querySelector(".msub-g").value);
        return { name: r.querySelector(".msub-name").value.trim(), stream: g, g: g };
      });
    }
    function setMulti(list) {
      multi = true; subjField.style.display = "none"; wrap.querySelector(".msub-lbl").style.display = "";
      rowsEl.innerHTML = list.map(rowHtml).join(""); wire(); active = rowsEl.querySelector(".msub-name") || subjInput; renderSug(); renderSt();
    }
    function setSingle(s) {
      multi = false; rowsEl.innerHTML = ""; subjField.style.display = ""; wrap.querySelector(".msub-lbl").style.display = "none";
      if (s) { subjInput.value = s.name || ""; if (streamInput) streamInput.value = s.stream || s.g || ""; }
      active = subjInput; renderSug(); renderSt();
    }
    function wire() {
      rowsEl.querySelectorAll(".msub-x").forEach(function (b) {
        b.onclick = function () {
          b.closest(".msub-row").remove();
          var left = rows(); if (left.length <= 1) setSingle(left[0] || { name: "", stream: "" });
        };
      });
    }
    addBtn.addEventListener("click", function () {
      var cur = multi ? rows() : [{ name: subjInput.value.trim(), stream: TS.cleanStream(streamInput ? streamInput.value : "") }];
      cur.push({ name: "", stream: "" }); setMulti(cur);
      var names2 = rowsEl.querySelectorAll(".msub-name"); names2[names2.length - 1].focus();
    });
    renderSug(); renderSt();
    return {
      // Fill every field from a saved slot / lesson row. student (optional) supplies the year the Year box hints at.
      load: function (row, student) {
        row = row || {};
        var list = TS.subjectsOf(row);
        if (list.length >= 2) setMulti(list);
        else { setSingle(list[0] ? { name: list[0].name, stream: list[0].stream } : { name: "", stream: "" }); if (!list[0] && streamInput) streamInput.value = TS.classParts(row, null).stream; }
        if (yearInput) { yearInput.value = TS.splitLevel(row.level).year; if (student) yearInput.placeholder = student.level ? "Student: " + TS.yearOnly(student.level) : "e.g. Sec 3"; }
      },
      reset: function (student) {
        setSingle({ name: "", stream: "" }); if (subjInput) subjInput.value = ""; if (streamInput) streamInput.value = "";
        if (yearInput) { yearInput.value = student ? TS.yearOnly(student.level) : ""; }
      },
      refresh: function () { renderSug(); renderSt(); },
      isMulti: function () { return multi; },
      list: function () { return multi ? rows().filter(function (s) { return s.name; }) : TS.subjectsOf({ subject: subjInput.value, stream: streamInput ? streamInput.value : "" }); },
      fields: function () {
        var f = multi ? TS.subjectFields(rows()) : TS.subjectFields([{ name: subjInput.value, stream: streamInput ? streamInput.value : "" }]);
        if (!multi && !f.subject && streamInput && TS.cleanStream(streamInput.value)) f.stream = TS.cleanStream(streamInput.value);   // a stream with no subject yet
        if (yearInput) f.level = TS.cleanYear(yearInput.value) || null;
        return f;
      }
    };
  }
  // Adding exams for a student who takes several subjects: one row per subject, each with its own date
  // and topics; untick a subject to skip it. Returns { read() → [{subject, exam_date, topics}] }.
  function examRows(box, names) {
    box.innerHTML = '<div class="xr-h">One exam per subject — set each date, untick any you don’t need.</div>' + names.map(function (n, i) {
      return '<div class="xr-row"><label class="xr-pick"><input type="checkbox" class="xr-on" checked> <b>' + esc(n) + '</b></label>' +
        '<input type="date" class="xr-date" aria-label="' + esc(n) + ' exam date">' +
        '<input type="text" class="xr-topics" placeholder="Topics (optional)" aria-label="' + esc(n) + ' topics"></div>';
    }).join("");
    return { read: function () {
      return Array.prototype.map.call(box.querySelectorAll(".xr-row"), function (r, i) {
        return { on: r.querySelector(".xr-on").checked, subject: names[i], exam_date: r.querySelector(".xr-date").value, topics: r.querySelector(".xr-topics").value.trim() || null };
      }).filter(function (x) { return x.on; });
    } };
  }
  // Distinct subject names a student takes, across their weekly slots (falls back to recent lessons).
  function studentSubjects(slots, lessons) {
    var seen = {}, out = [];
    function add(row) { subjectsOf(row).forEach(function (s) { var k = subjKey(s.name); if (k && !seen[k]) { seen[k] = 1; out.push(s.name); } }); }
    (slots || []).forEach(add);
    if (!out.length) (lessons || []).slice().sort(function (a, b) { return (b.lesson_date || "").localeCompare(a.lesson_date || ""); }).slice(0, 8).forEach(add);
    return out;
  }
  // First word of a full name ("Raphael Long" → "Raphael").
  function firstName(n) { return String(n || "").trim().split(/\s+/)[0] || ""; }
  var helloFirst = "", helloFull = "", setHello = function () {}, setBrand = function () {};
  // Google Calendar sync runs on the server (api/gcal "sync"), so the tutor can leave the Schedule page.
  // On any other page, keep an eye on it and say when it's done. Only while one was started from this
  // browser in the last 6 minutes (tl_gcal_bg), so most page loads make no extra request.
  function toast(text, kind) {
    var t = document.getElementById("td-toast");
    if (!t) { t = document.createElement("div"); t.id = "td-toast"; t.className = "td-toast"; t.setAttribute("role", "status"); document.body.appendChild(t); }
    t.textContent = text; t.className = "td-toast on" + (kind ? " " + kind : "");
    clearTimeout(t._h); t._h = setTimeout(function () { t.className = "td-toast"; }, 6000);
    t.onclick = function () { t.className = "td-toast"; };
  }
  async function gcalBgWatch() {
    var since = +(store.get("tl_gcal_bg") || 0);
    if (!since) return;
    if (Date.now() - since > 6 * 60e3) { store.remove("tl_gcal_bg"); return; }
    try {
      var s = await window.sb.auth.getSession(), jwt = s && s.data && s.data.session && s.data.session.access_token;
      if (!jwt) return;
      var r = await fetch("/api/gcal", { method: "POST", headers: { "Content-Type": "application/json", Authorization: "Bearer " + jwt }, body: JSON.stringify({ action: "status" }) });
      if (!r.ok) { store.remove("tl_gcal_bg"); return; }
      var d = await r.json();
      if (d.state === "running") { setTimeout(gcalBgWatch, 3000); return; }
      store.remove("tl_gcal_bg");
      if (d.state === "ok") { store.set("tl_gcal_last", String(Date.parse(d.at) || Date.now())); var what = String(d.note || "").replace(/^Synced ✓ \d+ lessons? in \d+s · /, "");
        toast(/already up to date/.test(what) || !what ? "Google Calendar is up to date ✓" : "Google Calendar synced ✓ " + what, "ok"); }
      else if (d.state === "error") toast(d.note || "Google Calendar sync hit an error. Press Sync again on Schedule.", "err");
    } catch (e) { /* offline — try again on the next page */ }
  }

  async function requireAuth(active, init) {
    var hr = new Date().getHours();
    var meta = { dashboard: [hr < 12 ? "Good morning" : hr < 18 ? "Good afternoon" : "Good evening",
                             new Date().toLocaleDateString("en-SG", { weekday: "long", day: "numeric", month: "long" })],
                 insights: ["Insights", "Income and collections"],
                 planner: ["Weekly planner", "Mon–Sun schedule"],
                 calendar: ["Calendar", "Lessons across the week"],
                 ledger: ["Ledger", "Lessons, payments & projections"],
                 settings: ["Settings", "Business, payments & your account"],
                 centre: ["Centre home", "Today at your centre"],
                 "centre-students": ["Students", "Your students and their families"],
                 "centre-attendance": ["Attendance", "Mark lessons and correct marks"],
                 "centre-timetable": ["Timetable", "The week at your centre"],
                 "centre-money": ["Money", "Invoice run"],
                 "centre-people": ["People", "Tutors and staff at your centre"],
                 "centre-tutor-pay": ["Tutor pay", "Rates, pay list and lessons taught"],
                 "centre-revenue": ["Revenue", "Invoiced, collected, tutor pay and margin"],
                 org: /[?&]id=/.test(location.search) ? ["Centre settings", "Your tuition centre, set up your way"] : ["Your centres", "The centres you run or work at"],   // UX1: the title says what the menu entry says
                 tutor: [(MN && MN.lessonsLabel) ? MN.lessonsLabel(roleMode()) : "My lessons", "Your classes and attendance"],   // UX2: "My centre lessons" for a login with its own students too
                 "tutor-schedule": ["Schedule", "Your week and weekly slots"],
                 "tutor-settings": ["Settings", "Your profile and password"],   // UX1: the menu says Settings, so does the page
                 mypay: ["Your pay", "What you have earned at your centre"],
                 exams: ["Exams", "Upcoming assessments"],
                 invoices: ["Invoices", "Saved invoices"],
                 materials: ["Teaching materials", "Your resource library"],
                 student: ["Student", "Profile"],
                 students: ["Students", "Your roster"] }[active] || ["", ""];
    if (active === "org" || active === "tutor") { try { document.title = meta[0] + " · TutorDeck"; } catch (e) {} }

    if (!window.TL_CONFIGURED) {
      // Render the shell so the setup banner is visible, skip the auth call.
      mountShell(active, "", meta[0], meta[1]);
      return;
    }
    var res = await window.sb.auth.getSession();
    var session = res.data && res.data.session;
    if (!session) { location.replace("login"); return; }
    UID = session.user.id;
    seedFromAccount(session.user);   // tips already seen / setup done on another device or link
    isOwner = session.user.id === OWNER_ID;
    window.TL_IS_OWNER = isOwner; window.TL_OWNER_ID = OWNER_ID;
    if (active !== "calendar") setTimeout(gcalBgWatch, 800);   // a Google Calendar sync still running on the server?
    // If two-factor is enabled but not yet satisfied this session (e.g. after a
    // Google sign-in), send the user to complete the challenge first.
    try {
      var aal = await window.sb.auth.mfa.getAuthenticatorAssuranceLevel();
      if (aal.data && aal.data.currentLevel === "aal1" && aal.data.nextLevel === "aal2") {
        location.replace("login?mfa=1"); return;
      }
    } catch (e) { /* MFA unavailable — proceed as normal */ }
    // Which menu does this login get? (instant when remembered; one query about every 12 hours; any doubt = the usual menu)
    try { await claimInvites(); } catch (e) { /* nothing to claim */ }
    try { await detectRole(); } catch (e) { /* keep the usual menu */ }
    // B10-FIX F4: the page title and heading were chosen before the role was settled; a login that also has its own students (mode "both") reads "My centre lessons" (centre-only tutors keep "My lessons")
    if (active === "tutor" && MN && MN.lessonsLabel) { try { meta[0] = MN.lessonsLabel(roleMode()); document.title = meta[0] + " · TutorDeck"; } catch (e) {} }
    try { await detectOrgs(); } catch (e) { /* solo organisation, as always */ }
    try { await detectPay(); } catch (e) { /* no Your pay entry */ }          // (T4 S7b) one query about every 12 hours, only for logins that teach at a centre
    // A tutor-only login who types a solo page's address (students, ledger, planner …) goes to My lessons, like Home does.
    // The decision only reads the role we just settled; tutorOnlyRedirect() never fires on a doubt, and never for "tutor" itself.
    var goTo = tutorOnlyRedirect(active, roleMode());
    if (goTo) { location.replace(goTo); return; }
    // T12c: while the current organisation is a centre, a solo page's address leads to the centre home instead (never for tutor-only, handled above).
    if (roleMode() !== "tutor-only") { var cgo = centreRedirect(active); if (cgo) { location.replace(cgo); return; } }
    // T12b: a centre owner/admin whose current organisation is a centre lands on the centre page, not the solo dashboard.
    try { var homeTo = OC && OC.homeRedirect(active, org()); if (homeTo) { location.replace(homeTo); return; } } catch (e) {}
    // Brand the top bar with this tutor's business name. Draw the page straight away with the name we saw
    // last time on this browser (no blank screen while the profile loads); fix it up if it has changed.
    // First visit on a browser: wait for the profile as before.
    // Home greets the tutor by their own first name (profiles.full_name, from the Welcome screen or Google);
    // without one it falls back to the business name, as before.
    var profileP = window.sb.from("profiles").select("business_name,full_name").eq("id", session.user.id).single()
      .then(function (pr) {
        if (pr && pr.error) return window.sb.from("profiles").select("business_name").eq("id", session.user.id).single();
        return pr;
      })
      .then(function (pr) {
        var d = (pr && pr.data) || {}, bn = (d.business_name || "").trim();
        return { brand: bn || DEFAULT_BRAND, first: firstName(d.full_name), full: String(d.full_name || "").trim() };
      }, function () { return { brand: DEFAULT_BRAND, first: "", full: "" }; });
    var cachedBrand = store.get("td_brand"), cachedFirst = store.get("td_first"), cachedFull = store.get("td_full");
    var greet = meta[0];
    function heroTitle(name, first) {
      var who = first || (name && name !== DEFAULT_BRAND ? name : "");
      return (active === "dashboard" && who)
        ? '<span class="hi-eyebrow">' + greet + '</span><span class="hi-name">' + esc(who) + '</span>' : greet;
    }
    setHello = function (first, full) {
      helloFirst = first || ""; store.set("td_first", helloFirst);
      if (full !== undefined) { helloFull = full || ""; store.set("td_full", helloFull); var a = document.getElementById("tl-acct"); if (a) a.textContent = acctInitials(); }
      var h1 = document.querySelector(".topbar h1"); if (h1 && active === "dashboard") h1.innerHTML = heroTitle(brandName, helloFirst);
    };
    setBrand = function (fresh) {
      fresh = fresh || DEFAULT_BRAND; store.set("td_brand", fresh);
      if (fresh === brandName) return;
      brandName = fresh;
      var who = document.querySelector(".tn-who b"); if (who) who.textContent = fresh;
      var av = document.getElementById("tl-acct"); if (av) { av.title = fresh; av.textContent = acctInitials(); }
      var ms = document.querySelector(".ms-brand b"); if (ms) ms.textContent = fresh;
      var h1 = document.querySelector(".topbar h1"); if (h1 && active === "dashboard") h1.innerHTML = heroTitle(fresh, helloFirst);
    };
    if (cachedBrand === null) { var p0 = await profileP; brandName = p0.brand; helloFirst = p0.first; helloFull = p0.full; store.set("td_brand", brandName); store.set("td_first", helloFirst); store.set("td_full", helloFull); }
    else {
      brandName = cachedBrand || DEFAULT_BRAND; helloFirst = cachedFirst || ""; helloFull = cachedFull || "";
      profileP.then(function (fresh) {
        var f0 = helloFirst, n0 = helloFull; helloFirst = fresh.first; store.set("td_first", fresh.first);
        if (fresh.brand !== brandName) { helloFull = fresh.full; store.set("td_full", fresh.full); setBrand(fresh.brand); }
        else if (fresh.first !== f0 || fresh.full !== n0) setHello(fresh.first, fresh.full);
      });
    }
    // Apple-style hero: small grey greeting over the tutor's first name in large, heavy type.
    meta[0] = heroTitle(brandName, helloFirst);
    mountShell(active, session.user.email, meta[0], meta[1]);
    skWatch();
    if (typeof init === "function") init(session.user);
  }

  // ---- forms (every .modal-backdrop except small confirm dialogs) ----
  // Save/Cancel pinned to the bottom (CSS), a bottom sheet you can swipe down on phones, and a tap
  // outside or a swipe never silently throws away what you've typed. (The ✕ was retired in v202.)
  function formFields(m) { return Array.prototype.slice.call(m.querySelectorAll("input,select,textarea")); }
  function formSnap(m) { return formFields(m).map(function (f) { return f.type === "checkbox" || f.type === "radio" ? f.checked : f.value; }).join("\u0001"); }
  // "More details" folds: open when something inside is already filled in (editing), closed otherwise.
  function openFilledMore(m) {
    m.querySelectorAll("details.more-fields").forEach(function (d) {
      d.open = Array.prototype.some.call(d.querySelectorAll("input,select,textarea"), function (f) {
        if (f.type === "checkbox" || f.type === "radio") return f.checked !== f.defaultChecked;
        if (f.tagName === "SELECT" || f.disabled || f.hasAttribute("data-autofill")) return false;   // auto-filled (e.g. level) doesn't count
        return f.value.trim() !== "" && f.value !== f.defaultValue;
      });
    });
  }
  function formClose(bd) {   // use the form's own Cancel/Close button so each page's close logic runs
    var btn = Array.prototype.slice.call(bd.querySelectorAll(".modal-actions .btn")).filter(function (b) { return /^(cancel|close)$/i.test(b.textContent.trim()); })[0];
    if (btn) btn.click(); else bd.classList.remove("on");
  }
  // ---- In-app dialogs: ONE component for every confirm / alert / prompt (no browser pop-ups) ----
  // TL.confirm({ title, message, confirmText, cancelText, danger }) → Promise<boolean>
  // TL.alert(message | { title, message, confirmText })            → Promise<void>
  // TL.prompt({ title, message, placeholder, confirmText, danger, match, required }) → Promise<string|null>
  //   (match: the confirm button stays disabled until the typed text equals it, e.g. "DELETE")
//   (required: a sentence; an empty box then keeps the dialog open and shows it in red inside the dialog until the person types)
  // Esc or a tap on the dimmed backdrop = Cancel. Enter in a text box = confirm; otherwise Enter presses the
  // focused button. Focus starts on Cancel for destructive (danger) dialogs, on the main button otherwise,
  // and stays inside the dialog (Tab loops). Messages are plain text; line breaks are kept.
  var dlgQueue = Promise.resolve();
  function dialog(o) {
    var run = function () { return new Promise(function (resolve) {
      var prev = document.activeElement, isPrompt = !!o.prompt, hasCancel = o.cancelText !== false;
      var wrap = document.createElement("div");
      wrap.className = "td-dlg";
      // o.body: an element with form fields shown under the message (Welcome, payment details).
      // o.canConfirm(): live check that enables the confirm button. o.onClose(ok): runs synchronously
      // inside the tap, before the promise resolves (so it can open WhatsApp without a pop-up blocker).
      // o.cancelLink: show Cancel as a small text link (e.g. "Skip for now"). o.keepOnBackdrop: a tap
      // outside doesn't close it (forms, so typed details aren't lost).
      wrap.innerHTML = '<div class="td-dlg-box' + (o.danger ? ' danger' : '') + (o.body ? ' form' : '') + '" role="' + (o.body ? 'dialog' : 'alertdialog') + '" aria-modal="true" aria-labelledby="td-dlg-t" aria-describedby="td-dlg-m">' +
        '<h2 class="td-dlg-t" id="td-dlg-t"></h2><p class="td-dlg-m" id="td-dlg-m"></p>' +
        (isPrompt ? '<input class="td-dlg-in" type="text" autocomplete="off" autocapitalize="off" spellcheck="false">' : '') +
        (isPrompt && o.required ? '<p class="td-dlg-err" role="alert" hidden></p>' : '') +
        '<div class="td-dlg-acts' + (o.cancelLink ? ' link' : '') + '">' + (hasCancel ? '<button type="button" class="btn' + (o.cancelLink ? ' td-dlg-link' : '') + '" data-no></button>' : '') +
        '<button type="button" class="btn ' + (o.danger ? 'btn-danger' : 'btn-primary') + '" data-yes></button></div></div>';
      wrap.querySelector(".td-dlg-t").textContent = o.title || "";
      if (!o.title) wrap.querySelector(".td-dlg-t").remove();
      wrap.querySelector(".td-dlg-m").textContent = o.message || "";
      if (!o.message) wrap.querySelector(".td-dlg-m").remove();
      if (o.body) wrap.querySelector(".td-dlg-acts").parentNode.insertBefore(o.body, wrap.querySelector(".td-dlg-acts"));
      var yesB = wrap.querySelector("[data-yes]"), noB = wrap.querySelector("[data-no]"), inp = wrap.querySelector(".td-dlg-in");
      yesB.textContent = o.confirmText || "OK";
      if (noB) noB.textContent = o.cancelText || "Cancel";
      if (inp) { inp.placeholder = o.placeholder || ""; if (o.match) { yesB.disabled = true; inp.addEventListener("input", function () { yesB.disabled = inp.value.trim() !== o.match; }); } }
      if (o.canConfirm) {
        var check = function () { yesB.disabled = !o.canConfirm(); };
        wrap.addEventListener("input", check); wrap.addEventListener("change", check); check();
      }
      document.body.appendChild(wrap);
      document.body.classList.add("td-dlg-open");
      function done(ok) {
        if (o.onClose) { try { o.onClose(ok); } catch (e) { console.error(e); } }
        document.removeEventListener("keydown", onKey, true);
        wrap.remove();
        if (!document.querySelector(".td-dlg")) document.body.classList.remove("td-dlg-open");
        try { if (prev && prev.focus) prev.focus({ preventScroll: true }); } catch (e) {}
        resolve(isPrompt ? (ok ? inp.value.trim() : null) : ok);
      }
      function onKey(e) {
        if (e.key === "Escape") { e.preventDefault(); e.stopPropagation(); done(false); }
        else if (e.key === "Enter" && (document.activeElement === inp || !document.activeElement || document.activeElement === document.body ||
                 (o.body && document.activeElement.tagName === "INPUT" && o.body.contains(document.activeElement)))) {
          e.preventDefault(); if (!yesB.disabled) tryYes();
        } else if (e.key === "Tab") {                      // keep focus inside the dialog
          var f = Array.prototype.filter.call(wrap.querySelectorAll("input,button,select,textarea,summary,a[href]"), function (x) { return !x.disabled && x.offsetParent !== null; });
          if (!f.length) return;
          var i = f.indexOf(document.activeElement);
          if (e.shiftKey && i <= 0) { e.preventDefault(); f[f.length - 1].focus(); }
          else if (!e.shiftKey && i === f.length - 1) { e.preventDefault(); f[0].focus(); }
        }
      }
      document.addEventListener("keydown", onKey, true);
      // o.required (prompt only): text for the red line shown INSIDE the dialog when the box is empty; the dialog stays open and nothing happens (B11-POLISH)
      var errP = wrap.querySelector(".td-dlg-err");
      if (errP && inp) inp.addEventListener("input", function () { errP.hidden = true; });
      function tryYes() { if (errP && !inp.value.trim()) { errP.textContent = o.required; errP.hidden = false; inp.focus(); return; } done(true); }
      yesB.addEventListener("click", tryYes);
      if (noB) noB.addEventListener("click", function () { done(false); });
      wrap.addEventListener("click", function (e) { if (e.target === wrap && !o.keepOnBackdrop) done(!hasCancel); });   // backdrop = Cancel (or OK for a plain notice)
      setTimeout(function () {
        var first = o.body && (o.focus ? o.body.querySelector(o.focus) : o.body.querySelector("input:not([type=checkbox]),select,textarea"));
        (first || inp || (o.danger && noB) || yesB).focus();
      }, 30);
    }); };
    var p = dlgQueue.then(run, run);                      // one at a time
    dlgQueue = p.catch(function () {});
    return p;
  }
  function tlConfirm(o) { return dialog(Object.assign({ confirmText: "OK" }, o)).then(function (v) { return !!v; }); }
  function tlAlert(o) { if (typeof o === "string") o = { message: o }; return dialog(Object.assign({ confirmText: "OK", cancelText: false }, o)).then(function () {}); }
  function tlPrompt(o) { return dialog(Object.assign({ confirmText: "OK" }, o, { prompt: true })); }
  // The free plan covers 5 active students; the database refuses the 6th with an error starting "FREE_LIMIT".
  // TL.freeLimit(error) → Promise<boolean>: true if it WAS that error (a friendly prompt was shown, "See plans" opens
  // Settings → Your plan), false for any other error (the caller shows it as before).
  function tlFreeLimit(err) {
    if (!err || !/^FREE_LIMIT/.test(String(err.message || ""))) return Promise.resolve(false);
    return tlConfirm({ title: "Your free plan is full",
      message: "The free plan covers 5 active students. Solo Pro is unlimited \u2014 S$14.90 a month, with a 30-day free trial and no card needed to start.\n\nYour existing students and lessons are untouched.",
      confirmText: "See plans", cancelText: "Not now" })
      .then(function (go) { if (go) location.href = "settings#plan-card"; return true; });
  }

  function askDiscard(yes) {
    tlConfirm({ title: "Discard changes?", message: "What you\u2019ve typed in this form will be lost.",
      confirmText: "Discard", cancelText: "Keep editing", danger: true }).then(function (ok) { if (ok) yes(); });
  }
  function enhanceForms() {
    document.querySelectorAll(".modal-backdrop").forEach(function (bd) {
      // A JS property, not an attribute: mountShell rebuilds the page from HTML text, which copies
      // attributes but drops every listener, so a copied form must be set up again.
      if (bd._tdForm || /confirm/.test(bd.id)) return;
      var m = bd.querySelector(".modal"); if (!m) return;
      bd._tdForm = true; bd.classList.add("td-form");
      m.querySelectorAll(":scope > .modal-x").forEach(function (old) { old.remove(); });   // retired ✕ (v202)
      // Phones: drag the sheet down to close it (like iOS sheets). Starts only when the form is
      // scrolled to the top and the drag is clearly downward; a short drag springs back.
      var y0 = null, x0 = 0, dy = 0, dragging = false;
      m.addEventListener("touchstart", function (e) {
        if (!window.matchMedia("(max-width:820px)").matches || e.touches.length > 1) { y0 = null; return; }
        if (e.target.closest("input,select,textarea")) { y0 = null; return; }
        y0 = e.touches[0].clientY; x0 = e.touches[0].clientX; dy = 0; dragging = false;
      }, { passive: true });
      m.addEventListener("touchmove", function (e) {
        if (y0 === null) return;
        var t = e.touches[0], my = t.clientY - y0, mx = t.clientX - x0;
        if (!dragging) {
          if (my > 8 && my > Math.abs(mx) && m.scrollTop <= 0) { dragging = true; m.style.transition = "none"; }
          else if (Math.abs(my) > 8 || Math.abs(mx) > 8) { y0 = null; return; }
          else return;
        }
        e.preventDefault();
        dy = Math.max(0, my);
        m.style.transform = "translateY(" + dy + "px)";
        bd.style.background = "rgba(19,24,40," + (0.5 * Math.max(0.2, 1 - dy / 400)) + ")";
      }, { passive: false });
      function endDrag() {
        if (y0 === null) return; var was = dragging; y0 = null; dragging = false;
        if (!was) return;
        var close = dy > Math.min(140, m.offsetHeight * 0.25);
        m.style.transition = "transform .2s ease"; bd.style.background = "";
        if (!close) { m.style.transform = ""; return; }
        var dirty = bd._snap != null && formSnap(m) !== bd._snap;
        if (dirty) { m.style.transform = ""; askDiscard(function () { formClose(bd); }); return; }
        m.style.transform = "translateY(100%)";
        setTimeout(function () { formClose(bd); m.style.transform = ""; m.style.transition = ""; }, 190);
      }
      m.addEventListener("touchend", endDrag, { passive: true });
      m.addEventListener("touchcancel", endDrag, { passive: true });
      // Save pressed with something missing: the page shows a red .msg — make it impossible to miss.
      // Outline the first empty required field ([data-req]) in red, scroll to it and focus it;
      // otherwise (e.g. end before start) scroll the message itself into view.
      m.querySelectorAll(".msg").forEach(function (msgEl) {
        new MutationObserver(function () {
          if (!msgEl.classList.contains("err") || !msgEl.textContent.trim()) return;
          var miss = Array.prototype.filter.call(m.querySelectorAll("[data-req]"), function (f) { return !String(f.value || "").trim(); })[0];
          if (miss) {
            miss.classList.add("invalid");
            var d = miss.closest("details"); if (d) d.open = true;
            miss.scrollIntoView({ block: "center", behavior: "smooth" });
            try { miss.focus({ preventScroll: true }); } catch (e) {}
          } else msgEl.scrollIntoView({ block: "nearest", behavior: "smooth" });
        }).observe(msgEl, { attributes: true, attributeFilter: ["class"], childList: true });
      });
      m.addEventListener("input", function (e) { if (e.target.classList) e.target.classList.remove("invalid"); });
      m.addEventListener("change", function (e) { if (e.target.classList) e.target.classList.remove("invalid"); });
      // remember the form as it opened, to know later whether anything was typed
      new MutationObserver(function () {
        if (bd.classList.contains("on")) { if (!bd._open) { bd._open = true; setTimeout(function () { m.querySelectorAll(".invalid").forEach(function (x) { x.classList.remove("invalid"); }); openFilledMore(m); bd._snap = formSnap(m); m.scrollTop = 0; }, 0); } }
        else bd._open = false;
      }).observe(bd, { attributes: true, attributeFilter: ["class"] });
      // a tap outside: close if nothing changed, otherwise ask first (runs before the page's own handler)
      bd.addEventListener("click", function (e) {
        if (e.target !== bd) return;
        if (bd._snap != null && formSnap(m) !== bd._snap) {
          e.stopImmediatePropagation(); e.preventDefault();
          askDiscard(function () { formClose(bd); });
        }
      }, true);
    });
  }
  if (document.readyState === "loading") document.addEventListener("DOMContentLoaded", enhanceForms); else enhanceForms();

  // ---- offline awareness ----
  // Tutors use this between lessons, in lifts and basements. Without this, a save on a dead connection
  // fails silently. A slim banner appears while offline and primary buttons are held until it's back.
  function offlineBanner(on) {
    var el = document.getElementById("td-offline");
    if (on && !el) {
      el = document.createElement("div"); el.id = "td-offline"; el.setAttribute("role", "status");
      el.textContent = "You're offline — changes can't be saved until you reconnect.";
      document.body.appendChild(el);
    }
    if (el) el.style.display = on ? "" : "none";
    document.documentElement.classList.toggle("is-offline", !!on);
  }
  window.addEventListener("offline", function () { offlineBanner(true); });
  window.addEventListener("online",  function () { offlineBanner(false); });
  if (document.readyState === "loading") document.addEventListener("DOMContentLoaded", function () { offlineBanner(!navigator.onLine); });
  else offlineBanner(!navigator.onLine);

  // ---- installable app (PWA) ----
  // manifest.json + a minimal service worker make "Add to Home Screen" offer a real app icon and a
  // standalone window. The worker only serves cached static assets when the network fails — it never
  // caches Supabase data, so nothing stale is ever shown as live.
  if ("serviceWorker" in navigator && location.protocol === "https:") {
    window.addEventListener("load", function () { navigator.serviceWorker.register("/sw.js").catch(function () {}); });
  }

  // ---- first-time tips ("coach marks") ----
  // TL.coach(key, anchorEl, html): shows a small tip under anchorEl ONCE per browser; "Got it" dismisses it
  // for good (localStorage "td_tip_<key>"). Use for new or non-obvious features instead of permanent banners.
  // opts.above: open above the anchor (for buttons pinned to the bottom of the screen).
  // ---- first-run guide (pages opened with ?guide=1 from Home's "Set up in 3 steps") ----
  // One step at a time: the page opens the right form, then a small card says what's next.
  // Until setup is finished (td_onboarded), the other one-time tips stay quiet.
  var GUIDE = /[?&]guide=1(&|$)/.test(location.search);
  function onboarded() { return store.get("td_onboarded") === "1"; }
  function setOnboarded() { if (onboarded()) return; store.set("td_onboarded", "1"); saveToAccount({ td_onboarded: true }); }
  // o: { step:1-3, done:"✓ line", title, text, href, cta }
  function guideCard(o) {
    var c = document.getElementById("content"); if (!c) return;
    var g = document.getElementById("td-guide");
    if (!g) { g = document.createElement("div"); g.id = "td-guide"; g.className = "td-guide"; c.insertBefore(g, c.firstChild); }
    g.innerHTML =
      (o.done ? '<div class="tg-done">' + o.done + '</div>' : '') +
      '<div class="tg-row"><div class="tg-body">' +
      (o.step ? '<span class="tg-step">Step ' + o.step + ' of 3</span>' : '') +
      '<b class="tg-t">' + o.title + '</b>' + (o.text ? '<span class="tg-d">' + o.text + '</span>' : '') +
      '</div>' + (o.href ? '<a class="btn btn-gold tg-btn" href="' + o.href + '">' + o.cta + '</a>' : '') + '</div>' +
      (o.final ? '' : '<a class="tg-skip" href="home" data-skip>Skip setup</a>');
    var sk = g.querySelector("[data-skip]"); if (sk) sk.addEventListener("click", setOnboarded);
    g.classList.remove("tg-pop"); void g.offsetWidth; g.classList.add("tg-pop");
  }

  // A one-line hint inside a form (the guide card sits behind the form sheet on phones).
  function guideFormHint(afterEl, text) {
    if (!afterEl || afterEl.parentNode.querySelector(".tg-inform")) return;
    var p = document.createElement("p"); p.className = "tg-inform"; p.textContent = text;
    afterEl.insertAdjacentElement("afterend", p);
  }

  function coach(key, anchor, html, opts) {
    opts = opts || {};
    if (GUIDE || !onboarded()) return;   // new tutors: finish the 3-step setup first, then tips
    var k = "td_tip_" + key;
    if (store.get(k)) return;
    if (!anchor || !anchor.getBoundingClientRect || document.getElementById("td-tip-" + key)) return;
    // One tip on screen at a time: wait for the open one to be dismissed, then show this one.
    var openTip = document.querySelector(".td-tip");
    if (openTip) {
      openTip.querySelector(".td-tip-ok").addEventListener("click", function () {
        setTimeout(function () { if (document.body.contains(anchor)) coach(key, anchor, html, opts); }, 250);
      });
      return;
    }
    var tip = document.createElement("div");
    tip.className = "td-tip"; tip.id = "td-tip-" + key; tip.setAttribute("role", "status");
    tip.innerHTML = '<span class="td-tip-arrow" aria-hidden="true"></span><div class="td-tip-body">' + html +
      '</div><button type="button" class="td-tip-ok">Got it</button>';
    document.body.appendChild(tip);
    function place() {
      var r = anchor.getBoundingClientRect();
      if (!r.width) { tip.style.display = "none"; return; }
      tip.style.display = "";
      var w = Math.min(300, window.innerWidth - 24);
      tip.style.width = w + "px";
      var left = Math.max(12, Math.min(r.left + r.width / 2 - w / 2, window.innerWidth - w - 12));
      var fixed = getComputedStyle(anchor).position === "fixed";
      tip.style.position = fixed ? "fixed" : "absolute";
      var sx = fixed ? 0 : window.scrollX, sy = fixed ? 0 : window.scrollY;
      tip.style.left = left + sx + "px";
      tip.classList.toggle("above", !!opts.above);
      if (opts.above) { tip.style.top = ""; tip.style.bottom = (fixed ? window.innerHeight - r.top : document.documentElement.clientHeight - r.top - sy) + 10 + "px"; }
      else { tip.style.bottom = ""; tip.style.top = r.bottom + sy + 10 + "px"; }
      tip.querySelector(".td-tip-arrow").style.left = (r.left + r.width / 2 - left - 7) + "px";
    }
    place(); window.addEventListener("resize", place);
    function dismiss() {
      tipSeen(key);
      window.removeEventListener("resize", place); document.removeEventListener("pointerdown", outside, true); tip.remove();
    }
    // Got it, or a tap anywhere else (incl. using the thing it points at): either way it's been seen.
    // (Goes through the Got it button so anything waiting on it, like the Calendar's next tip, still runs.)
    function outside(e) { if (!tip.contains(e.target)) setTimeout(function () { if (tip.isConnected) tip.querySelector(".td-tip-ok").click(); }, 0); }
    tip.querySelector(".td-tip-ok").addEventListener("click", dismiss);
    setTimeout(function () { document.addEventListener("pointerdown", outside, true); }, 400);
  }

  async function signOut() {
    // Google Calendar access belongs to this tutor's session only: forget the link on this browser,
    // so the next person to sign in here can't sync into (or clean up) this tutor's Google Calendar.
    store.clear("tl_gcal_");
    try { if (window.TD_GCAL_REVOKE) window.TD_GCAL_REVOKE(); } catch (e) {}
    try { await window.sb.auth.signOut(); } catch (e) {}
    location.replace("login");
  }

  // ---- helpers ----
  // ---- Client view: one switch (per device) that hides money everywhere, for when a student or
  // parent can see your screen. Every amount goes through sgd(), so masking it here covers the app.
  var CLIENT = false;
  try { CLIENT = localStorage.getItem("td_client") === "1"; } catch (e) {}
  function isClient() { return CLIENT; }
  var CV_ACTIVE = "";
  // Masking works on what's on screen, both ways and instantly: while Client view is on, every dollar
  // figure that appears (now or rendered later) is swapped for $••• before the browser paints, and the
  // real text is remembered so turning it off just puts it back. No reloads.
  var MONEY_RE = /-?\$\s?\d[\d,]*(\.\d+)?/g, ORIG = new Map(), MO = null;
  function maskText(t) {
    var v = t.nodeValue; MONEY_RE.lastIndex = 0;
    if (!v || !MONEY_RE.test(v)) return;
    MONEY_RE.lastIndex = 0; ORIG.set(t, v); t.nodeValue = v.replace(MONEY_RE, "$•••");
  }
  function maskTree(root) {
    if (root.nodeType === 3) { maskText(root); return; }
    if (root.nodeType !== 1 || /^(SCRIPT|STYLE|TEXTAREA)$/.test(root.nodeName)) return;
    var w = document.createTreeWalker(root, NodeFilter.SHOW_TEXT, null), n, list = [];
    while ((n = w.nextNode())) list.push(n);
    list.forEach(maskText);
  }
  function startMask() {
    if (MO || !document.body) return;
    maskTree(document.body);
    MO = new MutationObserver(function (muts) {
      muts.forEach(function (m) {
        if (m.type === "characterData") maskText(m.target);
        else m.addedNodes.forEach(maskTree);
      });
    });
    MO.observe(document.body, { childList: true, subtree: true, characterData: true });
  }
  function stopMask() {
    if (MO) { MO.disconnect(); MO = null; }
    ORIG.forEach(function (v, t) { if (t.isConnected && t.nodeValue.indexOf("$•••") >= 0) t.nodeValue = v; });
    ORIG.clear();
  }
  function setClient(on) {
    try { if (on) localStorage.setItem("td_client", "1"); else localStorage.removeItem("td_client"); } catch (e) {}
    CLIENT = !!on;
    if (CLIENT) startMask(); else stopMask();
    applyClient();
    window.dispatchEvent(new CustomEvent("td:clientview", { detail: { on: CLIENT } }));
  }
  if (CLIENT) startMask();   // page opened with Client view already on: mask from the first paint
  function applyClient() {
    document.body.classList.toggle("client-view", CLIENT);
    var b = document.getElementById("td-cv");
    if (b) {
      b.innerHTML = CLIENT ? EYE_OFF : EYE;
      b.setAttribute("aria-pressed", CLIENT ? "true" : "false");
      b.setAttribute("aria-label", CLIENT ? "Show money" : "Hide money (client view)");
      b.title = CLIENT ? "Client view is on: tap to show money" : "Client view: hide all money";
    }
    // Money pages have nothing to show in client view: say so instead of a page of $•••.
    var oldBlk = document.getElementById("cv-block");
    if (!CLIENT) { document.body.classList.remove("cv-money"); if (oldBlk) oldBlk.remove(); }
    if (CLIENT && ["ledger", "invoices", "insights"].indexOf(CV_ACTIVE) >= 0) {
      document.body.classList.add("cv-money");
      var c = document.getElementById("content");
      if (c && !document.getElementById("cv-block")) {
        var blk = document.createElement("div");
        blk.id = "cv-block"; blk.className = "card cv-block";
        blk.innerHTML = '<div class="cv-ic">' + EYE_OFF + '</div><b>Money is hidden</b><p>Client view is on. Tap the eye to show payments and invoices again.</p>';
        c.insertBefore(blk, c.firstChild);
      }
    }
  }
  // ---- Dark mode (opt-in, per device). The <head> of each app page sets data-theme before first paint;
  // assets/css/dark.css only matches html[data-theme="dark"], so light mode is never affected.
  function isDark() { return document.documentElement.getAttribute("data-theme") === "dark"; }
  function setTheme(dark) {
    try { if (dark) localStorage.setItem("td_theme", "dark"); else localStorage.removeItem("td_theme"); } catch (e) {}
    if (dark) document.documentElement.setAttribute("data-theme", "dark");
    else document.documentElement.removeAttribute("data-theme");
    applyThemeBtn();
    if (window.Chart && window.Chart.instances) Object.keys(window.Chart.instances).forEach(function (k) { try { window.Chart.instances[k].update("none"); } catch (e) {} });
    window.dispatchEvent(new CustomEvent("td:theme", { detail: { dark: dark } }));
  }
  function applyThemeBtn() {
    var dark = isDark();
    var m = document.querySelector('meta[name="theme-color"]');
    if (m) { if (!m.hasAttribute("data-light")) m.setAttribute("data-light", m.content); m.content = dark ? "#0F1726" : m.getAttribute("data-light"); }
    var b = document.getElementById("td-theme");
    if (!b) return;
    b.innerHTML = dark ? SUN : MOON;
    b.setAttribute("aria-pressed", dark ? "true" : "false");
    b.setAttribute("aria-label", dark ? "Switch to light mode" : "Switch to dark mode");
    b.title = dark ? "Light mode" : "Dark mode";
  }
  // Charts: recolour grid/ticks/legend for dark, put the original colours back for light.
  if (window.Chart && window.Chart.register) {
    var CH_DARK = { grid: "#26324A", tick: "#9AA4B6", proj: "#56607A" };
    window.Chart.register({ id: "tdTheme", beforeUpdate: function (chart) {
      var dark = isDark(), o = chart.config.options || (chart.config.options = {}), sv = chart.$td || (chart.$td = { sc: {}, ds: [] });
      if (dark && !sv.def) sv.def = window.Chart.defaults.color;
      window.Chart.defaults.color = dark ? CH_DARK.tick : (sv.def || window.Chart.defaults.color);
      Object.keys(o.scales || {}).forEach(function (k) {
        var sc = o.scales[k]; sc.grid = sc.grid || {}; sc.ticks = sc.ticks || {};
        if (!(k in sv.sc)) sv.sc[k] = { g: sc.grid.color, t: sc.ticks.color };
        sc.grid.color = dark ? CH_DARK.grid : sv.sc[k].g; sc.ticks.color = dark ? CH_DARK.tick : sv.sc[k].t;
      });
      var lg = o.plugins && o.plugins.legend;
      if (lg) { lg.labels = lg.labels || {}; if (!("lg" in sv)) sv.lg = lg.labels.color; lg.labels.color = dark ? "#C3CBD8" : sv.lg; }
      (chart.config.data.datasets || []).forEach(function (d, i) {
        if (sv.ds[i] === undefined) sv.ds[i] = d.backgroundColor;
        if (sv.ds[i] === "#C9C5BC") d.backgroundColor = dark ? CH_DARK.proj : sv.ds[i];
      });
    } });
  }
  var SUN = '<svg width="21" height="21" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" aria-hidden="true"><circle cx="12" cy="12" r="4"/><path d="M12 2v2M12 20v2M4.9 4.9l1.4 1.4M17.7 17.7l1.4 1.4M2 12h2M20 12h2M4.9 19.1l1.4-1.4M17.7 6.3l1.4-1.4"/></svg>';
  var MOON = '<svg width="20" height="20" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M20.5 14.5A8.5 8.5 0 0 1 9.5 3.5a8.5 8.5 0 1 0 11 11Z"/></svg>';
  var EYE = '<svg width="22" height="22" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M2 12s3.5-7 10-7 10 7 10 7-3.5 7-10 7S2 12 2 12Z"/><circle cx="12" cy="12" r="3"/></svg>';
  var EYE_OFF = '<svg width="22" height="22" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M9.9 4.2A10 10 0 0 1 12 4c6.5 0 10 8 10 8a17 17 0 0 1-2.2 3.2M6.6 6.6A17 17 0 0 0 2 12s3.5 8 10 8a10 10 0 0 0 5.4-1.6"/><path d="M2 2l20 20"/></svg>';

  function sgd(n) {   // always the real figure; Client view masks it on screen (see startMask)
    return "$" + (Number(n) || 0).toLocaleString("en-SG",
      { minimumFractionDigits: 2, maximumFractionDigits: 2 });
  }
  // "1 lesson", "2 lessons"
  function plural(n, word, many) { return n + " " + (n === 1 ? word : (many || word + "s")); }
  function hoursBetween(start, end) {              // "17:00" → "18:30" = 1.5
    function m(t){ var p=t.split(":"); return (+p[0])*60+(+p[1]); }
    return (m(end) - m(start)) / 60;
  }
  function amount(rate, start, end) { return Math.round(rate * hoursBetween(start, end) * 100) / 100; }
  // One standard marks token used everywhere: "88/100 · 88%" when scored, "—/100" when only the
  // total is known (not sat yet), "" when neither. Numbers only, safe to inject.
  function examMarks(score, max) {
    var hasMax = max != null && max !== "" && Number(max) > 0;
    if (score != null && score !== "" && hasMax)
      return '<b>' + score + '/' + max + '</b> <small class="muted">· ' + Math.round(score / max * 100) + '%</small>';
    if (hasMax) return '<span class="muted">—/' + max + '</span>';
    return "";
  }

  // Flip any "scheduled" lesson whose time has passed to "done" (unpaid),
  // so completed lessons show up as owed without needing a background server.
  async function promotePastLessons() {
    if (!window.sb || inCentre()) return;   // T12c: this is the solo pages' job; a centre's lessons follow attendance, set by the system
    var n = new Date(), p = function (x) { return (x < 10 ? "0" : "") + x; };
    var today = n.getFullYear() + "-" + p(n.getMonth() + 1) + "-" + p(n.getDate());
    var nowT = p(n.getHours()) + ":" + p(n.getMinutes()) + ":" + p(n.getSeconds());
    try {
      // past dates: always promote
      await scope(window.sb.from("lessons").update({ status: "done" }))
        .eq("status", "scheduled").lt("lesson_date", today);
      // today: promote only those whose end time has already passed
      await scope(window.sb.from("lessons").update({ status: "done" }))
        .eq("status", "scheduled").eq("lesson_date", today).lte("end_time", nowT);
    } catch (e) { /* non-fatal */ }
  }

  // ---- scheduled discontinuation (students.end_date) ----
  // One shared definition so every surface agrees: lessons run through end_date
  // INCLUSIVE; after that the student is "ended" (treated as discontinued).
  function todayISO() {
    var n = new Date(), p = function (x) { return (x < 10 ? "0" : "") + x; };
    return n.getFullYear() + "-" + p(n.getMonth() + 1) + "-" + p(n.getDate());
  }
  // Has the student's end date already passed? (so they belong in Discontinued)
  function isEnded(endDate) { return !!endDate && endDate < todayISO(); }
  // Money owed for a lesson: it happened (or was cancelled with compensation), isn't paid, and costs more than $0.
  // A $0 lesson (e.g. the first lessons from an agency go to the agent as commission, a free trial) is settled
  // by itself: never "unpaid", never in Who owes you, invoices or reminders.
  function isOwed(l) { return !!l && !l.paid && Number(l.amount) > 0 && (l.status === "done" || l.status === "cancelled"); }
  // A lesson's paid tick changed outside the Ledger's pay window (e.g. on the student page): bring any saved
  // invoice covering it in line. All its lessons paid → invoice Paid (with that date); any unpaid → back to
  // unpaid. Never creates an invoice; invoices replaced by a newer one are left as they were (same as the Ledger).
  async function syncInvoicesForLessons(ids, paidDate) {
    ids = (ids || []).map(String);
    var q = await scope(window.sb.from("invoices").select("id,data,status"));
    if (q.error) return;
    var hits = (q.data || []).filter(function (v) {
      var lids = (v.data && v.data.lesson_ids) || [];
      return !(v.data && v.data.replaced_by) && lids.some(function (x) { return ids.indexOf(String(x)) > -1; });
    });
    for (var i = 0; i < hits.length; i++) {
      var v = hits[i], chk = await scope(window.sb.from("lessons").select("id,paid")).in("id", v.data.lesson_ids);
      var got = chk.data || [], allPaid = got.length > 0 && got.every(function (l) { return l.paid; });
      if (allPaid && v.status !== "paid") await window.sb.from("invoices").update({ status: "paid", paid_date: paidDate || todayISO() }).eq("id", v.id);
      else if (!allPaid && v.status === "paid") await window.sb.from("invoices").update({ status: "issued", paid_date: null }).eq("id", v.id);
    }
  }
  function noCharge(l) { return !!l && l.status !== "cancelled" && l.status !== "scheduled" && !l.paid && !(Number(l.amount) > 0); }
  // Is a given lesson date beyond the student's end date? (so don't project/generate it)
  function pastEnd(endDate, dateISO) { return !!endDate && dateISO > endDate; }

  // Singapore postal-code → address via OneMap (public gov API, CORS-open, no key needed).
  // Best-effort convenience: returns { address } or { error }; callers degrade to manual entry.
  function titleCase(s) {
    return String(s || "").toLowerCase().replace(/\b([a-z])/g, function (m, c) { return c.toUpperCase(); });
  }
  var POSTAL_DOWN = "Address lookup isn't working right now. Type the address instead.";
  async function postalLookup(code) {
    code = String(code || "").replace(/\D/g, "");
    if (code.length !== 6) return { error: "Enter a 6-digit postal code." };
    try {
      var s = window.sb && await window.sb.auth.getSession(), jwt = s && s.data && s.data.session && s.data.session.access_token;
      if (!jwt) return { error: POSTAL_DOWN };
      var r = await fetch("/api/postal?code=" + code, { headers: { Authorization: "Bearer " + jwt } });
      var d = await r.json().catch(function () { return {}; });
      if (r.ok && d && d.address) return { address: d.address };
      if (r.status === 404) return { error: "No address found for " + code + "." };
      if (r.status === 429) return { error: "Too many lookups just now. Try again in a minute, or type the address." };
      return { error: POSTAL_DOWN };
    } catch (e) { return { error: POSTAL_DOWN }; }
  }

  // Wire the in-field search icon: find the 6-digit postal code typed into the location bar
  // and expand it in place to the full address (keeping any name you typed before it).
  function wirePostal(btnId, locId, msgId) {
    var btn = document.getElementById(btnId); if (!btn) return;
    async function run() {
      var loc = document.getElementById(locId), msg = document.getElementById(msgId);
      function say(t, cls) { if (msg) { msg.textContent = t || ""; msg.className = "postal-msg" + (cls ? " " + cls : ""); } }
      var val = loc.value || "", m = val.match(/(\d{6})/);
      if (!m) { say("Type a 6-digit postal code in the box, then tap search.", "err"); return; }
      say("Looking up…");
      var r = await postalLookup(m[1]);
      if (r.error) { say(r.error, "err"); return; }
      loc.value = val.replace(m[1], r.address).replace(/\s+/g, " ").trim();  // postal → address, in place
      say("Expanded ✓ — add the unit number", "ok"); loc.focus();
    }
    btn.addEventListener("click", run);
  }

  return { requireAuth: requireAuth, signOut: signOut, mountShell: mountShell, coach: coach,
           store: store, org: org, orgs: orgList, scope: scope, orgFields: orgFields, orgId: orgId, roleMode: roleMode, setRole: setRole, detectRole: detectRole, tutorOnlyRedirect: tutorOnlyRedirect, detectPay: detectPay, setPayView: setPayView, payOn: payOn, uid: function () { return UID; }, plural: plural,
           confirm: tlConfirm, alert: tlAlert, prompt: tlPrompt, freeLimit: tlFreeLimit,
           guide: { on: GUIDE, card: guideCard, formHint: guideFormHint, finish: setOnboarded, onboarded: onboarded },
           sgd: sgd, isClient: isClient, setClient: setClient, hoursBetween: hoursBetween, amount: amount, examMarks: examMarks,
           promotePastLessons: promotePastLessons, postalLookup: postalLookup, wirePostal: wirePostal,
           todayISO: todayISO, isEnded: isEnded, pastEnd: pastEnd, isOwed: isOwed, noCharge: noCharge, syncInvoicesForLessons: syncInvoicesForLessons,
           dialog: dialog, toast: toast, firstName: firstName, subLevel: subLevel, yearLevel: yearLevel,
           sg: sg, classLabel: classLabel, classParts: TDS.classParts, invoiceLine: TDS.invoiceLine, streams: TDS,
           subjectsOf: subjectsOf, subjectText: subjectText, subjectFields: subjectFields, hasSubject: hasSubject, notesOf: notesOf, noteFor: noteFor,
           hasNote: hasNote, notesPayload: notesPayload, prevNote: prevNote, noteEditor: noteEditor, subjectPicker: subjectPicker,
           examRows: examRows, studentSubjects: studentSubjects, cvTip: function () { cvTip(); },
           setHello: function (f, full) { setHello(f, full); }, setBrand: function (b) { setBrand(b); },
           // Name parents see (invoices, PayNow, WhatsApp): tuition name, else the tutor's own name, else generic.
           payeeName: function (p, generic) { p = p || {}; return (p.business_name || "").trim() || (p.full_name || "").trim() || generic; } };
})();