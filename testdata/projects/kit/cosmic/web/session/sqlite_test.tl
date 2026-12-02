local Codec = require("cosmic.codec")
local Hash = require("cosmic.hash")
local Json = require("cosmic.json")
local Session = require("cosmic.web.session")
local SessionCookie = require("cosmic.web.session.cookie")
local SessionSqlite = require("cosmic.web.session.sqlite")
local Sqlite = require("cosmic.sqlite")
local Web = require("cosmic.web")

--- The info [`SessionSqlite.info`] gives, or false where `token` names
--- no live session; fails the test on a Failure.
--- The token a store saves under, nil where the save failed.
local function kept_by(store: Session.Store, previous: string, data: Session.Data, changes: Session.Changes,
                       now: integer, cookie: string): string?
  local token, _ = store:save(previous, data, changes, now, cookie)
  return token
end

--- The data a store loads for `token`, nil where it names none; a store that failed raises.
local function loaded(store: Session.Store, token: string, now: integer, cookie: string): Session.Data?
  local data, why = store:load(token, now, cookie)
  if data == nil then error(tostring(why)) end
  if data == false then return nil end
  return data
end

local function info_or_false(store: Session.Store, token: string, now: integer): SessionSqlite.Info | false
  local info, why = SessionSqlite.info(store, token, now)
  assert(info ~= nil, tostring(why))
  return info
end

--- The info of the live session `token` names; fails the test where there is none.
local function live_info(store: Session.Store, token: string, now: integer): SessionSqlite.Info
  local info = info_or_false(store, token, now)
  assert(info ~= false, "no live session")
  return info
end

--- A client acting as a browser on an https page, which sends the Secure
--- session cookie back.
local function browser(app: Web.App): Web.TestClient

local function open(opts?: SessionSqlite.Options): Session.Store, Sqlite.Handle

local function fresh(values: mut {string: Json.Value}, expires?: integer): Session.Data

local function changed(set: mut {string: Json.Value}): Session.Changes
--- Saves a new session holding `values` at time 100 and returns its id.
local function create(store: Session.Store, values: mut {string: Json.Value}, expires?: integer): string

local function count(db: Sqlite.Handle): integer
local function test_a_new_session_gets_a_256_bit_id_and_the_table_holds_only_its_hash()
local function test_load_answers_the_data_and_nothing_for_unknown_or_malformed_ids()
local function test_a_null_inside_an_array_or_an_object_loads_back_as_null()
local function test_a_session_past_its_expiry_is_as_good_as_absent()
local function test_two_requests_that_changed_different_keys_both_land()
local function test_removed_keys_and_clear_are_applied_to_what_is_stored()
local function test_regenerate_changes_the_id_keeps_the_data_and_removes_the_old_row()
local function test_a_session_revoked_during_a_request_is_not_revived_with_what_it_saw()
local function test_destroy_revokes_one_id_and_ignores_junk()
local function test_destroy_subject_signs_a_user_out_everywhere()
local function test_the_subject_survives_later_saves_and_a_regeneration()
