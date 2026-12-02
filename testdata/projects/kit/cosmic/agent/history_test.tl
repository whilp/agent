--- Typed reads of sessions.db: sessions of a tree, messages by kind and words, runs and their outputs, a search
--- that leaves out history reads, the files a run changed, and pages that go on by cursor.

local History = require("cosmic.agent.history")
local Sessions = require("cosmic.agent.sessions")
local Sqlite = require("cosmic.sqlite")
local Test = require("cosmic.test")

Test.policy{}

--- A root with two children: the root asks, a child reports, the other is archived.
local function tree(): Sqlite.Handle, integer, integer, integer
  local db = assert(Sessions.open(":memory:"))
  local root = assert(Sessions.start(db, "/a", "m", 100))
  assert(Sessions.add(db, root, { role = "user", content = "split the parser work" }, "m"))
  assert(Sessions.add(db, root, { role = "assistant", content = {
    { type = "text", text = "Starting two children." },
    { type = "tool_use", id = "t1", name = "run", input = { code = "Host.session_start('lexer')" } } } }, "m"))
  assert(Sessions.output(db, root, { tool = "run", input = '{"code":"Host.session_start(\'lexer\')"}',
    text = "started #2", is_error = false, call = "t1" }))
  assert(Sessions.add(db, root, { role = "user", content = {
    { type = "tool_result", tool_use_id = "t1", content = "started #2" } } }, "m"))
  local a = assert(Sessions.start(db, "/a", "m", 200, root))
  assert(Sessions.rename(db, a, "lexer"))
  assert(Sessions.add(db, a, { role = "user", content = "write the lexer" }, "m"))
  assert(Sessions.add(db, a, { role = "assistant", content = { { type = "text", text = "We decided on a table-driven lexer." } } }, "m"))
  local out = assert(Sessions.output(db, a, { tool = "run", input = '{"code":"Host.write(\\"src/lex.tl\\", x)"}',
    text = "wrote it", is_error = false, call = "t2" }))
  assert(Sessions.changes(db, a, out, { { path = "src/lex.tl", kind = "write", lines = 40 } }))
  assert(Sessions.add(db, root, { role = "user", content = "[child #2 · lexer] the lexer is table-driven" }, "m"))
  local b = assert(Sessions.start(db, "/a", "m", 300, root))
  assert(Sessions.add(db, b, { role = "user", content = "write the grammar" }, "m"))
  assert(Sessions.archive(db, b, true))
  return db, root, a, b
end

local function test_sessions_list_a_tree_newest_first_without_the_archived()
  local db, root, a, b = tree()
  local run = History.on(db, a)
  local page = History.sessions(run)
local function test_messages_have_kinds_words_and_calls()
local function test_pages_go_on_by_cursor()
local function test_calls_search_and_changes()
local function test_requests_show_cache_usage_and_page_without_raw_request_body()
local function test_a_version_5_database_gains_typed_messages(tmp: string)
local function test_a_session_prints_as_one_line()
local function test_reads_are_of_the_asking_sessions_project_by_default()
local function test_usage_sums_requests_by_model_provider_and_day()
  local db, root, a = tree()
  local function req(session: integer, started: integer, model: string, status: integer, cost?: number,
