local relay_address = require("cosmic.relay.address")

local NONE: {string} = {}
local NO_OWN: {{integer}} = {}

--- Whether `address` is refused on port 443 with no grants and no own
--- addresses, and the reason.
local function refused(address: string): boolean, string
  local ok, why = relay_address.check(address, 443, NONE, NO_OWN)
  return not ok, why
end

local function bytes_of(address: string): {integer}
  return assert(relay_address.parse(address))
end

local record Row
  address: string
  phrase: string
end

local function expect_refused(rows: {Row})
  for _, row in ipairs(rows) do
    local no, why = refused(row.address)
    assert(no, row.address .. " should be refused")
    assert(why:find(row.address, 1, true) == 1, why)
    assert(why:find(row.phrase, 1, true), row.address .. ": " .. why)
  end
end

local function expect_allowed(addresses: {string})
  for _, address in ipairs(addresses) do
    local ok, why = relay_address.check(address, 443, NONE, NO_OWN)
    assert(ok, address .. " should be allowed: " .. why)
    assert(why == "", why)
  end
end

local function test_each_ipv4_class_is_refused_at_both_ends_and_allowed_just_outside()
  expect_refused({
local function test_the_metadata_addresses_are_named_though_a_range_holds_them()
local function test_each_ipv6_class_is_refused_at_both_ends_and_allowed_just_outside()
local function test_an_ipv6_address_carrying_ipv4_is_refused_outright_whatever_it_carries()
local function test_the_local_use_nat64_prefix_is_refused_whatever_follows_it()
local function test_ipv4_compatible_and_translated_forms_are_refused_outright()
