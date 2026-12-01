--- The routes of the page's commands and functions: stop and resume a turn, a command by name (POST /ui/do: a
--- reader's choice a cookie keeps, else [`cmd.cosmic.agent.web.calls`]), a function's result for the log, and the line's
--- and the palette's rows. Each answers from the server's state.

local Calls = require("cmd.cosmic.agent.web.calls")
local Clock = require("cosmic.clock")
local Cookies = require("cosmic.web.cookies")
local Events = require("cmd.cosmic.agent.web.events")
local Html = require("cosmic.html")
local Htmx = require("cosmic.web.htmx")
local Json = require("cosmic.json")
local Lane = require("cmd.cosmic.agent.web.lane")
local Protocol = require("cosmic.agent.protocol")
local Line = require("cmd.cosmic.agent.web.line")
local Page = require("cmd.cosmic.agent.web.page")
local Palette = require("cmd.cosmic.agent.web.palette")
local Url = require("cosmic.url")
local View = require("cmd.cosmic.agent.web.view")
local ListView = require("cmd.cosmic.agent.web.view.lists")
local Web = require("cosmic.web")
local Request = require("cmd.cosmic.agent.web.request")
local Server = require("cmd.cosmic.agent.web.server")
local Lanes = require("cmd.cosmic.agent.web.lanes")
local Nav = require("cmd.cosmic.agent.web.nav")
local Stream = require("cmd.cosmic.agent.web.stream")

local PREFS = Page.PREFS

local type Sessions = require("cosmic.agent.sessions")

--- The first project's id ([`Sessions.HOME`]): the one a session the store names no project of is in.
local HOME <const> = 1

local record Commands
end

