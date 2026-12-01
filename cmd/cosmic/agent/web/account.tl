--- The account's routes: the budget the composer bar shows, and the OpenRouter and GitHub sign-ins. Each answers
--- from the server's state ([`cmd.cosmic.agent.web.server`]); serve adds them to its routes.

local Clock = require("cosmic.clock")
local Html = require("cosmic.html")
local Json = require("cosmic.json")
local OpenrouterAuth = require("cosmic.openrouter_auth")
local Url = require("cosmic.url")
local type Budget = require("cosmic.agent.budget")
local Usage = require("cmd.cosmic.agent.web.usage")
local View = require("cmd.cosmic.agent.web.view")
local ListView = require("cmd.cosmic.agent.web.view.lists")
local Web = require("cosmic.web")
local Request = require("cmd.cosmic.agent.web.request")
local Server = require("cmd.cosmic.agent.web.server")
local type Types = require("cmd.cosmic.agent.web.types")

local record Account
  --- The GitHub sign-in by the device flow ([`Types.GithubSignIn`]).
  type GithubSignIn = Types.GithubSignIn
end

--- Where an OpenRouter sign-in that waits for the browser to come back is held (its PKCE verifier and when it ends):
--- the library's, so a restart before the callback loses nothing.
local OPENROUTER_HELD <const> = "openrouter-verifier"

--- The routes of server `s`.
function Account.routes(s: Server): {Web.Route}
  local lib = s.options.library
  local github, set, back = lib.github, lib.set, s.public or s.origin_name
  local ui_fail, ui_html, not_from_page = Request.fail, Request.html, Request.not_from_page
  local function from_page(req: Web.Request): boolean return Request.from_page(s, req) end
  -- Where the library keeps nothing, the sign-in that waits lasts as long as the server; it is never sent to the page.
  local kept_here: string? = nil
  local function openrouter_hold(value?: string): boolean, string
    local hold = lib.hold
    if hold ~= nil then
      kept_here = nil
      return hold(OPENROUTER_HELD, value)
    end
    kept_here = value
    return true, ""
  end
  local function openrouter_held(): string?
    local held = lib.held
    if held ~= nil then return held(OPENROUTER_HELD) end
    return kept_here
  end

  --- The settings' GitHub part as it stands (`st`, else asked afresh), with why where `st` is nil.
  local function ui_github(st: View.GithubState?, why?: string): Web.Response
    local sign_in = github
    if sign_in == nil then return ui_fail("this server offers no GitHub sign-in") end
    local shown = st or sign_in.state()
    return ui_html(Html.raw(ListView.github(shown, if st == nil then why else nil end)))
  end

  return {
    Web.get("/ui/balance", function(_req: Web.Request): Web.Response
      -- The composer bar's short form: empty where it is not known (no key, no network), so the bar shows nothing.
      local read = lib.usage
      local info: Budget.Reading? = nil
      if read ~= nil then
        local got, _ = read()
        info = got
      end
      local budget = if info ~= nil then Usage.percent(info) else nil end
      local left = if info ~= nil then Usage.short(info) else nil end
      -- The budget indicator, out of band; the context and the cache come with the session's header.
      return ui_html(Html.raw(View.budget(budget, left)))
    end),
    Web.get("/ui/openrouter/start", function(_req: Web.Request): Web.Response
      -- A sign-in: the browser goes to OpenRouter, which sends it back to /openrouter/callback with a code.
      local verifier, why = OpenrouterAuth.verifier()
      if verifier == nil then
        return Web.text("OpenRouter: " .. tostring(why) .. "\n", { status = 500 })
      end
      local text, ebad = Json.encode({ verifier = verifier, ["until"] = Clock.now_ns() // Clock.seconds(1) + 600 })
      if text == nil then
        return Web.text("OpenRouter: " .. tostring(ebad) .. "\n", { status = 500 })
      end
      local ok, hold_why = openrouter_hold(text)
      if not ok then
        return Web.text("OpenRouter: the sign-in is not kept: " .. hold_why .. "\n", { status = 500 })
      end
      return Web.redirect(OpenrouterAuth.url(back .. "/openrouter/callback", verifier), { status = 302 })
    end),
    Web.get("/openrouter/callback", function(req: Web.Request): Web.Response
      local query, _ = req:query()
      local code = if query ~= nil then Url.query_first(query, "code") else nil end
      local waits = openrouter_held()
      local _, _ = openrouter_hold(nil)
      local object = if waits ~= nil then Json.decode_object(waits) else nil end
      local verifier = if object ~= nil then Json.string_of(object["verifier"]) else nil end
      local ends = if object ~= nil then Json.integer_of(object["until"]) else nil end
      -- A code this server did not ask for (or one that came late) is not traded: the verifier is what proves it.
      if verifier == nil or ends == nil or Clock.now_ns() // Clock.seconds(1) > ends then
        return Web.text("no OpenRouter sign-in waits here: start one again with /connect openrouter\n", { status = 400 })
      end
      if code == nil or code == "" then
        return Web.text("OpenRouter sent no code\n", { status = 400 })
      end
      local key, why = OpenrouterAuth.exchange(code, verifier, { timeout_ns = Clock.seconds(30) })
      if key == nil then return Web.text(tostring(why) .. "\n", { status = 502 }) end
      local ok, set_why = set("OPENROUTER_API_KEY", key)
      if not ok then
        return Web.text("the key is not kept: " .. set_why .. "\n", { status = 500 })
      end
      local changed = s.options.changed
      if changed ~= nil then changed() end
      return Web.redirect("/")
    end),
    Web.post("/ui/github/start", function(req: Web.Request): Web.Response
      if not from_page(req) then return not_from_page("a GitHub sign-in") end
      local sign_in = github
      if sign_in == nil then return ui_fail("this server offers no GitHub sign-in") end
      local st, why = sign_in.start()
      return ui_github(st, why)
    end),
    Web.post("/ui/github/poll", function(req: Web.Request): Web.Response
      if not from_page(req) then return not_from_page("a GitHub sign-in") end
      local sign_in = github
      if sign_in == nil then return ui_fail("this server offers no GitHub sign-in") end
      local st, why = sign_in.poll()
      if st ~= nil and st.state == "in" then
        local changed = s.options.changed
        if changed ~= nil then changed() end
      end
      return ui_github(st, why)
    end),
    Web.post("/ui/github/check", function(req: Web.Request): Web.Response
      if not from_page(req) then return not_from_page("a GitHub check") end
      local sign_in = github
      if sign_in == nil then return ui_fail("this server offers no GitHub sign-in") end
      return ui_github(sign_in.state(true))
    end),
    Web.post("/ui/github/logout", function(req: Web.Request): Web.Response
      if not from_page(req) then return not_from_page("a GitHub sign-out") end
      local sign_in = github
      if sign_in == nil then return ui_fail("this server offers no GitHub sign-in") end
      local ok, why = sign_in.logout()
      return ui_github(nil, if ok then "Signed out." else why end)
    end),
  }
end

return Account
