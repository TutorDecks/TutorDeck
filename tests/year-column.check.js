// Browser check (v378): on the Ledger records table the year has its OWN column, between Student and Subject.
// Not part of CI: needs Playwright + `python3 tests/server.py 8765`.     node tests/year-column.check.js [screenshot-dir]
//   BASE=http://127.0.0.1:PORT/ points at another copy.
// Fake data (tests/supabase-stub-signed-in.js, patched here):
//   Wei Lin  lessons carry their own frozen year "Sec 3" (two subjects)   -> Year "Sec 3"
//   Jun Jie  lessons have NO level; the student is "P6"                   -> Year "P6" (falls back to the student's year)
//   Kai      lessons have NO level and the student has none either        -> Year "—"
// At 1100 px and 390 px, light and dark: header reads Date · Student · Year · Subject · Stream · Amount · Status, the Subject cell holds
// no year, the Year cell is plain text (no grey tag, no pill), the "All years" filter still narrows the rows, the detail sheet shows Year
// on its own line, and nothing scrolls sideways.
const { chromium } = require("playwright");
const fs = require("fs"), path = require("path");
const ROOT = path.resolve(__dirname, ".."), SC = process.argv[2] || null, BASE = process.env.BASE || "http://127.0.0.1:8765/";
if (SC) fs.mkdirSync(SC, { recursive: true });
let STUB = fs.readFileSync(path.join(ROOT, "tests/supabase-stub-signed-in.js"), "utf8");
STUB = STUB.replace("var DATA={", `lessons.forEach(function(l){
    if(l.student_id==="s1"){ l.subject="A-Math G3 + Physics G2"; l.level="Sec 3"; }
    if(l.student_id==="s2"||l.student_id==="s5"){ l.level=null; }
  });
  students.forEach(function(s){ if(s.id==="s5") s.level=""; });
  var DATA={`);
let fails = 0; const ok = (c, m) => { console.log((c ? "PASS " : "FAIL ") + m); if (!c) fails++; };
const UA = "Mozilla/5.0 (Linux; Android 14; SM-S928B) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Mobile Safari/537.36";
async function open(browser, w, dark) {
  const ctx = await browser.newContext({ viewport: { width: w, height: 915 }, deviceScaleFactor: 1, isMobile: w < 821, hasTouch: w < 821, userAgent: w < 821 ? UA : undefined });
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
  await page.route("**/assets/vendor/supabase-2.118.0.js", (r) => r.fulfill({ body: STUB, contentType: "application/javascript" }));
  return { ctx, page, errs };
}
const noSideScroll = (page) => page.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth + 1);

