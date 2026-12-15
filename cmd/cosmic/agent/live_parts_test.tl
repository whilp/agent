--- cmd.cosmic.agent.live_parts: a view's component tags become their templates' markup.

local LiveParts = require("cmd.cosmic.agent.live_parts")

local STAT <const> = "<!-- a big number and what it counts; slots: value, label -->\n" ..
  '<div class="stat"><b>{{value}}</b> {{label}}</div>'

local function lib(): LiveParts.Library
  return {
    stat = LiveParts.part(STAT, ".stat { color: red; }"),
    box = LiveParts.part("<!-- a box; slots: title, body -->\n<section><h2>{{title}}</h2>{{body}}</section>"),
  }
end

local function test_a_template_says_what_it_is()
  local p = LiveParts.part(STAT)
  assert(p.about == "a big number and what it counts; slots: value, label")
  assert(p.markup == '<div class="stat"><b>{{value}}</b> {{label}}</div>')
  assert(LiveParts.part("<p>x</p>").about == "")
end

local function test_a_tag_becomes_its_markup_and_its_style_comes_once()
  local out = LiveParts.expand('<h1>t</h1><c-stat value="17k" label="users"></c-stat><c-stat value="3" label=\'runs\'/>', lib())
  assert(out == '<style>.stat { color: red; }</style><h1>t</h1><div class="stat"><b>17k</b> users</div>' ..
      '<div class="stat"><b>3</b> runs</div>', out)
end

local function test_components_nest()
  local out = LiveParts.expand('<c-box title="Now"><c-stat value="1" label="a"></c-stat></c-box>', lib())
  assert(out:find('<section><h2>Now</h2><div class="stat"><b>1</b> a</div></section>', 1, true) ~= nil, out)
end

local function test_an_unknown_tag_says_so_and_plain_html_stays()
  assert(LiveParts.expand("<c-nope x=\"1\"></c-nope>", lib()) == '<div class="bad">no component c-nope</div>')
  assert(LiveParts.expand("<p>plain <code>c-stat</code></p>", lib()) == "<p>plain <code>c-stat</code></p>")
end

local function test_the_index_is_a_line_each_sorted()
  assert(LiveParts.index(lib()) == "c-box: a box; slots: title, body\nc-stat: a big number and what it counts; slots: value, label")
  assert(LiveParts.index({}) == "")
end
