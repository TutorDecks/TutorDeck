// Browser check (STD2): Year · Stream · Subject on the solo screens, at phone width, light + dark. Not part of CI:
// needs Playwright + `python3 tests/server.py 8765`.     node tests/solo-stream.check.js [screenshot-dir]
//   BASE=http://127.0.0.1:PORT/ points at another copy.
// Two database worlds are simulated on top of the signed-in stub (tests/supabase-stub-signed-in.js):
//   MISSING  the `stream` column is NOT on the database yet (the state of LIVE until the migration is run): any select that names
//            `stream` answers PostgREST's 42703 error, any insert / update that carries a `stream` key answers PGRST204.
//   PRESENT  the migrated database: rows come back with `stream` split out of `level` ("Sec 3 G3" -> level "Sec 3", stream "G3").
// For each world: the planner slot form, the student's edit-lesson sheet, the calendar tile, the student page and the ledger records
// must render the Year · Stream · Subject, show a stream ONCE, and save without an error.
const { chromium } = require("playwright");
const fs = require("fs"), path = require("path");
const ROOT = path.resolve(__dirname, ".."), SC = process.argv[2] || null, BASE = process.env.BASE || "http://127.0.0.1:8765/";
const STUB = fs.readFileSync(path.join(ROOT, "tests/supabase-stub-signed-in.js"), "utf8");
const STUB_PLUS = STUB + `;(function(){var o=window.supabase.createClient;window.supabase.createClient=function(){var c=o.apply(this,arguments);if(window.__override)window.__override(c);return c;};})();`;
let fails = 0; const ok = (c, m) => { console.log((c ? "PASS " : "FAIL ") + m); if (!c) fails++; };
const UA = "Mozilla/5.0 (Linux; Android 14; SM-S928B) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Mobile Safari/537.36";

function override(world) {
  window.__sel = []; window.__writes = []; window.__world = world;
  const MISSING_SEL = { code: "42703", details: null, hint: null, message: "column lessons.stream does not exist" };
  const MISSING_WRITE = { code: "PGRST204", details: null, hint: null, message: "Could not find the 'stream' column of 'lessons' in the schema cache" };
  const split = (r) => {                // PRESENT world: move a trailing code out of level into stream
    const m = r && /^(.*?)\s*(G[1-3])$/.exec(r.level || "");
    return m ? Object.assign({}, r, { level: m[1] || null, stream: m[2] }) : Object.assign({}, r);
  };
  window.__override = function (c) {
    const from = c.from.bind(c);
    c.from = function (t) {
      const q = from(t), tracked = t === "lessons" || t === "recurring_slots";
      if (!tracked) return q;
      let failSel = false;
      const sel = q.select.bind(q);
      // "late" = reads still work (the first request of the page does not find out) but a write that names stream is refused
      q.select = function (cols) { window.__sel.push({ t, cols: String(cols || "") }); if (world === "missing" && /\bstream\b/.test(String(cols || ""))) failSel = true; return sel.apply(q, arguments); };
      const then = q.then.bind(q);
      q.then = function (res, rej) {
        if (failSel) return Promise.resolve({ data: null, error: MISSING_SEL }).then(res, rej);
        return then(function (r) { if (world === "present" && r && Array.isArray(r.data)) r = Object.assign({}, r, { data: r.data.map(split) }); return r; }).then(res, rej);
      };
      ["update", "insert"].forEach(function (m) {
        const f = q[m].bind(q);
        q[m] = function (row) {
          const rows = Array.isArray(row) ? row : [row];
          window.__writes.push({ t, m, rows });
          if ((world === "missing" || world === "late") && rows.some((x) => x && "stream" in x)) { failSel = false; q.then = function (res, rej) { return Promise.resolve({ data: null, error: MISSING_WRITE }).then(res, rej); }; return q; }
          return f(row);
        };
      });
      return q;
    };
  };
}
async function open(browser, w, dark, world) {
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
  page.on("console", (m) => { if (m.type() === "error" && !/Failed to load resource|favicon/.test(m.text())) errs.push("console: " + m.text()); });
  await page.route("**/assets/vendor/supabase-2.118.0.js", (r) => r.fulfill({ body: STUB_PLUS, contentType: "application/javascript" }));
  await page.addInitScript(override, world);
  return { ctx, page, errs };
}
const noSideScroll = (page) => page.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth + 1);
async function shot(page, name) { if (SC) await page.screenshot({ path: path.join(SC, name + ".png") }); }
const count = (s, sub) => s.split(sub).length - 1;
const writes = (page, t, m) => page.evaluate(([t, m]) => window.__writes.filter((x) => x.t === t && x.m === m), [t, m]);

