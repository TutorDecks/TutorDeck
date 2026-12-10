// Family tools (Students → Families): the Families view, "possibly the same family" hints, and the move / merge / split / split-back / move-credit flows.
// Every read and write goes through the family_* database functions (db/migration_family_tools.sql); this file never touches a table. The database decides
// who may do what (owners and staff with manage_students); assets/js/families-core.js only words the confirmation screens and repeats the early checks.
// It builds its own sheet and dialog, so the Students page only needs a button and, on the student sheet, a family chip.
//   CentreFamilies.init(orgId, { onChange }) · .open() · .openFamily(id) · .openMove(student) · .hintCount()
(function () {
  "use strict";
  var FC = window.FamiliesCore, $ = function (id) { return document.getElementById(id); };
  var esc = function (s) { return String(s == null ? "" : s).replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;").replace(/"/g, "&quot;"); };
  var orgId = null, hooks = {}, built = false, st = { view: "list", q: "", page: 1, fam: null, hints: 0, token: 0 }, timer = null, opener = null, dlg = null;

  function rpc(name, args) { return window.sb.rpc(name, Object.assign({ p_org: orgId }, args || {})); }
  function toast(t, k) { if (window.TL && TL.toast) TL.toast(t, k || "ok"); }
  function lock(on) { document.body.classList.toggle("sheet-lock", on); }

  // ---------------------------------------------------------------- the shell (built once)
  function build() {
    if (built) return; built = true;
    var d = document.createElement("div");
    d.innerHTML =
      '<div class="owe-sheet" id="fm-sheet" role="dialog" aria-modal="true" aria-labelledby="fm-title"><div class="owe-panel">' +
        '<div class="owe-grab"></div>' +
        '<div class="owe-head"><div class="owe-hl"><div class="owe-title" id="fm-title">Families</div><div class="owe-meta" id="fm-meta"></div></div>' +
        '<button class="owe-x" id="fm-x" type="button" aria-label="Close"><svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" aria-hidden="true"><path d="M18 6 6 18M6 6l12 12"/></svg></button></div>' +
        '<div class="owe-body" id="fm-body"></div></div></div>' +
      '<div class="modal-backdrop" id="fm-dlg" role="dialog" aria-modal="true" aria-labelledby="fm-dt"><div class="modal card wide"><h2 id="fm-dt"></h2><div id="fm-db"></div>' +
        '<div class="msg err" id="fm-dm" role="alert"></div><div class="modal-actions"><button class="btn" id="fm-dc" type="button">Cancel</button><button class="btn btn-primary" id="fm-dok" type="button">Confirm</button></div></div></div>';
    while (d.firstChild) document.body.appendChild(d.firstChild);
    $("fm-x").addEventListener("click", close);
    $("fm-sheet").addEventListener("click", function (e) { if (e.target === $("fm-sheet")) close(); });
    $("fm-body").addEventListener("click", onBody);
    $("fm-body").addEventListener("input", function (e) { if (e.target.id === "fm-q") { clearTimeout(timer); timer = setTimeout(function () { st.q = e.target.value.trim(); st.page = 1; loadHints(); loadList(); }, 250); } });
    $("fm-dc").addEventListener("click", closeDlg);
    document.addEventListener("keydown", function (e) {
      if (e.key !== "Escape") return;
      if ($("fm-dlg").classList.contains("on")) closeDlg(); else if ($("fm-sheet").classList.contains("on")) close();
    });
  }
  function open(trigger) {
    build(); opener = trigger || opener; st.view = "list"; st.q = ""; st.page = 1; st.fam = null;
    $("fm-sheet").classList.add("on"); lock(true); render(); $("fm-x").focus();
  }
  function close() { $("fm-sheet").classList.remove("on"); lock(!!document.querySelector(".owe-sheet.on:not(#fm-sheet)")); if (opener && opener.focus && document.contains(opener)) opener.focus(); opener = null; }

  // ---------------------------------------------------------------- dialog (one at a time)
  // opts: { title, body (html), okText, danger, reason: "required" | "optional" | null, onOk(reasonText) → Promise<error text | null>, onBind(root) }
  function openDlg(o) {
    dlg = o; $("fm-dt").textContent = o.title; $("fm-dok").hidden = false;
    var h = o.body || "";
    if (o.reason) h += '<div class="field" style="margin-top:12px"><label for="fm-reason">Reason' + (o.reason === "optional" ? ' <span class="opt">Optional</span>' : '') + '</label>' +
      '<textarea id="fm-reason" maxlength="300" placeholder="e.g. same household, entered twice"></textarea></div>';
    $("fm-db").innerHTML = h; $("fm-dm").textContent = "";
    var ok = $("fm-dok"); ok.textContent = o.okText || "Confirm"; ok.disabled = !!o.disabled; ok.classList.toggle("btn-danger", !!o.danger);
    ok.onclick = async function () {
      var reason = null;
      if (o.reason) { var c = FC.checkReason($("fm-reason").value, o.reason === "required"); if (!c.ok) { $("fm-dm").textContent = c.error; $("fm-reason").focus(); return; } reason = c.value; }
      ok.disabled = true; $("fm-dm").textContent = "";
      var err = await o.onOk(reason);
      ok.disabled = false;
      if (err) $("fm-dm").textContent = err;
    };
    $("fm-dlg").classList.add("on");
    if (o.onBind) o.onBind($("fm-db"));
    var f = $("fm-db").querySelector("input,textarea,select,button"); if (f) f.focus();
  }
  function closeDlg() { $("fm-dlg").classList.remove("on"); dlg = null; }
  function lines(list) { return '<ul class="fm-lines">' + list.map(function (l) { return '<li>' + esc(l.text) + '</li>'; }).join("") + '</ul>'; }
  function changed(msg) {
    closeDlg(); toast(msg, "ok"); if (hooks.onChange) hooks.onChange(); refreshHintCount();
    if (!$("fm-sheet").classList.contains("on")) return;                                       // started from a student's sheet: the Families view isn't open
    if (st.view === "family" && st.fam) openFamilyView(st.fam.id, true); else render();
  }

  // ---------------------------------------------------------------- list view
  function failure(err, where) {
    if (FC.isMissing(err)) { $("fm-body").innerHTML = '<p class="cs-note">The family tools need <b>db/migration_family_tools.sql</b> run first.</p>'; return; }
    $(where || "fm-meta").textContent = FC.errorText(err);
  }
  function render() { if (st.view === "family") return; $("fm-title").textContent = "Families"; $("fm-meta").textContent = "";
    $("fm-body").innerHTML = '<div id="fm-hints"></div><input class="cs-search" id="fm-q" type="search" placeholder="Search family, student, parent or phone" aria-label="Search families" autocomplete="off" maxlength="100" value="' + esc(st.q) + '">' +
      '<div class="cs-count" id="fm-count" role="status" aria-live="polite">Loading families…</div><div class="card cs-list" id="fm-list"></div><div class="cs-pager" id="fm-more" hidden><button class="btn" id="fm-moreb" type="button">Show more</button></div>';
    loadHints(); loadList(); }
  async function loadHints() {
    var r = await rpc("family_hints"); if (st.view !== "list" || !$("fm-hints")) return;
    if (r.error) { if (FC.isMissing(r.error)) failure(r.error); return; }
    var hs = (r.data && r.data.hints) || []; st.hints = hs.length; st.hintData = hs;
    $("fm-hints").innerHTML = (hs.length && !st.q) ? '<div class="fm-hints"><h3>Possibly the same family</h3><p class="cs-note" style="margin:0 0 8px">These families share a parent’s phone number. Nothing is merged unless you confirm.</p>' +
      hs.map(function (h, i) {
        return '<div class="fm-hint"><div class="fm-hint-t">' + esc(FC.hintText(h)) + '</div><div class="fm-hint-s">' +
          h.families.map(function (f) { return esc(f.name) + (f.students.length ? ' (' + esc(f.students.join(", ")) + ')' : ''); }).join(" · ") + '</div>' +
          '<div class="row"><button class="btn btn-primary" type="button" data-hint-merge="' + i + '">Review and merge</button><button class="btn" type="button" data-hint-no="' + i + '">Not the same</button></div></div>';
      }).join("") + '</div>' : "";
  }
  async function refreshHintCount() { var r = await rpc("family_hints"); st.hints = r.error ? 0 : ((r.data && r.data.hints) || []).length; if (hooks.onHints) hooks.onHints(st.hints); }
  function famRow(f) {
    var sub = (f.students || []).map(function (s) { return s.name; }).join(", ");
    var contact = [f.guardian_name, f.guardian_phone].filter(Boolean).join(" · ");
    if (f.merged_into) return '<button type="button" class="cs-row fm-merged" data-fam="' + esc(f.merged_into) + '" aria-label="' + esc(f.name + ". " + FC.mergedNote(f) + ". Open the family it joined") + '"><span class="cs-av" aria-hidden="true">' + esc(window.CentreStudentsCore ? CentreStudentsCore.initials(f.name) : "F") + '</span>' +
      '<span class="cs-main"><span class="cs-name">' + esc(f.name) + '</span><span class="cs-sub">' + esc(FC.mergedNote(f)) + ' · read only</span></span><span class="cs-tags"><span class="cs-chip">Merged</span></span>' +
      '<svg class="cs-chev" width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" aria-hidden="true"><path d="m9 18 6-6-6-6"/></svg></button>';
    return '<button type="button" class="cs-row" data-fam="' + esc(f.id) + '"><span class="cs-av" aria-hidden="true">' + esc(window.CentreStudentsCore ? CentreStudentsCore.initials(f.name) : "F") + '</span>' +
      '<span class="cs-main"><span class="cs-name">' + esc(f.name) + '</span><span class="cs-sub">' + esc(sub || "No students") + (contact ? " · " + esc(contact) : "") + '</span></span>' +
      '<span class="cs-tags">' + (f.possibly_same ? '<span class="cs-chip">Possibly the same</span>' : '') + '</span>' +
      '<svg class="cs-chev" width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" aria-hidden="true"><path d="m9 18 6-6-6-6"/></svg></button>';
  }
  async function loadList() {
    var mine = ++st.token;
    var r = await rpc("family_list", { p_q: st.q || null, p_page: 1, p_size: FC.PAGE_SIZE * st.page });
    if (mine !== st.token || st.view !== "list" || !$("fm-list")) return;
    if (r.error) return failure(r.error, "fm-count");
    var rows = r.data.rows || [], total = r.data.total || 0;
    $("fm-list").innerHTML = rows.length ? rows.map(famRow).join("") : '<div class="cs-empty"><h3>No families match</h3><p>Try a different name, student, parent or phone number.</p></div>';
    $("fm-count").textContent = total ? FC.plural(total, "family", "families") + (st.q ? " match" : "") : "";
    $("fm-more").hidden = rows.length >= total;
    $("fm-meta").textContent = r.data.hints ? FC.plural(r.data.hints, "possible match", "possible matches") : "";
  }

  // ---------------------------------------------------------------- family view
  async function openFamilyView(id, quiet) {
    build(); var r = await rpc("family_get", { p_household: id });
    if (r.error) {
      toast(FC.errorText(r.error), "err");
      if (st.view === "family") { st.view = "list"; st.fam = null; if ($("fm-sheet").classList.contains("on")) render(); }     // e.g. the family was removed when its last student left
      return;
    }
    st.view = "family"; st.fam = r.data.family; st.famData = r.data;
    if (!$("fm-sheet").classList.contains("on")) { $("fm-sheet").classList.add("on"); lock(true); }
    drawFamily(r.data); if (!quiet) $("fm-body").scrollTop = 0;
  }
  function drawFamily(d) {
    var f = d.family, gs = d.guardians || [], h = "";
    $("fm-title").textContent = f.name; $("fm-meta").textContent = FC.plural((f.students || []).length, "student", "students");
    h += '<button class="btn fm-back" type="button" id="fm-back">‹ All families</button>';
    if (d.hint) h += '<p class="cs-note fm-flag">Possibly the same family as another one. Check Families for the suggestion.</p>';
    h += '<div class="cs-h">Students</div>' + ((f.students || []).length ? (f.students || []).map(function (s) {
      return '<div class="fm-st"><span>' + esc(s.name) + (s.ended ? ' <span class="cs-chip">Ended</span>' : '') + '</span><button class="btn fm-sm" type="button" data-move="' + esc(s.id) + '" data-name="' + esc(s.name) + '">Move…</button></div>';
    }).join("") : '<p class="cs-note">No students in this family.</p>');
    h += '<div class="cs-h">Parents and guardians</div>' + (gs.length ? gs.map(function (c, i) {
      return '<div class="cs-card">' + (i === 0 && gs.length > 1 ? '<span class="main">Main contact</span>' : '') + '<b>' + esc(c.name || "") + '</b>' + (c.relation ? '<span class="rel">' + esc(c.relation) + '</span>' : '') +
        (c.billing_contact ? '<span class="rel fm-bill">Billing contact</span>' : '') + (c.phone ? '<span class="line">' + esc(c.phone) + '</span>' : '') + (c.email ? '<span class="line">' + esc(c.email) + '</span>' : '') + '</div>';
    }).join("") : '<p class="cs-note">No contact yet.</p>');
    h += '<div class="cs-h">Money held for this family</div><div class="cs-facts">' +
      '<div><span>Family credit</span><span>' + esc(FC.creditLine(f)) + '</span></div>' +
      '<div><span>Deposits held</span><span>' + esc(FC.money(f.deposits_held_cents)) + '</span></div>' +
      '<div><span>Unpaid invoices</span><span>' + f.open_invoices + '</span></div>' +
      (f.lesson_drafts ? '<div><span>Draft invoices</span><span>' + f.lesson_drafts + '</span></div>' : '') + '</div>';
    if ((d.absorbed || []).length) h += '<p class="cs-note" style="margin-top:8px">Includes ' + esc(d.absorbed.map(function (a) { return a.name; }).join(", ")) + ' (merged in).</p>';
    h += '<div class="cs-h">History</div>' + ((d.history || []).length ? '<div class="fm-hist">' + d.history.map(function (e) {
      return '<div class="fm-ev"><div><b>' + esc(FC.eventTitle(e)) + '</b><span class="fm-evd">' + esc(String(e.at || "").slice(0, 10)) + (FC.eventDetail(e) ? ' · ' + esc(FC.eventDetail(e)) : '') + '</span>' +
        (e.reason ? '<span class="fm-evr">“' + esc(e.reason) + '”</span>' : '') + '</div>' +
        (e.can_undo && e.household_id === f.id ? '<button class="btn fm-sm" type="button" data-undo="' + esc(e.id) + '">Split back…</button>' : '') + '</div>';
    }).join("") + '</div>' : '<p class="cs-note">No changes yet.</p>');
    h += '<div class="cs-acts"><button class="btn btn-primary" type="button" id="fm-merge">Merge with another family…</button>' +
      ((f.students || []).length > 1 ? '<button class="btn" type="button" id="fm-split">Split students into a new family…</button>' : '') +
      (f.credit_cents > 0 ? '<button class="btn" type="button" id="fm-credit">Move credit to another family…</button>' : '') +
      (gs.length ? '<button class="btn" type="button" id="fm-bill">Billing contacts…</button>' : '') + '</div>';
    $("fm-body").innerHTML = h;
  }

  // ---------------------------------------------------------------- picking another family (search, then choose)
  // onPick(family row). exclude = ids to hide.
  function pickFamily(title, exclude, onPick) {
    var q = "", seq = 0, rows = [];
    openDlg({ title: title, body: '<input class="cs-search" id="fm-pq" type="search" placeholder="Search family, student or parent" aria-label="Search families" autocomplete="off" maxlength="100"><div class="fm-pick" id="fm-pl"></div>', okText: "Close",
      onOk: async function () { closeDlg(); return null; },
      onBind: function (root) {
        var go = async function () {
          var mine = ++seq, r = await rpc("family_list", { p_q: q || null, p_page: 1, p_size: 100 });
          if (mine !== seq || !$("fm-pl")) return;
          if (r.error) { $("fm-dm").textContent = FC.errorText(r.error); return; }
          rows = (r.data.rows || []).filter(function (x) { return exclude.indexOf(x.id) < 0 && !x.merged_into; });      // B14-FIX: a merged-away family is never offered as a target
          $("fm-pl").innerHTML = rows.length ? rows.map(function (f) { return '<button type="button" class="fm-opt" data-pick="' + esc(f.id) + '"><b>' + esc(f.name) + '</b><span>' + esc((f.students || []).map(function (s) { return s.name; }).join(", ")) + '</span></button>'; }).join("") : '<p class="cs-note">No other family matches.</p>';
        };
        var t2; root.querySelector("#fm-pq").addEventListener("input", function (e) { clearTimeout(t2); t2 = setTimeout(function () { q = e.target.value.trim(); go(); }, 250); });
        root.addEventListener("click", function (e) { var b = e.target.closest("[data-pick]"); if (!b) return; var f = rows.filter(function (x) { return x.id === b.dataset.pick; })[0]; if (f) onPick(f); });
        go();
      } });
    $("fm-dok").hidden = true;
  }

  // ---------------------------------------------------------------- MOVE a student
  async function startMove(student, fromFamily) {
    pickFamily("Move " + student.name + " to…", [fromFamily || ""], async function (target) {
      var p = await rpc("family_move_preview", { p_students: [student.id], p_to: target.id });
      if (p.error) { $("fm-dm").textContent = FC.errorText(p.error); return; }
      openDlg({ title: "Move " + student.name + " to " + target.name + "?", body: lines(FC.moveLines(p.data, target.name)), okText: "Move", reason: "optional",
        onOk: async function (reason) {
          var r = await rpc("family_move_student", { p_student: student.id, p_to: target.id, p_reason: reason });
          if (r.error) return FC.errorText(r.error);
          changed(student.name + (r.data && r.data.changed === false ? " is already in " + target.name : " moved to " + target.name)); return null;
        } });
    });
  }

  // ---------------------------------------------------------------- MERGE
  async function startMerge(first, second) {
    var go = async function (other) {
      var a = await rpc("family_get", { p_household: first.id }), b = await rpc("family_get", { p_household: other.id });
      if (a.error || b.error) { toast(FC.errorText(a.error || b.error), "err"); return; }
      var pick = FC.suggestSurvivor(a.data.family, b.data.family), fa = a.data.family, fb = b.data.family;
      var draw = async function (keepId, absorbId) {
        var p = await rpc("family_merge_preview", { p_keep: keepId, p_absorb: absorbId });
        if (p.error) { $("fm-dm").textContent = FC.errorText(p.error); return; }
        var keepName = p.data.keep.name, absName = p.data.absorb.name;
        openDlg({ title: "Merge " + absName + " into " + keepName + "?", okText: "Merge families", reason: "required", disabled: !!p.data.blocker,
          body: '<fieldset class="fm-keep"><legend class="cs-h">Which name stays?</legend>' +
            '<label><input type="radio" name="fm-keep" value="' + esc(fa.id) + '"' + (keepId === fa.id ? ' checked' : '') + '> ' + esc(fa.name) + '</label>' +
            '<label><input type="radio" name="fm-keep" value="' + esc(fb.id) + '"' + (keepId === fb.id ? ' checked' : '') + '> ' + esc(fb.name) + '</label></fieldset>' +
            (p.data.blocker ? '<p class="err" role="alert">' + esc(p.data.blocker) + '</p>' : '') + lines(FC.mergeLines(p.data)) +
            '<p class="cs-note">Issued invoices, payments and credit notes already recorded keep their original family. You can split the merge back while nothing has been invoiced to the merged family.</p>',
          onBind: function (root) { root.addEventListener("change", function (e) { if (e.target.name === "fm-keep") draw(e.target.value, e.target.value === fa.id ? fb.id : fa.id); }); },
          onOk: async function (reason) {
            var r = await rpc("family_merge", { p_keep: keepId, p_absorb: absorbId, p_reason: reason, p_expect: { students: p.data.will_move.students, credit_cents: p.data.will_move.credit_cents } });
            if (r.error) return FC.errorText(r.error);
            st.fam = { id: keepId }; st.view = "family"; changed("Families merged"); return null;
          } });
      };
      draw(pick === "a" ? fa.id : fb.id, pick === "a" ? fb.id : fa.id);
    };
    if (second) go(second); else pickFamily("Merge " + first.name + " with…", [first.id], go);
  }

  // ---------------------------------------------------------------- SPLIT
  function startSplit(d) {
    var f = d.family, gs = d.guardians || [], name = FC.suggestName(f.students, gs);
    openDlg({ title: "Split " + f.name, okText: "Review", disabled: false,
      body: '<p class="cs-note" style="margin:0 0 8px">Choose the students who will form a new family. The others stay in ' + esc(f.name) + '.</p>' +
        '<div class="pick" id="fm-sp-st">' + (f.students || []).map(function (s) { return '<label><input type="checkbox" data-s="' + esc(s.id) + '"> ' + esc(s.name) + '</label>'; }).join("") + '</div>' +
        (gs.length ? '<div class="cs-h" style="margin-top:12px">Parents who go with them</div><div class="pick" id="fm-sp-g">' + gs.map(function (g) { return '<label><input type="checkbox" data-g="' + esc(g.id) + '"> ' + esc(g.name || "Contact") + (g.phone ? ' · ' + esc(g.phone) : '') + '</label>'; }).join("") + '</div>' : '') +
        '<div class="field" style="margin-top:12px"><label for="fm-sp-n">New family name</label><input id="fm-sp-n" type="text" maxlength="120" autocomplete="off" value="' + esc(name) + '"></div>',
      onOk: async function () {
        var sel = [].map.call(document.querySelectorAll("#fm-sp-st [data-s]:checked"), function (i) { return i.dataset.s; }),
            gsel = [].map.call(document.querySelectorAll("#fm-sp-g [data-g]:checked"), function (i) { return i.dataset.g; }), nm = $("fm-sp-n").value;
        var c = FC.checkSplit({ students: f.students, selected: sel, name: nm }); if (!c.ok) return c.error;
        var p = await rpc("family_move_preview", { p_students: sel, p_to: null }); if (p.error) return FC.errorText(p.error);
        openDlg({ title: "Create " + nm.trim() + "?", okText: "Split family", reason: "optional", body: lines(FC.moveLines(p.data, null)) + (gsel.length ? '<p class="cs-note">' + FC.plural(gsel.length, "contact goes", "contacts go") + ' with them.</p>' : '<p class="cs-note">No parent goes with them yet. Add one from the student’s Edit screen.</p>'),
          onOk: async function (reason) {
            var r = await rpc("family_split", { p_household: f.id, p_students: sel, p_guardians: gsel, p_name: nm.trim(), p_reason: reason });
            if (r.error) return FC.errorText(r.error);
            changed("New family created"); return null;
          } });
        return null;
      } });
  }

  // ---------------------------------------------------------------- BILLING CONTACTS (B14-FIX: the same flag the Email tab and WhatsApp read; none ticked = the first contact)
  function startBilling(d) {
    var f = d.family, gs = d.guardians || [];
    openDlg({ title: "Billing contacts · " + f.name, okText: "Save",
      body: '<p class="cs-note" style="margin:0 0 8px">Invoices and reminders go to the contacts you tick. If nobody is ticked they go to the first contact.</p>' +
        '<div class="pick" id="fm-bc">' + gs.map(function (g) { return '<label><input type="checkbox" data-g="' + esc(g.id) + '"' + (g.billing_contact ? ' checked' : '') + '> ' + esc(g.name || "Contact") + (g.relation ? ' (' + esc(g.relation) + ')' : '') + '</label>'; }).join("") + '</div>',
      onOk: async function () {
        var sel = [].map.call(document.querySelectorAll("#fm-bc [data-g]:checked"), function (i) { return i.dataset.g; });
        var r = await rpc("family_set_billing_contacts", { p_household: f.id, p_guardians: sel }); if (r.error) return FC.errorText(r.error);
        changed(sel.length ? "Billing contacts saved" : "Billing contact: the first contact"); return null;
      } });
  }

  // ---------------------------------------------------------------- SPLIT BACK a merge
  function startUndo(d, eventId) {
    var ev = (d.history || []).filter(function (e) { return e.id === eventId; })[0]; if (!ev) return;
    openDlg({ title: "Split the merge back?", okText: "Split back", reason: "required",
      body: lines([{ text: FC.plural(ev.students, "student", "students") + " and " + FC.plural(ev.guardians, "contact", "contacts") + " go back to the other family" }, { text: "Credit of " + FC.money(ev.cents || 0) + " goes back with them" }]) +
        '<p class="cs-note">Possible only while nothing has been invoiced, paid or changed for the merged family since. Issued invoices are never touched.</p>',
      onOk: async function (reason) {
        var r = await rpc("family_merge_undo", { p_event: eventId, p_reason: reason }); if (r.error) return FC.errorText(r.error);
        changed("Merge split back"); return null;
      } });
  }

  // ---------------------------------------------------------------- MOVE CREDIT
  function startCredit(d) {
    var f = d.family;
    pickFamily("Move credit from " + f.name + " to…", [f.id], function (target) {
      openDlg({ title: "Move credit to " + target.name, okText: "Move credit", reason: "required",
        body: '<p class="cs-note" style="margin:0 0 8px">' + esc(f.name) + ' holds ' + esc(FC.money(f.credit_cents)) + '. Credit already reserved for a refund can’t be moved.</p>' +
          '<div class="field"><label for="fm-amt">Amount (S$)</label><input id="fm-amt" type="text" inputmode="decimal" autocomplete="off" placeholder="e.g. 50.00"></div>',
        onOk: async function (reason) {
          var cents = FC.parseCents($("fm-amt").value); if (!cents) return "Enter an amount such as 50 or 50.00.";
          var r = await rpc("family_transfer_credit", { p_from: f.id, p_to: target.id, p_cents: cents, p_reason: reason }); if (r.error) return FC.errorText(r.error);
          changed(FC.money(cents) + " moved to " + target.name); return null;
        } });
    });
  }

  // ---------------------------------------------------------------- clicks inside the sheet
  function onBody(e) {
    var t = e.target, b;
    if ((b = t.closest("[data-fam]"))) { openFamilyView(b.dataset.fam); return; }
    if (t.closest("#fm-back")) { st.view = "list"; st.fam = null; render(); return; }
    if (t.closest("#fm-moreb")) { st.page++; loadList(); return; }
    if ((b = t.closest("[data-hint-merge]"))) {
      var h = st.hintData[+b.dataset.hintMerge]; if (h && h.families.length >= 2) startMerge({ id: h.families[0].id, name: h.families[0].name }, { id: h.families[1].id, name: h.families[1].name });
      return;
    }
    if ((b = t.closest("[data-hint-no]"))) {
      var h2 = st.hintData[+b.dataset.hintNo]; if (!h2) return; b.disabled = true;
      rpc("family_dismiss_hint", { p_key: h2.key }).then(function (r) { if (r.error) { toast(FC.errorText(r.error), "err"); b.disabled = false; return; } toast("Hint hidden. It won’t come back for these families.", "ok"); refreshHintCount(); loadHints(); loadList(); });
      return;
    }
    if (!st.fam) return;
    if ((b = t.closest("[data-move]"))) { startMove({ id: b.dataset.move, name: b.dataset.name }, st.fam.id); return; }
    if ((b = t.closest("[data-undo]"))) { startUndo(st.famData, b.dataset.undo); return; }
    if (t.closest("#fm-merge")) startMerge({ id: st.fam.id, name: st.fam.name });
    else if (t.closest("#fm-split")) startSplit(st.famData);
    else if (t.closest("#fm-credit")) startCredit(st.famData);
    else if (t.closest("#fm-bill")) startBilling(st.famData);
  }

  window.CentreFamilies = {
    init: function (org, h) { orgId = org; hooks = h || {}; refreshHintCount(); },
    open: open,
    openFamily: function (id, trigger) { build(); opener = trigger || opener; openFamilyView(id); },
    openMove: function (student, familyId) { build(); startMove(student, familyId); },
    hintCount: function () { return st.hints; }
  };
})();
