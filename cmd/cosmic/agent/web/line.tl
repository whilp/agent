--- The line: the composer's "/" calls. A line that starts with "/" names a function, then its arguments; the
--- rows over the composer are the functions whose names fit, or once a space follows a name, that function's
--- argument values. They are the palette's own rows ([`cmd.cosmic.agent.web.palette`]), sorted under the function they
--- belong to, so the palette and the line offer the same things.
---
--- [`Line.items`] is pure: the rows for a line, and the words to search them with.

local Keys = require("cmd.cosmic.agent.web.keys")
local Palette = require("cmd.cosmic.agent.web.palette")
local type View = require("cmd.cosmic.agent.web.view")

local record Line
  --- A function the line offers.
  record Fn
    name: string
    --- What it takes and does, shown beside its name.
    about: string
    --- Whether the empty "/" lists it (the ones used most).
    common: boolean
    --- Whether it takes arguments: its row puts "/name " in the line. Else its row runs it.
    takes: boolean
  end

  --- The rows for the line `text` (what follows the "/"), and the words that rank them.
  record Rows
    items: {View.Item}
    query: string
  end

  --- A service /connect connects.
  record Service
    name: string
    --- Its name as people say it ("GitHub").
    label: string
    about: string
    --- What its secret is called: "token" or "key".
    secret: string
    --- The setting its secret is saved as.
    setting: string
  end
  SERVICES: {Line.Service}
  --- What a /connect row carries in place of the secret typed after the service: the page puts the secret there
  --- from the line as it posts. So a secret is never in a URL (the page asks for rows by GET) or in a row.
  SECRET: string

  items: function(input: Palette.Input, text: string): Line.Rows
  --- The functions there are now, the most used first.
  fns: function(input: Palette.Input): {Line.Fn}
end

