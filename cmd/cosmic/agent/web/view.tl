--- The page of `cosmic agent serve` as HTML the server makes: each event of the rpc child becomes
--- fragments that htmx (and its SSE extension) swap into the page, so the page holds no code that
--- builds a message, a tool box or a status.
---
--- One event gives one [`View.Out`]: the SSE event name and its data. The name is `delta`
--- (the words as they arrive, escaped text for the live message) or `log` (a fragment: its
--- top-level `hx-swap-oob` elements update the status, the totals and a tool's output where they
--- are, and the rest is appended to the log).
---
--- All text that came from the model, a tool or a person is escaped here; the one markup that is
--- not is [`cosmic.markdown`]'s, which keeps raw HTML in the text as text.

local Codec = require("cosmic.codec")
local Hash = require("cosmic.hash")
local Html = require("cosmic.html")
local Models = require("cosmic.agent.models")
local Json = require("cosmic.json")
local Markdown = require("cosmic.markdown")
local Highlight = require("cmd.cosmic.agent.web.highlight")
local Time = require("cosmic.time")
local String = require("cosmic.string")
local Facts = require("cmd.cosmic.agent.web.facts")
local human = require("cmd.cosmic.agent.web.human")

local record View
  --- How the log is drawn across events: the words being written, the open groups, the failed turn's cell. What the
  --- session is (its model, totals, whether a turn is on) is its facts ([`cmd.cosmic.agent.web.facts`]), which this
  --- draws and does not keep.
  record State
    --- The session's facts, which [`cmd.cosmic.agent.web.view.log.render_object`] brings up to date before it draws an event.
    mut facts: Facts
    --- Whether the turn on has shown any words or tool call yet.
    mut replied: boolean
    --- The tool calls not yet answered, by id: a result draws its call's box again, with its output.
    tools: mut {string: {string: Json.Value}}
    --- Their ids in the order they run: the rpc's result event names no id, so it is the first here.
    pending: mut {string}
    --- What a call's snippet changed, by id, from its result event, until its result comes.
    changes: mut {string: {Json.Value}}
    --- The words of the answer being written, and how much of them the page shows: only whole
    --- blocks (paragraphs, lists, closed code blocks), rendered, never raw Markdown half written.
    mut live: string
    mut settled: integer
    --- Consecutive run calls are one group row in the log: the id of the one now open (0 for none, which a
    --- message, a prompt or another tool closes), the last id used, each group's counts, and a call's group.
    mut open: integer
    mut seq: integer
    groups: mut {integer: View.Group}
    owner: mut {string: integer}
    --- When the line being drawn came (Unix time, seconds), 0 where it is not known: the stamp on prompts and replies.
    mut now: integer
    --- Functions you run in a row are one group ([`cmd.cosmic.agent.web.view.log.fn_add`]): the newest shows open as its own row (id
    --- `fn-N`, 0 for none), the ones before it are folded into one shut "Ran N actions" row (`fg-N`, 0 for
    --- none). A row of the log from the session ends the run. The last id used, and how many are folded.
    mut fn_seq: integer
    mut fn_prev: integer
    mut fn_prev_shut: string
    mut fn_group: integer
    mut fn_n: integer
    --- The calls the page ran that printed a function row, so the prompt after them does not show them again.
    shown: mut {string: boolean}
    --- The failed turn's cell ([`cmd.cosmic.agent.web.view.log.failure`]), nil for none: a retry updates it in place. The last id used, and
    --- whether a retry of it is on (Serve's resume, a `retry` line) and has shown nothing yet.
    mut err?: View.Failure
    mut err_seq: integer
    mut retrying: boolean
  end

  --- What a failed turn's cell says: a short state ("Out of OpenRouter credit"), a link that fixes it ("" for none),
  --- the raw error (shown when the cell opens), the seconds to wait before Retry, and how many tries failed.
  record Failure
    mut id: integer
    mut head: string
    mut link: string
    mut url: string
    mut detail: string
    mut wait: string
    mut tries: integer
  end

  --- A group of run calls (snippets): how many, how many have answered, how many failed, the newest one's first line.
  record Group
    mut n: integer
    mut done: integer
    mut bad: integer
    mut hint: string
    --- When its first action started and its last answered (Unix seconds), 0 where it is not known: the row's time.
    mut start: integer
    mut ended: integer
  end

  --- What the reader opened or shut by hand, by key ("t-<id>:code", "t-<id>:output", "g:t-<id>" for a group by its
  --- first box): true open, false shut. Serve sets it from what it keeps; boxes and groups are drawn so.
  mut opened: mut {string: boolean}

  --- One SSE event for the page.
  record Out
    event: string
    data: string
    --- Whether a page that loads late is sent it again. A delta is not: its message is.
    keep: boolean
  end

  --- A palette query split: the group it names (or ""), and the words to search for.
  record Scope
    group: string
    words: string
  end

  --- A theme of the page: the name `<html data-theme>` takes, and what the palette calls it.
  record Theme
    name: string
    label: string
  end

  --- One row of the command palette.
  record Item
    group: string
    label: string
    hint?: string
    --- Detail columns, shown right of the label in order (a picker's price, size, state ...).
    cols?: {string}
    --- More words the search matches.
    words?: string
    --- "post" is a command to /ui/do (`cmd` and `arg`); "get" loads a fragment into `target`.
    method: string
    url?: string
    target?: string
    --- The URL the browser shows after a "get".
    push?: string
    cmd?: string
    arg?: string
    disabled?: boolean
    --- A row of the line ([`cmd.cosmic.agent.web.line`]) that puts this text in the composer, not a request.
    fill?: string
    --- What Tab puts in the line for this row, shell style ("/model claude-haiku-4-5"), where it is not `fill`.
    mut complete?: string
    --- A function's own row in the line (drawn in mono), not one of its values.
    fn?: boolean
    --- How a "get" swaps its answer into `target` (htmx's hx-swap), "innerHTML" when not given.
    swap?: string
  end

  --- One session in the session list or its detail view.
  record Row
    id: integer
    --- Its name, or its first prompt.
    title: string
    --- "live" (with `state`), "asleep", "archived", or "" for a kept session.
    kind: string
    --- For a live one: working, idle, ended, starting.
    state: string
    started: string
    model: string
    messages: integer
    cost: number
    context: integer
    --- Its first prompt, whole.
    first: string
    parent?: integer
    --- What its detail view offers: continue, archive, unarchive.
    can_continue: boolean
    can_archive: boolean
    here: boolean
    --- The page's address of it, where it is not `/s/<id>` (`/` for the server's first meta session).
    url?: string
    --- Whether it holds messages kept after the reader last read it.
    unread?: boolean
    --- Its number in its project; nil where none is known.
    number?: integer
    --- Its ref, its project's key and its number ("web/2"): the page shows it in place of its unique id; nil where
    --- none is known.
    ref?: string
    --- Whether it is its project's meta session, which the list puts on top.
    meta?: boolean
    --- When its last message was kept (Unix seconds); nil for none.
    last?: integer
  end

  --- A project, as `/projects` lists it.
  record Project
    id: integer
    --- Its key, what its sessions' refs start with; nil where none is known.
    key?: string
    name: string
    --- How many sessions it holds, not archived.
    sessions: integer
    --- Whether the page is in it.
    here: boolean
  end

  --- A state for a live session that has shown nothing yet.
  new: function(facts?: Facts): View.State
  --- `html` with a stamp for Unix time `at` (seconds) in its first message: an empty `<time class="ts">` the page
  --- fills in and shows on hover, on the marked prompt, or always after /time. Left as it is for `at` 0 or no message.
  stamp: function(html: string, at: integer): string
  --- The settings dialog's forms, with `note` over them. The one named `at` (a key's name) is marked for the page
  --- to scroll to.
  --- A service as /connect shows it.
  record Connection
    --- "GitHub", "OpenRouter", "Anthropic".
    name: string
    --- Whether it is connected, and how: "signed in as whilp", "a key is set", "not connected".
    mut state: string
    mut connected: boolean
    --- What connects it: HTML the view made (a link, a button), or nil.
    mut action?: string
  end

  --- Where the GitHub sign-in stands, as [`cmd.cosmic.agent.web.view.lists.github`] shows it.
  record GithubState
    --- "none" (no App to sign in with), "out", "waiting" (a code is shown) or "in".
    state: string
    --- Who is signed in, where "in".
    login?: string
    --- The code to enter and where, and how often to ask, where "waiting".
    code?: string
    uri?: string
    interval?: integer
    --- Where to install the App on repositories.
    install?: string
    --- The checkout's repository (`owner/name`), whether the App reaches it ([`GithubDevice.Reach`] state, or
    --- "unknown" with why in `why`), and where to fix it.
    repo?: string
    reach?: string
    fix?: string
    why?: string
  end

  cmd: function(text: string): string
  out_link: function(url: string, text: string): string
  --- An error for the page's #notice.
  --- What [`View.link_sessions`] reads of the projects and sessions, beside which ids are sessions.
  record Refs
    --- The name of a project, by its id; nil where none is known.
    project?: function(id: integer): string?
    --- A session's ref ("web/2"), by its unique id; nil where none is known.
    ref?: function(id: integer): string?
    --- The unique id of the session a ref names ("web/2"); nil where none is known.
    find?: function(ref: string): integer?
    --- The page's address of a session, by its unique id ("/s/web/2"); `/s/<id>` where nil.
    url?: function(id: integer): string
  end
  --- `html` with each ref of its text that `refs.find` knows (`web/2`: its project's key and its number) made a chip
  --- that opens that session's page (the root's is `/`, which `root` names): `<a class="sref" href="/s/123">web/2</a>`.
  --- An older message's `#123`, a unique id that `known` takes, is the chip of that session, showing its ref
  --- (`refs.ref`), and so is a link the model wrote as `[#1](123)`. "proposal #6"
  --- is a proposal's chip (`a.pref`, to its card) and "project 3" a project's (`a.pjref`, its name, to `/p/3`). Text
  --- in a tag, an entity, a word (`a#1`), code, pre or another link is left as it is.
  link_sessions: function(html: string, known: function(id: integer): boolean, root: integer, refs?: View.Refs): string
  notice: function(text: string): string
  --- The header's session (`#session`, out of band): its ref ("web/2", or its id where it has none), its name, and
  --- its project's name as its title. `data-id` is its unique id, which the page's script names it by.
  session_head: function(id: integer, ref?: string, name: string, project: string): string
  --- What stands for a part of `bytes` too long to send.
  too_long: function(bytes: integer): string
  --- The log emptied: "Context cleared.", and where its earlier messages went (`into`, 0 for nowhere).
  cleared: function(into: integer): string
  --- The page's own id (`#page`), which it sends back as x-agent-page.
  page_mark: function(id: string): string
  --- The read mark (`#read`): Unix time `at`, up to which the reader read.
  read_mark: function(at: integer): string
  --- The tool boxes open (`#opened`), as JSON `keys`.
  opened_mark: function(keys: string): string
  --- The line over a list of a project's sessions: its name, and where the others are.
  project_line: function(name: string): string
  --- A person's message, escaped; a child session's report to the root ("[child #9 · task] finished its turn. Its
  --- last words:" and them, as serve sends it) is a card that folds: its first line, and its words as markdown.
  user: function(text: string, pictures?: string, shown?: {string: boolean}): string
  --- A child session's report as one line ("#9 count · done" and the gist of its words) that folds open to them.
  report: function(head: string, rest: string): string
  --- A person's prompt as `user` draws it, with `attrs` on its box; a peer's message or a report is left as it is.
  turn: function(html: string, attrs: string): string
  --- `text` escaped for HTML, as markup that may be joined to the page's.
  escape: function(text: string): string
  --- A row's name as the page shows it: its ref ("web/2"), else "#" and its unique id.
  ref_of: function(r: View.Row): string
  --- A row's name in a `.sid` span: its ref, else its unique id (the stylesheet adds its "#").
  sid: function(r: View.Row): string
  --- `text` cut to at most `limit` bytes, at a character's edge.
  cut: function(text: string, limit: integer): string
  --- The text of a message's content, its text blocks joined by a blank line: "" where it has none.
  words: function(content?: Json.Value): string
  --- The most bytes of a tool's output shown.
  LIMIT: integer
  --- The header's tokens and cost, swapped in where they are; the model and the context as data for the composer.
  meta: function(state: View.State): string
  --- A model's name as people say it: "claude-sonnet-4-5" is "Sonnet 4.5", "haiku" is "Haiku", "openai/gpt-5" is "gpt-5".
  model_name: function(id: string): string
  --- How long ago a UTC time ("2026-11-28 18:00:00") was, from `now` (Unix time): "5 min ago", "3 h ago", "2 d ago",
  --- else its day; "" for "".
  ago: function(started: string, now: integer, zone?: Time.Zone): string
  --- [`View.ago`] of a Unix time.
  ago_at: function(at: integer, now: integer, zone?: Time.Zone): string
  --- The line above what came after the reader last read: `<div id="unread" class="unread">`.
  UNREAD: string
  --- A group of actions as its row says it: "Running 3 actions", "Ran 3 actions", "Ran 3 actions (1 failed)".
  actions_name: function(n: integer, done: boolean, failures?: integer, secs?: integer): string
  --- A time a row of actions took, short: "<1s", "40s", "2m 5s", "1h 3m".
  took: function(secs: integer): string
  --- The send and stop buttons and the status line; `live` is false once the session has ended.
  actions: function(state: View.State, live: boolean): string
  --- A plain note in the log, its text escaped.
  note: function(text: string): string
  --- A note in the log that something went wrong, its text escaped.
  bad: function(text: string): string
  --- The pictures of a message's content, as the log shows them; `session` tells the server where to read one.
  pictures_of: function(content?: Json.Value, session?: integer): string
  --- An id made safe for an element's id: letters, digits, `-` and `_` only.
  safe_id: function(id: string): string
  --- A UTC time ("2026-11-28 18:00:00") as Unix time, or nil.
  started_at: function(started: string): integer?
end

View.LIMIT = 8000

View.opened = {}
View.UNREAD = '<div id="unread" class="unread">New</div>'

--- A new drawing of a session, of `facts` (new ones where not given).
function View.new(facts?: Facts): View.State
  return { facts = facts or Facts.new(), replied = false, tools = {}, pending = {},
    changes = {}, live = "", settled = 0, open = 0, seq = 0, groups = {}, owner = {}, now = 0,
    fn_seq = 0, fn_prev = 0, fn_prev_shut = "", fn_group = 0, fn_n = 0, shown = {}, err_seq = 0, retrying = false }
end

function View.escape(text: string): string
  return Html.raw(Html.escape(text))
end
local esc = View.escape

function View.ref_of(r: View.Row): string
  return r.ref or "#" .. tostring(r.id)
end

function View.sid(r: View.Row): string
  if r.ref ~= nil then
    return '<span class="sid ref" data-id="' .. tostring(r.id) .. '">' .. esc(r.ref) .. "</span>"
  end
  return '<span class="sid">' .. tostring(r.id) .. "</span>"
end

function View.user(text: string, pictures?: string, shown?: {string: boolean}): string
  -- The reader's local time, which serve adds last for the session ("[sent Sun 2026-11-29 16:17 PST, ...]"): the
  -- stamp shows it already.
  text = text:gsub("\n\n%[sent [^\n%]]*%]$", "")
  -- The calls the page ran before this prompt ("[you ran /model haiku]" lines, from serve): each a quiet line above it,
  -- but those the log shows already as function rows (`shown`).
  local calls: mut {string} = {}
  local left = text
  while true do
    local call, after = left:match("^%[you ran ([^\n]-)%]\n(.*)$")
    if call == nil or after == nil then break end
    if shown == nil or shown[call] ~= true then calls[#calls + 1] = call end
    left = after
  end
  -- The same shut row as the agent's snippets, "Ran 2 actions"; that you ran them shows in its look (the row of your prompts' color).
  if #calls > 0 then
    local lines: mut {string} = {}
    for i, call in ipairs(calls) do
      lines[i] = '<p class="call ran">' .. esc(call) .. "</p>"
    end
    return '<details class="runs calls by-user"><summary><span class="gs user"><span class="st">›</span><span class="name">' ..
      esc(View.actions_name(#calls, true)) .. '</span></span></summary><div class="runbody">' .. table.concat(lines) ..
      "</div></details>" .. View.user(left, pictures)
  end
  if left ~= text then return View.user(left, pictures) end
  -- The page's start of a role's session ("[begin]", as /tutorial sends it): the session looks empty until it answers.
  if text == "[begin]" then return "" end
  if pictures ~= nil and pictures ~= "" then
    return '<div class="msg user">' .. pictures .. (if text ~= "" then '<div class="said">' .. esc(text) .. "</div>" else "" end) .. "</div>"
  end
  -- A message from another session of the tree (Host.session_send): a shut row like a group of actions, "Message from
  -- #9"; its words show when it is opened.
  local from, said = text:match("^%[from #([%w/-]+)%] (.*)$")
  if from ~= nil and said ~= nil then
    -- An older message names its sender by its unique id ("#9"); a newer one by its ref ("web/2").
    local sender = if from:find("/", 1, true) ~= nil then from else "#" .. from end
    return '<details class="runs msg peer"><summary><span class="gs peer"><span class="st">←</span><span class="name">Message from ' ..
      esc(sender) .. '</span></span></summary><div class="runbody md">' .. Html.raw(Highlight.markdown(Markdown.html(said))) .. "</div></details>"
  end
  local head, rest = text:match("^(%[child #%d+[^\n]*)\n\n(.*)$")
  if head == nil and text:match("^%[child #%d+") ~= nil and text:find("\n", 1, true) == nil then
    head, rest = text, ""
  end
  if head == nil or rest == nil then return '<div class="msg user">' .. esc(text) .. "</div>" end
  return View.report(head, rest)
end

--- `head` is "[child #9 · count] finished its turn. Its last words:" (or "[child #9] ended its turn early: why").
function View.report(head: string, rest: string): string
  local id, name, what = head:match("^%[child #(%d+) · (.-)%] (.*)$")
  if id == nil then
    id, what = head:match("^%[child #(%d+)%] (.*)$")
    name = ""
  end
  local ok = head:find("finished its turn", 1, true) ~= nil
  local state = what or head
  if ok then
    state = "done"
  else
    state = state:gsub("^ended its turn early: ", "stopped: ")
    state = state:gsub(" It said nothing%.$", "")
  end
  state = state:gsub(" Its last words:$", "")
  -- A shut row like a group of actions: who, its task and how it ended; its words show when it is opened.
  local summary = '<span class="gs ' .. (if ok then "ok" else "bad" end) .. '"><span class="st">' .. (if ok then "✓" else "✗" end) ..
    '</span><span class="name">Report from #' .. (id or "?") .. "</span>" ..
    (if name ~= nil and name ~= "" then '<span class="task">' .. esc(name) .. "</span>" else "" end) ..
    '<span class="state">' .. esc(state) .. "</span></span>"
  local body = if rest ~= "" then '<div class="runbody md">' .. Html.raw(Highlight.markdown(Markdown.html(rest))) .. "</div>" else "" end
  return '<details class="runs msg report' .. (if ok then "" else " bad" end) .. '"><summary>' .. summary .. "</summary>" ..
    body .. "</details>"
end

function View.turn(html: string, attrs: string): string
  -- The calls ran before a prompt come first ([`View.user`]): the prompt's own div takes the attributes.
  local at = 1
  if html:sub(1, 26) == '<details class="runs calls' then
    at = html:find('<div class="msg user"', 1, true) or 1
  end
  if html:sub(at, at + 20) ~= '<div class="msg user"' then return html end
  return html:sub(1, at - 1) .. '<div class="msg user" ' .. attrs .. html:sub(at + 21)
end

function View.stamp(html: string, at: integer): string
  if at <= 0 then return html end
  local from = html:find('<div class="msg ', 1, true)
  -- A report or another session's message is a shut row ("runs msg"): its stamp goes in the row.
  local report = html:find('<details class="msg ', 1, true) or html:find('<details class="runs msg ', 1, true)
  local close: integer? = nil
  if report ~= nil and (from == nil or report < from) then
    local _, e = html:find("<summary>", report, true)
    close = e
  elseif from ~= nil then
    close = html:find(">", from, true)
  end
  if close == nil then return html end
  local tag = '<time class="ts" datetime="' .. Time.format_rfc3339(at * 1000000000) .. '"></time>'
  return html:sub(1, close) .. tag .. html:sub(close + 1)
end

View.cut = String.cut

function View.words(content?: Json.Value): string
  if content is string then return content end
  local blocks = Json.array_of(content)
  if blocks == nil then return "" end
  local out: mut {string} = {}
  for _, one in ipairs(blocks) do
    local block = Json.object_of(one)
    if block ~= nil and block["type"] == "text" then
      local text = Json.string_of(block["text"])
      if text ~= nil and text ~= "" then out[#out + 1] = text end
    end
  end
  return table.concat(out, "\n\n")
end

--- The pictures of a message's content as HTML: each a thumbnail that opens the picture. The sha is the event's own, or of
--- the bytes where a kept session gives them; `session` tells the server where to read one it no longer holds.
function View.pictures_of(content?: Json.Value, session?: integer): string
  local blocks = Json.array_of(content)
  if blocks == nil then return "" end
  local out: mut {string} = {}
  for _, one in ipairs(blocks) do
    local block = Json.object_of(one)
    local source = if block ~= nil then Json.object_of(block["source"]) else nil end
    if block ~= nil and block["type"] == "image" and source ~= nil then
      local sha = Json.string_of(source["sha"])
      local data = Json.string_of(source["data"])
      if sha == nil and data ~= nil then sha = Hash.hex_sha256((Codec.unbase64(data)) or data) end
      if sha ~= nil and sha:match("^%x+$") ~= nil then
        local url = "/ui/img/" .. sha .. (if session ~= nil and session > 0 then "?s=" .. tostring(session) else "" end)
        out[#out + 1] = '<a class="pic" href="' .. url .. '" target="_blank"><img src="' .. url .. '" alt="a picture" loading="lazy"></a>'
      end
    end
  end
  if #out == 0 then return "" end
  return '<div class="pics">' .. table.concat(out) .. "</div>"
end

function View.safe_id(id: string): string
  return (id:gsub("[^%w_%-]", "_"))
end

function View.note(text: string): string
  return '<div class="note">' .. esc(text) .. "</div>"
end

function View.bad(text: string): string
  return '<div class="msg bad">' .. esc(text) .. "</div>"
end

function View.model_name(id: string): string
  local wide = id:find("[1m]", 1, true) ~= nil
  local base = (id:gsub("%[1m%]", ""))
  local family, major, minor = base:match("^claude%-(%a+)%-(%d+)%-(%d)%f[%D]")
  if family == nil then family, major = base:match("^claude%-(%a+)%-(%d+)%f[%D]") end
  local name = base
  if family ~= nil and major ~= nil then
    name = family:sub(1, 1):upper() .. family:sub(2) .. " " .. major .. (if minor ~= nil then "." .. minor else "" end)
  elseif base == "haiku" or base == "sonnet" or base == "opus" then
    name = base:sub(1, 1):upper() .. base:sub(2)
  elseif Models.name_of(base) ~= nil then
    name = Models.name_of(base) or base
  elseif base:find("/", 1, true) ~= nil then
    name = base:match("/(.*)$") or base
  end
  return name .. (if wide then " 1M" else "" end)
end
local model_name = View.model_name

--- Days from 1970-01-01 to a day of the (proleptic Gregorian) calendar.
local function days_from_civil(y: integer, m: integer, d: integer): integer
  if m <= 2 then y = y - 1 end
  local era = (if y >= 0 then y else y - 399 end) // 400
  local yoe = y - era * 400
  local doy = (153 * (if m > 2 then m - 3 else m + 9 end) + 2) // 5 + d - 1
  local doe = yoe * 365 + yoe // 4 - yoe // 100 + doy
  return era * 146097 + doe - 719468
end

--- A UTC time ("2026-11-28 18:00:00") as Unix time, nil where it is not one.
function View.started_at(started: string): integer?
  local y, mo, d, h, mi, se = started:match("^(%d+)%-(%d+)%-(%d+)[ T](%d+):(%d+):(%d+)")
  if y == nil or mo == nil or d == nil or h == nil or mi == nil or se == nil then return nil end
  local function n(text: string): integer return math.tointeger(tonumber(text)) or 0 end
  return days_from_civil(n(y), n(mo), n(d)) * 86400 + n(h) * 3600 + n(mi) * 60 + n(se)
end
local started_at = View.started_at

function View.ago(started: string, now: integer, zone?: Time.Zone): string
  local at = started_at(started)
  if at == nil then return started:sub(1, 10) end
  return View.ago_at(at, now, zone)
end

function View.ago_at(at: integer, now: integer, zone?: Time.Zone): string
  -- Its day is the reader's, in `zone` (the page's, from its agent_tz cookie), UTC's where none is given.
  local day = Time.format_date(at * 1000000000, zone)
  local age = now - at
  if age < 0 then return day end
  if age < 60 then return "just now" end
  if age < 3600 then return tostring(age // 60) .. " min ago" end
  if age < 86400 then return tostring(age // 3600) .. " h ago" end
  if age < 7 * 86400 then return tostring(age // 86400) .. " d ago" end
  return day
end

local EFFORT_BARS <const> = { low = 1, medium = 2, high = 3, xhigh = 4, max = 4 }

--- The composer bar's model and effort buttons for a session, swapped in out of band: the model by name (its id in
--- the title; hidden where `model` is ""), the effort as four bars, as many filled as its level (outlined for the
--- model's own, `effort` ""). `kept`: a kept session's, which its read-only page shows in place of the live
--- session's (#kept-chips; the page's style shows one set), and whose tap says /continue first. A tap puts
--- `data-line` in the composer.
function View.chips(model: string, effort: string, kept: boolean): string
  local name = if model ~= "" then model_name(model) else "" end
  local level = if effort ~= "" then effort else "auto" end
  local filled = EFFORT_BARS[level] or 0
  local bars: mut {string} = {}
  for i, x in ipairs({ "2.5", "5.9", "9.3", "12.7" }) do
    local y = tostring(13 - 3 * i)
    bars[i] = '<rect x="' .. x .. '" y="' .. y .. '" width="2" height="' .. tostring(4 + 3 * (i - 1)) .. '" rx=".8"' ..
      (if i <= filled then ' class="on"' else "" end) .. "/>"
  end
  local model_title = if kept then (if model ~= "" then model .. " · " else "" end) .. "/continue first to change it"
    elseif model ~= "" then model .. " (change the model)" else "Change the model" end
  local effort_title = if kept then "effort " .. level .. " · /continue first to change it"
    else "effort " .. level .. " (change how hard the next turn thinks)" end
  local wrap = if kept then "kept-chips" else "live-chips" end
  local prefix = if kept then "kept-" else "" end
  return '<span id="' .. wrap .. '" class="set" hx-swap-oob="true">' ..
    '<button id="' .. prefix .. 'model-chip" type="button" class="model-chip" data-line="' .. (if kept then "/continue" else "/model " end) ..
    '" title="' .. esc(model_title) .. '"' .. (if name == "" then " hidden" else "" end) .. "><span>" .. esc(name) .. "</span></button>" ..
    '<button id="' .. prefix .. 'effort-chip" type="button" class="effort-chip' .. (if effort == "" then " unset" else "" end) ..
    '" data-line="' .. (if kept then "/continue" else "/effort " end) .. '" data-level="' .. esc(level) .. '" title="' .. esc(effort_title) ..
    '" aria-label="' .. esc(effort_title) .. '"><svg class="ico" viewBox="0 0 16 16" aria-hidden="true">' .. table.concat(bars) ..
    "</svg></button></span>"
end

--- The composer bar's context and cache indicators for the live session, swapped in out of band, in whole percent:
--- the context against the session length to aim for (`state.facts.target`; a ring and its share, marked past 100%), and
--- the share of input read from the cache. Each is hidden while it has no number.
function View.meter(state: View.State): string
  local target = if state.facts.target > 0 then state.facts.target else 250000 end
  local pct = if state.facts.context > 0 then math.floor(100 * state.facts.context / target + 0.5) else -1 end
  local ctx_title = "context: " .. human.exact(state.facts.context) .. " " .. human.noun(state.facts.context, "token") .. "; the target is " .. human.exact(target) .. " (setting CONTEXT_TARGET)"
  local ctx = '<span id="st-ctx" hx-swap-oob="true" title="' .. esc(ctx_title) .. '"' ..
    (if pct < 0 then " hidden" elseif pct >= 100 then ' class="warn"' else "" end) ..
    '><svg class="ico" viewBox="0 0 16 16" aria-hidden="true"><circle cx="8" cy="8" r="5.5" opacity=".3"/>' ..
    '<circle id="ring" cx="8" cy="8" r="5.5" transform="rotate(-90 8 8)" pathLength="100" stroke-dasharray="' ..
    tostring(math.min(100, math.max(pct, 0))) .. ' 100"/></svg><span>' .. (if pct >= 0 then tostring(pct) .. "%" else "" end) .. "</span></span>"
  local hit = if state.facts.inputs > 0 then math.floor(state.facts.cached * 100 / state.facts.inputs + 0.5) else -1 end
  local cache = '<span id="st-cache" hx-swap-oob="true" title="cache: share of input tokens read from the cache"' ..
    (if hit < 0 then " hidden" else "" end) .. '><svg class="ico" viewBox="0 0 16 16" aria-hidden="true">' ..
    '<path d="M3 8a5 5 0 0 1 8.6-3.4M13 8a5 5 0 0 1-8.6 3.4M12 2.2v2.8H9.2M4 13.8V11h2.8"/></svg><span>' ..
    (if hit >= 0 then tostring(hit) .. "%" else "" end) .. "</span></span>"
  return ctx .. cache
end

--- The composer bar's budget indicator, swapped in out of band: the share of the budget spent (`percent`, nil where
--- it is not known, which hides it; marked from 80%), and what is left in its title.
function View.budget(percent?: integer, left?: string): string
  return '<span id="st-budget" hx-swap-oob="true" title="' .. esc("budget: " .. (left or "")) .. '"' ..
    (if percent == nil then " hidden" elseif percent >= 80 then ' class="warn"' else "" end) ..
    '><svg class="ico" viewBox="0 0 16 16" aria-hidden="true"><circle cx="8" cy="8" r="5.5"/><path d="M8 4.8v6.4M9.8 6.4c-.4-.7-1.1-1-1.8-1-1 0-1.8.5-1.8 1.3 0 1.9 3.6.9 3.6 2.8 0 .8-.8 1.4-1.8 1.4-.8 0-1.5-.4-1.9-1"/></svg><span>' ..
    (if percent ~= nil then tostring(percent) .. "%" else "" end) .. "</span></span>"
end

--- A picture waiting in the composer: its thumbnail (the server holds it, by `sha`), the field that sends it with
--- the message, and a button that takes it out.
function View.picture_chip(sha: string): string
  local id = esc(sha)
  return '<span class="chip"><img src="/ui/img/' .. id .. '" alt="a picture"><input type="hidden" name="image" value="' .. id ..
    '"><button type="button" class="unpic" aria-label="Remove the picture">✕</button></span>'
end

function View.meta(state: View.State): string
  local parts: mut {string} = {}
  if state.facts.tokens > 0 then
    -- Its tokens; not its cost, which the page no longer shows (Will, 2026-12-01).
    parts[#parts + 1] = human.tokens(state.facts.tokens)
  end
  -- No separator: each fact is its own span, and the header's gap spaces them as it spaces the rest.
  local spans: mut {string} = {}
  for i, part in ipairs(parts) do
    spans[i] = "<span>" .. esc(part) .. "</span>"
  end
  -- The model and effort as data, for a script that asks (the composer bar's buttons are View.chips).
  return '<span id="meta" hx-swap-oob="true" data-effort="' .. Html.raw_attr(Html.escape_attr(state.facts.effort)) ..
    '" data-model="' .. Html.raw_attr(Html.escape_attr(state.facts.model)) .. '" data-name="' .. Html.raw_attr(Html.escape_attr(model_name(state.facts.model))) ..
    '"' .. (if state.facts.tokens > 0 then ' title="' .. human.exact(state.facts.tokens) .. " " .. human.noun(state.facts.tokens, "token") .. '"' else "" end) .. '>' .. table.concat(spans) .. "</span>" ..
    View.chips(state.facts.model, state.facts.effort, false) .. View.meter(state)
end

--- The send and stop buttons and the status line, by whether a turn is on; `live` is false once
--- the session has ended, and then nothing is sent.
function View.actions(state: View.State, live: boolean): string
  local label = if state.facts.busy then "Steer" else "Send" end
  -- A glyph, its word for a reader of the page by sound: Send an arrow up, Steer an arrow that turns into the running
  -- turn. The button's round border is the context ring (app.css, app.js).
  local glyph = if state.facts.busy then '<path d="M4 3v4.5a2.5 2.5 0 0 0 2.5 2.5H12M9.5 7.5 12 10l-2.5 2.5"/>'
    else '<path d="M8 13V3.5M4 7.5 8 3.5l4 4"/>' end
  local shown = '<svg class="ico" viewBox="0 0 16 16" aria-hidden="true">' .. glyph .. '</svg><span class="word">' .. label .. "</span>"
  local disabled = if live then "" else " disabled" end
  local stop = if state.facts.busy and live then '<button id="stop" type="button" hx-post="/ui/stop" hx-swap="none" aria-label="Stop" title="Stop the turn"><svg class="ico" viewBox="0 0 16 16" aria-hidden="true"><rect class="solid" x="3.5" y="3.5" width="9" height="9" rx="1.6"/></svg></button>' else "" end
  local status = if state.facts.busy then "working" else "" end
  return '<div id="actions" class="row" hx-swap-oob="true">' .. stop ..
    '<button id="send" type="submit" aria-label="' .. label .. '" title="' .. label .. ' (Enter)"' .. disabled .. ">" ..
    shown .. "</button></div>" ..
    '<span id="status" hx-swap-oob="true"' .. (if state.facts.busy then ' class="busy"' else "" end) .. ">" .. status .. "</span>"
end

--- A group of actions (snippets the agent ran, functions you ran) as its row says it: "Running an action" or
--- "Running actions" until every one has answered, then "Ran 3 actions", "Ran 3 actions (40s)" or "Ran 3 actions
--- (1 failed, 40s)". `secs` is the time it took, where known; a running row's time is the page's (View.since).
function View.actions_name(n: integer, done: boolean, failures?: integer, secs?: integer): string
  if not done then return if n == 1 then "Running an action" else "Running actions" end end
  local bits: mut {string} = {}
  if failures ~= nil and failures > 0 then bits[#bits + 1] = tostring(failures) .. " failed" end
  if secs ~= nil and secs >= 0 then bits[#bits + 1] = View.took(secs) end
  return "Ran " .. String.counted(n, "action") .. (if #bits > 0 then " (" .. table.concat(bits, ", ") .. ")" else "" end)
end

function View.took(secs: integer): string
  if secs < 1 then return "<1s" end
  if secs < 60 then return tostring(secs) .. "s" end
  if secs < 3600 then
    local m, r = secs // 60, secs % 60
    return tostring(m) .. "m" .. (if r > 0 then " " .. tostring(r) .. "s" else "" end)
  end
  local h, m = secs // 3600, (secs % 3600) // 60
  return tostring(h) .. "h" .. (if m > 0 then " " .. tostring(m) .. "m" else "" end)
end

--- The elements whose text is never linked: code, a link already, and what is not text.
local UNLINKED <const>: {string: boolean} = { code = true, pre = true, a = true, textarea = true, script = true,
  style = true, kbd = true }

function View.link_sessions(html: string, known: function(id: integer): boolean, root: integer, refs?: View.Refs): string
  local project = if refs ~= nil then refs.project else nil end
  local ref = if refs ~= nil then refs.ref else nil end
  local find = if refs ~= nil then refs.find else nil end
  if html:find("#", 1, true) == nil and (project == nil or html:find("roject", 1, true) == nil) and
      (find == nil or html:find("%a/%d") == nil) then
    return html
  end
  local function sref_chip(id: integer, shown: string): string
    local href = if id == root then "/" elseif refs ~= nil and refs.url ~= nil then refs.url(id) else "/s/" .. tostring(id) end
    return '<a class="sref" href="' .. href .. '" title="session ' .. esc(shown) .. '">' .. esc(shown) .. "</a>"
  end
  local out: mut {string} = {}
  local skip = 0
  local function sessions(t: string): string
    if find ~= nil and t:find("%a/%d") ~= nil then
      t = t:gsub("()(%a[%w-]*/%d+)()", function(at: integer, given: string, after: integer): string
        local before = if at > 1 then t:sub(at - 1, at - 1) else "" end
        local following = t:sub(after, after + 1)
        if before:match("[%w&#/;_.:\1-]") ~= nil or following:match("^[%w_/]") ~= nil or following:match("^%.%w") ~= nil then
          return given
        end
        local id = find(given)
        if id == nil or not known(id) then return given end
        return sref_chip(id, given)
      end)
    end
    if t:find("#", 1, true) == nil then return t end
    return (t:gsub("()#(%d+)()", function(at: integer, digits: string, after: integer): string
      local before = if at > 1 then t:sub(at - 1, at - 1) else "" end
      local following = t:sub(after, after)
      local id = math.tointeger(tonumber(digits))
      if before:match("[%w&#/;_\1]") ~= nil or following:match("[%w_]") ~= nil or id == nil or not known(id) then
        return "#" .. digits
      end
      local shown = if ref ~= nil then ref(id) else nil end
      return sref_chip(id, shown or "#" .. digits)
    end))
  end
  -- A session's own name (`span.sid`) is its page's, so it is no link: the text after its tag is left as it is.
  local in_sid = false
  local function text(t: string): string
    if skip > 0 or in_sid then return t end
    -- A proposal ("proposal #6") and a project ("project 3") are chips of their own kinds: held apart as \1n\1
    -- while the sessions' numbers are chipped, so a proposal's number is not taken for a session's.
    local held: mut {string} = {}
    local function hold(chip: string): string
      held[#held + 1] = chip
      return "\1" .. tostring(#held) .. "\1"
    end
    local held_text = t:gsub("([Pp]roposal) #(%d+)", function(word: string, digits: string): string
      return hold('<a class="pref" href="#proposal-' .. digits .. '">' .. word .. " #" .. digits .. "</a>")
    end)
    if project ~= nil then
      held_text = held_text:gsub("([Pp]roject) (%d+)", function(word: string, digits: string): string
        local name = project(math.tointeger(tonumber(digits)) or 0)
        if name == nil or name == "" then return word .. " " .. digits end
        return hold('<a class="pjref" href="/p/' .. digits .. '" title="' .. word .. " " .. digits .. '">' ..
            esc(name) .. "</a>")
      end)
    end
    local chipped = sessions(held_text)
    return (chipped:gsub("\1(%d+)\1", function(n: string): string
      return held[math.tointeger(tonumber(n)) or 0] or ""
    end))
  end
  local at = 1
  while at <= #html do
    local open, close = html:find("<[^>]*>", at)
    if open == nil or close == nil then
      out[#out + 1] = text(html:sub(at))
      break
    end
    out[#out + 1] = text(html:sub(at, open - 1))
    local tag = html:sub(open, close)
    -- A Markdown link the model wrote to a bare number (text #1, target 123) is the chip of that session.
    local target = tag:match('^<a href="(%d+)">$')
    local id = if target ~= nil then math.tointeger(tonumber(target)) else nil end
    if id ~= nil and known(id) then
      local shown = if ref ~= nil then ref(id) else nil end
      local url = if refs ~= nil then refs.url else nil end
      tag = '<a class="sref" href="' .. (if id == root then "/" elseif url ~= nil then url(id) else "/s/" .. tostring(id) end) .. '" title="session ' ..
        esc(shown or "#" .. tostring(id)) .. '">'
    end
    in_sid = tag:find('^<span class="sid') ~= nil
    local ending, name = tag:match("^<(/?)([%w]+)")
    if name ~= nil and UNLINKED[name:lower()] == true and tag:sub(-2) ~= "/>" then
      skip = if ending == "/" then math.max(0, skip - 1) else skip + 1 end
    end
    out[#out + 1] = tag
    at = close + 1
  end
  return table.concat(out)
end

function View.session_head(id: integer, ref?: string, name: string, project: string): string
  local sid = if ref ~= nil then '<span class="sid ref" data-id="' .. tostring(id) .. '">' .. esc(ref) .. "</span>"
    else '<span class="sid">' .. tostring(id) .. "</span>" end
  local about = if project ~= "" then ' title="project ' .. esc(project) .. '"' else "" end
  local text = if name ~= "" then " " .. esc(name) else "" end
  return '<span id="session" hx-swap-oob="true"' .. about .. ' data-id="' .. tostring(id) .. '">' .. sid .. text .. "</span>"
end

function View.too_long(bytes: integer): string
  return '<div class="note">(a part of ' .. tostring(bytes // 1024) .. " KiB was too long to show)</div>"
end

function View.cleared(into: integer): string
  local where = if into > 0 then " Its earlier messages are in #" .. tostring(into) .. "." else "" end
  return '<div id="log" hx-swap-oob="innerHTML"><div class="note">Context cleared.' .. where .. "</div></div>"
end

function View.page_mark(id: string): string
  return '<span id="page" hidden data-page="' .. esc(id) .. '" hx-swap-oob="true"></span>'
end

function View.read_mark(at: integer): string
  return '<span id="read" hidden hx-swap-oob="true" data-at="' .. tostring(at) .. '"></span>'
end

function View.opened_mark(keys: string): string
  return '<span id="opened" hidden hx-swap-oob="true" data-keys="' .. Html.raw_attr(Html.escape_attr(keys)) .. '"></span>'
end

function View.project_line(name: string): string
  return '<div class="dim">' .. esc(name) .. " · /projects for the others</div>"
end

function View.notice(text: string): string
  return '<div class="note bad" role="alert">' .. esc(text) .. "</div>"
end

--- A command as text shows it: mono, escaped.
function View.cmd(text: string): string
  return "<code>" .. esc(text) .. "</code>"
end

--- A link that opens in a new tab, for what a function prints.
function View.out_link(url: string, text: string): string
  return '<a href="' .. Html.raw_attr(Html.escape_attr(url)) .. '" target="_blank" rel="noopener">' .. esc(text) .. "</a>"
end

return View
