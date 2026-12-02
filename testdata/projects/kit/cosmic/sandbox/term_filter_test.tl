local TermFilter = require("cosmic.sandbox.term_filter")

--- What a filter passes for `input` fed whole, and the replies to its
--- queries.
local function whole(input: string): string, string
  local filter = TermFilter.new()
  return filter:feed(input)
end

--- The same, fed in the pieces `cuts` ends (offsets into `input`).
local function pieces(input: string, cuts: {integer}): string, string
  local filter = TermFilter.new()
  local passed, answered: mut {string}, mut {string} = {}, {}
  local from = 1
  for _, cut in ipairs(cuts) do
    local out, replies = filter:feed(input:sub(from, cut))
    passed[#passed + 1], answered[#answered + 1] = out, replies
    from = cut + 1
  end
  local out, replies = filter:feed(input:sub(from))
  passed[#passed + 1], answered[#answered + 1] = out, replies
  return table.concat(passed), table.concat(answered)
end

--- Asserts that `input` gives `passed` and `answered` however it is cut:
--- whole, in two pieces at every offset, and a byte at a time.
local function check(name: string, input: string, passed: string, answered?: string)
  answered = answered or ""
  local out, replies = whole(input)
  assert(out == passed, name .. ": passed " .. string.format("%q", out) .. ", not " ..
      string.format("%q", passed))
  assert(replies == answered, name .. ": answered " .. string.format("%q", replies))
  for cut = 0, #input do
    local split_out, split_replies = pieces(input, { cut })
    assert(split_out == passed and split_replies == answered,
      name .. ": cut at " .. tostring(cut) .. " passed " .. string.format("%q", split_out))
  end
  local every: mut {integer} = {}
  for cut = 1, #input do
    every[cut] = cut
--- whole, and in halves.
local function check_long(name: string, input: string, passed: string)
local function test_what_passes()
local function test_strings_and_escapes_are_dropped()
local function test_other_csi_is_dropped()
local function test_c1_controls_are_dropped()
local function test_invalid_utf8_is_dropped()
local function test_other_controls_are_dropped()
local function test_a_sequence_cut_short_is_dropped_whole()
local function test_parameters_are_bounded()
local function test_queries_are_answered_and_not_passed()
local function test_restore_returns_the_terminal_to_where_it_started()
