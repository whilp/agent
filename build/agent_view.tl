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

local Html = require("cosmic.html")
local Json = require("cosmic.json")
local Markdown = require("cosmic.markdown")
local plural = require("build.plural")

local record View
  --- What the fragments show across events: totals, the model, whether a turn is on.
  record State
    mut model: string
    mut cost: number
    mut tokens: integer
    mut busy: boolean
    --- The live session's id, 0 until the child names it.
    mut session: integer
    --- Whether the session's last turn did not finish, until a turn starts.
    mut unfinished: boolean
  end

  --- One SSE event for the page.
  record Out
    event: string
    data: string
    --- Whether a page that loads late is sent it again. A delta is not: its message is.
    keep: boolean
  end

  --- One row of the command palette.
  record Item
    group: string
    label: string
    hint?: string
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
  end

  --- A setting as the page shows it: its name, what it is for, whether it has a value.
  record Setting
    name: string
    about: string
    set: boolean
  end

  new: function(): View.State
  palette: function(items: {View.Item}, query: string): string
  past: function(id: integer, model: string, messages: {Json.Value}, html: {Json.Value}): string
  settings: function(items: {View.Setting}, note: string): string
  notice: function(text: string): string
  clear: function(): string
  render: function(state: View.State, line: string): {View.Out}
  escape: function(text: string): string
  cut: function(text: string, limit: integer): string
  --- The most bytes of a tool's output shown.
  LIMIT: integer
  meta: function(state: View.State): string
  actions: function(state: View.State, live: boolean): string
end

View.LIMIT = 8000

function View.new(): View.State
  return { model = "", cost = 0, tokens = 0, busy = false, session = 0, unfinished = false }
end

function View.escape(text: string): string
  return Html.raw(Html.escape(text))
end
local esc = View.escape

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

local function words(content?: Json.Value): string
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

local function safe_id(id: string): string
  return (id:gsub("[^%w_%-]", "_"))
end

local function note(text: string): string
  return '<div class="note">' .. esc(text) .. "</div>"
end

local function bad(text: string): string
  return '<div class="msg bad">' .. esc(text) .. "</div>"
end

