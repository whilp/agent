--- What `cosmic agent serve` reads and keeps ([`Serve.Library`]): the kept sessions (sessions.db,
--- [`cosmic.agent.sessions`]), the settings (settings.db, [`cosmic.agent.settings`]), and two answers of OpenRouter's.
---
--- Each database is opened once and kept open for the life of the server: WAL lets the rpc children write beside
--- it, and an open runs the migrations, which a read need not run again. A call that fails lets its handle go, so the
--- next call opens it afresh. The list of sessions, the projects and which settings are set are kept for a moment
--- ([`Library.FRESH_NS`]): the page asks for them several times a request; a change made here drops them at once.
--- @public

local Clock = require("cosmic.clock")
local Fs = require("cosmic.fs")
local Http = require("cosmic.http")
local Json = require("cosmic.json")
local Auth = require("cosmic.agent.auth")
local Config = require("cosmic.agent.config")
local OpenRouter = require("cosmic.agent.openrouter")
local Sessions = require("cosmic.agent.sessions")
local Settings = require("cosmic.agent.settings")
local Sqlite = require("cosmic.sqlite")
local Serve = require("cmd.cosmic.agent.web.serve")
local Usage = require("cmd.cosmic.agent.web.usage")

local record Library
  --- What [`Library.new`] takes.
  record Options
    --- Opens sessions.db: a handle, or nil and why.
    sessions: function(): Sqlite.Handle?, string
    --- The path of settings.db, or nil and why.
    settings: function(): string?, string
    --- The directory whose sessions are listed.
    here: string
    --- The environment, with the settings standing in for what it does not set.
    env: function(): function(name: string): string?
    --- The GitHub sign-in, as [`Serve.Library`] has it.
    github?: Serve.GithubSignIn
  end
  --- How long a list read is kept.
  FRESH_NS: integer
  --- The most sessions the list holds; [`Serve.Library.summary`] reads an older one by its id.
  LISTED: integer
  new: function(options: Library.Options): Serve.Library
end

Library.FRESH_NS = 1500 * 1000 * 1000
Library.LISTED = 50

