--- A live session as the page's server holds it (a lane): what it is, how its log is drawn, the events kept for a
--- page that loads late, and how to talk to it. The first lane is the root session, which the command line started;
--- each other is a child. Serve makes and feeds them; its calls ([`cosmic.agent.web.calls`]) and routes read them.

local Sse = require("cosmic.web.sse")
local Web = require("cosmic.web")
local type Facts = require("cosmic.agent.web.facts")
local type View = require("cosmic.agent.web.view")

local record Lane
  --- The events kept for a page that loads late: the newest, at most `Serve.KEPT` of them and `Serve.KEPT_BYTES` of
  --- their data.
  record Kept
    events: mut {Sse.Event}
    sizes: mut {integer}
    mut total: integer
  end

  --- What the session is (its id, model, totals, whether a turn is on), from its events.
  mut facts: Facts
  --- How its log is drawn, of its facts.
  mut view: View.State
  --- Its events, kept for a page that loads late.
  mut kept: Lane.Kept
  mut seq: integer
  topic: string
  send: function(line: string): boolean, string
  mut ended: boolean
  parent: integer
  task: string
  --- What the session is called ([`Sessions.rename`]): "" for no name.
  mut name: string
  close?: function()
  --- When the page last sent a prompt, when the turn began, and whether its first words came (monotonic ns; 0 for none).
  mut sent_at: integer
  mut turn_at: integer
  mut first: boolean
  --- The calls the page ran in this session since its last prompt ("/model haiku"): the next prompt opens with
  --- them, a "[you ran ...]" line each, so the session sees what was done on the page.
  mut ran: mut {string}
  --- The request that ran the newest of them, and that call: a function row the same request prints shows it, so
  --- the next prompt does not show it again ([`View.fn_add`]).
  mut ran_req?: Web.Request
  mut ran_call: string
  --- What a page that loads afresh is shown first ("Context cleared."): "" for nothing.
  mut intro: string
  --- How many of the session's messages are saved, as of the line being fed; how many of them a page that loads
  --- afresh is drawn from the saved session (the lane's kept events hold what came after); and the live log's
  --- open group then, which the saved messages' last group is drawn as (0 for none).
  mut saved: integer
  mut cut: integer
  mut cut_open: integer
end

--- A session's id in `text` (digits only), or nil.
function Lane.id_of(text?: string): integer?
  if text == nil or text:match("^%d+$") == nil then return nil end
  return math.tointeger(tonumber(text))
end

return Lane
