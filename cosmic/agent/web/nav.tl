--- The routes that move between sessions and show them: the session list and a session's info, a kept session's
--- view, Ctrl+1..9's slots and the steps between them, /go, a project's page and a session's own URL. Each answers
--- through what the server lends it ([`Nav.Deps`]); serve adds them to its routes.

local Assets = require("cosmic.web.assets")
local Clock = require("cosmic.clock")
local Htmx = require("cosmic.web.htmx")
local Lane = require("cosmic.agent.web.lane")
local Page = require("cosmic.agent.web.page")
local Url = require("cosmic.url")
local View = require("cosmic.agent.web.view")
local Web = require("cosmic.web")
local type Sessions = require("cosmic.agent.sessions")
local type Time = require("cosmic.time")

local id_of = Lane.id_of
local page = Page.render
local prefs_of = Page.prefs_of

local record Nav
  --- What the server lends the routes.
  record Deps
    --- The meta session's lane, and the page's files.
    root: Lane
    files: Assets.Source
    --- Starts an asleep session again, where the server can.
    wake?: function(id: integer, parent: integer): boolean, string
    --- The server's own helpers, as serve has them.
    asleep: function(p?: integer): {Sessions.Summary}
    find_ref: function(given: string): integer?
    --- A live session's page as it first paints, its log in it ([`Page.Painted`]).
    first_paint: function(n?: integer): Page.Painted?
    go_to: function(req: Web.Request, url: string): Web.Response
    lane_of: function(req: Web.Request): Lane?
    --- HTML with its session links made ([`View.link_sessions`]).
    linked: function(html: string): string
    live: function(n: integer): Lane?
    meta_of: function(p: integer): integer
    past_view: function(given: string): string?, string
    project_of: function(id: integer): integer
    ran: function(req: Web.Request, call: string)
    request_project: function(req: Web.Request): integer
    session_of_path: function(path?: string): integer?
    session_rows: function(archived_too: boolean, here: integer, p?: integer): {View.Row}
    to_project: function(req: Web.Request, given: string, found_only?: boolean): Web.Response
    ui_fail: function(why: string): Web.Response
    ui_html: function(body: string): Web.Response
    url_of: function(id: integer): string
    zone_of: function(req: Web.Request): Time.Zone?
  end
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

--- The routes, over `d`.
function Nav.routes(d: Nav.Deps): {Web.Route}
  local root, files = d.root, d.files
  local asleep, find_ref, go_to, lane_of, linked, live = d.asleep, d.find_ref, d.go_to, d.lane_of, d.linked, d.live
  local meta_of, past_view, project_of, ran = d.meta_of, d.past_view, d.project_of, d.ran
  local request_project, session_of_path, session_rows, to_project = d.request_project, d.session_of_path, d.session_rows, d.to_project
  local ui_fail, ui_html, url_of, zone_of = d.ui_fail, d.ui_html, d.url_of, d.zone_of

  --- The page's project's sessions (with the archived ones where `?archived=1`): a fragment for htmx, else the whole page.
  local function list_sessions(req: Web.Request): Web.Response
    local query, _ = req:query()
    local archived_too = query ~= nil and Url.query_first(query, "archived") == "1"
    local html = View.sessions(session_rows(archived_too, (lane_of(req) or root).facts.session, request_project(req)), archived_too,
      Clock.now_ns() // 1000000000, zone_of(req))
    if Htmx.partial(req) then return ui_html(html) end
    return page(files, "index.html", "text/html; charset=utf-8", html, nil, prefs_of(req))
  end

  --- A session's page by its id (`given`): a live one's whole page, an asleep one's started again, a kept one read
  --- only (a fragment for htmx), or why it is not there.
  local function show_session(req: Web.Request, given: string): Web.Response
    local n = id_of(given)
    local wake = d.wake
    -- A whole page: a load, or htmx's swap of the page's #view (a move to the session, by HX-Location).
    local whole = not Htmx.partial(req) or req:header("hx-target") == "view"
    if n ~= nil and wake ~= nil and live(n) == nil and whole then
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
      return page(files, "index.html", "text/html; charset=utf-8", nil, n, prefs_of(req), nil, nil, d.first_paint(n))
    end
    local html, why = past_view(given)
    if html == nil then
      -- No such session (an old link, a store made afresh): the whole page still, its line and its keys, with
      -- why and the way back; a 404, so a script still sees it is not there.
      local list = View.fn_sessions(session_rows(false, root.facts.session), Clock.now_ns() // 1000000000, zone_of(req))
      local shown = linked(View.missing(given, why, list))
      if not whole then return ui_html(shown) end
      return page(files, "index.html", "text/html; charset=utf-8", shown, nil, prefs_of(req), 404)
    end
    if not whole then return ui_html(html) end
    return page(files, "index.html", "text/html; charset=utf-8", html, nil, prefs_of(req))
  end

  return {
    Web.get("/ui/sessions", list_sessions),
    Web.get("/list", list_sessions),
    Web.get("/ui/info/:id", function(req: Web.Request): Web.Response
      local n = id_of(req.params["id"])
      for _, r in ipairs(session_rows(true, (lane_of(req) or root).facts.session)) do
        if r.id == n then return ui_html(View.info(r)) end
      end
      return ui_fail("no such session")
    end),
    Web.get("/info/:id", function(req: Web.Request): Web.Response
      local n = id_of(req.params["id"])
      for _, r in ipairs(session_rows(true, root.facts.session)) do
        if r.id == n then
          local html = View.info(r)
          if Htmx.partial(req) then return ui_html(html) end
          return page(files, "index.html", "text/html; charset=utf-8", html, nil, prefs_of(req))
        end
      end
      return Web.text("no such session\n", { status = 404 })
    end),
    Web.get("/ui/past/:id", function(req: Web.Request): Web.Response
      local given = req.params["id"] or ""
      if given == "0" then return ui_html("") end
      local html, why = past_view(given)
      if html == nil then return ui_fail(why) end
      return ui_html(html)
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
        if meta == 0 or (at ~= nil and shown == meta) then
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
    -- A project's page: its meta session's, started where it has none yet. `id` is the project's id or its name.
    Web.get("/p/:id", function(req: Web.Request): Web.Response
      return to_project(req, req.params["id"] or "", true)
    end),
    -- A session's own URL: a live child's page, or a kept session's, the whole page with it shown, or for htmx the
    -- kept view alone.
    Web.get("/s/:id", function(req: Web.Request): Web.Response
      local given = req.params["id"] or ""
      local n = id_of(given)
      if n ~= nil and n == root.facts.session then return Web.redirect("/") end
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
      if id == root.facts.session then return Web.redirect("/") end
      return show_session(req, tostring(id))
    end),
  }
end

return Nav
