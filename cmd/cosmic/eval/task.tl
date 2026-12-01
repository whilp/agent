--- One task of `cosmic eval`: a directory holding `task.json`, and what it names beside it. The task's name is its
--- directory's. `task.json` is an object:
---
--- - `prompt` (required): what the session is asked.
--- - `follow_up`: a second prompt, sent in the same session once the first turn ended.
--- - `check` (required): a `sh -c` command run in the run's tree once the session ended. The run passes where it
---   exits 0 and, where the task has a `truth`, prints what the truth printed (each trimmed of white space at its
---   ends).
--- - `truth`: a `sh -c` command run in an untouched copy of the tree: what a right answer leaves.
--- - `setup`: a `sh -c` command run in each copy of the tree before the truth and the session.
--- - `fixture`: the tree the task starts from, a directory relative to the task's (default `fixture`, where it is
---   there; else an empty tree).
--- - `tree`: `"round"` to start from the round's `--fixture` (such as a checkout of cosmic) in place of a fixture.
--- - `env`: more variables of the commands, each a path relative to the task's directory, made absolute
---   (`{"SHARED": "../../testdata/files/truth"}`).
--- - `servers`: MCP servers the session is given (`--mcp`), each `{name, about?, source, data}`: a program run as
---   `cosmic --standalone <source> <data>` from a directory of the run's own, outside the tree, so the session
---   reaches the data through the server alone. The truth's `DATA` is the first one's data.
--- - `site`: a web API the session reaches (`--connect`), `{source, data}`: a program run as
---   `cosmic --standalone <source> <data> <port file>`, which writes its loopback port to the port file once it
---   serves. `{url}` in a prompt is its URL, and the truth's `DATA` its data.
--- - `held`: true for a task held out from tuning the run text and the checker.
--- - `own`: true for a task on cosmic's own tree (the round's `--fixture` a checkout of the tool's source). Kept;
---   the run does not yet put the tool in the copy's build directory, as eval/agent.tl does.
--- - `serve`: more words of serve's command line for this task (`["--commands"]`), after the round's.
--- - `config`: the session's config, as serve keeps one per session (`{"sandbox": "write"}`): it holds in place of
---   the flags, as it does when serve starts the session.
--- - `role`: `"meta"` to run the task in the meta session itself, not in a sibling of it.
---
--- A `replay.jsonl` beside it is a recorded transcript that `--replay` plays back. Each command runs with `TOOL`
--- the tool under test, `TASK` the task's directory, `TREE` the copy it runs in, and `DATA` (where the task has
--- servers or a site) the data they serve.

local Config = require("cosmic.agent.config")
local Fs = require("cosmic.fs")
local Json = require("cosmic.json")

local record Task
  name: string
  --- The task's directory, absolute.
  dir: string
  prompt: string
  follow_up?: string
  check: string
  truth?: string
  setup?: string
  --- The fixture's directory, absolute; nil for an empty tree.
  fixture?: string
  serve: {string}
  config: Config.Settings
  role?: string
  --- The recorded transcript, absolute, where the task has one.
  replay?: string
  --- True to start from the round's `--fixture`.
  round_tree: boolean
  --- More variables of the commands, by name: absolute paths.
  env: {string: string}
  --- An MCP server or a web API of the task: its program and its data, absolute.
  record Served
    name: string
    about?: string
    source: string
    data: string
  end
  servers: {Served}
  site?: Served
  held: boolean
  own: boolean
end

--- `path` made absolute against `base`.
local function absolute(base: string, path: string): string
  if path:sub(1, 1) == "/" then return path end
  return base .. "/" .. path
end

