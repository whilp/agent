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

local function proposal_of(r: Sqlite.Row): Proposals.Proposal
  return { id = r:integer(1), session = r:integer(2), kind = r:text(3),
    target = if r:is_null(4) then nil else r:integer(4) end, task = r:text(5), config = r:text(6),
    reason = r:text(7), status = r:text(8), at = r:integer(9), note = r:text(10) }
end

--- Proposal `id`, or nil and why (no such proposal).
function Proposals.proposal(db: Sqlite.Handle, id: integer): Proposals.Proposal?, string
  local rows, why = db:rows("SELECT " .. PROPOSAL_COLUMNS .. " FROM proposals WHERE id = ?1", { { integer = id } })
  if rows == nil then return nil, tostring(why) end
  local row = rows[1]
  if row == nil then return nil, "no proposal " .. tostring(id) end
  return proposal_of(row), ""
end

--- The proposals that are `status` (any where nil), the oldest first, or nil and why.
function Proposals.proposals(db: Sqlite.Handle, status?: string): {Proposals.Proposal}?, string
  local rows, why = db:rows("SELECT " .. PROPOSAL_COLUMNS .. " FROM proposals WHERE ?1 IS NULL OR status = ?1 ORDER BY id",
    { if status ~= nil then { text = status } else Sqlite.NULL end })
  if rows == nil then return nil, tostring(why) end
  local out: mut {Proposals.Proposal} = {}
  for _, row in ipairs(rows) do
    local one = proposal_of(row)
    out[#out + 1] = one
  end
  return out, ""
end

--- Ends proposal `id`, which is pending, as "approved", "denied" or "failed", with `note`: true, or false and why
--- (no such pending proposal).
function Proposals.resolve(db: Sqlite.Handle, id: integer, status: string, note: string): boolean, string
  if status ~= "approved" and status ~= "denied" and status ~= "failed" then
    return false, "a proposal ends approved, denied or failed"
  end
  local ok, why = db:run("UPDATE proposals SET status = ?2, note = ?3 WHERE id = ?1 AND status = 'pending'",
    { { integer = id }, { text = status }, { text = note } })
  if not ok then return false, tostring(why) end
  if db:changes() == 0 then return false, "no pending proposal " .. tostring(id) end
  return true, ""
end

return Proposals
