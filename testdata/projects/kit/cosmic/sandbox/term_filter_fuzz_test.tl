--- Fuzz properties for [`cosmic.sandbox.term_filter`], which reads what a sandboxed
--- program wrote to its terminal: it never raises for any bytes, what it
--- passes is text and the listed sequences and nothing else -- no ESC but
--- at the start of one, no control, no C1 control in either form, valid
--- UTF-8 -- and is no longer than what it was fed, its second result is
--- one of the two query replies, feeding in pieces gives both results
--- as feeding whole does, and a stream costs what its length does.
--- `FUZZ_SEED` and `FUZZ_ITERS` pick the inputs (cosmic/fuzz.tl).

local Fuzz = require("cosmic.fuzz")
local String = require("cosmic.string")
local TermFilter = require("cosmic.sandbox.term_filter")

--- Pieces that reach each part of the filter: the introducers, the
--- parameters and finals of every class, the controls, and bytes of
--- every width and kind of UTF-8 and of its refusals.
local PIECES <const> = {
  "\27[", "\27[", "\27[", "\27[?", "\27[>", "\27]", "\27P", "\27_", "\27^", "\27X", "\27", "\27\\",
  "\27(", "\27 ", "\27c", "\27D", "\0277", "\0278", "[", "]", ";", ":", "?", ">", "<", " ", "!", "$", "\"",
  "0", "1", "2", "3", "6", "7", "12", "25", "47", "999999", "1047", "1049", "2004", "1000", "38;2;1;2;3",
  "m", "m", "H", "f", "J", "K", "A", "d", "L", "r", "h", "l", "n", "c", "s", "u", "q", "t", "R",
  "\7", "\8", "\9", "\10", "\13", "\24", "\26", "\0", "\1", "\14", "\127", "\155", "\156", "\157",
  "\u{9b}", "\u{9d}", "\u{9c}", "\u{80}", "\u{9f}", "\u{a0}", "caf\u{e9}", "\u{20ac}", "\u{1f600}",
  "\u{10ffff}", "\226\130", "\240\159\152", "\192\175", "\237\160\128", "\244\144\128\128", "\255",
  "\128", "x", "hello", "\27[1;31m", "\27[0m", "\27[?25l", "\27[?1049h", "\27[2J", "\27[H",
  "\27]52;c;aGk=\7", "\27]0;t\27\\", "\27[6n", "\27[c", "\27[0c", "\27[5n",
}

local function gen_stream(src: Fuzz.Source): string
  local parts: mut {string} = {}
  local count = 0
  while Fuzz.more(src, count, 60) do
    count = count + 1
    parts[#parts + 1] = Fuzz.pick(src, PIECES)
  end
  local text = table.concat(parts)
  if src:int(0, 3) == 0 then return Fuzz.mutate(src, text, 4) end
  return text
end


local function whole(input: string): string, string
--- bytes at a time.
local function sized(input: string, size: integer): string, string
--- The same, cut where the input's own bytes say, so a failure replays.
local function cut_by_content(input: string): string, string

local function listed_modes(numbers: string): boolean
--- most five digits.
local function sgr_holds(text: string): boolean
--- found that start with a stricter pattern, so `pattern` matches it too.
local function matched_length(seq: string, pattern: string): integer
--- valid UTF-8 and the controls that pass is left.
local function unsafe(out: string): string

local function safe_holds(input: string): boolean, string

local function split_holds(input: string): boolean, string
--- twice, would spend the property's instruction budget on it.
local function linear_holds(input: string): boolean, string
