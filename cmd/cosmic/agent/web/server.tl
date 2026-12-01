--- The state of one `cosmic agent serve`: its live sessions (lanes) and the event hub they publish on, the pages
--- connected to it, who may sign in and from where, and the kept sessions as it names them. [`Server.new`] makes it
--- once; the modules serve is made of take it as their first argument, in place of a closure over it.

local Codec = require("cosmic.codec")
local Directory = require("cmd.cosmic.agent.web.directory")
local Facts = require("cmd.cosmic.agent.web.facts")
local Json = require("cosmic.json")
local Lane = require("cmd.cosmic.agent.web.lane")
local Log = require("cmd.cosmic.agent.web.log")
local Pictures = require("cmd.cosmic.agent.web.pictures")
local Rand = require("cosmic.rand")
local Sse = require("cosmic.web.sse")
local Url = require("cosmic.url")
local Usage = require("cmd.cosmic.agent.web.usage")
local View = require("cmd.cosmic.agent.web.view")
local type Assets = require("cosmic.web.assets")
local Events = require("cmd.cosmic.agent.web.events")
local type Types = require("cmd.cosmic.agent.web.types")

local record Server
  options: Types.Options
  --- The events of every lane and page, by topic ("ui", "ui:<n>", "page:<id>").
  hub: Sse.Hub
  --- The sign-in cookie: its name (by port, so two servers on one machine keep apart) and its value.
  cookie: string
  sid: string
  --- The origins a page of this server's sends from: loopback by number and by name, and the public one where given.
  origin: string
  origin_name: string
  public?: string
  --- Whether the public origin is https, so cookies are sent over https only.
  secure: boolean
  --- The live sessions, the first of them (the meta session) first.
  lanes: mut {Lane}
  root: Lane
  --- How many lanes were made: each lane's topic is its own number, never reused, as an ended child leaves `lanes`.
  mut made: integer
  --- The kept sessions as this server names and finds them ([`cmd.cosmic.agent.web.directory`]).
  directory: Directory
  --- Where the server's events and the page's are kept; nil for none.
  store?: Events.Store
  --- The page's files.
  files: Assets.Source
  --- The pages connected now, by id (/ui/events gives each its own), and the lane each shows; the newest remembered.
  pages: mut {string: Lane}
  page_order: mut {string}
  --- The page's pictures ([`cmd.cosmic.agent.web.pictures`]).
  pics: Pictures.Store
  --- When the reader last read each session (Unix seconds, by its id as text), and what they opened or shut by hand
  --- ([`View.opened`]), the newest last: kept in settings.db (Library.hold), so a reload, another device and a
  --- restart know them.
  reads: mut {string: Json.Value}
  open_order: mut {string}
end

--- The most events the hub replays to a page, and the longest event sent whole ([`Serve.KEPT`], [`Serve.MAX_EVENT`]).
local KEPT <const> = 2000
local MAX_EVENT <const> = 1024 * 1024

--- A new random text: 24 bytes as base64url.
function Server.random_text(): string
  return Codec.base64url(assert(Rand.entropy(24)))
end

--- A JSON object the server keeps as `name` (Library.held), read once: empty where none is kept.
function Server.held_object(options: Types.Options, name: string): mut {string: Json.Value}
  local held = options.library.held
  local text = if held ~= nil then held(name) else nil end
  if text == nil then return {} end
  local object, _ = Json.decode_object(text)
  local out: mut {string: Json.Value} = {}
  for k, v in pairs(object or {}) do
    out[k] = v
  end
  return out
end

--- Keeps `object` as `name` (Library.hold), where the library keeps anything.
function Server.hold_object(s: Server, name: string, object: {string: Json.Value})
  local hold = s.options.library.hold
  if hold == nil then return end
  local text, _ = Json.encode(object)
  if text ~= nil then local _, _ = hold(name, text) end
end

--- The session length to aim for (the CONTEXT_TARGET setting), which a lane's composer bar measures the context by.
function Server.context_target(s: Server): integer
  local value = s.options.library.value
  return Usage.target(if value ~= nil then value("CONTEXT_TARGET") else nil end)
end

--- A lane, the `made`th, whose commands go to `send`: with the context target the setting says now.
local function make_lane(made: integer, options: Types.Options, send: function(line: string): boolean, string, parent: integer,
                         task: string, close?: function()): Lane
  local facts = Facts.new()
  local value = options.library.value
  facts.target = Usage.target(if value ~= nil then value("CONTEXT_TARGET") else nil end)
  return { facts = facts, view = View.new(facts), log = Log.new(), seq = 0,
    topic = if made == 1 then "ui" else "ui:" .. tostring(made) end, send = send, ended = false,
    parent = parent, task = task, name = "", close = close, sent_at = 0, turn_at = 0, first = false, ran = {}, ran_call = "", intro = "",
    saved = 0, cut = 0, cut_open = 0 }
end

--- Adds a live session but the meta session, whose commands go to `send`: its lane.
function Server.add_lane(s: Server, send: function(line: string): boolean, string, parent: integer, task: string, close?: function()): Lane
  s.made = s.made + 1
  local lane = make_lane(s.made, s.options, send, parent, task, close)
  s.lanes[#s.lanes + 1] = lane
  return lane
end

--- Live session `n`'s lane, or nil where it is not live.
function Server.live(s: Server, n: integer): Lane?
  if n <= 0 then return nil end
  for _, lane in ipairs(s.lanes) do
    if lane.facts.session == n then return lane end
  end
  return nil
end

--- The state of a server of `options`, its page's files read from `files`: the meta session's lane made, no page yet.
function Server.new(options: Types.Options, files: Assets.Source): Server
  local public = options.origin
  local secure = false
  if public ~= nil then
    local parts = assert(Url.parse(public))
    secure = parts.scheme == "https"
  end
  local root = make_lane(1, options, options.send, 0, "")
  local lanes: mut {Lane} = { root }
  local lib = options.library
  local directory = Directory.new({ list = lib.list, summary = lib.summary, find_ref = lib.find_ref, meta = lib.meta,
    forget = lib.forget, settings = lib.settings, value = lib.value, projects = lib.projects },
    function(): integer return root.facts.session end,
    function(id: integer): boolean
      for _, lane in ipairs(lanes) do
        if lane.facts.session == id then return true end
      end
      return false
    end,
    function(what: string, why: string)
      Events.note(options.events, "error", "directory", nil, nil, { what = what, why = why })
    end)
  -- What the reader opened and shut, as it was kept: into View.opened, which draws boxes so.
  local open_order: mut {string} = {}
  local was_open = Server.held_object(options, "ui_open")
  local by = Json.object_of(was_open["open"]) or {}
  local into: mut {string: boolean} = {}
  for _, one in ipairs(Json.array_of(was_open["order"]) or {}) do
    if one is string and by[one] is boolean then
      open_order[#open_order + 1] = one
      into[one] = by[one] == true
    end
  end
  View.opened = into
  return {
    options = options,
    hub = Sse.new_hub{ replay = KEPT, queue = KEPT, max_event_bytes = MAX_EVENT },
    cookie = "agent_serve_" .. tostring(options.port),
    sid = options.sid or Server.random_text(),
    origin = "http://127.0.0.1:" .. tostring(options.port),
    origin_name = "http://localhost:" .. tostring(options.port),
    public = public, secure = secure,
    lanes = lanes, root = root, made = 1,
    directory = directory, store = options.events, files = files,
    pages = {}, page_order = {}, pics = Pictures.new(), reads = Server.held_object(options, "ui_read"), open_order = open_order,
  }
end

return Server
