--- A live session's page as it opens and goes on: what a page that loads afresh is drawn (its history, from the
--- saved session up to the cut, then its lane's log as it is now, bottom first), its stream of events (/ui/events), and
--- what it posts to its session (/ui/send) and of its reader (/ui/read, /ui/open). A kept session's page too.

local Clock = require("cosmic.clock")
local Codec = require("cosmic.codec")
local Events = require("cmd.cosmic.agent.web.events")
local Json = require("cosmic.json")
local Lane = require("cmd.cosmic.agent.web.lane")
local Lanes = require("cmd.cosmic.agent.web.lanes")
local Html = require("cosmic.html")
local Page = require("cmd.cosmic.agent.web.page")
local Paging = require("cmd.cosmic.agent.web.paging")
local Protocol = require("cosmic.agent.protocol")
local Request = require("cmd.cosmic.agent.web.request")
local Server = require("cmd.cosmic.agent.web.server")
local Sse = require("cosmic.web.sse")
local String = require("cosmic.string")
local Time = require("cosmic.time")
local Url = require("cosmic.url")
local View = require("cmd.cosmic.agent.web.view")
local LogView = require("cmd.cosmic.agent.web.view.log")
local Web = require("cosmic.web")
local type Sessions = require("cosmic.agent.sessions")

local id_of = Lane.id_of

local record Stream
  --- The most of a fresh page's first part of history: the bottom of the log, sent first so the page draws it at once.
  TAIL: integer
end

Stream.TAIL = Paging.TAIL

--- The most pictures to a message.
local MAX_IMAGES <const> = 6

local DAY_NAMES <const> = { "Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun" }

--- The line serve puts last in a prompt from the page, "[sent Sun 2026-11-29 16:17 PST, America/Los_Angeles]": the
--- reader's local time at `ns`, in `zone` (named `name`); "" where no zone is known.
function Stream.sent_line(ns: integer, zone?: Time.Zone, name?: string): string
  if zone == nil then return "" end
  local c = Time.civil(ns, zone)
  local where = if name ~= nil and name ~= "" then ", " .. name else "" end
  return string.format("[sent %s %04d-%02d-%02d %02d:%02d %s%s]", DAY_NAMES[c.weekday] or "", c.year, c.month, c.day, c.hour, c.minute,
    c.abbreviation, where)
end

