--- What the page of `cosmic agent serve` records about itself, so it can be seen and improved: the
--- events the page sends in batches (clicks, keys, timings, errors), the server's own (requests, the
--- rpc children's life, the time a turn takes), and a summary of them for a page and a person.
---
--- They are kept in events.db, a file of its own beside sessions.db and settings.db: sessions.db
--- is the session's, and a reader of it (a snippet's history call) must not meet this. One table,
--- `events`:
---
---     ts       Unix time in milliseconds
---     src      `ui` (the page) or `server`
---     page     the page's own random id, which ties a visit's events together
---     kind     what sort of event: click, key, open, close, kb, req, perf, picker, reply, turn, rpc, error ...
---     name     what it was about: an element's name, a route, a timing's name
---     ms       how long it took, where it is a timing (else NULL)
---     session  the agent session the page showed, where it showed one
---     data     more facts, a JSON object (at most 1 KiB), or NULL
---
--- Nothing leaves the machine. No text a person typed is kept: a field's content never, a search's
--- length only. Events older than [`Events.KEEP_DAYS`] days are dropped as the file opens.
--- @public

local Clock = require("cosmic.clock")
local type Failure = require("cosmic.failure")
local Html = require("cosmic.html")
local Json = require("cosmic.json")
local Sqlite = require("cosmic.sqlite")
local View = require("cmd.cosmic.agent.web.view")
local Assets = require("cosmic.web.assets")
local Htmx = require("cosmic.web.htmx")
local Page = require("cmd.cosmic.agent.web.page")
local Url = require("cosmic.url")
local Web = require("cosmic.web")
local String = require("cosmic.string")

local record Events
  --- What the server lends the routes ([`Events.routes`]).
  record Deps
    --- Where events are kept, where this server keeps them, and the page's files.
    store?: Events.Store
    files: Assets.Source
    --- The origins a page of this server's sends from.
    origins: {string}
    not_from_page: function(what: string): Web.Response
    ui_html: function(body: string): Web.Response
  end
  --- One event, as it is kept.
  record Event
    ts: integer
    src: string
    page: string
    kind: string
    name: string
    ms: number?
    session: integer?
    data: string?
  end

  --- What the events of one name took: how many, and the middle, the slow end and the worst, in ms.
  record Timing
    src: string
    kind: string
    name: string
    mut count: integer
    mut p50: number
    mut p95: number
    mut max: number
  end

  --- How often something was done.
  record Count
    kind: string
    name: string
    count: integer
  end

  --- What the page shows of the events since `since`.
  record Summary
    since: integer
    mut events: integer
    mut pages: integer
    timings: mut {Events.Timing}
    counts: mut {Events.Count}
    problems: mut {Events.Event}
  end

  --- Where events are kept, and the buffer in front of it. Written by [`Events.record`].
  record Store
    db: Sqlite.Handle
    mut buffer: mut {Events.Event}
    --- Where a server event is also written, as one JSON line: nil for none.
    say?: function(line: string)
  end

  --- Days an event is kept.
  KEEP_DAYS: integer
  --- The most bytes of a batch the page sends, events in it, and bytes of one event's data.
  MAX_BODY: integer
  MAX_EVENTS: integer
  MAX_DATA: integer
  --- The days the summary covers.
  WINDOW_DAYS: integer
end

Events.KEEP_DAYS = 30
Events.MAX_BODY = 64 * 1024
Events.MAX_EVENTS = 200
Events.MAX_DATA = 1024
Events.WINDOW_DAYS = 7

local FLUSH_AT <const> = 64
local DAY_MS <const> = 86400 * 1000

--- The schema, one step a version ([`Sqlite.Handle.migrate`]).
local SCHEMA <const> = [[
CREATE TABLE events (
  id INTEGER PRIMARY KEY,
  ts INTEGER NOT NULL,
  src TEXT NOT NULL,
  page TEXT NOT NULL,
  kind TEXT NOT NULL,
  name TEXT NOT NULL,
  ms REAL,
  session INTEGER,
  data TEXT
);
CREATE INDEX events_ts ON events (ts);
CREATE INDEX events_kind ON events (kind, name, ts);
]]

--- The kinds that are trouble: the summary lists the latest of them.
local PROBLEMS <const>: {string: boolean} = { error = true, reject = true, csp = true, rpc_exit = true, boot = true }

--- Milliseconds since the Unix epoch, now.
function Events.now_ms(): integer
  return Clock.now_ns() // 1000000
end

