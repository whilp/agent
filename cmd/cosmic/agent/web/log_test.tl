--- The log as the server holds it ([`cmd.cosmic.agent.web.log`]): each event swapped into its cells as htmx swaps it.

local Log = require("cmd.cosmic.agent.web.log")

local function joined(log: Log): string
  return table.concat(log.cells)
end

local function test_parts_are_the_top_level_elements()
  local parts = Log.parts('<div id="a"><div>x</div><br><img src="p"></div> <span>y</span>text<svg><path d="M"/></svg>')
  assert(#parts == 4, tostring(#parts))
  assert(parts[1] == '<div id="a"><div>x</div><br><img src="p"></div>' and parts[3] == "text", parts[1])
  assert(parts[4] == '<svg><path d="M"/></svg>')
end

local function test_a_plain_part_goes_at_the_end()
  local log = Log.new()
  Log.apply(log, '<div class="msg">one</div>')
  Log.apply(log, '<div class="msg">two</div><div class="msg">three</div>')
  assert(#log.cells == 3 and log.total == #joined(log))
end

local function test_a_part_with_its_own_id_replaces_it_where_it_is_and_loses_its_oob()
  local log = Log.new()
  Log.apply(log, '<details id="g-1"><summary><span id="g-1-sum">1 run</span></summary><div id="g-1-body"><div class="tool" id="t-a">running</div></div></details>')
  Log.apply(log, '<div class="tool done" id="t-a" hx-swap-oob="outerHTML">done</div><span id="g-1-sum" hx-swap-oob="outerHTML">1 ran</span>')
  local html = joined(log)
  assert(#log.cells == 1, html)
  assert(html:find('<div class="tool done" id="t-a">done</div>', 1, true) ~= nil, html)
  assert(html:find('<span id="g-1-sum">1 ran</span>', 1, true) ~= nil and html:find("oob", 1, true) == nil, html)
end

local function test_beforeend_adds_inside_and_delete_removes()
  local log = Log.new()
  Log.apply(log, '<details id="g-2"><div id="g-2-body"><p>a</p></div></details><div id="fn-1">f</div>')
  Log.apply(log, '<div hx-swap-oob="beforeend:#g-2-body"><p>b</p></div><div hx-swap-oob="delete:#fn-1"></div>')
  assert(joined(log) == '<details id="g-2"><div id="g-2-body"><p>a</p><p>b</p></div></details>', joined(log))
end

local function test_outer_html_of_a_target_swaps_it()
  local log = Log.new()
  Log.apply(log, '<details id="fn-1">f</details>')
  Log.apply(log, '<details id="fg-2" hx-swap-oob="outerHTML:#fn-1"><div>f</div></details><details id="fn-2">g</details>')
  assert(joined(log) == '<details id="fg-2"><div>f</div></details><details id="fn-2">g</details>', joined(log))
end

local function test_the_parts_around_the_log_keep_their_latest()
  local log = Log.new()
  Log.apply(log, '<span id="meta" hx-swap-oob="true">1</span><p>x</p>')
  Log.apply(log, '<div id="ask" hx-swap-oob="true">a</div><span id="meta" hx-swap-oob="true">2</span>')
  assert(Log.around(log) == '<span id="meta" hx-swap-oob="true">2</span><div id="ask" hx-swap-oob="true">a</div>', Log.around(log))
  assert(joined(log) == "<p>x</p>")
end

local function test_inner_html_of_the_log_starts_it_over()
  local log = Log.new()
  Log.apply(log, "<p>old</p>")
  Log.apply(log, '<div id="log" hx-swap-oob="innerHTML"><div class="note">Context cleared</div></div><p>new</p>')
  assert(joined(log) == '<div class="note">Context cleared</div><p>new</p>', joined(log))
end

local function test_an_attribute_value_with_a_bracket_and_a_text_id_do_not_confuse_it()
  local log = Log.new()
  Log.apply(log, '<div title="a > b" id="t-x"><code>id="t-x"</code></div>')
  Log.apply(log, '<div id="t-x" hx-swap-oob="true">new</div>')
  assert(joined(log) == '<div id="t-x">new</div>', joined(log))
end

local function test_a_bracket_before_a_digit_is_text_as_a_browser_reads_it()
  local log = Log.new()
  Log.apply(log, '<details id="g-1"><summary><span id="g-1-sum">Running (<1s)</span></summary><div id="g-1-body"></div></details>')
  Log.apply(log, '<span id="g-1-sum" hx-swap-oob="outerHTML">Ran 1</span><p>next</p>')
  assert(joined(log) == '<details id="g-1"><summary><span id="g-1-sum">Ran 1</span></summary><div id="g-1-body"></div></details><p>next</p>', joined(log))
end
