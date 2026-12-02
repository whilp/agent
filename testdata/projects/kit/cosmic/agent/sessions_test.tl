--- sessions.db: made with its schema and its owner's alone, refused when
--- it is another version or another program's, and what a request keeps.

local Fs = require("cosmic.fs")
local Sessions = require("cosmic.agent.sessions")
local Sqlite = require("cosmic.sqlite")
local Test = require("cosmic.test")

Test.policy{}

local function test_a_database_is_made_with_its_schema(tmp: string)
  local path = tmp .. "/data/sessions.db"
  local db = assert(Sessions.open(path))
  local version = assert(assert(db:rows("PRAGMA user_version"))[1])
  assert(version:integer(1) == 11)
  assert(assert(Fs.stat(path)).mode & 0x1ff == 0x180)
  assert(assert(Fs.stat(tmp .. "/data")).mode & 0x1ff == 0x1c0)
  assert(db:close())
  -- Opened again, as it is.
  local again = assert(Sessions.open(path))
  local id = assert(Sessions.start(again, "/", "m", 0))
  assert(assert(Sessions.load(again, id)).model == "m")
  assert(again:close())
end

local function test_another_version_or_program_is_refused(tmp: string)
  local other = assert(Sqlite.open(tmp .. "/other.db", { writable = true, create = true }))
  assert(other:exec("CREATE TABLE notes (text TEXT)"))
  assert(other:close())
  local db, why = Sessions.open(tmp .. "/other.db")
  assert(db == nil and why:find("another program's database", 1, true) ~= nil, why)
  local later = assert(Sqlite.open(tmp .. "/later.db", { writable = true, create = true }))
  assert(later:exec("PRAGMA user_version = 99"))
  assert(later:close())
  db, why = Sessions.open(tmp .. "/later.db")
  assert(db == nil and why:find("version 99", 1, true) ~= nil, why)
end

--- A database of version 1 gains the table kept, its sessions as they were.
local function test_a_version_1_database_gains_what_version_2_adds(tmp: string)
local function test_a_child_names_its_parent_and_is_never_the_latest()
local function test_a_session_is_named_and_its_name_let_go()
local function test_an_archived_session_is_listed_last()
local function test_a_fork_holds_all_its_session_kept()
local function test_a_session_keeps_values_by_key_within_its_limits()
local function test_a_request_keeps_its_shape_build_and_cache_miss()
local function test_a_session_reads_as_typed_messages()
local function test_a_message_sums_the_requests_that_made_it()
local function test_the_meta_session_is_the_newest_one_marked()
