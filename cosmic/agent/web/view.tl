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
local Models = require("cosmic.agent.web.models")
local Json = require("cosmic.json")
local Markdown = require("cosmic.markdown")
local Highlight = require("cosmic.agent.web.highlight")
local Show = require("cosmic.agent.show")
local Time = require("cosmic.time")
local String = require("cosmic.string")
local human = require("cosmic.agent.web.human")

local record View
  --- A proposal not yet answered: its id, what it would do, and why the session asks.
  record Ask
    id: integer
    what: string
    why: string
  end
  --- What the fragments show across events: totals, the model, whether a turn is on.
  record State
    --- The proposals not yet answered, oldest first: the line's OK? bar answers the newest ([`View.ask`]).
    asks: mut {View.Ask}
    mut model: string
    mut cost: number
    mut tokens: integer
    --- The input tokens of the last request (cache reads and writes too): how full the context is.
    mut context: integer
    --- The input tokens of every request so far: those read from the cache, and all (read, written and new).
    mut cached: integer
    mut inputs: integer
    --- The effort the next turn thinks at, once one is chosen here ("" for the model's own).
    mut effort: string
    --- The session length to aim for (the CONTEXT_TARGET setting): the composer bar shows the context as a share of it.
    mut target: integer
    mut busy: boolean
    --- Whether the turn on has shown any words or tool call yet.
    mut replied: boolean
    --- The live session's id, 0 until the child names it.
    mut session: integer
    --- Whether the session's last turn did not finish, until a turn starts.
    mut unfinished: boolean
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
    --- How many messages from the person (or another session) this run has shown: a prompt's
    --- data-turn, which a fork counts back from (Serve's "fork" command).
    mut prompts: integer
    --- Consecutive run calls are one group row in the log: the id of the one now open (0 for none, which a
    --- message, a prompt or another tool closes), the last id used, each group's counts, and a call's group.
    mut open: integer
    mut seq: integer
    groups: mut {integer: View.Group}
    owner: mut {string: integer}
    --- When the line being drawn came (Unix time, seconds), 0 where it is not known: the stamp on prompts and replies.
    mut now: integer
    --- Functions you run in a row are one group ([`View.fn_add`]): the newest shows open as its own row (id
    --- `fn-N`, 0 for none), the ones before it are folded into one shut "Ran N actions" row (`fg-N`, 0 for
    --- none). A row of the log from the session ends the run. The last id used, and how many are folded.
    mut fn_seq: integer
    mut fn_prev: integer
    mut fn_prev_shut: string
    mut fn_group: integer
    mut fn_n: integer
    --- The calls the page ran that printed a function row, so the prompt after them does not show them again.
    shown: mut {string: boolean}
    --- The failed turn's cell ([`View.failure`]), nil for none: a retry updates it in place. The last id used, and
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
    --- A row of the line ([`cosmic.agent.web.line`]) that puts this text in the composer, not a request.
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
  new: function(): View.State
  --- A palette row's detail columns, as small spans that line up from row to row.
  cols: function(cols?: {string}): string
  --- The palette's rows that fit `query`, best first, under their groups' titles (at most 40).
  palette: function(items: {View.Item}, query: string): string
  --- A function's result as the log shows it ([`View.fn`]), and `/sessions`'s list.
  fn: function(name: string, body: string, id?: integer, shut?: boolean): string
  fn_sessions: function(rows: {View.Row}, now?: integer, zone?: Time.Zone): string
  --- `/projects`'s list: each project, a link to its meta session (`/p/<id>`).
  fn_projects: function(projects: {View.Project}): string
  --- The group a query's first word names, and the rest of the query.
  scope: function(items: {View.Item}, query: string): View.Scope
  --- The page's themes; the first is the main one.
  THEMES: {View.Theme}
  --- `given` where it names a theme, else the main theme's name.
  theme: function(given?: string): string
  --- The palette's Theme rows, `current` marked.
  theme_items: function(current: string): {View.Item}
  --- A kept session, read only; `html` holds each assistant message's rendered words, by its index; its bar shows `ref` ("web/2").
  past: function(id: integer, model: string, messages: {Json.Value}, html: {Json.Value}, can_continue?: boolean, effort?: string,
    ats?: {integer}, ref?: string): string
  --- `html` with a stamp for Unix time `at` (seconds) in its first message: an empty `<time class="ts">` the page
  --- fills in and shows on hover, on the marked prompt, or always after /time. Left as it is for `at` 0 or no message.
  stamp: function(html: string, at: integer): string
  --- A kept session's messages as the live log draws them, with no bar.
  history: function(id: integer, messages: {Json.Value}, html: {Json.Value}, ats?: {integer}): string
  --- The same, its top-level parts one by one.
  history_parts: function(id: integer, messages: {Json.Value}, html: {Json.Value}, open?: integer, ats?: {integer}, read?: integer): {string}
  --- The session list.
  sessions: function(rows: {View.Row}, archived_too: boolean, now?: integer, zone?: Time.Zone): string
  --- One session's detail view, with what may be done with it.
  info: function(row: View.Row): string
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

  --- Where the GitHub sign-in stands, as [`View.github`] shows it.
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

  github: function(st: View.GithubState, said?: string): string
  --- What /connect prints: one line a service, and, where given, what to do next.
  connections: function(rows: {View.Connection}, said?: string): string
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
  --- What a page that connects afresh is sent first: an empty log and status.
  clear: function(): string
  --- The fragments for one line of the rpc child's events; `state` carries what spans events.
  render: function(state: View.State, line: string): {View.Out}
  --- As `render`, for a line already decoded.
  render_object: function(state: View.State, object: {string: Json.Value}): {View.Out}
  --- A person's message, escaped; a child session's report to the root ("[child #9 · task] finished its turn. Its
  --- last words:" and them, as serve sends it) is a card that folds: its first line, and its words as markdown.
  user: function(text: string, pictures?: string, shown?: {string: boolean}): string
  --- A child session's report as one line ("#9 count · done" and the gist of its words) that folds open to them.
  report: function(head: string, rest: string): string
  proposal: function(object: {string: Json.Value}): string
  proposal_done: function(object: {string: Json.Value}): string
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
  --- The line above what came after the reader last read: `<div id="unread" class="unread">`.
  UNREAD: string
  --- A function's result added to the log: the newest of a run of them shows open, the ones before fold into one
  --- shut "Ran N actions" row (hx-swap-oob parts move them).
  fn_add: function(state: View.State, name: string, body: string): string
  --- A failed turn's error as its cell says it: a short state by what went wrong (no credit, a refused key, a rate
  --- limit, an overloaded or failing server, no network), a link that fixes it where there is one, the raw words.
  failure: function(why: string, model?: string): View.Failure
  --- A group of actions as its row says it: "Running 3 actions", "Ran 3 actions", "Ran 3 actions (1 failed)".
  actions_name: function(n: integer, done: boolean, failures?: integer, secs?: integer): string
  --- A time a row of actions took, short: "<1s", "40s", "2m 5s", "1h 3m".
  took: function(secs: integer): string
  --- The send and stop buttons and the status line; `live` is false once the session has ended.
  actions: function(state: View.State, live: boolean): string
end

View.LIMIT = 8000

View.opened = {}
View.UNREAD = '<div id="unread" class="unread">New</div>'

function View.new(): View.State
  return { asks = {}, model = "", cost = 0, tokens = 0, context = 0, cached = 0, inputs = 0, effort = "", target = 250000, busy = false, replied = false, session = 0, unfinished = false, tools = {}, pending = {},
    changes = {}, live = "", settled = 0, prompts = 0, open = 0, seq = 0, groups = {}, owner = {}, now = 0,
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
      esc(sender) .. '</span></span></summary><div class="runbody md">' .. Highlight.markdown(Html.raw(Markdown.html(said))) .. "</div></details>"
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
  local body = if rest ~= "" then '<div class="runbody md">' .. Highlight.markdown(Html.raw(Markdown.html(rest))) .. "</div>" else "" end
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

--- `text` cut to at most `limit` bytes, at a character's edge.
function View.cut(text: string, limit: integer): string
  if #text <= limit then return text end
  local at = limit
  while at > 0 do
    local byte = text:byte(at + 1)
    if byte == nil or byte < 128 or byte >= 192 then break end
    at = at - 1
  end
  return text:sub(1, at)
end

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
local words = View.words

--- The pictures of a message's content as HTML: each a thumbnail that opens the picture. The sha is the event's own, or of
--- the bytes where a kept session gives them; `session` tells the server where to read one it no longer holds.
local function pictures_of(content?: Json.Value, session?: integer): string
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

local function safe_id(id: string): string
  return (id:gsub("[^%w_%-]", "_"))
end

local function note(text: string): string
  return '<div class="note">' .. esc(text) .. "</div>"
end

local function bad(text: string): string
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
local function started_at(started: string): integer?
  local y, mo, d, h, mi, se = started:match("^(%d+)%-(%d+)%-(%d+)[ T](%d+):(%d+):(%d+)")
  if y == nil or mo == nil or d == nil or h == nil or mi == nil or se == nil then return nil end
  local function n(text: string): integer return math.tointeger(tonumber(text)) or 0 end
  return days_from_civil(n(y), n(mo), n(d)) * 86400 + n(h) * 3600 + n(mi) * 60 + n(se)
end

function View.ago(started: string, now: integer, zone?: Time.Zone): string
  local at = started_at(started)
  if at == nil then return started:sub(1, 10) end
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
--- the context against the session length to aim for (`state.target`; a ring and its share, marked past 100%), and
--- the share of input read from the cache. Each is hidden while it has no number.
function View.meter(state: View.State): string
  local target = if state.target > 0 then state.target else 250000 end
  local pct = if state.context > 0 then math.floor(100 * state.context / target + 0.5) else -1 end
  local ctx_title = "context: " .. human.exact(state.context) .. " " .. human.noun(state.context, "token") .. "; the target is " .. human.exact(target) .. " (setting CONTEXT_TARGET)"
  local ctx = '<span id="st-ctx" hx-swap-oob="true" title="' .. esc(ctx_title) .. '"' ..
      (if pct < 0 then " hidden" elseif pct >= 100 then ' class="warn"' else "" end) ..
      '><svg class="ico" viewBox="0 0 16 16" aria-hidden="true"><circle cx="8" cy="8" r="5.5" opacity=".3"/>' ..
      '<circle id="ring" cx="8" cy="8" r="5.5" transform="rotate(-90 8 8)" pathLength="100" stroke-dasharray="' ..
      tostring(math.min(100, math.max(pct, 0))) .. ' 100"/></svg><span>' .. (if pct >= 0 then tostring(pct) .. "%" else "" end) .. "</span></span>"
  local hit = if state.inputs > 0 then math.floor(state.cached * 100 / state.inputs + 0.5) else -1 end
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
  if state.tokens > 0 then
    parts[#parts + 1] = human.tokens(state.tokens)
    parts[#parts + 1] = string.format("$%.4f", state.cost)
  end
  -- No separator: each fact is its own span, and the header's gap spaces them as it spaces the rest.
  local spans: mut {string} = {}
  for i, part in ipairs(parts) do
    spans[i] = "<span>" .. esc(part) .. "</span>"
  end
  -- The model and effort as data, for a script that asks (the composer bar's buttons are View.chips).
  return '<span id="meta" hx-swap-oob="true" data-effort="' .. Html.raw_attr(Html.escape_attr(state.effort)) ..
    '" data-model="' .. Html.raw_attr(Html.escape_attr(state.model)) .. '" data-name="' .. Html.raw_attr(Html.escape_attr(model_name(state.model))) ..
    '"' .. (if state.tokens > 0 then ' title="' .. human.exact(state.tokens) .. " " .. human.noun(state.tokens, "token") .. '"' else "" end) .. '>' .. table.concat(spans) .. "</span>" ..
    View.chips(state.model, state.effort, false) .. View.meter(state)
end

--- The send and stop buttons and the status line, by whether a turn is on; `live` is false once
--- the session has ended, and then nothing is sent.
function View.actions(state: View.State, live: boolean): string
  local label = if state.busy then "Steer" else "Send" end
  -- Steer leads with an arrow that turns into the running turn; Send is its word alone.
  local shown = if state.busy then '<svg class="ico" viewBox="0 0 16 16" aria-hidden="true"><path d="M4 3v4.5a2.5 2.5 0 0 0 2.5 2.5H12M9.5 7.5 12 10l-2.5 2.5"/></svg><span class="word">' .. label .. "</span>"
    else label end
  local disabled = if live then "" else " disabled" end
  local stop = if state.busy and live then '<button id="stop" type="button" hx-post="/ui/stop" hx-swap="none" aria-label="Stop" title="Stop the turn"><svg class="ico" viewBox="0 0 16 16" aria-hidden="true"><rect class="solid" x="3.5" y="3.5" width="9" height="9" rx="1.6"/></svg></button>' else "" end
  local status = if state.busy then "working" else "" end
  return '<div id="actions" class="row" hx-swap-oob="true">' .. stop ..
    '<button id="send" type="submit" aria-label="' .. label .. '" title="' .. label .. ' (Enter)"' .. disabled .. ">" ..
    shown .. "</button></div>" ..
    '<span id="status" hx-swap-oob="true"' .. (if state.busy then ' class="busy"' else "" end) .. ">" .. status .. "</span>"
end

--- How much of `text` is whole blocks: up to its last blank line or closed code fence outside a
--- code block; 0 where no block has ended yet.
local function settled_length(text: string): integer
  local at, open, cut = 1, false, 0
  while true do
    local nl = text:find("\n", at, true)
    if nl == nil then break end
    local line = text:sub(at, nl - 1)
    if line:match("^%s*```") ~= nil or line:match("^%s*~~~") ~= nil then
      open = not open
      if not open then cut = nl end
    elseif not open and line:match("^%s*$") ~= nil then
      cut = nl
    end
    at = nl + 1
  end
  return cut
end

local function clear_live(): string
  return '<div id="live" hx-swap-oob="innerHTML"></div>'
end

local function clear_resume(): string
  return '<div id="resume" hx-swap-oob="true"></div>'
end

local function count_lines(text: string): integer
  if text == "" then return 0 end
  local _, n = text:gsub("\n", "")
  return n + (if text:sub(-1) == "\n" then 0 else 1 end)
end

local function cut_note(text: string, limit: integer): string, string
  local shown = View.cut(text, limit)
  local left = #text - #shown
  return shown, (if left > 0 then '<span class="more">… and ' .. human.count(left, "byte") .. " more</span>" else "" end)
end

--- The first line of code worth reading in a summary: not blank, not a comment.
local function first_line(code: string): string
  for line in (code .. "\n"):gmatch("(.-)\n") do
    local trimmed = line:match("^%s*(.-)%s*$") or ""
    if trimmed ~= "" and trimmed:sub(1, 2) ~= "--" then
      local short = View.cut(trimmed, 90)
      return short .. (if #short < #trimmed then "…" else "" end)
    end
  end
  return ""
end

--- The input of a tool with no view of its own, as `key=value` words.
local function words_of(input?: {string: Json.Value}): string
  if input == nil then return "" end
  local keys: mut {string} = {}
  for k in pairs(input) do
    keys[#keys + 1] = k
  end
  table.sort(keys)
  local parts: mut {string} = {}
  for _, k in ipairs(keys) do
    local v = input[k]
    local shown = ""
    if v is string then shown = v elseif v ~= nil then shown = Json.encode(v) or "" end
    parts[#parts + 1] = k .. "=" .. shown
  end
  local text = (table.concat(parts, " "):match("^([^\n]*)")) or ""
  local short = View.cut(text, 90)
  return short .. (if #short < #text then "…" else "" end)
end

--- The lines of a diff as HTML, and how many it adds and takes out.
local function diff_html(lines: {string}, lang?: string): string, integer, integer
  local added, removed = 0, 0
  for _, line in ipairs(lines) do
    local first = line:sub(1, 1)
    if line:sub(1, 2) ~= "@@" then
      if first == "+" then added = added + 1 elseif first == "-" then removed = removed + 1 end
    end
  end
  return Highlight.diff_rows(lines, lang), added, removed
end

--- One file's change: its replacements as a diff, open where it is short.
local function change_html(path: string, edits: {Json.Value}): string
  local lines: mut {string} = {}
  for n, e in ipairs(edits) do
    local r = Json.object_of(e)
    if r ~= nil then
      if n > 1 then lines[#lines + 1] = "@@" end
      for _, l in ipairs(Show.diff(Json.string_of(r["old"]) or "", Json.string_of(r["new"]) or "")) do
        lines[#lines + 1] = l
      end
    end
  end
  local lang = Highlight.lang_of(path)
  local body, added, removed = diff_html(lines, lang)
  local open = if #lines <= 40 then " open" else "" end
  return '<details class="change"' .. open .. '><summary><span class="path">' .. esc(path) .. '</span> <span class="add">+' ..
    tostring(added) .. '</span> <span class="del">−' .. tostring(removed) .. '</span></summary><pre class="diff' .. (if lang ~= nil then " hl lang" else "" end) .. '">' ..
    body .. "</pre></details>"
end

--- What a snippet changed (the rpc's result event), as a list of files.
local function changes_html(changes?: {Json.Value}): string
  if changes == nil or #changes == 0 then return "" end
  local out: mut {string} = {}
  for _, one in ipairs(changes) do
    local c = Json.object_of(one)
    if c ~= nil then
      local path = Json.string_of(c["path"]) or ""
      local edits = Json.array_of(c["edits"])
      local more = Json.integer_of(c["more"])
      if more ~= nil then
        out[#out + 1] = '<div class="change note">… and ' .. human.count(more, "more change") .. "</div>"
      elseif edits ~= nil then
        out[#out + 1] = change_html(path, edits)
      else
        out[#out + 1] = '<div class="change"><span class="path">' .. esc(path) .. '</span> <span class="note">written, ' ..
          human.count(Json.integer_of(c["lines"]) or 0, "line") .. "</span></div>"
      end
    end
  end
  return '<div class="changes">' .. table.concat(out) .. "</div>"
end

--- What run answered, in its parts: the notes in brackets before it, what it printed, what it returned, its error.
local function run_output(text: string, failed: boolean): string, string
  local parts: mut {string} = {}
  local notes: mut {string} = {}
  local meta = ""
  local rest = text
  if rest:find("^The checker refused the snippet") ~= nil then
    local head, body = rest:match("^([^\n]*)\n?(.*)$")
    local shown, more = cut_note(body or "", View.LIMIT)
    return '<div class="refused"><div class="label">' .. esc(head or "") .. '</div><pre class="err">' .. esc(shown) .. more ..
      "</pre></div>", "not run"
  end
  while rest:sub(1, 1) == "[" do
    local stop = rest:find("%]\n") or rest:find("%]$")
    if stop == nil then break end
    table.insert(notes, '<div class="note runnote">' .. esc(rest:sub(2, stop - 1)) .. "</div>")
    rest = rest:sub(stop + 2)
  end
  local error_text = ""
  if failed then
    local at = rest:find("\nError: [^\n]*$") or rest:find("\nError: ")
    if rest:sub(1, 7) == "Error: " then
      error_text, rest = rest:sub(8), ""
    elseif at ~= nil then
      error_text, rest = rest:sub(at + 8), rest:sub(1, at - 1)
    end
  end
  local returned = ""
  local ret_at = rest:find("\nReturned: [^\n]*$")
  if rest:sub(1, 10) == "Returned: " and rest:find("\n") == nil then
    returned, rest = rest:sub(11), ""
  elseif ret_at ~= nil then
    returned, rest = rest:sub(ret_at + 11), rest:sub(1, ret_at - 1)
  end
  if rest == "(no output)" then rest = "" end
  if rest ~= "" then
    local shown, more = cut_note(rest, View.LIMIT)
    meta = human.count(count_lines(rest), "line")
    -- What it printed is folded, its size in the summary; errors and the returned value stay open. The notes before
    -- it (the output was cut, say) are about it, so they fold with it, and the summary says it was cut.
    local cut = table.concat(notes):find("cut", 1, true) ~= nil
    parts[#parts + 1] = '<details class="output"><summary>output · ' .. meta .. (if cut then " · cut" else "" end) .. "</summary>" ..
      table.concat(notes) .. '<pre class="out">' .. esc(shown) .. more .. "</pre></details>"
    notes = {}
  end
  if returned ~= "" then
    local shown, more = cut_note(returned, 2000)
    parts[#parts + 1] = '<div class="returned"><span class="label">returned</span> <code class="hl">' ..
      Highlight.code("json", shown) .. more .. "</code></div>"
    meta = (if meta ~= "" then meta .. ", " else "" end) .. "returned"
  end
  if error_text ~= "" then
    local shown, more = cut_note(error_text, View.LIMIT)
    parts[#parts + 1] = '<pre class="err">' .. esc(shown) .. more .. "</pre>"
  end
  return table.concat(notes) .. table.concat(parts), meta
end

--- A tool call's box, by the tool: run's code (Teal, highlighted, folded), bash's command, an edit's diff;
--- under it, where the result is known, what it printed, returned and changed. `oob` swaps it in for the
--- box drawn while it ran.
local function tool_box(block: {string: Json.Value}, result?: {string: Json.Value}, changes?: {Json.Value}, oob?: boolean): string
  local raw_id = Json.string_of(block["id"]) or ""
  local id = safe_id(raw_id)
  local name = Json.string_of(block["name"]) or "tool"
  local input = Json.object_of(block["input"])
  local failed = result ~= nil and result["is_error"] == true
  local state = if result == nil then "running" elseif failed then "bad" else "ok" end
  local hint, body = "", ""
  local code = if input ~= nil then Json.string_of(input["code"]) else nil end
  local command = if input ~= nil then Json.string_of(input["command"]) else nil end
  local path = if input ~= nil then Json.string_of(input["path"]) else nil end
  if code ~= nil then
    hint = first_line(code)
    local shown, more = cut_note(code, View.LIMIT)
    local n = count_lines(code)
    body = '<details class="code"' .. (if result == nil and n <= 12 then " open" else "" end) .. '><summary>code · ' ..
      human.count(n, "line") .. '</summary><pre class="hl">' .. Highlight.code("teal", shown) .. more .. "</pre></details>"
  elseif command ~= nil then
    hint = first_line(command)
    body = '<pre class="cmd hl">' .. Highlight.code("console", "$ " .. command) .. "</pre>"
  elseif name == "edit" and path ~= nil and input ~= nil then
    hint = path
    local edits = Json.array_of(input["edits"])
    if edits == nil then
      local old = Json.string_of(input["old_string"]) or Json.string_of(input["old"]) or ""
      local new = Json.string_of(input["new_string"]) or Json.string_of(input["new"]) or ""
      edits = { { old = old, new = new } }
    end
    body = changes_html({ { path = path, edits = Json.array(edits) } })
  elseif path ~= nil then
    hint = path
  else
    hint = words_of(input)
  end
  local out, meta = "", ""
  if result ~= nil then
    local text = words(result["content"])
    if name == "run" then
      out, meta = run_output(text, failed)
    elseif text ~= "" then
      local shown, more = cut_note(text, View.LIMIT)
      out = '<pre class="' .. (if failed then "err" else "out" end) .. '">' .. esc(shown) .. more .. "</pre>"
      meta = human.count(count_lines(text), "line")
    end
  end
  -- Each box names its key (data-key), by which the page tells the server it was opened or shut by hand
  -- (/ui/open); what the reader opened or shut stays so.
  for _, kind in ipairs({ "code", "output" }) do
    local key = "t-" .. id .. ":" .. kind
    local want = View.opened[key]
    local tag = '<details class="' .. kind .. '"'
    local pattern = tag:gsub("%p", "%%%0") .. "([^>]*)>"
    local function keyed(rest: string): string
      local open = if want == nil then rest else (if want then " open" else "" end) end
      return tag .. ' data-key="' .. esc(key) .. '"' .. open .. ">"
    end
    body = body:gsub(pattern, keyed, 1)
    out = out:gsub(pattern, keyed, 1)
  end
  local status = if result == nil then "…" elseif failed then "✗" else "✓" end
  return '<div class="tool ' .. state .. '" id="t-' .. id .. '"' .. (if oob == true then ' hx-swap-oob="outerHTML"' else "" end) .. ">" ..
    '<div class="head"><span class="st">' .. status .. '</span><span class="name">' .. esc(name) .. "</span>" ..
    (if hint ~= "" then '<code class="hint">' .. esc(hint) .. "</code>" else "" end) ..
    (if meta ~= "" then '<span class="meta">' .. esc(meta) .. "</span>" else "" end) .. "</div>" ..
    body .. out .. changes_html(changes) .. "</div>"
end

--- One part of an assistant message: its words or a tool box (`run` is a run call's box, `failed` and
--- `done` what its result says, `hint` its first line of code).
local record Item
  html: string
  run: boolean
  id: string
  failed: boolean
  done: boolean
  hint: string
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

--- A group's time so far: what it took where it has ended; nil where its start is not known.
local function group_secs(g: View.Group): integer?
  if g.start <= 0 or g.ended < g.start then return nil end
  return g.ended - g.start
end

--- A running row's name with its clock: "Running actions (12s)"; app.js counts the seconds on from `data-since`.
local function running_name(g: View.Group, now: integer): string
  local name = esc(View.actions_name(g.n, false))
  if g.start <= 0 then return name end
  return name .. ' (<span class="since" data-since="' .. tostring(g.start) .. '">' .. View.took(math.max(0, now - g.start)) .. "</span>)"
end

--- A group's summary line, with a pulse until every one has answered, then ✓ (or ✗). It names no action's code:
--- the row opens to show them.
--- It is the span `g-N-sum`, swapped in place as results come, so the group's open or shut state stays.
local function group_head(id: integer, g: View.Group, oob?: boolean): string
  local live = g.done < g.n
  local state = if live then "running" elseif g.bad > 0 then "bad" else "ok" end
  local status = if live then "…" elseif g.bad > 0 then "✗" else "✓" end
  local attrs = 'id="g-' .. tostring(id) .. '-sum"' .. (if oob == true then ' hx-swap-oob="outerHTML"' else "" end)
  -- An action joins a group whose others have all answered: the row keeps saying what it said ("Ran 2 actions",
  -- ✓) for a moment before it says Running (app.css, .was), so a fast one goes from Ran 2 to Ran 3 with no blip.
  if live and g.n > 1 and g.done == g.n - 1 then
    local was = if g.bad > 0 then "bad" else "ok" end
    return '<span class="gs running was-' .. was .. '" ' .. attrs .. '><span class="st">' .. (if g.bad > 0 then "✗" else "✓" end) ..
      '</span><span class="name"><span class="was">' .. esc(View.actions_name(g.n - 1, true, g.bad, group_secs(g))) .. '</span><span class="now">' ..
      running_name(g, g.ended) .. "</span></span></span>"
  end
  local name = if live then running_name(g, g.ended) else esc(View.actions_name(g.n, true, g.bad, group_secs(g))) end
  return '<span class="gs ' .. state .. '" ' .. attrs .. '><span class="st">' .. status .. '</span>' ..
    '<span class="name">' .. name .. "</span></span>"
end

--- A closed group row around its boxes.
local function group_html(id: integer, g: View.Group, boxes: string): string
  -- Always shut: snippets run quietly, the row says how many and what is running.
  -- Shut unless the reader opened it by hand (by its first box: a group's id differs from run to run).
  local first = boxes:match('id="(t%-[^"]+)"')
  local open = first ~= nil and View.opened["g:" .. first] == true
  return '<details class="runs" id="g-' .. tostring(id) .. '"' .. (if first ~= nil then ' data-key="g:' .. first .. '"' else "" end) ..
    (if open then " open" else "" end) ..
    '><summary>' .. group_head(id, g) .. '</summary><div class="runbody" id="g-' ..
    tostring(id) .. '-body">' .. boxes .. "</div></details>"
end

--- Who served the turn, by the error's words or else the model's name (a maker/model name is OpenRouter's).
local function provider_of(lower: string, model: string): string
  if lower:find("openrouter", 1, true) ~= nil then return "OpenRouter" end
  if lower:find("anthropic", 1, true) ~= nil then return "Anthropic" end
  return if model:find("/", 1, true) ~= nil then "OpenRouter" else "Anthropic" end
end

local CREDIT: {string: string} = {
  OpenRouter = "https://openrouter.ai/settings/credits",
  Anthropic = "https://console.anthropic.com/settings/billing",
}

local NETWORK = { "timed out", "timeout", "could not connect", "couldn't connect", "connection", "resolve", "network",
  "unreachable", "stalled", "no route", "tls", "handshake", "reset by peer", "eof" }

function View.failure(why: string, model?: string): View.Failure
  local lower = why:lower()
  local who = provider_of(lower, model or "")
  local status = math.tointeger(tonumber(why:match("HTTP (%d%d%d)") or why:match("^(%d%d%d)%f[%D]") or ""))
  local f: View.Failure = { id = 0, head = "The turn failed", link = "", url = "", detail = why,
    wait = why:match("try again in (%d+) ?s") or "", tries = 1 }
  if status == 402 or lower:find("credit balance", 1, true) ~= nil or lower:find("no credit", 1, true) ~= nil or
      lower:find("insufficient credit", 1, true) ~= nil or lower:find("insufficient_quota", 1, true) ~= nil then
    f.head, f.link, f.url = "Out of " .. who .. " credit", "Add credit", CREDIT[who]!
  elseif status == 401 or status == 403 then
    f.head = who .. " refused the key"
  elseif status == 429 or lower:find("rate limit", 1, true) ~= nil or lower:find("rate_limit", 1, true) ~= nil then
    f.head = "Rate limited by " .. who
  elseif status == 529 or lower:find("overloaded", 1, true) ~= nil then
    f.head = who .. " is overloaded"
  elseif status ~= nil and status >= 500 then
    f.head = who .. " had a server error"
  elseif status == nil then
    for _, word in ipairs(NETWORK) do
      if lower:find(word, 1, true) ~= nil then
        f.head = "Could not reach " .. who
        break
      end
    end
    if lower:find("stream failed", 1, true) ~= nil then f.head = "The reply stopped part way" end
  end
  return f
end

--- Raw words with each URL a link named by its host: the cell's detail shows no raw URL.
local function linked(text: string): string
  local out: mut {string} = {}
  local at = 1
  while true do
    local s, e = text:find("https?://[%w%-%._~:/%?#@!%$&%*%+,;=%%]+", at)
    if s == nil or e == nil then break end
    local url = text:sub(s, e)
    local trail = url:match("[%.,;:]+$") or ""
    url = url:sub(1, #url - #trail)
    local host = url:match("^https?://([^/%?#]+)") or url
    out[#out + 1] = esc(text:sub(at, s - 1)) .. '<a href="' .. Html.raw_attr(Html.escape_attr(url)) ..
      '" target="_blank" rel="noopener">' .. esc(host) .. "</a>" .. esc(trail)
    at = e + 1
  end
  out[#out + 1] = esc(text:sub(at))
  return table.concat(out)
end

--- A failed turn's cell, by its state: "failed" (a ✗, what went wrong, the link that fixes it, Retry), "retrying" (a
--- pulse) or "recovered" (a ✓); shut, with the raw error inside. `oob` swaps it in place of the one drawn before.
local function failure_cell(f: View.Failure, mode: string, oob?: boolean, retry?: boolean): string
  local cls = if mode == "retrying" then "running" elseif mode == "recovered" then "ok" else "bad" end
  local st = if mode == "retrying" then "…" elseif mode == "recovered" then "✓" else "✗" end
  local head = if mode == "retrying" then "Retrying" elseif mode == "recovered" then "Recovered after retry" else f.head end
  local tries = if f.tries > 1 then '<span class="meta">' .. String.counted(f.tries, "try", "tries") .. "</span>" else "" end
  if mode == "recovered" then
    tries = '<span class="meta">' .. esc(f.head) .. (if f.tries > 1 then ", " .. String.counted(f.tries, "try", "tries") else "" end) .. "</span>"
  end
  local acts = ""
  if mode == "failed" then
    if f.link ~= "" then
      acts = '<a class="fix" href="' .. Html.raw_attr(Html.escape_attr(f.url)) .. '" target="_blank" rel="noopener">' .. esc(f.link) .. "</a>"
    end
    if retry ~= false then
      acts = acts .. '<button type="button" class="retry" hx-post="/ui/resume" hx-swap="none" hx-disabled-elt="this"' ..
        (if f.wait ~= "" then ' data-wait="' .. f.wait .. '"' else "" end) .. ">Retry</button>"
    end
  end
  local id = "err-" .. tostring(f.id)
  return '<details class="runs err" id="' .. id .. '"' .. (if oob == true then ' hx-swap-oob="outerHTML"' else "" end) ..
    '><summary><span class="gs ' .. cls .. '"><span class="st">' .. st .. '</span><span class="name">' .. esc(head) ..
    "</span>" .. tries .. acts .. '</span></summary><div class="runbody"><div class="detail">' .. linked(f.detail) ..
    "</div></div></details>"
end

--- A retry is on (Serve sent resume): the failed turn's cell says Retrying, and the turn is on.
local function retry_started(state: View.State): string
  state.busy = true
  state.replied = false
  local f = state.err
  if f == nil then return View.actions(state, true) end
  state.retrying = true
  return failure_cell(f, "retrying", true) .. clear_resume() .. View.actions(state, true)
end

--- The retried turn came back (its first words or call, or an end that went well): its cell says so, and shuts.
local function recovered(state: View.State): string
  local f = state.err
  if f == nil or not state.retrying then return "" end
  state.err, state.retrying = nil, false
  return failure_cell(f, "recovered", true)
end

--- The failed cell loses its Retry: a new prompt, not a retry, came after it.
local function failure_settled(state: View.State): string
  local f = state.err
  if f == nil then return "" end
  state.err, state.retrying = nil, false
  return failure_cell(f, "failed", true, false)
end

--- A turn that failed ends its open groups: a call that never answered counts as failed, so no row keeps saying Running.
local function end_groups(state: View.State): string
  local out: mut {string} = {}
  for gid, g in pairs(state.groups) do
    if g.done < g.n then
      g.bad = g.bad + (g.n - g.done)
      g.done = g.n
      out[#out + 1] = group_head(gid, g, true)
    end
  end
  for id in pairs(state.owner) do
    state.owner[id] = nil
  end
  for id in pairs(state.tools) do
    state.tools[id] = nil
  end
  while #state.pending > 0 do table.remove(state.pending) end
  return table.concat(out)
end

--- The assistant's message as parts: its words as markdown, then a box for each tool call.
local function assistant_items(object: {string: Json.Value}, message: {string: Json.Value}, results?: {string: {string: Json.Value}},
                               state?: View.State, at?: integer): {Item}
  local parts: mut {Item} = {}
  local text = words(message["content"])
  if text ~= "" then
    local html = Json.string_of(object["html"])
    parts[#parts + 1] = { html = View.stamp('<div class="msg assistant md">' .. Highlight.markdown(html or Html.raw(Markdown.html(text))) .. "</div>", at or 0),
      run = false, id = "", failed = false, done = false, hint = "" }
  end
  local blocks = Json.array_of(message["content"])
  if blocks ~= nil then
    for _, one in ipairs(blocks) do
      local block = Json.object_of(one)
      if block ~= nil and block["type"] == "tool_use" then
        local id = Json.string_of(block["id"]) or ""
        local result = if results ~= nil then results[id] else nil end
        local input = Json.object_of(block["input"])
        local code = if input ~= nil then Json.string_of(input["code"]) else nil end
        local is_run = block["name"] == "run" and code ~= nil
        parts[#parts + 1] = { html = tool_box(block, result), run = is_run, id = id, failed = result ~= nil and result["is_error"] == true,
          done = result ~= nil, hint = if is_run and code ~= nil then first_line(code) else "" end }
        if state ~= nil then
          state.tools[id] = block
          state.pending[#state.pending + 1] = id
        end
      end
    end
  end
  return parts
end

--- A live assistant message: a run call joins the group open, or opens one; anything else closes it.
local function assistant(object: {string: Json.Value}, message: {string: Json.Value}, state: View.State): string
  local out: mut {string} = {}
  for _, item in ipairs(assistant_items(object, message, nil, state, state.now)) do
    if not item.run then
      state.open = 0
      out[#out + 1] = item.html
    elseif state.open == 0 then
      state.seq = state.seq + 1
      state.open = state.seq
      local g: View.Group = { n = 1, done = 0, bad = 0, hint = item.hint, start = state.now, ended = state.now }
      state.groups[state.open] = g
      state.owner[item.id] = state.open
      out[#out + 1] = group_html(state.open, g, item.html)
    else
      local id = state.open
      local g = state.groups[id]!
      g.n = g.n + 1
      g.hint = item.hint
      state.owner[item.id] = id
      out[#out + 1] = '<div hx-swap-oob="beforeend:#g-' .. tostring(id) .. '-body">' .. item.html .. "</div>" .. group_head(id, g, true)
    end
  end
  out[#out + 1] = clear_live()
  return table.concat(out)
end

local function aborted(error_text: string): boolean
  local lower = error_text:lower()
  return lower:find("abort", 1, true) ~= nil or lower:find("interrupt", 1, true) ~= nil or lower:find("cancel", 1, true) ~= nil
end

--- The words of a list of strings in `object[name]`, each in an `<li>`.
local function list_items(object: {string: Json.Value}, name: string): string
  local out: mut {string} = {}
  for _, one in ipairs(Json.array_of(object[name]) or {}) do
    local text = Json.string_of(one)
    if text ~= nil then out[#out + 1] = "<li>" .. esc(text) .. "</li>" end
  end
  return table.concat(out)
end

--- What a proposal would do ("change the config of #4"), and that with its task where it has one.
local function proposal_what(object: {string: Json.Value}): string, string
  local target = Json.integer_of(object["target"]) or 0
  local task = Json.string_of(object["task"]) or ""
  local kind = Json.string_of(object["kind"])
  local what = if kind == "change" then "change the config of #" .. tostring(target)
    elseif kind == "project" then "make a project" elseif kind == "restart" then "restart the server" else "start a session" end
  return what, what .. (if task ~= "" then ": " .. task else "" end)
end

--- The card of a proposal (a `propose` event: the root asks to change a child's config, or to start a child with
--- one): what it would change and why it asks. The line's OK? bar ([`View.ask`]) answers the newest one not yet
--- answered. It is `#proposal-<id>`, which [`View.proposal_done`] swaps for the answer.
function View.proposal(object: {string: Json.Value}): string
  local id = Json.integer_of(object["id"]) or 0
  local task = Json.string_of(object["task"]) or ""
  local reason = Json.string_of(object["reason"]) or ""
  local what, summary = proposal_what(object)
  local wider = list_items(object, "wider")
  return '<div id="proposal-' .. tostring(id) .. '" class="msg proposal" data-proposal="' .. tostring(id) .. '" data-what="' ..
    Html.raw_attr(Html.escape_attr(summary)) .. '"' ..
    (if reason ~= "" then ' data-why="' .. Html.raw_attr(Html.escape_attr(reason)) .. '"' else "" end) .. '><div class="head"><span class="who">proposal #' ..
    tostring(id) .. '</span> <span class="what">' .. esc(what) .. "</span></div>" ..
    (if task ~= "" then '<div class="task">' .. esc(task) .. "</div>" else "" end) ..
    '<ul class="lines">' .. list_items(object, "lines") .. "</ul>" ..
    (if wider ~= "" then '<div class="wider">wider than now:<ul>' .. wider .. "</ul></div>" else "" end) ..
    (if reason ~= "" then '<div class="reason">' .. esc(reason) .. "</div>" else "" end) .. "</div>"
end

--- The line's OK? bar, out of band: the newest proposal not yet answered (`state.asks`), what it would do and why,
--- with Run and No (`/ui/do` cmd approve or deny); hidden where none waits. The page's keys answer it too (Enter runs
--- it, Esc says no), read from its `data-proposal`.
function View.ask(state: View.State): string
  local a = state.asks[#state.asks]
  if a == nil then return '<div id="ask" hx-swap-oob="true" hidden></div>' end
  local id = tostring(a.id)
  local function answer(cmd: string, class: string, label: string): string
    return '<button type="button" class="' .. class .. '" hx-post="/ui/do" hx-swap="none" hx-vals=\'{"cmd":"' .. cmd .. '","arg":"' .. id ..
        '"}\'>' .. label .. "</button>"
  end
  return '<div id="ask" hx-swap-oob="true" data-proposal="' .. id .. '"><span class="okq">OK?</span><span class="asktext"><span class="what">' ..
      esc(if a.what ~= "" then a.what else "proposal #" .. id end) .. "</span>" ..
      (if a.why ~= "" then '<span class="why">' .. esc(a.why) .. "</span>" else "" end) .. "</span>" ..
      answer("approve", "run", "Run") .. answer("deny", "no", "No") .. "</div>"
end

--- What replaces a proposal's card once the person answers it (a `proposal` event: its id, status and note).
function View.proposal_done(object: {string: Json.Value}): string
  local id = Json.integer_of(object["id"]) or 0
  local status = Json.string_of(object["status"]) or ""
  local answer = Json.string_of(object["note"]) or ""
  return '<div id="proposal-' .. tostring(id) .. '" class="msg proposal done' .. (if status == "approved" then "" else " bad" end) ..
    '" hx-swap-oob="true"><span class="who">proposal #' .. tostring(id) .. '</span> <span class="state">' .. esc(status) ..
    "</span>" .. (if answer ~= "" then ' <span class="gist">' .. esc(answer) .. "</span>" else "" end) .. "</div>"
end

--- The rpc events that add a row to the log, so end a run of function rows.
local ROWS: {string: boolean} = { message = true, request = true, blocked = true, error = true, large = true, propose = true,
  proposal = true, exit = true }

function View.render(state: View.State, line: string): {View.Out}
  local object, _ = Json.decode_object(line)
  if object == nil then return {} end
  return View.render_object(state, object)
end

function View.render_object(state: View.State, object: {string: Json.Value}): {View.Out}
  local kind = Json.string_of(object["type"]) or ""
  if ROWS[kind] == true then
    state.fn_prev, state.fn_prev_shut, state.fn_group, state.fn_n = 0, "", 0, 0
  end
  local function log(html: string): {View.Out}
    return { { event = "log", data = html, keep = true } }
  end
  local function with_back(back: string, outs: {View.Out}): {View.Out}
    if back == "" then return outs end
    local all: mut {View.Out} = { { event = "log", data = back, keep = true } }
    for _, one in ipairs(outs) do
      all[#all + 1] = one
    end
    return all
  end
  if kind == "retry" then
    return log(retry_started(state))
  end
  if kind == "delta" then
    local text = Json.string_of(object["text"])
    if text == nil then return {} end
    local first = state.live == ""
    state.replied = true
    local out_back = recovered(state)
    state.live = state.live .. text
    local cut = settled_length(state.live)
    if cut > state.settled then
      -- A block has ended: the page's #live is the whole blocks so far, rendered.
      -- The page appends it: only the blocks that ended since the last one are sent.
      local from = state.settled
      state.settled = cut
      local html = Highlight.markdown(Html.raw(Markdown.html(state.live:sub(from + 1, cut))))
      return with_back(out_back, { { event = "delta", data = (if first then '<span class="typing"></span>' else "" end) .. html, keep = false } })
    end
    if first then
      return with_back(out_back, { { event = "delta", data = '<span class="typing"></span>', keep = false } })
    end
    return with_back(out_back, {})
  end
  if kind == "message" or kind == "end" or kind == "exit" or kind == "error" then
    state.live, state.settled = "", 0
  end
  if kind == "session" then
    local id = Json.integer_of(object["id"])
    if id ~= nil then state.session = id end
    local model = Json.string_of(object["model"])
    if model ~= nil then state.model = model end
    local offer = ""
    state.unfinished = object["unfinished"] == true
    if state.unfinished then
      offer = '<div id="resume" class="note" hx-swap-oob="true">This session\'s last turn did not finish. ' ..
        '<button type="button" hx-post="/ui/resume" hx-swap="none">Finish it</button></div>'
    end
    return log('<span id="session" hx-swap-oob="true">' .. (if id ~= nil then '<span class="sid">' .. tostring(id) .. "</span>" else "" end) .. "</span>" ..
        View.meta(state) .. offer)
  elseif kind == "message" then
    local message = Json.object_of(object["message"])
    if message == nil then return {} end
    local role = Json.string_of(message["role"])
    if role == "assistant" then
      state.replied = true
      return log(recovered(state) .. assistant(object, message, state))
    end
    local blocks = Json.array_of(message["content"])
    local results: mut {string} = {}
    if blocks ~= nil then
      for _, one in ipairs(blocks) do
        local block = Json.object_of(one)
        if block ~= nil and block["type"] == "tool_result" then
          local id = Json.string_of(block["tool_use_id"]) or ""
          local call = state.tools[id]
          if call ~= nil then
            results[#results + 1] = tool_box(call, block, state.changes[id], true)
            local gid = state.owner[id]
            local g = if gid ~= nil then state.groups[gid] else nil end
            if gid ~= nil and g ~= nil then
              g.done = g.done + 1
              if state.now > 0 then g.ended = state.now end
              if block["is_error"] == true then g.bad = g.bad + 1 end
              results[#results + 1] = group_head(gid, g, true)
              state.owner[id] = nil
            end
          end
          state.tools[id] = nil
          state.changes[id] = nil
          for i, one_id in ipairs(state.pending) do
            if one_id == id then
              table.remove(state.pending, i)
              break
            end
          end
        end
      end
    end
    if blocks ~= nil and #blocks > 0 and Json.object_of(blocks[1]) ~= nil and (Json.object_of(blocks[1]) or {})["type"] == "tool_result" then
      -- What the user sent while the model worked rides after the results (a steer): shown here, where the model reads it.
      local steered = words(message["content"])
      if steered:match("%S") ~= nil then
        local bubble = View.user(steered, pictures_of(message["content"], state.session), state.shown)
        bubble = bubble:gsub('<div class="msg user"', '<div class="msg user steer"', 1)
        results[#results + 1] = View.stamp(bubble, state.now)
      end
      return log(table.concat(results))
    end
    state.busy = true
    state.open = 0
    state.replied = false
    state.unfinished = false
    state.prompts = state.prompts + 1
    local said = View.stamp(View.turn(View.user(words(message["content"]), pictures_of(message["content"], state.session), state.shown),
      'data-turn="' .. tostring(state.prompts) .. '"'), state.now)
    -- That prompt named the calls before it: the next one names its own.
    for call in pairs(state.shown) do
      state.shown[call] = nil
    end
    return log(failure_settled(state) .. said .. clear_resume() .. View.actions(state, true))
  elseif kind == "model" then
    local model = Json.string_of(object["model"]) or ""
    state.model = model
    state.effort = ""
    return log(View.meta(state))
  elseif kind == "effort" then
    local effort = Json.string_of(object["effort"]) or ""
    state.effort = effort
    return log(View.meta(state))
  elseif kind == "request" then
    local request = Json.object_of(object["request"]) or {}
    state.cost = state.cost + (Json.number_of(request["cost"]) or 0)
    state.tokens = state.tokens + (Json.integer_of(request["input_tokens"]) or 0) + (Json.integer_of(request["output_tokens"]) or 0)
    local used = (Json.integer_of(request["input_tokens"]) or 0) + (Json.integer_of(request["cache_read"]) or 0) +
      (Json.integer_of(request["cache_write_5m"]) or 0) + (Json.integer_of(request["cache_write_1h"]) or 0)
    if used > 0 then state.context = used end
    state.cached = state.cached + (Json.integer_of(request["cache_read"]) or 0)
    state.inputs = state.inputs + used
    local model = Json.string_of(request["model"])
    if model ~= nil then state.model = model end
    return log(View.meta(state))
  elseif kind == "result" then
    -- A call ended: its changes wait for its result, which draws them in its box.
    local id = table.remove(state.pending, 1)
    local changes = Json.array_of(object["changes"])
    if id ~= nil and changes ~= nil then state.changes[id] = changes end
    return {}
  elseif kind == "blocked" then
    state.open = 0
    return log(note("blocked: " .. (Json.string_of(object["name"]) or "") .. ": " .. (Json.string_of(object["reason"]) or "")))
  elseif kind == "end" then
    state.open = 0
    state.busy = false
    state.unfinished = false
    local html = clear_live() .. View.actions(state, true)
    if object["ok"] ~= true then
      -- A turn that did not end well offers to go on: the turn starts again from where it stopped.
      local why = Json.string_of(object["error"]) or "the turn failed"
      local ended = end_groups(state)
      local was = state.err
      if aborted(why) then
        if was ~= nil and state.retrying then
          -- A retry stopped: its cell offers Retry again.
          state.retrying = false
          html = ended .. note("stopped") .. failure_cell(was, "failed", true) .. html .. clear_resume()
        else
          html = ended .. note("stopped") .. html ..
            '<div id="resume" class="note again" hx-swap-oob="true">Stopped. ' ..
            '<button type="button" hx-post="/ui/resume" hx-swap="none">Continue</button></div>'
        end
      elseif was ~= nil and state.retrying and not state.replied then
        -- The retry failed before it showed anything: the same cell, one more try, as it went wrong this time.
        local f = View.failure(why, state.model)
        f.id, f.tries = was.id, was.tries + 1
        state.err, state.retrying = f, false
        html = ended .. failure_cell(f, "failed", true) .. html .. clear_resume()
      else
        -- One cell says what went wrong, links the fix, offers Retry, and keeps the raw words shut inside it.
        local back = if state.retrying then recovered(state) else failure_settled(state) end
        local f = View.failure(why, state.model)
        state.err_seq = state.err_seq + 1
        f.id = state.err_seq
        state.err, state.retrying = f, false
        html = ended .. back .. failure_cell(f, "failed") .. html .. clear_resume()
      end
    else
      html = recovered(state) .. (if state.replied then "" else note("no reply") end) .. html .. clear_resume()
    end
    state.replied = false
    return log(html)
  elseif kind == "error" then
    state.open = 0
    return log(bad(Json.string_of(object["error"]) or "error"))
  elseif kind == "large" then
    return log(note("(an event of " .. String.counted(Json.integer_of(object["bytes"]) or 0, "byte") .. " was not sent)"))
  elseif kind == "propose" then
    state.open = 0
    local _, summary = proposal_what(object)
    table.insert(state.asks, { id = Json.integer_of(object["id"]) or 0, what = summary, why = Json.string_of(object["reason"]) or "" })
    return log(View.proposal(object) .. View.ask(state))
  elseif kind == "proposal" then
    local id = Json.integer_of(object["id"]) or 0
    for i = #state.asks, 1, -1 do
      if state.asks[i]!.id == id then table.remove(state.asks, i) end
    end
    return log(View.proposal_done(object) .. View.ask(state))
  elseif kind == "exit" then
    state.open = 0
    state.busy = false
    return log(bad("the session ended: " .. (Json.string_of(object["why"]) or "")) .. clear_live() .. View.actions(state, false))
  end
  return {}
end

--- Where one word of a search is in `hay` (lower case): as a whole, or else its letters in order
--- within a short span, the tightest such (a fuzzy match). The positions of its letters, and how well
--- it fits: 4 at the start of a word, 3 inside one, between 1 and 2 for letters apart; 0 where it is not.
local record Spot
  at: {integer}
  fit: number
end

local function spot(hay: string, word: string): Spot
  local at = hay:find(word, 1, true)
  if at ~= nil then
    local all: mut {integer} = {}
    for i = at, at + #word - 1 do
      all[#all + 1] = i
    end
    return { at = all, fit = if at == 1 or hay:sub(at - 1, at - 1):match("[%w]") == nil then 4 else 3 end }
  end
  local none: Spot = { at = {}, fit = 0 }
  if #word < 2 then return none end
  local best = none
  local from = hay:find(word:sub(1, 1), 1, true)
  while from ~= nil do
    local found: mut {integer} = { from }
    local pos = from
    for i = 2, #word do
      local next_at = hay:find(word:sub(i, i), pos + 1, true)
      if next_at == nil then return best end
      found[#found + 1] = next_at
      pos = next_at
    end
    local span = pos - from + 1
    if span <= #word * 3 and 1 + #word / span > best.fit then
      best = { at = found, fit = 1 + #word / span }
    end
    from = hay:find(word:sub(1, 1), from + 1, true)
  end
  return best
end

--- How well `query` fits a row: the sum of its words' fits, 0 where any word does not fit, 1 for no words.
--- A word found in the label counts in full; one found only in the group or the row's other words, half.
local function score(label: string, other: string, query: string): number
  local shown, rest = label:lower(), other:lower()
  local total = 0.0
  local any = false
  for word in query:lower():gmatch("%S+") do
    any = true
    local f = spot(shown, word).fit
    if f == 0 then f = spot(rest, word).fit / 2 end
    if f == 0 then return 0 end
    total = total + f
  end
  return if any then total else 1 end
end

--- `label` escaped, with the letters the search found in it bold.
local function marked(label: string, query: string): string
  local low = label:lower()
  local hit: mut {integer: boolean} = {}
  for word in query:lower():gmatch("%S+") do
    for _, i in ipairs(spot(low, word).at) do
      hit[i] = true
    end
  end
  local out: mut {string} = {}
  local i = 1
  while i <= #label do
    local j = i
    local on = hit[i] == true
    while j + 1 <= #label and (hit[j + 1] == true) == on do j = j + 1 end
    local piece = esc(label:sub(i, j))
    out[#out + 1] = if on then "<b>" .. piece .. "</b>" else piece end
    i = j + 1
  end
  return table.concat(out)
end

local PALETTE_MAX <const> = 40

--- The page's themes (app.css has a block of colors for each); the first is the main one.
View.THEMES = {
  { name = "github-dark-colorblind", label = "GitHub Dark Colorblind" },
  { name = "github-light-colorblind", label = "GitHub Light Colorblind" },
  { name = "system", label = "Same as the system" },
}

--- `given` where it names a theme, else the main theme's name: safe in an attribute either way.
function View.theme(given?: string): string
  for _, t in ipairs(View.THEMES) do
    if t.name == given then return t.name end
  end
  return View.THEMES[1]!.name
end

--- The palette's Theme rows, the current one marked.
function View.theme_items(current: string): {View.Item}
  local items: mut {View.Item} = {}
  for _, t in ipairs(View.THEMES) do
    items[#items + 1] = { group = "Theme", label = "Theme: " .. t.label, hint = if t.name == current then "current" else nil end,
      words = "color colour dark light appearance", method = "post", cmd = "theme", arg = t.name }
  end
  return items
end

--- The group a query's first word names, and the rest of the query: "session flaky" or "ses: flaky"
--- searches only sessions; no scope is "". The word is a group's name, its plural, or the start of one name only
--- (two letters or more); it scopes once a space follows it, so a word still being typed searches all.
function View.scope(items: {View.Item}, query: string): View.Scope
  local word, rest = query:match("^%s*(%a+):?%s+(.*)$")
  if word == nil or rest == nil then return { group = "", words = query } end
  local w = word:lower()
  local names: mut {string} = {}
  local seen: mut {string: boolean} = {}
  for _, item in ipairs(items) do
    if seen[item.group] == nil then
      seen[item.group] = true
      names[#names + 1] = item.group
    end
  end
  local found = ""
  for _, g in ipairs(names) do
    local low = g:lower()
    if low == w or low .. "s" == w then return { group = g, words = rest } end
    if #w >= 2 and low:sub(1, #w) == w then
      if found ~= "" then return { group = "", words = query } end
      found = g
    end
  end
  if found == "" then return { group = "", words = query } end
  return { group = found, words = rest }
end

--- The detail columns of a palette row, as small spans that line up from row to row.
function View.cols(cols?: {string}): string
  if cols == nil then return "" end
  local out: mut {string} = {}
  for _, c in ipairs(cols) do
    out[#out + 1] = '<span class="col">' .. esc(c) .. "</span>"
  end
  return '<span class="cols">' .. table.concat(out) .. "</span>"
end

function View.palette(items: {View.Item}, query: string): string
  local out: mut {string} = {}
  local group = ""
  local shown = 0
  local split = View.scope(items, query)
  local scope, wanted = split.group, split.words
  if scope ~= "" then
    out[#out + 1] = '<div class="scope" data-scope="' .. Html.raw_attr(Html.escape_attr(scope)) .. '">' .. esc(scope) ..
      " <small>backspace for all</small></div>"
  end
  -- The rows that fit, best first: each group goes where its best row is, its rows by how well they
  -- fit, and ties keep the order they were given in. The "New" group (a row that makes something
  -- from the search itself) fits any search, so it stays last.
  local record Hit
    item: View.Item
    score: number
    index: integer
  end
  local hits: mut {Hit} = {}
  local best: mut {string: number} = {}
  local first: mut {string: integer} = {}
  for i, item in ipairs(items) do
    if scope == "" or item.group == scope then
      local sc = score(item.label, item.group .. " " .. (item.words or ""), wanted)
      if sc > 0 then
        hits[#hits + 1] = { item = item, score = sc, index = i }
        if (best[item.group] or 0) < sc then best[item.group] = sc end
        if first[item.group] == nil then first[item.group] = i end
      end
    end
  end
  local function rank(h: Hit): number
    if h.item.group == "New" then return -1 end
    return best[h.item.group] or 0
  end
  table.sort(hits, function(a: Hit, b: Hit): boolean
    if a.item.group ~= b.item.group then
      local ra, rb = rank(a), rank(b)
      if ra ~= rb then return ra > rb end
      return (first[a.item.group] or 0) < (first[b.item.group] or 0)
    end
    if a.score ~= b.score then return a.score > b.score end
    return a.index < b.index
  end)
  for _, hit in ipairs(hits) do
    local item = hit.item
    if shown >= PALETTE_MAX then break end
    do
      shown = shown + 1
      if item.group ~= group then
        group = item.group
        out[#out + 1] = '<div class="group" role="presentation">' .. esc(group) .. "</div>"
      end
      local attrs: mut {string} = { 'type="button" class="item' .. (if item.fn == true then " fn" else "" end) .. '" role="option"' }
      if item.disabled == true then attrs[#attrs + 1] = "disabled" end
      local complete = item.complete
      if complete ~= nil then
        attrs[#attrs + 1] = 'data-complete="' .. Html.raw_attr(Html.escape_attr(complete)) .. '"'
      end
      if item.fill ~= nil then
        attrs[#attrs + 1] = 'data-fill="' .. Html.raw_attr(Html.escape_attr(item.fill)) .. '"'
      elseif item.method == "get" then
        attrs[#attrs + 1] = 'hx-get="' .. Html.raw_attr(Html.escape_attr(item.url or "")) .. '" hx-target="' ..
          Html.raw_attr(Html.escape_attr(item.target or "")) .. '" hx-swap="' .. Html.raw_attr(Html.escape_attr(item.swap or "innerHTML")) .. '"'
        if item.push ~= nil then
          attrs[#attrs + 1] = 'hx-push-url="' .. Html.raw_attr(Html.escape_attr(item.push)) .. '"'
        end
      else
        local vals = Json.encode({ cmd = item.cmd or "", arg = item.arg or "" }) or "{}"
        attrs[#attrs + 1] = 'hx-post="/ui/do" hx-swap="none" hx-vals="' .. Html.raw_attr(Html.escape_attr(vals)) .. '"'
      end
      out[#out + 1] = "<button " .. table.concat(attrs, " ") .. ">" .. "<span class=\"label\">" .. marked(item.label, wanted) .. "</span>" ..
        (if item.hint ~= nil and item.hint ~= "" then " <small>" .. esc(item.hint) .. "</small>" else "" end) ..
        View.cols(item.cols) .. "</button>"
    end
  end
  if shown == 0 then out[#out + 1] = '<div class="empty">nothing matches</div>' end
  return table.concat(out)
end

--- The button back from a kept session's view to the live one.
local BACK = '<button type="button" class="flat" hx-get="/ui/past/0" hx-target="#past" hx-swap="innerHTML" hx-push-url="/">Back to live</button>'

local function row_meta(r: View.Row, now: integer, zone?: Time.Zone): string
  local bits: mut {string} = {}
  if r.kind == "live" then
    bits[#bits + 1] = r.state
  elseif r.kind == "asleep" then
    bits[#bits + 1] = "asleep"
  elseif r.kind == "archived" then
    bits[#bits + 1] = "archived"
  end
  if r.unread == true then bits[#bits + 1] = "new" end
  if r.model ~= "" then bits[#bits + 1] = model_name(r.model) end
  bits[#bits + 1] = human.count(r.messages, "msg")
  if r.cost > 0 then bits[#bits + 1] = string.format("$%.2f", r.cost) end
  if r.started ~= "" then bits[#bits + 1] = View.ago(r.started, now, zone) end
  return table.concat(bits, " · ")
end

--- The sessions as a list a thumb can read, under Live, Today and Earlier: each a row of its id and title (wrapped,
--- not cut) over a line of facts.
function View.sessions(rows: {View.Row}, archived_too: boolean, now?: integer, zone?: Time.Zone): string
  local at = now or 0
  local out: mut {string} = {}
  table.insert(out, '<div class="note" id="pastbar"><span class="where">Sessions</span> ' .. BACK .. "</div>")
  table.insert(out, '<div class="slist">')
  -- Today is the reader's, in `zone`.
  local today = if at > 0 then Time.format_date(at * 1000000000, zone) else "-" end
  local heading = ""
  for _, r in ipairs(rows) do
    local began = started_at(r.started)
    local day = if began ~= nil then Time.format_date(began * 1000000000, zone) else "" end
    local group = if r.kind == "live" then "Live" elseif day == today then "Today" else "Earlier" end
    if group ~= heading then
      heading = group
      table.insert(out, '<div class="sgroup">' .. group .. "</div>")
    end
    local url = "/info/" .. tostring(r.id)
    table.insert(out, '<a class="srow ' .. r.kind .. (if r.kind == "live" then " " .. r.state else "" end) .. '" href="' .. url ..
        '" hx-get="/ui' .. url .. '" hx-target="#past" hx-swap="innerHTML" hx-push-url="' ..
        url .. '"><span class="stitle"><b>' .. esc(View.ref_of(r)) .. "</b> " .. esc(if r.title ~= "" then r.title else "(no prompt)" end) ..
        '</span><span class="smeta">' .. esc(row_meta(r, at, zone)) .. "</span></a>")
  end
  if #rows == 0 then table.insert(out, '<div class="note">no sessions yet</div>') end
  table.insert(out, "</div>")
  table.insert(out, '<div class="note"><a class="flat" href="/list' .. (if archived_too then "" else "?archived=1" end) .. '" hx-get="/ui/sessions' ..
      (if archived_too then "" else "?archived=1" end) .. '" hx-target="#past" hx-swap="innerHTML">' ..
      (if archived_too then "hide archived" else "show archived" end) .. "</a></div>")
  return table.concat(out)
end

--- One session's detail: everything about it, whole, and what can be done with it.
function View.info(r: View.Row): string
  local out: mut {string} = {}
  table.insert(out, '<div class="note" id="pastbar"><span class="where">' .. View.sid(r) .. '</span> <button type="button" class="flat" hx-get="/ui/sessions" hx-target="#past" hx-swap="innerHTML" hx-push-url="/list">All sessions</button></div>')
  table.insert(out, '<div class="sinfo"><h2>' .. esc(View.ref_of(r)) .. " " .. esc(if r.title ~= "" then r.title else "(no prompt)" end) .. "</h2><dl>")
  local function fact(k: string, val: string, exact?: string)
    if val ~= "" then
      table.insert(out, "<dt>" .. k .. "</dt><dd" .. (if exact ~= nil then ' title="' .. esc(exact) .. '"' else "" end) .. ">" .. esc(val) .. "</dd>")
    end
  end
  fact("state", if r.kind == "live" then "live · " .. r.state elseif r.kind == "" then "saved" else r.kind end)
  fact("model", if r.model ~= "" and model_name(r.model) ~= r.model then model_name(r.model) .. " (" .. r.model .. ")" else r.model end)
  fact("started", r.started)
  fact("messages", human.number(r.messages), tostring(r.messages))
  fact("cost", if r.cost > 0 then string.format("$%.2f", r.cost) else "" end)
  fact("context", if r.context > 0 then human.count(r.context, "token") else "" end, String.counted(r.context, "token"))
  fact("under", if r.parent ~= nil then "#" .. tostring(r.parent) else "" end)
  table.insert(out, "</dl>")
  if r.first ~= "" then table.insert(out, '<div class="sfirst">' .. esc(r.first) .. "</div>") end
  table.insert(out, '<div class="sacts">')
  if r.kind == "live" then
    table.insert(out, '<button type="button" hx-get="/ui/go/' .. tostring(r.id) .. '" hx-target="#past" hx-swap="innerHTML">' .. (if r.here then "Back to it" else "Go to it" end) .. "</button>")
  else
    table.insert(out, '<button type="button" hx-get="/ui/past/' .. tostring(r.id) .. '" hx-target="#past" hx-swap="innerHTML" hx-push-url="/s/' .. tostring(r.id) .. '">Read it</button>')
  end
  if r.can_continue then
    table.insert(out, '<button type="button" hx-post="/ui/do" hx-swap="none" hx-vals=\'{"cmd":"continue","arg":"' .. tostring(r.id) .. '"}\'>Continue</button>')
  end
  if r.can_archive then
    local cmd = if r.kind == "archived" then "unarchive" else "archive" end
    table.insert(out, '<button type="button" class="quiet" hx-post="/ui/do" hx-swap="none" hx-vals=\'{"cmd":"' .. cmd .. '","arg":"' .. tostring(r.id) .. '"}\'>' ..
        (if r.kind == "archived" then "Unarchive" else "Archive" end) .. "</button>")
  end
  table.insert(out, "</div></div>")
  return table.concat(out)
end

--- A kept session's messages as the live log draws them, with each tool's result in its box.
function View.history(id: integer, messages: {Json.Value}, html: {Json.Value}, ats?: {integer}): string
  return table.concat(View.history_parts(id, messages, html, nil, ats))
end

--- As [`View.history`], its top-level parts one by one, so a long session can be sent in pieces. Where `open` is
--- given, a group of runs at the very end is drawn with that id, as the live log's open group, so the events that
--- come after (more runs, their results) find it. `ats` holds each message's time (Unix seconds, 0 where not known).
--- `read` (Unix seconds, where given and above 0) puts [`View.UNREAD`] above the first message kept after it.
function View.history_parts(id: integer, messages: {Json.Value}, html: {Json.Value}, open?: integer, ats?: {integer}, read?: integer): {string}
  local results: mut {string: {string: Json.Value}} = {}
  for _, one in ipairs(messages) do
    local message = Json.object_of(one)
    local blocks = if message ~= nil then Json.array_of(message["content"]) else nil end
    if blocks ~= nil then
      for _, b in ipairs(blocks) do
        local block = Json.object_of(b)
        if block ~= nil and block["type"] == "tool_result" then
          results[Json.string_of(block["tool_use_id"]) or ""] = block
        end
      end
    end
  end
  local parts: mut {string} = {}
  -- Consecutive run calls are one group row, drawn when something else comes (or at the end).
  local boxes: mut {string} = {}
  local group: View.Group = { n = 0, done = 0, bad = 0, hint = "", start = 0, ended = 0 }
  -- The ids stay apart from a live log's groups (and another session's), which are swapped by id.
  local seq = 1000000 + id * 10000
  local function flush(open_id?: integer)
    if #boxes == 0 then return end
    seq = seq + 1
    group.n = #boxes
    if open_id == nil then group.done = #boxes end
    local row = group_html(open_id or seq, group, table.concat(boxes))
    parts[#parts + 1] = row
    boxes = {}
    group = { n = 0, done = 0, bad = 0, hint = "", start = 0, ended = 0 }
  end
  for i, one in ipairs(messages) do
    local message = Json.object_of(one)
    if message ~= nil then
      local role = Json.string_of(message["role"])
      local at = if ats ~= nil then ats[i] or 0 else 0 end
      -- Above the first message after it that shows (not a run's answer alone).
      if read ~= nil and read > 0 and at > read and (role == "assistant" or words(message["content"]) ~= "") then
        flush()
        local line = View.UNREAD:gsub('class="unread"', 'class="unread" data-after="' .. tostring(at) .. '"')
        parts[#parts + 1] = line
        read = nil
      end
      if role == "assistant" then
        for _, item in ipairs(assistant_items({ html = (if html[i] ~= nil then html[i] else "" end) }, message, results, nil, at)) do
          if item.run then
            if #boxes == 0 then group.start, group.ended = at, at end
            boxes[#boxes + 1] = item.html
            group.bad = group.bad + (if item.failed then 1 else 0 end)
            group.done = group.done + (if item.done then 1 else 0 end)
            if not item.done then group.hint = item.hint end
          else
            flush()
            parts[#parts + 1] = item.html
          end
        end
      else
        local text = words(message["content"])
        local pics = pictures_of(message["content"], id)
        -- Answers alone (a run's results): the open group's last answer came then.
        if #boxes > 0 and at > 0 and text == "" and pics == "" then group.ended = at end
        if text ~= "" or pics ~= "" then
          flush()
          local turn = View.turn(View.user(text, pics), 'data-session="' .. tostring(id) .. '" data-seq="' .. tostring(i) .. '"')
          local stamped = View.stamp(turn, at)
          parts[#parts + 1] = stamped
        end
      end
    end
  end
  flush(open)
  return parts
end

--- A kept session, read only: its bar, then its messages.
--- The bar carries the session's own model and effort (`effort` "" for the default), which the composer bar shows
--- on this page in place of the live session's.
function View.past(id: integer, model: string, messages: {Json.Value}, html: {Json.Value}, can_continue?: boolean, effort?: string,
                   ats?: {integer}, ref?: string): string
  -- One bar of flat buttons: what this is, then what can be done from here.
  -- One bar: what this is, then Info. The line under it talks to this session: /continue makes it live.
  local kept = if can_continue == true then ' data-kept="' .. tostring(id) .. '"' else "" end
  local own = ' data-model="' .. esc(model) .. '" data-name="' .. esc(if model ~= "" then model_name(model) else "" end) ..
    '" data-effort="' .. esc(effort or "") .. '"'
  -- Its unique id as data, for the page's script; the bar shows its ref ("web/2"), or the id where it has none.
  local sid = if ref ~= nil then '<span class="sid ref" data-id="' .. tostring(id) .. '">' .. esc(ref) .. "</span>"
    else '<span class="sid">' .. tostring(id) .. "</span>" end
  local bar = '<div class="note" id="pastbar"' .. kept .. own .. ' data-id="' .. tostring(id) .. '"><span class="where">Read only · ' .. sid ..
    (if model ~= "" then " · " .. esc(model_name(model)) else "" end) .. "</span>" ..
    ' <button type="button" class="flat" hx-get="/ui/info/' .. tostring(id) ..
    '" hx-target="#past" hx-swap="innerHTML" hx-push-url="/info/' .. tostring(id) .. '">Info</button></div>'
  return bar .. View.history(id, messages, html, ats) .. View.chips(model, effort or "", true)
end

--- What a page that connects afresh is sent first, before the kept events: an empty log, so a
--- reconnect that gets every kept event again shows each of them once.
function View.clear(): string
  return '<div id="log" hx-swap-oob="innerHTML"></div>' .. clear_live() .. clear_resume() .. View.actions(View.new(), true) ..
    '<span id="meta" hx-swap-oob="true"></span><span id="session" hx-swap-oob="true"></span>' ..
    View.chips("", "", false) .. View.meter(View.new()) .. View.ask(View.new())
end

--- A session's page whose session is not there (an old link, a store made afresh): the bar with the way back, why,
--- and the sessions there are now (`list`, [`View.fn_sessions`]'s), so the page keeps its line and its keys.
function View.missing(given: string, why: string, list: string): string
  local bar = '<div class="note" id="pastbar"><span class="where">No session <span class="sid">' .. esc(given) .. "</span></span> " ..
    BACK .. "</div>"
  -- The store's own "no session N" says nothing more; another why (a store that cannot be read) is shown.
  local more = why ~= "" and why ~= "no session " .. given
  local said = "Session " .. given .. " is not here" .. (if more then ": " .. why else "" end) ..
    ". Go back to live, press Ctrl+1 for session 1, or open one of these."
  return bar .. View.notice(said) .. list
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

--- The GitHub sign-in, as /connect github prints it: who is signed in and whether the App reaches the checkout's
--- repository, the code to enter while a sign-in waits, or a button to start one. `said` is a note over it.
function View.github(st: View.GithubState, said?: string): string
  -- Laid out as /connect's rows are: "GitHub: state", then quieter lines, then the buttons in a row.
  local out: mut {string} = { '<div class="github connections">' }
  local function link(url: string, text: string): string
    return '<a href="' .. Html.raw_attr(Html.escape_attr(url)) .. '" target="_blank" rel="noopener">' .. esc(text) .. "</a>"
  end
  local function head(on: boolean, text: string)
    local line = '<p class="' .. (if on then "on" else "off" end) .. '"><strong>GitHub</strong>: ' .. text .. "</p>"
    out[#out + 1] = line
  end
  local function sub(text: string) out[#out + 1] = '<p class="sub">' .. text .. "</p>" end
  local function buttons(...: string)
    local row = '<div class="acts">' .. table.concat({ ... }) .. "</div>"
    out[#out + 1] = row
  end
  local function button(path: string, text: string): string
    return '<button type="button" hx-post="' .. path .. '" hx-target="closest .github" hx-swap="outerHTML">' .. text .. "</button>"
  end
  local check = button("/ui/github/check", "Check again")
  local signout = button("/ui/github/logout", "Sign out")
  if st.state == "in" then
    head(true, "signed in as <code>" .. esc(st.login or "?") .. "</code>. The agent pushes and opens pull requests as you.")
    local repo, reach, install = st.repo, st.reach, st.install
    if repo ~= nil and reach ~= nil then
      if reach == "yes" then
        sub("The App reaches <code>" .. esc(repo) .. "</code>.")
        buttons(signout)
      elseif reach == "added" then
        sub("Added <code>" .. esc(repo) .. "</code> to the App's repositories.")
        buttons(signout)
      elseif reach == "none" or reach == "account" then
        local fix = st.fix or install or "https://github.com/settings/installations"
        sub("The App does not reach <code>" .. esc(repo) .. "</code> yet. " ..
            link(fix, if reach == "none" then "Install it" else "Add the repository" end) .. ", then check again.")
        buttons(check, signout)
      else
        sub("Could not check <code>" .. esc(repo) .. "</code>: " .. esc(st.why or "unknown") .. ".")
        buttons(check, signout)
      end
    else
      if install ~= nil then
        sub("It reaches only the repositories you " .. link(install, "install the App on") .. ".")
      end
      buttons(signout)
    end
  elseif st.state == "waiting" then
    local uri = st.uri or "https://github.com/login/device"
    -- The copy button selects the code and puts it on the clipboard (app.js), so it is one click to paste on GitHub.
    head(false, 'enter <code class="devcode">' .. esc(st.code or "") .. '</code> at ' .. link(uri, (uri:gsub("^https://", ""))) .. ".")
    local every = tostring(st.interval or 5)
    out[#out + 1] = '<span hx-post="/ui/github/poll" hx-trigger="every ' .. every ..
      's" hx-target="closest .github" hx-swap="outerHTML"></span>'
    buttons('<button type="button" class="copy" data-copy="' .. esc(st.code or "") .. '">Copy code</button>', button("/ui/github/logout", "Cancel"))
  elseif st.state == "out" then
    head(false, "not signed in.")
    sub("Sign in so the agent can push and open pull requests as you.")
    buttons(button("/ui/github/start", "Sign in to GitHub"))
  else
    head(false, "not connected.")
    sub("Set <code>GITHUB_CLIENT_ID</code> (a GitHub App with device flow on) to sign in, or run <code>/connect github &lt;token&gt;</code>.")
  end
  -- Signed out, `why` is why the last sign-in ended.
  local shown_note = if said ~= nil and said ~= "" then said elseif st.state == "out" then st.why else nil end
  if shown_note ~= nil and shown_note ~= "" then
    local said_line = '<p class="note">' .. esc(shown_note) .. "</p>"
    out[#out + 1] = said_line
  end
  out[#out + 1] = "</div>"
  return table.concat(out)
end

--- A command as text shows it: mono, escaped.
function View.cmd(text: string): string
  return "<code>" .. esc(text) .. "</code>"
end

--- What /connect prints: each service, whether it is connected, and what connects it.
function View.connections(rows: {View.Connection}, said?: string): string
  local out: mut {string} = { '<div class="connections">' }
  if said ~= nil and said ~= "" then out[#out + 1] = '<p class="note">' .. esc(said) .. "</p>" end
  for _, one in ipairs(rows) do
    local action = one.action
    out[#out + 1] = '<p class="' .. (if one.connected then "on" else "off" end) .. '"><strong>' .. esc(one.name) .. "</strong>: " ..
      esc(one.state) .. "." .. (if action ~= nil then " " .. action else "" end) .. "</p>"
  end
  out[#out + 1] = "</div>"
  return table.concat(out)
end

--- A link that opens in a new tab, for what a function prints.
function View.out_link(url: string, text: string): string
  return '<a href="' .. Html.raw_attr(Html.escape_attr(url)) .. '" target="_blank" rel="noopener">' .. esc(text) .. "</a>"
end

--- A function's result as the log shows it: "you ran /name", then what it gave.
function View.fn(name: string, body: string, id?: integer, shut?: boolean): string
  -- A row like a group of snippets', open: what was asked for shows, and the row shuts it. Yours: by-user.
  return '<details class="msg fn runs by-user"' .. (if id ~= nil then ' id="fn-' .. tostring(id) .. '"' else "" end) ..
    (if shut == true then "" else " open" end) .. '><summary><span class="gs user"><span class="st">›</span><span class="name fname">/' ..
    esc(name) .. '</span></span></summary><div class="fnbody">' .. body .. "</div></details>"
end

--- The head of a group of function rows: "Ran 2 actions", yours.
local function fn_group_head(id: integer, n: integer, oob: boolean): string
  return '<span class="gs user" id="fg-' .. tostring(id) .. '-sum"' .. (if oob then ' hx-swap-oob="outerHTML"' else "" end) ..
    '><span class="st">›</span><span class="name">' .. esc(View.actions_name(n, true)) .. "</span></span>"
end

function View.fn_add(state: View.State, name: string, body: string): string
  state.fn_seq = state.fn_seq + 1
  local id = state.fn_seq
  local row = View.fn(name, body, id)
  local shut = View.fn(name, body, nil, true)
  local prev, prev_shut = state.fn_prev, state.fn_prev_shut
  state.fn_prev, state.fn_prev_shut = id, shut
  if prev == 0 then return row end
  local at = "#fn-" .. tostring(prev)
  if state.fn_group == 0 then
    -- The second in a row: the first folds into a new shut group, in its place.
    state.fn_group, state.fn_n = id, 1
    local g = tostring(id)
    return '<details class="runs fns by-user" id="fg-' .. g .. '" hx-swap-oob="outerHTML:' .. at .. '"><summary>' ..
      fn_group_head(id, 1, false) .. '</summary><div class="runbody" id="fg-' .. g .. '-body">' .. prev_shut .. "</div></details>" .. row
  end
  -- Later ones: the one before folds into the group, which counts it.
  state.fn_n = state.fn_n + 1
  local g = tostring(state.fn_group)
  return '<div hx-swap-oob="delete:' .. at .. '"></div><div hx-swap-oob="beforeend:#fg-' .. g .. '-body">' .. prev_shut .. "</div>" ..
    fn_group_head(state.fn_group, state.fn_n, true) .. row
end

--- The sessions as `/sessions` prints them into the log: one line each, the live first, a link to its page.
function View.fn_sessions(rows: {View.Row}, now?: integer, zone?: Time.Zone): string
  local at = now or 0
  local out: mut {string} = { '<div class="flist">' }
  for _, r in ipairs(rows) do
    local url = r.url or "/s/" .. tostring(r.id)
    table.insert(out, '<a class="frow ' .. r.kind .. '" href="' .. url .. '">' .. View.sid(r) .. '<span class="ft">' ..
        esc(if r.title ~= "" then r.title else "(no prompt)" end) .. '</span><span class="fm">' .. esc(row_meta(r, at, zone)) .. "</span></a>")
  end
  if #rows == 0 then table.insert(out, '<span class="dim">no sessions yet</span>') end
  table.insert(out, "</div>")
  return table.concat(out)
end

function View.fn_projects(projects: {View.Project}): string
  local out: mut {string} = { '<div class="flist">' }
  for _, p in ipairs(projects) do
    local meta = String.counted(p.sessions, "session") .. (if p.here then " · here" else "" end)
    table.insert(out, '<a class="frow" href="/p/' .. tostring(p.id) .. '"><span class="sid ref">' .. esc(p.key or tostring(p.id)) ..
        '</span><span class="ft">' .. esc(p.name) .. '</span><span class="fm">' .. esc(meta) .. "</span></a>")
  end
  table.insert(out, '<span class="dim">/project name goes to a project, and makes it where there is none.</span>')
  table.insert(out, "</div>")
  return table.concat(out)
end

return View
