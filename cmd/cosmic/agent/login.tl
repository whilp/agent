--- A person's API keys and tokens, kept for `cosmic agent`: `cosmic agent login` and a chat's /login. They go in
--- settings.db ([`cosmic.agent.settings`], beside sessions.db, 0600 in a 0700 directory), the store the page's
--- /connect writes too, so each command and the page find them. A variable of the environment of the same name
--- still wins. A key comes from standard input or the chat's line, never from the command line, and is never shown
--- again, nor kept in the line's history.
---
---     cosmic agent login anthropic            asks for the key, unechoed
---     pbpaste | cosmic agent login openrouter
---     cosmic agent login                      which are kept (never the keys)
---     cosmic agent login --remove github      lets the token go

local Base = require("cmd.cosmic.agent.base")
local Child = require("cosmic.child")
local Flags = require("cosmic.flags")
local Fs = require("cosmic.fs")
local Kinds = require("cmd.cosmic.agent.chat_kinds")
local Settings = require("cosmic.agent.settings")
local type Sqlite = require("cosmic.sqlite")
local sys = require("cosmic.sys")

local record Login
  --- A service a key is kept for.
  record Service
    --- Its name, as /connect and login take it.
    name: string
    --- Its name as people say it ("GitHub").
    label: string
    about: string
    --- What its secret is called: "token" or "key".
    secret: string
    --- The setting its secret is kept as ([`Settings.NAMES`]).
    setting: string
  end
  SERVICES: mut {Login.Service}
end

local type Run = Base.Run

