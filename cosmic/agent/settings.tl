--- @public
--- settings.db: values that stand in for unset environment variables of
--- `cosmic agent`, such as ANTHROPIC_API_KEY, so a person may set them
--- once (as on the page of `cosmic agent serve`) and not in each shell.
---
--- The file is its own, beside sessions.db and not in it: a snippet's
--- history call reads every table of sessions.db, and must not read a
--- key. The file is its owner's alone (0600, its directory 0700), and
--- the tools' sandbox keeps the whole data directory out.
---
---     local Settings = require("cosmic.agent.settings")
---     local db = assert(Settings.open(dir .. "/agent/settings.db"))
---     assert(Settings.set(db, "ANTHROPIC_API_KEY", key))
---     local env = Settings.env(db, Env.get)

local Fs = require("cosmic.fs")
local Sqlite = require("cosmic.sqlite")

local record Settings
  --- The names a setting may have, and what each is, for a person. A program adds its own with [`Settings.name`].
  NAMES: mut {string: string}
  --- The most bytes a value holds.
  MAX_VALUE: integer

  name: function(name: string, about: string)
  open: function(path: string): Sqlite.Handle?, string
  get: function(db: Sqlite.Handle, name: string): string?, string
  set: function(db: Sqlite.Handle, name: string, value?: string): boolean, string
  env: function(path: string, env: function(name: string): string?): function(name: string): string?
  secret: function(db: Sqlite.Handle, name: string, make: function(): string): string?, string
  kept: function(db: Sqlite.Handle, name: string): string?, string
  keep: function(db: Sqlite.Handle, name: string, value?: string): boolean, string
end

Settings.NAMES = {
  ANTHROPIC_API_KEY = "the Anthropic API key the agent signs its requests with",
  ANTHROPIC_ADMIN_KEY = "an Anthropic Admin API key (sk-ant-admin...), for the agent to read the organization's cost (Host.budget)",
  OPENROUTER_API_KEY = "the OpenRouter API key, for the models OpenRouter names (openai/gpt-5, say)",
  GITHUB_TOKEN = "a GitHub token the agent pushes and opens pull requests with, in place of signing in",
  GITHUB_CLIENT_ID = "the client ID of the GitHub App to sign in with, in place of the one cosmic ships",
  COSMIC_AGENT_BRANCH_PREFIX = "the prefix for branches the agent pushes (agent/ where unset; ends with /)",
  AGENT_MODEL = "the model a new session uses where --model names none (opus, sonnet, haiku, a claude- name or vendor/name), as /model --default sets it",
  AGENT_EFFORT = "how hard a session thinks where --effort names none (low, medium, high, xhigh or max), as /effort --default sets it",
  AGENT_KIND = "what a new chat runs where nothing names it: a kind as cosmic agent new --kind takes it (cosmic, the agent, where unset), as cosmic agent default sets it",
  AGENT_KEYS = "the page's key bindings that differ from the defaults, as /keys sets them (\"up:C-k~ArrowUp|copy:y\")",
  CONTEXT_TARGET = "the session length to aim for, in tokens (250000 where unset): the page shows the context as a share of it",
}
Settings.MAX_VALUE = 4096

--- Takes `name` as a setting too, with what it is for a person: a program's own (an agent's service token, say).
function Settings.name(name: string, about: string)
  Settings.NAMES[name] = about
end

