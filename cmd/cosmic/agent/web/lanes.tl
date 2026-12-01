--- The live sessions of a server, as their pages see them: each lane's rpc events turned into the log's HTML and
--- published on its topic (and kept for a page that loads late), its header, the pages connected and what each
--- reader read and opened, the times of its turns, and the sessions asleep. The server's state
--- ([`cmd.cosmic.agent.web.server`]) is the first argument of each.

local Clock = require("cosmic.clock")
local Events = require("cmd.cosmic.agent.web.events")
local Facts = require("cmd.cosmic.agent.web.facts")
local Html = require("cosmic.html")
local Json = require("cosmic.json")
local Htmx = require("cosmic.web.htmx")
local Lane = require("cmd.cosmic.agent.web.lane")
local Line = require("cmd.cosmic.agent.web.line")
local Markdown = require("cosmic.markdown")
local Paging = require("cmd.cosmic.agent.web.paging")
local Protocol = require("cosmic.agent.protocol")
local Request = require("cmd.cosmic.agent.web.request")
local Server = require("cmd.cosmic.agent.web.server")
local Sse = require("cosmic.web.sse")
local View = require("cmd.cosmic.agent.web.view")
local LogView = require("cmd.cosmic.agent.web.view.log")
local Web = require("cosmic.web")
local type Sessions = require("cosmic.agent.sessions")

local id_of = Lane.id_of

local record Lanes
  --- The most cells a lane's view keeps for a page that loads late, and the longest event sent whole.
  KEPT: integer
  MAX_EVENT: integer
end

Lanes.KEPT = 2000
Lanes.MAX_EVENT = 1024 * 1024

--- The first project's id ([`Sessions.HOME`]): the one a session the store names no project of is in.
local HOME <const> = 1
--- The most pages remembered, and the most boxes opened or shut by hand that are kept, and that a page is told.
local PAGES <const> = 200
local OPENED <const> = 2000
local SHOWN_OPENED <const> = 300

--- `cells` drawn, each as a string for the page: see [`LogView.draw`].
function Lanes.draw_all(cells: {View.Cell}, lazy?: string): {string}
  local out: mut {string} = {}
  for i, cell in ipairs(cells) do
    out[i] = Html.raw(LogView.draw(cell, lazy))
  end
  return out
end

--- HTML with its session links made ([`View.link_sessions`]), as this server knows them.
function Lanes.linked(s: Server, html: string): string
  return View.link_sessions(html, s.directory.known, s.root.facts.session, s.directory.refs)
end

--- As [`Lanes.linked`], for markup a view just drew: the links it makes are drawn from templates, in its text alone.
function Lanes.linked_html(s: Server, html: Html.SafeHtml): Html.SafeHtml
  return Html.trust(Lanes.linked(s, Html.raw(html)))
end

