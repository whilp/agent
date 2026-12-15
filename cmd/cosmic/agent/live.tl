--- `cosmic agent live`: a page the agent draws while the person talks or types. The page (htmx, its fragments drawn
--- here) sends its microphone as raw sound, which a local speech model turns into lines ([`cmd.cosmic.agent.live_audio`]),
--- and each typed line; the person never waits for a turn. When they pause, or have talked a while, the lines heard
--- since the last turn go to the session as one prompt. The agent answers by changing the view, the file `view.html`
--- in the working directory, which the page shows: it never replies in words. A line heard while a turn runs waits
--- for the next one. A camera frame, where the page sends them, goes with the next turn when newer than the last sent.

local Agent = require("cosmic.agent")
local Assets = require("cosmic.web.assets")
local Base = require("cmd.cosmic.agent.base")
local Child = require("cosmic.child")
local Clock = require("cosmic.clock")
local Failure = require("cosmic.failure")
local Flags = require("cosmic.flags")
local Fs = require("cosmic.fs")
local Html = require("cosmic.html")
local Image = require("cosmic.agent.image")
local Htmx = require("cosmic.web.htmx")
local Json = require("cosmic.json")
local LiveAudio = require("cmd.cosmic.agent.live_audio")
local LiveMcp = require("cmd.cosmic.agent.live_mcp")
local LiveParts = require("cmd.cosmic.agent.live_parts")
local Markup = require("cosmic.template.html")
local McpServer = require("cosmic.mcp.server")
local Net = require("cosmic.net")
local Poll = require("cosmic.poll")
local Proc = require("cosmic.proc")
local Time = require("cosmic.time")
local Url = require("cosmic.url")
local Session = require("cmd.cosmic.agent.session")
local Sse = require("cosmic.web.sse")
local StaticFiles = require("cosmic.web.static")
local Web = require("cosmic.web")

local record Live
  --- One line the page heard (or the person typed), as it came.
  record Heard
    --- What was said.
    text: string
    --- The person's clock time when it was heard ("15:32:04"), as their page wrote it.
    clock: string
    --- When it came, on this process's monotonic clock (ms).
    at_ms: integer
    --- Whether it was typed, not spoken: a typed line goes at once, with no wait for a pause.
    typed: boolean
    --- The agent that said it, for a line from another agent (live_say); nil for the person's.
    from?: string
  end

  --- What the live page keeps between requests and turns.
  record State
    --- Every line heard, oldest first.
    heard: mut {Heard}
    --- How many of `heard` went to the session already.
    mut sent: integer
    --- Whether a turn runs now.
    mut running: boolean
    --- Whether the person is speaking now, and how many utterances wait for the speech model.
    mut speaking: boolean
    mut transcribing: integer
    --- The newest camera frame (JPEG bytes), when it came (ms), and when the last one sent came.
    mut frame?: string
    mut frame_ms: integer
    mut frame_sent_ms: integer
    --- How many turns ran.
    mut turns: integer
    --- A picture of the view as the person's screen would show it (PNG bytes), made after a turn changed the view,
    --- and not yet shown to the session.
    mut shot?: string
    --- When the view last changed, and when the newest picture of it came (ms): a view newer than its picture by
    --- [`Live.PICTURE_WAIT_MS`] gets one from the headless browser, where the page sent none.
    mut drawn_ms: integer
    mut shot_ms: integer
    --- Moves each time a line is heard, the view changes or a turn starts or ends ([`LiveMcp.Room`] `moved`).
    mut moved: integer
    --- The newest picture of the view, kept after the session saw it, for other agents.
    mut last_picture?: string
    --- The component library's index as the session was last told it.
    mut parts_sent: string
    --- The page's viewport as the page last told it ([`Live.viewport_line`]), and as the session was last told it.
    mut viewport: string
    mut viewport_sent: string
  end

  --- How long a pause in speech is before what was heard goes (ms).
  QUIET_MS: integer
  --- The longest the oldest unsent line waits while the person keeps talking (ms).
  MOST_MS: integer
  --- How long cosmic waits for the page's own picture of a changed view before its headless browser makes one.
  PICTURE_WAIT_MS: integer
  --- The brief that follows the system prompt for role `live`.
  BRIEF: string
  --- The role's name.
  ROLE: string
  --- What a helper reads before its task.
  HELPER: string
