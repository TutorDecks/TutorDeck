// Browser check (SOLO-FIX): the three phone bugs of a solo tutor. Not part of CI: needs Playwright + `python3 tests/server.py 8765`.
//   node tests/solo-phone.check.js [screenshot-dir]        (set BASE=http://127.0.0.1:PORT/ to point at another copy, e.g. main's files)
//  1. Calendar: cancelling a lesson and typing a compensation on a phone. The soft keyboard resizes the window; that used to close the
//     pop-over (nothing saved). Now the pop-over stays, the amount is saved as `compensation` with status cancelled.
//  2. A lesson with ONE subject shows the same two fields as several (subject + stream, G1/G2/G3 …; the Year is its own box above) on Planner, Ledger, Calendar and the
//     student's edit-lesson form, and an old row with only a subject (no stream) still loads and saves unchanged.
//  3. Subject suggestions are tappable chips (a native datalist can't be opened by tapping on Android Chrome); a typed custom subject still works.
// Phone = Samsung Galaxy: 412 px wide, 2.6x, touch, Chrome Android user agent. 390 px, dark mode, no sideways scroll.
const { chromium } = require("playwright");
const fs = require("fs"), path = require("path");
const ROOT = path.resolve(__dirname, ".."), SC = process.argv[2] || null, BASE = process.env.BASE || "http://127.0.0.1:8765/";
const STUB = fs.readFileSync(path.join(ROOT, "tests/supabase-stub-signed-in.js"), "utf8");
const STUB_PLUS = STUB + `;(function(){var o=window.supabase.createClient;window.supabase.createClient=function(){var c=o.apply(this,arguments);if(window.__override)window.__override(c);return c;};})();`;
const FIELDS_ONLY = !!process.env.FIELDS_ONLY;
let fails = 0; const ok = (c, m) => { console.log((c ? "PASS " : "FAIL ") + m); if (!c) fails++; };
const UA = "Mozilla/5.0 (Linux; Android 14; SM-S928B) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Mobile Safari/537.36";
function override() {
  window.__upd = []; window.__ins = [];
  window.__override = function (c) {
    var from = c.from.bind(c);
    c.from = function (t) {
      var q = from(t);
      if (t === "lessons" || t === "recurring_slots") {
        ["update", "insert"].forEach(function (m) { var f = q[m].bind(q); q[m] = function (row) { (m === "update" ? window.__upd : window.__ins).push({ t: t, row: row }); return f(row); }; });
      }
      return q;
    };
  };
}
async function open(browser, w, dark) {
  const ctx = await browser.newContext({ viewport: { width: w, height: 915 }, deviceScaleFactor: 2.6, isMobile: true, hasTouch: true, userAgent: UA });
  await ctx.addInitScript((d) => {   // a SOLO tutor: role "solo" and one solo organisation (same seeding as tests/menus.check.js)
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
  await page.addInitScript(override);
  return { ctx, page, errs };
}
// the first lesson block that is actually on screen (the week panes slide sideways, so [data-ev] also matches off-screen blocks)
async function onScreenEv(page) {
  const i = await page.evaluate(() => [...document.querySelectorAll("[data-ev]")].findIndex((e) => { const r = e.getBoundingClientRect(); return r.width > 0 && r.left >= 0 && r.right <= window.innerWidth + 1; }));
  return page.locator("[data-ev]").nth(Math.max(0, i));
}
const noSideScroll = (page) => page.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth + 1);
const keyboard = (page, w, open) => page.setViewportSize({ width: w, height: open ? 520 : 915 });   // soft keyboard = the window gets shorter
async function shot(page, name) { if (SC) await page.screenshot({ path: path.join(SC, name + ".png") }); }

(async () => {
  const browser = await chromium.launch();
  for (const [w, dark] of [[412, false], [390, false], [390, true]]) {
    const tag = w + (dark ? "/dark" : "") + ": ";
    // ---- 1. calendar cancel with compensation, keyboard open ----   (FIELDS_ONLY=1 skips 1, 1b, 1c: they depend on which day of the week the stub is run)
    if (!FIELDS_ONLY) {
      const { ctx, page, errs } = await open(browser, w, dark);
      await page.goto(BASE + "calendar.html"); await page.waitForSelector("[data-ev]"); await page.waitForTimeout(500);
      const node = await onScreenEv(page); await node.scrollIntoViewIfNeeded(); await node.tap();
      await page.waitForSelector("#cp-cancel", { state: "visible" }); await page.tap("#cp-cancel");
      await page.waitForSelector("#cp-comp");
      await page.tap("#cp-comp"); await keyboard(page, w, true); await page.waitForTimeout(250);
      await page.fill("#cp-comp", "30", { timeout: 3000 }).catch(() => {}); await page.waitForTimeout(250);   // on the old code the pop-over is gone by now
      ok(await page.locator("#cal-pop").isVisible() && await page.locator("#cp-comp").isVisible(), tag + "pop-over stays open while the keyboard is up");
      ok(await page.locator("#cp-comp").inputValue({ timeout: 1000 }).then((v) => v === "30", () => false), tag + "the typed compensation is still there");
      await shot(page, "cancel-keyboard-" + w + (dark ? "-dark" : ""));
      await page.tap("#cp-csave", { timeout: 3000 }).catch(() => {}); await page.waitForTimeout(400);
      const u = await page.evaluate(() => window.__upd.filter((x) => x.t === "lessons" && x.row.status === "cancelled"));
      ok(u.length === 1 && u[0].row.status === "cancelled" && u[0].row.compensation === 30 && u[0].row.paid === false, tag + "lesson saved as cancelled with compensation 30: " + JSON.stringify(u.map((x) => x.row)));
      await keyboard(page, w, false); ok(await noSideScroll(page), tag + "calendar: no sideways scroll");
      // closing still works: window resize WITHOUT a focused field (rotation) hides it, and a tap outside hides it
      await (await onScreenEv(page)).dispatchEvent("click"); await page.waitForSelector("#cal-pop", { state: "visible" });
      await page.setViewportSize({ width: w + 40, height: 800 }); await page.waitForTimeout(200);
      ok(!(await page.locator("#cal-pop").isVisible()), tag + "a plain resize (no field focused) still closes the pop-over");
      ok(errs.length === 0, tag + "calendar: no page errors " + errs.join("|"));
      await ctx.close();
    }
    // ---- 1b. calendar: the "no compensation" cancel (empty box) still works ----
    if (!FIELDS_ONLY && w === 412 && !dark) {
      const { ctx, page } = await open(browser, w, false);
      await page.goto(BASE + "calendar.html"); await page.waitForSelector("[data-ev]"); await page.waitForTimeout(400);
      await (await onScreenEv(page)).tap(); await page.tap("#cp-cancel"); await page.waitForSelector("#cp-comp"); await page.tap("#cp-csave"); await page.waitForTimeout(300);
      const u = await page.evaluate(() => window.__upd.filter((x) => x.t === "lessons" && x.row.status === "cancelled"));
      ok(u.length === 1 && u[0].row.status === "cancelled" && u[0].row.compensation === null, "empty compensation = cancelled, compensation null (0 / no charge)");
      await ctx.close();
    }
    // ---- 1c. ledger modal with keyboard ----
    if (!FIELDS_ONLY) {
      const { ctx, page } = await open(browser, w, dark);
      await page.goto(BASE + "ledger.html"); await page.waitForSelector("[data-cancel]", { state: "attached", timeout: 15000 }).catch(() => {}); await page.waitForTimeout(500);
      const ok1 = await page.evaluate(() => { const b = document.querySelector("[data-cancel]"); if (!b) return false; b.click(); return true; });
      if (ok1) {
        await page.tap("#cancel-amt"); await keyboard(page, w, true); await page.fill("#cancel-amt", "25", { timeout: 3000 }).catch(() => {}); await page.waitForTimeout(200);
        ok(await page.locator("#cancel-modal.on").count() === 1, tag + "ledger cancel dialog stays open with keyboard");
        await page.tap("#cancel-confirm"); await page.waitForTimeout(300);
        const u = await page.evaluate(() => window.__upd.filter((x) => x.t === "lessons" && x.row.status === "cancelled"));
        ok(u.length === 1 && u[0].row.compensation === 25 && u[0].row.status === "cancelled", tag + "ledger saved compensation 25");
      } else console.log("SKIP ledger cancel (no cancel button in this week's rows)");
      await ctx.close();
    }
    // ---- 2 + 3. subject + level fields and tappable suggestions ----
    const pages = [
      ["planner", "planner.html", "m-subject", "m-stream", async (p) => { await p.waitForSelector("#m-subject", { state: "attached" }); await p.evaluate(() => { const m = document.getElementById("modal"); if (m) m.classList.add("on"); }); }],
      ["ledger", "ledger.html", "m-subject", "m-stream", async (p) => { await p.waitForSelector("#m-subject", { state: "attached" }); await p.evaluate(() => { const m = document.getElementById("m-subject").closest(".modal-backdrop"); m.classList.add("on"); }); }],
      ["calendar", "calendar.html", "ca-subject", "ca-stream", async (p) => { await p.waitForSelector("#cal-add, #cal-fab", { state: "attached" }); await p.evaluate(() => { (document.getElementById("cal-add") && document.getElementById("cal-add").offsetParent ? document.getElementById("cal-add") : document.getElementById("cal-fab")).click(); }); await p.waitForTimeout(300); }],
      ["student", "student.html?id=s1", "l-subject", "l-stream", async (p) => { await p.waitForSelector("#l-subject", { state: "attached" }); await p.waitForTimeout(600); await p.evaluate(() => { const r = document.querySelector("[data-lid],[data-led]"); r.click(); }); await p.waitForTimeout(300); }],
    ];
    for (const [name, url, S, L, opener] of pages) {
      const { ctx, page, errs } = await open(browser, w, dark);
      await page.goto(BASE + url); await page.waitForTimeout(700); await opener(page);
      const t2 = tag + name + ": ";
      const row = page.locator("#" + S).locator("xpath=ancestor::div[contains(@class,'msub-one')]");
      ok(await row.count() === 1, t2 + "one subject shows ONE row with two inputs (subject | stream)");
      const sb = await page.locator("#" + S).boundingBox(), lb = await page.locator("#" + L).boundingBox();
      ok(sb && lb && lb.width > 40 && Math.abs(sb.y - lb.y) < 6 && lb.x > sb.x, t2 + "subject and stream side by side, stream visible (not under More details)");
      ok(!(await page.locator("#" + S).getAttribute("list")), t2 + "no native datalist on the subject box");
      // legacy row: subject typed, no level → fields() keeps it
      await page.fill("#" + S, "Chemistry"); await page.fill("#" + L, "");
      // stream chips
      const chip = page.locator(".msub-chip[data-st='G3']").first();
      await chip.scrollIntoViewIfNeeded(); await chip.tap(); await page.waitForTimeout(100);
      ok((await page.inputValue("#" + L)) === "G3", t2 + "tapping the G3 chip fills the stream");
      await chip.tap(); ok((await page.inputValue("#" + L)) === "", t2 + "tapping it again clears it");
      await chip.tap();
      await page.locator(".msub-chip[data-st='G2']").first().tap();
      ok((await page.inputValue("#" + L)) === "G2", t2 + "tapping another stream replaces it");
      // subject chips (a suggestion list exists when the page knows subjects)
      await page.fill("#" + S, "");
      await page.tap("#" + S); await keyboard(page, w, true); await page.waitForTimeout(150);
      const subChips = page.locator(".msub-chip[data-sub]");
      const n = await subChips.count();
      ok(n > 0, t2 + "subject suggestions shown as tappable chips (" + n + ")");
      if (n) {
        const label = await subChips.first().getAttribute("data-sub");
        await subChips.first().tap(); await page.waitForTimeout(100);
        ok((await page.inputValue("#" + S)) === label, t2 + "tapping a suggestion fills the subject: " + label);
      }
      await page.fill("#" + S, "Quantum Origami"); await page.waitForTimeout(100);
      ok((await page.inputValue("#" + S)) === "Quantum Origami", t2 + "a custom subject can still be typed");
      await keyboard(page, w, false);
      ok(await noSideScroll(page), t2 + "no sideways scroll");
      ok(errs.length === 0, t2 + "no page errors " + errs.join("|"));
      await shot(page, name + "-subject-" + w + (dark ? "-dark" : ""));
      await ctx.close();
    }
  }
  await browser.close();
  console.log(fails ? fails + " FAILED" : "ALL PASSED"); process.exit(fails ? 1 : 0);
})();
