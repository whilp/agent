"use strict";
const $ = (id) => document.getElementById(id);
const log = $("log"), past = $("past"), list = $("list"), form = $("form"), box = $("text");
const send = $("send"), abort = $("abort"), settings = $("settings");
let busy = false, cost = 0, tokens = 0, model = "", resume = null, live = null;
const tools = new Map();
const LIMIT = 4000;

function setBusy(on) {
  busy = on;
  abort.hidden = !on;
  send.textContent = on ? "Steer" : "Send";
  $("status").textContent = on ? "working..." : "";
}

// The server's HTML of a message (cosmic.markdown made it, with raw HTML in the text as text) as nodes.
// A parsed document runs no script.
function nodes(html) {
  const doc = new DOMParser().parseFromString(html, "text/html");
  const f = document.createDocumentFragment();
  f.append(...doc.body.childNodes);
  return f;
}

function add(cls, text, into = log, html = "") {
  const el = document.createElement("div");
  el.className = "msg " + cls + (html ? " md" : "");
  if (html) el.append(nodes(html));
  else el.textContent = text;
  const stick = into.scrollTop + into.clientHeight >= into.scrollHeight - 40;
  into.appendChild(el);
  if (stick) into.scrollTop = into.scrollHeight;
  return el;
}

function toolBox(name, input, into) {
  const d = document.createElement("details");
  d.className = "tool";
  const s = document.createElement("summary");
  s.textContent = name;
  const pre = document.createElement("pre");
  pre.textContent = input && typeof input.code === "string" ? input.code : JSON.stringify(input, null, 2);
  d.append(s, pre);
  into.appendChild(d);
  into.scrollTop = into.scrollHeight;
  return d;
}

function textOf(content) {
  if (typeof content === "string") return content;
  if (!Array.isArray(content)) return "";
  return content.filter((b) => b && b.type === "text").map((b) => b.text).join("\n");
}

function output(d, r) {
  if (r.is_error) d.classList.add("bad");
  const out = textOf(r.content);
  if (!out) return;
  const pre = document.createElement("pre");
  pre.textContent = out.length > LIMIT ? out.slice(0, LIMIT) + "\n... " + (out.length - LIMIT) + " more bytes" : out;
  d.appendChild(pre);
}

// Draws one message into `into`; `boxes` maps a tool_use id to its box, so a result finds its call.
// `html` is the server's HTML of an assistant's words, where it sent it.
function draw(m, into, boxes, html) {
  const blocks = Array.isArray(m.content) ? m.content : [];
  if (m.role === "assistant") {
    const t = textOf(m.content);
    if (t || html) add("assistant", t, into, typeof html === "string" ? html : "");
    for (const b of blocks) if (b && b.type === "tool_use") boxes.set(b.id, toolBox(b.name, b.input, into));
    return "assistant";
  }
  const results = blocks.filter((b) => b && b.type === "tool_result");
  if (results.length > 0) {
    for (const r of results) {
      const d = boxes.get(r.tool_use_id);
      boxes.delete(r.tool_use_id);
      if (d) output(d, r);
    }
    return "results";
  }
  add("user", textOf(m.content), into);
  return "user";
}

function dropResume() {
  if (resume) resume.remove();
  resume = null;
}

function offerResume() {
  dropResume();
  resume = add("note", "This session's last turn did not finish.");
  const b = document.createElement("button");
  b.type = "button";
  b.textContent = "Finish it";
  b.addEventListener("click", async () => { if (await command({ type: "resume" })) { dropResume(); setBusy(true); } });
  resume.appendChild(b);
}

