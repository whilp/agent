--- Fuzz properties for the cookie parsers, which read a header and a
--- `Set-Cookie` line a peer chose: neither raises, [`Cookies.parse`] keeps
--- to its limits and invents no name, and what [`Cookies.format`] writes is
--- read back by both.

local Cookies = require("cosmic.web.cookies")
local Fuzz = require("cosmic.fuzz")

--- Characters that make a header interesting.
local PIECES <const>: {string} = { "a", "b", "sid", "=", ";", ",", " ", "\t", '"', "1", "x y", "%41", "é", "\0",
  "\r", "Path=/", "Secure", "; ", ", ", "==" }

local function gen_header(src: Fuzz.Source): string
  local parts: mut {string} = {}
  while Fuzz.more(src, #parts, 24) do
    if src:int(0, 4) == 0 then
      parts[#parts + 1] = Fuzz.bytes(src, 8)
    else
      parts[#parts + 1] = Fuzz.pick(src, PIECES)
    end
  end
  return table.concat(parts)
end

local TOKEN <const>: {string} = { "a", "sid", "__Host-id", "__Secure-x", "A-b_c", "n1" }
local VALUE <const>: {string} = { "", "v", "abc123", "a=b", "%41%42", "Zm9v.YmFy", "~!#$&'()*+-./:<=>?@[]^_`{|}" }

local function fuzz_parse_never_raises_and_keeps_to_its_limits(): Fuzz.Target
  return Fuzz.target({
    name = "cookies parse",
    gen = gen_header,
    requires = { "some", "none" },
    shares = { some = 0.2, none = 0.05 },
    check = function(input: string): boolean, string
      local got = Cookies.parse(input)
      local n = 0
      for name, value in pairs(got) do
        n = n + 1
        if name == "" or name:find("[;=]") ~= nil then return false, ("name %q"):format(name) end
        if value:find(";") then

local function fuzz_what_format_writes_is_read_back_by_both_parsers(): Fuzz.Target
      local line, _ = Cookies.format(name, value, {

local function fuzz_parse_set_cookie_never_raises(): Fuzz.Target
