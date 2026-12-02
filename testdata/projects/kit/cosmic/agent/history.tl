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
--- `s` as an SQL string literal: the reads are of a read-only handle, and a quote doubled is all SQLite asks.
local function lit(s: string): string
--- A session's id as SQL: 0 is the asking session (`?1`).
local function sid(given: History.Ref): string
      error("history: a session's ref is its project's key and its number, \"web/2\": " .. Json.quote(String.as_utf8(given)), 3)
--- The root of session `id`'s tree, as SQL.
local function root_of(id: History.Ref): string
--- The project a query reads, as SQL, or nil for every project: [`History.Query`] says which.
local function project_of(q: History.Query): string?
--- That `column` (a session's id) is of the project `q` reads, as SQL; nil where it reads every project.
local function in_project(q: History.Query, column: string): string?
--- The ids of the sessions of the tree of `id`, as SQL.
local function tree_of(id: History.Ref): string
--- `text` as an FTS5 phrase; raises where it is shorter than a trigram.
local function phrase(text: string): string
    error("history: search text is at least 3 characters: " .. Json.quote(String.as_utf8(text)), 3)

local function limit_of(q: History.Query): integer
--- `text` cut to [`History.CUT`] bytes, on a character's edge, with "..." where `whole` (its length) is more.
local function cut(text: string, whole: integer): string

local function int(row: {string: Json.Value}, name: string): integer

local function maybe_int(row: {string: Json.Value}, name: string): integer?

local function text(row: {string: Json.Value}, name: string): string

local function maybe_text(row: {string: Json.Value}, name: string): string?

local function rows_of(run: History.Run, sql: string): {{string: Json.Value}}
  if rows == nil then error("history: " .. tostring(why), 3) end
--- `where`, joined by AND, or "1" for none.
local function all_of(where: {string}): string
--- The integers of a cursor, "a" or "a:b".
local function cursor(after?: string): {integer}
    if n == nil then error("history: no cursor " .. Json.quote(String.as_utf8(after)), 3) end
    error("history: no message " .. tostring(seq) .. " in session " .. tostring(session), 2)
  if m == nil then error("history: message " .. tostring(seq) .. ": " .. tostring(why), 2) end

local function reads_history(alias: string): string
      error("history: usage groups by model, provider, project, session, hour, day, week or month, not " ..
        error("history: usage groups by one period, not " .. timed .. " and " .. name, 2)
