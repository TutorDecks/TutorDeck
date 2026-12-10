// Browser check: a student with SEVERAL subjects looks the same as one with a single subject (Year · Stream · Subject, solo).
// Not part of CI: needs Playwright + `python3 tests/server.py 8765`.     node tests/stream-look.check.js [screenshot-dir]
//   BASE=http://127.0.0.1:PORT/ points at another copy.
// Fake data (tests/supabase-stub-signed-in.js, patched here): Siti = ONE subject "Math" + stream G2, year Sec 2;
// Wei Lin = TWO subjects "A-Math G3 + Physics G2" (the text encoding, D8), year Sec 3.
// For every screen (Calendar tile + popover + phone agenda, Planner tile, student profile lessons + weekly slots, Ledger unpaid + records +
// detail sheet) at 1100 px and 390 px, light and dark: each stream is the SAME .cls-pill (identical computed style), each subject has its own pill,
// the year appears once in the grey .cls-yr style (Ledger records: in its own Year column instead, v378), nothing scrolls sideways. Screenshots go to the directory given.
const { chromium } = require("playwright");
const fs = require("fs"), path = require("path");
const ROOT = path.resolve(__dirname, ".."), SC = process.argv[2] || null, BASE = process.env.BASE || "http://127.0.0.1:8765/";
if (SC) fs.mkdirSync(SC, { recursive: true });
let STUB = fs.readFileSync(path.join(ROOT, "tests/supabase-stub-signed-in.js"), "utf8");
STUB = STUB.replace("var DATA={", `L("s1",wd(dow,0),"12:00","13:00","A-Math",70,false,"scheduled");   // a Wei Lin lesson TODAY, so the phone Day view (yesterday/today/tomorrow) always has both students, whatever weekday the test runs
  lessons.forEach(function(l){
    if(l.student_id==="s3"&&l.subject==="Math"){ l.stream="G2"; l.level="Sec 2"; }
    if(l.student_id==="s1"){ l.subject="A-Math G3 + Physics G2"; l.level="Sec 3"; }
  });
  slots.forEach(function(r){
    if(r.student_id==="s3"&&r.subject==="Math"){ r.stream="G2"; r.level="Sec 2"; }
    if(r.student_id==="s1"){ r.subject="A-Math G3 + Physics G2"; r.level="Sec 3"; }
  });
  var DATA={`);
