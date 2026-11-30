--- The schema of the sessions database ([`cosmic.agent.sessions`]): its first version and what each later one adds,
--- in the order a database is migrated through them.

local record Schema
  --- Every step, one a version, for [`cosmic.sqlite.Handle.migrate`].
  STEPS: {string}
  --- The words of a message as SQL makes them from its JSON `m`: a string content, or its text blocks joined by newlines.
  TEXT_OF: string
end

--- What version 2 adds to version 1: the values a snippet keeps ([`cosmic.agent.sessions.keep`]).
local KEPT <const> = [[
CREATE TABLE kept (session INTEGER NOT NULL REFERENCES sessions (id), key TEXT NOT NULL, value TEXT NOT NULL,
  PRIMARY KEY (session, key));
]]

--- What version 3 adds: the session a child session was started by ([`cosmic.agent.sessions.start`]'s `parent`).
local PARENT <const> = [[
ALTER TABLE sessions ADD COLUMN parent INTEGER REFERENCES sessions (id);
]]

--- What version 4 adds: whether a session is archived ([`cosmic.agent.sessions.archive`]).
local ARCHIVED <const> = [[
ALTER TABLE sessions ADD COLUMN archived INTEGER NOT NULL DEFAULT 0;
]]

--- What version 5 adds: a session's name ([`cosmic.agent.sessions.rename`]).
local NAME <const> = [[
ALTER TABLE sessions ADD COLUMN name TEXT;
]]

--- The words of a message as SQL makes them from its JSON `m`: a string content, or its text blocks joined by newlines.
local TEXT_OF <const> = [[coalesce(CASE json_type(m, '$.content') WHEN 'text' THEN m ->> '$.content'
  WHEN 'array' THEN (SELECT group_concat(j.value ->> '$.text', char(10)) FROM json_each(m, '$.content') j
    WHERE j.value ->> '$.type' = 'text') END, '')]]

--- What version 6 adds: when each message and output was kept, a message's words, role and kind, a search over
--- them, and the files each run changed ([`cosmic.agent.sessions.changes`]). Messages kept before it take the time of the request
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

--- What version 7 adds: a session's config, JSON ([`cosmic.agent.sessions.set_config`]); nil for none.
local CONFIG <const> = [[
ALTER TABLE sessions ADD COLUMN config TEXT;
]]

--- What version 8 adds: what a session asks of the person ([`cosmic.agent.sessions.propose`]).
local PROPOSALS <const> = [[
CREATE TABLE proposals (id INTEGER PRIMARY KEY, session INTEGER NOT NULL REFERENCES sessions (id),
  kind TEXT NOT NULL, target INTEGER REFERENCES sessions (id), task TEXT NOT NULL DEFAULT '',
  config TEXT NOT NULL, reason TEXT NOT NULL DEFAULT '', status TEXT NOT NULL DEFAULT 'pending',
  at INTEGER NOT NULL, note TEXT NOT NULL DEFAULT '');
CREATE INDEX proposals_by_status ON proposals (status, id);
]]

--- What version 9 adds: projects ([`cosmic.agent.sessions.projects`]), the first ("home") holding every session made before.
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
--- number ("web/2"). [`cosmic.agent.sessions.open`] gives the projects made before theirs.
local KEYS <const> = [[
ALTER TABLE projects ADD COLUMN key TEXT;
UPDATE projects SET key = 'home' WHERE id = 1;
CREATE UNIQUE INDEX projects_by_key ON projects (key);
]]

--- The schema, one step a version ([`cosmic.sqlite.Handle.migrate`]).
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

Schema.STEPS = { SCHEMA, KEPT, PARENT, ARCHIVED, NAME, TYPED, CONFIG, PROPOSALS, PROJECTS, NUMBERS, KEYS }
Schema.TEXT_OF = TEXT_OF

return Schema
