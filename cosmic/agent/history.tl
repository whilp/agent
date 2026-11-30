--- @public
--- Typed reads of every session sessions.db keeps ([`cosmic.agent.sessions`]): sessions, their messages, the runs
--- of their tools, a search over what was said and what the tools gave, and the files each run changed. Each call
--- takes a [`History.Query`] and gives a page of brief records: texts cut to [`History.CUT`] bytes, with how long
--- the whole is and a handle to read it ([`History.message`]; Host.output for an output), and a cursor to the next
--- page. A snippet of the run tool reads them as Host.sessions, Host.messages, Host.recall and the rest; the page of `cosmic agent
--- serve` reads them on its own handle. Each call is one read-only SQL statement, sent through `run`, so the raw
--- query (Host.history) stays beside it for what the calls do not ask.
---
---     local History = require("cosmic.agent.history")
---     local Sessions = require("cosmic.agent.sessions")
---     local db = assert(Sessions.open(":memory:"))
---     local id = assert(Sessions.start(db, "/", "m", 0))
---     assert(Sessions.add(db, id, { role = "user", content = "hello there" }, "m"))
---     local run = History.on(db, id)
---     local page = History.sessions(run)
---     print(page.items[1].first) -- hello there

local Json = require("cosmic.json")
local Sessions = require("cosmic.agent.sessions")
local Sqlite = require("cosmic.sqlite")
local String = require("cosmic.string")