(async () => {
  const browser = await chromium.launch();
  for (const [w, dark] of [[1100, false], [390, false], [390, true], [1100, true]]) {
    const tag = w + (dark ? "/dark" : "") + ": ", phone = w < 821;
    const { ctx, page, errs } = await open(browser, w, dark);
    await page.goto(BASE + "ledger.html"); await page.waitForSelector("#seg-rec"); await page.waitForTimeout(400);
    await page.locator("#seg-rec").click(); await page.waitForSelector("#month-body tr[data-lid]"); await page.waitForTimeout(300);
    // Show every lesson so the fake data's month boundaries don't matter.
    await page.evaluate(() => document.getElementById("p-all").click()); await page.waitForTimeout(300);

    const heads = await page.$$eval("#month-table thead th", (ths) => ths.map((t) => t.textContent.trim()).filter((t) => t && t !== "Actions"));
    ok(JSON.stringify(heads) === JSON.stringify(["Date", "Student", "Year", "Subject", "Stream", "Amount", "Status"]), tag + "header reads " + heads.join(" · "));
    const cells = await page.$$eval("#month-body tr[data-lid]", (trs) => trs.map((tr) => {
      const labels = [...tr.children].map((td) => td.getAttribute("data-label"));
      const y = tr.querySelector('td[data-label="Year"]'), s = tr.querySelector('td[data-label="Subject"]');
      return { name: tr.querySelector('td[data-label="Student"]').textContent.trim(), labels, year: y ? y.textContent.trim() : null,
               yearTag: y ? !!y.querySelector(".cls-yr,.cls-pill,.kind-tag,.badge") : null, yearMuted: y ? !!y.querySelector(".muted") : null,
               subj: s ? s.textContent.trim() : "", subjYr: s ? s.querySelectorAll(".cls-yr").length : -1 };
    }));
    ok(cells.length > 0, tag + cells.length + " record rows");
    ok(cells.every((c) => { const i = c.labels.indexOf("Year"); return i > 0 && c.labels[i - 1] === "Student" && c.labels[i + 1] === "Subject"; }), tag + "every row: Year cell sits between Student and Subject");
    ok(cells.every((c) => c.subjYr === 0 && !/\b(Sec|P|JC)\s?\d/.test(c.subj)), tag + "no Subject cell contains the year");
    ok(cells.every((c) => !c.yearTag), tag + "Year cell is plain text (no grey tag, no pill)");
    const by = (n) => cells.filter((c) => c.name === n);
    ok(by("Wei Lin").length && by("Wei Lin").every((c) => c.year === "Sec 3"), tag + "lesson's own year: Wei Lin → Sec 3");
    ok(by("Wei Lin").every((c) => c.subj.replace(/\s+/g, " ") === "A-Math, Physics"), tag + "Wei Lin Subject cell is subjects only: " + (by("Wei Lin")[0] || {}).subj);
    ok(by("Jun Jie").length && by("Jun Jie").every((c) => c.year === "P6"), tag + "fallback to the student's year: Jun Jie → P6");
    ok(by("Kai").length && by("Kai").every((c) => c.year === "—" && c.yearMuted), tag + "no year anywhere: Kai → — (muted, like an empty Stream)");
    // the Year cell on a phone card: hidden like Subject/Stream (the card stays Student · Amount / Date · Status); never glued to a subject
    if (phone) {
      const vis = await page.$eval('#month-body tr[data-lid] td[data-label="Year"]', (td) => getComputedStyle(td).display);
      ok(vis === "none", tag + "phone card: Year not crammed into the card (shown in the detail sheet)");
    } else {
      const ws = await page.$eval('#month-body tr[data-lid] td[data-label="Year"]', (td) => getComputedStyle(td).whiteSpace);
      ok(ws === "nowrap", tag + "Year cell does not wrap");
    }
    ok(await noSideScroll(page), tag + "records: no sideways scroll");
    // "All years" filter still works
    await page.evaluate(() => { const s = document.getElementById("rec-year"); s.value = "P6"; s.dispatchEvent(new Event("change")); });
    await page.waitForTimeout(200);
    const yrs = await page.$$eval('#month-body tr[data-lid] td[data-label="Year"]', (t) => [...new Set(t.map((x) => x.textContent.trim()))]);
    ok(JSON.stringify(yrs) === '["P6"]', tag + "year filter P6 leaves only P6 rows " + JSON.stringify(yrs));
    await page.evaluate(() => { const s = document.getElementById("rec-year"); s.value = ""; s.dispatchEvent(new Event("change")); });
    await page.waitForTimeout(200);
    // detail sheet: Year on its own labelled line
    await page.locator("#month-body tr[data-lid]").filter({ hasText: "Wei Lin" }).first().evaluate((e) => e.querySelector('td[data-label="Date"]').click());
    await page.waitForSelector("#rec-detail.on"); await page.waitForTimeout(200);
    const rows = await page.$$eval("#rd-body .rd-row", (rs) => rs.map((r) => [r.querySelector(".rd-k").textContent.trim(), r.querySelector(".rd-v").textContent.trim()]));
    const yr = rows.find((r) => r[0] === "Year"), sb = rows.find((r) => r[0] === "Subject");
    ok(yr && yr[1] === "Sec 3" && sb && !/Sec/.test(sb[1]), tag + "detail sheet: Year line \"" + (yr && yr[1]) + "\", Subject line \"" + (sb && sb[1]) + "\"");
    ok(await noSideScroll(page), tag + "detail sheet: no sideways scroll");
    if (SC) await page.screenshot({ path: path.join(SC, "w" + w + (dark ? "-dark" : "") + "-detail.png") });
    await page.evaluate(() => { document.getElementById("rec-detail").classList.remove("on"); document.body.classList.remove("sheet-lock"); });
    if (SC) await page.screenshot({ path: path.join(SC, "w" + w + (dark ? "-dark" : "") + "-records.png"), fullPage: true });
    ok(errs.length === 0, tag + "no script errors" + (errs.length ? " " + errs[0] : ""));
    await ctx.close();
  }
  await browser.close();
  console.log(fails ? fails + " FAILED" : "ALL PASS"); process.exit(fails ? 1 : 0);
})();
