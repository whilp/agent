--- [`build.fix.long_strings`] over tiny sources: what it rewrites, the level of `=` it picks, the leading line break,
--- and the strings it leaves.
local LongStrings = require("build.fix.long_strings")

local function rewritten(source: string): string
  return LongStrings.rewrite(source, "run.tl").text
end

local function test_a_string_of_several_lines_becomes_a_long_string()
  local got = rewritten('local s = "a\\nb"\n')
  assert(got == "local s = [[a\nb]]\n", got)
end

local function test_its_quotes_and_backslashes_are_written_out()
  local got = rewritten("local s = 'say(\\\"hi\\\")\\n\\\\x'\n")
  assert(got == 'local s = [[say("hi")\n\\x]]\n', got)
end

local function test_a_value_that_starts_with_a_line_break_keeps_it()
  local got = rewritten('local s = "\\na\\nb"\n')
  assert(got == "local s = [[\n\na\nb]]\n", got)
  local load_it = assert(load("return " .. got:sub(11)))
  assert(load_it() == "\na\nb")
end

local function test_a_closing_bracket_in_the_value_takes_an_equals_sign()
  local got = rewritten('local s = "t[i]]\\nx]"\n')
  assert(got == "local s = [=[t[i]]\nx]]=]\n", got)
  assert(LongStrings.long_string("a]=\nb") == "[[a]=\nb]]", LongStrings.long_string("a]=\nb"))
  assert(LongStrings.long_string("a]=]\nb]") == "[==[a]=]\nb]]==]", LongStrings.long_string("a]=]\nb]"))
end

local function test_a_string_with_one_line_or_a_trailing_break_alone_stays()
  for _, source in ipairs({ 'print("a\\n")\n', 'print("\\n")\n', 'print("\\n\\n")\n', 'print("ab")\n' }) do
    assert(rewritten(source) == source, rewritten(source))
  end
end

local function test_a_string_with_another_escape_stays()
  for _, source in ipairs({ 'local s = "a\\tb\\nc"\n', 'local s = "a\\r\\nb"\n', 'local s = "a\\x41\\nb"\n',
      'local s = "a\\65\\nb"\n', 'local s = "a\\z\n  b\\nc"\n' }) do
    assert(rewritten(source) == source, rewritten(source))
  end
end

local function test_a_line_that_would_end_in_a_space_stays()
  local source = 'local s = "a \\nb"\n'
  assert(rewritten(source) == source, rewritten(source))
end

local function test_a_string_after_a_bracket_or_a_minus_stays()
  local source = 'local t = {}\nt["a\\nb"] = 1\n'
  assert(rewritten(source) == source, rewritten(source))
end

local function test_the_edit_of_a_snippet_reads_as_its_lines()
  local source = "print(Host.edit(p, {{old = '  over = true\\n  say(\"x\")\\n  local running = child', new = 'y'}}))\n"
  local result = LongStrings.rewrite(source, "run.tl")
  assert(result.rewritten == 1, tostring(result.rewritten))
  assert(result.text == 'print(Host.edit(p, {{old = [[  over = true\n  say("x")\n  local running = child]], new = \'y\'}}))\n',
    result.text)
end

local function test_a_source_that_does_not_lex_is_given_back()
  local source = 'local s = "a\\nb\nlocal t = "x\\ny"\n'
  assert(rewritten(source) == source, rewritten(source))
end

local function test_a_snippet_is_laid_out_with_its_long_strings()
  local source = "local p='a.tl'; print(Host.edit(p,{{old='  over = true\\n  say(\"x\")\\n  local running = child',new='y'}}))"
  local laid = require("build.fix").format_snippet(source, "run.tl")
  local text = assert(laid.text, laid.why)
  assert(text:find("old = [[  over = true\n  say(\"x\")\n  local running = child]]", 1, true) ~= nil, text)
  assert(text:find("local p = 'a.tl'\n", 1, true) ~= nil, text)
end