--- The store at `path` (made, its owner's alone), or in memory where `path` is nil (a test's). Nil and why.
function Events.open(path?: string, say?: function(line: string)): Events.Store?, string
  local opened: Sqlite.Handle? = nil
  local why: Failure? = nil
  if path == nil then
    opened, why = Sqlite.memory()
  else
    local Fs = require("cosmic.fs")
    local made, made_why = Fs.mkdirs(Fs.dirname(path), 0x1c0)
    if not made then return nil, "events: " .. tostring(made_why) end
    opened, why = Sqlite.open(path, { writable = true, create = true })
  end
  if opened == nil then return nil, "events: " .. tostring(why) end
  local db = opened
  if path ~= nil then
    local Fs = require("cosmic.fs")
    local held, held_why = Fs.chmod(path, 0x180)
    if not held then
      local _, _ = db:close()
      return nil, "events: " .. path .. ": " .. tostring(held_why)
    end
    -- The page's batches and the server's own writes are small and many: write-ahead keeps each cheap.
    local _, _ = db:wal()
  end
  local migrated, migrate_why = db:migrate({ SCHEMA })
  if migrated == nil then
    local _, _ = db:close()
    return nil, "events: " .. tostring(migrate_why)
  end
  local _, _ = db:run("DELETE FROM events WHERE ts < ?1", { Events.now_ms() - Events.KEEP_DAYS * DAY_MS })
  return { db = db, buffer = {}, say = say }, ""
end

--- Writes what is buffered. True, or false and why (the buffer is kept for the next try, to a limit).
function Events.flush(store: Events.Store): boolean, string
  local pending = store.buffer
  if #pending == 0 then return true, "" end
  local done, why = store.db:transact(function(): (true) | (nil, Failure)
    for _, e in ipairs(pending) do
      local ms: Sqlite.Param = Sqlite.NULL
      if e.ms ~= nil then ms = e.ms end
      local session: Sqlite.Param = Sqlite.NULL
      if e.session ~= nil then session = e.session end
      local data: Sqlite.Param = Sqlite.NULL
      if e.data ~= nil then data = e.data end
      local ok, bad = store.db:run(
        "INSERT INTO events (ts, src, page, kind, name, ms, session, data) VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8)",
        { e.ts, e.src, e.page, e.kind, e.name, ms, session, data })
      if ok == nil then return nil, bad end
    end
    return true
  end)
  if done == nil then
    if #pending > 2000 then store.buffer = {} end
    return false, tostring(why)
  end
  store.buffer = {}
  return true, ""
end

