--- What serve reads of a request, and how it answers the page: whether the request came from the page and who sent
--- it, which live session it is for, the reader's zone and theme, and the answers htmx takes (a fragment, a notice, a
--- move to another session). Each takes the server's state ([`cmd.cosmic.agent.web.server`]) where it needs it.

local Cookies = require("cosmic.web.cookies")
local Html = require("cosmic.html")
local Htmx = require("cosmic.web.htmx")
local Lane = require("cmd.cosmic.agent.web.lane")
local Server = require("cmd.cosmic.agent.web.server")
local Time = require("cosmic.time")
local Url = require("cosmic.url")
local View = require("cmd.cosmic.agent.web.view")
local ListView = require("cmd.cosmic.agent.web.view.lists")
local Web = require("cosmic.web")

local id_of = Lane.id_of

local record Request
  --- The longest form the page posts.
  MAX_FORM: integer
end

Request.MAX_FORM = 256 * 1024

--- An HTML fragment, never cached.
function Request.html(body: Html.SafeHtml): Web.Response
  return Web.html(body, { headers = { ["cache-control"] = "no-store" } })
end

--- A fragment of the markup a log keeps as text (its events, and pages and folds cut from them: [`cmd.cosmic.agent.web.paging`]),
--- which the views drew before it was kept; never cached.
function Request.kept(body: string): Web.Response
  return Request.html(Html.trust(body))
end

--- An error as a notice in the page's #notice, which htmx swaps in place of the target.
function Request.fail(why: string): Web.Response
  local res = Request.html(View.notice(why))
  local ok, _ = Htmx.apply(res, { retarget = "#notice", reswap = "innerHTML" })
  if not ok then return Web.text(why .. "\n", { status = 422 }) end
  return res
end

--- The answer to a command or setting that did not come from the page (`what` names it).
function Request.not_from_page(what: string): Web.Response
  return Web.text(what .. " comes from the page\n", { status = 403 })
end

--- The page's time zone, from its agent_tz cookie (times.js sets it to the device's zone name): nil where it has
--- none or names no zone the binary carries, which is UTC.
function Request.zone(req: Web.Request): Time.Zone?
  local name = Cookies.parse(req:header("cookie"))["agent_tz"]
  if name == nil or name == "" or #name > 64 then return nil end
  local zone, _ = Time.zone(name)
  return zone
end

--- The page's theme, from its cookie (the browser's choice, not the server's).
function Request.theme(req: Web.Request): string
  return ListView.theme(Cookies.parse(req:header("cookie"))["agent_theme"])
end

--- The form a request posts, or nil where it is none or too long.
function Request.form(req: Web.Request): Url.Query?
  local body, _ = req:text()
  if body == nil or #body > Request.MAX_FORM then return nil end
  local form, _ = Url.decode_query(body)
  return form
end

--- Whether a request came from the page: its own header, from one of the server's origins.
function Request.from_page(s: Server, req: Web.Request): boolean
  if req:header("x-agent-ui") ~= "1" then return false end
  local from = req:header("origin")
  return from ~= nil and (from == s.origin or from == s.origin_name or from == s.public)
end

--- The session a request names: its `x-agent-session` header, else its `s` query; nil where it names none.
function Request.named_session(req: Web.Request): string?
  local given = req:header("x-agent-session")
  if given == nil then
    local query, _ = req:query()
    if query ~= nil then given = Url.query_first(query, "s") end
  end
  return given
end

--- The live session a request is for: the one it names, else its page's (an htmx request names its page's address),
--- else the meta session's. Nil where it names one that is not live.
function Request.lane_of(s: Server, req: Web.Request): Lane?
  local root = s.root
  local given = Request.named_session(req)
  if given == nil then
    local current = req:header("hx-current-url")
    local at = if current ~= nil then s.directory.session_of_path(current) else nil end
    if at ~= nil and at ~= root.facts.session then return Server.live(s, at) or root end
    return root
  end
  if given == "" then return root end
  local n = id_of(given)
  if n == nil then return nil end
  if n == root.facts.session then return root end
  return Server.live(s, n)
end

--- The session a request's page shows: the id of its URL (`/s/<id>`, as htmx's HX-Current-URL names it), else
--- `lane`'s.
function Request.viewing(s: Server, req: Web.Request, lane: Lane): integer
  local current = req:header("hx-current-url")
  if current == nil then return lane.facts.session end
  return s.directory.session_of_path(current) or lane.facts.session
end

--- The project of the session a request's page shows.
function Request.project(s: Server, req: Web.Request): integer
  return s.directory.project_of(Request.viewing(s, req, Request.lane_of(s, req) or s.root))
end

--- Sends the page to `url`: a redirect, or for htmx a whole load (HX-Redirect). To a session's page ("/",
--- "/s/<ref>") htmx goes in place (HX-Location): it swaps in that page's #view, whose new event stream brings the
--- session's log (and wakes one asleep), and loads none of the page's files again.
function Request.go_to(s: Server, req: Web.Request, url: string): Web.Response
  local seen = Htmx.request(req)
  local n = if url ~= "/" then s.directory.session_of_path(url) else nil end
  if seen.active and not seen.boosted and (url == "/" or (n ~= nil and s.directory.known(n))) then
    local res = Web.empty(200)
    local ok, bad = Htmx.apply(res, { location = { path = url, target = "#view", select = "#view", swap = "outerHTML" } })
    if not ok then return Request.fail(tostring(bad)) end
    return res
  end
  local res, bad = Htmx.redirect_to(req, url)
  if res == nil then return Request.fail(tostring(bad)) end
  return res
end

return Request