--- What the palette and the line are drawn from: the page's project, its live and kept sessions, and the reader's settings.
local function palette_input(s: Server, req: Web.Request, q: string, lane: Lane, theme: string): Palette.Input
  -- The page's project alone: its meta session first, then its other live sessions.
  local p = s.directory.project_of(Request.viewing(s, req, lane))
  local meta = s.directory.meta_of(p)
  local live_rows: mut {Palette.Live} = {}
  local working = 0
  for _, one in ipairs(s.lanes) do
    local id = one.facts.session
    if id > 0 and s.directory.project_of(id) == p then
      local k = s.directory.summary(id)
      local row: Palette.Live = { id = id, name = one.name, task = one.task, state = Lanes.state_of(one),
        number = if k ~= nil then k.number else nil end, ref = if k ~= nil then k.ref else nil end }
      if id == meta then table.insert(live_rows, 1, row) else live_rows[#live_rows + 1] = row end
      if id ~= meta and one.facts.busy and not one.ended then working = working + 1 end
    end
  end
  local sessions: mut {Sessions.Summary} = {}
  for _, one in ipairs(s.directory.listed()) do
    if (one.project or HOME) == p then sessions[#sessions + 1] = one end
  end
  local shown_projects: mut {Palette.Project} = {}
  for _, one in ipairs(s.directory.projects()) do
    shown_projects[#shown_projects + 1] = { id = one.id, name = one.name, sessions = one.sessions, here = one.id == p }
  end
  local settings = s.directory.settings_set()
  return {
    q = q, theme = theme, reveal = Cookies.parse(req:header("cookie"))["agent_reveal"],
    times = Cookies.parse(req:header("cookie"))["agent_times"], keys = s.directory.keys_value(), clock = Page.prefs_of(req).clock, facts = lane.facts, can_sleep = lane ~= s.root and not lane.ended and lane.close ~= nil,
    can_restart = s.options.restart ~= nil,
    live = live_rows, working = working, asleep = Lanes.asleep(s, p), sessions = sessions, shown = Request.viewing(s, req, lane),
    root = meta, models = s.options.library.models, projects = shown_projects, can_project = s.options.library.new_project ~= nil,
    keyed = settings["OPENROUTER_API_KEY"] == true,
    can_wake = s.options.wake ~= nil, can_archive = s.options.library.archive ~= nil,
    can_rename = s.options.library.rename ~= nil, can_spawn = s.options.spawn ~= nil, events = s.store ~= nil,
  }
end

--- The routes of server `s`.
function Commands.routes(s: Server): {Web.Route}
  local root, store, secure, dir = s.root, s.store, s.secure, s.directory
  local calls = Calls.new(s)
  local function fn_html(req: Web.Request, name: string, body: string): string
    return Lanes.fn_html(s, req, name, body)
  end
  local function lane_for(req: Web.Request): Lane? return Lanes.lane_for(s, req) end
  local function ran(req: Web.Request, call: string) Lanes.ran(s, req, call) end
  local function session_rows(archived_too: boolean, here: integer, p?: integer): {View.Row}
    return Nav.rows(s, archived_too, here, p)
  end
  local function ui_send(lane: Lane, kind: Protocol.CommandKind, text?: string, images?: {Json.Value}): Web.Response
    return Stream.send(s, lane, kind, text, images)
  end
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
    -- A tap on a group's head in a project's view: the group is kept open or shut (the agent_folds cookie, which
    -- the view is drawn by), and the head comes back saying what the next tap does.
    Web.post("/ui/fold", function(req: Web.Request): Web.Response
      if not from_page(req) then return not_from_page("a fold") end
      local form = ui_form(req)
      if form == nil then return Web.text("not a form\n", { status = 400 }) end
      local group, open = Url.query_first(form, "group") or "", Url.query_first(form, "open") == "1"
      local head = ListView.fold_head(group, math.tointeger(tonumber(Url.query_first(form, "count") or "0")) or 0, open)
      if not Html.filled(head) then return ui_fail("not a group: " .. group) end
      local folds: mut {string: boolean} = {}
      for k, v in pairs(ListView.folds(Cookies.parse(req:header("cookie"))["agent_folds"])) do
        folds[k] = v
      end
      folds[group:lower()] = open
      local res = ui_html(Html.raw(head))
      local ok, trouble = Cookies.set(res, "agent_folds", ListView.folds_cookie(folds),
        { secure = secure, same_site = "Strict", path = "/", max_age = 400 * 86400, http_only = true })
      if not ok then return ui_fail(tostring(trouble)) end
      return res
    end),
    -- A function's result, for the page to add to its log: `/sessions`, `/settings`, `/events`.
    Web.get("/ui/fn/:name", function(req: Web.Request): Web.Response
      local name = req.params["name"] or ""
      if name == "sessions" or name == "events" or name == "projects" then ran(req, "/" .. name) end
      if name == "sessions" then
        -- The page's project's sessions; /projects lists the others.
        local p = request_project(req)
        local list = ListView.fn_sessions(session_rows(true, (lane_of(req) or root).facts.session, p), Clock.now_ns() // 1000000000, zone_of(req))
        if #projects() > 1 then
          list = Html.concat({ View.project_line(project_name(p)), list })
        end
        return ui_html(fn_html(req, name, Html.raw(list)))
      elseif name == "projects" then
        local p = request_project(req)
        local shown: mut {View.Project} = {}
        for _, one in ipairs(projects()) do
          shown[#shown + 1] = { id = one.id, key = one.key, name = one.name, sessions = one.sessions, here = one.id == p }
        end
        return ui_html(fn_html(req, name, Html.raw(ListView.fn_projects(shown))))
      elseif name == "events" then
        if store == nil then return ui_fail("this server keeps no events") end
        return ui_html(fn_html(req, name, Events.html(Events.summary(store))))
      end
      return ui_fail("not a function: /" .. name)
    end),
    -- The line's rows ([`cmd.cosmic.agent.web.line`]): `text` is what follows the composer's "/".
    Web.get("/ui/line", function(req: Web.Request): Web.Response
      local query, _ = req:query()
      local text = if query ~= nil then Url.query_first(query, "text") or "" else "" end
      local lane = lane_of(req) or root
      local input = palette_input(s, req, "", lane, theme_of(req))
      local rows = Line.items(input, text)
      if #rows.items == 0 then return ui_html("") end
      return ui_html(Html.raw(ListView.palette(rows.items, rows.query)))
    end),
    -- The session list, and one session's detail: as fragments for htmx, as whole pages for a load.
    -- The palette's rows for `q` ([`cmd.cosmic.agent.web.palette`]): what the line's rows are drawn from, and what tests read.
    Web.get("/ui/palette", function(req: Web.Request): Web.Response
      local query, _ = req:query()
      local q = if query ~= nil then Url.query_first(query, "q") or "" else "" end
      local lane = lane_of(req) or root
      return ui_html(Html.raw(ListView.palette(Palette.items(palette_input(s, req, q, lane, theme_of(req))), q)))
    end),
  }
end

return Commands
