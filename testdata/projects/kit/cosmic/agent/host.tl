--- @public
--- What a snippet that cosmic agent's `run` tool runs asks of the agent itself: the calls the worker cannot make in
--- its sandbox, which the agent serves in its own process. Each call goes out to the agent as a line beside the
--- worker's response line, and the snippet waits for the reply; the agent checks each call as it checks a tool's input, and
--- serves only what it offers.
---
--- [`Host.call`] returns a failure. [`Host.describe`], [`Host.declaration`], [`Host.modules`] and [`Host.docs`]
--- return a plain string to print, which says why where they fail. Every other call raises where it fails:
--- its message begins "host:", or "mcp: <server>.<tool>:" for an MCP tool that failed or gave no
--- `structuredContent`. So a snippet reads its value with no assert:
---
---     local Host = require("cosmic.agent.host")
---     local rows = Host.history("SELECT tool, count(*) AS n FROM outputs WHERE session = ?1 GROUP BY tool")
---     for _, row in ipairs(rows) do print(row["tool"], row["n"]) end
---
--- The MCP servers the agent was given ([`cosmic.agent.mcp`]) are reached the same way. A snippet requires a
--- server's module, whose functions are its tools, typed by their schemas ([`cosmic.agent.mcp_module`]):
---
---     local notes = require("mcp.notes")
---     print(notes.search({ query = "teal" }).text)
---
--- [`Host.search`] finds the tools that fit a task across every server, ranked, and [`Host.describe`] shows the Teal of
--- one, so a snippet reads what it needs rather than every server's module:
---
---     local Host = require("cosmic.agent.host")
---     for _, found in ipairs(Host.search("open issues").found) do print(found.server, found.name, found.about) end
---     print(Host.describe("github", "list_issues"))
---
--- [`Host.declaration`] shows a whole module's Teal. Beneath it, [`Host.servers`] names the servers, [`Host.tools`]
--- lists a server's tools, and [`Host.mcp`] calls one with any arguments, returning what the server sent.
---
--- [`Host.modules`] lists the modules a snippet may require, and [`Host.docs`] prints the docs of one, or of a
--- function, as `cosmic docs` does: both read this binary's docs, with no call to the agent.
---
--- [`Host.store`] keeps a small value for a later snippet of the session, which [`Host.load`] reads, as a file would, but
--- with the session: a resumed session reads it again.
---
--- With commands (--commands), a program runs too, in the snippet's sandbox, with a result a snippet reads as a value:
--- [`Host.bash`] runs a command and returns its output and how it ended:
---
local Budget = require("cosmic.agent.budget")
local Check = require("cosmic.check")
local Config = require("cosmic.agent.config")
local Edit = require("cosmic.edit")
local History = require("cosmic.agent.history")
local type Sessions = require("cosmic.agent.sessions")
local Child = require("cosmic.child")
local Clock = require("cosmic.clock")
local Failure = require("cosmic.failure")
local type Doc = require("cosmic.doc")
local Fs = require("cosmic.fs")
local Git = require("cosmic.git")
local Proc = require("cosmic.proc")
local Regex = require("cosmic.regex")
local Shell = require("cosmic.shell")
local Json = require("cosmic.json")
local McpModule = require("cosmic.agent.mcp_module")
local Sqlite = require("cosmic.sqlite")
local String = require("cosmic.string")
local Template = require("cosmic.template")
--- query of more fails: narrow it with LIMIT and OFFSET, or substr() for a long text.
local function history_of(query: string): ({Host.Row}) | (nil, Failure)
--- The agent's reply to `name` with `args` as a list of objects, or why there is none.
local function objects(name: string, args: Json.Value): ({{string: Json.Value}}) | (nil, Failure)
--- `description` where the config gives one. None where it was given none.
local function servers_of(): ({{string: Json.Value}}) | (nil, Failure)
--- more. The first call to a server starts it.
local function tools_of(server: string): ({{string: Json.Value}}) | (nil, Failure)
--- and failed. A call the server refused, or one that got no reply, is a failure. The agent replies with at most 512KB.
local function mcp_of(server: string, tool: string, arguments?: {string: Json.Value}): ({string: Json.Value}) | (nil, Failure)
--- `value` with each null member taken out, as the client reads a null: absent.
local function without_nulls(value: Json.Value): Json.Value
--- server refused or one that got no reply. The functions of `require("mcp.<server>")` call it ([`cosmic.agent.mcp_module`]).
local function tool_of(server: string, tool: string, arguments?: {string: Json.Value}): (Host.Result) | (nil, Failure)
--- with none is a failure.
local function structured_of(server: string, tool: string, arguments?: {string: Json.Value}): (Json.Value) | (nil, Failure)
--- `name` as words: each run of letters and digits, and each capital that begins a word within one (listIssues).
local function spoken(name: string): string
--- configured. Each server it searches is started, as [`Host.tools`] starts it.
local function search_of(query: string, options?: Host.SearchOptions): (Host.Searched) | (nil, Failure)
  -- TODO: keep each server's tools for the session, until it says they changed (notifications/tools/list_changed):
