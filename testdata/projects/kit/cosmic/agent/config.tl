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

local function listed(list: {string}): {Json.Value}

local function contains(list: {string}, item: string): boolean
  local parts: mut {string} = {}
  local function put(name: string, value: Json.Value)
  local c: Config.Settings = {}
  local function text_of(name: string): string?
  end
  local function list_of(name: string): {string}?
  local out: mut {string} = {}
  local function put(flag: string, value?: string)
