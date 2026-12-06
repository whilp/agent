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
---     local ran = Host.bash("git status --short")
---     for line in ran.output:gmatch("[^\n]+") do print(line) end
---
--- Calls made from tasks of one run ([`Poll.run`]) are out at once, and the agent serves each as it can, so calls that
--- wait on a server overlap:
---
---     local got: {integer: string} = {}
---     Poll.run(function()
---       for i = 1, 3 do local _ = Poll.spawn(function() got[i] = notes.get({ id = i }).text end) end
---     end)
---
--- A repository is read and committed with [`Host.git_status`], [`Host.git_diff`], [`Host.git_log`], [`Host.git_add`],
--- [`Host.git_commit`] and [`Host.git_branch`], which run [`cosmic.git`]: no git program runs, and no hook or filter does. The sandbox
--- holds `.git` to read alone, so the agent's own process stages and commits for the snippet. A snippet does not
--- write the files of `.git`, by [`Host.write`] or any other way, so it sets no hook, filter or identity a git
--- program run later would obey:
---
---     Host.git_add({ "text.tl" })
---     print(Host.git_commit("text: note the trim rule"))
---
--- Where the agent's user set a GitHub credential, [`Host.git_push`] pushes HEAD to a branch of the origin and
--- [`Host.github_pr`] opens a draft pull request of it. The agent's own process does both, and the credential never
--- reaches the snippet:
---
---     Host.git_push("agent/trim")
---     print(Host.github_pr({ branch = "agent/trim", title = "Trim lines" }).url)
---
--- [`Host.git_fetch`] and [`Host.git_pull`] bring the origin's work in, the same way, with no git program, and
--- [`Host.github_comment`], [`Host.github_comments`] and [`Host.github_pr_state`] talk on a pull request and read how
--- it stands (its checks too):
---
---     Host.git_pull()
---     local pr = Host.github_pr_state(7)
---     for _, c in ipairs(pr.checks) do print(c.name, c.conclusion) end
---     Host.github_comment(7, "Fixed the failing test.")
---
--- What the agent spent is read from sessions.db by [`Host.usage`] (tokens and dollars, grouped by model, provider,
--- project, session or period) and [`Host.limits`] (the rate limits the last replies told); what a provider says is
--- spent and left, by [`Host.budget`] and [`Host.provider_get`], with the credential the agent holds:
---
---     for _, u in ipairs(Host.usage({ everywhere = true, by = { "model" } })) do print(u.model, u.cost) end
---     print(Host.budget("openrouter").balance)
---
--- [`Host.find`], [`Host.grep`] (regular expressions, [`cosmic.regex`]) and [`Host.lines`] are [`cosmic.shell`]'s calls, run in the snippet's own process,
--- raising where they fail. For the rest of what a command does (sed, wc, sort, uniq, sqlite3, sha256sum), a snippet
--- requires the module of the same work: [`cosmic.shell`], [`cosmic.sqlite`], [`cosmic.hash`]. A file is read with
--- [`Host.read`] and changed with [`Host.edit`] (exact text) or [`Host.write`] (the whole of it).
---
--- Outside a worker no agent replies, and each call raises so.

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

local record Host
  --- A row of [`Host.history`]: each column's name and its cell. An integer or a real is a number, NULL is
  --- [`Json.null`], and a text or a blob is a string, as UTF-8 ([`String.as_utf8`]). Two columns of one name are one:
  --- name each with `AS`.
  type Row = {string: Json.Value}

  --- What narrows a typed history call ([`Host.sessions`] and the rest): [`cosmic.agent.history`]'s Query.
  type Query = History.Query
  --- A session in brief, as [`Host.sessions`] lists it.
  type Session = History.Session
  --- A message in brief, as [`Host.messages`] lists it.
  type Message = History.Message
  --- A tool's run, as [`Host.calls`] lists it.
  type Call = History.Call
  --- One API request, as [`Host.requests`] lists it.
  type Request = History.Request
  --- What a group of requests used and cost, as [`Host.usage`] sums it.
  type Usage = History.Usage
  --- The rate limits a provider's newest reply told, as [`Host.limits`] reads them.
  type Limit = History.Limit
  --- What a provider's API says is spent and left, as [`Host.budget`] reads it ([`cosmic.agent.budget`]).
  type Reading = Budget.Reading
  --- What [`Host.budget`] asks Anthropic's cost of: `since`, `before`, `by`, `bucket`.
  type Ask = Budget.Ask
  --- A place [`Host.recall`] found.
  type Hit = History.Hit
  --- A file a run changed, as [`Host.changes`] lists it.
  type Change = History.Change

  --- What an MCP server replied for a call of one of its tools, as [`Host.tool`] reads it.
  record Result
    --- The text of its text blocks, one after another, each on lines of its own.
    text: string
    --- Its blocks, as the server gave them: a text one `{type = "text", text = ...}`.
    content: {{string: Json.Value}}
    --- Its `structuredContent`, where it gave one.
    structured?: Json.Value
  end

  --- A tool [`Host.search`] found.
  record Found
    --- The MCP server it is a tool of: `require("mcp." .. server)`.
    server: string
    --- Its name in that module.
    name: string
    --- Its name as the server lists it, which [`Host.describe`] and [`Host.mcp`] take.
    tool: string
    --- The start of its description, on one line.
    about: string
    --- The Teal of its function, with the records it takes and returns ([`Host.describe`]).
    teal: string
  end

  --- What [`Host.load`] read.
  record Loaded
    --- What was kept: nil for nothing.
    value?: Json.Value
  end

  --- What [`Host.restart`] starts the server on.
  record RestartOptions
    --- The absolute path of a tool to start again on (a copy is kept as a release); nil for the one running.
    tool?: string
    --- Start again on the checkout's changed `.tl` files laid over the tool that runs (`cosmic --overlay`), with no
    --- rebuild: about a second where a rebuild takes several. Not with `tool`.
    overlay?: boolean
  end

  --- How [`Host.bash`] runs a command.
  record BashOptions
    --- The most seconds it may run, 1 to 24 days; nil for no limit but the snippet's own.
    timeout?: integer
  end

  --- What a command of [`Host.bash`] did.
  record Ran
    --- What it wrote to standard output and standard error, as UTF-8: its last 16MB where it wrote more.
    output: string
    --- Whether it wrote more than `output` holds, so that its start was let go.
    cut: boolean
    --- Its exit status; nil where a signal ended it.
    code?: integer
    --- The signal that ended it; nil where it exited.
    signal?: integer
    --- Whether it exited 0, in its time.
    ok: boolean
    --- Whether it ran past its timeout, and was ended for it.
    timed_out: boolean
  end

  --- A branch [`Host.git_push`] pushed.
  record Pushed
    --- The branch: `agent/trim`.
    branch: string
    --- The commit it is at now.
    oid: string
  end

  --- A pull request [`Host.github_pr`] opens of a pushed branch.
  record NewPull
    --- The branch [`Host.git_push`] pushed.
    branch: string
    --- Its title.
    title: string
    --- Its description, in Markdown.
    body?: string
    --- The branch to merge into: the origin's default where nil.
    base?: string
    --- Whether it opens as a draft: true where nil.
    draft?: boolean
  end

  --- A pull request [`Host.github_pr`] opened.
  record Pull
    --- Its number: 1 for `#1`.
    number: integer
    --- Its page.
    url: string
  end

  --- A branch of the origin [`Host.git_fetch`] fetched, or [`Host.git_pull`] moved HEAD to.
  record Fetched
    --- The branch on the origin: `main`.
    branch: string
    --- The commit it is at, and `refs/remotes/origin/<branch>` now.
    oid: string
    --- How many objects came: 0 when the repository held them all.
    objects: integer
  end

  --- What [`Host.git_merge`] or [`Host.git_rebase`] did.
  record Merged
    --- HEAD's commit now.
    oid: string
    --- `up to date` (nothing to do), `fast-forward`, `merge` or `rebase`.
    result: string
    --- The commit merged or rebased onto: `refs/remotes/origin/<branch>` unless a branch was named.
    onto: string
  end

  --- A comment on a pull request's conversation, as [`Host.github_comments`] reads it.
  record Comment
    --- GitHub's id of it.
    id: integer
    --- Who wrote it: a login.
    author: string
    --- Its text, in Markdown.
    body: string
    --- When: `2026-11-28T20:00:00Z`.
    created_at: string
    --- Its place on the page.
    url: string
  end

  --- One check run on a pull request's head commit.
  record Check
    --- Its name: `test`.
    name: string
    --- `queued`, `in_progress` or `completed`.
    status: string
    --- Once completed: `success`, `failure` and the rest GitHub names.
    conclusion?: string
  end

  --- How a pull request stands, as [`Host.github_pr_state`] reads it.
  record PullState
    --- Its number.
    number: integer
    --- Its title.
    title: string
    --- `open` or `closed`.
    state: string
    --- Whether it is a draft.
    draft: boolean
    --- Whether it was merged.
    merged: boolean
    --- Whether it merges without a conflict; nil while GitHub works it out.
    mergeable?: boolean
    --- The branch with the changes.
    head: string
    --- The commit that branch is at.
    head_sha: string
    --- The branch it merges into.
    base: string
    --- Its page.
    url: string
    --- The check runs on `head_sha`: none where GitHub would not list them (then `checks_why` says why).
    checks: {Check}
    --- Why there are no checks, where GitHub refused to list them.
    checks_why?: string
  end

  --- How [`Host.grep`] reads its pattern: `re` a regular expression (RE2), `lua` a Lua pattern (`%d+`, `%(`), `plain` text.
  enum Syntax
    "re"
    "lua"
    "plain"
  end

  --- A line [`Host.grep`] found ([`Shell.Hit`]).
  --- One replacement of [`Host.edit`]: `old`, which the file holds once, becomes `new`.
  type Replacement = Edit.Replacement

  type Hit = Shell.Hit

  --- A line of [`Host.grep_context`]: a match, or (`context`) a line near one.
  record ContextHit
    --- The file, as the list given named it.
    path: string
    --- Its number, from 1.
    line: integer
    --- The line, without its newline (or a `\r` before one).
    text: string
    --- True for a line shown only as context, false for a line that holds the pattern.
    context: boolean
  end

  --- What [`Host.search`] found.
  record Searched
    --- The tools that fit, best first.
    found: {Found}
    --- Each server that could not list its tools, and why: its tools are not among those found.
    skipped: {string}
  end

  --- What [`Host.search`] looks in, and how much it returns.
  record SearchOptions
    --- The one server to search; nil for every server.
    server?: string
    --- The most tools it returns, 1 or more: 8 by default.
    limit?: integer
  end

  --- How a call reaches the agent, and its reply: what the worker connects ([`Host.connect`]).
  type Transport = function(name: string, args: Json.Value): (Json.Value) | (nil, Failure)

  --- A change Host.edit or Host.write made to the file `path`: the replacements of an edit, or the lines a write wrote.
  --- It is for a person to see what a snippet changed, not a record of every write: a snippet writes with Fs too.
  record Change
    --- The file, as the snippet named it.
    path: string
    --- An edit's replacements; nil for a write.
    edits?: {Replacement}
    --- How many lines a write wrote; nil for an edit.
    lines?: integer
  end

  --- What hears each change ([`Host.connect`]).
  type Noted = function(change: Host.Change)

  --- What checks the Teal text of a file: the checker's lines, none where it passes ([`Host.connect`]).
  type Checks = function(path: string, text: string): {string}