function Library.new(o: Library.Options): Serve.Library
  local sessions_db: Sqlite.Handle? = nil
  local settings_db: Sqlite.Handle? = nil

  --- sessions.db, opened where it is not open yet.
  local function store(): Sqlite.Handle?, string
    local db = sessions_db
    if db ~= nil then return db, "" end
    local opened, why = o.sessions()
    if opened == nil then return nil, why end
    sessions_db = opened
    return opened, ""
  end
  --- settings.db, opened where it is not open yet.
  local function kept(): Sqlite.Handle?, string
    local db = settings_db
    if db ~= nil then return db, "" end
    local path, why = o.settings()
    if path == nil then return nil, why end
    local opened, open_why = Settings.open(path)
    if opened == nil then return nil, open_why end
    settings_db = opened
    return opened, ""
  end
  --- A call failed: its handle goes, and the next call opens the file afresh.
  local function drop_store()
    local db = sessions_db
    sessions_db = nil
    if db ~= nil then local _, _ = db:close() end
  end
  local function drop_kept()
    local db = settings_db
    settings_db = nil
    if db ~= nil then local _, _ = db:close() end
  end

  -- What is kept for a moment, and when it was read (monotonic ns; -1 for never).
  local listed: {Sessions.Summary} = {}
  local listed_at = -1
  local projects: {Sessions.Project} = {}
  local projects_at = -1
  local set: {string: boolean} = {}
  local set_at = -1
  local function fresh(at: integer): boolean
    return at >= 0 and Clock.monotonic_ns() - at <= Library.FRESH_NS
  end
  --- A change made here: what is kept is read again.
  local function changed() listed_at, projects_at, set_at = -1, -1, -1 end

  --- Runs `f` on sessions.db: what it answers; on a failure, nil and why, and the handle goes.
  local function read<T>(f: function(db: Sqlite.Handle): (T?, string)): T?, string
    local db, why = store()
    if db == nil then return nil, why end
    local got, got_why = f(db)
    if got == nil then
      if got_why ~= "" then drop_store() end
      return nil, got_why
    end
    return got, ""
  end
  --- Runs `f` on sessions.db, which it changes: true, or false and why.
  local function write(f: function(db: Sqlite.Handle): (boolean, string)): boolean, string
    local db, why = store()
    if db == nil then return false, why end
    local ok, ok_why = f(db)
    changed()
    if not ok then
      drop_store()
      return false, ok_why
    end
    return true, ""
  end
  --- Runs `f` on sessions.db, which it changes: what it made, or nil and why.
  local function make(f: function(db: Sqlite.Handle): (integer?, string)): integer?, string
    local db, why = store()
    if db == nil then return nil, why end
    local made, made_why = f(db)
    changed()
    if made == nil then
      drop_store()
      return nil, made_why
    end
    return made, ""
  end

  local function list(): {Sessions.Summary}?, string
    if fresh(listed_at) then return listed, "" end
    local got, why = read(function(db: Sqlite.Handle): {Sessions.Summary}?, string
      return Sessions.list(db, o.here, Library.LISTED)
    end)
    if got == nil then return nil, why end
    listed, listed_at = got, Clock.monotonic_ns()
    return got, ""
  end

  local models_kept: {Json.Value}? = nil
  local models_at = 0
  local usage_kept: Usage.Info? = nil
  local usage_at = 0

  return {
    github = o.github,
    list = list,
    forget = changed,
    summary = function(id: integer): Sessions.Summary?, string
      local all, _ = list()
      for _, one in ipairs(all or {}) do
        if one.id == id then return one, "" end
      end
      return read(function(db: Sqlite.Handle): Sessions.Summary?, string
        return Sessions.summary(db, o.here, id)
      end)
    end,
    find_ref = function(ref: string): integer?, string
      local all, _ = list()
      for _, one in ipairs(all or {}) do
        if one.ref == ref then return one.id, "" end
      end
      return read(function(db: Sqlite.Handle): integer?, string
        return Sessions.find_ref(db, ref)
      end)
    end,
    meta = function(project: integer): integer?, string
      return read(function(db: Sqlite.Handle): integer?, string
        return Sessions.meta(db, o.here, project)
      end)
    end,
    projects = function(): {Sessions.Project}?, string
      if fresh(projects_at) then return projects, "" end
      local got, why = read(function(db: Sqlite.Handle): {Sessions.Project}?, string
        return Sessions.projects(db, o.here)
      end)
      if got == nil then return nil, why end
      projects, projects_at = got, Clock.monotonic_ns()
      return got, ""
    end,
    new_project = function(name: string): integer?, string
      return make(function(db: Sqlite.Handle): integer?, string
        return Sessions.new_project(db, name, Clock.now_ns() // Clock.seconds(1))
      end)
    end,
    archive = function(id: integer, on: boolean): boolean, string
      return write(function(db: Sqlite.Handle): boolean, string
        return Sessions.archive(db, id, on)
      end)
    end,
    rename = function(id: integer, name: string): boolean, string
      return write(function(db: Sqlite.Handle): boolean, string
        return Sessions.rename(db, id, name)
      end)
    end,
    fork = function(id: integer, keep: integer, model: string, parent: integer): integer?, string
      return make(function(db: Sqlite.Handle): integer?, string
        return Sessions.fork(db, id, o.here, model, Clock.now_ns() // Clock.seconds(1), keep, if parent ~= 0 then parent else nil end)
      end)
    end,
    load = function(id: integer): Sessions.Loaded?, string
      return read(function(db: Sqlite.Handle): Sessions.Loaded?, string
        return Sessions.load(db, id)
      end)
    end,
    config = function(id: integer): Config.Settings?, string
      return read(function(db: Sqlite.Handle): Config.Settings?, string
        return Sessions.config(db, id)
      end)
    end,
    proposal = function(id: integer): Sessions.Proposal?, string
      return read(function(db: Sqlite.Handle): Sessions.Proposal?, string
        return Sessions.proposal(db, id)
      end)
    end,
    proposals = function(status?: string): {Sessions.Proposal}?, string
      return read(function(db: Sqlite.Handle): {Sessions.Proposal}?, string
        return Sessions.proposals(db, status)
      end)
    end,
    resolve = function(id: integer, status: string, note: string): boolean, string
      return write(function(db: Sqlite.Handle): boolean, string
        return Sessions.resolve(db, id, status, note)
      end)
    end,
    set_config = function(id: integer, config: Config.Settings): boolean, string
      return write(function(db: Sqlite.Handle): boolean, string
        return Sessions.set_config(db, id, config)
      end)
    end,
    settings = function(): {string: boolean}?, string
      if fresh(set_at) then return set, "" end
      local db, why = kept()
      if db == nil then return nil, why end
      local out: mut {string: boolean} = {}
      for name in pairs(Settings.NAMES) do
        local value, _ = Settings.get(db, name)
        out[name] = value ~= nil
      end
      set, set_at = out, Clock.monotonic_ns()
      return out, ""
    end,
    models = function(): {Json.Value}?, string
      -- OpenRouter's list is public (no key), and the same for a while: it is asked for once in ten minutes.
      if models_kept ~= nil and Clock.now_ns() - models_at < Clock.minutes(10) then
        return models_kept, ""
      end
      local reply, why = Http.request("GET", Auth.OPENROUTER .. "/v1/models?supported_parameters=tools",
        { timeout_ns = Clock.seconds(30) })
      if reply == nil then return nil, "OpenRouter: " .. tostring(why) end
      if reply.status ~= 200 then return nil, "OpenRouter: HTTP " .. tostring(reply.status) end
      local got, bad = OpenRouter.models(reply.body)
      if got == nil then return nil, "OpenRouter: " .. bad end
      models_kept, models_at = got, Clock.now_ns()
      return got, ""
    end,
    value = function(name: string): string?
      return o.env()(name)
    end,
    usage = function(): Usage.Info?, string
      -- The numbers change as turns run, but the page asks often: one answer is kept for a minute.
      if usage_kept ~= nil and Clock.now_ns() - usage_at < Clock.minutes(1) then
        return usage_kept, ""
      end
      local env = o.env()
      local key = env("OPENROUTER_API_KEY")
      if key == nil or key == "" then
        return nil, "no OpenRouter key: set OPENROUTER_API_KEY with /connect openrouter <key>"
      end
      local base = OpenRouter.base_url(env)
      local info, why = Usage.read(function(path: string): string?, string
        local reply, bad = Http.request("GET", base .. path,
          { timeout_ns = Clock.seconds(15), headers = { authorization = "Bearer " .. key } })
        if reply == nil then return nil, tostring(bad) end
        -- A refusal still carries OpenRouter's own words (an error object): the parser reads them.
        if reply.status ~= 200 and #reply.body == 0 then
          return nil, "HTTP " .. tostring(reply.status)
        end
        return reply.body, ""
      end)
      if info == nil then return nil, why end
      usage_kept, usage_at = info, Clock.now_ns()
      return info, ""
    end,
    held = function(name: string): string?
      local path, _ = o.settings()
      if path == nil or Fs.status(path) == nil then return nil end
      local db, _ = kept()
      if db == nil then return nil end
      local text, _ = Settings.kept(db, name)
      return text
    end,
    hold = function(name: string, value?: string): boolean, string
      local db, why = kept()
      if db == nil then return false, why end
      local ok, keep_why = Settings.keep(db, name, value)
      if not ok then
        drop_kept()
        return false, keep_why
      end
      return true, ""
    end,
    set = function(name: string, value?: string): boolean, string
      local db, why = kept()
      if db == nil then return false, why end
      local ok, set_why = Settings.set(db, name, value)
      changed()
      if not ok then
        drop_kept()
        return false, set_why
      end
      return true, ""
    end,
  }
end

return Library
