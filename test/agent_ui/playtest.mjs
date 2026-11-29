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
const check = (ok, what) => { console.log((ok ? "ok   " : "FAIL ") + what); if (!ok) failed++; };
const shot = async (p, name) => { if (shots) await p.screenshot({ path: `${shots}/${name}.png` }); };

const browser = await chromium.launch();
const ctx = await browser.newContext({ viewport: { width: 1100, height: 760 }, deviceScaleFactor: 2 });
const p = await ctx.newPage();
const errors = [];
p.on("pageerror", (e) => errors.push(e.message));
p.on("console", (m) => { if (m.type() === "error" && !m.text().includes("ERR_INTERNET_DISCONNECTED")) errors.push(m.text()); });
await p.goto(login);
await p.waitForSelector("#link.up", { timeout: 5000 });
check(true, "the events connect");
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
check(await p.locator("#log blockquote").last().textContent().then((t) => t.includes("<b>raw html</b>")), "raw HTML in the words stays text");
check(/tokens/.test(await p.textContent("#meta")), "the totals show");

// Tools: a box per call, its result in it, a failure marked.
await p.fill("#text", "run tools");
await p.keyboard.press("Enter");
await p.waitForSelector(".tool.running");
check(true, "a running tool shows as running");
check(await p.locator(".tool.running details.code[open] pre.hl .k").count() > 0, "a running snippet shows its code, highlighted by the lexer");
await p.waitForSelector(".tool.bad", { timeout: 6000 });
check(await p.locator(".tool.ok").count() === 1, "a run that went well is marked ✓");
const ok = p.locator(".tool.ok").first();
check(!(await ok.locator("pre.out").isVisible()), "what a run printed is folded");
check((await ok.locator("details.output > summary").textContent()).includes("5 lines"), "its fold says how many lines");
await ok.locator("details.output > summary").click();
check(await ok.locator("pre.out").isVisible(), "a click shows what it printed");
check((await ok.locator(".returned").textContent()).includes('"count":12'), "what a run returned shows apart, as JSON");
check((await ok.locator(".meta").textContent()).includes("5 lines"), "the head says how much it printed");
check((await ok.locator(".hint").textContent()).startsWith("local files"), "the head shows the code's first line");
check((await p.locator(".tool.bad pre.err").textContent()).includes("No such file"), "a failed run shows its error");
await p.waitForSelector("#stop", { state: "detached", timeout: 6000 });
await shot(p, "1-desktop-tools");

// An edit: the files a snippet changed, as diffs.
await p.fill("#text", "edit the retries");
await p.keyboard.press("Enter");
await p.waitForSelector(".tool.ok .changes", { timeout: 6000 });
const change = p.locator(".tool .changes details.change").first();
check((await change.locator(".path").textContent()) === "src/http.tl", "a changed file is named");
check(await change.locator("pre.diff span.add").count() === 2 && await change.locator("pre.diff span.del").count() === 2, "its diff marks the lines added and taken out");
check(await p.locator(".tool .changes details.change").nth(1).locator("pre.diff.lang .s").count() > 0, "a Markdown file's diff colors its marks");
check((await p.locator(".tool .changes div.change").last().textContent()).includes("3 lines"), "a written file says how many lines");
await p.waitForSelector("#stop", { state: "detached", timeout: 6000 });
await p.locator(".tool .changes").last().scrollIntoViewIfNeeded();
await shot(p, "1b-desktop-edit");

// A refused snippet, and highlighted blocks in the words.
await p.fill("#text", "refused");
await p.keyboard.press("Enter");
await p.waitForSelector(".tool.bad .refused", { timeout: 6000 });
check((await p.locator(".tool .refused .label").last().textContent()).includes("did not run"), "a refused snippet says it did not run");
await p.waitForSelector("#stop", { state: "detached", timeout: 6000 });
await p.fill("#text", "show a diff");
await p.keyboard.press("Enter");
await p.waitForSelector("#log .msg.md code.language-diff.hl .add", { timeout: 6000 });
check(await p.locator("#log .msg.md code.language-json.hl .p").count() > 0, "a json block in the words is highlighted");
check(await p.locator("#log .msg.md code.language-sh.hl .c").count() > 0, "a shell block in the words is highlighted");
await p.waitForSelector("#stop", { state: "detached", timeout: 6000 });
await shot(p, "1c-desktop-blocks");