--- The task in directory `dir`, or nil and why.
function Task.load(dir: string): Task?, string
  local real = Fs.absolute(dir) or dir
  local name = real:match("([^/]+)/*$") or real
  local text, why = Fs.read(real .. "/task.json")
  if text == nil then return nil, name .. ": " .. tostring(why) end
  local t, decode_why = Json.decode_object(text)
  if t == nil then return nil, name .. "/task.json: " .. tostring(decode_why) end
  local prompt, check = Json.string_of(t["prompt"]), Json.string_of(t["check"])
  if prompt == nil or check == nil then
    return nil, name .. "/task.json: prompt and check are required strings"
  end
  local serve: mut {string} = {}
  for _, word in ipairs(Json.array_of(t["serve"]) or {}) do
    local w = Json.string_of(word)
    if w == nil then return nil, name .. "/task.json: serve is a list of strings" end
    serve[#serve + 1] = w
  end
  local config: Config.Settings = {}
  local given = t["config"]
  if given ~= nil then
    local parsed, config_why = Config.decode(assert(Json.encode(given)))
    if parsed == nil then return nil, name .. "/task.json: config: " .. config_why end
    config = parsed
  end
  local fixture: string? = nil
  local named = Json.string_of(t["fixture"])
  if named ~= nil then
    fixture = absolute(real, named)
    if Fs.stat(fixture) == nil then return nil, name .. ": no fixture at " .. fixture end
  elseif Fs.stat(real .. "/fixture") ~= nil then
    fixture = real .. "/fixture"
  end
  local env: mut {string: string} = {}
  for k, v in pairs(Json.object_of(t["env"]) or {}) do
    local path = Json.string_of(v)
    if path == nil then return nil, name .. "/task.json: env holds paths, as strings" end
    env[k] = absolute(real, path)
  end
  local function served(v: Json.Value, kind: string): Task.Served?, string
    local o = Json.object_of(v)
    local source = if o ~= nil then Json.string_of(o["source"]) else nil end
    local data = if o ~= nil then Json.string_of(o["data"]) else nil end
    if o == nil or source == nil or data == nil then
      return nil, name .. "/task.json: a " .. kind .. " has source and data"
    end
    local full_source, full_data = absolute(real, source), absolute(real, data)
    if Fs.stat(full_source) == nil or Fs.stat(full_data) == nil then
      return nil, name .. ": no " .. full_source .. " or " .. full_data
    end
    return { name = Json.string_of(o["name"]) or kind, about = Json.string_of(o["about"]), source = full_source,
      data = full_data }, ""
  end
  local servers: mut {Task.Served} = {}
  for _, v in ipairs(Json.array_of(t["servers"]) or {}) do
    local one, server_why = served(v, "server")
    if one == nil then return nil, server_why end
    servers[#servers + 1] = one
  end
  local site: Task.Served? = nil
  local given_site = t["site"]
  if given_site ~= nil then
    local one, site_why = served(given_site, "site")
    if one == nil then return nil, site_why end
    site = one
  end
  local tree = Json.string_of(t["tree"])
  if tree ~= nil and tree ~= "round" then
    return nil, name .. "/task.json: tree is \"round\" or none"
  end
  local role = Json.string_of(t["role"])
  if role ~= nil and role ~= "meta" then
    return nil, name .. "/task.json: role is \"meta\" or none"
  end
  local replay = if Fs.stat(real .. "/replay.jsonl") ~= nil then real .. "/replay.jsonl" else nil end
  return { name = name, dir = real, prompt = prompt, follow_up = Json.string_of(t["follow_up"]), check = check,
    truth = Json.string_of(t["truth"]), setup = Json.string_of(t["setup"]), fixture = fixture, serve = serve,
    config = config, role = role, replay = replay, round_tree = tree == "round", env = env, servers = servers,
    site = site, held = t["held"] == true, own = t["own"] == true }, ""
end

--- The tasks under `root` (each directory with a task.json), by name; only those `names` lists where given. Nil
--- and why where one does not load, or a name has no task.
function Task.list(root: string, names?: {string}): {Task}?, string
  local listed, why = Fs.list(root)
  if listed == nil then return nil, root .. ": " .. tostring(why) end
  local entries: mut {string} = {}
  for _, e in ipairs(listed) do
    entries[#entries + 1] = e
  end
  table.sort(entries)
  local wanted: mut {string: boolean} = {}
  for _, n in ipairs(names or {}) do
    wanted[n] = true
  end
  local out: mut {Task} = {}
  local found: mut {string: boolean} = {}
  for _, entry in ipairs(entries) do
    if (names == nil or wanted[entry] == true) and Fs.stat(root .. "/" .. entry .. "/task.json") ~= nil then
      local t, load_why = Task.load(root .. "/" .. entry)
      if t == nil then return nil, load_why end
      out[#out + 1] = t
      found[entry] = true
    end
  end
  for _, n in ipairs(names or {}) do
    if found[n] ~= true then return nil, "no task " .. n .. " in " .. root end
  end
  return out, ""
end

return Task
