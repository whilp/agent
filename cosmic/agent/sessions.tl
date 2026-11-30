--- @public
--- sessions.db: what `cosmic agent` keeps. As pi keeps a session file of
--- one entry a message, a session here is a row of `sessions` and a row
--- of `messages` for each message, the message as the API takes it, in
--- JSON, so a later command can go on with it (`--continue`,
--- `--session`). Each tool's whole output is a row of `outputs` too,
--- indexed for full-text search (FTS5, trigram), so the model reads a
--- short part of it and reads the rest, with Host.output or Host.history in run,
--- when it needs it.
---
--- cosmic agent keeps each conversation in sessions.db, in its data
--- directory ($XDG_DATA_HOME/cosmic/agent, or ~/.local/share/cosmic/agent), as
--- pi keeps a session file: every message as the API takes it, the
--- model's thinking and the tool results included.
---
---     sessions      id, cwd, started (Unix time), model (the last used),
---                   restarts and ended (of the last turn), parent (the
---                   session that started it as a child, or NULL),
---                   archived (1 where it is put away: listed last), name
---                   (what it was named, by itself or the person, or NULL),
---                   project (its project's id: 1, "home", from version 9),
---                   number (its number in its project, from 1: what the page
---                   shows; from version 10)
---     projects      id, name, started (Unix time), archived, key (fixed when
---                   it is made, from version 11: a session's ref is key/number,
---                   "web/2"): a scope over a meta session and the sessions beside
---                   it ([`Sessions.projects`])
---     messages      session, seq (from 1), message (JSON), at (Unix
---                   time it was kept; before version 6, the time of
---                   the request after it), text (its text blocks,
---                   joined by newlines: no tool call or result), role
---                   (`user` or `assistant`) and kind (`prompt`,
---                   `reply`, `results`, `report`: a child's "[child #",
---                   `from`: another session's "[from #"), these two
---                   made from the others
---     messages_fts  FTS5 over messages.text, trigram, with the
---                   message's session and seq (unindexed)
---     outputs       id, session, tool, input (JSON), text (the whole
---                   output), is_error, call (the tool_use id), shown
---                   (what the model read, where less than text), at
---                   (Unix time; nil before version 6)
---     outputs_fts   FTS5 over outputs.text, trigram, for queries
---     changes       id, session, output (the run's, in outputs), path
---                   (as the snippet named it), kind (`edit` or
---                   `write`), lines (a write's), edits (an edit's
---                   count), at (Unix time): each file a run changed
---                   through Host.edit and Host.write, from version 6
---     requests      each request to the API: when (started, Unix ms) and
---                   how long (ms); what was asked (model, effort,
---                   max_tokens, betas, system, shape: the rest of the
---                   body sent, tools and options, all but its messages;
---                   request_headers: as JSON, less any that may hold a
---                   credential; build: the cosmic that sent it); what
---                   came back (status, error, served: the model that
---                   replied, stop_reason, request_id, headers: the
---                   reply's, as JSON, less credentials, first_ms: how
---                   soon its content began, reply: the whole message,
---                   put back together from the stream, or the stream
---                   as it came where it could not be); and the usage (input_tokens,
---                   output_tokens, cache_read, cache_write_5m,
---                   cache_write_1h, context: their input sum, cost:
---                   USD at the list prices it knows, NULL for
---                   another model or a reply with no usage); after a
---                   fallback, the token counts are the attempt that
---                   replied, and cost sums every attempt at its own
---                   model's price (an upper bound: some declines before
---                   output are not billed), a compaction's included;
---                   cache_miss and cache_missed: why the cache missed
---                   against the reply before (as the reply's
---                   diagnostics name it: system_changed and the like)
---                   and how many tokens; where the API refuses the
---                   reply named, the request goes again naming none.
---                   On a request that compacted, the token counts are
---                   its final message's alone, cost the compaction's
---                   too (usage.iterations in reply); seq is the message
---                   its reply added
---     systems       each system prompt sent, once (requests.system)
---     shapes        each body sent less messages and system, once
---                   (requests.shape): a request's whole body is its
---                   shape, its system prompt, messages 1 to seq-1 and
---                   diagnostics naming the id of the reply before
---                   (null for none)
---     kept          session, key, value (JSON): what a snippet of the
---                   run tool kept for a later one (cosmic.agent.host's
---                   store), which a resumed session reads again; the
---                   history call reads every session's
---
--- A database of an older version is made version 10 as it opens. There is no
--- way back: an older cosmic refuses a newer one's database.
---
--- Ask and chat go on with the newest session in the working directory
--- unless --new starts one; --session <id> goes on with any, and --fork
--- in a copy, with the model it used last unless --model names one.
--- `cosmic agent sessions` lists them. The file is 0600, and its directory
--- 0700: it holds what the tools read. Read it with sqlite3, and
--- delete it to forget every session.

local Config = require("cosmic.agent.config")
local Fs = require("cosmic.fs")
local Json = require("cosmic.json")
local Sqlite = require("cosmic.sqlite")
local String = require("cosmic.string")
local Failure = require("cosmic.failure")

local record Sessions
  --- One session, as `cosmic agent sessions` lists it.
  record Summary
    --- Its id.
    id: integer
    --- When it started, as UTC.
    started: string
    --- The model it used last.
    model: string
    --- How many messages it holds.
    messages: integer
    --- Its first prompt.
    first: string
    --- What its requests cost, in USD.
    cost: number
    --- The input tokens of its last request.
    context: integer
    --- The session that started it as a child; nil for none.
    parent?: integer
    --- Whether it is archived ([`Sessions.archive`]); nil is false.
    archived?: boolean
    --- Its name ([`Sessions.rename`]); nil for none.
    name?: string
    --- Its project's id ([`Sessions.projects`]); 1, the first, where the database had none.
    project?: integer
    --- Whether its config marks it its project's meta session ([`Sessions.META`]).
    meta?: boolean
    --- When its last message was kept (Unix seconds); nil for none.
    last?: integer
    --- Its number in its project, from 1; nil where the database had none.
    number?: integer
    --- Its ref, its project's key and its number ("web/2"): the one name the page and the model give it; nil where
    --- the database had none.
    ref?: string
  end

  --- A project: a scope over a meta session and the sessions beside it, as [`Sessions.projects`] lists it.
  record Project
    --- Its id; 1 is the first ([`Sessions.HOME`]).
    id: integer
    --- Its name.
    name: string
    --- Its key, fixed when it was made: what its sessions' refs start with ("web" of "web/2").
    key: string
    --- When it was made (Unix seconds).
    started: integer
    --- Whether it is archived.
    archived: boolean
    --- How many sessions it holds, not archived.
    sessions: integer
    --- When its last message was kept (Unix seconds); nil for none.
    active?: integer
  end

  --- A session as it was left: its messages, the model it used last,
  --- how often its last turn was started again, and whether that turn
  --- ended for good (not to be resumed).
  record Loaded
    --- Its messages, in order.
    messages: {Json.Value}
    --- The model it used last.
    model: string
    --- How often its last turn was started again.
    restarts: integer
    --- Whether its last turn ended for good.
    ended: boolean
    --- When each message was kept (Unix time, seconds), by its index: 0 where it is not known.
    ats?: {integer}
  end

  --- One piece of a message: a block of text, the model's thinking, a tool call or a tool's result.
  record Part
    --- `text`, `thinking`, `tool_use`, `tool_result`, or the API's name for another block (its text is empty).
    kind: string
    --- The words: the text or thinking, or what the tool returned (as the model read it).
    text: string
    --- A tool_use's tool.
    name?: string
    --- A tool_use's input, as JSON.
    input?: string
    --- The id of the tool_use block a tool_use is, or a tool_result answers.
    call?: string
    --- Whether a tool_result was an error.
    is_error?: boolean
  end

  --- What the request that made a message cost.
  record Usage
    --- The message its reply made.
    seq: integer
    --- The model that served it.
    model: string
    --- How long it took, in milliseconds.
    mut ms: integer
    --- Input tokens not read from or written to the cache.
    mut input_tokens: integer
    --- Output tokens.
    mut output_tokens: integer
    --- Input tokens read from the cache.
    mut cache_read: integer
    --- Input tokens written to the cache.
    mut cache_write: integer
    --- What it cost, in USD: nil for a model with no known price.
    mut cost?: number
  end

  --- One message of a session, as [`Sessions.read`] gives it.
  record Message
    --- Its place in the session, from 1.
    seq: integer
    --- `user` or `assistant`.
    role: string
    --- Its pieces, in order.
    parts: {Sessions.Part}
    --- What its request cost, for a message a request's reply made.
    usage?: Sessions.Usage
  end

  --- A session read for showing: its messages, as typed pieces, with what each reply cost.
  record History
    --- Its id.
    id: integer
    --- The directory it ran in.
    cwd: string
    --- When it started, as UTC.
    started: string
    --- The model it used last.
    model: string
    --- What all its requests cost, in USD, those that failed too: more than its messages' costs add to.
    cost: number
    --- Its messages, in order.
    messages: {Sessions.Message}
  end

  --- One tool call's output, as [`Sessions.output`] keeps it.
  record Output
    --- The tool that made it.
    tool: string
    --- The call's input, as JSON.
    input: string
    --- The whole output.
    text: string
    --- Whether it was an error.
    is_error: boolean
    --- The id of the tool_use block that called it.
    call?: string
  end

  --- One request to the Messages API, as [`Sessions.request`] keeps it.
  record Request
    --- The seq of the message the reply added, where it added one.
    mut seq?: integer
    --- When it was sent (Unix time, in milliseconds).
    mut started: integer
    --- How long it took, in milliseconds.
    mut ms: integer
    --- The model asked for.
    mut model: string
    --- The effort asked for.
    mut effort: string
    --- The most tokens asked for.
    mut max_tokens: integer
    --- The beta headers, joined by commas.
    mut betas: string
    --- The system prompt.
    mut system: string
    --- The final HTTP status, or 0 where none came.
    mut status: integer
    --- Why it failed, where it did.
    mut error?: string
    --- The model that served the reply.
    mut served?: string
    --- Why the reply stopped.
    mut stop_reason?: string
    --- The request-id header.
    mut request_id?: string
    --- The reply's headers, as JSON, less any that may hold a credential.
    mut headers: string
    --- The rest of the body sent, as JSON: all but its messages and system prompt.
    mut shape: string
    --- The build of cosmic that sent it.
    mut build?: string
    --- The headers sent, as JSON, less any that may hold a credential.
    mut request_headers?: string
    --- How long until the first of the reply's content came, in milliseconds.
    mut first_ms?: integer
    --- Input tokens, not read from or written to the cache.
    mut input_tokens?: integer
    --- Output tokens.
    mut output_tokens?: integer
    --- Input tokens read from the cache.
    mut cache_read?: integer
    --- Input tokens written to the 5-minute cache.
    mut cache_write_5m?: integer
    --- Input tokens written to the 1-hour cache.
    mut cache_write_1h?: integer
    --- What it cost, in USD, at the agent's prices: nil for a model it has none for.
    mut cost?: number
    --- The whole body of the reply.
    mut reply?: string
  end

  --- The result of a tool call, as the model read it.
  record Answer
    --- What the model read.
    text: string
    --- Whether it was an error.
    is_error: boolean
  end

  --- A file a run changed, as [`Sessions.changes`] keeps it.
  record Change
    --- The file, as the snippet named it.
    path: string
    --- `edit` or `write`.
    kind: string
    --- How many lines a write wrote.
    lines?: integer
    --- How many replacements an edit made.
    edits?: integer
  end

  --- What a session asks of the person: a change of another session's config, or a new session with one
  --- ([`Sessions.propose`]).
  record Proposal
    --- Its id.
    id: integer
    --- The session that asked.
    session: integer
    --- "change" (of `target`'s config), "new" (a session that starts with `task`), "project" (a project named `task`,
    --- with its own meta session) or "restart" (of the server, once its turns end).
    kind: string
    --- The session a change is of; nil for a new session.
    target?: integer
    --- A new session's first prompt; "" for a change.
    task: string
    --- The config asked for, JSON ([`cosmic.agent.config`]): the fields to change, or the new session's.
    config: string
    --- Why it asks.
    reason: string
    --- "pending", "approved", "denied" or "failed".
    status: string
    --- When it was asked (Unix seconds).
    at: integer
    --- What came of it, once it is no longer pending: the new session's id, or why it failed.
    note: string
  end

  --- The most bytes of a session's name ([`Sessions.rename`]).
  MAX_NAME: integer

  --- The id of the first project, "home", which holds every session a database had before projects.
  HOME: integer

  --- The role of a directory's meta session ([`Sessions.meta`]): the one `serve` shows first, which manages the others.
  META: string
end

--- What version 2 adds to version 1: the values a snippet keeps ([`Sessions.keep`]).
local KEPT <const> = [[
CREATE TABLE kept (session INTEGER NOT NULL REFERENCES sessions (id), key TEXT NOT NULL, value TEXT NOT NULL,
  PRIMARY KEY (session, key));
]]

--- What version 3 adds: the session a child session was started by ([`Sessions.start`]'s `parent`).
local PARENT <const> = [[
ALTER TABLE sessions ADD COLUMN parent INTEGER REFERENCES sessions (id);
]]

--- What version 4 adds: whether a session is archived ([`Sessions.archive`]).
local ARCHIVED <const> = [[
ALTER TABLE sessions ADD COLUMN archived INTEGER NOT NULL DEFAULT 0;
]]

--- What version 5 adds: a session's name ([`Sessions.rename`]).
local NAME <const> = [[
ALTER TABLE sessions ADD COLUMN name TEXT;
]]

--- The words of a message as SQL makes them from its JSON `m`: a string content, or its text blocks joined by newlines.
local TEXT_OF <const> = [[coalesce(CASE json_type(m, '$.content') WHEN 'text' THEN m ->> '$.content'
  WHEN 'array' THEN (SELECT group_concat(j.value ->> '$.text', char(10)) FROM json_each(m, '$.content') j
    WHERE j.value ->> '$.type' = 'text') END, '')]]

--- What version 6 adds: when each message and output was kept, a message's words, role and kind, a search over
--- them, and the files each run changed ([`Sessions.changes`]). Messages kept before it take the time of the request
--- after them (or the session's start); outputs kept before it have none.
local TYPED <const> = [[
ALTER TABLE messages ADD COLUMN at INTEGER;
ALTER TABLE messages ADD COLUMN text TEXT NOT NULL DEFAULT '';
ALTER TABLE messages ADD COLUMN role TEXT GENERATED ALWAYS AS (message ->> '$.role') VIRTUAL;
ALTER TABLE messages ADD COLUMN kind TEXT GENERATED ALWAYS AS (CASE
  WHEN message ->> '$.role' = 'assistant' THEN 'reply'
  WHEN message ->> '$.content[0].type' = 'tool_result' THEN 'results'
  WHEN text LIKE '[child #%' THEN 'report'
  WHEN text LIKE '[from #%' THEN 'from'
  ELSE 'prompt' END) VIRTUAL;
UPDATE messages SET text = ]] .. TEXT_OF:gsub("%f[%w]m%f[^%w]", "message") .. [[;
UPDATE messages SET at = coalesce((SELECT min(r.started) FROM requests r
    WHERE r.session = messages.session AND r.seq >= messages.seq) / 1000,
  (SELECT s.started FROM sessions s WHERE s.id = messages.session));
ALTER TABLE outputs ADD COLUMN at INTEGER;
CREATE VIRTUAL TABLE messages_fts USING fts5(text, session UNINDEXED, seq UNINDEXED, tokenize = 'trigram');
INSERT INTO messages_fts (text, session, seq) SELECT text, session, seq FROM messages WHERE text <> '';
CREATE TRIGGER messages_indexed AFTER INSERT ON messages WHEN new.text <> '' BEGIN
  INSERT INTO messages_fts (text, session, seq) VALUES (new.text, new.session, new.seq);
END;
CREATE TABLE changes (id INTEGER PRIMARY KEY, session INTEGER NOT NULL REFERENCES sessions (id),
  output INTEGER REFERENCES outputs (id), path TEXT NOT NULL, kind TEXT NOT NULL, lines INTEGER, edits INTEGER,
  at INTEGER);
CREATE INDEX changes_by_path ON changes (path);
CREATE INDEX changes_by_session ON changes (session, id);
]]

--- What version 7 adds: a session's config, JSON ([`Sessions.set_config`]); nil for none.
local CONFIG <const> = [[
ALTER TABLE sessions ADD COLUMN config TEXT;
]]

--- What version 8 adds: what a session asks of the person ([`Sessions.propose`]).
local PROPOSALS <const> = [[
CREATE TABLE proposals (id INTEGER PRIMARY KEY, session INTEGER NOT NULL REFERENCES sessions (id),
  kind TEXT NOT NULL, target INTEGER REFERENCES sessions (id), task TEXT NOT NULL DEFAULT '',
  config TEXT NOT NULL, reason TEXT NOT NULL DEFAULT '', status TEXT NOT NULL DEFAULT 'pending',
  at INTEGER NOT NULL, note TEXT NOT NULL DEFAULT '');
CREATE INDEX proposals_by_status ON proposals (status, id);
]]

--- What version 9 adds: projects ([`Sessions.projects`]), the first ("home") holding every session made before.
local PROJECTS <const> = [[
CREATE TABLE projects (id INTEGER PRIMARY KEY, name TEXT NOT NULL, started INTEGER NOT NULL,
  archived INTEGER NOT NULL DEFAULT 0);
INSERT INTO projects (id, name, started) VALUES (1, 'home', unixepoch());
ALTER TABLE sessions ADD COLUMN project INTEGER NOT NULL DEFAULT 1;
CREATE INDEX sessions_by_project ON sessions (project, id);
]]

--- What version 10 adds: each session's number in its project, from 1, in the order they were made; a new session
--- takes the next.
local NUMBERS <const> = [[
ALTER TABLE sessions ADD COLUMN number INTEGER;
UPDATE sessions SET number = (SELECT count(*) FROM sessions o WHERE o.project = sessions.project AND o.id <= sessions.id);
CREATE INDEX sessions_by_number ON sessions (project, number);
CREATE TRIGGER sessions_numbered AFTER INSERT ON sessions WHEN new.number IS NULL BEGIN
  UPDATE sessions SET number = (SELECT coalesce(max(number), 0) + 1 FROM sessions WHERE project = new.project AND id <> new.id)
    WHERE id = new.id;
END;
]]

--- What version 11 adds: each project's key, fixed when it is made: a session's ref is its project's key and its
--- number ("web/2"). [`Sessions.open`] gives the projects made before theirs.
local KEYS <const> = [[
ALTER TABLE projects ADD COLUMN key TEXT;
UPDATE projects SET key = 'home' WHERE id = 1;
CREATE UNIQUE INDEX projects_by_key ON projects (key);
]]

--- The schema, one step a version ([`Sqlite.Handle.migrate`]).
local SCHEMA <const> = [[
CREATE TABLE sessions (id INTEGER PRIMARY KEY, cwd TEXT NOT NULL, started INTEGER NOT NULL,
  model TEXT NOT NULL, restarts INTEGER NOT NULL DEFAULT 0, ended INTEGER NOT NULL DEFAULT 1);
CREATE TABLE messages (session INTEGER NOT NULL REFERENCES sessions (id), seq INTEGER NOT NULL,
  message TEXT NOT NULL, PRIMARY KEY (session, seq));
CREATE TABLE outputs (id INTEGER PRIMARY KEY, session INTEGER NOT NULL REFERENCES sessions (id),
  tool TEXT NOT NULL, input TEXT NOT NULL, text TEXT NOT NULL, is_error INTEGER NOT NULL, call TEXT,
  shown TEXT);
CREATE INDEX outputs_by_call ON outputs (session, call);
CREATE VIRTUAL TABLE outputs_fts USING fts5(text, content = 'outputs', content_rowid = 'id',
  tokenize = 'trigram');
-- 'sql' was a tool that read this database, whose rows were kept out of the index; the step stays as it was made,
-- since databases made by it are migrated by what it says.
CREATE TRIGGER outputs_indexed AFTER INSERT ON outputs WHEN new.tool <> 'sql' BEGIN
  INSERT INTO outputs_fts (rowid, text) VALUES (new.id, new.text);
END;
CREATE TABLE systems (id INTEGER PRIMARY KEY, digest BLOB NOT NULL UNIQUE, text TEXT NOT NULL);
CREATE TABLE requests (id INTEGER PRIMARY KEY, session INTEGER NOT NULL REFERENCES sessions (id), seq INTEGER,
  started INTEGER NOT NULL, ms INTEGER NOT NULL, model TEXT NOT NULL, effort TEXT NOT NULL,
  max_tokens INTEGER NOT NULL, betas TEXT NOT NULL, system INTEGER NOT NULL REFERENCES systems (id),
  status INTEGER NOT NULL, error TEXT, served TEXT, stop_reason TEXT, request_id TEXT, headers TEXT NOT NULL,
  input_tokens INTEGER, output_tokens INTEGER, cache_read INTEGER, cache_write_5m INTEGER,
  cache_write_1h INTEGER, context INTEGER GENERATED ALWAYS AS
    (input_tokens + cache_read + cache_write_5m + cache_write_1h) VIRTUAL,
  cost REAL, reply TEXT, shape INTEGER REFERENCES shapes (id), build TEXT, request_headers TEXT,
  first_ms INTEGER,
  cache_miss TEXT GENERATED ALWAYS AS
    (CASE WHEN json_valid(reply) THEN reply ->> '$.diagnostics.cache_miss_reason.type' END) VIRTUAL,
  cache_missed INTEGER GENERATED ALWAYS AS
    (CASE WHEN json_valid(reply) THEN reply ->> '$.diagnostics.cache_miss_reason.cache_missed_input_tokens' END) VIRTUAL);
CREATE INDEX requests_by_session ON requests (session, id);
CREATE TABLE shapes (id INTEGER PRIMARY KEY, digest BLOB NOT NULL UNIQUE, body TEXT NOT NULL);
]]

--- The id of the last reply kept for session `id`, which the next
--- request names for its cache diagnosis; nil where there is none. A
--- warm request's (max_tokens 0) is not one: the next names the reply before it.
function Sessions.last_reply(db: Sqlite.Handle, id: integer): string?
  local rows, _ = db:rows([[SELECT reply ->> '$.id' AS reply_id FROM requests
    WHERE session = ?1 AND status = 200 AND max_tokens > 0 AND json_valid(reply) ORDER BY id DESC LIMIT 1]], { { integer = id } })
  local row = (rows or {})[1]
  if row == nil or row:is_null(1) then return nil end
  return row:text(1)
end

local function int(v?: integer): Sqlite.Value
  if v == nil then return {} end
  return { integer = v }
end

--- A project's key for `name`, and project `id`'s where the name gives none: lower case letters, digits and "-",
--- starting with a letter, at most 24 bytes. A project whose name gives another's key gets "-<id>" after it.
function Sessions.key_for(name: string, id: integer): string
  local key = name:lower():gsub("[^%w]+", "-"):gsub("^%-+", "")
  key = key:sub(1, 24):gsub("%-+$", "")
  if key == "" then return "p" .. tostring(id) end
  if key:match("^%a") == nil then key = ("p-" .. key):sub(1, 24) end
  return key
end

--- A key no other project has, for project `id` named `name`.
local function free_key(db: Sqlite.Handle, name: string, id: integer): string?, string
  local key = Sessions.key_for(name, id)
  local rows, why = db:rows("SELECT 1 FROM projects WHERE key = ?1 AND id <> ?2", { { text = key }, { integer = id } })
  if rows == nil then return nil, tostring(why) end
  if rows[1] ~= nil then key = key:sub(1, 20) .. "-" .. tostring(id) end
  return key, ""
end

--- Gives each project with no key its key: those made before version 11, and a new one.
local function give_keys(db: Sqlite.Handle): boolean, string
  local rows, why = db:rows("SELECT id, name FROM projects WHERE key IS NULL ORDER BY id", {})
  if rows == nil then return false, tostring(why) end
  for _, r in ipairs(rows) do
    local id = r:integer(1)
    local key, key_why = free_key(db, r:text(2), id)
    if key == nil then return false, key_why end
    local ok, set_why = db:run("UPDATE projects SET key = ?2 WHERE id = ?1", { { integer = id }, { text = key } })
    if not ok then return false, tostring(set_why) end
  end
  return true, ""
end

--- The database at `path`, made where there is none: its owner's alone
--- (the file 0600, a directory made for it 0700), its schema brought up
--- to date ([`Sqlite.Handle.migrate`]: two runs that make it at once take
--- turns); a newer program's, or another program's, is refused. `:memory:` is a database of the run alone. Nil
--- and why.
function Sessions.open(path: string): Sqlite.Handle?, string
  local file = path ~= ":memory:"
  if file then
    local made, made_why = Fs.mkdirs(Fs.dirname(path), 0x1c0)
    if not made then return nil, "sessions: " .. tostring(made_why) end
  end
  local opened, why = Sqlite.open(path, { writable = true, create = true })
  if opened == nil then return nil, "sessions: " .. path .. ": " .. tostring(why) end
  local db = opened
  local function refused(trouble: string): nil, string
    local _, _ = db:close()
    return nil, "sessions: " .. path .. ": " .. trouble
  end
  if file then
    local held, held_why = Fs.chmod(path, 0x180)
    if not held then return refused(tostring(held_why)) end
  end
  -- In one IMMEDIATE transaction: another run that opened it at once
  -- waits for the lock, then finds the schema made.
  local migrated, migrate_why = db:migrate({ SCHEMA, KEPT, PARENT, ARCHIVED, NAME, TYPED, CONFIG, PROPOSALS, PROJECTS, NUMBERS, KEYS })
  if migrated == nil then return refused(tostring(migrate_why)) end
  local keyed, key_why = give_keys(db)
  if not keyed then return refused(key_why) end
  -- WAL lets a reader (Host.history, sqlite3) in beside a writer, once the
  -- file is known to be ours; a database busy past the wait may refuse the
  -- switch, which is no reason to fail.
  local _, _ = db:wal()
  return db, ""
end

--- A new session in `cwd` with `model`, begun at `seconds` (Unix time), a child of session `parent` where given, in
--- project `project` (the first, [`Sessions.HOME`], where nil): its id, or nil and why.
function Sessions.start(db: Sqlite.Handle, cwd: string, model: string, seconds: integer, parent?: integer,
                        project?: integer): integer?, string
  local ok, why = db:run("INSERT INTO sessions (cwd, started, model, parent, project) VALUES (?1, ?2, ?3, ?4, ?5)",
    { { text = cwd }, { integer = seconds }, { text = model }, if parent ~= nil then { integer = parent } else Sqlite.NULL end,
      { integer = project or Sessions.HOME } })
  if not ok then return nil, tostring(why) end
  return db:last_insert_rowid(), ""
end

--- A new session in `cwd` with `model`, begun at `seconds` (Unix time), that holds all session `from` kept: its
--- messages, its tools' outputs (so a turn it left unfinished settles as it would), the values its snippets kept, and
--- whether its last turn ended; its id, or nil and why. All or none, in one transaction. With `keep`, it holds only
--- the first `keep` messages, and no outputs: it goes on from there, its last turn ended. With `parent`, it is a
--- child of that session. It is in session `from`'s project.
function Sessions.fork(db: Sqlite.Handle, from: integer, cwd: string, model: string, seconds: integer, keep?: integer,
                       parent?: integer): integer?, string
  local made: integer? = nil
  local transacted, transact_why = db:transact(function(): (true) | (nil, Failure)
    local ok, why = db:run([[INSERT INTO sessions (cwd, started, model, ended, parent, project)
      SELECT ?2, ?3, ?4, CASE WHEN ?5 THEN 1 ELSE ended END, ?6, project FROM sessions WHERE id = ?1]],
      { { integer = from }, { text = cwd }, { integer = seconds }, { text = model }, { integer = if keep ~= nil then 1 else 0 end },
        if parent ~= nil then { integer = parent } else Sqlite.NULL end })
    if not ok then return nil, why end
    if db:changes() == 0 then
      return nil, Failure.new("no session " .. tostring(from) .. " to fork")
    end
    local id = db:last_insert_rowid()
    made = id
    -- LIMIT -1 is no limit.
    local both: {Sqlite.Value} = { { integer = from }, { integer = id } }
    local copied, copy_why = db:run("INSERT INTO messages (session, seq, message, at, text) " ..
        "SELECT ?2, seq, message, at, text FROM messages WHERE session = ?1 ORDER BY seq LIMIT ?3",
      { { integer = from }, { integer = id }, { integer = keep or -1 } })
    if not copied then return nil, copy_why end
    if keep == nil then
      local outputs, outputs_why = db:run("INSERT INTO outputs (session, tool, input, text, is_error, call, shown, at) " ..
          "SELECT ?2, tool, input, text, is_error, call, shown, at FROM outputs WHERE session = ?1 ORDER BY id", both)
      if not outputs then return nil, outputs_why end
    end
    local values, values_why = db:run("INSERT INTO kept (session, key, value) SELECT ?2, key, value FROM kept WHERE session = ?1", both)
    if not values then return nil, values_why end
    return true
  end)
  if not transacted then return nil, tostring(transact_why) end
  return made, ""
end

--- Keeps `message` as the next of session `id`, and `model` as the
--- session's last, in one transaction.
function Sessions.add(db: Sqlite.Handle, id: integer, message: Json.Value, model: string): boolean, string
  local text, why = Json.encode(message)
  if text == nil then return false, tostring(why) end
  local transacted, transact_why = db:transact(function(): (true) | (nil, Failure)
    local ok, run_why = db:run([[INSERT INTO messages (session, seq, message, at, text)
      SELECT ?1, coalesce(max(seq), 0) + 1, ?2, unixepoch(), ]] .. TEXT_OF:gsub("%f[%w]m%f[^%w]", "?2") ..
        [[ FROM messages WHERE session = ?1]], { { integer = id }, { text = text } })
    if not ok then return nil, run_why end
    return db:run("UPDATE sessions SET model = ?2 WHERE id = ?1", { { integer = id }, { text = model } })
  end)
  if not transacted then return false, tostring(transact_why) end
  return true, ""
end

--- The newest session in `cwd` that holds a message and is no child ([`Sessions.start`]'s `parent`), or nil where
--- it has none (why is "" then).
function Sessions.latest(db: Sqlite.Handle, cwd: string): integer?, string
  local rows, why = db:rows([[SELECT id FROM sessions s WHERE cwd = ?1 AND parent IS NULL
    AND EXISTS (SELECT 1 FROM messages m WHERE m.session = s.id) ORDER BY id DESC LIMIT 1]], { { text = cwd } })
  if rows == nil then return nil, tostring(why) end
  local row = rows[1]
  if row == nil then return nil, "" end
  return row:integer(1), ""
end

--- Session `id`, its messages in order: or nil and why, where there is
--- no such session.
function Sessions.load(db: Sqlite.Handle, id: integer): Sessions.Loaded?, string
  local found, why = db:rows("SELECT model, restarts, ended FROM sessions WHERE id = ?1",
    { { integer = id } })
  if found == nil then return nil, tostring(why) end
  local row = found[1]
  if row == nil then return nil, "no session " .. tostring(id) end
  local ats: mut {integer} = {}
  local texts, rows_why = db:map("SELECT message, coalesce(at, 0) FROM messages WHERE session = ?1 ORDER BY seq",
    { { integer = id } }, function(r: Sqlite.Row): string
      local at = r:integer(2)
      ats[#ats + 1] = at
      return r:text(1)
    end)
  if texts == nil then return nil, tostring(rows_why) end
  local out: mut {Json.Value} = {}
  for _, t in ipairs(texts) do
    local m, bad = Json.decode(t, { null_value = Json.null })
    if m == nil then return nil, "session " .. tostring(id) .. ": " .. tostring(bad) end
    out[#out + 1] = m
  end
  return { messages = out, model = row:text(1), restarts = row:integer(2), ended = row:integer(3) ~= 0, ats = ats }, ""
end

--- Keeps the whole output of a tool's call in session `id`: its id,
--- or nil and why.
function Sessions.output(db: Sqlite.Handle, id: integer, o: Sessions.Output): integer?, string
  local call: Sqlite.Value = if o.call ~= nil then { text = o.call } else {} end
  local ok, why = db:run([[INSERT INTO outputs (session, tool, input, text, is_error, call, at)
    VALUES (?1, ?2, ?3, ?4, ?5, ?6, unixepoch())]], { { integer = id }, { text = o.tool }, { text = o.input }, { text = o.text },
      { integer = if o.is_error then 1 else 0 end }, call })
  if not ok then return nil, tostring(why) end
  return db:last_insert_rowid(), ""
end

--- Keeps `changes`, the files the run of output `output` of session `id` changed, in one transaction: true, or
--- false and why.
function Sessions.changes(db: Sqlite.Handle, id: integer, output: integer, changes: {Sessions.Change}): boolean, string
  if #changes == 0 then return true, "" end
  local ok, why = db:transact(function(): (true) | (nil, Failure)
    for _, c in ipairs(changes) do
      local put, put_why = db:run([[INSERT INTO changes (session, output, path, kind, lines, edits, at)
        VALUES (?1, ?2, ?3, ?4, ?5, ?6, unixepoch())]], { { integer = id }, { integer = output }, { text = c.path },
          { text = c.kind }, int(c.lines), int(c.edits) })
      if not put then return nil, put_why end
    end
    return true
  end)
  if not ok then return false, tostring(why) end
  return true, ""
end

--- Keeps `text` as what the model read of output `id`, where that is
--- less than the whole.
function Sessions.shown(db: Sqlite.Handle, id: integer, text: string): boolean, string
  local answered, answer_why = db:run("UPDATE outputs SET shown = ?2 WHERE id = ?1", { { integer = id }, { text = text } })
  if not answered then return false, tostring(answer_why) end
  return answered, ""
end

--- The most bytes of a value's JSON one key of [`Sessions.keep`] holds.
local KEPT_BYTES <const> = 256 * 1024

--- The most bytes of JSON a session keeps under all its keys.
local SESSION_KEPT_BYTES <const> = 1024 * 1024

--- Keeps `value`, JSON text, under `key` for session `id`, in place of what was kept there; nil `value` lets the key
--- go. A value past 256KB, or one that would take what the session keeps, its keys and values, past 1MB, is refused.
function Sessions.keep(db: Sqlite.Handle, id: integer, key: string, value?: string): boolean, string
  if value == nil then
    local gone, gone_why = db:run("DELETE FROM kept WHERE session = ?1 AND key = ?2", { { integer = id }, { text = key } })
    if not gone then return false, tostring(gone_why) end
    return true, ""
  end
  if #value > KEPT_BYTES then
    return false, "the value is " .. String.counted(#value, "byte") .. " of JSON, more than the 256KB a key holds"
  end
  -- One statement, so that two agents on one session cannot both pass the check: it puts the row only where the keys
  -- and values the session keeps beside it, and this one, are within what a session keeps.
  local put, put_why = db:run("INSERT INTO kept (session, key, value) SELECT ?1, ?2, ?3 WHERE " ..
      "(SELECT coalesce(sum(length(CAST(key AS BLOB)) + length(CAST(value AS BLOB))), 0) FROM kept " ..
      "WHERE session = ?1 AND key <> ?2) + ?4 <= ?5 " ..
      "ON CONFLICT (session, key) DO UPDATE SET value = excluded.value", { { integer = id }, { text = key },
        { text = value }, { integer = #key + #value }, { integer = SESSION_KEPT_BYTES } })
  if not put then return false, tostring(put_why) end
  if db:changes() == 0 then
    return false, "this value would take what the session keeps (its keys and values) past the 1MB it may keep"
  end
  return true, ""
end

--- The JSON text kept under `key` for session `id` ([`Sessions.keep`]): nil where none is (why is "" then).
function Sessions.kept(db: Sqlite.Handle, id: integer, key: string): string?, string
  local rows, why = db:rows("SELECT value FROM kept WHERE session = ?1 AND key = ?2", { { integer = id }, { text = key } })
  if rows == nil then return nil, tostring(why) end
  local row = rows[1]
  if row == nil then return nil, "" end
  return row:text(1), ""
end

--- The result of the tool call `call` in session `id`, as the model
--- read it: nil where nothing did (why is "" then).
function Sessions.answer(db: Sqlite.Handle, id: integer, call: string): Sessions.Answer?, string
  local found, why = db:map([[SELECT coalesce(shown, text), is_error FROM outputs
    WHERE session = ?1 AND call = ?2 ORDER BY id DESC LIMIT 1]], { { integer = id }, { text = call } },
    function(r: Sqlite.Row): Sessions.Answer
      return { text = r:text(1), is_error = r:integer(2) ~= 0 }
    end)
  if found == nil then return nil, tostring(why) end
  return found[1], ""
end

local function str(v?: string): Sqlite.Value
  if v == nil then return {} end
  return { text = v }
end

--- Keeps request `r` of session `id`, its system prompt once: the
--- request's id, or nil and why.
function Sessions.request(db: Sqlite.Handle, id: integer, r: Sessions.Request): integer?, string
  local made: integer? = nil
  local ok, why = db:transact(function(): (true) | (nil, Failure)
    local kept, kept_why = db:run("INSERT OR IGNORE INTO systems (digest, text) VALUES (digest('sha256', ?1), ?1)",
      { { text = r.system } })
    if not kept then return nil, kept_why end
    local shaped, shaped_why = db:run("INSERT OR IGNORE INTO shapes (digest, body) VALUES (digest('sha256', ?1), ?1)",
      { { text = r.shape } })
    if not shaped then return nil, shaped_why end
    local cost: Sqlite.Value = if r.cost ~= nil then { number = r.cost } else {} end
    local run, run_why = db:run([[INSERT INTO requests (session, seq, started, ms, model, effort, max_tokens,
        betas, system, status, error, served, stop_reason, request_id, headers, input_tokens, output_tokens,
        cache_read, cache_write_5m, cache_write_1h, cost, reply, shape, build, request_headers, first_ms)
      SELECT ?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, id, ?9, ?10, ?11, ?12, ?13, ?14, ?15, ?16, ?17, ?18, ?19, ?20, ?21,
        (SELECT id FROM shapes WHERE digest = digest('sha256', ?23)), ?24, ?25, ?26
      FROM systems WHERE digest = digest('sha256', ?22)]],
      { { integer = id }, int(r.seq), { integer = r.started }, { integer = r.ms }, { text = r.model },
        { text = r.effort }, { integer = r.max_tokens }, { text = r.betas }, { integer = r.status }, str(r.error),
        str(r.served), str(r.stop_reason), str(r.request_id), { text = r.headers }, int(r.input_tokens),
        int(r.output_tokens), int(r.cache_read), int(r.cache_write_5m), int(r.cache_write_1h), cost, str(r.reply),
        { text = r.system }, { text = r.shape }, str(r.build), str(r.request_headers), int(r.first_ms) })
    if not run then return nil, run_why end
    made = db:last_insert_rowid()
    return true
  end)
  if not ok or made == nil then return nil, tostring(why) end
  return made, ""
end

--- Keeps how often session `id`'s last turn was started again, and
--- whether it ended for good.
function Sessions.mark(db: Sqlite.Handle, id: integer, restarts: integer, ended: boolean): boolean, string
  local answered, answer_why = db:run("UPDATE sessions SET restarts = ?2, ended = ?3 WHERE id = ?1",
    { { integer = id }, { integer = restarts }, { integer = if ended then 1 else 0 end } })
  if not answered then return false, tostring(answer_why) end
  return answered, ""
end

--- The words of a user's message: its text, or "" where it is tool results.
local function words(text: string): string
  local m, _ = Json.decode_object(text)
  local content = m and m["content"]
  if content is string then return content end
  -- A prompt with a budget is a list of blocks: the first holds the words.
  local first = Json.object_of((Json.array_of(content) or {})[1])
  local said = first and first["text"]
  if said is string then return said end
  return ""
end

--- Archives session `id`, or unarchives it where `on` is false: true, or false and why (no such session).
function Sessions.archive(db: Sqlite.Handle, id: integer, on: boolean): boolean, string
  local ok, why = db:run("UPDATE sessions SET archived = ?2 WHERE id = ?1", { { integer = id }, { integer = if on then 1 else 0 end } })
  if not ok then return false, tostring(why) end
  if db:changes() == 0 then return false, "no session " .. tostring(id) end
  return true, ""
end

--- The meta session of `cwd` and project `project` (the first, [`Sessions.HOME`], where nil) ([`Sessions.META`]): the
--- newest one not archived whose config's role is "meta", or nil where it has none (why is "" then).
function Sessions.meta(db: Sqlite.Handle, cwd: string, project?: integer): integer?, string
  local rows, why = db:rows([[SELECT id FROM sessions WHERE cwd = ?1 AND archived = 0 AND json_valid(config)
    AND config ->> '$.role' = ?2 AND project = ?3 ORDER BY id DESC LIMIT 1]],
    { { text = cwd }, { text = Sessions.META }, { integer = project or Sessions.HOME } })
  if rows == nil then return nil, tostring(why) end
  local row = rows[1]
  if row == nil then return nil, "" end
  return row:integer(1), ""
end

--- Empties session `id`'s context: its messages, the tools' outputs and the requests that made them, and the files
--- its runs changed go to a new session, archived, named "cleared from #<id>", begun at `seconds`; `id` keeps its
--- number, its name, its config and the values its snippets kept, and goes on with no message. The new session's id,
--- or nil and why. All or none, in one transaction.
function Sessions.clear(db: Sqlite.Handle, id: integer, seconds: integer): integer?, string
  local made: integer? = nil
  local transacted, transact_why = db:transact(function(): (true) | (nil, Failure)
    local ok, why = db:run([[INSERT INTO sessions (cwd, started, model, ended, archived, name, project)
      SELECT cwd, ?2, model, 1, 1, ?3, project FROM sessions WHERE id = ?1]],
      { { integer = id }, { integer = seconds }, { text = "cleared from #" .. tostring(id) } })
    if not ok then return nil, why end
    if db:changes() == 0 then
      return nil, Failure.new("no session " .. tostring(id) .. " to clear")
    end
    local into = db:last_insert_rowid()
    made = into
    local both: {Sqlite.Value} = { { integer = id }, { integer = into } }
    for _, t in ipairs({ "messages", "messages_fts", "outputs", "requests", "changes" }) do
      local moved, move_why = db:run("UPDATE " .. t .. " SET session = ?2 WHERE session = ?1", both)
      if not moved then return nil, move_why end
    end
    return db:run("UPDATE sessions SET restarts = 0, ended = 1 WHERE id = ?1", { { integer = id } })
  end)
  if not transacted then return nil, tostring(transact_why) end
  return made, ""
end

--- Session `id`'s config ([`cosmic.agent.config`]): empty where none is kept, or nil and why (no such session, or a
--- config that is not well formed).
function Sessions.config(db: Sqlite.Handle, id: integer): Config.Settings?, string
  local rows, why = db:rows("SELECT config FROM sessions WHERE id = ?1", { { integer = id } })
  if rows == nil then return nil, tostring(why) end
  local row = rows[1]
  if row == nil then return nil, "no session " .. tostring(id) end
  if row:is_null(1) then return {}, "" end
  return Config.decode(row:text(1))
end

--- Keeps `config` as session `id`'s, in place of the one kept: true, or false and why.
function Sessions.set_config(db: Sqlite.Handle, id: integer, config: Config.Settings): boolean, string
  local text, bad = Config.encode(config)
  if text == nil then return false, bad end
  local ok, why = db:run("UPDATE sessions SET config = ?2 WHERE id = ?1", { { integer = id }, { text = text } })
  if not ok then return false, tostring(why) end
  if db:changes() == 0 then return false, "no session " .. tostring(id) end
  return true, ""
end

--- The most bytes of a proposal's reason, and of a new session's task.
local MAX_PROPOSAL <const> = 8192

--- Keeps what session `id` asks of the person: a "change" of session `target`'s config by `config` (JSON, the
--- fields to change), a "new" session with `task` and `config`, a "project" named `task`, or a "restart" of the
--- server. Its id as a proposal, or nil and why.
function Sessions.propose(db: Sqlite.Handle, id: integer, kind: string, target?: integer, task: string, config: string,
                          reason: string, seconds: integer): integer?, string
  if kind ~= "change" and kind ~= "new" and kind ~= "project" and kind ~= "restart" then
    return nil, "a proposal is a change, a new session, a project or a restart"
  end
  if (kind == "change") ~= (target ~= nil) then
    return nil, "a change names its session, a new session, project or restart none"
  end
  if kind == "project" and task:match("^%s*$") ~= nil then return nil, "a project has a name" end
  if #reason > MAX_PROPOSAL or #task > MAX_PROPOSAL then
    return nil, "a reason and a task are at most " .. String.counted(MAX_PROPOSAL, "byte") .. " each"
  end
  local ok, why = db:run([[INSERT INTO proposals (session, kind, target, task, config, reason, at)
    VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7)]], { { integer = id }, { text = kind },
      if target ~= nil then { integer = target } else Sqlite.NULL end, { text = task }, { text = config },
      { text = reason }, { integer = seconds } })
  if not ok then return nil, tostring(why) end
  return db:last_insert_rowid(), ""
end

local PROPOSAL_COLUMNS <const> = "id, session, kind, target, task, config, reason, status, at, note"

local function proposal_of(r: Sqlite.Row): Sessions.Proposal
  return { id = r:integer(1), session = r:integer(2), kind = r:text(3),
    target = if r:is_null(4) then nil else r:integer(4) end, task = r:text(5), config = r:text(6),
    reason = r:text(7), status = r:text(8), at = r:integer(9), note = r:text(10) }
end

--- Proposal `id`, or nil and why (no such proposal).
function Sessions.proposal(db: Sqlite.Handle, id: integer): Sessions.Proposal?, string
  local rows, why = db:rows("SELECT " .. PROPOSAL_COLUMNS .. " FROM proposals WHERE id = ?1", { { integer = id } })
  if rows == nil then return nil, tostring(why) end
  local row = rows[1]
  if row == nil then return nil, "no proposal " .. tostring(id) end
  return proposal_of(row), ""
end

--- The proposals that are `status` (any where nil), the oldest first, or nil and why.
function Sessions.proposals(db: Sqlite.Handle, status?: string): {Sessions.Proposal}?, string
  local rows, why = db:rows("SELECT " .. PROPOSAL_COLUMNS .. " FROM proposals WHERE ?1 IS NULL OR status = ?1 ORDER BY id",
    { if status ~= nil then { text = status } else Sqlite.NULL end })
  if rows == nil then return nil, tostring(why) end
  local out: mut {Sessions.Proposal} = {}
  for _, row in ipairs(rows) do
    local one = proposal_of(row)
    out[#out + 1] = one
  end
  return out, ""
end

--- Ends proposal `id`, which is pending, as "approved", "denied" or "failed", with `note`: true, or false and why
--- (no such pending proposal).
function Sessions.resolve(db: Sqlite.Handle, id: integer, status: string, note: string): boolean, string
  if status ~= "approved" and status ~= "denied" and status ~= "failed" then
    return false, "a proposal ends approved, denied or failed"
  end
  local ok, why = db:run("UPDATE proposals SET status = ?2, note = ?3 WHERE id = ?1 AND status = 'pending'",
    { { integer = id }, { text = status }, { text = note } })
  if not ok then return false, tostring(why) end
  if db:changes() == 0 then return false, "no pending proposal " .. tostring(id) end
  return true, ""
end

--- The most bytes of a session's name.
Sessions.MAX_NAME = 120
Sessions.META = "meta"
Sessions.HOME = 1

--- The most bytes of a project's name.
local MAX_PROJECT_NAME <const> = 80

local function project_name(name: string): string?, string
  local trimmed = name:gsub("%s+", " "):match("^%s*(.-)%s*$") or ""
  if trimmed == "" then return nil, "a project has a name" end
  if #trimmed > MAX_PROJECT_NAME then
    return nil, "a project's name is at most " .. String.counted(MAX_PROJECT_NAME, "byte")
  end
  return trimmed, ""
end

--- A new project named `name`, trimmed, made at `seconds` (Unix time): its id, or nil and why (a blank name, or one
--- another project not archived has, in any case).
function Sessions.new_project(db: Sqlite.Handle, name: string, seconds: integer): integer?, string
  local trimmed, bad = project_name(name)
  if trimmed == nil then return nil, bad end
  local same, _ = Sessions.find_project(db, trimmed)
  if same ~= nil then
    return nil, "there is a project " .. trimmed .. " already (" .. tostring(same) .. ")"
  end
  local ok, why = db:run("INSERT INTO projects (name, started) VALUES (?1, ?2)", { { text = trimmed }, { integer = seconds } })
  if not ok then return nil, tostring(why) end
  local id = db:last_insert_rowid()
  local keyed, key_why = give_keys(db)
  if not keyed then return nil, key_why end
  return id, ""
end

--- The session that `ref` names, its project's key and its number ("web/2"): its id; nil and why where none is.
function Sessions.find_ref(db: Sqlite.Handle, ref: string): integer?, string
  local key, n = ref:match("^([%w-]+)/(%d+)$")
  if key == nil then return nil, "a session's ref is its project's key and its number: web/2" end
  local rows, why = db:rows([[SELECT s.id FROM sessions s JOIN projects p ON p.id = s.project
    WHERE p.key = ?1 AND s.number = ?2]], { { text = key:lower() }, { integer = math.tointeger(tonumber(n)) or 0 } })
  if rows == nil then return nil, tostring(why) end
  local row = rows[1]
  if row == nil then return nil, "no session " .. ref end
  return row:integer(1), ""
end

--- The ref of session `id` ("web/2"); nil and why where it has none.
function Sessions.ref(db: Sqlite.Handle, id: integer): string?, string
  local rows, why = db:rows([[SELECT p.key || '/' || s.number FROM sessions s JOIN projects p ON p.id = s.project
    WHERE s.id = ?1 AND s.number IS NOT NULL]], { { integer = id } })
  if rows == nil then return nil, tostring(why) end
  local row = rows[1]
  if row == nil then return nil, "no session " .. tostring(id) end
  return row:text(1), ""
end

--- The project not archived that `given` names: its id ("3"), or its name in any case; nil where none is (why is ""
--- then).
function Sessions.find_project(db: Sqlite.Handle, given: string): integer?, string
  local n = math.tointeger(tonumber(given))
  local rows, why = db:rows([[SELECT id FROM projects WHERE archived = 0 AND (id = ?1 OR lower(name) = lower(?2) OR key = lower(?2))
    ORDER BY id LIMIT 1]], { if n ~= nil then { integer = n } else Sqlite.NULL end, { text = given } })
  if rows == nil then return nil, tostring(why) end
  local row = rows[1]
  if row == nil then return nil, "" end
  return row:integer(1), ""
end

--- Names project `id` `name`, trimmed: true, or false and why.
function Sessions.rename_project(db: Sqlite.Handle, id: integer, name: string): boolean, string
  local trimmed, bad = project_name(name)
  if trimmed == nil then return false, bad end
  local ok, why = db:run("UPDATE projects SET name = ?2 WHERE id = ?1", { { integer = id }, { text = trimmed } })
  if not ok then return false, tostring(why) end
  if db:changes() == 0 then return false, "no project " .. tostring(id) end
  return true, ""
end

--- Archives project `id`, or unarchives it where `on` is false: true, or false and why. The first ([`Sessions.HOME`])
--- stays.
function Sessions.archive_project(db: Sqlite.Handle, id: integer, on: boolean): boolean, string
  if id == Sessions.HOME and on then return false, "the first project stays" end
  local ok, why = db:run("UPDATE projects SET archived = ?2 WHERE id = ?1", { { integer = id }, { integer = if on then 1 else 0 end } })
  if not ok then return false, tostring(why) end
  if db:changes() == 0 then return false, "no project " .. tostring(id) end
  return true, ""
end

--- The project of session `id`, or nil and why (no such session).
function Sessions.project(db: Sqlite.Handle, id: integer): integer?, string
  local rows, why = db:rows("SELECT project FROM sessions WHERE id = ?1", { { integer = id } })
  if rows == nil then return nil, tostring(why) end
  local row = rows[1]
  if row == nil then return nil, "no session " .. tostring(id) end
  return row:integer(1), ""
end

--- The projects, the first first, then by id; the archived ones only where `archived_too`. Each counts the sessions
--- of `cwd` it holds.
function Sessions.projects(db: Sqlite.Handle, cwd: string, archived_too?: boolean): {Sessions.Project}?, string
  local listed, why = db:map([[SELECT p.id, p.name, p.started, p.archived, coalesce(p.key, 'p' || p.id),
      (SELECT count(*) FROM sessions s WHERE s.project = p.id AND s.cwd = ?1 AND s.archived = 0),
      (SELECT max(m.at) FROM sessions s JOIN messages m ON m.session = s.id WHERE s.project = p.id AND s.cwd = ?1)
    FROM projects p WHERE ?2 OR p.archived = 0 ORDER BY p.id]], { { text = cwd }, { integer = if archived_too == true then 1 else 0 end } },
    function(r: Sqlite.Row): Sessions.Project
      return { id = r:integer(1), name = r:text(2), started = r:integer(3), archived = r:integer(4) ~= 0,
        key = r:text(5), sessions = r:integer(6), active = if r:is_null(7) then nil else r:integer(7) end }
    end)
  if listed == nil then return nil, tostring(why) end
  return listed, ""
end

--- Names session `id` `name`, trimmed, or lets its name go where it is nil or blank: true, or false and why.
function Sessions.rename(db: Sqlite.Handle, id: integer, name?: string): boolean, string
  local trimmed = if name ~= nil then (name:gsub("%s+", " "):match("^%s*(.-)%s*$") or "") else "" end
  if #trimmed > Sessions.MAX_NAME then
    return false, "a name is at most " .. String.counted(Sessions.MAX_NAME, "byte")
  end
  local ok, why = db:run("UPDATE sessions SET name = ?2 WHERE id = ?1",
    { { integer = id }, if trimmed ~= "" then { text = trimmed } else Sqlite.NULL end })
  if not ok then return false, tostring(why) end
  if db:changes() == 0 then return false, "no session " .. tostring(id) end
  return true, ""
end

--- What a summary reads of a session `s`, from its first column ([`summary_of`]).
local SUMMARY_COLUMNS <const> = [[s.id, datetime(s.started, 'unixepoch', 'localtime'), s.model,
      (SELECT count(*) FROM messages m WHERE m.session = s.id),
      coalesce((SELECT message FROM messages m WHERE m.session = s.id AND m.seq = 1), '{}'),
      coalesce((SELECT sum(cost) FROM requests r WHERE r.session = s.id), 0.0),
      coalesce((SELECT context FROM requests r WHERE r.session = s.id AND context IS NOT NULL
        ORDER BY id DESC LIMIT 1), 0),
      s.parent, s.archived, s.name, s.project, coalesce(json_valid(s.config) AND s.config ->> '$.role' = 'meta', 0),
      (SELECT max(at) FROM messages m WHERE m.session = s.id), s.number,
      (SELECT p.key FROM projects p WHERE p.id = s.project) || '/' || s.number]]

local function summary_of(r: Sqlite.Row): Sessions.Summary
  return { id = r:integer(1), started = r:text(2), model = r:text(3), messages = r:integer(4),
    first = words(r:text(5)), cost = r:number(6), context = r:integer(7),
    parent = if r:is_null(8) then nil else r:integer(8) end, archived = r:integer(9) ~= 0,
    name = if r:is_null(10) then nil else r:text(10) end, project = r:integer(11), meta = r:integer(12) ~= 0,
    last = if r:is_null(13) then nil else r:integer(13) end, number = if r:is_null(14) then nil else r:integer(14) end,
    ref = if r:is_null(15) then nil else r:text(15) end }
end

--- The newest `n` sessions in `cwd`, newest first, the archived ones after the rest.
function Sessions.list(db: Sqlite.Handle, cwd: string, n: integer): {Sessions.Summary}?, string
  local answered, answer_why = db:map("SELECT " .. SUMMARY_COLUMNS ..
      " FROM sessions s WHERE s.cwd = ?1 ORDER BY s.archived, s.id DESC LIMIT ?2",
    { { text = cwd }, { integer = n } }, summary_of)
  if not answered then return nil, tostring(answer_why) end
  return answered, ""
end

--- Session `id` of `cwd` as [`Sessions.list`] gives it, however old: nil where `cwd` has none of that id (why is ""
--- then), or nil and why.
function Sessions.summary(db: Sqlite.Handle, cwd: string, id: integer): Sessions.Summary?, string
  local answered, answer_why = db:map("SELECT " .. SUMMARY_COLUMNS .. " FROM sessions s WHERE s.cwd = ?1 AND s.id = ?2",
    { { text = cwd }, { integer = id } }, summary_of)
  if not answered then return nil, tostring(answer_why) end
  return answered[1], ""
end

--- The text of a tool result's content: a string, or the text of its blocks.
local function result_text(content: Json.Value?): string
  if content is string then return content end
  local out: mut {string} = {}
  for _, b in ipairs(Json.array_of(content) or {}) do
    local block = Json.object_of(b)
    local t = block and block["text"]
    if t is string then table.insert(out, t) end
  end
  return table.concat(out, "\n")
end

--- One content block as a piece.
local function part_of(b: Json.Value): Sessions.Part?
  local block = Json.object_of(b)
  if block == nil then return nil end
  local kind = block["type"]
  if not kind is string then return nil end
  local function words_in(v: Json.Value?): string
    if v is string then return v end
    return ""
  end
  if kind == "text" then return { kind = kind, text = words_in(block["text"]) } end
  if kind == "thinking" then return { kind = kind, text = words_in(block["thinking"]) } end
  if kind == "tool_use" then
    local raw = block["input"]
    local input, _ = Json.encode(if raw == nil then Json.null else raw end)
    return { kind = kind, text = "", name = words_in(block["name"]), input = input or "{}", call = words_in(block["id"]) }
  end
  if kind == "tool_result" then
    return { kind = kind, text = result_text(block["content"]), call = words_in(block["tool_use_id"]),
      is_error = block["is_error"] == true }
  end
  return { kind = kind, text = "" }
end

--- The pieces of message `m`, as the API takes it: a string content is one text piece.
function Sessions.parts(m: Json.Value): {Sessions.Part}
  local content = (Json.object_of(m) or {})["content"]
  local parts: mut {Sessions.Part} = {}
  if content is string then
    table.insert(parts, { kind = "text", text = content })
  else
    for _, b in ipairs(Json.array_of(content) or {}) do
      local part = part_of(b)
      if part ~= nil then table.insert(parts, part) end
    end
  end
  return parts
end

--- Session `id` as typed records for showing: its messages in order, each broken into parts (text, thinking,
--- tool calls and their results), and what each reply cost; or nil and why, where there is no such session.
---
---     local db = assert(Sessions.open(":memory:"))
---     local id = assert(Sessions.start(db, "/", "m", 0))
---     assert(Sessions.add(db, id, { role = "user", content = "hi" }, "m"))
---     local history = assert(Sessions.read(db, id))
---     print(history.messages[1].parts[1].text) -- hi
function Sessions.read(db: Sqlite.Handle, id: integer): Sessions.History?, string
  local found, why = db:rows([[SELECT cwd, datetime(started, 'unixepoch'), model,
      coalesce((SELECT sum(cost) FROM requests r WHERE r.session = s.id), 0.0)
    FROM sessions s WHERE id = ?1]], { { integer = id } })
  if found == nil then return nil, tostring(why) end
  local row = found[1]
  if row == nil then return nil, "no session " .. tostring(id) end
  local loaded, load_why = Sessions.load(db, id)
  if loaded == nil then return nil, load_why end
  local usages, usage_why = db:map([[SELECT seq, coalesce(served, model), ms, coalesce(input_tokens, 0),
      coalesce(output_tokens, 0), coalesce(cache_read, 0), coalesce(cache_write_5m, 0) + coalesce(cache_write_1h, 0),
      cost FROM requests WHERE session = ?1 AND seq IS NOT NULL ORDER BY id]], { { integer = id } },
    function(r: Sqlite.Row): Sessions.Usage
      local usage: Sessions.Usage = { seq = r:integer(1), model = r:text(2), ms = r:integer(3), input_tokens = r:integer(4),
        output_tokens = r:integer(5), cache_read = r:integer(6), cache_write = r:integer(7) }
      if not r:is_null(8) then usage.cost = r:number(8) end
      return usage
    end)
  if usages == nil then return nil, tostring(usage_why) end
  local by_seq: mut {integer: Sessions.Usage} = {}
  -- A reply asked for again (a retry, a resumed turn) adds to the message's usage.
  for _, u in ipairs(usages) do
    local before = by_seq[u.seq]
    if before == nil then
      by_seq[u.seq] = u
    else
      before.ms = before.ms + u.ms
      before.input_tokens = before.input_tokens + u.input_tokens
      before.output_tokens = before.output_tokens + u.output_tokens
      before.cache_read = before.cache_read + u.cache_read
      before.cache_write = before.cache_write + u.cache_write
      local a, b = before.cost, u.cost
      if a ~= nil and b ~= nil then before.cost = a + b elseif b ~= nil then before.cost = b end
    end
  end
  local messages: mut {Sessions.Message} = {}
  for seq, m in ipairs(loaded.messages) do
    local object = Json.object_of(m) or {}
    local role = object["role"]
    local parts = Sessions.parts(m)
    local who = "?"
    if role == "user" then who = "user" elseif role == "assistant" then who = "assistant" end
    table.insert(messages, { seq = seq, role = who, parts = parts, usage = by_seq[seq] })
  end
  return { id = id, cwd = row:text(1), started = row:text(2), model = row:text(3), cost = row:number(4),
    messages = messages }, ""
end

return Sessions