--- Sends the page's command `kind` (a prompt, a steer, a resume, ...) with its text and pictures to a lane's session.
function Stream.send(s: Server, lane: Lane, kind: Protocol.CommandKind, text?: string, images?: {Json.Value}): Web.Response
  if s.store ~= nil then
    if kind == "prompt" then lane.sent_at = Clock.monotonic_ns() end
    Events.note(s.store, "cmd", kind, nil, lane.facts.session, { images = if images ~= nil and #images > 0 then #images else Json.null end })
  end
  local line = Protocol.encode_command({ type = kind, text = text,
    images = if images ~= nil and #images > 0 then images else nil end })
  if kind == "resume" and lane.facts.busy then return Request.fail("a turn is on") end
  local ok, trouble = lane.send(line)
  if not ok then return Request.fail("the session: " .. trouble) end
  -- The rpc tells no start of a resumed turn: the view hears of it here, so a failed turn's cell says Retrying.
  if kind == "resume" then Lanes.feed(s, lane, '{"type":"retry"}') end
  return Web.empty(204)
end

--- A kept session's log as cells ([`LogView.history_cells`]) and what it was read from, or nil and why.
local function kept_parts(s: Server, id: integer): Sessions.Loaded?, {View.Cell}, string
  local loaded, html, why = Lanes.saved_log(s, id)
  if loaded == nil then return nil, {}, why end
  return loaded, LogView.history_cells(id, loaded.messages, html, loaded.ats), ""
end

--- A kept session's page as it first paints, as a live one's does ([`Stream.first_paint`]): the end of its log, #older
--- for the rest, and its bar (read only, Info, its composer buttons); no event stream, since nothing comes. Nil and why
--- where there is no such session.
function Stream.kept_paint(s: Server, given: string): Page.Painted?, string
  local id = id_of(given)
  if id == nil then return nil, "a session's id is a number" end
  local loaded, whole, why = kept_parts(s, id)
  if loaded == nil then return nil, why end
  -- Its own effort, where its config keeps one, for the composer bar on its page.
  local effort = ""
  local lookup = s.options.library.config
  if lookup ~= nil then
    local config, _ = lookup(id)
    if config ~= nil then effort = config.effort or "" end
  end
  local one = s.directory.summary(id)
  local named = Paging.kept(id)
  local parts = Lanes.draw_all(whole, "&" .. named)
  local first = Paging.tail_start(parts, s.options.tail or Stream.TAIL)
  local shown: mut {string} = {}
  for i = first, #parts do
    local part = parts[i]!
    shown[#shown + 1] = if #part > Lanes.MAX_EVENT then Html.raw(View.too_long(#part)) else part end
  end
  local bar = LogView.kept_bar(id, loaded.model, s.options.wake ~= nil and Server.live(s, id) == nil, effort,
    if one ~= nil then one.ref else nil end)
  -- The header as the session's own page has it: its project, its number, its name.
  local p = s.directory.project_of(id)
  local ref: string? = if one ~= nil then one.ref else nil end
  local name = if id == s.directory.meta_of(p) then "meta" elseif one ~= nil and one.name ~= nil then one.name! else "" end
  -- Its context as it would be sent again: what its last request held.
  local st = View.new()
  st.facts.context, st.facts.target = if one ~= nil then one.context else 0 end, s.root.facts.target
  return { log = Lanes.linked(s, table.concat(shown)), mark = "", older = Paging.older(named, first - 1, true, false), kept = id,
    bar = Lanes.linked(s, Html.raw(bar)), meter = Html.raw(View.meter(st)),
    head = Html.raw(View.session_head(id, ref, name, s.directory.project_name(p), p)) }, ""
end

--- The header, the totals and the rest of the page around the log as they are now, out of band.
local function now_html(s: Server, lane: Lane): string
  return Lanes.header_html(s, lane) .. Html.raw(LogView.around(lane.view))
end

--- `named`'s parts before part `before` ([`Paging.page`]), into #log.
local function older_page(s: Server, parts: {string}, before: integer, named: string): string
  return Paging.page(parts, before, named, "log", function(html: string): string
    return Lanes.linked(s, html)
  end, Lanes.MAX_EVENT)
end

local function log_named(lane: Lane): string
  return Paging.live(lane.facts.session, lane.cut)
end

--- What a page that loads afresh is given: the last of the lane's [`Lanes.history`] (at most [`Stream.TAIL`]), the element
--- above the log that fetches what came before it a page at a time ([`Paging.older`]), then the header and the totals as they
--- are now. A session of any length opens with one event the size of its end.
local function snapshot(s: Server, lane: Lane): {Sse.Event}
  -- No element above the log fetches anything where nothing came before (it may be another session's, after /go).
  local out: mut {Sse.Event} = { { event = "log", data = Paging.older("", 0, false, true) } }
  if lane.facts.session <= 0 then return out end
  local whole, any = Lanes.history(s, lane)
  local parts = Lanes.draw_all(whole, "")
  if not any then
    -- "Context cleared" alone is the log.
    local cleared = lane.cleared
    if cleared ~= nil then
      out[#out + 1] = { event = "log", data = Html.raw(View.cleared(cleared)) .. Paging.older(log_named(lane), 0, false, true) }
    end
  else
    -- The bottom goes into the empty log; what came before it goes above.
    local first = Paging.tail_start(parts, s.options.tail or Stream.TAIL)
    local data = Lanes.linked(s, table.concat(parts, "", first, #parts))
    if #data > Lanes.MAX_EVENT then
      data = Html.raw(View.too_long(#data))
    end
    out[#out + 1] = { event = "log", data = data .. Paging.older(log_named(lane), first - 1, true, true) }
  end
  local now = now_html(s, lane)
  out[#out + 1] = { event = "log", data = now }
  return out
end

--- What names a lane's log as a page drew it: its session, its cut, and its last event then. A stream that opens
--- with it (`?painted=`) is sent only what came after, while the session and the cut are still the same.
local function painted_mark(lane: Lane): string
  return tostring(lane.facts.session) .. "." .. tostring(lane.cut) .. "." .. tostring(lane.seq)
end

--- The first paint of a live session's page (its id, or the meta session's for nil): its log, and the mark its
--- stream opens with. Nil where the session has none yet.
function Stream.first_paint(s: Server, n?: integer): Page.Painted?
  local lane = if n ~= nil then Server.live(s, n) else s.root end
  if lane == nil or lane.facts.session <= 0 then return nil end
  local whole, _ = Lanes.history(s, lane)
  local parts = Lanes.draw_all(whole, "")
  -- Only the last of the log (at most [`Stream.TAIL`]): every deferred script waits for the whole document, and a
  -- phone over a tailnet relay never ran the scripts of a 293 KB page. The page fetches the rest a page at a time.
  local first = Paging.tail_start(parts, s.options.tail or Stream.TAIL)
  local shown: mut {string} = {}
  for i = first, #parts do
    local part = parts[i]!
    shown[#shown + 1] = if #part > Lanes.MAX_EVENT then Html.raw(View.too_long(#part)) else part end
  end
  return { log = Lanes.linked(s, table.concat(shown)), mark = painted_mark(lane), older = Paging.older(log_named(lane), first - 1, true, false),
    head = Lanes.header_html(s, lane) }
end

--- The routes of the page's stream and what it posts: /ui/events, /ui/send, /ui/read and /ui/open.
function Stream.routes(s: Server): {Web.Route}
  return {
    Web.get("/ui/events", function(req: Web.Request): Web.Response
      local after = Sse.last_event_id(req)
      local fresh = after == nil
      local lane = Lanes.lane_for(s, req)
      if lane == nil then return Web.text("no such live session\n", { status = 404 }) end
      -- Each connection is a page of its own: its id comes first (into <span id="page">), the page sends it back
      -- as x-agent-page, and its own topic reaches it alone ([`Lanes.to_page`]).
      local page_id = Server.random_text():sub(1, 16):gsub("[^%w]", "x")
      Lanes.remember_page(s, page_id, lane)
      local initial: mut {Sse.Event} = { { event = "log", data = Html.raw(View.page_mark(page_id)) ..
          Lanes.opened_span(s) } }
      -- An id past the lane's last is a server's that ran before this one (or a lane's that ended): the page
      -- is drawn the log afresh, or it would skip this server's first events.
      local last = if after ~= nil then math.tointeger(tonumber(after)) else nil end
      if last ~= nil and last > lane.seq then after = nil end
      -- A page whose first paint has the log (`?painted=`, its session and cut still this lane's) is given what came
      -- after it: the parts around the log as they are now, then the events since. A stream that opens again (it
      -- names its last event) is given the events since that.
      local query, _ = req:query()
      local painted = if query ~= nil then Url.query_first(query, "painted") else nil end
      local session, cut, seq = (painted or ""):match("^(%d+)%.(%d+)%.(%d+)$")
      if fresh and session == tostring(lane.facts.session) and cut == tostring(lane.cut) then
        local now = now_html(s, lane)
        initial[#initial + 1] = { event = "log", data = now }
        after = seq
      end
      local topics = { lane.topic, "page:" .. page_id }
      local sub, why = s.hub:subscribe(topics, { after = after })
      if sub ~= nil and (after == nil or sub.gap) then
        -- No events to go on from (a new page, or one gone too long): the log as it is now, drawn afresh.
        if sub.gap then
          sub:close()
          sub, why = s.hub:subscribe(topics)
        end
        initial = { initial[1]!, { event = "log", data = Html.raw(LogView.clear()) } }
        for _, ev in ipairs(snapshot(s, lane)) do
          initial[#initial + 1] = ev
        end
      end
      if sub == nil then
        return Web.text(tostring(why), { status = 503, headers = { ["Retry-After"] = "5" } })
      end
      return Sse.EventStream(req, sub, { retry_ms = 500, initial = initial })
    end),
    -- The log's earlier parts, a page at a time, for #older ([`Paging.older`]): those before part `before` of the log the
    -- page was drawn: a live session's (`painted`, its session and cut) or a kept one's (`kept`). A live log drawn
    -- afresh since (a context cleared, a log past its limits) has none of them: #older goes, and the page is told to
    -- draw its view again (HX-Trigger agentStale).
    Web.get("/ui/older", function(req: Web.Request): Web.Response
      local query, _ = req:query()
      local function given(name: string): string
        return if query ~= nil then Url.query_first(query, name) or "" else "" end
      end
      local before = math.tointeger(tonumber(given("before"))) or 0
      local kept = id_of(given("kept"))
      if kept ~= nil then
        local loaded, whole, _ = kept_parts(s, kept)
        if loaded == nil or before <= 0 then
          return Request.kept(Paging.older("", 0, false, true))
        end
        local named = Paging.kept(kept)
        return Request.kept(older_page(s, Lanes.draw_all(whole, "&" .. named), before, named))
      end
      local lane = Request.lane_of(s, req)
      if lane == nil or "painted=" .. given("painted") ~= log_named(lane) then
        return Web.html(Html.trust(Paging.older("", 0, false, true)), { headers = { ["cache-control"] = "no-store", ["hx-trigger"] = "agentStale" } })
      end
      local whole, _ = Lanes.history(s, lane)
      return Request.kept(older_page(s, Lanes.draw_all(whole, ""), before, log_named(lane)))
    end),
    -- The body of a shut box the page was drawn without ([`LogView.draw`]), as the reader opens it: a live session's, or
    -- a kept one's (`kept`); "" where the log no longer has it.
    Web.get("/ui/fold", function(req: Web.Request): Web.Response
      local query, _ = req:query()
      local key = if query ~= nil then Url.query_first(query, "key") or "" else "" end
      local kept = id_of(if query ~= nil then Url.query_first(query, "kept") or "" else "" end)
      if key:match("^t%-[%w_%-]+:%a+$") == nil then return Request.html(Html.escape("")) end
      local whole: {View.Cell} = {}
      if kept ~= nil then
        local _, got, _ = kept_parts(s, kept)
        whole = got
      else
        local lane = Request.lane_of(s, req)
        if lane == nil then return Request.html(Html.escape("")) end
        local got, _ = Lanes.history(s, lane)
        whole = got
      end
      local body = LogView.fold_body(whole, key)
      return Request.html(if body ~= nil then Lanes.linked_html(s, body) else Html.escape("") end)
    end),
    Web.post("/ui/send", function(req: Web.Request): Web.Response
      if not Request.from_page(s, req) then return Request.not_from_page("a command") end
      local form = Request.form(req)
      if form == nil then return Web.text("not a form\n", { status = 400 }) end
      local text = Url.query_first(form, "text") or ""
      local shas = Url.query_all(form, "image")
      if text:match("^%s*$") and #shas == 0 then return Web.empty(204) end
      if #text > Request.MAX_FORM then return Request.fail("that command is too long") end
      if #shas > MAX_IMAGES then
        return Request.fail("at most " .. String.counted(MAX_IMAGES, "picture") .. " to a message")
      end
      local images: mut {Json.Value} = {}
      for _, sha in ipairs(shas) do
        local held = s.pics.get(sha)
        if held == nil then
          return Request.fail("a picture is gone from the server: add it again")
        end
        images[#images + 1] = { media_type = held.media, data = Codec.base64(held.data) }
      end
      local lane = Lanes.lane_for(s, req)
      if lane == nil then return Request.fail("that session is not live") end
      if #lane.ran > 0 then
        local lines: mut {string} = {}
        for _, call in ipairs(lane.ran) do
          lines[#lines + 1] = "[you ran " .. call .. "]"
        end
        text = table.concat(lines, "\n") .. "\n" .. text
        lane.ran = {}
      end
      -- When and where the reader sent it, so the session knows their local time: a last line the log does not show.
      local sent = Stream.sent_line(Clock.now_ns(), Request.zone(req), Page.prefs_of(req).tz)
      if sent ~= "" then text = text .. "\n\n" .. sent end
      return Stream.send(s, lane, if lane.facts.busy then "steer" else "prompt" end, text, images)
    end),
    -- What the page read of a session: the newest stamp it has shown, in view, while visible (times.js). Every
    -- other page of that session drops its "New" line, since the reader has seen what follows it.
    Web.post("/ui/read", function(req: Web.Request): Web.Response
      if not Request.from_page(s, req) then return Request.not_from_page("a read") end
      local form = Request.form(req)
      if form == nil then return Web.text("not a form\n", { status = 400 }) end
      local id = id_of(Url.query_first(form, "session") or "")
      local at = math.tointeger(tonumber(Url.query_first(form, "at") or ""))
      local now = Clock.now_ns() // 1000000000
      if id == nil or id <= 0 or at == nil or at <= 0 then
        return Web.text("name a session and a time\n", { status = 400 })
      end
      if at > now then at = now end
      if at > Lanes.read_of(s, id) then
        Lanes.mark_read(s, id, at)
        s.directory.forget_list()
      end
      local from = req:header("x-agent-page") or ""
      for one, lane in pairs(s.pages) do
        if one ~= from and lane.facts.session == id then
          -- Into <span id="read">, which every page has (an oob swap that finds no target reloads the page).
          Lanes.to_page(s, one, { event = "log", data = Html.raw(View.read_mark(at)) })
        end
      end
      return Web.empty(204)
    end),
    -- A box or a group the reader opened or shut by hand (key as [`View.opened`] says), drawn so from then on.
    Web.post("/ui/open", function(req: Web.Request): Web.Response
      if not Request.from_page(s, req) then return Request.not_from_page("an open") end
      local form = Request.form(req)
      if form == nil then return Web.text("not a form\n", { status = 400 }) end
      local key = Url.query_first(form, "key") or ""
      local open = Url.query_first(form, "open")
      if #key > 200 or key:match("^g?:?t%-[%w_%-]+:?%a*$") == nil or (open ~= "1" and open ~= "0") then
        return Web.text("name a box and open 1 or 0\n", { status = 400 })
      end
      Lanes.mark_open(s, key, open == "1")
      -- The reader's other s.pages open or shut it too.
      local from = req:header("x-agent-page") or ""
      local span = Lanes.opened_span(s)
      for one, _ in pairs(s.pages) do
        if one ~= from then Lanes.to_page(s, one, { event = "log", data = span }) end
      end
      return Web.empty(204)
    end),
  }
end

return Stream
