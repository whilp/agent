--- The page's calls (POST /ui/do: "/model haiku" is cmd "model", arg "haiku"), by name: each answers its request,
--- from the server's state. Serve builds the table once and dispatches to it.

local Html = require("cosmic.html")
local Markup = require("cosmic.template.html")
local Htmx = require("cosmic.web.htmx")
local Json = require("cosmic.json")
local Keys = require("cmd.cosmic.agent.web.keys")
local Lane = require("cmd.cosmic.agent.web.lane")
local Protocol = require("cosmic.agent.protocol")
local Tutorial = require("cosmic.agent.tutorial")
local Web = require("cosmic.web")
local Request = require("cmd.cosmic.agent.web.request")
local Server = require("cmd.cosmic.agent.web.server")
local Config = require("cosmic.agent.config")
local Lanes = require("cmd.cosmic.agent.web.lanes")
local Line = require("cmd.cosmic.agent.web.line")
local Nav = require("cmd.cosmic.agent.web.nav")
local Settings = require("cosmic.agent.settings")
local Stream = require("cmd.cosmic.agent.web.stream")
local String = require("cosmic.string")
local View = require("cmd.cosmic.agent.web.view")
local ListView = require("cmd.cosmic.agent.web.view.lists")

local id_of = Lane.id_of

local record Calls
  --- What a call is given.
  record Call
    req: Web.Request
    cmd: string
    given: string
  end
end

