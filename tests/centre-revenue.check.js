// Browser check for Money > Revenue (REV1). Not part of CI: needs Playwright + `python3 tests/server.py 8765`.
//   node tests/centre-revenue.check.js [screenshot-dir]
// centre_revenue is replaced by an in-memory stand-in shaped like the Bright Path pitch data (tests/sql/rev1_revenue_test.sql proves the real function).
// Checks at 1100 px and 390 px, light and dark: it opens on last month when nothing is invoiced yet this month, the five numbers, the chart is drawn, the three tables,
// month picking (arrows and a tap on a bar), no sideways scroll, no console errors; Client view hides every amount and the chart; staff with View revenue only
// land on Revenue and see no tutor pay. All names are fake.
const { chromium } = require("playwright");
const fs = require("fs"), path = require("path");
const ROOT = path.resolve(__dirname, ".."), SC = process.argv[2] || null, BASE = "http://127.0.0.1:8765/";
const STUB = fs.readFileSync(path.join(ROOT, "tests/supabase-stub-signed-in.js"), "utf8");
const STUB_PLUS = STUB + `;(function(){var o=window.supabase.createClient;window.supabase.createClient=function(){var c=o.apply(this,arguments);if(window.__override)window.__override(c);return c;};})();`;
let fails = 0; const ok = (c, m) => { console.log((c ? "PASS " : "FAIL ") + m); if (!c) fails++; };
const SOLO = { id: "s1", kind: "solo", trading_name: "Empty Shell" }, C = { id: "c1", kind: "centre", trading_name: "Bright Path Learning Centre" };
const M = (o, role, permissions) => ({ org_id: o.id, user_id: "u1", role, status: "active", permissions: permissions || [], organisations: o });

