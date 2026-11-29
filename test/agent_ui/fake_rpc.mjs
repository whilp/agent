// A fake `cosmic agent rpc` child for playtesting the page with no model: it reads commands
// (one JSON object a line) on stdin and writes scripted events on stdout, as the real child does.
// A prompt's words pick the turn: markdown | tools | error | long | slow | drop | fail | big | (else: an echo).
// FAKE_SPEED=4 runs the scripts four times as fast; FAKE_UNFINISHED=1 starts with an unfinished turn.
import readline from "node:readline";

const speed = +(process.env.FAKE_SPEED || 1);
const sleep = (ms) => new Promise((r) => setTimeout(r, ms / speed));
const emit = (ev) => process.stdout.write(JSON.stringify(ev) + "\n");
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
const request = (n) => emit({ type: "request", request: { model, input_tokens: 800 * n, output_tokens: 120 * n, cost: 0.0031 * n } });
async function tool(name, input, result, isError = false, ms = 700) {
  const id = "toolu_" + ++toolN;
  emit({ type: "message", message: { role: "assistant", content: [{ type: "tool_use", id, name, input }] } });
  await sleep(ms);
  if (turn.aborted) return false;
  emit({ type: "message", message: { role: "user", content: [{ type: "tool_result", tool_use_id: id, is_error: isError, content: [{ type: "text", text: result }] }] } });
  return true;
}

const MD = "## Plan\n\nI will **read** the file, then change `main.tl`:\n\n- parse the flags\n- run the command\n- print a summary\n\n| step | time |\n|---|---|\n| parse | 1 ms |\n| run | 40 ms |\n\n```lua\nlocal function main(args)\n  return run(parse(args))\nend\n```\n\n> A quote, and <b>raw html</b> that stays text.\n\nThat is all.";
const SCRIPTS = {
  async markdown() { if (await stream(MD)) say(MD); },
  async tools() {
    const a = "Let me look at the tree first.";
    if (!(await stream(a))) return;
    say(a);
    if (!(await tool("bash", { code: "ls -la\ngit status --short" }, "total 8\n-rw-r--r-- 1 u u 120 main.tl\n M main.tl"))) return;
    if (!(await tool("read", { path: "nope.txt", lines: [1, 40] }, "nope.txt: No such file or directory", true))) return;
    const b = "The file does not exist, so I made **no change**.";
    if (await stream(b)) say(b);
  },
  async error() { await sleep(300); emit({ type: "error", error: "a tool call was not valid JSON" }); throw new Error("429 rate limited: try again in 20 s"); },
  async long() {
    if (!(await tool("bash", { code: "seq 1 5000" }, Array.from({ length: 5000 }, (_, i) => String(i + 1)).join("\n")))) return;
    say("The output was long (5000 lines).");
  },
  async slow() { const t = "This is a slow answer. ".repeat(40); if (await stream(t, 150)) say(t); },
  async fail() { await sleep(200); throw new Error("the model is not available"); },
  async big() { emit({ type: "large", of: "message", bytes: 2400000 }); say("A large event was cut."); },
  async blocked() { emit({ type: "blocked", name: "bash", reason: "the sandbox refuses network access" }); say("I could not run it."); },
  async echo(text) { const t = `You said: ${text}`; if (await stream(t)) say(t); },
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
}

emit({ type: "session", id: 7, model, unfinished: process.env.FAKE_UNFINISHED === "1" });
readline.createInterface({ input: process.stdin }).on("line", (line) => {
  let c;
  try { c = JSON.parse(line); } catch { emit({ type: "error", error: "not JSON: " + line }); return; }
  if (c.type === "prompt" || c.type === "follow_up") {
    if (turn) { emit({ type: "error", error: "a turn is in progress" }); return; }
    emit({ type: "message", message: { role: "user", content: c.text } });
    run(c.text);
  } else if (c.type === "steer") emit({ type: "message", message: { role: "user", content: c.text } });
  else if (c.type === "abort") { if (turn) turn.aborted = true; }
  else if (c.type === "model") { model = c.text; emit({ type: "model", model }); }
  else if (c.type === "resume") { emit({ type: "message", message: { role: "user", content: "(resume)" } }); run("resume"); }
  else emit({ type: "error", error: "unknown command " + c.type });
});
