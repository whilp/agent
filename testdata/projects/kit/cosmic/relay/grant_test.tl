local Grant = require("cosmic.relay.grant")
local Sandbox = require("cosmic.sandbox")
local Address = require("cosmic.relay.address")

local Wire = require("cosmic.internal.relay_wire")

--- The text of a target that parses, else a failed assert naming `text`.
local function canonical(text: string): string
  local target, why = Grant.parse(text)
  assert(target ~= nil, text .. ": " .. tostring(why))
  return target.text
end

local function refused(text: string): string
  local target, why = Grant.parse(text)
  assert(target == nil, text .. " should be refused")
  assert(tostring(why) ~= "", text)
  return tostring(why)
end

local function test_canonical_forms()
  assert(canonical("API.Example.com.:443") == "api.example.com:443")
  assert(canonical("example.com:*") == "example.com:*")
  assert(canonical("*:443") == "*:443")
  assert(canonical("1.2.3.4:80") == "1.2.3.4:80")
  assert(canonical("[0:0:0:0:0:0:0:1]:80") == "[::1]:80")
  assert(canonical("[2001:DB8:0:0:1:0:0:1]:80") == "[2001:db8::1:0:0:1]:80")
  assert(canonical("[::ffff:1.2.3.4]:80") == "[::ffff:102:304]:80")
end

local function test_kinds()
  local name = assert(Grant.parse("example.com:443"))
  assert(name.kind == "name" and name.bytes == nil and name.port == 443)
  local any = assert(Grant.parse("*:*"))
  assert(any.kind == "any" and any.port == 0)
  local v6 = assert(Grant.parse("[::1]:*"))
  assert(v6.kind == "ipv6" and #assert(v6.bytes) == 16 and v6.port == 0)
  local v4 = assert(Grant.parse("10.0.0.1:1"))
  assert(v4.kind == "ipv4" and #assert(v4.bytes) == 4)
end
local function test_refuses_what_the_relay_cannot_use()
local function test_policy_refuses_at_the_connect_pointer()
local function test_every_accepted_name_is_a_request_host()
local function test_consumers_read_one_canonical_meaning()
local function test_ipv6_hosts_round_trip_through_both_readers()
local function test_unmapped_reduces_only_an_ipv4_mapped_address()
local function test_unmapped_reduces_only_an_ipv4_mapped_address()
  local function unmapped(text: string): string