const STUB_PLUS = STUB;
let fails = 0; const ok = (c, m) => { console.log((c ? "PASS " : "FAIL ") + m); if (!c) fails++; };
const UA = "Mozilla/5.0 (Linux; Android 14; SM-S928B) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Mobile Safari/537.36";
async function open(browser, w, dark) {
  const ctx = await browser.newContext({ viewport: { width: w, height: 915 }, deviceScaleFactor: 2, isMobile: w < 821, hasTouch: w < 821, userAgent: w < 821 ? UA : undefined });
  await ctx.addInitScript((d) => {
    try {
      localStorage.setItem("td_theme", d ? "dark" : "light");
      if (!localStorage.getItem("__seeded")) {
        localStorage.setItem("__seeded", "1"); var now = Date.now();
        localStorage.setItem("td:u1:role", JSON.stringify({ v: "solo", at: now }));
        localStorage.setItem("td:u1:orgs", JSON.stringify({ list: [{ id: "s1", kind: "solo", role: "owner", name: "Mei Tuition" }], at: now }));
        localStorage.setItem("td:u1:org_pick", "s1");
      }
    } catch (e) {}
  }, dark);
  await ctx.route(/^(?!http:\/\/127\.0\.0\.1).*/, (r) => r.abort());
  const page = await ctx.newPage(), errs = [];
  page.on("pageerror", (e) => errs.push(String(e)));
  await page.route("**/assets/vendor/supabase-2.118.0.js", (r) => r.fulfill({ body: STUB_PLUS, contentType: "application/javascript" }));
  return { ctx, page, errs };
}
const noSideScroll = (page) => page.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth + 1);
async function shotEl(loc, name) { if (SC) { await loc.scrollIntoViewIfNeeded(); await loc.screenshot({ path: path.join(SC, name + ".png") }); } }
async function shot(page, name, loc) { if (SC) await (loc || page).screenshot({ path: path.join(SC, name + ".png") }); }
// the look of one scope: pill styles, year styles, counts
const look = (scope) => scope.evaluate((root) => {
  const cs = (el) => { const c = getComputedStyle(el); return [c.fontFamily, c.fontSize, c.fontWeight, c.borderTopWidth, c.borderTopStyle, c.borderTopColor, c.borderTopLeftRadius, c.backgroundColor, c.color, c.paddingLeft, c.paddingRight, c.lineHeight].join("|"); };
  const pills = [...root.querySelectorAll(".cls-pill")], yrs = [...root.querySelectorAll(".cls-yr")], ones = [...root.querySelectorAll(".cls-one")];
  return { pills: pills.map(cs), pillText: pills.map((p) => p.textContent), yrs: yrs.map(cs), yrText: yrs.map((p) => p.textContent), ones: ones.length,
           pairs: ones.map((o) => [o.querySelector(".cls-sub,.cls-nm") ? o.querySelector(".cls-sub,.cls-nm").textContent : "", o.querySelector(".cls-pill") ? o.querySelector(".cls-pill").textContent : ""]) };
});
// same pill style everywhere (single vs several), year once
async function compare(tag, single, multi, wantYear) {
  const a = single.pills ? single : await look(single), b = multi.pills ? multi : await look(multi);
  ok(a.pills.length === 1 && a.pillText[0] === "G2", tag + ": single subject has ONE pill (G2)");
  ok(b.pills.length === 2 && b.pillText.join() === "G3,G2", tag + ": two subjects have TWO pills, G3 then G2");
  ok(JSON.stringify(b.pairs) === JSON.stringify([["A-Math", "G3"], ["Physics", "G2"]]), tag + ": each pill sits with its own subject " + JSON.stringify(b.pairs));
  ok(new Set([...a.pills, ...b.pills]).size === 1, tag + ": every pill has the identical computed style");
  if (wantYear) ok(a.yrs.length === 1 && b.yrs.length === 1 && a.yrs[0] === b.yrs[0], tag + ": the year appears once, in the same grey style, for both (" + a.yrText + " / " + b.yrText + ")");
  else ok(a.yrs.length === 0 && b.yrs.length === 0, tag + ": no year here (the header carries it)");
}

