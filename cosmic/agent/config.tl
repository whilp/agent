--- What one session of `cosmic agent` is set to: its model and effort, and what its tools are held to. A
--- [`Config`] is kept with the session ([`Sessions.config`]), and is what the flags of its process are made from
--- ([`Config.flags`]), so a person or the agent may change one field and the rest stay as they were.
---
---     local was = { sandbox = "read" }
---     local want = Config.merge(was, { network = true })
---     assert(table.concat(Config.widens(was, want), ";") == "network: off → on")
---
--- A field that is nil is not set: the session takes what its flags, or the default, say. The model and effort
--- are live (a running session changes them between turns); every other field is held by the session's process
--- from its start, so a change to one starts that process again ([`Config.restarts`]).
--- @public

local Json = require("cosmic.json")
local String = require("cosmic.string")

local record Config
  --- A session's settings. A nil field is not set.
  record Settings
    --- The model, as `--model` names it.
    mut model?: string
    --- How hard it thinks: low, medium, high, xhigh or max.
    mut effort?: string
    --- What the tools may change: "read", "write" or "off" (no sandbox: only a person sets it).
    mut sandbox?: string
    --- Whether snippets may reach the network.
    mut network?: boolean
    --- More targets, `host:port`, as `--connect` takes them.
    mut connect?: {string}
    --- More paths, `path[:rwxc]`, as `--grant` takes them.
    mut grants?: {string}
    --- Whether snippets may run programs.
    mut commands?: boolean
    --- What snippets load code from, as `--modules` takes it.
    mut modules?: string
    --- What each turn may spend, as `--budget` takes it.
    mut budget?: string
    --- The MCP servers' file, as `--mcp` takes it.
    mut mcp?: string
    --- A role whose brief follows the system prompt, as `--role` takes it ("tutorial").
    mut role?: string
  end

  --- What [`Config.of_flags`] reads: the settings the flags name, and the words that name none.
  record Parsed
    --- The settings.
    settings: Config.Settings
    --- The other words, in order.
    rest: {string}
  end

  --- The most bytes of a kept config.
  MAX: integer

  default: function(name: string, value: string): boolean, string
end

Config.MAX = 8192

local EFFORTS <const>: {string: boolean} = { low = true, medium = true, high = true, xhigh = true, max = true }
-- How far each sandbox mode reaches.
local REACH <const>: {string: integer} = { read = 1, write = 2, off = 3 }
-- The effective default of each field, as a flag's absence means it.
local DEFAULT_SANDBOX <const> = "write"