--- The route of a path: what names a thing (a session's number, a picture's hash) is `:id` or `:sha`, and a
--- query string is gone (it may hold what was searched for).
function Events.route(path: string): string
  local bare = path:match("^([^?#]*)") or path
  bare = bare:gsub("^https?://[^/]*", "")
  local parts: mut {string} = {}
  for piece in bare:gmatch("[^/]+") do
    if piece:match("^%d+$") ~= nil then
      parts[#parts + 1] = ":id"
    elseif #piece >= 20 and piece:match("^[%w_-]+$") ~= nil then
      parts[#parts + 1] = ":sha"
    else
      parts[#parts + 1] = piece
    end
  end
  return "/" .. table.concat(parts, "/")
end

local function clean(text: string, limit: integer): string
  local one = text:gsub("[%c]+", " ")
  if #one > limit then one = View.cut(one, limit) end
  return one
end

--- `v` as JSON, null for nil.
local function nullable(v?: number): Json.Value
  if v == nil then return Json.null end
  return v
end

--- The JSON text `text` as a value, null for nil or what is not JSON.
local function decoded(text?: string): Json.Value
  if text == nil then return Json.null end
  local v, _ = Json.decode(text)
  if v == nil then return Json.null end
  return v
end

--- Keeps one event, and for a server's, also writes it as a JSON line to `store.say`. The buffer is written
--- once it holds 64, and by [`Events.flush`]. Over-long names and kinds are cut.
function Events.record(store: Events.Store, e: Events.Event)
  local event: Events.Event = { ts = e.ts, src = e.src, page = e.page, kind = clean(e.kind, 24), name = clean(e.name, 100),
    ms = e.ms, session = e.session, data = e.data }
  store.buffer[#store.buffer + 1] = event
  local say = store.say
  if say ~= nil and (event.src == "server" or PROBLEMS[event.kind] == true) then
    local line, _ = Json.encode({ ts = event.ts, src = event.src, kind = event.kind, name = event.name,
      ms = nullable(event.ms), session = nullable(event.session), data = decoded(event.data) })
    if line ~= nil then say("log " .. line) end
  end
  if #store.buffer >= FLUSH_AT then
    local _, _ = Events.flush(store)
  end
end

--- A server event, now: `ms` for a timing, `data` an object of more facts.
function Events.note(store: Events.Store?, kind: string, name: string, ms?: number, session?: integer, data?: {string: Json.Value})
  if store == nil then return end
  local text: string? = nil
  if data ~= nil then
    local encoded, _ = Json.encode(data)
    if encoded ~= nil and #encoded <= Events.MAX_DATA then text = encoded end
  end
  Events.record(store, { ts = Events.now_ms(), src = "server", page = "", kind = kind, name = name, ms = ms,
    session = session, data = text })
end

--- Runs `fn`, and keeps what it raises as an `error` event named `name` (of `session` where given) in place of
--- raising it on: a task of serve that raises would stop every other ([`Poll.run`] raises a task's error again), so
--- each line serve reads and each task it starts for one runs so. Whether `fn` returned.
function Events.guarded(store: Events.Store?, name: string, session: integer?, fn: function()): boolean
  local ok, raised = pcall(fn)
  if ok then return true end
  local why = tostring(raised)
  Events.note(store, "error", name, nil, session, { why = why })
  return false
end

local function safe_page(given?: Json.Value): string
  local text = Json.string_of(given)
  if text == nil or text:match("^[%w_-]+$") == nil or #text > 32 then return "" end
  return text
end

--- Keeps a batch the page sent: `body` is `{"page": id, "session": n, "events": [{"t": ms, "k": kind, "n": name,
--- "ms": ms, "d": {...}}]}`. A well-formed event is kept; what is not (a bad kind, too much) is let go with the rest
--- kept. The count kept, or nil and why (the whole batch is refused).
function Events.ingest(store: Events.Store, body: string): integer?, string
  if #body > Events.MAX_BODY then return nil, "that batch is too long" end
  local object, why = Json.decode_object(body)
  if object == nil then return nil, "not a JSON object: " .. tostring(why) end
  local list = Json.array_of(object["events"])
  if list == nil then return nil, "no events" end
  local page = safe_page(object["page"])
  local session = Json.integer_of(object["session"])
  local now = Events.now_ms()
  local kept = 0
  for i, one in ipairs(list) do
    if i > Events.MAX_EVENTS then break end
    local e = Json.object_of(one)
    local kind = if e ~= nil then Json.string_of(e["k"]) else nil end
    local name = if e ~= nil then Json.string_of(e["n"]) else nil end
    if e ~= nil and kind ~= nil and name ~= nil and kind:match("^[%w_.:-]+$") ~= nil and #kind > 0 then
      local at = Json.integer_of(e["t"])
      -- A clock that is far out (a phone's) is not believed: the server's time stands.
      if at == nil or at < now - DAY_MS or at > now + 60000 then at = now end
      local ms = Json.number_of(e["ms"])
      if ms ~= nil and (ms < 0 or ms > 3600 * 1000 * 24) then ms = nil end
      local data: string? = nil
      local d = Json.object_of(e["d"])
      if d ~= nil then
        local encoded, _ = Json.encode(d)
        if encoded ~= nil and #encoded <= Events.MAX_DATA then data = encoded end
      end
      if kind == "req" then
        name = name:gsub("^(%u+) (.*)$", function(verb: string, path: string): string
          return verb .. " " .. Events.route(path)
        end)
      end
      Events.record(store, { ts = at, src = "ui", page = page, kind = kind, name = name, ms = ms, session = session, data = data })
      kept = kept + 1
    end
  end
  return kept, ""
end

--- The value at fraction `p` of the sorted `values`.
local function percentile(values: {number}, p: number): number
  local n = #values
  if n == 0 then return 0 end
  local at = math.max(1, math.min(n, math.ceil(p * n)))
  return values[at] or 0
end

local function event_of(row: Sqlite.Row): Events.Event
  local session: integer? = nil
  if not row:is_null(7) then session = row:integer(7) end
  local ms: number? = nil
  if not row:is_null(6) then ms = row:number(6) end
  return { ts = row:integer(1), src = row:text(2), page = row:text(3), kind = row:text(4), name = row:text(5), ms = ms,
    session = session, data = row:as_text(8) }
end

local COLUMNS <const> = "ts, src, page, kind, name, ms, session, data"

--- The latest `limit` events, newest first, as the columns of [`Events.Event`] (a filter on `kind` where given).
function Events.recent(store: Events.Store, limit: integer, kind?: string): {Events.Event}
  local _, _ = Events.flush(store)
  local wanted: Sqlite.Param = Sqlite.NULL
  if kind ~= nil then wanted = kind end
  local rows, _ = store.db:rows("SELECT " .. COLUMNS .. " FROM events WHERE (?1 IS NULL OR kind = ?1) ORDER BY id DESC LIMIT ?2",
    { wanted, math.max(1, math.min(limit, 1000)) })
  local out: mut {Events.Event} = {}
  for _, row in ipairs(rows or {}) do
    out[#out + 1] = event_of(row)
  end
  return out
end

--- What the last [`Events.WINDOW_DAYS`] days hold.
function Events.summary(store: Events.Store): Events.Summary
  local _, _ = Events.flush(store)
  local since = Events.now_ms() - Events.WINDOW_DAYS * DAY_MS
  local out: Events.Summary = { since = since, events = 0, pages = 0, timings = {}, counts = {}, problems = {} }
  local total, _ = store.db:one("SELECT COUNT(*), COUNT(DISTINCT NULLIF(page, '')) FROM events WHERE ts >= ?1", { since })
  if total ~= nil then
    out.events, out.pages = total:integer(1), total:integer(2)
  end
  -- Each timing's values in order, a group at a time.
  local rows, _ = store.db:rows("SELECT src, kind, name, ms FROM events WHERE ms IS NOT NULL AND ts >= ?1 " ..
      "ORDER BY src, kind, name, ms LIMIT 50000", { since })
  local group: Events.Timing? = nil
  local values: mut {number} = {}
  local function close()
    local g = group
    if g == nil then return end
    g.count = #values
    g.p50, g.p95, g.max = percentile(values, 0.5), percentile(values, 0.95), values[#values] or 0
    out.timings[#out.timings + 1] = g
  end
  for _, row in ipairs(rows or {}) do
    local src, kind, name = row:text(1), row:text(2), row:text(3)
    local g = group
    if g == nil or g.src ~= src or g.kind ~= kind or g.name ~= name then
      close()
      group = { src = src, kind = kind, name = name, count = 0, p50 = 0, p95 = 0, max = 0 }
      values = {}
    end
    local v = row:number(4)
    values[#values + 1] = v
  end
  close()
  -- The slowest first, where it matters (the 95th percentile).
  table.sort(out.timings, function(a: Events.Timing, b: Events.Timing): boolean
    if a.p95 ~= b.p95 then return a.p95 > b.p95 end
    return a.name < b.name
  end)
  local counted, _ = store.db:rows("SELECT kind, name, COUNT(*) FROM events WHERE ms IS NULL AND src = 'ui' AND ts >= ?1 " ..
      "AND kind NOT IN ('error', 'reject', 'csp', 'view', 'vis') GROUP BY kind, name ORDER BY COUNT(*) DESC, name LIMIT 30", { since })
  for _, row in ipairs(counted or {}) do
    local c: Events.Count = { kind = row:text(1), name = row:text(2), count = row:integer(3) }
    out.counts[#out.counts + 1] = c
  end
  local bad, _ = store.db:rows("SELECT " .. COLUMNS .. " FROM events WHERE kind IN ('error', 'reject', 'csp', 'rpc_exit') " ..
      "AND ts >= ?1 ORDER BY id DESC LIMIT 25", { since })
  for _, row in ipairs(bad or {}) do
    local e = event_of(row)
    out.problems[#out.problems + 1] = e
  end
  return out
end

local function esc(text: string): string
  return Html.raw(View.escape(text))
end

local function ms_text(ms: number): string
  if ms >= 1000 then return string.format("%.1f s", ms / 1000) end
  if ms >= 10 then return string.format("%d ms", math.floor(ms + 0.5)) end
  return string.format("%.1f ms", ms)
end

--- A time, as the hour and minute of the day (UTC), for a list of what just happened.
local function clock_text(ts: integer): string
  local seconds = ts // 1000
  return string.format("%02d:%02d:%02d", (seconds // 3600) % 24, (seconds // 60) % 60, seconds % 60)
end

--- The summary as the fragment of the page (and a page of its own): the timings, the most used, the trouble.
function Events.html(s: Events.Summary): string
  local out: mut {string} = {}
  out[#out + 1] = '<div class="note" id="pastbar">events ' ..
    '<button type="button" class="flat" hx-get="/ui/past/0" hx-target="#past" hx-swap="innerHTML" hx-push-url="/">Live session</button></div>'
  out[#out + 1] = '<div class="evstats" data-a="off"><p class="smeta">' ..
    esc(String.counted(s.events, "event") .. " from " .. String.counted(s.pages, "page visit") .. " in the last " ..
        String.counted(Events.WINDOW_DAYS, "day")) .. "</p>"
  out[#out + 1] = "<h3>Timings</h3>"
  if #s.timings == 0 then
    out[#out + 1] = '<p class="smeta">none yet</p>'
  else
    out[#out + 1] = '<div class="slist">'
    for _, t in ipairs(s.timings) do
      out[#out + 1] = '<div class="srow"><span class="stitle"><b>' .. esc(t.src) .. "</b> " .. esc(t.kind .. " " .. t.name) ..
        '</span><span class="smeta">' .. esc("p50 " .. ms_text(t.p50) .. " · p95 " .. ms_text(t.p95) .. " · max " .. ms_text(t.max) ..
            " · " .. tostring(t.count) .. "×") .. "</span></div>"
    end
    out[#out + 1] = "</div>"
  end
  out[#out + 1] = "<h3>Most used</h3>"
  if #s.counts == 0 then
    out[#out + 1] = '<p class="smeta">none yet</p>'
  else
    out[#out + 1] = '<div class="slist">'
    for _, c in ipairs(s.counts) do
      out[#out + 1] = '<div class="srow"><span class="stitle">' .. esc(c.kind .. " " .. c.name) .. '</span><span class="smeta">' ..
        tostring(c.count) .. "×</span></div>"
    end
    out[#out + 1] = "</div>"
  end
  out[#out + 1] = "<h3>Trouble</h3>"
  if #s.problems == 0 then
    out[#out + 1] = '<p class="smeta">none</p>'
  else
    out[#out + 1] = '<div class="slist">'
    for _, p in ipairs(s.problems) do
      out[#out + 1] = '<div class="srow"><span class="stitle"><b>' .. esc(p.src) .. "</b> " .. esc(p.kind .. " " .. p.name) ..
        '</span><span class="smeta">' .. esc(clock_text(p.ts) .. " UTC" .. (if p.data ~= nil then " · " .. p.data else "" end)) .. "</span></div>"
    end
    out[#out + 1] = "</div>"
  end
  out[#out + 1] = "</div>"
  return table.concat(out)
end

--- The events as JSON, newest first, for a person's script (`curl .../events/recent.json`).
function Events.json(events: {Events.Event}): string
  local list: mut {Json.Value} = {}
  for _, e in ipairs(events) do
    list[#list + 1] = { ts = e.ts, src = e.src, page = e.page, kind = e.kind, name = e.name, ms = nullable(e.ms),
      session = nullable(e.session), data = decoded(e.data) }
  end
  return Json.encode({ events = Json.array(list) }) or '{"events":[]}'
end

--- The routes of the page's events: its batches in, and what they say out (a page, and JSON for a script).
function Events.routes(d: Events.Deps): {Web.Route}
  local store, files, not_from_page, ui_html = d.store, d.files, d.not_from_page, d.ui_html
  local page, prefs_of = Page.render, Page.prefs_of
  local function allowed(from: string): boolean
    for _, one in ipairs(d.origins) do
      if from == one then return true end
    end
    return false
  end
  return {
    -- The page's events, in batches: on the cookie and the Origin alone, as a beacon (sent as the page is hidden)
    -- carries no header of the page's.
    Web.post("/events/batch", function(req: Web.Request): Web.Response
      local from = req:header("origin")
      if from == nil or not allowed(from) then
        return not_from_page("an event")
      end
      if store == nil then return Web.empty(204) end
      local body, _ = req:text()
      if body == nil then return Web.text("no body\n", { status = 400 }) end
      local _, why = Events.ingest(store, body)
      if why ~= "" then
        return Web.text(why .. "\n", { status = if #body > Events.MAX_BODY then 413 else 400 end })
      end
      return Web.empty(204)
    end),
    -- What the events say: the timings, what is used most, the latest trouble.
    Web.get("/events/view", function(req: Web.Request): Web.Response
      if store == nil then return Web.text("this server keeps no events\n", { status = 404 }) end
      local html = Events.html(Events.summary(store))
      if Htmx.partial(req) then return ui_html(html) end
      return page(files, "index.html", "text/html; charset=utf-8", html, nil, prefs_of(req))
    end),
    -- The latest events as JSON (`?n=` how many, at most 1000; `?kind=` one kind), for a script.
    Web.get("/events/recent.json", function(req: Web.Request): Web.Response
      if store == nil then return Web.text("this server keeps no events\n", { status = 404 }) end
      local query, _ = req:query()
      local n = if query ~= nil then math.tointeger(tonumber(Url.query_first(query, "n") or "")) else nil end
      local kind = if query ~= nil then Url.query_first(query, "kind") else nil end
      return Web.text(Events.json(Events.recent(store, n or 200, kind)),
        { headers = { ["content-type"] = "application/json", ["cache-control"] = "no-store" } })
    end),
  }
end

return Events
