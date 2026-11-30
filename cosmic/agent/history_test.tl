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
  assert(#page.items == 2 and page.items[1]!.id == a and page.items[2]!.id == root, #page.items)
  local r = page.items[2]!
  assert(r.children == 2 and r.parent == nil and r.first == "split the parser work", r.first)
  assert(r.last == "Starting two children.", r.last)
  assert(page.items[1]!.name == "lexer" and page.items[1]!.parent == root)
  local all = History.sessions(run, { all = true })
  assert(#all.items == 3 and all.items[1]!.id == b)
  local kids = History.children(run)
  assert(#kids.items == 2, #kids.items)
  assert(#History.sessions(run, { name = "LEX" }).items == 1)
  assert(#History.sessions(run, { text = "table-driven", all = true }).items == 2)
  assert((History.sessions(run, { session = 0 }).items[1]!).id == a)
end

local function test_messages_have_kinds_words_and_calls()
  local db, root = tree()
  local run = History.on(db, root)
  local page = History.messages(run, { session = 0 })
  assert(#page.items == 4, #page.items)
  local kinds: mut {string} = {}
  for _, m in ipairs(page.items) do
    kinds[#kinds + 1] = m.kind
  end
  assert(table.concat(kinds, ",") == "prompt,reply,results,report", table.concat(kinds, ","))
  assert(page.items[2]!.calls == 1 and page.items[2]!.text == "Starting two children.")
  assert(page.items[1]!.at ~= nil)
  local reports = History.messages(run, { tree = 0, kind = "report" })
  assert(#reports.items == 1 and reports.items[1]!.seq == 4)
  local whole = History.message(run, 0, 2)
  assert(whole.role == "assistant" and #whole.parts == 2 and whole.parts[2]!.name == "run")
  local newest = History.messages(run, { session = 0, newest = true, limit = 1 })
  assert(newest.items[1]!.seq == 4 and newest.next ~= nil)
end

local function test_pages_go_on_by_cursor()
  local db, root = tree()
  local run = History.on(db, root)
  local seen: mut {integer} = {}
  local after: string? = nil
  repeat
    local page = History.messages(run, { tree = 0, limit = 2, after = after })
    for _, m in ipairs(page.items) do
      seen[#seen + 1] = m.seq
    end
    after = page.next
  until after == nil
  assert(#seen == 7, #seen)
end

local function test_calls_search_and_changes()
  local db, root, a = tree()
  local run = History.on(db, root)
  local calls = History.calls(run, { tree = 0 })
  assert(#calls.items == 2 and calls.items[1]!.session == a, #calls.items)
  local first = calls.items[2]!
  assert(first.seq == 2 and first.code == "Host.session_start('lexer')" and first.head == "started #2", first.code)
  local changed = History.calls(run, { path = "lex.tl" })
  assert(#changed.items == 1 and changed.items[1]!.session == a)
  local changes = History.changes(run, { path = "src/lex.tl" })
  assert(#changes.items == 1 and changes.items[1]!.lines == 40 and changes.items[1]!.kind == "write")
  local hits = History.search(run, "table-driven")
  assert(#hits.items == 2, #hits.items)
  assert(hits.items[1]!.snippet:find(">>table-driven<<", 1, true) ~= nil, hits.items[1]!.snippet)
  local said = History.search(run, "table-driven", { kind = "reply" })
  assert(#said.items == 1 and said.items[1]!.session == a)
  -- A run that read history is not found again.
  assert(Sessions.output(db, root, { tool = "run", input = '{"code":"Host.recall(\\"wrote it\\")"}',
    text = "wrote it", is_error = false, call = "t3" }))
  local outs = History.search(run, "wrote it", { kind = "output" })
  assert(#outs.items == 1 and outs.items[1]!.session == a, #outs.items)
  local ok, why = pcall(History.search, run, "ab")
  assert(not ok and tostring(why):find("3 characters", 1, true) ~= nil)
end

local function test_requests_show_cache_usage_and_page_without_raw_request_body()
  local db, root, a = tree()
  local base = { started = 123456, ms = 12, model = "m", effort = "low", max_tokens = 100,
    betas = "", system = "sys", status = 200, headers = "{}", shape = "{\"tools\":[]}" }
  local first = assert(Sessions.request(db, root, { started = base.started, ms = base.ms, model = base.model,
    effort = base.effort, max_tokens = base.max_tokens, betas = base.betas, system = base.system,
    status = base.status, headers = base.headers, shape = base.shape, seq = 2,
    input_tokens = 3, cache_read = 6, cache_write_5m = 4, cache_write_1h = 0,
    output_tokens = 2, cost = 0.25 }))
  local second = assert(Sessions.request(db, a, { started = 123500, ms = 9, model = "m", effort = "low",
    max_tokens = 100, betas = "", system = "sys", status = 200, headers = "{}", shape = "{}",
    input_tokens = 1, cache_read = 10, cache_write_5m = 0, cache_write_1h = 2 }))
  local run = History.on(db, root)
  local page = History.requests(run, { tree = 0, limit = 1 })
  local last = page.items[1]!
  assert(last.id == second and last.session == a and last.context == 13 and last.cache_write_1h == 2,
    string.format("id=%d want=%d session=%d want=%d context=%s write=%s", last.id, second, last.session, a,
      tostring(last.context), tostring(last.cache_write_1h)))
  local previous = History.requests(run, { tree = 0, limit = 1, after = page.next })
  local before = previous.items[1]!
  assert(before.id == first and before.seq == 2 and before.context == 13 and before.cache_read == 6)
  assert(before.cache_write_5m == 4 and before.cost == 0.25 and previous.next == nil)
  assert(#History.requests(run, { session = 0 }).items == 1)
end

local function test_a_version_5_database_gains_typed_messages(tmp: string)
  local path = tmp .. "/old.db"
  local db = assert(Sessions.open(path))
  local id = assert(Sessions.start(db, "/", "m", 7))
  assert(Sessions.add(db, id, { role = "user", content = "an old prompt" }, "m"))
  assert(db:exec("DROP TRIGGER messages_indexed; DROP TABLE messages_fts; DROP TABLE changes; " ..
      "ALTER TABLE messages DROP COLUMN kind; ALTER TABLE messages DROP COLUMN role; " ..
      "ALTER TABLE messages DROP COLUMN text; ALTER TABLE messages DROP COLUMN at; " ..
      "ALTER TABLE outputs DROP COLUMN at; DROP TABLE proposals; ALTER TABLE sessions DROP COLUMN config; " ..
      "DROP TRIGGER sessions_numbered; DROP INDEX sessions_by_number; ALTER TABLE sessions DROP COLUMN number; " ..
      "DROP INDEX sessions_by_project; ALTER TABLE sessions DROP COLUMN project; DROP TABLE projects; PRAGMA user_version = 5"))
  assert(db:close())
  local again = assert(Sessions.open(path))
  local run = History.on(again, id)
  local page = History.messages(run, { session = 0 })
  assert(page.items[1]!.text == "an old prompt" and page.items[1]!.kind == "prompt" and page.items[1]!.at == 7)
  assert(#History.search(run, "old prompt").items == 1)
  assert(again:close())
end

local function test_a_session_prints_as_one_line()
  local db, _, a = tree()
  local s = History.sessions(History.on(db), { session = a }).items[1]!
  assert(History.line(s) == 'home/2 lexer (child of home/1)  2 messages  $0.00  "write the lexer"', History.line(s))
  -- A query names a session by its ref as well as by its id.
  local by_ref = History.sessions(History.on(db), { session = "home/2" }).items[1]!
  assert(by_ref.id == a and by_ref.ref == "home/2", by_ref.ref)
  local ok, why = pcall(History.sessions, History.on(db), { session = "2" })
  assert(not ok and tostring(why):find("its project's key and its number", 1, true) ~= nil, tostring(why))
end

--- Each read is of the asking session's project unless it names another, every project, or a session.
local function test_reads_are_of_the_asking_sessions_project_by_default()
  local db, root, a = tree()
  local p = assert(Sessions.new_project(db, "docs", 400))
  local other = assert(Sessions.start(db, "/a", "m", 500, nil, p))
  assert(Sessions.add(db, other, { role = "user", content = "write the lexer docs" }, "m"))
  local out = assert(Sessions.output(db, other, { tool = "run", input = "{}", text = "lexer docs written", is_error = false }))
  assert(Sessions.changes(db, other, out, { { path = "doc/lex.md", kind = "write", lines = 3 } }))
  local home = History.on(db, a)
  local ids: mut {integer} = {}
  for _, s in ipairs(History.sessions(home).items) do
    ids[#ids + 1] = s.id
  end
  assert(#ids == 2 and ids[1] == a and ids[2] == root, #ids)
  assert(History.sessions(home).items[1]!.project == Sessions.HOME)
  assert(#History.sessions(home, { project = p }).items == 1)
  assert(#History.sessions(home, { everywhere = true }).items == 3)
  assert(#History.sessions(home, { session = other }).items == 1)
  local hits = History.search(home, "lexer")
  for _, h in ipairs(hits.items) do
    assert(h.session ~= other, h.session)
  end
  local far = History.search(home, "lexer docs", { everywhere = true })
  assert(#far.items == 2, #far.items)
  assert(#History.changes(home, { path = "lex.md" }).items == 0)
  assert(#History.changes(home, { path = "lex.md", project = p }).items == 1)
  assert(#History.messages(home, { text = "lexer docs" }).items == 0)
  assert(#History.messages(home, { text = "lexer docs", everywhere = true }).items == 1)
  assert(#History.calls(History.on(db, other)).items == 1)
  local projects = History.projects(History.on(db, other))
  assert(#projects == 2 and projects[1]!.name == "home" and not projects[1]!.here and projects[2]!.here)
  assert(projects[2]!.sessions == 1 and projects[1]!.sessions == 2, projects[1]!.sessions)
end

local function test_usage_sums_requests_by_model_provider_and_day()
  local db, root, a = tree()
  local function req(session: integer, started: integer, model: string, status: integer, cost?: number,
                     headers?: string)
    assert(Sessions.request(db, session, { started = started, ms = 5, model = model, effort = "low",
      max_tokens = 100, betas = "", system = "sys", status = status, headers = headers or "{}", shape = "{}",
      input_tokens = 10, output_tokens = 4, cache_read = 100, cache_write_5m = 2, cache_write_1h = 1, cost = cost }))
  end
  -- 2026-11-29 and 2026-11-30, UTC, in milliseconds.
  local d1, d2 = 1795910400 * 1000, 1795996800 * 1000
  req(root, d1 + 1000, "claude-opus-5-5", 200, 0.5)
  req(root, d1 + 2000, "claude-opus-5-5", 529)
  req(a, d2 + 1000, "openai/gpt-5", 200, 0.25,
    '{"x-ratelimit-remaining":"99","server":"x"}')
  req(a, d2 + 2000, "claude-opus-5-5", 200, 1.0,
    '{"anthropic-ratelimit-tokens-remaining":"9","anthropic-ratelimit-unified-5h-utilization":"0.4","request-id":"r"}')
  local run = History.on(db, root)
  local all = History.usage(run)
  assert(#all == 1 and all[1]!.requests == 4 and all[1]!.failed == 1, #all)
  assert(all[1]!.cost == 1.75 and all[1]!.output_tokens == 16 and all[1]!.cache_write == 12 and all[1]!.unpriced == 1)
  assert(all[1]!.first == d1 + 1000 and all[1]!.last == d2 + 2000 and all[1]!.model == nil)
  local by = History.usage(run, { by = { "provider", "model" } })
  assert(#by == 2 and by[1]!.model == "claude-opus-5-5" and by[1]!.provider == "anthropic" and by[1]!.requests == 3)
  assert(by[2]!.provider == "openrouter" and by[2]!.cost == 0.25)
  local days = History.usage(run, { by = { "day" } })
  assert(#days == 2 and days[1]!.period == "2026-11-29" and days[2]!.period == "2026-11-30" and days[2]!.cost == 1.25)
  local weeks = History.usage(run, { by = { "week" } })
  assert(#weeks == 2 and weeks[1]!.period == "2026-11-23" and weeks[2]!.period == "2026-11-30", weeks[1]!.period)
  local late = History.usage(run, { since = 1795996800, by = { "session" } })
  assert(#late == 1 and late[1]!.session == a and late[1]!.requests == 2)
  assert(#History.usage(run, { session = 0 }) == 1 and History.usage(run, { session = 0 })[1]!.requests == 2)
  local ok, why = pcall(History.usage, run, { by = { "colour" } })
  assert(not ok and tostring(why):find("not \"colour\"", 1, true) ~= nil, why)
  local limits = History.limits(run)
  assert(#limits == 2 and limits[1]!.provider == "anthropic" and limits[1]!.session == a)
  assert(limits[1]!.headers["anthropic-ratelimit-unified-5h-utilization"] == "0.4" and limits[1]!.headers["request-id"] == nil)
  assert(limits[2]!.provider == "openrouter" and limits[2]!.headers["x-ratelimit-remaining"] == "99")
end
