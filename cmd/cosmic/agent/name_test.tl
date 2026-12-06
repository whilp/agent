--- cmd.cosmic.agent.name: a namer's answer taken only where it is a title, else the first prompt's words.

local Name = require("cmd.cosmic.agent.name")

local function test_a_short_title_is_taken()
  assert(Name.ok("fix flaky retry test") and Name.ok("htmx session palette") and not Name.ok("fix the flaky retry test"))
end

local function test_an_answer_that_is_not_a_title_is_not()
  assert(not Name.ok("I need more context to name this session. Could you tell me"))
  assert(not Name.ok("what is this about?"))
  assert(not Name.ok("one two three four five") and not Name.ok("one"))
  assert(not Name.ok("") and not Name.ok("two\nlines"))
end

local function test_the_first_prompt_gives_a_name()
  assert(Name.from_prompt("make the namer handle failure please, it broke") == "make the namer handle…")
  assert(Name.from_prompt("[you ran /model haiku]\nlist the todos") == "list the todos")
  assert(Name.from_prompt("[begin]") == nil and Name.from_prompt("   ") == nil)
  assert(Name.from_prompt("tools please\n\n[sent Tue 2026-12-01 05:58 PST, America/Los_Angeles]") == "tools please")
end

local function test_rename_reads_the_name_a_chat_is_given()
  assert(Name.rename("/rename   fix login redirect  ") == "fix login redirect")
  assert(Name.rename("/rename") == "" and Name.rename("/rename   ") == "")
  assert(Name.rename("/renamed it") == nil and Name.rename("please /rename this") == nil)
  local long = Name.rename("/rename " .. string.rep("é", 60))
  assert(long ~= nil and #long == 80 and utf8.len(long) == 40)
end
