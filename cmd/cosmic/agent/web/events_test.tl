--- The events of `cosmic agent serve`'s page ([`cmd.cosmic.agent.web.events`]): what a batch keeps, and what the summary says.

local Html = require("cosmic.html")
local Events = require("cmd.cosmic.agent.web.events")
local Json = require("cosmic.json")

local function store(): Events.Store
  return (assert(Events.open(nil)))
end

local function batch(events: {Json.Value}, page?: string): string
  return assert(Json.encode({ page = page or "p1", session = 7, events = Json.array(events) }))
end

local function test_a_batch_keeps_its_well_formed_events_and_lets_the_rest_go()
  local s = store()
  local now = Events.now_ms()
  local kept, why = Events.ingest(s, batch({
    { t = now, k = "click", n = "results>button.item", d = { label = "Model", i = 0 } },
    { t = now, k = "picker", n = "open", ms = 12.5 },
    { k = "bad kind!", n = "x" },
    { k = "click" },
    { t = 1, k = "key", n = "Meta+k" },
  }))
  assert(why == "" and kept == 3, tostring(kept) .. why)
  local recent = Events.recent(s, 10)
  assert(#recent == 3)
  -- Newest first; a clock far out is the server's time; the page and session are the batch's.
  assert(recent[1]!.kind == "key" and recent[1]!.ts >= now and recent[1]!.page == "p1" and recent[1]!.session == 7)
  assert(recent[2]!.ms == 12.5 and recent[3]!.data ~= nil and recent[3]!.data!:find('"label":"Model"', 1, true) ~= nil)
end

local function test_a_batch_that_is_no_object_or_too_long_is_refused()
  local s = store()
  local _, why = Events.ingest(s, "[1]")
  assert(why ~= "")
  local _, long = Events.ingest(s, string.rep(" ", Events.MAX_BODY + 1))
  assert(long:find("too long", 1, true) ~= nil)
  local _, none = Events.ingest(s, '{"page":"p"}')
  assert(none == "no events")
end

local function test_a_request_names_its_route_not_what_it_named()
  assert(Events.route("/s/123") == "/s/:id")
  assert(Events.route("/ui/img/" .. string.rep("a", 64) .. "?s=4") == "/ui/img/:sha")
  assert(Events.route("/ui/palette?q=secret words") == "/ui/palette")
  assert(Events.route("http://127.0.0.1:8765/ui/send") == "/ui/send")
  local s = store()
  local _, _ = Events.ingest(s, batch({ { k = "req", n = "GET /ui/past/42?x=1", ms = 3 } }))
  assert(Events.recent(s, 1)[1]!.name == "GET /ui/past/:id")
end

local function test_the_summary_gives_each_timing_its_middle_and_slow_end()
  local s = store()
  for i = 1, 100 do
    Events.note(s, "turn", "first_words", i * 1.0, 7)
  end
  Events.note(s, "req", "POST /ui/send", 2, nil, { status = 204 })
  local _, _ = Events.ingest(s, batch({ { k = "click", n = "button#send" }, { k = "click", n = "button#send" },
    { k = "error", n = "js", d = { msg = "boom" } } }))
  local sum = Events.summary(s)
  assert(sum.events == 104 and sum.pages == 1)
  local first = sum.timings[1]!
  assert(first.kind == "turn" and first.count == 100 and first.p50 == 50 and first.p95 == 95 and first.max == 100)
  assert(sum.counts[1]!.name == "button#send" and sum.counts[1]!.count == 2)
  assert(#sum.problems == 1 and sum.problems[1]!.name == "js")
  local html = Html.raw(Events.html(sum))
  assert(html:find("p95 95 ms", 1, true) ~= nil and html:find("boom", 1, true) ~= nil)
end

local function test_a_server_event_is_also_a_json_line()
  local lines: mut {string} = {}
  local s = assert(Events.open(nil, function(line: string) lines[#lines + 1] = line end))
  Events.note(s, "rpc", "start")
  local _, _ = Events.ingest(s, batch({ { k = "click", n = "a" }, { k = "error", n = "js" } }))
  -- The server's own, and the page's trouble; not the page's every click.
  assert(#lines == 2 and lines[1]!:match("^log {") ~= nil)
  local object = assert(Json.decode_object(lines[1]!:sub(5)))
  assert(object["kind"] == "rpc" and object["src"] == "server")
end

local function test_the_text_of_an_event_is_escaped()
  local s = store()
  local _, _ = Events.ingest(s, batch({ { k = "error", n = "<b>x</b>" } }))
  local html = Html.raw(Events.html(Events.summary(s)))
  assert(html:find("<b>x</b>", 1, true) == nil and html:find("&lt;b&gt;", 1, true) ~= nil)
end

local function test_the_json_of_the_latest_events()
  local s = store()
  Events.note(s, "rpc", "start", nil, nil, { root = true })
  local object = assert(Json.decode_object(Events.json(Events.recent(s, 5))))
  local list = assert(Json.array_of(object["events"]))
  local first = assert(Json.object_of(list[1]))
  assert(first["kind"] == "rpc" and Json.object_of(first["data"])!["root"] == true)
end

local function test_a_raise_in_a_guarded_task_is_kept_as_an_error_event()
  local s = store()
  local ran = false
  assert(Events.guarded(s, "child line", 3, function() ran = true end) and ran)
  assert(not Events.guarded(s, "child line", 3, function() error("bad line") end))
  local e = assert(Events.recent(s, 1, "error")[1])
  assert(e.name == "child line" and e.session == 3, e.name)
  assert((e.data or ""):find("bad line", 1, true) ~= nil, e.data)
  -- With no store it still does not raise.
  assert(not Events.guarded(nil, "timer", nil, function() error("x") end))
end
