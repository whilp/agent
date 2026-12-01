// Clicks through the page of `cosmic agent serve` over the fake rpc child, and checks it:
//   bin/cosmic test/agent_ui/serve.tl 8099 &      # prints the login URL
//   node test/agent_ui/playtest.mjs <login URL> [screenshot dir]
// Needs Playwright (require('playwright') works in the cloud container).
import { createRequire } from "node:module";
const require = createRequire(import.meta.url + "/../" + process.cwd() + "/");
let chromium;
try { ({ chromium } = require("playwright")); } catch { ({ chromium } = createRequire(process.env.NODE_PATH + "/")("playwright")); }

const [login, shots = ""] = process.argv.slice(2);
const origin = new URL(login).origin;
let failed = 0;
// The page shows session n of the first project: its address is its ref ("/s/home/n"), as the server writes it.
const atSession = (page, n) => ["/s/home/" + n, "/s/" + n].includes(new URL(page.url()).pathname);
const check = (ok, what) => { console.log((ok ? "ok   " : "FAIL ") + what); if (!ok) failed++; };
const shot = async (p, name) => { if (shots) await p.screenshot({ path: `${shots}/${name}.png` }); };

const browser = await chromium.launch();
const ctx = await browser.newContext({ viewport: { width: 1100, height: 760 }, deviceScaleFactor: 2 });
const p = await ctx.newPage();
const errors = [];
p.on("pageerror", (e) => { errors.push(e.message); if (process.env.DBG) console.log("PAGEERROR", e.message, String(e.stack).slice(0, 600)); });
p.on("console", (m) => { if (m.type() === "error" && !m.text().includes("ERR_INTERNET_DISCONNECTED") && !m.text().startsWith("htmx:sendAbort") && !m.text().startsWith("htmx:afterRequest")) errors.push(m.text()); });
await p.goto(login);
// "/" lists the projects; the first meta session has its own page, slot 1's.
await p.goto(origin + "/slot/1");
// Where slot 1 is now: a restart of the server may start a new meta session.
const metaNow = async () => new URL((await p.request.get(origin + "/slot/1")).url()).pathname;
await p.waitForSelector("#link.up", { state: "attached", timeout: 5000 });
check(true, "the events connect");

// A page that opens a session draws the log's end first, then the earlier cells above it: no frame shows the log
// anywhere but at its end, so it never scrolls there. The fake server sends the end in a small first part.
{
  const q = await ctx.newPage();
  await q.addInitScript(() => {
    window.frames_ = [];
    const t0 = performance.now();
    const tick = () => {
      const s = document.getElementById("scroller"), log = document.getElementById("log");
      if (s && log && log.querySelector(".msg")) window.frames_.push(Math.round(s.scrollHeight - s.clientHeight - s.scrollTop));
      if (performance.now() - t0 < 2500) requestAnimationFrame(tick);
    };
    requestAnimationFrame(tick);
  });
  await q.goto(origin + "/slot/1");
  await q.waitForTimeout(2600);
  const opened = await q.evaluate(() => ({ frames: window.frames_, jump: document.getElementById("jump").hidden,
    cells: [...document.querySelectorAll("#log > .msg")].map((c) => c.textContent.trim()) }));
  check(opened.frames.length > 0 && opened.frames.every((left) => left <= 1), "a session opens at its end, with no scroll to it " + JSON.stringify(opened.frames.slice(0, 8)));
  check(opened.jump, "a session that opens at its end shows no ↓ Latest");
  const want = Array.from({ length: 40 }, (_, i) => [`prompt ${i + 1}`, `answer ${i + 1}`]).flat();
  check(JSON.stringify(opened.cells.slice(0, 80)) === JSON.stringify(want), "the earlier cells go above the end, in order " + opened.cells.slice(0, 4).join("|"));
  await q.close();
}
const users = () => p.locator("#log .msg.user").count();

// A prompt by Enter; the answer streams in whole rendered blocks, then is replaced by its message.
await p.evaluate(() => {
  window.rawSeen = false; window.blocksSeen = false;
  const live = document.getElementById("live");
  new MutationObserver(() => {
    if (/\*\*|```|^## /m.test(live.textContent)) window.rawSeen = true;
    if (live.querySelector("h2, p, ul")) window.blocksSeen = true;
  }).observe(live, { childList: true, subtree: true, characterData: true });
});
await p.fill("#text", "show me markdown");
await p.keyboard.press("Enter");
await p.waitForSelector("#stop", { timeout: 3000 });
check(await p.inputValue("#text") === "", "the composer clears once the prompt is sent");
check((await p.getAttribute("#send", "aria-label")) === "Steer", "Send becomes Steer during a turn");
await p.waitForSelector("#live:not(:empty)");
check(true, "deltas stream into the live message");
await p.waitForSelector("#log .msg.md h2", { timeout: 6000 });
await p.waitForSelector("#stop", { state: "detached", timeout: 6000 });
check(await p.locator("#live").textContent() === "", "the message replaces the live words");
check(await p.evaluate(() => window.blocksSeen && !window.rawSeen), "the live answer shows rendered blocks, never raw Markdown");
check(/tok/.test(await p.textContent("#meta")), "the totals show");

// ⌘A selects the transcript only: not the header, not the line. With words in the line, it selects those.
await p.focus("#text");
await p.keyboard.press("ControlOrMeta+a");
{
  const sel = await p.evaluate(() => {
    const s = getSelection(), r = s.rangeCount ? s.getRangeAt(0) : null;
    const inLog = (n) => !!n && !!(n.nodeType === 1 ? n : n.parentElement).closest("#log, #live");
    return { text: s.toString(), start: r && inLog(r.startContainer), end: r && inLog(r.endContainer), focus: document.activeElement.id };
  });
  check(sel.start && sel.end && sel.text.length > 0 && !sel.text.includes("cosmic\n") && sel.focus !== "text", "⌘A on an empty line selects the transcript, not the header or the line");
}
await p.keyboard.press("x");
check(await p.inputValue("#text") === "x", "after ⌘A, typing goes back to the line");
await p.keyboard.press("ControlOrMeta+a");
check(await p.evaluate(() => { const b = document.getElementById("text"); return document.activeElement === b && b.selectionStart === 0 && b.selectionEnd === 1; }), "⌘A in a line with words selects those words");
await p.fill("#text", "");

// A selection in the log that something other than the reader drops comes back.
await p.evaluate(() => {
  document.activeElement.blur();
  const el = document.querySelector("#log .msg.md p"), r = document.createRange();
  r.selectNodeContents(el); getSelection().removeAllRanges(); getSelection().addRange(r);
});
await p.waitForTimeout(600);
await p.evaluate(() => getSelection().removeAllRanges());
await p.waitForTimeout(100);
check(await p.evaluate(() => getSelection().toString().length > 0), "a log selection the page drops comes back");
await p.mouse.click(5, 300);
await p.waitForTimeout(100);
check(await p.evaluate(() => getSelection().toString().length === 0), "a click clears a log selection");

// Word reveal (reveal.js): each streamed block's words start hidden and show one by one, never far behind;
// /reveal off brings whole blocks back; less motion, and a reload, show words at once.
const essay = async () => {
  await p.evaluate(() => {
    const live = document.getElementById("live");
    const r = (window.rv = { hidden: 0, partial: false, raw: false });
    new MutationObserver(() => {
      const w = live.querySelectorAll(".w").length, q = live.querySelectorAll(".w.rq").length;
      if (q > r.hidden) r.hidden = q;
      if (q > 0 && q < w) r.partial = true;
      if (/\*\*|```|^## /m.test(live.textContent)) r.raw = true;
    }).observe(live, { childList: true, subtree: true });
  });
  await p.fill("#text", "essay please");
  await p.keyboard.press("Enter");
  await p.waitForSelector("#stop", { state: "attached" });
  await p.waitForSelector("#stop", { state: "detached", timeout: 30000 });
  const done = Date.now();
  await p.waitForFunction(() => !document.querySelector("#log .rq"), null, { timeout: 3000 }).catch(() => {});
  return { ...(await p.evaluate(() => ({ ...window.rv, words: document.querySelectorAll("#log > .msg.md:last-child .w").length, left: document.querySelectorAll("#log .rq").length }))), lag: Date.now() - done };
};
{
  check(await p.evaluate(() => document.documentElement.dataset.reveal) === "words", "word reveal is on by default");
  const r = await essay();
  check(r.hidden > 0 && r.partial && !r.raw, "a streamed block's words show one by one, never raw Markdown");
  check(r.words > 50 && r.left === 0 && r.lag < 1500, `the reveal ends soon after the stream (${r.lag} ms) and every word shows`);
  check(await p.evaluate(() => getComputedStyle(document.querySelector("#log > .msg.md:last-child pre")).opacity) === "1", "a code block shows whole");
  await p.focus("#text");
  await p.keyboard.type("/reveal off");
  await p.waitForSelector('#slash .item[data-complete="/reveal off"]');
  await p.keyboard.press("Enter");
  await p.waitForFunction(() => document.documentElement.dataset.reveal === "off");
  check(/agent_reveal=off/.test(await p.evaluate(() => document.cookie)), "/reveal off keeps its choice in a cookie");
  const off = await essay();
  check(off.hidden === 0 && off.words === 0, "with /reveal off, blocks show whole, with no word spans");
  await p.reload();
  await p.waitForSelector("#link.up", { state: "attached" });
  check(await p.evaluate(() => document.documentElement.dataset.reveal) === "off" && await p.locator("#log .w").count() === 0, "a reload keeps /reveal off and shows the replies at once");
  await p.fill("#text", "/reveal on");
  await p.waitForSelector('#slash .item[data-complete="/reveal on"]');
  await p.keyboard.press("Enter");
  await p.waitForFunction(() => document.documentElement.dataset.reveal === "words");
  await p.emulateMedia({ reducedMotion: "reduce" });
  const calm = await essay();
  check(calm.hidden === 0 && calm.words === 0, "with less motion asked for, words show at once");
  await p.emulateMedia({ reducedMotion: null });
}