(async () => {
  const browser = await chromium.launch();
  // ---- the database does not know about stream when the page loads is the normal "missing" world; here the FIRST thing that finds out is a WRITE ----
  {
    const { ctx, page, errs } = await open(browser, 390, false, "late");
    await page.goto(BASE + "planner.html"); await page.waitForSelector(".slot .subj", { timeout: 15000 }); await page.waitForTimeout(300);
    const save = async (subject, stream) => {
      await page.evaluate(() => document.getElementById("add-btn").click()); await page.waitForSelector("#m-year", { state: "visible" });
      await page.fill("#m-subject", subject); await page.fill("#m-stream", stream); await page.fill("#m-start", "16:00"); await page.fill("#m-end", "17:00"); await page.fill("#m-rate", "50");
      await page.click("#m-save"); await page.waitForTimeout(500);
    };
    await save("Maths", "G2");
    let ins = await writes(page, "recurring_slots", "insert");
    ok(ins.length === 2 && ins[0].rows[0].stream === "G2" && !("stream" in ins[1].rows[0]) && /G2$/.test(ins[1].rows[0].level || ""), "late: the first write names stream, the database refuses it, ONE retry in the old shape: " + JSON.stringify(ins.map((x) => x.rows[0])));
    ok(!(await page.locator("#m-msg.err").count()) || (await page.locator("#m-msg").innerText()) === "", "late: no error shown to the tutor");
    await save("Physics", "SL");
    ins = await writes(page, "recurring_slots", "insert");
    ok(ins.length === 3 && !("stream" in ins[2].rows[0]) && /SL$/.test(ins[2].rows[0].level || ""), "late: the next write already goes out in the old shape (remembered): " + ins.length + " inserts");
    ok(errs.length === 0, "late: no page errors " + errs.join("|"));
    await ctx.close();
  }
  for (const world of ["missing", "present"]) {
    for (const [w, dark] of [[390, false], [390, true], [1100, false]]) {
      const tag = world + " " + w + (dark ? "/dark" : "") + ": ", phone = w < 821;

      // ---- planner: the slot list, then the slot form ----
      {
        const { ctx, page, errs } = await open(browser, w, dark, world);
        await page.goto(BASE + "planner.html"); await page.waitForSelector(".slot .subj", { timeout: 15000 }); await page.waitForTimeout(400);
        const sels = await page.evaluate(() => window.__sel.filter((s) => s.t === "recurring_slots").map((s) => s.cols));
        ok(sels.length >= 1 && (world === "present" ? sels.every((c) => /stream/.test(c)) : sels.some((c) => /stream/.test(c)) && sels.some((c) => !/stream/.test(c))), tag + "planner asks for stream, and without it once the database says it is missing (" + sels.length + " selects)");
        const slotTxt = await page.locator(".slot .subj").first().innerText();
        ok(/A-Math/.test(slotTxt) && count(slotTxt, "G3") === 1 && /S(ec )?3/.test(slotTxt), tag + "slot tile reads A-Math, a G3 pill, the year (short on a phone), stream once: " + JSON.stringify(slotTxt));
        ok(await page.locator(".slot .subj .cls-pill").first().innerText() === "G3", tag + "the stream is a pill");
        // open the add form
        await page.evaluate(() => document.getElementById("add-btn").click()); await page.waitForSelector("#m-year", { state: "visible" });
        const labels = await page.evaluate(() => ["m-year", "m-subject", "m-stream"].map((id) => { const e = document.getElementById(id), r = e.getBoundingClientRect(); return [id, Math.round(r.top), Math.round(r.left), r.width > 30]; }));
        const [yr, sb, st] = labels;
        ok(yr[3] && sb[3] && st[3] && yr[1] < sb[1] && Math.abs(sb[1] - st[1]) < 6 && st[2] > sb[2], tag + "Year above, then Subject | Stream side by side: " + JSON.stringify(labels));
        const chips = await page.locator(".msub-st .msub-chip[data-st]").evaluateAll((els) => els.map((e) => e.dataset.st));
        ok(chips.join(" ") === "G1 G2 G3 SL HL H1 H2 H3 Core Extended Foundation Standard", tag + "the 12 stream chips in order: " + chips.join(" "));
        ok(await page.inputValue("#m-year") === "Sec 3", tag + "Year prefilled from the first student (Sec 3, the G3 of 'Sec 3 G3' is not a year)");
        await page.selectOption("#m-student", "s2"); await page.waitForTimeout(100);
        ok(await page.inputValue("#m-year") === "P6", tag + "changing student changes the Year to theirs");
        // own stream
        await page.locator(".msub-st .msub-plus").tap().catch(() => page.click(".msub-st .msub-plus"));
        await page.fill(".msub-ownin", "N(A)"); await page.keyboard.press("Enter"); await page.waitForTimeout(100);
        ok(await page.inputValue("#m-stream") === "N(A)", tag + "'+ my own' adds a stream and selects it");
        ok(await page.locator(".msub-st [data-st='N(A)']").count() === 1, tag + "the new chip is offered");
        const own = await page.evaluate(() => localStorage.getItem("td:u1:streams"));
        ok(own === JSON.stringify(["N(A)"]), tag + "saved per tutor with TL.store (td:u1:streams): " + own);
        await page.locator(".msub-st [data-st='G2']").first().click(); await page.waitForTimeout(60);
        ok(await page.inputValue("#m-stream") === "G2", tag + "a standard chip replaces it");
        await page.fill("#m-subject", "Maths"); await page.fill("#m-year", "Sec 2"); await page.fill("#m-start", "16:00"); await page.fill("#m-end", "17:00"); await page.fill("#m-rate", "50");
        ok(await noSideScroll(page), tag + "planner form: no sideways scroll");
        await shot(page, "planner-form-" + world + "-" + w + (dark ? "-dark" : ""));
        await page.click("#m-save"); await page.waitForTimeout(500);
        const ins = await writes(page, "recurring_slots", "insert");
        if (world === "present") {
          ok(ins.length === 1 && ins[0].rows[0].stream === "G2" && ins[0].rows[0].level === "Sec 2" && ins[0].rows[0].subject === "Maths", tag + "saved subject Maths, stream G2, level (year) Sec 2 in ONE insert: " + JSON.stringify(ins.map((x) => x.rows[0])));
        } else {
          ok(ins.length === 1 && !("stream" in ins[0].rows[0]) && ins[0].rows[0].level === "Sec 2 G2" && ins[0].rows[0].subject === "Maths", tag + "the page load found the column missing: ONE insert, stream folded into level 'Sec 2 G2': " + JSON.stringify(ins.map((x) => x.rows[0])));
        }
        ok(!(await page.locator("#m-msg.err").count()) || (await page.locator("#m-msg").innerText()) === "", tag + "no error shown to the tutor");
        ok(errs.length === 0, tag + "planner: no page errors " + errs.join("|"));
        await ctx.close();
      }

      // ---- a slot saved WITHOUT a stream never mentions the column (no failed request at all) ----
      if (world === "missing" && !dark && phone) {
        const { ctx, page } = await open(browser, w, dark, world);
        await page.goto(BASE + "planner.html"); await page.waitForSelector(".slot .subj"); await page.waitForTimeout(300);
        await page.evaluate(() => document.getElementById("add-btn").click()); await page.waitForSelector("#m-year", { state: "visible" });
        await page.fill("#m-subject", "English"); await page.fill("#m-start", "10:00"); await page.fill("#m-end", "11:00"); await page.fill("#m-rate", "40");
        await page.click("#m-save"); await page.waitForTimeout(400);
        const ins = await writes(page, "recurring_slots", "insert");
        ok(ins.length === 1 && !("stream" in ins[0].rows[0]), tag + "no stream chosen: ONE insert, no stream key: " + JSON.stringify(ins.map((x) => x.rows[0])));
        await ctx.close();
      }

      // ---- calendar tile ----
      {
        const { ctx, page, errs } = await open(browser, w, dark, world);
        await page.goto(BASE + "calendar.html"); await page.waitForSelector(".ce-s", { state: "attached", timeout: 15000 }); await page.waitForTimeout(500);
        const tiles = await page.locator(".ce-s").evaluateAll((els) => els.map((e) => e.innerText.replace(/\s+/g, " ").trim()));
        ok(tiles.length > 0 && tiles.every((t) => !/G[1-3].*G[1-3]/.test(t)), tag + "no tile shows a stream twice (" + tiles.length + " tiles)");
        const a = tiles.find((t) => /A-Math/.test(t));
        if (phone) ok(a === "A-Math G3 S3", tag + "phone tile: subject, its stream pill, short year 'A-Math G3 S3' (same pieces as desktop): " + JSON.stringify(a));
        else {
          ok(a === "A-Math G3 Sec 3", tag + "desktop tile: subject, stream pill, year: " + JSON.stringify(a));
          ok(await page.locator(".ce-s .cls-pill").count() > 0, tag + "desktop tile has the stream pill");
        }
        ok(await noSideScroll(page), tag + "calendar: no sideways scroll");
        await shot(page, "calendar-" + world + "-" + w + (dark ? "-dark" : ""));
        ok(errs.length === 0, tag + "calendar: no page errors " + errs.join("|"));
        await ctx.close();
      }

      // ---- student page: header year, lesson list, edit-lesson sheet ----
      if (w === 390) {
        const { ctx, page, errs } = await open(browser, w, dark, world);
        await page.goto(BASE + "student.html?id=s1"); await page.waitForSelector("[data-lid]", { timeout: 15000 }); await page.waitForTimeout(500);
        const head = await page.locator(".lvl").first().innerText();
        ok(head === "Sec 3", tag + "student header shows the Year only ('Sec 3'): " + JSON.stringify(head));
        const slotl = await page.locator(".slsub").first().innerText();
        ok(/A-Math G3/.test(slotl) && count(slotl, "G3") === 1, tag + "weekly slot line 'A-Math G3', once: " + JSON.stringify(slotl));
        const lrow = await page.locator("[data-lid] td[data-label='Subject']").first().innerText();
        ok(count(lrow, "G3") === 1, tag + "lesson list shows the stream once: " + JSON.stringify(lrow));
        await page.evaluate(() => { const tr = [...document.querySelectorAll("[data-lid]")].find((r) => /A-Math/.test(r.innerText)); tr.querySelector("[data-led]").click(); });
        await page.waitForSelector("#l-year", { state: "visible" });
        ok((await page.inputValue("#l-year")) === "Sec 3" && (await page.inputValue("#l-subject")) === "A-Math" && (await page.inputValue("#l-stream")) === "G3",
          tag + "edit sheet loads Year Sec 3 · Subject A-Math · Stream G3 (old 'Sec 3 G3' row is split)");
        await shot(page, "student-lesson-" + world + "-" + w + (dark ? "-dark" : ""));
        // the page load already found the column missing and remembered it, so this save goes straight out in the old shape (ONE request)
        await page.click("#l-save"); await page.waitForTimeout(500);
        const up = (await writes(page, "lessons", "update")).filter((x) => "subject" in x.rows[0]);
        if (world === "present") ok(up.length === 1 && up[0].rows[0].stream === "G3" && up[0].rows[0].level === "Sec 3" && up[0].rows[0].subject === "A-Math", tag + "saved stream G3 · level Sec 3 · subject A-Math: " + JSON.stringify(up.map((x) => x.rows[0])));
        else ok(up.length === 1 && !("stream" in up[0].rows[0]) && up[0].rows[0].level === "Sec 3 G3" && up[0].rows[0].subject === "A-Math", tag + "column known missing: ONE request, stream folded into level 'Sec 3 G3': " + JSON.stringify(up.map((x) => x.rows[0])));
        ok(await noSideScroll(page), tag + "student: no sideways scroll");
        ok(errs.length === 0, tag + "student: no page errors " + errs.join("|"));
        await ctx.close();
      }

      // ---- ledger: records table, filters, add-lesson form ----
      if (w === 390) {
        const { ctx, page, errs } = await open(browser, w, dark, world);
        await page.goto(BASE + "ledger.html"); await page.waitForSelector("#rec-stream", { state: "attached", timeout: 15000 }); await page.waitForTimeout(700);
        const so = await page.locator("#rec-stream option").evaluateAll((els) => els.map((e) => e.textContent));
        const yo = await page.locator("#rec-year option").evaluateAll((els) => els.map((e) => e.textContent));
        ok(so[0] === "All streams" && so.includes("G3") && so.includes("G2"), tag + "stream filter lists the streams found: " + so.join(","));
        ok(yo[0] === "All years" && yo.includes("Sec 3") && !yo.some((x) => /G\d/.test(x)), tag + "year filter lists years, never a stream code: " + yo.join(","));
        await page.evaluate(() => { document.getElementById("rec-stream").value = "G3"; document.getElementById("rec-stream").dispatchEvent(new Event("change", { bubbles: true })); });
        await page.waitForTimeout(200);
        const cells = await page.locator("#month-body td[data-label='Stream']").evaluateAll((els) => els.map((e) => e.innerText.trim()));
        ok(cells.length > 0 && cells.every((c) => c === "G3"), tag + "filtering by stream G3 keeps only G3 lessons (" + cells.length + ")");
        await page.evaluate(() => { const m = document.getElementById("m-subject").closest(".modal-backdrop"); m.classList.add("on"); });
        ok(await page.locator("#m-year").count() === 1 && await page.locator("#m-stream").count() === 1, tag + "add-lesson form has Year and Stream");
        ok(errs.length === 0, tag + "ledger: no page errors " + errs.join("|"));
        await ctx.close();
      }
    }
  }
  await browser.close();
  console.log(fails ? fails + " FAILED" : "ALL PASSED"); process.exit(fails ? 1 : 0);
})();