--- The palette rows of `input` (searched as `q`) for which `keep` is true.
local function rows_of(input: Palette.Input, q: string, keep: function(item: View.Item): boolean): {View.Item}
  local copy: Palette.Input = {
    q = q, theme = input.theme, reveal = input.reveal, times = input.times, keys = input.keys, clock = input.clock, facts = input.facts, can_sleep = input.can_sleep, can_restart = input.can_restart, live = input.live,
    working = input.working, asleep = input.asleep, sessions = input.sessions, shown = input.shown, root = input.root,
    models = input.models, keyed = input.keyed, can_wake = input.can_wake, can_archive = input.can_archive,
    can_rename = input.can_rename, can_spawn = input.can_spawn, events = input.events,
    projects = input.projects, can_project = input.can_project,
  }
  local out: mut {View.Item} = {}
  for _, item in ipairs(Palette.items(copy)) do
    if keep(item) then out[#out + 1] = item end
  end
  return out
end

local function cmd_is(...: string): function(item: View.Item): boolean
  local want: mut {string: boolean} = {}
  for _, c in ipairs({ ... }) do
    want[c] = true
  end
  return function(item: View.Item): boolean
    return item.method == "post" and want[item.cmd or ""] == true
  end
end

--- A row that runs a palette command at once.
local function run_row(fn: Line.Fn, cmd: string, given?: string): View.Item
  return { group = "Functions", fn = true, label = "/" .. fn.name, hint = fn.about, words = fn.name, method = "post", cmd = cmd, arg = given or "" }
end

--- The services /connect knows: each one's name, what it gives, and what its secret is called.
Line.SECRET = "<secret>"

Line.SERVICES = {
  { name = "github", label = "GitHub", about = "push and open pull requests as you", secret = "token", setting = "GITHUB_TOKEN" },
  { name = "openrouter", label = "OpenRouter", about = "OpenRouter's models", secret = "key", setting = "OPENROUTER_API_KEY" },
  { name = "anthropic", label = "Anthropic", about = "Claude models", secret = "key", setting = "ANTHROPIC_API_KEY" },
  { name = "anthropic-admin", label = "Anthropic admin", about = "read the organization's cost (an Admin API key)", secret = "key",
    setting = "ANTHROPIC_ADMIN_KEY" },
}

function Line.fns(input: Palette.Input): {Line.Fn}
  local facts = input.facts
  local out: mut {Line.Fn} = {}
  local function add(name: string, about: string, common: boolean, takes: boolean)
    out[#out + 1] = { name = name, about = about, common = common, takes = takes }
  end
  if facts.busy then add("stop", "stop the turn", true, false) end
  if facts.unfinished then add("resume", "finish the interrupted turn", true, false) end
  add("go", "session · go to another session", true, true)
  add("model", "name · the model for the next turn", true, true)
  add("effort", "level · how hard the next turn thinks", true, true)
  if input.can_spawn and input.root > 0 then
    add("new", "task · start a session", true, true)
  end
  add("sessions", "list this project's sessions", true, false)
  if #(input.projects or {}) > 0 then
    add("project", "name · go to a project, or make one", true, true)
    add("projects", "list the projects", false, false)
  end
  add("connect", "service [token] · GitHub, OpenRouter, Anthropic", true, true)
  add("context", "tokens · the session length to aim for", false, true)
  add("branch-prefix", "prefix/ · branches the agent pushes", false, true)
  add("theme", "name · the page's colors", false, true)
  add("reveal", "on | off · show a reply word by word", false, true)
  add("times", "on | off · show every message's time, not only on hover", false, true)
  add("keys", "action keys · change a key binding (or reset)", false, true)
  -- Not "clock": "/cl" Tab is "/clear".
  add("hours", "12 | 24 | auto · the clock times are written in", false, true)
  if input.can_spawn and input.root > 0 then
    add("tutorial", "learn this page, one step at a time", true, false)
  end
  if input.working > 0 then
    add("stop-children", "stop every other session's turn", false, false)
  end
  if input.can_sleep then add("sleep", "put this session to sleep", false, false) end
  if input.can_restart == true then
    add("restart", "restart the server once the turns end", false, false)
  end
  -- A live session's context empties in place: its number, name and config stay.
  local shown_live = input.shown == input.root and input.root > 0
  for _, one in ipairs(input.live) do
    if one.id == input.shown then shown_live = true end
  end
  if shown_live and not facts.busy then
    add("clear", "empty this session's context", false, false)
  end
  if input.can_rename and input.shown > 0 then
    add("rename", "name · rename this session", false, true)
  end
  if input.shown ~= input.root and input.shown > 0 then
    -- A kept session's page: /continue is the way to talk to it, so it is common there.
    local is_live = false
    for _, one in ipairs(input.live) do
      if one.id == input.shown then is_live = true end
    end
    if input.can_wake then add("continue", "make this session live again", not is_live, false) end
    if input.can_archive then
      add("archive", "hide this session from search (or bring it back)", false, false)
    end
  end
  if input.events == true then add("events", "timings, use, errors", false, false) end
  return out
end

--- The row of a function, as the palette would run it.
local function named_row(input: Palette.Input, fn: Line.Fn): View.Item
  if fn.takes then
    return { group = "Functions", fn = true, label = "/" .. fn.name, hint = fn.about, words = fn.name, method = "post", fill = "/" .. fn.name .. " " }
  end
  local name = fn.name
  if name == "sessions" or name == "projects" then
    return { group = "Functions", fn = true, label = "/" .. name, hint = fn.about, words = name, method = "get", url = "/ui/fn/" .. name, target = "#log", swap = "beforeend" }
  elseif name == "events" then
    return { group = "Functions", fn = true, label = "/events", hint = fn.about, words = name, method = "get", url = "/ui/fn/events", target = "#log", swap = "beforeend" }
  elseif name == "continue" or name == "archive" then
    -- The palette knows whether this session is archived: its row says which way the archive goes.
    local found = rows_of(input, "archived", cmd_is(name, "unarchive"))
    if #found > 0 then
      local row = found[1]!
      return run_row(fn, row.cmd or name, row.arg)
    end
    return run_row(fn, name, tostring(input.shown))
  end
  return run_row(fn, name)
end

--- The row of a function whose name is still being typed. Tab on it puts the whole name in the line: "/name " for
--- one that takes arguments (its `fill`), "/name" for one that runs as it is (its `complete`).
local function fn_row(input: Palette.Input, fn: Line.Fn): View.Item
  local row = named_row(input, fn)
  if not fn.takes then row.complete = "/" .. fn.name end
  return row
end

function Line.items(input: Palette.Input, text: string): Line.Rows
  local name, rest = text:match("^(%S*)%s+(.*)$")
  if name == nil then
    -- Still typing the name: the functions it fits; the empty "/" lists the common ones.
    local typed = text:match("^%s*(.-)%s*$") or ""
    local out: mut {View.Item} = {}
    for _, fn in ipairs(Line.fns(input)) do
      if typed ~= "" or fn.common then out[#out + 1] = fn_row(input, fn) end
    end
    return { items = out, query = typed }
  end
  local fn: Line.Fn? = nil
  for _, one in ipairs(Line.fns(input)) do
    if one.name == name:lower() then fn = one end
  end
  if fn == nil then return { items = {}, query = "" } end
  local words = rest or ""
  local n = fn.name
  if n == "restart" and (words:match("%S") ~= nil) then
    -- A tool's path after it (the checkout's own build): the row restarts on that tool, kept as a release; "overlay"
    -- restarts in place on the checkout's changed files.
    local tool = words:match("^%s*(.-)%s*$") or ""
    local hint = if tool == "overlay" then "restart on the checkout's changed .tl files, with no rebuild"
      else "restart on this tool once the turns end" end
    return { items = { { group = "Functions", fn = true, label = "/restart " .. tool, hint = hint,
      words = "restart", method = "post", cmd = "restart", arg = tool } }, query = "" }
  end
  if not fn.takes then return { items = { fn_row(input, fn) }, query = "" } end
  -- Each value row says what Tab puts in the line: the function and the value it names, shell style.
  local function completed(items: {View.Item}, value: function(item: View.Item): string?): {View.Item}
    for _, item in ipairs(items) do
      local v = value(item)
      if v ~= nil and v ~= "" then item.complete = "/" .. n .. " " .. v end
    end
    return items
  end
  local function value_of(item: View.Item): string? return item.arg end
  if n == "go" then
    local items = rows_of(input, words, function(item: View.Item): boolean
      return item.method == "get" and (item.group == "Live" or item.group == "Session")
    end)
    return { items = completed(items, function(item: View.Item): string?
      return (item.url or ""):match("^/[%w/]-/(%d+)$")
    end), query = words }
  elseif n == "model" then
    return { items = completed(rows_of(input, "model " .. words, function(item: View.Item): boolean
      return item.group == "Model"
    end), value_of), query = words }
  elseif n == "effort" then
    return { items = completed(rows_of(input, words, cmd_is("effort")), value_of), query = words }
  elseif n == "theme" then
    return { items = completed(rows_of(input, words, cmd_is("theme")), value_of), query = words }
  elseif n == "reveal" then
    return { items = completed(rows_of(input, words, cmd_is("reveal")), value_of), query = words }
  elseif n == "times" then
    return { items = completed(rows_of(input, words, cmd_is("times")), value_of), query = words }
  elseif n == "hours" then
    return { items = completed(rows_of(input, words, cmd_is("clock")), value_of), query = words }
  elseif n == "new" then
    -- The new session's task is the words as typed: one row, which fits any words.
    return { items = rows_of(input, words, cmd_is("child")), query = "" }
  elseif n == "project" then
    -- The projects whose names fit, each a link; a name no project has, a row that makes it.
    local typed = words:match("^%s*(.-)%s*$") or ""
    local out: mut {View.Item} = {}
    local exact = false
    for _, one in ipairs(input.projects or {}) do
      local fits = typed == "" or one.name:lower():find(typed:lower(), 1, true) ~= nil or tostring(one.id) == typed
      if one.name:lower() == typed:lower() or tostring(one.id) == typed then exact = true end
      if fits then
        out[#out + 1] = { group = "Project", label = one.name, hint = if one.here then "here" else "" end,
          words = "project " .. one.name, method = "get", url = "/p/" .. tostring(one.id), target = "#past", complete = "/project " .. one.name }
      end
    end
    if typed ~= "" and not exact and input.can_project == true then
      out[#out + 1] = { group = "Project", label = "New project: " .. typed, hint = "with its own meta session",
        words = "project new", method = "post", cmd = "project", arg = typed }
    end
    return { items = out, query = "" }
  elseif n == "rename" then
    return { items = rows_of(input, "rename " .. words, cmd_is("rename")), query = "" }
  elseif n == "connect" then
    local service, given = words:match("^(%S+)%s+(.-)%s*$")
    if service == nil then service, given = (words:match("^%s*(%S*)%s*$") or ""), nil end
    local out: mut {View.Item} = {}
    for _, one in ipairs(Line.SERVICES) do
      local fits = one.name:sub(1, #service) == service:lower()
      if given == nil and fits then
        -- The service alone: its state, and the way to connect it.
        out[#out + 1] = { group = "Functions", fn = true, label = "/connect " .. one.name, hint = one.about, words = "connect " .. one.name,
          method = "post", cmd = "connect", arg = one.name, complete = "/connect " .. one.name .. " " }
      elseif given ~= nil and one.name == service:lower() then
        -- A token typed after it: the row saves it. Its label never shows the token.
        local off = given == "off"
        out[#out + 1] = { group = "Functions", fn = true, label = "/connect " .. one.name .. (if off then " off" else "" end),
          hint = if off then "forget it" elseif given == "" then one.about else "save this " .. one.secret .. " (not shown or sent to the model)" end,
          words = "connect " .. one.name, method = "post", cmd = "connect",
          arg = one.name .. " " .. (if off or given == "" then given else Line.SECRET end) }
      end
    end
    if service == "" then
      table.insert(out, 1, { group = "Functions", fn = true, label = "/connect", hint = "what is connected", words = "connect",
        method = "post", cmd = "connect", arg = "" })
    end
    return { items = out, query = "" }
  elseif n == "branch-prefix" then
    local prefix = words:match("^%s*(.-)%s*$") or ""
    return { items = { { group = "Functions", fn = true, label = "/branch-prefix" ..
        (if prefix ~= "" then " " .. prefix else "" end),
      hint = if prefix == "" then "show the branch prefix" else "push branches under " .. prefix end,
      words = "branch-prefix", method = "post", cmd = "branch-prefix", arg = prefix } }, query = "" }
  elseif n == "keys" then
    -- "/keys": each action and its keys; "/keys up C-k ArrowUp" binds those; "/keys up" with nothing after it,
    -- or "/keys reset up", gives back the defaults; "/keys reset" all of them.
    local kname, krest = words:match("^%s*(%S*)%s*(.-)%s*$")
    local aname, args = kname or "", krest or ""
    local merged = Keys.merged(input.keys)
    local out: mut {View.Item} = {}
    local action = Keys.find(aname)
    if aname == "reset" then
      local one = Keys.find(args)
      out[1] = { group = "Functions", fn = true, label = "/keys reset" .. (if one ~= nil then " " .. one.name else "" end),
        hint = if one ~= nil then "give " .. one.name .. " back " .. table.concat(one.keys, ", ") else "every key back to its default" end,
        words = "keys reset", method = "post", cmd = "keys", arg = "reset" .. (if one ~= nil then " " .. one.name else "" end) }
    elseif action ~= nil and words:match("^%s*%S+%s") ~= nil then
      local bad: mut {string} = {}
      for spec in args:gmatch("%S+") do
        if not Keys.valid(spec) then bad[#bad + 1] = spec end
      end
      out[1] = { group = "Functions", fn = true, label = "/keys " .. action.name .. (if args ~= "" then " " .. args else "" end),
        hint = if #bad > 0 then "not a key: " .. table.concat(bad, " ") .. " (C-, M-, A-, S- then a key)"
          elseif args == "" then "give back " .. table.concat(action.keys, ", ") else action.about end,
        disabled = #bad > 0, words = "keys " .. action.name, method = "post", cmd = "keys", arg = action.name .. " " .. args }
    else
      for _, a in ipairs(Keys.ACTIONS) do
        if a.name:sub(1, #aname) == aname then
          local keys = merged[a.name] or {}
          out[#out + 1] = { group = "Functions", fn = true, label = "/keys " .. a.name,
            hint = (if #keys > 0 then table.concat(keys, ", ") else "no key" end) .. " · " .. a.about,
            words = "keys " .. a.name, method = "get", fill = "/keys " .. a.name .. " " }
        end
      end
      if aname == "" or ("reset"):sub(1, #aname) == aname then
        out[#out + 1] = { group = "Functions", fn = true, label = "/keys reset", hint = "every key back to its default",
          words = "keys reset", method = "post", cmd = "keys", arg = "reset" }
      end
    end
    return { items = out, query = "" }
  elseif n == "context" then
    local tokens = words:match("^%s*(.-)%s*$") or ""
    return { items = { { group = "Functions", fn = true, label = "/context" .. (if tokens ~= "" then " " .. tokens else "" end),
      hint = if tokens == "" then "show the target" else "aim for " .. tokens .. " tok" end, words = "context",
      method = "post", cmd = "context", arg = tokens } }, query = "" }
  end
  return { items = {}, query = "" }
end

return Line
