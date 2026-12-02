--- What a session asks of the person ([`cosmic.agent.sessions`] keeps them): a change of a session's config, a new
--- session, a project, or a restart of the server, each pending until the person approves or denies it.

local Sqlite = require("cosmic.sqlite")
local String = require("cosmic.string")

local record Proposals
  --- One thing a session asked of the person.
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
end

--- The most bytes of a proposal's reason, and of a new session's task.
local MAX_PROPOSAL <const> = 8192

--- Keeps what session `id` asks of the person: a "change" of session `target`'s config by `config` (JSON, the
--- fields to change), a "new" session with `task` and `config`, a "project" named `task`, or a "restart" of the
--- server. Its id as a proposal, or nil and why.
function Proposals.propose(db: Sqlite.Handle, id: integer, kind: string, target?: integer, task: string, config: string,

local function proposal_of(r: Sqlite.Row): Proposals.Proposal
