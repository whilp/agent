--- The call table: how it checks a call, and how a part serves its calls by it.
local Calls = require("cosmic.agent.calls")
local Json = require("cosmic.json")
local Failure = require("cosmic.failure")

local function test_a_call_is_checked_against_its_arguments()
  local a = assert(Calls.check("git.add", { paths = Json.array({ "a.tl", "b.tl" }) }))
  assert(Calls.strings(a, "paths")[2] == "b.tl")
  local _, none = Calls.check("git.add", {})
  assert(tostring(none) == "git.add: the call has no paths", tostring(none))
  local _, bad = Calls.check("git.add", { paths = Json.array({ 1 }) })
  assert(tostring(bad) == "git.add: paths is no list of strings", tostring(bad))
  local _, blank = Calls.check("session.start", { task = "  " })
  assert(tostring(blank) == "session.start: the call has no task", tostring(blank))
  local _, zero = Calls.check("github.comment", { number = 0, body = "x" })
  assert(tostring(zero) == "github.comment: number is no number of 1 or more", tostring(zero))
  -- Optional arguments may be left out or null; given, they are checked.
  local m = assert(Calls.check("git.merge", { rev = Json.null }))
  assert(Calls.maybe_text(m, "rev") == nil)
  local _, rev = Calls.check("git.merge", { rev = 3 })
  assert(tostring(rev) == "git.merge: rev is no string", tostring(rev))
  local _, unknown = Calls.check("git.nope", {})
  assert(tostring(unknown):find("serves no call", 1, true) ~= nil)
end

local function test_serve_checks_then_hands_typed_arguments_to_a_handler()
  local serve = Calls.serve({
    ["session.send"] = function(a: Calls.Args): (Json.Value) | (nil, Failure)
      return Calls.text(a, "text") .. "@" .. tostring(Calls.value(a, "id"))
    end,
  })
  assert(serve("session.send", { id = "web/2", text = "hi" }) == "hi@web/2")
  local _, why = serve("session.send", { id = "web/2" })
  assert(tostring(why) == "session.send: the call has no text", tostring(why))
  local _, other = serve("session.start", { task = "x" })
  assert(tostring(other):find("here", 1, true) ~= nil)
  local function none(_: Calls.Args): (Json.Value) | (nil, Failure) return true end
  local wrong = Calls.unmatched("accounts", { budget = none, ["git.add"] = none })
  assert(#wrong == 2 and wrong[1] == "no handler for provider.get" and wrong[2] == "git.add is no call of accounts",
    table.concat(wrong, "; "))
end
