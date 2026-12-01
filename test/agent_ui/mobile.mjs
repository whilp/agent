// The page on iPhone-sized touch screens, over the fake rpc child:
//   node test/agent_ui/mobile.mjs <login URL> [screenshot dir]
// Playwright's WebKit is not always installable (the cloud's network blocks its download), so this
// uses Chromium with each iPhone's viewport, touch and pixel ratio. It checks what that can show:
// layout, tap sizes, text sizes, touch scrolling, the line's touch entry, the visual viewport
// shrinking (what the on-screen keyboard does), offline and back, and the installable parts. What
// needs a real iPhone is listed in doc/agent-mobile.md.
import { createRequire } from "node:module";
import { readFileSync } from "node:fs";
const require = createRequire(import.meta.url + "/../" + process.cwd() + "/");
let pw;
try { pw = require("playwright"); } catch { pw = createRequire(process.env.NODE_PATH + "/")("playwright"); }
const { chromium, devices } = pw;

const [login, shots = ""] = process.argv.slice(2);
const origin = new URL(login).origin;
let failed = 0;
const errors = [];
const check = (ok, what) => { console.log((ok ? "ok   " : "FAIL ") + what); if (!ok) failed++; };

const browser = await chromium.launch();
// The login cookie.
const boot = await browser.newContext();
const bp = await boot.newPage();
await bp.goto(login);
const cookies = await boot.cookies();
// "/" lists the projects; the first meta session has its own page, slot 1's.
await bp.goto(origin + "/slot/1");
const metaPath = new URL(bp.url()).pathname;

const idle = (p) => p.waitForSelector("#stop", { state: "detached", timeout: 8000 });
const send = async (p, text) => {
  await p.fill("#text", text);
  await p.dispatchEvent("#text", "input");
  await p.tap("#send");
  await p.waitForSelector("#stop", { timeout: 3000 }).catch(() => {});
  await idle(p);
};
// A touch swipe by the browser's own gesture synthesis: the page sees real touch events.
const swipe = async (p, x, y, dx, dy) => {
  const cdp = await p.context().newCDPSession(p);
  const at = (t, i) => cdp.send("Input.dispatchTouchEvent", { type: t, touchPoints: t === "touchEnd" ? [] : [{ x: x + dx * i / 12, y: y + dy * i / 12 }] });
  await at("touchStart", 0);
  for (let i = 1; i <= 12; i++) { await at("touchMove", i); await p.waitForTimeout(16); }
  await at("touchEnd", 12);
  await p.waitForTimeout(700);
  await cdp.detach();
};
const size = (p, sel) => p.locator(sel).first().evaluate((el) => { const r = el.getBoundingClientRect(); return [Math.round(r.width), Math.round(r.height)]; });
const tall = async (p, sel, what) => {
  const [w, h] = await size(p, sel);
  check(h >= 44 && w >= 44, `${what} is at least 44 px (${w}×${h})`);
};

// iOS's keyboard: the layout viewport (innerHeight, dvh, the screen Chromium lays out) keeps its size and only
// visualViewport shrinks. Chromium's own resize shrinks both, which hides the bugs iOS shows, so the page gets a
// visualViewport whose height window.__kb(px) takes from the bottom.
function iosKeyboard() {
  const real = window.visualViewport, fake = new EventTarget();
  let kb = 0;
  for (const k of ["width", "offsetLeft", "offsetTop", "pageLeft", "pageTop", "scale"]) Object.defineProperty(fake, k, { get: () => real[k] });
  Object.defineProperty(fake, "height", { get: () => real.height - kb });
  real.addEventListener("resize", () => fake.dispatchEvent(new Event("resize")));
  window.__kb = (px) => { kb = px; fake.dispatchEvent(new Event("resize")); };
  // iOS, the home-screen app most, may send no resize as the keyboard goes.
  window.__kbQuiet = (px) => { kb = px; };
  Object.defineProperty(window, "visualViewport", { get: () => fake });
}
// Where the iOS keyboard's top is: the keys and the form-accessory bar over them (about 0.45 of an iPhone's height
// in Safari, the bar included).
const kbHeight = (dev) => Math.round(dev.viewport.height * 0.45);
// What a thumb must reach with the keyboard up: on screen, under the header, above the keys, not covered.
const reachable = (p, sel) => p.evaluate((s) => {
  const el = document.querySelector(s);
  if (!el) return s + " is missing";
  const r = el.getBoundingClientRect(), vh = window.visualViewport.height, head = document.getElementById("top").getBoundingClientRect().bottom;
  if (r.height === 0) return s + " has no height";
  if (r.top < head - 1 || r.bottom > vh + 1) return `${s} is at ${Math.round(r.top)}..${Math.round(r.bottom)}, outside ${Math.round(head)}..${Math.round(vh)}`;
  const at = document.elementFromPoint(r.left + Math.min(r.width / 2, 20), (r.top + r.bottom) / 2);
  if (!at || !(el === at || el.contains(at))) return `${s} is covered by ${at && (at.id || at.className || at.tagName)}`;
  return "";
}, sel);