// Times (times.js): each prompt and reply has a stamp, hidden until hover; /times on shows them all, and keeps it.
{
  const prompt = p.locator("#log > .msg.user").last(), stamp = prompt.locator("time.ts");
  check(await p.locator("#log > .msg.md time.ts").count() > 0 && await stamp.count() === 1, "prompts and replies carry a stamp");
  await p.mouse.move(5, 5);
  check(!(await stamp.isVisible()), "a stamp is hidden until hover");
  await prompt.hover();
  const when = p.locator("#cellbar .when");
  await when.waitFor({ state: "visible", timeout: 3000 }).catch(() => {});
  check(await when.isVisible() && /^\d{1,2}:\d\d( [AP]M)? · (now|\d+m ago)$/.test(await when.textContent()), `hovering a prompt shows its time on its copy bar (${await when.textContent()})`);
  check(/^\d{1,2}:\d\d( [AP]M)? · \+\d+s$/.test(await p.locator("#log > .msg.md time.ts").last().textContent()), "a reply's stamp says how long after its prompt it came");
  check(/\d{4}/.test(await stamp.getAttribute("title")), "a stamp's title is its full date");
  check(/agent_tz=[A-Za-z]/.test(await p.evaluate(() => document.cookie)), "the page tells the server its time zone in a cookie");
  await p.mouse.move(5, 5);
  // T, on a current cell, shows them all for the page, and again hides them.
  await p.focus("#text");
  await p.keyboard.press("ArrowUp");
  await p.waitForSelector("#log .cur");
  await p.keyboard.press("t");
  check(await p.evaluate(() => document.documentElement.dataset.times === "on") && await stamp.isVisible(), "T on a current cell shows every stamp");
  await p.keyboard.press("t");
  check(!(await stamp.isVisible()) && await p.inputValue("#text") === "", "T again hides them, and types nothing");
  await p.keyboard.press("Escape");
  await p.fill("#text", "/times on");
  await p.waitForSelector('#slash .item[data-complete="/times on"]');
  await p.keyboard.press("Enter");
  await p.waitForFunction(() => document.documentElement.dataset.times === "on");
  check(await stamp.isVisible() && /agent_times=on/.test(await p.evaluate(() => document.cookie)), "/times on shows every stamp and keeps it in a cookie");
  await p.reload();
  await p.waitForSelector("#link.up", { state: "attached" });
  await p.waitForSelector("#log > .msg.user time.ts");
  check(await p.locator("#log > .msg.user time.ts").last().isVisible(), "a reload keeps /times on and the stamps it replays");
  await p.fill("#text", "/times off");
  await p.waitForSelector('#slash .item[data-complete="/times off"]');
  await p.keyboard.press("Enter");
  await p.waitForFunction(() => document.documentElement.dataset.times !== "on");
  // /hours 24 writes 24-hour times; /clock auto goes back to the language's own.
  await p.fill("#text", "/hours 24");
  await p.waitForSelector('#slash .item[data-complete="/hours 24"]');
  await p.keyboard.press("Enter");
  await p.waitForFunction(() => document.documentElement.dataset.clock === "24");
  check(/^\d\d:\d\d · /.test(await stamp.textContent()), `/hours 24 writes 24-hour times (${await stamp.textContent()})`);
  await p.reload();
  await p.waitForSelector("#link.up", { state: "attached" });
  check(await p.evaluate(() => document.documentElement.dataset.clock) === "24", "a reload keeps /hours 24 (the server writes it)");
  await p.fill("#text", "/hours auto");
  await p.waitForSelector('#slash .item[data-complete="/hours auto"]');
  await p.keyboard.press("Enter");
  await p.waitForFunction(() => document.documentElement.dataset.clock === "");
  // Days: a stamp from yesterday puts "Yesterday" above its turn and "Today" above the next day's first turn.
  const days = await p.evaluate(async () => {
    const t = document.querySelector("#log > .msg.user time.ts");
    t.setAttribute("datetime", new Date(Date.now() - 86400e3).toISOString());
    document.body.dispatchEvent(new CustomEvent("htmx:afterSettle", { detail: {} })); // htmx's own events carry a detail
    await new Promise((r) => requestAnimationFrame(() => setTimeout(r, 50)));
    return [...document.querySelectorAll("#log > .day")].map((d) => d.textContent);
  });
  check(days.join(",") === "Yesterday,Today", `a day's line names each day (${days.join(",")})`);
}

