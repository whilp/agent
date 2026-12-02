--- One session's requests to the model: its messages kept, the request sent and counted, the session warmed, and
--- its title asked for.

local Audio = require("cosmic.agent.audio")
local Clock = require("cosmic.clock")
local Http = require("cosmic.http")
local Json = require("cosmic.json")
local Provider = require("cosmic.agent.provider")
local Sandbox = require("cosmic.sandbox")
local Sessions = require("cosmic.agent.sessions")
local Streamed = require("cosmic.agent.stream")
local Tools = require("cosmic.agent.tools")
local Types = require("cosmic.agent.types")

local record Request
end

local MAX_TOKENS <const> = 32000

--- What an error says, where even its tostring raises.
function Request.told(err: any): string
  local ran, text = pcall(tostring, err)
  if ran then return text end
  return "an error that cannot be shown"
end

--- Tells `s`'s `on` of `event`, where it has one; an error it raises is
--- kept as `on_failed`, the first only, and the agent goes on.
function Request.tell(s: Types.Session, event: Types.Event)
  local on = s.on
  if on == nil then return end
  local ran, err = pcall(on, event)
  if not ran and s.on_failed == nil then s.on_failed = Request.told(err) end
end

--- What `layers` hold stacked ([`Sandbox.intersect`]), and "": nil for no sandbox where `layers` is nil; nil and why
--- for no layer, or layers that do not join.
local function joined(layers?: {Sandbox.Policy}): Sandbox.Policy?, string
  if layers == nil then return nil, "" end
  if #layers == 0 then return nil, "the sandbox has no layer: give nil for none" end
--- What the next request of `s` is made from: its conversation up to `upto` messages (all where nil), and `stream`.
local function input_of(s: Types.Session, upto?: integer): Provider.Input

local function headers(s: Types.Session): {string: string}?, string
--- Headers, as JSON, less any that may hold a credential.
local function kept_headers(h: {string: string}): string

local function count_of(v?: Json.Value): integer?
--- Opens a request with Http.open.
local function open(url: string, opts: Http.OpenOptions): Types.Reply?, string
