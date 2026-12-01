--- What the page knows of a live session from its rpc events, apart from how they are drawn: which session it is,
--- its model and effort, what it has cost, how full its context is, whether a turn is on, and the proposals not yet
--- answered. [`Facts.apply`] takes each event; the server reads these to steer (is a turn on, which session is this),
--- and [`cmd.cosmic.agent.web.view`] draws them (the header, the composer bar, the OK? bar).

local Json = require("cosmic.json")

local record Facts
  --- A proposal not yet answered: its id, what it would do, and why the session asks.
  record Ask
    id: integer
    what: string
    why: string
  end

  --- The live session's id, 0 until the child names it.
  mut session: integer
  mut model: string
  --- The effort the next turn thinks at, once one is chosen ("" for the model's own).
  mut effort: string
  mut cost: number
  mut tokens: integer
  --- The input tokens of the last request (cache reads and writes too): how full the context is.
  mut context: integer
  --- The input tokens of every request so far: those read from the cache, and all (read, written and new).
  mut cached: integer
  mut inputs: integer
  --- The session length to aim for (the CONTEXT_TARGET setting): the context is shown as a share of it.
  mut target: integer
  --- Whether a turn is on.
  mut busy: boolean
  --- Whether the session's last turn did not finish, until a turn starts.
  mut unfinished: boolean
  --- How many prompts (from the person or another session) this run has had: a prompt's turn number, which a fork
  --- counts back from.
  mut prompts: integer
  --- The proposals not yet answered, oldest first.
  asks: mut {Facts.Ask}
end

--- The session length to aim for where no setting says.
local TARGET <const> = 250000

--- Nothing known yet.
function Facts.new(): Facts
  return { session = 0, model = "", effort = "", cost = 0, tokens = 0, context = 0, cached = 0, inputs = 0, target = TARGET,
    busy = false, unfinished = false, prompts = 0, asks = {} }
end

--- What a proposal would do ("change the config of #4"), and that with its task where it has one (not a restart's tool).
function Facts.proposal_what(object: {string: Json.Value}): string, string
  local target = Json.integer_of(object["target"]) or 0
  local task = Json.string_of(object["task"]) or ""
  local kind = Json.string_of(object["kind"])
  if kind == "restart" then
    -- Its task is the path of the tool it restarts on, a long build path: the card shows it, the OK? line its reason.
    local what = if task == "overlay" then "restart the server on the checkout's changes"
      elseif task ~= "" then "restart the server on a new tool" else "restart the server" end
    return what, what
  end
  local what = if kind == "change" then "change the config of #" .. tostring(target)
    elseif kind == "project" then "make a project" else "start a session" end
  return what, what .. (if task ~= "" then ": " .. task else "" end)
end

--- Whether a user message is a prompt: not the results of the model's calls (which a steer may ride after).
local function is_prompt(message: {string: Json.Value}): boolean
  local blocks = Json.array_of(message["content"])
  local first = if blocks ~= nil and #blocks > 0 then Json.object_of(blocks[1]) else nil end
  return first == nil or first["type"] ~= "tool_result"
end

--- What one rpc event (decoded) tells of the session.
function Facts.apply(f: Facts, object: {string: Json.Value})
  local kind = Json.string_of(object["type"]) or ""
  if kind == "session" then
    local id = Json.integer_of(object["id"])
    if id ~= nil then f.session = id end
    local model = Json.string_of(object["model"])
    if model ~= nil then f.model = model end
    f.unfinished = object["unfinished"] == true
  elseif kind == "message" then
    local message = Json.object_of(object["message"])
    if message == nil or Json.string_of(message["role"]) == "assistant" or not is_prompt(message) then
      return
    end
    f.busy = true
    f.unfinished = false
    f.prompts = f.prompts + 1
  elseif kind == "retry" then
    f.busy = true
  elseif kind == "model" then
    f.model = Json.string_of(object["model"]) or ""
    f.effort = ""
  elseif kind == "effort" then
    f.effort = Json.string_of(object["effort"]) or ""
  elseif kind == "request" then
    local request = Json.object_of(object["request"]) or {}
    f.cost = f.cost + (Json.number_of(request["cost"]) or 0)
    f.tokens = f.tokens + (Json.integer_of(request["input_tokens"]) or 0) + (Json.integer_of(request["output_tokens"]) or 0)
    local used = (Json.integer_of(request["input_tokens"]) or 0) + (Json.integer_of(request["cache_read"]) or 0) +
      (Json.integer_of(request["cache_write_5m"]) or 0) + (Json.integer_of(request["cache_write_1h"]) or 0)
    if used > 0 then f.context = used end
    f.cached = f.cached + (Json.integer_of(request["cache_read"]) or 0)
    f.inputs = f.inputs + used
    local model = Json.string_of(request["model"])
    if model ~= nil then f.model = model end
  elseif kind == "end" then
    f.busy = false
    f.unfinished = false
  elseif kind == "exit" then
    f.busy = false
  elseif kind == "propose" then
    local _, summary = Facts.proposal_what(object)
    table.insert(f.asks, { id = Json.integer_of(object["id"]) or 0, what = summary, why = Json.string_of(object["reason"]) or "" })
  elseif kind == "proposal" then
    local id = Json.integer_of(object["id"]) or 0
    for i = #f.asks, 1, -1 do
      if f.asks[i]!.id == id then table.remove(f.asks, i) end
    end
  end
end

--- The facts of a session whose context was cleared: the same session, model, effort and target, all else afresh.
function Facts.cleared(was: Facts): Facts
  local f = Facts.new()
  f.session, f.model, f.effort, f.target = was.session, was.model, was.effort, was.target
  return f
end

return Facts