// The line with the keyboard up, as on an iPhone: the "/" rows, the line and Send all fit above the keys, the header
// keeps its height, and picking by tap works.
async function keyboardUp(p, dev, shot) {
  const head = (await p.locator("#top").boundingBox()).height;
  await p.tap("#text");
  await p.evaluate((px) => window.__kb(px), kbHeight(dev));
  await p.waitForTimeout(100);
  const fits = async (what) => {
    for (const sel of ["#text", "#send", "#fn"]) { const bad = await reachable(p, sel); check(bad === "", `${what}: ${bad || sel + " is above the keyboard"}`); }
  };
  await fits("keyboard up");
  await p.tap("#fn");
  await p.waitForSelector("#slash:not([hidden]) .item");
  await p.waitForTimeout(100);
  await fits("keyboard up, / rows open");
  const bad = await reachable(p, "#slash .item[aria-selected=true]");
  check(bad === "", `keyboard up, / rows open: ${bad || "the picked row shows"}`);
  check(Math.abs((await p.locator("#top").boundingBox()).height - head) <= 1, "keyboard up, / rows open: the header keeps its height");
  check(await p.evaluate(() => scrollY === 0 && document.scrollingElement.scrollTop === 0), "keyboard up, / rows open: the page itself did not scroll");
  await shot("kb-rows");
  // A tap on a function, then on a value: it runs, and the line is back, empty, above the keys.
  await p.locator("#slash .item", { hasText: "/effort" }).first().tap();
  await p.waitForFunction(() => document.getElementById("text").value === "/effort " && !document.getElementById("slash").hidden && /Effort/.test(document.getElementById("slash").textContent), null, { timeout: 3000 }).catch(() => {});
  check(await p.inputValue("#text") === "/effort ", "keyboard up: a tap on /effort puts it in the line");
  await fits("keyboard up, /effort rows");
  const row = p.locator("#slash .item", { hasText: "Effort: low" }).first();
  check((await reachable(p, "#slash .item:not([data-fill])")) === "", "keyboard up: the first value row is in reach");
  await row.scrollIntoViewIfNeeded();
  await row.tap();
  const ran = await p.waitForFunction(() => document.getElementById("effort-chip").dataset.level === "low" && document.getElementById("slash").hidden && document.getElementById("text").value === "", null, { timeout: 3000 }).then(() => true, () => false);
  check(ran, "keyboard up: a tap on a value runs it and empties the line");
  check(await p.evaluate(() => document.activeElement === document.getElementById("text")), "keyboard up: the line keeps its focus (the keyboard stays)");
  // A long text: the line grows, but stays above the keys with Send.
  await p.fill("#text", "a line\n".repeat(30));
  await p.dispatchEvent("#text", "input");
  await p.waitForTimeout(50);
  await fits("keyboard up, a long text");
  await shot("kb-long");
  await p.fill("#text", "");
  await p.dispatchEvent("#text", "input");
  await p.evaluate(() => window.__kb(0));
  await p.evaluate(() => document.getElementById("text").blur());
  await p.waitForTimeout(100);
  // The keyboard goes with no resize: once the line lets go of its focus, the composer is back at the bottom.
  await p.tap("#text");
  await p.evaluate((px) => window.__kb(px), kbHeight(dev));
  await p.waitForTimeout(100);
  await p.evaluate(() => { window.__kbQuiet(0); document.getElementById("text").blur(); });
  await p.waitForTimeout(500);
  const low = await p.evaluate(() => ({ bottom: document.getElementById("form").getBoundingClientRect().bottom, vh: innerHeight }));
  check(Math.abs(low.bottom - low.vh) <= 1, `the keyboard gone with no resize: the composer is at the bottom (${Math.round(low.bottom)} of ${low.vh})`);
}

// iOS takes a tap on something whose hover shows more (a :hover rule that turns an element on, a handler that adds one)
// as a hover alone: the click never comes, and the reader taps twice. So hovering what a reader taps shows nothing new.
async function tapsNotEaten(p) {
  await send(p, "show me markdown");
  const shown = (el) => [...el.querySelectorAll("*")].filter((e) => e.checkVisibility()).length;
  for (const sel of ["#log > .msg.user", "#log > .msg.md", "#log > details.msg.report > summary", "#log > details.runs > summary", "#log .srow:not(.archived)", "#log a:not(.archived)"]) {
    const el = p.locator(sel).last();
    if (!(await el.count())) continue;
    await el.scrollIntoViewIfNeeded();
    const host = await el.evaluateHandle((e) => e.closest("#log > *") || e);
    const before = await host.evaluate(shown);
    await el.hover();
    await p.waitForTimeout(50);
    const after = await host.evaluate(shown);
    check(after === before, `hovering ${sel} shows nothing new, so iOS does not eat its tap (${before} → ${after})`);
    await p.mouse.move(0, 0);
  }
}

// A tap on a message shows its time, and moves none of its words or the cells around it.
async function stampMovesNothing(p) {
  // A first line that reaches the right edge: a time put in the flow would push its last word down.
  await send(p, "show me markdown, with a first line long enough to reach the right edge of any phone's screen");
  const words = (sel) => p.locator(sel).last().evaluate((el) => {
    const w = document.createTreeWalker(el, NodeFilter.SHOW_TEXT, { acceptNode: (n) => n.parentElement.closest("time.ts") || !n.textContent.trim() ? NodeFilter.FILTER_REJECT : NodeFilter.FILTER_ACCEPT });
    const out = [];
    for (let n = w.nextNode(), k = 0; n && k < 6; n = w.nextNode(), k++) { const r = document.createRange(); r.selectNodeContents(n); out.push([...r.getClientRects()].map((x) => [Math.round(x.left), Math.round(x.top), Math.round(x.right)].join(":")).join(" ")); }
    const next = el.nextElementSibling;
    return out.join("|") + "#" + Math.round(el.getBoundingClientRect().height) + "#" + (next ? Math.round(next.getBoundingClientRect().top) : "");
  });
  for (const sel of ["#log > .msg.user", "#log > .msg.md"]) {
    const el = p.locator(sel).last();
    if (!(await el.count())) continue;
    await el.scrollIntoViewIfNeeded();
    const before = await words(sel);
    await el.tap({ position: { x: 20, y: 10 } });
    await p.waitForTimeout(100);
    const shown = await el.evaluate((e) => !!e.querySelector(":scope > time.ts")?.checkVisibility());
    check(shown && (await words(sel)) === before, `a tap on ${sel} shows its time and moves nothing`);
    await el.tap({ position: { x: 20, y: 10 } });
  }
}

