// The page on iPhone-sized touch screens, over the fake rpc child:
//   node test/agent_ui/mobile.mjs <login URL> [screenshot dir]
// Playwright's WebKit is not always installable (the cloud's network blocks its download), so this
// uses Chromium with each iPhone's viewport, touch and pixel ratio. It checks what that can show:
// layout, tap sizes, text sizes, touch scrolling, the palette's touch entry, the visual viewport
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

async function portrait(name) {
  const dev = devices[name];
  const ctx = await browser.newContext({ ...dev });
  await ctx.addCookies(cookies);
  const p = await ctx.newPage();
  p.on("pageerror", (e) => errors.push(name + ": " + e.message));
  const tag = name.toLowerCase().replace(/[^a-z0-9]+/g, "-");
  const shot = async (n) => { if (shots) await p.screenshot({ path: `${shots}/m-${tag}-${n}.png` }); };
  await p.goto(origin + "/");
  await p.waitForSelector("#link.up");
  console.log(`-- ${name} ${dev.viewport.width}×${dev.viewport.height}`);

  // Sizes of what a thumb hits, and the text sizes that keep iOS from zooming on focus.
  await tall(p, "#open-palette", "the palette button");
  check(await p.locator("#open-palette").isVisible() && !(await p.locator("#open-palette kbd").isVisible()), "the palette button names itself for touch, not by a key");
  await tall(p, "#send", "Send");
  for (const sel of ["#text", "#q"]) {
    const px = await p.locator(sel).evaluate((el) => parseFloat(getComputedStyle(el).fontSize));
    check(px >= 16, `${sel} text is ${px}px, so focus does not zoom`);
  }

  // Flat and level: the header button's and Send's centers sit on their rows' centers, the glyphs
  // keep the content's margin, and the composer's bar reaches the screen's bottom with no band.
  const lv = await p.evaluate(() => {
    const r = (s) => document.querySelector(s).getBoundingClientRect();
    const h = r("header#top"), o = r("#open-palette"), t = document.getElementById("text"), s = r("#send"), f = r("#form"), sc = r("#scroller");
    const cs = getComputedStyle(t);
    const line = t.getBoundingClientRect().top + parseFloat(cs.paddingTop) + parseFloat(cs.lineHeight) / 2;
    const bw = (e) => parseFloat(getComputedStyle(e).borderTopWidth);
    return { headMid: (h.top + h.bottom - 1) / 2, btnMid: (o.top + o.bottom) / 2, sendMid: (s.top + s.bottom) / 2, line,
      btnBorder: bw(document.getElementById("open-palette")), sendBorder: bw(document.getElementById("send")),
      formBottom: f.bottom, vh: innerHeight, fieldBottom: document.querySelector("#form .field").getBoundingClientRect().bottom,
      bodyPadL: parseFloat(getComputedStyle(document.body).paddingLeft), textLeft: t.getBoundingClientRect().left + parseFloat(cs.paddingLeft),
      openRight: o.right - parseFloat(getComputedStyle(document.getElementById("open-palette")).paddingRight), vw: innerWidth };
  });
  check(Math.abs(lv.headMid - lv.btnMid) <= 1.5, `the Commands button is centered in the header (${lv.btnMid} vs ${lv.headMid})`);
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
  check(lv.btnBorder === 0 && lv.sendBorder === 0, "the header and composer buttons have no box");
  check(Math.abs(lv.formBottom - lv.vh) <= 1 && lv.vh - lv.fieldBottom <= 8, `the composer sits at the bottom edge, its field ${Math.round(lv.vh - lv.fieldBottom)} px above it`);
  check(Math.abs(lv.vw - lv.openRight - 12) <= 1, "the Commands label keeps the content's 12 px margin (its touch area reaches past it)");

  // A long turn with wide code: nothing makes the page wider; the block scrolls inside itself.
  await send(p, "show me markdown");
  await send(p, "run tools");
  await send(p, "edit the retries");
  const over = await p.evaluate(() => document.documentElement.scrollWidth - innerWidth);
  check(over <= 0, "no sideways scroll of the page");
  check(await p.evaluate(() => document.scrollingElement.scrollHeight <= innerHeight + 1), "the page itself does not scroll (the log does)");
  await shot("log");

  // Tool boxes: a tap on a fold opens it, and its target is tall enough.
  const fold = p.locator(".tool details > summary").first();
  if (await fold.count()) {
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

  // The palette by touch: the button, a search, a tap on a row.
  await p.tap("#open-palette");
  await p.waitForSelector("#palette[open] #results .item");
  await tall(p, "#results .item", "a palette row");
  check(await p.evaluate(() => !document.getElementById("q").readOnly && document.activeElement === document.getElementById("q")), "opening the palette by touch puts the cursor in its search");
  const room = await p.evaluate(() => { const r = document.getElementById("palette").getBoundingClientRect(); return [r.bottom, window.visualViewport.height]; });
  check(room[0] <= room[1], `and the palette fits the visual viewport (${Math.round(room[0])} ≤ ${Math.round(room[1])})`);
  await shot("palette");
  const pb = await p.locator("#palette").boundingBox();
  check(pb.x >= 0 && pb.x + pb.width <= dev.viewport.width && pb.y >= 0, "the palette fits the screen");
  await p.tap("#q");
  await p.keyboard.type("haiku");
  await p.waitForFunction(() => /haiku/i.test(document.querySelector("#results .item")?.textContent || ""));
  await p.locator("#results .item").first().tap();
  await p.waitForFunction(() => /haiku/i.test(document.getElementById("model-chip").textContent));
  await p.waitForFunction(() => !document.getElementById("palette").open, null, { timeout: 2000 }).catch(() => {});
  check(!(await p.evaluate(() => document.getElementById("palette").open)), "a tap on a row runs it and closes the palette");
  check(await p.evaluate(() => document.activeElement !== document.getElementById("text")), "after a palette row runs, the keyboard stays down");
  // A tap outside the dialog closes it.
  await p.tap("#open-palette");
  await p.waitForSelector("#palette[open]");
  await p.touchscreen.tap(dev.viewport.width / 2, dev.viewport.height - 6);
  await p.waitForFunction(() => !document.getElementById("palette").open, null, { timeout: 2000 }).catch(() => {});
  check(!(await p.evaluate(() => document.getElementById("palette").open)), "a tap on the backdrop closes the palette");

  // The model chip opens the model picker.
  await p.tap("#model-chip");
  await p.waitForSelector('#palette[open] #results .scope[data-scope="Model"]', { timeout: 3000 }).catch(() => {});
  check(await p.locator('#results .scope[data-scope="Model"]').count() === 1, "a tap on the model chip opens the model picker");
  await p.evaluate(() => document.getElementById("palette").close());

  // The chip names the model plainly; the effort chip opens the effort picker and shows the choice;
  // the context meter shows once a request has counted it.
  check(!/claude-/.test(await p.textContent("#model-chip")), `the model chip names the model plainly ("${(await p.textContent("#model-chip")).trim()}")`);
  check(await p.locator("#ctx").isVisible(), "the context meter shows after a turn");
  await tall(p, "#ctx", "the context meter");
  await p.tap("#effort-chip");
  await p.waitForSelector('#palette[open] #results .scope[data-scope="Effort"]');
  await p.locator("#results .item", { hasText: "Effort: high" }).tap();
  await p.waitForFunction(() => document.getElementById("effort-chip").textContent.trim() === "effort high");
  check(true, "the effort chip picks the effort, and shows it");
  await p.waitForFunction(() => !document.getElementById("palette").open).catch(() => {});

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

  // Settings, by touch: text fields are 16 px, buttons 44 px.
  await p.tap("#open-palette");
  await p.waitForSelector("#palette[open] #results .item");
  await p.tap("#q");
  await p.keyboard.type("settings");
  await p.waitForFunction(() => document.querySelector("#results .item")?.textContent.startsWith("Settings"));
  await p.locator("#results .item").first().tap();
  await p.waitForSelector("#settings[open] form");
  const spx = await p.locator("#settings-body input[type=password]").first().evaluate((el) => parseFloat(getComputedStyle(el).fontSize));
  check(spx >= 16, `a settings field's text is ${spx}px`);
  await tall(p, "#settings-body button[type=submit]", "a settings button");
  await tall(p, "#settings .head button", "the settings close button");
  await shot("settings");
  await p.tap("#settings .head button");

  // Archive / sessions: a kept session opens by tap, and Back comes home.
  await p.tap("#open-palette");
  await p.waitForSelector("#palette[open] #results .item");
  await p.tap("#q");
  await p.keyboard.type("flaky");
  await p.waitForFunction(() => document.querySelector("#results .item")?.textContent.startsWith("#6"));
  await p.locator("#results .item").first().tap();
  await p.waitForSelector("#pastbar");
  const pbs = p.locator("#pastbar button").first();
  await tall(p, "#pastbar button", "a kept session's button");
  check(!(await p.evaluate(() => document.scrollingElement.scrollWidth > innerWidth)), "a kept session fits the width");
  await shot("session");
  await p.goBack();
  await p.waitForFunction(() => document.getElementById("past").childElementCount === 0);

  // The composer fits the width, Send fully on screen, even with a long unbroken word typed.
  await p.fill("#text", "x".repeat(300));
  await p.dispatchEvent("#text", "input");
  const fit = await p.evaluate(() => { const b = document.getElementById("send").getBoundingClientRect(), f = document.getElementById("form"); return { right: b.right, w: innerWidth, over: f.scrollWidth - f.clientWidth }; });
  check(fit.right <= fit.w && fit.over <= 0, `the composer fits the width with Send on screen (${Math.round(fit.right)} ≤ ${fit.w})`);
  await p.fill("#text", "");
  await p.dispatchEvent("#text", "input");

  // The slash command: "/sessions" in the composer opens the session picker, and is not sent as a prompt.
  const sent = await p.locator("#log .msg.user").count();
  await p.fill("#text", "/sessions");
  await p.dispatchEvent("#text", "input");
  await p.tap("#send");
  await p.waitForSelector('#palette[open] #results .scope[data-scope="Session"]');
  check(await p.locator("#log .msg.user").count() === sent && await p.inputValue("#text") === "", "/sessions opens the session picker and is not sent as a prompt");
  await p.evaluate(() => document.getElementById("palette").close());

  // The Sessions link opens the same picker; its rows carry detail columns and wrap rather than cut off.
  await tall(p, "#sessions-link", "the Sessions link");
  await p.tap("#sessions-link");
  await p.waitForSelector('#palette[open] #results .scope[data-scope="Session"]');
  await p.waitForSelector("#results .item .cols");
  check(await p.locator("#results .item .cols").count() >= 2, "session rows carry detail columns (model, messages, cost, day)");
  const pcut = await p.evaluate(() => [...document.querySelectorAll("#results .item")].filter((e) => e.scrollWidth > e.clientWidth + 1).length);
  check(pcut === 0, "no session row in the picker is cut off");
  await shot("session-picker");
  await p.evaluate(() => document.getElementById("palette").close());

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
  const pick = p.locator("#past .srow:not(.live)").first();
  const want = (await pick.locator(".stitle").textContent()).replace(/^#\d+\s*/, "").trim();
  await pick.tap();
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
  await p.goto(origin + "/");
  await p.waitForSelector("#link.up");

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
  // away the page loads afresh, with its log whole and once, and the draft kept.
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
  await p.evaluate(() => { const n = Date.now; Date.now = () => n() + 60000; });
  const gone = p.waitForEvent("load");
  await setHidden(false);
  await gone;
  await p.waitForSelector("#link.up");
  await p.waitForTimeout(500);
  check(await p.locator("#log .msg.user").count() === seen, `after a long absence the page reloads with its log whole (${seen})`);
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
  await p.waitForSelector("#link.up", { timeout: 20000 });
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
      check(await p.inputValue("#text") === (await said.textContent()).trim(), "Edit and resend puts the prompt in the composer");
      await p.fill("#text", "");
      await p.dispatchEvent("#text", "input");
    }
  }
  await ctx.close();
}

