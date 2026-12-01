--- Server-sent events ([`cosmic.sse`]): events cut at their blank lines across chunks, every line end, comments.
local Sse = require("cosmic.sse")

--- The data of each event `chunks` holds, as [`Sse.read`] hands them on, and what it returned.
local function events_of(chunks: {string}, fail?: string, done_after?: integer): {string}, boolean?, string
  local left: mut {string} = {}
  for _, c in ipairs(chunks) do
    left[#left + 1] = c
  end
  local seen: mut {string} = {}
  local ok, why = Sse.read(function(): (string?, string) return table.remove(left, 1), "" end,
    function(data: string): (boolean, string)
      seen[#seen + 1] = data
      if data == fail then return false, "failed at " .. data end
      return true, ""
    end, if done_after ~= nil then function(): boolean return #seen >= done_after end else nil end)
  return seen, ok, why
end

local function test_events_are_cut_at_blank_lines_whatever_the_chunks()
  local seen, ok = events_of({ "data: one\n", "\ndata: two\r", "\n\r\n", "data: a\ndata: b\n\n" })
  assert(ok == true and table.concat(seen, "|") == "one|two|a\nb", table.concat(seen, "|"))
end

local function test_comments_and_other_fields_are_skipped()
  local seen = events_of({ ": keep-alive\n\n", "event: delta\nid: 3\ndata:{\"x\":1}\n\n" })
  assert(#seen == 1 and seen[1] == "{\"x\":1}", table.concat(seen, "|"))
end

local function test_an_event_cut_short_is_handed_on_and_a_failure_stops_the_read()
  local seen, ok = events_of({ "data: one\n\ndata: last" })
  assert(ok == true and table.concat(seen, "|") == "one|last", table.concat(seen, "|"))
  local stopped, failed, why = events_of({ "data: one\n\ndata: two\n\ndata: three\n\n" }, "two")
  assert(failed == nil and why == "failed at two" and #stopped == 2, why)
end

local function test_done_ends_the_read_before_the_stream_does()
  local seen, ok = events_of({ "data: one\n\n", "data: two\n\n", "data: three" }, nil, 1)
  assert(ok == true and #seen == 1, table.concat(seen, "|"))
end

local function test_a_stream_that_fails_says_why()
  local ok, why = Sse.read(function(): (string?, string) return nil, "reset" end,
    function(_: string): (boolean, string) return true, "" end)
  assert(ok == nil and why == "reset")
end