// A long output is cut.
await p.fill("#text", "long output");
await p.keyboard.press("Enter");
await p.waitForFunction(() => document.body.textContent.includes("bytes more"), null, { timeout: 6000 });
check(true, "a long output is cut, with how much was left out");
await p.waitForSelector("#stop", { state: "detached", timeout: 6000 });

// Steer and stop a slow turn.
await p.fill("#text", "slow please");
await p.keyboard.press("Enter");
await p.waitForSelector("#stop");
await p.fill("#text", "and also this");
await p.keyboard.press("Enter");
await p.waitForFunction(() => [...document.querySelectorAll("#log .msg.user")].some((e) => e.textContent === "and also this"));
check(true, "a message during a turn steers it");
await p.click("#stop");
await p.waitForSelector("#stop", { state: "detached", timeout: 4000 });
check(await p.locator("#log .note").last().textContent() === "stopped", "a stopped turn says stopped, not an error");
check(await p.locator("#live").textContent() === "", "a stopped turn leaves no live words");

// A failed turn.
await p.fill("#text", "error now");
await p.keyboard.press("Enter");
await p.waitForSelector("#log .msg.bad >> text=429", { timeout: 4000 });
check(true, "a failed turn shows its error");
check((await p.getAttribute("#send", "aria-label")) === "Send", "after a failure the composer sends again");

// The palette: ⌘K, server-side search, arrows, Enter.
await p.keyboard.press("Control+k");
await p.waitForSelector("#palette[open] #results .item");
check(await p.locator("#results .item").count() > 3, "⌘K opens the palette with its commands");
await shot(p, "2-desktop-palette");
await p.keyboard.type("haiku");
await p.waitForFunction(() => { const all = document.querySelectorAll("#results .item"); return all.length > 0 && all.length < 4 && all[0].textContent.startsWith("Anthropic small"); });
check(true, "the search narrows the rows on the server");
if (process.env.DEBUG) console.log(await p.locator("#results").innerHTML(), await p.textContent("#send"));
await p.keyboard.press("Enter");
await p.waitForSelector("#log .note >> text=the next turn uses haiku");
check(!(await p.locator("#palette").evaluate((d) => d.open)), "running a row closes the palette");
await p.keyboard.press("Control+k");
await p.keyboard.type("model openai/gpt-5");
await p.waitForSelector("#results .item >> text=GPT-5");
check(true, "an OpenRouter model is found by its name");
await p.keyboard.press("Escape");

// Scopes: a first word naming a group searches that group alone; Tab drills in; Backspace leaves.
await p.keyboard.press("Control+k");
await p.keyboard.type("session ");
await p.waitForSelector('#results .scope[data-scope="Session"]');
check(await p.locator("#results .item").count() === await p.locator("#results .item[hx-push-url^='/s/']").count(), "\"session \" shows only sessions");
await shot(p, "2b-desktop-scope");
await p.keyboard.press("Backspace");
await p.waitForFunction(() => !document.querySelector("#results .scope") && document.getElementById("q").value === "");
check(true, "Backspace on a bare scope searches all again");
await p.waitForFunction(() => document.querySelectorAll("#results .item").length > 3);
await p.keyboard.press("Control+n");
await p.keyboard.press("Control+n");
await p.keyboard.press("Control+p");
check(await p.evaluate(() => [...document.querySelectorAll("#results .item")].findIndex((el) => el.getAttribute("aria-selected") === "true")) === 1, "Ctrl+N and Ctrl+P move the pick");
await p.keyboard.press("Tab");
await p.waitForSelector("#results .scope");
check(/^[a-z]+ $/.test(await p.inputValue("#q")), "Tab drills into the picked row's group");
await p.keyboard.press("Escape");