local function listed(list: {string}): {Json.Value}
  local out: mut {Json.Value} = {}
  for _, item in ipairs(list) do
    out[#out + 1] = item
  end
  return Json.array(out)
end

local function contains(list: {string}, item: string): boolean
  for _, have in ipairs(list) do
    if have == item then return true end
  end
  return false
end

--- Whether `c` is well formed: true, or false and why. It checks what the module can know; the sandbox's own
--- parsers say the rest (a path that is not there, a budget not a number) when the process starts.
function Config.check(c: Config.Settings): boolean, string
  local effort, sandbox = c.effort, c.sandbox
  if effort ~= nil and EFFORTS[effort] ~= true then
    return false, "effort is low, medium, high, xhigh or max"
  end
  if sandbox ~= nil and REACH[sandbox] == nil then
    return false, "sandbox is read, write or off"
  end
  if c.sandbox == "off" and (c.network == true or #(c.connect or {}) > 0 or #(c.grants or {}) > 0) then
    return false, "network, connect and grants hold a sandbox, which sandbox off has none of"
  end
  for _, target in ipairs(c.connect or {}) do
    if target:match("^[^%s:][^%s]*:[^%s:]+$") == nil then
      return false, "connect takes host:port: " .. target
    end
  end
  for _, grant in ipairs(c.grants or {}) do
    local letters = grant:match("^.+:(%a+)$")
    if letters ~= nil and letters:match("^[rwxc]+$") == nil then
      return false, "a grant's letters are of rwxc: " .. grant
    end
    if grant == "" or grant:find("[%c]") ~= nil then return false, "a grant names a path" end
  end
  local role = c.role
  if role ~= nil and role:match("^[%w-]+$") == nil then
    return false, "a role is a name of letters, digits and -"
  end
  for _, text in ipairs({ c.model or "", c.modules or "", c.budget or "", c.mcp or "" }) do
    if text:find("[%c]") ~= nil then return false, "a setting holds no control character" end
  end
  return true, ""
end

--- Whether `value` may be kept as the default `name` ("model" or "effort") of new sessions: true, or false and why.
--- The effort is one of the five; a model is one word of letters, digits and `._:/-` (whether it is a model, and
--- whether its key is set, is for the session that starts with it to say).
function Config.default(name: string, value: string): boolean, string
  if name == "effort" then
    if EFFORTS[value] ~= true then return false, "effort is low, medium, high, xhigh or max" end
    return true, ""
  end
  if name == "model" then
    if value:match("^[%w._:/-]+$") == nil then
      return false, "model is opus, sonnet, haiku, a claude- name or vendor/name"
    end
    return true, ""
  end
  return false, "no default is named " .. name
end

--- `c` as JSON, its fields in a fixed order so equal configs are equal text; nil and why where it is not well
--- formed or too long.
function Config.encode(c: Config.Settings): string?, string
  local ok, why = Config.check(c)
  if not ok then return nil, why end
  local parts: mut {string} = {}
  local function put(name: string, value: Json.Value)
    local text, bad = Json.encode(value)
    assert(text ~= nil, tostring(bad))
    local part = Json.quote(name) .. ":" .. text
    parts[#parts + 1] = part
  end
  local model, effort, sandbox, network = c.model, c.effort, c.sandbox, c.network
  local connect, grants, commands = c.connect, c.grants, c.commands
  local modules, budget, mcp = c.modules, c.budget, c.mcp
  if model ~= nil then put("model", model) end
  if effort ~= nil then put("effort", effort) end
  if sandbox ~= nil then put("sandbox", sandbox) end
  if network ~= nil then put("network", network) end
  if connect ~= nil then put("connect", listed(connect)) end
  if grants ~= nil then put("grants", listed(grants)) end
  if commands ~= nil then put("commands", commands) end
  if modules ~= nil then put("modules", modules) end
  if budget ~= nil then put("budget", budget) end
  if mcp ~= nil then put("mcp", mcp) end
  local role = c.role
  if role ~= nil then put("role", role) end
  local text = "{" .. table.concat(parts, ",") .. "}"
  if #text > Config.MAX then
    return nil, "a config is at most " .. String.counted(Config.MAX, "byte")
  end
  return text, ""
end

--- The config that `text`, JSON, holds, or nil and why. A name it does not know is refused, so a newer program's
--- field is not lost by an older one.
function Config.decode(text: string): Config.Settings?, string
  local object, why = Json.decode_object(text)
  if object == nil then return nil, "config: " .. tostring(why) end
  local c: Config.Settings = {}
  local function text_of(name: string): string?
    local v = object[name]
    if v == nil then return nil end
    return Json.string_of(v)
  end
  local function list_of(name: string): {string}?
    local v = object[name]
    if v == nil then return nil end
    local items = Json.array_of(v)
    if items == nil then return nil end
    local out: mut {string} = {}
    for _, item in ipairs(items) do
      local s = Json.string_of(item)
      if s == nil then return nil end
      out[#out + 1] = s
    end
    return out
  end
  for name, v in pairs(object) do
    if name == "network" or name == "commands" then
      local b = Json.boolean_of(v)
      if b == nil then return nil, "config: " .. name .. " is true or false" end
      if name == "network" then c.network = b else c.commands = b end
    elseif name == "connect" or name == "grants" then
      local list = list_of(name)
      if list == nil then return nil, "config: " .. name .. " is a list of strings" end
      if name == "connect" then c.connect = list else c.grants = list end
    elseif name == "model" or name == "effort" or name == "sandbox" or name == "modules" or name == "budget" or name == "mcp" or name == "role" then
      local s = text_of(name)
      if s == nil then return nil, "config: " .. name .. " is a string" end
      if name == "model" then
        c.model = s
      elseif name == "effort" then
        c.effort = s
      elseif name == "sandbox" then
        c.sandbox = s
      elseif name == "modules" then
        c.modules = s
      elseif name == "budget" then
        c.budget = s
      elseif name == "role" then
        c.role = s
      else
        c.mcp = s
      end
    else
      return nil, "config: no setting " .. name
    end
  end
  local ok, bad = Config.check(c)
  if not ok then return nil, "config: " .. bad end
  return c, ""
end

--- `base` with each field that `diff` sets put in its place (a list replaces the list, as a flag given again
--- is the whole list).
function Config.merge(base: Config.Settings, diff: Config.Settings): Config.Settings
  local out: Config.Settings = {
    model = base.model, effort = base.effort, sandbox = base.sandbox, network = base.network,
    connect = base.connect, grants = base.grants, commands = base.commands, modules = base.modules,
    budget = base.budget, mcp = base.mcp, role = base.role,
  }
  if diff.model ~= nil then out.model = diff.model end
  if diff.effort ~= nil then out.effort = diff.effort end
  if diff.sandbox ~= nil then out.sandbox = diff.sandbox end
  if diff.network ~= nil then out.network = diff.network end
  if diff.connect ~= nil then out.connect = diff.connect end
  if diff.grants ~= nil then out.grants = diff.grants end
  if diff.commands ~= nil then out.commands = diff.commands end
  if diff.modules ~= nil then out.modules = diff.modules end
  if diff.budget ~= nil then out.budget = diff.budget end
  if diff.mcp ~= nil then out.mcp = diff.mcp end
  if diff.role ~= nil then out.role = diff.role end
  return out
end

--- The command line words (flags) that make a process run as `c` says: only the fields that are set.
--- `--commands` and `--network` are flags of no value, so a field that is false gives none.
function Config.flags(c: Config.Settings): {string}
  local out: mut {string} = {}
  local function put(flag: string, value?: string)
    out[#out + 1] = flag
    if value ~= nil then out[#out + 1] = value end
  end
  if c.model ~= nil then put("--model", c.model) end
  if c.effort ~= nil then put("--effort", c.effort) end
  if c.sandbox ~= nil then put("--sandbox", c.sandbox) end
  if c.network == true then put("--network") end
  for _, target in ipairs(c.connect or {}) do
    put("--connect", target)
  end
  for _, grant in ipairs(c.grants or {}) do
    put("--grant", grant)
  end
  if c.commands == true then put("--commands") end
  if c.modules ~= nil then put("--modules", c.modules) end
  if c.budget ~= nil then put("--budget", c.budget) end
  if c.mcp ~= nil then put("--mcp", c.mcp) end
  if c.role ~= nil then put("--role", c.role) end
  return out
end

--- The config that the flags `argv` (words as the command line has them, after the verb) set, and the words
--- that are not of a setting, in order.
function Config.of_flags(argv: {string}): Config.Parsed
  local c: Config.Settings = {}
  local rest: mut {string} = {}
  local connect: mut {string} = {}
  local grants: mut {string} = {}
  local i = 1
  while i <= #argv do
    local word = argv[i] or ""
    i = i + 1
    local name, inline = word:match("^(%-%-[%w-]+)=(.*)$")
    name = name or word
    local function value(): string?
      if inline ~= nil then return inline end
      local next_word = argv[i]
      if next_word ~= nil then i = i + 1 end
      return next_word
    end
    if name == "--model" then
      c.model = value()
    elseif name == "--effort" then
      c.effort = value()
    elseif name == "--sandbox" then
      c.sandbox = value()
    elseif name == "--network" then
      c.network = true
    elseif name == "--commands" then
      c.commands = true
    elseif name == "--connect" then
      local v = value()
      if v ~= nil then connect[#connect + 1] = v end
    elseif name == "--grant" then
      local v = value()
      if v ~= nil then grants[#grants + 1] = v end
    elseif name == "--modules" then
      c.modules = value()
    elseif name == "--budget" then
      c.budget = value()
    elseif name == "--mcp" then
      c.mcp = value()
    elseif name == "--role" then
      c.role = value()
    else
      rest[#rest + 1] = word
    end
  end
  if #connect > 0 then c.connect = connect end
  if #grants > 0 then c.grants = grants end
  return { settings = c, rest = rest }
end

--- The flags of a setting, by field, with whether each takes a value: what [`Config.apply`] drops from a command
--- line where the config sets the field.
local FLAG_OF <const>: {string: boolean} = {
  ["--model"] = true, ["--effort"] = true, ["--sandbox"] = true, ["--network"] = false, ["--connect"] = true,
  ["--grant"] = true, ["--commands"] = false, ["--modules"] = true, ["--budget"] = true, ["--mcp"] = true,
  ["--role"] = true,
}

--- `argv`, a command line's words after the program, with each flag of a field that `c` sets taken out and put
--- again as `c` says ([`Config.flags`]): the rest is as it was. A boolean that `c` sets false is taken out and not
--- put again, so the flag's absence says it.
function Config.apply(argv: {string}, c: Config.Settings): {string}
  local dropped: {string: boolean} = {
    ["--model"] = c.model ~= nil, ["--effort"] = c.effort ~= nil, ["--sandbox"] = c.sandbox ~= nil,
    ["--network"] = c.network ~= nil, ["--connect"] = c.connect ~= nil, ["--grant"] = c.grants ~= nil,
    ["--commands"] = c.commands ~= nil, ["--modules"] = c.modules ~= nil, ["--budget"] = c.budget ~= nil,
    ["--mcp"] = c.mcp ~= nil, ["--role"] = c.role ~= nil,
  }
  local out: mut {string} = {}
  local i = 1
  while i <= #argv do
    local word = argv[i] or ""
    i = i + 1
    local name = word:match("^(%-%-[%w-]+)=") or word
    local takes = FLAG_OF[name]
    if takes ~= nil and dropped[name] == true then
      if takes and name == word then i = i + 1 end
    else
      out[#out + 1] = word
    end
  end
  for _, word in ipairs(Config.flags(c)) do
    out[#out + 1] = word
  end
  return out
end

--- The letters of a grant: "r" where it names none.
local function letters_of(grant: string): string, string
  local path, letters = grant:match("^(.+):(%a+)$")
  if path ~= nil and letters ~= nil and letters:match("^[rwxc]+$") ~= nil then
    return path, letters
  end
  return grant, "r"
end

--- Whether `have` holds every letter of `want`.
local function holds(have: string, want: string): boolean
  for letter in want:gmatch(".") do
    if have:find(letter, 1, true) == nil then return false end
  end
  return true
end

--- What `want` lets the tools do that `from` does not, one line each ("network: off → on"); none where `want`
--- holds them no wider. A field `want` leaves unset keeps what `from` has, so it adds nothing. The model and
--- effort are never wider. A budget, a modules list and an MCP file that change count as wider, since a program
--- that reads them is the one to say more.
function Config.widens(from: Config.Settings, want: Config.Settings): {string}
  local out: mut {string} = {}
  local function add(line: string) out[#out + 1] = line end
  local was = from.sandbox or DEFAULT_SANDBOX
  local now = want.sandbox or was
  if (REACH[now] or 0) > (REACH[was] or 0) then add("sandbox: " .. was .. " → " .. now) end
  if want.network == true and from.network ~= true then add("network: off → on") end
  if want.commands == true and from.commands ~= true then add("commands: off → on") end
  local had_connect = from.connect or {}
  for _, target in ipairs(want.connect or {}) do
    if not contains(had_connect, target) then add("connect: + " .. target) end
  end
  for _, grant in ipairs(want.grants or {}) do
    local path, letters = letters_of(grant)
    local had = ""
    local found = false
    for _, g in ipairs(from.grants or {}) do
      local p, l = letters_of(g)
      if p == path then
        found = true
        had = had .. l
      end
    end
    if not found then
      add("grant: + " .. path .. ":" .. letters)
    elseif not holds(had, letters) then
      add("grant: " .. path .. ":" .. had .. " → " .. letters)
    end
  end
  local modules, budget, mcp = want.modules, want.budget, want.mcp
  if modules ~= nil and modules ~= from.modules then add("modules: " .. modules) end
  if budget ~= nil and budget ~= from.budget then add("budget: " .. budget) end
  if mcp ~= nil and mcp ~= from.mcp then add("mcp: " .. mcp) end
  return out
end

--- Whether going from `from` to `want` needs the session's process to start again: a held field changes.
function Config.restarts(from: Config.Settings, want: Config.Settings): boolean
  local function held(c: Config.Settings): string
    local text, _ = Config.encode({ sandbox = c.sandbox, network = c.network, connect = c.connect, grants = c.grants,
      commands = c.commands, modules = c.modules, budget = c.budget, mcp = c.mcp, role = c.role })
    return text or ""
  end
  return held(from) ~= held(Config.merge(from, want))
end

--- What `want` changes from `from`, one line per field ("model: a → b"; "network: off → on"), for a person to
--- read before they approve. Fields `want` leaves unset are not named.
function Config.describe(from: Config.Settings, want: Config.Settings): {string}
  local out: mut {string} = {}
  local function add(line: string) out[#out + 1] = line end
  local function onoff(b?: boolean): string return if b == true then "on" else "off" end end
  local function change(name: string, was?: string, now?: string)
    if now ~= nil and now ~= was then add(name .. ": " .. (was or "default") .. " → " .. now) end
  end
  change("model", from.model, want.model)
  change("effort", from.effort, want.effort)
  change("sandbox", from.sandbox or DEFAULT_SANDBOX, want.sandbox)
  local network, commands = want.network, want.commands
  if network ~= nil and network ~= (from.network == true) then
    add("network: " .. onoff(from.network) .. " → " .. onoff(network))
  end
  if commands ~= nil and commands ~= (from.commands == true) then
    add("commands: " .. onoff(from.commands) .. " → " .. onoff(commands))
  end
  local connect, grants = want.connect, want.grants
  if connect ~= nil and table.concat(connect, " ") ~= table.concat(from.connect or {}, " ") then
    add("connect: " .. (if #connect > 0 then table.concat(connect, ", ") else "none" end))
  end
  if grants ~= nil and table.concat(grants, " ") ~= table.concat(from.grants or {}, " ") then
    add("grants: " .. (if #grants > 0 then table.concat(grants, ", ") else "none" end))
  end
  change("modules", from.modules, want.modules)
  change("budget", from.budget, want.budget)
  change("mcp", from.mcp, want.mcp)
  change("role", from.role, want.role)
  return out
end

return Config
