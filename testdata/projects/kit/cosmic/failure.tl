--- A failure as a value of its own: what a call returns in place of a
--- value, `(T) | (nil, Failure)`, where a `string` would carry only the
--- words. A failure keeps the words (`message`), the path it concerns
--- (`path`) and the errno that says why (`errno`) apart, so a caller tests
--- the cause (`why.errno == sys.ENOENT`) and does not match the words.
---
---     local function load(path: string): (string) | (nil, Failure)
---       local fd, _, errno = sys.open(path, sys.O_RDONLY)
---       if fd == nil then
---         return nil, Failure.system(errno, path)
---       end
---       ...
---     end
---
--- `tostring` gives the text a person reads, `path: message`, and so do
--- `print`, `error` and `assert` with a failure nothing catches. `..`
--- takes strings alone: write `tostring(why)` where text is wanted.

local sys = require("cosmic.sys")

--- What went wrong, where, and why, returned by [`Failure.new`],
--- [`Failure.at`], [`Failure.system`], [`Failure.coded`],
--- [`Failure.timeout`], [`Failure.cancelled`] or [`Failure.mismatch`].
local class Failure
  --- What kind of failure it is, for a caller that acts on the cause
  --- rather than the words: `if why.kind == "timeout" then retry() end`.
  --- Each constructor says which kind it gives.
  enum Kind
    --- Nothing more is known than the words ([`Failure.new`]).
    "other"
    --- A system call failed; `errno` says why ([`Failure.system`], but
    --- for `ETIMEDOUT`).
    "system"
    --- A text was refused at a place; `line` says where ([`Failure.at`]).
    "parse"
    --- A library returned its own code; `code` holds it
    --- ([`Failure.coded`]).
    "library"
    --- A wait ran past its time limit ([`Failure.timeout`], or
    --- [`Failure.system`] of `ETIMEDOUT`).