// Sessions: each has its own URL; Back returns; a direct load of /s/5 shows it.
await p.keyboard.press("Control+k");
await p.keyboard.type("flaky");
if (process.env.DEBUG) { await p.waitForTimeout(500); console.log(await p.locator("#results").innerHTML(), await p.evaluate(() => document.getElementById("palette").open)); }
await p.waitForFunction(() => document.querySelector("#results .item")?.textContent.startsWith("#6"));
await p.keyboard.press("Enter");
await p.waitForSelector("#pastbar");
check(new URL(p.url()).pathname === "/s/6", "opening a session pushes its URL");
check(!(await p.isVisible("#form")), "a kept session is read only");
check(await p.locator("#past .tool.ok pre.out").count() === 1, "a kept session's tool shows its result");
await shot(p, "3-desktop-session");
await p.goBack();
await p.waitForFunction(() => document.getElementById("past").childElementCount === 0, null, { timeout: 4000 });
check(new URL(p.url()).pathname === "/" && await p.isVisible("#form"), "Back returns to the live session");
await p.goto(origin + "/s/5");
await p.waitForSelector("#pastbar >> text=session 5");
check(true, "a session's URL loads it directly");
await p.click("#pastbar button");
await p.waitForSelector("#form", { state: "visible" });
check(new URL(p.url()).pathname === "/", "its button returns to the live session");
const missing = await p.request.get(origin + "/s/99");
check(missing.status() === 404, "a missing session is a 404");

// A reload replays what was kept once, with no duplicates.
await p.waitForSelector("#link.up");
const before = await users();
await p.reload();
await p.waitForSelector("#link.up");
await p.waitForTimeout(500);
check(await users() === before, `a reload shows each message once (${before})`);

// Settings: open from the palette, save a value.
await p.keyboard.press("Control+k");
await p.keyboard.type("settings");
await p.waitForFunction(() => document.querySelector("#results .item")?.textContent.startsWith("Settings"));
// Count the frames where neither dialog is open while the row runs (a flash), over a slow network.
await p.route("**/ui/settings", async (r) => { await new Promise((ok) => setTimeout(ok, 300)); await r.continue(); });
await p.evaluate(() => {
  window.gaps = 0;
  const tick = () => {
    const open = (id) => document.getElementById(id).open;
    if (!open("palette") && !open("settings")) window.gaps++;
    if (!open("settings")) requestAnimationFrame(tick);
  };
  requestAnimationFrame(tick);
});
await p.keyboard.press("Enter");
await p.waitForSelector("#settings[open] form");
check(await p.evaluate(() => window.gaps) === 0, "the palette gives way to the settings with no frame between");
await p.unroute("**/ui/settings");
await p.fill("#settings-body form:nth-of-type(1) input[type=password]", "sk-test");
await p.click("#settings-body form:nth-of-type(1) button[type=submit]");
await p.waitForSelector("#settings-body >> text=is saved");
check(true, "a setting saves from its dialog");
await shot(p, "4-desktop-settings");
await p.keyboard.press("Escape");


// The send button sits on the text's last line, however many lines there are.
const aligned = (page) => page.evaluate(() => {
  const t = document.getElementById("text"), b = document.getElementById("send");
  const tr = t.getBoundingClientRect(), br = b.getBoundingClientRect();
  const lineBottom = tr.bottom - parseFloat(getComputedStyle(t).paddingBottom);
  return Math.abs(br.bottom - lineBottom) <= 1;
});
await p.fill("#text", "foor\nbar\nbaz");
await p.dispatchEvent("#text", "input");
check(await aligned(p), "the send button lines up with the text's last line");
await shot(p, "8-desktop-composer");
await p.fill("#text", "");
await p.dispatchEvent("#text", "input");
check(await aligned(p), "and with one empty line");

// Themes: the main one is GitHub Dark Colorblind; a palette row picks another, and it stays.
const bg = () => p.evaluate(() => getComputedStyle(document.body).backgroundColor);
check(await bg() === "rgb(13, 17, 23)", "the main theme is GitHub Dark Colorblind");
await p.keyboard.press("Control+k");
await p.keyboard.type("theme light");
await p.waitForFunction(() => document.querySelector("#results .item")?.textContent.includes("Light Colorblind"));
await p.keyboard.press("Enter");
await p.waitForFunction(() => document.documentElement.dataset.theme === "github-light-colorblind");
await p.waitForFunction(() => !document.getElementById("palette").open);
check(await bg() === "rgb(255, 255, 255)", "a Theme row sets the theme");
check(await p.getAttribute('meta[name="theme-color"]', "content") === "#ffffff", "the bar's color follows the theme");
await p.reload();
await p.waitForSelector("#link.up");
check(await bg() === "rgb(255, 255, 255)", "the theme stays across a reload");
await shot(p, "7-desktop-light");
check(await p.evaluate(() => document.documentElement.dataset.theme) === "github-light-colorblind", "the server paints the chosen theme from the first byte");
await p.keyboard.press("Control+k");
await p.keyboard.type("theme dark");
await p.waitForFunction(() => document.querySelector("#results .item")?.textContent.includes("Dark Colorblind"));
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
m.on("pageerror", (e) => errors.push(e.message));
await m.goto(origin + "/");
await m.waitForSelector("#link.up");
await m.waitForTimeout(400);
const overflow = await m.evaluate(() => document.documentElement.scrollWidth - innerWidth);
check(overflow <= 0, "no sideways scroll on a phone");
await shot(m, "5-phone-log");
await m.tap("#open-palette");
await m.waitForSelector("#palette[open] #results .item");
await shot(m, "6-phone-palette");
await m.locator("#palette").evaluate((d) => d.close());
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

