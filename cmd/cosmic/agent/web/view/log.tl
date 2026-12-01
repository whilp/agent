--- The log of the page of `cosmic agent serve`, as HTML: each rpc event drawn as the fragments htmx swaps in
--- ([`LogView.render_object`]), a kept session's messages drawn the same way ([`LogView.history`]), and the rows of
--- the page's functions. The types and the parts they share are the view module's.
--- @public

local Html = require("cosmic.html")
local Markup = require("cosmic.template.html")
local Json = require("cosmic.json")
local Markdown = require("cosmic.markdown")
local Protocol = require("cosmic.agent.protocol")
local Highlight = require("cmd.cosmic.agent.web.highlight")
local Show = require("cosmic.agent.show")
local String = require("cosmic.string")
local Facts = require("cmd.cosmic.agent.web.facts")
local human = require("cmd.cosmic.agent.web.human")
local View = require("cmd.cosmic.agent.web.view")

local words = View.words
local model_name = View.model_name
local pictures_of = View.pictures_of
local safe_id = View.safe_id

local type SafeHtml = Html.SafeHtml

--- No markup.
local NONE = Html.escape("")

--- Markup of `parts`, one after another.
local concat = Html.concat

local function note(text: string): SafeHtml
  return (View.note(text))
end

local function bad(text: string): SafeHtml
  return (View.bad(text))
end

local record LogView
  --- What a page that connects afresh is sent first: an empty log and status.
  clear: function(): SafeHtml
  --- A failed turn's error as its cell says it: a short state by what went wrong (no credit, a refused key, a rate
  --- limit, an overloaded or failing server, no network), a link that fixes it where there is one, the raw words.
  failure: function(why: string, model?: string): View.Failure
  --- A function's result as the log shows it ([`LogView.fn`]), and `/sessions`'s list.
  fn: function(name: string, body: SafeHtml, id?: integer, shut?: boolean): SafeHtml
  --- A function's result added to the log: the newest of a run of them shows open, the ones before fold into one
  --- shut "Ran N actions" row (hx-swap-oob parts move them).
  fn_add: function(state: View.State, name: string, body: SafeHtml): SafeHtml
  --- A kept session's messages as the live log draws them, with no bar.
  history: function(id: integer, messages: {Json.Value}, html: {Json.Value}, ats?: {integer}): SafeHtml
  --- A kept session, read only; `html` holds each assistant message's rendered words, by its index; its bar shows `ref` ("web/2").
  past: function(id: integer, model: string, messages: {Json.Value}, html: {Json.Value}, can_continue?: boolean, effort?: string,
    ats?: {integer}, ref?: string): string
  proposal: function(e: Protocol.Event): SafeHtml
  proposal_done: function(e: Protocol.Event): SafeHtml
  --- The fragments for one line of the rpc child's events; `state` carries what spans events.
  render: function(state: View.State, line: string): {View.Out}
  --- As `render`, for a line already decoded.
  render_object: function(state: View.State, object: {string: Json.Value}): {View.Out}
  --- A kept session's messages as the cells of its log ([`View.Cell`]), each drawn by [`LogView.draw`].
  history_cells: function(id: integer, messages: {Json.Value}, html: {Json.Value}, ats?: {integer}, read?: integer): {View.Cell}
  --- One cell of the log, drawn: see [`View.Cell`].
  draw: function(cell: View.Cell, lazy?: string): SafeHtml
  --- The body of a box's fold left out of a drawn cell: see [`LogView.draw`].
  fold_body: function(cells: {View.Cell}, key: string): SafeHtml?
  --- The parts of the page around the log as they are now, out of band: the totals, the actions, the resume line, the
  --- OK? bar.
  around: function(state: View.State): SafeHtml
  --- The least bytes of a fold's body that [`LogView.draw`] leaves out: smaller ones stay.
  LAZY_MIN: integer
end

LogView.LAZY_MIN = 512

--- How much of `text` is whole blocks: up to its last blank line or closed code fence outside a
--- code block; 0 where no block has ended yet.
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

local function clear_live(): SafeHtml
  return Markup.html('<div id="live" hx-swap-oob="innerHTML"></div>')
end

local function clear_resume(): SafeHtml
  return Markup.html('<div id="resume" hx-swap-oob="true"></div>')
end