function override(cfg) {
  var d = new Date(), TODAY = new Date(d.getTime() - d.getTimezoneOffset() * 60000).toISOString().slice(0, 10), THIS = TODAY.slice(0, 7) + "-01";
  function shift(m, n) { var y = +m.slice(0, 4), k = +m.slice(5, 7) - 1 + n; y += Math.floor(k / 12); k = ((k % 12) + 12) % 12; return y + "-" + (k < 9 ? "0" : "") + (k + 1) + "-01"; }
  // invoiced / collected / tutor pay per month (cents), like the pitch seed: two months invoiced, one pay run this month
  var BOOK = {}; BOOK[shift(THIS, -2)] = [1273600, 0, 0]; BOOK[shift(THIS, -1)] = [1714775, 1183725, 0]; BOOK[THIS] = [0, 1414875, 433600];
  var pay = cfg.pay !== false;
  function answer(m) {
    m = m ? m.slice(0, 7) + "-01" : THIS;
    var series = []; for (var i = 11; i >= 0; i--) { var k = shift(m, -i), b = BOOK[k] || [0, 0, 0]; series.push({ month: k, invoiced_cents: b[0], collected_cents: b[1], tutor_pay_cents: pay ? b[2] : null }); }
    var b0 = BOOK[m] || [0, 0, 0], lastMonth = m === shift(THIS, -1);
    return {
      today: TODAY, month: m, this_month: THIS, can_see_pay: pay, series: series,
      summary: { invoiced_cents: b0[0], credited_cents: lastMonth ? 4500 : 0, invoices: b0[0] ? 20 : 0, collected_cents: b0[1], tutor_pay_cents: pay ? b0[2] : null,
                 outstanding_cents: lastMonth ? 301900 : b0[0] ? 89875 : 0, overdue_cents: lastMonth ? 51200 : b0[0] ? 89875 : 0, overdue_invoices: b0[0] ? 2 : 0 },
      deposits: { received_cents: lastMonth ? 288000 : 0, held_cents: 288000 },
      by_subject: b0[0] ? [{ subject: "English", lessons: 95, invoiced_cents: 593350 }, { subject: "Math", lessons: 48, invoiced_cents: 264450 }, { subject: "Math AA HL", lessons: 8, invoiced_cents: 119000 }] : [],
      by_year: b0[0] ? [{ year: "IB 1", students: 4, lessons: 20, invoiced_cents: 314500 }, { year: "Sec 4", students: 6, lessons: 38, invoiced_cents: 284625 }, { year: "Pri 5", students: 7, lessons: 39, invoiced_cents: 154000 }] : [],
      by_tutor: [{ membership_id: "t1", name: "Priscilla Wan", lessons_taught: 64, invoiced_cents: b0[0] ? 403175 : 0, pay_cents: pay ? 131600 : null },
                 { membership_id: "t2", name: "Jeremy Tay", lessons_taught: 32, invoiced_cents: b0[0] ? 393650 : 0, pay_cents: pay ? 110000 : null }]
    };
  }
  function res(x, e) { return Promise.resolve({ data: x == null ? null : x, error: e ? { message: e } : null }); }
  window.__calls = [];
  window.__override = function (c) {
    var from = c.from.bind(c), rpc = c.rpc.bind(c);
    c.rpc = function (nm, a) {
      window.__calls.push([nm, a]);
      if (nm === "staff_home") return res({ org_id: "c1", org_name: "Bright Path Learning Centre", status: "active", today: TODAY, can: { students: true, timetable: true, charges: true }, students_active: 58, today_lessons: 0 });
      if (nm === "centre_money_access") return res(cfg.access || { issue_invoices: true, record_payments: true, view_revenue: true, deposit_refund_start: true });
      if (nm === "centre_revenue") return cfg.denied ? res(null, "NOT_ALLOWED: your account can't see revenue at this centre") : res(answer(a.p_month));
      if (nm === "org_notice_tidy") return res(null);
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
  const ctx = await browser.newContext({ viewport: opt.phone ? { width: 390, height: 780 } : { width: 1100, height: 820 } });
  await ctx.addInitScript((o) => { try { if (o.dark) localStorage.setItem("td_theme", "dark"); if (o.client) localStorage.setItem("td_client", "1"); } catch (e) {} }, { dark: !!opt.dark, client: !!opt.client });
  await ctx.route(/^(?!http:\/\/127\.0\.0\.1).*/, (r) => r.abort());
  const page = await ctx.newPage(), errs = [];
  page.on("pageerror", (e) => errs.push(String(e)));
  page.on("console", (m) => { if (m.type() === "error" && !/Failed to load resource|net::ERR/.test(m.text())) errs.push(m.text()); });
  await page.route("**/assets/vendor/supabase-2.118.0.js", (r) => r.fulfill({ body: STUB_PLUS, contentType: "application/javascript" }));
  await page.addInitScript(override, cfg);
  return { ctx, page, errs };
}
const text = (page, sel) => page.locator(sel).innerText();
const noScroll = (page) => page.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth + 1);
const revCalls = (page) => page.evaluate(() => window.__calls.filter((c) => c[0] === "centre_revenue").map((c) => c[1].p_month));
const MONTHS = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"];
function label(offset) { const d = new Date(); d.setDate(1); d.setMonth(d.getMonth() + offset); return MONTHS[d.getMonth()] + " " + d.getFullYear(); }

(async () => {
  const browser = await chromium.launch();
  const OWNER = { members: [M(SOLO, "owner"), M(C, "owner")] };
  for (const mode of ["desktop", "phone", "desktop-dark", "phone-dark"]) {
    const tag = "[" + mode + "] ", phone = /phone/.test(mode), dark = /dark/.test(mode);
    const { ctx, page, errs } = await open(browser, OWNER, { phone, dark });
    await page.goto(BASE + "centre-money.html?id=c1&tab=revenue"); await page.waitForSelector("#rv-inv");
    ok((await page.getAttribute("#cm-tab-rev", "aria-selected")) === "true" && /Revenue/.test(await text(page, "#cm-tab-rev")), tag + "the Revenue tab opens from ?tab=revenue");
    ok((await text(page, "#rv-when")) === label(-1), tag + "nothing invoiced yet this month: it opens on last month (" + (await text(page, "#rv-when")) + ")");
    const rc = await revCalls(page);
    ok(rc.length === 2 && rc[0] === null && /^\d{4}-\d{2}-01$/.test(rc[1]), tag + "one call for this month, one for last month: " + JSON.stringify(rc));
    const k = (id) => page.locator(id).innerText().then((t) => t.replace(/\s+/g, " ").trim());
    ok(/Invoiced S\$17,102\.75 20 invoices · S\$45\.00 credited/i.test(await k("#rv-inv")), tag + "Invoiced = S$17,147.75 − S$45 credit notes: " + (await k("#rv-inv")));
    ok(/Collected S\$11,837\.25/i.test(await k("#rv-col")), tag + "Collected");
    ok(/Outstanding S\$3,019\.00 S\$512\.00 overdue \(2 invoices\)/i.test(await k("#rv-out")), tag + "Outstanding with the overdue part: " + (await k("#rv-out")));
    ok(await page.locator("#rv-out .rv-owed").count() === 1, tag + "the overdue part wears the owed colour");
    ok(/Tutor pay S\$0\.00/i.test(await k("#rv-pay")) && /Gross margin S\$11,837\.25 Collected − tutor pay/i.test(await k("#rv-mar")), tag + "Tutor pay and Gross margin (collected − tutor pay), labelled");
    ok(/not revenue/.test(await text(page, "#rv-dep")) && /S\$2,880\.00 received this month/.test(await text(page, "#rv-dep")), tag + "deposits are shown on their own and called not revenue");
    await page.waitForFunction(() => window.Chart && Object.keys(window.Chart.instances).length === 1);
    ok(await page.evaluate(() => { const c = Object.values(window.Chart.instances)[0]; return c.data.labels.length === 12 && c.data.datasets.map((x) => x.label).join() === "Invoiced,Collected,Tutor pay"; }), tag + "the chart: 12 months, Invoiced and Collected bars, Tutor pay line");
    ok(await page.evaluate(() => { const c = Object.values(window.Chart.instances)[0]; return c.data.datasets[1].backgroundColor[11] !== c.data.datasets[1].backgroundColor[10] && c.options.scales.y.beginAtZero; }), tag + "the chosen month stands out; one axis from zero");
    ok(await page.locator("#rv-subj tbody tr").count() === 3 && /English\s+95\s+S\$5,933\.50\s+61%/.test(await text(page, "#rv-subj")), tag + "By subject table with shares");
    ok(/IB 1\s+4\s+20\s+S\$3,145\.00/.test(await text(page, "#rv-year")), tag + "By year table");
    ok(/Priscilla Wan\s+64\s+S\$4,031\.75\s+S\$1,316\.00/.test(await text(page, "#rv-tut")) && /\bpay\b/i.test(await text(page, "#rv-tut thead")), tag + "By tutor: lessons taught, invoiced, pay");
    ok(/Total/.test(await text(page, "#rv-subj tfoot")), tag + "tables have a total row");
    ok(await noScroll(page), tag + "no sideways scroll");
    ok(await page.evaluate(() => getComputedStyle(document.querySelector(".rv-kv")).fontFamily.includes("Manrope")), tag + "Manrope");
    if (SC) await page.screenshot({ path: path.join(SC, "revenue-" + mode + ".png"), fullPage: true });
    // ---- month picking: the arrows, then a tap on a bar
    ok(await page.locator("#rv-next").isEnabled(), tag + "next month is possible from last month");
    await page.click("#rv-next"); await page.waitForFunction((l) => document.getElementById("rv-when").textContent === l, label(0));
    await page.waitForSelector("#rv-inv");
    ok(/Invoiced S\$0\.00/i.test(await k("#rv-inv")) && /Tutor pay S\$4,336\.00/i.test(await k("#rv-pay")) && /Gross margin S\$9,812\.75/i.test(await k("#rv-mar")), tag + "this month: S$14,148.75 collected − S$4,336 tutor pay = S$9,812.75");
    ok(await page.locator("#rv-next").isDisabled(), tag + "no month after this one");
    ok(/No invoiced lessons/.test(await text(page, "#cm-rev")), tag + "empty breakdowns say so");
    ok(/month=/.test(await page.evaluate(() => location.search)) && /tab=revenue/.test(await page.evaluate(() => location.search)), tag + "the address keeps the tab and the picked month");
    await page.waitForFunction(() => window.Chart && Object.keys(window.Chart.instances).length === 1);
    await page.locator("#rv-canvas").scrollIntoViewIfNeeded();
    const box = await page.locator("#rv-canvas").boundingBox();
    const x9 = await page.evaluate(() => { const c = Object.values(window.Chart.instances)[0]; return c.scales.x.getPixelForValue(9); });
    const yb = await page.evaluate(() => { const c = Object.values(window.Chart.instances)[0]; return c.scales.y.getPixelForValue(5000); });
    await page.mouse.click(box.x + x9, box.y + yb);
    await page.waitForFunction((l) => document.getElementById("rv-when").textContent === l, label(-2)).catch(() => {});
    ok((await text(page, "#rv-when")) === label(-2), tag + "tapping the bar of two months ago opens that month");
    ok(errs.length === 0, tag + "no console errors" + (errs.length ? ": " + errs.join(" | ") : ""));
    await ctx.close();
  }
  // ---- Client view hides every amount and the chart
  for (const phone of [false, true]) {
    const tag = "[client view " + (phone ? "390" : "1100") + "] ";
    const { ctx, page, errs } = await open(browser, OWNER, { phone, client: true });
    await page.goto(BASE + "centre-money.html?id=c1&tab=revenue"); await page.waitForSelector("#rv-inv");
    await page.waitForTimeout(300);
    const all = await text(page, "#cm-rev");
    ok(!/\$\s?\d/.test(all), tag + "no amount is readable anywhere on the tab");
    ok(/S\$•••/.test(await text(page, "#rv-inv")), tag + "amounts read S$•••");
    ok(await page.locator("#rv-cw").isHidden() && await page.locator("#rv-cvnote").isVisible(), tag + "the chart is hidden and says why");
    ok(/95/.test(await text(page, "#rv-subj")), tag + "lesson counts (not money) stay visible");
    ok(await noScroll(page), tag + "no sideways scroll");
    if (SC) await page.screenshot({ path: path.join(SC, "revenue-client-" + (phone ? "phone" : "desktop") + ".png"), fullPage: true });
    await page.click("#td-cv"); await page.waitForFunction(() => window.Chart && Object.keys(window.Chart.instances).length === 1);
    ok(/S\$17,102\.75/.test(await text(page, "#rv-inv")) && await page.locator("#rv-cw").isVisible(), tag + "turning Client view off shows the amounts and draws the chart");
    ok(errs.length === 0, tag + "no console errors" + (errs.length ? ": " + errs.join(" | ") : ""));
    await ctx.close();
  }
  // ---- staff with View revenue only: Money lands on Revenue, no tutor pay anywhere
  {
    const { ctx, page, errs } = await open(browser, { members: [M(SOLO, "owner"), M(C, "staff", ["view_revenue"])], pay: false, access: { issue_invoices: false, record_payments: false, view_revenue: true, deposit_refund_start: false } }, { phone: true });
    await page.goto(BASE + "centre-money.html?id=c1"); await page.waitForSelector("#rv-inv");
    ok((await page.getAttribute("#cm-tab-rev", "aria-selected")) === "true", "[view revenue only] Money opens on Revenue");
    ok(/Tutor pay ?Hidden/i.test((await page.locator("#rv-pay").textContent()).replace(/\s+/g, " ")) && await page.locator("#rv-mar").count() === 0, "[view revenue only] tutor pay hidden, no margin tile");
    ok(!/\bpay\b/i.test(await text(page, "#rv-tut thead")), "[view revenue only] no pay column in By tutor");
    await page.waitForFunction(() => window.Chart && Object.keys(window.Chart.instances).length === 1);
    ok(await page.evaluate(() => Object.values(window.Chart.instances)[0].data.datasets.length === 2), "[view revenue only] the chart has no tutor pay line");
    ok(errs.length === 0, "[view revenue only] no console errors" + (errs.length ? ": " + errs.join(" | ") : ""));
    await ctx.close();
  }
  // ---- refused by the database: one clear message
  {
    const { ctx, page } = await open(browser, { members: [M(SOLO, "owner"), M(C, "owner")], denied: true });
    await page.goto(BASE + "centre-money.html?id=c1&tab=revenue"); await page.waitForSelector("#rv-body .cm-h2");
    ok(/View revenue/.test(await text(page, "#rv-body")), "a refusal says which permission is needed");
    await ctx.close();
  }
  await browser.close();
  console.log(fails ? fails + " FAILED" : "ALL PASS");
  process.exit(fails ? 1 : 0);
})();