// /go to another live (or asleep) session switches in place: no page load, the address and header are that session's,
// and the line talks to it; /go back to the meta session the same way.
async function switchInPlace(p) {
  let loads = 0;
  const count = () => loads++;
  p.on("load", count);
  const go = async (words, row, path, sid) => {
    await p.fill("#text", "/go " + words);
    await p.dispatchEvent("#text", "input");
    // A row and a header name the session by its ref: home/4 and no other (not home/45).
    const named = (r) => new RegExp("(^|\\s)" + r.replace(/[/]/g, "\\/") + "(\\s|$)");
    await p.waitForFunction((r) => [...document.querySelectorAll("#slash:not([hidden]) .item")].some((e) => new RegExp(r).test(e.textContent)), named(row).source, { timeout: 5000 });
    const t0 = Date.now();
    await p.locator("#slash .item", { hasText: named(row) }).first().tap();
    const ok = await p.waitForFunction(([path, sid]) => location.pathname === path && document.getElementById("link").className === "up" &&
      (sid === "" || new RegExp(sid).test(document.getElementById("session").textContent.trim())), [path, sid === "" ? "" : "^/?" + sid.replace(/[/]/g, "\\/") + "(\\s|$)"], { timeout: 8000 }).then(() => true, () => false);
    const was = ok ? "" : " " + JSON.stringify(await p.evaluate(() => [location.pathname, document.getElementById("link").className, document.getElementById("session").textContent.trim().slice(0, 30)]));
    check(ok && loads === 0, `/go ${words} switches to ${path} in place, with no page load (${Date.now() - t0} ms, ${loads} loads)${was}`);
  };
  await go("4", "home/4", "/s/home/4", "home/4");
  await send(p, "hello from four");
  check(await p.locator("#log .msg.user", { hasText: "hello from four" }).count() === 1, "after a switch the line talks to the session switched to");
  await go("meta", "Meta", metaPath, "");
  check(await p.locator("#log .msg.user", { hasText: "hello from four" }).count() === 0, "and back on the meta session its log is its own");
  p.off("load", count);
}