local record History
  --- A session as a call names it: its ref, its project's key and its number (`"web/2"`), the name the person sees; or
  --- its unique id (0: the asking session).
  type Ref = integer | string

  --- What narrows a call. Each field is optional, and a call reads those that apply to it. A session's id of 0 is
  --- the session that asks. A call is of the asking session's project unless it names a `session`, `tree` or `parent`,
  --- another `project`, or `everywhere`.
  record Query
    --- One project's sessions (0: the asking session's project, the default); [`History.projects`] lists them.
    project?: integer
    --- Every project's sessions, not the asking session's project alone.
    everywhere?: boolean
    --- One session.
    session?: History.Ref
    --- A root and its children: the tree of this root (0: the asking session's tree).
    tree?: History.Ref
    --- The children of this session.
    parent?: History.Ref
    --- Sessions whose name holds this, in any case.
    name?: string
    --- true: archived sessions alone; nil or false: those not archived ([`History.Query.all`] takes both).
    archived?: boolean
    --- Archived or not.
    all?: boolean
    --- Kept at or after this (Unix seconds).
    since?: integer
    --- Kept before this (Unix seconds).
    before?: integer
    --- A message's role: `user` or `assistant`.
    role?: string
    --- A message's kind (`prompt`, `reply`, `results`, `report`, `from`), or a hit's (those, or `output`).
    kind?: string
    --- A run's tool.
    tool?: string
    --- true: runs that failed alone; false: those that did not.
    error?: boolean
    --- What a message or output holds, 3 characters or more (FTS5, trigram).
    text?: string
    --- Runs that changed this file, as named or as the end of a path.
    path?: string
    --- Messages newest first.
    newest?: boolean
    --- The most items, 20 by default, at most 100.
    limit?: integer
    --- The cursor a page gave as `next`.
    after?: string
    --- What [`History.usage`] groups by: `model`, `provider`, `project`, `session`, and at most one of `hour`,
    --- `day`, `week` (from Monday) or `month`, each in UTC. None: one row of the whole.
    by?: {string}
  end

  --- A session, in brief.
  record Session
    --- Its id.
    id: integer
    --- What it was named; nil for none.
    name?: string
    --- The session that started it; nil for a root.
    parent?: integer
    --- How many sessions it started.
    children: integer
    --- Whether it is archived (put away: listed only when asked for).
    archived: boolean
    --- The directory it ran in.
    cwd: string
    --- Its project's id ([`History.projects`]).
    project: integer
    --- Its number in its project, from 1.
    number: integer
    --- Its ref, its project's key and its number (`"web/2"`): the one name the person sees and a reply gives it.
    ref: string
    --- Its parent's ref; nil for a root.
    parent_ref?: string
    --- The model it used last.
    model: string
    --- When it started (Unix seconds).
    started: integer
    --- When its last message was kept (Unix seconds); nil for none.
    active?: integer
    --- How many messages it holds.
    messages: integer
    --- What its requests cost, in USD.
    cost: number
    --- Its first prompt, cut.
    first: string
    --- Its last reply's words, cut; nil for none.
    last?: string
  end

  --- A page of sessions, newest first.
  record Sessions
    --- This page's items.
    items: {History.Session}
    --- The cursor to the next page; nil at the end.
    next?: string
  end

  --- A message, in brief: [`History.message`] reads it whole.
  record Message
    --- The session it is of.
    session: integer
    --- Its place in the session, from 1.
    seq: integer
    --- `user` or `assistant`.
    role: string
    --- `prompt` (the person's), `reply`, `results` (tool results), `report` (a child's "[child #"), `from`
    --- (another session's "[from #").
    kind: string
    --- Its words, cut: the text blocks, no tool call or result.
    text: string
    --- How many bytes the whole of its words are.
    bytes: integer
    --- How many tools it called.
    calls: integer
    --- When it was kept (Unix seconds), where known.
    at?: integer
    --- What the request that made it cost, in USD.
    cost?: number
  end

  record Messages
    --- This page's items.
    items: {History.Message}
    --- The cursor to the next page ([`History.Query.after`]); nil at the end.
    next?: string
  end

  --- One tool's run: its call and its output.
  record Call
    --- The output's id: Host.output(id) reads it whole.
    output: integer
    --- The session it is of.
    session: integer
    --- The assistant message that called it, where it is found.
    seq?: integer
    --- The tool_use id.
    call?: string
    --- `run`, or another tool's name.
    tool: string
    --- What it ran (a run's code, or another tool's input), cut.
    code: string
    --- Whether it failed.
    is_error: boolean
    --- How many bytes the whole output is.
    bytes: integer
    --- The start of what the model read of it, cut.
    head: string
    --- When it was kept (Unix seconds), where known.
    at?: integer
  end

  --- A page of runs, newest first.
  record Calls
    --- This page's items.
    items: {History.Call}
    --- The cursor to the next page ([`History.Query.after`]); nil at the end.
    next?: string
  end

  --- One recorded API request. Token usage comes from the provider, not inferred cache keys.
  record Request
    --- The request row id.
    id: integer
    --- The session it belongs to.
    session: integer
    --- The reply message sequence, where there is one.
    seq?: integer
    --- Unix milliseconds when the request began.
    started: integer
    --- The model requested.
    model: string
    --- The HTTP status, or zero where none came.
    status: integer
    --- Input tokens not read or written in the cache, where reported.
    input_tokens?: integer
    --- Output tokens, where reported.
    output_tokens?: integer
    --- Input tokens read from cache, where reported.
    cache_read?: integer
    --- Input tokens written to the five-minute cache, where reported.
    cache_write_5m?: integer
    --- Input tokens written to the one-hour cache, where reported.
    cache_write_1h?: integer
    --- Input tokens in total (uncached plus reads and writes), where reported.
    context?: integer
    --- The request cost in USD, where known.
    cost?: number
    --- The provider diagnostic reason for a cache miss, where reported.
    cache_miss?: string
    --- The stored system text's id.
    system: integer
    --- The body apart from messages, system and diagnostics; not the raw HTTP request.
    shape?: integer
  end

  record Requests
    --- This page of requests.
    items: {History.Request}
    --- The cursor to the next page; nil at the end.
    next?: string
  end

  --- What a group of requests used and cost, as [`History.usage`] sums it. A field the query did not group by is nil.
  record Usage
    --- The model asked for.
    model?: string
    --- `anthropic` (the Messages API) or `openrouter` (a model whose name holds a slash).
    provider?: string
    --- The project's id ([`History.projects`]).
    project?: integer
    --- The session's id.
    session?: integer
    --- The hour (`2026-11-30 14:00`), day (`2026-11-30`), week (its Monday, `2026-11-30`) or month (`2026-11`), in UTC.
    period?: string
    --- How many requests.
    requests: integer
    --- How many of them failed (no HTTP 200).
    failed: integer
    --- Input tokens not read from or written to the cache.
    input_tokens: integer
    --- Output tokens.
    output_tokens: integer
    --- Input tokens read from the cache.
    cache_read: integer
    --- Input tokens written to the cache (5-minute and 1-hour).
    cache_write: integer
    --- What they cost, in USD, at the prices the agent knows (OpenRouter's own figure for its models).
    cost: number
    --- How many requests used tokens but have no cost: a model with no known price. Their cost is not in `cost`.
    unpriced: integer
    --- When the first began (Unix milliseconds).
    first: integer
    --- When the last began (Unix milliseconds).
    last: integer
  end

  --- The rate limits a provider's newest reply told, from the headers sessions.db keeps.
  record Limit
    --- `anthropic` or `openrouter`.
    provider: string
    --- The model of that request.
    model: string
    --- The session it was of.
    session: integer
    --- When it began (Unix milliseconds).
    at: integer
    --- Each rate-limit header, by its name in lower case, such as `anthropic-ratelimit-tokens-remaining`, or
    --- `anthropic-ratelimit-unified-5h-utilization` for a subscription's sign-in, and `retry-after`.
    headers: {string: string}
  end

  --- A place a search found.
  record Hit
    --- The session it is of.
    session: integer
    --- A message's seq, for a message.
    seq?: integer
    --- An output's id, for an output.
    output?: integer
    --- A message's kind, or `output`.
    kind: string
    --- The match in its context, marked >>so<<.
    snippet: string
    --- When it was kept (Unix seconds), where known.
    at?: integer
  end

  --- A page of hits, newest first.
  record Hits
    --- This page's items.
    items: {History.Hit}
    --- The cursor to the next page ([`History.Query.after`]); nil at the end.
    next?: string
  end

  --- A file a run changed.
  record Change
    --- The session it is of.
    session: integer
    --- The run's output: Host.output reads it; [`History.calls`] with `path` lists the runs.
    output?: integer
    --- The file, as the snippet named it.
    path: string
    --- `edit` or `write`.
    kind: string
    --- How many lines a write wrote.
    lines?: integer
    --- How many replacements an edit made.
    edits?: integer
    --- When it was kept (Unix seconds), where known.
    at?: integer
  end

  --- A page of changes, newest first.
  record Changes
    --- This page's items.
    items: {History.Change}
    --- The cursor to the next page ([`History.Query.after`]); nil at the end.
    next?: string
  end

  --- A project: a scope over a meta session and the sessions beside it.
  record Project
    --- Its id: [`History.Query.project`] takes it.
    id: integer
    --- Its name.
    name: string
    --- Its key, fixed when it was made: its sessions' refs start with it (`"web"` of `"web/2"`).
    key: string
    --- Whether it is archived.
    archived: boolean
    --- How many sessions it holds, not archived.
    sessions: integer
    --- When its last message was kept (Unix seconds); nil for none.
    active?: integer
    --- Whether it is the asking session's.
    here: boolean
  end

  --- The rows of one read-only SQL statement, each an object of its columns (`?1` is the asking session), or nil
  --- and why: Host.history's call in a snippet, [`History.on`] on a handle.
  type Run = function(sql: string): ({{string: Json.Value}}) | (nil, string)

  --- The most bytes of a text a brief record holds; a longer one ends in "...".
  CUT: integer
end

History.CUT = 200

local DEFAULT_LIMIT <const> = 20
local MOST_LIMIT <const> = 100

--- `s` as an SQL string literal: the reads are of a read-only handle, and a quote doubled is all SQLite asks.
local function lit(s: string): string
  return "'" .. String.as_utf8(s):gsub("'", "''") .. "'"
end

--- A session's id as SQL: 0 is the asking session (`?1`).
local function sid(given: History.Ref): string
  if given is string then
    local key, n = given:match("^([%w-]+)/(%d+)$")
    if key == nil then
      error("history: a session's ref is its project's key and its number, \"web/2\": " .. Json.quote(String.as_utf8(given)), 3)
    end
    return "(SELECT s_.id FROM sessions s_ JOIN projects p_ ON p_.id = s_.project WHERE p_.key = " .. lit(key:lower()) ..
      " AND s_.number = " .. (n or "0") .. ")"
  end
  local id = given
  if id == 0 then return "?1" end
  return tostring(math.tointeger(id) or 0)
end

--- The root of session `id`'s tree, as SQL.
local function root_of(id: History.Ref): string
  return "(SELECT coalesce(parent, id) FROM sessions WHERE id = " .. sid(id) .. ")"
end

--- The project a query reads, as SQL, or nil for every project: [`History.Query`] says which.
local function project_of(q: History.Query): string?
  if q.everywhere == true then return nil end
  if q.project ~= nil and q.project ~= 0 then return tostring(math.tointeger(q.project) or 0) end
  if q.project == nil and (q.session ~= nil or q.tree ~= nil or q.parent ~= nil) then return nil end
  return "(SELECT project FROM sessions WHERE id = ?1)"
end

--- That `column` (a session's id) is of the project `q` reads, as SQL; nil where it reads every project.
local function in_project(q: History.Query, column: string): string?
  local p = project_of(q)
  if p == nil then return nil end
  if column == "s.id" then return "s.project = " .. p end
  return column .. " IN (SELECT id FROM sessions WHERE project = " .. p .. ")"
end

--- The ids of the sessions of the tree of `id`, as SQL.
local function tree_of(id: History.Ref): string
  local root = if id == 0 then root_of(0) else sid(id) end
  return "(SELECT id FROM sessions WHERE id = " .. root .. " OR parent = " .. root .. ")"
end

--- `text` as an FTS5 phrase; raises where it is shorter than a trigram.
local function phrase(text: string): string
  if utf8.len(text) == nil or (utf8.len(text) or 0) < 3 then
    error("history: search text is at least 3 characters: " .. Json.quote(String.as_utf8(text)), 3)
  end
  return lit('"' .. text:gsub('"', '""') .. '"')
end

local function limit_of(q: History.Query): integer
  local n = q.limit or DEFAULT_LIMIT
  if n < 1 then return 1 end
  if n > MOST_LIMIT then return MOST_LIMIT end
  return n
end

--- `text` cut to [`History.CUT`] bytes, on a character's edge, with "..." where `whole` (its length) is more.
local function cut(text: string, whole: integer): string
  if whole <= History.CUT and #text <= History.CUT then return text end
  return String.cut(text, History.CUT) .. "..."
end

local function int(row: {string: Json.Value}, name: string): integer
  return Json.integer_of(row[name]) or 0
end

local function maybe_int(row: {string: Json.Value}, name: string): integer?
  return Json.integer_of(row[name])
end

local function text(row: {string: Json.Value}, name: string): string
  return Json.string_of(row[name]) or ""
end

local function maybe_text(row: {string: Json.Value}, name: string): string?
  return Json.string_of(row[name])
end

local function rows_of(run: History.Run, sql: string): {{string: Json.Value}}
  local rows, why = run(sql)
  if rows == nil then error("history: " .. tostring(why), 3) end
  return rows
end

--- `where`, joined by AND, or "1" for none.
local function all_of(where: {string}): string
  if #where == 0 then return "1" end
  return table.concat(where, " AND ")
end

--- The integers of a cursor, "a" or "a:b".
local function cursor(after?: string): {integer}
  local out: mut {integer} = {}
  if after == nil then return out end
  for part in after:gmatch("[^:]+") do
    local n = math.tointeger(tonumber(part))
    if n == nil then error("history: no cursor " .. Json.quote(String.as_utf8(after)), 3) end
    out[#out + 1] = n
  end
  return out
end

--- Sessions, newest first: `session`, `tree`, `parent`, `name`, `archived`/`all`, `since`/`before` (of its last
--- message), `text` (in its messages), `limit`, `after`.
function History.sessions(run: History.Run, q?: History.Query): History.Sessions
  local query: History.Query = q or {}
  local where: mut {string} = {}
  if query.session ~= nil then where[#where + 1] = "s.id = " .. sid(query.session) end
  if query.tree ~= nil then where[#where + 1] = "s.id IN " .. tree_of(query.tree) end
  if query.parent ~= nil then where[#where + 1] = "s.parent = " .. sid(query.parent) end
  local where_scope = in_project(query, "s.id")
  if where_scope ~= nil then where[#where + 1] = where_scope end
  if query.name ~= nil then
    where[#where + 1] = "instr(lower(coalesce(s.name, '')), lower(" .. lit(query.name) .. ")) > 0"
  end
  if query.all ~= true and query.session == nil then
    where[#where + 1] = "s.archived = " .. (if query.archived == true then "1" else "0" end)
  end
  if query.text ~= nil then
    where[#where + 1] = "s.id IN (SELECT session FROM messages_fts WHERE messages_fts MATCH " .. phrase(query.text) .. ")"
  end
  local at = cursor(query.after)
  if at[1] ~= nil then where[#where + 1] = "s.id < " .. tostring(at[1]) end
  local outer: mut {string} = {}
  if query.since ~= nil then
    outer[#outer + 1] = "coalesce(active, started) >= " .. tostring(query.since)
  end
  if query.before ~= nil then
    outer[#outer + 1] = "coalesce(active, started) < " .. tostring(query.before)
  end
  local n = limit_of(query)
  local sql = "SELECT * FROM (SELECT s.id, s.name, s.parent, s.archived, s.cwd, s.project, coalesce(s.number, s.id) AS number, " ..
    "coalesce((SELECT p.key FROM projects p WHERE p.id = s.project), 'p' || s.project) || '/' || coalesce(s.number, s.id) AS ref, " ..
    "(SELECT pp.key || '/' || ps.number FROM sessions ps JOIN projects pp ON pp.id = ps.project WHERE ps.id = s.parent) AS parent_ref, " ..
    "s.model, s.started, " ..
    "(SELECT count(*) FROM sessions c WHERE c.parent = s.id) AS children, " ..
    "(SELECT count(*) FROM messages m WHERE m.session = s.id) AS messages, " ..
    "(SELECT max(m.at) FROM messages m WHERE m.session = s.id) AS active, " ..
    "coalesce((SELECT sum(cost) FROM requests r WHERE r.session = s.id), 0.0) AS cost, " ..
    "(SELECT substr(m.text, 1, " .. tostring(History.CUT + 1) .. ") FROM messages m " ..
    "WHERE m.session = s.id AND m.kind = 'prompt' ORDER BY m.seq LIMIT 1) AS first, " ..
    "(SELECT substr(m.text, 1, " .. tostring(History.CUT + 1) .. ") FROM messages m " ..
    "WHERE m.session = s.id AND m.role = 'assistant' AND m.text <> '' ORDER BY m.seq DESC LIMIT 1) AS last " ..
    "FROM sessions s WHERE " .. all_of(where) .. ") WHERE " .. all_of(outer) ..
    " ORDER BY id DESC LIMIT " .. tostring(n + 1)
  local items: mut {History.Session} = {}
  local following: string? = nil
  for i, row in ipairs(rows_of(run, sql)) do
    if i > n then
      following = tostring((items[#items]!).id)
      break
    end
    local first = text(row, "first")
    local last = maybe_text(row, "last")
    items[#items + 1] = {
      id = int(row, "id"), name = maybe_text(row, "name"), parent = maybe_int(row, "parent"),
      children = int(row, "children"), archived = int(row, "archived") ~= 0, cwd = text(row, "cwd"),
      project = int(row, "project"), number = int(row, "number"), ref = text(row, "ref"),
      parent_ref = maybe_text(row, "parent_ref"), model = text(row, "model"), started = int(row, "started"), active = maybe_int(row, "active"),
      messages = int(row, "messages"), cost = Json.number_of(row["cost"]) or 0.0,
      first = cut(first, #first), last = if last ~= nil then cut(last, #last) else nil end,
    }
  end
  return { items = items, next = following }
end

--- Messages, in order (newest first with `newest`): `session`, `tree`, `role`, `kind`, `since`/`before`, `text`,
--- `limit`, `after`.
function History.messages(run: History.Run, q?: History.Query): History.Messages
  local query: History.Query = q or {}
  local where: mut {string} = {}
  if query.session ~= nil then where[#where + 1] = "m.session = " .. sid(query.session) end
  if query.tree ~= nil then where[#where + 1] = "m.session IN " .. tree_of(query.tree) end
  local where_scope = in_project(query, "m.session")
  if where_scope ~= nil then where[#where + 1] = where_scope end
  if query.role ~= nil then where[#where + 1] = "m.role = " .. lit(query.role) end
  if query.kind ~= nil then where[#where + 1] = "m.kind = " .. lit(query.kind) end
  if query.since ~= nil then where[#where + 1] = "m.at >= " .. tostring(query.since) end
  if query.before ~= nil then where[#where + 1] = "m.at < " .. tostring(query.before) end
  if query.text ~= nil then
    where[#where + 1] = "(m.session, m.seq) IN (SELECT session, seq FROM messages_fts WHERE messages_fts MATCH " ..
      phrase(query.text) .. ")"
  end
  local newest = query.newest == true
  local at = cursor(query.after)
  if at[1] ~= nil and at[2] ~= nil then
    where[#where + 1] = "(m.session, m.seq) " .. (if newest then "<" else ">" end) .. " (" .. tostring(at[1]) ..
      ", " .. tostring(at[2]) .. ")"
  end
  local n = limit_of(query)
  local order = if newest then "DESC" else "ASC" end
  local sql = "SELECT m.session, m.seq, m.role, m.kind, substr(m.text, 1, " .. tostring(History.CUT + 1) ..
    ") AS text, length(CAST(m.text AS BLOB)) AS bytes, m.at, " ..
    "CASE WHEN json_type(m.message, '$.content') = 'array' THEN (SELECT count(*) FROM json_each(m.message, " ..
    "'$.content') j WHERE j.value ->> '$.type' = 'tool_use') ELSE 0 END AS calls, " ..
    "(SELECT sum(cost) FROM requests r WHERE r.session = m.session AND r.seq = m.seq) AS cost " ..
    "FROM messages m WHERE " .. all_of(where) .. " ORDER BY m.session " .. order .. ", m.seq " .. order ..
    " LIMIT " .. tostring(n + 1)
  local items: mut {History.Message} = {}
  local following: string? = nil
  for i, row in ipairs(rows_of(run, sql)) do
    if i > n then
      local last = items[#items]!
      following = tostring(last.session) .. ":" .. tostring(last.seq)
      break
    end
    local bytes = int(row, "bytes")
    items[#items + 1] = {
      session = int(row, "session"), seq = int(row, "seq"), role = text(row, "role"), kind = text(row, "kind"),
      text = cut(text(row, "text"), bytes), bytes = bytes, calls = int(row, "calls"), at = maybe_int(row, "at"),
      cost = Json.number_of(row["cost"]),
    }
  end
  return { items = items, next = following }
end

--- Message `seq` of session `session` (0: the asking one), whole, as typed pieces; raises where there is none.
function History.message(run: History.Run, session: History.Ref, seq: integer): Sessions.Message
  local rows = rows_of(run, "SELECT message, role FROM messages WHERE session = " .. sid(session) .. " AND seq = " ..
      tostring(math.tointeger(seq) or 0))
  local row = rows[1]
  if row == nil then
    error("history: no message " .. tostring(seq) .. " in session " .. tostring(session), 2)
  end
  local m, why = Json.decode(text(row, "message"), { null_value = Json.null })
  if m == nil then error("history: message " .. tostring(seq) .. ": " .. tostring(why), 2) end
  local role = text(row, "role")
  return { seq = seq, role = if role == "user" or role == "assistant" then role else "?" end,
    parts = Sessions.parts(m) }
end

--- The code of a run, or a history read: what a search leaves out, so that one search does not find the last.
local READS <const> = { "Host.history", "Host.output", "Host.sessions", "Host.messages", "Host.message",
  "Host.calls", "Host.recall", "Host.changes", "Host.children", "Host.usage", "Host.limits" }

local function reads_history(alias: string): string
  local out: mut {string} = {}
  for _, name in ipairs(READS) do
    out[#out + 1] = "instr(" .. alias .. ".input, " .. lit(name) .. ") = 0"
  end
  return table.concat(out, " AND ")
end

--- Runs, newest first: `session`, `tree`, `tool`, `error`, `text` (in the output), `path` (a file it changed),
--- `since`/`before`, `limit`, `after`.
function History.calls(run: History.Run, q?: History.Query): History.Calls
  local query: History.Query = q or {}
  local where: mut {string} = {}
  if query.session ~= nil then where[#where + 1] = "o.session = " .. sid(query.session) end
  if query.tree ~= nil then where[#where + 1] = "o.session IN " .. tree_of(query.tree) end
  local where_scope = in_project(query, "o.session")
  if where_scope ~= nil then where[#where + 1] = where_scope end
  if query.tool ~= nil then where[#where + 1] = "o.tool = " .. lit(query.tool) end
  if query.error ~= nil then
    where[#where + 1] = "o.is_error = " .. (if query.error then "1" else "0" end)
  end
  if query.since ~= nil then where[#where + 1] = "o.at >= " .. tostring(query.since) end
  if query.before ~= nil then where[#where + 1] = "o.at < " .. tostring(query.before) end
  if query.text ~= nil then
    where[#where + 1] = "o.id IN (SELECT rowid FROM outputs_fts WHERE outputs_fts MATCH " .. phrase(query.text) .. ")"
  end
  if query.path ~= nil then
    where[#where + 1] = "o.id IN (SELECT output FROM changes WHERE path = " .. lit(query.path) ..
      " OR path LIKE '%/' || " .. lit(query.path) .. ")"
  end
  local at = cursor(query.after)
  if at[1] ~= nil then where[#where + 1] = "o.id < " .. tostring(at[1]) end
  local n = limit_of(query)
  local c = tostring(History.CUT + 1)
  local sql = "SELECT o.id, o.session, o.call, o.tool, o.is_error, o.at, " ..
    "substr(CASE WHEN json_valid(o.input) THEN coalesce(o.input ->> '$.code', o.input) ELSE o.input END, 1, " .. c ..
    ") AS code, " ..
    "length(CAST(o.text AS BLOB)) AS bytes, substr(coalesce(o.shown, o.text), 1, " .. c .. ") AS head, " ..
    "(SELECT m.seq FROM messages m WHERE m.session = o.session AND m.role = 'assistant' AND o.call IS NOT NULL " ..
    "AND instr(m.message, o.call) > 0 ORDER BY m.seq LIMIT 1) AS seq " ..
    "FROM outputs o WHERE " .. all_of(where) .. " ORDER BY o.id DESC LIMIT " .. tostring(n + 1)
  local items: mut {History.Call} = {}
  local following: string? = nil
  for i, row in ipairs(rows_of(run, sql)) do
    if i > n then
      following = tostring((items[#items]!).output)
      break
    end
    local code, head = text(row, "code"), text(row, "head")
    items[#items + 1] = {
      output = int(row, "id"), session = int(row, "session"), seq = maybe_int(row, "seq"),
      call = maybe_text(row, "call"), tool = text(row, "tool"), code = cut(code, #code),
      is_error = int(row, "is_error") ~= 0, bytes = int(row, "bytes"), head = cut(head, #head),
      at = maybe_int(row, "at"),
    }
  end
  return { items = items, next = following }
end

--- Recorded API requests, newest first: `session` (0: this one), `tree`, `limit`, `after`. The
--- first request may read a shared prefix from another session. The provider's exact cache boundary is not stored.
function History.requests(run: History.Run, q?: History.Query): History.Requests
  local query: History.Query = q or {}
  local where: mut {string} = {}
  if query.session ~= nil then where[#where + 1] = "r.session = " .. sid(query.session) end
  if query.tree ~= nil then where[#where + 1] = "r.session IN " .. tree_of(query.tree) end
  local where_scope = in_project(query, "r.session")
  if where_scope ~= nil then where[#where + 1] = where_scope end
  local at = cursor(query.after)
  if at[1] ~= nil then where[#where + 1] = "r.id < " .. tostring(at[1]) end
  local n = limit_of(query)
  local sql = "SELECT r.id, r.session, r.seq, r.started, r.model, r.status, r.input_tokens, r.output_tokens, " ..
    "r.cache_read, r.cache_write_5m, r.cache_write_1h, r.context, r.cost, r.cache_miss, r.system, r.shape " ..
    "FROM requests r WHERE " .. all_of(where) .. " ORDER BY r.id DESC LIMIT " .. tostring(n + 1)
  local items: mut {History.Request} = {}
  local following: string? = nil
  for i, row in ipairs(rows_of(run, sql)) do
    if i > n then
      following = tostring((items[#items]!).id)
      break
    end
    items[#items + 1] = {
      id = int(row, "id"), session = int(row, "session"), seq = maybe_int(row, "seq"),
      started = int(row, "started"), model = text(row, "model"), status = int(row, "status"),
      input_tokens = maybe_int(row, "input_tokens"), output_tokens = maybe_int(row, "output_tokens"),
      cache_read = maybe_int(row, "cache_read"), cache_write_5m = maybe_int(row, "cache_write_5m"),
      cache_write_1h = maybe_int(row, "cache_write_1h"), context = maybe_int(row, "context"),
      cost = Json.number_of(row["cost"]), cache_miss = maybe_text(row, "cache_miss"),
      system = int(row, "system"), shape = maybe_int(row, "shape"),
    }
  end
  return { items = items, next = following }
end

--- What holds `text` (3 characters or more), newest first: messages' words and tools' outputs, less the outputs
--- of runs that read history (Host.history, Host.recall and the like). `kind` takes one kind (`output`, or a
--- message's); `session`, `tree`, `since`/`before`, `limit`, `after`.
function History.search(run: History.Run, text_of: string, q?: History.Query): History.Hits
  local query: History.Query = q or {}
  local matched = phrase(text_of)
  local m_where: mut {string} = { "messages_fts MATCH " .. matched }
  local o_where: mut {string} = { "outputs_fts MATCH " .. matched, reads_history("o") }
  if query.session ~= nil then
    m_where[#m_where + 1] = "m.session = " .. sid(query.session)
    o_where[#o_where + 1] = "o.session = " .. sid(query.session)
  end
  if query.tree ~= nil then
    m_where[#m_where + 1] = "m.session IN " .. tree_of(query.tree)
    o_where[#o_where + 1] = "o.session IN " .. tree_of(query.tree)
  end
  local m_where_scope = in_project(query, "m.session")
  if m_where_scope ~= nil then m_where[#m_where + 1] = m_where_scope end
  local o_where_scope = in_project(query, "o.session")
  if o_where_scope ~= nil then o_where[#o_where + 1] = o_where_scope end
  if query.since ~= nil then
    m_where[#m_where + 1] = "m.at >= " .. tostring(query.since)
    o_where[#o_where + 1] = "o.at >= " .. tostring(query.since)
  end
  if query.before ~= nil then
    m_where[#m_where + 1] = "m.at < " .. tostring(query.before)
    o_where[#o_where + 1] = "o.at < " .. tostring(query.before)
  end
  local parts: mut {string} = {}
  if query.kind ~= "output" then
    if query.kind ~= nil then m_where[#m_where + 1] = "m.kind = " .. lit(query.kind) end
    parts[#parts + 1] = "SELECT m.session, m.seq, NULL AS output, m.kind, " ..
      "snippet(messages_fts, 0, '>>', '<<', '...', 16) AS snippet, m.at FROM messages_fts " ..
      "JOIN messages m ON m.session = messages_fts.session AND m.seq = messages_fts.seq WHERE " .. all_of(m_where)
  end
  if query.kind == nil or query.kind == "output" then
    parts[#parts + 1] = "SELECT o.session, NULL AS seq, o.id AS output, 'output' AS kind, " ..
      "snippet(outputs_fts, 0, '>>', '<<', '...', 16) AS snippet, o.at FROM outputs_fts " ..
      "JOIN outputs o ON o.id = outputs_fts.rowid WHERE " .. all_of(o_where)
  end
  local n = limit_of(query)
  local skip = (cursor(query.after))[1] or 0
  local sql = "SELECT * FROM (" .. table.concat(parts, " UNION ALL ") .. ") " ..
    "ORDER BY coalesce(at, 0) DESC, coalesce(output, 0) DESC, session DESC, coalesce(seq, 0) DESC " ..
    "LIMIT " .. tostring(n + 1) .. " OFFSET " .. tostring(skip)
  local items: mut {History.Hit} = {}
  local following: string? = nil
  for i, row in ipairs(rows_of(run, sql)) do
    if i > n then
      following = tostring(skip + n)
      break
    end
    items[#items + 1] = {
      session = int(row, "session"), seq = maybe_int(row, "seq"), output = maybe_int(row, "output"),
      kind = text(row, "kind"), snippet = text(row, "snippet"), at = maybe_int(row, "at"),
    }
  end
  return { items = items, next = following }
end

--- The files runs changed, newest first: `path` (as named, or the end of a path), `session`, `tree`,
--- `since`/`before`, `limit`, `after`. Runs before version 6 of sessions.db left none.
function History.changes(run: History.Run, q?: History.Query): History.Changes
  local query: History.Query = q or {}
  local where: mut {string} = {}
  if query.path ~= nil then
    where[#where + 1] = "(c.path = " .. lit(query.path) .. " OR c.path LIKE '%/' || " .. lit(query.path) .. ")"
  end
  if query.session ~= nil then where[#where + 1] = "c.session = " .. sid(query.session) end
  if query.tree ~= nil then where[#where + 1] = "c.session IN " .. tree_of(query.tree) end
  local where_scope = in_project(query, "c.session")
  if where_scope ~= nil then where[#where + 1] = where_scope end
  if query.since ~= nil then where[#where + 1] = "c.at >= " .. tostring(query.since) end
  if query.before ~= nil then where[#where + 1] = "c.at < " .. tostring(query.before) end
  local at = cursor(query.after)
  if at[1] ~= nil then where[#where + 1] = "c.id < " .. tostring(at[1]) end
  local n = limit_of(query)
  local sql = "SELECT c.id, c.session, c.output, c.path, c.kind, c.lines, c.edits, c.at FROM changes c WHERE " ..
    all_of(where) .. " ORDER BY c.id DESC LIMIT " .. tostring(n + 1)
  local items: mut {History.Change} = {}
  local ids: mut {integer} = {}
  local following: string? = nil
  for i, row in ipairs(rows_of(run, sql)) do
    if i > n then
      following = tostring(ids[#ids]!)
      break
    end
    ids[#ids + 1] = int(row, "id")
    items[#items + 1] = {
      session = int(row, "session"), output = maybe_int(row, "output"), path = text(row, "path"),
      kind = text(row, "kind"), lines = maybe_int(row, "lines"), edits = maybe_int(row, "edits"),
      at = maybe_int(row, "at"),
    }
  end
  return { items = items, next = following }
end

--- A request's provider, as SQL, from its model's name: a name with a slash goes to OpenRouter.
local PROVIDER <const> = "(CASE WHEN instr(r.model, '/') > 0 THEN 'openrouter' ELSE 'anthropic' END)"

--- Each grouping [`History.usage`] takes, as SQL of a row of `requests r`.
local GROUPS <const>: {string: string} = {
  model = "r.model",
  provider = PROVIDER,
  project = "(SELECT s.project FROM sessions s WHERE s.id = r.session)",
  session = "r.session",
  hour = "strftime('%Y-%m-%d %H:00', r.started / 1000, 'unixepoch')",
  day = "date(r.started / 1000, 'unixepoch')",
  week = "date(r.started / 1000, 'unixepoch', '-6 days', 'weekday 1')",
  month = "strftime('%Y-%m', r.started / 1000, 'unixepoch')",
}
local TIMES <const>: {string: boolean} = { hour = true, day = true, week = true, month = true }

--- What requests used and cost, summed by `q.by` (`model`, `provider`, `project`, `session`, and one of `hour`,
--- `day`, `week`, `month`): of the asking session's project unless `q` names a `session`, `tree`, `project` or
--- `everywhere`, begun at or after `since` and before `before` (Unix seconds). Rows come oldest period first where
--- one is grouped by, else dearest first; `limit` is 100 by default, at most 1000. Raises where `by` names
--- something else.
function History.usage(run: History.Run, q?: History.Query): {History.Usage}
  local query: History.Query = q or {}
  local where: mut {string} = {}
  if query.session ~= nil then where[#where + 1] = "r.session = " .. sid(query.session) end
  if query.tree ~= nil then where[#where + 1] = "r.session IN " .. tree_of(query.tree) end
  local where_scope = in_project(query, "r.session")
  if where_scope ~= nil then where[#where + 1] = where_scope end
  if query.since ~= nil then
    where[#where + 1] = "r.started >= " .. tostring(math.tointeger(query.since * 1000) or 0)
  end
  if query.before ~= nil then
    where[#where + 1] = "r.started < " .. tostring(math.tointeger(query.before * 1000) or 0)
  end
  local columns: mut {string} = {}
  local names: mut {string} = {}
  local timed: string? = nil
  for _, name in ipairs(query.by or {}) do
    local sql = GROUPS[name]
    if sql == nil then
      error("history: usage groups by model, provider, project, session, hour, day, week or month, not " ..
          Json.quote(String.as_utf8(name)), 2)
    end
    if TIMES[name] == true then
      if timed ~= nil and timed ~= name then
        error("history: usage groups by one period, not " .. timed .. " and " .. name, 2)
      end
      timed = name
      columns[#columns + 1] = sql .. " AS period"
      names[#names + 1] = "period"
    else
      columns[#columns + 1] = sql .. " AS " .. name
      names[#names + 1] = name
    end
  end
  local n = query.limit or 100
  if n < 1 then n = 1 elseif n > 1000 then n = 1000 end
  local head = if #columns > 0 then table.concat(columns, ", ") .. ", " else "" end
  local group = if #names > 0 then " GROUP BY " .. table.concat(names, ", ") else "" end
  local order = if timed ~= nil then "period ASC, cost DESC" else "cost DESC, requests DESC" end
  local sql = "SELECT " .. head .. "count(*) AS requests, " ..
    "sum(CASE WHEN r.status = 200 THEN 0 ELSE 1 END) AS failed, " ..
    "coalesce(sum(r.input_tokens), 0) AS input_tokens, coalesce(sum(r.output_tokens), 0) AS output_tokens, " ..
    "coalesce(sum(r.cache_read), 0) AS cache_read, " ..
    "coalesce(sum(coalesce(r.cache_write_5m, 0) + coalesce(r.cache_write_1h, 0)), 0) AS cache_write, " ..
    "coalesce(sum(r.cost), 0.0) AS cost, " ..
    "sum(CASE WHEN r.cost IS NULL AND coalesce(r.input_tokens, 0) + coalesce(r.output_tokens, 0) > 0 THEN 1 ELSE 0 END) AS unpriced, " ..
    "min(r.started) AS first, max(r.started) AS last FROM requests r WHERE " .. all_of(where) .. group ..
    " HAVING count(*) > 0 ORDER BY " .. order .. " LIMIT " .. tostring(n)
  local out: mut {History.Usage} = {}
  for _, row in ipairs(rows_of(run, sql)) do
    out[#out + 1] = {
      model = maybe_text(row, "model"), provider = maybe_text(row, "provider"), project = maybe_int(row, "project"),
      session = maybe_int(row, "session"), period = maybe_text(row, "period"),
      requests = int(row, "requests"), failed = int(row, "failed"), input_tokens = int(row, "input_tokens"),
      output_tokens = int(row, "output_tokens"), cache_read = int(row, "cache_read"),
      cache_write = int(row, "cache_write"), cost = Json.number_of(row["cost"]) or 0.0,
      unpriced = int(row, "unpriced"), first = int(row, "first"), last = int(row, "last"),
    }
  end
  return out
end

--- The rate limits each provider's newest reply that told any gave (Anthropic's `anthropic-ratelimit-*`, a
--- subscription's `anthropic-ratelimit-unified-*`, OpenRouter's `x-ratelimit-*`, and `retry-after`), of every
--- project: a limit is the account's, not a session's. None for a provider whose replies told none.
function History.limits(run: History.Run): {History.Limit}
  local out: mut {History.Limit} = {}
  for _, provider in ipairs({ "anthropic", "openrouter" }) do
    local rows = rows_of(run, "SELECT r.session, r.model, r.started, r.headers FROM requests r WHERE " ..
        PROVIDER .. " = " .. lit(provider) .. " AND instr(lower(r.headers), 'ratelimit') > 0 ORDER BY r.id DESC LIMIT 1")
    local row = rows[1]
    if row ~= nil then
      local kept, _ = Json.decode_object(text(row, "headers"))
      local headers: mut {string: string} = {}
      for name, value in pairs(kept or {}) do
        local lower = name:lower()
        if value is string and (lower:find("ratelimit", 1, true) ~= nil or lower == "retry-after") then
          headers[lower] = value
        end
      end
      out[#out + 1] = { provider = provider, model = text(row, "model"), session = int(row, "session"),
        at = int(row, "started"), headers = headers }
    end
  end
  return out
end

--- The children of session `id` (0: the root of the asking session's tree), archived or not, newest first.
function History.children(run: History.Run, id?: integer, q?: History.Query): History.Sessions
  local given: History.Query = q or {}
  local parent = id or 0
  if parent == 0 then
    local rows = rows_of(run, "SELECT " .. root_of(0) .. " AS root")
    parent = int(rows[1] or {}, "root")
  end
  return History.sessions(run, { parent = parent, name = given.name, text = given.text, since = given.since,
    before = given.before, archived = given.archived, all = if given.archived == nil then true else given.all end,
    limit = given.limit, after = given.after })
end

--- The projects, the first first: those not archived, or all where `all`. Each says whether it is the asking
--- session's.
function History.projects(run: History.Run, all?: boolean): {History.Project}
  local sql = "SELECT p.id, p.name, coalesce(p.key, 'p' || p.id) AS key, p.archived, " ..
    "(SELECT count(*) FROM sessions s WHERE s.project = p.id AND s.archived = 0) AS sessions, " ..
    "(SELECT max(m.at) FROM sessions s JOIN messages m ON m.session = s.id WHERE s.project = p.id) AS active, " ..
    "p.id = (SELECT project FROM sessions WHERE id = ?1) AS here FROM projects p" ..
    (if all == true then "" else " WHERE p.archived = 0" end) .. " ORDER BY p.id"
  local items: mut {History.Project} = {}
  for _, row in ipairs(rows_of(run, sql)) do
    items[#items + 1] = { id = int(row, "id"), name = text(row, "name"), key = text(row, "key"), archived = int(row, "archived") ~= 0,
      sessions = int(row, "sessions"), active = maybe_int(row, "active"), here = int(row, "here") ~= 0 }
  end
  return items
end

--- One line for a session: `web/2 name  41 messages  $0.82  "first prompt"` (its ref: how a reply names it), for a
--- page printed in a few KB.
function History.line(s: History.Session): string
  local first = s.first:gsub("%s+", " ")
  local parent = s.parent_ref or (if s.parent ~= nil then tostring(s.parent) else nil end)
  return string.format("%s%s%s  %s  $%.2f  %s", s.ref, if s.name ~= nil then " " .. s.name else "" end,
    if parent ~= nil then " (child of " .. parent .. ")" else "" end, String.counted(s.messages, "message"), s.cost,
    Json.quote(String.cut(first, 80)))
end

--- A [`History.Run`] on `db`, whose `?1` is session `here`: what serve and the tests read with. It takes each
--- column as JSON takes it.
function History.on(db: Sqlite.Handle, here?: integer): History.Run
  return function(sql: string): ({{string: Json.Value}}) | (nil, string)
    local statement, why = db:prepare(sql)
    if statement == nil then return nil, tostring(why) end
    local names = statement:names()
    local values: mut {Sqlite.Param} = {}
    for index = 1, statement:parameters() do
      values[index] = if index == 1 and here ~= nil then here else Sqlite.NULL end
    end
    local found, query_why = statement:query(values)
    if found == nil then
      statement:close()
      return nil, tostring(query_why)
    end
    local rows: mut {{string: Json.Value}} = {}
    while true do
      local cells, step_why = found:read()
      if cells == nil then
        if step_why ~= nil then
          local _, _ = found:close()
          statement:close()
          return nil, tostring(step_why)
        end
        break
      end
      local row: mut {string: Json.Value} = {}
      for i, name in ipairs(names) do
        local kind = cells:kind(i)
        if kind == "integer" then
          row[name] = cells:integer(i)
        elseif kind == "number" then
          row[name] = cells:number(i)
        elseif kind ~= "null" then
          row[name] = String.as_utf8(cells:bytes(i))
        end
      end
      rows[#rows + 1] = row
    end
    statement:close()
    return rows
  end
end

return History