--- The calls by name of server `s`.
function Calls.new(s: Server): {string: function(c: Calls.Call): Web.Response}
  local o, dir = s.options, s.directory
  local lanes, root = s.lanes, s.root
  local function header(lane: Lane) Lanes.header(s, lane) end
  local function lane_for(req: Web.Request): Lane? return Lanes.lane_for(s, req) end
  local function ran(req: Web.Request, call: string) Lanes.ran(s, req, call) end
  local function to_log(req: Web.Request, name: string, body: Html.SafeHtml): Web.Response
    return Lanes.to_log(s, req, name, body)
  end
  local function to_project(req: Web.Request, given: string, found_only?: boolean): Web.Response
    return Nav.to_project(s, req, given, found_only)
  end
  local function ui_send(lane: Lane, kind: Protocol.CommandKind, text?: string, images?: {Json.Value}): Web.Response
    return Stream.send(s, lane, kind, text, images)
  end
  local function fork_from(req: Web.Request, given: string): Web.Response
    return Nav.fork_from(s, req, given)
  end
  local keys_value, meta_of, project_of, summary, url_of = dir.keys_value, dir.meta_of, dir.project_of, dir.summary, dir.url_of
  local ui_fail, ui_html = Request.fail, Request.html
  local function go_to(req: Web.Request, url: string): Web.Response
    return Request.go_to(s, req, url)
  end
  local function live(n: integer): Lane? return Server.live(s, n) end
  local function request_project(req: Web.Request): integer return Request.project(s, req) end
  --- /connect's services ([`Line.SERVICES`]), by name: the setting each keeps its secret in, and what it is called.
  local CONNECT: mut {string: Line.Service} = {}
  for _, one in ipairs(Line.SERVICES) do
    CONNECT[one.name] = one
  end

  --- What /connect prints with no token: where each service stands, or one service's, with what connects it.
  --- `saved` names the service whose secret was just saved: its row says new sessions use it.
  local function connections(only?: string, saved?: string): Html.SafeHtml?, string
    local set, why = s.options.library.settings()
    if set == nil then return nil, "the settings: " .. why end
    local rows: mut {View.Connection} = {}
    for _, spec in ipairs(Line.SERVICES) do
      local name = spec.name
      if only == nil or only == name then
        local setting, label = spec.setting, spec.label
        local has = set[setting] == true
        local row: View.Connection = { name = label, connected = has,
          state = if has then "connected (a " .. spec.secret .. " is saved)" else "not connected" end,
          action = if has then Markup.html("{{.}} forgets it.", View.cmd("/connect " .. name .. " off")) else nil end }
        if name == "github" then
          local sign_in = s.options.library.github
          local st = if sign_in ~= nil then sign_in.state() else nil end
          if st ~= nil and st.state == "in" then
            row.connected, row.state = true, "signed in as " .. (st.login or "?")
            row.action = if has then Markup.html("A saved token is used first; {{.}} forgets it.", View.cmd("/connect github off")) else nil end
          elseif not has then
            row.action = Markup.html("Run {{.sign}} to sign in, or {{.save}} to save a token.",
              { sign = View.cmd("/connect github"), save = View.cmd("/connect github <token>") })
          end
        elseif name == "openrouter" and not has then
          row.action = Markup.html('<a href="/ui/openrouter/start">Sign in with OpenRouter</a>, or run {{.}}.',
            View.cmd("/connect openrouter <key>"))
        elseif name == "anthropic" and not has then
          row.action = Markup.html("{{.get}}, then run {{.run}}.",
            { get = View.out_link("https://console.anthropic.com/settings/keys", "Get a key"), run = View.cmd("/connect anthropic <key>") })
        elseif name == "anthropic-admin" and not has then
          row.state = "not connected: the agent reads no organization cost"
          row.action = Markup.html("{{.get}}, then run {{.run}}.",
            { get = View.out_link("https://console.anthropic.com/settings/admin-keys", "Get an Admin API key"),
              run = View.cmd("/connect anthropic-admin <key>") })
        end
        if has and saved == name then
          row.action = Markup.html("New sessions use it. {{.}}", row.action or Html.escape(""))
        end
        rows[#rows + 1] = row
      end
    end
    local note = ""
    if note == "" and s.options.started ~= nil and not s.options.started() then
      note = "The session starts once an API key is set: /connect anthropic <key>."
    end
    return ListView.connections(rows, note), ""
  end

  --- /connect [service [token | off]]. A token is kept, never printed, and never told to the model: the log and
  --- the next prompt say only that one was saved.
  local function connect(req: Web.Request, given: string): Web.Response
    local service, tail = given:match("^%s*(%S+)%s*(.-)%s*$")
    local rest = tail or ""
    if service == nil or service == "" then
      Lanes.ran(s, req, "/connect")
      local html, why = connections()
      if html == nil then return Request.fail(why) end
      return Lanes.to_log(s, req, "connect", html)
    end
    service = service:lower()
    local spec = CONNECT[service]
    if spec == nil then
      return Request.fail("/connect knows github, openrouter, anthropic and anthropic-admin, not " .. service)
    end
    local setting, secret = spec.setting, spec.secret
    local changed = s.options.changed
    if rest == "off" then
      Lanes.ran(s, req, "/connect " .. service .. " off")
      local ok, why = s.options.library.set(setting, nil)
      if not ok then return Request.fail(why) end
      local sign_in = s.options.library.github
      if service == "github" and sign_in ~= nil then
        local out_ok, out_why = sign_in.logout()
        if not out_ok then return Request.fail(out_why) end
      end
      if changed ~= nil then changed() end
      local html, hwhy = connections(service)
      if html == nil then return Request.fail(hwhy) end
      return Lanes.to_log(s, req, "connect " .. service, html)
    end
    if rest == Line.SECRET then
      -- The page puts the secret here from the line as it posts; it never did.
      return Request.fail("type the " .. secret .. " in the line, then pick its row")
    end
    if rest ~= "" then
      if #rest > Settings.MAX_VALUE or rest:find("%s") ~= nil then
        return Request.fail("a " .. secret .. " is one word, with a limit in bytes of " .. tostring(Settings.MAX_VALUE))
      end
      Lanes.ran(s, req, "/connect " .. service .. " (a " .. secret .. " was saved)")
      local ok, why = s.options.library.set(setting, rest)
      if not ok then return Request.fail(why) end
      if changed ~= nil then changed() end
      local html, hwhy = connections(service, service)
      if html == nil then return Request.fail(hwhy) end
      return Lanes.to_log(s, req, "connect " .. service, html)
    end
    Lanes.ran(s, req, "/connect " .. service)
    if service == "github" then
      local sign_in = s.options.library.github
      local set, _ = s.options.library.settings()
      if sign_in ~= nil and (set == nil or set[setting] ~= true) then
        local st = sign_in.state()
        -- Not signed in: start the sign-in at once, so the code is in the log.
        if st.state == "out" then
          local started, why = sign_in.start()
          if started == nil then return Request.fail(why) end
          st = started
        end
        return Lanes.to_log(s, req, "connect github", ListView.github(st))
      end
    end
    local html, why = connections(service)
    if html == nil then return Request.fail(why) end
    return Lanes.to_log(s, req, "connect " .. service, html)
  end

  --- /branch-prefix [prefix]: the allowed namespace for branches this agent pushes.
  local function branch_prefix(req: Web.Request, given: string): Web.Response
    local value = s.options.library.value
    if given == "" then
      Lanes.ran(s, req, "/branch-prefix")
      local prefix = if value ~= nil then value("COSMIC_AGENT_BRANCH_PREFIX") else nil end
      return Lanes.to_log(s, req, "branch-prefix", Markup.html(
        "<p>Branches the agent pushes start with {{.}}. /branch-prefix &lt;prefix/&gt; sets it.</p>", View.cmd(prefix or "agent/")))
    end
    local prefix = given:match("^%s*(.-)%s*$") or ""
    if prefix:sub(-1) ~= "/" or prefix:find("^[%w._/-]+$") == nil or prefix:find("..", 1, true) ~= nil or
        prefix:find("//", 1, true) ~= nil or prefix:find("^[-/.]") ~= nil or prefix:find("/[.]") ~= nil then
      return Request.fail("/branch-prefix takes a branch prefix ending with /, for example /branch-prefix cosmic-agent/")
    end
    Lanes.ran(s, req, "/branch-prefix " .. prefix)
    local ok, why = s.options.library.set("COSMIC_AGENT_BRANCH_PREFIX", prefix)
    if not ok then return Request.fail(why) end
    local changed = s.options.changed
    if changed ~= nil then changed() end
    return Lanes.to_log(s, req, "branch-prefix", Markup.html(
      "<p>Branches the agent pushes now start with {{.}}. New sessions use it; restart existing sessions to pick it up.</p>",
      View.cmd(prefix)))
  end

  --- /context [tokens]: the session length to aim for, shown or set.
  local function context_target(req: Web.Request, given: string): Web.Response
    if given == "" then
      Lanes.ran(s, req, "/context")
      local now = Server.context_target(s)
      return Lanes.to_log(s, req, "context", Markup.html("<p>The session length to aim for is {{.}}. /context &lt;tokens&gt; sets it.</p>",
        String.counted(now, "token")))
    end
    local n = math.tointeger(tonumber((given:gsub("[,_]", ""))))
    if n == nil or n <= 0 then
      return Request.fail("/context takes a number of tokens: /context 250000")
    end
    Lanes.ran(s, req, "/context " .. tostring(n))
    local ok, why = s.options.library.set("CONTEXT_TARGET", tostring(n))
    if not ok then return Request.fail(why) end
    local changed = s.options.changed
    if changed ~= nil then changed() end
    -- Every live session's bar measures by it from now on: the next header it sends shows the new share.
    for _, lane in ipairs(s.lanes) do
      lane.facts.target = n
    end
    return Lanes.to_log(s, req, "context", Markup.html("<p>The session length to aim for is now {{.}}.</p>", String.counted(n, "token")))
  end

  --- /model --default [name] and /effort --default [value]: the default of new sessions, shown, set or (as `reset`)
  --- cleared. It is the AGENT_MODEL or AGENT_EFFORT setting; a flag still wins, and the session open is not changed.
  local function saved_default(req: Web.Request, cmd: string, rest: string): Web.Response
    local setting = if cmd == "model" then "AGENT_MODEL" else "AGENT_EFFORT" end
    local value = s.options.library.value
    local said = "/" .. cmd .. " --default"
    if rest ~= "" then said = said .. " " .. rest end
    if rest == "" then
      Lanes.ran(s, req, said)
      local now = if value ~= nil then value(setting) else nil end
      -- Only a value that would be taken is shown.
      if now ~= nil then
        local fit, _ = Config.default(cmd, now)
        if not fit then now = nil end
      end
      local shown = if now ~= nil then now else "not set" end
      return Lanes.to_log(s, req, cmd, Markup.html("<p>The default {{.cmd}} is {{.shown}}. {{.said}} &lt;{{.cmd}}&gt; sets it; \z
        reset clears it.</p>", { cmd = cmd, shown = shown, said = said }))
    end
    local wanted: string? = rest
    if rest == "reset" then
      wanted = nil
    else
      local ok, why = Config.default(cmd, rest)
      if not ok then return Request.fail(why) end
    end
    Lanes.ran(s, req, said)
    local ok, why = s.options.library.set(setting, wanted)
    if not ok then return Request.fail(why) end
    local changed = s.options.changed
    if changed ~= nil then changed() end
    local starts = "start with the built-in " .. cmd
    if wanted ~= nil then starts = "start with " .. cmd .. " " .. wanted end
    return Lanes.to_log(s, req, cmd, Markup.html("<p>New sessions {{.}}, unless a flag says otherwise.</p>", starts))
  end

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
    local ok, trouble = o.library.set("AGENT_KEYS", if value == "" then nil else value end)
    if not ok then return ui_fail("the key bindings: " .. trouble) end
    local res = ui_html(Html.escape(""))
    local merged = Keys.merged(value)
    local detail: mut {string: Json.Value} = {}
    for k, list in pairs(merged) do
      local l: mut {Json.Value} = {}
      for i, key in ipairs(list) do
        l[i] = key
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
    local rename = o.library.rename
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
  -- Pins a session to the top of its project's list, or lets it go: `given` names it (its id or ref), else the
  -- session the page shows. A project's meta session is pinned always. A list the page shows draws again.
  calls["pin"] = function(c: Calls.Call): Web.Response
    local n = id_of(c.given) or dir.find_ref(c.given)
    if c.given == "" then
      local lane = lane_for(c.req)
      n = if lane ~= nil then lane.facts.session else nil end
    end
    if n == nil or n == 0 then return ui_fail("name a session to pin") end
    if n == meta_of(project_of(n)) then
      return ui_fail("a project's meta session is pinned always")
    end
    local ok, why = dir.pin(n, dir.pins()[n] ~= true)
    if not ok then return ui_fail(why) end
    local at = (c.req:header("hx-current-url") or ""):gsub("^https?://[^/]+", ""):gsub("[?#].*$", "")
    if at:match("^/p/") ~= nil then return go_to(c.req, at) end
    return Web.empty(204)
  end
  calls["fork"] = function(c: Calls.Call): Web.Response
    return fork_from(c.req, c.given)
  end
  calls["approve"] = function(c: Calls.Call): Web.Response
    local decide = o.decide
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
    local archive = o.library.archive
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
    local wake = o.wake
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
    local restart = o.restart
    if restart == nil then
      return ui_fail("this server has nothing to start it again (no --restart-file)")
    end
    local tool = c.given:match("^%s*(.-)%s*$") or ""
    if tool ~= "" and tool ~= "overlay" and tool:sub(1, 1) ~= "/" then
      return ui_fail("/restart takes the absolute path of a tool, overlay (the checkout's changes), or nothing")
    end
    ran(c.req, "/restart" .. (if tool ~= "" then " " .. tool else "" end))
    local note, why = restart(if tool ~= "" then tool else nil end)
    if note == nil then return ui_fail(why) end
    return to_log(c.req, "restart", Markup.html("<p>{{.}}; the page reconnects.</p>", note))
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
    local spawn = o.spawn
    if spawn == nil then return ui_fail("this page starts no session") end
    local meta = meta_of(request_project(c.req))
    if meta == 0 then return ui_fail("the meta session has not started") end
    local id, why = spawn(Tutorial.BEGIN, meta, { role = Tutorial.NAME })
    if id == nil then return ui_fail("the tutorial: " .. why) end
    local rename = o.library.rename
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
    local spawn = o.spawn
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
