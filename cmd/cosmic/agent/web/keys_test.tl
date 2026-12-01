--- The page's key table and the reader's own keys ([`cmd.cosmic.agent.web.keys`]).

local Keys = require("cmd.cosmic.agent.web.keys")

local function test_a_key_is_modifiers_then_a_name_or_one_sign()
  for _, ok in ipairs({ "ArrowUp", "C-p", "S-Space", "G", "/", "M-k", "C-A-x", "F5" }) do
    assert(Keys.valid(ok), ok)
  end
  for _, bad in ipairs({ "", "X-p", "c-p", "arrowup", "|", "a b", "C-", "S-;", "~" }) do
    assert(not Keys.valid(bad), bad)
  end
end

local function test_the_reader_s_keys_go_in_place_of_the_defaults()
  local value = Keys.format({ up = { "C-k", "ArrowUp" }, copy = {} })
  assert(value == "up:C-k~ArrowUp|copy:", value)
  local over = Keys.parse(value .. "|nosuch:x|down:bad~|~")
  assert(#over["up"]! == 2 and #over["copy"]! == 0 and over["nosuch"] == nil and #over["down"]! == 0)
  local merged = Keys.merged(value)
  assert(merged["up"]![1] == "C-k" and #merged["copy"]! == 0 and merged["down"]![1] == "ArrowDown")
end

local function test_the_script_sets_the_whole_table()
  local js = Keys.script("up:C-k")
  assert(js:find("^window%.agentKeys = {") ~= nil and js:find('"up":%["C%-k"%]') ~= nil and js:find('"down":') ~= nil, js)
end
