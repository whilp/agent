local Library = require("cmd.cosmic.agent.web.library")
local Sessions = require("cosmic.agent.sessions")
local Sqlite = require("cosmic.sqlite")

--- A library over sessions.db and settings.db in `tmp`: how often sessions.db was opened is in `opens[1]`.
local function library_in(tmp: string, opens: mut {integer}): Library.Options
  return {
    sessions = function(): Sqlite.Handle?, string
      opens[1] = opens[1]! + 1
      return Sessions.open(tmp .. "/sessions.db")
    end,
    settings = function(): string?, string return tmp .. "/settings.db", "" end,
    here = "/a",
    env = function(): function(name: string): string?
      return function(_name: string): string? return nil end
    end,
  }
end

--- sessions.db is opened once for many reads; a rename made through the library shows in the next list at once,
--- and a session older than the list is read by its id.
local function test_one_handle_serves_many_reads_and_a_change_shows_at_once(tmp: string)
  local db = assert(Sessions.open(tmp .. "/sessions.db"))
  local old = assert(Sessions.start(db, "/a", "m", 0))
  for i = 1, Library.LISTED do
    local _ = assert(Sessions.start(db, "/a", "m", i))
  end
  assert(db:close())
  local opens: mut {integer} = { 0 }
  local lib = Library.new(library_in(tmp, opens))
  for _ = 1, 5 do
    assert(#assert(lib.list()) == Library.LISTED)
  end
  local newest = assert(lib.list())[1]!.id
  assert(assert(lib.rename)(newest, "tidy"))
  assert(assert(lib.list())[1]!.name == "tidy")
  local summary = assert(lib.summary)
  local one = assert(summary(old))
  assert(one.id == old and one.ref == "home/" .. tostring(one.number), one.ref)
  assert(assert(lib.find_ref)("home/1") == old)
  assert(opens[1] == 1, tostring(opens[1]))
  -- Which settings are set, never their values; one set shows at once.
  assert(lib.set("CONTEXT_TARGET", "100000"))
  assert(assert(lib.settings())["CONTEXT_TARGET"] == true)
end
