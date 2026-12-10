// B11-POLISH browser check: an empty reason keeps the dialog open with the red "Say why" line INSIDE it; typing clears it; a reason closes it.
//   python3 tests/server.py 8765 &   node tests/reason-dialog.check.js [screenshot-dir]
// Browser check for "Add past lessons" (T3.10). Not part of CI: needs Playwright + `python3 tests/server.py 8765`.
//   node tests/centre-past-lessons.check.js [screenshot-dir]
// The database functions are replaced by a small in-memory stand-in that follows the same rules (tests/sql/past_lessons_test.sql proves the real
// ones). Here we check the SCREEN: the student picker, the weekly-pattern and typed-days modes, the preview with its counts, a refused row stops the
// button, the holiday confirmation, the reason, attended + remarks, the switched-off and no-permission messages, the student sheet, 390px phone, dark mode.
const { chromium } = require("playwright");
const fs = require("fs"), path = require("path");
const ROOT = path.resolve(__dirname, ".."), SCR = process.argv[2] || null, BASE = "http://127.0.0.1:8765/";
const STUB = fs.readFileSync(path.join(ROOT, "tests/supabase-stub-signed-in.js"), "utf8");
const STUB_PLUS = STUB + `;(function(){var o=window.supabase.createClient;window.supabase.createClient=function(){var c=o.apply(this,arguments);if(window.__override)window.__override(c);return c;};})();`;
let fails = 0; const ok = (c, m) => { console.log((c ? "PASS " : "FAIL ") + m); if (!c) fails++; };
const SOLO = { id: "s1", kind: "solo", trading_name: "Empty Shell" }, C = { id: "c1", kind: "centre", trading_name: "Demo Learning Centre" };
const M = (o, role, permissions) => ({ org_id: o.id, user_id: "u1", role, status: "active", permissions: permissions || [], organisations: o });
// reuse the stand-in of the weekly-slots check (it knows the centre pages, the student list and the student sheet) and add the four new functions
const slotsSrc = fs.readFileSync(path.join(ROOT, "tests/centre-slots.check.js"), "utf8");
Object.assign(globalThis, { path, fs, ROOT });
const baseOverride = new Function(slotsSrc.slice(slotsSrc.indexOf("function override(cfg)"), slotsSrc.indexOf("async function open(")) + "; return override;")();

async function open(browser, cfg, opt) {
  opt = opt || {};
  const ctx = await browser.newContext({ viewport: opt.phone ? { width: 390, height: 780 } : { width: 1280, height: 800 } });
  await ctx.addInitScript((t) => { try { if (t) localStorage.setItem("td_theme", t); } catch (e) {} }, opt.dark ? "dark" : "");
  await ctx.route(/^(?!http:\/\/127\.0\.0\.1).*/, (r) => r.abort());
  const page = await ctx.newPage(), errs = [];
  page.on("pageerror", (e) => errs.push(String(e)));
  page.on("console", (m) => { if (m.type() === "error" && !/Failed to load resource|net::ERR/.test(m.text())) errs.push(m.text()); });
  await page.route("**/assets/vendor/supabase-2.118.0.js", (r) => r.fulfill({ body: STUB_PLUS, contentType: "application/javascript" }));
  await page.addInitScript(baseOverride, cfg);
  return { ctx, page, errs };
}
(async () => {
  const browser = await chromium.launch();
  for (const [name, vp, dark] of [["desktop-light", { width: 1280, height: 800 }, false], ["phone-light", { width: 390, height: 844 }, false], ["phone-dark", { width: 390, height: 844 }, true], ["desktop-dark", { width: 1280, height: 800 }, true]]) {
    const { ctx, page } = await open(browser, { members: [M(SOLO, "owner"), M(C, "owner")] }, { phone: vp.width < 500, dark });
    await page.goto(BASE + "centre-timetable.html?id=c1"); await page.waitForFunction(() => window.TL && TL.prompt); await page.waitForTimeout(400);
    const tag = name + ": ";
    await page.evaluate(() => { window.__r = "pending"; TL.prompt({ required: "Say why. The reason is kept in the record.", title: "Reverse this payment?", message: "Say why.", placeholder: "Reason", confirmText: "Reverse payment", danger: true }).then(v => { window.__r = v; }); });
    await page.waitForSelector(".td-dlg-box");
    const err = page.locator(".td-dlg-err");
    ok(await err.count() === 1 && await err.isHidden(), tag + "no error line before pressing");
    await page.locator("[data-yes]").click();
    ok(await page.locator(".td-dlg-box").isVisible(), tag + "dialog STAYS OPEN on an empty reason");
    ok(await err.isVisible() && (await err.textContent()) === "Say why. The reason is kept in the record.", tag + "red line inside the dialog");
    ok(await page.evaluate(() => window.__r) === "pending", tag + "nothing was returned (no action)");
    const col = await err.evaluate(e => getComputedStyle(e).color), box = await err.boundingBox(), dlg = await page.locator(".td-dlg-box").boundingBox();
    ok(box.y >= dlg.y && box.y + box.height <= dlg.y + dlg.height && box.x >= dlg.x && box.x + box.width <= dlg.x + dlg.width, tag + "line lies inside the box (" + col + ")");
    if (SCR) await page.screenshot({ path: path.join(SCR, "reason-dialog-" + name + ".png") });
    await page.locator(".td-dlg-in").fill("   "); await page.locator("[data-yes]").click();
    ok(await page.locator(".td-dlg-box").isVisible(), tag + "spaces only = still empty");
    await page.locator(".td-dlg-in").pressSequentially("w");
    ok(await err.isHidden(), tag + "line clears as soon as the person types");
    await page.keyboard.press("Enter");
    await page.waitForFunction(() => window.__r !== "pending");
    ok(await page.evaluate(() => window.__r) === "w" && await page.locator(".td-dlg-box").count() === 0, tag + "a reason closes it and is returned");
    await page.evaluate(() => { window.__r = "pending"; TL.prompt({ required: "x", title: "t" }).then(v => { window.__r = v; }); });
    await page.waitForSelector(".td-dlg-box"); await page.keyboard.press("Escape");
    await page.waitForFunction(() => window.__r !== "pending");
    ok(await page.evaluate(() => window.__r) === null, tag + "Cancel / Esc still returns null");
    await ctx.close();
  }
  await browser.close(); process.exit(fails ? 1 : 0);
})();
