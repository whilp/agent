// A fake `cosmic agent rpc` child for playtesting the page with no model: it reads commands
// (one JSON object a line) on stdin and writes scripted events on stdout, as the real child does.
// "propose" asks the person to start a session (a propose event, which the page's line answers).
// A prompt's words pick the turn: markdown | tools | edit | refused | diff | error | long | slow | funds | fail | big | blocked | (else: an echo).
// FAKE_SPEED=4 runs the scripts four times as fast; FAKE_UNFINISHED=1 starts with an unfinished turn.
// "rename as <name>" names the session (a name event); "tell root <text>" sends the root (#7) a prompt (a tell event).
// FAKE_SESSIONS=<file> keeps the children and names there, one JSON line each, for test/agent_ui/serve.tl's library.
import readline from "node:readline";
import { appendFileSync } from "node:fs";
import { createHash } from "node:crypto";

const speed = +(process.env.FAKE_SPEED || 1);
const sleep = (ms) => new Promise((r) => setTimeout(r, ms / speed));
const emit = (ev) => process.stdout.write(JSON.stringify(ev) + "\n");
const keep = (row) => { if (process.env.FAKE_SESSIONS) appendFileSync(process.env.FAKE_SESSIONS, JSON.stringify(row) + "\n"); };
let model = "claude-sonnet-4-5";
let turn = null;
let toolN = 0;

const say = (text, extra = []) => emit({ type: "message", message: { role: "assistant", content: [{ type: "text", text }, ...extra] } });
async function stream(text, ms = 25) {
  for (let i = 0; i < text.length; i += 6) {
    if (turn.aborted) return false;
    emit({ type: "delta", text: text.slice(i, i + 6) });
    await sleep(ms);
  }
  return !turn.aborted;
}
const request = (n) => emit({ type: "request", request: { model, input_tokens: 800 * n, output_tokens: 120 * n, cache_read: 30000 + 4000 * n, cost: 0.0031 * n } });
// A call as the rpc tells it: the message with the call, a tool event as it starts, a result event
// (with what its snippet changed) as it ends, then the message with its result.
async function tool(name, input, result, isError = false, ms = 700, changes = null, words = "") {
  const id = "toolu_" + ++toolN;
  const content = [{ type: "tool_use", id, name, input }];
  if (words) content.unshift({ type: "text", text: words });
  emit({ type: "message", message: { role: "assistant", content } });
  emit({ type: "tool", name, input });
  await sleep(ms);
  if (turn.aborted) return false;
  emit(changes ? { type: "result", name, is_error: isError, changes } : { type: "result", name, is_error: isError });
  emit({ type: "message", message: { role: "user", content: [{ type: "tool_result", tool_use_id: id, is_error: isError, content: [{ type: "text", text: result }] }] } });
  return true;
}
const RUN_LS = 'local files = Host.find("src", ".tl")\n-- the biggest first\ntable.sort(files)\nfor i, path in ipairs(files) do\n  if i > 5 then break end\n  print(path .. " " .. tostring(#Host.read(path)))\nend\nreturn { count = #files, ok = true }';
const RUN_EDIT = 'local n = Host.edit("src/http.tl", {\n  { old = "local RETRIES <const> = 3\\n", new = "local RETRIES <const> = 5\\n" },\n  { old = "  sleep(1)\\n", new = "  sleep(backoff(attempt))\\n" },\n})\nHost.write("NOTES.md", { "# Notes", "", "Retries back off now." })\nprint(Host.test({ "src/http_test.tl" }).output)\nreturn n';

