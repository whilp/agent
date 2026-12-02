--- The work of common shell commands, done in this process as calls on
--- values: `find`, `grep -n`, `sed -i`, `wc -l`, `sort`, `uniq -c` and a
--- one-shot `sqlite3`. No program runs, so a call needs no `x` grant, no
--- fork and no parse of a command's output, and it returns a value:
---
---     local Shell = require("cosmic.shell")
---     local files = assert(Shell.find(".", ".tl"))
---     for _, hit in ipairs(assert(Shell.grep("TODO", files, true))) do
---       print(hit.path .. ":" .. hit.line .. ": " .. hit.text)
---     end
---     local ranked = Shell.top(Shell.uniq({ "b", "a", "b" }), 10)
---
--- Each call does what its command does in the common case, after GNU
--- coreutils, grep, sed and findutils, but takes Lua patterns
--- ([`string.find`]), not regular expressions, and no flags past those
--- its options name. A call that reads or writes a file returns nil and
--- a [`cosmic.failure`] where that fails; what it is given in a wrong
--- shape (a malformed pattern, a table to bind) is a failure too, so a
--- caller tells the user rather than ending.
---
--- What one command does that one stdlib call already does is there,
--- not here: `cat` is [`Fs.read`], `test -e` is [`Fs.status`]'s
--- `exists`, `>` is [`Fs.write`] and `sha256sum` is [`Hash.hex_file`].
---
--- The calls hold no policy of their own: what a caller may read, write
--- or reach is its sandbox's to say ([`cosmic.sandbox`]).

local Failure = require("cosmic.failure")
local Fs = require("cosmic.fs")
local Json = require("cosmic.json")
local Sqlite = require("cosmic.sqlite")
local String = require("cosmic.string")
local raw = require("cosmic.internal.text")

local record Shell
  --- A row of what [`Shell.sqlite`] returns: each column by its name, NULL as [`Json.null`].
  type Row = {string: Json.Value}

  --- A line [`Shell.grep`] found.
  record Hit
--- `line` without a `\r` at its end.
local function bare(line: string): string
--- one search of the whole text, as grep -F makes, not one a line, and the newlines between counted in C.
local function plain_hits(path: string, text: string, needle: string, out: mut {Shell.Hit})