async function portrait(name) {
  const dev = devices[name];
  const ctx = await browser.newContext({ ...dev });
  await ctx.addCookies(cookies);
  await ctx.addInitScript(iosKeyboard);
  const p = await ctx.newPage();
  p.on("pageerror", (e) => { errors.push(name + ": " + e.message); if (process.env.DBG) console.log("PAGEERROR", e.message, e.stack); });
  const tag = name.toLowerCase().replace(/[^a-z0-9]+/g, "-");
  const shot = async (n) => { if (shots) await p.screenshot({ path: `${shots}/m-${tag}-${n}.png` }); };
  await p.goto(origin + "/slot/1");
  await p.waitForSelector("#link.up", { state: "attached" });
  console.log(`-- ${name} ${dev.viewport.width}×${dev.viewport.height}`);

  await keyboardUp(p, dev, shot);
  await tapsNotEaten(p);
  await stampMovesNothing(p);

  // Sizes of what a thumb hits, and the text sizes that keep iOS from zooming on focus.
  await tall(p, "#fn", "the / button");
  await tall(p, "#send", "Send");
  for (const sel of ["#text"]) {
    const px = await p.locator(sel).evaluate((el) => parseFloat(getComputedStyle(el).fontSize));
    check(px >= 16, `${sel} text is ${px}px, so focus does not zoom`);
  }

  // Flat and level: the header button's and Send's centers sit on their rows' centers, the glyphs
  // keep the content's margin, and the composer's bar reaches the screen's bottom with no band.
  const lv = await p.evaluate(() => {
    const r = (s) => document.querySelector(s).getBoundingClientRect();
    const t = document.getElementById("text"), s = r("#send"), f = r("#form");
    const cs = getComputedStyle(t);
    const line = t.getBoundingClientRect().top + parseFloat(cs.paddingTop) + parseFloat(cs.lineHeight) / 2;
    const bw = (e) => parseFloat(getComputedStyle(e).borderTopWidth);
    return { sendMid: (s.top + s.bottom) / 2, line,
      btnBorder: bw(document.getElementById("fn")), sendBorder: bw(document.getElementById("send")),
      formBottom: f.bottom, vh: innerHeight, fieldBottom: document.querySelector("#form .field").getBoundingClientRect().bottom,
      vw: innerWidth };
  });
  const bar = await p.evaluate(() => {
    const r = (id) => document.getElementById(id).getBoundingClientRect();
    const mid = (x) => Math.round((x.top + x.bottom) / 2);
    return { send: mid(r("send")), attach: mid(r("attach")), chip: mid(r("model-chip")), textBottom: r("text").bottom, sendTop: r("send").top,
      chipText: document.getElementById("model-chip").textContent.trim() };
  });
  check(bar.send === bar.attach && bar.chip === bar.send && bar.sendTop >= bar.textBottom - 1, `+, the model and Send share one bar under the text (${bar.attach}, ${bar.chip}, ${bar.send})`);
  check(bar.chipText !== "", `the bar names the model ("${bar.chipText}")`);
  await tall(p, "#attach", "the picture button");
  await tall(p, "#model-chip", "the model chip");
  check(lv.btnBorder === 0, "the composer buttons have no box");
  check(lv.sendBorder > 0 && await p.evaluate(() => getComputedStyle(document.getElementById("send")).borderRadius === "50%"), "Send is round, its border the context ring");
  check(Math.abs(lv.formBottom - lv.vh) <= 1 && lv.vh - lv.fieldBottom <= 8, `the composer sits at the bottom edge, its field ${Math.round(lv.vh - lv.fieldBottom)} px above it`);

  // A long turn with wide code: nothing makes the page wider; the block scrolls inside itself.
  await send(p, "show me markdown");
  await send(p, "run tools");
  await send(p, "edit the retries");
  const over = await p.evaluate(() => document.documentElement.scrollWidth - innerWidth);
  check(over <= 0, "no sideways scroll of the page");
  check(await p.evaluate(() => document.scrollingElement.scrollHeight <= innerHeight + 1), "the page itself does not scroll (the log does)");
  await shot("log");

  // A group row of snippets: its head is a tall tap target, and a tap opens it.
  // Held by its element: earlier pages of a long log may arrive above it (#older), and "the first" would then be another.
  const row = await p.locator("#log details.runs > summary").first().elementHandle({ timeout: 1000 }).catch(() => null);
  if (row) {
    await row.scrollIntoViewIfNeeded();
    check((await row.boundingBox()).height >= 44, "a group row is at least 44 px tall");
    await row.tap();
    check(await row.evaluate((s) => s.parentElement.open), "a tap on a group row shows its snippets");
    await shot("run-group-open");
  }

  // Tool boxes: a tap on a fold opens it, and its target is tall enough.
  const fold = await p.locator(".tool details > summary:visible").first().elementHandle({ timeout: 1000 }).catch(() => null);
  if (fold) {
    await fold.scrollIntoViewIfNeeded();
    const h = (await fold.boundingBox()).height;
    check(h >= 44, `a fold's head is at least 44 px (${Math.round(h)})`);
    const was = await fold.evaluate((s) => s.parentElement.open);
    await fold.tap();
    check(await fold.evaluate((s) => s.parentElement.open) !== was, "a tap on a fold opens or closes it");
  }

  // Touch scrolling: a swipe moves the log; a block scrolls sideways on its own.
  await send(p, "long output");
  const sc = p.locator("#scroller");
  const box = await sc.boundingBox();
  const at = () => sc.evaluate((el) => el.scrollTop);
  const end = await at();
  await swipe(p, box.x + 6, box.y + box.height / 2, 0, 500);
  const up = await at();
  check(up < end, "a swipe down scrolls the log back");
  check(await p.locator("#jump").isVisible() || up >= end - 48, "scrolled away from the end, the Latest button shows");
  if (await p.locator("#jump").isVisible()) {
    await tall(p, "#jump", "the Latest button");
    const jb = await p.locator("#jump").boundingBox(), fb = await p.locator("#form").boundingBox();
    check(jb.y + jb.height <= fb.y + 1, "the Latest button does not cover the composer");
    await p.tap("#jump");
    await p.waitForTimeout(100);
    check(await at() >= (await sc.evaluate((el) => el.scrollHeight - el.clientHeight)) - 4, "tapping Latest goes to the end");
  }
  const wide = p.locator(".tool pre, .msg.md pre").filter({ has: p.locator("xpath=.") });
  const n = await wide.count();
  let scrolled = false, overflowing = 0;
  for (let i = 0; i < n && !scrolled; i++) {
    const el = wide.nth(i);
    if (!(await el.evaluate((e) => e.scrollWidth > e.clientWidth + 8 && e.checkVisibility()))) continue;
    overflowing++;
    await el.scrollIntoViewIfNeeded();
    const b = await el.boundingBox();
    await swipe(p, b.x + b.width * 0.7, b.y + Math.min(b.height / 2, 20), -b.width * 0.5, 0);
    scrolled = (await el.evaluate((e) => e.scrollLeft)) > 0;
  }
  check(scrolled || overflowing === 0, "a wide code block scrolls sideways inside its block");
  // A swipe down on a code block or an output at its top (or one that scrolls only sideways) moves the log: the
  // swipe is not stuck in the block.
  {
    const blocks = p.locator("#log .tool pre, #log .msg.md pre");
    let tried = 0, moved = 0;
    for (let i = (await blocks.count()) - 1; i >= 0 && tried < 2; i--) {
      const el = blocks.nth(i);
      if (!(await el.evaluate((e) => e.checkVisibility() && e.getBoundingClientRect().height > 40))) continue;
      await el.scrollIntoViewIfNeeded();
      await el.evaluate((e) => { e.scrollTop = 0; });
      const b = await el.boundingBox(), sb = await sc.boundingBox();
      const y = Math.max(b.y, sb.y) + 10;
      if (y > sb.y + sb.height - 160 || (await at()) < 120) continue;
      tried++;
      const was = await at();
      await swipe(p, b.x + Math.min(b.width / 2, 120), y, 0, 140);
      if ((await at()) < was - 20) moved++;
    }
    check(tried > 0 && moved === tried, `a swipe on a code block at its top moves the log (${moved} of ${tried})`);
  }
  check(await p.evaluate(() => scrollX === 0 && document.scrollingElement.scrollLeft === 0), "and the page stays put");

  // Steer and stop by touch.
  await p.fill("#text", "slow please");
  await p.dispatchEvent("#text", "input");
  await p.tap("#send");
  await p.waitForSelector("#stop");
  await tall(p, "#stop", "Stop");
  await p.tap("#stop");
  await idle(p);
  check((await p.locator("#log .note").last().textContent()) === "stopped", "a tap on Stop stops the turn");

  // The line by touch: the / button lists the functions; typed words narrow them; a tap on a value runs it.
  await p.tap("#fn");
  await p.waitForSelector("#slash:not([hidden]) .item");
  await tall(p, "#slash .item", "a / row");
  check(await p.evaluate(() => document.activeElement === document.getElementById("text") && document.getElementById("text").value === "/"), "the / button puts / in the line, with the cursor after it");
  const room = await p.evaluate(() => { const r = document.getElementById("slash").getBoundingClientRect(); return [r.top, r.bottom, window.visualViewport.height]; });
  check(room[0] >= 0 && room[1] <= room[2], `and the rows fit the visual viewport (${Math.round(room[0])}..${Math.round(room[1])} ≤ ${Math.round(room[2])})`);
  await shot("palette");
  await p.keyboard.type("model haiku");
  await p.waitForFunction(() => /haiku/i.test(document.querySelector("#slash .item")?.textContent || ""));
  await p.locator("#slash .item", { hasText: "Haiku" }).first().tap();
  await p.waitForFunction(() => /haiku/i.test(document.getElementById("model-chip").textContent));
  const ran = await p.waitForFunction(() => document.getElementById("slash").hidden && document.getElementById("text").value === "", null, { timeout: 2000 }).then(() => true, () => false);
  check(ran, "a tap on a value runs it, closes the rows and empties the line");

  // The model chip puts /model in the line.
  await p.tap("#model-chip");
  await p.waitForFunction(() => document.getElementById("text").value === "/model " && /Opus/.test(document.getElementById("slash").textContent), null, { timeout: 3000 }).catch(() => {});
  check(await p.inputValue("#text") === "/model " && await p.isVisible("#slash"), "a tap on the model chip lists the models in the line");
  await p.fill("#text", "");

  // The chip names the model plainly; the effort chip lists the efforts and shows the choice;
  // the footer indicators shows once a request has counted it.
  check(!/claude-/.test(await p.textContent("#model-chip")), `the model chip names the model plainly ("${(await p.textContent("#model-chip")).trim()}")`);
  // The context shows as Send's round border once a request has counted it; no cache or cost figures.
  const ctxPct = await p.evaluate(() => parseFloat(document.getElementById("form").style.getPropertyValue("--ctx")) || 0);
  check(ctxPct > 0 && !(await p.locator("#stats").isVisible()), `Send's border shows the context after a turn (${ctxPct}%), and no other figures`);
  await p.tap("#effort-chip");
  await p.waitForSelector("#slash:not([hidden]) .item >> text=Effort: high");
  await p.locator("#slash .item", { hasText: "Effort: high" }).tap();
  await p.waitForFunction(() => document.getElementById("effort-chip").dataset.level === "high");
  check(true, "the effort chip picks the effort, and shows it");

  // After a send the keyboard stays up (the text keeps its focus); a swipe down on the log puts it away.
  await p.focus("#text");
  await p.fill("#text", "keep the keys");
  await p.dispatchEvent("#text", "input");
  await p.tap("#send");
  await p.waitForSelector("#log .msg.user >> text=keep the keys");
  await idle(p);
  check(await p.evaluate(() => document.activeElement === document.getElementById("text")), "after Send the text keeps its focus (the keyboard stays)");
  const lb = await p.locator("#scroller").boundingBox();
  await swipe(p, lb.x + lb.width / 2, lb.y + 60, 0, 160);
  check(await p.evaluate(() => document.activeElement !== document.getElementById("text")), "a swipe down on the log puts the keyboard away");

  // A swipe up on the log at its end moves nothing: no bounce that drags the composer.
  await p.evaluate(() => { const s = document.getElementById("scroller"); s.scrollTop = s.scrollHeight; });
  await p.evaluate(() => { window.__fy = []; const f = document.getElementById("form"); const tick = () => { window.__fy.push(f.getBoundingClientRect().top); if (window.__fy.length < 60) requestAnimationFrame(tick); }; requestAnimationFrame(tick); });
  await swipe(p, lb.x + lb.width / 2, lb.y + lb.height - 40, 0, -220);
  const fy = await p.evaluate(() => window.__fy);
  check(Math.max(...fy) - Math.min(...fy) <= 1, `a swipe up at the log's end does not move the composer (moved ${Math.round(Math.max(...fy) - Math.min(...fy))} px)`);

  // A swipe up on the composer's bar moves nothing: no page drag, no bobbing.
  const formY = (await p.locator("#form").boundingBox()).y;
  const bb = await p.locator(".bar").boundingBox();
  await p.evaluate(() => { window.__ys = []; const f = document.getElementById("form"); const tick = () => { window.__ys.push(f.getBoundingClientRect().top); if (window.__ys.length < 60) requestAnimationFrame(tick); }; requestAnimationFrame(tick); });
  await swipe(p, bb.x + bb.width / 2, bb.y + bb.height / 2, 0, -200);
  const ys = await p.evaluate(() => window.__ys);
  const spread = Math.max(...ys) - Math.min(...ys);
  check(spread <= 1 && Math.abs((await p.locator("#form").boundingBox()).y - formY) <= 1 && await p.evaluate(() => scrollY === 0), `a swipe on the composer's bar does not move it (moved ${Math.round(spread)} px)`);

  // Connections, by touch: /connect prints into the log.
  await p.fill("#text", "/connect");
  await p.dispatchEvent("#text", "input");
  await p.waitForFunction(() => document.querySelector("#slash .item")?.textContent.startsWith("/connect"));
  await p.locator("#slash .item").first().tap();
  await p.waitForFunction(() => document.querySelector("#slash .item")?.textContent.startsWith("/connect"));
  await p.locator("#slash .item").first().tap();
  await p.waitForSelector("#log > .msg.fn[open] .connections"); // the newest function shows open; earlier ones fold
  check(true, "/connect prints the connections into the log by touch");
  await shot("connect");

  // Archive / sessions: a kept session opens by tap, and Back comes home.
  await p.fill("#text", "/go archived eviction");
  await p.dispatchEvent("#text", "input");
  await p.waitForFunction(() => /^home\/\d+ .*eviction/.test(document.querySelector("#slash .item")?.textContent || ""));
  await p.locator("#slash .item").first().tap();
  await p.waitForSelector("#pastbar");
  const pbs = p.locator("#pastbar button").first();
  await tall(p, "#pastbar button", "a kept session's button");
  check(!(await p.evaluate(() => document.scrollingElement.scrollWidth > innerWidth)), "a kept session fits the width");
  await shot("session");
  await p.goBack();
  await p.waitForFunction(() => !document.getElementById("pastbar"));

  // The composer fits the width, Send fully on screen, even with a long unbroken word typed.
  await p.fill("#text", "x".repeat(300));
  await p.dispatchEvent("#text", "input");
  const fit = await p.evaluate(() => { const b = document.getElementById("send").getBoundingClientRect(), f = document.getElementById("form"); return { right: b.right, w: innerWidth, over: f.scrollWidth - f.clientWidth }; });
  check(fit.right <= fit.w && fit.over <= 0, `the composer fits the width with Send on screen (${Math.round(fit.right)} ≤ ${fit.w})`);
  await p.fill("#text", "");
  await p.dispatchEvent("#text", "input");

  // Send with rows open runs the picked row: "/sessions" opens the session list, and is not sent as a prompt.
  const sent = await p.locator("#log .msg.user").count();
  await p.fill("#text", "/sessions");
  await p.dispatchEvent("#text", "input");
  await p.waitForSelector("#slash:not([hidden]) .item");
  const lists = await p.locator("#log .msg.fn .flist").count();
  await p.tap("#send");
  await p.waitForFunction((n) => document.querySelectorAll("#log .msg.fn .flist").length > n, lists, { timeout: 5000 }).catch(async (e) => { await shot("dbg-sessions"); console.log("DBG", await p.inputValue("#text"), await p.locator("#slash").innerHTML(), await p.locator("#log .msg.user").count(), sent); throw e; });
  await p.waitForFunction(() => document.getElementById("text").value === "", null, { timeout: 2000 }).catch(() => {});
  check(await p.locator("#log .msg.user").count() === sent && await p.inputValue("#text") === "", "/sessions and Send prints the sessions into the log and is not sent as a prompt");
  await tall(p, "#log .srow", "a session row in the log");
  await shot("fn-sessions");

  // A project opens on its view: its sessions grouped, the meta session on top, rows a thumb can hit, nothing wider
  // than the screen; the line stays, and a row goes to its session.
  await p.goto(origin + "/p/1");
  await p.waitForSelector("#past .plist .srow.meta");
  const order = await p.evaluate(() => [...document.querySelectorAll("#past .plist .sgroup .gname")].map((e) => e.textContent));
  const first = await p.evaluate(() => document.querySelector("#past .plist .slist > :first-child")?.matches(".spinned") && !!document.querySelector("#past .plist .spinned > .srow.meta:first-child"));
  check(first && !order.includes("Meta") && order.indexOf("Archived") > order.indexOf("Idle") && order.indexOf("Idle") >= 0, `the project's view has the pinned rows on top, meta first, then Idle, then Archived (${order.join(", ")})`);
  check(await p.locator("#past .plist .srow").first().evaluate((e) => e.classList.contains("meta")), "the meta session is the first row");
  check(await p.evaluate(() => document.documentElement.scrollWidth <= innerWidth), "the project's view is no wider than the screen");
  check(await p.locator("#text").isVisible(), "the line stays under the project's view");
  await tall(p, "#past .srow", "a row of the project's view");
  await shot("project-view");
  await p.tap("#past details.sfold[data-group=archived] > summary");
  await p.waitForSelector("#past details.sfold[open] .srow.archived");
  await shot("project-view-archived");
  await p.waitForTimeout(5600);
  check(await p.locator("#past details.sfold[data-group=archived][open]").count() === 1, "the archived group stays open as the view draws itself again");
  await p.tap("#past details.sfold[data-group=idle] > summary");
  await p.waitForTimeout(400);
  await p.reload();
  await p.waitForSelector("#past .plist .srow.meta");
  check(await p.locator("#past details.sfold[data-group=idle]:not([open])").count() === 1 && await p.locator("#past details.sfold[data-group=archived][open]").count() === 1,
    "the groups stay as the reader left them on the next load (" + (await p.context().cookies()).filter((c) => c.name === "agent_folds").map((c) => c.value) + ")");
  await p.tap("#past details.sfold[data-group=idle] > summary");
  await p.tap("#past details.sfold[data-group=archived] > summary");
  await p.waitForTimeout(400);
  // (The meta row: an asleep one would wake, and the line's /go check below wants one asleep.)
  const to = await p.locator("#past .srow.meta").first().getAttribute("href");
  await p.locator("#past .srow.meta").first().tap();
  await p.waitForURL((u) => u.pathname === to, { timeout: 5000 }).catch(() => {});
  check(new URL(p.url()).pathname === to, `a row goes to its session (${to})`);
  check(await p.evaluate(() => performance.getEntriesByType("navigation").length === 1 && !document.querySelector("#past .plist")), "in place, by htmx: the page did not load again");
  await p.goto(origin + "/slot/1");
  await p.waitForSelector("#link.up", { state: "attached" });

  // "/go " lists the sessions in the line; their rows carry detail columns and wrap rather than cut off.
  await p.fill("#text", "/go ");
  await p.dispatchEvent("#text", "input");
  await p.waitForSelector("#slash .item .cols");
  check(await p.locator("#slash .item .cols").count() >= 1, "session rows carry detail columns (model, messages, cost, day)");
  const pcut = await p.evaluate(() => [...document.querySelectorAll("#slash .item")].filter((e) => e.scrollWidth > e.clientWidth + 1).length);
  check(pcut === 0, "no session row in the line is cut off");
  await shot("session-picker");
  await p.fill("#text", "");
  await p.dispatchEvent("#text", "input");

  // The full list page and a session's detail, by touch: whole titles, tall rows, the actions.
  await p.goto(origin + "/list");
  await p.waitForSelector("#past .srow");
  check(await p.locator("#past .srow").count() >= 3, "the session list shows the sessions");
  const cut = await p.evaluate(() => [...document.querySelectorAll(".srow .stitle, .srow .smeta")].filter((e) => e.scrollWidth > e.clientWidth + 1).length);
  check(cut === 0, "no title or line of facts is cut off");
  check(await p.evaluate(() => document.scrollingElement.scrollWidth <= innerWidth), "the list fits the width");
  const rh = (await p.locator("#past .srow").first().boundingBox()).height;
  check(rh >= 44, `a row is at least 44 px (${Math.round(rh)})`);
  await shot("sessions");
  // A row goes to its session; its detail is the kept page's Info, or /info/<id>.
  const pick = p.locator("#past .srow.archived").first();
  const want = (await pick.locator(".stitle").textContent()).replace(/^\S+\s*/, "").trim();
  await p.goto(origin + "/info/" + await pick.getAttribute("data-id"));
  await p.waitForSelector("#past .sinfo");
  check(await p.locator(".sinfo dd").count() >= 3, "a session's detail lists its facts");
  await p.waitForFunction(() => !!document.querySelector(".sinfo h2"));
  check((await p.locator(".sinfo h2").textContent()).includes(want), `its whole title shows ("${want.slice(0, 30)}")`);
  check(await p.evaluate(() => document.scrollingElement.scrollWidth <= innerWidth && [...document.querySelectorAll(".sinfo dd, .sinfo h2, .sinfo .sfirst")].every((e) => e.scrollWidth <= e.clientWidth + 1)), "nothing in it is cut off");
  await tall(p, ".sinfo .sacts button", "a detail action");
  await shot("detail");
  await p.locator(".sinfo .sacts button", { hasText: "Read it" }).tap();
  await p.waitForSelector("#pastbar >> text=Read only");
  await p.locator("#pastbar button.flat", { hasText: "Info" }).tap();
  await p.waitForSelector("#past .sinfo");
  check(true, "a kept session's Info link opens its detail");
  await p.goto(origin + "/slot/1");
  await p.waitForSelector("#link.up", { state: "attached" });

  // The keyboard: the visual viewport shrinks; the composer must stay on screen, the header too.
  await p.tap("#text");
  const full = dev.viewport.height, kb = Math.round(full * 0.42);
  await p.setViewportSize({ width: dev.viewport.width, height: full - kb });
  await p.waitForTimeout(150);
  const vis = await p.evaluate(() => {
    const f = document.getElementById("form").getBoundingClientRect(), h = document.getElementById("top").getBoundingClientRect();
    const v = window.visualViewport;
    return { formBottom: f.bottom, vh: v.height, headTop: h.top, scrollY: scrollY, area: document.getElementById("scroller").clientHeight };
  });
  const gap = await p.evaluate(() => window.visualViewport.height - document.querySelector("#form .field").getBoundingClientRect().bottom);
  check(gap <= 8, `with the keyboard up the composer sits right on it (${Math.round(gap)} px between)`);
  check(vis.formBottom <= vis.vh + 1, `with the keyboard up the composer is above it (${Math.round(vis.formBottom)} ≤ ${Math.round(vis.vh)})`);
  check(vis.headTop >= 0 && vis.scrollY === 0, "and the header stays in view");
  check(vis.area >= 60, `and the log keeps room (${Math.round(vis.area)} px)`);
  await shot("keyboard");
  await p.setViewportSize(dev.viewport);

  // Leaving the app and coming back: the keyboard is not left open over the page; after a while
  // away the event stream opens afresh in place (no reload), with the log whole and once, and the draft kept.
  const setHidden = (h) => p.evaluate((hid) => {
    Object.defineProperty(document, "hidden", { configurable: true, get: () => hid });
    document.dispatchEvent(new Event("visibilitychange"));
  }, h);
  await p.fill("#text", "half a thought");
  await p.dispatchEvent("#text", "input");
  await p.focus("#text");
  const seen = await p.locator("#log .msg.user").count();
  await setHidden(true);
  check(await p.evaluate(() => document.activeElement !== document.getElementById("text")), "leaving the app drops the composer's focus (no keyboard on return)");
  await p.evaluate(() => { const n = Date.now; Date.now = () => n() + 60000; window.__same = true; });
  const t0 = Date.now();
  const opened = p.waitForRequest((r) => r.url().includes("/ui/events"), { timeout: 5000 }).then(() => true, () => false);
  await setHidden(false);
  check(await opened, "on return the event stream is opened afresh");
  // The stream is opened afresh, in place: no reload of the page, and the log comes back whole, once.
  await p.waitForSelector("#link:not(.up)", { timeout: 2000 }).catch(() => {});
  await p.waitForSelector("#link.up", { state: "attached", timeout: 8000 });
  await p.waitForFunction((n) => document.querySelectorAll("#log .msg.user").length === n, seen, { timeout: 5000 }).catch(() => {});
  check(await p.evaluate(() => window.__same === true), `after a long absence the page is not loaded again (back in ${Date.now() - t0} ms)`);
  await p.waitForTimeout(300);
  check(await p.locator("#log .msg.user").count() === seen, `and its log is whole, once (${seen})`);
  check(await p.inputValue("#text") === "half a thought", "and the draft is there");
  await p.fill("#text", "");
  await p.dispatchEvent("#text", "input");

  // Offline: the dot says so; online again, the log is whole and not doubled.
  const users = () => p.locator("#log .msg.user").count();
  const before = await users();
  await ctx.setOffline(true);
  await p.evaluate(() => window.dispatchEvent(new Event("offline")));
  await p.waitForSelector("#link.down", { timeout: 15000 }).catch(() => {});
  check(await p.locator("#link.down").count() === 1, "offline shows the link as down");
  await p.fill("#text", "kept draft");
  await p.dispatchEvent("#text", "input");
  await ctx.setOffline(false);
  await p.evaluate(() => window.dispatchEvent(new Event("online")));
  await p.waitForSelector("#link.up", { state: "attached", timeout: 20000 });
  await p.waitForTimeout(400);
  check(await users() === before, `back online, each message is there once (${before})`);
  check(await p.inputValue("#text") === "kept draft", "and a draft in the composer survives the reconnect");
  await p.fill("#text", "");
  await p.dispatchEvent("#text", "input");

  // A long press on a prompt opens its menu (iOS sends no contextmenu); its rows are tall enough.
  {
    const said = p.locator("#log > .msg.user").last();
    await said.scrollIntoViewIfNeeded();
    const b = await said.boundingBox();
    const cdp = await p.context().newCDPSession(p);
    await cdp.send("Input.dispatchTouchEvent", { type: "touchStart", touchPoints: [{ x: b.x + 30, y: b.y + b.height / 2 }] });
    await p.waitForTimeout(700);
    await cdp.send("Input.dispatchTouchEvent", { type: "touchEnd", touchPoints: [] });
    await cdp.detach();
    check(await p.isVisible("#menu") && await p.locator("#menu button").count() === 3, "a long press on a prompt opens its menu");
    if (await p.isVisible("#menu")) {
      await tall(p, "#menu button", "a menu row");
      const mb = await p.locator("#menu").boundingBox();
      check(mb.x >= 0 && mb.x + mb.width <= dev.viewport.width, "the menu fits the screen");
      await shot("prompt-menu");
      await p.tap("#menu button:has-text('Edit and resend')");
      // The prompt's words, not its time stamp.
      const words = await said.evaluate((el) => { const c = el.cloneNode(true); for (const t of c.querySelectorAll("time.ts")) t.remove(); return c.textContent.trim(); });
      check(await p.inputValue("#text") === words, "Edit and resend puts the prompt in the composer");
      await p.fill("#text", "");
      await p.dispatchEvent("#text", "input");
    }
  }
  // Last, and on one screen: the switch wakes session 4, and the other screens' checks want it asleep.
  if (name === "iPhone 15 Pro Max") await switchInPlace(p);
  await ctx.close();
}

