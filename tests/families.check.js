// Browser check for the family tools in centre Students. Not part of CI: needs Playwright + `python3 tests/server.py 8765`.
//   node tests/families.check.js [screenshot-dir]
// The family_* functions are replaced by a small in-memory stand-in that follows the same rules (tests/sql/family_tools_test.sql proves the real ones).
const { chromium } = require("playwright");
const fs = require("fs"), path = require("path");
const ROOT = path.resolve(__dirname, ".."), SC = process.argv[2] || null, BASE = "http://127.0.0.1:8765/";
const STUB = fs.readFileSync(path.join(ROOT, "tests/supabase-stub-signed-in.js"), "utf8");
const STUB_PLUS = STUB + `;(function(){var o=window.supabase.createClient;window.supabase.createClient=function(){var c=o.apply(this,arguments);if(window.__override)window.__override(c);return c;};})();`;

let fails = 0; const ok = (c, m) => { console.log((c ? "PASS " : "FAIL ") + m); if (!c) fails++; };
const SOLO = { id: "s1", kind: "solo", trading_name: "Empty Shell" }, C = { id: "c1", kind: "centre", trading_name: "Demo Learning Centre" };
const M = (o, role, permissions) => ({ org_id: o.id, user_id: "u1", role, status: "active", permissions: permissions || [], organisations: o });

