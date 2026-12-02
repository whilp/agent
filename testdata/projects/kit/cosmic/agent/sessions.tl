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
local Config = require("cosmic.agent.config")
local Fs = require("cosmic.fs")
local Json = require("cosmic.json")
local Proposals = require("cosmic.agent.proposals")
local Schema = require("cosmic.agent.sessions_schema")
local Sqlite = require("cosmic.sqlite")
local String = require("cosmic.string")
local Failure = require("cosmic.failure")
