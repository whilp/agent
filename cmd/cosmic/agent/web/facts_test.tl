local Json = require("cosmic.json")
local Facts = require("cmd.cosmic.agent.web.facts")

local function apply(f: Facts, line: string)
  Facts.apply(f, assert(Json.decode_object(line)))
end

--- A session's facts follow its events: its id and model, a prompt starts a turn (a steer after results does not),
--- requests add up, an end stops the turn, and a proposal waits until it is answered.
local function test_the_facts_follow_the_events()
  local f = Facts.new()
  apply(f, '{"type":"session","id":7,"model":"m","unfinished":true}')
  assert(f.session == 7 and f.model == "m" and f.unfinished)
  apply(f, '{"type":"message","message":{"role":"user","content":"go"}}')
  assert(f.busy and not f.unfinished and f.prompts == 1)
  apply(f, '{"type":"message","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"a","content":"1"}]}}')
  assert(f.prompts == 1)
  apply(f, '{"type":"request","request":{"input_tokens":10,"cache_read":30,"output_tokens":5,"cost":0.5}}')
  assert(f.tokens == 15 and f.context == 40 and f.cached == 30 and f.inputs == 40 and f.cost == 0.5)
  apply(f, '{"type":"end","ok":true}')
  assert(not f.busy)
  apply(f, '{"type":"effort","effort":"high"}')
  apply(f, '{"type":"propose","id":3,"kind":"change","target":4,"reason":"why"}')
  assert(#f.asks == 1 and f.asks[1]!.what == "change the config of #4" and f.asks[1]!.why == "why")
  apply(f, '{"type":"proposal","id":3,"status":"approved"}')
  assert(#f.asks == 0)
  local cleared = Facts.cleared(f)
  assert(cleared.session == 7 and cleared.effort == "high" and cleared.tokens == 0 and cleared.prompts == 0)
end

--- A restart's OK? line names what it restarts on: the checkout's changes, a new tool, or the same one.
local function test_a_restart_says_what_it_restarts_on()
  local function what(task: string): string
    local short, _ = Facts.proposal_what(assert(Json.decode_object('{"kind":"restart","task":"' .. task .. '"}')))
    return short
  end
  assert(what("overlay") == "restart the server on the checkout's changes")
  assert(what("/work/new/cosmic") == "restart the server on a new tool")
  assert(what("") == "restart the server")
end