// Tools: a box per call, its result in it, a failure marked.
await p.fill("#text", "run tools");
await p.keyboard.press("Enter");
await p.waitForSelector("#log details.runs .gs.running");
check(/^Running (an action|actions) \((<1s|\d+s)\)$/.test(await p.locator("#log details.runs .gs.running .name").last().textContent()), "a running snippet shows as a shut group row, pulsing, with its time: Running an action (2s)");
await p.waitForSelector(".tool.bad", { state: "attached", timeout: 6000 });
await p.waitForSelector("#stop", { state: "detached", timeout: 6000 });
// Two consecutive run calls are one shut group row, "Ran 2 actions (1 failed)", its boxes inside.
const group = p.locator("#log details.runs").last();
check(/^Ran 2 actions \(1 failed, (<1s|\d+s)\)$/.test(await group.locator("summary .name").textContent()), "consecutive runs are one group that counts its failures and its time: Ran 2 actions (1 failed, 3s)");
check(!(await group.evaluate((d) => d.open)) && !(await p.locator(".tool.ok").first().isVisible()), "a group is shut by default, its boxes hidden");
await shot(p, "run-group-shut");
await group.locator(":scope > summary").click();
check(await group.locator(".tool").count() === 2, "opening the group shows each snippet's box");
// The server keeps what was opened by hand: a reload draws the group open; the page names itself on each request.
{
  const key = await group.evaluate((d) => "g:" + d.querySelector(".tool[id^='t-']").id);
  const named = p.waitForRequest((r) => r.url().endsWith("/ui/open") && !!r.headers()["x-agent-page"], { timeout: 3000 }).catch(() => null);
  await p.waitForTimeout(100);
  check(!!(await named) || await p.evaluate(() => !!document.getElementById("page").dataset.page), "the page has an id from the server and names it");
  await p.reload();
  await p.waitForSelector("#link.up", { state: "attached" });
  await p.waitForSelector("#log details.runs");
  const again = await p.evaluate((k) => [...document.querySelectorAll("#log details.runs")].find((d) => { const t = d.querySelector(".tool[id^='t-']"); return t && "g:" + t.id === k; })?.open, key);
  check(again === true, "a group opened by hand is open after a reload (the server keeps it)");
  const r = await p.evaluate(() => fetch("/ui/sessions", { headers: { "x-agent-ui": "1", "hx-request": "true" } }).then((x) => x.text()));
  check(!/>\d+ · new|new · /.test(r.match(/class="srow live[^"]*"[\s\S]*?<\/a>/)?.[0] || ""), "the session the page shows and has read is not new");
}
check(await group.locator(":scope > summary").evaluate((e) => getComputedStyle(e).position === "sticky" && getComputedStyle(e.parentElement).overflow !== "hidden"), "an open group's row sticks to the top, so a long one can be shut again");
const ok = p.locator(".tool.ok").first();
await ok.locator("details.output > summary").click();
check(await ok.locator("pre.out").isVisible(), "a click shows what it printed");
await p.waitForSelector("#stop", { state: "detached", timeout: 6000 });
await shot(p, "1-desktop-tools");

// An edit: the files a snippet changed, as diffs.
await p.fill("#text", "edit the retries");
await p.keyboard.press("Enter");
await p.waitForSelector(".tool.ok .changes", { state: "attached", timeout: 6000 });
await p.waitForSelector("#stop", { state: "detached", timeout: 6000 });
await p.locator("#log details.runs").last().locator(":scope > summary").click();
await p.locator(".tool .changes").last().scrollIntoViewIfNeeded();
await shot(p, "1b-desktop-edit");

// A refused snippet, and highlighted blocks in the words.
await p.fill("#text", "refused");
await p.keyboard.press("Enter");
await p.waitForSelector(".tool.bad .refused", { state: "attached", timeout: 6000 });
await p.waitForSelector("#stop", { state: "detached", timeout: 6000 });
await p.locator("#log details.runs").last().locator(":scope > summary").click();
await p.fill("#text", "show a diff");
await p.keyboard.press("Enter");
await p.waitForSelector("#log .msg.md code.language-diff.hl .add", { timeout: 6000 });
await p.waitForSelector("#stop", { state: "detached", timeout: 6000 });
await shot(p, "1c-desktop-blocks");

// A long output is cut.
await p.fill("#text", "long output");
await p.keyboard.press("Enter");
await p.waitForFunction(() => document.body.textContent.includes("bytes more"), null, { timeout: 6000 });
await p.waitForSelector("#stop", { state: "detached", timeout: 6000 });

// The group opened by hand above stays open on the server: shut it by hand, as the key checks below expect.
if (await group.evaluate((d) => d.open)) { await group.locator(":scope > summary").click(); await p.waitForTimeout(300); }

// Steer and stop a slow turn.
await p.fill("#text", "slow please");
await p.keyboard.press("Enter");
await p.waitForSelector("#stop");
await p.fill("#text", "and also this");
await p.keyboard.press("Enter");
await p.waitForFunction(() => [...document.querySelectorAll("#log .msg.user")].some((e) => [...e.childNodes].filter((n) => n.nodeName !== "TIME").map((n) => n.textContent).join("") === "and also this"));
check(true, "a message during a turn steers it");
await p.click("#stop");
await p.waitForSelector("#stop", { state: "detached", timeout: 4000 });
check(await p.locator("#log .note").last().textContent() === "stopped", "a stopped turn says stopped, not an error");
check(await p.locator("#live").textContent() === "", "a stopped turn leaves no live words");

// A failed turn.
await p.fill("#text", "error now");
await p.keyboard.press("Enter");
await p.waitForSelector("#log .runs.err .gs.bad", { timeout: 4000 });
const rate = p.locator("#log .runs.err").nth((await p.locator("#log .runs.err").count()) - 1);
check((await rate.locator("summary .name").textContent()) === "Rate limited by Anthropic", "a failed turn is one cell that says what went wrong: Rate limited by Anthropic");
check(/429/.test(await rate.locator(".detail").textContent()) && !(await rate.evaluate((d) => d.open)), "the raw error is in the cell, shut");
check(/Retry in \d+ s/.test(await rate.locator("button.retry").textContent()) && await rate.locator("button.retry").isDisabled(), "a rate limit's Retry waits out the time it names");
check((await p.locator("#resume").textContent()).trim() === "", "a failed turn shows no separate Retry row");
check((await p.getAttribute("#send", "aria-label")) === "Send", "after a failure the composer sends again");

// Out of credit, with a call unanswered: one cell (the state, Add credit, Retry), the group ended; a retry that works updates it.
await p.fill("#text", "out of funds");
await p.keyboard.press("Enter");
await p.waitForSelector("#log .runs.err .gs.bad >> text=Out of OpenRouter credit", { timeout: 4000 });
const funds = p.locator("#log .runs.err").nth((await p.locator("#log .runs.err").count()) - 1);
check(await rate.locator("button.retry").count() === 0, "a new prompt takes the Retry off the cell before it");
check((await funds.locator("a.fix").textContent()) === "Add credit" && /^https:\/\/openrouter\.ai\//.test(await funds.locator("a.fix").getAttribute("href")), "out of credit links Add credit");
check(!/https?:/.test(await funds.locator("summary").textContent()) && !/https?:/.test(await funds.locator(".detail").textContent()), "the cell shows no raw URL");
await shot(p, "err-failed");
const ended = p.locator("#log details.runs:not(.err)").last();
check(/^Ran 1 action \(1 failed(, (<1s|\d+s))?\)$/.test(await ended.locator("summary .name").textContent()) && await ended.locator(".gs.running").count() === 0, "a failed turn ends its actions group: no Running row stays");
await funds.locator("button.retry").click();
await p.waitForSelector("#log .runs.err .gs.ok >> text=Recovered after retry", { timeout: 4000 });
check(await p.locator("#log .runs.err").count() === 2 && !(await funds.evaluate((d) => d.open)), "a retry that works updates the same cell in place, shut: Recovered after retry");
check(/Out of OpenRouter credit/.test(await funds.locator("summary").textContent()), "the recovered cell still names what went wrong");
await p.waitForSelector("#log .msg.assistant >> text=You said: resume", { timeout: 4000 });
await shot(p, "err-recovered");
await funds.evaluate((d) => { d.open = true; });
await shot(p, "err-open");
await funds.evaluate((d) => { d.open = false; });
await p.waitForSelector("#log .msg.assistant >> text=You said: resume", { timeout: 4000 });
check((await p.getAttribute("#send", "aria-label")) === "Send", "the retried turn ends and the composer sends again");

// The line: "/" lists the functions; Tab on one puts its name in the line and lists its values; Enter runs one.
await p.focus("#text");
await p.keyboard.type("/");
await p.waitForSelector("#slash:not([hidden]) .item[data-fill]");
check(await p.locator("#slash .item").count() > 3, "\"/\" lists the functions over the composer");
await shot(p, "2-desktop-palette");
await p.keyboard.type("mo");
await p.waitForFunction(() => document.querySelector("#slash .item")?.dataset.fill === "/model ");
await p.keyboard.press("Tab");
await p.waitForFunction(() => document.getElementById("text").value === "/model " && /Opus/.test(document.getElementById("slash").textContent));
check(true, "Tab on a function puts its name in the line and lists its values");
await p.keyboard.type("haiku");
await p.waitForFunction(() => { const all = [...document.querySelectorAll("#slash .item")]; return all.length > 0 && all.length < 4 && all.some((el) => el.textContent.startsWith("Haiku")); }, null, { timeout: 5000 })
  .catch(async (e) => { console.log("DBG", await p.locator("#slash").innerHTML()); throw e; });
check(true, "the values narrow on the server");
await p.keyboard.press("Enter");
await p.waitForFunction(() => /haiku/i.test(document.getElementById("model-chip").textContent));
check(await p.isHidden("#slash") && await p.inputValue("#text") === "", "running a value closes the rows and empties the line");
await p.keyboard.type("/model openai/gpt-5");
await p.waitForSelector("#slash .item >> text=GPT-5");
check(true, "an OpenRouter model is found by its name");
await p.keyboard.press("Escape");
await p.fill("#text", "");
// Tab completes a function that takes no arguments too: "/cl" Tab is "/clear", and the rows stay open on it.
await p.keyboard.type("/cl");
await p.waitForSelector("#slash:not([hidden]) .item[data-complete='/clear']");
await p.keyboard.press("Tab");
await p.waitForFunction(() => document.getElementById("text").value === "/clear");
check(await p.isVisible("#slash .item >> text=/clear"), "Tab completes \"/cl\" to \"/clear\"");
await p.keyboard.press("Escape");
await p.fill("#text", "");

// ⌘K puts "/go " in the line: the sessions; Esc gives back what the line held.
await p.fill("#text", "half a thought");
await p.keyboard.press("Control+k");
await p.waitForFunction(() => document.getElementById("text").value === "/go " && document.querySelectorAll("#slash:not([hidden]) .item").length >= 3);
check(await p.locator("#slash .item[data-fill]").count() === 0, "⌘K lists the sessions");
await shot(p, "2b-desktop-scope");
await p.keyboard.press("Control+n");
await p.keyboard.press("Control+n");
await p.keyboard.press("Control+p");
check(await p.evaluate(() => [...document.querySelectorAll("#slash .item")].findIndex((el) => el.getAttribute("aria-selected") === "true")) === 1, "Ctrl+N and Ctrl+P move the pick");
await p.keyboard.press("Escape");
check(await p.inputValue("#text") === "half a thought" && await p.isHidden("#slash"), "Esc gives back the line's words");
await p.fill("#text", "");

// Sessions: each has its own URL; Back returns; a direct load of /s/5 shows it.
await p.keyboard.press("Control+k");
await p.keyboard.type("archived flaky");
await p.waitForFunction(() => /^home\/\d+ .*flaky/.test(document.querySelector("#slash .item")?.textContent || ""));
await p.keyboard.press("Enter");
await p.waitForSelector("#pastbar");
check(atSession(p, 6), "opening a session pushes its URL");
check(await p.isVisible("#form") && /continue home\/\d+ /.test(await p.getAttribute("#text", "placeholder")), "a kept session's page has the line, and words continue it");
check(await p.locator("#log .tool.ok pre.out").count() === 1, "a kept session's tool shows its result");
await shot(p, "3-desktop-session");
await p.goBack();
await p.waitForFunction(() => !document.getElementById("pastbar"), null, { timeout: 4000 });
check(new URL(p.url()).pathname === await metaNow() && await p.isVisible("#form"), "Back returns to the live session");
await p.goto(origin + "/s/5");
await p.waitForSelector("#pastbar .sid.ref >> text=/^home\\/\\d+$/");
check(true, "a session's URL loads it directly");
check(!(await p.locator("#pastbar button", { hasText: "live session" }).count()), "a session's page has no back-to-live button");
const earlier = await p.locator("#log .msg").count();
check(!(await p.locator("#pastbar button:has-text('Continue')").count()), "a kept session's page has no Continue button");
check(await p.evaluate(() => document.getElementById("kept-model-chip").textContent === document.getElementById("pastbar").dataset.name) &&
  await p.isVisible("#kept-model-chip") && !(await p.isVisible("#model-chip")), "a kept session's page shows its own model on the bar");
await p.click("#text");
await p.keyboard.type("/continue");
await p.waitForSelector("#slash .item.fn >> text=/continue");
await p.keyboard.press("Enter");
await p.waitForFunction(() => !document.getElementById("pastbar"), null, { timeout: 10000 });
check(atSession(p, 5), "/continue in the line opens it live");
await p.waitForSelector("#link.up", { state: "attached", timeout: 10000 });
await p.waitForFunction((n) => document.querySelectorAll("#log .msg").length >= n, earlier, { timeout: 5000 }).catch(() => {});
check(await p.locator("#log .msg").count() >= earlier && earlier > 0, "a continued session shows its earlier messages");
await p.goto(origin + "/slot/1");
const missing = await p.request.get(origin + "/s/99");
check(missing.status() === 404, "a missing session is a 404");

// A reload replays what was kept once, with no duplicates.
await p.waitForSelector("#link.up", { state: "attached" });
const before = await users();
await p.reload();
await p.waitForSelector("#link.up", { state: "attached" });
await p.waitForTimeout(500);
check(await users() === before, `a reload shows each message once (${before})`);

// A sent prompt shows once: the pending copy goes when the server's arrives, and a reload keeps one.
const once = () => p.locator("#log .msg.user, #log .msg.sending").filter({ hasText: "once only please" }).count();
await p.fill("#text", "once only please");
await p.press("#text", "Enter");
await p.waitForFunction(() => document.querySelector("#log .msg.user")?.parentElement.textContent.includes("once only please"));
await p.waitForSelector("#stop", { state: "detached", timeout: 8000 });
check(await once() === 1, "a sent prompt shows once");
await p.reload();
await p.waitForSelector("#link.up", { state: "attached" });
await p.waitForTimeout(500);
check(await once() === 1, "and once after a reload");


// Connections: /connect anthropic <key> saves the key, and the log never shows it.
await p.focus("#text");
await p.keyboard.type("/connect anthropic sk-test-secret"); // the space after the service locks the line for the key
await p.waitForSelector("#secret:not([hidden])", { timeout: 3000 });
await p.keyboard.press("Enter");
await p.waitForSelector("#log .msg.fn .connections >> text=is saved");
check(await p.inputValue("#text") === "", "/connect prints into the log, and the line is empty after it");
check(!(await p.textContent("#log")).includes("sk-test-secret"), "the log never shows the key");
await shot(p, "4-desktop-connect");
// Functions run in a row: the newest shows open, the ones before fold into one shut "Ran N actions" row, yours.
for (const n of [1, 2]) {
  // Each run's row is new (its own id), and the second folds the one before it: wait for both, not for a time.
  const before = await p.evaluate(() => [...document.querySelectorAll("#log .msg.fn[open]")].map((e) => e.id).join(" "));
  await p.fill("#text", "/sessions");
  await p.dispatchEvent("#text", "input");
  await p.waitForSelector("#slash:not([hidden]) .item");
  await p.keyboard.press("Enter");
  await p.waitForFunction(([was, n]) => {
    const open = [...document.querySelectorAll("#log .msg.fn[open]")];
    const fresh = open.length > 0 && !was.split(" ").includes(open[open.length - 1].id) && open[open.length - 1].querySelector(".flist");
    return fresh && (n < 2 || document.querySelector("#log details.fns.by-user") !== null);
  }, [before, n], { timeout: 5000 });
}
const fold = p.locator("#log details.fns.by-user").last();
check((await fold.locator(":scope > summary .name").textContent()) === "Ran 2 actions", "functions run in a row fold into one row: Ran 2 actions (/connect, then the first /sessions)");
check(!(await fold.evaluate((d) => d.open)) && await p.locator("#log > details.msg.fn[open]").count() === 1, "the folded row is shut, the newest function shows open");
await shot(p, "fn-fold");
// A prompt after them does not show those functions again.
await p.fill("#text", "connected now");
await p.keyboard.press("Enter");
await p.waitForFunction(() => [...document.querySelectorAll("#log .msg.user")].some((e) => e.textContent.includes("connected now")));
check(!(await p.locator("#log details.calls.by-user").last().textContent().catch(() => "")).includes("/sessions"), "a prompt does not show the functions the log shows already");
await p.waitForSelector("#stop", { state: "detached", timeout: 8000 });

// Type: with every fold open, each piece of text is IBM Plex at 16, 14 or 12 px, weight 400 or 600,
// mono upright (no italic Plex Mono is served), and figures tabular. The stylesheet test checks app.css;
// this catches what the browser adds (<small> at 83%, <strong> at 700, em sizes compounding).
{
  const off = await p.evaluate(() => {
    const shut = [...document.querySelectorAll("details:not([open])")];
    shut.forEach((d) => { d.open = true; });
    const bad = new Set();
    for (const e of document.querySelectorAll("body *")) {
      const text = [...e.childNodes].filter((n) => n.nodeType === 3).map((n) => n.textContent).join("").trim();
      if (!text || !e.getClientRects().length) continue;
      const cs = getComputedStyle(e), fam = cs.fontFamily.split(",")[0].replace(/"/g, "").trim();
      const why = [];
      if (!fam.startsWith("IBM Plex")) why.push(fam);
      if (!["16px", "14px", "12px"].includes(cs.fontSize)) why.push(cs.fontSize);
      if (!["400", "600"].includes(cs.fontWeight)) why.push("weight " + cs.fontWeight);
      if (fam === "IBM Plex Mono" && cs.fontStyle !== "normal") why.push("mono " + cs.fontStyle);
      if (/\d/.test(text) && !cs.fontVariantNumeric.includes("tabular-nums")) why.push("proportional figures");
      // Mono inside a line of sans text is the line's size: the two Plex faces share x-height and cap height.
      const up = e.parentElement && getComputedStyle(e.parentElement);
      if (fam === "IBM Plex Mono" && getComputedStyle(e).display === "inline" && up && up.fontFamily.includes("IBM Plex Sans") && cs.fontSize !== up.fontSize) why.push(`inline mono ${cs.fontSize} in ${up.fontSize} text`);
      if (why.length) bad.add(`${e.tagName.toLowerCase()}.${[...e.classList].join(".")} "${text.slice(0, 20)}": ${why.join(", ")}`);
    }
    shut.forEach((d) => { d.open = false; });
    return [...bad];
  });
  check(off.length === 0, "all text keeps to the type scale" + (off.length ? ": " + off.slice(0, 5).join(" | ") : ""));
}


// The composer's bar sits under the text, inside its box: the picture button and the model on the
// left, Send on the right, all on one line, however many lines the text has.
const aligned = (page) => page.evaluate(() => {
  const r = (id) => document.getElementById(id).getBoundingClientRect();
  const t = r("text"), s = r("send"), a = r("attach"), f = document.querySelector(".field").getBoundingClientRect();
  const mid = (x) => (x.top + x.bottom) / 2;
  return s.top >= t.bottom - 1 && Math.abs(mid(s) - mid(a)) <= 1 && a.left < s.left && s.right <= f.right + 0.5 && s.bottom <= f.bottom + 0.5;
});
await p.fill("#text", "foor\nbar\nbaz");
await p.dispatchEvent("#text", "input");
check(await aligned(p), "the composer's bar sits under the text: picture and Send on one line");
await shot(p, "8-desktop-composer");
await p.fill("#text", "");
await p.dispatchEvent("#text", "input");
check(await aligned(p), "and with one empty line");
check((await p.textContent("#model-chip")).trim() !== "", "the bar names the model");

// Themes: the main one is GitHub Dark Colorblind; /theme picks another, and it stays.
const bg = () => p.evaluate(() => getComputedStyle(document.body).backgroundColor);
check(await bg() === "rgb(13, 17, 23)", "the main theme is GitHub Dark Colorblind");
await p.focus("#text");
await p.keyboard.type("/theme light");
await p.waitForFunction(() => document.querySelector("#slash .item")?.textContent.includes("Light Colorblind"));
await p.keyboard.press("Enter");
await p.waitForFunction(() => document.documentElement.dataset.theme === "github-light-colorblind");
await p.waitForFunction(() => document.getElementById("slash").hidden);
check(await bg() === "rgb(255, 255, 255)", "a Theme row sets the theme");
check(await p.getAttribute('meta[name="theme-color"]', "content") === "#ffffff", "the bar's color follows the theme");
await p.reload();
await p.waitForSelector("#link.up", { state: "attached" });
check(await bg() === "rgb(255, 255, 255)", "the theme stays across a reload");
await shot(p, "7-desktop-light");
check(await p.evaluate(() => document.documentElement.dataset.theme) === "github-light-colorblind", "the server paints the chosen theme from the first byte");
await p.focus("#text");
await p.keyboard.type("/theme dark");
await p.waitForFunction(() => document.querySelector("#slash .item")?.textContent.includes("Dark Colorblind"));
await p.keyboard.press("Enter");
await p.waitForFunction(() => document.documentElement.dataset.theme === "github-dark-colorblind");

// Losing the connection shows, and coming back replays nothing twice.
await ctx.setOffline(true);
await p.evaluate(() => fetch("/ui/palette").catch(() => {}));
await ctx.setOffline(false);

// The phone.
const phone = await browser.newContext({ ...require("playwright").devices["iPhone 13"] });
await phone.addCookies(await ctx.cookies());
const m = await phone.newPage();
m.on("pageerror", (e) => { errors.push(e.message); if (process.env.DBG) console.log("PAGEERROR(phone)", e.message, String(e.stack).slice(0, 600)); });
m.on("console", (c) => { if (process.env.DBG && c.type() === "error") console.log("CONSOLE(phone)", c.text().slice(0, 300)); });
await m.goto(origin + "/slot/1");
await m.waitForSelector("#link.up", { state: "attached" });
await m.waitForTimeout(400);
const overflow = await m.evaluate(() => document.documentElement.scrollWidth - innerWidth);
check(overflow <= 0, "no sideways scroll on a phone");
await shot(m, "5-phone-log");
await m.tap("#model-chip");
await m.waitForSelector("#slash:not([hidden]) .item");
check(await m.inputValue("#text") === "/model ", "on a phone the model chip puts /model in the line");
await shot(m, "6-phone-palette");
await m.fill("#text", "");
await m.fill("#text", "a line\nanother line");
await m.dispatchEvent("#text", "input");
check(await m.evaluate(() => { const f = document.querySelector(".field").getBoundingClientRect(), b = document.getElementById("send").getBoundingClientRect(); return b.right <= f.right && b.bottom <= f.bottom + 1 && b.height >= 44; }), "on a phone the send button sits at the field's bottom right and is 44 px tall");
check(await m.inputValue("#text") === "a line\nanother line", "on a phone Enter adds a line");
await m.tap("#send");
await m.waitForSelector("#log .msg.user >> text=another line");
check(true, "on a phone the Send button sends");

// The manifest and its icons install.
const manifest = await (await p.request.get(origin + "/manifest.webmanifest")).json();
for (const icon of manifest.icons) {
  const r = await p.request.get(origin + icon.src);
  check(r.ok(), `icon ${icon.src} (${icon.sizes}, ${icon.purpose})`);
}
check(manifest.icons.some((i) => i.sizes === "512x512" && i.type === "image/png"), "a 512 PNG icon is in the manifest");

// A kept session continues: words in its line continue it, keep the draft, and then go as a prompt.
{
  await p.goto(origin + "/s/6");
  await p.waitForSelector("#pastbar");
  const offered = await p.locator("#pastbar[data-kept]").count() > 0;
  check(offered, "a kept session's page offers to continue it");
  if (offered) {
    await p.fill("#text", "carry on please");
    await p.keyboard.press("Enter");
    const live = await p.waitForFunction(() => !document.getElementById("pastbar"), null, { timeout: 10000 }).then(() => true, () => false);
    check(live, "words on a kept session's page make it live");
    if (live) {
      await p.waitForSelector("#link.up", { state: "attached", timeout: 10000 }).catch(() => {});
      check(await p.inputValue("#text") === "carry on please", "the words stay in the line once it is live");
      await shot(p, "9-desktop-continued-draft");
      await p.keyboard.press("Enter");
      const replied = await p.waitForSelector("#log .msg.assistant", { timeout: 10000 }).then(() => true, () => false);
      check(replied, "a continued session answers a prompt");
      await shot(p, "9-desktop-continued");
    }
  }
}

// The balance loader sits in the stats button, which once targeted the log: it must swap only itself. It inherited the
// log as its target, and every 2 minutes replaced the whole log with the balance (the page "went blank").
{
  await p.goto(origin + "/slot/1");
  await p.waitForSelector("#link.up", { state: "attached" });
  await p.waitForTimeout(800);
  const before = await p.locator("#log > *").count();
  const balance = p.waitForResponse((r) => r.url().includes("/ui/balance"), { timeout: 8000 }).then(() => true, () => false);
  await p.evaluate(() => htmx.trigger(document.body, "statsRefresh"));
  check(await balance, "the balance loads again on statsRefresh");
  await p.waitForTimeout(300);
  check(before > 1 && await p.locator("#log > *").count() === before && await p.locator("#log > #bal").count() === 0,
    `a balance refresh leaves the log as it was (${before} entries)`);
}

// A secret: "/connect anthropic " locks the line for the key alone. The key is masked, never in a URL or the kept
// draft, Enter saves it with /connect, and a reload shows what /connect printed (kept), never the key.
{
  await p.goto(origin + "/slot/1");
  await p.waitForSelector("#link.up", { state: "attached" });
  const KEY = "sk-ant-playtest-0123456789";
  const urls = [];
  const bodies = [];
  p.on("request", (r) => { urls.push(r.url()); if (r.method() === "POST") bodies.push(r.postData() || ""); });
  await p.fill("#text", "");
  await p.focus("#text");
  await p.keyboard.type("/connect anthropic ");
  await p.waitForSelector("#secret:not([hidden])", { timeout: 3000 }).catch(() => {});
  check(await p.evaluate(() => document.getElementById("form").classList.contains("secret") && document.getElementById("text").value === ""),
    "/connect anthropic and a space lock the line for the key");
  check(/Anthropic key/.test(await p.textContent("#secret")), "the lock names the service and what it takes");
  await p.keyboard.type(KEY);
  check(await p.evaluate(() => getComputedStyle(document.getElementById("text")).webkitTextSecurity === "disc"), "the key is masked");
  check(await p.evaluate((k) => !(localStorage.getItem("agent-draft") || "").includes(k), KEY), "the key is not kept as a draft");
  const saved = p.waitForResponse((r) => r.url().endsWith("/ui/do") && r.request().method() === "POST", { timeout: 5000 }).then(() => true, () => false);
  await p.keyboard.press("Enter");
  check(await saved, "Enter saves it with /connect");
  await p.waitForTimeout(400);
  check(!urls.some((u) => u.includes(KEY)) && bodies.filter((b) => b.includes(KEY)).length === 1, "the key went in one POST body and in no URL");
  check(!(await p.evaluate(() => document.getElementById("form").classList.contains("secret"))) && await p.inputValue("#text") === "", "the line is itself again");
  check(await p.locator("#log .connections").count() > 0, "what /connect printed is in the log");
  await p.reload();
  await p.waitForSelector("#link.up", { state: "attached" });
  await p.waitForTimeout(800);
  check(await p.locator("#log .connections").count() > 0, "after a reload, what /connect printed is still in the log");
  check(!(await p.content()).includes(KEY), "and the key is nowhere on the page");
  // Esc leaves the lock.
  await p.focus("#text");
  await p.keyboard.type("/connect github ");
  await p.waitForSelector("#secret:not([hidden])", { timeout: 3000 }).catch(() => {});
  await p.keyboard.press("Escape");
  check(await p.locator("#secret").isHidden(), "Esc leaves the lock");
  p.removeAllListeners("request");
}

// A page out of step with the server (on neo the log went empty, and a turn's updates found none of their parts):
// the page loads again by itself, and the log is whole.
{
  await p.goto(origin + "/slot/1");
  await p.waitForSelector("#link.up", { state: "attached" });
  const quiet = errors.length;
  await p.waitForTimeout(3200); // past the replay as the stream opens
  const before = await p.locator("#log > *").count();
  await p.evaluate(() => {
    const log = document.getElementById("log");
    log.replaceChildren();
    new MutationObserver(() => { for (const g of log.querySelectorAll("details.runs, .tool")) g.remove(); }).observe(log, { childList: true });
  });
  const loaded = p.waitForEvent("load", { timeout: 20000 }).then(() => true, () => false);
  await p.fill("#text", "run tools");
  await p.keyboard.press("Enter");
  check(await loaded, "a page that lost parts of its log loads again by itself");
  await p.waitForSelector("#link.up", { state: "attached" });
  await p.waitForSelector("#stop", { state: "detached", timeout: 10000 }).catch(() => {});
  await p.waitForTimeout(800);
  check(await p.locator("#log > *").count() > before && await p.locator("#log details.runs").count() > 0, "after it, the log is whole again");
  errors.length = quiet; // the missing parts were this check's own
}

// A child's page keeps working across a restart of the server under it (the "not live" bug).
if (process.env.SERVE_MATCH) {
  const { execSync } = await import("node:child_process");
  // `row` is one only the whole query's results have ("Use model opus", not "opus", which the results of
  // "model" have too): Enter on results that a later keystroke is about to replace is lost.
  const run = async (query, row) => {
    await p.fill("#text", "");
    await p.focus("#text");
    await p.keyboard.type(query);
    await p.waitForFunction((r) => document.querySelector("#slash .item")?.textContent.includes(r), row, { timeout: 8000 }).catch(async () => console.log("DBG", query, p.url(), await p.locator("#slash").innerHTML()));
    await p.keyboard.press("Enter");
    // Its run is done when its row goes (the row hears the answer's events, such as the new key table).
    await p.waitForFunction(() => !document.querySelector("#slash .item"), null, { timeout: 5000 }).catch(() => {});
  };
  const note = (text) => p.waitForFunction((t) => new RegExp(t, "i").test(document.getElementById("model-chip").textContent), text, { timeout: 8000 }).then(() => true, () => false);
  await p.goto(origin + "/slot/1");
  await p.waitForSelector("#link.up", { state: "attached" });
  await run("/new fix the bug", "New session");
  await p.waitForURL(/\/s\/([\w-]+\/)?\d+$/, { timeout: 8000 });
  await p.waitForSelector("#link.up", { state: "attached" });
  const childUrl = p.url();
  await run("/model haiku", "Use model haiku");
  const first = await note("haiku");
  await run("/model sonnet", "Use model sonnet");
  check(first && await note("sonnet"), "a child's page switches the model twice");
  const quiet = errors.length;
  try { execSync(`pkill -f "${process.env.SERVE_MATCH}"`); } catch (err) { /* already gone */ }
  for (let i = 0; i < 240; i++) {
    const up = await p.request.get(origin + "/version").then((r) => r.ok(), () => false);
    if (up) break;
    await p.waitForTimeout(500);
  }
  await p.waitForSelector("#link.up", { state: "attached", timeout: 15000 }).catch(() => {});
  check(p.url() === childUrl, "the child's page stays open across the restart");
  errors.length = quiet; // the page saw the server go: those errors are the restart's
  await run("/model opus", "Use model opus");
  const switched = await note("opus");
  const notice = (await p.textContent("#notice")) || "";
  check(switched && !notice.includes("not live"), "after a restart the child's page still switches the model" + (notice ? ` (notice: ${notice.trim()})` : ""));
  // Ctrl+2 goes to the lowest-numbered session but the meta session (#3, asleep, which wakes), Ctrl+1 back to the
  // meta session; a slot with no session leaves the page where it is.
  await p.goto(origin + "/slot/1");
  await p.waitForSelector("#link.up", { state: "attached" });
  await p.keyboard.press("Control+2");
  const two = await p.waitForURL((u) => ["/s/home/3", "/s/3"].includes(u.pathname), { timeout: 8000 }).then(() => true, () => false);
  check(two, "Ctrl+2 goes to the lowest-numbered other session");
  await p.waitForSelector("#link.up", { state: "attached", timeout: 8000 }).catch(() => {});
  check(/^\/home\/\d+(\s|$)/.test((await p.textContent("#session")).trim()), "the header names the session by its ref, as home/3");
  // Ctrl+] and Ctrl+[ step to the project's session after and before, in Ctrl+1..9's order; Ctrl+O goes back.
  await p.keyboard.press("Control+]");
  const after = await p.waitForURL((u) => ["/s/home/4", "/s/4"].includes(u.pathname), { timeout: 8000 }).then(() => true, () => false);
  check(after, "Ctrl+] goes to the project's next session");
  await p.waitForSelector("#link.up", { state: "attached", timeout: 8000 }).catch(() => {});
  await p.keyboard.press("Control+[");
  const before = await p.waitForURL((u) => ["/s/home/3", "/s/3"].includes(u.pathname), { timeout: 8000 }).then(() => true, () => false);
  check(before, "Ctrl+[ goes to the project's session before");
  await p.waitForSelector("#link.up", { state: "attached", timeout: 8000 }).catch(() => {});
  await p.keyboard.press("Control+o");
  const back = await p.waitForURL((u) => ["/s/home/4", "/s/4"].includes(u.pathname), { timeout: 8000 }).then(() => true, () => false);
  check(back, "Ctrl+O goes back to the page shown before");
  await p.waitForSelector("#link.up", { state: "attached", timeout: 8000 }).catch(() => {});
  await p.goto(origin + "/s/3");
  await p.waitForSelector("#link.up", { state: "attached", timeout: 8000 }).catch(() => {});
  // /clear empties the log of the session, which keeps its number.
  await p.fill("#text", "say something first");
  await p.press("#text", "Enter");
  await p.waitForFunction(() => /You said: say something first/.test(document.getElementById("log").textContent), null, { timeout: 10000 }).catch(() => {});
  await p.waitForFunction(() => !document.querySelector("#actions #stop"), null, { timeout: 15000 }).catch(() => {});
  await run("/clear", "/clear");
  const cleared = await p.waitForFunction(() => /Context cleared/.test(document.getElementById("log").textContent) &&
    document.querySelectorAll("#log .msg").length === 0, null, { timeout: 8000 }).then(() => true, () => false);
  check(cleared, "/clear empties the log");
  await shot(p, "clear");
  const kept = ((await p.textContent("#session")) || "").trim();
  check(atSession(p, 3) && /^\/home\/\d+(\s|$)/.test(kept), "/clear keeps the session's ref (" + kept + ")");
  await p.reload();
  await p.waitForSelector("#link.up", { state: "attached" });
  await p.waitForTimeout(300);
  check(await p.locator("#log .msg").count() === 0, "a page loaded after /clear shows none of the old messages");
  await p.keyboard.press("Control+1");
  const metaPath = await metaNow();
  const one = await p.waitForURL(origin + metaPath, { timeout: 8000 }).then(() => true, () => false);
  check(one, "Ctrl+1 goes back to the meta session");
  await p.waitForSelector("#link.up", { state: "attached", timeout: 8000 }).catch(() => {});
  await p.waitForTimeout(300);
  const topBefore = await p.evaluate(() => { window.stayed = true; return document.getElementById("scroller").scrollTop; });
  await p.keyboard.press("Control+1");
  await p.waitForTimeout(500);
  const stay = await p.evaluate(() => ({ stayed: window.stayed === true, top: document.getElementById("scroller").scrollTop }));
  check(stay.stayed && stay.top >= topBefore, "Ctrl+1 on the meta session stays: no reload, no scroll " + JSON.stringify({ ...stay, topBefore }));
  await p.keyboard.press("Control+9");
  await p.waitForTimeout(500);
  check(new URL(p.url()).pathname === await metaNow(), "a slot with no session leaves the page where it is");
  await p.keyboard.press("Meta+2");
  await p.waitForTimeout(500);
  check(new URL(p.url()).pathname === await metaNow(), "⌘2 stays the browser's: the page does not go to a session");
  // /tutorial: a child of role tutorial, begun by a "[begin]" the log does not show.
  await p.goto(origin + "/slot/1");
  await p.waitForSelector("#link.up", { state: "attached" });
  await run("/tutorial", "/tutorial");
  await p.waitForURL(/\/s\/([\w-]+\/)?\d+$/, { timeout: 8000 }).catch(() => {});
  await p.waitForSelector("#link.up", { state: "attached", timeout: 8000 }).catch(() => {});
  await p.waitForTimeout(800);
  // (The fake's sessions all hold the same history; what counts is that "[begin]" is not a message of yours.)
  const began = await p.waitForFunction(() => document.getElementById("log").textContent.includes("You said: [begin]"), null, { timeout: 8000 }).then(() => true, () => false);
  check(began && !(await p.locator("#log .msg.user", { hasText: "[begin]" }).count()),
    "the tutorial's start is not shown as a message");
  await shot(p, "t-tutorial");
}

// Pictures: a paste, a file chosen (shrunk before it goes), a chip's remove button, and a message of a picture alone.
{
  await p.goto(origin + "/slot/1");
  await p.waitForSelector("#link.up", { state: "attached", timeout: 5000 });
  await p.waitForFunction(() => !document.querySelector("#actions #stop"), null, { timeout: 15000 }).catch(() => {});
  const make = (w, h) => p.evaluate(async ([w, h]) => {
    const c = document.createElement("canvas");
    c.width = w; c.height = h;
    const g = c.getContext("2d");
    for (let x = 0; x < w; x += 40) for (let y = 0; y < h; y += 40) { g.fillStyle = `hsl(${(x * 7 + y * 3) % 360} 70% 50%)`; g.fillRect(x, y, 40, 40); }
    const blob = await new Promise((r) => c.toBlob(r, "image/png"));
    return Array.from(new Uint8Array(await blob.arrayBuffer()));
  }, [w, h]);
  const small = Buffer.from(await make(200, 120));
  // A paste of a screenshot: no text with it, so the page takes it as a picture.
  await p.focus("#text");
  await p.evaluate(async (bytes) => {
    const dt = new DataTransfer();
    dt.items.add(new File([new Uint8Array(bytes)], "shot.png", { type: "image/png" }));
    document.getElementById("text").dispatchEvent(new ClipboardEvent("paste", { clipboardData: dt, bubbles: true, cancelable: true }));
  }, [...small]);
  await p.waitForSelector("#chips .chip:not(.busy) img", { timeout: 5000 });
  check(await p.locator("#chips .chip").count() === 1, "a pasted picture becomes a chip");
  check(await p.locator("#chips .chip img").evaluate((i) => i.complete && i.naturalWidth === 200), "its thumbnail is the picture the server holds");
  await p.click("#chips .unpic");
  check(await p.locator("#chips .chip").count() === 0, "a chip's remove button takes it back");
  // A big file chosen by the Image button is shrunk to 1568 px at most.
  const big = Buffer.from(await make(3200, 2000));
  await p.setInputFiles("#file", { name: "big.png", mimeType: "image/png", buffer: big });
  await p.waitForSelector("#chips .chip:not(.busy) img", { timeout: 8000 });
  const wide = await p.locator("#chips .chip img").evaluate((i) => i.naturalWidth);
  check(wide > 0 && wide <= 1568, `a large picture is shrunk before it goes (${wide} px wide)`);
  // A message with words and a picture, sent by Enter.
  const before = await users();
  await p.fill("#text", "what is in this picture");
  await p.press("#text", "Enter");
  await p.waitForFunction((n) => document.querySelectorAll("#log .msg.user").length > n, before, { timeout: 5000 });
  const sent = p.locator("#log .msg.user").last();
  check(await sent.locator(".pics img").count() === 1, "the message shows its picture");
  check(await sent.locator(".pics img").evaluate((i) => i.complete && i.naturalWidth > 0), "the picture loads from the server");
  check((await sent.textContent()).includes("what is in this picture"), "and its words");
  check(await p.locator("#chips .chip").count() === 0, "the chips clear once it is sent");
  await p.waitForFunction(() => document.getElementById("log").textContent.includes("(1 picture)"), null, { timeout: 15000 });
  check(true, "the agent was told of the picture");
  await shot(p, "pictures");
  // A picture alone is a message too.
  await p.waitForFunction(() => !document.querySelector("#actions #stop"), null, { timeout: 15000 }).catch(() => {});
  await p.setInputFiles("#file", { name: "one.png", mimeType: "image/png", buffer: small });
  await p.waitForSelector("#chips .chip:not(.busy) img", { timeout: 5000 });
  const again = await users();
  await p.press("#text", "Enter");
  await p.waitForFunction((n) => document.querySelectorAll("#log .msg.user").length > n, again, { timeout: 5000 });
  check(await p.locator("#log .msg.user").last().locator(".pics img").count() === 1, "a picture alone is sent");
  // Something that is no picture is refused.
  const quiet = errors.length;
  const refused = await p.evaluate(async () => (await fetch("/ui/image", { method: "POST", body: "not a picture", headers: { "x-agent-ui": "1" } })).status);
  errors.length = quiet; // the browser logs the refusal
  check(refused === 415, "text posted as a picture is refused");
}

// Moves: keys between turns, the prompt menu, "/" in the composer, a fork, a picture pasted off the composer,
// and a child's report as one line.
{
  await p.goto(origin + "/slot/1");
  await p.waitForSelector("#link.up", { state: "attached", timeout: 5000 });
  const idle = () => p.waitForFunction(() => !document.querySelector("#actions #stop"), null, { timeout: 15000 }).catch(() => {});
  await idle();
  for (const word of ["first question", "run tools", "third question"]) {
    const n = await users();
    await p.fill("#text", word);
    await p.press("#text", "Enter");
    await p.waitForFunction((n) => document.querySelectorAll("#log .msg.user").length > n, n, { timeout: 5000 });
    await idle();
  }
  // Typing anywhere types in the line.
  await p.evaluate(() => document.activeElement.blur());
  await p.keyboard.type("jh");
  check(await p.evaluate(() => document.activeElement.id === "text") && await p.inputValue("#text") === "jh", "typing off the line types in the line, j too");
  await p.fill("#text", "");
  // Esc on the empty line browses the log: j, k, o and e.
  await p.focus("#text");
  await p.keyboard.press("Escape");
  const at = () => p.evaluate(() => [...document.querySelectorAll("#log > .msg.user")].findIndex((el) => el.classList.contains("cur")));
  const count = await users();
  await p.keyboard.press("k");
  const one = await at();
  await p.keyboard.press("k");
  const two = await at();
  check(one >= 0 && two === one - 1, `k goes back a turn (${one}, then ${two})`);
  await p.keyboard.press("j");
  check(await at() === one, "j goes on a turn");
  // o opens the tool boxes of the turn at the top: go to the "run tools" prompt.
  const tools = await p.evaluate(() => [...document.querySelectorAll("#log > .msg.user")].findLastIndex((el) => el.textContent.includes("run tools")));
  for (let i = 0; i < count && await at() > tools; i++) await p.keyboard.press("k");
  for (let i = 0; i < count && await at() < tools; i++) await p.keyboard.press("j");
  const shut = () => p.evaluate((i) => {
    const all = [...document.querySelectorAll("#log > .msg.user")];
    const out = [];
    for (let el = all[i].nextElementSibling; el && !el.matches(".msg.user"); el = el.nextElementSibling) out.push(...el.querySelectorAll(".tool details"));
    return [out.length, out.filter((d) => d.open).length];
  }, tools);
  await p.keyboard.press("o");
  const [boxes, opened] = await shut();
  check(await at() === tools && boxes > 0 && opened === boxes, `o opens the turn's tool boxes (${opened} of ${boxes})`);
  await p.keyboard.press("o");
  check((await shut())[1] === 0, "o again closes them");
  await p.keyboard.press("e");
  check(await p.evaluate(() => document.activeElement.id === "text") && await p.inputValue("#text") === "", "e goes to the composer, and types no e");
  await p.evaluate(() => document.activeElement.blur());
  await p.keyboard.type("k");
  check(await p.inputValue("#text") === "k", "after e, k types in the line again");
  await p.fill("#text", "");

  // Cells: ArrowUp (Ctrl+P) from the line goes into the log, cell by cell; down past the last comes back.
  await p.context().grantPermissions(["clipboard-read", "clipboard-write"], { origin });
  const curOf = () => p.evaluate(() => {
    const el = document.querySelector("#log .cur, #live.cur");
    const all = [...document.querySelectorAll("#log > *")].filter((e) => e.getClientRects().length);
    return el ? { i: all.indexOf(el), n: all.length, focused: document.activeElement === el, cls: el.className, text: el.textContent } : null;
  });
  await p.focus("#text");
  await p.keyboard.press("ArrowUp");
  const last = await curOf();
  check(!!last && last.i === last.n - 1 && last.focused, "ArrowUp on the empty line goes to the last cell, with the focus");
  check(await p.evaluate(() => getComputedStyle(document.querySelector("#log .cur")).outlineStyle === "solid"), "the current cell shows an outline");
  await p.keyboard.press("ArrowUp");
  check((await curOf()).i === last.i - 1, "ArrowUp goes up a cell");
  await p.keyboard.press("Control+n");
  check((await curOf()).i === last.i, "Ctrl+N goes down a cell");
  await p.keyboard.press("Control+p");
  check((await curOf()).i === last.i - 1, "Ctrl+P goes up a cell");
  await p.keyboard.press("ArrowDown");
  await p.keyboard.press("ArrowDown");
  check(await curOf() === null && await p.evaluate(() => document.activeElement.id === "text"), "down past the last cell is the line again");
  await p.fill("#text", "words");
  await p.keyboard.press("End");
  await p.keyboard.press("ArrowUp");
  check(await p.evaluate(() => document.activeElement.id === "text") && await curOf() === null, "ArrowUp with the caret after words stays in the line");
  await p.fill("#text", "");
  await p.keyboard.press("Control+p");
  check((await curOf())?.i === last.i, "Ctrl+P on the empty line goes to the last cell");
  await p.keyboard.press("x");
  check(await curOf() === null && await p.inputValue("#text") === "x", "a key typed in the log types in the line");
  await p.fill("#text", "");

  // Find: "/" in the log, words or a pattern; Enter keeps the match; n and N go on; Esc goes back.
  await p.keyboard.press("ArrowUp");
  await p.keyboard.press("/");
  check(await p.isVisible("#find") && await p.evaluate(() => document.activeElement.id === "find-q"), "/ in the log opens find");
  await p.keyboard.type("1 failed"); // a group of the agent's actions: "Ran 2 actions (1 failed)"
  const found = await curOf();
  check(!!found && /1 failed/i.test(found.text) && /\bruns\b/.test(found.cls), "find goes to a matching cell as words are typed");
  check(/\d/.test(await p.textContent("#find .count")), "find counts its matches");
  await p.keyboard.press("Enter");
  check(await p.isHidden("#find") && (await curOf())?.focused, "Enter keeps the match and the keys go back to the log");
  const hits = await p.locator("#log .hit").count();
  await p.keyboard.press("n");
  const next = await curOf();
  check(/1 failed/i.test(next.text) && (hits === 1 || next.i !== found.i), `n goes to the match above (${hits} matches)`);
  await p.keyboard.press("N");
  check((await curOf()).i === found.i, "N goes back down to it");
  // Space opens a group; its snippets are cells; Space on one opens its boxes; Enter shuts the group.
  await p.keyboard.press(" ");
  check(await p.evaluate(() => document.querySelector("#log .cur").open === true), "Space opens the group");
  await p.keyboard.press("ArrowDown");
  check(/\btool\b/.test((await curOf()).cls ?? "") || await p.evaluate(() => !!document.querySelector("#log .runbody > .tool.cur")), "ArrowDown goes into the open group's first snippet");
  const boxesOpen = () => p.evaluate(() => [...document.querySelectorAll(".tool.cur details")].map((d) => d.open));
  const boxesBefore = await boxesOpen();
  await p.keyboard.press(" ");
  const after = await boxesOpen();
  check(after.length === 0 || after.some((o, k) => o !== boxesBefore[k]), "Space opens or shuts the snippet's boxes");
  await p.keyboard.press("ArrowUp");
  await p.keyboard.press("Enter");
  check(await p.evaluate(() => document.querySelector("#log .cur").open === false), "Enter shuts the group");
  // Levels: Shift+Space opens the cell a level at a time (the group, then its actions' boxes), then shuts it all.
  const cellLevels = () => p.evaluate(() => {
    const g = document.querySelector("#log .cur"), inner = [...g.querySelectorAll(".runbody details")];
    return { group: g.open, inner: inner.length, open: inner.filter((d) => d.open).length };
  });
  await p.keyboard.press("Shift+Space");
  const l1 = await cellLevels();
  check(l1.group && l1.open === 0, "Shift+Space opens the group, its actions' boxes shut " + JSON.stringify(l1));
  await p.keyboard.press("Shift+Space");
  const l2 = await cellLevels();
  check(l2.group && l2.inner > 0 && l2.open === l2.inner, "Shift+Space again opens its actions' boxes " + JSON.stringify(l2));
  await p.keyboard.press("Shift+Space");
  const l0 = await cellLevels();
  check(!l0.group && l0.open === 0, "Shift+Space after the deepest level shuts it all " + JSON.stringify(l0));
  // z does the same for the whole log, Z goes back a level.
  const logLevels = () => p.evaluate(() => {
    const groups = [...document.querySelectorAll("#log details.runs:not(.by-user)")];
    const boxes = groups.flatMap((g) => [...g.querySelectorAll(".runbody details")]);
    return { groups: groups.length, gopen: groups.filter((d) => d.open).length, boxes: boxes.length, bopen: boxes.filter((d) => d.open).length };
  });
  let lv = await logLevels();
  for (let i = 0; i < 4 && !(lv.gopen === 0 && lv.bopen === 0); i++) { await p.keyboard.press("z"); lv = await logLevels(); }
  check(lv.gopen === 0 && lv.bopen === 0, "z comes round to every group shut " + JSON.stringify(lv));
  await p.keyboard.press("z");
  lv = await logLevels();
  check(lv.groups > 0 && lv.gopen === lv.groups && lv.bopen === 0, "z opens every group, the boxes shut " + JSON.stringify(lv));
  await p.keyboard.press("z");
  lv = await logLevels();
  check(lv.gopen === lv.groups && lv.bopen === lv.boxes, "z again opens every box " + JSON.stringify(lv));
  await p.keyboard.press("Shift+Z");
  lv = await logLevels();
  check(lv.gopen === lv.groups && lv.bopen === 0, "Z goes back a level " + JSON.stringify(lv));
  await p.keyboard.press("Shift+Z");
  check((await logLevels()).gopen === 0 && (await curOf())?.focused, "Z again shuts the groups, and a cell stays current");
  await p.keyboard.press("/");
  await p.keyboard.type("third quest");
  await p.keyboard.press("Escape");
  check((await curOf()).i === found.i && await p.isHidden("#find"), "Esc in find goes back to where the find began");
  await p.keyboard.press("/");
  await p.keyboard.type("t[h]ird q.estion");
  await p.keyboard.press("Enter");
  check(/third question/.test((await curOf()).text), "find takes a pattern");
  await p.keyboard.press("Escape");
  check(await curOf() === null && await p.evaluate(() => document.activeElement.id === "text"), "Esc in the log goes back to the line");
  // /keys: the reader's own keys, kept in settings (AGENT_KEYS) and served in /keys.js; /keys reset gives back the defaults.
  const runLine = async (query, row) => {
    await p.fill("#text", "");
    await p.focus("#text");
    await p.keyboard.type(query);
    await p.waitForFunction((r) => document.querySelector("#slash .item")?.textContent.includes(r), row, { timeout: 8000 }).catch(() => {});
    await p.keyboard.press("Enter");
    // Its run is done when its row goes (the row hears the answer's events, such as the new key table).
    await p.waitForFunction(() => !document.querySelector("#slash .item"), null, { timeout: 5000 }).catch(() => {});
  };
  await runLine("/keys down C-j ArrowDown", "/keys down C-j ArrowDown");
  const served = () => p.evaluate(async () => (await fetch("/keys.js", { cache: "no-store" })).text());
  for (let i = 0; i < 20 && !(await served()).includes('"down":["C-j","ArrowDown"]'); i++) await p.waitForTimeout(100);
  check((await served()).includes('"down":["C-j","ArrowDown"]') && !(await p.evaluate(() => document.cookie)).includes("keys"), "/keys keeps the binding on the server, not in a cookie");
  await p.waitForFunction(() => !document.querySelector(".htmx-request") && document.getElementById("slash").childElementCount === 0, null, { timeout: 5000 }).catch(() => {});
  const ctrlJ = async () => {
    await p.fill("#text", "");
    await p.focus("#text");
    await p.keyboard.press("ArrowUp");
    await p.keyboard.press("ArrowUp");
    const before = (await curOf()).i;
    await p.keyboard.press("Control+j");
    const after = (await curOf())?.i;
    await p.keyboard.press("Escape");
    return after === before + 1;
  };
  check(await ctrlJ(), "/keys down C-j ArrowDown: Ctrl+J goes down a cell");
  await p.reload();
  await p.waitForSelector("#link.up", { state: "attached" });
  check(await ctrlJ(), "the reader's keys stay after a reload");
  await runLine("/keys reset", "/keys reset");
  for (let i = 0; i < 20 && (await served()).includes("C-j"); i++) await p.waitForTimeout(100);
  await p.waitForFunction(() => !document.querySelector(".htmx-request") && document.getElementById("slash").childElementCount === 0, null, { timeout: 5000 }).catch(() => {});
  check(!(await ctrlJ()), "/keys reset gives back the defaults");
  await p.fill("#text", "");

  // Copy: c a cell as Markdown, C as rich text; the bar over a hovered cell; "copy" over a code block.
  await p.fill("#text", "show me markdown");
  await p.keyboard.press("Enter");
  await p.waitForSelector("#stop", { state: "detached", timeout: 8000 });
  const md = p.locator("#log > .msg.assistant.md", { has: p.locator("pre") }).last();
  await md.waitFor({ timeout: 5000 });
  await p.focus("#text");
  await p.evaluate(() => navigator.clipboard.writeText(""));
  await p.keyboard.press("ArrowUp");
  const onCode = () => p.evaluate(() => !!document.querySelector("#log > .msg.assistant.cur pre"));
  for (let i = 0; i < 80 && !(await onCode()); i++) await p.keyboard.press("ArrowUp");
  check(await onCode(), "ArrowUp reaches an answer with code");
  await p.keyboard.press("c");
  const copied = await p.evaluate(() => navigator.clipboard.readText());
  check(/```\w*\n/.test(copied) && !/<pre/.test(copied), "c copies the cell as Markdown, code as a fence");
  check(await p.isVisible("#cellbar"), "the current cell shows its copy bar");
  await p.keyboard.press("Shift+C");
  const rich = await p.evaluate(async () => { const [item] = await navigator.clipboard.read(); return item.types.includes("text/html") ? await (await item.getType("text/html")).text() : ""; });
  check(/<pre/.test(rich) && !/ class="[^"]*\bcur\b/.test(rich), "C copies the cell as rich text");
  await p.keyboard.press("Escape");
  await p.fill("#text", "");
  await md.scrollIntoViewIfNeeded();
  await md.locator("p").first().hover();
  check(await p.isVisible("#cellbar") && await p.locator("#cellbar button").count() === 2, "a hovered cell shows md and html");
  {
    // The bar is part of the cell, in the gap above it: it scrolls with the cell, so it cannot lag.
    const at = await p.evaluate(() => { const bar = document.getElementById("cellbar"), cell = bar.closest("#log > *"); const b = bar.getBoundingClientRect(), c = cell.getBoundingClientRect(); return { inCell: !!cell, above: b.bottom <= c.top + 1, left: Math.abs(b.left - c.left) < 2 }; });
    check(at.inCell && at.above && at.left, "the cell's bar sits in the gap above its top left " + JSON.stringify(at));
    await p.evaluate(() => { document.getElementById("scroller").scrollTop -= 120; });
    await p.waitForTimeout(100);
    const glued = await p.evaluate(() => { const bar = document.getElementById("cellbar"), cell = bar.closest("#log > *"); return !!cell && !bar.hidden && Math.abs(cell.getBoundingClientRect().top - bar.getBoundingClientRect().bottom - 4) < 2; });
    check(glued, "the bar moves with its cell as the log scrolls");
    // Showing the bar on another cell moves nothing: no cell, no scroll.
    const rects = () => p.evaluate(() => ({ top: document.getElementById("scroller").scrollTop, cells: [...document.querySelectorAll("#log > *")].map((el) => Math.round(el.getBoundingClientRect().top)).join(","), jump: document.getElementById("jump").hidden }));
    const still = await rects();
    const spot = await p.evaluate(() => { const v = document.getElementById("scroller").getBoundingClientRect(); for (const el of document.querySelectorAll("#log > .msg.user")) { const r = el.getBoundingClientRect(); if (r.top > v.top + 20 && r.bottom < v.bottom - 20) return { x: r.left + 20, y: r.top + r.height / 2 }; } return null; });
    if (spot) await p.mouse.move(spot.x, spot.y, { steps: 3 });
    const host = await p.evaluate(() => { const c = document.getElementById("cellbar").closest("#log > *"); return c ? c.className : "none"; });
    check(!!spot && /\buser\b/.test(host), "hovering a prompt moves the bar to it " + JSON.stringify({ spot, host }));
    await p.waitForTimeout(300);
    const moved = await rects();
    check(JSON.stringify(still) === JSON.stringify(moved), "showing the bar on another cell moves no cell and does not scroll " + (JSON.stringify(still) === JSON.stringify(moved) ? "" : JSON.stringify({ still, moved })));
    // An answer is as tall with its bar as without: the bar goes last in it, and its last paragraph keeps no margin all
    // the same (else at the log's end, the log moved each time the pointer crossed an answer).
    {
      const tall = () => md.evaluate((el) => [el.getBoundingClientRect().height, document.getElementById("scroller").scrollHeight]);
      const bare = await tall();
      await md.locator("p").first().hover();
      await p.waitForTimeout(100);
      const barred = await tall();
      check(JSON.stringify(bare) === JSON.stringify(barred) && await md.evaluate((el) => !!el.querySelector("#cellbar")), `an answer is as tall with its bar as without (${bare} → ${barred})`);
    }
    // The gap above a cell is that cell's, across the whole width: the bar stays to be clicked, through a hidden pointer too.
    const band = await p.evaluate(() => { const v = document.getElementById("scroller").getBoundingClientRect(); for (const el of document.querySelectorAll("#log > .msg.user")) { const r = el.getBoundingClientRect(); if (r.top > v.top + 60 && r.bottom < v.bottom - 20) return { x: v.left + 30, y: r.top - 8, top: r.top }; } return null; });
    if (band) {
      await p.mouse.move(band.x, band.y, { steps: 3 });
      await p.waitForTimeout(100);
      const owner = () => p.evaluate(() => { const bar = document.getElementById("cellbar"); const c = bar.closest("#log > *"); return !bar.hidden && c ? Math.round(c.getBoundingClientRect().top) : null; });
      check(await owner() === Math.round(band.top), "the gap above a cell, even out at the page's side, shows that cell's bar");
      await p.evaluate(() => { document.body.classList.add("nocursor"); document.body.classList.remove("nocursor"); });
      await p.waitForTimeout(100);
      check(await owner() === Math.round(band.top), "a class change elsewhere (the pointer hidden) leaves the bar where it is");
    } else check(false, "a prompt with a gap above it in view");
    await p.mouse.move(5, 5); // off the log, where no later list opens under the pointer
    await md.locator("p").first().hover();
  }
  await shot(p, "cellbar");
  await p.evaluate(() => navigator.clipboard.writeText(""));
  const bar = await p.locator("#cellbar").boundingBox();
  await p.mouse.move(bar.x + 4, bar.y + bar.height / 2, { steps: 2 });
  await p.click("#cellbar .md");
  const barMd = await p.evaluate(() => navigator.clipboard.readText());
  check(barMd.includes("```"), "md on the bar copies the cell as Markdown: " + JSON.stringify(barMd.slice(0, 80)));
  const pre = md.locator("pre").first();
  await pre.hover();
  check(await p.isVisible("#codebar"), "a code block in an answer shows copy");
  const cbox = await p.locator("#codebar").boundingBox();
  await p.mouse.move(cbox.x + 4, cbox.y + cbox.height / 2, { steps: 2 });
  await p.click("#codebar button");
  const code = await p.evaluate(() => navigator.clipboard.readText());
  const preText = await pre.evaluate((el) => { const c = el.cloneNode(true); for (const b of c.querySelectorAll("#codebar")) b.remove(); return c.textContent; });
  check(code.length > 0 && code === preText.replace(/\n$/, ""), "copy over a code block copies its code alone");
  check(await p.evaluate(() => { const bar = document.getElementById("codebar"), pre = bar.closest("pre"); return !!pre && getComputedStyle(bar).position === "absolute"; }), "the code bar is part of its code block, so it scrolls with it");
  await p.focus("#text");

  // The prompt menu: a right click on a prompt offers copy, edit and resend, and fork.
  const third = p.locator("#log > .msg.user", { hasText: "third question" }).last();
  await third.click({ button: "right" });
  check(await p.isVisible("#menu") && await p.locator("#menu button").count() === 3, "a right click on a prompt opens its menu");
  await shot(p, "prompt-menu");
  await p.click("#menu button:has-text('Edit and resend')");
  check(await p.inputValue("#text") === "third question" && await p.isHidden("#menu"), "Edit and resend puts the prompt in the composer");
  await p.fill("#text", "");
  await third.click({ button: "right" });
  await p.keyboard.press("Escape");
  check(await p.isHidden("#menu"), "Esc closes the menu");

  // "/" in the composer: the line's rows over it; Esc closes them; Enter runs the picked row; a line that
  // matches none is sent.
  await p.focus("#text");
  await p.keyboard.type("/mode");
  await p.waitForSelector("#slash:not([hidden]) .item", { timeout: 3000 });
  check(await p.locator("#slash .item").count() > 0, "\"/mode\" shows rows over the composer");
  await shot(p, "slash");
  await p.keyboard.press("Escape");
  check(await p.isHidden("#slash"), "Esc closes the rows");
  await p.fill("#text", "");
  await p.keyboard.type("/effort hi");
  await p.waitForSelector("#slash:not([hidden]) .item[data-complete='/effort high']", { timeout: 3000 }).catch(() => {});
  await p.keyboard.press("Tab");
  check(await p.inputValue("#text") === "/effort high" && await p.isVisible("#slash"), "Tab completes the picked value into the line");
  await p.fill("#text", "");
  await p.keyboard.type("/model haiku");
  await p.waitForFunction(() => { const s = document.getElementById("slash"); return !s.hidden && /haiku/i.test(s.textContent); }, null, { timeout: 3000 });
  await p.keyboard.press("Enter");
  await p.waitForFunction(() => /haiku/i.test(document.getElementById("model-chip").textContent), null, { timeout: 4000 }).then(() => true, () => false)
    .then((ok) => check(ok, "Enter on \"/model haiku\" switches the model"));
  check(await p.inputValue("#text") === "" && await p.isHidden("#slash"), "and the composer is empty after it");
  const before = await users();
  await p.keyboard.type("/etc/hosts is gone");
  await p.waitForTimeout(300);
  await p.keyboard.press("Enter");
  await p.waitForFunction((n) => document.querySelectorAll("#log .msg.user").length > n, before, { timeout: 4000 }).then(() => true, () => false)
    .then((ok) => check(ok, "a \"/\" line that matches no row is sent as a prompt"));
  await idle();

  // OK?: the root asks to start a session; the line asks what it asks; Enter on the empty line approves it.
  await p.fill("#text", "propose a helper");
  await p.keyboard.press("Enter");
  await p.waitForSelector("#form.ask #ask .okq", { timeout: 6000 }).catch(() => {});
  check(/start a session: say hello/.test(await p.textContent("#ask .what").catch(() => "")), "a proposal puts OK? and what it asks in the line");
  check(/to try the OK line/.test(await p.textContent("#ask .why").catch(() => "")), "and under it, why the session asks");
  await idle();
  await shot(p, "ok-line");
  await p.focus("#text");
  await p.keyboard.press("Enter");
  const answered = await p.waitForSelector("#log .msg.proposal.done", { timeout: 6000 }).then(() => true, () => false);
  check(answered && !(await p.evaluate(() => document.getElementById("form").classList.contains("ask"))), "Enter on the empty line approves it, and the line is itself again");
  await idle();

  // A picture pasted where no field has the focus joins the composer.
  await p.evaluate(() => document.activeElement.blur());
  await p.evaluate(async () => {
    const c = document.createElement("canvas"); c.width = 60; c.height = 40;
    c.getContext("2d").fillRect(0, 0, 60, 40);
    const blob = await new Promise((r) => c.toBlob(r, "image/png"));
    const dt = new DataTransfer();
    dt.items.add(new File([blob], "shot.png", { type: "image/png" }));
    document.body.dispatchEvent(new ClipboardEvent("paste", { clipboardData: dt, bubbles: true, cancelable: true }));
  });
  await p.waitForSelector("#chips .chip:not(.busy) img", { timeout: 5000 }).then(() => true, () => false)
    .then((ok) => check(ok, "a picture pasted off the composer becomes a chip"));
  await p.click("#chips .unpic").catch(() => {});


  // Fork from a prompt: a new session, the prompt in its composer.
  await third.click({ button: "right" });
  await p.click("#menu button:has-text('Fork from here')");
  await p.waitForURL(/\/s\/([\w-]+\/)?\d+$/, { timeout: 8000 }).then(() => true, () => false).then((ok) => check(ok, "Fork from here opens the new session"));
  await p.waitForSelector("#link.up", { state: "attached", timeout: 5000 }).catch(() => {});
  check(await p.inputValue("#text") === "third question", "the fork's composer holds the prompt");
  await p.fill("#text", "");
  await p.goto(origin + "/slot/1");
}

// The pointer hides while typing and when idle, and comes back on movement.
{
  const hidden = () => p.evaluate(() => document.body.classList.contains("nocursor"));
  await p.mouse.move(200, 200); await p.mouse.move(210, 205);
  check(!(await hidden()), "the pointer shows after the mouse moves");
  await p.keyboard.press("Shift");
  check(!(await hidden()), "a modifier key alone keeps the pointer");
  await p.keyboard.press("x");
  check(await hidden(), "typing hides the pointer");
  await p.fill("#text", "");
  await p.mouse.move(260, 240);
  check(!(await hidden()), "moving the mouse shows the pointer");
  await p.waitForTimeout(3300);
  check(await hidden(), "the pointer hides after 3 s idle");
  check(await p.evaluate(() => getComputedStyle(document.querySelector("button")).cursor) === "none", "hidden means cursor none, even on buttons");
}

check(errors.length === 0, "no script errors" + (errors.length ? ": " + errors.slice(0, 3).join(" | ") : ""));
await browser.close();
console.log(failed ? `${failed} failed` : "all passed");
process.exit(failed ? 1 : 0);
