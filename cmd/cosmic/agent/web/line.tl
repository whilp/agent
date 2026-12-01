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
  --- The command each function's rows post, of every function whether it is offered now or not.
  commands: function(): {string}
  --- Every function's name, as the line offers them.
  names: function(): {string}
  --- What an agent calls to do what each function does, by the function's name: "Host.<name>" (a call of
  --- [`cosmic.agent.host`]), "page: <why>" where it is the reader's alone, or "todo: <what>" where no call does it
  --- yet. A test holds every function to a row here, so a new one comes with its call or says why not.
  AGENT: {string: string}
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

--- Whether the session the page shows is live.
local function is_live(input: Palette.Input): boolean
  for _, one in ipairs(input.live) do
    if one.id == input.shown then return true end
  end
  return false
end

--- Whether the page shows a session other than the root's.
local function kept_page(input: Palette.Input): boolean
  return input.shown ~= input.root and input.shown > 0
end

--- `items`, each saying what Tab puts in the line: the function `name` and the value `value` names, shell style.
local function completed(name: string, items: {View.Item}, value: function(item: View.Item): string?): {View.Item}
  for _, item in ipairs(items) do
    local v = value(item)
    if v ~= nil and v ~= "" then item.complete = "/" .. name .. " " .. v end
  end
  return items
end

local function value_of(item: View.Item): string? return item.arg end

