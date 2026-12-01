--- The line's "/" calls ([`cmd.cosmic.agent.web.line`]).

local Html = require("cosmic.html")
local Line = require("cmd.cosmic.agent.web.line")
local type Palette = require("cmd.cosmic.agent.web.palette")
local View = require("cmd.cosmic.agent.web.view")
local ListView = require("cmd.cosmic.agent.web.view.lists")
local type Sessions = require("cosmic.agent.sessions")
local Host = require("cosmic.agent.host")

local function input(busy?: boolean, sessions?: {Sessions.Summary}, shown?: integer, reveal?: string, restart?: boolean): Palette.Input
  local view = View.new()
  view.facts.session, view.facts.model, view.facts.busy = 7, "claude-sonnet-5-5", busy == true
  return { q = "", theme = "system", reveal = reveal, facts = view.facts, can_sleep = false, can_restart = restart,
    live = { { id = 7, name = "", task = "", state = "idle" }, { id = 8, name = "lint", task = "lint", state = "working" } },
    working = 1, asleep = {}, sessions = sessions or {}, shown = shown or 7, root = 7, keyed = false,
    can_wake = true, can_archive = true, can_rename = true, can_spawn = true }
end

local function labels(rows: Line.Rows): {string: View.Item}
  local out: mut {string: View.Item} = {}
  for _, one in ipairs(rows.items) do
    out[one.label] = one
  end
  return out
end

local function test_the_empty_line_lists_the_common_functions_and_each_fills_or_runs()
  local by = labels(Line.items(input(), ""))
  assert(by["/go"]!.fill == "/go " and by["/model"]!.fill == "/model " and by["/new"]!.fill == "/new ")
  assert(by["/sessions"]!.url == "/ui/fn/sessions" and by["/sessions"]!.swap == "beforeend" and by["/sessions"]!.fill == nil)
  assert(by["/stop"] == nil and by["/theme"] == nil, "a rare function waits for its name")
  assert(labels(Line.items(input(), "branch-prefix cosmic-agent/"))["/branch-prefix cosmic-agent/"]!.cmd == "branch-prefix")
  assert(labels(Line.items(input(true), ""))["/stop"]!.cmd == "stop", "a turn on offers /stop, which runs")
end

--- /restart is there only where something starts the server again.
local function test_restart_is_offered_only_where_the_server_can_be_started_again()
  local can = input(nil, nil, nil, nil, true)
  local row = labels(Line.items(can, "restart"))["/restart"]
  assert(row ~= nil and row.cmd == "restart" and row.method == "post")
  -- A tool's path typed after it goes with the row: the server restarts on that tool.
  local onto = labels(Line.items(can, "restart /work/new/cosmic "))["/restart /work/new/cosmic"]
  assert(onto ~= nil and onto.cmd == "restart" and onto.arg == "/work/new/cosmic")
  -- "overlay" restarts on the checkout's changed files, with no rebuild, and its hint says so.
  local over = labels(Line.items(can, "restart overlay"))["/restart overlay"]
  assert(over ~= nil and over.arg == "overlay" and (over.hint or ""):find("no rebuild", 1, true) ~= nil)
  assert(labels(Line.items(input(), "restart"))["/restart"] == nil)
end

--- A kept session's page talks through /continue, so it is common there; a live child's page keeps it rare.
local function test_continue_is_common_on_a_kept_sessions_page()
  local by = labels(Line.items(input(false, nil, 3), ""))
  assert(by["/continue"] ~= nil and by["/continue"]!.cmd == "continue" and by["/continue"]!.arg == "3")
  assert(labels(Line.items(input(false, nil, 8), ""))["/continue"] == nil, "a live child has no /continue in the empty line")
end

--- Tab completes a value row into the line, shell style: each says the call it stands for.
local function test_value_rows_say_what_tab_puts_in_the_line()
  local go = labels(Line.items(input(false, {
    { id = 3, started = "2026-11-28", model = "m", messages = 2, first = "flaky test", cost = 0, context = 0 } }), "go "))
  assert(go["Meta #7"]!.complete == "/go 7" and go["#3 flaky test"]!.complete == "/go 3")
  for _, one in ipairs(Line.items(input(), "effort h").items) do
    assert(one.complete == "/effort " .. (one.arg or "?"))
  end
end