async function landscape(name) {
  const dev = devices[name];
  const ctx = await browser.newContext({ ...dev });
  await ctx.addCookies(cookies);
  const p = await ctx.newPage();
  p.on("pageerror", (e) => { errors.push(name + ": " + e.message); if (process.env.DBG) console.log("PAGEERROR", e.message, e.stack); });
  await p.goto(origin + "/slot/1");
  await p.waitForSelector("#link.up", { state: "attached" });
  console.log(`-- ${name} ${dev.viewport.width}×${dev.viewport.height}`);
  const tag = name.toLowerCase().replace(/[^a-z0-9]+/g, "-");
  if (shots) await p.screenshot({ path: `${shots}/m-${tag}.png` });
  const room = await p.locator("#scroller").evaluate((el) => el.clientHeight);
  check(room >= 100, `the log keeps ${room} px of a landscape screen`);
  check(await p.evaluate(() => document.documentElement.scrollWidth <= innerWidth), "no sideways scroll");
  await tall(p, "#fn", "the / button");
  await ctx.close();
}

// A browser that does not say "touch" (hover and pointer reports like a mouse) but is phone-narrow
// gets the touch layout all the same.
{
  const ctx = await browser.newContext({ viewport: { width: 390, height: 700 } });
  await ctx.addCookies(cookies);
  const p = await ctx.newPage();
  await p.goto(origin + "/slot/1");
  await p.waitForSelector("#link.up", { state: "attached" });
  await tall(p, "#fn", "(narrow, no touch) the / button");
  await tall(p, "#send", "(narrow, no touch) Send");
  await ctx.close();
}
for (const n of ["iPhone SE", "iPhone 13", "iPhone 15 Pro Max"]) await portrait(n);
for (const n of ["iPhone SE landscape", "iPhone 13 landscape"]) await landscape(n);

