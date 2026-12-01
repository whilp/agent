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
local Markup = require("cosmic.template.html")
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
    mut fn_prev_shut: Html.SafeHtml
    mut fn_group: integer
    mut fn_n: integer
    --- The calls the page ran that printed a function row, so the prompt after them does not show them again.
    shown: mut {string: boolean}
    --- The failed turn's cell ([`cmd.cosmic.agent.web.view.log.failure`]), nil for none: a retry updates it in place. The last id used, and
    --- whether a retry of it is on (Serve's resume, a `retry` line) and has shown nothing yet.
    mut err?: View.Failure
    mut err_seq: integer
    mut retrying: boolean
    --- The log as it is now, top first, for a page that loads late: what it shows, kept as records, drawn when a page
    --- needs it ([`cmd.cosmic.agent.web.view.log.draw`]). The events the page is sent are drawn from the same records.
    mut cells: mut {View.Cell}
    --- The boxes of the calls not yet answered, by id: a result fills its box.
    boxes: mut {string: View.Box}
    --- What the line above the composer offers: "unfinished" (the last turn did not finish: Finish it), "stopped"
    --- (Continue), or "" for nothing.
    mut resume: string
    --- Whether the session ended (its rpc child exited).
    mut exited: boolean
  end

  --- A tool call's box as the log keeps it: the call, and once it answers, its result and what it changed.
  record Box
    block: {string: Json.Value}
    mut result?: {string: Json.Value}
    mut changes?: {Json.Value}
  end

  --- One cell of the log: a top-level element of #log, as what it shows. `kind` says which: "html" (drawn once: a
  --- message, a note, a function's row, a proposal's card), "group" (a group of run calls: `gid`, `group`, `boxes`),
  --- "tool" (one call's box: `boxes[1]`), "fail" (a failed turn: `fail`, `mode`, `retry`) or "fns" (function rows
  --- folded into one: `gid`, `rows`). `key` is its element's id, by which a later event finds it ("" for none).
  record Cell
    kind: string
    key: string
    mut html?: Html.SafeHtml
    boxes?: mut {View.Box}
    gid?: integer
    group?: View.Group
    mut fail?: View.Failure
    mut mode?: string
    mut retry?: boolean
    rows?: mut {Html.SafeHtml}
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
    --- Whether it is pinned to the top of the list, ungrouped (the meta session always is).
    pinned?: boolean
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
    --- How many of its sessions are working now; nil where not counted.
    working?: integer
    --- When a session of it last moved (Unix seconds); nil for none.
    last?: integer
    --- Whether it is archived.
    archived?: boolean
  end

  --- A state for a live session that has shown nothing yet.
  new: function(facts?: Facts): View.State
  --- A stamp for Unix time `at` (seconds): an empty `<time class="ts">` the page fills in and shows on hover, on the
  --- marked prompt, or always after /time. Nothing for `at` 0.
  ts: function(at: integer): Html.SafeHtml
  --- What marks a person's message where the log draws it: its stamp (`at`, Unix seconds), and on a prompt's own box
  --- (not a peer's message or a report) the attributes the page reads, and whether it was a steer.
  record Mark
    at?: integer
    turn?: integer
    session?: integer
    seq?: integer
    steer?: boolean
  end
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
    mut action?: Html.SafeHtml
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

  cmd: function(text: string): Html.SafeHtml
  out_link: function(url: string, text: string): Html.SafeHtml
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
  notice: function(text: string): Html.SafeHtml
  --- The header's session (`#session`, out of band): its project's name, a link back to the project's view
  --- (`/p/<p>`), apart from its number in the project ("2" of "web/2"; its id where it has no ref), then its name.
  --- `data-id` is its unique id, which the page's script names it by.
  session_head: function(id: integer, ref?: string, name: string, project: string, p?: integer): Html.SafeHtml
  --- What stands for a part of `bytes` too long to send.
  too_long: function(bytes: integer): Html.SafeHtml
  --- The log emptied: "Context cleared.", and where its earlier messages went (`into`, 0 for nowhere).
  cleared: function(into: integer): Html.SafeHtml
  --- The note the log shows once the context was cleared, alone: see [`View.cleared`].
  cleared_note: function(into: integer): Html.SafeHtml
  --- The page's own id (`#page`), which it sends back as x-agent-page.
  page_mark: function(id: string): Html.SafeHtml
  --- The read mark (`#read`): Unix time `at`, up to which the reader read.
  read_mark: function(at: integer): Html.SafeHtml
  --- The tool boxes open (`#opened`), as JSON `keys`.
  opened_mark: function(keys: string): Html.SafeHtml
  --- The line over a list of a project's sessions: its name, and where the others are.
  project_line: function(name: string): Html.SafeHtml
  --- A person's message, escaped; a child session's report to the root ("[child #9 · task] finished its turn. Its
  --- last words:" and them, as serve sends it) is a card that folds: its first line, and its words as markdown.
  user: function(text: string, pictures?: Html.SafeHtml, shown?: {string: boolean}, mark?: View.Mark): Html.SafeHtml
  --- A child session's report as one line ("#9 count · done" and the gist of its words) that folds open to them,
  --- stamped at `at` (Unix seconds).
  report: function(head: string, rest: string, at?: integer): Html.SafeHtml
  --- `text` escaped for HTML, as markup that may be joined to the page's.
  escape: function(text: string): Html.SafeHtml
  --- A row's name as the page shows it: its ref ("web/2"), else "#" and its unique id.
  ref_of: function(r: View.Row): string
  --- A row's name in a `.sid` span: its ref, else its unique id (the stylesheet adds its "#").
  sid: function(r: View.Row): Html.SafeHtml
  --- `text` cut to at most `limit` bytes, at a character's edge.
  cut: function(text: string, limit: integer): string
  --- The text of a message's content, its text blocks joined by a blank line: "" where it has none.
  words: function(content?: Json.Value): string
  --- The most bytes of a tool's output shown.
  LIMIT: integer
  --- The header's tokens and cost, swapped in where they are; the model and the context as data for the composer.
  meta: function(state: View.State): Html.SafeHtml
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
  actions: function(state: View.State, live: boolean): Html.SafeHtml
  --- A plain note in the log, its text escaped.
  note: function(text: string): Html.SafeHtml
  --- A note in the log that something went wrong, its text escaped.
  bad: function(text: string): Html.SafeHtml
  --- The pictures of a message's content, as the log shows them; `session` tells the server where to read one.
  pictures_of: function(content?: Json.Value, session?: integer): Html.SafeHtml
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
    fn_seq = 0, fn_prev = 0, fn_prev_shut = Html.escape(""), fn_group = 0, fn_n = 0, shown = {}, err_seq = 0, retrying = false,
    cells = {}, boxes = {}, resume = "", exited = false }
end

function View.escape(text: string): Html.SafeHtml
  return Html.escape(text)
end

function View.ref_of(r: View.Row): string
  return r.ref or "#" .. tostring(r.id)
end

--- A session's name in a `.sid` span: its ref, else its unique id.
local function sid_html(id: integer, ref?: string): Html.SafeHtml
  return Markup.html('{{with .ref}}<span class="sid ref" data-id="{{$.id}}">{{.}}</span>{{else}}<span class="sid">{{.id}}</span>{{end}}',
    { id = id, ref = ref })
end

function View.sid(r: View.Row): Html.SafeHtml
  return sid_html(r.id, r.ref)
end

--- A message's words as markdown, its fenced blocks highlighted, in a fold's body.
local function md_body(words: string): Html.SafeHtml
  return Markup.html('<div class="runbody md">{{.}}</div>', Highlight.markdown(Markdown.html(words)))
end

--- A person's message: see [`View.user`].
local function user_html(text: string, pictures?: Html.SafeHtml, shown?: {string: boolean}, mark?: View.Mark): Html.SafeHtml
  local m: View.Mark = mark or {}
  local ts = View.ts(m.at or 0)
  -- The prompt's own box: its stamp, and the attributes the page reads.
  local box = { steer = m.steer == true, turn = if m.turn ~= nil then tostring(m.turn) else nil end,
    session = if m.session ~= nil then tostring(m.session) else nil end,
    seq = if m.seq ~= nil then tostring(m.seq) else nil end, ts = ts }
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
    return Markup.html('<details class="runs calls by-user"><summary><span class="gs user"><span class="st">›</span>\z
      <span class="name">{{.name}}</span></span></summary><div class="runbody">{{range .calls}}<p class="call ran">{{.}}</p>\z
      {{end}}</div></details>{{.rest}}',
      { name = View.actions_name(#calls, true), calls = calls, rest = user_html(left, pictures, nil, mark) })
  end
  if left ~= text then return user_html(left, pictures, nil, mark) end
  -- The page's start of a role's session ("[begin]", as /tutorial sends it): the session looks empty until it answers.
  if text == "[begin]" then return Html.escape("") end
  if pictures ~= nil and Html.filled(pictures) then
    -- The pictures are View.pictures_of's markup.
    return Markup.html('<div class="msg user{{if .box.steer}} steer{{end}}"{{with .box.turn}} data-turn="{{.}}"{{end}}\z
      {{with .box.session}} data-session="{{.}}"{{end}}{{with .box.seq}} data-seq="{{.}}"{{end}}>{{.box.ts}}{{.pics}}{{with .text}}<div class="said">{{.}}</div>{{end}}</div>',
      { box = box, pics = pictures, text = text })
  end
  -- A message from another session of the tree (Host.session_send): a shut row like a group of actions, "Message from
  -- #9"; its words show when it is opened.
  local from, said = text:match("^%[from #([%w/-]+)%] (.*)$")
  if from ~= nil and said ~= nil then
    -- An older message names its sender by its unique id ("#9"); a newer one by its ref ("web/2").
    local sender = if from:find("/", 1, true) ~= nil then from else "#" .. from end
    return Markup.html('<details class="runs msg peer"><summary>{{.ts}}<span class="gs peer"><span class="st">←</span>\z
      <span class="name">Message from {{.sender}}</span></span></summary>{{.body}}</details>',
      { ts = ts, sender = sender, body = md_body(said) })
  end
  local head, rest = text:match("^(%[child #%d+[^\n]*)\n\n(.*)$")
  if head == nil and text:match("^%[child #%d+") ~= nil and text:find("\n", 1, true) == nil then
    head, rest = text, ""
  end
  if head == nil or rest == nil then
    return Markup.html('<div class="msg user{{if .box.steer}} steer{{end}}"{{with .box.turn}} data-turn="{{.}}"{{end}}\z
      {{with .box.session}} data-session="{{.}}"{{end}}{{with .box.seq}} data-seq="{{.}}"{{end}}>{{.box.ts}}{{.text}}</div>', { box = box, text = text })
  end
  return View.report(head, rest, m.at)
end

function View.user(text: string, pictures?: Html.SafeHtml, shown?: {string: boolean}, mark?: View.Mark): Html.SafeHtml
  return user_html(text, pictures, shown, mark)
end

--- `head` is "[child #9 · count] finished its turn. Its last words:" (or "[child #9] ended its turn early: why").
function View.report(head: string, rest: string, at?: integer): Html.SafeHtml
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
  return Markup.html('<details class="runs msg report{{if .bad}} bad{{end}}"><summary>{{.ts}}<span class="gs {{.class}}">\z
    <span class="st">{{.st}}</span><span class="name">Report from #{{.id}}</span>{{with .name}}<span class="task">{{.}}</span>\z
    {{end}}<span class="state">{{.state}}</span></span></summary>{{.body}}</details>',
    { ts = View.ts(at or 0), bad = not ok, class = if ok then "ok" else "bad" end, st = if ok then "✓" else "✗" end, id = id or "?", name = name or "",
      state = state, body = if rest ~= "" then md_body(rest) else Html.escape("") end })
end

function View.ts(at: integer): Html.SafeHtml
  if at <= 0 then return Html.escape("") end
  return Markup.html('<time class="ts" datetime="{{.}}"></time>', Time.format_rfc3339(at * 1000000000))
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
function View.pictures_of(content?: Json.Value, session?: integer): Html.SafeHtml
  local blocks = Json.array_of(content)
  if blocks == nil then return Html.escape("") end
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
        out[#out + 1] = url
      end
    end
  end
  if #out == 0 then return Html.escape("") end
  return Markup.html('<div class="pics">{{range .}}<a class="pic" href="{{.}}" target="_blank"><img src="{{.}}" \z
    alt="a picture" loading="lazy"></a>{{end}}</div>', out)
end

function View.safe_id(id: string): string
  return (id:gsub("[^%w_%-]", "_"))
end

function View.note(text: string): Html.SafeHtml
  return Markup.html('<div class="note">{{.}}</div>', text)
end

function View.bad(text: string): Html.SafeHtml
  return Markup.html('<div class="msg bad">{{.}}</div>', text)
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
function View.chips(model: string, effort: string, kept: boolean): Html.SafeHtml
  local name = if model ~= "" then model_name(model) else "" end
  local level = if effort ~= "" then effort else "auto" end
  local filled = EFFORT_BARS[level] or 0
  local record Bar
    x: string
    y: integer
    h: integer
    on: boolean
  end
  local bars: mut {Bar} = {}
  for i, x in ipairs({ "2.5", "5.9", "9.3", "12.7" }) do
    bars[i] = { x = x, y = 13 - 3 * i, h = 4 + 3 * (i - 1), on = i <= filled }
  end
  local model_title = if kept then (if model ~= "" then model .. " · " else "" end) .. "/continue first to change it"
    elseif model ~= "" then model .. " (change the model)" else "Change the model" end
  local effort_title = if kept then "effort " .. level .. " · /continue first to change it"
    else "effort " .. level .. " (change how hard the next turn thinks)" end
  return Markup.html('<span id="{{.wrap}}" class="set" hx-swap-oob="true"><button id="{{.prefix}}model-chip" \z
    type="button" class="model-chip" data-line="{{.model_line}}" title="{{.model_title}}"{{if .unnamed}} hidden{{end}}>\z
    <span>{{.name}}</span></button><button id="{{.prefix}}effort-chip" type="button" class="effort-chip{{if .unset}} unset{{end}}" \z
    data-line="{{.effort_line}}" data-level="{{.level}}" title="{{.effort_title}}" aria-label="{{.effort_title}}">\z
    <svg class="ico" viewBox="0 0 16 16" aria-hidden="true">{{range .bars}}<rect x="{{.x}}" y="{{.y}}" width="2" height="{{.h}}" \z
    rx=".8"{{if .on}} class="on"{{end}}/>{{end}}</svg></button></span>',
    { wrap = if kept then "kept-chips" else "live-chips" end, prefix = if kept then "kept-" else "" end,
      model_line = if kept then "/continue" else "/model " end, model_title = model_title, unnamed = name == "", name = name,
      unset = effort == "", effort_line = if kept then "/continue" else "/effort " end, level = level,
      effort_title = effort_title, bars = bars })
end

--- The composer bar's context and cache indicators for the live session, swapped in out of band, in whole percent:
--- the context against the session length to aim for (`state.facts.target`; a ring and its share, marked past 100%), and
--- the share of input read from the cache. Each is hidden while it has no number.
function View.meter(state: View.State): Html.SafeHtml
  local target = if state.facts.target > 0 then state.facts.target else 250000 end
  local pct = if state.facts.context > 0 then math.floor(100 * state.facts.context / target + 0.5) else -1 end
  local hit = if state.facts.inputs > 0 then math.floor(state.facts.cached * 100 / state.facts.inputs + 0.5) else -1 end
  -- app.js reads the ring's stroke-dasharray into the Send button's ring (--ctx).
  return Markup.html('<span id="st-ctx" hx-swap-oob="true" title="{{.ctx_title}}"\z
    {{if .no_ctx}} hidden{{else if .over}} class="warn"{{end}}><svg class="ico" viewBox="0 0 16 16" aria-hidden="true">\z
    <circle cx="8" cy="8" r="5.5" opacity=".3"/><circle id="ring" cx="8" cy="8" r="5.5" transform="rotate(-90 8 8)" \z
    pathLength="100" stroke-dasharray="{{.dash}} 100"/></svg><span>{{with .ctx}}{{.}}%{{end}}</span></span>\z
    <span id="st-cache" hx-swap-oob="true" title="cache: share of input tokens read from the cache"{{if .no_hit}} hidden{{end}}>\z
    <svg class="ico" viewBox="0 0 16 16" aria-hidden="true"><path d="M3 8a5 5 0 0 1 8.6-3.4M13 8a5 5 0 0 1-8.6 3.4M12 2.2v2.8H9.2M4 \z
    13.8V11h2.8"/></svg><span>{{with .hit}}{{.}}%{{end}}</span></span>',
    { ctx_title = "context: " .. human.exact(state.facts.context) .. " " .. human.noun(state.facts.context, "token") ..
        "; the target is " .. human.exact(target) .. " (setting CONTEXT_TARGET)",
      no_ctx = pct < 0, over = pct >= 100, dash = math.tointeger(math.min(100, math.max(pct, 0))) or 0,
      ctx = if pct >= 0 then math.tointeger(pct) else nil end, no_hit = hit < 0, hit = if hit >= 0 then math.tointeger(hit) else nil end })
end

--- The composer bar's budget indicator, swapped in out of band: the share of the budget spent (`percent`, nil where
--- it is not known, which hides it; marked from 80%), and what is left in its title.
function View.budget(percent?: integer, left?: string): Html.SafeHtml
  return Markup.html('<span id="st-budget" hx-swap-oob="true" title="budget: {{.left}}"\z
    {{if .unknown}} hidden{{else if .high}} class="warn"{{end}}><svg class="ico" viewBox="0 0 16 16" aria-hidden="true">\z
    <circle cx="8" cy="8" r="5.5"/><path d="M8 4.8v6.4M9.8 6.4c-.4-.7-1.1-1-1.8-1-1 0-1.8.5-1.8 1.3 0 1.9 3.6.9 3.6 2.8 0 .8-.8 \z
    1.4-1.8 1.4-.8 0-1.5-.4-1.9-1"/></svg><span>{{with .percent}}{{.}}%{{end}}</span></span>',
    { left = left or "", unknown = percent == nil, high = percent ~= nil and percent >= 80, percent = percent })
end

--- A picture waiting in the composer: its thumbnail (the server holds it, by `sha`), the field that sends it with
--- the message, and a button that takes it out.
function View.picture_chip(sha: string): Html.SafeHtml
  return Markup.html('<span class="chip"><img src="/ui/img/{{.}}" alt="a picture"><input type="hidden" name="image" \z
    value="{{.}}"><button type="button" class="unpic" aria-label="Remove the picture">✕</button></span>', sha)
end

function View.meta(state: View.State): Html.SafeHtml
  local tokens = state.facts.tokens
  -- Its tokens; not its cost, which the page no longer shows (Will, 2026-12-01). Each fact is its own span, and the
  -- header's gap spaces them. The model and effort as data, for a script that asks (the composer bar's buttons are
  -- View.chips).
  local meta = Markup.html('<span id="meta" hx-swap-oob="true" data-effort="{{.effort}}" data-model="{{.model}}" \z
    data-name="{{.name}}"{{with .title}} title="{{.}}"{{end}}>{{with .tokens}}<span>{{.}}</span>{{end}}</span>',
    { effort = state.facts.effort, model = state.facts.model, name = model_name(state.facts.model),
      title = if tokens > 0 then human.exact(tokens) .. " " .. human.noun(tokens, "token") else nil end,
      tokens = if tokens > 0 then human.tokens(tokens) else nil end })
  return Html.concat({ meta, View.chips(state.facts.model, state.facts.effort, false), View.meter(state) })
end

--- The send and stop buttons and the status line, by whether a turn is on; `live` is false once
--- the session has ended, and then nothing is sent.
function View.actions(state: View.State, live: boolean): Html.SafeHtml
  local busy = state.facts.busy
  local label = if busy then "Steer" else "Send" end
  -- A glyph, its word for a reader of the page by sound: Send an arrow up, Steer an arrow that turns into the running
  -- turn. The button's round border is the context ring (app.css, app.js).
  return Markup.html('<div id="actions" class="row" hx-swap-oob="true">{{if .stop}}<button id="stop" type="button" \z
    hx-post="/ui/stop" hx-swap="none" aria-label="Stop" title="Stop the turn"><svg class="ico" viewBox="0 0 16 16" \z
    aria-hidden="true"><rect class="solid" x="3.5" y="3.5" width="9" height="9" rx="1.6"/></svg></button>{{end}}\z
    <button id="send" type="submit" aria-label="{{.label}}" title="{{.label}} (Enter)"{{if .off}} disabled{{end}}>\z
    <svg class="ico" viewBox="0 0 16 16" aria-hidden="true">{{if .busy}}<path d="M4 3v4.5a2.5 2.5 0 0 0 2.5 2.5H12M9.5 7.5 12 10l-2.5 \z
    2.5"/>{{else}}<path d="M8 13V3.5M4 7.5 8 3.5l4 4"/>{{end}}</svg><span class="word">{{.label}}</span></button></div>\z
    <span id="status" hx-swap-oob="true"{{if .busy}} class="busy"{{end}}>{{if .busy}}working{{end}}</span>',
    { stop = busy and live, label = label, off = not live, busy = busy })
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

function View.link_sessions(html: string, known: function(id: integer): boolean, _root: integer, refs?: View.Refs): string
  local project = if refs ~= nil then refs.project else nil end
  local ref = if refs ~= nil then refs.ref else nil end
  local find = if refs ~= nil then refs.find else nil end
  if html:find("#", 1, true) == nil and (project == nil or html:find("roject", 1, true) == nil) and
      (find == nil or html:find("%a/%d") == nil) then
    return html
  end
  local function sref_chip(id: integer, shown: string): string
    local href = if refs ~= nil and refs.url ~= nil then refs.url(id) else "/s/" .. tostring(id) end
    return Html.raw(Markup.html('<a class="sref" href="{{.href}}" title="session {{.shown}}">{{.shown}}</a>',
      { href = href, shown = shown }))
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
      return hold(Html.raw(Markup.html('<a class="pref" href="#proposal-{{.digits}}">{{.word}} #{{.digits}}</a>',
        { word = word, digits = digits })))
    end)
    if project ~= nil then
      held_text = held_text:gsub("([Pp]roject) (%d+)", function(word: string, digits: string): string
        local name = project(math.tointeger(tonumber(digits)) or 0)
        if name == nil or name == "" then return word .. " " .. digits end
        return hold(Html.raw(Markup.html('<a class="pjref" href="/p/{{.digits}}" title="{{.word}} {{.digits}}">{{.name}}</a>',
          { word = word, digits = digits, name = name })))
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
      tag = Html.raw(Markup.html('<a class="sref" href="{{.href}}" title="session {{.shown}}">',
        { href = if url ~= nil then url(id) else "/s/" .. tostring(id) end,
          shown = shown or "#" .. tostring(id) }))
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

function View.session_head(id: integer, ref?: string, name: string, project: string, p?: integer): Html.SafeHtml
  local number = if ref ~= nil then ref:match("/(%d+)$") else nil end
  local linked = project ~= "" and p ~= nil and p > 0
  return Markup.html('<span id="session" hx-swap-oob="true" data-id="{{.id}}"><span class="sep">/</span>{{if .linked}}<a class="proj" \z
    href="/p/{{.p}}" title="project {{.project}}">{{.project}}</a><span class="sep">/</span>{{end}}{{with .number}}<span class="sid ref" \z
    data-id="{{$.id}}">{{.}}</span>{{else}}{{.sid}}{{end}}{{with .name}} <span class="sname">{{.}}</span>{{end}}</span>',
    { project = project, p = p or 0, linked = linked, id = id, number = if linked then number else nil end,
      sid = sid_html(id, ref), name = name })
end

function View.too_long(bytes: integer): Html.SafeHtml
  return Markup.html('<div class="note">(a part of {{.}} KiB was too long to show)</div>', bytes // 1024)
end

function View.cleared_note(into: integer): Html.SafeHtml
  return Markup.html('<div class="note">Context cleared.{{if .into}} Its earlier messages are in #{{.into}}.{{end}}</div>',
    { into = if into > 0 then into else nil end })
end

function View.cleared(into: integer): Html.SafeHtml
  return Markup.html('<div id="log" hx-swap-oob="innerHTML">{{.}}</div>', View.cleared_note(into))
end

function View.page_mark(id: string): Html.SafeHtml
  return Markup.html('<span id="page" hidden data-page="{{.}}" hx-swap-oob="true"></span>', id)
end

function View.read_mark(at: integer): Html.SafeHtml
  return Markup.html('<span id="read" hidden hx-swap-oob="true" data-at="{{.}}"></span>', at)
end

function View.opened_mark(keys: string): Html.SafeHtml
  return Markup.html('<span id="opened" hidden hx-swap-oob="true" data-keys="{{.}}"></span>', keys)
end

function View.project_line(name: string): Html.SafeHtml
  return Markup.html('<div class="dim">{{.}} · /projects for the others</div>', name)
end

function View.notice(text: string): Html.SafeHtml
  return Markup.html('<div class="note bad" role="alert">{{.}}</div>', text)
end

--- A command as text shows it: mono, escaped.
function View.cmd(text: string): Html.SafeHtml
  return Markup.html("<code>{{.}}</code>", text)
end

--- A link that opens in a new tab, for what a function prints.
function View.out_link(url: string, text: string): Html.SafeHtml
  return Markup.html('<a href="{{.url}}" target="_blank" rel="noopener">{{.text}}</a>', { url = url, text = text })
end

return View
