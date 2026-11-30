--- The routes of the page's commands and functions: stop and resume a turn, a command by name (POST /ui/do: a
--- reader's choice a cookie keeps, else [`cosmic.agent.web.calls`]), a function's result for the log, and the line's
--- and the palette's rows. Each answers from the server's state and what serve lends it ([`Commands.Deps`]).

local Calls = require("cosmic.agent.web.calls")
local Clock = require("cosmic.clock")
local Cookies = require("cosmic.web.cookies")
local Events = require("cosmic.agent.web.events")
local Htmx = require("cosmic.web.htmx")
local Json = require("cosmic.json")
local Lane = require("cosmic.agent.web.lane")
local Line = require("cosmic.agent.web.line")
local Page = require("cosmic.agent.web.page")
local Palette = require("cosmic.agent.web.palette")
local Url = require("cosmic.url")
local View = require("cosmic.agent.web.view")
local Web = require("cosmic.web")
local Request = require("cosmic.agent.web.request")
local Server = require("cosmic.agent.web.server")

local PREFS = Page.PREFS

local record Commands
  --- What serve lends the routes beyond its state: the calls by name, and its own helpers.
  record Deps
    calls: {string: function(c: Calls.Call): Web.Response}
    fn_html: function(req: Web.Request, name: string, body: string): string
    lane_for: function(req: Web.Request): Lane?
    palette_input: function(req: Web.Request, q: string, lane: Lane, theme: string): Palette.Input
    ran: function(req: Web.Request, call: string)
    session_rows: function(archived_too: boolean, here: integer, p?: integer): {View.Row}
    ui_send: function(lane: Lane, kind: string, text?: string, images?: {Json.Value}): Web.Response
  end
end

--- The routes of server `s`, over `d`.
function Commands.routes(s: Server, d: Commands.Deps): {Web.Route}
  local root, store, secure, dir = s.root, s.store, s.secure, s.directory
  local calls, fn_html, lane_for, palette_input, ran, session_rows, ui_send = d.calls, d.fn_html, d.lane_for, d.palette_input, d.ran, d.session_rows, d.ui_send
  local forget_list, project_name, projects = dir.forget_list, dir.project_name, dir.projects
  local not_from_page, theme_of, ui_fail, ui_form, ui_html, zone_of = Request.not_from_page, Request.theme, Request.fail, Request.form, Request.html, Request.zone
  local function from_page(req: Web.Request): boolean return Request.from_page(s, req) end
  local function lane_of(req: Web.Request): Lane? return Request.lane_of(s, req) end
  local function request_project(req: Web.Request): integer return Request.project(s, req) end

  return {
    Web.post("/ui/stop", function(req: Web.Request): Web.Response
      if not from_page(req) then return not_from_page("a command") end
      local lane = lane_for(req)
      if lane == nil then return ui_fail("that session is not live") end
      return ui_send(lane, "abort")
    end),
    Web.post("/ui/resume", function(req: Web.Request): Web.Response
      if not from_page(req) then return not_from_page("a command") end
      local lane = lane_for(req)
      if lane == nil then return ui_fail("that session is not live") end
      return ui_send(lane, "resume")
    end),
    Web.post("/ui/do", function(req: Web.Request): Web.Response
      if not from_page(req) then return not_from_page("a command") end
      local form = ui_form(req)
      if form == nil then return Web.text("not a form\n", { status = 400 }) end
      forget_list()
      local cmd, given = Url.query_first(form, "cmd") or "", Url.query_first(form, "arg") or ""
      local pref = PREFS[cmd]
      if pref ~= nil then
        local value, bad_value = pref.value(given)
        if value == nil then return ui_fail(bad_value) end
        local res = ui_html("")
        local ok, trouble = Cookies.set(res, pref.cookie, value, { secure = secure, same_site = "Strict", path = "/",
          max_age = if value == "" then 0 else 400 * 86400 end, http_only = false })
        if not ok then return ui_fail(tostring(trouble)) end
        -- The page applies it at once on this event; the next load has it from the cookie.
        local applied, bad = Htmx.apply(res, { trigger = { { name = cmd, detail = pref.detail(value) } } })
        if applied == nil then return ui_fail(tostring(bad)) end
        return applied
      end
      local call = calls[cmd]
      if call == nil then return ui_fail("not a command: " .. cmd) end
      return call({ req = req, cmd = cmd, given = given })
    end),
    -- A function's result, for the page to add to its log: `/sessions`, `/settings`, `/events`.
    Web.get("/ui/fn/:name", function(req: Web.Request): Web.Response
      local name = req.params["name"] or ""
      if name == "sessions" or name == "events" or name == "projects" then ran(req, "/" .. name) end
      if name == "sessions" then
        -- The page's project's sessions; /projects lists the others.
        local p = request_project(req)
        local list = View.fn_sessions(session_rows(false, (lane_of(req) or root).facts.session, p), Clock.now_ns() // 1000000000, zone_of(req))
        if #projects() > 1 then
          list = View.project_line(project_name(p)) .. list
        end
        return ui_html(fn_html(req, name, list))
      elseif name == "projects" then
        local p = request_project(req)
        local shown: mut {View.Project} = {}
        for _, one in ipairs(projects()) do
          shown[#shown + 1] = { id = one.id, key = one.key, name = one.name, sessions = one.sessions, here = one.id == p }
        end
        return ui_html(fn_html(req, name, View.fn_projects(shown)))
      elseif name == "events" then
        if store == nil then return ui_fail("this server keeps no events") end
        return ui_html(fn_html(req, name, Events.html(Events.summary(store))))
      end
      return ui_fail("not a function: /" .. name)
    end),
    -- The line's rows ([`cosmic.agent.web.line`]): `text` is what follows the composer's "/".
    Web.get("/ui/line", function(req: Web.Request): Web.Response
      local query, _ = req:query()
      local text = if query ~= nil then Url.query_first(query, "text") or "" else "" end
      local lane = lane_of(req) or root
      local input = palette_input(req, "", lane, theme_of(req))
      local rows = Line.items(input, text)
      if #rows.items == 0 then return ui_html("") end
      return ui_html(View.palette(rows.items, rows.query))
    end),
    -- The session list, and one session's detail: as fragments for htmx, as whole pages for a load.
    -- The palette's rows for `q` ([`cosmic.agent.web.palette`]): what the line's rows are drawn from, and what tests read.
    Web.get("/ui/palette", function(req: Web.Request): Web.Response
      local query, _ = req:query()
      local q = if query ~= nil then Url.query_first(query, "q") or "" else "" end
      local lane = lane_of(req) or root
      return ui_html(View.palette(Palette.items(palette_input(req, q, lane, theme_of(req))), q))
    end),
  }
end

return Commands