--- The schema, one step a version ([`Sqlite.Handle.migrate`]). The secrets are the program's own
--- (a server's session id, say), not a person's: no page lists or sets them.
local SCHEMA <const> = [[
CREATE TABLE settings (name TEXT PRIMARY KEY, value TEXT NOT NULL);
]]
local SECRETS <const> = [[
CREATE TABLE secrets (name TEXT PRIMARY KEY, value TEXT NOT NULL);
]]

--- The database at `path`, made where there is none, its owner's alone. Nil and why.
function Settings.open(path: string): Sqlite.Handle?, string
  local made, made_why = Fs.mkdirs(Fs.dirname(path), 0x1c0)
  if not made then return nil, "settings: " .. tostring(made_why) end
  local opened, why = Sqlite.open(path, { writable = true, create = true })
  if opened == nil then return nil, "settings: " .. path .. ": " .. tostring(why) end
  local db = opened
  local held, held_why = Fs.chmod(path, 0x180)
  if not held then
    local _, _ = db:close()
    return nil, "settings: " .. path .. ": " .. tostring(held_why)
  end
  local migrated, migrate_why = db:migrate({ SCHEMA, SECRETS })
  if migrated == nil then
    local _, _ = db:close()
    return nil, "settings: " .. path .. ": " .. tostring(migrate_why)
  end
  return db, ""
end

--- The setting `name`: nil where none is (why is "" then).
function Settings.get(db: Sqlite.Handle, name: string): string?, string
  local rows, why = db:rows("SELECT value FROM settings WHERE name = ?1", { { text = name } })
  if rows == nil then return nil, tostring(why) end
  local row = rows[1]
  if row == nil then return nil, "" end
  return row:text(1), ""
end

--- Sets `name` to `value`, in place of what was there, or lets it go with no value. Only a name of
--- [`Settings.NAMES`] is taken, and a value of one line of at most [`Settings.MAX_VALUE`] bytes.
function Settings.set(db: Sqlite.Handle, name: string, value?: string): boolean, string
  if Settings.NAMES[name] == nil then return false, "no setting is named " .. name end
  if value == nil then
    local gone, gone_why = db:run("DELETE FROM settings WHERE name = ?1", { { text = name } })
    if not gone then return false, tostring(gone_why) end
    return true, ""
  end
  if value == "" or #value > Settings.MAX_VALUE or value:find("[%c]") ~= nil then
    return false, name .. " takes one non-empty line, with a limit in bytes of " .. tostring(Settings.MAX_VALUE)
  end
  local put, put_why = db:run("INSERT INTO settings (name, value) VALUES (?1, ?2) " ..
      "ON CONFLICT (name) DO UPDATE SET value = excluded.value", { { text = name }, { text = value } })
  if not put then return false, tostring(put_why) end
  return true, ""
end

--- `env`, with the settings of the file at `path` where a variable is unset or empty. The file is read
--- at each call, so a value set since is seen; one that cannot be read is no setting.
function Settings.env(path: string, env: function(name: string): string?): function(name: string): string?
  return function(name: string): string?
    local given = env(name)
    if (given ~= nil and given ~= "") or Settings.NAMES[name] == nil then return given end
    local status, _ = Fs.status(path)
    if status == nil then return given end
    local db, _ = Sqlite.open(path, { reads_only = true })
    if db == nil then return given end
    local value, _ = Settings.get(db, name)
    local _, _ = db:close()
    if value == nil then return given end
    return value
  end
end

--- The secret `name`, made by `make` and kept where there is none, so it is the same in the next
--- run. Nil and why.
function Settings.secret(db: Sqlite.Handle, name: string, make: function(): string): string?, string
  local function kept(): string?, string
    local rows, why = db:rows("SELECT value FROM secrets WHERE name = ?1", { { text = name } })
    if rows == nil then return nil, tostring(why) end
    local row = rows[1]
    if row == nil then return nil, "" end
    return row:text(1), ""
  end
  local have, why = kept()
  if have ~= nil then return have, "" end
  if why ~= "" then return nil, why end
  -- Two runs at once keep the first one's: the second's insert does nothing, and it reads that.
  local put, put_why = db:run("INSERT INTO secrets (name, value) VALUES (?1, ?2) ON CONFLICT (name) DO NOTHING",
    { { text = name }, { text = make() } })
  if not put then return nil, tostring(put_why) end
  local now, now_why = kept()
  if now ~= nil then return now, "" end
  if now_why ~= "" then return nil, now_why end
  return nil, "settings: the secret " .. name .. " is not kept"
end

--- The secret `name` as [`Settings.keep`] kept it: nil where none is (why is "" then).
function Settings.kept(db: Sqlite.Handle, name: string): string?, string
  local rows, why = db:rows("SELECT value FROM secrets WHERE name = ?1", { { text = name } })
  if rows == nil then return nil, tostring(why) end
  local row = rows[1]
  if row == nil then return nil, "" end
  return row:text(1), ""
end

--- Keeps the secret `name` as `value`, in place of what was there, or lets it go where nil: a token the program
--- was given (a signed-in GitHub user's, say), which no page lists. True, or false and why.
function Settings.keep(db: Sqlite.Handle, name: string, value?: string): boolean, string
  if value == nil then
    local gone, gone_why = db:run("DELETE FROM secrets WHERE name = ?1", { { text = name } })
    if not gone then return false, tostring(gone_why) end
    return true, ""
  end
  local put, put_why = db:run("INSERT INTO secrets (name, value) VALUES (?1, ?2) " ..
      "ON CONFLICT (name) DO UPDATE SET value = excluded.value", { { text = name }, { text = value } })
  if not put then return false, tostring(put_why) end
  return true, ""
end

return Settings
