--- The calendar, in UTC and in time zones. Every reading is in
--- nanoseconds, so nothing above this module carries a unit it has
--- to remember. A moment is an integer of nanoseconds since
--- 1970-01-01T00:00:00Z without leap seconds, so the calendar spans
--- what 64 bits hold: 1677-09-21T00:12:43.145224192Z through
--- 2262-04-11T23:47:16.854775807Z, on the proleptic Gregorian calendar.
---
--- A span of exact time is an integer of nanoseconds too, which
--- [`cosmic.clock`]'s `ms`, `seconds`, `minutes` and `hours` make from a
--- count (`Clock.seconds(5)`); the clocks live there as well, and this
--- module does not require it. A span the calendar
--- measures, whole years, months and days and a remainder, is a
--- [`Duration`]. [`add_calendar`] moves a moment by one, [`between`]
--- returns one, and [`parse_duration`] and [`format_duration`] read and
--- write one as text.
---
--- A zone says what offset from UTC, abbreviation and daylight saving
--- time each moment has somewhere: IANA's, by name (`zone`), from the
--- copy of the tz database the binary carries -- never the host's zone
--- files, so a name means the same rules on every host; the host's own
--- ([`local_zone`]), the carried zone `TZ`, /etc/localtime or
--- /etc/timezone names, or the POSIX TZ string `TZ` holds; or one read
--- from TZif bytes (RFC 8536).
---
--- Every function that reads or writes the calendar takes its zone
--- right after the data it works on, and its options last:
--- `civil(ns, zone?)`, `from_civil(c, zone?, opts?)`,
--- `add_calendar(ns, duration, zone?, opts?)`, `between(from, to,
--- zone?)` and `format_rfc3339(ns, zone?, opts?)`. Each reads the UTC
--- calendar without a zone.

local Array = require("cosmic.array")
local Env = require("cosmic.env")
local Failure = require("cosmic.failure")
local Fs = require("cosmic.fs")
local Number = require("cosmic.number")
local String = require("cosmic.string")

local record Time
  --- The fields [`from_civil`] reads of a moment on a calendar, which a
