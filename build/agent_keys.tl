--- The page's key bindings: one table of actions, each with the keys it takes by default, which the reader may
--- change with /keys (kept as the AGENT_KEYS setting, as "up:C-k~ArrowUp|copy:y"). The page reads the table, with
--- the reader's keys in place of the defaults, from /keys.js, loaded before app.js; a /keys change sends it again.
---
--- A key is written as the page's KeyboardEvent.key with its modifiers first: "C-" Ctrl, "M-" ⌘ (Meta), "A-"
--- Alt (⌥), "S-" Shift. A single letter or sign carries its own Shift ("G" is Shift+g), so "S-" goes only on
--- keys with names ("S-Space", "S-Enter"). The space bar is "Space".

local Json = require("cosmic.json")

local record Keys
  record Action
    name: string
    --- Where the keys work: "log" (a cell is current), "line" (the composer), "page" (anywhere).
    where: string
    about: string
    keys: {string}
  end
  ACTIONS: {Keys.Action}
  --- The reader's keys from the setting's value: action name to keys. Names not known and keys not valid are left out.
  parse: function(cookie?: string): {string: {string}}
  --- The setting's value for `over`.
  format: function(over: {string: {string}}): string
  --- Each action's keys: the reader's where given, else the defaults.
  merged: function(cookie?: string): {string: {string}}
  --- Whether `spec` is a key as written above.
  valid: function(spec: string): boolean
  --- The action named `name`, or nil.
  find: function(name: string): Keys.Action?
  --- The script /keys.js serves: the merged table as `window.agentKeys`.
  script: function(cookie?: string): string
end

Keys.ACTIONS = {
  { name = "log", where = "line", about = "from the line (caret at its start) to the last cell", keys = { "ArrowUp", "C-p" } },
  { name = "browse", where = "line", about = "from an empty line to the prompt at the top of the view", keys = { "Escape" } },
  { name = "go", where = "page", about = "put /go in the line, to go to another session", keys = { "M-k", "C-k" } },
  { name = "session-before", where = "page", about = "the project's session before this one, in Ctrl+1..9's order", keys = { "C-[" } },
  { name = "session-after", where = "page", about = "the project's session after this one, in Ctrl+1..9's order", keys = { "C-]" } },
  { name = "back", where = "page", about = "back to the page shown before, as the browser's Back", keys = { "C-o" } },
  { name = "forward", where = "page", about = "forward again, as the browser's Forward", keys = { "C-i" } },
  { name = "up", where = "log", about = "the cell above", keys = { "ArrowUp", "C-p" } },
  { name = "left", where = "log", about = "the project's session before this one, in Ctrl+1..9's order", keys = { "ArrowLeft" } },
  { name = "right", where = "log", about = "the project's session after this one, in Ctrl+1..9's order", keys = { "ArrowRight" } },
  { name = "down", where = "log", about = "the cell below; below the last, the line", keys = { "ArrowDown", "C-n" } },
  { name = "first", where = "log", about = "the first cell", keys = { "g", "Home" } },
  { name = "last", where = "log", about = "the last cell", keys = { "G", "End" } },
  { name = "next-prompt", where = "log", about = "the next prompt", keys = { "j" } },
  { name = "last-prompt", where = "log", about = "the prompt before", keys = { "k" } },
  { name = "toggle", where = "log", about = "open or shut the cell", keys = { "Space", "Enter" } },
  { name = "level", where = "log", about = "the cell's next level open (group, then its actions' boxes), then shut", keys = { "S-Space" } },
  { name = "log-level", where = "log", about = "the whole log's next level open", keys = { "z" } },
  { name = "log-level-back", where = "log", about = "the whole log's level before", keys = { "Z" } },
  { name = "turn-boxes", where = "log", about = "open or shut every tool box of the cell's turn", keys = { "o" } },
  { name = "find", where = "log", about = "find cells by words or a pattern", keys = { "/" } },
  { name = "find-up", where = "log", about = "the match above", keys = { "n" } },
  { name = "find-down", where = "log", about = "the match below", keys = { "N" } },
  { name = "copy", where = "log", about = "copy the cell as Markdown", keys = { "c" } },
  { name = "copy-rich", where = "log", about = "copy the cell as rich text", keys = { "C" } },
  { name = "line", where = "log", about = "back to the line", keys = { "Escape", "e" } },
  { name = "times", where = "log", about = "show or hide every message's time, for this page (times.js)", keys = { "t" } },
}

function Keys.find(name: string): Keys.Action?
  for _, a in ipairs(Keys.ACTIONS) do
    if a.name == name then return a end
  end
  return nil
end

function Keys.valid(spec: string): boolean
  if #spec > 24 then return false end
  local key = spec
  while key:match("^[CMAS]%-.") ~= nil do key = key:sub(3) end
  -- One sign (not one the cookie's own form uses), or a name of letters and digits.
  if #key == 1 then
    local b = key:byte() or 0
    return key:find("[%s|:;,~\"\\]") == nil and b > 32 and b < 127
  end
  return key:match("^%u%w*$") ~= nil
end

function Keys.parse(cookie?: string): {string: {string}}
  local out: mut {string: {string}} = {}
  if cookie == nil then return out end
  for part in cookie:gmatch("[^|]+") do
    local name, list = part:match("^([%w%-]+):(.*)$")
    if name ~= nil and list ~= nil and Keys.find(name) ~= nil then
      local keys: mut {string} = {}
      for spec in list:gmatch("[^~]+") do
        if Keys.valid(spec) then keys[#keys + 1] = spec end
      end
      out[name] = keys
    end
  end
  return out
end

function Keys.format(over: {string: {string}}): string
  local parts: mut {string} = {}
  for _, a in ipairs(Keys.ACTIONS) do
    local keys = over[a.name]
    if keys ~= nil then parts[#parts + 1] = a.name .. ":" .. table.concat(keys, "~") end
  end
  return table.concat(parts, "|")
end

function Keys.merged(cookie?: string): {string: {string}}
  local over = Keys.parse(cookie)
  local out: mut {string: {string}} = {}
  for _, a in ipairs(Keys.ACTIONS) do
    out[a.name] = over[a.name] or a.keys
  end
  return out
end

function Keys.script(cookie?: string): string
  local merged = Keys.merged(cookie)
  local table_: mut {string: Json.Value} = {}
  for name, keys in pairs(merged) do
    local list: mut {Json.Value} = {}
    for i, k in ipairs(keys) do
      list[i] = k
    end
    table_[name] = list
  end
  local text, _ = Json.encode(table_)
  return "window.agentKeys = " .. (text or "{}") .. ";\n"
end

return Keys
