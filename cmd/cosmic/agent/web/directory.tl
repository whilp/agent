--- The kept sessions as the page's server names and finds them: the list, a session's summary however old, its
--- project and that project's meta session, its address (`/s/web/2`), the session an address or a ref names, and the
--- settings and projects. It reads them through the library ([`cmd.cosmic.agent.web.library`]), which keeps each read
--- for a moment, so the many reads of one request read the store once.

local Url = require("cosmic.url")
local Lane = require("cmd.cosmic.agent.web.lane")
local type Sessions = require("cosmic.agent.sessions")
local type View = require("cmd.cosmic.agent.web.view")

local id_of = Lane.id_of

--- The first project's id ([`Sessions.HOME`]): the one a session the store names no project of is in.
local HOME <const> = 1

local record Directory
  --- What it reads: the library's reads ([`Serve.Library`]), each optional one nil where the library has none.
  record Source
    list: function(): {Sessions.Summary}?, string
    summary?: function(id: integer): Sessions.Summary?, string
    find_ref?: function(ref: string): integer?, string
    meta?: function(project: integer): integer?, string
    forget?: function()
    settings: function(): {string: boolean}?, string
    value?: function(name: string): string?
    projects?: function(): {Sessions.Project}?, string
    --- A value the program keeps for itself ([`Serve.Library`]'s held and hold): the pins.
    held?: function(name: string): string?
    hold?: function(name: string, value?: string): boolean, string
  end
  listed: function(): {Sessions.Summary}
  keys_value: function(): string?
  settings_set: function(): {string: boolean}
  forget_list: function()
  projects: function(): {Sessions.Project}
  summary: function(id: integer): Sessions.Summary?
  project_of: function(id: integer): integer
  meta_of: function(p: integer): integer
  url_of: function(id: integer): string
  project_name: function(p: integer): string
  find_ref: function(given: string): integer?
  refs: View.Refs
  session_of_path: function(path?: string): integer?
  find_project: function(given: string): integer
  known: function(id: integer): boolean
  --- The sessions the reader pinned to the top of their lists, by id (each project's meta session is pinned always).
  pins: function(): {integer: boolean}
  --- Pins session `id` (`on`) or lets it go; true, or false and why.
  pin: function(id: integer, on: boolean): boolean, string
end

--- Where the pins are kept: their ids, "." between them.
local PINS <const> = "agent_pins"

--- The directory over `src`: `first_id` is the server's first session (its meta session; 0 until it starts), and `live`
--- whether a session is live now. A read that fails is read as nothing (an empty list, no session), and told to
--- `failed` where given: what was read, and why, once until a read of it succeeds or fails for another reason.
function Directory.new(src: Directory.Source, first_id: function(): integer, live: function(id: integer): boolean,
                       failed?: function(what: string, why: string)): Directory
  -- The last failure told of each read, so a store that stays down is told once.
  local told: mut {string: string} = {}
  --- `value`, telling `failed` of `why` where it is nil.
  local function checked<T>(what: string, value: T, why: string): T
    if value ~= nil then
      told[what] = nil
    elseif why ~= "" and told[what] ~= why and failed ~= nil then
      told[what] = why
      failed(what, why)
    end
    return value
  end
  -- The kept sessions, the settings set and the projects: the library keeps each for a moment, so the many reads of
  -- one request read the store once ([`cmd.cosmic.agent.web.library`]).
  local function listed(): {Sessions.Summary}
    local list, why = src.list()
    return checked("the sessions", list, why) or {}
  end
  --- The reader's key bindings ([`cmd.cosmic.agent.web.keys`]): the AGENT_KEYS setting, nil where none.
  local function keys_value(): string?
    local value = src.value
    if value == nil then return nil end
    return value("AGENT_KEYS")
  end
  local function settings_set(): {string: boolean}
    local set, why = src.settings()
    return checked("the settings", set, why) or {}
  end
  --- Something changed the sessions outside the library (a session the server started, say): it reads them afresh.
  local function forget_list()
    local forget = src.forget
    if forget ~= nil then forget() end
  end
  local function projects(): {Sessions.Project}
    local read = src.projects
    if read == nil then return {} end
    local list, why = read()
    return checked("the projects", list, why) or {}
  end

  --- The kept summary of session `id`, however old; nil where none is kept.
  local function summary(id: integer): Sessions.Summary?
    if id <= 0 then return nil end
    for _, one in ipairs(listed()) do
      if one.id == id then return one end
    end
    local read = src.summary
    if read == nil then return nil end
    local one, why = read(id)
    return checked("a session", one, why)
  end

  --- The project session `id` is in: the first where none is known.
  local function project_of(id: integer): integer
    local one = summary(id)
    return if one ~= nil then one.project or HOME else HOME end
  end

  --- The meta session of project `p`: the server's first (the root lane) for its own project, else the newest kept
  --- one its config marks; 0 for none.
  local function meta_of(p: integer): integer
    local first = first_id()
    if first > 0 and project_of(first) == p then return first end
    local found = 0
    for _, one in ipairs(listed()) do
      if one.meta == true and one.archived ~= true and (one.project or HOME) == p and one.id > found then
        found = one.id
      end
    end
    -- A project's meta older than the sessions the list holds.
    local read = src.meta
    if found == 0 and read ~= nil then
      local id, why = read(p)
      found = checked("a meta session", id, why) or 0
    end
    return found
  end

  --- The page's address of session `id`: `/s/` and its ref (`/s/web/2`), or its id where it has none. `/` is the
  --- list of projects, over the server's first meta session.
  local function url_of(id: integer): string
    local one = summary(id)
    if one ~= nil and one.ref ~= nil then return "/s/" .. assert(one.ref) end
    return "/s/" .. tostring(id)
  end

  --- The name of project `p`: "" where it is not known.
  local function project_name(p: integer): string
    for _, one in ipairs(projects()) do
      if one.id == p then return one.name end
    end
    return ""
  end
  --- What the chips of the page's log read: a project's name, a session's ref ("web/2"), and the session a ref names.
  --- The session a ref names ("web/2"), however old; nil where none does.
  local function find_ref(given: string): integer?
    local lower = given:lower()
    for _, one in ipairs(listed()) do
      if one.ref == lower then return one.id end
    end
    local read = src.find_ref
    if read == nil then return nil end
    local id, why = read(lower)
    return checked("a ref", id, why)
  end

  local refs: View.Refs = {
    url = function(id: integer): string return url_of(id) end,
    project = function(p: integer): string?
      local name = project_name(p)
      return if name ~= "" then name else nil end
    end,
    ref = function(id: integer): string?
      local one = summary(id)
      return if one ~= nil then one.ref else nil end
    end,
    find = function(given: string): integer? return find_ref(given) end,
  }

  --- The project `given` names, by its id, its key or its name (in any case); 0 for none.
  local function find_project(given: string): integer
    local wanted = (given:match("^%s*(.-)%s*$") or ""):lower()
    if wanted == "" then return 0 end
    for _, one in ipairs(projects()) do
      if tostring(one.id) == wanted or one.key == wanted or one.name:lower() == wanted then
        return one.id
      end
    end
    return 0
  end

  --- The session a page's path names: `/` the server's first, `/s/<id>`, `/s/<ref>` (`/s/web/2`), or a project's
  --- `/p/<id|key|name>` its meta session; a full URL's path too. Nil where it names none.
  local function session_of_path(path?: string): integer?
    local at = (path or ""):gsub("^https?://[^/]+", ""):gsub("[?#].*$", "")
    if at == "/" or at == "" then
      return if first_id() > 0 then first_id() else nil end
    end
    local digits = at:match("^/s/(%d+)$")
    if digits ~= nil then return id_of(digits) end
    local ref = at:match("^/s/([%w-]+/%d+)$")
    if ref ~= nil then return find_ref(ref) end
    local project = at:match("^/p/([^/]+)$")
    if project ~= nil then
      local name, _ = Url.unescape(project)
      local p = find_project(name or project)
      local meta = if p > 0 then meta_of(p) else 0 end
      return if meta > 0 then meta else nil end
    end
    return nil
  end

  --- Whether a page may link to session `id`: a live one, or one kept in this directory, however old.
  local function known(id: integer): boolean
    return live(id) or summary(id) ~= nil
  end

  local function pins(): {integer: boolean}
    local read = src.held
    local out: mut {integer: boolean} = {}
    if read == nil then return out end
    for id in (read(PINS) or ""):gmatch("%d+") do
      local n = math.tointeger(tonumber(id))
      if n ~= nil then out[n] = true end
    end
    return out
  end

  local function pin(id: integer, on: boolean): boolean, string
    local write = src.hold
    if write == nil then return false, "pins are not kept here" end
    local ids: mut {integer} = {}
    for n in pairs(pins()) do
      if n ~= id then ids[#ids + 1] = n end
    end
    if on then ids[#ids + 1] = id end
    table.sort(ids)
    local parts: mut {string} = {}
    for _, n in ipairs(ids) do
      parts[#parts + 1] = tostring(n)
    end
    return write(PINS, if #parts > 0 then table.concat(parts, ".") else nil end)
  end

  return {
    pins = pins,
    pin = pin,
    listed = listed,
    keys_value = keys_value,
    settings_set = settings_set,
    forget_list = forget_list,
    projects = projects,
    summary = summary,
    project_of = project_of,
    meta_of = meta_of,
    url_of = url_of,
    project_name = project_name,
    find_ref = find_ref,
    refs = refs,
    session_of_path = session_of_path,
    find_project = find_project,
    known = known,
  }
end

return Directory
