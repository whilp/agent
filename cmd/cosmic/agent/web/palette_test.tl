--- The rows of the command palette ([`cmd.cosmic.agent.web.palette`]).

local type Json = require("cosmic.json")
local Palette = require("cmd.cosmic.agent.web.palette")
local View = require("cmd.cosmic.agent.web.view")
local type Sessions = require("cosmic.agent.sessions")

--- What a test changes of [`input`]'s root page with nothing on.
local record Over
  q?: string
  busy?: boolean
  live?: {Palette.Live}
  working?: integer
  asleep?: {Sessions.Summary}
  sessions?: {Sessions.Summary}
  shown?: integer
  keyed?: boolean
  models?: function(): {Json.Value}?, string
end

local function input(over?: Over): Palette.Input
  local o = over or {}
  local view = View.new()
  view.facts.session, view.facts.model, view.facts.busy = 7, "claude-sonnet-5-5", o.busy == true
  return { q = o.q or "", theme = "system", facts = view.facts, can_sleep = false,
    live = o.live or { { id = 7, name = "", task = "", state = "idle" } }, working = o.working or 0, asleep = o.asleep or {},
    sessions = o.sessions or {}, shown = o.shown or 7, root = 7, models = o.models, keyed = o.keyed == true,
    can_wake = true, can_archive = true, can_rename = true, can_spawn = true }
end

local function labels(items: {View.Item}): {string: View.Item}
  local out: mut {string: View.Item} = {}
  for _, one in ipairs(items) do
    out[one.label] = one
  end
  return out
end

local function test_a_turn_offers_stop_and_an_idle_root_does_not()
  assert(labels(Palette.items(input()))["Stop the turn"] == nil)
  local busy = labels(Palette.items(input({ busy = true })))
  assert(busy["Stop the turn"] ~= nil)
  -- A model is not changed during a turn.
  assert(busy["Haiku"] ~= nil and busy["Haiku"]!.disabled == true)
end

local function test_connections_are_a_row_that_runs_connect()
  local rows = labels(Palette.items(input()))
  assert(rows["Connections"] ~= nil and rows["Connections"]!.cmd == "connect" and rows["Connections"]!.arg == "")
  assert(rows["Settings: Anthropic API key"] == nil)
end

local function test_the_model_rows_say_which_is_current_and_what_needs_a_key()
  local rows = labels(Palette.items(input({ q = "model " })))
  assert(rows["Sonnet"]!.hint == "current", tostring(rows["Sonnet"]!.hint))
  -- Models that need a key not set are one row that runs /connect openrouter.
  assert(rows["3 more models"] ~= nil and rows["3 more models"]!.cmd == "connect" and rows["3 more models"]!.arg == "openrouter" and rows["Luna"] == nil)
  assert((rows["Sonnet"]!.cols or {})[1] == "Anthropic mid")
  assert(rows["More: type to search every OpenRouter model, or a vendor/name id"] ~= nil)
  -- The whole list is asked for only by a search in the scope, and lists what the short list has not.
  local asked = 0
  local found = labels(Palette.items(input({ q = "model gpt", keyed = true, models = function(): {Json.Value}?, string
    asked = asked + 1
    return { { id = "openai/gpt-5", name = "GPT-5", prompt = 1, completion = 10, context = 400000 } }, ""
  end })))
  local gpt = found["Model: openai/gpt-5"]
  assert(asked == 1 and gpt ~= nil and gpt.disabled == false, tostring(asked))
  assert(gpt.cols ~= nil and gpt.cols[1] == "$1.00/$10.00 per M" and gpt.cols[2] == "400k ctx")
  local sol = labels(Palette.items(input({ q = "model sol", keyed = true, models = function(): {Json.Value}?, string
    return { { id = "openai/gpt-6-sol", context = 1050000 } }, ""
  end })))
  assert(sol["Use model sol"] == nil and sol["Sol"] ~= nil and sol["Sol"]!.arg == "openai/gpt-6-sol")
  assert((sol["Sol"]!.cols or {})[2] == "1m ctx")
  local custom = labels(Palette.items(input({ q = "model vendor/custom" })))
  assert(custom["Use model vendor/custom"] ~= nil and custom["Use model vendor/custom"]!.arg == "vendor/custom")
end

local function test_a_kept_session_shown_offers_continue_archive_and_rename()
  local kept: Sessions.Summary = { id = 4, started = "s", model = "m", messages = 1, first = "fix it", cost = 0, context = 0 }
  local rows = labels(Palette.items(input({ sessions = { kept }, shown = 4, q = "rename tidy" })))
  assert(rows["Continue session #4"] ~= nil and rows["Archive session #4"] ~= nil)
  assert(rows["Rename session #4 to tidy"] ~= nil and rows["Rename session #4 to tidy"]!.arg == "4 tidy")
  -- The search names no command: the last row starts a session with it as its task.
  assert(rows["New session: rename tidy"] ~= nil)
end

local function test_live_lists_the_meta_session_its_siblings_and_those_asleep()
  local rows = Palette.items(input({ live = { { id = 7, name = "main", task = "", state = "idle" }, { id = 8, name = "", task = "lint", state = "working" } }, working = 1,
    asleep = { { id = 9, started = "s", model = "m", messages = 1, first = "docs", cost = 0, context = 0, parent = 7 } } }))
  local by = labels(rows)
  assert(by["Meta #7 main"]!.hint == "idle · here" and by["#8 lint"]!.hint == "working")
  assert(by["#9 docs"]!.hint == "asleep" and by["Stop every other session's turn"]!.hint == "1 working")
end

local function test_a_session_is_called_by_its_name_else_its_first_prompt()
  assert(Palette.called("tidy", "fix") == "tidy" and Palette.called("", "fix") == "fix" and Palette.called(nil, "fix") == "fix")
end