--- The line above the composer, out of band, by what it offers ([`View.State.resume`]).
local function resume_html(offer: string): SafeHtml
  if offer == "unfinished" then
    return Markup.html('<div id="resume" class="note" hx-swap-oob="true">This session\'s last turn did not finish. \z
      <button type="button" hx-post="/ui/resume" hx-swap="none">Finish it</button></div>')
  elseif offer == "stopped" then
    return Markup.html('<div id="resume" class="note again" hx-swap-oob="true">\z
      Stopped. <button type="button" hx-post="/ui/resume" hx-swap="none">Continue</button></div>')
  end
  return clear_resume()
end

local function count_lines(text: string): integer
  if text == "" then return 0 end
  local _, n = text:gsub("\n", "")
  return n + (if text:sub(-1) == "\n" then 0 else 1 end)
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

--- `text` cut to `limit` bytes, and the note that says how much was left out (none where nothing was).
local function cut_note(text: string, limit: integer): string, SafeHtml
  local shown = View.cut(text, limit)
  local left = #text - #shown
  if left <= 0 then return shown, NONE end
  return shown, Markup.html('<span class="more">… and {{.}} more</span>', human.count(left, "byte"))
end

--- Whether a box's part `key` is drawn open: as the reader left it, else `default`.
local function open_of(key: string, default: boolean): boolean
  local want = View.opened[key]
  if want == nil then return default end
  return want
end

--- The lines of a diff as HTML, and how many it adds and takes out.
local function diff_html(lines: {string}, lang?: string): SafeHtml, integer, integer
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
local function change_html(path: string, edits: {Json.Value}): SafeHtml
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
  return Markup.html('<details class="change"{{if .open}} open{{end}}><summary><span class="path">{{.path}}</span> \z
    <span class="add">+{{.added}}</span> <span class="del">−{{.removed}}</span></summary>\z
    <pre class="diff{{if .lang}} hl lang{{end}}">{{.body}}</pre></details>',
    { open = #lines <= 40, path = path, added = added, removed = removed, lang = lang ~= nil, body = body })
end

--- What a snippet changed (the rpc's result event), as a list of files.
local function changes_html(changes?: {Json.Value}): SafeHtml
  if changes == nil or #changes == 0 then return NONE end
  local out: mut {SafeHtml} = {}
  for _, one in ipairs(changes) do
    local c = Json.object_of(one)
    if c ~= nil then
      local path = Json.string_of(c["path"]) or ""
      local edits = Json.array_of(c["edits"])
      local more = Json.integer_of(c["more"])
      if more ~= nil then
        out[#out + 1] = Markup.html('<div class="change note">… and {{.}}</div>', human.count(more, "more change"))
      elseif edits ~= nil then
        out[#out + 1] = change_html(path, edits)
      else
        out[#out + 1] = Markup.html('<div class="change"><span class="path">{{.path}}</span> \z
          <span class="note">written, {{.lines}}</span></div>',
          { path = path, lines = human.count(Json.integer_of(c["lines"]) or 0, "line") })
      end
    end
  end
  return Markup.html('<div class="changes">{{.}}</div>', concat(out))
end

--- The notes in brackets before what run printed, each a row.
local function run_notes(notes: {string}): SafeHtml
  return Markup.html('{{range .}}<div class="note runnote">{{.}}</div>{{end}}', notes)
end

--- A box's fold (`kind` "code" or "output", its part `key`): its summary, and its body where it is open, or small, or
--- `lazy` is nil. Else the body is left out and fetched from /ui/fold (`lazy`: more of its query, "&kept=12" for a
--- kept session's) as the reader opens it: about four fifths of a long session's bytes are what its calls ran and
--- printed, which the reader sees only in these folds.
local function fold(kind: string, key: string, open: boolean, summary: SafeHtml, body: SafeHtml, lazy?: string): SafeHtml
  if lazy ~= nil and not open and #Html.raw(body) >= LogView.LAZY_MIN then
    return Markup.html('<details class="{{.kind}}" data-key="{{.key}}" hx-get="{{.url}}" hx-trigger="toggle once" \z
      hx-swap="beforeend"><summary>{{.summary}}</summary></details>',
      { kind = kind, key = key, url = "/ui/fold?key=" .. key .. lazy, summary = summary })
  end
  return Markup.html('<details class="{{.kind}}" data-key="{{.key}}"{{if .open}} open{{end}}><summary>{{.summary}}</summary>\z
    {{.body}}</details>', { kind = kind, key = key, open = open, summary = summary, body = body })
end

--- What run answered, in its parts: the notes in brackets before it, what it printed, what it returned, its error.
--- What it printed folds, open where the reader left the box's `key` open. Its fold's body too, where it has one.
local function run_output(text: string, failed: boolean, key: string, lazy?: string): SafeHtml, string, SafeHtml?
  local pieces: mut {SafeHtml} = {}
  local notes: mut {string} = {}
  local meta = ""
  local rest = text
  if rest:find("^The checker refused the snippet") ~= nil then
    local head, body = rest:match("^([^\n]*)\n?(.*)$")
    local shown, more = cut_note(body or "", View.LIMIT)
    return Markup.html('<div class="refused"><div class="label">{{.head}}</div><pre class="err">{{.shown}}{{.more}}</pre></div>',
      { head = head or "", shown = shown, more = more }), "not run", nil
  end
  while rest:sub(1, 1) == "[" do
    local stop = rest:find("%]\n") or rest:find("%]$")
    if stop == nil then break end
    table.insert(notes, rest:sub(2, stop - 1))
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
  local inner: SafeHtml? = nil
  if rest ~= "" then
    local shown, more = cut_note(rest, View.LIMIT)
    meta = human.count(count_lines(rest), "line")
    -- What it printed is folded, its size in the summary; errors and the returned value stay open. The notes before
    -- it (the output was cut, say) are about it, so they fold with it, and the summary says it was cut.
    local cut = table.concat(notes):find("cut", 1, true) ~= nil
    local body = Markup.html('{{.notes}}<pre class="out">{{.shown}}{{.more}}</pre>',
      { notes = run_notes(notes), shown = shown, more = more })
    inner = body
    pieces[#pieces + 1] = fold("output", key, open_of(key, false),
      Markup.html("output · {{.meta}}{{if .cut}} · cut{{end}}", { meta = meta, cut = cut }), body, lazy)
    notes = {}
  end
  if returned ~= "" then
    local shown, more = cut_note(returned, 2000)
    pieces[#pieces + 1] = Markup.html('<div class="returned"><span class="label">returned</span> <code class="hl">\z
      {{.code}}{{.more}}</code></div>', { code = Highlight.code("json", shown), more = more })
    meta = (if meta ~= "" then meta .. ", " else "" end) .. "returned"
  end
  if error_text ~= "" then
    local shown, more = cut_note(error_text, View.LIMIT)
    pieces[#pieces + 1] = Markup.html('<pre class="err">{{.shown}}{{.more}}</pre>', { shown = shown, more = more })
  end
  return concat({ run_notes(notes), concat(pieces) }), meta, inner
end

--- A box drawn ([`tool_parts`]), and the bodies of its folds, where it has them.
local record ToolParts
  html: SafeHtml
  code?: SafeHtml
  output?: SafeHtml
end

local function tool_parts(block: {string: Json.Value}, result?: {string: Json.Value}, changes?: {Json.Value}, oob?: boolean,
                          lazy?: string): ToolParts
  local raw_id = Json.string_of(block["id"]) or ""
  local id = safe_id(raw_id)
  local name = Json.string_of(block["name"]) or "tool"
  local input = Json.object_of(block["input"])
  local failed = result ~= nil and result["is_error"] == true
  local state = if result == nil then "running" elseif failed then "bad" else "ok" end
  local hint, body = "", NONE
  local code_body, out_body: SafeHtml?, SafeHtml? = nil, nil
  local code = if input ~= nil then Json.string_of(input["code"]) else nil end
  local command = if input ~= nil then Json.string_of(input["command"]) else nil end
  local path = if input ~= nil then Json.string_of(input["path"]) else nil end
  if code ~= nil then
    hint = first_line(code)
    local shown, more = cut_note(code, View.LIMIT)
    local n = count_lines(code)
    local key = "t-" .. id .. ":code"
    local inner = Markup.html('<pre class="hl">{{.code}}{{.more}}</pre>', { code = Highlight.code("teal", shown), more = more })
    code_body = inner
    body = fold("code", key, open_of(key, result == nil and n <= 12), Markup.html("code · {{.}}", human.count(n, "line")),
      inner, lazy)
  elseif command ~= nil then
    hint = first_line(command)
    body = Markup.html('<pre class="cmd hl">{{.}}</pre>', Highlight.code("console", "$ " .. command))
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
  local out, meta = NONE, ""
  if result ~= nil then
    local text = words(result["content"])
    if name == "run" then
      out, meta, out_body = run_output(text, failed, "t-" .. id .. ":output", lazy)
    elseif text ~= "" then
      local shown, more = cut_note(text, View.LIMIT)
      out = Markup.html('<pre class="{{.class}}">{{.shown}}{{.more}}</pre>',
        { class = if failed then "err" else "out" end, shown = shown, more = more })
      meta = human.count(count_lines(text), "line")
    end
  end
  local html = Markup.html('<div class="tool {{.state}}" id="t-{{.id}}"{{if .oob}} hx-swap-oob="outerHTML"{{end}}>\z
    <div class="head"><span class="st">{{.status}}</span><span class="name">{{.name}}</span>\z
    {{with .hint}}<code class="hint">{{.}}</code>{{end}}{{with .meta}}<span class="meta">{{.}}</span>{{end}}</div>\z
    {{.body}}{{.out}}{{.changes}}</div>',
    { state = state, id = id, oob = oob == true, status = if result == nil then "…" elseif failed then "✗" else "✓" end,
      name = name, hint = hint, meta = meta, body = body, out = out, changes = changes_html(changes) })
  return { html = html, code = code_body, output = out_body }
end

--- A tool call's box, by the tool: run's code (Teal, highlighted, folded), bash's command, an edit's diff; under it,
--- where the result is known, what it printed, returned and changed. `oob` swaps it in for the box drawn while it ran.
--- Each fold names its key (data-key), by which the page tells the server it was opened or shut by hand (/ui/open);
--- what the reader opened or shut stays so. `lazy`: see [`fold`].
local function tool_box(block: {string: Json.Value}, result?: {string: Json.Value}, changes?: {Json.Value}, oob?: boolean,
                        lazy?: string): SafeHtml
  return tool_parts(block, result, changes, oob, lazy).html
end

--- One part of an assistant message ([`assistant_items`]): its markup, and for a tool call, its id, its box's
--- element id, whether it is a run call and how it went.
local record Item
  html: SafeHtml
  run: boolean
  id: string
  box: string
  failed: boolean
  done: boolean
  hint: string
  --- A tool call's box as the log keeps it.
  rec?: View.Box
end

--- The place of the newest cell of the log with element id `key`; 0 where the log has none (it went with an earlier
--- cut).
local function place(state: View.State, key: string): integer
  local cells = state.cells
  for k = #cells, 1, -1 do
    if cells[k]!.key == key then return k end
  end
  return 0
end

--- The newest cell of the log with element id `key`: see [`place`].
local function find(state: View.State, key: string): View.Cell?
  local at = place(state, key)
  return if at > 0 then state.cells[at] else nil end
end

--- Adds `cell` to the end of the log.
local function add(state: View.State, cell: View.Cell)
  local cells = state.cells
  cells[#cells + 1] = cell
end

--- Adds markup drawn once to the end of the log, with element id `key` ("" for none); gives it back.
local function keep_html(state: View.State, html: SafeHtml, key?: string): SafeHtml
  add(state, { kind = "html", key = key or "", html = html })
  return html
end

--- A group's time so far: what it took where it has ended; nil where its start is not known.
local function group_secs(g: View.Group): integer?
  if g.start <= 0 or g.ended < g.start then return nil end
  return g.ended - g.start
end

--- A running row's name with its clock: "Running actions (12s)"; app.js counts the seconds on from `data-since`.
local function running_name(g: View.Group, now: integer): SafeHtml
  local name = View.actions_name(g.n, false)
  if g.start <= 0 then return Html.escape(name) end
  return Markup.html('{{.name}} (<span class="since" data-since="{{.since}}">{{.took}}</span>)',
    { name = name, since = g.start, took = View.took(math.max(0, now - g.start)) })
end

--- A group's summary line, with a pulse until every one has answered, then ✓ (or ✗). It names no action's code:
--- the row opens to show them.
--- It is the span `g-N-sum`, swapped in place as results come, so the group's open or shut state stays.
local function group_head(id: integer, g: View.Group, oob?: boolean): SafeHtml
  local live = g.done < g.n
  -- An action joins a group whose others have all answered: the row keeps saying what it said ("Ran 2 actions",
  -- ✓) for a moment before it says Running (app.css, .was), so a fast one goes from Ran 2 to Ran 3 with no blip.
  if live and g.n > 1 and g.done == g.n - 1 then
    return Markup.html('<span class="gs running was-{{.was}}" id="g-{{.id}}-sum"{{if .oob}} hx-swap-oob="outerHTML"{{end}}>\z
      <span class="st">{{.st}}</span><span class="name"><span class="was">{{.ran}}</span><span class="now">{{.now}}</span>\z
      </span></span>',
      { was = if g.bad > 0 then "bad" else "ok" end, id = id, oob = oob == true, st = if g.bad > 0 then "✗" else "✓" end,
        ran = View.actions_name(g.n - 1, true, g.bad, group_secs(g)), now = running_name(g, g.ended) })
  end
  return Markup.html('<span class="gs {{.state}}" id="g-{{.id}}-sum"{{if .oob}} hx-swap-oob="outerHTML"{{end}}>\z
    <span class="st">{{.status}}</span><span class="name">{{.name}}</span></span>',
    { state = if live then "running" elseif g.bad > 0 then "bad" else "ok" end, id = id, oob = oob == true,
      status = if live then "…" elseif g.bad > 0 then "✗" else "✓" end,
      name = if live then running_name(g, g.ended) else Html.escape(View.actions_name(g.n, true, g.bad, group_secs(g))) end })
end

--- A closed group row around its boxes; `first` is its first box's element id ("t-<id>"), nil for none.
local function group_html(id: integer, g: View.Group, boxes: SafeHtml, first?: string): SafeHtml
  -- Always shut: snippets run quietly, the row says how many and what is running.
  -- Shut unless the reader opened it by hand (by its first box: a group's id differs from run to run).
  local key = if first ~= nil then "g:" .. first else nil end
  return Markup.html('<details class="runs" id="g-{{.id}}"{{with .key}} data-key="{{.}}"{{end}}{{if .open}} open{{end}}>\z
    <summary>{{.head}}</summary><div class="runbody" id="g-{{.id}}-body">{{.boxes}}</div></details>',
    { id = id, key = key, open = key ~= nil and View.opened[key] == true, head = group_head(id, g), boxes = boxes })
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

--- What went wrong in a turn, as its cell says it: the reason in words, the fix to link, and the raw words.
function LogView.failure(why: string, model?: string): View.Failure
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
local function linked(text: string): SafeHtml
  local out: mut {SafeHtml} = {}
  local at = 1
  while true do
    local s, e = text:find("https?://[%w%-%._~:/%?#@!%$&%*%+,;=%%]+", at)
    if s == nil or e == nil then break end
    local url = text:sub(s, e)
    local trail = url:match("[%.,;:]+$") or ""
    url = url:sub(1, #url - #trail)
    out[#out + 1] = Markup.html('{{.before}}<a href="{{.url}}" target="_blank" rel="noopener">{{.host}}</a>{{.trail}}',
      { before = text:sub(at, s - 1), url = url, host = url:match("^https?://([^/%?#]+)") or url, trail = trail })
    at = e + 1
  end
  out[#out + 1] = Html.escape(text:sub(at))
  return concat(out)
end

--- A failed turn's cell, by its state: "failed" (a ✗, what went wrong, the link that fixes it, Retry), "retrying" (a
--- pulse) or "recovered" (a ✓); shut, with the raw error inside. `oob` swaps it in place of the one drawn before.
local function failure_cell(f: View.Failure, mode: string, oob?: boolean, retry?: boolean): SafeHtml
  local tries = if f.tries > 1 then String.counted(f.tries, "try", "tries") else "" end
  if mode == "recovered" then
    tries = f.head .. (if f.tries > 1 then ", " .. tries else "" end)
  end
  local failed = mode == "failed"
  return Markup.html('<details class="runs err" id="err-{{.id}}"{{if .oob}} hx-swap-oob="outerHTML"{{end}}><summary>\z
    <span class="gs {{.class}}"><span class="st">{{.st}}</span><span class="name">{{.head}}</span>\z
    {{with .tries}}<span class="meta">{{.}}</span>{{end}}\z
    {{if .fix}}<a class="fix" href="{{.url}}" target="_blank" rel="noopener">{{.link}}</a>{{end}}\z
    {{if .retry}}<button type="button" class="retry" hx-post="/ui/resume" hx-swap="none" hx-disabled-elt="this"\z
    {{with .wait}} data-wait="{{.}}"{{end}}>Retry</button>{{end}}\z
    </span></summary><div class="runbody"><div class="detail">{{.detail}}</div></div></details>',
    { id = f.id, oob = oob == true,
      class = if mode == "retrying" then "running" elseif mode == "recovered" then "ok" else "bad" end,
      st = if mode == "retrying" then "…" elseif mode == "recovered" then "✓" else "✗" end,
      head = if mode == "retrying" then "Retrying" elseif mode == "recovered" then "Recovered after retry" else f.head end,
      tries = tries, fix = failed and f.link ~= "", url = f.url, link = f.link, retry = failed and retry ~= false,
      wait = f.wait, detail = linked(f.detail) })
end

--- A failed turn's cell ([`failure_cell`]) as the log keeps it: a new one at its end, or the one drawn before, in
--- place (`oob`).
local function fail_cell(state: View.State, f: View.Failure, mode: string, oob?: boolean, retry?: boolean): SafeHtml
  local key = "err-" .. tostring(f.id)
  local cell = find(state, key)
  if cell == nil and oob ~= true then
    local made: View.Cell = { kind = "fail", key = key }
    add(state, made)
    cell = made
  end
  if cell ~= nil then cell.fail, cell.mode, cell.retry = f, mode, retry end
  return failure_cell(f, mode, oob, retry)
end

--- A retry is on (Serve sent resume): the failed turn's cell says Retrying, and the turn is on.
local function retry_started(state: View.State): SafeHtml
  state.replied = false
  local f = state.err
  if f == nil then return (View.actions(state, true)) end
  state.retrying = true
  state.resume = ""
  return concat({ fail_cell(state, f, "retrying", true), clear_resume(), (View.actions(state, true)) })
end

--- The retried turn came back (its first words or call, or an end that went well): its cell says so, and shuts.
local function recovered(state: View.State): SafeHtml
  local f = state.err
  if f == nil or not state.retrying then return NONE end
  state.err, state.retrying = nil, false
  return fail_cell(state, f, "recovered", true)
end

--- The failed cell loses its Retry: a new prompt, not a retry, came after it.
local function failure_settled(state: View.State): SafeHtml
  local f = state.err
  if f == nil then return NONE end
  state.err, state.retrying = nil, false
  return fail_cell(state, f, "failed", true, false)
end

--- A turn that failed ends its open groups: a call that never answered counts as failed, so no row keeps saying Running.
local function end_groups(state: View.State): SafeHtml
  local out: mut {SafeHtml} = {}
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
  for id in pairs(state.boxes) do
    state.boxes[id] = nil
  end
  while #state.pending > 0 do table.remove(state.pending) end
  return concat(out)
end

--- The assistant's message as parts: its words as markdown, then a box for each tool call. `object.html`, where it is
--- given, is the words as the server rendered them before ([`cosmic.markdown`], kept with the session).
local function assistant_items(object: {string: Json.Value}, message: {string: Json.Value}, results?: {string: {string: Json.Value}},
                               state?: View.State, at?: integer): {Item}
  local items: mut {Item} = {}
  local text = words(message["content"])
  if text ~= "" then
    local kept = Json.string_of(object["html"])
    local md = if kept ~= nil and kept ~= "" then Html.trust(kept) else Markdown.html(text) end
    local said = Markup.html('<div class="msg assistant md">{{.ts}}{{.md}}</div>', { ts = View.ts(at or 0), md = Highlight.markdown(md) })
    items[#items + 1] = { html = said, run = false, id = "", box = "", failed = false,
      done = false, hint = "" }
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
        local rec: View.Box = { block = block, result = result }
        items[#items + 1] = { html = tool_box(block, result), run = is_run, id = id, box = "t-" .. safe_id(id),
          failed = result ~= nil and result["is_error"] == true, done = result ~= nil,
          hint = if is_run and code ~= nil then first_line(code) else "" end, rec = rec }
        if state ~= nil then
          state.tools[id] = block
          state.boxes[id] = rec
          state.pending[#state.pending + 1] = id
        end
      end
    end
  end
  return items
end

--- A live assistant message: a run call joins the group open, or opens one; anything else closes it.
local function assistant(object: {string: Json.Value}, message: {string: Json.Value}, state: View.State): SafeHtml
  local out: mut {SafeHtml} = {}
  for _, item in ipairs(assistant_items(object, message, nil, state, state.now)) do
    local rec = item.rec
    if not item.run then
      state.open = 0
      out[#out + 1] = item.html
      if rec ~= nil then
        add(state, { kind = "tool", key = item.box, boxes = { rec } })
      else
        keep_html(state, item.html)
      end
    elseif state.open == 0 then
      state.seq = state.seq + 1
      state.open = state.seq
      local g: View.Group = { n = 1, done = 0, bad = 0, hint = item.hint, start = state.now, ended = state.now }
      state.groups[state.open] = g
      state.owner[item.id] = state.open
      out[#out + 1] = group_html(state.open, g, item.html, item.box)
      add(state, { kind = "group", key = "g-" .. tostring(state.open), gid = state.open, group = g, boxes = { rec! } })
    else
      local id = state.open
      local g = state.groups[id]!
      g.n = g.n + 1
      g.hint = item.hint
      state.owner[item.id] = id
      local cell = find(state, "g-" .. tostring(id))
      if cell ~= nil and cell.boxes ~= nil and rec ~= nil then
        local boxes = cell.boxes
        boxes[#boxes + 1] = rec
      end
      out[#out + 1] = Markup.html('<div hx-swap-oob="beforeend:#{{.body}}">{{.box}}</div>',
        { body = "g-" .. tostring(id) .. "-body", box = item.html })
      out[#out + 1] = group_head(id, g, true)
    end
  end
  out[#out + 1] = clear_live()
  return concat(out)
end

local function aborted(error_text: string): boolean
  local lower = error_text:lower()
  return lower:find("abort", 1, true) ~= nil or lower:find("interrupt", 1, true) ~= nil or lower:find("cancel", 1, true) ~= nil
end

--- The card of a proposal: see [`LogView.proposal`].
local function proposal(e: Protocol.Event): SafeHtml
  local what, summary = Facts.proposal_what(e)
  return Markup.html('<div id="proposal-{{.id}}" class="msg proposal" data-proposal="{{.id}}" data-what="{{.summary}}"\z
    {{with .reason}} data-why="{{.}}"{{end}}><div class="head"><span class="who">proposal #{{.id}}</span> \z
    <span class="what">{{.what}}</span></div>{{with .task}}<div class="task">{{.}}</div>{{end}}\z
    <ul class="lines">{{range .lines}}<li>{{.}}</li>{{end}}</ul>\z
    {{with .wider}}<div class="wider">wider than now:<ul>{{range .}}<li>{{.}}</li>{{end}}</ul></div>{{end}}\z
    {{with .reason}}<div class="reason">{{.}}</div>{{end}}</div>',
    { id = e.id or 0, summary = summary, reason = e.reason or "", what = what, task = e.task or "", lines = e.lines or {},
      wider = e.wider or {} })
end

--- The line's OK? bar: see [`LogView.ask`].
local function ask(state: View.State): SafeHtml
  local a = state.facts.asks[#state.facts.asks]
  if a == nil then return Markup.html('<div id="ask" hx-swap-oob="true" hidden></div>') end
  local id = tostring(a.id)
  local function vals(cmd: string): Html.SafeJson
    return (assert(Html.json({ cmd = cmd, arg = id })))
  end
  return Markup.html('<div id="ask" hx-swap-oob="true" data-proposal="{{.id}}"><span class="okq">OK?</span>\z
    <span class="asktext"><span class="what">{{.what}}</span>{{with .why}}<span class="why">{{.}}</span>{{end}}</span>\z
    <button type="button" class="run" hx-post="/ui/do" hx-swap="none" hx-vals="{{.approve}}">Run</button>\z
    <button type="button" class="no" hx-post="/ui/do" hx-swap="none" hx-vals="{{.deny}}">No</button></div>',
    { id = id, what = if a.what ~= "" then a.what else "proposal #" .. id end, why = a.why, approve = vals("approve"),
      deny = vals("deny") })
end

--- What replaces a proposal's card: see [`LogView.proposal_done`].
local function proposal_answered(e: Protocol.Event, oob: boolean): SafeHtml
  local status = e.status or ""
  return Markup.html('<div id="proposal-{{.id}}" class="msg proposal done{{if .bad}} bad{{end}}"{{if .oob}} hx-swap-oob="true"{{end}}>\z
    <span class="who">proposal #{{.id}}</span> <span class="state">{{.status}}</span>\z
    {{with .answer}} <span class="gist">{{.}}</span>{{end}}</div>',
    { id = e.id or 0, bad = status ~= "approved", oob = oob, status = status, answer = e.note or "" })
end

local function proposal_done(e: Protocol.Event): SafeHtml
  return proposal_answered(e, true)
end

--- An answered proposal's card as its cell keeps it, in the log.
local function proposal_card_done(e: Protocol.Event): SafeHtml
  return proposal_answered(e, false)
end

--- The card of a proposal (a `propose` event: the root asks to change a child's config, or to start a child with
--- one): what it would change and why it asks. The line's OK? bar ([`LogView.ask`]) answers the newest one not yet
--- answered. It is `#proposal-<id>`, which [`LogView.proposal_done`] swaps for the answer.
function LogView.proposal(e: Protocol.Event): SafeHtml
  return proposal(e)
end

--- The line's OK? bar, out of band: the newest proposal not yet answered (`state.facts.asks`), what it would do and why,
--- with Run and No (`/ui/do` cmd approve or deny); hidden where none waits. The page's keys answer it too (Enter runs
--- it, Esc says no), read from its `data-proposal`.
function LogView.ask(state: View.State): SafeHtml
  return ask(state)
end

--- What replaces a proposal's card once the person answers it (a `proposal` event: its id, status and note).
function LogView.proposal_done(e: Protocol.Event): SafeHtml
  return proposal_done(e)
end

--- The rpc events that add a row to the log, so end a run of function rows.
local ROWS: {string: boolean} = { message = true, request = true, blocked = true, error = true, large = true, propose = true,
  proposal = true, exit = true }

--- One rpc line of a session drawn ([`LogView.render_object`]).
function LogView.render(state: View.State, line: string): {View.Out}
  local object, _ = Json.decode_object(line)
  if object == nil then return {} end
  return LogView.render_object(state, object)
end

--- One rpc event of a session, drawn as what the page swaps in: the log's fragments and the live words.
function LogView.render_object(state: View.State, object: {string: Json.Value}): {View.Out}
  Facts.apply(state.facts, object)
  local kind = Json.string_of(object["type"]) or ""
  -- The session's own events, typed; nil for a turn's.
  local e = Protocol.event_of(object)
  if ROWS[kind] == true then
    state.fn_prev, state.fn_prev_shut, state.fn_group, state.fn_n = 0, NONE, 0, 0
  end
  local function log(html: SafeHtml): {View.Out}
    return { { event = "log", data = Html.raw(html) } }
  end
  local function with_back(back: SafeHtml, outs: {View.Out}): {View.Out}
    if not Html.filled(back) then return outs end
    local all: mut {View.Out} = { { event = "log", data = Html.raw(back) } }
    for _, one in ipairs(outs) do
      all[#all + 1] = one
    end
    return all
  end
  local typing = Markup.html('<span class="typing"></span>')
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
      local html = Highlight.markdown(Markdown.html(state.live:sub(from + 1, cut)))
      return with_back(out_back, { { event = "delta", data = Html.raw(if first then concat({ typing, html }) else html end) } })
    end
    if first then
      return with_back(out_back, { { event = "delta", data = Html.raw(typing) } })
    end
    return with_back(out_back, {})
  end
  if kind == "message" or kind == "end" or kind == "exit" or kind == "error" then
    state.live, state.settled = "", 0
  end
  if e ~= nil and e.type == "session" then
    local offer = NONE
    if state.facts.unfinished then
      state.resume = "unfinished"
      offer = resume_html(state.resume)
    end
    return log(Markup.html('<span id="session" hx-swap-oob="true">{{with .id}}<span class="sid">{{.}}</span>{{end}}</span>\z
      {{.meta}}{{.offer}}', { id = e.id, meta = (View.meta(state)), offer = offer }))
  elseif kind == "message" then
    local message = Json.object_of(object["message"])
    if message == nil then return {} end
    local role = Json.string_of(message["role"])
    if role == "assistant" then
      state.replied = true
      return log(concat({ recovered(state), assistant(object, message, state) }))
    end
    local blocks = Json.array_of(message["content"])
    local results: mut {SafeHtml} = {}
    if blocks ~= nil then
      for _, one in ipairs(blocks) do
        local block = Json.object_of(one)
        if block ~= nil and block["type"] == "tool_result" then
          local id = Json.string_of(block["tool_use_id"]) or ""
          local call = state.tools[id]
          local rec = state.boxes[id]
          if rec ~= nil then rec.result, rec.changes = block, state.changes[id] end
          state.boxes[id] = nil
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
        results[#results + 1] = keep_html(state, View.user(steered, pictures_of(message["content"], state.facts.session), state.shown,
          { steer = true, at = state.now }))
      end
      return log(concat(results))
    end
    state.open = 0
    state.replied = false
    local settled = failure_settled(state)
    local prompt = keep_html(state, View.user(words(message["content"]), pictures_of(message["content"], state.facts.session),
      state.shown, { turn = state.facts.prompts, at = state.now }))
    -- That prompt named the calls before it: the next one names its own.
    for call in pairs(state.shown) do
      state.shown[call] = nil
    end
    state.resume = ""
    return log(concat({ settled, prompt, clear_resume(), (View.actions(state, true)) }))
  elseif kind == "model" or kind == "effort" or kind == "request" then
    return log((View.meta(state)))
  elseif kind == "result" then
    -- A call ended: its changes wait for its result, which draws them in its box.
    local id = table.remove(state.pending, 1)
    local changes = Json.array_of(object["changes"])
    if id ~= nil and changes ~= nil then state.changes[id] = changes end
    return {}
  elseif kind == "blocked" then
    state.open = 0
    return log(keep_html(state, note("blocked: " .. (Json.string_of(object["name"]) or "") .. ": " .. (Json.string_of(object["reason"]) or ""))))
  elseif e ~= nil and e.type == "end" then
    state.open = 0
    local tail = concat({ clear_live(), (View.actions(state, true)) })
    local cell = tail
    if e.ok ~= true then
      -- A turn that did not end well offers to go on: the turn starts again from where it stopped.
      local why = e.error or "the turn failed"
      local ended = end_groups(state)
      local was = state.err
      if aborted(why) then
        if was ~= nil and state.retrying then
          -- A retry stopped: its cell offers Retry again.
          state.retrying = false
          state.resume = ""
          local stopped = keep_html(state, note("stopped"))
          cell = concat({ ended, stopped, fail_cell(state, was, "failed", true), tail, clear_resume() })
        else
          state.resume = "stopped"
          cell = concat({ ended, keep_html(state, note("stopped")), tail, resume_html(state.resume) })
        end
      elseif was ~= nil and state.retrying and not state.replied then
        -- The retry failed before it showed anything: the same cell, one more try, as it went wrong this time.
        local f = LogView.failure(why, state.facts.model)
        f.id, f.tries = was.id, was.tries + 1
        state.err, state.retrying = f, false
        state.resume = ""
        cell = concat({ ended, fail_cell(state, f, "failed", true), tail, clear_resume() })
      else
        -- One cell says what went wrong, links the fix, offers Retry, and keeps the raw words shut inside it.
        local back = if state.retrying then recovered(state) else failure_settled(state) end
        local f = LogView.failure(why, state.facts.model)
        state.err_seq = state.err_seq + 1
        f.id = state.err_seq
        state.err, state.retrying = f, false
        state.resume = ""
        cell = concat({ ended, back, fail_cell(state, f, "failed"), tail, clear_resume() })
      end
    else
      local back = recovered(state)
      state.resume = ""
      cell = concat({ back, if state.replied then NONE else keep_html(state, note("no reply")) end, tail, clear_resume() })
    end
    state.replied = false
    return log(cell)
  elseif e ~= nil and e.type == "error" then
    state.open = 0
    return log(keep_html(state, bad(e.error or "error")))
  elseif e ~= nil and e.type == "large" then
    return log(keep_html(state, note("(an event of " .. String.counted(e.bytes or 0, "byte") .. " was not sent)")))
  elseif e ~= nil and e.type == "propose" then
    state.open = 0
    return log(concat({ keep_html(state, proposal(e), "proposal-" .. tostring(e.id or 0)), ask(state) }))
  elseif e ~= nil and e.type == "proposal" then
    local done = proposal_done(e)
    -- The card, answered: its cell, in place (the card goes out of band to the page).
    local card = find(state, "proposal-" .. tostring(e.id or 0))
    if card ~= nil then card.html = proposal_card_done(e) end
    return log(concat({ done, ask(state) }))
  elseif e ~= nil and e.type == "exit" then
    state.open = 0
    state.exited = true
    return log(concat({ keep_html(state, bad("the session ended: " .. (e.why or ""))), clear_live(), (View.actions(state, false)) }))
  end
  return {}
end

--- A kept session's messages as the cells of its log: see [`LogView.history_cells`].
local function history_items(id: integer, messages: {Json.Value}, kept_html: {Json.Value}, open?: integer, ats?: {integer},
                             read?: integer): {View.Cell}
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
  local rows: mut {View.Cell} = {}
  local function row(html: SafeHtml)
    rows[#rows + 1] = { kind = "html", key = "", html = html }
  end
  -- Consecutive run calls are one group row, made when something else comes (or at the end).
  local boxes: mut {View.Box} = {}
  local group: View.Group = { n = 0, done = 0, bad = 0, hint = "", start = 0, ended = 0 }
  -- The ids stay apart from a live log's groups (and another session's), which are swapped by id.
  local seq = 1000000 + id * 10000
  local function flush(open_id?: integer)
    if #boxes == 0 then return end
    seq = seq + 1
    group.n = #boxes
    if open_id == nil then group.done = #boxes end
    local gid = open_id or seq
    local cell: View.Cell = { kind = "group", key = "g-" .. tostring(gid), gid = gid, group = group, boxes = boxes }
    rows[#rows + 1] = cell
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
        row(Markup.html('<div id="unread" class="unread" data-after="{{.}}">New</div>', at))
        read = nil
      end
      if role == "assistant" then
        for _, item in ipairs(assistant_items({ html = (if kept_html[i] ~= nil then kept_html[i] else "" end) }, message, results, nil, at)) do
          local rec = item.rec
          if item.run and rec ~= nil then
            if #boxes == 0 then group.start, group.ended = at, at end
            boxes[#boxes + 1] = rec
            group.bad = group.bad + (if item.failed then 1 else 0 end)
            group.done = group.done + (if item.done then 1 else 0 end)
            if not item.done then group.hint = item.hint end
          else
            flush()
            if rec ~= nil then
              rows[#rows + 1] = { kind = "tool", key = item.box, boxes = { rec } }
            else
              row(item.html)
            end
          end
        end
      else
        local text = words(message["content"])
        local pics = pictures_of(message["content"], id)
        -- Answers alone (a run's results): the open group's last answer came then.
        if #boxes > 0 and at > 0 and text == "" and not Html.filled(pics) then group.ended = at end
        if text ~= "" or Html.filled(pics) then
          flush()
          row(View.user(text, pics, nil, { session = id, seq = i, at = at }))
        end
      end
    end
  end
  flush(open)
  return rows
end

--- A kept session's messages as the cells of its log ([`View.Cell`]): each its own, as the live log draws them, with
--- each tool's result in its box. `ats` holds each message's time (Unix seconds, 0 where not known). `read` (Unix
--- seconds, where given and above 0) puts the "New" line above the first message kept after it.
function LogView.history_cells(id: integer, messages: {Json.Value}, html: {Json.Value}, ats?: {integer}, read?: integer): {View.Cell}
  return history_items(id, messages, html, nil, ats, read)
end

--- `cells` drawn, one by one.
local function drawn_all(cells: {View.Cell}): {SafeHtml}
  local out: mut {SafeHtml} = {}
  for i, cell in ipairs(cells) do
    out[i] = LogView.draw(cell)
  end
  return out
end

--- A kept session's messages as the live log draws them, with each tool's result in its box.
function LogView.history(id: integer, messages: {Json.Value}, html: {Json.Value}, ats?: {integer}): SafeHtml
  return concat(drawn_all(history_items(id, messages, html, nil, ats)))
end

--- A kept session's bar ([`LogView.kept_bar`]), and its composer buttons apart, which [`LogView.past`] puts after the
--- messages.
local function kept_parts(id: integer, model: string, can_continue?: boolean, effort?: string, ref?: string): SafeHtml, SafeHtml
  -- Its unique id as data, for the page's script; the bar shows its ref ("web/2"), or the id where it has none.
  local name = if model ~= "" then model_name(model) else "" end
  local bar = Markup.html('<div class="note" id="pastbar"{{if .kept}} data-kept="{{.id}}"{{end}} data-model="{{.model}}" \z
    data-name="{{.name}}" data-effort="{{.effort}}" data-id="{{.id}}"><span class="where">Read only · \z
    {{with .ref}}<span class="sid ref" data-id="{{$.id}}">{{.}}</span>{{else}}<span class="sid">{{.id}}</span>{{end}}\z
    {{with .name}} · {{.}}{{end}}</span> <button type="button" class="flat" hx-get="/ui/info/{{.id}}" hx-target="#past" \z
    hx-swap="innerHTML" hx-push-url="/info/{{.id}}">Info</button></div>',
    { kept = can_continue == true, id = id, model = model, name = name, effort = effort or "", ref = ref })
  return bar, (View.chips(model, effort or "", true))
end

--- A kept session's bar, read only (its ref and model, Info), and its composer buttons out of band. The bar carries the
--- session's own model and effort (`effort` "" for the default), which the composer bar shows on this page in place of
--- the live session's; `can_continue` where words in the line continue it (data-kept).
function LogView.kept_bar(id: integer, model: string, can_continue?: boolean, effort?: string, ref?: string): SafeHtml
  local bar, chips = kept_parts(id, model, can_continue, effort, ref)
  return concat({ bar, chips })
end

--- A kept session, read only, whole: its bar ([`LogView.kept_bar`]), then its messages.
function LogView.past(id: integer, model: string, messages: {Json.Value}, html: {Json.Value}, can_continue?: boolean, effort?: string,
                      ats?: {integer}, ref?: string): string
  local bar, chips = kept_parts(id, model, can_continue, effort, ref)
  return Html.raw(concat({ bar, concat(drawn_all(history_items(id, messages, html, nil, ats))), chips }))
end

--- What a page that connects afresh is sent first, before the kept events: an empty log, so a
--- reconnect that gets every kept event again shows each of them once.
function LogView.clear(): SafeHtml
  return concat({ Markup.html('<div id="log" hx-swap-oob="innerHTML"></div>'), clear_live(), clear_resume(),
    (View.actions(View.new(), true)),
    Markup.html('<span id="meta" hx-swap-oob="true"></span><span id="session" hx-swap-oob="true"></span>'),
    (View.chips("", "", false)), (View.meter(View.new())), ask(View.new()) })
end

--- A function's result as the log shows it: see [`LogView.fn`].
local function fn_row(name: string, body: SafeHtml, id?: integer, shut?: boolean): SafeHtml
  -- A row like a group of snippets', open: what was asked for shows, and the row shuts it. Yours: by-user.
  return Markup.html('<details class="msg fn runs by-user"{{with .id}} id="fn-{{.}}"{{end}}{{if .open}} open{{end}}>\z
    <summary><span class="gs user"><span class="st">›</span><span class="name fname">/{{.name}}</span></span></summary>\z
    <div class="fnbody">{{.body}}</div></details>',
    { id = id, open = shut ~= true, name = name, body = body })
end

--- A function's result as the log shows it: "you ran /name", then what it gave (`body`, markup).
function LogView.fn(name: string, body: SafeHtml, id?: integer, shut?: boolean): SafeHtml
  return fn_row(name, body, id, shut)
end

--- The head of a group of function rows: "Ran 2 actions", yours.
local function fn_group_head(id: integer, n: integer, oob: boolean): SafeHtml
  return Markup.html('<span class="gs user" id="fg-{{.id}}-sum"{{if .oob}} hx-swap-oob="outerHTML"{{end}}>\z
    <span class="st">›</span><span class="name">{{.name}}</span></span>', { id = id, oob = oob, name = View.actions_name(n, true) })
end

--- A function's row added to the log's run of function rows: the newest open, the ones before it folded.
function LogView.fn_add(state: View.State, name: string, body: SafeHtml): SafeHtml
  state.fn_seq = state.fn_seq + 1
  local id = state.fn_seq
  local row = fn_row(name, body, id)
  local shut = fn_row(name, body, nil, true)
  local prev, prev_shut = state.fn_prev, state.fn_prev_shut
  state.fn_prev, state.fn_prev_shut = id, shut
  local prev_key = "fn-" .. tostring(prev)
  if prev == 0 then return keep_html(state, row, "fn-" .. tostring(id)) end
  if state.fn_group == 0 then
    -- The second in a row: the first folds into a new shut group, in its place.
    state.fn_group, state.fn_n = id, 1
    local at = place(state, prev_key)
    if at > 0 then
      table.remove(state.cells, at)
      table.insert(state.cells, at, { kind = "fns", key = "fg-" .. tostring(id), gid = id, rows = { prev_shut } })
    end
    keep_html(state, row, "fn-" .. tostring(id))
    return Markup.html('<details class="runs fns by-user" id="fg-{{.g}}" hx-swap-oob="outerHTML:#{{.prev}}">\z
      <summary>{{.head}}</summary><div class="runbody" id="fg-{{.g}}-body">{{.shut}}</div></details>{{.row}}',
      { g = id, prev = "fn-" .. tostring(prev), head = fn_group_head(id, 1, false), shut = prev_shut, row = row })
  end
  -- Later ones: the one before folds into the group, which counts it.
  state.fn_n = state.fn_n + 1
  local at = place(state, prev_key)
  if at > 0 then table.remove(state.cells, at) end
  local group = find(state, "fg-" .. tostring(state.fn_group))
  if group ~= nil and group.rows ~= nil then
    local rows = group.rows
    rows[#rows + 1] = prev_shut
  end
  keep_html(state, row, "fn-" .. tostring(id))
  return Markup.html('<div hx-swap-oob="delete:#{{.prev}}"></div><div hx-swap-oob="beforeend:#{{.body}}">\z
    {{.shut}}</div>{{.head}}{{.row}}',
    { prev = "fn-" .. tostring(prev), body = "fg-" .. tostring(state.fn_group) .. "-body", shut = prev_shut, head = fn_group_head(state.fn_group, state.fn_n, true), row = row })
end

--- One cell of the log drawn ([`View.Cell`]). Where `lazy` is given (more of /ui/fold's query: "&kept=12" for a kept
--- session's, "" for a live one's), its boxes' long folds shut are drawn without their bodies, which the page fetches as
--- the reader opens them ([`LogView.fold_body`]).
function LogView.draw(cell: View.Cell, lazy?: string): SafeHtml
  local kind = cell.kind
  if kind == "group" or kind == "tool" then
    local out: mut {SafeHtml} = {}
    for _, box in ipairs(cell.boxes or {}) do
      out[#out + 1] = tool_box(box.block, box.result, box.changes, false, lazy)
    end
    local g = cell.group
    if kind == "tool" or g == nil then return concat(out) end
    local first = (cell.boxes or {})[1]
    local first_id = if first ~= nil then "t-" .. safe_id(Json.string_of(first.block["id"]) or "") else nil end
    return group_html(cell.gid or 0, g, concat(out), first_id)
  elseif kind == "fail" then
    local f = cell.fail
    if f == nil then return NONE end
    return failure_cell(f, cell.mode or "failed", false, cell.retry)
  elseif kind == "fns" then
    local rows = cell.rows or {}
    return Markup.html('<details class="runs fns by-user" id="fg-{{.g}}"><summary>{{.head}}</summary>\z
      <div class="runbody" id="fg-{{.g}}-body">{{.rows}}</div></details>',
      { g = cell.gid or 0, head = fn_group_head(cell.gid or 0, #rows, false), rows = concat(rows) })
  end
  return cell.html or NONE
end

--- The body of the fold `key` ("t-<id>:code" or "t-<id>:output") of a box in `cells`, drawn whole, which
--- [`LogView.draw`] left out; nil where no box has it.
function LogView.fold_body(cells: {View.Cell}, key: string): SafeHtml?
  local box_id, part = key:match("^(t%-[%w_%-]+):(%a+)$")
  if box_id == nil or part == nil then return nil end
  for k = #cells, 1, -1 do
    for _, box in ipairs(cells[k]!.boxes or {}) do
      if "t-" .. safe_id(Json.string_of(box.block["id"]) or "") == box_id then
        local parts = tool_parts(box.block, box.result, box.changes)
        return if part == "code" then parts.code elseif part == "output" then parts.output else nil end
      end
    end
  end
  return nil
end

--- The parts of the page around the log as they are now, out of band: see [`LogView.around`].
function LogView.around(state: View.State): SafeHtml
  return concat({ (View.meta(state)), (View.actions(state, not state.exited)), resume_html(state.resume), ask(state) })
end

return LogView
