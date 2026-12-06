--- @public
--- The calls a snippet makes of the agent ([`cosmic.agent.host`]), in one table: each call's name, the part of the
--- agent that serves it, the Host function that makes it, and its arguments. The worker's side reads its answers
--- with [`Calls.answered`] and the rest; the agent's side checks each call's arguments against the table before a
--- handler sees them ([`Calls.serve`]), so a handler reads typed values ([`Calls.text`], [`Calls.strings`]) and
--- never decodes JSON by hand. A call's arguments are written once, here.

local Failure = require("cosmic.failure")
local Json = require("cosmic.json")

local record Calls
  --- What an argument holds: "string"; "text" (a string with a word in it); "count" (an integer of 1 or more);
  --- "integer"; "number"; "boolean"; "strings" (a list of strings); "object"; "id" (an integer or a string, as a
  --- session's ref or a project's key); "value" (any JSON).
  enum Kind
    "string" "text" "count" "integer" "number" "boolean" "strings" "object" "id" "value"
  end

  --- One argument of a call.
  record Arg
    --- Its key in the call's arguments.
    name: string
    --- What it holds.
    kind: Calls.Kind
    --- Whether the call may leave it out.
    optional: boolean
  end

  --- One call a snippet makes of the agent.
  record Call
    --- Its name on the wire: `git.add`.
    name: string
    --- The part of the agent that serves it: "history", "cosmic", "git", "github", "sessions", "accounts",
    --- "terminals" or "mcp"; "use" and "answer" are served apart.
    part: string
    --- The Host function that makes it, which a failure in the snippet names: `git_add`.
    host: string
    --- Its arguments, in the order the Host function takes them.
    args: {Calls.Arg}
  end

  --- A call's arguments as the agent's side reads them, checked against its [`Calls.Call`].
  record Args
    --- The call they are of.
    call: Calls.Call
    --- The arguments as the snippet sent them, which the call's table passed.
    given: {string: Json.Value}
  end

  --- What serves one call, given its checked arguments.
  type Handler = function(a: Calls.Args): (Json.Value) | (nil, Failure)

  --- Every call, in the order a refusal names them.
  ALL: {Calls.Call}
end

--- `spec` as an argument: "name: kind", "name?: kind" where the call may leave it out.
local function arg_of(spec: string): Calls.Arg
  local name, optional, kind = spec:match("^([%w_]+)(%??):%s*(%w+)$")
  assert(name ~= nil and kind ~= nil, "calls: bad argument " .. spec)
  local kinds: {string: Calls.Kind} = { string = "string", text = "text", count = "count", integer = "integer",
    number = "number", boolean = "boolean", strings = "strings", object = "object", id = "id", value = "value" }
  local known = kinds[kind]
  assert(known ~= nil, "calls: no kind " .. kind)
  return { name = name, kind = known, optional = optional == "?" }
end

