--- The real page of `cosmic agent serve` over a fake rpc child (test/agent_ui/fake_rpc.mjs), to
--- playtest the page with no model and no key:
---   bin/cosmic test/agent_ui/serve.tl [port]
--- It prints the login URL. The page's files are read from cmd/cosmic/static/agent, so an edit
--- to one reloads an open page.

local Env = require("cosmic.env")
local Fs = require("cosmic.fs")
local Json = require("cosmic.json")
local Proc = require("cosmic.proc")
local Serve = require("build.agent_serve")
local type Sessions = require("cosmic.agent.sessions")

local port = math.tointeger(tonumber(arg[1] or "8099")) or 8099
local set: mut {string: boolean} = { ANTHROPIC_API_KEY = true }
-- FAKE_BROKEN=1: the library fails, to see how the page tells it.
local broken = Env.get("FAKE_BROKEN") == "1"

local function text(t: string): Json.Value return { { type = "text", text = t } } end

local library: Serve.Library = {
  list = function(): {Sessions.Summary}?, string
    if broken then return nil, "the sessions store is locked" end
    return {
      { id = 6, started = "2026-11-28 20:10:00", model = "claude-opus-4-5", messages = 4, first = "Fix the flaky retry test in the http client", cost = 0.41, context = 9000 },
      { id = 5, started = "2026-11-28 18:02:00", model = "claude-sonnet-4-5", messages = 2, first = "Explain how the overlay reload works", cost = 0.08, context = 3000 },
      { id = 4, started = "2026-11-27 09:30:00", model = "claude-haiku-4-5", messages = 0, first = "", cost = 0, context = 0 },
    }, ""
  end,
  load = function(id: integer): Sessions.Loaded?, string
    if id < 4 or id > 6 then return nil, "no session " .. tostring(id) end
    return { model = "claude-opus-4-5", restarts = 0, ended = true, messages = {
      { role = "user", content = "Question of session " .. tostring(id) },
      { role = "assistant", content = { { type = "text", text = "Here is **session " .. tostring(id) .. "**:\n\n```\nold output\n```" },
        { type = "tool_use", id = "p" .. tostring(id), name = "bash", input = { code = "echo old" } } } },
      { role = "user", content = { { type = "tool_result", tool_use_id = "p" .. tostring(id), content = text("old") } } },
      { role = "assistant", content = text("Done.") },
    } }, ""
  end,
  settings = function(): {string: boolean}?, string
    if broken then return nil, "the settings file is unreadable" end
    return set, ""
  end,
  set = function(name: string, value?: string): boolean, string
    if broken then return false, "the settings file is read only" end
    set[name] = value ~= nil
    return true, ""
  end,
  models = function(): {Json.Value}?, string
    if broken then return nil, "OpenRouter: HTTP 503" end
    return { { id = "openai/gpt-5", name = "GPT-5", prompt = 1.25, completion = 10 },
      { id = "google/gemini-2.5-pro", name = "Gemini 2.5 Pro", prompt = 1.25, completion = 10 },
      { id = "deepseek/deepseek-r1", name = "DeepSeek R1", prompt = 0.4, completion = 1.75 } }, ""
  end,
}

Proc.exit(Serve.main{
  command = { "/usr/bin/env", "node", "test/agent_ui/fake_rpc.mjs" },
  child = { "/usr/bin/env", "node", "test/agent_ui/fake_rpc.mjs", "--new" },
  port = port,
  say = function(line: string) local _, _ = Fs.put(Fs.stderr, line .. "\n") end,
  library = library,
  ready = function(): boolean return true end,
  sid = "playtest-sid-0123456789abcdef",
  assets = "cmd/cosmic/static/agent",
})
