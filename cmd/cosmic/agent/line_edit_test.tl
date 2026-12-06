local LineEdit = require("cmd.cosmic.agent.line_edit")

--- What `bytes` typed into a new editor (with `history`) sends, and the editor after.
local function typed(bytes: string, history?: {string}): {LineEdit.Input}, LineEdit.Editor
  local e = LineEdit.new(history or {})
  local _, got = LineEdit.feed(e, bytes, true)
  return got, e
end

local function test_enter_sends_the_line_and_empties_it()
  local got, e = typed("hello\n")
  assert(#got == 1 and got[1]!.kind == "send" and got[1]!.text == "hello")
  assert(e.text == "" and e.at == 0)
  assert(e.history[1] == "hello")
end

local function test_arrows_home_end_and_kills_edit_in_place()
  local got, _ = typed("world\27[Hhello \n")
  assert(got[1]!.text == "hello world", got[1]!.text)
  got, _ = typed("abc\2\2X\n")
  assert(got[1]!.text == "aXbc", got[1]!.text)
  got, _ = typed("one two three\23\23\n")
  assert(got[1]!.text == "one ", got[1]!.text)
  got, _ = typed("keep this\1\6\6\6\6\11\n")
  assert(got[1]!.text == "keep", got[1]!.text)
  got, _ = typed("gone\21\n")
  assert(got[1]!.text == "", got[1]!.text)
  got, _ = typed("ab\27[D\27[3~\n")
  assert(got[1]!.text == "a", got[1]!.text)
end

local function test_a_character_of_several_bytes_moves_and_erases_whole()
  local got, _ = typed("aé\127b\n")
  assert(got[1]!.text == "ab", got[1]!.text)
  got, _ = typed("é\27[Dx\n")
  assert(got[1]!.text == "xé", got[1]!.text)
end

local function test_up_and_down_go_through_history_and_keep_the_draft()
  local e = LineEdit.new({ "first", "second" })
  local _, _ = LineEdit.feed(e, "dra", true)
  local _, _ = LineEdit.feed(e, "\27[A", true)
  assert(e.text == "second", e.text)
  local _, _ = LineEdit.feed(e, "\27[A\27[A", true)
  assert(e.text == "first", e.text)
  local _, _ = LineEdit.feed(e, "\27[B\27[B", true)
  assert(e.text == "dra", e.text)
end

local function test_a_paste_of_several_lines_is_one_prompt()
  local got, _ = typed("\27[200~one\r\ntwo\nthree\27[201~\n")
  assert(#got == 1 and got[1]!.text == "one\ntwo\nthree", got[1]!.text)
end

local function test_a_paste_split_across_reads_waits_for_its_end()
  local e = LineEdit.new({})
  local rest, got = LineEdit.feed(e, "\27[200~one\ntw", false)
  assert(rest == "" and #got == 0)
  rest, got = LineEdit.feed(e, rest .. "o\27[20", false)
  assert(rest == "\27[20" and #got == 0, rest)
  rest, got = LineEdit.feed(e, rest .. "1~\n", false)
  assert(rest == "" and #got == 1 and got[1]!.text == "one\ntwo", got[1]!.text)
end

local function test_a_lone_esc_waits_until_quiet()
  local e = LineEdit.new({})
  local rest, got = LineEdit.feed(e, "\27", false)
  assert(rest == "\27" and #got == 0)
  rest, got = LineEdit.feed(e, rest, true)
  assert(rest == "" and #got == 1 and got[1]!.kind == "esc")
  rest, got = LineEdit.feed(e, "\27[", false)
  assert(rest == "\27[" and #got == 0)
end

local function test_alt_enter_and_a_trailing_backslash_make_new_lines()
  local got, _ = typed("one\27\ntwo\n")
  assert(got[1]!.text == "one\ntwo", got[1]!.text)
  got, _ = typed("one\\\ntwo\n")
  assert(got[1]!.text == "one\ntwo", got[1]!.text)
end

local function test_ctrl_d_ends_only_an_empty_line_and_tab_is_asked()
  local got, _ = typed("\4")
  assert(got[1]!.kind == "eof")
  got, _ = typed("ab\2\4\t")
  assert(#got == 1 and got[1]!.kind == "tab")
end

local function test_width_counts_cells_not_bytes()
  assert(LineEdit.width("abc") == 3)
  assert(LineEdit.width("\27[1mab\27[0m") == 2)
  assert(LineEdit.width("日本") == 4)
  assert(LineEdit.width("é") == 1)
end

local function test_rows_put_the_prompt_first_and_place_the_cursor()
  local e = LineEdit.new({})
  local _, _ = LineEdit.feed(e, "ab\27\ncd\27[D", true)
  local lines, line, col = LineEdit.rows(e, "> ")
  assert(#lines == 2 and lines[1] == "> ab" and lines[2] == "  cd", lines[2])
  assert(line == 2 and col == 3, tostring(line) .. " " .. tostring(col))
end

local function test_rows_fold_a_long_paste()
  local e = LineEdit.new({})
  local _, _ = LineEdit.feed(e, "\27[200~1\n2\n3\n4\n5\n6\n7\n8\n9\n10\27[201~", true)
  local lines, line, _ = LineEdit.rows(e, "> ")
  assert(#lines == 8 and lines[1] == "> 1" and lines[2]:find("3 more lines", 1, true) ~= nil, lines[2])
  assert(lines[8] == "  10" and line == 8)
end

local function test_readline_keys_cut_yank_and_swap()
  -- Ctrl-K cuts to the end, Ctrl-Y puts it back at the cursor.
  local got, _ = typed("one two\1\27f\11\1\25\n")
  assert(got[1]!.text == " twoone", got[1]!.text)
  -- Alt-D cuts the word after the cursor; Ctrl-U cuts to the line's start and is kept for Ctrl-Y.
  got, _ = typed("alpha beta\1\27d\n")
  assert(got[1]!.text == " beta", got[1]!.text)
  got, _ = typed("abc def\21X\25\n")
  assert(got[1]!.text == "Xabc def", got[1]!.text)
  -- Ctrl-T swaps the two characters before the cursor at the end, else the one before it and the one at it.
  got, _ = typed("ab\20\n")
  assert(got[1]!.text == "ba", got[1]!.text)
  got, _ = typed("abc\2\20\n")
  assert(got[1]!.text == "acb", got[1]!.text)
  -- Ctrl-H erases as Backspace does; Ctrl-P and Ctrl-N go through history as Up and Down.
  got, _ = typed("ab\8\n")
  assert(got[1]!.text == "a", got[1]!.text)
  got, _ = typed("\16\n", { "before" })
  assert(got[1]!.text == "before", got[1]!.text)
end

local function test_every_key_of_the_shared_table_is_one_the_terminal_line_reads()
  local LineKeys = require("cmd.cosmic.agent.line_keys")
  for key, _ in pairs(LineKeys.KEYS) do
    assert(key:match("^ctrl%-[a-z]$") ~= nil or key:match("^alt%-[a-z]$") ~= nil or key == "alt-backspace", key)
  end
end