async function landscape(name) {
  const dev = devices[name];
  const ctx = await browser.newContext({ ...dev });
  await ctx.addCookies(cookies);
  const p = await ctx.newPage();
  p.on("pageerror", (e) => errors.push(name + ": " + e.message));
  await p.goto(origin + "/");
  await p.waitForSelector("#link.up");
  console.log(`-- ${name} ${dev.viewport.width}×${dev.viewport.height}`);
  const tag = name.toLowerCase().replace(/[^a-z0-9]+/g, "-");
  if (shots) await p.screenshot({ path: `${shots}/m-${tag}.png` });
  const room = await p.locator("#scroller").evaluate((el) => el.clientHeight);
  check(room >= 100, `the log keeps ${room} px of a landscape screen`);
  check(await p.evaluate(() => document.documentElement.scrollWidth <= innerWidth), "no sideways scroll");
  await tall(p, "#open-palette", "the palette button");
  await ctx.close();
}

// A browser that does not say "touch" (hover and pointer reports like a mouse) but is phone-narrow
// gets the touch layout all the same.
{
  const ctx = await browser.newContext({ viewport: { width: 390, height: 700 } });
  await ctx.addCookies(cookies);
  const p = await ctx.newPage();
  await p.goto(origin + "/");
  await p.waitForSelector("#link.up");
  await tall(p, "#open-palette", "(narrow, no touch) the palette button");
  await tall(p, "#send", "(narrow, no touch) Send");
  check(await p.locator("#open-palette .touch").isVisible(), "(narrow, no touch) the palette button says Commands");
  await ctx.close();
}
for (const n of ["iPhone SE", "iPhone 13", "iPhone 15 Pro Max"]) await portrait(n);
for (const n of ["iPhone SE landscape", "iPhone 13 landscape"]) await landscape(n);