function onEvent(e) {
  switch (e.type) {
    case "session":
      $("session").textContent = "session " + e.id;
      if (e.model) { model = e.model; $("meta").textContent = model; }
      if (e.unfinished) offerResume();
      break;
    case "delta": {
      // The words as they arrive, as text: the message that holds them replaces them.
      if (typeof e.text !== "string") break;
      if (!live) live = add("assistant live", "");
      const stick = log.scrollTop + log.clientHeight >= log.scrollHeight - 40;
      live.textContent += e.text;
      if (stick) log.scrollTop = log.scrollHeight;
      break;
    }
    case "message":
      if (e.message && e.message.role === "assistant" && live) { live.remove(); live = null; }
      if (draw(e.message, log, tools, e.html) === "user") { dropResume(); setBusy(true); }
      break;
    case "model": model = e.model; $("meta").textContent = model; add("note", "the next turn uses " + e.model); break;
    case "blocked": add("note", "blocked: " + e.name + ": " + e.reason); break;
    case "request": {
      const r = e.request || {};
      cost += r.cost || 0;
      tokens += (r.input_tokens || 0) + (r.output_tokens || 0);
      if (r.model) model = r.model;
      $("meta").textContent = [model, tokens + " tokens", "$" + cost.toFixed(4)].filter(Boolean).join(" · ");
      break;
    }
    case "end":
      live = null;
      setBusy(false);
      dropResume();
      if (!e.ok) add("bad", e.error || "the turn failed");
      break;
    case "error": add("bad", e.error); break;
    case "large": add("note", "(an event of " + e.bytes + " bytes was not sent)"); break;
    case "exit": setBusy(false); add("bad", "the session ended: " + e.why); send.disabled = true; break;
  }
}

const events = new EventSource("/events");
events.addEventListener("agent", (ev) => {
  try { onEvent(JSON.parse(ev.data)); } catch (err) { add("bad", String(err)); }
});
events.addEventListener("reset", () => location.reload());
events.addEventListener("open", () => { if (!busy) $("status").textContent = ""; });
events.addEventListener("error", () => { $("status").textContent = "not connected"; });

async function command(body) {
  const res = await fetch("/command", {
    method: "POST",
    headers: { "content-type": "application/json", "x-agent-ui": "1" },
    body: JSON.stringify(body),
  });
  if (!res.ok) add("bad", (await res.text()).trim());
  return res.ok;
}

async function getJson(path) {
  const res = await fetch(path);
  if (!res.ok) throw new Error((await res.text()).trim());
  return res.json();
}

function showLive() {
  past.hidden = true;
  log.hidden = false;
  form.hidden = false;
}

async function showPast(s) {
  list.hidden = true;
  let got;
  try { got = await getJson("/sessions/" + s.id); } catch (err) { add("bad", String(err.message || err)); return; }
  past.replaceChildren();
  const top = add("note", "session " + got.id + (got.model ? " (" + got.model + ")" : "") + ", read only", past);
  const back = document.createElement("button");
  back.type = "button";
  back.id = "live";
  back.textContent = "Back to this session";
  back.addEventListener("click", showLive);
  top.appendChild(back);
  const boxes = new Map();
  const html = Array.isArray(got.html) ? got.html : [];
  (Array.isArray(got.messages) ? got.messages : []).forEach((m, i) => draw(m, past, boxes, html[i]));
  log.hidden = true;
  form.hidden = true;
  past.hidden = false;
}

$("sessions").addEventListener("click", async () => {
  if (!list.hidden) { list.hidden = true; return; }
  let all;
  try { all = await getJson("/sessions"); } catch (err) { add("bad", String(err.message || err)); return; }
  if (!Array.isArray(all)) all = [];
  list.replaceChildren();
  if (all.length === 0) add("note", "no sessions kept in this directory yet", list);
  for (const s of all) {
    const b = document.createElement("button");
    b.type = "button";
    const when = document.createElement("small");
    when.textContent = "#" + s.id + " " + (s.started || "");
    b.append(when, document.createTextNode(s.first || "(no prompt)"));
    b.addEventListener("click", () => showPast(s));
    list.appendChild(b);
  }
  list.hidden = false;
});

form.addEventListener("submit", async (ev) => {
  ev.preventDefault();
  const text = box.value;
  if (!text.trim()) return;
  if (await command({ type: busy ? "steer" : "prompt", text })) box.value = "";
});
box.addEventListener("keydown", (ev) => {
  if (ev.key === "Enter" && !ev.shiftKey && !ev.isComposing) { ev.preventDefault(); form.requestSubmit(); }
});
abort.addEventListener("click", () => command({ type: "abort" }));

