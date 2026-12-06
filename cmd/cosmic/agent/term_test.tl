local Assets = require("cosmic.web.assets")
local Term = require("cmd.cosmic.agent.term")

--- A chat on a fake terminal: what it wrote, and the bytes to give it, one read each.
local record Fake
  written: mut {string}
  typed: mut {string}
  mut clock: integer
end

local function chat(typed?: mut {string}): Term.Chat, Fake
  local f: Fake = { written = {}, typed = typed or {}, clock = 0 }
  local io: Term.Io = {
    write = function(text: string) f.written[#f.written + 1] = text end,
    read = function(_: integer): string? return table.remove(f.typed, 1) or "" end,
    size = function(): integer, integer return 40, 10 end,
    now = function(): integer return f.clock end,
    color = false,
  }
  return Term.new(io, {}), f
end

--- What the fake terminal shows once written, less the live area's redraws: the lines printed above it.
local function printed(f: Fake): {string}
  local out: mut {string} = {}
  local all = table.concat(f.written)
  for line in all:gmatch("([^\n]*)\r\n") do
    local shown = line:gsub("\27%[[%d;]*[A-Za-z]", ""):gsub("\r", "")
    out[#out + 1] = shown
  end
  return out
end

local function has(lines: {string}, want: string): boolean
  for _, l in ipairs(lines) do
    if l:find(want, 1, true) ~= nil then return true end
  end
  return false
end

local function test_style_marks_markdown_and_fences()
  local styled, fence = Term.style("# Title", false, true)
  assert(styled == "\27[1mTitle\27[22m" and not fence, styled)
  styled, fence = Term.style("```lua", false, true)
  assert(fence)
  styled, fence = Term.style("**not bold** here", true, true)
  assert(styled == "\27[2m**not bold** here\27[22m" and fence, styled)
  styled, fence = Term.style("- item", false, true)
  assert(styled == "• item" and not fence, styled)
  styled, fence = Term.style("- item \27]52;c;x\7", false, false)
  assert(styled == "- item ]52;c;x", styled)
end

local function test_after_and_human_say_numbers_short()
  assert(Term.human(950) == "950" and Term.human(17400) == "17k" and Term.human(1250000) == "1.2M")
  assert(Term.after(nil, nil, 0, 250000, 0) == "<1s")
  assert(Term.after("anthropic/claude-sonnet-5-5", "high", 52000, 250000, 12) == "✦✦ · Sonnet 5.5 · high · 52k/250k context · 12s")
  assert(Term.after(nil, nil, 200000, 250000, 1):sub(1, 6 * 2) == "······", Term.after(nil, nil, 200000, 250000, 1))
end

local function test_streamed_words_print_by_the_line()
  local c, f = chat()
  local on = Term.on(c)
  on({ kind = "delta", text = "one\ntw", index = 0 })
  assert(c.live == "tw")
  on({ kind = "delta", text = "o\n", index = 0 })
  on({ kind = "text", text = "one\ntwo\n" })
  local lines = printed(f)
  assert(has(lines, "one") and has(lines, "two"))
  -- The whole text came in pieces: it does not print again.
  local n = 0
  for _, l in ipairs(lines) do
    if l:find("two", 1, true) ~= nil then n = n + 1 end
  end
  assert(n == 1, tostring(n))
end

local function test_a_text_with_no_pieces_prints_whole()
  local c, f = chat()
  Term.on(c)({ kind = "text", text = "the reply" })
  assert(has(printed(f), "the reply"))
end

local function test_a_run_prints_one_line_with_the_mods_words()
  local c, f = chat()
  local on = Term.on(c)
  on({ kind = "tool", name = "run", input = { code = 'print(Host.read("a.tl"))' } })
  f.clock = 2000000000
  on({ kind = "result", name = "run", result = { text = "x", is_error = false } })
  assert(has(printed(f), "▸ read a.tl · 2s"), table.concat(printed(f), "|"))
  on({ kind = "tool", name = "run", input = { code = 'Host.read("b")' } })
  on({ kind = "result", name = "run", result = { text = "Error: run.tl:2: host: read: b: No such file", is_error = true } })
  assert(has(printed(f), "✗ read b · read: b: No such file"), table.concat(printed(f), "|"))
end

local function test_read_sends_lines_and_esc_and_does_more_itself()
  local c, _ = chat({ "hi\n" })
  local got = Term.read(c, 0)!
  assert(#got == 1 and got[1] == "hi")
  c, _ = chat({ "\27" })
  got = Term.read(c, 0)!
  assert(#got == 1 and got[1] == "\27")
  -- Esc on a line with words empties it, and sends nothing.
  c, _ = chat({ "x\27" })
  got = Term.read(c, 0)!
  assert(#got == 0 and c.line.text == "")
end

local function test_tab_completes_before_the_keys_after_it()
  local c, _ = chat({ "/mo\t\n" })
  local got = Term.read(c, 0)!
  -- /more is done here: nothing goes to the model.
  assert(#got == 0, tostring(#got))
  c, _ = chat({ "/ex\t\n" })
  got = Term.read(c, 0)!
  assert(#got == 1 and got[1] == "/exit ", got[1])
end

local function test_tab_after_tab_goes_through_the_functions_that_fit()
  -- /l fits /later and /login: the first Tab lists them, each next one puts the next in the line, then wraps.
  local c, f = chat({ "/l\t" })
  local function tab()
    f.typed[#f.typed + 1] = "\t"
    local _ = Term.read(c, 0)
  end
  local _ = Term.read(c, 0)
  local fits = c.cycle!.fits
  assert(#fits >= 2 and c.line.text == "/l", c.line.text)
  tab()
  assert(c.line.text == fits[1]!.call, c.line.text)
  tab()
  assert(c.line.text == fits[2]!.call, c.line.text)
  for _ = 3, #fits + 1 do
    tab()
  end
  assert(c.line.text == fits[1]!.call, c.line.text)
end

local function test_ctrl_d_on_an_empty_line_ends()
  local c, _ = chat({ "\4" })
  assert(Term.read(c, 0) == nil)
end

local function test_prompts_are_the_persons_words()
  local got = Term.prompts({
    { role = "user", content = "first" },
    { role = "assistant", content = "reply" },
    { role = "user", content = { { type = "tool_result", content = "x" } } },
    { role = "user", content = { { type = "text", text = "second" } } },
  })
  assert(#got == 2 and got[1] == "first" and got[2] == "second")
end

local function test_word_is_read_from_the_mods_sky()
  local source = Assets.memory({ ["sky.js"] = 'const X = 1;\nconst WORD = [\n  " ## ",\n  "#  #",\n];\nconst Y = [];' })
  local word = Term.word(source)
  assert(#word == 2 and word[1] == " ## " and word[2] == "#  #", tostring(#word))
  assert(#Term.word(Assets.memory({})) == 0)
end

local function test_an_empty_chat_opens_with_a_sky_that_drifts_away()
  local c, f = chat()
  Term.sky(c, { "##  ##", "######" }, 7)
  assert(c.sky ~= nil and Term.wait_ns(c, 1000000000000) < 1000000000000)
  Term.draw(c)
  -- The word is drawn in Braille cells (U+2800 to U+28FF).
  assert(table.concat(f.written):find("\xE2[\xA0-\xA3][\x80-\xBF]") ~= nil)
  -- A key hurries the drift; once it is over, the sky goes.
  f.typed[1] = "a"
  local _ = Term.read(c, 0)
  f.clock = f.clock + 5000000000
  Term.animate(c)
  assert(c.sky == nil and Term.wait_ns(c, 99) == 99)
end

local function test_a_run_line_is_cut_to_one_line_never_wrapped()
  assert(Term.fit("read the whole file", 10) == "read the …")
  assert(Term.fit("short", 10) == "short")
  assert(Term.fit("two\nlines", 10) == "two…")
  assert(utf8.len(Term.fit(string.rep("é", 60), 46)) == 46)
end
