// A long log in a browser: the page is drawn with its end, fetches one earlier page at once, and the rest as the
// reader scrolls back, never moving what they look at; a shut box fetches its body as it opens.
//   node test/agent_ui/older.mjs <login URL of a server run with FAKE_MANY=400> [screenshot dir]
import { createRequire } from "node:module";
const require = createRequire(import.meta.url + "/../" + process.cwd() + "/");
let pw;
try { pw = require("playwright"); } catch { pw = createRequire(process.env.NODE_PATH + "/")("playwright"); }
const { chromium } = pw;

const [login, shots = ""] = process.argv.slice(2);
const origin = new URL(login).origin;
let failed = 0;
const check = (ok, what) => { console.log((ok ? "ok   " : "FAIL ") + what); if (!ok) failed++; };
const until = async (f, n = 40) => { for (let i = 0; i < n; i++) { if (await f()) return true; await new Promise((d) => setTimeout(d, 150)); } return false; };

const browser = await chromium.launch();
const ctx = await browser.newContext({ viewport: { width: 1000, height: 800 } });
const p = await ctx.newPage();
// The first frame, before the deferred scripts run: the log shows already, at its end (no empty page, then the log).
await p.addInitScript(() => {
  requestAnimationFrame(() => {
    const log = document.getElementById("log"), sc = document.getElementById("scroller");
    window.firstFrame = { shown: !!log && getComputedStyle(log).display !== "none" && log.childElementCount > 0,
      end: !!sc && sc.scrollTop + sc.clientHeight >= sc.scrollHeight - 48, scripts: document.documentElement.classList.contains("ready") };
  });
});
const older = [];
p.on("request", (r) => { if (r.url().includes("/ui/older")) older.push(r.url()); });
await p.goto(login);
await p.waitForFunction(() => document.getElementById("link").className === "up", null, { timeout: 10000 });
older.length = 0;
await p.goto(origin + "/slot/1");
await p.waitForFunction(() => document.getElementById("link").className === "up", null, { timeout: 10000 });
const ff = await p.evaluate(() => window.firstFrame);
check(ff && ff.shown && ff.end, `the first frame shows the log at its end (${JSON.stringify(ff)})`);
await p.evaluate(() => { window.sameDocument = true; });

const html = await (await ctx.request.get(origin + "/slot/1")).text();
check(html.length < 64 * 1024, `the page of a 400-prompt session is small (${Math.round(html.length / 1024)} KB)`);
check(html.includes(">answer 400<") && !html.includes(">answer 1<"), "the page has the log's end, not its start");
check(!html.includes("output 400\noutput 400"), "the page has no shut box's body");

const answers = () => p.evaluate(() => [...document.querySelectorAll("#log")].map((l) => (l.textContent.match(/answer \d+/g) || []).length)[0]);
const atEnd = () => p.evaluate(() => { const s = document.getElementById("scroller"); return s.scrollTop + s.clientHeight >= s.scrollHeight - 48; });
check(await until(async () => older.length >= 1), "one earlier page is fetched as the page loads");
await new Promise((d) => setTimeout(d, 600));
const first = await answers();
check(older.length === 1 && first < 400, `only that one (${older.length} fetches, ${first} of 400 answers)`);
check(await atEnd(), "the page stays at its end as the earlier page goes above");

// Back to the top, step by step: each step keeps what the reader looks at in place.
let moved = 0, steps = 0;
while (await p.evaluate(() => !!document.querySelector("#older[hx-get]")) && steps < 200) {
  steps++;
  const before = await p.evaluate(() => {
    const s = document.getElementById("scroller");
    s.scrollTop = Math.max(0, s.scrollTop - s.clientHeight);
    const el = document.elementFromPoint(500, 300);
    const cell = el && el.closest("#log > *");
    return cell ? { i: [...cell.parentElement.children].indexOf(cell), top: cell.getBoundingClientRect().top, text: cell.textContent.slice(0, 40) } : null;
  });
  await new Promise((d) => setTimeout(d, 120));
  if (before) {
    const now = await p.evaluate((t) => {
      const cell = [...document.querySelectorAll("#log > *")].find((c) => c.textContent.slice(0, 40) === t);
      return cell ? cell.getBoundingClientRect().top : null;
    }, before.text);
    if (now !== null && Math.abs(now - before.top) > 2) moved++;
  }
}
check(await until(async () => await p.evaluate(() => !document.querySelector("#older[hx-get]"))), `scrolling back fetches the rest (${older.length} fetches)`);
check(moved === 0, `what the reader looks at never moves as pages go above (${moved} of ${steps} moved)`);
const all = await p.evaluate(() => (document.getElementById("log").textContent.match(/answer \d+/g) || []));
check(all.length === 400 && new Set(all).size === 400, `every answer is there once (${all.length}, ${new Set(all).size} distinct)`);
check(await p.evaluate(() => document.getElementById("log").textContent.includes("prompt 1")), "the first prompt is there");

// A shut box fetches its body as it opens.
const box = p.locator('#log details.output[hx-get]').last();
check(await box.count() === 1, "a shut output box has no body yet");
await p.evaluate(() => { const g = [...document.querySelectorAll("#log details.output[hx-get]")].pop(); let d = g; while (d) { if (d.tagName === "DETAILS") d.open = true; d = d.parentElement && d.parentElement.closest("details"); } });
check(await until(async () => (await box.locator("pre.out").count()) === 1), "opening it fetches what it printed");
check(/output \d+/.test(await box.locator("pre.out").textContent()), "and shows it");
check(await p.evaluate(() => window.sameDocument === true), "the page never reloaded");
if (shots) await p.screenshot({ path: shots + "/older.png" });

await browser.close();
console.log(failed ? `${failed} failed` : "all ok");
process.exit(failed ? 1 : 0);
