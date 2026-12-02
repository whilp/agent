--- Regular expressions with Perl's syntax on an engine that never
--- backtracks: one search takes a time linear in the text for every
--- pattern, so no pattern can make a search take exponential time.
---
--- - [`Regex.compile`] makes a [`Regex.Pattern`] of a pattern, or a
---   [`Failure`] that names the byte of the pattern at fault.
--- - [`Pattern.test`], [`Pattern.find`] and [`Pattern.find_all`] search.
--- - [`Pattern.replace`], [`Pattern.replace_with`] and [`Pattern.split`]
---   change or cut a text at its matches.
--- - [`Regex.escape`] makes a pattern that matches a text as it is.
---
---     local date = Regex.compile([[(?<year>\d{4})-(?<month>\d\d)]])!
---     local m = date:find("due 2026-11")!
---     assert(m:group("year") == "2026" and m.start == 5)
---
--- The syntax is RE2's, which is Perl's without the parts that need
--- backtracking: there are no backreferences (`\1`), no lookaround
--- (`(?=`, `(?<=`), no atomic groups and no possessive repeats. A pattern
--- that uses one is refused at compile time, with a message that says so.
---
--- - Characters: a literal, `.`, `\n` `\t` `\r` `\f` `\v` `\a` `\0`,
---   `\xHH`, `\x{H...}`, and `\` before any punctuation for itself.
--- - Classes: `[abc]`, `[^a-z]`, `[[:alpha:]]` (the POSIX names), and
---   `\d` `\w` `\s` with `\D` `\W` `\S` for what they lack; these and the
---   POSIX names are ASCII only.
--- - Repeats: `*` `+` `?` `{n}` `{n,}` `{n,m}` (m at most 1000), each
---   lazy with a `?` after it. A `{` that does not start a repeat is
---   itself.
--- - Groups: `(...)` captures, `(?<name>...)` and `(?P<name>...)` capture
---   by name, `(?:...)` does not capture, `(?#...)` is a comment.
--- - Anchors: `^` `$` (the text's ends, or a line's under `m`), `\A`
---   `\z` (always the text's), `\b` `\B` (an ASCII word's edge).
--- - Flags: `i` (case-insensitive), `m` (`^` and `$` at lines), `s` (`.`
---   matches a newline), `x` (white space and `#` comments are ignored),
---   given to [`Regex.compile`] or in the pattern as `(?i)` or
---   `(?i-s:...)`.
---
--- A match is the leftmost one, and of those the one Perl would find: the
--- first alternative that matches, a greedy repeat as long as it can be,
--- and a turn of a repeat that matches empty ends it (`(|a)*` finds "" in
local Failure = require("cosmic.failure")
local type raw_regex = require("cosmic.internal.regex")
local raw = require("cosmic.internal.regex")
--- offsets `exec` returned, or nil where it took no part.
local function group_text(subject: string, groups: {integer}, n: integer): string?
      error("regex: the pattern has no group " .. tostring(which), 3)
--- `group_count` groups and their numbers by name, `names`.
local function pieces_of(template: string, names: {string: integer}, group_count: integer): {Piece}
      if braced == "" then error("regex: ${} in a template names no group", 3) end
        error("regex: a $ in a template starts $$, $n, ${n}, $name or ${name}", 3)
        error("regex: the template names group " .. name .. ", which the pattern does not have", 3)