Login.SERVICES = {
  { name = "github", label = "GitHub", about = "push and open pull requests as you", secret = "token", setting = "GITHUB_TOKEN" },
  { name = "openrouter", label = "OpenRouter", about = "OpenRouter's models", secret = "key", setting = "OPENROUTER_API_KEY" },
  { name = "anthropic", label = "Anthropic", about = "Claude models", secret = "key", setting = "ANTHROPIC_API_KEY" },
  { name = "anthropic-admin", label = "Anthropic admin", about = "read the organization's cost (an Admin API key)", secret = "key",
    setting = "ANTHROPIC_ADMIN_KEY" },
}
-- And the secrets each kind of chat reads (the cloud agent's token).
for _, kind in ipairs(Kinds.ALL) do
  for _, one in ipairs(kind.secrets or {}) do
    Login.SERVICES[#Login.SERVICES + 1] = { name = one.name, label = one.label, about = one.about,
      secret = one.secret, setting = one.setting }
  end
end

local function service(name: string): Login.Service?
  for _, one in ipairs(Login.SERVICES) do
    if one.name == name then return one end
  end
  return nil
end

local function names(): string
  local out: mut {string} = {}
  for _, one in ipairs(Login.SERVICES) do
    out[#out + 1] = one.name
  end
  return table.concat(out, ", ")
end

--- Opens settings.db for `f`, and closes it after: f's answer, or false and why.
local function with_settings(r: Run, f: function(db: Sqlite.Handle): (boolean, string)): boolean, string
  local path, why = Base.settings_path(r)
  if path == nil then return false, why end
  local db, open_why = Settings.open(path)
  if db == nil then return false, open_why end
  local ok, f_why = f(db)
  local _, _ = db:close()
  if not ok then return false, f_why end
  return true, ""
end

--- Keeps `value` as the secret of the service `name`, or lets it go where nil: what to tell the person (never the
--- secret), or nil and why.
function Login.keep(r: Run, name: string, value?: string): string?, string
  local one = service(name)
  if one == nil then return nil, "no service is named " .. name .. ": name " .. names() end
  if value ~= nil then
    value = value:match("^%s*(.-)%s*$")
    if value == "" then return nil, "the " .. one.label .. " " .. one.secret .. " is empty" end
  end
  local ok, why = with_settings(r, function(db: Sqlite.Handle): boolean, string
    return Settings.set(db, one.setting, value)
  end)
  -- Settings.set says the setting's name and its limit, never the value.
  if not ok then return nil, why end
  local told = if value == nil then "let the " .. one.label .. " " .. one.secret .. " go"
    else "kept the " .. one.label .. " " .. one.secret end
  local given = r.io.env(one.setting)
  if given ~= nil and given ~= "" then
    told = told .. "; " .. one.setting .. " is set in the environment, and wins over it"
  end
  return told, ""
end

--- Which services have a secret kept, a line each: the name and "kept", "from the environment" or "none".
function Login.status(r: Run): {string}?, string
  local lines: mut {string} = {}
  local ok, why = with_settings(r, function(db: Sqlite.Handle): boolean, string
    for _, one in ipairs(Login.SERVICES) do
      local kept, get_why = Settings.get(db, one.setting)
      if kept == nil and get_why ~= "" then return false, get_why end
      local given = r.io.env(one.setting)
      local where = if given ~= nil and given ~= "" then "from the environment"
        elseif kept ~= nil then "kept" else "none" end
      lines[#lines + 1] = one.name .. ": " .. where
    end
    return true, ""
  end)
  if not ok then return nil, why end
  return lines, ""
end

--- Whether `line` is a /login line, which must reach neither the model nor the line's history.
function Login.is(line: string): boolean
  return line == "/login" or line:sub(1, 7) == "/login "
end

--- What a chat says for the /login `line` ([`Login.is`]): `/login` lists the services, `/login <service> <secret>`
--- keeps one, `/login <service> --remove` lets it go. Never the secret.
function Login.line(r: Run, line: string): string
  local name, rest = line:match("^/login%s*(%S*)%s*(.-)%s*$")
  if name == nil or name == "" then
    local lines, why = Login.status(r)
    if lines == nil then return "/login: " .. why end
    return "/login <service> <key> keeps a key (" .. table.concat(lines, ", ") .. ")"
  end
  local one = service(name)
  if one == nil then return "/login: no service is named " .. name .. ": name " .. names() end
  if rest == nil or rest == "" then
    return "/login " .. one.name .. " takes the " .. one.secret .. " after the name, or --remove"
  end
  local told, why = Login.keep(r, one.name, if rest == "--remove" then nil else rest end)
  if told == nil then return "/login: " .. why end
  return told
end

--- The secret, read from standard input: at a terminal, asked for with what is typed unechoed; else all of it.
local function read_secret(r: Run, one: Login.Service): string?, string
  if not r.io.tty() then return r.io.read_all() end
  local saved, _ = sys.tcgetattr(Fs.stdin)
  local quiet = if saved ~= nil then Child.unechoed(saved) else nil end
  if saved == nil or quiet == nil then
    return nil, "standard input is a terminal that cannot hide what is typed"
  end
  local set, set_why = sys.tcsetattr(Fs.stdin, quiet)
  if not set then return nil, "standard input: " .. tostring(set_why) end
  local line = r.io.read_line(one.label .. " " .. one.secret .. ": ")
  local _, _ = sys.tcsetattr(Fs.stdin, saved)
  -- The Enter typed was not echoed either.
  r.io.out("")
  if line == nil then return nil, "standard input ended" end
  return line, ""
end

--- `cosmic agent login [--remove] [service]`: 0, or 2 where the command line is refused, 1 where the secret was
--- not kept.
function Login.cli(r: Run, got: Flags.Parsed): integer
  local words = got.words
  if #words == 0 then
    if got.set["--remove"] == true then
      r.complain("login: --remove names the service: " .. names())
      return Base.REFUSED
    end
    local lines, why = Login.status(r)
    if lines == nil then
      r.complain("login: " .. why)
      return Base.FAILED
    end
    for _, line in ipairs(lines) do
      r.io.out(line)
    end
    return Base.OK
  end
  if #words > 1 then
    r.complain("login: takes one service, and the key on standard input, never on the command line")
    return Base.REFUSED
  end
  local named = words[1]!
  local one = service(named)
  if one == nil then
    r.complain("login: no service is named " .. named .. ": name " .. names())
    return Base.REFUSED
  end
  local value: string? = nil
  if got.set["--remove"] ~= true then
    local read, why = read_secret(r, one)
    if read == nil then
      r.complain("login: " .. why)
      return Base.FAILED
    end
    value = read
  end
  local told, why = Login.keep(r, one.name, value)
  if told == nil then
    r.complain("login: " .. why)
    return Base.FAILED
  end
  r.io.out(told)
  return Base.OK
end

return Login
