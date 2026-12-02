--- Where `cosmic eval` keeps its runs: `runs.db`, one row per run, keyed by round, tool, task and rep, so a round
--- run again goes on where it ended and a report reads every round.

local Json = require("cosmic.json")
local Sqlite = require("cosmic.sqlite")
local type Runner = require("cmd.cosmic.eval.runner")

local record Store
  --- One run as the store keeps it.
  record Row
    round: string
    tool: string
    task: string
    rep: integer
    --- "live" for the model, "replay" for the stand-in.
    mode: string
    model: string
    result: Runner.Result
  end

  --- What a report says of one tool and task.
  record Line
    round: string
    tool: string
    task: string
    mode: string
    runs: integer
    passed: integer
    cost: number
    requests: number
    refused: number
    errors: number
    seconds: number
    --- The mean cost of the runs that passed; 0 for none.
    cost_pass: number
    --- The mean tokens a run took in all: input, output and the cache's, read and written.
    tokens: number
  end
end

local SCHEMA <const> = [[
CREATE TABLE IF NOT EXISTS runs (
  round TEXT NOT NULL, tool TEXT NOT NULL, task TEXT NOT NULL, rep INTEGER NOT NULL,
  mode TEXT NOT NULL, model TEXT NOT NULL, pass INTEGER NOT NULL, why TEXT NOT NULL, seconds REAL NOT NULL,
  requests INTEGER NOT NULL, input INTEGER NOT NULL, output INTEGER NOT NULL, cache_read INTEGER NOT NULL,
  cache_write INTEGER NOT NULL, cost REAL NOT NULL, tools INTEGER NOT NULL, errors INTEGER NOT NULL,
  refused INTEGER NOT NULL, codes TEXT NOT NULL, spawns INTEGER NOT NULL, turns INTEGER NOT NULL,
  session INTEGER NOT NULL, transcript TEXT NOT NULL, at INTEGER NOT NULL,
  PRIMARY KEY (round, tool, task, rep))
]]

--- The store at `path`, made where it is not there; nil and why where it cannot be opened.
function Store.open(path: string): Sqlite.Handle?, string
  local db, why = Sqlite.open(path, { writable = true, create = true })
  if db == nil then return nil, tostring(why) end
  -- Each process of a round run with --jobs writes here: wait for another's write rather than fail.
  db:busy_timeout(30 * 1000 * 1000 * 1000)
  local ok, schema_why = db:exec(SCHEMA)
  if not ok then return nil, tostring(schema_why) end
  return db, ""
end

--- Whether the store holds the run of `round`, `tool`, `task` and `rep`.
function Store.has(db: Sqlite.Handle, round: string, tool: string, task: string, rep: integer): boolean
  local rows, _ = db:rows("SELECT 1 FROM runs WHERE round = ?1 AND tool = ?2 AND task = ?3 AND rep = ?4",
    { round, tool, task, rep })
  return rows ~= nil and #rows > 0
end

--- Keeps `r`, in place of a run of the same key. "" or why.
function Store.put(db: Sqlite.Handle, r: Store.Row, at: integer): string
  local t = r.result.tally
  local ok, why = db:run("INSERT OR REPLACE INTO runs VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12, ?13, " ..
      "?14, ?15, ?16, ?17, ?18, ?19, ?20, ?21, ?22, ?23, ?24)", { r.round, r.tool, r.task, r.rep, r.mode, r.model,
        r.result.pass, r.result.why, r.result.seconds, t.requests, t.input, t.output, t.cache_read, t.cache_write, t.cost,
        t.tools, t.errors, t.refused, assert(Json.encode(t.codes)), t.spawns, t.turns, r.result.session,
        r.result.transcript, at })
  if not ok then return tostring(why) end
  return ""
end

--- How many runs of `tool` in `round` did not pass, and what they all cost.
function Store.tally(db: Sqlite.Handle, round: string, tool: string): integer, number
  local rows, _ = db:rows("SELECT count(*) - coalesce(sum(pass), 0), coalesce(sum(cost), 0.0) FROM runs " ..
      "WHERE round = ?1 AND tool = ?2", { round, tool })
  local row = rows and rows[1]
  if row == nil then return 0, 0.0 end
  return row:integer(1), row:number(2)
end

--- Each tool and task of `round` (every round where nil): runs, passes and the mean of what a run spent.
function Store.report(db: Sqlite.Handle, round?: string): {Store.Line}?, string
  local rows, why = db:rows("SELECT round, tool, task, mode, count(*), sum(pass), avg(cost), avg(requests), avg(refused), " ..
      "avg(errors), avg(seconds), coalesce(sum(CASE WHEN pass = 1 THEN cost END) / nullif(sum(pass), 0), 0.0), " ..
      "avg(input + output + cache_read + cache_write) FROM runs WHERE ?1 IS NULL OR round = ?1 GROUP BY round, tool, task, mode " ..
      "ORDER BY round, tool, task", { if round ~= nil then round else Sqlite.NULL end })
  if rows == nil then return nil, tostring(why) end
  local out: mut {Store.Line} = {}
  for _, row in ipairs(rows) do
    out[#out + 1] = { round = row:text(1), tool = row:text(2), task = row:text(3), mode = row:text(4),
      runs = row:integer(5), passed = row:integer(6), cost = row:number(7), requests = row:number(8),
      refused = row:number(9), errors = row:number(10), seconds = row:number(11), cost_pass = row:number(12),
      tokens = row:number(13) }
  end
  return out, ""
end

--- The refusal codes of `round` (every round where nil), each with how many refused snippets had it.
function Store.codes(db: Sqlite.Handle, round?: string): {string: integer}
  local rows, _ = db:rows("SELECT codes FROM runs WHERE ?1 IS NULL OR round = ?1",
    { if round ~= nil then round else Sqlite.NULL end })
  local out: mut {string: integer} = {}
  for _, row in ipairs(rows or {}) do
    local codes, _ = Json.decode_object(row:text(1))
    for code, n in pairs(codes or {}) do
      out[code] = (out[code] or 0) + (Json.integer_of(n) or 0)
    end
  end
  return out
end

return Store
