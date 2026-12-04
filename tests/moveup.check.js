// Browser check: Students -> "Move up a year" (solo). Not part of CI: needs Playwright + `python3 tests/server.py 8765`.
//   node tests/moveup.check.js [screenshot-dir]      (BASE=http://127.0.0.1:PORT/ to point at another copy)
// Fake students (tests/supabase-stub-signed-in.js): Wei Lin "Sec 3 G3", Jun Jie "P6", Siti "Sec 2 G2", Daniel "JC1", Kai "P5".
// Checks: nothing is written until the single confirm; preview shows from/to; stream words stay; top-of-range rows are listed but not moved
// and get Repeat / Mark finished / Leave; weekly slots at the old level text follow (preview count + scoped level-only writes); Mark finished writes end_date only; untick = not moved; future dates are refused; phone width 390 + dark.
const { chromium } = require("playwright");
const fs = require("fs"), path = require("path");
const ROOT = path.resolve(__dirname, ".."), SC = process.argv[2] || null, BASE = process.env.BASE || "http://127.0.0.1:8765/";
const STUB = fs.readFileSync(path.join(ROOT, "tests/supabase-stub-signed-in.js"), "utf8");
const STUB_PLUS = STUB + `;(function(){var o=window.supabase.createClient;window.supabase.createClient=function(){var c=o.apply(this,arguments);if(window.__override)window.__override(c);return c;};})();`;
let fails = 0; const ok = (c, m) => { console.log((c ? "PASS " : "FAIL ") + m); if (!c) fails++; };
const UA = "Mozilla/5.0 (Linux; Android 14; SM-S928B) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Mobile Safari/537.36";
function override() {
  window.__w = [];
  window.__override = function (c) {
    var from = c.from.bind(c);
    c.from = function (t) {
      var q = from(t), u = q.update.bind(q);
      q.update = function (row) { var rec = { t: t, row: row, eq: [] }; window.__w.push(rec); var r = u(row), e = r.eq && r.eq.bind(r); if (e) r.eq = function (k, v) { rec.eq.push([k, v]); return e(k, v); }; return r; };
      return q;
    };
  };
}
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
  await page.addInitScript(override);
  return { ctx, page, errs };
}
const noSideScroll = (page) => page.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth + 1);
const writes = (page) => page.evaluate(() => window.__w.filter((x) => x.t === "students"));
const rowOf = (page, name) => page.locator(".mu-row", { hasText: name });
async function shot(page, name) { if (SC) await page.screenshot({ path: path.join(SC, name + ".png") }); }
const iso = (d) => d.toISOString().slice(0, 10);

