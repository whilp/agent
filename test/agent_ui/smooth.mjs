// Measures how smoothly a streamed answer renders: node churn in the live box, how far the log moves in one frame,
// layout shift, and the hand-off from the live box to the message. Usage: node smooth.mjs <login URL> [desktop|iphone]
import { createRequire } from "node:module";
const require = createRequire(process.env.NODE_PATH + "/");
const { chromium, devices } = require("playwright");
const [login, kind = "desktop"] = process.argv.slice(2);
const browser = await chromium.launch();
const ctx = await browser.newContext(kind === "iphone" ? { ...devices["iPhone 13"] } : { viewport: { width: 1100, height: 760 }, deviceScaleFactor: 1 });
const p = await ctx.newPage();
await p.goto(login);
await p.waitForSelector("#link.up", { state: "attached" });
await p.waitForTimeout(2500);
await p.evaluate(() => {
  const live = document.getElementById("live"), sc = document.getElementById("scroller");
  const m = (window.m = { removed: 0, added: 0, frames: 0, maxJump: 0, jumps: 0, shift: 0, steps: [], handoff: 0 });
  new MutationObserver((rs) => { for (const r of rs) { m.removed += [...r.removedNodes].filter((n) => n.nodeType === 1 && !n.classList.contains("typing")).length; m.added += [...r.addedNodes].filter((n) => n.nodeType === 1 && !n.classList.contains("typing")).length; } }).observe(live, { childList: true, subtree: true });
  new PerformanceObserver((l) => { for (const e of l.getEntries()) if (!e.hadRecentInput) m.shift += e.value; }).observe({ type: "layout-shift", buffered: true });
  let last = sc.scrollTop;
  const tick = () => { const d = Math.abs(sc.scrollTop - last); if (d > 0) { m.steps.push(Math.round(d)); m.jumps++; if (d > m.maxJump) m.maxJump = d; } last = sc.scrollTop; m.frames++; requestAnimationFrame(tick); };
  requestAnimationFrame(tick);
  // The last assistant message's height against the live box's, at the moment of the hand-off.
  new MutationObserver(() => {
    if (live.childElementCount === 0 && window.lastLiveH) m.handoff = Math.abs((window.lastLiveH) - (document.querySelector("#log > .msg.assistant:last-of-type")?.getBoundingClientRect().height || 0));
    else window.lastLiveH = live.getBoundingClientRect().height;
  }).observe(live, { childList: true, subtree: true });
});
await p.fill("#text", "essay please");
await p.click("#send");
await p.waitForSelector("#stop", { state: "attached" });
await p.waitForSelector("#stop", { state: "detached", timeout: 60000 });
await p.waitForTimeout(600);
const m = await p.evaluate(() => ({ ...window.m, steps: window.m.steps.slice(0, 40).join(",") }));
console.log(kind, JSON.stringify(m));
await browser.close();