function override(cfg) {
  var TODAY = new Date().toISOString().slice(0, 10), n = 100;
  var F = [
    { id: "hA", name: "Lim Family", students: [{ id: "a1", name: "Ann Lim" }, { id: "a2", name: "Alan Lim" }], g: [{ id: "g1", name: "Mrs Lim", phone: "9123 4567", billing_contact: true }], credit: 2000, reserved: 500, dep: 0, open: 1, drafts: 1, merged: null },
    { id: "hB", name: "Tan Family", students: [{ id: "b1", name: "Ben Tan" }], g: [{ id: "g2", name: "Mr Tan", phone: "+65 9123 4567", billing_contact: true }], credit: 3000, dep: 12000, open: 0, drafts: 0, merged: null },
    { id: "hC", name: "Ong Family", students: [{ id: "c1", name: "Cara Ong" }], g: [{ id: "g3", name: "Mr Ong", phone: "8888 1111", billing_contact: false }], credit: 0, dep: 0, open: 0, drafts: 0, merged: null }
  ], EV = [], HINTS = [{ key: "k1", phone_end: "567", ids: ["hA", "hB"] }], DISMISSED = [];
  window.__calls = [];
  var live = () => F.filter((f) => !f.merged && f.students.length), byId = (id) => F.filter((f) => f.id === id)[0];
  var fam = (f) => ({ id: f.id, name: f.name, students: f.students.map((s) => Object.assign({ ended: false }, s)), guardians: f.g.length, billing_contacts: f.g.filter((g) => g.billing_contact).length, open_invoices: f.open, lesson_drafts: f.drafts, credit_cents: f.credit, credit_reserved_cents: f.reserved || 0, credit_free_cents: f.credit - (f.reserved || 0), deposits_held_cents: f.dep, merged_into: f.merged });
  var hints = () => HINTS.filter((h) => DISMISSED.indexOf(h.key) < 0 && h.ids.every((i) => !byId(i).merged && byId(i).students.length));
  var stuRow = (s, f) => ({ id: s.id, name: s.name, level: "Sec 2", end_date: null, ended: false, trial: false, household_id: f.id, household_name: f.name, guardian_name: (f.g[0] || {}).name, guardian_phone: (f.g[0] || {}).phone, guardians: f.g.length });
  function ev(kind, a, b, extra) { var e = Object.assign({ id: "ev" + (++n), kind: kind, at: TODAY + "T10:00:00Z", household_id: a, other_household_id: b, reason: null, students: 0, guardians: 0, cents: null, undone: false, can_undo: kind === "merge" }, extra); EV.push(e); return e; }
  function res(d, e) { return Promise.resolve({ data: d || null, error: e ? (typeof e === "string" ? { message: e } : e) : null }); }
  window.__override = function (c) {
    var from = c.from.bind(c), rpc = c.rpc.bind(c);
    c.rpc = function (nm, a) {
      window.__calls.push([nm, a]);
      if (nm === "staff_home") return res({ org_id: "c1", org_name: "Demo Learning Centre", status: "active", today: TODAY, can: { students: true, timetable: false, charges: false } });
      if (nm === "staff_students") { var rows = []; live().forEach((f) => f.students.forEach((s) => rows.push(stuRow(s, f)))); rows.sort((x, y) => x.name.localeCompare(y.name));
        return res({ org_id: "c1", today: TODAY, filter: "active", page: 1, size: 25, total: rows.length, counts: { active: rows.length, ended: 0, trial: 0, all: rows.length }, rows: rows }); }
      if (nm === "staff_student") { var f0 = F.filter((f) => f.students.some((s) => s.id === a.p_student))[0], s0 = f0.students.filter((s) => s.id === a.p_student)[0];
        return res({ id: s0.id, org_id: "c1", name: s0.name, level: "Sec 2", notes: null, end_date: null, ended: false, created_at: TODAY, today: TODAY, trial: false, household: { id: f0.id, name: f0.name }, guardians: f0.g,
          siblings: f0.students.filter((x) => x.id !== s0.id).map((x) => ({ id: x.id, name: x.name, level: "Sec 2", ended: false })), subjects: ["Math"], next_lessons: [] }); }
      if (/^staff_/.test(nm)) return rpc(nm, a);
      if (!/^family_/.test(nm)) return rpc(nm, a);
      if (cfg.error) return res(null, cfg.error);
      if (nm === "family_hints") return res({ today: TODAY, hints: hints().map((h) => ({ key: h.key, phone_end: h.phone_end, families: h.ids.map((i) => ({ id: i, name: byId(i).name, students: byId(i).students.map((s) => s.name) })) })) });
      if (nm === "family_set_billing_contacts") { var bf = byId(a.p_household); if (!bf) return res(null, "NOT_FOUND"); bf.g.forEach((g) => { g.billing_contact = a.p_guardians.indexOf(g.id) >= 0; }); return res({ household_id: bf.id, changed: 1, guardians: [] }); }
      if (nm === "family_dismiss_hint") { DISMISSED.push(a.p_key); return res({ dismissed: true }); }
      if (nm === "family_list") { var q = (a.p_q || "").toLowerCase(), hs = hints(), m = F.filter((f) => f.merged || f.students.length).filter((f) => !q || (f.name + f.students.map((s) => s.name).join(" ") + f.g.map((g) => g.name + g.phone).join(" ")).toLowerCase().includes(q));
        return res({ org_id: "c1", today: TODAY, page: 1, size: a.p_size, total: m.length, hints: hs.length, rows: m.map((f) => ({ id: f.id, name: f.name, students: f.students, guardian_name: (f.g[0] || {}).name, guardian_phone: (f.g[0] || {}).phone, guardians: f.g.length, possibly_same: hs.some((h) => h.ids.indexOf(f.id) >= 0), merged_into: f.merged, merged_into_name: f.merged ? byId(f.merged).name : null })) }); }
      if (nm === "family_get") { var f1 = byId(a.p_household); if (!f1) return res(null, "NOT_FOUND");
        return res({ today: TODAY, family: fam(f1), guardians: f1.g, absorbed: F.filter((x) => x.merged === f1.id).map((x) => ({ id: x.id, name: x.name })), hint: hints().some((h) => h.ids.indexOf(f1.id) >= 0),
          history: EV.filter((e) => e.household_id === f1.id || e.other_household_id === f1.id).slice().reverse() }); }
      if (nm === "family_merge_preview") { var k = byId(a.p_keep), ab = byId(a.p_absorb), ck = fam(k), ca = fam(ab);
        return res({ today: TODAY, keep: ck, absorb: ca, blocker: null, will_move: { students: ca.students.length, guardians: ca.guardians, billing_contacts: ca.billing_contacts, billing_contact_names: byId(a.p_absorb).g.filter((g) => g.billing_contact).map((g) => g.name), keep_billing_contact_names: byId(a.p_keep).g.filter((g) => g.billing_contact).map((g) => g.name), credit_cents: ca.credit_cents, deposits_held_cents: ca.deposits_held_cents, open_invoices: ca.open_invoices },
          after: { students: ck.students.length + ca.students.length, credit_cents: ck.credit_cents + ca.credit_cents, deposits_held_cents: ck.deposits_held_cents + ca.deposits_held_cents, billing_contacts: 2 }, impacts: { drafts_to_void: k.drafts + ab.drafts } }); }
      if (nm === "family_merge") { if (!a.p_reason || !a.p_reason.trim()) return res(null, "REASON_REQUIRED: say why"); var kk = byId(a.p_keep), aa = byId(a.p_absorb);
        var e = ev("merge", kk.id, aa.id, { reason: a.p_reason, students: aa.students.length, guardians: aa.g.length, cents: aa.credit, moved: aa.students.slice(), movedg: aa.g.slice() });
        kk.students = kk.students.concat(aa.students); kk.g = kk.g.concat(aa.g); kk.credit += aa.credit; kk.dep += aa.dep; aa.students = []; aa.g = []; aa.credit = 0; aa.merged = kk.id; return res({ event_id: e.id, household_id: kk.id }); }
      if (nm === "family_merge_undo") { var me = EV.filter((e) => e.id === a.p_event)[0]; if (!me) return res(null, "NOT_FOUND"); if (cfg.blockUndo) return res(null, "UNDO_BLOCKED: the merged family was invoiced");
        var k2 = byId(me.household_id), a2 = byId(me.other_household_id); k2.students = k2.students.filter((s) => !me.moved.some((m) => m.id === s.id)); a2.students = me.moved; a2.g = me.movedg; k2.g = k2.g.filter((g) => !me.movedg.some((m) => m.id === g.id));
        k2.credit -= me.cents; a2.credit = me.cents; a2.merged = null; me.undone = true; me.can_undo = false; ev("merge_undo", k2.id, a2.id, { students: me.students }); return res({ household_id: a2.id }); }
      if (nm === "family_move_preview") { var sl = []; F.forEach((f) => f.students.forEach((s) => { if (a.p_students.indexOf(s.id) >= 0) sl.push({ id: s.id, name: s.name, household_id: f.id }); }));
        return res({ today: TODAY, students: sl, from: [], to: a.p_to ? fam(byId(a.p_to)) : null, impacts: { drafts_to_void: 1, issued_invoices_stay: 2, deposits_stay_cents: 0, other_drafts_left: 0 } }); }
      if (nm === "family_move_student") { var src = F.filter((f) => f.students.some((s) => s.id === a.p_student))[0], tgt = byId(a.p_to), st = src.students.filter((s) => s.id === a.p_student)[0];
        if (src === tgt) return res({ changed: false }); src.students = src.students.filter((s) => s !== st); tgt.students.push(st); ev("move", src.id, tgt.id, { reason: a.p_reason, students: 1 }); return res({ changed: true, old_family_removed: !src.students.length }); }
      if (nm === "family_split") { var o = byId(a.p_household), mv = o.students.filter((s) => a.p_students.indexOf(s.id) >= 0); o.students = o.students.filter((s) => a.p_students.indexOf(s.id) < 0);
        var mg = o.g.filter((g) => a.p_guardians.indexOf(g.id) >= 0); o.g = o.g.filter((g) => a.p_guardians.indexOf(g.id) < 0); var nf = { id: "hN" + (++n), name: a.p_name, students: mv, g: mg, credit: 0, dep: 0, open: 0, drafts: 0, merged: null }; F.push(nf);
        ev("split", o.id, nf.id, { students: mv.length, guardians: mg.length, reason: a.p_reason }); return res({ household_id: nf.id }); }
      if (nm === "family_transfer_credit") { var fr = byId(a.p_from), to = byId(a.p_to); if (a.p_cents > fr.credit) return res(null, "CREDIT_SHORT: no"); fr.credit -= a.p_cents; to.credit += a.p_cents; ev("credit_transfer", fr.id, to.id, { cents: a.p_cents, reason: a.p_reason }); return res({ cents: a.p_cents }); }
      return rpc(nm, a);
    };
    c.from = function (t) {
      if (t !== "memberships") return from(t);
      var o = {}; ["select", "eq", "order", "neq", "in", "is", "limit"].forEach(function (m) { o[m] = function () { return o; }; });
      o.maybeSingle = o.single = function () { return Promise.resolve({ data: cfg.members[0] || null, error: null }); };
      o.then = function (r, j) { return Promise.resolve({ data: cfg.members, error: null }).then(r, j); };
      return o;
    };
  };
}
async function open(browser, cfg, opt) {
  opt = opt || {};
  const ctx = await browser.newContext({ viewport: opt.phone ? { width: 390, height: 780 } : { width: 1280, height: 800 } });
  await ctx.addInitScript((t) => { try { if (t) localStorage.setItem("td_theme", t); } catch (e) {} }, opt.dark ? "dark" : "");
  await ctx.route(/^(?!http:\/\/127\.0\.0\.1).*/, (r) => r.abort());
  const page = await ctx.newPage(), errs = [];
  page.on("pageerror", (e) => errs.push(String(e)));
  page.on("console", (m) => { if (m.type() === "error" && !/Failed to load resource|net::ERR/.test(m.text())) errs.push(m.text()); });
  await page.route("**/assets/vendor/supabase-2.118.0.js", (r) => r.fulfill({ body: STUB_PLUS, contentType: "application/javascript" }));
  await page.addInitScript(override, cfg);
  return { ctx, page, errs };
}
const calls = (page, nm) => page.evaluate((n) => window.__calls.filter((c) => c[0] === n).map((c) => c[1]), nm);
const dlgClosed = (page) => page.waitForFunction(() => !document.getElementById("fm-dlg").classList.contains("on"));
const body = (page) => page.locator("#fm-body").innerText();
const noScroll = (page) => page.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth + 1);

