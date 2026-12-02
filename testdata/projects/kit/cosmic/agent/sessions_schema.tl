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
