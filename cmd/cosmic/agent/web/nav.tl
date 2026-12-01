--- The routes that move between sessions and show them: the session list and a session's info, a kept session's
--- view, Ctrl+1..9's slots and the steps between them, /go, a project's page and a session's own URL. Each answers
--- from the server's state; serve adds them to its routes.

local Clock = require("cosmic.clock")
local Cookies = require("cosmic.web.cookies")
local Html = require("cosmic.html")
local Htmx = require("cosmic.web.htmx")
local Lane = require("cmd.cosmic.agent.web.lane")
local Page = require("cmd.cosmic.agent.web.page")
local Request = require("cmd.cosmic.agent.web.request")
local Server = require("cmd.cosmic.agent.web.server")
local Json = require("cosmic.json")
local Lanes = require("cmd.cosmic.agent.web.lanes")
local Palette = require("cmd.cosmic.agent.web.palette")
local Stream = require("cmd.cosmic.agent.web.stream")
local Url = require("cosmic.url")
local View = require("cmd.cosmic.agent.web.view")
local ListView = require("cmd.cosmic.agent.web.view.lists")
local Web = require("cosmic.web")
local type Sessions = require("cosmic.agent.sessions")

local id_of = Lane.id_of
local page = Page.render
local prefs_of = Page.prefs_of

--- The first project's id ([`Sessions.HOME`]): the one a session the store names no project of is in.
local HOME <const> = 1

local record Nav
  --- What serve lends the routes beyond its state: its own helpers.
end

