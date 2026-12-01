--- The log of the page of `cosmic agent serve`, as HTML: each rpc event drawn as the fragments htmx swaps in
--- ([`LogView.render_object`]), a kept session's messages drawn the same way ([`LogView.history`]), and the rows of
--- the page's functions. The types and the parts they share are the view module's.
--- @public

local Html = require("cosmic.html")
local Json = require("cosmic.json")
local Markdown = require("cosmic.markdown")
local Protocol = require("cosmic.agent.protocol")
local Highlight = require("cmd.cosmic.agent.web.highlight")
local Show = require("cosmic.agent.show")
local String = require("cosmic.string")
local Facts = require("cmd.cosmic.agent.web.facts")
local human = require("cmd.cosmic.agent.web.human")
local View = require("cmd.cosmic.agent.web.view")

local esc = View.escape
local words = View.words
local model_name = View.model_name
local note = View.note
local bad = View.bad
local pictures_of = View.pictures_of
local safe_id = View.safe_id

local record LogView
  --- What a page that connects afresh is sent first: an empty log and status.
  clear: function(): string
  --- A failed turn's error as its cell says it: a short state by what went wrong (no credit, a refused key, a rate
  --- limit, an overloaded or failing server, no network), a link that fixes it where there is one, the raw words.
  failure: function(why: string, model?: string): View.Failure
  --- A function's result as the log shows it ([`LogView.fn`]), and `/sessions`'s list.
  fn: function(name: string, body: string, id?: integer, shut?: boolean): string
  --- A function's result added to the log: the newest of a run of them shows open, the ones before fold into one
  --- shut "Ran N actions" row (hx-swap-oob parts move them).
  fn_add: function(state: View.State, name: string, body: string): string
  --- A kept session's messages as the live log draws them, with no bar.
  history: function(id: integer, messages: {Json.Value}, html: {Json.Value}, ats?: {integer}): string
  --- The same, its top-level parts one by one.
  history_parts: function(id: integer, messages: {Json.Value}, html: {Json.Value}, open?: integer, ats?: {integer}, read?: integer): {string}
  --- A kept session, read only; `html` holds each assistant message's rendered words, by its index; its bar shows `ref` ("web/2").
  past: function(id: integer, model: string, messages: {Json.Value}, html: {Json.Value}, can_continue?: boolean, effort?: string,
    ats?: {integer}, ref?: string): string
  proposal: function(e: Protocol.Event): string
  proposal_done: function(e: Protocol.Event): string
  --- The fragments for one line of the rpc child's events; `state` carries what spans events.
  render: function(state: View.State, line: string): {View.Out}
  --- As `render`, for a line already decoded.
  render_object: function(state: View.State, object: {string: Json.Value}): {View.Out}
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

--- A group's time so far: what it took where it has ended; nil where its start is not known.
local function group_secs(g: View.Group): integer?
  if g.start <= 0 or g.ended < g.start then return nil end
  return g.ended - g.start
end

--- A running row's name with its clock: "Running actions (12s)"; app.js counts the seconds on from `data-since`.
local function running_name(g: View.Group, now: integer): string
  local name = esc(View.actions_name(g.n, false))
  if g.start <= 0 then return name end
  return name .. ' (<span class="since" data-since="' .. tostring(g.start) .. '">' .. esc(View.took(math.max(0, now - g.start))) .. "</span>)"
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