const MD = "## Plan\n\nI will **read** the file, then change `main.tl`:\n\n- parse the flags\n- run the command\n- print a summary\n\n| step | time |\n|---|---|\n| parse | 1 ms |\n| run | 40 ms |\n\n```lua\nlocal function main(args)\n  return run(parse(args))\nend\n```\n\n> A quote, and <b>raw html</b> that stays text.\n\nThat is all.";
const ESSAY = ["## Findings", "The page swaps the whole answer each time a block ends. Earlier blocks are rebuilt, so they flash and any selection is lost. A long paragraph also arrives in one piece, which moves the log by many lines at once.", "- first, the server sends every settled block again\n- then the page replaces the live box\n- last, the log jumps to its end with no easing", "```lua\nlocal function stream(blocks)\n  for _, b in ipairs(blocks) do\n    show(b)\n  end\nend\n```", "Short paragraph.", "Another long paragraph follows. It has `code`, **bold** words and enough text to wrap onto several lines on a phone, so that its height is large when it appears whole. The reader should see it fade in, with the log following gently.", "> A quote to finish.", "That is all."].join("\n\n");
const SCRIPTS = {
  async essay() { if (await stream(ESSAY, 30)) say(ESSAY); },
  // The session starts two siblings (spawn events) and ends its turn; nothing reports back on its own.
  // The root asks the person to start a session (a propose event); the page's line asks OK?.
  async propose() {
    say("I'd like to start a session for that; it needs your OK.");
    emit({ type: "propose", id: 40 + (process.pid % 50), kind: "new", target: 0, task: "say hello", reason: "to try the OK line",
      lines: ["model: claude-haiku-4-5"], wider: [] });
  },
  async split() {
    say("I'll split this across two children.");
    let next = 200 + (process.pid % 50) * 2;
    for (const [id, task] of [[next, "count the files under src"], [next + 1, "list the TODOs under src"]]) {
      keep({ id, first: task });
      emit({ type: "spawn", id, task });
    }
    await sleep(300);
    say("Started #" + next + " and #" + (next + 1) + ".");
  },
  async "rename as"(text) {
    const name = text.replace(/^.*rename as\s*/is, "").trim();
    keep({ id: sessionId, name });
    named = true;
    emit({ type: "name", id: sessionId, name });
    say(`I am called **${name}** now.`);
  },
  async "tell root"(text) {
    emit({ type: "tell", id: 7, from: sessionId, text: text.replace(/^.*tell root\s*/is, "") });
    say("I told #7.");
  },
  async markdown() { if (await stream(MD)) say(MD); },
  async tools() {
    const a = "Let me look at the tree first.";
    if (!(await stream(a))) return;
    if (!(await tool("run", { code: RUN_LS }, "src/cli.tl 2210\nsrc/http.tl 5120\nsrc/http_test.tl 1904\nsrc/main.tl 388\nsrc/retry.tl 760\nReturned: {\"count\":12,\"ok\":true}", false, 700, null, a))) return;
    if (!(await tool("run", { code: 'print(Host.read("nope.txt"))' }, "Error: run.tl:1: nope.txt: No such file or directory", true))) return;
    const b = "The file does not exist, so I made **no change**.";
    if (await stream(b)) say(b);
  },
  async edit() {
    const changes = [
      { path: "src/http.tl", edits: [
        { old: "-- how many times a request is tried\nlocal RETRIES <const> = 3\nlocal TIMEOUT <const> = 30\n", new: "-- how many times a request is tried\nlocal RETRIES <const> = 5\nlocal TIMEOUT <const> = 30\n" },
        { old: "    if ok then return reply end\n  sleep(1)\nend\n", new: "    if ok then return reply end\n  sleep(backoff(attempt))\nend\n" }] },
      { path: "README.md", edits: [
        { old: "## Retries\n\nA request is tried **3** times.\n", new: "## Retries\n\nA request is tried **5** times, with `backoff` between ([why](doc/retry.md)).\n" }] },
      { path: "lang/rewrite_test.tl", edits: [
        { old: '  check("local a = false\\nlocal s: string? = nil\\nif a or s then print(1) end\\n",\n        "local function f(a: boolean, s: string?)\\n  if a or s then print(1) end\\nend\\n")\n  eq(rewritten("local a = false\\nlocal b = false\\nlocal s: string? = nil\\n" ..\n    "if a or b or s then print(1) end\\n"), text)\n',
          new: '  check("local a = false\\nlocal s: string? = nil\\nif a or s ~= nil then print(1) end\\n", text)\n  eq(rewritten("local function f(a: boolean, b: boolean, s: string?)\\n" ..\n    "  if a or b or s then print(1) end\\nend\\n"), text)\n' }] },
      { path: "NOTES.md", lines: 3 }];
    if (!(await tool("run", { code: RUN_EDIT }, "test: PASS  src.http_test (4 tests)\ntest: 4 tests passed\nReturned: 2", false, 900, changes, "I will make the retries back off, then run the tests."))) return;
    const t = "Done: retries now back off, and the tests pass.";
    if (await stream(t)) say(t);
  },
  async refused() {
    const text = "The checker refused the snippet, so it did not run:\nrun.tl:2:7: `n` is `integer`, and `..` joins strings (concat_type): write tostring(n)\nrun.tl:4:1: `x` is not declared (unknown_variable)";
    if (!(await tool("run", { code: 'local n = #Host.find(".")\nprint("files: " .. n)\n\nx = 1' }, text, true))) return;
    say("The checker refused it; I will fix the types.");
  },
  async diff() {
    const t = "Here is the change:\n\n```diff\n--- a/src/http.tl\n+++ b/src/http.tl\n@@ -3,2 +3,2 @@\n-local RETRIES <const> = 3\n+local RETRIES <const> = 5\n```\n\nAnd the config:\n\n```json\n{\"retries\": 5, \"backoff\": true, \"base\": null}\n```\n\n```sh\n$ cosmic test src/http_test.tl  # run the tests\n```";
    if (await stream(t)) say(t);
  },
  async error() { await sleep(300); emit({ type: "error", error: "a tool call was not valid JSON" }); throw new Error("429 rate limited: try again in 20 s"); },
  async long() {
    if (!(await tool("run", { code: "for i = 1, 5000 do print(i) end" }, "[Output cut: its start and end are shown; the whole is kept in sessions.db.]\n" + Array.from({ length: 5000 }, (_, i) => String(i + 1)).join("\n")))) return;
    say("The output was long (5000 lines).");
  },
  async slow() { const t = "This is a slow answer. ".repeat(40); if (await stream(t, 150)) say(t); },
  // Out of credit with a call still unanswered: OpenRouter's 402, as cosmic.agent.openrouter explains it.
  async funds() {
    emit({ type: "message", message: { role: "assistant", content: [{ type: "tool_use", id: "call_credit", name: "run", input: { code: "print(1)" } }] } });
    await sleep(200);
    throw new Error("OpenRouter has no credit for this request (HTTP 402): add credit at https://openrouter.ai/credits or pick a cheaper --model. 402: This request would exceed your available credits.");
  },
  async fail() { await sleep(200); throw new Error("the model is not available"); },
  async big() { emit({ type: "large", of: "message", bytes: 2400000 }); say("A large event was cut."); },
  async blocked() { emit({ type: "blocked", name: "bash", reason: "the sandbox refuses network access" }); say("I could not run it."); },
  async echo(text) { const t = `You said: ${text}` + (pictures ? ` (${pictures} ${pictures === 1 ? "picture" : "pictures"})` : ""); if (await stream(t)) say(t); },
};