// The home-screen app on an iPhone 16 Pro, as neo's events show it: a 402×874 screen, a 62 px status bar inset, and
// innerHeight (and 100dvh) 812, short by that inset, while the page is drawn from the screen's top. The body must
// reach the screen's bottom, so the composer sits on the home indicator's inset and not 62 px above it.
{
  const ctx = await browser.newContext({ ...devices["iPhone 13"], viewport: { width: 402, height: 812 }, screen: { width: 402, height: 874 } });
  await ctx.addCookies(cookies);
  await ctx.addInitScript(() => {
    Object.defineProperty(navigator, "standalone", { get: () => true });
    Object.defineProperty(screen, "height", { get: () => 874 });
    Object.defineProperty(screen, "width", { get: () => 402 });
  });
  const p = await ctx.newPage();
  p.on("pageerror", (e) => errors.push("standalone: " + e.message));
  const cdp = await ctx.newCDPSession(p);
  const insets = await cdp.send("Emulation.setSafeAreaInsetsOverride", { insets: { top: 62, bottom: 34, left: 0, right: 0 } }).then(() => true, () => false);
  await p.goto(origin + "/");
  await p.waitForSelector("#link.up", { state: "attached" });
  console.log("-- home-screen app, short viewport 402×812 of 874");
  if (!insets) console.log("skip (this Chromium has no safe-area override)");
  else {
    const at = await p.evaluate(() => ({ body: document.body.getBoundingClientRect().height, form: document.getElementById("form").getBoundingClientRect().bottom }));
    check(at.body === 874 && at.form === 874, `the body and the composer reach the screen's bottom (body ${at.body}, composer ends at ${at.form} of 874)`);
    // The keyboard up and gone again: still at the bottom.
    await p.tap("#text");
    await p.evaluate(() => document.getElementById("text").blur());
    await p.waitForTimeout(500);
    const again = await p.evaluate(() => document.getElementById("form").getBoundingClientRect().bottom);
    check(again === 874, `after the line had the focus, the composer ends at the screen's bottom (${again})`);
    if (shots) await p.screenshot({ path: `${shots}/m-standalone-short.png` });
  }
  await ctx.close();
}

