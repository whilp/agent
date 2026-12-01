--- The real page of `cosmic agent serve` over a fake rpc child (test/agent_ui/fake_rpc.mjs), to
--- playtest the page with no model and no key:
---   bin/cosmic test/agent_ui/serve.tl [port]
--- It prints the login URL. The page's files are read from cmd/cosmic/static/agent, so an edit
--- to one reloads an open page.

local Env = require("cosmic.env")
local Fs = require("cosmic.fs")
local Json = require("cosmic.json")
local Proc = require("cosmic.proc")
local Serve = require("cmd.cosmic.agent.web.serve")
local Events = require("cmd.cosmic.agent.web.events")
local type Sessions = require("cosmic.agent.sessions")

local port = math.tointeger(tonumber(arg[1] or "8099")) or 8099
local set: mut {string: boolean} = { ANTHROPIC_API_KEY = true }
local values: mut {string: string} = {}
-- FAKE_BROKEN=1: the library fails, to see how the page tells it.
local broken = Env.get("FAKE_BROKEN") == "1"

local function text(t: string): Json.Value return { { type = "text", text = t } } end

-- FAKE_SESSIONS=<file>: the children and names the fake rpc kept (fake_rpc.mjs), so a server that starts again
-- knows them, as the real library does. Each line is a JSON object; a later line's fields win.
local kept_at = Env.get("FAKE_SESSIONS")
local function kept_sessions(): mut {Sessions.Summary}
  local out: mut {Sessions.Summary} = {}
  if kept_at == nil then return out end
  local body, _ = Fs.read(kept_at)
  if body == nil then return out end
  local ids: mut {integer} = {}
  local parents: mut {integer: integer} = {}
  local firsts: mut {integer: string} = {}
  local names: mut {integer: string} = {}
  for line in body:gmatch("[^\n]+") do
    local row, _ = Json.decode_object(line)
    local id = if row ~= nil then Json.integer_of(row["id"]) else nil end
    if row ~= nil and id ~= nil then
      if firsts[id] == nil then
        ids[#ids + 1] = id
        firsts[id] = ""
      end
      local parent, first, name = Json.integer_of(row["parent"]), Json.string_of(row["first"]), Json.string_of(row["name"])
      if parent ~= nil then parents[id] = parent end
      if first ~= nil and first ~= "" then firsts[id] = first end
      if name ~= nil then names[id] = name end
    end
  end
  table.sort(ids, function(a: integer, b: integer): boolean return a > b end)
  for _, id in ipairs(ids) do
    local name = names[id]
    out[#out + 1] = { id = id, started = "2026-11-29 00:00:00", model = "claude-sonnet-4-5", messages = 0,
      first = firsts[id] or "", cost = 0, context = 0, parent = parents[id],
      name = if name ~= nil and name ~= "" then name else nil end }
  end
  return out
end

local forks = 0
-- The projects made by /project, in memory: ids from 3.
local made_projects: mut {string} = {}
-- Proposals: the fake root's propose events name ids only, so each is "start a session that says hello", its status kept here.
local decided: mut {integer: string} = {}
local noted: mut {integer: string} = {}

-- What the program keeps for itself (the pins), in memory.
local held_values: mut {string: string} = {}

local library: Serve.Library = {
  held = function(name: string): string? return held_values[name] end,
  hold = function(name: string, value?: string): boolean, string
    if value == nil then held_values[name] = nil else held_values[name] = value end
    return true, ""
  end,
  list = function(): {Sessions.Summary}?, string
    if broken then return nil, "the sessions store is locked" end
    local out: mut {Sessions.Summary} = kept_sessions()
    -- 6, 5 and 2 are archived, so each opens as a kept page; 4 and 3 are siblings, asleep, which wake as they open.
    local fixed: {Sessions.Summary} = {
      { id = 6, started = "2026-11-28 20:10:00", model = "claude-opus-4-5", messages = 4, first = "Fix the flaky retry test in the http client", cost = 0.41, context = 9000, archived = true },
      { id = 5, started = "2026-11-28 18:02:00", model = "claude-sonnet-4-5", messages = 2, first = "Explain how the overlay reload works", cost = 0.08, context = 3000, archived = true },
      { id = 4, started = "2026-11-27 09:30:00", model = "claude-haiku-4-5", messages = 0, first = "", cost = 0, context = 0 },
      { id = 3, started = "2026-11-27 08:00:00", model = "claude-haiku-4-5", messages = 0, first = "Draft the release notes", cost = 0, context = 0 },
      -- The phone test's kept session: archived, and never continued, so it is always a kept page.
      { id = 2, started = "2026-11-26 08:00:00", model = "claude-opus-4-5", messages = 4, first = "Sketch the cache eviction", cost = 0.2, context = 5000, archived = true },
      -- Project 2, "web": its meta session 8 and a session 9, both asleep; /project web goes there.
      { id = 9, started = "2026-11-28 21:00:00", model = "claude-haiku-4-5", messages = 4, first = "Restyle the login form", cost = 0.05, context = 2000, project = 2 },
      { id = 8, started = "2026-11-28 20:58:00", model = "claude-haiku-4-5", messages = 4, first = "Manage the web project", cost = 0.01, context = 1000, project = 2, meta = true },
    }
    -- A fixed session the fake kept a prompt of is listed once, in its own project.
    local fixed_by: mut {integer: Sessions.Summary} = {}
    for _, one in ipairs(fixed) do
      fixed_by[one.id] = one
    end
    local all: mut {Sessions.Summary} = {}
    for _, k in ipairs(out) do
      local one = fixed_by[k.id]
      if one ~= nil then
        fixed_by[k.id] = nil
        all[#all + 1] = { id = k.id, started = k.started, model = k.model, messages = k.messages, first = k.first, cost = k.cost,
          context = k.context, parent = k.parent, name = k.name, project = one.project, meta = one.meta }
      else
        all[#all + 1] = k
      end
    end
    for _, one in ipairs(fixed) do
      if fixed_by[one.id] ~= nil then all[#all + 1] = one end
    end
    -- Each session's ref, as sessions.db gives it: its project's key and its number there, in the order of their ids;
    -- the first project's numbers are the ids, so a check can name session 4 as home/4.
    local keys: mut {integer: string} = { [1] = "home", [2] = "web" }
    for i, name in ipairs(made_projects) do
      keys[2 + i] = name:lower()
    end
    local order: mut {integer} = {}
    local by_id: mut {integer: Sessions.Summary} = {}
    for _, one in ipairs(all) do
      order[#order + 1] = one.id
      by_id[one.id] = one
    end
    table.sort(order)
    local counted: mut {integer: integer} = {}
    local refs: mut {integer: string} = {}
    for _, id in ipairs(order) do
      local p = by_id[id]!.project or 1
      local n = if p == 1 then id else (counted[p] or 0) + 1 end
      counted[p] = n
      refs[id] = (keys[p] or "p" .. tostring(p)) .. "/" .. tostring(n)
    end
    local named: mut {Sessions.Summary} = {}
    for _, k in ipairs(all) do
      named[#named + 1] = { id = k.id, started = k.started, model = k.model, messages = k.messages, first = k.first, cost = k.cost,
        context = k.context, parent = k.parent, archived = k.archived, name = k.name, project = k.project, meta = k.meta,
        last = k.last, ref = refs[k.id] }
    end
    return named, ""
  end,
  projects = function(): {Sessions.Project}?, string
    if broken then return nil, "the sessions store is locked" end
    local out: mut {Sessions.Project} = { { id = 1, name = "home", key = "home", started = 0, archived = false, sessions = 3 },
      { id = 2, name = "web", key = "web", started = 0, archived = false, sessions = 2 } }
    for i, name in ipairs(made_projects) do
      out[#out + 1] = { id = 2 + i, name = name, key = name:lower(), started = 0, archived = false, sessions = 0 }
    end
    return out, ""
  end,
  new_project = function(name: string): integer?, string
    if broken then return nil, "the sessions store is locked" end
    made_projects[#made_projects + 1] = name
    return 2 + #made_projects, ""
  end,
  rename = function(id: integer, name: string): boolean, string
    if kept_at == nil then return false, "set FAKE_SESSIONS to keep names" end
    local ok, why = Fs.append(kept_at, assert(Json.encode({ id = id, name = name })) .. "\n")
    if ok == nil then return false, tostring(why) end
    return true, ""
  end,
  fork = function(id: integer, keep: integer, _model: string, parent: integer): integer?, string
    if kept_at == nil then return nil, "set FAKE_SESSIONS to fork" end
    forks = forks + 1
    local made = 300 + forks
    local ok, why = Fs.append(kept_at, assert(Json.encode({ id = made, parent = parent,
      first = "fork of #" .. tostring(id) .. " after " .. tostring(keep) .. " messages" })) .. "\n")
    if ok == nil then return nil, tostring(why) end
    return made, ""
  end,
  load = function(id: integer): Sessions.Loaded?, string
    if id <= 0 then return nil, "no session " .. tostring(id) end
    if id == 7 or id >= 100 then
      -- A live session's store: as many prompts as a playtest sends, each answered.
      -- FAKE_MANY=<n>: n prompts, each answer with a run whose output is long (older.mjs: a long log comes a page at a time).
      local many: mut {Json.Value} = {}
      local count = math.tointeger(tonumber(Env.get("FAKE_MANY") or ""))
      for i = 1, count or 40 do
        many[#many + 1] = { role = "user", content = "prompt " .. tostring(i) }
        if count ~= nil then
          local call = "r" .. tostring(i)
          many[#many + 1] = { role = "assistant", content = { { type = "tool_use", id = call, name = "run", input = { code = "print(" .. tostring(i) .. ")" } } } }
          many[#many + 1] = { role = "user", content = { { type = "tool_result", tool_use_id = call, content = text(("output " .. tostring(i) .. "\n"):rep(60)) } } }
        end
        many[#many + 1] = { role = "assistant", content = text("answer " .. tostring(i)) }
      end
      return { model = "claude-sonnet-4-5", restarts = 0, ended = true, messages = many }, ""
    end
    if (id < 4 and id ~= 2) or (id > 6 and id ~= 8 and id ~= 9) then
      return nil, "no session " .. tostring(id)
    end
    return { model = "claude-opus-4-5", restarts = 0, ended = true, messages = {
      { role = "user", content = "Question of session " .. tostring(id) },
      { role = "assistant", content = { { type = "text", text = "Here is **session " .. tostring(id) .. "**:\n\n```\nold output\n```" },
        { type = "tool_use", id = "p" .. tostring(id), name = "bash", input = { code = "echo old" } } } },
      { role = "user", content = { { type = "tool_result", tool_use_id = "p" .. tostring(id), content = text("old") } } },
      { role = "assistant", content = text("Done.") },
    } }, ""
  end,
  proposal = function(id: integer): Sessions.Proposal?, string
    if id <= 0 then return nil, "no proposal " .. tostring(id) end
    return { id = id, session = 7, kind = "new", task = "say hello", config = "{}", reason = "to try the OK line",
      status = decided[id] or "pending", at = 0, note = noted[id] or "" }, ""
  end,
  resolve = function(id: integer, status: string, note: string): boolean, string
    if decided[id] ~= nil then
      return false, "proposal " .. tostring(id) .. " is " .. decided[id]!
    end
    decided[id], noted[id] = status, note
    return true, ""
  end,
  settings = function(): {string: boolean}?, string
    if broken then return nil, "the settings file is unreadable" end
    return set, ""
  end,
  set = function(name: string, value?: string): boolean, string
    if broken then return false, "the settings file is read only" end
    set[name] = value ~= nil
    if value == nil then values[name] = nil else values[name] = value end
    return true, ""
  end,
  value = function(name: string): string? return values[name] end,
  models = function(): {Json.Value}?, string
    if broken then return nil, "OpenRouter: HTTP 503" end
    return { { id = "openai/gpt-5", name = "GPT-5", prompt = 1.25, completion = 10 },
      { id = "google/gemini-2.5-pro", name = "Gemini 2.5 Pro", prompt = 1.25, completion = 10 },
      { id = "deepseek/deepseek-r1", name = "DeepSeek R1", prompt = 0.4, completion = 1.75 } }, ""
  end,
}

-- FAKE_EVENTS=<path>: the page's events are kept in that file (else in memory), as /events/view shows them.
local events_path = Env.get("FAKE_EVENTS")
local events = assert(Events.open(if events_path ~= nil and events_path ~= "" then events_path else nil end))

Proc.exit(Serve.main{
  events = events,
  -- A small first part of a fresh page's history, so the page here gets its end first and the rest above, in parts.
  tail = 4 * 1024,
  command = { "/usr/bin/env", "node", "test/agent_ui/fake_rpc.mjs" },
  child = { "/usr/bin/env", "node", "test/agent_ui/fake_rpc.mjs", "--new" },
  port = port,
  say = function(line: string) local _, _ = Fs.put(Fs.stderr, line .. "\n") end,
  library = library,
  ready = function(): boolean return true end,
  sid = "playtest-sid-0123456789abcdef",
  assets = "cmd/cosmic/static/agent",
})