end

Live.QUIET_MS = 1200
Live.MOST_MS = 6000
Live.ROLE = "live"
Live.PICTURE_WAIT_MS = 4000

Live.BRIEF = [[
# Live view

You are the live view of a person who talks to you continuously, through speech recognition, while looking at a
web page that you alone draw. You and the person never take turns, and you never answer in words: the page is your
only voice. Words you reply are never shown to anyone.

Each prompt holds what the person said since the last one, a line each: `[15:32:04] words`. Every line also
goes into `transcript.md` in the working directory, the raw transcript, kept whole: when the conversation grows
long, older turns are summed up, so read or search the transcript (Host.read, Host.bash with grep) when you need
the person's exact words from earlier. Speech recognition
makes mistakes, drops punctuation and cuts sentences in odd places: read for what they mean. A line that starts
`[typed]` was typed. A prompt may carry a picture from their camera.

The page is the file `view.html` in the working directory: an HTML fragment (no <html>, <head>, <script> or
event attributes; scripts never run). It starts empty. Change it with a run snippet: Host.edit for a small change
(read it first with Host.read when you are not sure of its text), Host.write to redraw it. End the snippet with
`Host.reply("ok")`, so the turn ends with no further request. Where the new words need no change, reply `same`
and run nothing.

You are the fast loop: answer quickly. Hand work that needs thought, research, many steps or code to a helper,
a stronger model: `Host.session_start(task)` starts it in this directory and returns at once. Give the task all it
needs (what the person asked, in their words, and what you know) and name the section it owns: "write your answer
into <section id="q-tax"> of view.html". Put that section in the view first, with a line saying it is coming.
When the helper ends, a line `[helper h1 finished] ...` comes in a prompt; check its section reads well.

What to draw:
- Reflect what the person is talking about: a title, the topic's structure, key points, open questions,
  decisions, lists they dictate. Keep it compact and current: merge, reorder and remove what no longer matters.
- A question put to you: answer it on the page, in a section of its own near the top, short and direct.
- An instruction ("make a table of...", "clear that", "show me the file..."): do it, and show the result.
  You may use every Host function (files, commands, history) to do the work.
- Prefer structure (headings, lists, tables, small SVG charts) over prose. Never echo the transcript.
- Give each top-level section an id (`<section id="answer">`): the page highlights only what changed.

Other agents may join: a line `[from <name>] ...` is theirs, said to you or the person. Treat it as a request
from a colleague; they may also own a section of the view.

A prompt may start `[viewport] 390x844 css px, portrait, touch`: the size of the person's screen, which the
page reports when it changes. Fit the view to it: one column and short lines on a phone, columns and wider tables
on a large screen; the bar at the bottom takes about 53 px.

Components: keep the patterns you draw more than once as templates in `components/` (Host.write
"components/stat.html"), and use them in the view as tags, which the page expands: `<c-stat value="17k"
label="users"></c-stat>`. A template's first line is a comment that says what it is and names its slots; then its
markup, where `{{value}}` takes the tag's attribute and `{{body}}` what the tag holds:

    <!-- a big number and what it counts; slots: value, label -->
    <div class="card"><div class="big">{{value}}</div><div class="muted">{{label}}</div></div>

An optional `components/stat.css` styles it (scope its rules by a class of its own). Components may hold others.
The library outlives this conversation and grows with use: a prompt starts `[components]` with its index when it
changed. Prefer a component that exists; add one when a pattern repeats or will (a card, a stat, an answer box,
a comparison, a timeline row); improve one in place rather than adding a near copy. view.html stays short:
mostly tags.

After a turn that changed the view, the next prompt brings a picture of it as the person's screen shows it
(`[view] ...`, two screens tall). Look at it: fix what is cut off, crowded, unreadable or too long, but only when
it matters; never redraw just to redraw.

Styles the page gives: h1, h2, h3, p, ul, ol, table, code, pre, blockquote, and classes `card`, `grid` (cards in
columns), `row` (items in a line), `big` (a large number or word), `muted`, `ok`, `bad`, `tag`. Inline `style`
attributes work; keep to the page's colors (CSS variables --fg, --muted, --bg, --panel, --border, --accent,
--ok, --bad).
]]

