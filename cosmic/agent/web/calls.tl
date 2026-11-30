--- The page's calls (POST /ui/do: "/model haiku" is cmd "model", arg "haiku"), by name: each answers its request,
--- through what the server lends it ([`Calls.Deps`]). Serve builds the table once and dispatches to it.

local Html = require("cosmic.html")
local Htmx = require("cosmic.web.htmx")
local Json = require("cosmic.json")
local Keys = require("cosmic.agent.web.keys")
local Lane = require("cosmic.agent.web.lane")
local Tutorial = require("cosmic.agent.web.tutorial")
local Web = require("cosmic.web")
local type Config = require("cosmic.agent.config")
local type Sessions = require("cosmic.agent.sessions")

local id_of = Lane.id_of

local record Calls
  --- What a call is given.
  record Call
    req: Web.Request
    cmd: string
    given: string
  end
  --- What the server lends the calls.
  record Deps
    --- The live sessions, and the first of them (the meta session).
    lanes: {Lane}
    root: Lane
    --- What the server can do, where it can (`Serve.Options`, its library).
    spawn?: function(task: string, parent: integer, with?: Config.Settings): integer?, string
    restart?: function(tool?: string): string?, string
    wake?: function(id: integer, parent: integer): boolean, string
    decide?: function(id: integer, approve: boolean): boolean, string
    archive?: function(id: integer, on: boolean): boolean, string
    rename?: function(id: integer, name: string): boolean, string
    set: function(name: string, value?: string): boolean, string
    --- The server's own helpers, as serve has them.
    branch_prefix: function(req: Web.Request, given: string): Web.Response
    connect: function(req: Web.Request, given: string): Web.Response
    context_target: function(req: Web.Request, given: string): Web.Response
    fork_from: function(req: Web.Request, given: string): Web.Response
    go_to: function(req: Web.Request, url: string): Web.Response
    header: function(lane: Lane)
    keys_value: function(): string?
    lane_for: function(req: Web.Request): Lane?
    live: function(n: integer): Lane?
    meta_of: function(p: integer): integer
    project_of: function(id: integer): integer
    ran: function(req: Web.Request, call: string)
    request_project: function(req: Web.Request): integer
    saved_default: function(req: Web.Request, cmd: string, rest: string): Web.Response
    summary: function(id: integer): Sessions.Summary?
    to_log: function(req: Web.Request, name: string, body: string): Web.Response
    to_project: function(req: Web.Request, given: string, found_only?: boolean): Web.Response
    ui_fail: function(why: string): Web.Response
    ui_html: function(body: string): Web.Response
    ui_send: function(lane: Lane, kind: string, text?: string, images?: {Json.Value}): Web.Response
    url_of: function(id: integer): string
  end
end

