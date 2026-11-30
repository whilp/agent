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
  local path = tmp .. "/old.db"
  local db = assert(Sessions.open(path))
  local id = assert(Sessions.start(db, "/", "m", 0))
  assert(db:exec("DROP TRIGGER messages_indexed; DROP TABLE messages_fts; DROP TABLE changes; " ..
      "ALTER TABLE messages DROP COLUMN kind; ALTER TABLE messages DROP COLUMN role; " ..
      "ALTER TABLE messages DROP COLUMN text; ALTER TABLE messages DROP COLUMN at; ALTER TABLE outputs DROP COLUMN at; " ..
      "DROP TRIGGER sessions_numbered; DROP INDEX sessions_by_number; ALTER TABLE sessions DROP COLUMN number; " ..
      "DROP INDEX sessions_by_project; ALTER TABLE sessions DROP COLUMN project; DROP TABLE projects; " ..
      "DROP TABLE proposals; DROP TABLE kept; ALTER TABLE sessions DROP COLUMN config; ALTER TABLE sessions DROP COLUMN parent; ALTER TABLE sessions DROP COLUMN archived; ALTER TABLE sessions DROP COLUMN name; PRAGMA user_version = 1"))
  assert(db:close())
  local again = assert(Sessions.open(path))
  assert(assert(assert(again:rows("PRAGMA user_version"))[1]):integer(1) == 11)
  assert(assert(Sessions.load(again, id)).model == "m")
  assert(Sessions.keep(again, id, "k", "1"))
  assert(again:close())
end

