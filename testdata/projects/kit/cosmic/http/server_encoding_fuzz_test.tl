--- Fuzz properties for [`Server.encoding`], which reads the
--- Accept-Encoding header any client sends: it is total over any bytes;
--- and for a header drawn from well-formed elements it returns what a
--- reading of RFC 9110 section 12.5.3 written apart from the module
--- says. `FUZZ_SEED` and `FUZZ_ITERS` pick the inputs (cosmic/fuzz.tl).

local Fuzz = require("cosmic.fuzz")
local Server = require("cosmic.http.server")

local NAMES <const> = { "zstd", "gzip", "identity", "*", "br", "deflate", "ZSTD", "GzIp", "x-gzip", "Identity" }
local WEIGHTS <const> = { "", "", "", ";q=0", ";q=1", ";q=0.5", ";q=0.001", ";q=0.000", ";q=1.000",
  ";Q=0.9", "; q=0.2", ";q=0.", ";q=1." }
local SPACES <const> = { "", "", " ", "\t", "  " }

--- The elements of a header, each a coding or `*` and maybe a weight,
--- with spaces round it; the property joins them with commas.
local function gen_header(src: Fuzz.Source): string
  local fields: mut {string} = {}
  while Fuzz.more(src, #fields, 5) do
    fields[#fields + 1] = Fuzz.pick(src, SPACES) .. Fuzz.pick(src, NAMES) .. Fuzz.pick(src, SPACES) ..
      Fuzz.pick(src, WEIGHTS) .. Fuzz.pick(src, SPACES)
  end
  return Fuzz.pack(fields)
end

--- The weight of an element's `weight` text in thousandths.
local function thousandths(text: string): integer
  if text == "" then return 1000 end
  local digits = text:match("=([%d.]+)$")
  assert(digits, "the generator writes a q=")
  local whole, fraction = digits:match("^(%d)%.?(%d*)$")
  assert(whole and fraction, "the generator writes a qvalue")
  return (math.tointeger(tonumber(whole)) or 0) * 1000 +
    (math.tointeger(tonumber((fraction .. "00"):sub(1, 3))) or 0)
end

-- A result is a coding offered, "identity" or nil, whatever the bytes.
local function fuzz_encoding_is_total_over_any_header(): Fuzz.Target
  return Fuzz.target({
    name = "http encoding total",
-- acceptable or identity is named with a weight above every coding's.
local function fuzz_encoding_follows_the_weights(): Fuzz.Target
      end
      local function weight_of(coding: string): integer