// The composer's element, as Settings picks it: each kind takes text, lights Send, and sends on its tap.
{
  const ctx = await browser.newContext({ ...devices["iPhone 13"] });
  await ctx.addCookies(cookies);
  const p = await ctx.newPage();
  p.on("pageerror", (e) => errors.push("input: " + e.message));
  await p.goto(origin + "/");
  await p.waitForSelector("#link.up");
  // From the picker: "Settings: Composer input" opens the settings at it; a pick reloads the page.
  await p.tap("#open-palette");
  await p.keyboard.type("composer input");
  await p.waitForSelector("#results button.item >> text=Settings: Composer input");
  await p.tap("#results button.item >> text=Settings: Composer input");
  await p.waitForSelector("#settings[open] #set-input.at");
  check(await p.locator("#set-input .pick.on").textContent() === "Text area", "Settings open at the composer input, the text area picked");
  for (const [kind, label, tag] of [["plaintext", "Editable text (plain)", "DIV"], ["rich", "Editable text", "DIV"],
    ["search", "Search field (one line)", "INPUT"], ["text", "Text field (one line)", "INPUT"],
    ["textarea-plain", "Text area, no autocorrect", "TEXTAREA"], ["textarea", "Text area", "TEXTAREA"]]) {
    if (!(await p.locator("#settings[open]").count())) {
      await p.tap("#open-palette");
      await p.keyboard.type("settings composer");
      await p.tap("#results button.item >> text=Settings: Composer input");
      await p.waitForSelector("#settings[open] #set-input");
    }
    await Promise.all([p.waitForEvent("load"), p.tap(`#set-input .pick >> text="${label}"`)]);
    await p.waitForSelector("#link.up");
    const el = await p.evaluate(() => [document.documentElement.dataset.input, document.getElementById("text").tagName]);
    check(el[0] === kind && el[1] === tag, `${label}: the composer is a ${tag} (${el.join(" ")})`);
    const before = await p.locator("#log .msg.user").count();
    await p.tap("#text");
    await p.keyboard.type("hi from " + kind);
    check(await p.locator(".field.typed").count() === 1, `${label}: typing lights Send`);
    await p.tap("#send");
    await p.waitForSelector("#stop", { timeout: 3000 }).catch(() => {});
    await idle(p);
    const last = await p.locator("#log .msg.user").last().textContent();
    check(await p.locator("#log .msg.user").count() === before + 1 && last.includes("hi from " + kind), `${label}: Send sends what was typed`);
    check(await p.evaluate(() => { const t = document.getElementById("text"); return ("value" in t ? t.value : t.textContent) === ""; }), `${label}: the composer is empty after`);
    if (shots) await p.screenshot({ path: `${shots}/m-input-${kind}.png` });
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
