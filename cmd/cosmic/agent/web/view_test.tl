--- The HTML of the page of `cosmic agent serve` ([`cmd.cosmic.agent.web.view`]).

local Html = require("cosmic.html")
local Json = require("cosmic.json")
local Time = require("cosmic.time")
local View = require("cmd.cosmic.agent.web.view")
local ListView = require("cmd.cosmic.agent.web.view.lists")
local LogView = require("cmd.cosmic.agent.web.view.log")

local function test_text_is_escaped_and_cut_at_a_characters_edge()
  assert(Html.raw(View.escape("<a href='x'>&</a>")) == "&lt;a href=&#39;x&#39;&gt;&amp;&lt;/a&gt;", Html.raw(View.escape("<a href='x'>&</a>")))
  assert(View.cut("abc", 5) == "abc")
  assert(View.cut("abcdef", 3) == "abc")
  -- "é" is two bytes: a cut in its middle leaves it out whole.
  assert(View.cut("aé", 2) == "a")
end

local function test_a_turn_sets_the_buttons_and_its_end_sets_them_back()
  local state = View.new()
  local started = LogView.render(state, '{"type":"message","message":{"role":"user","content":"go"}}')
  assert(#started == 1 and started[1].event == "log")
  assert(state.facts.busy and started[1].data:find('aria-label="Steer"', 1, true) ~= nil, started[1].data)
  assert(started[1].data:find('id="stop"', 1, true) ~= nil)
  local ended = LogView.render(state, '{"type":"end","ok":false,"error":"aborted"}')
  assert(not state.facts.busy and ended[1]!.data:find('<div class="note">stopped</div>', 1, true) ~= nil, ended[1]!.data)
  assert(ended[1]!.data:find('aria-label="Send"', 1, true) ~= nil and ended[1]!.data:find('id="stop"', 1, true) == nil)
  local failed = LogView.render(state, '{"type":"end","ok":false,"error":"429 <slow>"}')
  assert(failed[1]!.data:find('<div class="detail">429 &lt;slow&gt;</div>', 1, true) ~= nil, failed[1]!.data)
end

local function test_a_steer_shows_after_the_results_it_rode_with()
  local state = View.new()
  local _ = LogView.render(state, '{"type":"message","message":{"role":"user","content":"go"}}')
  local out = LogView.render(state, '{"type":"message","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"t1","content":"x"},{"type":"text","text":"use <b>tabs</b>"}]}}')
  assert(#out == 1 and out[1]!.event == "log", "one log event")
  assert(out[1]!.data:find('<div class="msg user steer">use &lt;b&gt;tabs&lt;/b&gt;</div>', 1, true) ~= nil, out[1]!.data)
  assert(state.facts.prompts == 1, "a steer is not a new prompt")
  local plain = LogView.render(state, '{"type":"message","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"t1","content":"x"}]}}')
  assert(plain[1]!.data:find("steer", 1, true) == nil, plain[1]!.data)
end

local function test_a_delta_is_not_kept_and_a_message_clears_it()
  local state = View.new()
  -- The first words show only that an answer is coming; raw Markdown never shows.
  local d = LogView.render(state, '{"type":"delta","text":"<x> **a"}')
  assert(d[1]!.event == "delta" and d[1]!.data == '<span class="typing"></span>', d[1]!.data)
  assert(#LogView.render(state, '{"type":"delta","text":"b**"}') == 0)
  -- A blank line ends a block: the page gets the whole blocks so far, rendered.
  local para = LogView.render(state, '{"type":"delta","text":"\\n\\n```\\ncode\\n\\nmore"}')[1]!.data
  assert(para:find("&lt;x&gt; <strong>ab</strong>", 1, true) ~= nil and para:find("code", 1, true) == nil, para)
  -- A blank line inside a code block does not end it; its closing fence does.
  local fenced = LogView.render(state, '{"type":"delta","text":"\\n```\\ntail"}')[1]!.data
  assert(fenced:find("more", 1, true) ~= nil and fenced:find("tail", 1, true) == nil, fenced)
  local m = LogView.render(state, '{"type":"message","message":{"role":"assistant","content":[{"type":"text","text":"hi"}]},"html":"<p>hi</p>"}')
  assert(m[1]!.data:find('<div class="msg assistant md"><p>hi</p></div>', 1, true) ~= nil, m[1]!.data)
  assert(m[1]!.data:find('<div id="live" hx-swap-oob="innerHTML"></div>', 1, true) ~= nil)
  assert(state.live == "" and state.settled == 0)
end

local function test_a_tools_result_draws_its_box_again_and_a_long_one_is_cut()
  local state = View.new()
  local call = LogView.render(state, '{"type":"message","message":{"role":"assistant","content":[' ..
      '{"type":"tool_use","id":"a b","name":"other","input":{"x":"y","lines":[1,2]}}]}}')
  -- An id is made safe for an attribute; a tool of no view of its own shows its input's fields.
  local drawn = call[1]!.data
  assert(drawn:find('<div class="tool running" id="t-a_b">', 1, true) ~= nil and drawn:find("lines=[1,2] x=y", 1, true) ~= nil, drawn)
  local long = string.rep("y", View.LIMIT + 10)
  local result = LogView.render(state, '{"type":"message","message":{"role":"user","content":[' ..
      '{"type":"tool_result","tool_use_id":"a b","is_error":true,"content":[{"type":"text","text":"' .. long .. '"}]}]}}')
  local html = result[1]!.data
  assert(html:find('<div class="tool bad" id="t-a_b" hx-swap-oob="outerHTML">', 1, true) ~= nil, html:sub(1, 200))
  assert(html:find("and 10 bytes more", 1, true) ~= nil and not state.facts.busy)
  assert(state.tools["a b"] == nil and #state.pending == 0)
end

local RUN_CALL <const> = '{"type":"message","message":{"role":"assistant","content":[' ..
  '{"type":"tool_use","id":"r1","name":"run","input":{"code":"-- list\\nlocal n = 1\\nreturn n"}}]}}'

local function test_a_run_shows_its_code_output_value_and_changes()
  local state = View.new()
  local drawn = LogView.render(state, RUN_CALL)[1]!.data
  -- The head shows the first line that is code; the code is Teal, colored by the lexer.
  assert(drawn:find('<code class="hint">local n = 1</code>', 1, true) ~= nil, drawn)
  -- A short snippet that has not run yet shows its code open.
  assert(drawn:find('<details class="code" data-key="t-r1:code" open>', 1, true) ~= nil, drawn)
  assert(drawn:find('<span class="c">-- list</span>', 1, true) ~= nil and drawn:find('<span class="k">local</span>', 1, true) ~= nil, drawn)
  LogView.render(state, '{"type":"tool","name":"run","input":{}}')
  LogView.render(state, '{"type":"result","name":"run","is_error":false,"changes":[' ..
      '{"path":"a.md","edits":[{"old":"teh\\n","new":"the\\n"}]},{"path":"b.md","lines":2},{"more":1}]}')
  local done = LogView.render(state, '{"type":"message","message":{"role":"user","content":[{"type":"tool_result",' ..
      '"tool_use_id":"r1","is_error":false,"content":[{"type":"text","text":"[Output cut: a note]\\nhello\\n<b>\\nReturned: {\\"n\\":1}"}]}]}}')
  local html = done[1]!.data
  assert(html:find('<div class="tool ok" id="t-r1" hx-swap-oob="outerHTML">', 1, true) ~= nil, html)
  assert(html:find('<div class="note runnote">Output cut: a note</div>', 1, true) ~= nil, html)
  assert(html:find('<details class="output" data-key="t-r1:output"><summary>output · 2 lines · cut</summary><div class="note runnote">Output cut: a note</div>' ..
      '<pre class="out">hello\n&lt;b&gt;</pre></details>', 1, true) ~= nil, html)
  assert(html:find('<span class="label">returned</span>', 1, true) ~= nil and html:find('<span class="p">&quot;n&quot;</span>', 1, true) ~= nil, html)
  assert(html:find('<span class="meta">2 lines, returned</span>', 1, true) ~= nil, html)
  assert(html:find('<span class="path">a.md</span> <span class="add">+1</span> <span class="del">−1</span>', 1, true) ~= nil, html)
  -- a.md is Markdown, so its diff is colored as Markdown.
  assert(html:find('<span class="row del"><span class="mk">-</span>teh\n</span>', 1, true) ~= nil, html)
  assert(html:find('<span class="row add"><span class="mk">+</span>the\n</span>', 1, true) ~= nil, html)
  assert(html:find('<pre class="diff hl lang">', 1, true) ~= nil, html)
  assert(html:find("written, 2 lines", 1, true) ~= nil and html:find("and 1 more change", 1, true) ~= nil, html)
  assert(next(state.changes) == nil)
end

local function test_a_refused_or_failed_run_says_so()
  local state = View.new()
  LogView.render(state, RUN_CALL)
  local refused = LogView.render(state, '{"type":"message","message":{"role":"user","content":[{"type":"tool_result",' ..
      '"tool_use_id":"r1","is_error":true,"content":"The checker refused the snippet, so it did not run:\\nrun.tl:1:1: bad"}]}}')[1]!.data
  assert(refused:find('<div class="label">The checker refused the snippet, so it did not run:</div><pre class="err">run.tl:1:1: bad</pre>', 1, true) ~= nil, refused)
  assert(refused:find('<span class="meta">not run</span>', 1, true) ~= nil, refused)
  LogView.render(state, RUN_CALL)
  local failed = LogView.render(state, '{"type":"message","message":{"role":"user","content":[{"type":"tool_result",' ..
      '"tool_use_id":"r1","is_error":true,"content":"half\\nError: run.tl:3: boom"}]}}')[1]!.data
  assert(failed:find('<pre class="out">half</pre>', 1, true) ~= nil and failed:find('<pre class="err">run.tl:3: boom</pre>', 1, true) ~= nil, failed)
end

local function run_call(id: string, code: string): string
  return '{"type":"message","message":{"role":"assistant","content":[{"type":"tool_use","id":"' .. id ..
    '","name":"run","input":{"code":"' .. code .. '"}}]}}'
end

local function run_result(id: string, failed: boolean): string
  return '{"type":"message","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"' .. id ..
    '","is_error":' .. tostring(failed) .. ',"content":[{"type":"text","text":"ok"}]}]}}'
end

--- Consecutive run calls are one group row: ">Running actions<" while live, ">Ran 2 actions<" once all answered.
local function test_consecutive_runs_are_one_group_live()
  local state = View.new()
  local first = LogView.render(state, run_call("a", "return 1"))[1]!.data
  assert(first:find('<details class="runs" id="g-1" data-key="g:t-a">', 1, true) ~= nil and first:find(">Running an action<", 1, true) ~= nil, first)
  assert(first:find('<div class="tool running" id="t-a">', 1, true) ~= nil, first)
  local second = LogView.render(state, run_call("b", "return 2"))[1]!.data
  -- The second joins the first's group: its box is appended to the body, the summary swapped.
  assert(second:find('hx-swap-oob="beforeend:#g-1-body"', 1, true) ~= nil and second:find('<details class="runs"', 1, true) == nil, second)
  assert(second:find(">Running actions<", 1, true) ~= nil and second:find('<span class="name">Running actions</span></span>', 1, true) ~= nil, second)
  -- A third is appended to the body, the summary swapped.
  local third = LogView.render(state, run_call("t", "return 9"))[1]!.data
  assert(third:find('hx-swap-oob="beforeend:#g-1-body"', 1, true) ~= nil and third:find(">Running actions<", 1, true) ~= nil, third)
  local _ = LogView.render(state, run_result("t", false))
  local one = LogView.render(state, run_result("a", false))[1]!.data
  assert(one:find(">Running actions<", 1, true) ~= nil and one:find("done", 1, true) == nil, one)
  local two = LogView.render(state, run_result("b", true))[1]!.data
  assert(two:find(">Ran 3 actions (1 failed)<", 1, true) ~= nil and two:find('class="gs bad"', 1, true) ~= nil, two)
  assert(two:find('<div class="tool bad" id="t-b" hx-swap-oob="outerHTML">', 1, true) ~= nil, two)
  -- Words end the group: the next run opens another.
  LogView.render(state, '{"type":"message","message":{"role":"assistant","content":[{"type":"text","text":"hm"}]}}')
  local later = LogView.render(state, run_call("c", "return 3"))[1]!.data
  assert(later:find('<details class="runs" id="g-2" data-key="g:t-c">', 1, true) ~= nil, later)
end

--- An action that joins a group whose others have answered keeps the row's "Ran 1 action" for a moment (the
--- page's CSS shows Running after it), so a fast one goes from Ran 1 to Ran 2 with no blip.
local function test_an_action_joining_an_answered_group_keeps_its_ran_line()
  local state = View.new()
  LogView.render(state, run_call("a", "return 1"))
  LogView.render(state, run_result("a", false))
  local joined = LogView.render(state, run_call("b", "return 2"))[1]!.data
  assert(joined:find('<span class="gs running was-ok" id="g-1-sum" hx-swap-oob="outerHTML"><span class="st">✓</span><span class="name">' ..
      '<span class="was">Ran 1 action</span><span class="now">Running actions</span></span></span>', 1, true) ~= nil, joined)
  local done = LogView.render(state, run_result("b", true))[1]!.data
  assert(done:find('<span class="gs bad" id="g-1-sum" hx-swap-oob="outerHTML"><span class="st">✗</span><span class="name">Ran 2 actions (1 failed)</span>', 1, true) ~= nil, done)
end

--- A row of actions says how long it has run (the page counts on from data-since), then how long it took.
local function test_a_row_of_actions_shows_its_time()
  local state = View.new()
  state.now = 1795990700
  local first = LogView.render(state, run_call("a", "return 1"))[1]!.data
  assert(first:find('>Running an action (<span class="since" data-since="1795990700">&lt;1s</span>)<', 1, true) ~= nil, first)
  state.now = 1795990705
  LogView.render(state, run_call("b", "return 2"))
  LogView.render(state, run_result("a", false))
  state.now = 1795990790
  local done = LogView.render(state, run_result("b", true))[1]!.data
  assert(done:find(">Ran 2 actions (1 failed, 1m 30s)<", 1, true) ~= nil, done)
  assert(View.took(0) == "<1s" and View.took(40) == "40s" and View.took(120) == "2m" and View.took(3720) == "1h 2m")
  assert(View.actions_name(3, true, 0, 12) == "Ran 3 actions (12s)" and View.actions_name(1, false) == "Running an action")
end

--- A kept session shows the same groups; another tool or a prompt between runs splits them.
local function test_consecutive_runs_are_one_group_in_a_kept_session()
  local function call(id: string, name: string): Json.Value
    return { role = "assistant", content = { { type = "tool_use", id = id, name = name, input = { code = "return 1", command = "ls" } } } }
  end
  local function answer(id: string): Json.Value
    return { role = "user", content = { { type = "tool_result", tool_use_id = id, content = "x", is_error = false } } }
  end
  local html = LogView.past(1, "m", { { role = "user", content = "go" }, call("a", "run"), answer("a"), call("b", "run"), answer("b"),
    call("c", "bash"), answer("c"), call("d", "run"), answer("d") }, {})
  assert(html:find(">Ran 2 actions<", 1, true) ~= nil and html:find(">Ran 1 action<", 1, true) ~= nil, html)
  local _, groups = html:gsub('<details class="runs', "")
  assert(groups == 2 and html:find(" open", 1, true) == nil, html)
  assert(html:find("Running", 1, true) == nil, html)
end

--- A change with long lines (a test's source, with \n escapes in its strings) and indented ones: every line is a row
--- with its +/- mark in the gutter and its whole text after it, indent and escapes kept, its code colored; no row
--- is wrapped or cut.
local function test_a_change_with_long_indented_lines_keeps_each_line_whole()
  local state = View.new()
  LogView.render(state, RUN_CALL)
  LogView.render(state, '{"type":"tool","name":"run","input":{}}')
  local old = '  eq(rewritten("local a = false\\nlocal b = false\\nlocal s: string? = nil\\n" ..\n    "if a or b or s then print(1) end\\n"), text)\n'
  local new = '  eq(rewritten("local function f(a: boolean, b: boolean, s: string?)\\n" ..\n    "  if a or b or s then print(1) end\\nend\\n"), text)\n'
  LogView.render(state, '{"type":"result","name":"run","is_error":false,"changes":[{"path":"lang/rewrite_test.tl","edits":[{"old":' ..
      Json.encode(old)! .. ',"new":' .. Json.encode(new)! .. '}]}]}')
  local html = LogView.render(state, '{"type":"message","message":{"role":"user","content":[{"type":"tool_result",' ..
      '"tool_use_id":"r1","is_error":false,"content":[{"type":"text","text":"ok"}]}]}}')[1]!.data
  local body = html:match('<pre class="diff hl lang">(.-)</pre>')
  assert(body ~= nil, html)
  assert(body:sub(1, 19) == '<span class="rows">', body)
  local rows: mut {string} = {}
  for row in body:gmatch('<span class="row%f[ "][^"]*">(.-)\n</span>') do
    rows[#rows + 1] = row
  end
  assert(#rows == 4, body)
  local text: mut {string} = {}
  for i, row in ipairs(rows) do
    assert(row:match('^<span class="mk">[-+]</span>') ~= nil, row)
    text[i] = (row:gsub("<[^>]+>", ""):gsub("&quot;", '"'))
  end
  assert(text[1] == '-  eq(rewritten("local a = false\\nlocal b = false\\nlocal s: string? = nil\\n" ..', text[1])
  assert(text[2] == '-    "if a or b or s then print(1) end\\n"), text)', text[2])
  assert(text[4] == '+    "  if a or b or s then print(1) end\\nend\\n"), text)', text[4])
  assert(rows[1]!:find('<span class="f">rewritten</span>', 1, true) ~= nil, rows[1])
end

local function test_a_kept_sessions_edit_tool_is_a_diff()
  local html = LogView.past(1, "m", { { role = "assistant", content = { { type = "tool_use", id = "e", name = "edit",
    input = { path = "x.tl", old_string = "a\n", new_string = "b\n" } } } } }, { "" })
  -- x.tl is Teal: the diff colors its code, the marks apart.
  assert(html:find('<pre class="diff hl lang">', 1, true) ~= nil, html)
  assert(html:find('<span class="row del"><span class="mk">-</span>a\n</span>', 1, true) ~= nil and html:find('<span class="row add"><span class="mk">+</span>b\n</span>', 1, true) ~= nil, html)
  local bash = LogView.past(1, "m", { { role = "assistant", content = { { type = "tool_use", id = "s", name = "bash",
    input = { command = "ls 'a b'" } } } } }, { "" })
  assert(bash:find('<span class="c">$ </span>ls <span class="s">&#39;a b&#39;</span>', 1, true) ~= nil, bash)
end

local function test_the_totals_add_up()
  local state = View.new()
  LogView.render(state, '{"type":"request","request":{"model":"m","input_tokens":10,"output_tokens":5,"cost":0.5}}')
  local second = LogView.render(state, '{"type":"request","request":{"input_tokens":1,"output_tokens":0,"cost":0.25}}')
  local head = '<span id="meta" hx-swap-oob="true" data-effort="" data-model="m" data-name="m" title="16 tokens"><span>16 tok</span></span>'
  assert(second[1]!.data:sub(1, #head) == head, second[1]!.data)
end

local function test_the_cache_hit_rate_is_the_share_of_input_read_from_the_cache()
  local state = View.new()
  local first = LogView.render(state, '{"type":"request","request":{"model":"m","input_tokens":100,"output_tokens":5}}')[1]!.data
  assert(first:find('<span id="st-cache" hx-swap-oob="true" title="cache: share of input tokens read from the cache"><svg', 1, true) ~= nil, first)
  assert(first:find("<span>0%</span>", 1, true) ~= nil, first)
  local second = LogView.render(state, '{"type":"request","request":{"input_tokens":10,"cache_read":290,"output_tokens":5}}')
  assert(second[1]!.data:find("<span>73%</span>", 1, true) ~= nil, second[1]!.data)
  assert(Html.raw(View.meta(View.new())):find('<span id="st-cache" hx-swap-oob="true" title="cache: share of input tokens read from the cache" hidden>', 1, true) ~= nil)
end

--- The composer bar's buttons and indicators are the server's: the model by name, the effort's bars, the context
--- against the target, the budget; a kept session's buttons are its own set and say /continue.
local function test_the_composer_bar_is_drawn_by_the_server()
  local state = View.new()
  state.facts.model, state.facts.effort, state.facts.context, state.facts.target = "anthropic/claude-sonnet-4.5", "medium", 300000, 250000
  local meta = Html.raw(View.meta(state))
  assert(meta:find('<span id="live-chips" class="set" hx-swap-oob="true"><button id="model-chip" type="button" class="model-chip" data-line="/model "', 1, true) ~= nil, meta)
  assert(meta:find('data-level="medium"', 1, true) ~= nil and select(2, meta:gsub('class="on"', "")) == 2, meta)
  assert(meta:find('<span id="st-ctx" hx-swap-oob="true" title="context: 300,000 tokens; the target is 250,000 (setting CONTEXT_TARGET)" class="warn">', 1, true) ~= nil, meta)
  assert(meta:find('stroke-dasharray="100 100"', 1, true) ~= nil and meta:find("<span>120%</span>", 1, true) ~= nil, meta)
  local unset = Html.raw(View.chips("", "", false))
  assert(unset:find("hidden><span></span></button>", 1, true) ~= nil and unset:find('class="effort-chip unset"', 1, true) ~= nil, unset)
  local kept = Html.raw(View.chips("m", "", true))
  assert(kept:find('<span id="kept-chips"', 1, true) ~= nil and kept:find('id="kept-model-chip"', 1, true) ~= nil, kept)
  assert(kept:find('data-line="/continue"', 1, true) ~= nil and kept:find("/model ", 1, true) == nil, kept)
  assert(Html.raw(View.budget(85, "$3 left")):find('title="budget: $3 left" class="warn">', 1, true) ~= nil)
  assert(Html.raw(View.budget(nil, nil)):find(' hidden>', 1, true) ~= nil)
end

local function test_a_model_is_named_as_people_say_it()
  assert(View.model_name("claude-sonnet-4-5") == "Sonnet 4.5" and View.model_name("claude-opus-4-5-20251101") == "Opus 4.5")
  assert(View.model_name("claude-sonnet-4[1m]") == "Sonnet 4 1M" and View.model_name("haiku") == "Haiku")
  assert(View.model_name("openai/gpt-5") == "gpt-5" and View.model_name("m") == "m")
  assert(View.model_name("openai/gpt-6-luna") == "Luna" and View.model_name("openai/gpt-6-sol") == "Sol")
  assert(View.model_name("google/gemini-4-neon") == "Neon")
end

local function test_a_time_is_said_as_how_long_ago()
  local now = 1795910400 -- 2026-11-29 00:00:00 UTC
  assert(View.ago("2026-11-28 23:55:00", now) == "5 min ago", View.ago("2026-11-28 23:55:00", now))
  assert(View.ago("2026-11-28 18:00:00", now) == "6 h ago" and View.ago("2026-11-26 00:00:00", now) == "3 d ago")
  assert(View.ago("2026-10-01 00:00:00", now) == "2026-10-01" and View.ago("", now) == "")
end

local function test_a_turn_that_did_not_end_well_offers_to_go_on()
  local state = View.new()
  LogView.render(state, '{"type":"message","message":{"role":"user","content":"hi"}}')
  local failed = LogView.render(state, '{"type":"end","ok":false,"error":"429 rate limited: try again in 20 s"}')[1]!.data
  assert(failed:find('<details class="runs err" id="err-1">', 1, true) ~= nil and failed:find('data-wait="20">Retry<', 1, true) ~= nil, failed)
  assert(failed:find(">Rate limited by Anthropic<", 1, true) ~= nil and failed:find('<div id="resume" hx-swap-oob="true"></div>', 1, true) ~= nil, failed)
  LogView.render(state, '{"type":"message","message":{"role":"user","content":"again"}}')
  local stopped = LogView.render(state, '{"type":"end","ok":false,"error":"aborted"}')[1]!.data
  assert(stopped:find(">Continue<", 1, true) ~= nil, stopped)
  -- A turn that ends well with nothing shown says so, and takes the offer away.
  LogView.render(state, '{"type":"message","message":{"role":"user","content":"x"}}')
  local quiet = LogView.render(state, '{"type":"end","ok":true}')[1]!.data
  assert(quiet:find("no reply", 1, true) ~= nil and quiet:find('<div id="resume" hx-swap-oob="true"></div>', 1, true) ~= nil, quiet)
end

--- A provider's error is said by what went wrong, with the link that fixes it where there is one.
local function test_a_failure_is_said_by_what_went_wrong()
  local credit = LogView.failure("OpenRouter has no credit for this request (HTTP 402): add credit at https://openrouter.ai/credits " ..
      "or pick a cheaper --model. 402: This request would exceed your available credits.")
  assert(credit.head == "Out of OpenRouter credit" and credit.link == "Add credit" and credit.url:find("^https://openrouter%.ai/") ~= nil, credit.head)
  local low = LogView.failure('HTTP 400: {"type":"error","error":{"message":"Your credit balance is too low to access the Anthropic API."}}')
  assert(low.head == "Out of Anthropic credit" and low.url:find("console.anthropic.com", 1, true) ~= nil, low.head)
  assert(LogView.failure("HTTP 401: bad key", "openai/gpt-5").head == "OpenRouter refused the key")
  assert(LogView.failure("HTTP 429: slow down").head == "Rate limited by Anthropic")
  assert(LogView.failure("HTTP 529: Overloaded").head == "Anthropic is overloaded")
  assert(LogView.failure("HTTP 502: bad gateway", "x/y").head == "OpenRouter had a server error")
  assert(LogView.failure("connect: connection refused", "claude-opus-4-5").head == "Could not reach Anthropic")
  assert(LogView.failure("the stream failed: the model stopped with an error").head == "The reply stopped part way")
  assert(LogView.failure("the model is not available").head == "The turn failed")
end

--- A failed turn is one cell: a retry updates it in place (Retrying, then Recovered after retry, shut), a retry that fails
--- before it shows anything counts one more try in the same cell, and the failed turn's groups stop saying Running.
local function test_a_retry_updates_the_failed_cell_in_place()
  local state = View.new()
  LogView.render(state, '{"type":"message","message":{"role":"user","content":"go"}}')
  local call = LogView.render(state, '{"type":"message","message":{"role":"assistant","content":[{"type":"tool_use","id":"c1","name":"run","input":{"code":"print(1)"}}]}}')[1]!.data
  assert(call:find("Running an action", 1, true) ~= nil, call)
  local why = "OpenRouter has no credit for this request (HTTP 402): add credit at https://openrouter.ai/credits or pick a cheaper --model."
  local failed = LogView.render(state, '{"type":"end","ok":false,"error":"' .. why .. '"}')[1]!.data
  assert(failed:find('id="g-1-sum" hx-swap-oob="outerHTML"', 1, true) ~= nil and failed:find("Ran 1 action (1 failed)", 1, true) ~= nil, failed)
  assert(failed:find(">Out of OpenRouter credit<", 1, true) ~= nil and failed:find('class="fix" href="https://openrouter.ai/settings/credits"', 1, true) ~= nil, failed)
  -- The raw words are inside, their URL a link named by its host.
  assert(failed:find('<a href="https://openrouter.ai/credits" target="_blank" rel="noopener">openrouter.ai</a> or pick', 1, true) ~= nil, failed)
  assert(next(state.tools) == nil and #state.pending == 0)
  local retrying = LogView.render(state, '{"type":"retry"}')[1]!.data
  assert(state.facts.busy and retrying:find('id="err-1" hx-swap-oob="outerHTML"', 1, true) ~= nil and retrying:find(">Retrying<", 1, true) ~= nil, retrying)
  -- The retry fails before it shows anything: the same cell, two tries.
  local again = LogView.render(state, '{"type":"end","ok":false,"error":"HTTP 503: unavailable"}')[1]!.data
  assert(again:find('id="err-1" hx-swap-oob="outerHTML"', 1, true) ~= nil and again:find(">Anthropic had a server error<", 1, true) ~= nil, again)
  assert(again:find(">2 tries<", 1, true) ~= nil and again:find("err-2", 1, true) == nil, again)
  LogView.render(state, '{"type":"retry"}')
  local outs = LogView.render(state, '{"type":"delta","text":"Back.\\n\\n"}')
  assert(#outs == 2 and outs[1]!.event == "log" and outs[2]!.event == "delta", tostring(#outs))
  local back = outs[1]!.data
  assert(back:find('<details class="runs err" id="err-1" hx-swap-oob="outerHTML">', 1, true) ~= nil and back:find(" open", 1, true) == nil, back)
  assert(back:find(">Recovered after retry<", 1, true) ~= nil and back:find("Anthropic had a server error, 2 tries", 1, true) ~= nil, back)
  assert(back:find("Retry<", 1, true) == nil and state.err == nil, back)
  -- A new prompt after a failure takes the Retry off its cell.
  LogView.render(state, '{"type":"end","ok":false,"error":"HTTP 500: oops"}')
  local prompt = LogView.render(state, '{"type":"message","message":{"role":"user","content":"next"}}')[1]!.data
  assert(prompt:find('id="err-2" hx-swap-oob="outerHTML"', 1, true) ~= nil and prompt:find("Retry<", 1, true) == nil, prompt)
end

local function test_an_unfinished_session_offers_to_finish()
  local state = View.new()
  local out = LogView.render(state, '{"type":"session","id":3,"unfinished":true}')
  assert(state.facts.unfinished and state.facts.session == 3 and out[1]!.data:find('hx-post="/ui/resume"', 1, true) ~= nil)
  LogView.render(state, '{"type":"end","ok":true}')
  assert(not state.facts.unfinished)
  assert(#LogView.render(state, "not json") == 0 and #LogView.render(state, '{"type":"other"}') == 0)
end

local function test_the_palette_matches_every_word_and_escapes()
  local items: {View.Item} = {
    { group = "Model", label = "Model: opus", method = "post", cmd = "model", arg = "opus" },
    { group = "Session", label = "#2 <b>", words = "open", method = "get", url = "/s/2", target = "#past", push = "/s/2" },
    { group = "Model", label = "Model: x", method = "post", cmd = "model", arg = "x", disabled = true },
  }
  local all = Html.raw(ListView.palette(items, ""))
  assert(all:find('<div class="group" role="presentation">Model</div>', 1, true) ~= nil, all)
  assert(all:find("#2 &lt;b&gt;", 1, true) ~= nil and all:find('hx-push-url="/s/2"', 1, true) ~= nil, all)
  assert(all:find("hx-vals=\"{&quot;arg&quot;:&quot;opus&quot;,&quot;cmd&quot;:&quot;model&quot;}\"", 1, true) ~= nil, all)
  assert(all:find('role="option" disabled ', 1, true) ~= nil, all)
  local one = Html.raw(ListView.palette(items, "OPEN 2"))
  assert(one:find("opus", 1, true) == nil and one:find("#<b>2</b>", 1, true) ~= nil, one)
  assert(Html.raw(ListView.palette(items, "zzz")):find("nothing matches", 1, true) ~= nil)
end

local function test_the_palette_search_is_fuzzy_and_puts_the_best_first()
  local items: {View.Item} = {
    { group = "Model", label = "Model: opus", method = "post", cmd = "model", arg = "opus" },
    { group = "Session", label = "#2 Fix the flaky retry test", method = "get", url = "/s/2" },
    { group = "Settings", label = "Settings", method = "get", url = "/ui/settings" },
    { group = "New", label = "New child: stg", method = "post", cmd = "child", arg = "stg" },
  }
  -- "flky" is not in any label, but its letters come in order in "flaky"; matched letters are bold.
  local fuzzy = Html.raw(ListView.palette(items, "flky"))
  assert(fuzzy:find("#2 Fix the <b>fl</b>a<b>ky</b> retry test", 1, true) ~= nil, fuzzy)
  -- "stg" fits Settings loosely; the New group stays last though its row has the words exactly.
  local stg = Html.raw(ListView.palette(items, "stg"))
  assert(stg:find("Settings", 1, true)! < stg:find("New child", 1, true)!, stg)
  -- The letters must come close together: "mt" is not spread across "Model: opus ... test".
  assert(Html.raw(ListView.palette(items, "zq")):find("nothing matches", 1, true) ~= nil)
  -- A word's start beats its middle: "se" puts Settings (and Session) before the rest.
  local se = Html.raw(ListView.palette(items, "set"))
  assert(se:find('<div class="group" role="presentation">Settings</div>', 1, true) == se:find('<div class="group"', 1, true), se)
end

local function test_a_first_word_naming_a_group_scopes_the_palette()
  local items: {View.Item} = {
    { group = "Model", label = "Model: opus", words = "session", method = "post", cmd = "model", arg = "opus" },
    { group = "Session", label = "#2 fix", method = "get", url = "/s/2" },
    { group = "Settings", label = "Settings", method = "get", url = "/ui/settings" },
  }
  assert(ListView.scope(items, "session").group == "", "a word still being typed does not scope")
  local split = ListView.scope(items, "sessions fix")
  assert(split.group == "Session" and split.words == "fix")
  assert(ListView.scope(items, "se x").group == "", "se is the start of two groups")
  assert(ListView.scope(items, "set: ").group == "Settings")
  local scoped = Html.raw(ListView.palette(items, "session "))
  assert(scoped:find('<div class="scope" data-scope="Session">Session', 1, true) ~= nil, scoped)
  assert(scoped:find("#2 fix", 1, true) ~= nil and scoped:find("opus", 1, true) == nil, scoped)
end

--- A child's report to the root is a shut row like a group of actions: who, its task and how it ended, never its
--- words; open, its words are markdown. Any other message is text.
local function test_a_childs_report_is_a_card_that_folds()
  local card = Html.raw(View.user("[child #9 · count] finished its turn. Its last words:\n\n## Sum\n\nThere are **3** <b>."))
  assert(card:find('<details class="runs msg report"><summary><span class="gs ok"><span class="st">✓</span><span class="name">Report from #9</span>' ..
      '<span class="task">count</span><span class="state">done</span></span></summary>', 1, true) == 1, card)
  assert(card:find("open", 1, true) == nil, card)
  assert(card:find("<strong>3</strong>", 1, true) ~= nil and card:find("<b>", 1, true) == nil, card)
  local bad = Html.raw(View.user("[child #9] ended its turn early: HTTP 500. It said nothing."))
  assert(bad:find('class="runs msg report bad"', 1, true) ~= nil and bad:find('md"', 1, true) == nil, bad)
  assert(bad:find('<span class="name">Report from #9</span><span class="state">stopped: HTTP 500.</span></span></summary>', 1, true) ~= nil, bad)
  local odd = Html.raw(View.user("[child #9] did not start: no key"))
  assert(odd:find('<span class="state">did not start: no key</span>', 1, true) ~= nil, odd)
  assert(Html.raw(View.user("[child me] <i>")) == '<div class="msg user">[child me] &lt;i&gt;</div>', Html.raw(View.user("[child me] <i>")))
end

--- A message from another session of the tree is not the person's: a shut row names who sent it; open, its words are markdown.
local function test_a_message_from_another_session_names_it()
  local peer = Html.raw(View.user("[from #9] half **done** <b>"))
  assert(peer:find('<details class="runs msg peer"><summary><span class="gs peer"><span class="st">←</span><span class="name">Message from #9</span></span></summary>', 1, true) == 1, peer)
  assert(peer:find("<strong>done</strong>", 1, true) ~= nil and peer:find("<b>", 1, true) == nil, peer)
  assert(Html.raw(View.user("[from me] x")):find('class="msg user"', 1, true) ~= nil)
end

local function test_a_theme_is_one_the_page_has_and_the_palette_offers_them()
  assert(ListView.theme("github-light-colorblind") == "github-light-colorblind")
  assert(ListView.theme('x" onload="') == "github-dark-colorblind" and ListView.theme(nil) == "github-dark-colorblind")
  local rows = Html.raw(ListView.palette(ListView.theme_items("system"), "theme light"))
  assert(rows:find("<b>Light</b> Colorblind", 1, true) ~= nil and rows:find("&quot;arg&quot;:&quot;github-light-colorblind&quot;", 1, true) ~= nil, rows)
  local all = Html.raw(ListView.palette(ListView.theme_items("system"), ""))
  assert(all:find('Same as the system</span> <small>current</small>', 1, true) ~= nil, all)
end

local ROW <const>: View.Row = { id = 7, title = "fix <it>", kind = "", state = "", started = "2026-11-28 18:00:00", model = "m",
  messages = 1, cost = 0.25, context = 1, first = "fix <it> now", parent = 3, can_continue = true, can_archive = true, here = false }

local function test_the_session_list_is_escaped_and_says_its_facts()
  local list = Html.raw(ListView.sessions({ ROW }, "web"))
  assert(list:find("<b>#7</b> fix &lt;it&gt;", 1, true) ~= nil, list)
  assert(list:find("saved · 2026-11-28 · 1 ctx · $0.25 · m", 1, true) ~= nil and list:find(">Idle<", 1, true) ~= nil, list)
  assert(list:find('<span class="where">web</span>', 1, true) ~= nil and list:find('href="/s/7"', 1, true) ~= nil, list)
  local today = Html.raw(ListView.sessions({ ROW }, "web", 1795910400 - 3600))
  assert(today:find("5 h ago", 1, true) ~= nil, today)
  assert(Html.raw(ListView.sessions({}, "web")):find("no sessions yet", 1, true) ~= nil)
end

local function test_the_session_list_shows_a_row_by_its_number_alone()
  local r: View.Row = { id = 9, title = "t", kind = "", state = "", started = "", model = "", messages = 0, cost = 0, context = 0,
    first = "", can_continue = false, can_archive = false, here = false, ref = "web/2", number = 2 }
  local list = Html.raw(ListView.grouped({ r }))
  assert(list:find("<b>2</b> t", 1, true) ~= nil and list:find("web/2", 1, true) == nil, list)
end

local function test_the_project_list_groups_projects_as_the_sessions_are()
  local now = 1795910400
  local list = Html.raw(ListView.projects({
    { id = 1, key = "home", name = "home", sessions = 3, here = false, working = 0, last = now - 120 },
    { id = 2, key = "web", name = "web <ui>", sessions = 2, here = false, working = 1, last = now - 60 },
    { id = 3, key = "old", name = "old", sessions = 0, here = false, archived = true },
  }, now))
  assert(list:find('<span class="where">Projects</span> <span class="dim">2 projects</span>', 1, true) ~= nil, list)
  local working, idle, archived = list:find(">Working<", 1, true), list:find(">Idle<", 1, true), list:find('data-group="archived">', 1, true)
  assert(working ~= nil and idle ~= nil and archived ~= nil and working < idle and idle < archived, list)
  assert(list:find('href="/p/2" data-project="2"><span class="stitle"><b>web &lt;ui&gt;</b></span>', 1, true) ~= nil, list)
  assert(list:find("2 sessions · 1 working · 1 min ago", 1, true) ~= nil or list:find("2 sessions · 1 working", 1, true) ~= nil, list)
  assert(list:find('hx-get="/ui/projects"', 1, true) ~= nil, list)
  assert(Html.raw(ListView.projects({})):find("no projects yet", 1, true) ~= nil)
end

local function test_the_session_header_splits_the_project_from_the_number()
  local head = Html.raw(View.session_head(9, "web/2", "fix it", "web <ui>", 2))
  assert(head:find('<a class="proj" href="/p/2" title="project web &lt;ui&gt;">web &lt;ui&gt;</a><span class="sep">/</span>', 1, true) ~= nil, head)
  assert(head:find('<span class="sid ref" data-id="9">2</span> <span class="sname">fix it</span>', 1, true) ~= nil, head)
  local bare = Html.raw(View.session_head(9, nil, "", ""))
  assert(bare:find('<span class="sid">9</span></span>', 1, true) ~= nil and bare:find("proj", 1, true) == nil, bare)
end

local function test_the_session_list_puts_the_meta_on_top_then_working_idle_and_archived()
  local function row(id: integer, kind: string, state: string, last: integer, meta?: boolean): View.Row
    return { id = id, title = "s" .. tostring(id), kind = kind, state = state, started = "", model = "", messages = 0, cost = 0,
      context = 16934, first = "", can_continue = false, can_archive = false, here = false, ref = "web/" .. tostring(id),
      last = last, meta = meta }
  end
  local now = 1795910400
  local rows = { row(5, "archived", "", now - 50), row(2, "asleep", "", now - 300), row(4, "live", "working", now - 10),
    row(1, "live", "idle", now - 5, true), row(3, "live", "idle", now - 100), row(6, "archived", "", now - 20) }
  local html = Html.raw(ListView.grouped(rows, now))
  local function at(text: string): integer return (assert(html:find(text, 1, true), text)) end
  -- The meta first, whatever its state; then the groups in order, each newest first.
  assert(at("<b>1</b>") < at(">Working<") and at(">Working<") < at("<b>4</b>"), html)
  assert(at("<b>4</b>") < at(">Idle<") and at(">Idle<") < at("<b>3</b>") and at("<b>3</b>") < at("<b>2</b>"), html)
  assert(at("<b>2</b>") < at(">Archived<") and at("<b>6</b>") < at("<b>5</b>"), html)
  -- Counts, the archived group shut, and humanized facts.
  assert(html:find('<span class="gname">Idle</span> <span class="gcount">2</span>', 1, true) ~= nil, html)
  assert(html:find('<details class="sfold" data-group="idle" open><summary', 1, true) ~= nil, html)
  assert(html:find('<details class="sfold" data-group="archived"><summary', 1, true) ~= nil, html)
  -- Each head posts what a tap makes it; the reader's folds (the cookie) draw the groups.
  assert(html:find("&quot;group&quot;:&quot;Idle&quot;", 1, true) ~= nil and html:find('hx-post="/ui/fold"', 1, true) ~= nil, html)
  local folded = Html.raw(ListView.grouped(rows, now, nil, ListView.folds("idle:0,archived:1,x:1")))
  assert(folded:find('data-group="idle"><summary', 1, true) ~= nil and folded:find('data-group="archived" open>', 1, true) ~= nil, folded)
  assert(ListView.folds_cookie(ListView.folds("archived:1,idle:0,x:1")) == "idle:0.archived:1")
  -- A row goes in place: htmx swaps in the session's #view and pushes its address.
  assert(html:find('hx-target="#view" hx-select="#view" hx-swap="outerHTML" hx-push-url="true"', 1, true) ~= nil, html)
  assert(html:find("<b>1</b> meta</span><span class=\"smeta\">idle · just now · 17k ctx", 1, true) ~= nil and html:find("working · 10", 1, false) == nil, html)
  -- The pinned rows are the top of the list, the meta session first, with no group's head; there is no Meta group.
  local three: View.Row = { id = 3, title = "s3", kind = "live", state = "idle", started = "", model = "", messages = 0, cost = 0,
    context = 0, first = "", can_continue = false, can_archive = false, here = false, ref = "web/3", last = now - 100, pinned = true }
  local pinned_rows = { row(1, "live", "idle", now - 5, true), three, row(2, "asleep", "", now - 300) }
  local pinned = Html.raw(ListView.grouped(pinned_rows, now))
  local top = assert(pinned:match('<div class="spinned">(.-)</div>'), pinned)
  assert(top:find("<b>1</b> meta", 1, true) ~= nil and top:find("<b>3</b> s3", 1, true) ~= nil and top:find("<b>2</b>", 1, true) == nil, top)
  assert(top:find("<b>1</b>", 1, true)! < top:find("<b>3</b>", 1, true)! and pinned:find(">Meta<", 1, true) == nil, pinned)
  assert(html:find("asleep · 5 min ago · 17k ctx", 1, true) ~= nil, html)
  -- The project's view asks for itself again, and keeps the archived group as the reader left it.
  local view = Html.raw(ListView.sessions(rows, "web", now))
  assert(view:find('hx-get="/ui/sessions" hx-trigger="every 5s"', 1, true) ~= nil, view)
  assert(view:find("4 sessions", 1, true) ~= nil, view)
end

local function test_a_sessions_detail_offers_what_may_be_done_with_it()
  local kept = Html.raw(ListView.info(ROW))
  assert(kept:find("<dt>under</dt><dd>#3</dd>", 1, true) ~= nil and kept:find("<dt>context</dt><dd title=\"1 token\">1 token</dd>", 1, true) ~= nil, kept)
  assert(kept:find("Read it", 1, true) ~= nil and kept:find("Continue", 1, true) ~= nil and kept:find(">Archive<", 1, true) ~= nil, kept)
  assert(kept:find("fix &lt;it&gt; now", 1, true) ~= nil and kept:find("<it>", 1, true) == nil, kept)
  local live: View.Row = { id = 7, title = "x", kind = "live", state = "idle", started = "", model = "", messages = 0, cost = 0,
    context = 0, first = "", can_continue = false, can_archive = false, here = true }
  local shown = Html.raw(ListView.info(live))
  assert(shown:find("Back to it", 1, true) ~= nil and shown:find("Continue", 1, true) == nil, shown)
  assert(shown:find("live · idle", 1, true) ~= nil and shown:find("<dt>cost</dt>", 1, true) == nil, shown)
end

local function test_connections_say_what_is_connected_and_never_a_value()
  local html = Html.raw(ListView.connections({ { name = "GitHub", state = "signed in as <w>", connected = true },
    { name = "Anthropic", state = "not connected", connected = false, action = View.out_link("https://console.anthropic.com/settings/keys", "Get a key") } },
    "saved <x>"))
  assert(html:find('<p class="on"><strong>GitHub</strong>: signed in as &lt;w&gt;', 1, true) ~= nil, html)
  assert(html:find('<p class="off"><strong>Anthropic</strong>: not connected. <a href="https://console.anthropic.com/settings/keys" target="_blank"', 1, true) ~= nil, html)
  assert(html:find("saved &lt;x&gt;", 1, true) ~= nil, html)
end

local function test_the_header_shows_big_counts_short_and_exact_on_hover()
  local state = View.new()
  state.facts.tokens, state.facts.cost = 16934, 0.5
  local meta = Html.raw(View.meta(state))
  assert(meta:find('title="16,934 tokens"><span>17 ktok</span><', 1, true) ~= nil, meta)
end

local function test_the_header_and_the_buttons_follow_the_state()
  local state = View.new()
  assert(Html.raw(View.meta(state)):find('data-name=""', 1, true) ~= nil, Html.raw(View.meta(state)))
  state.facts.model, state.facts.tokens, state.facts.cost = "m<", 1, 0.5
  assert(Html.raw(View.meta(state)):find('data-model="m&lt;"', 1, true) ~= nil and Html.raw(View.meta(state)):find("<span>1 tok</span></span>", 1, true) ~= nil, Html.raw(View.meta(state)))
  local idle = Html.raw(View.actions(state, true))
  assert(idle:find('aria-label="Send"', 1, true) ~= nil and idle:find('id="stop"', 1, true) == nil, idle)
  state.facts.busy = true
  local busy = Html.raw(View.actions(state, true))
  assert(busy:find('id="stop"', 1, true) ~= nil and busy:find('class="busy"', 1, true) ~= nil, busy)
  -- An ended session sends nothing: no stop, and the send button is disabled.
  local ended = Html.raw(View.actions(state, false))
  assert(ended:find('id="stop"', 1, true) == nil and ended:find(" disabled>", 1, true) ~= nil, ended)
end

local function test_a_fresh_page_is_cleared_first()
  local html = Html.raw(LogView.clear())
  for _, part in ipairs({ '<div id="log" hx-swap-oob="innerHTML"></div>', '<div id="live" hx-swap-oob="innerHTML"></div>',
      '<span id="meta" hx-swap-oob="true"></span>', '<span id="session" hx-swap-oob="true"></span>' }) do
    assert(html:find(part, 1, true) ~= nil, part)
  end
  assert(Html.raw(View.notice("no <way>")) == '<div class="note bad" role="alert">no &lt;way&gt;</div>')
end

--- Each message from the person (or another session) counts: a prompt's box carries its count in the run, which
--- a fork counts back from; in a kept session's view, its place in the session.
local function test_a_prompt_names_its_turn_for_a_fork()
  local state = View.new()
  local one = LogView.render(state, '{"type":"message","message":{"role":"user","content":"go"}}')
  assert(one[1]!.data:find('<div class="msg user" data-turn="1">go</div>', 1, true) ~= nil, one[1]!.data)
  local _ = LogView.render(state, '{"type":"message","message":{"role":"user","content":"[from #3] hi"}}')
  local three = LogView.render(state, '{"type":"message","message":{"role":"user","content":"again"}}')
  assert(state.facts.prompts == 3 and three[1]!.data:find('data-turn="3">again', 1, true) ~= nil, three[1]!.data)
  local past = LogView.past(4, "m", { { role = "user", content = "a" }, { role = "assistant", content = "b" },
    { role = "user", content = "c" } }, {})
  assert(past:find('<div class="msg user" data-session="4" data-seq="3">c</div>', 1, true) ~= nil, past)
  assert(past:find("data-kept", 1, true) == nil and past:find(">Continue<", 1, true) == nil, past)
  local kept = LogView.past(4, "claude-haiku-4-5", {}, {}, true, "high")
  assert(kept:find('data-model="claude-haiku-4-5"', 1, true) ~= nil and kept:find('data-effort="high"', 1, true) ~= nil, kept)
  assert(kept:find('id="pastbar" data-kept="4"', 1, true) ~= nil and kept:find(">Continue<", 1, true) == nil, kept)
  -- Its unique id as data: times.js names the session by it, not by the number its bar shows.
  assert(kept:find('data-id="4"', 1, true) ~= nil, kept)
end

--- The page's start of the tutorial ("[begin]") leaves the log empty.
local function test_the_tutorials_start_shows_nothing()
  assert(Html.raw(View.user("[begin]")) == "" and Html.raw(View.user("[begin] now")) ~= "")
end

--- A proposal's card names what it changes and why, and tells the page's line what to ask; the answer replaces it in place.
local function test_a_proposal_shows_a_card_and_its_answer_replaces_it()
  local state = View.new()
  local out = LogView.render(state, '{"type":"propose","id":4,"kind":"change","target":7,"task":"","reason":"it <must> fetch",' ..
      '"lines":["network: off → on"],"wider":["network: off → on"]}')
  local html = out[1]!.data
  assert(html:find('id="proposal-4"', 1, true) ~= nil and html:find("change the config of #7", 1, true) ~= nil, html)
  assert(html:find("network: off → on", 1, true) ~= nil and html:find("wider than now", 1, true) ~= nil, html)
  assert(html:find("it &lt;must&gt; fetch", 1, true) ~= nil, html)
  assert(html:find('data-why="it &lt;must&gt; fetch"', 1, true) ~= nil, html)
  -- The card has no buttons: the line's OK? bar, after it, answers it.
  local card = html:sub(1, (html:find('<div id="ask"', 1, true) or 0) - 1)
  assert(html:find('data-proposal="4" data-what="change the config of #7"', 1, true) ~= nil and card:find("<button", 1, true) == nil, html)
  assert(#state.cells == 1 and state.cells[1]!.key == "proposal-4", "the card is a cell of the log")
  local done = LogView.render(state, '{"type":"proposal","id":4,"status":"approved","note":"network: off → on"}')[1]!.data
  assert(done:find('id="proposal-4"', 1, true) ~= nil and done:find('hx-swap-oob="true"', 1, true) ~= nil, done)
  assert(done:find("approved", 1, true) ~= nil and done:find("<button", 1, true) == nil, done)
  local new = LogView.render(state, '{"type":"propose","id":5,"kind":"new","target":0,"task":"fix it","reason":"","lines":[],"wider":[]}')[1]!.data
  assert(new:find("start a session", 1, true) ~= nil and new:find("fix it", 1, true) ~= nil and new:find("wider than", 1, true) == nil, new)
  local project = LogView.render(state, '{"type":"propose","id":6,"kind":"project","target":0,"task":"docs","reason":"","lines":[],"wider":[]}')[1]!.data
  assert(project:find('data-what="make a project: docs"', 1, true) ~= nil, project)
end

local function test_a_prompt_shows_the_calls_ran_before_it_as_quiet_lines()
  local html = Html.raw(View.user("[you ran /model haiku]\n[you ran /go 7]\nhello"))
  assert(html:find('<p class="call ran">/model haiku</p>', 1, true) ~= nil and html:find("you ran", 1, true) == nil, html)
  assert(html:find('<details class="runs calls by-user">', 1, true) == 1 and html:find(">Ran 2 actions<", 1, true) ~= nil and html:find(" · ", 1, true) == nil, html)
  assert(html:find("/go 7", 1, true) ~= nil and html:find('<div class="msg user">hello</div>', 1, true) ~= nil, html)
end

--- Functions you run in a row: the newest shows open; the ones before fold into one shut "Ran N actions" row.
local function test_function_rows_in_a_row_fold_into_one_group()
  local state = View.new()
  local one = Html.raw(LogView.fn_add(state, "connect", Html.trust("<p>a</p>")))
  assert(one:find('<details class="msg fn runs by-user" id="fn-1" open>', 1, true) == 1, one)
  local two = Html.raw(LogView.fn_add(state, "sessions", Html.trust("<p>b</p>")))
  assert(two:find('<details class="runs fns by-user" id="fg-2" hx-swap-oob="outerHTML:#fn-1">', 1, true) == 1, two)
  assert(two:find(">Ran 1 action<", 1, true) ~= nil and two:find('<details class="msg fn runs by-user"><summary>', 1, true) ~= nil, two)
  assert(two:find('id="fn-2" open', 1, true) ~= nil, two)
  local three = Html.raw(LogView.fn_add(state, "usage", Html.trust("<p>c</p>")))
  assert(three:find('hx-swap-oob="delete:#fn-2"', 1, true) ~= nil and three:find('hx-swap-oob="beforeend:#fg-2-body"', 1, true) ~= nil, three)
  assert(three:find('id="fg-2-sum" hx-swap-oob="outerHTML"', 1, true) ~= nil and three:find(">Ran 2 actions<", 1, true) ~= nil, three)
  -- A row of the session ends the run: the next function starts alone.
  LogView.render(state, '{"type":"message","message":{"role":"assistant","content":[{"type":"text","text":"hm"}]}}')
  local four = Html.raw(LogView.fn_add(state, "connect", Html.trust("<p>d</p>")))
  assert(four:find("hx-swap-oob", 1, true) == nil and four:find('id="fn-4" open', 1, true) ~= nil, four)
end

--- A call the log shows as a function row is not shown again above the prompt that names it.
local function test_a_prompt_leaves_out_the_calls_shown_as_rows()
  local html = Html.raw(View.user("[you ran /connect]\n[you ran /model haiku]\nhello", nil, { ["/connect"] = true }))
  assert(html:find(">Ran 1 action<", 1, true) ~= nil and html:find('<p class="call ran">/model haiku</p>', 1, true) ~= nil, html)
  assert(html:find("/connect", 1, true) == nil, html)
  local alone = Html.raw(View.user("[you ran /connect]\nhello", nil, { ["/connect"] = true }))
  assert(alone == '<div class="msg user">hello</div>', alone)
end

local function test_a_turn_with_calls_before_it_marks_the_prompt()
  local html = Html.raw(View.user("[you ran /go 7]\nhello", nil, nil, { seq = 3 }))
  assert(html:find('<div class="msg user" data-seq="3">hello</div>', 1, true) ~= nil, html)
end

local function test_github_sign_in_shows_each_state()
  local out = Html.raw(ListView.github({ state = "out" }))
  assert(out:find('hx-post="/ui/github/start"', 1, true) ~= nil, out)
  local waiting = Html.raw(ListView.github({ state = "waiting", code = "WDJB-MJHT", uri = "https://github.com/login/device", interval = 7 }))
  assert(waiting:find("WDJB-MJHT", 1, true) ~= nil and waiting:find('hx-trigger="every 7s"', 1, true) ~= nil, waiting)
  assert(waiting:find(">github.com/login/device</a>", 1, true) ~= nil, waiting)
  assert(waiting:find('<button type="button" class="copy" data-copy="WDJB-MJHT">Copy code</button>', 1, true) ~= nil, waiting)
  local installed = Html.raw(ListView.github({ state = "in", login = "whilp", install = "https://github.com/apps/x/installations/new" }))
  assert(installed:find("https://github.com/apps/x/installations/new", 1, true) ~= nil, installed)
  local signed = Html.raw(ListView.github({ state = "in", login = "<whilp>" }))
  assert(signed:find("&lt;whilp&gt;", 1, true) ~= nil and signed:find("/ui/github/logout", 1, true) ~= nil, signed)
  assert(Html.raw(ListView.github({ state = "none" })):find("GITHUB_CLIENT_ID", 1, true) ~= nil)
  assert(Html.raw(ListView.github({ state = "out" }, "the code expired")):find("the code expired", 1, true) ~= nil)
  assert(out:find('hx-target="closest .github"', 1, true) ~= nil, out)
end

local function test_github_says_whether_the_app_reaches_the_repository()
  local yes = Html.raw(ListView.github({ state = "in", login = "w", repo = "whilp/agent", reach = "yes" }))
  assert(yes:find("reaches <code>whilp/agent</code>", 1, true) ~= nil and yes:find("/ui/github/check", 1, true) == nil, yes)
  local none = Html.raw(ListView.github({ state = "in", login = "w", repo = "whilp/agent", reach = "none", fix = "https://github.com/apps/x/installations/new/permissions?target_id=42" }))
  assert(none:find("Install it", 1, true) ~= nil and none:find("target_id=42", 1, true) ~= nil and none:find("/ui/github/check", 1, true) ~= nil, none)
  local account = Html.raw(ListView.github({ state = "in", login = "w", repo = "whilp/agent", reach = "account", fix = "https://github.com/settings/installations/9" }))
  assert(account:find("Add the repository", 1, true) ~= nil, account)
  local unknown = Html.raw(ListView.github({ state = "in", login = "w", repo = "whilp/agent", reach = "unknown", why = "status 401" }))
  assert(unknown:find("status 401", 1, true) ~= nil, unknown)
end

local function test_github_signed_out_says_why_the_last_sign_in_ended()
  local out = Html.raw(ListView.github({ state = "out", why = "the code expired: run /connect github again" }))
  assert(out:find("the code expired", 1, true) ~= nil and out:find("/ui/github/start", 1, true) ~= nil, out)
  -- Signed in, `why` is the repository check's, shown there and not as a note.
  local signed = Html.raw(ListView.github({ state = "in", login = "w", why = "x" }))
  assert(signed:find('class="note"', 1, true) == nil, signed)
end

--- A prompt and a reply carry the time their line came, for the page to write; a line with no time has none.
local function test_a_live_prompt_and_reply_are_stamped_with_their_time()
  local state = View.new()
  state.now = 1795990740
  local said = LogView.render(state, '{"type":"message","message":{"role":"user","content":"go"}}')[1]!.data
  assert(said:find('<div class="msg user" data-turn="1"><time class="ts" datetime="2026-11-29T22:19:00Z"></time>go', 1, true) ~= nil, said)
  state.now = 1795990800
  local reply = LogView.render(state, '{"type":"message","message":{"role":"assistant","content":[{"type":"text","text":"done"}]}}')[1]!.data
  assert(reply:find('<div class="msg assistant md"><time class="ts" datetime="2026-11-29T22:20:00Z"></time>', 1, true) ~= nil, reply)
  local none = View.new()
  local plain = LogView.render(none, '{"type":"message","message":{"role":"user","content":"go"}}')[1]!.data
  assert(plain:find("<time", 1, true) == nil, plain)
end

--- A kept session's messages carry the times they were kept; a child's report is stamped in its summary.
local function test_history_stamps_each_message_with_its_kept_time()
  local messages: {Json.Value} = {
    { role = "user", content = "hi" },
    { role = "assistant", content = { { type = "text", text = "hello" } } },
    { role = "user", content = "next" },
  }
  local html = Html.raw(LogView.history(3, messages, {}, { 1795990740, 1795990800, 0 }))
  assert(html:find('data-seq="1"><time class="ts" datetime="2026-11-29T22:19:00Z"></time>hi', 1, true) ~= nil, html)
  assert(html:find('<div class="msg assistant md"><time class="ts" datetime="2026-11-29T22:20:00Z"></time>', 1, true) ~= nil, html)
  assert(select(2, html:gsub("<time ", "")) == 2, "a message with no time has no stamp")
  local report = Html.raw(View.user("[child #9 · lint] finished its turn. Its last words:\n\nall good", nil, nil, { at = 1795990740 }))
  assert(report:find("<summary><time ", 1, true) ~= nil, report)
end

--- A session's day is the reader's: in their zone, not UTC's.
local function test_a_sessions_day_is_in_the_readers_zone()
  local la = assert(Time.zone("America/Los_Angeles"))
  local now = 1795990740 + 30 * 86400
  assert(View.ago("2026-11-30 03:00:00", now) == "2026-11-30")
  assert(View.ago("2026-11-30 03:00:00", now, la) == "2026-11-29", View.ago("2026-11-30 03:00:00", now, la))
end

--- The cells of a log, drawn whole, one after another.
local function drawn(cells: {View.Cell}, lazy?: string): string
  local out: mut {string} = {}
  for _, cell in ipairs(cells) do
    out[#out + 1] = Html.raw(LogView.draw(cell, lazy))
  end
  return table.concat(out)
end

--- A box or a group the reader opened or shut stays so; a New line goes above the first message after a read.
local function test_opened_boxes_and_the_new_line()
  View.opened = { ["t-a:code"] = false, ["g:t-a"] = true }
  local messages: {Json.Value} = {
    { role = "user", content = "go" },
    { role = "assistant", content = { { type = "tool_use", id = "a", name = "run", input = { code = "1" } } } },
    { role = "user", content = { { type = "tool_result", tool_use_id = "a", content = "1" } } },
    { role = "assistant", content = { { type = "text", text = "done" } } },
  }
  local html = Html.raw(LogView.history(5, messages, {}, { 100, 101, 102, 200 }))
  assert(html:find('<details class="runs" id="g%-%d+" data%-key="g:t%-a" open>') ~= nil, html)
  assert(html:find('<details class="code" data-key="t-a:code">', 1, true) ~= nil, html)
  View.opened = {}
  local parts = drawn(LogView.history_cells(5, messages, {}, { 100, 101, 102, 200 }, 150))
  local unread = parts:find('<div id="unread" class="unread" data-after="200">New</div>', 1, true)
  assert(unread ~= nil and unread < (parts:find('<div class="msg assistant md">', 1, true) or 0) and unread > (parts:find('id="t-a"', 1, true) or 0), parts)
  assert(drawn(LogView.history_cells(5, messages, {}, { 100, 101, 102, 200 }, 300)):find("unread", 1, true) == nil)
end

--- A proposal puts its OK? bar in the line, out of band, the newest one waiting; an answer takes it away.
local function test_the_ok_bar_is_the_newest_proposal_waiting()
  local state = View.new()
  local first = LogView.render(state, '{"type":"propose","id":3,"kind":"session","task":"say hi","reason":"to try it"}')[1]!.data
  assert(first:find('<div id="ask" hx-swap-oob="true" data-proposal="3"><span class="okq">OK?</span><span class="asktext"><span class="what">start a session: say hi</span><span class="why">to try it</span></span>', 1, true) ~= nil, first)
  assert(first:find([[hx-vals="{&quot;arg&quot;:&quot;3&quot;,&quot;cmd&quot;:&quot;approve&quot;}">Run</button>]], 1, true) ~= nil, first)
  local second = LogView.render(state, '{"type":"propose","id":4,"kind":"restart"}')[1]!.data
  assert(second:find('data-proposal="4"', 1, true) ~= nil, second)
  -- A restart onto a tool says so, and leaves the tool's long path to the card.
  local onto = LogView.render(state, '{"type":"propose","id":5,"kind":"restart","task":"/b/x/bin/cosmic","reason":"v3"}')[1]!.data
  assert(onto:find('<span class="what">restart the server on a new tool</span><span class="why">v3</span>', 1, true) ~= nil, onto)
  assert(onto:find('<div class="task">/b/x/bin/cosmic</div>', 1, true) ~= nil, onto)
  local _ = LogView.render(state, '{"type":"proposal","id":5,"status":"approved"}')
  local answered = LogView.render(state, '{"type":"proposal","id":4,"status":"approved"}')[1]!.data
  assert(answered:find('data-proposal="3"', 1, true) ~= nil, answered)
  local none = LogView.render(state, '{"type":"proposal","id":3,"status":"denied"}')[1]!.data
  assert(none:find('<div id="ask" hx-swap-oob="true" hidden></div>', 1, true) ~= nil, none)
end

--- The log a live view keeps is cells: a group of runs whose result fills its box, as the events drew it.
local function test_the_live_log_keeps_a_group_whose_result_fills_its_box()
  local state = View.new()
  local _ = LogView.render(state, '{"type":"message","message":{"role":"user","content":"go"}}')
  local _ = LogView.render(state, '{"type":"message","message":{"role":"assistant","content":[{"type":"tool_use","id":"t1","name":"run","input":{"code":"print(1)"}}]}}')
  assert(#state.cells == 2 and state.cells[2]!.kind == "group", tostring(#state.cells))
  local running = drawn(state.cells)
  assert(running:find('class="tool running" id="t-t1"', 1, true) ~= nil, running)
  local _ = LogView.render(state, '{"type":"message","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"t1","content":"1"}]}}')
  local html = drawn(state.cells)
  assert(html:find('<div class="msg user" data-turn="1">go</div>', 1, true) ~= nil, html)
  assert(html:find('class="tool ok" id="t-t1"', 1, true) ~= nil and html:find("hx-swap-oob", 1, true) == nil, html)
  assert(html:find('<span class="gs ok" id="g-1-sum">', 1, true) ~= nil, html)
end

--- A long fold shut is drawn without its body where the page fetches it, and its body is found by its key.
local function test_a_long_fold_is_left_out_and_found_by_its_key()
  local state = View.new()
  local long = ("x"):rep(900)
  local _ = LogView.render(state, '{"type":"message","message":{"role":"assistant","content":[{"type":"tool_use","id":"t2","name":"run","input":{"code":"print(1)"}}]}}')
  local _ = LogView.render(state, '{"type":"message","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"t2","content":"' .. long .. '"}]}}')
  local whole = drawn(state.cells)
  assert(whole:find(long, 1, true) ~= nil, whole)
  local lazy = drawn(state.cells, "&kept=12")
  assert(lazy:find(long, 1, true) == nil, lazy)
  assert(lazy:find('<details class="output" data-key="t-t2:output" hx-get="/ui/fold?key=t-t2:output&amp;kept=12" hx-trigger="toggle once"', 1, true) ~= nil, lazy)
  local body = LogView.fold_body(state.cells, "t-t2:output")
  assert(body ~= nil and Html.raw(body):find(long, 1, true) ~= nil)
  assert(LogView.fold_body(state.cells, "t-none:output") == nil)
end

--- Function rows in a row fold into one cell, the newest open after it.
local function test_function_rows_fold_into_one_cell()
  local state = View.new()
  for _, name in ipairs({ "a", "b", "c" }) do
    local _ = LogView.fn_add(state, name, Html.escape(name))
  end
  assert(#state.cells == 2 and state.cells[1]!.kind == "fns" and state.cells[2]!.key == "fn-3", tostring(#state.cells))
  local html = drawn(state.cells)
  assert(html:find('<details class="runs fns by-user" id="fg-2">', 1, true) ~= nil and html:find("Ran 2 actions", 1, true) ~= nil, html)
  assert(html:find('id="fn-3" open', 1, true) ~= nil, html)
end

--- A failed turn is a cell; the prompt after it takes its Retry away, and a proposal's answer replaces its card.
local function test_a_failure_and_a_proposal_change_their_cells()
  local state = View.new()
  local _ = LogView.render(state, '{"type":"end","ok":false,"error":"HTTP 429 rate limit"}')
  assert(#state.cells == 1 and state.cells[1]!.kind == "fail")
  assert(drawn(state.cells):find(">Retry</button>", 1, true) ~= nil, drawn(state.cells))
  local _ = LogView.render(state, '{"type":"message","message":{"role":"user","content":"again"}}')
  assert(drawn(state.cells):find(">Retry</button>", 1, true) == nil, drawn(state.cells))
  local _ = LogView.render(state, '{"type":"propose","id":6,"kind":"restart"}')
  local _ = LogView.render(state, '{"type":"proposal","id":6,"status":"denied"}')
  local html = drawn(state.cells)
  assert(html:find('<div id="proposal-6" class="msg proposal done bad">', 1, true) ~= nil, html)
end
