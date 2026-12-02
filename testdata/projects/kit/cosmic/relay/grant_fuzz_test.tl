--- Fuzz properties for [`cosmic.relay.grant`], which reads the `connect`
--- targets of a policy and the hosts of requests the program sends: no text
--- raises it; a target it accepts reads again as itself; and every accepted
--- host but "*" is one the CONNECT and SOCKS readers carry unchanged.
--- `FUZZ_SEED` and `FUZZ_ITERS` pick the inputs (cosmic/fuzz.tl).

local Fuzz = require("cosmic.fuzz")
local Grant = require("cosmic.relay.grant")
local Wire = require("cosmic.internal.relay_wire")

local HOSTS <const>: {string} = { "example.com", "EXAMPLE.Com.", "a-b.c", "x1.y2.z3", "127.0.0.1",
  "1.2.3.4", "[::1]", "[2001:DB8::1]", "[0:0:0:0:0:0:0:1]", "[::ffff:1.2.3.4]", "*", "*.example.com",
  "bad_name", "-a.b", ".", "", "0177.0.0.1", "2130706433", "0x7f.1", "1.2.3.256", "a..b", "[1.2.3.4]",
  "::1", "host name", "ho\0st" }
local PORTS <const>: {string} = { "1", "80", "443", "65535", "*", "0", "65536", "080", "-1", "", "x", "4 3" }
local TOKENS <const>: {string} = { "a", "0", "1", ".", ":", "-", "_", "*", "[", "]", " ", "\0", "\r\n",
  "example", "com", "::", "ff", "256", "x" }

--- A target: a listed host and port, a mutation of one, or token soup.
local function gen_target(src: Fuzz.Source): string
  local mode = src:int(0, 3)
  if mode == 0 then return Fuzz.bytes(src, 40) end
  if mode == 1 then
    local out: mut {string} = {}
    while Fuzz.more(src, #out, 16) do out[#out + 1] = Fuzz.pick(src, TOKENS) end
    return table.concat(out)
  end
  local sample = Fuzz.pick(src, HOSTS) .. ":" .. Fuzz.pick(src, PORTS)
  if mode == 3 then sample = Fuzz.mutate(src, sample, 2) end
  return sample
end

--- A listed host with a port that reads, so that most inputs reach the readers.
local function gen_listed_target(src: Fuzz.Source): string
  local mode = src:int(0, 7)
  if mode == 0 then return gen_target(src) end
  if mode == 1 then return "*:*" end
  return Fuzz.pick(src, HOSTS) .. ":" .. Fuzz.pick(src, { "1", "80", "443", "65535", "*" })
end


local function fuzz_no_target_raises_and_an_accepted_one_reads_as_itself(): Fuzz.Target

local function fuzz_every_accepted_host_is_carried_by_both_request_readers(): Fuzz.Target