--- The order of a project's sessions for Ctrl+2..9: the ids of `rows` but the meta session's and the archived ones,
--- lowest first.
function Nav.slots(meta: integer, rows: {View.Row}): {integer}
  local seen: mut {integer: boolean} = {}
  local out: mut {integer} = {}
  for _, r in ipairs(rows) do
    if r.id ~= meta and r.kind ~= "archived" and seen[r.id] == nil then
      seen[r.id] = true
      out[#out + 1] = r.id
    end
  end
  table.sort(out)
  return out
end

--- To the page of the project `given` names (its id, or its name in any case): its meta session's, which starts
--- where it has none. A name no project has makes one, unless `found_only` (a link, not a command).
function Nav.to_project(s: Server, req: Web.Request, given: string, found_only?: boolean): Web.Response
  local wanted = given:match("^%s*(.-)%s*$") or ""
  if wanted == "" then return Request.fail("name a project: /projects lists them") end
  local p = s.directory.find_project(wanted)
  if p == 0 then
    local make = s.options.library.new_project
    if found_only == true or make == nil then
      if Htmx.partial(req) then return Request.fail("no project " .. wanted) end
      return Web.text("no project " .. wanted .. "\n", { status = 404 })
    end
    local made, why = make(wanted)
    if made == nil then return Request.fail("the project: " .. why) end
    p = made
    s.directory.forget_list()
    Lanes.ran(s, req, "/project " .. wanted .. " (made project " .. tostring(made) .. ")")
  end
  local meta = s.directory.meta_of(p)
  if meta == 0 then
    local found = s.options.found
    if found == nil then return Request.fail("this page starts no meta session") end
    local id, why = found(p)
    if id == nil then return Request.fail("the project's meta session: " .. why) end
    s.directory.forget_list()
  end
  -- A project opens on its view: its sessions, grouped, the meta session on top.
  return Request.go_to(s, req, "/p/" .. tostring(p))
end

--- A fork from a prompt: a new session that holds what came before the prompt, opened live. `given`
--- names the prompt: "turn <n>", the nth message from the person this run of the request's live session
--- showed (View's data-turn), or "<session> seq <n>", the nth message of a kept session (data-seq).
function Nav.fork_from(s: Server, req: Web.Request, given: string): Web.Response
  local fork, wake = s.options.library.fork, s.options.wake
  if fork == nil or wake == nil then return Request.fail("this page forks no session") end
  if s.root.facts.session == 0 then return Request.fail("the meta session has not started") end
  local session, seq_text = given:match("^(%d+) seq (%d+)$")
  local turn = given:match("^turn (%d+)$")
  local lane = Request.lane_of(s, req) or s.root
  local id = if session ~= nil then id_of(session) elseif turn ~= nil then lane.facts.session else nil end
  if id == nil or id == 0 then return Request.fail("name the prompt to fork from") end
  local loaded, why = s.options.library.load(id)
  if loaded == nil then return Request.fail(why) end
  local at: integer? = if seq_text ~= nil then id_of(seq_text) else nil end
  if turn ~= nil then
    -- The run showed the last of the session's messages from the person: count back from them.
    local from_person: mut {integer} = {}
    for i, one in ipairs(loaded.messages) do
      local m = Json.object_of(one)
      local blocks = if m ~= nil then Json.array_of(m["content"]) else nil end
      local first = if blocks ~= nil then Json.object_of(blocks[1]) else nil end
      if m ~= nil and m["role"] == "user" and not (first ~= nil and first["type"] == "tool_result") then
        from_person[#from_person + 1] = i
      end
    end
    local back = lane.facts.prompts - (id_of(turn) or 0)
    at = if back >= 0 then from_person[#from_person - back] else nil end
  end
  if at == nil or at < 1 or at > #loaded.messages then
    return Request.fail("that prompt is not in session #" .. tostring(id))
  end
  local made, fork_why = fork(id, at - 1, if lane.facts.session == id and lane.facts.model ~= "" then lane.facts.model else loaded.model end, 0)
  if made == nil then return Request.fail("the fork: " .. fork_why) end
  local rename = s.options.library.rename
  if rename ~= nil then local _, _ = rename(made, "fork of #" .. tostring(id)) end
  local ok, wake_why = wake(made, 0)
  if not ok then
    return Request.fail("session #" .. tostring(made) .. " did not start: " .. wake_why)
  end
  return Request.go_to(s, req, s.directory.url_of(made))
end

--- Every session as the list and detail views show it: the live ones, then the asleep ones, then the archived ones.
--- Those of project `p` alone, where it is given.
function Nav.rows(s: Server, archived_too: boolean, here: integer, p?: integer): {View.Row}
  local out: mut {View.Row} = {}
  local all, _ = s.options.library.list()
  local list: mut {Sessions.Summary} = {}
  for _, one in ipairs(all or {}) do
    if p == nil or (one.project or HOME) == p then list[#list + 1] = one end
  end
  local by: mut {integer: Sessions.Summary} = {}
  for _, one in ipairs(all or {}) do
    by[one.id] = one
  end
  local seen: mut {integer: boolean} = {}
  local can_archive = s.options.library.archive ~= nil
  local pins = s.directory.pins()
  -- The project's meta session goes on top of the list: the one its directory names, else those marked meta.
  local meta = if p ~= nil then s.directory.meta_of(p) else 0 end
  local function is_meta(id: integer, k?: Sessions.Summary): boolean
    return id == meta or (meta == 0 and k ~= nil and k.meta == true) or (p == nil and id == s.root.facts.session)
  end
  for _, lane in ipairs(s.lanes) do
    local id = lane.facts.session
    local k = by[id]
    if id > 0 and (p == nil or (if k ~= nil then k.project or HOME else s.directory.project_of(id) end) == p) then
      seen[id] = true
      out[#out + 1] = { id = id, title = Palette.called(lane.name, if k ~= nil then k.first else "" end), kind = "live", state = Lanes.state_of(lane),
        started = if k ~= nil then k.started else "" end, model = lane.facts.model, messages = if k ~= nil then k.messages else 0 end,
        cost = if k ~= nil then k.cost else 0 end, context = if k ~= nil then k.context else 0 end, first = if k ~= nil then k.first else "" end,
        parent = if k ~= nil then k.parent else nil end, can_continue = false, can_archive = false, here = id == here,
        number = if k ~= nil then k.number else nil end, ref = if k ~= nil then k.ref else nil end,
        url = s.directory.url_of(id), unread = k ~= nil and (k.last or 0) > Lanes.read_of(s, id),
        meta = is_meta(id, k), last = if k ~= nil then k.last else nil end, pinned = is_meta(id, k) or pins[id] == true }
    end
  end
  for _, one in ipairs(list) do
    if seen[one.id] == nil and (archived_too or one.archived ~= true) then
      local kind = if one.archived == true then "archived" elseif one.id ~= s.root.facts.session then "asleep" else "" end
      out[#out + 1] = { id = one.id, title = Palette.called(one.name, one.first), kind = kind, state = "", started = one.started, model = one.model,
        messages = one.messages, cost = one.cost, context = one.context, first = one.first, parent = one.parent,
        can_continue = s.options.wake ~= nil, can_archive = can_archive, here = false, url = s.directory.url_of(one.id),
        unread = (one.last or 0) > Lanes.read_of(s, one.id), number = one.number, ref = one.ref,
        meta = is_meta(one.id, one), last = one.last, pinned = is_meta(one.id, one) or pins[one.id] == true }
    end
  end
  return out
end

--- The routes of server `s`.
function Nav.routes(s: Server): {Web.Route}
  local root, files, dir = s.root, s.files, s.directory
  local function asleep(p?: integer): {Sessions.Summary} return Lanes.asleep(s, p) end
  local function first_paint(n?: integer): Page.Painted? return Stream.first_paint(s, n) end
  local function linked(html: Html.SafeHtml): Html.SafeHtml return Lanes.linked_html(s, html) end
  local function kept_paint(given: string): Page.Painted?, string
    return Stream.kept_paint(s, given)
  end
  local function ran(req: Web.Request, call: string) Lanes.ran(s, req, call) end
  local function session_rows(archived_too: boolean, here: integer, p?: integer): {View.Row}
    return Nav.rows(s, archived_too, here, p)
  end
  local function to_project(req: Web.Request, given: string, found_only?: boolean): Web.Response
    return Nav.to_project(s, req, given, found_only)
  end
  local find_ref, meta_of, project_of, session_of_path, url_of = dir.find_ref, dir.meta_of, dir.project_of, dir.session_of_path, dir.url_of
  local ui_fail, ui_html, zone_of = Request.fail, Request.html, Request.zone
  local function go_to(req: Web.Request, url: string): Web.Response
    return Request.go_to(s, req, url)
  end
  local function lane_of(req: Web.Request): Lane? return Request.lane_of(s, req) end
  local function live(n: integer): Lane? return Server.live(s, n) end
  local function request_project(req: Web.Request): integer return Request.project(s, req) end

  --- Project `p`'s view: its sessions grouped, archived ones too ([`ListView.sessions`]).
  local function project_view(req: Web.Request, p: integer): Html.SafeHtml
    return ListView.sessions(session_rows(true, 0, p), dir.project_name(p), Clock.now_ns() // 1000000000, zone_of(req),
      ListView.folds(Cookies.parse(req:header("cookie"))["agent_folds"]))
  end

  --- The landing page's view: every project, grouped as the sessions are ([`ListView.projects`]).
  local function projects_view(req: Web.Request): Html.SafeHtml
    -- Each project's live sessions, for how many work and when one last moved.
    local working: mut {integer: integer} = {}
    local last: mut {integer: integer} = {}
    local all, _ = s.options.library.list()
    for _, one in ipairs(all or {}) do
      local p, at = one.project or HOME, one.last or 0
      if at > (last[p] or 0) then last[p] = at end
    end
    for _, lane in ipairs(s.lanes) do
      local id = lane.facts.session
      local state = Lanes.state_of(lane)
      if id > 0 and (state == "working" or state == "starting") then
        local p = project_of(id)
        working[p] = (working[p] or 0) + 1
      end
    end
    local shown: mut {View.Project} = {}
    for _, one in ipairs(dir.projects()) do
      shown[#shown + 1] = { id = one.id, key = one.key, name = one.name, sessions = one.sessions, here = false,
        working = working[one.id] or 0, last = last[one.id], archived = one.archived }
    end
    return ListView.projects(shown, Clock.now_ns() // 1000000000, zone_of(req),
      ListView.folds(Cookies.parse(req:header("cookie"))["agent_folds"]))
  end

  --- The server's first meta session's own page, live: what `/` was before it listed the projects.
  local function root_page(req: Web.Request): Web.Response
    return page(files, "index.html", "text/html; charset=utf-8", nil, nil, prefs_of(req), nil, nil, first_paint())
  end

  --- The page's project's view: a fragment for htmx (what the view asks for again every few seconds), else the whole page.
  local function list_sessions(req: Web.Request): Web.Response
    local html = project_view(req, request_project(req))
    if Htmx.partial(req) then return ui_html(html) end
    return page(files, "index.html", "text/html; charset=utf-8", html, nil, prefs_of(req))
  end

  --- A session's page by its id (`given`): a live one's whole page, an asleep one's started again, a kept one read
  --- only (a fragment for htmx), or why it is not there.
  local function show_session(req: Web.Request, given: string): Web.Response
    local n = id_of(given)
    local wake = s.options.wake
    -- A whole page: a load, or htmx's swap of the page's #view (a move to the session, by HX-Location).
    local whole = not Htmx.partial(req) or req:header("hx-target") == "view"
    -- "Read it" (`?read=1`) reads it as it is kept: it does not start it again.
    local query, _ = req:query()
    local read = query ~= nil and Url.query_first(query, "read") == "1"
    if n ~= nil and wake ~= nil and live(n) == nil and whole and not read then
      -- An asleep session starts again as its page opens.
      for _, one in ipairs(asleep()) do
        if one.id == n then
          local ok, why = wake(n, root.facts.session)
          if not ok then
            return Web.text("session " .. given .. " did not start again: " .. why .. "\n", { status = 503 })
          end
          break
        end
      end
    end
    if n ~= nil and live(n) ~= nil and whole then
      return page(files, "index.html", "text/html; charset=utf-8", nil, n, prefs_of(req), nil, nil, first_paint(n))
    end
    local painted, why = kept_paint(given)
    if painted == nil then
      -- No such session (an old link, a store made afresh): the whole page still, its line and its keys, with
      -- why and the way back; a 404, so a script still sees it is not there.
      local list = ListView.fn_sessions(session_rows(false, root.facts.session), Clock.now_ns() // 1000000000, zone_of(req))
      local shown = linked(ListView.missing(given, why, list))
      if not whole then return ui_html(shown) end
      return page(files, "index.html", "text/html; charset=utf-8", shown, nil, prefs_of(req), 404)
    end
    -- A kept session is a page as a live one is ([`Stream.kept_paint`]): asked for into another part of the page (a
    -- row, a link), it is a move to its page.
    if not whole then return go_to(req, url_of(n or 0)) end
    return page(files, "index.html", "text/html; charset=utf-8", nil, nil, prefs_of(req), nil, nil, painted)
  end

  return {
    -- The landing page: the projects, over the first meta session's page, so the line talks to it. A whole page for
    -- a load or htmx's swap of #view; the list alone for its own refresh (/ui/projects).
    Web.get("/", function(req: Web.Request): Web.Response
      return page(files, "index.html", "text/html; charset=utf-8", linked(projects_view(req)), nil, prefs_of(req))
    end),
    Web.get("/ui/projects", function(req: Web.Request): Web.Response
      local html = projects_view(req)
      if Htmx.partial(req) then return ui_html(html) end
      return page(files, "index.html", "text/html; charset=utf-8", html, nil, prefs_of(req))
    end),
    Web.get("/ui/sessions", list_sessions),
    Web.get("/list", list_sessions),
    Web.get("/ui/info/:id", function(req: Web.Request): Web.Response
      local n = id_of(req.params["id"])
      for _, r in ipairs(session_rows(true, (lane_of(req) or root).facts.session)) do
        if r.id == n then return ui_html(ListView.info(r)) end
      end
      return ui_fail("no such session")
    end),
    Web.get("/info/:id", function(req: Web.Request): Web.Response
      local n = id_of(req.params["id"])
      for _, r in ipairs(session_rows(true, root.facts.session)) do
        if r.id == n then
          local html = ListView.info(r)
          if Htmx.partial(req) then return ui_html(html) end
          return page(files, "index.html", "text/html; charset=utf-8", html, nil, prefs_of(req))
        end
      end
      return Web.text("no such session\n", { status = 404 })
    end),
    -- The composer bar's back button: from a session, to its project's view; from a project's view, to the projects.
    Web.get("/ui/back", function(req: Web.Request): Web.Response
      local at = (req:header("hx-current-url") or ""):gsub("^https?://[^/]+", ""):gsub("[?#].*$", "")
      if at:match("^/p/") ~= nil or at == "/list" then return go_to(req, "/") end
      return go_to(req, "/p/" .. tostring(request_project(req)))
    end),
    Web.get("/ui/past/:id", function(req: Web.Request): Web.Response
      local given = req.params["id"] or ""
      if given == "0" then return ui_html(Html.escape("")) end
      local n = id_of(given)
      local painted, why = kept_paint(given)
      if painted == nil or n == nil then return ui_fail(why) end
      return go_to(req, url_of(n) .. "?read=1")
    end),
    -- To a live session's own page, as a whole page: its events are another stream.
    -- Ctrl+1 to Ctrl+9 on the page, within the project of the session it shows (its path in `at`): slot 1 is the
    -- project's meta session, and slot n the (n-1)th lowest-numbered of its other sessions not archived. A slot with
    -- no session is a 204, so the page stays where it is; so is the slot of the session the page already shows, so
    -- Ctrl+1 on the meta session neither reloads nor scrolls.
    Web.get("/slot/:n", function(req: Web.Request): Web.Response
      local n = id_of(req.params["n"])
      if n == nil or n < 1 then return Web.empty(204) end
      local query, _ = req:query()
      local at = if query ~= nil then Url.query_first(query, "at") else nil end
      local shown = session_of_path(at) or root.facts.session
      local p = project_of(shown)
      local meta = meta_of(p)
      if n == 1 then
        -- From the list of projects ("/"), the first meta session's own page.
        if meta == 0 or (at ~= nil and at ~= "/" and shown == meta) then
          return Web.empty(204)
        end
        return go_to(req, url_of(meta))
      end
      local ids: mut {integer} = {}
      for _, id in ipairs(Nav.slots(meta, session_rows(false, meta, p))) do
        ids[#ids + 1] = id
      end
      local id = ids[n - 1]
      if id == nil or (at ~= nil and shown == id) then return Web.empty(204) end
      ran(req, "/go " .. tostring(id))
      return go_to(req, url_of(id))
    end),
    -- The session before or after the one the page shows (its path in `at`), in Ctrl+1..9's order, wrapping round:
    -- the keys that step through the project's sessions. One session alone is a 204.
    Web.get("/step/:way", function(req: Web.Request): Web.Response
      local way = req.params["way"]
      if way ~= "before" and way ~= "after" then return Web.empty(404) end
      local query, _ = req:query()
      local at = if query ~= nil then Url.query_first(query, "at") else nil end
      local shown = session_of_path(at) or root.facts.session
      local p = project_of(shown)
      local meta = meta_of(p)
      local ids: mut {integer} = {}
      if meta > 0 then ids[1] = meta end
      for _, id in ipairs(Nav.slots(meta, session_rows(false, meta, p))) do
        ids[#ids + 1] = id
      end
      if #ids < 2 then return Web.empty(204) end
      local here = 1
      for i, id in ipairs(ids) do
        if id == shown then here = i end
      end
      local to = if way == "after" then here % #ids + 1 else (here - 2) % #ids + 1 end
      local id = ids[to]!
      ran(req, "/go " .. tostring(id))
      return go_to(req, url_of(id))
    end),
    Web.get("/ui/go/:id", function(req: Web.Request): Web.Response
      local given = req.params["id"] or ""
      local n = id_of(given)
      local target = if n ~= nil then url_of(n) else "/s/" .. given end
      ran(req, "/go " .. given)
      return go_to(req, target)
    end),
    -- A project's page: its view, its sessions grouped, over its meta session's page (started where it has none
    -- yet, woken where asleep), so the line talks to the meta session. `id` is the project's id, key or name.
    Web.get("/p/:id", function(req: Web.Request): Web.Response
      local given = req.params["id"] or ""
      local whole = not Htmx.partial(req) or req:header("hx-target") == "view"
      local p = dir.find_project(given)
      if not whole or p == 0 or meta_of(p) == 0 then return to_project(req, given, true) end
      local meta = meta_of(p)
      local wake = s.options.wake
      if meta ~= root.facts.session and live(meta) == nil and wake ~= nil then
        local ok, why = wake(meta, root.facts.session)
        if not ok then
          return Web.text("the meta session of project " .. given .. " did not start again: " .. why .. "\n", { status = 503 })
        end
      end
      local html = linked(project_view(req, p))
      local n: integer? = if meta ~= root.facts.session and live(meta) ~= nil then meta else nil end
      local lane = live(meta)
      return page(files, "index.html", "text/html; charset=utf-8", html, n, prefs_of(req), nil, nil, nil,
        if lane ~= nil then Lanes.header_html(s, lane) else nil end)
    end),
    -- A session's own URL: a live child's page, or a kept session's, the whole page with it shown, or for htmx the
    -- kept view alone.
    Web.get("/s/:id", function(req: Web.Request): Web.Response
      local given = req.params["id"] or ""
      local n = id_of(given)
      if n ~= nil and n == root.facts.session and not Htmx.partial(req) and url_of(n) ~= "/s/" .. given then
        return Web.redirect(url_of(n))
      end
      if n ~= nil and n == root.facts.session then return root_page(req) end
      -- A page loaded by its id goes to its address by ref, the one the page shows.
      if n ~= nil and not Htmx.partial(req) and url_of(n) ~= "/s/" .. given then
        return Web.redirect(url_of(n))
      end
      return show_session(req, given)
    end),
    Web.get("/s/:key/:n", function(req: Web.Request): Web.Response
      local id = find_ref((req.params["key"] or "") .. "/" .. (req.params["n"] or ""))
      if id == nil then
        return show_session(req, (req.params["key"] or "") .. "/" .. (req.params["n"] or ""))
      end
      if id == root.facts.session then return root_page(req) end
      return show_session(req, tostring(id))
    end),
  }
end

return Nav
