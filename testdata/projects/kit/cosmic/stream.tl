--- Pull and push byte streams: the small abstraction `tar`, `zip` and
--- `archive` are built on, so they can walk an archive or a compressed
--- body in bounded memory, one chunk at a time, without caring whether
--- the bytes come from a string, a descriptor, or a decompressor.
---
--- A Reader's `read` returns a non-empty chunk of at most `max_bytes` bytes
--- -- or, when `max_bytes` is omitted, of whatever size suits that Reader
--- (the rest of a string, 64 KiB of a file) -- or `false` at end of
--- file, or nil and a [`Failure`]. A failure is sticky: every later
--- `read` returns the same failure rather than a spurious end of file.
--- A Writer's `write` takes one chunk at a time; `close` commits what
--- was written, `abort` discards it where that means anything (a
--- [`Stream.create`] file is never renamed into place), and a `write`
--- after either fails. `write`, `close`, `abort`, `skip` and `sync`
--- return `true`, or `false` and a [`Failure`]. Every constructor here
--- gives `close` (and each Writer `abort`), even where it does nothing,
--- and each is safe to call more than once, so a caller never has to
--- ask which kind it holds. [`Stream.lines`] reads a Reader a line at
--- a time.

local Array = require("cosmic.array")
local Clock = require("cosmic.clock")
local Failure = require("cosmic.failure")
local Fs = require("cosmic.fs")
local Hash = require("cosmic.hash")
local Poll = require("cosmic.poll")
local String = require("cosmic.string")
local sys = require("cosmic.sys")

-- TODO: the tests that replace `read` or `close` of a Reader or `write`, `close` or `abort` of a Writer assign through
-- these interfaces (`field_fixed`, held by markers in stream_test, tar_test, zip_test and others), once
-- they make a test double that implements the interface instead of patching a real one.
local record Stream
  interface Reader
    --- The next chunk of at most `max_bytes` bytes, `false` at the end,
    --- or nil and a [`Failure`]; see the module's description.
    -- TODO: a `max_bytes` below 1 returns `false`, a spurious end of
    -- the stream, from Stream.from_string's and Stream.prepend's Readers
    -- (so from a Lines' `rest` holding bytes read ahead); raise on it in
    -- every Reader here instead, as Stream.lines does on its own.
