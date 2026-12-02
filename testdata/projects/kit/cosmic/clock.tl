--- Clocks, sleeping, and spans of exact time, every one in nanoseconds,
--- so nothing above this module carries a unit it has to remember. It
--- needs nothing but [`cosmic.sys`]: a module that only reads a clock, waits
--- or builds a timeout takes this one rather than [`cosmic.time`], whose
--- calendar and time zone code it would otherwise depend on.
---
--- A span is an integer of nanoseconds, which [`ms`], [`seconds`],
--- [`minutes`] and [`hours`] make from a count (`Clock.seconds(5)`) and
--- [`ceil`] counts back in a coarser unit. [`cosmic.time`] names a moment and
--- a span of the calendar.
---
--- [`span`] times a stretch of code by name, and [`report`] lists the names
--- by the time spent in each, to find where a program spends it. Under
--- `COSMIC_PROFILE` ([doc/performance.md](../doc/performance.md)) a span is a span of the profile too,
--- and [`phase`] marks a stretch for the profile alone.

local Failure = require("cosmic.failure")
local sys = require("cosmic.sys")
local Waits = require("cosmic.internal.waits")

--- What the spans of one name have added up to.
local record Total
  --- How many spans of the name have closed.
  mut count: integer
  --- The wall time they took in all, in nanoseconds.
  mut wall_ns: integer
  --- The CPU time of this thread they took in all, in nanoseconds.
  mut cpu_ns: integer
end

--- Totals by span name.
local type Spans = mut {string: Total}

--- `clock` read for a span's close, raising at the code the span ends where
--- it cannot be read: [`Clock.span`] read it when the span opened, so it can.
local function closing_reading(clock: integer, name: string): integer
  local ns, trouble = sys.clock_gettime(clock)
  if ns == nil then
    error("clock: clock_gettime(" .. name .. "): " .. trouble, 3)
  end
    error("clock: clock_gettime(CLOCK_REALTIME): " .. trouble, 2)
    error("clock: clock_gettime(CLOCK_MONOTONIC): " .. trouble, 2)
    error("clock: clock_gettime(CLOCK_THREAD_CPUTIME_ID): " .. trouble ..
    error("clock: Clock.sleep takes a whole number of nanoseconds, 0 or more", 2)
--- nanoseconds an integer holds.
local function span(n: number, unit_ns: integer, name: string): integer
      error(("clock: %s(%d) is outside what an integer of nanoseconds holds"):format(name, count), 3)
      error(("clock: %s(%s) is not a whole number of nanoseconds an integer holds"):format(name,