--- Sends one of a lane's view's outputs to its pages, and keeps it for a page that loads late where it says so.
function Lanes.publish(s: Server, lane: Lane, out: View.Out)
  lane.seq = lane.seq + 1
  local data = if out.event == "log" then Lanes.linked(s, out.data) else out.data end
  if #data > Lanes.MAX_EVENT then
    data = Html.raw(View.too_long(#data))
  end
  local ev: Sse.Event = { id = tostring(lane.seq), event = out.event, data = data }
  s.hub:publish(lane.topic, ev)
end

--- Remembers page `id` (a connection of /ui/events) and the lane it shows.
function Lanes.remember_page(s: Server, id: string, lane: Lane)
  s.pages[id] = lane
  s.page_order[#s.page_order + 1] = id
  while #s.page_order > PAGES do
    local gone = table.remove(s.page_order, 1)
    if gone ~= nil then s.pages[gone] = nil end
  end
end

--- Sends `ev` to one page only: what is for its reader alone, not kept for replay by others.
function Lanes.to_page(s: Server, id: string, ev: Sse.Event)
  s.hub:publish("page:" .. id, ev)
end

--- A lane's header: its session by its ref ("web/2"), its name and its project's; "" before the session is named.
function Lanes.header_html(s: Server, lane: Lane): string
  local id = lane.facts.session
  if id <= 0 then return "" end
  local one = s.directory.summary(id)
  local p = s.directory.project_of(id)
  -- A project's meta session is always "meta", whatever it was named.
  local name = if id == s.directory.meta_of(p) then "meta" else lane.name end
  return Html.raw(View.session_head(id, if one ~= nil then one.ref else nil end, name, s.directory.project_name(p), p))
end

--- Shows a lane's header on its pages.
function Lanes.header(s: Server, lane: Lane)
  if lane.facts.session <= 0 then return end
  Lanes.publish(s, lane, { event = "log", data = Lanes.header_html(s, lane) })
end

--- The HTML of an assistant's message, or nil for any other message or one with no words.
function Lanes.message_html(m?: Json.Value): string?
  local message = Json.object_of(m)
  if message == nil or message["role"] ~= "assistant" then return nil end
  local words = View.words(message["content"])
  if words == "" then return nil end
  return Html.raw(Markdown.html(words))
end

--- Session `id`'s saved messages, with the HTML of each assistant's words beside them, and its pictures remembered
--- for the page: nil and why where it cannot be read.
function Lanes.saved_log(s: Server, id: integer): Sessions.Loaded?, {Json.Value}, string
  local loaded, why = s.options.library.load(id)
  if loaded == nil then return nil, {}, why end
  s.pics.remember_all(loaded.messages)
  local html: mut {Json.Value} = {}
  for i, m in ipairs(loaded.messages) do
    html[i] = Lanes.message_html(m) or ""
  end
  return loaded, html, ""
end

--- A lane's log as the page draws it: its saved messages up to the cut (the session's start in this server, or where
--- its log last went past its limits), then its view's cells. Its cells, top first ("Context cleared" first where the
--- context was), and whether it has any but that note.
function Lanes.history(s: Server, lane: Lane): {View.Cell}, boolean
  local cells: mut {View.Cell} = {}
  local id = lane.facts.session
  if id <= 0 then return cells, false end
  local cleared = lane.cleared
  if cleared ~= nil then
    cells[1] = { kind = "html", key = "", html = View.cleared_note(cleared) }
  end
  -- Read and drawn as a kept session's page is ([`Lanes.saved_log`]), up to the cut; not read where the view holds it all.
  if lane.cut > 0 then
    local loaded, drawn, _ = Lanes.saved_log(s, id)
    if loaded ~= nil then
      local slice: mut {Json.Value} = {}
      local html: mut {Json.Value} = {}
      for i, m in ipairs(loaded.messages) do
        if i <= lane.cut then
          slice[#slice + 1] = m
          html[#html + 1] = Json.string_of(drawn[i]) or ""
        end
      end
      for _, cell in ipairs(LogView.history_cells(id, slice, html, loaded.ats, Lanes.read_of(s, id))) do
        cells[#cells + 1] = cell
      end
    end
  end
  for _, cell in ipairs(lane.view.cells) do
    cells[#cells + 1] = cell
  end
  return cells, #cells > (if cleared ~= nil then 1 else 0 end)
end

--- When the reader last read session `id` (Unix seconds; 0 for never).
function Lanes.read_of(s: Server, id: integer): integer
  return Json.integer_of(s.reads[tostring(id)]) or 0
end

--- Notes that the reader read session `id` up to `at`, and keeps it.
function Lanes.mark_read(s: Server, id: integer, at: integer)
  s.reads[tostring(id)] = at
  Server.hold_object(s, "ui_read", s.reads)
end

--- Notes that the reader opened (or shut) the box `key` by hand, and keeps the newest of them.
function Lanes.mark_open(s: Server, key: string, open: boolean)
  local order = s.open_order
  for i, one in ipairs(order) do
    if one == key then
      table.remove(order, i)
      break
    end
  end
  order[#order + 1] = key
  local by = View.opened
  by[key] = open
  while #order > OPENED do
    local gone = table.remove(order, 1)
    if gone ~= nil then by[gone] = nil end
  end
  local object: mut {string: Json.Value} = {}
  for k, v in pairs(by) do
    object[k] = v
  end
  Server.hold_object(s, "ui_open", { order = Json.array(order), open = object })
end

--- What the reader opened or shut by hand, the newest SHOWN_OPENED, for a page to apply to what it was sent drawn
--- before (kept events): `<span id="opened" data-keys="{...}">`.
function Lanes.opened_span(s: Server): string
  local order = s.open_order
  local recent: mut {string: Json.Value} = {}
  for i = math.max(1, #order - SHOWN_OPENED + 1), #order do
    local key = order[i]
    local v = if key ~= nil then View.opened[key] else nil end
    if key ~= nil and v ~= nil then recent[key] = v end
  end
  local text = Json.encode(recent) or "{}"
  if text == "[]" then text = "{}" end
  return Html.raw(View.opened_mark(text))
end

--- A turn's times, as the server sees them: from the page's send (or the turn's start) to its first words,
--- and to its end.
local function turn_times(s: Server, lane: Lane, was_busy: boolean, object: {string: Json.Value})
  local store = s.store
  if store == nil then return end
  local now = Clock.monotonic_ns()
  if not was_busy and lane.facts.busy then
    lane.turn_at = if lane.sent_at > 0 then lane.sent_at else now end
    lane.sent_at, lane.first = 0, false
    if lane.turn_at < now then
      Events.note(store, "turn", "start", (now - lane.turn_at) / 1e6, lane.facts.session)
    end
  end
  if lane.turn_at > 0 and not lane.first and object["type"] == "delta" then
    lane.first = true
    Events.note(store, "turn", "first_words", (now - lane.turn_at) / 1e6, lane.facts.session)
  end
  if was_busy and not lane.facts.busy and lane.turn_at > 0 then
    local e = Protocol.event_of(object)
    local trouble = if e ~= nil then e.error else nil end
    Events.note(store, "turn", "total", (now - lane.turn_at) / 1e6, lane.facts.session, {
      ok = e ~= nil and e.ok == true, error = if trouble ~= nil then View.cut(trouble, 200) else Json.null end,
      child = lane ~= s.root })
    if trouble ~= nil and trouble ~= "" then
      Events.note(store, "error", "turn", nil, lane.facts.session, { error = View.cut(trouble, 200) })
    end
    lane.turn_at = 0
  end
end

--- Takes one rpc line of a lane's session: its facts and its view follow it, and what the view draws of it goes to
--- the lane's pages.
function Lanes.feed(s: Server, lane: Lane, line: string)
  local before = lane.facts.session
  local was_busy = lane.facts.busy
  lane.view.now = Clock.now_ns() // 1000000000
  -- Each line is decoded once, here: the view and the lane read the same object.
  local object, _ = Json.decode_object(line)
  if object == nil then return end
  local outs = LogView.render_object(lane.view, object)
  for _, out in ipairs(outs) do
    Lanes.publish(s, lane, out)
  end
  -- Each message the session tells of is saved before it is told (cosmic.agent's add).
  local kind = object["type"]
  local e = Protocol.event_of(object)
  if kind == "message" or (e ~= nil and e.type == "large" and e.of == "message") then
    lane.saved = lane.saved + 1
  end
  -- Past its limit, the view's log starts over here, and what came before is drawn from the saved session; not while
  -- a group of runs is open, whose later boxes go in its cell, nor while a call waits for its result, which fills its box. Only there, not at each prompt: the saved messages
  -- lack what only the log shows (notes, errors, proposals, reports), so a page drawn from them shows a part of it.
  if #lane.view.cells > Lanes.KEPT and lane.view.open == 0 and next(lane.view.boxes) == nil then
    lane.view.cells, lane.cut = {}, lane.saved
  end
  turn_times(s, lane, was_busy, object)
  if e ~= nil and e.type == "cleared" then
    -- The context is empty again: the log starts over, on every page that shows it, and a page that loads late
    -- is given only what came after.
    lane.facts = Facts.cleared(lane.facts)
    lane.view, lane.ran = View.new(lane.facts), {}
    lane.saved, lane.cut = 0, 0
    -- Not a cell: a page that loads afresh is shown it first (the snapshot).
    lane.cleared = e.into or 0
    Lanes.publish(s, lane, { event = "log", data = Html.raw(View.cleared(lane.cleared or 0)) })
    if lane.name ~= "" then Lanes.header(s, lane) end
  elseif e ~= nil and e.type == "name" then
    -- This session's name, or another's of its project (Host.session_rename with an id).
    local id = e.id or lane.facts.session
    local named = if id == lane.facts.session then lane else Server.live(s, id) end
    s.directory.forget_list()
    if named ~= nil then
      named.name = e.name or ""
      Lanes.header(s, named)
    end
  elseif e ~= nil and e.type == "pin" and e.id ~= nil then
    -- A session pinned or unpinned by an agent (Host.session_pin): serve keeps the pins.
    local _, _ = s.directory.pin(e.id!, e.on ~= false)
  elseif e ~= nil and e.type == "archive" and e.id ~= nil then
    -- A session archived by an agent (Host.session_archive): the lists read it again, and an idle one stops.
    s.directory.forget_list()
    local open = Server.live(s, e.id!)
    if e.on ~= false and open ~= nil and open ~= s.root and open.close ~= nil and not open.facts.busy then
      local close = assert(open.close)
      close()
    end
  elseif e ~= nil and e.type == "project" then
    s.directory.forget_list()
  elseif e ~= nil and e.type == "session" and lane.facts.session > 0 then
    if before == 0 then
      -- A session that starts again shows what it said before, ahead of its new turns.
      -- Not kept: a page that loads afresh reads it from the saved messages.
      local id = lane.facts.session
      local loaded, _, _ = Lanes.saved_log(s, id)
      lane.saved = if loaded ~= nil then #loaded.messages else 0 end
      lane.cut = lane.saved
      if loaded ~= nil and #loaded.messages > 0 then
        -- Its end, and #older for the rest, as a page that loads afresh is drawn: never the whole of a long session.
        local parts = Lanes.draw_all(Lanes.history(s, lane), "")
        local first = Paging.tail_start(parts, s.options.tail or Paging.TAIL)
        Lanes.publish(s, lane, { event = "log", data = table.concat(parts, "", first) ..
            Paging.older(Paging.live(id, lane.cut), first - 1, true, true) })
      end
      -- A session that starts again has the name it was given before.
      local one = s.directory.summary(id)
      if one ~= nil and one.name ~= nil then lane.name = assert(one.name) end
      -- Its context as it would be sent again, what its last request held, until its next request says.
      if one ~= nil and one.context > 0 and lane.facts.context == 0 then
        lane.facts.context = one.context
        Lanes.publish(s, lane, { event = "log", data = Html.raw(View.meter(lane.view)) })
      end
    end
    -- The header shows the session's number in its project, its project's name, and its own name.
    Lanes.header(s, lane)
  end
end

--- Notes that the page ran `call` in the session of `req`, for its next prompt (its `ran`); at most 20 kept.
function Lanes.ran(s: Server, req: Web.Request, call: string)
  local lane = Request.lane_of(s, req)
  if lane == nil then return end
  if #lane.ran >= 20 then table.remove(lane.ran, 1) end
  local said = call:gsub("[%c%]]", " ")
  table.insert(lane.ran, said)
  lane.ran_req, lane.ran_call = req, said
end

--- A lane's line of the page's tree of live sessions: its state, in words.
function Lanes.state_of(lane: Lane): string
  if lane.ended then return "ended" end
  if lane.facts.busy then return "working" end
  if lane.facts.session == 0 then return "starting" end
  return "idle"
end

--- The sessions that are kept, not archived and not live, newest first, by id, with their first prompt: siblings of
--- the meta session (the root lane), each of which wakes as its page opens. Those of project `p` alone (less its
--- meta session), where it is given.
function Lanes.asleep(s: Server, p?: integer): {Sessions.Summary}
  local out: mut {Sessions.Summary} = {}
  local id = s.root.facts.session
  if id == 0 then return out end
  local meta = if p ~= nil then s.directory.meta_of(p) else id end
  for _, one in ipairs(s.directory.listed()) do
    if one.id ~= id and one.id ~= meta and Server.live(s, one.id) == nil and one.archived ~= true and
        (p == nil or (one.project or HOME) == p) then
      out[#out + 1] = one
    end
  end
  return out
end

--- As [`Request.lane_of`], but a session that is asleep (a server that started again under an open page) is started
--- again first, so its open page goes on.
function Lanes.lane_for(s: Server, req: Web.Request): Lane?
  local lane = Request.lane_of(s, req)
  if lane ~= nil then return lane end
  local wake = s.options.wake
  if wake == nil then return nil end
  local n = id_of(Request.named_session(req))
  if n == nil then return nil end
  -- A server that just started knows its sessions once the meta session names itself: a page that comes
  -- back at once (its events, after a restart) waits for that, as a 404 would end its event stream for good.
  local root = s.root
  local waited = 0
  while root.facts.session == 0 and not root.ended and waited < 30 * 1000 * 1000 * 1000 do
    local _, _ = Clock.sleep(50 * 1000 * 1000)
    waited = waited + 50 * 1000 * 1000
  end
  for _, one in ipairs(Lanes.asleep(s)) do
    if one.id == n then
      local ok, _ = wake(n, root.facts.session)
      if ok then return Server.live(s, n) end
      return nil
    end
  end
  return nil
end

--- /connect's services ([`Line.SERVICES`]): the settings that keep a secret, each cut out of what the log shows.
local SECRETS <const>: {Line.Service} = Line.SERVICES

--- A function's result as the log shows it, kept with the lane's events so a page that loads afresh shows it too.
--- No secret is kept or shown: the saved ones (/connect's) are cut out of it, whatever made it.
function Lanes.fn_html(s: Server, req: Web.Request, name: string, drawn: Html.SafeHtml): Html.SafeHtml
  local body = Html.raw(drawn)
  local value = s.options.library.value
  if value ~= nil then
    for _, spec in ipairs(SECRETS) do
      local secret = value(spec.setting)
      if secret ~= nil and #secret >= 8 then
        local at = body:find(secret, 1, true)
        while at ~= nil do
          body = body:sub(1, at - 1) .. "(a secret)" .. body:sub(at + #secret)
          at = body:find(secret, at, true)
        end
      end
    end
  end
  -- The lane's view keeps the run of function rows: the newest open, the ones before it folded.
  local lane = Request.lane_of(s, req)
  -- Cutting a secret's text out, for words with no markup, leaves the markup as safe as it was.
  local safe = Html.trust(body)
  local html = if lane ~= nil then LogView.fn_add(lane.view, name, safe) else LogView.fn(name, safe) end
  -- Its cell is kept in the lane's view (fn_add), not sent to the other pages open on the lane: the page that asked
  -- shows the answer itself.
  if lane ~= nil and lane.ran_req == req then lane.view.shown[lane.ran_call] = true end
  return html
end

function Lanes.to_log(s: Server, req: Web.Request, name: string, body: Html.SafeHtml): Web.Response
  local res = Request.html(Lanes.fn_html(s, req, name, body))
  local ok, _ = Htmx.apply(res, { retarget = "#log", reswap = "beforeend" })
  if not ok then return Request.fail("the log") end
  return res
end

return Lanes