--- One call: `name` on the wire, served by `part`, made by Host.`host`, with the arguments `specs` ([`arg_of`]).
local function call(name: string, part: string, host: string, specs?: {string}): Calls.Call
  local args: mut {Calls.Arg} = {}
  for _, spec in ipairs(specs or {}) do
    args[#args + 1] = arg_of(spec)
  end
  return { name = name, part = part, host = host, args = args }
end

Calls.ALL = {
  call("history", "history", "history", { "query: string" }),
  call("cosmic", "cosmic", "test", { "verb: string", "args?: strings" }),
  call("git.add", "git", "git_add", { "paths: strings" }),
  call("git.commit", "git", "git_commit", { "message: string" }),
  call("git.branch", "git", "git_branch", { "name: string" }),
  call("git.merge", "git", "git_merge", { "rev?: string" }),
  call("git.rebase", "git", "git_rebase", { "rev?: string" }),
  call("git.push", "github", "git_push", { "branch: string" }),
  call("github.pr", "github", "github_pr", { "branch: string", "title: string", "body?: string", "base?: string",
    "draft?: boolean" }),
  call("git.fetch", "github", "git_fetch", { "branch?: string" }),
  call("git.pull", "github", "git_pull", { "branch?: string" }),
  call("github.comment", "github", "github_comment", { "number: count", "body: text" }),
  call("github.comments", "github", "github_comments", { "number: count" }),
  call("github.pr_state", "github", "github_pr_state", { "number: count" }),
  call("session.start", "sessions", "session_start", { "task: text" }),
  call("session.send", "sessions", "session_send", { "id: id", "text: text" }),
  call("session.rename", "sessions", "session_rename", { "name: string", "id?: id" }),
  call("session.configure", "sessions", "session_configure", { "id: id", "config?: object", "reason?: string" }),
  call("session.propose", "sessions", "session_propose", { "task: text", "config?: object", "reason?: string" }),
  call("project.propose", "sessions", "project_propose", { "name: text", "reason?: string" }),
  call("project.send", "sessions", "project_send", { "id: id", "text: text" }),
  call("serve.restart", "sessions", "restart", { "reason?: string", "tool?: string" }),
  call("session.pin", "sessions", "session_pin", { "id: id", "on?: boolean" }),
  call("session.archive", "sessions", "session_archive", { "id: id", "on?: boolean" }),
  call("project.rename", "sessions", "project_rename", { "id: id", "name: text" }),
  call("project.archive", "sessions", "project_archive", { "id: id", "on?: boolean" }),
  call("budget", "accounts", "budget", { "provider: string", "since?: value", "before?: value", "bucket?: string",
    "by?: strings" }),
  call("provider.get", "accounts", "provider_get", { "provider: string", "path: string" }),
  call("terminal.list", "terminals", "terminals"),
  call("terminal.read", "terminals", "terminal_read", { "terminal: string", "lines?: integer" }),
  call("terminal.start", "terminals", "terminal_start", { "task: text", "name?: string" }),
  call("terminal.send", "terminals", "terminal_send", { "terminal: string", "text: string" }),
  call("terminal.wait", "terminals", "terminal_wait", { "terminal: string", "seconds?: number" }),
  call("terminal.hc", "terminals", "hc", { "args: strings" }),
  call("mcp.servers", "mcp", "search"),
  call("mcp.tools", "mcp", "tools", { "server: string" }),
  call("mcp.call", "mcp", "tool", { "server: string", "tool: string", "arguments?: object" }),
}

local BY_NAME <const>: mut {string: Calls.Call} = {}
for _, c in ipairs(Calls.ALL) do
  BY_NAME[c.name] = c
end

--- The call named `name` on the wire, or nil.
function Calls.find(name: string): Calls.Call?
  return BY_NAME[name]
end

--- The names of the calls `part` serves, in the table's order.
function Calls.of(part: string): {string}
  local out: mut {string} = {}
  for _, c in ipairs(Calls.ALL) do
    if c.part == part then out[#out + 1] = c.name end
  end
  return out
end

--- What a kind is called where a call gives something else.
local SAID <const>: {Calls.Kind: string} = { string = "a string", text = "a string", count = "a number of 1 or more",
  integer = "an integer", number = "a number", boolean = "a boolean", strings = "a list of strings",
  object = "an object", id = "an id", value = "a value" }

--- Whether `v` is of kind `kind`.
local function holds(kind: Calls.Kind, v: Json.Value): boolean
  if kind == "string" then return v is string end
  if kind == "text" then return v is string and v:match("%S") ~= nil end
  if kind == "integer" then return v is number and math.tointeger(v) ~= nil end
  if kind == "count" then
    local n = if v is number then math.tointeger(v) else nil end
    return n ~= nil and n >= 1
  end
  if kind == "number" then return v is number end
  if kind == "boolean" then return v is boolean end
  if kind == "id" then return v is string or (v is number and math.tointeger(v) ~= nil) end
  if kind == "object" then return Json.object_of(v) ~= nil end
  if kind == "strings" then
    local listed, _ = Json.to_array(v)
    if listed == nil then return false end
    for _, item in ipairs(listed) do
      if not (item is string) then return false end
    end
    return true
  end
  return true
end

--- `given`, the arguments of the call `name`, checked against the table: its [`Calls.Args`], or why not. An
--- argument left out (or JSON null) that the call needs, or a text with no word, is "the call has no <name>"; one of
--- another kind is "<name> is no <kind>".
function Calls.check(name: string, given: {string: Json.Value}): (Calls.Args) | (nil, Failure)
  local c = BY_NAME[name]
  if c == nil then return nil, Failure.new("the agent serves no call " .. Json.quote(name)) end
  for _, a in ipairs(c.args) do
    local v = given[a.name]
    if v == nil or v == Json.null then
      if not a.optional then return nil, Failure.new(name .. ": the call has no " .. a.name) end
    elseif not holds(a.kind, v) then
      if a.kind == "text" and v is string then
        return nil, Failure.new(name .. ": the call has no " .. a.name)
      end
      return nil, Failure.new(name .. ": " .. a.name .. " is no " .. (SAID[a.kind] or a.kind):gsub("^an? ", ""))
    end
  end
  return { call = c, given = given }
end

--- What serves the calls of `handlers` (each call's name to its [`Calls.Handler`]): it checks a call's arguments
--- first, and refuses a call it has no handler for.
function Calls.serve(handlers: {string: Calls.Handler}): function(name: string, given: {string: Json.Value}):
    (Json.Value) | (nil, Failure)
  return function(name: string, given: {string: Json.Value}): (Json.Value) | (nil, Failure)
    local handler = handlers[name]
    if handler == nil then
      return nil, Failure.new("the agent serves no call " .. Json.quote(name) .. " here")
    end
    local a, why = Calls.check(name, given)
    if a == nil then return nil, why end
    return handler(a)
  end
end

--- What is wrong with `handlers` as what serves `part`: "no handler for <call>" for each call of `part` it misses,
--- then "<name> is no call of <part>" for each name it has that is not one; empty where they match. A test of each
--- part's handlers asks it.
function Calls.unmatched(part: string, handlers: {string: Calls.Handler}): {string}
  local out: mut {string} = {}
  for _, name in ipairs(Calls.of(part)) do
    if handlers[name] == nil then out[#out + 1] = "no handler for " .. name end
  end
  local extra: mut {string} = {}
  for name in pairs(handlers) do
    local c = BY_NAME[name]
    if c == nil or c.part ~= part then extra[#extra + 1] = name .. " is no call of " .. part end
  end
  table.sort(extra)
  for _, e in ipairs(extra) do
    out[#out + 1] = e
  end
  return out
end

local function value(a: Calls.Args, name: string): Json.Value?
  local v: Json.Value? = a.given[name]
  if v == Json.null then return nil end
  return v
end

local function unchecked(a: Calls.Args, name: string, kind: string): string
  return "calls: " .. a.call.name .. " reads " .. name .. " as " .. kind .. ", which its table does not say"
end

--- The string (or text) argument `name` of `a`.
function Calls.text(a: Calls.Args, name: string): string
  local v = value(a, name)
  if v is string then return v end
  error(unchecked(a, name, "a string"), 2)
end

--- A string the call may leave out: argument `name` of `a`, or nil.
function Calls.maybe_text(a: Calls.Args, name: string): string?
  local v = value(a, name)
  if v == nil then return nil end
  if v is string then return v end
  error(unchecked(a, name, "a string"), 2)
end

--- A whole number the call may leave out (or a count, which it may not): argument `name` of `a`, or nil.
function Calls.integer(a: Calls.Args, name: string): integer?
  local v = value(a, name)
  if v == nil then return nil end
  local n = if v is number then math.tointeger(v) else nil end
  if n ~= nil then return n end
  error(unchecked(a, name, "an integer"), 2)
end

--- A fraction or whole number the call may leave out (seconds to wait): argument `name` of `a`, or nil.
function Calls.number(a: Calls.Args, name: string): number?
  local v = value(a, name)
  if v == nil then return nil end
  if v is number then return v end
  error(unchecked(a, name, "a number"), 2)
end

--- A flag the call may leave out: argument `name` of `a`, true, false or nil.
function Calls.boolean(a: Calls.Args, name: string): boolean?
  local v = value(a, name)
  if v == nil then return nil end
  if v is boolean then return v end
  error(unchecked(a, name, "a boolean"), 2)
end

--- The list of strings `name` of `a` (empty where the call left it out).
function Calls.strings(a: Calls.Args, name: string): {string}
  local listed, _ = Json.to_array(value(a, name))
  local out: mut {string} = {}
  for _, item in ipairs(listed or {}) do
    if item is string then out[#out + 1] = item end
  end
  return out
end

--- A JSON object the call may leave out (a config, a tool's arguments): argument `name` of `a`, or nil.
function Calls.object(a: Calls.Args, name: string): {string: Json.Value}?
  return Json.object_of(value(a, name))
end

--- The argument `name` of `a` as the call gave it (nil where left out): an id, or a value of any kind.
function Calls.value(a: Calls.Args, name: string): Json.Value?
  return value(a, name)
end

--- The Host function that makes call `name`, which its failures name (`git_add` for `git.add`).
function Calls.host_of(name: string): string
  local c = BY_NAME[name]
  return if c ~= nil then c.host else name end
end

--- The answer `got` to call `name` as an object, or raises "host: <host>: <why>" (`why` where the call failed)
--- in the snippet, `level` frames up (2 where nil: the caller's caller).
function Calls.answered(name: string, got?: Json.Value, why?: Failure, level?: integer): {string: Json.Value}
  local fields, _ = Json.to_object(got)
  if fields == nil or why ~= nil then
    error("host: " .. Calls.host_of(name) .. ": " .. (if why ~= nil then tostring(why) else "the agent answered nothing" end),
      (level or 2) + 1)
  end
  return fields
end

--- Raises "host: <host>: the agent answered no <what>" for call `name`, `level` frames up (2 where nil).
function Calls.unanswered(name: string, what: string, level?: integer)
  error("host: " .. Calls.host_of(name) .. ": the agent answered no " .. what, (level or 2) + 1)
end

--- The string field `key` of `fields`, the answer to call `name`, or raises that the agent answered none (`what`
--- names it; `key` where nil).
function Calls.string_field(name: string, fields: {string: Json.Value}, key: string, what?: string): string
  local v = fields[key]
  if v is string then return v end
  Calls.unanswered(name, what or key, 3)
  return ""
end

--- The integer field `key` of `fields`, the answer to call `name`, or raises that the agent answered none.
function Calls.integer_field(name: string, fields: {string: Json.Value}, key: string, what?: string): integer
  local v = fields[key]
  local n = if v is number then math.tointeger(v) else nil end
  if n ~= nil then return n end
  Calls.unanswered(name, what or key, 3)
  return 0
end

return Calls
