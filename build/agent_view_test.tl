--- The HTML of the page of `cosmic agent serve` ([`build.agent_view`]).

local View = require("build.agent_view")

local function test_text_is_escaped_and_cut_at_a_characters_edge()
  assert(View.escape("<a href='x'>&</a>") == "&lt;a href=&#39;x&#39;&gt;&amp;&lt;/a&gt;", View.escape("<a href='x'>&</a>"))
  assert(View.cut("abc", 5) == "abc")
  assert(View.cut("abcdef", 3) == "abc")
  -- "é" is two bytes: a cut in its middle leaves it out whole.
  assert(View.cut("aé", 2) == "a")
end

local function test_a_turn_sets_the_buttons_and_its_end_sets_them_back()
  local state = View.new()
  local started = View.render(state, '{"type":"message","message":{"role":"user","content":"go"}}')
  assert(#started == 1 and started[1].event == "log" and started[1].keep)
  assert(state.busy and started[1].data:find(">Steer</button>", 1, true) ~= nil, started[1].data)
  assert(started[1].data:find('id="stop"', 1, true) ~= nil)
  local ended = View.render(state, '{"type":"end","ok":false,"error":"aborted"}')
  assert(not state.busy and ended[1]!.data:find('<div class="note">stopped</div>', 1, true) ~= nil, ended[1]!.data)
  assert(ended[1]!.data:find(">Send</button>", 1, true) ~= nil and ended[1]!.data:find('id="stop"', 1, true) == nil)
  local failed = View.render(state, '{"type":"end","ok":false,"error":"429 <slow>"}')
  assert(failed[1]!.data:find('<div class="msg bad">429 &lt;slow&gt;</div>', 1, true) ~= nil, failed[1]!.data)
end

local function test_a_delta_is_not_kept_and_a_message_clears_it()
  local state = View.new()
  local d = View.render(state, '{"type":"delta","text":"<x>"}')
  assert(d[1]!.event == "delta" and d[1]!.data == "&lt;x&gt;" and not d[1]!.keep)
  local m = View.render(state, '{"type":"message","message":{"role":"assistant","content":[{"type":"text","text":"hi"}]},"html":"<p>hi</p>"}')
  assert(m[1]!.data:find('<div class="msg assistant md"><p>hi</p></div>', 1, true) ~= nil, m[1]!.data)
  assert(m[1]!.data:find('<div id="live" hx-swap-oob="innerHTML"></div>', 1, true) ~= nil)
end

local function test_a_tools_result_goes_to_its_box_and_a_long_one_is_cut()
  local state = View.new()
  local call = View.render(state, '{"type":"message","message":{"role":"assistant","content":[' ..
      '{"type":"tool_use","id":"a b","name":"read","input":{"path":"x.txt","lines":[1,2]}}]}}')
  -- An id is made safe for an attribute; the summary shows the input's fields.
  assert(call[1]!.data:find('id="t-a_b"', 1, true) ~= nil and call[1]!.data:find("lines=[1,2] path=x.txt", 1, true) ~= nil, call[1]!.data)
  local long = string.rep("y", View.LIMIT + 10)
  local result = View.render(state, '{"type":"message","message":{"role":"user","content":[' ..
      '{"type":"tool_result","tool_use_id":"a b","is_error":true,"content":[{"type":"text","text":"' .. long .. '"}]}]}}')
  local html = result[1]!.data
  assert(html:find('<span class="st bad" id="st-a_b" hx-swap-oob="outerHTML">', 1, true) ~= nil, html:sub(1, 200))
  assert(html:find("and 10 bytes more", 1, true) ~= nil and not state.busy)
end

local function test_the_totals_add_up()
  local state = View.new()
  View.render(state, '{"type":"request","request":{"model":"m","input_tokens":10,"output_tokens":5,"cost":0.5}}')
  local second = View.render(state, '{"type":"request","request":{"input_tokens":1,"output_tokens":0,"cost":0.25}}')
  assert(second[1]!.data == '<span id="meta" hx-swap-oob="true">m · 16 tokens · $0.7500</span>', second[1]!.data)
end

local function test_an_unfinished_session_offers_to_finish()
  local state = View.new()
  local out = View.render(state, '{"type":"session","id":3,"unfinished":true}')
  assert(state.unfinished and state.session == 3 and out[1]!.data:find('hx-post="/ui/resume"', 1, true) ~= nil)
  View.render(state, '{"type":"end","ok":true}')
  assert(not state.unfinished)
  assert(#View.render(state, "not json") == 0 and #View.render(state, '{"type":"other"}') == 0)
end

local function test_the_palette_matches_every_word_and_escapes()
  local items: {View.Item} = {
    { group = "Model", label = "Model: opus", method = "post", cmd = "model", arg = "opus" },
    { group = "Session", label = "#2 <b>", words = "open", method = "get", url = "/s/2", target = "#past", push = "/s/2" },
    { group = "Model", label = "Model: x", method = "post", cmd = "model", arg = "x", disabled = true },
  }
  local all = View.palette(items, "")
  assert(all:find('<div class="group" role="presentation">Model</div>', 1, true) ~= nil, all)
  assert(all:find("#2 &lt;b&gt;", 1, true) ~= nil and all:find('hx-push-url="/s/2"', 1, true) ~= nil, all)
  assert(all:find("hx-vals=\"{&quot;arg&quot;:&quot;opus&quot;,&quot;cmd&quot;:&quot;model&quot;}\"", 1, true) ~= nil, all)
  assert(all:find('role="option" disabled ', 1, true) ~= nil, all)
  local one = View.palette(items, "OPEN 2")
  assert(one:find("opus", 1, true) == nil and one:find("#2", 1, true) ~= nil, one)
  assert(View.palette(items, "zzz"):find("nothing matches", 1, true) ~= nil)
end
