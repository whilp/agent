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
  --- The names a setting may have, and what each is, for a person.
  NAMES: {string: string}
  --- The most bytes a value holds.
  MAX_VALUE: integer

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
function Settings.secret(db: Sqlite.Handle, name: string, make: function(): string): string?, string
  local function kept(): string?, string