(async () => {
  const browser = await chromium.launch();
  for (const [w, dark] of [[1100, false], [390, false], [390, true], [1100, true]]) {
    const tag = w + (dark ? "/dark" : "") + ": ", file = "w" + w + (dark ? "-dark" : "");
    const { ctx, page, errs } = await open(browser, w, dark);
    const phone = w < 821;
    // ---- Calendar
    await page.goto(BASE + "calendar.html"); await page.waitForSelector(".cal-ev, .ag-row"); await page.waitForTimeout(400);
    const cal = async (sel, what, pop) => {
      const rows = page.locator(sel), wei = rows.filter({ hasText: "Wei Lin" }).first(), siti = rows.filter({ hasText: "Siti" }).filter({ has: page.locator(".cls-pill") }).first();
      if (await wei.count() && await siti.count()) {
        await compare(tag + "Calendar " + what, siti, wei, true);
        await shotEl(siti, file + "-calendar-" + what.split(" ")[0] + "-one-subject"); await shotEl(wei, file + "-calendar-" + what.split(" ")[0] + "-two-subjects");
        if (pop) {
          await wei.evaluate((e) => e.click()); await page.waitForTimeout(300);
          const pp = page.locator("#cal-pop, .cal-pop, .cp").first();
          if (await pp.count() && await pp.locator(".cls-pill").count()) { ok((await look(pp)).pills.length === 2, tag + "Calendar popover for the two-subject lesson shows two pills"); await shot(page, file + "-calendar-popover"); }
        }
      } else ok(false, tag + "Calendar " + what + ": found both students' lessons");
    };
    await cal(".cal-ev", "week tile", true);
    await shot(page, file + "-calendar-week");
    if (phone) {
      await page.locator("#cal-seg button", { hasText: "Day" }).click(); await page.waitForSelector(".cal-ev"); await page.waitForTimeout(500);
      await cal(".cal-ev", "day view tile (phone)", false);
      await shot(page, file + "-calendar-day");
    }
    ok(await noSideScroll(page), tag + "Calendar: no sideways scroll");
    // ---- Planner
    await page.goto(BASE + "planner.html"); await page.waitForSelector(".slot"); await page.waitForTimeout(400);
    const sl = page.locator(".slot");
    const pw = sl.filter({ hasText: "Wei Lin" }).first(), ps = sl.filter({ hasText: "Siti" }).first();
    await compare(tag + "Planner tile", ps, pw, true);
    await shotEl(ps, file + "-planner-one-subject"); await shotEl(pw, file + "-planner-two-subjects");
    await shot(page, file + "-planner");
    ok(await noSideScroll(page), tag + "Planner: no sideways scroll");
    // ---- Student profile
    for (const [id, nm] of [["s1", "Wei Lin"], ["s3", "Siti"]]) {
      await page.goto(BASE + "student.html?id=" + id); await page.waitForSelector("#p-lbody tr, .slotline"); await page.waitForTimeout(400);
      if (id === "s1") await shot(page, file + "-student-weilin"); else await shot(page, file + "-student-siti");
      ok(await noSideScroll(page), tag + "Student " + nm + ": no sideways scroll");
    }
    const lessonCell = async (id) => { await page.goto(BASE + "student.html?id=" + id); await page.waitForSelector("#p-lbody tr"); await page.waitForTimeout(300); return page.locator('#p-lbody tr td[data-label="Subject"]').filter({ has: page.locator(".cls-pill") }).first(); };
    const cs = await look(await lessonCell("s3")), cw = await look(await lessonCell("s1"));
    await compare(tag + "Student lesson list", cs, cw, true);
    const lines = async (id) => { await page.goto(BASE + "student.html?id=" + id); await page.waitForSelector(".slotline", { state: "attached" }); return page.locator(".slotline .slsub").filter({ has: page.locator(".cls-pill") }).first(); };
    const ss = await look(await lines("s3")), sw = await look(await lines("s1"));
    await compare(tag + "Student weekly slots", ss, sw, false);
    // ---- Ledger
    await page.goto(BASE + "ledger.html"); await page.waitForSelector("#seg-rec"); await page.waitForTimeout(400);
    await shot(page, file + "-ledger-outstanding");
    const lrows = page.locator(".lrow");
    if (await lrows.count()) { const u = await look(page.locator("#out-list, #l-list, main").first()); ok(u.pills.every((p) => p === u.pills[0]), tag + "Ledger outstanding: all pills share one style (" + u.pills.length + " pills)"); }
    await page.locator("#seg-rec").click(); await page.waitForTimeout(500);
    const rr = page.locator("#r-body tr, table tbody tr").filter({ hasText: "Wei Lin" }).first(), rs = page.locator("#r-body tr, table tbody tr").filter({ hasText: "Siti" }).filter({ has: page.locator(".cls-pill") }).first();
    if (await rr.count() && await rs.count()) {
      const a = await look(rs), b = await look(rr);
      ok(a.pills.length === 1 && b.pills.length === 2 && new Set([...a.pills, ...b.pills]).size === 1, tag + "Ledger records: one pill vs two, identical style");
      ok(a.yrs.length === 0 && b.yrs.length === 0, tag + "Ledger records: the year is not glued to the subject (own Year column, v378)");
      const yc = async (r) => (await r.locator('td[data-label="Year"]').textContent()).trim();
      ok(await yc(rs) === "Sec 2" && await yc(rr) === "Sec 3", tag + "Ledger records: Year column reads Sec 2 / Sec 3");
      await shot(page, file + "-ledger-records");
      await shotEl(rs, file + "-ledger-record-one-subject"); await shotEl(rr, file + "-ledger-record-two-subjects");
      await rr.evaluate((e) => e.click()); await page.waitForTimeout(300);
      await shot(page, file + "-ledger-detail");
    } else ok(false, tag + "Ledger records: rows for both students found");
    ok(await noSideScroll(page), tag + "Ledger: no sideways scroll");
    ok(errs.length === 0, tag + "no script errors" + (errs.length ? " " + errs[0] : ""));
    await ctx.close();
  }
  await browser.close();
  console.log(fails ? fails + " FAILED" : "ALL PASS"); process.exit(fails ? 1 : 0);
})();