--- A function of the line as the table holds it: its row's facts, when it is offered, and its rows once words follow
--- its name.
local record Entry
  name: string
  about: string
  takes: boolean
  --- Whether the empty "/" lists it; [`common_when`] decides where given.
  common?: boolean
  common_when?: function(input: Palette.Input): boolean
  --- Whether it is offered now: always where nil.
  shown?: function(input: Palette.Input): boolean
  --- Its rows for the words after its name: none where nil.
  values?: function(input: Palette.Input, words: string): Line.Rows
  --- The command its rows post (POST /ui/do): its own name where nil; "" where its rows are links (a session, a
  --- function's result for the log).
  command?: string
end

--- Every function of the line, in the order the line lists them; each runs as the command of its name
--- ([`cmd.cosmic.agent.web.calls`], or a reader's choice the page keeps).
local ENTRIES <const>: {Entry} = {
  { name = "stop", about = "stop the turn", takes = false, common = true,
    shown = function(input: Palette.Input): boolean return input.facts.busy end,
  },
  { name = "resume", about = "finish the interrupted turn", takes = false, common = true,
    shown = function(input: Palette.Input): boolean return input.facts.unfinished end,
  },
  { name = "go", about = "session · go to another session", takes = true, common = true,
    command = "",
    values = function(input: Palette.Input, words: string): Line.Rows
      local items = rows_of(input, words, function(item: View.Item): boolean
        return item.method == "get" and (item.group == "Live" or item.group == "Session")
      end)
      return { items = completed("go", items, function(item: View.Item): string?
        return (item.url or ""):match("^/[%w/]-/(%d+)$")
      end), query = words }
    end,
  },
  { name = "model", about = "name · the model for the next turn", takes = true, common = true,
    values = function(input: Palette.Input, words: string): Line.Rows
      return { items = completed("model", rows_of(input, "model " .. words, function(item: View.Item): boolean
        return item.group == "Model"
      end), value_of), query = words }
    end,
  },
  { name = "effort", about = "level · how hard the next turn thinks", takes = true, common = true,
    values = function(input: Palette.Input, words: string): Line.Rows
      return { items = completed("effort", rows_of(input, words, cmd_is("effort")), value_of), query = words }
    end,
  },
  { name = "new", about = "task · start a session", takes = true, common = true,
    command = "child",
    shown = function(input: Palette.Input): boolean return input.can_spawn and input.root > 0 end,
    values = function(input: Palette.Input, words: string): Line.Rows
      -- The new session's task is the words as typed: one row, which fits any words.
      return { items = rows_of(input, words, cmd_is("child")), query = "" }
    end,
  },
  { name = "sessions", about = "list this project's sessions", takes = false, common = true,
    command = "",
  },
  { name = "project", about = "name · go to a project, or make one", takes = true, common = true,
    shown = function(input: Palette.Input): boolean return #(input.projects or {}) > 0 end,
    values = function(input: Palette.Input, words: string): Line.Rows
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
    end,
  },
  { name = "projects", about = "list the projects", takes = false,
    command = "",
    shown = function(input: Palette.Input): boolean return #(input.projects or {}) > 0 end,
  },
  { name = "connect", about = "service [token] · GitHub, OpenRouter, Anthropic", takes = true, common = true,
    values = function(_input: Palette.Input, words: string): Line.Rows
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
    end,
  },
  { name = "context", about = "tokens · the session length to aim for", takes = true,
    values = function(_input: Palette.Input, words: string): Line.Rows
      local tokens = words:match("^%s*(.-)%s*$") or ""
      return { items = { { group = "Functions", fn = true, label = "/context" .. (if tokens ~= "" then " " .. tokens else "" end),
        hint = if tokens == "" then "show the target" else "aim for " .. tokens .. " tok" end, words = "context",
        method = "post", cmd = "context", arg = tokens } }, query = "" }
    end,
  },
  { name = "branch-prefix", about = "prefix/ · branches the agent pushes", takes = true,
    values = function(_input: Palette.Input, words: string): Line.Rows
      local prefix = words:match("^%s*(.-)%s*$") or ""
      return { items = { { group = "Functions", fn = true, label = "/branch-prefix" ..
          (if prefix ~= "" then " " .. prefix else "" end),
        hint = if prefix == "" then "show the branch prefix" else "push branches under " .. prefix end,
        words = "branch-prefix", method = "post", cmd = "branch-prefix", arg = prefix } }, query = "" }
    end,
  },
  { name = "theme", about = "name · the page's colors", takes = true,
    values = function(input: Palette.Input, words: string): Line.Rows
      return { items = completed("theme", rows_of(input, words, cmd_is("theme")), value_of), query = words }
    end,
  },
  { name = "reveal", about = "on | off · show a reply word by word", takes = true,
    values = function(input: Palette.Input, words: string): Line.Rows
      return { items = completed("reveal", rows_of(input, words, cmd_is("reveal")), value_of), query = words }
    end,
  },
  { name = "times", about = "on | off · show every message's time, not only on hover", takes = true,
    values = function(input: Palette.Input, words: string): Line.Rows
      return { items = completed("times", rows_of(input, words, cmd_is("times")), value_of), query = words }
    end,
  },
  { name = "keys", about = "action keys · change a key binding (or reset)", takes = true,
    values = function(input: Palette.Input, words: string): Line.Rows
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
    end,
  },
  -- Not "clock": "/cl" Tab is "/clear".
  { name = "hours", about = "12 | 24 | auto · the clock times are written in", takes = true,
    command = "clock",
    values = function(input: Palette.Input, words: string): Line.Rows
      return { items = completed("hours", rows_of(input, words, cmd_is("clock")), value_of), query = words }
    end,
  },
  { name = "tutorial", about = "learn this page, one step at a time", takes = false, common = true,
    shown = function(input: Palette.Input): boolean return input.can_spawn and input.root > 0 end,
  },
  { name = "stop-children", about = "stop every other session's turn", takes = false,
    shown = function(input: Palette.Input): boolean return input.working > 0 end,
  },
  { name = "sleep", about = "put this session to sleep", takes = false,
    shown = function(input: Palette.Input): boolean return input.can_sleep end,
  },
  -- After it, a tool's path (the checkout's own build) restarts on that tool; "overlay" on the checkout's changes.
  { name = "restart", about = "restart the server once the turns end", takes = false,
    shown = function(input: Palette.Input): boolean return input.can_restart == true end,
    values = function(_input: Palette.Input, words: string): Line.Rows
      -- A tool's path after it (the checkout's own build): the row restarts on that tool, kept as a release; "overlay"
      -- restarts in place on the checkout's changed files.
      local tool = words:match("^%s*(.-)%s*$") or ""
      local hint = if tool == "overlay" then "restart on the checkout's changed .tl files, with no rebuild"
        else "restart on this tool once the turns end" end
      return { items = { { group = "Functions", fn = true, label = "/restart " .. tool, hint = hint,
        words = "restart", method = "post", cmd = "restart", arg = tool } }, query = "" }
    end,
  },
  -- A live session's context empties in place: its number, name and config stay.
  { name = "clear", about = "empty this session's context", takes = false,
    shown = function(input: Palette.Input): boolean
      return (input.shown == input.root and input.root > 0 or is_live(input)) and not input.facts.busy
    end,
  },
  { name = "rename", about = "name · rename this session", takes = true,
    shown = function(input: Palette.Input): boolean return input.can_rename and input.shown > 0 end,
    values = function(input: Palette.Input, words: string): Line.Rows
      return { items = rows_of(input, "rename " .. words, cmd_is("rename")), query = "" }
    end,
  },
  -- A kept session's page: /continue is the way to talk to it, so it is common there.
  { name = "continue", about = "make this session live again", takes = false,
    shown = function(input: Palette.Input): boolean return kept_page(input) and input.can_wake end,
    common_when = function(input: Palette.Input): boolean return not is_live(input) end,
  },
  { name = "pin", about = "pin this session to the top of its list (or unpin it)", takes = false,
    shown = function(input: Palette.Input): boolean
      return input.shown > 0 and input.shown ~= input.root
    end,
  },
  { name = "archive", about = "hide this session from search (or bring it back)", takes = false,
    shown = function(input: Palette.Input): boolean
      return kept_page(input) and input.can_archive
    end,
  },
  { name = "events", about = "timings, use, errors", takes = false,
    command = "",
    shown = function(input: Palette.Input): boolean return input.events == true end,
  },
}

