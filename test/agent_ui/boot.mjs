// The page's first script (boot.js) and the service worker's keeping of named files, in a browser:
//   node test/agent_ui/boot.mjs <login URL>
// - a page that comes up sends its "boot" line and connects;
// - a script that throws, or does not load, shows "Page error" on the page and reaches /events/recent.json at once;
// - a "?v=" URL whose hash the server no longer has (a page older than its files) is not kept by the service worker.
import { createRequire } from "node:module";
const require = createRequire(import.meta.url + "/../" + process.cwd() + "/");
let pw;
try { pw = require("playwright"); } catch { pw = createRequire(process.env.NODE_PATH + "/")("playwright"); }
const { chromium, devices } = pw;

const [login] = process.argv.slice(2);
const origin = new URL(login).origin;
let failed = 0;
const check = (ok, what) => { console.log((ok ? "ok   " : "FAIL ") + what); if (!ok) failed++; };
const browser = await chromium.launch();
// Signed in once, to read what the server kept.
const reader = await browser.newContext();
await (await reader.newPage()).goto(login);
const until = async (f) => { for (let i = 0; i < 25; i++) { if (await f()) return true; await new Promise((d) => setTimeout(d, 200)); } return false; };
const recent = async (_p, name) => (await (await reader.request.get(origin + "/events/recent.json?n=200")).json()).events.filter((e) => e.name === name);

// A page that comes up.
{
  const ctx = await browser.newContext(devices["iPhone 13"]);
  const p = await ctx.newPage();
  await p.goto(login);
  await p.waitForFunction(() => document.getElementById("link").className === "up", null, { timeout: 8000 }).catch(() => {});
  check(await p.$eval("#link", (e) => e.className) === "up", "the page connects");
  check(await p.evaluate(() => document.scripts[0].src.includes("/boot.js?v=")), "boot.js is the page's first script, by its content");
  check(await until(async () => (await recent(p, "start")).some((e) => e.kind === "boot")), "the page sent its boot line");
  await ctx.close();
}

// A script that throws, and one that does not load.
for (const [what, file, answer, said] of [
  ["a script that throws", "app.js", { contentType: "text/javascript", body: "const x = ;" }, "boot.js"],
  ["a script that does not load", "cells.js", { status: 404, body: "" }, "boot.load"],
]) {
  const ctx = await browser.newContext(devices["iPhone 13"]);
  const p = await ctx.newPage();
  await p.route("**/" + file + "?v=*", (r) => r.fulfill(answer));
  const before = (await recent(p, said)).length;
  await p.goto(login);
  await until(async () => (await p.$eval("#notice", (e) => e.textContent)).includes("Page error"));
  const notice = await p.$eval("#notice", (e) => e.textContent);
  check(notice.includes("Page error") && notice.includes(file), `${what} shows on the page (${notice.slice(0, 80)})`);
  check(await until(async () => (await recent(p, said)).length > before), `${what} reaches the server at once`);
  await ctx.close();
}

// A page older than its files asks for a hash the server no longer has: the answer is today's file, not kept.
{
  const ctx = await browser.newContext();
  const p = await ctx.newPage();
  await p.goto(login);
  await p.evaluate(() => navigator.serviceWorker.ready);
  await p.reload();
  await p.waitForFunction(() => !!navigator.serviceWorker.controller, null, { timeout: 5000 });
  const kept = await p.evaluate(async () => {
    await fetch("/line.js?v=0000000000000000");
    const real = document.querySelector("script[src^='/line.js?v=']").getAttribute("src");
    await fetch(real);
    await new Promise((done) => setTimeout(done, 300));
    const names = [];
    for (const k of await caches.keys()) for (const r of await (await caches.open(k)).keys()) names.push(new URL(r.url).pathname + new URL(r.url).search);
    return { stale: names.includes("/line.js?v=0000000000000000"), real: names.includes(real) };
  });
  check(!kept.stale, "the service worker does not keep a file under a hash it is not");
  check(kept.real, "the service worker keeps a file under its own hash");
  await ctx.close();
}

await browser.close();
if (failed) { console.log(failed + " failed"); process.exit(1); }
console.log("all ok");