--- The words of `list`, each in an `<li>`.
local function list_items(list?: {string}): string
  local out: mut {string} = {}
  for _, text in ipairs(list or {}) do
    out[#out + 1] = "<li>" .. esc(text) .. "</li>"
  end
  return table.concat(out)
end

--- The card of a proposal (a `propose` event: the root asks to change a child's config, or to start a child with
--- one): what it would change and why it asks. The line's OK? bar ([`LogView.ask`]) answers the newest one not yet
--- answered. It is `#proposal-<id>`, which [`LogView.proposal_done`] swaps for the answer.
function LogView.proposal(e: Protocol.Event): string
  local id = e.id or 0
  local task = e.task or ""
  local reason = e.reason or ""
  local what, summary = Facts.proposal_what(e)
  local wider = list_items(e.wider)
  return '<div id="proposal-' .. tostring(id) .. '" class="msg proposal" data-proposal="' .. tostring(id) .. '" data-what="' ..
    Html.raw_attr(Html.escape_attr(summary)) .. '"' ..
    (if reason ~= "" then ' data-why="' .. Html.raw_attr(Html.escape_attr(reason)) .. '"' else "" end) .. '><div class="head"><span class="who">proposal #' ..
    tostring(id) .. '</span> <span class="what">' .. esc(what) .. "</span></div>" ..
    (if task ~= "" then '<div class="task">' .. esc(task) .. "</div>" else "" end) ..
    '<ul class="lines">' .. list_items(e.lines) .. "</ul>" ..
    (if wider ~= "" then '<div class="wider">wider than now:<ul>' .. wider .. "</ul></div>" else "" end) ..
    (if reason ~= "" then '<div class="reason">' .. esc(reason) .. "</div>" else "" end) .. "</div>"
end

--- The line's OK? bar, out of band: the newest proposal not yet answered (`state.facts.asks`), what it would do and why,
--- with Run and No (`/ui/do` cmd approve or deny); hidden where none waits. The page's keys answer it too (Enter runs
--- it, Esc says no), read from its `data-proposal`.
function LogView.ask(state: View.State): string
  local a = state.facts.asks[#state.facts.asks]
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
function LogView.proposal_done(e: Protocol.Event): string
  local id = e.id or 0
  local status = e.status or ""
  local answer = e.note or ""
  return '<div id="proposal-' .. tostring(id) .. '" class="msg proposal done' .. (if status == "approved" then "" else " bad" end) ..
    '" hx-swap-oob="true"><span class="who">proposal #' .. tostring(id) .. '</span> <span class="state">' .. esc(status) ..
    "</span>" .. (if answer ~= "" then ' <span class="gist">' .. esc(answer) .. "</span>" else "" end) .. "</div>"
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
  if e ~= nil and e.type == "session" then
    local id = e.id
    local offer = ""
    if state.facts.unfinished then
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
        local bubble = View.user(steered, pictures_of(message["content"], state.facts.session), state.shown)
        bubble = bubble:gsub('<div class="msg user"', '<div class="msg user steer"', 1)
        results[#results + 1] = View.stamp(bubble, state.now)
      end
      return log(table.concat(results))
    end
    state.open = 0
    state.replied = false
    local said = View.stamp(View.turn(View.user(words(message["content"]), pictures_of(message["content"], state.facts.session), state.shown),
      'data-turn="' .. tostring(state.facts.prompts) .. '"'), state.now)
    -- That prompt named the calls before it: the next one names its own.
    for call in pairs(state.shown) do
      state.shown[call] = nil
    end
    return log(failure_settled(state) .. said .. clear_resume() .. View.actions(state, true))
  elseif kind == "model" or kind == "effort" or kind == "request" then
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
  elseif e ~= nil and e.type == "end" then
    state.open = 0
    local html = clear_live() .. View.actions(state, true)
    if e.ok ~= true then
      -- A turn that did not end well offers to go on: the turn starts again from where it stopped.
      local why = e.error or "the turn failed"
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
        local f = LogView.failure(why, state.facts.model)
        f.id, f.tries = was.id, was.tries + 1
        state.err, state.retrying = f, false
        html = ended .. failure_cell(f, "failed", true) .. html .. clear_resume()
      else
        -- One cell says what went wrong, links the fix, offers Retry, and keeps the raw words shut inside it.
        local back = if state.retrying then recovered(state) else failure_settled(state) end
        local f = LogView.failure(why, state.facts.model)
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
  elseif e ~= nil and e.type == "error" then
    state.open = 0
    return log(bad(e.error or "error"))
  elseif e ~= nil and e.type == "large" then
    return log(note("(an event of " .. String.counted(e.bytes or 0, "byte") .. " was not sent)"))
  elseif e ~= nil and e.type == "propose" then
    state.open = 0
    return log(LogView.proposal(e) .. LogView.ask(state))
  elseif e ~= nil and e.type == "proposal" then
    return log(LogView.proposal_done(e) .. LogView.ask(state))
  elseif e ~= nil and e.type == "exit" then
    state.open = 0
    return log(bad("the session ended: " .. (e.why or "")) .. clear_live() .. View.actions(state, false))
  end
  return {}
end

--- A kept session's messages as the live log draws them, with each tool's result in its box.
function LogView.history(id: integer, messages: {Json.Value}, html: {Json.Value}, ats?: {integer}): string
  return table.concat(LogView.history_parts(id, messages, html, nil, ats))
end

--- As [`LogView.history`], its top-level parts one by one, so a long session can be sent in pieces. Where `open` is
--- given, a group of runs at the very end is drawn with that id, as the live log's open group, so the events that
--- come after (more runs, their results) find it. `ats` holds each message's time (Unix seconds, 0 where not known).
--- `read` (Unix seconds, where given and above 0) puts the "New" line above the first message kept after it.
function LogView.history_parts(id: integer, messages: {Json.Value}, html: {Json.Value}, open?: integer, ats?: {integer}, read?: integer): {string}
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

--- A kept session's bar, read only (its ref and model, Info), and its composer buttons out of band. The bar carries the
--- session's own model and effort (`effort` "" for the default), which the composer bar shows on this page in place of
--- the live session's; `can_continue` where words in the line continue it (data-kept).
function LogView.kept_bar(id: integer, model: string, can_continue?: boolean, effort?: string, ref?: string): string
  local kept = if can_continue == true then ' data-kept="' .. tostring(id) .. '"' else "" end
  local own = ' data-model="' .. esc(model) .. '" data-name="' .. esc(if model ~= "" then model_name(model) else "" end) ..
    '" data-effort="' .. esc(effort or "") .. '"'
  -- Its unique id as data, for the page's script; the bar shows its ref ("web/2"), or the id where it has none.
  local sid = if ref ~= nil then '<span class="sid ref" data-id="' .. tostring(id) .. '">' .. esc(ref) .. "</span>"
    else '<span class="sid">' .. tostring(id) .. "</span>" end
  return '<div class="note" id="pastbar"' .. kept .. own .. ' data-id="' .. tostring(id) .. '"><span class="where">Read only · ' .. sid ..
    (if model ~= "" then " · " .. esc(model_name(model)) else "" end) .. "</span>" ..
    ' <button type="button" class="flat" hx-get="/ui/info/' .. tostring(id) ..
    '" hx-target="#past" hx-swap="innerHTML" hx-push-url="/info/' .. tostring(id) .. '">Info</button></div>' ..
    View.chips(model, effort or "", true)
end

--- A kept session, read only, whole: its bar ([`LogView.kept_bar`]), then its messages.
function LogView.past(id: integer, model: string, messages: {Json.Value}, html: {Json.Value}, can_continue?: boolean, effort?: string,
                      ats?: {integer}, ref?: string): string
  local bar = LogView.kept_bar(id, model, can_continue, effort, ref)
  local cut = bar:find('<span id="kept-chips"', 1, true) or (#bar + 1)
  return bar:sub(1, cut - 1) .. LogView.history(id, messages, html, ats) .. bar:sub(cut)
end

--- What a page that connects afresh is sent first, before the kept events: an empty log, so a
--- reconnect that gets every kept event again shows each of them once.
function LogView.clear(): string
  return '<div id="log" hx-swap-oob="innerHTML"></div>' .. clear_live() .. clear_resume() .. View.actions(View.new(), true) ..
    '<span id="meta" hx-swap-oob="true"></span><span id="session" hx-swap-oob="true"></span>' ..
    View.chips("", "", false) .. View.meter(View.new()) .. LogView.ask(View.new())
end

--- A function's result as the log shows it: "you ran /name", then what it gave.
function LogView.fn(name: string, body: string, id?: integer, shut?: boolean): string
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

--- A function's row added to the log's run of function rows: the newest open, the ones before it folded.
function LogView.fn_add(state: View.State, name: string, body: string): string
  state.fn_seq = state.fn_seq + 1
  local id = state.fn_seq
  local row = LogView.fn(name, body, id)
  local shut = LogView.fn(name, body, nil, true)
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

return LogView