function View.meta(state: View.State): string
  local parts: mut {string} = {}
  if state.model ~= "" then parts[#parts + 1] = state.model end
  if state.tokens > 0 then
    parts[#parts + 1] = plural.count(state.tokens, "token")
    parts[#parts + 1] = string.format("$%.4f", state.cost)
  end
  return '<span id="meta" hx-swap-oob="true">' .. esc(table.concat(parts, " · ")) .. "</span>"
end

--- The send and stop buttons and the status line, by whether a turn is on; `live` is false once
--- the session has ended, and then nothing is sent.
function View.actions(state: View.State, live: boolean): string
  local label = if state.busy then "Steer" else "Send" end
  local disabled = if live then "" else " disabled" end
  local stop = if state.busy and live then '<button id="stop" type="button" hx-post="/ui/stop" hx-swap="none">Stop</button>' else "" end
  local status = if state.busy then "working…" else "" end
  return '<div id="actions" class="row" hx-swap-oob="true">' .. stop ..
    '<button id="send" type="submit"' .. disabled .. ">" .. label .. "</button></div>" ..
    '<span id="status" hx-swap-oob="true"' .. (if state.busy then ' class="busy"' else "" end) .. ">" .. status .. "</span>"
end

local function clear_live(): string
  return '<div id="live" hx-swap-oob="innerHTML"></div>'
end

local function clear_resume(): string
  return '<div id="resume" hx-swap-oob="true"></div>'
end

--- The first line of a tool's input, to read in its summary.
local function preview(input?: Json.Value): string
  local object = Json.object_of(input)
  local text = ""
  local code = if object ~= nil then Json.string_of(object["code"]) else nil end
  if code ~= nil then
    text = code
  elseif object ~= nil then
    local keys: mut {string} = {}
    for k in pairs(object) do keys[#keys + 1] = k end
    table.sort(keys)
    local parts: mut {string} = {}
    for _, k in ipairs(keys) do
      local v = object[k]
      local shown = ""
      if v is string then shown = v elseif v ~= nil then shown = Json.encode(v) or "" end
      parts[#parts + 1] = k .. "=" .. shown
    end
    text = table.concat(parts, " ")
  elseif input ~= nil then
    local encoded, _ = Json.encode(input)
    text = encoded or ""
  end
  text = text:match("^%s*([^\n]*)") or ""
  local short = View.cut(text, 80)
  return short .. (if #short < #text then "…" else "" end)
end

local function result_parts(id: string, block: {string: Json.Value}, oob: boolean): string, string
  local failed = block["is_error"] == true
  local out = words(block["content"])
  local shown = View.cut(out, View.LIMIT)
  local left = #out - #shown
  local swap = if oob then ' hx-swap-oob="outerHTML"' else "" end
  local status = '<span class="st ' .. (if failed then "bad" else "ok" end) .. '" id="st-' .. id .. '"' .. swap .. ">" ..
    (if failed then "✗" else "✓" end) .. "</span>"
  local body = ""
  if out ~= "" then
    body = "<pre>" .. esc(shown) .. (if left > 0 then "\n… and " .. plural.count(left, "byte") .. " more" else "" end) .. "</pre>"
  end
  return status, body
end

--- A tool call's box; `result` is its result where it is known (a kept session), else the box waits
--- for an out-of-band one.
local function tool_box(block: {string: Json.Value}, result?: {string: Json.Value}): string
  local id = safe_id(Json.string_of(block["id"]) or "")
  local name = Json.string_of(block["name"]) or "tool"
  local input = Json.object_of(block["input"])
  local body = ""
  local code = if input ~= nil then Json.string_of(input["code"]) else nil end
  local raw = block["input"]
  if code ~= nil then
    body = code
  elseif raw ~= nil then
    body = Json.encode(raw, { layout = "expanded" }) or ""
  end
  local shown = View.cut(body, View.LIMIT)
  local left = #body - #shown
  local status = '<span class="st run" id="st-' .. id .. '">…</span>'
  local out = ""
  if result ~= nil then status, out = result_parts(id, result, false) end
  return '<details class="tool" id="t-' .. id .. '"><summary>' .. status .. " " ..
    esc(name) .. " <small>" .. esc(preview(block["input"])) .. "</small></summary><pre>" .. esc(shown) ..
    (if left > 0 then "\n… and " .. plural.count(left, "byte") .. " more" else "" end) ..
    '</pre><div id="out-' .. id .. '">' .. out .. "</div></details>"
end

local function tool_result(block: {string: Json.Value}): string
  local id = safe_id(Json.string_of(block["tool_use_id"]) or "")
  local status, body = result_parts(id, block, true)
  if body == "" then return status end
  return status .. '<div id="out-' .. id .. '" hx-swap-oob="innerHTML">' .. body .. "</div>"
end

--- The assistant's message: its words as markdown, then a box for each tool call.
local function assistant(object: {string: Json.Value}, message: {string: Json.Value}, results?: {string: {string: Json.Value}}): string
  local parts: mut {string} = {}
  local text = words(message["content"])
  if text ~= "" then
    local html = Json.string_of(object["html"])
    parts[#parts + 1] = '<div class="msg assistant md">' .. (html or Html.raw(Markdown.html(text))) .. "</div>"
  end
  local blocks = Json.array_of(message["content"])
  if blocks ~= nil then
    for _, one in ipairs(blocks) do
      local block = Json.object_of(one)
      if block ~= nil and block["type"] == "tool_use" then
        local id = Json.string_of(block["id"]) or ""
        parts[#parts + 1] = tool_box(block, if results ~= nil then results[id] else nil end)
      end
    end
  end
  if results == nil then parts[#parts + 1] = clear_live() end
  return table.concat(parts)
end

local function aborted(error_text: string): boolean
  local lower = error_text:lower()
  return lower:find("abort", 1, true) ~= nil or lower:find("interrupt", 1, true) ~= nil or lower:find("cancel", 1, true) ~= nil
end

function View.render(state: View.State, line: string): {View.Out}
  local object, _ = Json.decode_object(line)
  if object == nil then return {} end
  local kind = Json.string_of(object["type"]) or ""
  local function log(html: string): {View.Out}
    return { { event = "log", data = html, keep = true } }
  end
  if kind == "delta" then
    local text = Json.string_of(object["text"])
    if text == nil then return {} end
    return { { event = "delta", data = esc(text), keep = false } }
  elseif kind == "session" then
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
    return log('<span id="session" hx-swap-oob="true">' .. (if id ~= nil then "session " .. tostring(id) else "" end) .. "</span>" ..
        View.meta(state) .. offer)
  elseif kind == "message" then
    local message = Json.object_of(object["message"])
    if message == nil then return {} end
    local role = Json.string_of(message["role"])
    if role == "assistant" then return log(assistant(object, message)) end
    local blocks = Json.array_of(message["content"])
    local results: mut {string} = {}
    if blocks ~= nil then
      for _, one in ipairs(blocks) do
        local block = Json.object_of(one)
        if block ~= nil and block["type"] == "tool_result" then
          results[#results + 1] = tool_result(block)
        end
      end
    end
    if #results > 0 then return log(table.concat(results)) end
    state.busy = true
    state.unfinished = false
    return log('<div class="msg user">' .. esc(words(message["content"])) .. "</div>" .. clear_resume() .. View.actions(state, true))
  elseif kind == "model" then
    local model = Json.string_of(object["model"]) or ""
    state.model = model
    return log(note("the next turn uses " .. model) .. View.meta(state))
  elseif kind == "request" then
    local request = Json.object_of(object["request"]) or {}
    state.cost = state.cost + (Json.number_of(request["cost"]) or 0)
    state.tokens = state.tokens + (Json.integer_of(request["input_tokens"]) or 0) + (Json.integer_of(request["output_tokens"]) or 0)
    local model = Json.string_of(request["model"])
    if model ~= nil then state.model = model end
    return log(View.meta(state))
  elseif kind == "blocked" then
    return log(note("blocked: " .. (Json.string_of(object["name"]) or "") .. ": " .. (Json.string_of(object["reason"]) or "")))
  elseif kind == "end" then
    state.busy = false
    state.unfinished = false
    local html = clear_live() .. clear_resume() .. View.actions(state, true)
    if object["ok"] ~= true then
      local why = Json.string_of(object["error"]) or "the turn failed"
      html = (if aborted(why) then note("stopped") else bad(why) end) .. html
    end
    return log(html)
  elseif kind == "error" then
    return log(bad(Json.string_of(object["error"]) or "error"))
  elseif kind == "large" then
    return log(note("(an event of " .. plural.count(Json.integer_of(object["bytes"]) or 0, "byte") .. " was not sent)"))
  elseif kind == "exit" then
    state.busy = false
    return log(bad("the session ended: " .. (Json.string_of(object["why"]) or "")) .. clear_live() .. View.actions(state, false))
  end
  return {}
end

--- Whether every word of `query` is in `text`, as the palette searches.
local function matches(text: string, query: string): boolean
  local hay = text:lower()
  for word in query:lower():gmatch("%S+") do
    if hay:find(word, 1, true) == nil then return false end
  end
  return true
end

local PALETTE_MAX <const> = 40

function View.palette(items: {View.Item}, query: string): string
  local out: mut {string} = {}
  local group = ""
  local shown = 0
  for _, item in ipairs(items) do
    if shown >= PALETTE_MAX then break end
    if matches(item.group .. " " .. item.label .. " " .. (item.words or ""), query) then
      shown = shown + 1
      if item.group ~= group then
        group = item.group
        out[#out + 1] = '<div class="group" role="presentation">' .. esc(group) .. "</div>"
      end
      local attrs: mut {string} = { 'type="button" class="item" role="option"' }
      if item.disabled == true then attrs[#attrs + 1] = "disabled" end
      if item.method == "get" then
        attrs[#attrs + 1] = 'hx-get="' .. Html.raw_attr(Html.escape_attr(item.url or "")) .. '" hx-target="' ..
          Html.raw_attr(Html.escape_attr(item.target or "")) .. '" hx-swap="innerHTML"'
        if item.push ~= nil then
          attrs[#attrs + 1] = 'hx-push-url="' .. Html.raw_attr(Html.escape_attr(item.push)) .. '"'
        end
      else
        local vals = Json.encode({ cmd = item.cmd or "", arg = item.arg or "" }) or "{}"
        attrs[#attrs + 1] = 'hx-post="/ui/do" hx-swap="none" hx-vals="' .. Html.raw_attr(Html.escape_attr(vals)) .. '"'
      end
      out[#out + 1] = "<button " .. table.concat(attrs, " ") .. ">" .. esc(item.label) ..
        (if item.hint ~= nil and item.hint ~= "" then " <small>" .. esc(item.hint) .. "</small>" else "" end) .. "</button>"
    end
  end
  if shown == 0 then out[#out + 1] = '<div class="empty">nothing matches</div>' end
  return table.concat(out)
end

--- A kept session, read only: its messages as the live log draws them, with each tool's result in its box.
function View.past(id: integer, model: string, messages: {Json.Value}, html: {Json.Value}): string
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
  parts[#parts + 1] = '<div class="note" id="pastbar">session ' .. tostring(id) .. (if model ~= "" then " (" .. esc(model) .. ")" else "" end) ..
    ', read only <button type="button" hx-get="/ui/past/0" hx-target="#past" hx-swap="innerHTML" hx-push-url="/">Back to the live session</button></div>'
  for i, one in ipairs(messages) do
    local message = Json.object_of(one)
    if message ~= nil then
      local role = Json.string_of(message["role"])
      if role == "assistant" then
        parts[#parts + 1] = assistant({ html = (if html[i] ~= nil then html[i] else "" end) }, message, results)
      else
        local text = words(message["content"])
        if text ~= "" then parts[#parts + 1] = '<div class="msg user">' .. esc(text) .. "</div>" end
      end
    end
  end
  return table.concat(parts)
end

--- What a page that connects afresh is sent first, before the kept events: an empty log, so a
--- reconnect that gets every kept event again shows each of them once.
function View.clear(): string
  return '<div id="log" hx-swap-oob="innerHTML"></div>' .. clear_live() .. clear_resume() .. View.actions(View.new(), true) ..
    '<span id="meta" hx-swap-oob="true"></span><span id="session" hx-swap-oob="true"></span>'
end

function View.notice(text: string): string
  return '<div class="note bad" role="alert">' .. esc(text) .. "</div>"
end

function View.settings(items: {View.Setting}, text: string): string
  local out: mut {string} = {}
  out[#out + 1] = '<p class="note">' .. esc(if text ~= "" then text else "A new value is used by the next session." end) .. "</p>"
  for _, one in ipairs(items) do
    out[#out + 1] = '<form hx-post="/ui/settings" hx-target="#settings-body" hx-swap="innerHTML"><label>' .. esc(one.name) ..
      (if one.set then " (set)" else " (not set)" end) .. "</label><small>" .. esc(one.about) .. "</small>" ..
      '<input type="hidden" name="name" value="' .. Html.raw_attr(Html.escape_attr(one.name)) .. '">' ..
      '<input type="password" name="value" autocomplete="off" placeholder="' .. (if one.set then "a new value" else "the value" end) .. '">' ..
      '<button type="submit">Save</button>' ..
      (if one.set then '<button type="submit" name="forget" value="1" formnovalidate>Forget</button>' else "" end) ..
      "</form>"
  end
  return table.concat(out)
end

return View