--- a key holds 256KB of JSON and a session 1MB; what is larger goes to a file.
local function store_of(key: string, value?: Json.Value): (true) | (nil, Failure)
--- What [`Host.store`] kept under `key` in this session: its `value`, nil for nothing.
local function load_of(key: string): (Host.Loaded) | (nil, Failure)
--- outside 1 to 24 days. A command still running when the snippet ends ends with its worker.
local function bash_of(command: string, options?: Host.BashOptions): (Host.Ran) | (nil, Failure)
  local Docs = require("cosmic.doc")
    local Store = require("cosmic.store")
  local Docs = require("cosmic.doc")
  local Store = require("cosmic.store")
--- Raises `why` as the failure of the call `name`, at the snippet's line.
local function raise(name: string, why: Failure): never
  error("host: " .. name .. ": " .. tostring(why), 3)
  if text == nil then error("host: read: " .. tostring(why), 2) end
    error("host: read_range: bad range " .. tostring(first) .. ".." .. tostring(last), 2)
--- read alone too.
local function refuse_git(verb: string, path: string, file: string)
        error("host: " .. verb .. ": " .. path .. " is inside .git, which Host.git_add and Host.git_commit change and " ..
--- link names and leaves the link.
local function linked(path: string): string
  if made == nil then error("host: edit: " .. tostring(why), 2) end
  if why ~= nil then error("host: " .. tostring(why), 2) end
--- What the agent's call `cosmic` ran (`cosmic <verb> <args>`), as [`Host.Ran`]; raises where it could not run.
local function cosmic_ran(verb: string, args: {string}): Host.Ran
  if value == nil then error("host: " .. verb .. ": " .. tostring(why), 3) end
  if ran.cut then error("host: uses: its answer was cut; name paths to narrow it", 2) end
    error("host: uses: " .. ran.output, 2)
  if not ran.ok or ran.cut then error("host: unused: " .. ran.output, 2) end
--- The repository whose worktree holds the working directory; raises where there is none.
local function repo_here(verb: string): Git.Repo
  if repo == nil then error("host: " .. verb .. ": " .. tostring(why), 3) end
  if status == nil then error("host: git_status: " .. tostring(why), 2) end
  if commits == nil then error("host: git_log: " .. tostring(why), 2) end
  if text == nil then error("host: git_diff: " .. tostring(why), 2) end
  if why ~= nil then error("host: git_add: " .. tostring(why), 2) end
    error("host: git_commit: " .. (if why ~= nil then tostring(why) else "the agent answered no oid" end), 2)
    error("host: git_push: " .. (if why ~= nil then tostring(why) else "the agent answered no branch" end), 2)
    error("host: session_start: " .. (if why ~= nil then tostring(why) else "the agent answered no id" end), 2)
--- The call's `config` field: `config` as a JSON object, or raises where it is not well formed.
local function config_args(config: Config.Settings, what: string): {string: Json.Value}
  if text == nil then error("host: " .. what .. ": " .. bad, 3) end
    error("host: session_configure: " .. (if why ~= nil then tostring(why) else "the agent answered no id" end), 2)
    error("host: session_propose: " .. (if why ~= nil then tostring(why) else "the agent answered no id" end), 2)
    error("host: project_propose: " .. (if why ~= nil then tostring(why) else "the agent answered no id" end), 2)
      error("host: restart: overlay and tool are each a restart of their own", 2)
    error("host: restart: " .. (if why ~= nil then tostring(why) else "the agent answered no id" end), 2)
  if why ~= nil then error("host: project_send: " .. tostring(why), 2) end
  if why ~= nil then error("host: session_rename: " .. tostring(why), 2) end
  if why ~= nil then error("host: session_pin: " .. tostring(why), 2) end
  if why ~= nil then error("host: session_archive: " .. tostring(why), 2) end
  if why ~= nil then error("host: project_rename: " .. tostring(why), 2) end
  if why ~= nil then error("host: project_archive: " .. tostring(why), 2) end
  if why ~= nil then error("host: session_send: " .. tostring(why), 2) end
    error("host: github_pr: " .. (if why ~= nil then tostring(why) else "the agent answered no pull request" end), 2)
--- The fields of `got`, a call's answer, or raises naming `what` and `why`.
local function answered(got: Json.Value?, why: Failure?, what: string): {string: Json.Value}
    error("host: " .. what .. ": " .. (if why ~= nil then tostring(why) else "the agent answered nothing" end), 3)

local function fetched(got: Json.Value?, why: Failure?, what: string): Host.Fetched
    error("host: " .. what .. ": the agent answered no branch", 3)
  if not (url is string) then error("host: github_comment: the agent answered no comment", 2) end
    error("host: github_comments: " .. (if why ~= nil then tostring(why) else "the agent answered no list" end), 2)
    error("host: github_pr_state: the agent answered no pull request", 2)
  if why ~= nil then error("host: git_branch: " .. tostring(why), 2) end

local function merged(got: Json.Value?, why: Failure?, what: string): Host.Merged
    error("host: " .. what .. ": the agent answered no commit", 3)
    error("host: write: " .. path .. ": byte " .. tostring(bad) .. " is not UTF-8 text, so nothing is written (a digest " ..
  if not ok then error("host: write: " .. tostring(why), 2) end
  if context < 0 then error("host: grep_context: context below 0", 2) end
  if value == nil then error(tostring(why), 2) end
--- The typed reads' way to sessions.db: one history call a statement.
local function history_run(sql: string): ({{string: Json.Value}}) | (nil, string)
  if got == nil then error("host: budget: " .. tostring(why), 2) end
  if reading == nil then error("host: budget: the agent answered " .. bad, 2) end
  if got == nil then error("host: provider_get: " .. tostring(why), 2) end
function Host.output(id: integer): string
  local function rows_of(query: string): {Host.Row}
    if rows == nil then error("host: output: " .. tostring(why):gsub("^host: history: ", ""), 3) end
    error("host: output: no output " .. tostring(id) .. " in sessions.db", 2)
      error("host: output: output " .. tostring(id) .. " changed as it was read", 2)
  if answer == nil then error(tostring(why), 2) end
  if not (answer is string) then error("host: use: the agent's reply is no text", 2) end
  if value == nil then error(tostring(why), 2) end
  if value == nil then error(tostring(why), 2) end
  if value == nil then error(tostring(why), 2) end
  if value == nil then error(tostring(why), 2) end
  if value == nil then error(tostring(why), 2) end
  if value == nil then error(tostring(why), 2) end
  if value == nil then error(tostring(why), 2) end
  if value == nil then error(tostring(why), 2) end
  if why ~= nil then error(tostring(why), 2) end
  if why ~= nil then error(tostring(why), 2) end