end

--- The way calls reach the agent; nil outside a worker.
local transport: Host.Transport? = nil

--- What hears each change Host.edit and Host.write make; nil outside a worker.
local noted: Host.Noted? = nil

--- What checks a file's text; nil outside a worker.
local checks: Host.Checks? = nil

--- Sends each later call by `through`, tells `changes` each file Host.edit and Host.write change, and checks a file
--- for [`Host.check`] by `check`: the worker calls it before it runs a snippet.
function Host.connect(through: Host.Transport, changes?: Host.Noted, check?: Host.Checks)
  transport = through
  noted = changes
  checks = check
end

--- The agent's reply to the call `name` with `args`, or why there is none: no agent, a call it does not serve, or
--- what the call failed with.
function Host.call(name: string, args: Json.Value): (Json.Value) | (nil, Failure)
  local through = transport
  if through == nil then
    return nil, Failure.new("host: no agent answers here: a snippet of cosmic agent's run tool reaches one")
  end
  return through(name, args)
end

--- The rows of one read-only SQLite statement on the agent's sessions.db (its tables are in
--- [`cosmic.agent.sessions`]; `?1` is the session's id), or why there are none. The agent replies with at most 512KB of JSON, and a
--- query of more fails: narrow it with LIMIT and OFFSET, or substr() for a long text.
local function history_of(query: string): ({Host.Row}) | (nil, Failure)
  local answer, why = Host.call("history", { query = query })
  if answer == nil then return nil, why end
  local list, list_why = Json.to_array(answer)
  if list == nil then
    return nil, Failure.new("host: history: the agent's reply is no list of rows: " .. tostring(list_why))
  end
  local rows: mut {Host.Row} = {}
  for _, item in ipairs(list) do
    local row, row_why = Json.to_object(item)
    if row == nil then
      return nil, Failure.new("host: history: a row of the agent's reply is no object: " .. tostring(row_why))
    end
    rows[#rows + 1] = row
  end
  return rows
end

--- The agent's reply to `name` with `args` as a list of objects, or why there is none.
local function objects(name: string, args: Json.Value): ({{string: Json.Value}}) | (nil, Failure)
  local answer, why = Host.call(name, args)
  if answer == nil then return nil, why end
  local list, list_why = Json.to_array(answer)
  if list == nil then
    return nil, Failure.new("host: " .. name .. ": the agent's reply is no list: " .. tostring(list_why))
  end
  local out: mut {{string: Json.Value}} = {}
  for _, item in ipairs(list) do
    local object, object_why = Json.to_object(item)
    if object == nil then
      return nil, Failure.new("host: " .. name .. ": an item of the agent's reply is no object: " .. tostring(object_why))
    end
    out[#out + 1] = object
  end
  return out
end

--- The MCP servers the agent was given: each one's `name`, `reached` ("sandboxed", "unsandboxed" or "http") and
--- `description` where the config gives one. None where it was given none.
local function servers_of(): ({{string: Json.Value}}) | (nil, Failure)
  return objects("mcp.servers", Json.null)
end

--- The tools the MCP server `server` offers, as it lists them: each one's `name`, `description`, `inputSchema` and
--- more. The first call to a server starts it.
local function tools_of(server: string): ({{string: Json.Value}}) | (nil, Failure)
  return objects("mcp.tools", { server = server })
end

--- What the MCP server `server` replied for the tool `tool` called with `arguments`: its `content` (a list of blocks, a text one
--- `{type = "text", text = ...}`), its `structuredContent` where it gives one, and `isError` true where the tool ran
--- and failed. A call the server refused, or one that got no reply, is a failure. The agent replies with at most 512KB.
local function mcp_of(server: string, tool: string, arguments?: {string: Json.Value}): ({string: Json.Value}) | (nil, Failure)
  local answer, why = Host.call("mcp.call", { server = server, tool = tool, arguments = arguments or {} })
  if answer == nil then return nil, why end
  local result, result_why = Json.to_object(answer)
  if result == nil then
    return nil, Failure.new("host: mcp.call: the agent's reply is no object: " .. tostring(result_why))
  end
  return result
end

--- `value` with each null member taken out, as the client reads a null: absent.
local function without_nulls(value: Json.Value): Json.Value
  local object = Json.object_of(value)
  if object ~= nil and not Json.is_array(object) then
    local out: mut {string: Json.Value} = {}
    for key, member in pairs(object) do
      if member ~= Json.null then out[key] = without_nulls(member) end
    end
    return out
  end
  local list = Json.array_of(value)
  if list ~= nil then
    local out: mut {Json.Value} = {}
    for i, item in ipairs(list) do
      out[i] = without_nulls(item)
    end
    return Json.array(out)
  end
  return value
end

--- What the MCP server `server` replied for the tool `tool` called with `arguments`, read: the text of its blocks, the blocks, and
--- its `structuredContent`. A tool that ran and failed (`isError`) is a failure, its text the message, as is a call the
--- server refused or one that got no reply. The functions of `require("mcp.<server>")` call it ([`cosmic.agent.mcp_module`]).
local function tool_of(server: string, tool: string, arguments?: {string: Json.Value}): (Host.Result) | (nil, Failure)
  local answer, why = mcp_of(server, tool, arguments)
  if answer == nil then return nil, why end
  local content: mut {{string: Json.Value}} = {}
  local texts: mut {string} = {}
  for _, item in ipairs(Json.array_of(answer["content"]) or {}) do
    local block = Json.object_of(item)
    if block ~= nil then
      content[#content + 1] = block
      local text = block["text"]
      if block["type"] == "text" and text is string then texts[#texts + 1] = text end
    end
  end
  local text = table.concat(texts, "\n")
  if answer["isError"] == true then
    return nil, Failure.new("mcp: " .. server .. "." .. tool .. ": " .. (if text ~= "" then text else "the tool failed" end))
  end
  local structured = answer["structuredContent"]
  if structured == nil then return { text = text, content = content } end
  return { text = text, content = content, structured = without_nulls(structured) }
end

--- The `structuredContent` the MCP server `server` replied for the tool `tool` called with `arguments`, its null members taken out,
--- as [`Host.tool`] calls it: for a tool that lists an `outputSchema`, which the client holds its result to. A result
--- with none is a failure.
local function structured_of(server: string, tool: string, arguments?: {string: Json.Value}): (Json.Value) | (nil, Failure)
  local result, why = tool_of(server, tool, arguments)
  if result == nil then return nil, why end
  local structured = result.structured
  if structured == nil then
    return nil, Failure.new("mcp: " .. server .. "." .. tool .. ": the tool answered no structuredContent")
  end
  return structured
end

--- How many bytes of a tool's description a found tool holds.
local ABOUT <const> = 160

--- `name` as words: each run of letters and digits, and each capital that begins a word within one (listIssues).
local function spoken(name: string): string
  local split = name:gsub("(%l)(%u)", "%1 %2"):gsub("[%p%s]+", " ")
  return split
end

--- The tools of the MCP servers that best fit `query`, best first, ranked by BM25 over each tool's name, description
--- and server, each word of the query matched as a stem or a word's start: a word in none is let go. A server that
--- cannot list its tools is passed over and named in `skipped`; the search fails where none could, or none is
--- configured. Each server it searches is started, as [`Host.tools`] starts it.
local function search_of(query: string, options?: Host.SearchOptions): (Host.Searched) | (nil, Failure)
  local words: mut {string} = {}
  -- What is no space and no ASCII punctuation is a word's, so a letter beyond ASCII stays one.
  for word in query:gmatch("[^%s%p]+") do
    words[#words + 1] = "\"" .. word .. "\"*"
  end
  if #words == 0 then return nil, Failure.new("host: search: the query has no word to look for") end
  local opts: Host.SearchOptions = options or {}
  local limit = opts.limit or 8
  if limit < 1 then
    return nil, Failure.new("host: search: limit is " .. tostring(limit) .. ", below 1")
  end
  local names: mut {string} = {}
  if opts.server ~= nil then
    names[1] = opts.server
  else
    local servers, why = servers_of()
    if servers == nil then return nil, why end
    for _, server in ipairs(servers) do
      local name = server["name"]
      if name is string then names[#names + 1] = name end
    end
    if #names == 0 then
      return nil, Failure.new("host: search: the agent was given no MCP server")
    end
  end
  local db, db_why = Sqlite.memory()
  if db == nil then return nil, Failure.new("host: search: " .. tostring(db_why)) end
  local made, made_why = db:exec("CREATE VIRTUAL TABLE tools USING fts5(name, description, server, " ..
      "tool UNINDEXED, fn UNINDEXED, about UNINDEXED, teal UNINDEXED, tokenize = 'porter unicode61')")
  if not made then return nil, Failure.new("host: search: " .. tostring(made_why)) end
  local skipped: mut {string} = {}
  -- TODO: keep each server's tools for the session, until it says they changed (notifications/tools/list_changed):
  -- each search lists every server's anew.
  for _, server in ipairs(names) do
    local tools, why = tools_of(server)
    if tools == nil then
      skipped[#skipped + 1] = server .. ": " .. tostring(why)
    else
      for _, fn in ipairs(McpModule.made(server, tools).functions) do
        local description = fn.description:gsub("%s+", " ")
        local about = if #description > ABOUT then String.cut(description, ABOUT - 3) .. "..." else description end
        local put, put_why = db:run("INSERT INTO tools (name, description, server, tool, fn, about, teal) " ..
            "VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7)", { { text = spoken(fn.tool) }, { text = description },
              { text = server }, { text = fn.tool }, { text = fn.name }, { text = about }, { text = fn.teal } })
        if not put then return nil, Failure.new("host: search: " .. tostring(put_why)) end
      end
    end
  end
  if #skipped == #names then
    return nil, Failure.new("host: search: no server listed its tools: " .. table.concat(skipped, "; "))
  end
  local rows, why = db:rows("SELECT server, tool, fn, about, teal FROM tools WHERE tools MATCH ?1 " ..
      "ORDER BY bm25(tools, 5.0, 1.0, 2.0) LIMIT ?2", { { text = table.concat(words, " OR ") }, { integer = limit } })
  if rows == nil then return nil, Failure.new("host: search: " .. tostring(why)) end
  local found: mut {Host.Found} = {}
  for _, row in ipairs(rows) do
    found[#found + 1] = { server = row:text(1), tool = row:text(2), name = row:text(3), about = row:text(4),
      teal = row:text(5) }
  end
  return { found = found, skipped = skipped }
end

--- The Teal of the one function of `require("mcp." .. server)` that calls the tool `tool`, named as the server lists
--- it or as the module does, with the records it takes and returns, as [`Host.declaration`] shows the whole module.
--- A plain string, to print: where there is none, it says why.
function Host.describe(server: string, tool: string): string
  local tools, why = tools_of(server)
  if tools == nil then return "host: describe: " .. tostring(why) end
  for _, fn in ipairs(McpModule.made(server, tools).functions) do
    if fn.tool == tool or fn.name == tool then return fn.teal end
  end
  return "host: describe: the server " .. Json.quote(server) .. " lists no tool " .. Json.quote(tool)
end

--- Keeps `value` under `key` for a later snippet of this session, in sessions.db, in place of what was kept there;
--- no value, or [`Json.null`], lets the key go. A session gone on with reads it again. Small values alone:
--- a key holds 256KB of JSON and a session 1MB; what is larger goes to a file.
local function store_of(key: string, value?: Json.Value): (true) | (nil, Failure)
  local _, why = Host.call("store.put", { key = key, value = if value == nil then Json.null else value end })
  if why ~= nil then return nil, why end
  return true
end

--- What [`Host.store`] kept under `key` in this session: its `value`, nil for nothing.
local function load_of(key: string): (Host.Loaded) | (nil, Failure)
  local value, why = Host.call("store.get", { key = key })
  if value == nil then return nil, why end
  if value == Json.null then return {} end
  return { value = value }
end

--- The most seconds [`Host.bash`] may be given: a wait's most ([`Poll.MOST_NS`]), 24 days.
local MOST_SECONDS <const> = 24 * 24 * 60 * 60

--- Runs `command` with bash, or sh where there is none, in the snippet's own sandbox and directory: what it wrote to standard output and standard error, together, and how it ended. A command that exits other
--- than 0 still gives a result, `ok` false; a call fails for a command that could not start, or for a timeout
--- outside 1 to 24 days. A command still running when the snippet ends ends with its worker.
local function bash_of(command: string, options?: Host.BashOptions): (Host.Ran) | (nil, Failure)
  local seconds = if options ~= nil then options.timeout else nil end
  if seconds ~= nil and (seconds < 1 or seconds > MOST_SECONDS) then
    return nil, Failure.new("host: bash: timeout is " .. tostring(seconds) .. ": give 1 to " ..
        String.counted(MOST_SECONDS, "second"))
  end
  local found, _ = Proc.find("bash")
  local res, why = Child.run({ found or "/bin/sh", "-c", command }, { stdin = "null", stdout = "capture",
    stderr = "stdout", timeout_ns = if seconds ~= nil then Clock.seconds(seconds) else Child.FOREVER end })
  if res == nil then return nil, Failure.new("host: bash: " .. tostring(why)) end
  return { output = String.as_utf8(res.stdout or ""), cut = res.truncated, code = res.code, signal = res.signal,
    ok = res.ok, timed_out = res.timed_out }
end

--- The modules of cosmic's library a snippet has no use for: the agent's own, and tooling's.
local TOOLING <const>: {string: boolean} = {
  agent = true, cli = true, coverage = true, doc = true, entrypoint = true, layout = true, project = true, removed = true,
  store = true, test = true,
}

--- The modules a snippet may require, from this binary's docs: a line each, `cosmic.<name>: ` and the start of what
--- it is for (its first clause, at most about 60 bytes), but the agent's own and tooling's. Some hold more under them (cosmic.web.route), which
--- [`Host.docs`] of the module names. A plain string, to print: where the docs cannot be read, it says why. `index`
--- stands in for the docs' index ([`Doc.index`]), for a test.
function Host.modules(index?: {Doc.Summary}): string
  local Docs = require("cosmic.doc")
  if index == nil then
    local Store = require("cosmic.store")
    -- The binary's own database alone, the last searched: a project's own would make the list differ by the project.
    local databases = Store.databases()
    local own = databases[#databases]
    if own == nil then return "host: modules: this binary holds no database" end
    local view, why = Docs.view({ own })
    if view == nil then return "host: modules: " .. tostring(why) end
    local read, index_why = Docs.index(view)
    if read == nil then return "host: modules: " .. tostring(index_why) end
    index = read
  end
  return Docs.library(index, TOOLING)
end

--- What `cosmic docs` prints of `query`, from this binary's docs: a module (`"cosmic.fs"`), a function
--- (`"Fs.read"`), or words to search for. A plain string, to print: where nothing is found, or the docs cannot be
--- read, it says so.
function Host.docs(query: string): string
  if query:match("%S") == nil then
    return "host: docs: name a module, a function or words to search for"
  end
  local Docs = require("cosmic.doc")
  local Store = require("cosmic.store")
  local view, why = Docs.view(Store.databases())
  if view == nil then return "host: docs: " .. tostring(why) end
  local text, text_why = Docs.text(view, query)
  if text == nil then return "host: docs: " .. tostring(text_why) end
  return text
end

-- The helpers below raise where they fail, so a snippet needs no assert: what raises ends the snippet, and the
-- error is what it gives back.

--- Raises `why` as the failure of the call `name`, at the snippet's line.
local function raise(name: string, why: Failure): never
  error("host: " .. name .. ": " .. tostring(why), 3)
end

--- Every file under `dir` ([`Shell.find`]); raises where `dir` cannot be walked.
function Host.find(dir: string, suffix?: string): mut {string}
  local found, why = Shell.find(dir, suffix)
  if found == nil then raise("find", why) end
  return found
end

--- The text of the file `path`, whole. Raises where it cannot be read.
function Host.read(path: string): string
  local text, why = Fs.read(path)
  if text == nil then error("host: read: " .. tostring(why), 2) end
  return text
end

--- The lines `first` to `last` (both counted from 1, inclusive; to the end of the file where `last` is nil) of the
--- file `path`, as a string of those lines joined by newlines, with no newline at the end. A range past the end
--- gives what is there (an empty string where nothing is); `first` below 1 or past `last` raises. Raises where `path`
--- cannot be read. It reads the middle of a file that a cut output would lose.
function Host.read_range(path: string, first: integer, last?: integer): string
  if first < 1 or (last ~= nil and last < first) then
    error("host: read_range: bad range " .. tostring(first) .. ".." .. tostring(last), 2)
  end
  local picked: mut {string} = {}
  for n, line in ipairs(Host.lines(path)) do
    if last ~= nil and n > last then break end
    if n >= first then picked[#picked + 1] = line end
  end
  return table.concat(picked, "\n")
end

--- Raises where `path` (or the file `file` a link at it names) is inside a `.git` directory: the agent changes a
--- repository through [`Host.git_add`] and [`Host.git_commit`], never by writing its files, so it cannot set a
--- hook, a filter or an identity (`.git/config`, `.git/hooks`) that a git program run later would obey. This
--- checks the names a call is given, as a tool does, and says why; under --sandbox write the sandbox holds `.git` to
--- read alone too.
local function refuse_git(verb: string, path: string, file: string)
  -- The directory the name reaches through its links too: `g/config` where `g` links to `.git`.
  local reached, _ = Fs.absolute(Fs.dirname(file))
  local names: mut {string} = { path, file }
  if reached ~= nil then names[#names + 1] = reached end
  for _, name in ipairs(names) do
    local parts: mut {string} = {}
    for part in name:gmatch("[^/]+") do
      if part == ".." then
        if #parts > 0 then parts[#parts] = nil end
      elseif part ~= "." then
        parts[#parts + 1] = part
      end
    end
    for _, part in ipairs(parts) do
      if part:lower() == ".git" then
        error("host: " .. verb .. ": " .. path .. " is inside .git, which Host.git_add and Host.git_commit change and " ..
            "a snippet does not write (no hooks, no config)", 3)
      end
    end
  end
end

--- The file a link at `path` names, through each link in turn, or `path` where it is none: so an edit changes what a
--- link names and leaves the link.
local function linked(path: string): string
  local at = path
  for _ = 1, 40 do
    local target, _ = Fs.readlink(at)
    if target == nil then return at end
    at = if target:sub(1, 1) == "/" then target else Fs.dirname(at) .. "/" .. target end
  end
  return at
end

--- Makes each of `edits` in the file `path` as [`Edit.file`] does, and tells the session's change list. Returns how many it
--- made; raises, naming the edit by its index in `edits` and how to fix it, where one does not match once, or the file
--- cannot be read or written, and then changes nothing.
---
---     Host.edit("notes.md", { { old = "teh", new = "the" }, { old = "## Todo", new = "## Done" } })
function Host.edit(path: string, edits: {Host.Replacement}): integer
  refuse_git("edit", path, linked(path))
  local made, why = Edit.file(path, edits)
  if made == nil then error("host: edit: " .. tostring(why), 2) end
  local hears = noted
  if hears ~= nil then
    -- A copy, so a list the snippet changes after the call shows what was written.
    local copy: mut {Host.Replacement} = {}
    for _, r in ipairs(edits) do
      copy[#copy + 1] = { old = r.old, new = r.new }
    end
    hears({ path = path, edits = copy })
  end
  return made
end

--- Checks the file `path` you wrote by its type, its extension in any case, and raises with what is wrong where it
--- does not pass, so that what follows in the snippet runs only for a file that passes; it runs no code. A `.tl` file
--- is checked as `cosmic fix` checks a file of its tree: it reads the modules a snippet may require, and tells the
--- checker's lines for each module of a tree it requires too. `.json` is one value ([`Json.check`]); `.jsonl` and
--- `.ndjson` a value a line ([`Json.decode_lines`]); `.csv` and `.tsv` records each as wide as the header
--- ([`Csv.table`]), where a header alone or no text passes. Each of those raises with the one reason its module gives.
--- A second argument names the type in place of the extension (`Host.check("out", "json")`: one of tl, json, jsonl,
--- ndjson, csv, tsv). It gives true where the file passes, and false, with nothing read, where its type has no check (print it: false means
--- not checked); a type named that is none of those raises. It raises too where the file cannot be read, or for `.tl` where no
--- checker is here (outside cosmic agent's worker). It is [`Check.file`], with the checker of the snippet's trees.
function Host.check(path: string, kind?: string): boolean
  if kind == nil and not Check.has(path) then return false end
  local _, why = Check.file(path, { teal = checks, kind = kind })
  if why ~= nil then error("host: " .. tostring(why), 2) end
  return true
end

--- What the agent's call `cosmic` ran (`cosmic <verb> <args>`), as [`Host.Ran`]; raises where it could not run.
local function cosmic_ran(verb: string, args: {string}): Host.Ran
  local words: mut {Json.Value} = {}
  for _, word in ipairs(args) do
    words[#words + 1] = word
  end
  local value, why = Host.call("cosmic", { verb = verb, args = Json.array(words) })
  if value == nil then error("host: " .. verb .. ": " .. tostring(why), 3) end
  local fields, _ = Json.to_object(value)
  local got: {string: Json.Value} = fields or {}
  local output = Json.string_of(got["output"]) or ""
  return { output = output, cut = got["cut"] == true, code = Json.integer_of(got["code"]),
    signal = Json.integer_of(got["signal"]), ok = got["ok"] == true, timed_out = got["timed_out"] == true }
end

--- Every place under `paths` (all of the tree where none) that refers to `symbol`, as `cosmic uses` finds them: a
--- name as declared (`Money.format`) or by its last part (`format`), or a file (`doc/a.md`), which only links name.
--- It reads what the checker resolved, not text, so a word in prose or a field of the same name elsewhere is no
--- use; a comment's link to it is. Each is a line of [`Host.grep`]'s shape, the file's line as `text`. None where
--- nothing refers to it; raises where the tree does not build. `uses` builds the tree first where no build has.
function Host.uses(symbol: string, paths?: {string}): mut {Host.Hit}
  local args: mut {string} = { symbol }
  for _, path in ipairs(paths or {}) do
    args[#args + 1] = path
  end
  local ran = cosmic_ran("uses", args)
  if ran.cut then error("host: uses: its answer was cut; name paths to narrow it", 2) end
  local hits: mut {Host.Hit} = {}
  local files: mut {string: {string}} = {}
  for line in ran.output:gmatch("[^\n]+") do
    local path, number = line:match("^([^:]+):(%d+): ")
    local at = if number ~= nil then math.tointeger(tonumber(number)) else nil end
    if path ~= nil and at ~= nil then
      local lines = files[path]
      if lines == nil then
        local read, _ = Shell.lines(path)
        lines = read or {}
        files[path] = lines
      end
      hits[#hits + 1] = { path = path, line = at, text = lines[at] or "" }
    end
  end
  -- It exits 1 saying "nothing refers to" where none does; anything else that is not ok is a failure.
  if not ran.ok and not (ran.code == 1 and ran.output:find("nothing refers to", 1, true) ~= nil) then
    error("host: uses: " .. ran.output, 2)
  end
  return hits
end

--- Each exported function under `paths` (all of the tree where none) that no code outside its own file uses, tests
--- left out, as `cosmic uses --unused` finds them: what could be local or dropped, as `Module.name` (`Text.center`),
--- in file and line order; raises where the tree does not build.
function Host.unused(paths?: {string}): mut {string}
  local args: mut {string} = { "--unused" }
  for _, path in ipairs(paths or {}) do
    args[#args + 1] = path
  end
  local ran = cosmic_ran("uses", args)
  if not ran.ok or ran.cut then error("host: unused: " .. ran.output, 2) end
  local names: mut {string} = {}
  for line in ran.output:gmatch("[^\n]+") do
    local name = line:match("^[^:]+:%d+: ([%w_.]+)$")
    if name ~= nil then names[#names + 1] = name end
  end
  return names
end

--- Renames `old`, a module's member or a record's field as [`Host.uses`] names it (`Money.format`,
--- `Invoice.Line.name`), to `new`, a bare name (`render`), as `cosmic fix --rename old=new` does: at its declaration, at
--- each place `uses` finds, and at each table key or write the checker refuses by the old name; then it lays out and
--- builds the tree. A line it could not tell apart is told in `output` and left. `ok` where the tree builds after.
function Host.rename(old: string, new: string): Host.Ran
  return cosmic_ran("fix", { "--rename", old .. "=" .. new })
end

--- The repository whose worktree holds the working directory; raises where there is none.
local function repo_here(verb: string): Git.Repo
  local repo, why = Git.open(".")
  if repo == nil then error("host: " .. verb .. ": " .. tostring(why), 3) end
  return repo
end

--- What `git status` reports of the repository here ([`Git.Status`]): the branch, `staged` (what a commit would
--- record), `unstaged`, `untracked` (ignore rules applied) and `filtered` (tracked files whose attributes ask for a
--- conversion this module does not run, which [`Host.git_add`] refuses). It runs no git program. Raises where the
--- directory is in no repository.
function Host.git_status(): Git.Status
  local status, why = repo_here("git_status"):status()
  if status == nil then error("host: git_status: " .. tostring(why), 2) end
  return status
end

--- The newest `limit` commits (all where none) from HEAD, or from the revision `from` (`main`, `HEAD~2`), newest first,
--- as [`Git.Commit`]: `oid`, `message`, `author.name`, `parents`. Raises where there is no such revision.
---
---     for _, c in ipairs(Host.git_log(10)) do
---       print(c.oid:sub(1, 7), c.message:match("[^\n]+") or "") -- git log -10 --oneline
---     end
function Host.git_log(limit?: integer, from?: string): {Git.Commit}
  local commits, why = repo_here("git_log"):log({ limit = limit, from = from })
  if commits == nil then error("host: git_log: " .. tostring(why), 2) end
  return commits
end

--- A unified diff of each changed file (those of `paths` where named: a file, or a directory for the changes under it;
--- each path is from the top of the worktree) of the working tree against HEAD, as `git diff HEAD` writes it
--- ([`Git.Repo.diff`]): new and deleted file modes, `index` lines, links, submodules, and a binary file as one
--- `Binary files` line. Untracked files are not in it (they are in `Host.git_status().untracked`). Raises where the
--- directory is in no repository.
function Host.git_diff(paths?: {string}): string
  local text, why = repo_here("git_diff"):diff(paths)
  if text == nil then error("host: git_diff: " .. tostring(why), 2) end
  return text
end

--- Stages `paths` (each from the top of the worktree: a file, a link, or a path deleted from the tree), as
--- `git add` does; a directory is refused (name its files), and so is a file whose attributes ask for a conversion
--- cosmic does not run (an LFS pattern, ident, a line-ending conversion of a file with a carriage return).
--- Raises where it refuses, and then stages nothing.
function Host.git_add(paths: {string})
  local _, why = Host.call("git.add", { paths = Json.array(paths) })
  if why ~= nil then error("host: git_add: " .. tostring(why), 2) end
end

--- Commits what is staged on top of HEAD, as `git commit -m message` does with no hook run, as the identity of the
--- repository's config (`user.name`, `user.email`); returns the new commit's oid. Raises where nothing is
--- staged or there is no identity.
function Host.git_commit(message: string): string
  local oid, why = Host.call("git.commit", { message = message })
  if not (oid is string) then
    error("host: git_commit: " .. (if why ~= nil then tostring(why) else "the agent answered no oid" end), 2)
  end
  return oid
end

--- Pushes HEAD to the branch `branch` of the origin on GitHub, which starts with the agent's branch prefix
--- (`agent/`): a new branch, or one moved forward from what this session pushed to it or fetched from it
--- ([`Host.git_fetch`]; HEAD must descend from that commit), never forced. Raises where it refuses, or where no
--- GitHub credential is set. A branch on the origin that this session neither pushed nor fetched is refused with
--- the advice to fetch it first; a branch that moved since is refused with "fetch and merge again".
function Host.git_push(branch: string): Host.Pushed
  local got, why = Host.call("git.push", { branch = branch })
  local fields, _ = Json.to_object(got)
  local name, oid = if fields ~= nil then fields["branch"] else nil end, if fields ~= nil then fields["oid"] else nil end
  if not (name is string) or not (oid is string) then
    error("host: git_push: " .. (if why ~= nil then tostring(why) else "the agent answered no branch" end), 2)
  end
  return { branch = name, oid = oid }
end

--- Starts a session in this one's project with `task` as its first prompt: its ref (`"web/3"`: its project's key and
--- its number), the name the person sees it by. It is a session of its own, which the person may open and talk to.
--- Only the sessions of `cosmic agent serve` start sessions; elsewhere it raises.
function Host.session_start(task: string): string
  local got, why = Host.call("session.start", { task = task })
  local fields, _ = Json.to_object(got)
  local ref = if fields ~= nil then fields["ref"] else nil end
  local given = if fields ~= nil then fields["id"] else nil end
  if ref is string and ref ~= "" then return ref end
  local id = if given is number then math.tointeger(given) else nil end
  if id == nil then
    error("host: session_start: " .. (if why ~= nil then tostring(why) else "the agent answered no id" end), 2)
  end
  return tostring(id)
end

--- The call's `config` field: `config` as a JSON object, or raises where it is not well formed.
local function config_args(config: Config.Settings, what: string): {string: Json.Value}
  local text, bad = Config.encode(config)
  if text == nil then error("host: " .. what .. ": " .. bad, 3) end
  local object, _ = Json.decode_object(text)
  return object or {}
end

--- Asks the person to change session `id`'s (its ref, `"web/2"`) config by `config` (the fields to change: model, effort, sandbox,
--- network, connect, grants, commands, modules, budget, mcp), saying why: the proposal's id. Nothing changes until
--- the person approves; their answer comes as a prompt that begins "[proposal #n]". Only the root asks; it raises
--- elsewhere, and where the config is not well formed or `id` is not a child of this session.
function Host.session_configure(id: History.Ref, config: Config.Settings, reason: string): integer
  local got, why = Host.call("session.configure", { id = id, config = config_args(config, "session_configure"), reason = reason })
  local fields, _ = Json.to_object(got)
  local given = if fields ~= nil then fields["id"] else nil end
  local made = if given is number then math.tointeger(given) else nil end
  if made == nil then
    error("host: session_configure: " .. (if why ~= nil then tostring(why) else "the agent answered no id" end), 2)
  end
  return made
end

--- Asks the person to start a child session with `task` as its first prompt and `config` (as [`Host.session_configure`]
--- takes it), saying why: the proposal's id. The session starts when the person approves, and its id comes as a
--- prompt that begins "[proposal #n]". Only the root asks.
function Host.session_propose(task: string, config: Config.Settings, reason: string): integer
  local got, why = Host.call("session.propose", { task = task, config = config_args(config, "session_propose"), reason = reason })
  local fields, _ = Json.to_object(got)
  local given = if fields ~= nil then fields["id"] else nil end
  local made = if given is number then math.tointeger(given) else nil end
  if made == nil then
    error("host: session_propose: " .. (if why ~= nil then tostring(why) else "the agent answered no id" end), 2)
  end
  return made
end

--- Asks the person to make a project named `name` ([`Host.projects`]), with its own meta session, saying why: the
--- proposal's id. The project is made when the person approves, and its id comes as a prompt that begins
--- "[proposal #n]". Only a meta session asks.
function Host.project_propose(name: string, reason: string): integer
  local got, why = Host.call("project.propose", { name = name, reason = reason })
  local fields, _ = Json.to_object(got)
  local given = if fields ~= nil then fields["id"] else nil end
  local made = if given is number then math.tointeger(given) else nil end
  if made == nil then
    error("host: project_propose: " .. (if why ~= nil then tostring(why) else "the agent answered no id" end), 2)
  end
  return made
end

--- Asks the person to restart the server, saying why: the proposal's id. Nothing restarts until the person approves;
--- then the server lets the turns in progress end, this one too, and starts again, and the page reconnects. The
--- answer comes as a prompt that begins "[proposal #n]". Where the server has no supervisor to start it again
--- (`serve` without `--restart-file`), approving fails and says so. Make it the last step of a turn.
---
--- With `opts.tool`, the absolute path of a tool you built (the checkout's own, after `bin/cosmic fix` and the
--- tests), the server starts again on that tool: approved, it checks the tool runs, keeps a copy as a release
--- (`serve --releases`) and makes it the one that runs, with the old one to roll back to. Without it, the server
--- starts again on the release it runs now.
---
--- With `opts.overlay`, the server starts again on the checkout's changed `.tl` files laid over the tool that runs,
--- with no rebuild (`cosmic --overlay`): approved, it compiles them, refuses a change that brings in an error, and
--- starts itself again in place. It checks less than a build: run `bin/cosmic fix` and the tests before a commit.
--- A change to the C core, a template or the build needs a rebuilt tool.
---
---     local id = Host.restart("the page's new search", { tool = built })  -- built: the tool's absolute path
---     local id = Host.restart("the /restart row's words", { overlay = true })
function Host.restart(reason: string, opts?: Host.RestartOptions): integer
  local tool = if opts ~= nil then opts.tool or "" else "" end
  if opts ~= nil and opts.overlay == true then
    if tool ~= "" then
      error("host: restart: overlay and tool are each a restart of their own", 2)
    end
    tool = "overlay"
  end
  local got, why = Host.call("serve.restart", { reason = reason, tool = tool })
  local fields, _ = Json.to_object(got)
  local given = if fields ~= nil then fields["id"] else nil end
  local made = if given is number then math.tointeger(given) else nil end
  if made == nil then
    error("host: restart: " .. (if why ~= nil then tostring(why) else "the agent answered no id" end), 2)
  end
  return made
end

--- Sends `text` to the meta session of project `id` ([`Host.projects`]) as its next prompt, which begins
--- "[from #<this session's ref>]", as [`Host.session_send`] does: so the projects work together. Only a meta session sends;
--- it raises where the project is this one, or has no meta session.
function Host.project_send(id: integer | string, text: string)
  local _, why = Host.call("project.send", { id = id, text = text })
  if why ~= nil then error("host: project_send: " .. tostring(why), 2) end
end

--- Names this session `name` (at most 120 bytes; blank lets its name go), as the person sees it in the page and its
--- palette; or, with `id` (its ref, `"web/2"`), another session of this project. Raises outside a tree of sessions.
function Host.session_rename(name: string, id?: History.Ref)
  local args: mut {string: Json.Value} = { name = name }
  if id ~= nil then args["id"] = id end
  local _, why = Host.call("session.rename", args)
  if why ~= nil then error("host: session_rename: " .. tostring(why), 2) end
end

--- Pins session `id` of this project (its ref, `"web/2"`) to the top of the project's session list, as the person's
--- /pin does; `on` false unpins it. The project's meta session is pinned always: it raises for that one.
function Host.session_pin(id: History.Ref, on?: boolean)
  local _, why = Host.call("session.pin", { id = id, on = on ~= false })
  if why ~= nil then error("host: session_pin: " .. tostring(why), 2) end
end

--- Archives session `id` of this project (its ref, `"web/2"`), as the person's /archive does: it leaves the lists and
--- search, and stops where it is idle; `on` false brings it back. It raises for this session and the meta session.
function Host.session_archive(id: History.Ref, on?: boolean)
  local _, why = Host.call("session.archive", { id = id, on = on ~= false })
  if why ~= nil then error("host: session_archive: " .. tostring(why), 2) end
end

--- Names project `id` ([`Host.projects`]: its key or id) `name`. Only a meta session renames a project.
function Host.project_rename(id: integer | string, name: string)
  local _, why = Host.call("project.rename", { id = id, name = name })
  if why ~= nil then error("host: project_rename: " .. tostring(why), 2) end
end

--- Archives project `id` ([`Host.projects`]: its key or id): it leaves the project list's live groups; `on` false
--- brings it back. The first project stays. Only a meta session archives a project.
function Host.project_archive(id: integer | string, on?: boolean)
  local _, why = Host.call("project.archive", { id = id, on = on ~= false })
  if why ~= nil then error("host: project_archive: " .. tostring(why), 2) end
end

--- Sends `text` to session `id` of this project (its ref, `"web/2"`) as its next prompt, which begins
--- "[from #<this session's ref>]": at once where it is idle, after its turn where it is working, started again where
--- it ended. Raises where `id` is not of this project.
function Host.session_send(id: History.Ref, text: string)
  local _, why = Host.call("session.send", { id = id, text = text })
  if why ~= nil then error("host: session_send: " .. tostring(why), 2) end
end

--- Opens the pull request `pull` on the origin on GitHub, a draft unless `draft` is false. Raises where it refuses,
--- or where no GitHub credential is set.
function Host.github_pr(pull: Host.NewPull): Host.Pull
  local args: mut {string: Json.Value} = { branch = pull.branch, title = pull.title }
  if pull.body ~= nil then args["body"] = pull.body end
  if pull.base ~= nil then args["base"] = pull.base end
  if pull.draft ~= nil then args["draft"] = pull.draft end
  local got, why = Host.call("github.pr", args)
  local fields, _ = Json.to_object(got)
  local number, url = if fields ~= nil then fields["number"] else nil end, if fields ~= nil then fields["url"] else nil end
  if not (number is integer) or not (url is string) then
    error("host: github_pr: " .. (if why ~= nil then tostring(why) else "the agent answered no pull request" end), 2)
  end
  return { number = number, url = url }
end

--- The fields of `got`, a call's answer, or raises naming `what` and `why`.
local function answered(got: Json.Value?, why: Failure?, what: string): {string: Json.Value}
  local fields, _ = Json.to_object(got)
  if fields == nil then
    error("host: " .. what .. ": " .. (if why ~= nil then tostring(why) else "the agent answered nothing" end), 3)
  end
  return fields
end

local function fetched(got: Json.Value?, why: Failure?, what: string): Host.Fetched
  local fields = answered(got, why, what)
  local branch, oid, count = fields["branch"], fields["oid"], fields["objects"]
  if not (branch is string) or not (oid is string) or not (count is integer) then
    error("host: " .. what .. ": the agent answered no branch", 3)
  end
  return { branch = branch, oid = oid, objects = count }
end

--- Fetches the branch `branch` of the origin on GitHub (the origin's default where nil) to
--- `refs/remotes/origin/<branch>`, by the agent's own process, with no git program. Raises where it refuses, or
--- where no GitHub credential is set.
function Host.git_fetch(branch?: string): Host.Fetched
  local args: {string: Json.Value} = if branch ~= nil then { branch = branch } else {} end
  local got, why = Host.call("git.fetch", args)
  return fetched(got, why, "git_fetch")
end

--- Fetches the branch `branch` of the origin (HEAD's branch's name where nil) and moves HEAD's branch, the index
--- and the files forward to it, as `git pull --ff-only` does. Raises where HEAD is not behind it, where a tracked
--- file has changes or an untracked one is in the way, or where no GitHub credential is set.
function Host.git_pull(branch?: string): Host.Fetched
  local args: {string: Json.Value} = if branch ~= nil then { branch = branch } else {} end
  local got, why = Host.call("git.pull", args)
  return fetched(got, why, "git_pull")
end

--- Adds `body` (Markdown) to the conversation of pull request `number` on the origin: the comment's page.
function Host.github_comment(number: integer, body: string): string
  local got, why = Host.call("github.comment", { number = number, body = body })
  local fields = answered(got, why, "github_comment")
  local url = fields["url"]
  if not (url is string) then error("host: github_comment: the agent answered no comment", 2) end
  return url
end

--- The conversation of pull request `number` on the origin, oldest first: the first 100 comments.
function Host.github_comments(number: integer): {Host.Comment}
  local got, why = Host.call("github.comments", { number = number })
  local listed, _ = Json.to_array(got)
  if listed == nil then
    error("host: github_comments: " .. (if why ~= nil then tostring(why) else "the agent answered no list" end), 2)
  end
  local out: mut {Host.Comment} = {}
  for _, value in ipairs(listed) do
    local c, _ = Json.to_object(value)
    local id, author, body, at, url = c and c["id"], c and c["author"], c and c["body"], c and c["created_at"],
      c and c["url"]
    if id is integer and author is string and body is string and at is string and url is string then
      out[#out + 1] = { id = id, author = author, body = body, created_at = at, url = url }
    end
  end
  return out
end

--- How pull request `number` on the origin stands: open or closed, merged, mergeable, and the checks on its head.
function Host.github_pr_state(number: integer): Host.PullState
  local got, why = Host.call("github.pr_state", { number = number })
  local f = answered(got, why, "github_pr_state")
  local n, title, state, head, sha, base, url = f["number"], f["title"], f["state"], f["head"], f["head_sha"],
    f["base"], f["url"]
  if not (n is integer) or not (title is string) or not (state is string) or not (head is string) or
      not (sha is string) or not (base is string) or not (url is string) then
    error("host: github_pr_state: the agent answered no pull request", 2)
  end
  local runs: mut {Host.Check} = {}
  local listed, _ = Json.to_array(f["checks"])
  for _, value in ipairs(listed or {}) do
    local c, _ = Json.to_object(value)
    local name, status, conclusion = c and c["name"], c and c["status"], c and c["conclusion"]
    if name is string and status is string then
      runs[#runs + 1] = { name = name, status = status,
        conclusion = if conclusion is string then conclusion else nil end }
    end
  end
  local mergeable, checks_why = f["mergeable"], f["checks_why"]
  return { number = n, title = title, state = state, draft = f["draft"] == true, merged = f["merged"] == true,
    mergeable = if mergeable is boolean then mergeable else nil end, head = head, head_sha = sha, base = base,
    url = url, checks = runs, checks_why = if checks_why is string then checks_why else nil end }
end

--- Makes the branch `name` at HEAD's commit and moves HEAD to it, as `git switch -c name` does: the files and what is
--- staged stay as they are, and the next [`Host.git_commit`] lands on it. Raises where the branch exists, git would
--- refuse the name, or HEAD has no commit yet.
function Host.git_branch(name: string)
  local _, why = Host.call("git.branch", { name = name })
  if why ~= nil then error("host: git_branch: " .. tostring(why), 2) end
end

local function merged(got: Json.Value?, why: Failure?, what: string): Host.Merged
  local fields = answered(got, why, what)
  local oid, result, named = fields["oid"], fields["result"], fields["onto"]
  if not (oid is string) or not (result is string) or not (named is string) then
    error("host: " .. what .. ": the agent answered no commit", 3)
  end
  return { oid = oid, result = result, onto = named }
end

--- Merges the commit `rev` names (`refs/remotes/origin/<HEAD's branch>`, which [`Host.git_fetch`] fetched, where
--- nil) into HEAD, as `git merge` does, by the agent's own process with no git program: the files both sides changed
--- are merged as [`Merge.three`] does, added and deleted files and mode changes are taken, and the merge commit
--- (two parents, the message `Merge <rev>`) is written with the index and the files. Where HEAD is behind it
--- fast-forwards, where it has `rev` already the result is `up to date`. It raises, and changes nothing, where a
--- tracked file has changes (commit them first), an untracked file is in the way, a submodule changes, or the sides
--- conflict (the message lists the paths: change one side, or merge by hand with [`Merge.three`]).
---
---     Host.git_fetch()
---     print(Host.git_merge().result)
function Host.git_merge(rev?: string): Host.Merged
  local args: {string: Json.Value} = if rev ~= nil then { rev = rev } else {} end
  local got, why = Host.call("git.merge", args)
  return merged(got, why, "git_merge")
end

--- Replays the commits HEAD has and `onto` (`refs/remotes/origin/<HEAD's branch>` where nil) lacks on top of it, as
--- `git rebase` does, each with its author and message, and moves HEAD's branch to the last: what a branch others
--- push to needs before its own push. A commit already in `onto` is dropped. It raises, and changes nothing, on what
--- [`Host.git_merge`] refuses, where a commit conflicts (the message names it and the paths) or where HEAD's
--- commits include a merge. The branch moves only at the end, so a refusal leaves it and the files as they were.
---
---     Host.git_fetch()
---     print(Host.git_rebase().result)
function Host.git_rebase(onto?: string): Host.Merged
  local args: {string: Json.Value} = if onto ~= nil then { rev = onto } else {} end
  local got, why = Host.call("git.rebase", args)
  return merged(got, why, "git_rebase")
end

--- Runs the tests of `paths` (the test files, or the directories that hold them; the whole tree where none), as
--- `cosmic test` runs them, in the snippet's sandbox: what it printed, and `ok` where every test passed. It runs
--- with commands or without, as only cosmic itself may run.
function Host.test(paths?: {string}): Host.Ran
  local ran = cosmic_ran("test", paths or {})
  return ran
end

--- The lines of the file `path` ([`Shell.lines`]); raises where it cannot be read.
function Host.lines(path: string): mut {string}
  local lines, why = Shell.lines(path)
  if lines == nil then raise("lines", why) end
  return lines
end

--- Writes `text` to the file `path`, in place of what it held, as `>` does; a list of lines is written one a line, each ending
--- in a newline. It writes text: where the text is not UTF-8 (a raw digest, say), it raises naming the first byte that
--- is not, and writes nothing; Fs.write writes any bytes. A directory the path needs and lacks is made. Raises too where it cannot be
--- written.
function Host.write(path: string, text: string | {string})
  refuse_git("write", path, linked(path))
  local body = if text is string then text elseif #text == 0 then "" else table.concat(text, "\n") .. "\n" end
  local _, bad = utf8.len(body)
  if bad ~= nil then
    error("host: write: " .. path .. ": byte " .. tostring(bad) .. " is not UTF-8 text, so nothing is written (a digest " ..
        "from Hash.sha256 is raw bytes: Hash.hex_sha256 spells it as sha256sum does; Fs.write writes bytes)", 2)
  end
  local parent = path:match("^(.+)/[^/]+$")
  if parent ~= nil and Fs.stat(parent) == nil then
    local made, made_why = Fs.mkdirs(parent)
    if not made then error("host: write: " .. tostring(made_why), 2) end
  end
  local ok, why = Fs.write(path, body)
  if not ok then error("host: write: " .. tostring(why), 2) end
  local hears = noted
  if hears ~= nil then
    local _, newlines = body:gsub("\n", "")
    hears({ path = path, lines = newlines + (if body ~= "" and body:sub(-1) ~= "\n" then 1 else 0 end) })
  end
end

--- The lines of `paths` that hold `pattern`, read by `syntax` ([`Host.Syntax`]; "re" unless given): a regular expression
--- ([`cosmic.regex`]'s syntax, which is RE2's: `\d`, `\bword\b`, `a|b`, `(?i)`), "lua" a Lua pattern (`%d+`, `%(`), or
--- "plain" text, as `grep -nP` finds them: in the order of `paths`, then of lines. A line is searched without its
--- newline or a `\r` before it, so `^` and `$` hold at its ends. Raises where a file cannot be read or the pattern is
--- malformed.
function Host.grep(pattern: string, paths: {string}, syntax?: Host.Syntax): mut {Host.Hit}
  if syntax == "plain" then
    local hits, why = Shell.grep(pattern, paths, true)
    if hits == nil then raise("grep", why) end
    return hits
  end
  local out: mut {Host.Hit} = {}
  if syntax == "lua" then
    local checked, bad = pcall(function(): boolean
      local _ = ("").find("", pattern)
      return true
    end)
    if not checked then raise("grep", Failure.new(pattern .. ": " .. tostring(bad))) end
    for _, path in ipairs(paths) do
      local lines, why = Shell.lines(path)
      if lines == nil then raise("grep", why) end
      for i, held in ipairs(lines) do
        if held:find(pattern) ~= nil then out[#out + 1] = { path = path, line = i, text = held } end
      end
    end
    return out
  end
  local compiled, bad = Regex.compile(pattern)
  if compiled == nil then raise("grep", Failure.new(pattern .. ": " .. tostring(bad))) end
  for _, path in ipairs(paths) do
    local lines, why = Shell.lines(path)
    if lines == nil then raise("grep", why) end
    for i, held in ipairs(lines) do
      if compiled:test(held) then out[#out + 1] = { path = path, line = i, text = held } end
    end
  end
  return out
end

--- Like [`Host.grep`], with the `context` lines before and after each match too, each as a hit whose `context` is
--- true. A line is listed once, where the contexts of two matches overlap; the lines come in the order of `paths`, then
--- of lines. Raises as [`Host.grep`] does, and where `context` is below 0.
function Host.grep_context(pattern: string, paths: {string}, context: integer, syntax?: Host.Syntax): mut {Host.ContextHit}
  if context < 0 then error("host: grep_context: context below 0", 2) end
  local out: mut {Host.ContextHit} = {}
  for _, path in ipairs(paths) do
    local found = Host.grep(pattern, { path }, syntax)
    if #found > 0 then
      local matched: mut {integer: boolean} = {}
      for _, h in ipairs(found) do
        matched[h.line] = true
      end
      local lines = Host.lines(path)
      local reach = 0
      for _, h in ipairs(found) do
        local from = math.max(h.line - context, reach + 1)
        local to = math.min(h.line + context, #lines)
        for n = from, to do
          out[#out + 1] = { path = path, line = n, text = lines[n] or "", context = matched[n] == nil }
        end
        if to > reach then reach = to end
      end
    end
  end
  return out
end

--- `value` as text to read, whatever its type: a record (a git status, a log's commit, a session's message) is a
--- table, and `print` of one gives only an address. Its fields come as indented JSON, in key order; where it holds
--- what JSON cannot say (a function), `tostring` of it.
function Host.show(value: any): string
  local text, _ = Json.encode_any(value, { layout = "fractured" })
  if text == nil then return tostring(value) end
  return text
end

--- The Teal of `require("mcp." .. server)`: the records and functions a snippet calls the server's tools by
--- ([`cosmic.agent.mcp_module`]). A plain string, to print: where there is none, it says why.
function Host.declaration(server: string): string
  local tools, why = tools_of(server)
  if tools == nil then return "host: declaration: " .. tostring(why) end
  return McpModule.made(server, tools).teal
end

--- The rows of one read-only SQLite statement on the agent's sessions.db, whose tables [`cosmic.agent.sessions`]
--- names (`?1` is the session's id); at most 512KB of JSON, so narrow a large one with LIMIT and OFFSET. Raises where it fails, as "host: ...".
function Host.history(query: string): {Host.Row}
  local value, why = history_of(query)
  if value == nil then error(tostring(why), 2) end
  return value
end

--- The typed reads' way to sessions.db: one history call a statement.
local function history_run(sql: string): ({{string: Json.Value}}) | (nil, string)
  local rows, why = history_of(sql)
  if rows == nil then return nil, (tostring(why):gsub("^host: history: ", "")) end
  return rows
end

--- Every session's history, typed ([`cosmic.agent.history`]): sessions, newest first, a page of 20 by default, those
--- not archived unless `q` says (`{parent = 0}` lists this session's children; `{text = "..."}`, those whose messages
--- hold it). Each text is cut to 200 bytes; the page's `next` is the cursor of the next (`q.after`). Raises where it
--- fails, as "host: history: ...".
---
---     for _, s in ipairs(Host.sessions({ tree = 0 }).items) do print(Host.brief(s)) end
function Host.sessions(q?: Host.Query): History.Sessions
  return History.sessions(history_run, q)
end

--- Messages in brief, in order (`newest = true`: newest first): of `q.session` (0: this one) or `q.tree`, of a
--- `role` or `kind` (`prompt`, `reply`, `results`, `report`, `from`), or holding `text`. [`Host.message`] reads one
--- whole.
function Host.messages(q?: Host.Query): History.Messages
  return History.messages(history_run, q)
end

--- Message `seq` of session `session` (0: this one), whole, as typed pieces (text, thinking, tool_use,
--- tool_result).
function Host.message(session: History.Ref, seq: integer): Sessions.Message
  return History.message(history_run, session, seq)
end

--- Tools' runs, newest first: each one's code and the start of its output, cut, and the output's id for
--- [`Host.output`]; `q.error = true` for those that failed, `q.text` for those whose output holds it, `q.path` for
--- those that changed a file.
function Host.calls(q?: Host.Query): History.Calls
  return History.calls(history_run, q)
end

--- Recorded API requests, newest first: `session` (0: this one), `tree`, `limit`, `after`.
--- For cache usage: `cache_read` is the provider's cached input; `cache_write_5m` and `cache_write_1h`
--- are newly cached input; `context` includes those and `input_tokens`. Compare adjacent requests in a
--- session to see reuse. `system` identifies stored system text; `shape` identifies the body apart from messages,
--- system and diagnostics, NOT the raw outbound request or the provider's cache key.
---
---     for _, r in ipairs(Host.requests({ session = 0 }).items) do
---       print(r.id, r.model, r.cache_read or 0, r.cache_write_5m or 0, r.context or 0)
---     end
function Host.requests(q?: Host.Query): History.Requests
  return History.requests(history_run, q)
end

--- What the agent's requests used and cost, summed from sessions.db: `q.by` groups them by `model`, `provider`
--- (`anthropic`, `openrouter`), `project`, `session` and one of `hour`, `day`, `week`, `month` (UTC); `since` and
--- `before` (Unix seconds) bound when they began. Of this session's project unless `q` names a `session`, `tree`,
--- `project` or `everywhere = true`. `cost` is at the prices the agent knows (OpenRouter's own for its models);
--- `unpriced` counts requests of a model with no known price. No `by`: one row of the whole.
---
---     for _, u in ipairs(Host.usage({ everywhere = true, by = { "provider", "model", "day" } })) do
---       print(u.period, u.provider, u.model, u.requests, u.output_tokens, string.format("$%.2f", u.cost))
---     end
function Host.usage(q?: Host.Query): {History.Usage}
  return History.usage(history_run, q)
end

--- The rate limits each provider's newest reply told (its `*ratelimit*` and `retry-after` headers, kept in
--- sessions.db), of every project: for Anthropic through an API key, the requests and tokens left and when they
--- reset; through a sign-in token, the subscription's share used in its windows (`...-unified-5h-utilization`).
function Host.limits(): {History.Limit}
  return History.limits(history_run)
end

--- What `provider`'s own API says of what is spent and what is left, read by the agent with the credential it holds
--- (which never reaches the snippet). `openrouter`: the key's spend, limit and what is left, and the account's
--- credits and balance. `anthropic`: with an Admin API key (ANTHROPIC_ADMIN_KEY), the organization's cost in USD
--- over `ask` (`since` and `before`, Unix seconds: this month by default; `by`, such as `{"model"}`; `bucket`
--- `1d`), a day behind at most; with any other connection none, as `note` says. Every reading says what the
--- provider `exposes` and how the agent is connected. Raises where the call fails.
---
---     local r = Host.budget("openrouter")
---     print(r.connection, r.balance, r.left, r.note)
---     local a = Host.budget("anthropic", { by = { "model" } })
---     for _, row in ipairs(a.rows or {}) do print(row.group["model"], row.cost) end
function Host.budget(provider: string, ask?: Budget.Ask): Budget.Reading
  local args: mut {string: Json.Value} = { provider = provider }
  if ask ~= nil then
    local since, before, bucket = ask.since, ask.before, ask.bucket
    if since ~= nil then args["since"] = since end
    if before ~= nil then args["before"] = before end
    if bucket ~= nil then args["bucket"] = bucket end
    local by: mut {Json.Value} = {}
    for _, name in ipairs(ask.by or {}) do
      by[#by + 1] = name
    end
    if #by > 0 then args["by"] = Json.array(by) end
  end
  local got, why = Host.call("budget", args)
  if got == nil then error("host: budget: " .. tostring(why), 2) end
  local reading, bad = Budget.reading_of(got)
  if reading == nil then error("host: budget: the agent answered " .. bad, 2) end
  return reading
end

--- One read-only GET of `provider`'s usage API, as the provider replies (decoded JSON), with the credential the agent
--- holds: for what [`Host.budget`] does not ask. `anthropic` takes the Admin API's
--- `/v1/organizations/analytics/usage` and `.../analytics/cost` (with their query, such as
--- `?starting_at=2026-11-01T00:00:00Z&group_by[]=model`), `usage_report/`, `cost_report`, `rate_limits` and
--- `spend_limits`; `openrouter` takes `/key`, `/credits`, `/activity` and `/generation?id=`. Raises where it fails.
function Host.provider_get(provider: string, path: string): Json.Value
  local got, why = Host.call("provider.get", { provider = provider, path = path })
  if got == nil then error("host: provider_get: " .. tostring(why), 2) end
  return got
end

--- Why a call of the agent answered `got` (not what was wanted): its failure `why`, else `what`.
local function failed(why: Failure?, what: string): string
  return if why ~= nil then tostring(why) else what end
end

--- The herdr terminals of this machine, as `hc ls --json` lists them: each with its address (`t7`), name, state
--- ("live" or "finished"), its parent's address where another terminal started it, and where it shows ("space / tab").
--- Only a chat that runs in herdr has them: it raises elsewhere.
function Host.terminals(): Json.Value
  local none: {string: Json.Value} = {}
  local got, why = Host.call("terminal.list", none)
  if got == nil then error("host: terminals: " .. failed(why, "the agent answered nothing"), 2) end
  return got
end

--- What herdr terminal `address` (`t7`, or its name) shows: its screen, and `lines` lines of history above it (none
--- where nil). Raises outside herdr.
function Host.terminal_read(address: string, lines?: integer): string
  local args: mut {string: Json.Value} = { terminal = address }
  if lines ~= nil then args["lines"] = lines end
  local got, why = Host.call("terminal.read", args)
  if not (got is string) then
    error("host: terminal_read: " .. failed(why, "the agent answered no text"), 2)
  end
  return got
end

--- Starts a helper: a cosmic chat in a herdr terminal of its own, a child of this one, whose first prompt is `task`
--- (it sees none of this conversation, so give it all it needs); `name` names its terminal (1-32 of a-z 0-9 - _).
--- Its address, which [`Host.terminal_send`], [`Host.terminal_read`] and [`Host.terminal_wait`] take. herdr types a
--- note into this chat when a helper ends its turn or exits. Raises outside herdr.
function Host.terminal_start(task: string, name?: string): string
  local args: mut {string: Json.Value} = { task = task }
  if name ~= nil then args["name"] = name end
  local got, why = Host.call("terminal.start", args)
  if not (got is string) then
    error("host: terminal_start: " .. failed(why, "the agent answered no address"), 2)
  end
  return got
end

--- Types `text` into helper `address` as one prompt (a bracketed paste, then Enter). Only this chat's own helpers
--- ([`Host.terminal_start`]) take one. Raises outside herdr.
function Host.terminal_send(address: string, text: string)
  local _, why = Host.call("terminal.send", { terminal = address, text = text })
  if why ~= nil then error("host: terminal_send: " .. tostring(why), 2) end
end

--- Waits, at most `seconds` (60 where nil, 600 at most), until terminal `address` stops working: its status then
--- ("idle", "done", "blocked", "error"), "finished" where it exited, or "working" where the time ran out. Raises
--- outside herdr.
function Host.terminal_wait(address: string, seconds?: number): string
  local args: mut {string: Json.Value} = { terminal = address }
  if seconds ~= nil then args["seconds"] = seconds end
  local got, why = Host.call("terminal.wait", args)
  if not (got is string) then
    error("host: terminal_wait: " .. failed(why, "the agent answered no status"), 2)
  end
  return got
end

--- Runs `hc` (herdr-core's command line) with `args` (`{"ls"}`, `{"run", "--bg", "--", "make", "test"}`): what it
--- printed (`output`) and its exit status (`code`, `ok`), as [`Host.bash`]'s. Only a chat whose runs may run any
--- program (started with --commands, or --sandbox off) has it, since hc runs programs outside the sandbox; it raises
--- elsewhere, and outside herdr.
function Host.hc(args: {string}): Host.Ran
  local words: mut {Json.Value} = {}
  for i, word in ipairs(args) do
    words[i] = word
  end
  local got, why = Host.call("terminal.hc", { args = Json.array(words) })
  local fields, _ = Json.to_object(got)
  if fields == nil then error("host: hc: " .. failed(why, "the agent answered nothing"), 2) end
  local output, given = fields["output"], fields["code"]
  local code = if given is number then math.tointeger(given) or 1 else 1 end
  return { output = if output is string then output else "" end, cut = false, code = code, ok = code == 0,
    timed_out = false }
end

--- Where `text` (3 characters or more) was said or seen, newest first: messages' words and tools' outputs, less
--- the runs that read history; `q.kind = "reply"` (or another message kind) for what was said, `"output"` for
--- what tools gave.
function Host.recall(text: string, q?: Host.Query): History.Hits
  return History.search(history_run, text, q)
end

--- The files runs changed through Host.edit and Host.write, newest first; `q.path` for one file (as named, or the
--- end of a path).
function Host.changes(q?: Host.Query): History.Changes
  return History.changes(history_run, q)
end

--- Session `s` on one line, `#12 name (child of #1)  41 messages  $0.82  "first prompt"`: a page of them prints in a
--- few KB.
function Host.brief(s: Host.Session): string
  return History.line(s)
end

--- The projects, the first first (those archived too where `all`): {id, name, archived, sessions, active?, here}, here
--- true for this session's. A typed history call reads this session's project alone unless q names another
--- (`{project = id}`), `{everywhere = true}`, or a session, tree or parent.
---
---     for _, p in ipairs(Host.projects()) do print(p.id, p.name, p.sessions) end
function Host.projects(all?: boolean): {History.Project}
  return History.projects(history_run, all)
end

--- The children of session `id` (by default the root of this session's tree), archived or not, newest first.
function Host.children(id?: integer, q?: Host.Query): History.Sessions
  return History.children(history_run, id, q)
end

--- The characters of a kept output one history call reads: JSON takes a control character as six bytes, so a part
--- stays within the 512KB a reply holds.
local OUTPUT_PART <const> = 64 * 1024

--- The text kept of output `id` of sessions.db, which the note atop a cut output names ("kept as output 17"): what
--- the tool's call gave, but for a run output past 64KB, of which its first 16KB and last 48KB are kept; bytes that
--- are not UTF-8 come back replaced. It reads any session's outputs, as Host.history does: a forked session's notes
--- name the outputs of the session it was copied from. Raises where it fails, as "host: output: ...".
function Host.output(id: integer): string
  local function rows_of(query: string): {Host.Row}
    local rows, why = history_of(query)
    if rows == nil then error("host: output: " .. tostring(why):gsub("^host: history: ", ""), 3) end
    return rows
  end
  local sized = rows_of("SELECT length(text) AS n FROM outputs WHERE id = " .. tostring(id))[1]
  local n = if sized ~= nil then sized["n"] else nil end
  if not (n is integer) then
    error("host: output: no output " .. tostring(id) .. " in sessions.db", 2)
  end
  local parts: mut {string} = {}
  for start = 1, n, OUTPUT_PART do
    local row = rows_of("SELECT substr(text, " .. tostring(start) .. ", " .. tostring(OUTPUT_PART) ..
        ") AS part FROM outputs WHERE id = " .. tostring(id))[1]
    local part = if row ~= nil then row["part"] else nil end
    if not (part is string) then
      error("host: output: output " .. tostring(id) .. " changed as it was read", 2)
    end
    parts[#parts + 1] = part
  end
  return table.concat(parts)
end

--- What the agent's tool `name` returns for `input`, as the model would call it: its text. Only a tool code may call
--- is called (`callers` "code" or "both", cosmic.agent.tools), under the agent's `before` and `after` as a call by
--- code. Raises where the call is refused or the tool's result is an error, as "host: use: ...".
function Host.use(name: string, input?: {string: Json.Value}): string
  local none: {string: Json.Value} = {}
  local answer, why = Host.call("use", { name = name, input = input or none })
  if answer == nil then error(tostring(why), 2) end
  if not (answer is string) then error("host: use: the agent's reply is no text", 2) end
  return answer
end

--- The MCP servers the agent was given: each one's `name`, `reached`, and `description` where the config gives
--- one; none where it was given none. Raises where it fails, as "host: ...".
function Host.servers(): {{string: Json.Value}}
  local value, why = servers_of()
  if value == nil then error(tostring(why), 2) end
  return value
end

--- The tools the MCP server `server` offers, as it lists them; the first call to a server starts it. Raises where it fails, as "host: ...".
function Host.tools(server: string): {{string: Json.Value}}
  local value, why = tools_of(server)
  if value == nil then error(tostring(why), 2) end
  return value
end

--- What the MCP server `server` replied for the tool `tool` called with `arguments`, as the server sent it:
--- `content`, `structuredContent` and `isError`. Raises where it fails, as "host: ...".
function Host.mcp(server: string, tool: string, arguments?: {string: Json.Value}): {string: Json.Value}
  local value, why = mcp_of(server, tool, arguments)
  if value == nil then error(tostring(why), 2) end
  return value
end

--- What the MCP server `server` replied for the tool `tool` called with `arguments`, read: its text, blocks and
--- `structuredContent`; a tool that ran and failed (`isError`) raises with its text. Raises where it fails, as "host: ...".
function Host.tool(server: string, tool: string, arguments?: {string: Json.Value}): Host.Result
  local value, why = tool_of(server, tool, arguments)
  if value == nil then error(tostring(why), 2) end
  return value
end

--- The `structuredContent` the MCP server `server` replied for the tool `tool` called with `arguments`, its nulls
--- taken out; a result with none raises. Raises where it fails, as "host: ...".
function Host.structured(server: string, tool: string, arguments?: {string: Json.Value}): Json.Value
  local value, why = structured_of(server, tool, arguments)
  if value == nil then error(tostring(why), 2) end
  return value
end

--- The MCP tools that best fit `query`, best first, across the servers (or `options.server`), with the
--- servers that could not list theirs in `skipped`. Raises where it fails, as "host: ...".
function Host.search(query: string, options?: Host.SearchOptions): Host.Searched
  local value, why = search_of(query, options)
  if value == nil then error(tostring(why), 2) end
  return value
end

--- What [`Host.store`] kept under `key` in this session: its `value`, nil for nothing. Raises where it fails, as "host: ...".
function Host.load(key: string): Host.Loaded
  local value, why = load_of(key)
  if value == nil then error(tostring(why), 2) end
  return value
end

--- Runs `command` with bash in the snippet's sandbox and directory, where the session has commands: its output and how it
--- ended. A command that exits other than 0 still gives a result, `ok` false; one that cannot start raises. Raises where it fails, as "host: ...".
function Host.bash(command: string, options?: Host.BashOptions): Host.Ran
  local value, why = bash_of(command, options)
  if value == nil then error(tostring(why), 2) end
  return value
end

--- Keeps `value` under `key` for a later snippet of this session, in place of what was kept there; no value,
--- or [`Json.null`], lets the key go. A key is 1 to 256 bytes, its value at most 256KB of JSON, and a session keeps
--- 1MB, its keys and values together. Raises where it fails.
function Host.store(key: string, value?: Json.Value)
  local _, why = store_of(key, value)
  if why ~= nil then error(tostring(why), 2) end
end

--- Ends the turn with `text` as the reply to the user, once the snippet has run to its end: no request asks the model
--- for one, so a snippet that has what the user asked for saves a turn. `text` is a template, as [`Template.text`]
--- takes one, filled from `data`: `Host.reply("{{.n}} files, {{.big}} over 1 MB", { n = #files, big = big })`. Given
--- as a string literal, the build checks its slots against `data` before the snippet runs, and refuses a slot where
--- there is no data. Text that is no literal is replied as it is where it has no `{{`, and raises where it has one.
--- A snippet that raises gives no answer, and the last answer given is the one. Raises where it fails. (The agent's
--- call for it is named `answer`.)
function Host.reply(text: Template.Source, data?: any)
  local _, why = Host.call("answer", { text = Template.text(text, data) })
  if why ~= nil then error(tostring(why), 2) end
end

return Host