(async () => {
  const browser = await chromium.launch();
  for (const mode of ["desktop", "phone", "dark"]) {
    const phone = mode === "phone", tag = mode + ": ";
    const { ctx, page, errs } = await open(browser, { members: [M(SOLO, "owner"), M(C, "staff", ["manage_students"])] }, { phone, dark: mode === "dark" });
    await page.goto(BASE + "centre-students?id=c1"); await page.waitForSelector(".cs-row");
    ok(/Families/.test(await page.locator("#cs-families").innerText()), tag + "the page has a Families button");
    await page.waitForFunction(() => !document.getElementById("cs-fam-n").hidden);
    ok((await page.locator("#cs-fam-n").innerText()) === "1 possible match", tag + "(B13) the badge says what it counts: \"1 possible match\", not just a number");
    // ---- the Families view, hints
    await page.click("#cs-families"); await page.waitForSelector("#fm-sheet.on .cs-row");
    ok(await page.locator("#fm-list .cs-row").count() === 3, tag + "three families listed");
    ok(/Possibly the same family/.test(await body(page)) && /ending …567/.test(await body(page)) && !/9123/.test(await page.locator("#fm-hints").innerText()), tag + "the hint shows only the last three digits");
    ok(await page.locator("#fm-list .cs-chip", { hasText: "Possibly the same" }).count() === 2, tag + "the two families carry the chip");
    await page.fill("#fm-q", "ong"); await page.waitForFunction(() => document.querySelectorAll("#fm-list .cs-row").length === 1);
    ok(await page.locator("#fm-hints .fm-hint").count() === 0, tag + "searching hides the hint block");
    await page.fill("#fm-q", ""); await page.waitForFunction(() => document.querySelectorAll("#fm-list .cs-row").length === 3);
    if (SC) await page.screenshot({ path: path.join(SC, "families-list-" + mode + ".png") });
    // ---- dismiss then (page reload keeps the model) bring it back? the stub keeps it dismissed; test dismiss in the phone run only
    // ---- merge from the hint
    await page.click("[data-hint-merge]"); await page.waitForSelector("#fm-dlg.on");
    ok(/Merge .* into Lim Family\?/.test(await page.locator("#fm-dt").innerText()), tag + "the bigger family (Lim, two students) is suggested to survive");
    const dtxt = await page.locator("#fm-db").innerText();
    ok(/1 student \(Ben Tan\) moves to Lim Family/.test(dtxt) && /S\$30\.00 is added to S\$20\.00, giving S\$50\.00/.test(dtxt) && /Deposits held S\$120\.00/.test(dtxt) && /draft invoice/.test(dtxt), tag + "the confirmation lists students, credit, deposits and drafts");
    ok(/Billing contact Mr Tan keeps the billing flag and sits next to Mrs Lim/.test(dtxt), tag + "(B13) the confirmation names the billing contacts that move");
    if (SC) await page.screenshot({ path: path.join(SC, "merge-confirm-" + mode + ".png") });
    await page.click("#fm-dok"); ok(/Say why/.test(await page.locator("#fm-dm").innerText()), tag + "a merge without a reason is refused before the call");
    ok((await calls(page, "family_merge")).length === 0, tag + "no merge call was made");
    await page.fill("#fm-reason", "Same household, entered twice"); await page.click("#fm-dok");
    await dlgClosed(page); await page.waitForFunction(() => /Includes Tan Family/.test(document.querySelector("#fm-body").textContent));
    const mc = (await calls(page, "family_merge"))[0];
    ok(mc.p_keep === "hA" && mc.p_absorb === "hB" && mc.p_reason === "Same household, entered twice" && mc.p_expect.credit_cents === 3000 && mc.p_expect.students === 1, tag + "one merge call with the reason and what the screen showed");
    const ft = await body(page);
    ok(/Ben Tan/.test(ft) && /S\$50\.00/.test(ft) && /S\$120\.00/.test(ft) && /Families merged/.test(ft) && /Same household, entered twice/.test(ft), tag + "the merged family shows Ben, the summed credit, the deposit and the history with the reason");
    ok(await page.locator("[data-undo]").count() === 1, tag + "the merge can be split back");
    ok(/Family credit\s*S\$50\.00 \(S\$45\.00 free: S\$5\.00 reserved by an approved refund\)/.test(ft.replace(/\s+/g, " ")) || /S\$50\.00 \(S\$45\.00 free: S\$5\.00 reserved by an approved refund\)/.test(ft), tag + "(B13) the card says how much of the credit is free and why the rest is not");
    await page.click("#fm-back"); await page.waitForFunction(() => /Merged into Lim Family/.test(document.querySelector("#fm-list").innerText));
    ok(/Tan Family[\s\S]*Merged into Lim Family · read only/.test(await page.locator("#fm-list").innerText()), tag + "(B13) the family merged away is listed as \"Merged into Lim Family\" (read only)");
    await page.click("#fm-list .fm-merged"); await page.waitForFunction(() => /Includes Tan Family/.test(document.querySelector("#fm-body").textContent));
    ok(true, tag + "(B13) tapping it opens the family it joined");
    if (SC) await page.screenshot({ path: path.join(SC, "family-" + mode + ".png") });
    // ---- split back
    await page.click("[data-undo]"); await page.waitForSelector("#fm-dlg.on");
    await page.click("#fm-dok"); ok(/Say why/.test(await page.locator("#fm-dm").innerText()), tag + "splitting back needs a reason");
    await page.fill("#fm-reason", "They are two families"); await page.click("#fm-dok");
    await dlgClosed(page); await page.waitForFunction(() => /Merge split back/.test(document.querySelector("#fm-body").textContent));
    ok(/Families merged \(split back later\)/.test(await body(page)) && await page.locator("[data-undo]").count() === 0, tag + "the history marks the merge as split back; no second undo");
    // ---- split a family: Lim into Ann + Alan
    await page.click("#fm-split"); await page.waitForSelector("#fm-dlg.on");
    await page.click("#fm-ok-x", { timeout: 300 }).catch(() => {});
    await page.click("#fm-dok"); ok(/Choose the students/.test(await page.locator("#fm-dm").innerText()), tag + "split needs someone chosen");
    await page.check('#fm-sp-st [data-s="a1"]'); await page.check('#fm-sp-st [data-s="a2"]'); await page.click("#fm-dok");
    ok(/at least one student/i.test(await page.locator("#fm-dm").innerText()), tag + "splitting everyone out is refused");
    await page.uncheck('#fm-sp-st [data-s="a2"]'); await page.fill("#fm-sp-n", "Ann (new family)"); await page.click("#fm-dok");
    await page.waitForFunction(() => /Create Ann \(new family\)\?/.test(document.querySelector("#fm-dt").textContent));
    await page.click("#fm-dok"); await dlgClosed(page);
    const sp = (await calls(page, "family_split"))[0];
    ok(sp.p_household === "hA" && sp.p_students.length === 1 && sp.p_students[0] === "a1" && sp.p_name === "Ann (new family)", tag + "the split call names the students and the new family");
    ok(await noScroll(page), tag + "no sideways scroll in the Families view");
    await page.click("#fm-x");
    // ---- from a student's sheet: the family chip and Move
    await page.locator(".cs-row", { hasText: "Alan Lim" }).click(); await page.waitForSelector("#cs-sheet.on");
    ok(await page.locator("#cs-sb .fm-chip").count() === 1 && /Lim Family/.test(await page.locator("#cs-sb .fm-chip").innerText()), tag + "the student sheet shows the family as a tappable chip");
    await page.click("#cs-movefam"); await page.waitForSelector("#fm-dlg.on .fm-opt");
    ok(await page.locator("#fm-dlg .fm-opt", { hasText: "Lim Family" }).count() === 0, tag + "the family they are in is not offered");
    await page.locator("#fm-dlg .fm-opt", { hasText: "Ong Family" }).click(); await page.waitForFunction(() => /Move Alan Lim to Ong Family\?/.test(document.querySelector("#fm-dt").textContent));
    ok(/2 issued invoices stay with the old family, unchanged/.test(await page.locator("#fm-db").innerText()), tag + "the move says issued invoices stay put");
    await page.fill("#fm-reason", "Lives with grandparents"); await page.click("#fm-dok"); await dlgClosed(page);
    await page.waitForFunction(() => /Ong Family/.test(document.querySelector("#cs-sb").textContent));
    const mv = (await calls(page, "family_move_student"))[0];
    ok(mv.p_student === "a2" && mv.p_to === "hC" && mv.p_reason === "Lives with grandparents", tag + "one move call with the reason");
    ok(await noScroll(page), tag + "no sideways scroll on the student sheet");
    if (SC) await page.screenshot({ path: path.join(SC, "student-sheet-" + mode + ".png") });
    // ---- the chip opens the family
    await page.click("#cs-sb .fm-chip"); await page.waitForSelector("#fm-sheet.on #fm-back");
    ok(/Alan Lim/.test(await body(page)) && /Cara Ong/.test(await body(page)), tag + "the chip opens the family with both students");
    // ---- credit transfer
    await page.click("#fm-back"); await page.locator("#fm-list .cs-row", { hasText: "Tan Family" }).count();
    ok(errs.length === 0, tag + "no console errors " + errs.join("|"));
    await ctx.close();
  }
  // hint dismissal, and an undo the database refuses
  { const { ctx, page } = await open(browser, { members: [M(SOLO, "owner"), M(C, "owner")], blockUndo: true });
    await page.goto(BASE + "centre-students?id=c1"); await page.waitForSelector(".cs-row"); await page.click("#cs-families"); await page.waitForSelector("#fm-hints .fm-hint");
    await page.click("[data-hint-no]"); await page.waitForFunction(() => !document.querySelector("#fm-hints .fm-hint"));
    ok((await calls(page, "family_dismiss_hint"))[0].p_key === "k1", "dismissing a hint sends its key and hides it");
    await page.waitForFunction(() => document.getElementById("cs-fam-n").hidden); ok(true, "the badge goes away");
    await page.locator("#fm-list .cs-row", { hasText: "Lim Family" }).click(); await page.waitForSelector("#fm-merge");
    await page.click("#fm-merge"); await page.waitForSelector("#fm-dlg .fm-opt"); await page.locator("#fm-dlg .fm-opt", { hasText: "Tan Family" }).click();
    await page.waitForFunction(() => /Merge .* into/.test(document.querySelector("#fm-dt").textContent)); await page.fill("#fm-reason", "same family"); await page.click("#fm-dok");
    await page.waitForSelector("[data-undo]"); await page.click("[data-undo]"); await page.fill("#fm-reason", "oops"); await page.click("#fm-dok");
    await page.waitForFunction(() => /can’t be split back/.test(document.querySelector("#fm-dm").textContent)); ok(true, "a refused split-back is explained in plain words and the dialog stays open");
    // credit transfer
    await page.click("#fm-dc"); await page.click("#fm-credit"); await page.waitForSelector("#fm-dlg .fm-opt"); await page.locator("#fm-dlg .fm-opt", { hasText: "Ong Family" }).click();
    await page.waitForSelector("#fm-amt"); await page.fill("#fm-amt", "abc"); await page.fill("#fm-reason", "Paid for the wrong child"); await page.click("#fm-dok");
    ok(/Enter an amount/.test(await page.locator("#fm-dm").innerText()), "a bad amount is caught"); await page.fill("#fm-amt", "10"); await page.click("#fm-dok"); await dlgClosed(page);
    const tr = (await calls(page, "family_transfer_credit"))[0]; ok(tr.p_cents === 1000 && tr.p_to === "hC" && tr.p_reason === "Paid for the wrong child", "the credit move sends cents and the reason");
    await ctx.close(); }
  // B14-FIX F3 + F6: billing contacts from the Families card; a merged-away family is not offered as a merge target
  for (const dark of [false, true]) { const tag = "billing + merged picker " + (dark ? "dark" : "light") + ": ";
    const { ctx, page, errs } = await open(browser, { members: [M(SOLO, "owner"), M(C, "owner")] }, { phone: true, dark });
    await page.goto(BASE + "centre-students?id=c1"); await page.waitForSelector(".cs-row"); await page.click("#cs-families"); await page.waitForSelector("#fm-list .cs-row");
    await page.locator("#fm-list .cs-row", { hasText: "Lim Family" }).click(); await page.waitForSelector("#fm-bill");
    ok(await page.locator(".fm-bill").count() === 1, tag + "the card shows Mrs Lim as the billing contact");
    await page.click("#fm-bill"); await page.waitForSelector("#fm-bc input");
    ok(await page.locator("#fm-bc input").count() === 1 && await page.locator("#fm-bc input").isChecked(), tag + "the dialog lists the contacts, the billing one ticked");
    await page.locator("#fm-bc input").uncheck(); await page.click("#fm-dok"); await dlgClosed(page);
    const bc = (await calls(page, "family_set_billing_contacts"))[0]; ok(bc && bc.p_household === "hA" && Array.isArray(bc.p_guardians) && bc.p_guardians.length === 0, tag + "it sends the family and the chosen contacts (none = the first contact)");
    await page.waitForFunction(() => document.querySelectorAll(".fm-bill").length === 0); ok(true, tag + "the card no longer shows a billing contact");
    // merge Lim + Tan, then try to merge Ong: Tan (merged away) is not offered
    await page.click("#fm-merge"); await page.waitForSelector("#fm-dlg .fm-opt"); await page.locator("#fm-dlg .fm-opt", { hasText: "Tan Family" }).click();
    await page.waitForFunction(() => /Merge .* into/.test(document.querySelector("#fm-dt").textContent)); await page.fill("#fm-reason", "same family"); await page.click("#fm-dok"); await dlgClosed(page);
    await page.click("#fm-back"); await page.locator("#fm-list .cs-row", { hasText: "Ong Family" }).click(); await page.waitForSelector("#fm-merge"); await page.click("#fm-merge"); await page.waitForSelector("#fm-dlg .fm-opt");
    const offered = (await page.locator("#fm-dlg .fm-opt").allInnerTexts()).join("|");
    ok(/Lim Family/.test(offered) && !/Tan Family/.test(offered), tag + "the merge picker offers live families only (" + offered.replace(/\s+/g, " ") + ")");
    ok(await page.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth + 1), tag + "no sideways scroll at 390px");
    ok(errs.length === 0, tag + "no console errors " + errs.join("|")); await ctx.close(); }
  // migration missing: a plain message, and the page still works
  { const { ctx, page } = await open(browser, { members: [M(SOLO, "owner"), M(C, "owner")], error: { code: "PGRST202", message: "Could not find the function" } });
    await page.goto(BASE + "centre-students?id=c1"); await page.waitForSelector(".cs-row"); await page.click("#cs-families"); await page.waitForFunction(() => /family_tools/.test(document.querySelector("#fm-body").textContent));
    ok(true, "migration missing: the Families view says which file to run"); await ctx.close(); }
  await browser.close();
  console.log(fails ? fails + " FAILED" : "all passed"); process.exit(fails ? 1 : 0);
})();
