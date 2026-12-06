--- cmd.cosmic.agent.session: waiting for the next line, and what may cut the wait short (an upgrade between turns).

local Clock = require("cosmic.clock")
local Session = require("cmd.cosmic.agent.session")

-- Standard input that a line comes to after `after` nanoseconds of waiting (nil: never), on a clock of its own.
local record Input
  waits: function(ns: integer): boolean
  clock: function(): integer
end

local function input(after?: integer): Input
  local now = 0
  return {
    waits = function(ns: integer): boolean
      if after ~= nil and now + ns >= after then
        now = after
        return true
      end
      now = now + ns
      return false
    end,
    clock = function(): integer return now end,
  }
end

local function test_a_wait_with_no_cut_is_one_wait()
  local i = input(nil)
  assert(Session.pause(i.waits, i.clock, Clock.seconds(5)) == nil and i.clock() == Clock.seconds(5))
  local typed = input(Clock.seconds(2))
  assert(Session.pause(typed.waits, typed.clock, Clock.seconds(5)) == "")
end

local function test_a_cut_is_asked_each_second_and_ends_the_wait()
  local i = input(nil)
  local asked = 0
  local came = Session.pause(i.waits, i.clock, Clock.seconds(60), function(): string?
    asked = asked + 1
    return if asked == 3 then "/upgrade" else nil end
  end)
  assert(came == "/upgrade" and asked == 3 and i.clock() == Clock.seconds(3))
end

local function test_a_line_typed_first_wins_over_the_cut()
  local i = input(Clock.ms(1500))
  local asked = 0
  local came = Session.pause(i.waits, i.clock, Clock.seconds(60), function(): string?
    asked = asked + 1
    return nil
  end)
  assert(came == "" and asked == 1 and i.clock() == Clock.ms(1500))
end

local function test_a_cut_that_says_nothing_lets_the_wait_end()
  local i = input(nil)
  local came = Session.pause(i.waits, i.clock, Clock.ms(2500), function(): string? return nil end)
  assert(came == nil and i.clock() == Clock.ms(2500))
end