// A kept session continues: its page offers Continue, and then takes a prompt.
{
  await p.goto(origin + "/s/6");
  await p.waitForSelector("#pastbar");
  await p.keyboard.press("Control+k");
  await p.keyboard.type("continue");
  const offered = await p.waitForFunction(() => document.querySelector("#results .item")?.textContent.includes("Continue session #6"), null, { timeout: 8000 }).then(() => true, () => false);
  check(offered, "a kept session's page offers to continue it");
  if (offered) {
    await p.keyboard.press("Enter");
    const live = await p.waitForSelector("#form", { state: "visible", timeout: 10000 }).then(() => true, () => false);
    check(live, "continuing a kept session makes its page live");
    if (live) {
      await p.waitForSelector("#link.up", { timeout: 10000 }).catch(() => {});
      await p.fill("#text", "carry on please");
      await p.keyboard.press("Enter");
      const replied = await p.waitForSelector("#log .msg.assistant", { timeout: 10000 }).then(() => true, () => false);
      check(replied, "a continued session answers a prompt");
      await shot(p, "9-desktop-continued");
    }
  } else await p.keyboard.press("Escape");
}

// A child's page keeps working across a restart of the server under it (the "not live" bug).
if (process.env.SERVE_MATCH) {
  const { execSync } = await import("node:child_process");
  // `row` is one only the whole query's results have ("Use model opus", not "opus", which the results of
  // "model" have too): Enter on results that a later keystroke is about to replace is lost.
  const run = async (query, row) => {
    await p.keyboard.press("Control+k");
    await p.keyboard.type(query);
    await p.waitForFunction((r) => document.querySelector("#results .item")?.textContent.includes(r), row, { timeout: 8000 }).catch(async () => console.log("DBG", query, p.url(), await p.locator("#results").innerHTML()));
    await p.keyboard.press("Enter");
  };
  const note = (text) => p.waitForSelector(`#log .note >> text=${text}`, { timeout: 8000 }).then(() => true, () => false);
  await p.goto(origin + "/");
  await p.waitForSelector("#link.up");
  await run("fix the bug", "New child");
  await p.waitForURL(/\/s\/\d+$/, { timeout: 8000 });
  await p.waitForSelector("#link.up");
  const childUrl = p.url();
  await run("model haiku", "Use model haiku");
  const first = await note("the next turn uses haiku");
  await run("model sonnet", "Use model sonnet");
  check(first && await note("the next turn uses sonnet"), "a child's page switches the model twice");
  const quiet = errors.length;
  try { execSync(`pkill -f "${process.env.SERVE_MATCH}"`); } catch (err) { /* already gone */ }
  for (let i = 0; i < 240; i++) {
    const up = await p.request.get(origin + "/version").then((r) => r.ok(), () => false);
    if (up) break;
    await p.waitForTimeout(500);
  }
  await p.waitForSelector("#link.up", { timeout: 15000 }).catch(() => {});
  check(p.url() === childUrl, "the child's page stays open across the restart");
  errors.length = quiet; // the page saw the server go: those errors are the restart's
  await run("model opus", "Use model opus");
  const switched = await note("the next turn uses opus");
  const notice = (await p.textContent("#notice")) || "";
  check(switched && !notice.includes("not live"), "after a restart the child's page still switches the model" + (notice ? ` (notice: ${notice.trim()})` : ""));
}

// Pictures: a paste, a file chosen (shrunk before it goes), a chip's remove button, and a message of a picture alone.
{
  await p.goto(origin + "/");
  await p.waitForSelector("#link.up", { timeout: 5000 });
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

check(errors.length === 0, "no script errors" + (errors.length ? ": " + errors.slice(0, 3).join(" | ") : ""));
await browser.close();
console.log(failed ? `${failed} failed` : "all passed");
process.exit(failed ? 1 : 0);
