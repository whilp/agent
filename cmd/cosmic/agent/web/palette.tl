--- The rows of the command palette of `cosmic agent serve`: what a page may do now, in the order it shows them.
---
--- [`Palette.items`] is a pure function of a [`Palette.Input`], the state serve reads for one request (the
--- page's live session, the live tree, the kept sessions, what the server may do). [`cmd.cosmic.agent.web.view`]'s
--- [`ListView.palette`] searches and draws the rows; serve's `/ui/do` runs the `post` ones.

local Json = require("cosmic.json")
local Models = require("cmd.cosmic.agent.web.models")
local View = require("cmd.cosmic.agent.web.view")
local ListView = require("cmd.cosmic.agent.web.view.lists")
local type Facts = require("cmd.cosmic.agent.web.facts")
local String = require("cosmic.string")
local human = require("cmd.cosmic.agent.web.human")
local type Sessions = require("cosmic.agent.sessions")

local record Palette
  --- One live session of the tree, as the palette lists it.
  record Live
    id: integer
    --- Its name ("" for none).
    name: string
    --- What it was asked first ("" for the root).
    task: string
    --- working, idle, ended or starting.
    state: string
    --- Its number in its project; nil where none is known.
    number?: integer
    --- Its ref ("web/2"), which the palette shows; nil where none is known.
    ref?: string
  end

  --- A project, as the palette lists it.
  record Project
    id: integer
    name: string
    --- How many sessions it holds, not archived.
    sessions: integer
    --- Whether the page is in it.
    here: boolean
  end

  --- What [`Palette.items`] reads. The sessions are the page's project's alone.
  record Input
    --- The search as typed.
    q: string
    --- The page's theme, which the Theme rows mark.
    theme: string
    --- Whether replies show word by word ("on", the default) or in whole blocks ("off"), from the page's cookie.
    reveal?: string
    --- Whether every message shows its time ("on") or only on hover and on the marked prompt ("off", the default),
    --- from the page's cookie.
    times?: string
    --- The AGENT_KEYS setting: the reader's own keys ([`cmd.cosmic.agent.web.keys`]).
    keys?: string
    --- How times are written: "12", "24", or "" (the locale's own), from the page's cookie.
    clock?: string
    --- What the page's live session is (its facts).
    facts: Facts
    --- Whether the page's live session may be put to sleep (any but the meta session).
    can_sleep: boolean
    --- Whether something starts the server again when it is asked to restart (`--restart-file`).
    can_restart?: boolean
    --- The live sessions, the meta session first.
    live: {Palette.Live}
    --- How many sessions but the meta session have a turn on.
    working: integer
    --- The sessions not archived that are kept but not live, which wake as they open.
    asleep: {Sessions.Summary}
    --- The kept sessions of this directory, newest first.
    sessions: {Sessions.Summary}
    --- The session the page shows: its URL's, else its live session's.
    shown: integer
    --- The meta session's id, 0 until it names it.
    root: integer
    --- OpenRouter's models, as [`Serve.models`] gives them; asked for only by a search in the "model " scope.
    models?: function(): {Json.Value}?, string
    --- Whether OPENROUTER_API_KEY is set.
    keyed: boolean
    --- What the server may do: start a session that is not live, archive, rename, start a child.
    can_wake: boolean
    can_archive: boolean
    can_rename: boolean
    can_spawn: boolean
    --- Whether the server keeps events ([`cmd.cosmic.agent.web.events`]): the Events row shows them.
    events?: boolean
    --- The projects, the page's marked `here`; nil or empty where the server keeps none.
    projects?: {Palette.Project}
    --- Whether the server may make a project.
    can_project?: boolean
  end

  items: function(input: Palette.Input): {View.Item}
  --- What a session is called: its name, else what it was asked first.
  called: function(name?: string, first: string): string
end

function Palette.called(name?: string, first: string): string
  if name ~= nil and name ~= "" then return name end
  -- Not the reader's local time that serve adds last to a prompt ("[sent ...]").
  local words = first:gsub("%s*%[sent [^%]]*%]%s*$", "")
  return words
end
local called = Palette.called

--- A kept session's model, size, cost and day, as a palette row's detail columns.
local function session_cols(one: Sessions.Summary): {string}
  local cols: mut {string} = {}
  if one.model ~= "" then cols[#cols + 1] = View.model_name(one.model) end
  table.insert(cols, human.count(one.messages, "msg"))
  if one.cost > 0 then cols[#cols + 1] = string.format("$%.2f", one.cost) end
  if one.started ~= "" then cols[#cols + 1] = one.started:sub(1, 10) end -- TODO: View.ago once Palette.Input carries the time
  return cols
end

--- A model's price and context, as a palette row's detail columns.
local function detail(m?: {string: Json.Value}): {string}
  if m == nil then return {} end
  local out: mut {string} = {}
  local prompt = Json.number_of(m["prompt"])
  if prompt ~= nil then
    out[#out + 1] = string.format("$%.2f/$%.2f per M", prompt, Json.number_of(m["completion"]) or 0)
  end
  local context = Json.number_of(m["context"])
  if context ~= nil then
    out[#out + 1] = human.number(math.floor(context)):lower() .. " ctx"
  end
  return out
end

--- The Model rows: a free id typed after "model", the short list (cmd/cosmic/agent/web/models.tl), and OpenRouter's whole
--- list to a search inside the "model " scope. Its reply tells what each model costs and holds, and which curated
--- ids it does not know.
local function model_rows(input: Palette.Input, add: function(item: View.Item))
  local q, facts = input.q, input.facts
  local wait = if facts.busy then "after the turn ends" else "" end
  local free = q:match("^%s*model%s+(%S+)%s*$")
  local named = false
  if free ~= nil then
    for _, row in ipairs(Models.ROWS) do
      if row.name:lower() == free:lower() then named = true end
    end
  end
  if free ~= nil and not named then
    add({ group = "Model", label = "Use model " .. free, hint = wait, words = "model", method = "post",
      cmd = "model", arg = free, disabled = facts.busy })
  end
  local picking = q:match("^%s*model%s") ~= nil
  local searching = q:match("^%s*model%s+%S") ~= nil
  local offered: mut {string: {string: Json.Value}} = {}
  local listed = false
  local models = input.models
  if models ~= nil and picking then
    local list, _ = models()
    for _, one in ipairs(list or {}) do
      local m = Json.object_of(one)
      local id = if m ~= nil then Json.string_of(m["id"]) else nil end
      if m ~= nil and id ~= nil then offered[id] = m end
      listed = true
    end
  end
  local shown_ids: mut {string: boolean} = {}
  -- Models that need a key not set are one row that opens the settings, not a row each that cannot be picked.
  local locked = 0
  for _, row in ipairs(Models.ROWS) do
    shown_ids[row.id] = true
    if row.routed and not input.keyed and not searching then
      locked = locked + 1
    else
      local current = facts.model == row.id or (not row.routed and facts.model:find(row.id, 1, true) ~= nil)
      local cols: mut {string} = { row.vendor .. " " .. row.tier }
      local entry = offered[row.id]
      for _, c in ipairs(detail(entry)) do
        cols[#cols + 1] = c
      end
      local why = ""
      if row.routed and not input.keyed then
        why = "needs OPENROUTER_API_KEY"
      elseif row.routed and listed and entry == nil then
        why = "not on OpenRouter"
      end
      add({ group = "Model", label = View.model_name(row.id),
        hint = if current then "current" elseif why ~= "" then why else wait end,
        cols = cols, words = row.id .. " " .. row.vendor .. " " .. row.tier .. " switch use" .. (if row.routed then " openrouter" else "" end),
        method = "post", cmd = "model", arg = row.id, disabled = facts.busy or why ~= "" })
    end
  end
  if locked > 0 then
    add({ group = "Model", label = String.counted(locked, "more model"), hint = "add an OpenRouter key",
      words = "openrouter key luna sol neon unlock connect", method = "post", cmd = "connect", arg = "openrouter" })
  end
  if picking and searching then
    local ids: mut {string} = {}
    for id in pairs(offered) do
      ids[#ids + 1] = id
    end
    table.sort(ids)
    for _, id in ipairs(ids) do
      local m = offered[id]!
      if shown_ids[id] == nil then
        add({ group = "Model", label = "Model: " .. id, hint = if id == facts.model then "current" else "" end,
          cols = detail(m), words = (Json.string_of(m["name"]) or "") .. " openrouter", method = "post", cmd = "model", arg = id,
          disabled = facts.busy or not input.keyed })
      end
    end
  elseif picking and not searching then
    add({ group = "Model", label = "More: type to search every OpenRouter model, or a vendor/name id",
      words = "all list", method = "post", cmd = "", disabled = true })
  end
end

function Palette.items(input: Palette.Input): {View.Item}
  local q, facts, root = input.q, input.facts, input.root
  local items: mut {View.Item} = {}
  local function add(item: View.Item) items[#items + 1] = item end
  if facts.busy then
    add({ group = "Turn", label = "Stop the turn", words = "abort cancel", method = "post", cmd = "stop" })
  end
  if facts.unfinished then
    add({ group = "Turn", label = "Finish the interrupted turn", words = "resume continue", method = "post", cmd = "resume" })
  end
  model_rows(input, add)
  if input.working > 0 then
    add({ group = "Live", label = "Stop every other session's turn", hint = tostring(input.working) .. " working",
      words = "abort cancel children all", method = "post", cmd = "stop-children" })
  end
  if input.can_restart == true then
    add({ group = "Server", label = "Restart the server", hint = "once the turns end",
      words = "restart reload server serve", method = "post", cmd = "restart" })
  end
  if input.can_sleep then
    add({ group = "Live", label = "Put this session to sleep", hint = "ends its process; it wakes when opened",
      words = "close end quit sleep free memory", method = "post", cmd = "sleep" })
  end
  local is_live: mut {integer: boolean} = {}
  for _, one in ipairs(input.live) do
    is_live[one.id] = true
  end
  -- What the page shows: the session of its URL (a kept one's, or a live child's), else the root.
  local shown_id = input.shown
  local shown: Sessions.Summary? = nil
  for _, one in ipairs(input.sessions) do
    if one.id == shown_id then shown = one end
  end
  if shown ~= nil and shown_id ~= root then
    local name = "session " .. (shown.ref or "#" .. tostring(shown_id))
    if is_live[shown_id] == nil and input.can_wake then
      local was = if shown.archived == true then "archived" else "" end
      add({ group = "Session", label = "Continue " .. name, hint = was,
        words = "resume go on live start wake", method = "post", cmd = "continue", arg = tostring(shown_id) })
    end
    if input.can_archive then
      if shown.archived == true then
        add({ group = "Session", label = "Unarchive " .. name, words = "restore archived", method = "post",
          cmd = "unarchive", arg = tostring(shown_id) })
      else
        add({ group = "Session", label = "Archive " .. name, hint = "hides it from search",
          words = "hide put away", method = "post", cmd = "archive", arg = tostring(shown_id) })
      end
    end
  end
  -- The live sessions: the meta session first, then its siblings; then the asleep ones, which wake as they open.
  local listed_live: mut {integer: boolean} = {}
  for i, one in ipairs(input.live) do
    listed_live[one.id] = true
    local n = one.ref or "#" .. tostring(one.id)
    local name = if i == 1 then ("Meta " .. n .. (if one.name ~= "" then " " .. one.name else "" end))
      else n .. " " .. called(one.name, one.task) end
    add({ group = "Live", label = name, hint = one.state .. (if one.id == facts.session then " · here" else "" end),
      words = "live session go switch " .. (if i == 1 then "meta root" else "sibling" end), method = "get",
      url = "/ui/go/" .. tostring(one.id), target = "#past" })
  end
  for _, one in ipairs(input.asleep) do
    listed_live[one.id] = true
    add({ group = "Live", label = (one.ref or "#" .. tostring(one.id)) .. " " .. called(one.name, one.first), hint = "asleep", cols = session_cols(one),
      words = "live session go switch sibling wake", method = "get", url = "/ui/go/" .. tostring(one.id), target = "#past" })
  end
  -- An archived session is found only by a search that says so.
  local archived_too = q:lower():find("archiv", 1, true) ~= nil
  for _, one in ipairs(input.sessions) do
    if listed_live[one.id] == nil and one.id ~= root and (one.archived ~= true or archived_too) then
      local url = "/s/" .. tostring(one.id)
      add({ group = "Session", label = (one.ref or "#" .. tostring(one.id)) .. " " ..
          called(one.name, if one.first ~= "" then one.first else "(no prompt)" end) .. (if one.archived == true then " (archived)" else "" end),
        cols = session_cols(one), words = "open switch session read " .. one.model, method = "get", url = url, target = "#past", push = url })
    end
  end
  -- The other projects: each opens its meta session's page.
  for _, one in ipairs(input.projects or {}) do
    if not one.here then
      add({ group = "Project", label = one.name, hint = String.counted(one.sessions, "session"),
        words = "project switch go open", method = "get", url = "/p/" .. tostring(one.id), target = "#past" })
    end
  end
  local project_name = (q:match("^%s*[Pp]roject%s+(.-)%s*$") or "")
  if input.can_project == true and project_name ~= "" then
    local known = false
    for _, one in ipairs(input.projects or {}) do
      if one.name:lower() == project_name:lower() or tostring(one.id) == project_name then
        known = true
      end
    end
    if not known then
      add({ group = "Project", label = "New project: " .. project_name, hint = "with its own meta session",
        words = "project new make create", method = "post", cmd = "project", arg = project_name })
    end
  end
  -- How hard the next turn thinks.
  for _, e in ipairs({ "low", "medium", "high", "xhigh", "max" }) do
    add({ group = "Effort", label = "Effort: " .. e, hint = if facts.effort == e then "current" else "" end,
      words = "effort think thinking reasoning", method = "post", cmd = "effort", arg = e, disabled = facts.busy })
  end
  add({ group = "View", label = "All sessions", hint = "list", words = "sessions list history browse all", method = "get",
    url = "/ui/sessions", target = "#past", push = "/list" })
  if input.events == true then
    add({ group = "View", label = "Events", hint = "timings, use, errors", words = "stats analytics metrics timings logs performance errors",
      method = "get", url = "/events/view", target = "#past", push = "/events/view" })
  end
  add({ group = "Settings", label = "Connections", hint = "/connect", words = "settings api key token openrouter anthropic github credentials connect",
    method = "post", cmd = "connect", arg = "" })
  for _, t in ipairs(ListView.theme_items(input.theme)) do
    add(t)
  end
  local whole = input.reveal == "off"
  add({ group = "Reveal", label = "Reveal: word by word", hint = if whole then nil else "current" end,
    words = "on reveal words stream animation motion", method = "post", cmd = "reveal", arg = "on" })
  add({ group = "Reveal", label = "Reveal: whole blocks", hint = if whole then "current" else nil end,
    words = "off reveal blocks stream animation motion", method = "post", cmd = "reveal", arg = "off" })
  local always = input.times == "on"
  add({ group = "Times", label = "Times: always shown", hint = if always then "current" else nil end,
    words = "on times timestamps clock dates", method = "post", cmd = "times", arg = "on" })
  add({ group = "Times", label = "Times: hover to see", hint = if always then nil else "current" end,
    words = "off times timestamps dates hover hide", method = "post", cmd = "times", arg = "off" })
  local clock = input.clock or ""
  add({ group = "Clock", label = "Clock: 24-hour", hint = if clock == "24" then "current" else nil end,
    words = "24 clock hours time format", method = "post", cmd = "clock", arg = "24" })
  add({ group = "Clock", label = "Clock: 12-hour", hint = if clock == "12" then "current" else nil end,
    words = "12 clock hours am pm time format", method = "post", cmd = "clock", arg = "12" })
  add({ group = "Clock", label = "Clock: automatic", hint = if clock == "" then "current" else nil end,
    words = "auto clock hours time format locale", method = "post", cmd = "clock", arg = "auto" })
  -- Last, so that Enter on a search that names something else does that: a session with the search as its task.
  local task = q:match("^%s*(.-)%s*$") or ""
  local new_name = task:match("^[Rr]ename%s+(.-)$")
  if input.can_rename and shown_id > 0 and new_name ~= nil and new_name ~= "" then
    add({ group = "Session", label = "Rename session #" .. tostring(shown_id) .. " to " .. new_name,
      words = "rename name call title", method = "post", cmd = "rename", arg = tostring(shown_id) .. " " .. new_name })
  end
  if input.can_spawn and #task >= 3 and root > 0 then
    add({ group = "New", label = "New session: " .. task,
      words = "new child session task spawn start", method = "post", cmd = "child", arg = task })
  end
  return items
end

return Palette
