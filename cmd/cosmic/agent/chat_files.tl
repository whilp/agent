--- A chat's files as the chat protocol (doc/guides/internal/chat-protocol.md) has them: its view, written whole, the words
--- streaming in, written alone at most every [`ChatFiles.EVERY_NS`], and the pages of its older turns, all in one
--- folder a frontend reads, named after the chat ([`ChatView.file_name`]). With them goes the chat's front
--- ([`Front`]), which hears what the chat does. Whatever agent answers and whatever frontend reads, the bridge writes
--- a chat through this.
---
---     local wrote: {string: string} = {}
---     local chat = ChatFiles.open({ name = "t7", dir = "/v", front = Front.none(),
---       write = function(path: string, text: string): boolean wrote[path] = text; return true end })
---     chat.show({ terminal = "t7", cwd = "/", state = "idle", messages = {} })
---     assert(wrote["/v/t7.json"] ~= nil)

local type Attach = require("cmd.cosmic.agent.attach")
local ChatView = require("cmd.cosmic.agent.chat_view")
local Clock = require("cosmic.clock")
local Entries = require("cmd.cosmic.agent.chat_entries")
local Front = require("cmd.cosmic.agent.front")
local Json = require("cosmic.json")

local record ChatFiles
  --- One chat's files and front ([`ChatFiles.open`]).
  record Chat
    --- The chat's name, as its frontend gave it (herdr: the terminal's address).
    name: string
    --- The view file, where there is a folder.
    path?: string
    front: Front
    --- The brief that follows the system prompt of a chat of each role its frontend starts (herdr's /help chat).
    briefs: {string: string}
    --- Writes `view` to the view file now, or else (as words stream in) only its `live` words to the live file, at
    --- most once each [`ChatFiles.EVERY_NS`]. A view written empties the live file.
    show: function(view: ChatView.View, now?: boolean)
    --- Whether a show that is not `now` would write at this moment: a caller checks it before it builds the words
    --- streaming in. No counts as a view skipped.
    due: function(): boolean
    --- What the views written since the last call cost, as one JSON line's fields, and starts counting afresh:
    --- views written and skipped, their bytes (all, most) and the milliseconds making them took (all, most).
    perf: function(): mut {string: Json.Value}
    --- Appends `fields` as one JSON line to the perf log ([`Options.log`]), with `ts_ms` and `terminal`.
    note: function(fields: {string: Json.Value})
  end

  --- What [`ChatFiles.open`] reads and writes through.
  record Options
    --- The chat's name, which its files are named after.
    name: string
    front: Front
    briefs?: {string: string}
    --- The folder the files go in; nil writes none.
    dir?: string
    --- Writes `data` to `path` whole ([`Fs.write`]).
    write?: function(path: string, data: string): boolean
    --- The time in seconds since 1970; nil for the system's clock.
    time?: function(): integer
    --- A clock in nanoseconds, for the view's pace; nil writes each view.
    clock?: function(): integer
    --- Appends a line to the perf log; nil keeps none.
    log?: function(line: string)
    --- Where the chat's images become chips ([`ChatView.view`]), for each view [`Chat.show`] writes.
    pictures?: Attach.Pictures
  end

  --- The fewest nanoseconds between two writes of a view while the model streams.
  EVERY_NS: integer
end

ChatFiles.EVERY_NS = 150 * 1000 * 1000

local function seconds(): integer
  return Clock.now_ns() // Clock.seconds(1)
end

--- The files of chat `o.name` in `o.dir` (none where nil), and its front (`o.front`).
function ChatFiles.open(o: ChatFiles.Options): ChatFiles.Chat
  local terminal = o.name
  local time = o.time or seconds
  local dir = o.dir
  local path = if dir ~= nil then dir .. "/" .. ChatView.file_name(terminal) else nil end
  local live_path = if dir ~= nil then dir .. "/" .. ChatView.live_name(terminal) else nil end
  -- Whether the live file holds words, so the next view empties it once.
  local streaming = false
  local clock = o.clock
  local last: integer? = nil
  -- The name last given the front as the terminal's title.
  local titled: string? = nil
  -- What the views cost, for the next perf(); each view also carries the cost of the one before it, and when it
  -- was written (ms since 1970), so the mod can tell how long a view took to reach it.
  local seq, wrote, skipped, bytes, most_bytes, ns, most_ns = 0, 0, 0, 0, 0, 0, 0
  local before_bytes, before_ns = 0, 0
  -- Pages: the whole turns written once beside the view, so a view holds only the turns since ([`ChatView.next_page`]).
  -- `paged` counts the messages in them from the chat's first (let go ones too); a new session starts them again.
  local pages: mut {Json.Value} = {}
  local paged, paged_session = 0, -1
  local function page(view: ChatView.View, write_to: function(path: string, data: string): boolean): integer
    local dropped = view.dropped or 0
    local session = view.session or 0
    if session ~= paged_session or dropped + #view.messages < paged then
      pages, paged, paged_session, before_bytes = {}, 0, session, 0
    end
    local sealed = math.max(0, paged - dropped)
    -- Only a view past a page's bytes has whole turns enough for one; the first view makes all a resumed chat has.
    if before_bytes ~= 0 and before_bytes <= ChatView.PAGE_BYTES then return sealed end
    while dir ~= nil do
      local made = ChatView.next_page(view, sealed, o.pictures)
      if made == nil then break end
      local name = ChatView.page_name(terminal, #pages + 1)
      if not write_to(dir .. "/" .. name, made.text) then break end
      local ref: Json.Value = { file = name, entries = made.entries, bytes = #made.text }
      pages[#pages + 1] = ref
      sealed, paged = made.last, dropped + made.last
    end
    return sealed
  end
  local function write(given: ChatView.View)
    local write_to = o.write
    if path == nil or write_to == nil then return end
    local started = Clock.now_ns()
    seq = seq + 1
    local view: ChatView.View = { terminal = given.terminal, session = given.session, cwd = given.cwd,
      model = given.model, effort = given.effort, state = given.state, error = given.error, live = given.live,
      messages = given.messages, ats = given.ats, dropped = given.dropped, title = given.title, summary = given.summary, asked = given.asked,
      context = given.context, target = given.target, note = given.note, writing = given.writing, ask = given.ask, program = given.program,
      kind = given.kind, keys = given.keys, places = given.places, doc = given.doc, sealed = page(given, write_to), pages = pages }
    local text = ChatView.view(view, time(), { seq = seq, at_ms = started // 1000000, before_bytes = before_bytes,
      before_ms = before_ns / 1e6 }, o.pictures)
    local took = Clock.now_ns() - started
    local _ = write_to(path, text)
    wrote, bytes, ns = wrote + 1, bytes + #text, ns + took
    most_bytes, most_ns = math.max(most_bytes, #text), math.max(most_ns, took)
    before_bytes, before_ns = #text, took
    if streaming and live_path ~= nil then
      local _ = write_to(live_path, "")
      streaming = false
    end
  end
  -- The words streaming in, alone: a small file, so a stream never rewrites the whole view.
  local function write_live(words: string)
    local write_to = o.write
    if live_path == nil or write_to == nil then return end
    local started = Clock.now_ns()
    seq = seq + 1
    local text = ChatView.live(words, seq, started // 1000000)
    local _ = write_to(live_path, text)
    streaming = true
    local took = Clock.now_ns() - started
    wrote, bytes, ns = wrote + 1, bytes + #text, ns + took
    most_bytes, most_ns = math.max(most_bytes, #text), math.max(most_ns, took)
  end
  return {
    name = terminal,
    path = path,
    front = o.front,
    briefs = o.briefs or {},
    show = function(view: ChatView.View, now?: boolean)
      -- The terminal's title follows the chat's name, as each view gives it.
      local named = view.title
      if named == nil and titled == nil then named = Entries.named(view.messages) end
      if named ~= nil and named ~= "" and named ~= titled then
        titled = named
        o.front.title(named)
      end
      if clock == nil or now == true then
        write(view)
        if clock ~= nil then last = clock() end
        return
      end
      local at = clock()
      local before = last
      -- A dropped view is drawn by the next: each holds all, and the message that ends a stream is written now.
      if before ~= nil and at - before < ChatFiles.EVERY_NS then
        skipped = skipped + 1
        return
      end
      last = at
      local words = view.live
      if words ~= nil and words ~= "" then write_live(words) else write(view) end
    end,
    due = function(): boolean
      local before = last
      if clock == nil or before == nil or clock() - before >= ChatFiles.EVERY_NS then
        return true
      end
      skipped = skipped + 1
      return false
    end,
    perf = function(): mut {string: Json.Value}
      local out: mut {string: Json.Value} = { views = wrote, skipped = skipped, bytes = bytes, most_bytes = most_bytes,
        ms = ns / 1e6, most_ms = most_ns / 1e6 }
      wrote, skipped, bytes, most_bytes, ns, most_ns = 0, 0, 0, 0, 0, 0
      return out
    end,
    note = function(fields: {string: Json.Value})
      local log = o.log
      if log == nil then return end
      local line: mut {string: Json.Value} = { ts_ms = Clock.now_ns() // 1000000, terminal = terminal }
      for k, v in pairs(fields) do
        line[k] = v
      end
      local text, _ = Json.encode(line)
      if text ~= nil then log(text .. "\n") end
    end,
  }
end

return ChatFiles