async function run(text) {
  const mine = (turn = { aborted: false });
  request(1);
  const key = Object.keys(SCRIPTS).find((k) => text.toLowerCase().includes(k)) || "echo";
  try { await SCRIPTS[key](text); request(1); }
  catch (err) { if (turn === mine) { emit({ type: "end", ok: false, error: err.message }); turn = null; } return; }
  if (turn !== mine) return;
  emit(mine.aborted ? { type: "end", ok: false, error: "aborted" } : { type: "end", ok: true });
  turn = null;
  // As the real rpc's namer on Haiku does: a session with no name is named after its first turn that ends well.
  if (!mine.aborted && !named) {
    named = true;
    const name = text.replace(/^\[[^\]]*\]\s*/, "").replace(/\s*\n\[[^\]]*\]\s*$/, "").split(/\s+/).slice(0, 4).join(" ").toLowerCase();
    if (name) { keep({ id: sessionId, name }); emit({ type: "name", id: sessionId, name }); }
  }
  const next = waiting.shift();
  if (next !== undefined) { emit({ type: "message", message: { role: "user", content: next } }); run(next); }
}
const waiting = [];
let named = false;

// A new session (serve's --new), or --session <id>, names an id of its own; the meta session (no flag) is #7.
const argAfter = (name) => { const i = process.argv.indexOf(name); return i < 0 ? null : process.argv[i + 1]; };
const fresh = process.argv.includes("--new");
const sessionId = +(argAfter("--session") || (fresh ? 100 + (process.pid % 900) : 7));
if (fresh) keep({ id: sessionId, first: "" });
// As the real rpc shows a message with pictures: each image block keeps its type and media, its bytes give way to their sha.
let pictures = 0;
const userContent = (c) => (c.images || []).length === 0 ? c.text : [
  ...c.images.map((i) => ({ type: "image", source: { type: "base64", media_type: i.media_type, sha: createHash("sha256").update(Buffer.from(i.data, "base64")).digest("hex") } })),
  ...(c.text ? [{ type: "text", text: c.text }] : []),
];

emit({ type: "session", id: sessionId, model, unfinished: process.env.FAKE_UNFINISHED === "1" });
let firstKept = false;
readline.createInterface({ input: process.stdin }).on("line", (line) => {
  let c;
  try { c = JSON.parse(line); } catch { emit({ type: "error", error: "not JSON: " + line }); return; }
  if (c.type === "prompt" || c.type === "follow_up") {
    // As the real rpc does, a prompt that comes during a turn waits for it to end.
    if (fresh && !firstKept) { firstKept = true; keep({ id: sessionId, first: c.text }); }
    if (turn) { waiting.push(c.text); return; }
    emit({ type: "message", message: { role: "user", content: userContent(c) } });
    pictures = (c.images || []).length;
    run(c.text);
  } else if (c.type === "steer") emit({ type: "message", message: { role: "user", content: userContent(c) } });
  else if (c.type === "abort") { if (turn) turn.aborted = true; }
  else if (c.type === "model") { model = c.text; emit({ type: "model", model }); }
  else if (c.type === "effort") { emit({ type: "effort", effort: c.text }); }
  else if (c.type === "clear") { if (turn) emit({ type: "error", error: "clear: a turn is on" }); else emit({ type: "cleared", id: sessionId, into: 900 + (process.pid % 90) }); }
  // As the real rpc does, a resumed turn tells no message of its own: it goes on from where it stopped.
  else if (c.type === "resume") { if (!turn) run("resume"); }
  else emit({ type: "error", error: "unknown command " + c.type });
});