--- Tab completes every function's name, from the one list of functions: "/name " for one that takes arguments,
--- "/name" for one that runs as it is.
local function test_tab_completes_every_function_name()
  for _, page in ipairs({ input(), input(true), input(false, nil, 8), input(false, nil, 3) }) do
    local fns = Line.fns(page)
    assert(#fns > 0)
    for _, fn in ipairs(fns) do
      local row = labels(Line.items(page, fn.name))["/" .. fn.name]
      assert(row ~= nil, "a typed name lists its function: " .. fn.name)
      local tab = row!.fill or row!.complete
      local want = "/" .. fn.name .. (if fn.takes then " " else "" end)
      assert(tab == want, fn.name .. ": Tab puts " .. tostring(tab) .. ", not " .. want)
    end
  end
end

--- /clear empties the context of a live session the page shows, between turns: never a kept session's, never
--- during a turn.
local function test_clear_is_offered_for_a_live_session_between_turns()
  local live = labels(Line.items(input(), "clear"))
  assert(live["/clear"] ~= nil and live["/clear"]!.cmd == "clear")
  assert(labels(Line.items(input(false, nil, 8), "clear"))["/clear"] ~= nil, "a live sibling clears too")
  assert(labels(Line.items(input(true), "clear"))["/clear"] == nil, "not during a turn")
  assert(labels(Line.items(input(false, nil, 3), "clear"))["/clear"] == nil, "not a kept session")
end

local function test_a_typed_name_finds_the_rare_functions_too()
  local rows = Line.items(input(), "the")
  assert(rows.query == "the" and labels(rows)["/theme"] ~= nil)
end

local function test_go_lists_the_meta_session_its_siblings_and_the_kept_sessions()
  local by = labels(Line.items(input(false, {
    { id = 3, started = "2026-11-28", model = "m", messages = 2, first = "flaky test", cost = 0, context = 0 } }), "go "))
  assert(by["Meta #7"] ~= nil and by["#8 lint"] ~= nil and by["#3 flaky test"] ~= nil)
  assert(by["/go"] == nil and by["Effort: low"] == nil)
end

local function test_model_and_effort_list_their_values()
  local m = Line.items(input(), "model son")
  assert(m.query == "son")
  for _, one in ipairs(m.items) do
    assert(one.group == "Model")
  end
  local e = labels(Line.items(input(), "effort "))
  assert(e["Effort: high"]!.cmd == "effort" and e["Effort: high"]!.arg == "high")
end

local function test_new_starts_a_session_with_the_words_as_its_task()
  local rows = Line.items(input(), "new fix the flaky test")
  assert(#rows.items == 1 and rows.items[1]!.cmd == "child" and rows.items[1]!.arg == "fix the flaky test")
end

local function test_a_line_that_names_no_function_has_no_rows()
  assert(#Line.items(input(), "etc/hosts is gone").items == 0)
  assert(#Line.items(input(), "nope x").items == 0)
end

local function test_the_view_draws_a_fill_row_with_no_request()
  local html = Html.raw(ListView.palette(Line.items(input(), "").items, ""))
  assert(html:find('data-fill="/go "', 1, true) ~= nil)
  local go = html:match('<button[^>]-data%-fill="/go "[^>]*>')
  assert(go ~= nil and go:find("hx-", 1, true) == nil)
end

--- /reveal turns the word-by-word reveal on or off; the current one is marked, and "off" narrows to its row.
local function test_reveal_offers_on_and_off_and_marks_the_current_one()
  local rows = Line.items(input(), "reveal ").items
  assert(#rows == 2 and rows[1].complete == "/reveal on" and rows[2].complete == "/reveal off" and rows[1].hint == "current")
  local marked: mut {string: string} = {}
  for _, one in ipairs(Line.items(input(nil, nil, nil, "off"), "reveal ").items) do
    marked[one.arg or ""] = one.hint or ""
  end
  assert(marked["off"] == "current" and marked["on"] == "", "the off row is the current one")
end

--- /times shows every message's time or only on hover; "off" is the default.
local function test_times_offers_on_and_off_with_off_the_default()
  local marked: mut {string: string} = {}
  local rows = Line.items(input(), "times ").items
  for _, one in ipairs(rows) do
    marked[one.arg or ""] = one.hint or ""
  end
  assert(#rows == 2 and marked["off"] == "current" and marked["on"] == "", "off is the current one")
  local on = Line.items(input(), "times on").items
  assert(#on >= 1 and on[1]!.arg == "on", "\"/times on\" picks the on row first")
end

local function test_the_empty_line_offers_the_tutorial()
  local by = labels(Line.items(input(), ""))
  assert(by["/tutorial"]!.cmd == "tutorial" and by["/tutorial"]!.fill == nil)
end

local function test_keys_lists_the_actions_and_binds_one()
  local by = labels(Line.items(input(), "keys "))
  assert(by["/keys up"]!.fill == "/keys up " and by["/keys reset"]!.cmd == "keys")
  local bind = Line.items(input(), "keys up C-k ArrowUp").items
  assert(#bind == 1 and bind[1]!.cmd == "keys" and bind[1]!.arg == "up C-k ArrowUp" and bind[1]!.disabled ~= true)
  local bad = Line.items(input(), "keys up x-y").items
  assert(bad[1]!.disabled == true)
end

--- /hours sets the clock; "/cl" Tab is still "/clear" alone.
local function test_hours_sets_the_clock_and_cl_still_completes_to_clear()
  local rows = Line.items(input(), "hours ").items
  local completes: mut {string: boolean} = {}
  for _, one in ipairs(rows) do
    completes[one.complete or ""] = true
  end
  assert(completes["/hours 12"] == true and completes["/hours 24"] == true and completes["/hours auto"] == true, "/hours offers 12, 24 and auto")
  local cl = Line.items(input(), "cl").items
  local names: mut {string} = {}
  for _, one in ipairs(cl) do
    local label = one.label
    if label:find("^/cl") ~= nil then names[#names + 1] = label end
  end
  assert(#names == 1 and names[1] == "/clear", table.concat(names, ","))
end

--- Each function of the line names what an agent calls to do the same (a Host call that is there), or why it is the
--- reader's alone, or that no call does it yet: a new function comes with its agent's call.
local function test_every_function_has_an_agents_call_or_says_why_not()
  for _, name in ipairs(Line.names()) do
    local said = Line.AGENT[name]
    assert(said ~= nil, "/" .. name .. " names no agent's call: add it to Line.AGENT (a Host call, page: why, or todo: what)")
    local call = said:match("^Host%.([%w_]+)$")
    assert(call ~= nil or said:match("^page: .") ~= nil or said:match("^todo: .") ~= nil, name .. ": " .. said)
    if call ~= nil then
      assert(type(rawget(Host, call)) == "function", name .. ": no Host." .. call)
    end
  end
end
