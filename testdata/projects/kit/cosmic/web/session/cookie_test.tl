local Codec = require("cosmic.codec")
local Hash = require("cosmic.hash")
local Json = require("cosmic.json")
local Secret = require("cosmic.web.secret")
local Session = require("cosmic.web.session")
local SessionCookie = require("cosmic.web.session.cookie")

local NEW <const> = "k3Jf9Lq0Zx7Rw2Ub8Tn5Vc1Hd6Ym4Ga0Pe7Sx2Wq9Ac"
local OLD <const> = "Qp8Ws2Ed5Rf7Tg1Yh3Uj6Ik9Ol0Pm4NbXz3Lk8Mv5Rs"

--- The data a store loads for `token`, nil where it names none; a store that failed raises.
local function loaded(store: Session.Store, token: string, now: integer, cookie: string): Session.Data?
  local data, why = store:load(token, now, cookie)
  if data == nil then error(tostring(why)) end
  if data == false then return nil end
  return data
end

local function data(values: mut {string: Json.Value}): Session.Data
  return { values = values, created = 1000, expires = 2000 }
end

local function unchanged(): Session.Changes
  return { set = {}, removed = {} }
end

local function sign(store: Session.Store, values: mut {string: Json.Value}): string
  return (assert(store:save("", data(values), unchanged(), 1500, "session")))
end

local function test_a_session_round_trips_with_its_dates()
  local store = SessionCookie.store{ keys = { NEW } }
  local token = sign(store, { user = "ada", n = 7, nested = { 1, 2 } })
  local got = assert(loaded(store, token, 1500, "session"))
  assert(got.values["user"] == "ada" and got.values["n"] == 7 and got.created == 1000 and got.expires == 2000)
  assert(got.stale ~= true and not store.revocable)
  local empty = assert(loaded(store, sign(store, {}), 1500, "session"))
  assert(next(empty.values) == nil)
end

local function test_a_null_inside_an_array_or_an_object_loads_back_as_null()
local function test_flipping_any_character_of_a_token_makes_it_anonymous()
local function test_an_expired_token_is_anonymous_at_the_instant_it_expires()
local function test_a_token_under_an_old_key_verifies_and_is_marked_stale()
local function test_a_token_is_bound_to_its_cookie_name_and_context()
local function test_a_saved_session_over_the_limit_is_refused_with_the_size()
local function test_a_token_over_the_limit_is_anonymous_without_decoding_it()
--- would never write.
local function forge(key: string, body: any): string
local function test_a_correctly_signed_payload_of_the_wrong_shape_is_anonymous()
local function test_a_weak_or_missing_key_is_refused_when_the_store_is_made()
local function test_destroy_does_nothing_because_a_cookie_cannot_be_revoked()

local function nest(levels: integer): Json.Value
local function test_save_refuses_what_load_cannot_read()
local function test_the_keys_are_copied_when_the_store_is_made()