// What makes it installable and native-feeling, read from the page's own head.
{
  const html = await (await bp.request.get(origin + "/")).text();
  const css = await (await bp.request.get(origin + "/app.css")).text();
  const meta = (n) => (html.match(new RegExp(`<meta name="${n}" content="([^"]*)"`)) || [])[1];
  check(/viewport-fit=cover/.test(meta("viewport") || ""), "the viewport covers the notch (viewport-fit=cover)");
  check(!/maximum-scale|user-scalable/.test(meta("viewport") || ""), "and still lets people zoom");
  check(meta("apple-mobile-web-app-capable") === "yes", "the home-screen app runs standalone");
  check(["black-translucent", "black", "default"].includes(meta("apple-mobile-web-app-status-bar-style")), "the status bar style is set");
  check(!!meta("theme-color"), "the theme color is set");
  for (const side of ["top", "right", "bottom", "left"]) check(css.includes(`safe-area-inset-${side}`), `the CSS honors safe-area-inset-${side}`);
  const icon = Buffer.from(await (await bp.request.get(origin + "/apple-touch-icon.png")).body());
  check(icon.readUInt32BE(16) === 180 && icon.readUInt32BE(20) === 180, "the apple-touch-icon is 180×180");
  const manifest = await (await bp.request.get(origin + "/manifest.webmanifest")).json();
  check(manifest.display === "standalone" && manifest.start_url === "/", "the manifest is standalone from /");
}

check(errors.length === 0, "no script errors" + (errors.length ? ": " + errors.slice(0, 3).join(" | ") : ""));
await browser.close();
console.log(failed ? `${failed} failed` : "mobile: all passed");
process.exit(failed ? 1 : 0);
