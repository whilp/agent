--- The account's routes: the budget the composer bar shows, and the OpenRouter and GitHub sign-ins. Each answers
--- through what the server lends it ([`Account.Deps`]); serve adds them to its routes.

local Clock = require("cosmic.clock")
local Json = require("cosmic.json")
local OpenrouterAuth = require("cosmic.openrouter_auth")
local Url = require("cosmic.url")
local Usage = require("cosmic.agent.web.usage")
local View = require("cosmic.agent.web.view")
local Web = require("cosmic.web")

local record Account
  --- The GitHub sign-in by the device flow ([`cosmic.github_device`]): the token is kept in settings.db and never
  --- reaches the page.
  record GithubSignIn
    --- Where things stand; `fresh` asks GitHub again in place of a recent answer.
    state: function(fresh?: boolean): View.GithubState
    --- Starts a sign-in: a code to show, or nil and why.
    start: function(): View.GithubState?, string
    --- Asks GitHub once whether the code was entered (no more often than it allows): where things stand, or nil
    --- and why (the code expired, say).
    poll: function(): View.GithubState?, string
    --- Signs out, or ends a sign-in that waits: true, or false and why.
    logout: function(): boolean, string
  end

  --- What the server lends the routes.
  record Deps
    --- The budget, where it can be read; the GitHub sign-in, where the server offers one.
    usage?: function(): Usage.Info?, string
    github?: Account.GithubSignIn
    --- Keeps a setting (the OpenRouter key), and tells the server its settings changed.
    set: function(name: string, value?: string): boolean, string
    changed?: function()
    --- Where OpenRouter sends the browser back to (this server's public origin).
    back: string
    --- Keeps the OpenRouter sign-in that waits (nil lets it go), and reads it.
    hold: function(value?: string): boolean, string
    held: function(): string?
    --- The server's own helpers, as serve has them.
    from_page: function(req: Web.Request): boolean
    not_from_page: function(what: string): Web.Response
    ui_fail: function(why: string): Web.Response
    ui_html: function(body: string): Web.Response
  end
end

--- The routes, over `d`.
function Account.routes(d: Account.Deps): {Web.Route}
  local github, set, back = d.github, d.set, d.back
  local openrouter_hold, openrouter_held = d.hold, d.held
  local from_page, not_from_page, ui_fail, ui_html = d.from_page, d.not_from_page, d.ui_fail, d.ui_html

  --- The settings' GitHub part as it stands (`st`, else asked afresh), with why where `st` is nil.
  local function ui_github(st: View.GithubState?, why?: string): Web.Response
    local sign_in = github
    if sign_in == nil then return ui_fail("this server offers no GitHub sign-in") end
    local shown = st or sign_in.state()
    return ui_html(View.github(shown, if st == nil then why else nil end))
  end

  return {
    Web.get("/ui/balance", function(_req: Web.Request): Web.Response
      -- The composer bar's short form: empty where it is not known (no key, no network), so the bar shows nothing.
      local read = d.usage
      local info: Usage.Info? = nil
      if read ~= nil then
        local got, _ = read()
        info = got
      end
      local budget = if info ~= nil then Usage.percent(info) else nil end
      local left = if info ~= nil then Usage.short(info) else nil end
      -- The budget indicator, out of band; the context and the cache come with the session's header.
      return ui_html(View.budget(budget, left))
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
      local changed = d.changed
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
        local changed = d.changed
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