--- The calls by name, over `d`.
function Calls.new(d: Calls.Deps): {string: function(c: Calls.Call): Web.Response}
  local branch_prefix = d.branch_prefix
  local connect = d.connect
  local context_target = d.context_target
  local fork_from = d.fork_from
  local go_to = d.go_to
  local header = d.header
  local keys_value = d.keys_value
  local lane_for = d.lane_for
  local live = d.live
  local meta_of = d.meta_of
  local project_of = d.project_of
  local ran = d.ran
  local request_project = d.request_project
  local saved_default = d.saved_default
  local summary = d.summary
  local to_log = d.to_log
  local to_project = d.to_project
  local ui_fail = d.ui_fail
  local ui_html = d.ui_html
  local ui_send = d.ui_send
  local url_of = d.url_of
  local lanes, root = d.lanes, d.root
  local calls: mut {string: function(c: Calls.Call): Web.Response} = {}
  --- A call that needs its session live is given its lane.
  local function on_lane(f: function(c: Calls.Call, lane: Lane): Web.Response): function(c: Calls.Call): Web.Response
    return function(c: Calls.Call): Web.Response
      local lane = lane_for(c.req)
      if lane == nil then return ui_fail("that session is not live") end
      return f(c, lane)
    end
  end

  calls["keys"] = function(c: Calls.Call): Web.Response
    -- "/keys up C-k ArrowUp" binds an action's keys ("/keys up" alone gives back its defaults), "/keys reset [up]"
    -- gives back one or all. They are the AGENT_KEYS setting (settings.db), so every browser has them; the page
    -- gets the new table now.
    local over: mut {string: {string}} = {}
    for k, list in pairs(Keys.parse(keys_value())) do
      over[k] = list
    end
    local name, found_rest = c.given:match("^(%S+)%s*(.-)%s*$")
    local rest = found_rest or ""
    if name == "reset" then
      if rest == "" then
        over = {}
      elseif Keys.find(rest) ~= nil then
        over[rest] = nil
      else
        return ui_fail("no action " .. rest)
      end
    elseif name ~= nil and Keys.find(name) ~= nil then
      local keys: mut {string} = {}
      for spec in rest:gmatch("%S+") do
        if not Keys.valid(spec) then return ui_fail("not a key: " .. spec) end
        keys[#keys + 1] = spec
      end
      if #keys == 0 then over[name] = nil else over[name] = keys end
    else
      return ui_fail("no action " .. tostring(name))
    end
    local value = Keys.format(over)
    local ok, trouble = d.set("AGENT_KEYS", if value == "" then nil else value end)
    if not ok then return ui_fail("the key bindings: " .. trouble) end
    local res = ui_html("")
    local merged = Keys.merged(value)
    local detail: mut {string: Json.Value} = {}
    for k, list in pairs(merged) do
      local l: mut {Json.Value} = {}
      for i, s in ipairs(list) do
        l[i] = s
      end
      detail[k] = l
    end
    local applied, bad = Htmx.apply(res, { trigger = { { name = "keys", detail = detail } } })
    if applied == nil then return ui_fail(tostring(bad)) end
    return applied
  end
  calls["rename"] = function(c: Calls.Call): Web.Response
    local id_text, wanted = c.given:match("^(%d+)%s+(.-)%s*$")
    local n = if id_text ~= nil then math.tointeger(tonumber(id_text)) else nil end
    local rename = d.rename
    if rename == nil then return ui_fail("sessions are not named here") end
    if n == nil or wanted == nil then return ui_fail("name a session, then its new name") end
    local ok, why = rename(n, wanted)
    if not ok then return ui_fail(why) end
    local open = if n == root.facts.session then root else live(n) end
    if open ~= nil then
      open.name = (wanted:gsub("%s+", " "))
      header(open)
    end
    return Web.empty(204)
  end
  calls["fork"] = function(c: Calls.Call): Web.Response
    return fork_from(c.req, c.given)
  end
  calls["approve"] = function(c: Calls.Call): Web.Response
    local decide = d.decide
    if decide == nil then return ui_fail("this page answers no proposal") end
    local n = id_of(c.given)
    if n == nil then return ui_fail("name a proposal") end
    local ok, why = decide(n, c.cmd == "approve")
    if not ok then return ui_fail(why) end
    return Web.empty(204)
  end
  calls["deny"] = calls["approve"]!
  calls["stop"] = on_lane(function(_c: Calls.Call, lane: Lane): Web.Response
    return ui_send(lane, "abort")
  end)
  calls["clear"] = on_lane(function(_c: Calls.Call, lane: Lane): Web.Response
    if lane.facts.busy then return ui_fail("wait for the turn to end to clear the context") end
    if lane.facts.session == 0 then return ui_fail("the session has not started") end
    return ui_send(lane, "clear")
  end)
  calls["resume"] = on_lane(function(_c: Calls.Call, lane: Lane): Web.Response
    return ui_send(lane, "resume")
  end)
  calls["model"] = on_lane(function(c: Calls.Call, lane: Lane): Web.Response
    local default_of = c.given:match("^%-%-default%s*(.-)%s*$")
    if default_of ~= nil then return saved_default(c.req, c.cmd, default_of) end
    if c.given:match("^%s*$") then return ui_fail("name a model") end
    if lane.facts.busy then return ui_fail("wait for the turn to end to change the model") end
    ran(c.req, "/model " .. c.given)
    return ui_send(lane, "model", c.given)
  end)
  calls["effort"] = on_lane(function(c: Calls.Call, lane: Lane): Web.Response
    local default_of = c.given:match("^%-%-default%s*(.-)%s*$")
    if default_of ~= nil then return saved_default(c.req, c.cmd, default_of) end
    if lane.facts.busy then return ui_fail("wait for the turn to end to change the effort") end
    ran(c.req, "/effort " .. c.given)
    return ui_send(lane, "effort", c.given)
  end)
  calls["continue"] = function(c: Calls.Call): Web.Response
    local n = id_of(c.given)
    if n == nil or n == root.facts.session or n == meta_of(project_of(n)) then
      return ui_fail("a project's meta session is always there: name another session")
    end
    local found = summary(n)
    if found == nil then return ui_fail("no session #" .. c.given .. " here") end
    local archive = d.archive
    if c.cmd ~= "continue" then
      if archive == nil then return ui_fail("sessions are not archived here") end
      local ok, why = archive(n, c.cmd == "archive")
      if not ok then return ui_fail(why) end
      local open = live(n)
      if c.cmd == "archive" and open ~= nil and open.close ~= nil and not open.facts.busy then
        local close = assert(open.close)
        close()
      end
      -- The page goes to its project's meta session, which an archived session's page is no longer worth showing over.
      return go_to(c.req, if c.cmd == "archive" then url_of(meta_of(project_of(n))) else url_of(n) end)
    end
    -- Continue: an archived session comes back, and its process starts.
    if found.archived == true and archive ~= nil then local _, _ = archive(n, false) end
    local wake = d.wake
    if wake == nil then return ui_fail("this page continues no session") end
    if live(n) == nil then
      local ok, why = wake(n, found.parent or 0)
      if not ok then return ui_fail("session #" .. c.given .. " did not start: " .. why) end
    end
    return go_to(c.req, url_of(n))
  end
  calls["archive"] = calls["continue"]!
  calls["unarchive"] = calls["continue"]!
  calls["restart"] = function(c: Calls.Call): Web.Response
    -- The person's own ask: no proposal. The server ends its turns, then starts again; the page reconnects.
    local restart = d.restart
    if restart == nil then
      return ui_fail("this server has nothing to start it again (no --restart-file)")
    end
    local tool = c.given:match("^%s*(.-)%s*$") or ""
    if tool ~= "" and tool:sub(1, 1) ~= "/" then
      return ui_fail("/restart takes the absolute path of a tool, or nothing")
    end
    ran(c.req, "/restart" .. (if tool ~= "" then " " .. tool else "" end))
    local note, why = restart(if tool ~= "" then tool else nil end)
    if note == nil then return ui_fail(why) end
    return to_log(c.req, "restart", "<p>" .. Html.raw(Html.escape(note)) .. "; the page reconnects.</p>")
  end
  calls["stop-children"] = function(c: Calls.Call): Web.Response
    -- The other sessions of the page's project.
    local p = request_project(c.req)
    local meta = meta_of(p)
    for _, one in ipairs(lanes) do
      local id = one.facts.session
      if id ~= meta and project_of(id) == p and one.facts.busy and not one.ended then
        local _, _ = one.send('{"type":"abort"}')
      end
    end
    return Web.empty(204)
  end
  calls["sleep"] = on_lane(function(c: Calls.Call, lane: Lane): Web.Response
    local close = lane.close
    if lane == root or close == nil then return ui_fail("the meta session never sleeps") end
    if lane.facts.busy then return ui_fail("stop its turn first") end
    local meta = meta_of(project_of(lane.facts.session))
    close()
    return go_to(c.req, if meta > 0 and meta ~= lane.facts.session then url_of(meta) else "/" end)
  end)
  calls["tutorial"] = function(c: Calls.Call): Web.Response
    local spawn = d.spawn
    if spawn == nil then return ui_fail("this page starts no session") end
    local meta = meta_of(request_project(c.req))
    if meta == 0 then return ui_fail("the meta session has not started") end
    local id, why = spawn(Tutorial.BEGIN, meta, { role = Tutorial.NAME })
    if id == nil then return ui_fail("the tutorial: " .. why) end
    local rename = d.rename
    if rename ~= nil then
      local _, _ = rename(id, Tutorial.NAME)
      local open = live(id)
      if open ~= nil then
        open.name = Tutorial.NAME
        header(open)
      end
    end
    return go_to(c.req, url_of(id))
  end
  calls["connect"] = function(c: Calls.Call): Web.Response
    return connect(c.req, c.given)
  end
  calls["project"] = function(c: Calls.Call): Web.Response
    return to_project(c.req, c.given)
  end
  calls["context"] = function(c: Calls.Call): Web.Response
    return context_target(c.req, c.given)
  end
  calls["branch-prefix"] = function(c: Calls.Call): Web.Response
    return branch_prefix(c.req, c.given)
  end
  calls["child"] = function(c: Calls.Call): Web.Response
    local spawn = d.spawn
    if spawn == nil then return ui_fail("this page starts no session") end
    local meta = meta_of(request_project(c.req))
    if meta == 0 then return ui_fail("the meta session has not started") end
    local task = c.given:match("^%s*(.-)%s*$") or ""
    local id, why = spawn(task, meta)
    if id == nil then return ui_fail("the new session: " .. why) end
    ran(c.req, "/new " .. task .. " (started #" .. tostring(id) .. ")")
    return go_to(c.req, url_of(id))
  end
  return calls
end

return Calls