(async () => {
  const browser = await chromium.launch();
  for (const [w, dark] of [[1100, false], [390, false], [390, true]]) {
    const tag = w + (dark ? "/dark" : "") + ": ";
    const { ctx, page, errs } = await open(browser, w, dark);
    await page.goto(BASE + "students.html"); await page.waitForSelector("#mu-btn"); await page.waitForSelector("#s-body tr[data-id]"); await page.waitForTimeout(300);
    ok(await page.locator("#mu-btn").isVisible(), tag + "the Move up a year entry is on the Students page");
    ok((await page.locator("#mu-btn").getAttribute("class")).indexOf("btn-gold") < 0 && (await page.locator("#add-btn").getAttribute("class")).indexOf("btn-gold") >= 0, tag + "still one primary action on the page (Add student); Move up is the quiet button");
    await page.locator("#mu-btn").click(); await page.waitForSelector("#mu-modal.on .mu-row");
    ok(await rowOf(page, "Wei Lin").count() === 1 && /Sec 3 G3/.test(await rowOf(page, "Wei Lin").innerText()) && /Sec 4 G3/.test(await rowOf(page, "Wei Lin").innerText()), tag + "preview shows Wei Lin Sec 3 G3 -> Sec 4 G3 (stream word kept)");
    ok(/P5/.test(await rowOf(page, "Kai").innerText()) && /P6/.test(await rowOf(page, "Kai").innerText()), tag + "Kai P5 -> P6 (own spelling kept)");
    ok(/JC1/.test(await rowOf(page, "Daniel").innerText()) && /JC2/.test(await rowOf(page, "Daniel").innerText()), tag + "Daniel JC1 -> JC2");
    ok(await rowOf(page, "Farhan").count() === 0, tag + "a discontinued student is not listed");
    ok(await rowOf(page, "Jun Jie").locator("select").count() === 1 && /Top of range/.test(await rowOf(page, "Jun Jie").innerText()), tag + "Jun Jie (P6, top of range) is listed with a choice, not moved");
    ok((await rowOf(page, "Jun Jie").locator("select option").allInnerTexts()).join("|") === "Leave|Repeat year|Mark finished", tag + "choices: Leave / Repeat year / Mark finished");
    ok(await rowOf(page, "Jun Jie").locator("select").inputValue() === "leave", tag + "top-of-range default is Leave");
    ok((await writes(page)).length === 0 && (await page.evaluate(() => window.__w.length)) === 0, tag + "nothing written while previewing (any table)");
    await page.waitForFunction(() => /weekly slot/.test(document.getElementById("mu-sum").innerText));
    ok(/\b6\b[^.]*weekly slots follow/.test(await page.locator("#mu-sum").innerText()) && /past lessons and invoices are not changed/.test(await page.locator("#mu-sum").innerText()), tag + "preview says 6 weekly slots follow (Wei Lin 2, Siti 2, Daniel 1, Kai 1): " + JSON.stringify(await page.locator("#mu-sum").innerText()));
    ok(/Move up 4/.test(await page.locator("#mu-go").innerText()), tag + "confirm button says what it will do: " + JSON.stringify(await page.locator("#mu-go").innerText()));
    await shot(page, "moveup-preview-" + w + (dark ? "-dark" : ""));
    // future dates are refused
    const fut = new Date(Date.now() + 5 * 864e5); await page.fill("#mu-date", iso(fut));
    await rowOf(page, "Jun Jie").locator("select").selectOption("finish");
    await page.locator("#mu-go").click(); await page.waitForTimeout(200);
    ok((await writes(page)).length === 0 && /today or earlier/.test(await page.locator("#mu-msg").innerText()), tag + "a future date is refused and nothing is written");
    // untick one, mark one finished with a past date, confirm
    const past = iso(new Date(Date.now() - 3 * 864e5)); await page.fill("#mu-date", past);
    await rowOf(page, "Kai").locator("input[type=checkbox]").uncheck();
    ok(/Move up 3 · finish 1/.test(await page.locator("#mu-go").innerText()), tag + "summary follows the ticks: " + JSON.stringify(await page.locator("#mu-go").innerText()));
    ok(/\b5\b[^.]*weekly slots follow/.test(await page.locator("#mu-sum").innerText()), tag + "after unticking Kai the count is for moved students only: " + JSON.stringify(await page.locator("#mu-sum").innerText()));
    ok(await noSideScroll(page), tag + "no sideways scroll with the preview open");
    await shot(page, "moveup-ticked-" + w + (dark ? "-dark" : ""));
    ok((await writes(page)).length === 0, tag + "still nothing written before the confirm");
    await page.locator("#mu-go").click(); await page.waitForTimeout(500);
    const wr = await writes(page), by = (k, v) => wr.filter((x) => x.row[k] === v);
    ok(wr.length === 4, tag + "exactly 4 student updates (3 moved, 1 finished): " + wr.length);
    ok(by("level", "Sec 4 G3").length === 1 && by("level", "JC2").length === 1 && by("level", "Sec 3 G2").length === 1, tag + "levels written: Sec 4 G3, JC2, Sec 3 G2");
    ok(by("level", "P6").length === 0, tag + "Kai (unticked) not touched");
    const fin = wr.filter((x) => "end_date" in x.row);
    ok(fin.length === 1 && fin[0].row.end_date === past && Object.keys(fin[0].row).join() === "end_date" && fin[0].eq.some((e) => e[0] === "id" && e[1] === "s2"), tag + "Mark finished writes ONLY end_date = chosen date for Jun Jie");
    ok(wr.every((x) => Object.keys(x.row).length === 1), tag + "only one column per update (level or end_date), nothing else");
    const sw = await page.evaluate(() => window.__w.filter((x) => x.t === "recurring_slots"));
    ok(await page.evaluate(() => window.__w.filter((x) => x.t !== "students" && x.t !== "recurring_slots").length) === 0, tag + "no lessons / invoices / other tables written");
    // Wei Lin (r1+r6 -> 1 write by student), Siti (r3+r7), Daniel (r4): one scoped write per moved student, level column only
    ok(sw.length === 3 && sw.every((x) => Object.keys(x.row).join() === "level"), tag + "3 recurring_slots writes (one per moved student), level column only: " + sw.length);
    const sEq = (x, k) => (x.eq.find((e) => e[0] === k) || [])[1];
    ok(sw.every((x) => x.eq.length === 3 && sEq(x, "active") === true && sEq(x, "level") != null && sEq(x, "student_id") != null), tag + "every slot write is scoped by student_id + old level + active=true");
    ok(sw.some((x) => sEq(x, "student_id") === "s1" && sEq(x, "level") === "Sec 3 G3" && x.row.level === "Sec 4 G3") && sw.some((x) => sEq(x, "student_id") === "s4" && sEq(x, "level") === "JC1" && x.row.level === "JC2") && sw.some((x) => sEq(x, "student_id") === "s3" && sEq(x, "level") === "Sec 2 G2" && x.row.level === "Sec 3 G2"), tag + "slot writes carry old -> new level text for Wei Lin, Daniel, Siti");
    ok(!sw.some((x) => ["s2", "s5"].includes(sEq(x, "student_id"))), tag + "no slot write for Jun Jie (finished) or Kai (unticked)");
    ok(!(await page.locator("#mu-modal").evaluate((e) => e.classList.contains("on"))), tag + "sheet closed after confirm");
    ok(errs.length === 0, tag + "no page errors " + errs.join("|"));
    await ctx.close();
  }
  // Repeat year / Leave write nothing; select-all toggles; nothing to change disables the button
  {
    const { ctx, page } = await open(browser, 390, false);
    await page.goto(BASE + "students.html"); await page.waitForSelector("#mu-btn"); await page.waitForSelector("#s-body tr[data-id]");
    await page.locator("#mu-btn").tap(); await page.waitForSelector("#mu-modal.on .mu-row");
    await rowOf(page, "Jun Jie").locator("select").selectOption("repeat");
    await page.locator("#mu-all").uncheck();
    ok(await page.locator("#mu-go").isDisabled(), "390: with everyone unticked and Jun Jie on Repeat year the confirm is disabled (nothing to change)");
    await page.locator("#mu-all").check();
    ok(/Move up 4/.test(await page.locator("#mu-go").innerText()), "390: Select all ticks every movable student again");
    await page.locator("#mu-cancel").tap();
    ok((await writes(page)).length === 0, "390: Cancel writes nothing");
    await ctx.close();
  }
  await browser.close();
  console.log(fails ? fails + " FAILED" : "all passed"); process.exit(fails ? 1 : 0);
})();