Line.AGENT = {
  stop = "todo: stop another session's turn",
  resume = "todo: resume another session's cut-short turn",
  go = "page: moves the reader's page",
  model = "Host.session_configure",
  effort = "Host.session_configure",
  new = "Host.session_start",
  sessions = "Host.sessions",
  project = "Host.project_propose",
  projects = "Host.projects",
  connect = "page: the person types a secret",
  context = "page: the person's setting",
  ["branch-prefix"] = "page: the person's setting",
  theme = "page: the reader's display",
  reveal = "page: the reader's display",
  times = "page: the reader's display",
  keys = "page: the reader's keys",
  hours = "page: the reader's display",
  tutorial = "page: a session for the reader to learn in",
  ["stop-children"] = "todo: stop the project's working sessions",
  sleep = "todo: put another session to sleep",
  restart = "Host.restart",
  clear = "todo: empty another session's context",
  rename = "Host.session_rename",
  continue = "Host.session_archive",
  pin = "Host.session_pin",
  archive = "Host.session_archive",
  events = "page: the page's own timings",
}

function Line.names(): {string}
  local out: mut {string} = {}
  for _, e in ipairs(ENTRIES) do
    out[#out + 1] = e.name
  end
  return out
end

function Line.commands(): {string}
  local out: mut {string} = {}
  for _, e in ipairs(ENTRIES) do
    local command = e.command or e.name
    if command ~= "" then out[#out + 1] = command end
  end
  return out
end

function Line.fns(input: Palette.Input): {Line.Fn}
  local out: mut {Line.Fn} = {}
  for _, e in ipairs(ENTRIES) do
    local shown = e.shown
    if shown == nil or shown(input) then
      local when = e.common_when
      out[#out + 1] = { name = e.name, about = e.about, takes = e.takes,
        common = if when ~= nil then when(input) else e.common == true end }
    end
  end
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
  elseif name == "pin" then
    return run_row(fn, name, tostring(input.shown))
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
  for _, e in ipairs(ENTRIES) do
    local values = e.values
    if e.name == fn.name and values ~= nil and (fn.takes or words:match("%S") ~= nil) then
      return values(input, words)
    end
  end
  if not fn.takes then return { items = { fn_row(input, fn) }, query = "" } end
  return { items = {}, query = "" }
end

return Line
