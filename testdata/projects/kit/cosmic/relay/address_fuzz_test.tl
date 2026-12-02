--- Fuzz properties for [`cosmic.relay.address`], which reads addresses out
--- of DNS responses, untrusted bytes: no text raises it; an IPv6 address
--- reads as the 16 bytes it was written from, however it is spelled; an
--- address that carries an IPv4 one is refused undecoded;
--- and a literal grant opens its address alone, and selection keeps every allowed
--- address, in order. `FUZZ_SEED` and `FUZZ_ITERS` pick the inputs
--- (cosmic/fuzz.tl).

local Fuzz = require("cosmic.fuzz")
local relay_address = require("cosmic.relay.address")
local String = require("cosmic.string")

local NONE: {string} = {}
local NO_OWN: {{integer}} = {}

--- Octets at the edges of the classes' ranges, and neighbours.
local EDGES <const>: {integer} = { 0, 1, 9, 10, 11, 15, 16, 31, 32, 63, 64, 99, 100, 101, 126, 127,
  128, 167, 168, 169, 170, 171, 172, 173, 191, 192, 197, 198, 199, 200, 202, 203, 204, 223, 224,
  239, 240, 253, 254, 255 }

local function octet(src: Fuzz.Source): integer
  if src:int(0, 3) == 0 then return src:int(0, 255) end
  return Fuzz.pick(src, EDGES)
end

local function four(src: Fuzz.Source): {integer}
  return { octet(src), octet(src), octet(src), octet(src) }
end

local function dotted(b: {integer}): string
  return table.concat(b, ".")
end

local function gen_group(src: Fuzz.Source): integer
  local kind = src:int(0, 3)
  if kind == 0 then return 0 end
  if kind == 1 then
    return Fuzz.pick(src, { 1, 0x64, 0xff9b, 0xffff, 0x2002, 0x2001, 0xfe80, 0xfd00, 0xfc00, 0xff00, 0x0db8, 0xec2, 0x254 })
  end
  return src:int(0, 0xffff)
--- case, with its last two groups as a dotted quad when `tail`.
local function render(g: {integer}, at: integer, count: integer, upper: boolean, tail: boolean): string
  end
  local function group(i: integer): integer
  end
  local function part(i: integer): string
  end
  local function list(from: integer, to: integer): string

local function gen_text(src: Fuzz.Source): string

local function fuzz_no_text_raises_the_parser_or_the_check(): Fuzz.Target
--- Sixteen bytes from eight drawn groups.
local function gen_bytes16(src: Fuzz.Source): string
--- The `at`th field of an input `gen` packed.
local function field(fields: {string}, at: integer): string

local function groups_of(bytes: string): {integer}
--- chooses.
local function spelled(bytes: string, style: string): string

local function gen_style(src: Fuzz.Source): string

local function fuzz_an_ipv6_address_reads_as_the_bytes_it_was_written_from(): Fuzz.Target
