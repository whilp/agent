--- A live session's page as it opens and goes on: what a page that loads afresh is drawn (its history, from the
--- saved session up to the cut, then its lane's log as it is now, bottom first), its stream of events (/ui/events), and
--- what it posts to its session (/ui/send) and of its reader (/ui/read, /ui/open). A kept session's page too.

local Clock = require("cosmic.clock")
local Codec = require("cosmic.codec")
local Events = require("cmd.cosmic.agent.web.events")
local Json = require("cosmic.json")
local Lane = require("cmd.cosmic.agent.web.lane")
local Lanes = require("cmd.cosmic.agent.web.lanes")
local Log = require("cmd.cosmic.agent.web.log")
local Page = require("cmd.cosmic.agent.web.page")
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

Stream.TAIL = 32 * 1024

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
function Stream.send(s: Server, lane: Lane, kind: string, text?: string, images?: {Json.Value}): Web.Response
  if s.store ~= nil then
    if kind == "prompt" then lane.sent_at = Clock.monotonic_ns() end
    Events.note(s.store, "cmd", kind, nil, lane.facts.session, { images = if images ~= nil and #images > 0 then #images else Json.null end })
  end
  local line = if text == nil then Json.encode({ type = kind })
    elseif images ~= nil and #images > 0 then Json.encode({ type = kind, text = text, images = Json.array(images) })
    else Json.encode({ type = kind, text = text }) end
  if kind == "resume" and lane.facts.busy then return Request.fail("a turn is on") end
  local ok, trouble = lane.send(assert(line))
  if not ok then return Request.fail("the session: " .. trouble) end
  -- The rpc tells no start of a resumed turn: the view hears of it here, so a failed turn's cell says Retrying.
  if kind == "resume" then Lanes.feed(s, lane, '{"type":"retry"}') end
  return Web.empty(204)
end

function Stream.past_view(s: Server, given: string): string?, string
  local id = id_of(given)
  if id == nil then return nil, "a session's id is a number" end
  local loaded, html, why = Lanes.saved_log(s, id)
  if loaded == nil then return nil, why end
  -- Its own effort, where its config keeps one, for the composer bar on its page.
  local effort = ""
  local lookup = s.options.library.config
  if lookup ~= nil then
    local config, _ = lookup(id)
    if config ~= nil then effort = config.effort or "" end
  end
  local one = s.directory.summary(id)
  local shown_page = LogView.past(id, loaded.model, loaded.messages, html, s.options.wake ~= nil and Server.live(s, id) == nil, effort, loaded.ats,
    if one ~= nil then one.ref else nil end)
  return Lanes.linked(s, shown_page), ""
end

--- A lane's log as the page draws it: its saved messages up to the cut (the session's start in this server, or where
--- its log last went past its limits), then its log's cells ([`cmd.cosmic.agent.web.log`]). Its parts, top first
--- ("Context cleared" first where the context was), and whether it has any but that note.
local function history(s: Server, lane: Lane): {string}, boolean
  local parts: mut {string} = {}
  local id = lane.facts.session
  if id <= 0 then return parts, false end
  local note = lane.intro:match('^<div id="log" hx%-swap%-oob="innerHTML">(.*)</div>$')
  if note ~= nil then parts[1] = note end
  -- Read and drawn as a kept session's page is ([`Lanes.saved_log`]), up to the cut; not read where the log holds it all.
  local loaded: Sessions.Loaded? = nil
  local drawn: {Json.Value} = {}
  if lane.cut > 0 then
    local got, got_html, _ = Lanes.saved_log(s, id)
    loaded, drawn = got, got_html
  end
  if loaded ~= nil then
    local slice: mut {Json.Value} = {}
    local html: mut {Json.Value} = {}
    for i, m in ipairs(loaded.messages) do
      if i <= lane.cut then
        slice[#slice + 1] = m
        html[#html + 1] = Json.string_of(drawn[i]) or ""
      end
    end
    if #slice > 0 then
      local open = if lane.cut_open ~= 0 then lane.cut_open else nil end
      for _, part in ipairs(LogView.history_parts(id, slice, html, open, loaded.ats, Lanes.read_of(s, id))) do
        parts[#parts + 1] = part
      end
    end
  end
  for _, cell in ipairs(lane.log.cells) do
    parts[#parts + 1] = cell
  end
  return parts, #parts > (if note ~= nil then 1 else 0 end)
end

--- The header, the totals and the rest of the page around the log as they are now, out of band.
local function now_html(s: Server, lane: Lane): string
  return Log.around(lane.log) .. Lanes.header_html(s, lane) .. View.meta(lane.view) .. LogView.ask(lane.view)
end

--- Where the last of `parts` that fits `limit` bytes starts (at least the last part).
local function tail_start(parts: {string}, limit: integer): integer
  local first, size = #parts, #(parts[#parts] or "")
  while first > 1 and size + #parts[first - 1]! <= limit do
    first = first - 1
    size = size + #parts[first]!
  end
  return first
end

--- The least of a shut box's body ([`lazy`]) that is left out of the log as a page is drawn it: smaller ones stay.
local LAZY_MIN <const> = 512

--- `html` with the bodies of its shut code and output boxes left out, each fetched from /ui/fold as the reader opens it.
--- About four fifths of a long session's bytes are what its calls ran and printed, which the reader sees only in those
--- boxes. A box the reader opened (` open`) keeps its body.
local function lazy(html: string): string
  local out: mut {string} = {}
  local i = 1
  while true do
    local at, stop, kind, key = html:find('<details class="(%a+)" data%-key="(t%-[%w_%-]+:%a+)">', i)
    if at == nil or stop == nil then break end
    local summary_end = html:find("</summary>", stop, true)
    local close = html:find("</details>", stop, true)
    out[#out + 1] = html:sub(i, at - 1)
    if key ~= nil and (kind == "code" or kind == "output") and summary_end ~= nil and close ~= nil and summary_end < close and
        close - summary_end - 10 >= LAZY_MIN then
      out[#out + 1] = '<details class="' .. kind .. '" data-key="' .. key .. '" hx-get="/ui/fold?key=' .. key ..
        '" hx-trigger="toggle once" hx-swap="beforeend">' .. html:sub(stop + 1, summary_end + 9) .. "</details>"
    else
      out[#out + 1] = if close ~= nil then html:sub(at, close + 9) else html:sub(at, stop) end
    end
    i = if close ~= nil then close + 10 else stop + 1 end
  end
  out[#out + 1] = html:sub(i)
  return table.concat(out)
end

--- The log's parts as a page is drawn them: each [`lazy`].
local function slim(parts: {string}): {string}
  local out: mut {string} = {}
  for k, part in ipairs(parts) do
    out[k] = lazy(part)
  end
  return out
end

--- The body of the box `key` ([`lazy`]) in `parts`, or nil.
local function fold_body(parts: {string}, key: string): string?
  local needle = ' data-key="' .. key .. '"'
  for k = #parts, 1, -1 do
    local part = parts[k]!
    local at = part:find(needle, 1, true)
    if at ~= nil then
      local summary_end = part:find("</summary>", at, true)
      local close = part:find("</details>", at, true)
      if summary_end ~= nil and close ~= nil and summary_end < close then
        return part:sub(summary_end + 10, close - 1)
      end
    end
  end
  return nil
end

--- The most of the log's earlier parts one fetch of /ui/older gives: about a screenful or two on a phone.
local PAGE <const> = 32 * 1024

--- The element above the log that fetches its earlier parts: those before part `before` of the lane's log as drawn
--- under `mark` (its session and cut). The first fetches at once (`load`: the page has some of what came before before
--- the reader scrolls); each after that when it nears the view (`near`, which app.js sends). Empty where nothing
--- came before. Out of band where `oob`.
local function older(mark: string, before: integer, first: boolean, oob: boolean): string
  local swap = if oob then ' hx-swap-oob="true"' else "" end
  if before <= 0 then return '<div id="older"' .. swap .. "></div>" end
  return '<div id="older"' .. swap .. ' hx-get="/ui/older?painted=' .. mark .. "&amp;before=" .. tostring(before) ..
    '" hx-trigger="' .. (if first then "load" else "near" end) .. '" hx-swap="none"></div>'
end

--- What names a lane's log for its earlier parts: its session and its cut.
local function log_mark(lane: Lane): string
  return tostring(lane.facts.session) .. "." .. tostring(lane.cut)
end

--- The parts of `parts` before part `before` that fit [`PAGE`] (at least one), put above what the log has, and
--- the element that fetches those before them.
local function older_page(s: Server, lane: Lane, parts: {string}, before: integer): string
  local last = math.min(before, #parts)
  if last <= 0 then return older("", 0, false, true) end
  local first = last
  local size = #parts[last]!
  while first > 1 and size + #parts[first - 1]! <= PAGE do
    first = first - 1
    size = size + #parts[first]!
  end
  local data = Lanes.linked(s, table.concat(parts, "", first, last))
  if #data > Lanes.MAX_EVENT then
    data = View.too_long(#data)
  end
  return '<div id="log" hx-swap-oob="afterbegin">' .. data .. "</div>" .. older(log_mark(lane), first - 1, false, true)
end

--- What a page that loads afresh is given: the last of the lane's [`history`] (at most [`Stream.TAIL`]), the element
--- above the log that fetches what came before it a page at a time ([`older`]), then the header and the totals as they
--- are now. A session of any length opens with one event the size of its end.
local function snapshot(s: Server, lane: Lane): {Sse.Event}
  -- No element above the log fetches anything where nothing came before (it may be another session's, after /go).
  local out: mut {Sse.Event} = { { event = "log", data = older("", 0, false, true) } }
  if lane.facts.session <= 0 then return out end
  local whole, any = history(s, lane)
  local parts = slim(whole)
  if not any then
    -- "Context cleared" alone is the log.
    if lane.intro ~= "" then
      out[#out + 1] = { event = "log", data = Lanes.linked(s, lane.intro) }
    end
  else
    -- The bottom goes into the empty log; what came before it goes above.
    local first = tail_start(parts, s.options.tail or Stream.TAIL)
    local data = Lanes.linked(s, table.concat(parts, "", first, #parts))
    if #data > Lanes.MAX_EVENT then
      data = View.too_long(#data)
    end
    out[#out + 1] = { event = "log", data = data .. older(log_mark(lane), first - 1, true, true) }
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
  local whole, _ = history(s, lane)
  local parts = slim(whole)
  -- Only the last of the log (at most [`Stream.TAIL`]): every deferred script waits for the whole document, and a
  -- phone over a tailnet relay never ran the scripts of a 293 KB page. The page fetches the rest a page at a time.
  local first = if #parts > 0 then tail_start(parts, s.options.tail or Stream.TAIL) else 1 end
  local shown: mut {string} = {}
  for i = first, #parts do
    local part = parts[i]!
    shown[#shown + 1] = if #part > Lanes.MAX_EVENT then View.too_long(#part) else part end
  end
  return { log = Lanes.linked(s, table.concat(shown)), mark = painted_mark(lane), older = older(log_mark(lane), first - 1, true, false) }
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
      local initial: mut {Sse.Event} = { { event = "log", data = View.page_mark(page_id) ..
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
        initial = { initial[1]!, { event = "log", data = LogView.clear() } }
        for _, ev in ipairs(snapshot(s, lane)) do
          initial[#initial + 1] = ev
        end
      end
      if sub == nil then
        return Web.text(tostring(why), { status = 503, headers = { ["Retry-After"] = "5" } })
      end
      return Sse.EventStream(req, sub, { retry_ms = 500, initial = initial })
    end),
    -- The log's earlier parts, a page at a time, for the element above the log ([`older`]): those before part
    -- `before` of the log the page was drawn (`painted`, its session and cut). A log drawn afresh since (a context
    -- cleared, a log past its limits) has none of them: the element goes.
    Web.get("/ui/older", function(req: Web.Request): Web.Response
      local lane = Request.lane_of(s, req)
      local query, _ = req:query()
      local painted = if query ~= nil then Url.query_first(query, "painted") or "" else "" end
      local before = math.tointeger(tonumber(if query ~= nil then Url.query_first(query, "before") or "" else "" end)) or 0
      if lane == nil or painted ~= log_mark(lane) or before <= 0 then
        return Request.html(older("", 0, false, true))
      end
      local parts, _ = history(s, lane)
      return Request.html(older_page(s, lane, slim(parts), before))
    end),
    -- The body of a shut box the page was drawn without ([`lazy`]), as the reader opens it: "" where the log no
    -- longer has it.
    Web.get("/ui/fold", function(req: Web.Request): Web.Response
      local lane = Request.lane_of(s, req)
      local query, _ = req:query()
      local key = if query ~= nil then Url.query_first(query, "key") or "" else "" end
      if lane == nil or key:match("^t%-[%w_%-]+:%a+$") == nil then return Request.html("") end
      local parts, _ = history(s, lane)
      local body = fold_body(parts, key)
      return Request.html(if body ~= nil then Lanes.linked(s, body) else "" end)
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
          Lanes.to_page(s, one, { event = "log", data = View.read_mark(at) })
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