--- A child session names its parent, and the newest session to go on with is never a child.
local function test_a_child_names_its_parent_and_is_never_the_latest()
  local db = assert(Sessions.open(":memory:"))
  local root = assert(Sessions.start(db, "/a", "m", 0))
  assert(Sessions.add(db, root, { role = "user", content = "root" }, "m"))
  local child = assert(Sessions.start(db, "/a", "m", 1, root))
  assert(Sessions.add(db, child, { role = "user", content = "child" }, "m"))
  assert(Sessions.latest(db, "/a") == root)
  local list = assert(Sessions.list(db, "/a", 10))
  assert(#list == 2 and list[1].id == child and list[1].parent == root and list[2].parent == nil)
  assert(db:close())
end

--- A session's name is trimmed, held to its most, and let go when blank.
local function test_a_session_is_named_and_its_name_let_go()
  local db = assert(Sessions.open(":memory:"))
  local a = assert(Sessions.start(db, "/a", "m", 0))
  assert(Sessions.rename(db, a, "  fix  the\nbuild "))
  assert(assert(Sessions.list(db, "/a", 1))[1]!.name == "fix the build")
  local ok, why = Sessions.rename(db, a, string.rep("x", Sessions.MAX_NAME + 1))
  assert(not ok and why:find("at most", 1, true) ~= nil, why)
  assert(Sessions.rename(db, a, " "))
  assert(assert(Sessions.list(db, "/a", 1))[1]!.name == nil)
  assert(db:close())
end

--- An archived session is listed after the rest, and comes back where it is unarchived.
local function test_an_archived_session_is_listed_last()
  local db = assert(Sessions.open(":memory:"))
  local a = assert(Sessions.start(db, "/a", "m", 0))
  local b = assert(Sessions.start(db, "/a", "m", 1))
  assert(Sessions.archive(db, b, true))
  local list = assert(Sessions.list(db, "/a", 10))
  local first, second = assert(list[1]), assert(list[2])
  assert(first.id == a and second.id == b and second.archived == true and first.archived == false)
  assert(Sessions.archive(db, b, false))
  assert(assert(Sessions.list(db, "/a", 10))[1]!.id == b)
  local ok, why = Sessions.archive(db, 99, true)
  assert(not ok and why == "no session 99", why)
  assert(db:close())
end

--- What a session keeps under a key is its own, in place of what was there, let go with no value, and held to 256KB a
--- key and 1MB a session.
local function test_a_fork_holds_all_its_session_kept()
  local db = assert(Sessions.open(":memory:"))
  local a = assert(Sessions.start(db, "/a", "m", 0))
  assert(Sessions.add(db, a, { role = "user", content = "hi" }, "m"))
  assert(Sessions.output(db, a, { tool = "run", input = "{}", text = "out", is_error = false, call = "c1" }))
  assert(Sessions.keep(db, a, "k", "[1]"))
  assert(Sessions.mark(db, a, 0, false))
  local b = assert(Sessions.fork(db, a, "/b", "n", 1))
  local loaded = assert(Sessions.load(db, b))
  assert(#loaded.messages == 1 and loaded.model == "n" and not loaded.ended)
  local answer = assert(Sessions.answer(db, b, "c1"))
  assert(answer.text == "out" and not answer.is_error)
  assert(Sessions.kept(db, b, "k") == "[1]")
  -- The fork's own changes stay in the fork.
  assert(Sessions.keep(db, b, "k", "[2]"))
  assert(Sessions.kept(db, a, "k") == "[1]")
  local none, none_why = Sessions.fork(db, 999, "/c", "m", 2)
  assert(none == nil and none_why:find("no session 999", 1, true) ~= nil, none_why)
  -- A fork from a prompt: the messages before it, no outputs, its last turn ended, a child of the one given.
  assert(Sessions.add(db, a, { role = "assistant", content = "hello" }, "m"))
  assert(Sessions.add(db, a, { role = "user", content = "again" }, "m"))
  local c = assert(Sessions.fork(db, a, "/a", "m", 3, 2, a))
  local cut = assert(Sessions.load(db, c))
  assert(#cut.messages == 2 and cut.ended, tostring(#cut.messages))
  assert(Sessions.answer(db, c, "c1") == nil and Sessions.kept(db, c, "k") == "[1]")
  local rows = assert(db:rows("SELECT parent FROM sessions WHERE id = ?1", { { integer = c } }))
  assert(rows[1]!:integer(1) == a)
end

local function test_a_session_keeps_values_by_key_within_its_limits()
  local db = assert(Sessions.open(":memory:"))
  local a = assert(Sessions.start(db, "/", "m", 0))
  local b = assert(Sessions.start(db, "/", "m", 0))
  assert(Sessions.keep(db, a, "k", "[1]") and Sessions.keep(db, a, "k", "[2]") and Sessions.keep(db, b, "k", "3"))
  assert(Sessions.kept(db, a, "k") == "[2]" and Sessions.kept(db, b, "k") == "3")
  local none, none_why = Sessions.kept(db, a, "other")
  assert(none == nil and none_why == "")
  assert(Sessions.keep(db, a, "k"))
  assert(Sessions.kept(db, a, "k") == nil)
  local big, big_why = Sessions.keep(db, a, "big", string.rep("x", 256 * 1024 + 1))
  assert(not big and big_why:find("more than the 256KB a key holds", 1, true) ~= nil, big_why)
  local chunk = string.rep("y", 200 * 1024)
  for i = 1, 5 do
    assert(Sessions.keep(db, a, "part" .. tostring(i), chunk))
  end
  local over, over_why = Sessions.keep(db, a, "part6", chunk)
  assert(not over and over_why:find("past the 1MB it may keep", 1, true) ~= nil, over_why)
  assert(Sessions.kept(db, a, "part6") == nil)
  -- Put again in place of itself, a value counts once.
  assert(Sessions.keep(db, a, "part5", chunk))
  -- Keys count too: what is left is less than a value of its size, once its key is counted.
  local left = 1024 * 1024 - 5 * (#"part1" + #chunk)
  local keyed, keyed_why = Sessions.keep(db, a, "x", string.rep("z", left))
  assert(not keyed and keyed_why:find("past the 1MB", 1, true) ~= nil, keyed_why)
  assert(Sessions.keep(db, a, "x", string.rep("z", left - 1)))
  assert(db:close())
end

local function test_a_request_keeps_its_shape_build_and_cache_miss()
  local db = assert(Sessions.open(":memory:"))
  local id = assert(Sessions.start(db, "/", "m", 0))
  assert(Sessions.request(db, id, { started = 0, ms = 0, model = "m", effort = "low", max_tokens = 1, betas = "",
    system = "s", status = 200, headers = "{}", shape = '{"a":1}', build = "b" }))
  local stored = assert(db:rows("SELECT (SELECT body FROM shapes WHERE id = shape), build FROM requests"))
  assert(assert(stored[1]):text(1) == '{"a":1}' and assert(stored[1]):text(2) == "b")
  -- Why the cache missed is read from the reply; a reply not JSON reads as none.
  assert(Sessions.request(db, id, { started = 0, ms = 0, model = "m", effort = "low", max_tokens = 1, betas = "",
    system = "s", status = 200, headers = "{}", shape = "{}", reply = 'data: {"cut' }))
  assert(Sessions.request(db, id, { started = 0, ms = 0, model = "m", effort = "low", max_tokens = 1, betas = "",
    system = "s", status = 200, headers = "{}", shape = "{}",
    reply = '{"id":"msg_9","diagnostics":{"cache_miss_reason":{"type":"tools_changed","cache_missed_input_tokens":5}}}' }))
  local misses = assert(db:rows("SELECT cache_miss, cache_missed FROM requests ORDER BY id"))
  assert(#misses == 3 and assert(misses[2]):is_null(1) and assert(misses[3]):text(1) == "tools_changed")
  assert(assert(misses[3]):integer(2) == 5)
  assert(Sessions.last_reply(db, id) == "msg_9")
  assert(db:close())
end

--- A session reads as typed messages: text, thinking, tool calls and results, each reply with its cost.
local function test_a_session_reads_as_typed_messages()
  local db = assert(Sessions.open(":memory:"))
  local id = assert(Sessions.start(db, "/w", "m", 0))
  assert(Sessions.add(db, id, { role = "user", content = "hi" }, "m"))
  assert(Sessions.add(db, id, { role = "assistant", content = {
    { type = "thinking", thinking = "hm" }, { type = "text", text = "ok" },
    { type = "tool_use", id = "c1", name = "run", input = { code = "1" } } } }, "m"))
  assert(Sessions.add(db, id, { role = "user", content = {
    { type = "tool_result", tool_use_id = "c1", content = "out", is_error = true } } }, "m"))
  assert(Sessions.add(db, id, { role = "assistant", content = { { type = "text", text = "done" } } }, "m"))
  assert(Sessions.request(db, id, { seq = 2, started = 0, ms = 7, model = "m", effort = "low", max_tokens = 1,
    betas = "", system = "s", status = 200, headers = "{}", shape = "{}", input_tokens = 3, output_tokens = 4,
    cache_read = 5, cost = 0.25 }))
  assert(Sessions.request(db, id, { seq = 4, started = 0, ms = 1, model = "m", effort = "low", max_tokens = 1,
    betas = "", system = "s", status = 200, headers = "{}", shape = "{}" }))
  local h = assert(Sessions.read(db, id))
  assert(h.cwd == "/w" and h.model == "m" and #h.messages == 4 and h.cost == 0.25)
  local first = assert(h.messages[1])
  assert(first.role == "user" and #first.parts == 1 and assert(first.parts[1]).text == "hi" and first.usage == nil)
  local second = assert(h.messages[2])
  local kinds: mut {string} = {}
  for _, p in ipairs(second.parts) do
    table.insert(kinds, p.kind)
  end
  assert(table.concat(kinds, ",") == "thinking,text,tool_use")
  local call = assert(second.parts[3])
  assert(call.name == "run" and call.call == "c1" and call.input == '{"code":"1"}')
  local usage = assert(second.usage)
  assert(usage.ms == 7 and usage.input_tokens == 3 and usage.output_tokens == 4 and usage.cache_read == 5)
  assert(usage.cost == 0.25)
  local result = assert(assert(h.messages[3]).parts[1])
  assert(result.kind == "tool_result" and result.text == "out" and result.is_error == true and result.call == "c1")
  assert(assert(assert(h.messages[4]).usage).cost == nil)
  local none, why = Sessions.read(db, 99)
  assert(none == nil and why:find("no session 99", 1, true) ~= nil, why)
  assert(db:close())
end

--- A reply asked for again adds to its message's usage, and the session's cost counts every request.
local function test_a_message_sums_the_requests_that_made_it()
  local db = assert(Sessions.open(":memory:"))
  local id = assert(Sessions.start(db, "/", "m", 0))
  assert(Sessions.add(db, id, { role = "assistant", content = "x" }, "m"))
  for _ = 1, 2 do
    assert(Sessions.request(db, id, { seq = 1, started = 0, ms = 5, model = "m", effort = "low", max_tokens = 1,
      betas = "", system = "s", status = 200, headers = "{}", shape = "{}", input_tokens = 2, output_tokens = 3,
      cost = 0.5 }))
  end
  local h = assert(Sessions.read(db, id))
  local usage = assert(assert(h.messages[1]).usage)
  assert(usage.ms == 10 and usage.input_tokens == 4 and usage.output_tokens == 6 and usage.cost == 1.0)
  assert(h.cost == 1.0)
  assert(db:close())
end

--- A directory's meta session is the newest not archived whose config's role is "meta".
local function test_the_meta_session_is_the_newest_one_marked()
  local db = assert(Sessions.open(":memory:"))
  local a = assert(Sessions.start(db, "/a", "m", 0))
  local none, why = Sessions.meta(db, "/a")
  assert(none == nil and why == "", why)
  assert(Sessions.set_config(db, a, { role = Sessions.META }))
  local b = assert(Sessions.start(db, "/a", "m", 1))
  assert(Sessions.meta(db, "/a") == a)
  assert(Sessions.set_config(db, b, { role = Sessions.META }))
  assert(Sessions.meta(db, "/a") == b)
  assert(Sessions.archive(db, b, true))
  assert(Sessions.meta(db, "/a") == a)
  assert(Sessions.meta(db, "/b") == nil)
  assert(db:close())
end

--- A cleared session keeps its number, name and config, and its messages go to a new archived session.
local function test_a_cleared_session_keeps_its_number_and_moves_its_messages()
  local db = assert(Sessions.open(":memory:"))
  local a = assert(Sessions.start(db, "/a", "m", 0))
  assert(Sessions.add(db, a, { role = "user", content = "needle in here" }, "m"))
  assert(Sessions.output(db, a, { tool = "run", input = "{}", text = "out", is_error = false, call = "c1" }))
  assert(Sessions.rename(db, a, "work"))
  assert(Sessions.set_config(db, a, { role = Sessions.META }))
  assert(Sessions.keep(db, a, "k", "[1]"))
  local into = assert(Sessions.clear(db, a, 5))
  assert(#assert(Sessions.load(db, a)).messages == 0)
  assert(#assert(Sessions.load(db, into)).messages == 1)
  assert(Sessions.answer(db, a, "c1") == nil and assert(Sessions.answer(db, into, "c1")).text == "out")
  assert(Sessions.kept(db, a, "k") == "[1]" and Sessions.meta(db, "/a") == a)
  local list = assert(Sessions.list(db, "/a", 10))
  assert(list[1]!.id == a and list[1]!.name == "work" and list[2]!.id == into and list[2]!.archived == true)
  assert(list[2]!.name == "cleared from #" .. tostring(a))
  local hits = assert(db:rows("SELECT session FROM messages_fts WHERE text MATCH 'needle'", {}))
  assert(#hits == 1 and hits[1]!:integer(1) == into)
  -- The next message is the first of the session again.
  assert(Sessions.add(db, a, { role = "user", content = "fresh" }, "m"))
  local rows = assert(db:rows("SELECT seq FROM messages WHERE session = ?1", { { integer = a } }))
  assert(#rows == 1 and rows[1]!:integer(1) == 1)
  local _, miss = Sessions.clear(db, 99, 0)
  assert(miss:find("no session 99", 1, true) ~= nil, miss)
  assert(db:close())
end

local function test_a_proposal_is_kept_until_it_is_resolved()
  local db = assert(Sessions.open(":memory:"))
  local root = assert(Sessions.start(db, "/", "m", 0))
  local child = assert(Sessions.start(db, "/", "m", 1, root))
  local change = assert(Sessions.propose(db, root, "change", child, "", '{"network":true}', "it needs to fetch", 5))
  local new = assert(Sessions.propose(db, root, "new", nil, "fix it", '{"sandbox":"read"}', "", 6))
  local pending = assert(Sessions.proposals(db, "pending"))
  assert(#pending == 2 and pending[1]!.id == change and pending[1]!.target == child and pending[2]!.task == "fix it")
  assert(assert(Sessions.resolve(db, change, "approved", "")))
  assert(#assert(Sessions.proposals(db, "pending")) == 1)
  local again, why = Sessions.resolve(db, change, "denied", "")
  assert(not again and why:find("no pending proposal", 1, true) ~= nil, why)
  assert(assert(Sessions.proposal(db, change)).status == "approved")
  local _, bad = Sessions.propose(db, root, "change", nil, "", "{}", "", 0)
  assert(bad:find("names its session", 1, true) ~= nil, bad)
  local restart = assert(Sessions.propose(db, child, "restart", nil, "", "{}", "a new release is in", 7))
  assert(assert(Sessions.proposal(db, restart)).kind == "restart")
  local _, odd = Sessions.propose(db, root, "reboot", nil, "", "{}", "", 0)
  assert(odd:find("a restart", 1, true) ~= nil, odd)
  local _, miss = Sessions.proposal(db, 99)
  assert(miss:find("no proposal 99", 1, true) ~= nil, miss)
  assert(new > change)
  assert(db:close())
end

--- A project holds the sessions made in it: a fork and a cleared session's messages stay in it, each project has its
--- own meta session, and the first, "home", holds the sessions of a database made before projects.
local function test_a_project_scopes_its_sessions_and_its_meta_session()
  local db = assert(Sessions.open(":memory:"))
  local home = assert(Sessions.start(db, "/a", "m", 0))
  assert(Sessions.project(db, home) == Sessions.HOME)
  local p = assert(Sessions.new_project(db, "  web   ui ", 5))
  local _, same = Sessions.new_project(db, "WEB UI", 6)
  assert(same:find("already", 1, true) ~= nil, same)
  local _, blank = Sessions.new_project(db, "  ", 6)
  assert(blank:find("has a name", 1, true) ~= nil, blank)
  assert(Sessions.find_project(db, "web ui") == p)
  assert(Sessions.find_project(db, tostring(p)) == p)
  assert(Sessions.find_project(db, "home") == Sessions.HOME)
  assert(Sessions.find_project(db, "nope") == nil)
  local a = assert(Sessions.start(db, "/a", "m", 1, nil, p))
  assert(Sessions.project(db, a) == p)
  local forked = assert(Sessions.fork(db, a, "/a", "m", 2))
  assert(Sessions.project(db, forked) == p)
  local into = assert(Sessions.clear(db, a, 3))
  assert(Sessions.project(db, into) == p)
  assert(Sessions.set_config(db, home, { role = Sessions.META }))
  assert(Sessions.meta(db, "/a") == home)
  assert(Sessions.meta(db, "/a", p) == nil)
  assert(Sessions.set_config(db, a, { role = Sessions.META }))
  assert(Sessions.meta(db, "/a", p) == a)
  assert(Sessions.meta(db, "/a") == home)
  local listed = assert(Sessions.projects(db, "/a"))
  assert(#listed == 2 and listed[1].id == Sessions.HOME and listed[1].name == "home" and listed[1].sessions == 1)
  assert(listed[2].name == "web ui" and listed[2].sessions == 2, tostring(listed[2].sessions))
  local rows = assert(Sessions.list(db, "/a", 10))
  for _, r in ipairs(rows) do
    assert(r.project == (if r.id == home then Sessions.HOME else p end))
  end
  assert(Sessions.rename_project(db, p, "web"))
  assert(Sessions.find_project(db, "web") == p)
  local _, stays = Sessions.archive_project(db, Sessions.HOME, true)
  assert(stays:find("stays", 1, true) ~= nil, stays)
  assert(Sessions.archive_project(db, p, true))
  assert(#assert(Sessions.projects(db, "/a")) == 1)
  assert(#assert(Sessions.projects(db, "/a", true)) == 2)
  assert(db:close())
end

--- Each project numbers its sessions from 1 in the order they were made, the meta session (made first) 1.
local function test_each_project_numbers_its_sessions_from_one()
  local db = assert(Sessions.open(":memory:"))
  local home_meta = assert(Sessions.start(db, "/a", "m", 0))
  local home_two = assert(Sessions.start(db, "/a", "m", 0))
  local p = assert(Sessions.new_project(db, "web", 0))
  local web_meta = assert(Sessions.start(db, "/a", "m", 0, nil, p))
  local home_fork = assert(Sessions.fork(db, home_two, "/a", "m", 0))
  local web_three = assert(Sessions.start(db, "/a", "m", 0, nil, p))
  local numbers: mut {integer: integer} = {}
  for _, one in ipairs((assert(Sessions.list(db, "/a", 10)))) do
    numbers[one.id] = one.number or 0
  end
  assert(numbers[home_meta] == 1 and numbers[home_two] == 2 and numbers[home_fork] == 3, tostring(numbers[home_fork]))
  assert(numbers[web_meta] == 1 and numbers[web_three] == 2, tostring(numbers[web_three]))
  assert(db:close())
end

local function test_a_session_is_named_by_its_ref_which_a_rename_keeps()
  local db = assert(Sessions.open(":memory:"))
  local home_meta = assert(Sessions.start(db, "/a", "m", 0))
  local p = assert(Sessions.new_project(db, "Web App!", 0))
  local web_meta = assert(Sessions.start(db, "/a", "m", 0, nil, p))
  local web_two = assert(Sessions.start(db, "/a", "m", 0, nil, p))
  assert(Sessions.ref(db, home_meta) == "home/1" and Sessions.ref(db, web_meta) == "web-app/1")
  assert(Sessions.find_ref(db, "web-app/2") == web_two and Sessions.find_ref(db, "Web-App/1") == web_meta)
  local none, why = Sessions.find_ref(db, "web-app/9")
  assert(none == nil and why == "no session web-app/9", why)
  -- A rename keeps the key, so a ref written before still names its session.
  assert(Sessions.rename_project(db, p, "site"))
  assert(Sessions.ref(db, web_two) == "web-app/2" and Sessions.find_project(db, "web-app") == p)
  -- A name whose key another project has gets its id after it; a name with no letters gets "p" and its id.
  local again = assert(Sessions.new_project(db, "web app", 0))
  local blank = assert(Sessions.new_project(db, "42", 0))
  local keys: mut {integer: string} = {}
  for _, one in ipairs((assert(Sessions.projects(db, "/a")))) do
    keys[one.id] = one.key
  end
  assert(keys[1] == "home" and keys[again] == "web-app-" .. tostring(again) and keys[blank] == "p-42", keys[blank])
  for _, one in ipairs((assert(Sessions.list(db, "/a", 10)))) do
    assert(one.ref == Sessions.ref(db, one.id), one.ref)
  end
  assert(db:close())
end

--- A session older than a list holds is still summed up by its id, and only in its own directory.
local function test_a_session_past_the_list_is_summed_up_by_its_id()
  local db = assert(Sessions.open(":memory:"))
  local old = assert(Sessions.start(db, "/a", "m", 0))
  assert(Sessions.rename(db, old, "first"))
  local _ = assert(Sessions.start(db, "/a", "m", 1))
  local list = assert(Sessions.list(db, "/a", 1))
  assert(#list == 1 and list[1]!.id ~= old)
  local one = assert(Sessions.summary(db, "/a", old))
  assert(one.id == old and one.name == "first" and one.ref == Sessions.ref(db, old), one.ref)
  local none, why = Sessions.summary(db, "/b", old)
  assert(none == nil and why == "", why)
  assert(db:close())
end

--- A summary's start is UTC, as its record says, whatever the host's zone.
local function test_a_summary_starts_in_utc()
  local db = assert(Sessions.open(":memory:"))
  local id = assert(Sessions.start(db, "/a", "m", 86400 + 3600))
  local one = assert(Sessions.summary(db, "/a", id))
  assert(one.started == "1970-01-02 01:00:00", one.started)
  assert(db:close())
end