// Settings: each is shown as set or not, never with its value; a new value replaces it.
async function showSettings(note) {
  let got;
  try { got = await getJson("/settings"); } catch (err) { add("bad", String(err.message || err)); return; }
  settings.replaceChildren();
  if (note) add("note", note, settings);
  else if (got.started === false) add("note", "The session starts once the API key is set.", settings);
  else add("note", "A new value is used by the next session.", settings);
  modelForm();
  for (const one of Array.isArray(got.settings) ? got.settings : []) {
    const f = document.createElement("form");
    const label = document.createElement("label");
    label.textContent = one.name + (one.set ? " (set)" : " (not set)");
    const about = document.createElement("small");
    about.textContent = one.about || "";
    const input = document.createElement("input");
    input.type = "password";
    input.autocomplete = "off";
    input.placeholder = one.set ? "a new value" : "the value";
    const save = document.createElement("button");
    save.type = "submit";
    save.textContent = "Save";
    f.append(label, about, input, save);
    if (one.set) {
      const forget = document.createElement("button");
      forget.type = "button";
      forget.textContent = "Forget";
      forget.addEventListener("click", () => setting(one.name, null));
      f.appendChild(forget);
    }
    f.addEventListener("submit", (ev) => {
      ev.preventDefault();
      if (input.value.trim()) setting(one.name, input.value.trim());
    });
    settings.appendChild(f);
  }
  settings.hidden = false;
  return got;
}

// The model of the next turn: opus, sonnet, haiku, or an OpenRouter model (the list loads when it can).
function modelForm() {
  const f = document.createElement("form");
  const label = document.createElement("label");
  label.textContent = "Model" + (model ? " (" + model + ")" : "");
  const about = document.createElement("small");
  about.textContent = "opus, sonnet, haiku, or an OpenRouter model such as openai/gpt-5. It needs the OPENROUTER_API_KEY setting. Used from the next turn.";
  const input = document.createElement("input");
  input.setAttribute("list", "models");
  input.autocomplete = "off";
  input.placeholder = "sonnet";
  const options = document.createElement("datalist");
  options.id = "models";
  for (const m of ["opus", "sonnet", "haiku"]) options.appendChild(new Option(m));
  const save = document.createElement("button");
  save.type = "submit";
  save.textContent = "Use";
  f.append(label, about, input, options, save);
  f.addEventListener("submit", async (ev) => {
    ev.preventDefault();
    if (busy) { add("bad", "wait for the turn to end", settings); return; }
    if (input.value.trim() && await command({ type: "model", text: input.value.trim() })) input.value = "";
  });
  settings.appendChild(f);
  getJson("/models").then((got) => {
    for (const m of got.models || []) {
      const price = m.prompt == null ? "" : " $" + m.prompt.toFixed(2) + "/$" + (m.completion || 0).toFixed(2) + " per M";
      const o = new Option(m.id, m.id);
      o.label = m.id + " " + (m.name || "") + price;
      options.appendChild(o);
    }
  }).catch(() => {});
}

async function setting(name, value) {
  const res = await fetch("/settings", {
    method: "POST",
    headers: { "content-type": "application/json", "x-agent-ui": "1" },
    body: JSON.stringify({ name, value }),
  });
  if (!res.ok) { add("bad", (await res.text()).trim(), settings); return; }
  await showSettings(value === null ? name + " is forgotten." : name + " is saved.");
}

$("config").addEventListener("click", () => {
  if (!settings.hidden) { settings.hidden = true; return; }
  showSettings();
});

getJson("/settings").then((got) => {
  if (got && got.started === false) showSettings();
}).catch(() => {});

// Where the page's files are read from a directory (serve --assets), an edit to one reloads the page.
(async function watch() {
  let seen = null;
  for (;;) {
    try {
      const res = await fetch("/version", { cache: "no-store" });
      const now = res.ok ? (await res.text()).trim() : "";
      if (now === "") return;
      if (seen !== null && now !== seen) { location.reload(); return; }
      seen = now;
    } catch (err) { /* the server is restarting: try again */ }
    await new Promise((done) => setTimeout(done, 700));
  }
})();

if ("serviceWorker" in navigator) navigator.serviceWorker.register("/sw.js").catch(() => {});