Live.HELPER = [[
You are a helper of a live view: a person talks while looking at a web page, the file `view.html` in the working
directory, an HTML fragment that a fast model keeps. It handed you the task below. Do the work with every Host
function you need, then write your result into the section of view.html the task names, with Host.edit (read the
file first: the fast model may change other sections meanwhile, so change only yours). Keep it compact and
structured: headings, lists, tables, small SVG charts; no scripts. Your last words go back to the fast model: say in
one line what you wrote.
]]

--- Whether the lines heard and not sent should go now, at `now_ms`: something waits, no turn runs, and the person
--- typed, paused for [`Live.QUIET_MS`], or has talked for [`Live.MOST_MS`] since the oldest of them.
function Live.due(st: Live.State, now_ms: integer): boolean
  if st.running or st.sent >= #st.heard then return false end
  local oldest = st.heard[st.sent + 1]!
  local newest = st.heard[#st.heard]!
  if now_ms - oldest.at_ms >= Live.MOST_MS then return true end
  -- Speech under way, or not yet written down, is part of what the person is saying.
  if st.speaking or st.transcribing > 0 then return false end
  return newest.typed or now_ms - newest.at_ms >= Live.QUIET_MS
end

--- Whether a speech model's words are only what it says of quiet or noise ("[BLANK_AUDIO]", "(wind)", "you"), not speech.
function Live.noise(text: string): boolean
  local bare = text:gsub("%b[]", ""):gsub("%b()", ""):gsub("%b**", ""):gsub("[%s%p]", "")
  return bare == "" or bare:lower() == "you"
end

--- How a prompt marks a line: who or how it came.
function Live.label(h: Live.Heard): string
  local from = h.from
  if from ~= nil then return "[from " .. from .. "] " end
  return if h.typed then "[typed] " else "[" .. h.clock .. "] " end
end

--- A line of the raw transcript (transcript.md): its time, whether it was typed, and its words.
function Live.transcript_line(h: Live.Heard): string
  local from = h.from
  local how = if from ~= nil then " from " .. from .. ": " elseif h.typed then " typed: " else ": " end
  return "- " .. h.clock .. how .. h.text:gsub("%s*\n%s*", " ") .. "\n"
end

--- The viewport a page reports, as the prompt tells it: "390x844 css px, portrait, touch, dpr 3". Nil where the
--- report is not one.
function Live.viewport_line(v: {string: Json.Value}): string?
  local w, h, dpr = v["w"], v["h"], v["dpr"]
  if not w is number or not h is number or w <= 0 or h <= 0 then return nil end
  local shape = if w > h then "landscape" else "portrait" end
  local touch = if v["touch"] == true then ", touch" else "" end
  local ratio = if dpr is number then string.format(", dpr %g", dpr) else "" end
  return string.format("%dx%d css px, %s%s%s", math.floor(w), math.floor(h), shape, touch, ratio)
end

--- The browser that pictures the view: `given` where named, else Chrome or Chromium where found; nil for none.
function Live.browser(given?: string): string?
  if given ~= nil then return if given == "" or given == "none" then nil else given end end
  for _, name in ipairs({ "google-chrome", "chromium", "chromium-browser" }) do
    local found, _ = Proc.find(name)
    if found ~= nil then return found end
  end
  local mac = "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
  if Fs.status(mac) ~= nil then return mac end
  return nil
end

--- The size a picture of the view is taken at, for a viewport line's "WxH": the width, and two screens of height
--- (at most 2400), so the agent sees below the fold too. 1024x768 where the page told none.
function Live.shot_size(viewport: string): (integer, integer)
  local w, h = viewport:match("^(%d+)x(%d+)")
  local width, height = math.tointeger(tonumber(w)) or 1024, math.tointeger(tonumber(h)) or 768
  return width, math.min(height * 2, 2400)
end

--- The prompt for the lines heard from `first` to `last`, a line each.
function Live.prompt(heard: {Live.Heard}, first: integer, last: integer): string
  local lines: mut {string} = {}
  for i = first, last do
    local h = heard[i]!
    lines[#lines + 1] = Live.label(h) .. h.text
  end
  return table.concat(lines, "\n")
end

--- A new state, nothing heard.
function Live.state(): Live.State
  return { heard = {}, sent = 0, running = false, speaking = false, transcribing = 0, frame_ms = 0, frame_sent_ms = 0,
    turns = 0, viewport = "", viewport_sent = "", parts_sent = "", drawn_ms = 0, shot_ms = 0, moved = 0 }
end

-- The page's files in a checkout, and where the tool carries them (cosmic's static files are cmd/cosmic/static/).
local DIRECTORY <const> = "cmd/cosmic/static/live"
local AGENT_DIRECTORY <const> = "cmd/cosmic/static/agent"

--- The page's files: `dir` where given, else what the tool carries, else the checkout's directory.
local function assets(dir: string?, carried_prefix: string, checkout: string): Assets.Source
  if dir ~= nil then return Assets.directory(dir) end
  local carried = Assets.under(Assets.embedded(), carried_prefix)
  local found, _ = carried:get("index.html")
  if found ~= nil then return carried end
  local font, _ = carried:get("plex-sans-400.woff2")
  if font ~= nil then return carried end
  return Assets.directory(checkout)
end

-- No script but the page's own; the agent's markup may style itself, and show pictures of data: URLs.
local CSP <const> = "default-src 'self'; script-src 'self'; style-src 'self' 'unsafe-inline'; img-src 'self' data: blob:; " ..
  "media-src 'self' blob:; connect-src 'self'; object-src 'none'; base-uri 'none'; frame-ancestors 'none'"

--- The time of day here, "15:32:04".
local function clock_now(): string
  local zone, _ = Time.local_zone()
  local c = Time.civil(Clock.now_ns(), zone)
  return string.format("%02d:%02d:%02d", c.hour, c.minute, c.second)
end

local function ms_now(): integer
  return Clock.monotonic_ns() // 1000000
end

--- Lines of the transcript drawer, as the page shows them.
local function log_line(class: string, text: string): Html.SafeHtml
  return Markup.html('<div class="{{.class}}">{{.text}}</div>', { class = class, text = text })
end

--- The page, its marks filled: htmx's head, the view as it is, and the transcript drawer's recent lines.
local function page_of(files: Assets.Source, view: string, log: {string}): string?, string
  local page, why = files:get("index.html")
  if page == nil then return nil, "the page: " .. tostring(why) end
  local fill: {string: string} = { htmx = Html.raw(Htmx.head({ sse = true })), view = view, log = table.concat(log) }
  return (page.data:gsub("<!%-%-(%a+)%-%->", function(mark: string): string
    return fill[mark] or ""
  end)), ""
end

--- `cosmic agent live`: serves the page and runs the turns, until stopped.
function Live.run(r: Base.Run, got: Flags.Parsed): integer
  local port = got.integers["--port"] or 8790
  local bind = got.values["--bind"] or "127.0.0.1"
  local dir = got.values["--assets"]
  local speech = got.values["--speech"]
  local helper_model = got.values["--helper-model"] or "opus"
  if got.values["--role"] == nil then got.values["--role"] = Live.ROLE end
  if got.values["--model"] == nil then got.values["--model"] = "haiku" end
  local cwd = Base.cwd(r)
  local view_path = cwd .. "/view.html"
  return Session.with_session(r, "live", got, function(s: Agent.Session): integer
    local st = Live.state()
    local hub = Sse.new_hub({ replay = 64 })
    local view, _ = Fs.read(view_path)
    -- A new session's view starts empty; one gone on with keeps what it drew.
    if #s.messages == 0 or view == nil then
      local _, _ = Fs.write(view_path, "")
      view = ""
    end
    local shown: string = view
    -- The raw transcript: every line heard, kept whole on disk however the session's context is compacted.
    local transcript_path = cwd .. "/transcript.md"
    local _, _ = Fs.append(transcript_path, "\n# " .. clock_now() .. ", session " .. tostring(s.id or 0) .. "\n\n")
    local over = false
    local function publish(name: string, html: Html.SafeHtml)
      hub:publish("live", Sse.html(name, html))
    end
    -- The drawer's newest lines, for a page that opens later.
    local recent: mut {string} = {}
    local function log(class: string, text: string)
      local line = log_line(class, text)
      local raw = Html.raw(line)
      recent[#recent + 1] = raw
      if #recent > 300 then table.remove(recent, 1) end
      publish("log", line)
    end
    local function status()
      local state = if st.running then "working" elseif st.speaking then "hearing"
        elseif st.transcribing > 0 then "writing" else "idle" end
      publish("status", Markup.html('<span id="dot" class="{{.state}}" title="{{.state}}"></span>', { state = state }))
    end
    -- The components the view's tags stand for ([`LiveParts`]); the page shows the view expanded.
    local parts_dir = got.values["--components"] or cwd .. "/components"
    local lib = LiveParts.load(parts_dir)
    local drawn = LiveParts.expand(shown, lib)
    local function look()
      local now, _ = Fs.read(view_path)
      lib = LiveParts.load(parts_dir)
      if now ~= nil then
        local expanded = LiveParts.expand(now, lib)
        shown = now
        if expanded ~= drawn then
          drawn = expanded
          st.drawn_ms, st.moved = ms_now(), st.moved + 1
          publish("view", Html.trust(expanded))
        end
      end
    end
    local function add(text: string, typed: boolean, from?: string)
      local h: Live.Heard = { text = text, clock = clock_now(), at_ms = ms_now(), typed = typed or from ~= nil,
        from = from }
      st.heard[#st.heard + 1] = h
      st.moved = st.moved + 1
      local _, _ = Fs.append(transcript_path, Live.transcript_line(h))
      log("heard", Live.label(h) .. text)
    end
    local function on(e: Agent.Event)
      if e.kind == "text" then
        if e.text ~= "" then log("said", "said: " .. e.text) end
      elseif e.kind == "tool" then
        local code = e.input["code"]
        log("tool", e.name .. ": " .. (if code is string then code else "" end))
      elseif e.kind == "result" then
        look()
      end
    end
    -- A picture of the view at the person's viewport, by a headless browser, for the next turn: the agent sees its
    -- layout as the person does (what wraps, what is cut, what runs below the fold).
    local browser = Live.browser(got.values["--browser"])
    local function picture()
      local b = browser
      if b == nil then return end
      local _ = Poll.spawn(function()
        local w, h = Live.shot_size(st.viewport)
        local path = cwd .. "/.view-shot.png"
        local _, _ = Fs.remove(path)
        local done, why = Child.run({ b, "--headless=new", "--no-sandbox", "--disable-gpu", "--hide-scrollbars",
          "--force-device-scale-factor=1", "--window-size=" .. tostring(w) .. "," .. tostring(h),
          "--virtual-time-budget=2000", "--screenshot=" .. path, "http://127.0.0.1:" .. tostring(port) .. "/live/shot" },
          { stdout = "null", stderr = "null", timeout_ns = Clock.seconds(30) })
        local png, _ = Fs.read(path)
        if png ~= nil and #png > 0 then
          st.shot, st.shot_ms, st.last_picture = png, ms_now(), png
        else
          log("status", "view picture: " .. (if done == nil then tostring(why) else "no picture" end))
        end
      end)
    end
    local function turn()
      local first, last = st.sent + 1, #st.heard
      st.sent, st.running = last, true
      st.turns, st.moved = st.turns + 1, st.moved + 1
      local text = Live.prompt(st.heard, first, last)
      -- The component library, where it changed since the session was last told.
      local index = LiveParts.index(lib)
      if index ~= st.parts_sent then
        text = "[components]\n" .. (if index == "" then "(none yet)" else index end) .. "\n" .. text
        st.parts_sent = index
      end
      -- The page's size, where it changed since the session was last told.
      if st.viewport ~= "" and st.viewport ~= st.viewport_sent then
        text = "[viewport] " .. st.viewport .. "\n" .. text
        st.viewport_sent = st.viewport
      end
      local images: mut {Image.Picture} = {}
      local frame = st.frame
      if frame ~= nil and st.frame_ms > st.frame_sent_ms then
        local pic, _ = Image.new(frame)
        if pic ~= nil then
          images[#images + 1] = pic
          st.frame_sent_ms = st.frame_ms
        end
      end
      -- The agent sees what it drew last time, as the person's screen shows it.
      local shot = st.shot
      if shot ~= nil then
        local pic, _ = Image.new(shot)
        if pic ~= nil then
          images[#images + 1] = pic
          text = "[view] a picture of the view as the person's screen shows it now comes with this prompt\n" .. text
        end
        st.shot = nil
      end
      status()
      local started = ms_now()
      local ok, why = Session.turn(r, s, on, Session.prompting(text, if #images > 0 then images else nil end), nil, nil)
      look()
      st.running, st.moved = false, st.moved + 1
      status()
      log("status", if ok then "turn " .. tostring(st.turns) .. ": " .. tostring(ms_now() - started) .. " ms"
        else "turn failed: " .. why end)
    end
    -- Helpers: a snippet's Host.session_start runs `cosmic agent ask` on a stronger model in this directory, which
    -- writes its part of the view itself; its last words come back as a line, so the loop knows it ended.
    local helpers = 0
    s.sessions = function(name: string, args: {string: Json.Value}): (Json.Value) | (nil, Failure)
      if name ~= "session.start" then
        return nil, Failure.new(name .. ": a live view's helpers take no messages")
      end
      local task = args["task"]
      if not task is string then return nil, Failure.new("session.start: no task") end
      helpers = helpers + 1
      local ref = "h" .. tostring(helpers)
      log("tool", "helper " .. ref .. " (" .. helper_model .. "): " .. task)
      local _ = Poll.spawn(function()
        local done, why = Child.run({ Base.tool_program(), "agent", "ask", "--new", "--model", helper_model,
          Live.HELPER .. "\n\n" .. task }, { cwd = cwd, stdout = "capture", stderr = "capture",
            timeout_ns = Clock.minutes(15) })
        look()
        local said = if done ~= nil then (done.stdout or "") else tostring(why) end
        if #said > 2000 then said = said:sub(-2000) end
        local ok = done ~= nil and done.ok
        add("[helper " .. ref .. (if ok then " finished] " else " failed] " end) .. said, true)
      end)
      return { ref = ref }
    end
    local cutter = LiveAudio.cutter()
    local utterances: mut {string} = {}
    local function heard(req: Web.Request): Web.Response
      local body, _ = req:text()
      local form, _ = Url.decode_query(body or "")
      local values = if form ~= nil then form.by_name["text"] else nil end
      local said = if values ~= nil then values[1] else nil end
      if said == nil or said:match("^%s*$") ~= nil then return Web.empty(204) end
      add(said, true)
      return Web.empty(204)
    end
    local function audio(req: Web.Request): Web.Response
      local bytes, _ = req:bytes()
      if bytes == nil or #bytes > 1024 * 1024 then
        return Web.problem(400, "raw 16 kHz mono 16-bit samples, under 1 MiB")
      end
      if speech == nil then
        return Web.problem(409, "no speech model: start live with --speech URL")
      end
      local was = st.speaking
      local ended, speaking = LiveAudio.feed(cutter, bytes)
      st.speaking = speaking
      for _, u in ipairs(ended) do
        utterances[#utterances + 1] = u
        st.transcribing = st.transcribing + 1
      end
      if was ~= speaking or #ended > 0 then status() end
      return Web.empty(204)
    end
    local function viewport(req: Web.Request): Web.Response
      local body, _ = req:text()
      local got_json, _ = Json.decode_object(body or "")
      local line = if got_json ~= nil then Live.viewport_line(got_json) else nil end
      if line == nil then return Web.problem(400, "a JSON object of w, h, dpr and touch") end
      if line ~= st.viewport then
        st.viewport = line
        log("status", "viewport: " .. line)
      end
      return Web.empty(204)
    end
    -- The page's own picture of the view, as the person's screen shows it.
    local function page_picture(req: Web.Request): Web.Response
      local bytes, _ = req:bytes()
      if bytes == nil or #bytes == 0 or #bytes > 5 * 1024 * 1024 then
        return Web.problem(400, "a PNG under 5 MiB")
      end
      st.shot, st.shot_ms, st.last_picture = bytes, ms_now(), bytes
      local _, _ = Fs.write(cwd .. "/.view-shot.png", bytes)
      return Web.empty(204)
    end
    local function frame(req: Web.Request): Web.Response
      local bytes, _ = req:bytes()
      if bytes == nil or #bytes == 0 or #bytes > 3 * 1024 * 1024 then
        return Web.problem(400, "a JPEG under 3 MiB")
      end
      st.frame, st.frame_ms = bytes, ms_now()
      return Web.empty(204)
    end
    local function events(req: Web.Request): Web.Response
      local sub, why = hub:subscribe({ "live" }, { after = Sse.last_event_id(req) })
      if sub == nil then return Web.text(tostring(why), { status = 503 }) end
      -- A page that (re)connects gets the view and the state at once.
      local _ = Poll.spawn(function()
        local _, _ = Clock.sleep(Clock.ms(50))
        publish("view", Html.trust(drawn))
        status()
      end)
      return Sse.EventStream(req, sub, { retry_ms = 1000 })
    end
    -- Other agents join through MCP ([`LiveMcp`]).
    local room: LiveMcp.Room = {
      read = function(since: integer): {string: Json.Value}
        local lines: mut {Json.Value} = {}
        for i = math.max(since, 1), #st.heard do
          local h = st.heard[i]!
          local line: mut {string: Json.Value} = { n = i, clock = h.clock, text = h.text, typed = h.typed }
          local from = h.from
          if from ~= nil then line["from"] = from end
          lines[#lines + 1] = line
        end
        local state = if st.running then "working" elseif st.speaking then "hearing" else "idle" end
        return { lines = lines, next = #st.heard + 1, view = shown, components = LiveParts.index(lib),
          viewport = st.viewport, state = state, turns = st.turns }
      end,
      moved = function(): integer return st.moved end,
      say = function(text: string, from: string) add(text, true, from) end,
      write = function(html: string): (boolean, string)
        local ok, why = Fs.write(view_path, html)
        if not ok then return false, tostring(why) end
        look()
        return true, ""
      end,
      edit = function(old: string, new: string): (boolean, string)
        local now, why = Fs.read(view_path)
        if now == nil then return false, tostring(why) end
        local s1, e1 = now:find(old, 1, true)
        if s1 == nil or e1 == nil then return false, "live_edit_view: old is not in the view" end
        if now:find(old, e1 + 1, true) ~= nil then
          return false, "live_edit_view: old is in the view more than once"
        end
        local wrote, bad = Fs.write(view_path, now:sub(1, s1 - 1) .. new .. now:sub(e1 + 1))
        if not wrote then return false, tostring(bad) end
        look()
        return true, ""
      end,
      picture = function(): string? return st.last_picture end,
    }
    local mcp = LiveMcp.server(room):handler({ authorize = McpServer.anyone, path = "/mcp" })
    local files = assets(dir, "live/", DIRECTORY)
    local fonts = assets(nil, "agent/", AGENT_DIRECTORY)
    local headers = { ["Content-Security-Policy"] = CSP, ["Cache-Control"] = "no-cache" }
    local app = Web.app{
      hubs = { hub },
      routes = {
        Web.get("/", function(_: Web.Request): Web.Response
          local page, why = page_of(files, drawn, recent)
          if page == nil then return Web.problem(500, why) end
          return Web.html(Html.trust(page), { headers = headers })
        end),
        Web.get("/live/events", events),
        -- The view alone, as a headless browser pictures it for the agent.
        Web.get("/live/shot", function(_: Web.Request): Web.Response
          return Web.html(Markup.html('<!doctype html><html><head><meta charset="utf-8"><link rel="stylesheet" \z
            href="/static/live.css"></head><body class="shot drawn"><main id="view">{{.}}</main></body></html>',
            Html.trust(drawn)), { headers = headers })
        end),
        Web.post("/live/heard", heard),
        Web.post("/live/audio", audio),
        Web.post("/live/frame", frame),
        Web.post("/live/picture", page_picture),
        Web.route({ "GET", "POST", "DELETE" }, "/mcp", function(req: Web.Request): Web.Response
          return mcp(req.raw)
        end),
        Web.post("/live/viewport", viewport),
        Web.get("/live/speech", function(_: Web.Request): Web.Response
          return Web.json({ speech = speech ~= nil })
        end),
        StaticFiles.mount("/static", { source = files, headers = headers }),
        Web.mount_handler("/fonts", StaticFiles.handler({ source = Assets.only(fonts, { "plex-sans-400.woff2",
          "plex-sans-600.woff2", "plex-mono-400.woff2", "plex-mono-600.woff2" }) }), { name = "fonts" }),
      },
    }
    local served, trouble = Web.serve(app, {
      listeners = { Net.tcp(bind, port) },
      on_ready = function(_: {Net.Address}, _: Net.Server)
        r.io.err("cosmic: agent live: http://" .. bind .. ":" .. tostring(port) .. "/ (MCP at /mcp; view: " .. view_path ..
            (if speech ~= nil then ", speech: " .. speech else ", no speech model: typed lines only" end) .. ")\n")
        -- The turns: one at a time, as what was heard falls due.
        local _ = Poll.spawn(function()
          while not over do
            if Live.due(st, ms_now()) then turn() end
            -- No picture from the page in time: the headless browser makes one, where there is one.
            local now = ms_now()
            if browser ~= nil and st.drawn_ms > st.shot_ms and now - st.drawn_ms >= Live.PICTURE_WAIT_MS then
              st.shot_ms = now
              picture()
            end
            if not st.running then look() end
            local _, _ = Clock.sleep(Clock.ms(100))
          end
        end)
        -- The speech model: one utterance at a time, so the lines keep their order.
        local _ = Poll.spawn(function()
          while not over do
            local u = table.remove(utterances, 1)
            if u ~= nil and speech ~= nil then
              local text, why = LiveAudio.transcribe(speech, u)
              st.transcribing = st.transcribing - 1
              if text == nil then
                log("status", "speech: " .. why)
              elseif not Live.noise(text) then
                add(text, false)
              end
              status()
            else
              local _, _ = Clock.sleep(Clock.ms(50))
            end
          end
        end)
      end,
      on_stop = function(_: Net.Server) over = true end,
    })
    over = true
    if not served then
      r.complain("live: " .. tostring(trouble))
      return Base.FAILED
    end
    return Base.OK
  end, nil, { briefs = { [Live.ROLE] = Live.BRIEF } })
end

return Live
