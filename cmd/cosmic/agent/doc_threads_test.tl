--- cmd.cosmic.agent.doc_threads: a chat's doc, its comment threads, the prompt they make and the answers they take.

local DocThreads = require("cmd.cosmic.agent.doc_threads")
local Json = require("cosmic.json")

local PLAN <const> = "# Plan\n\n1. Ship the cache first.\n2. Then the index.\n\nWhich store?\n"

local function test_comments_open_threads_and_the_prompt_numbers_them()
  local d = DocThreads.new("/p/plan.md")
  local at = PLAN:find("Ship", 1, true)! - 1
  local said = DocThreads.prompt(d, '[note /p/plan.md ' .. tostring(at) .. ' ' .. tostring((at + 24)) ..
      ' "Ship the cache first."] why first?\nadd a rollback section\n[attach /tmp/x.png]', PLAN, 10)
  assert(#d.threads == 2 and d.rev == 1)
  assert(d.threads[1]!.quote == "Ship the cache first." and d.threads[1]!.line == 3)
  assert(d.threads[2]!.quote == nil)
  assert(said:find("[doc /p/plan.md r0 r1]", 1, true) == 1)
  assert(said:find('comment 1, on line 3 ("Ship the cache first."): why first?', 1, true) ~= nil)
  assert(said:find("comment 2, on the whole doc: add a rollback section", 1, true) ~= nil)
  assert(said:find("[attach /tmp/x.png]", 1, true) ~= nil, "other parts go on as they were")
  assert(said:find("first look", 1, true) ~= nil)
end

local function test_the_prompt_says_what_changed_since_the_last_send()
  local d = DocThreads.new("/p/plan.md")
  local now = PLAN:gsub("Then the index.", "Then the index.\n3. Remove the flag.")
  local said = DocThreads.prompt(d, "ok?", now, 10, PLAN)
  assert(said:find("+5: 3. Remove the flag.", 1, true) ~= nil)
end

local function test_answers_go_to_their_threads()
  local d = DocThreads.new("/p.md")
  local _ = DocThreads.prompt(d, "one\n", "x\n", 1)
  local _ = DocThreads.prompt(d, "two\n", "x\n", 2)
  local took = DocThreads.replied(d, "I did both.\n\n[re 1 done] Done.\n\n[re 2] Which store do you want?\n\nBye.", 3)
  assert(took == 2)
  assert(d.threads[1]!.state == "done" and d.threads[1]!.entries[2]!.text == "Done.")
  assert(d.threads[2]!.state == "asked" and d.threads[2]!.entries[2]!.text == "Which store do you want?")
  assert(DocThreads.asking(d) == d.threads[2])
  -- A question in the middle of an answer asks too; a "?" inside a word or path does not.
  local q = DocThreads.new("/q.md")
  local _ = DocThreads.prompt(q, "a\n", "x\n", 1)
  local _ = DocThreads.prompt(q, "b\n", "x\n", 2)
  local _ = DocThreads.replied(q, "[re 1] Which expiry do you want? I left it.\n\n[re 2] See /x?y=1 now.", 3)
  assert(q.threads[1]!.state == "asked" and q.threads[2]!.state == "open")
  -- A reply from the person opens it again, and the prompt quotes what the agent asked.
  local said = DocThreads.prompt(d, "[re 2] sqlite", "x\n", 4)
  assert(d.threads[2]!.state == "open" and DocThreads.asking(d) == nil)
  assert(said:find('comment 2, a reply (you said: "Which store do you want?"): sqlite', 1, true) ~= nil)
end

local function test_a_thread_whose_words_are_gone_moves_to_the_nearest_paragraph()
  local d = DocThreads.new("/p.md")
  local text = "# A\n\nKeep this.\n\nWhich store?\n\nEnd.\n"
  local at = text:find("Which", 1, true)! - 1
  local _ = DocThreads.prompt(d, '[note /p.md ' .. tostring(at) .. ' ' .. tostring((at + 12)) .. ' "Which store?"] pick one', text, 1)
  DocThreads.refind(d, "# A\n\nKeep this.\n\nDecided: sqlite, as it needs no server.\n\nEnd.\n")
  local th = d.threads[1]!
  assert(th.moved == true and th.quote == "Which store?" and th.line == 5)
  assert(th.start == at and th.stop == at + #"Decided: sqlite, as it needs no server.")
  -- Words that come back take it back.
  DocThreads.refind(d, "# A\n\nWhich store?\n")
  assert(not (th.moved == true) and th.start == 5)
end

local function test_the_view_keeps_the_threads_across_a_restart()
  local d = DocThreads.new("/p.md")
  local _ = DocThreads.prompt(d, '[note /p.md 0 1 "x"] hm', "x\n", 1)
  local _ = DocThreads.replied(d, "[re 1] Sure?", 2)
  local back = DocThreads.kept(Json.encode({ doc = DocThreads.view(d) })!)!
  assert(back.rev == 1 and #back.threads == 1 and back.threads[1]!.state == "asked")
  assert(back.threads[1]!.quote == "x" and #back.threads[1]!.entries == 2)
  assert(DocThreads.kept('{"v":2}') == nil)
end

local function test_paragraphs_split_lists_and_headings()
  local ps = DocThreads.paragraphs(PLAN)
  assert(#ps == 4)
  assert(ps[2]!.text == "1. Ship the cache first." and ps[4]!.text == "Which store?")
  assert(PLAN:sub(ps[4]!.start + 1, ps[4]!.stop) == "Which store?")
end
