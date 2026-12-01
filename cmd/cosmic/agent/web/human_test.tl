local human = require("cmd.cosmic.agent.web.human")

--- Under a thousand the number is exact; above, a short form that rounds.
local function test_short_form()
  assert(human.number(0) == "0")
  assert(human.number(999) == "999")
  assert(human.number(1000) == "1k")
  assert(human.number(1234) == "1.2k")
  assert(human.number(16934) == "17k")
  assert(human.number(999499) == "999k")
  assert(human.number(999500) == "1M")
  assert(human.number(1050000) == "1M")
  assert(human.number(1150000) == "1.2M")
  assert(human.number(1200000) == "1.2M")
  assert(human.number(17000000) == "17M")
  assert(human.number(2500000000) == "2.5B")
  assert(human.number(-16934) == "-17k")
end

local function test_count_and_exact()
  assert(human.count(16934, "token") == "17k tokens")
  assert(human.count(1, "token") == "1 token")
  assert(human.exact(16934) == "16,934")
  assert(human.exact(123456) == "123,456")
  assert(human.exact(12) == "12")
  assert(human.exact(1000000) == "1,000,000")
end

local function test_tokens_are_spelled_tok_ktok_mtok()
  assert(human.tokens(850) == "850 tok" and human.tokens(3700) == "3.7 ktok" and human.tokens(1234567) == "1.2 Mtok")
end
