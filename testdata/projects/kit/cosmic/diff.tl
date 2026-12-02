--- Line diffs of two texts, as hunks and as unified diff text.
---
---     local hunks = Diff.lines("a\nb\nc\n", "a\nB\nc\n")
---     -- one hunk: -1,3 +1,3, lines " a", "-b", "+B", " c"
---     local text = Diff.unified(hunks, { old_name = "a/f.txt", new_name = "b/f.txt" })
---     -- "--- a/f.txt\n+++ b/f.txt\n@@ -1,3 +1,3 @@\n a\n-b\n+B\n c\n"
---
--- The script is a shortest one (Myers, in linear space) unless the texts
--- share so little that finding it would take long: after `opts.cost`
--- passes (200 unless given) a part of the work is split at the furthest
--- point reached, as GNU diff and git's xdiff do. That keeps unrelated
--- texts of 20,000 mostly distinct lines to about 100 milliseconds, at the price of a few
--- percent more changed lines than the shortest script.
---
--- A line is its bytes up to and including `\n`; a last line with no `\n`
--- differs from the same line with one, and is shown as `\ No newline at
--- end of file`. A `\r` is part of a line.

local Failure = require("cosmic.failure")

local record Diff
  --- What a line of a hunk does.
  enum Op
    --- A line both texts hold.
    "context"
    --- A line only the new text holds.
    "add"
    --- A line only the old text holds.
    "del"
  end

  --- One line of a hunk.
  record Line
    --- What the line does.
    op: Op
    --- The line's bytes without its `\n`.
    text: string
    --- True for the last line of a text that does not end in `\n`.
    no_newline?: boolean
  end
--- `text` as lines with their `\n` kept, and whether the last had none.
local function split(text: string): ({string}, boolean)
--- The integer behind each line of `a` and of `b`, equal for equal lines.
local function numbered(a: {string}, b: {string}): ({integer}, {integer})
  local next_id = 0
  local function id(line: string): integer
