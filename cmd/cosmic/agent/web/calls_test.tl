--- The page's calls and commands ([`cmd.cosmic.agent.web.calls`]): /connect, the palette and the line, themes and
--- cookies, proposals, the balance, the OpenRouter sign-in and restart.

local Json = require("cosmic.json")
local Line = require("cmd.cosmic.agent.web.line")
local Test = require("cosmic.test")
local OpenRouter = require("cosmic.agent.openrouter")
local Serve = require("cmd.cosmic.agent.web.serve")
local type Budget = require("cosmic.agent.budget")
local Web = require("cosmic.web")
local Testing = require("cmd.cosmic.agent.web.testing")
local TOKEN = Testing.TOKEN
local ORIGIN = Testing.ORIGIN
local LIBRARY = Testing.LIBRARY
local fixture = Testing.fixture
local get = Testing.get
local signed_in = Testing.signed_in
local keeping = Testing.keeping
local connecting = Testing.connecting
local ui_post = Testing.ui_post

Test.policy{ grants = { { path = "cmd/cosmic/static/agent", letters = "r" } } }

local function test_connect_says_what_is_connected_but_never_a_value()
  local store: mut {string: string} = { ANTHROPIC_API_KEY = "sk-secret" }
  local fx = fixture(keeping(store))
  Web.with_client(fx.built.app, function(client: Web.TestClient)
    assert(connecting(client, "", { ["x-agent-ui"] = "1", origin = ORIGIN }).status == 401)
    signed_in(client)
    local res = connecting(client, "")
    assert(res.status == 200 and res.headers["hx-retarget"] == "#log" and res.headers["hx-reswap"] == "beforeend", tostring(res.status))
    assert(res.body:find("sk-secret", 1, true) == nil, res.body)
    assert(res.body:find('<p class="on"><strong>Anthropic</strong>: connected (a key is saved). <code>/connect anthropic off</code> forgets it.', 1, true) ~= nil, res.body)
    assert(res.body:find('<p class="off"><strong>OpenRouter</strong>: not connected. <a href="/ui/openrouter/start">', 1, true) ~= nil and res.body:find('href="/ui/openrouter/start"', 1, true) ~= nil, res.body)
  end)
end

local function test_models_keeps_those_that_take_tools_with_prices_a_million_tokens()
  local body = assert(Json.encode({ data = {
    { id = "openai/gpt-5", name = "GPT-5", context_length = 400000, supported_parameters = { "tools", "seed" },
      pricing = { prompt = "0.000001", completion = "0.00001" } },
    { id = "x/no-tools", name = "No", supported_parameters = { "seed" } },
    { id = "bare", name = "not maker/model" },
  } }))
  local list = assert(OpenRouter.models(body))
  assert(#list == 1)
  local one = assert(Json.object_of(list[1]))
  assert(one["id"] == "openai/gpt-5" and one["context"] == 400000 and one["prompt"] == 1 and one["completion"] == 10)
  assert(OpenRouter.models("[]") == nil)
end

local function test_a_connect_that_is_not_from_the_page_or_not_known_is_refused()
  local store: mut {string: string} = {}
  local calls = 0
  local fx = fixture(keeping(store), nil, function() calls = calls + 1 end)
  Web.with_client(fx.built.app, function(client: Web.TestClient)
    signed_in(client)
    assert(connecting(client, "anthropic sk-1", { ["x-agent-ui"] = "1", origin = "https://evil.example" }).status == 403)
    assert(connecting(client, "anthropic sk-1", { origin = ORIGIN }).status == 403)
    assert(connecting(client, "path /bin").headers["hx-retarget"] == "#notice")
    local long = connecting(client, "anthropic " .. string.rep("k", 70000))
    assert(long.headers["hx-retarget"] == "#notice" and long.body:find("one word", 1, true) ~= nil, long.body)
    assert(next(store) == nil and calls == 0)
  end)
end

local function test_the_palette_searches_on_the_server()
  local fx = fixture()
  Web.with_client(fx.built.app, function(client: Web.TestClient)
    signed_in(client)
    local all = get(client, "/ui/palette").body
    assert(all:find(">Sonnet<", 1, true) ~= nil and all:find("Settings", 1, true) ~= nil, all)
    assert(all:find("Stop the turn", 1, true) == nil and all:find("openai/gpt-5", 1, true) == nil, all)
    -- A session's first words are text; each opens at its own URL.
    assert(all:find("#2 &lt;b&gt;x&lt;/b&gt;", 1, true) ~= nil and all:find('hx-push-url="/s/4"', 1, true) ~= nil, all)
    -- "model " is the model picker: the short list, with a row for a key it lacks marked; a word
    -- searches OpenRouter's whole list.
    local picker = get(client, "/ui/palette", { query = { q = "model " } }).body
    assert(picker:find(">Opus<", 1, true) ~= nil and picker:find("openai/gpt-6-sol", 1, true) == nil, picker)
    assert(picker:find("add an OpenRouter key", 1, true) ~= nil and picker:find("openai/gpt-5", 1, true) == nil, picker)
    assert(picker:find('class="col"', 1, true) ~= nil and picker:find("Settings", 1, true) == nil, picker)
    local some = get(client, "/ui/palette", { query = { q = "model gpt" } }).body
    assert(some:find("openai/gpt-5", 1, true) ~= nil and some:find(">Sonnet<", 1, true) == nil, some)
    -- The letters a search found are bold: read the rows' text without that.
    local made = get(client, "/ui/palette", { query = { q = "model x/y" } }).body:gsub("</?b>", "")
    assert(made:find("Use model x/y", 1, true) ~= nil, made)
    assert(get(client, "/ui/palette", { query = { q = "zzzz" } }).body:find("nothing matches", 1, true) ~= nil)
  end)
end

local function test_the_line_lists_functions_then_their_values()
  local fx = fixture()
  Web.with_client(fx.built.app, function(client: Web.TestClient)
    signed_in(client)
    local fns = get(client, "/ui/line").body
    assert(fns:find('data-fill="/go "', 1, true) ~= nil and fns:find("/sessions", 1, true) ~= nil, fns)
    local go = get(client, "/ui/line", { query = { text = "go " } }).body
    assert(go:find('hx-push-url="/s/4"', 1, true) ~= nil and go:find("Effort", 1, true) == nil, go)
    local model = get(client, "/ui/line", { query = { text = "model " } }).body
    assert(model:find(">Opus<", 1, true) ~= nil and model:find("Settings", 1, true) == nil, model)
    -- /sessions and /connect print into the log: a row of yours, then their rows.
    local listed = get(client, "/ui/fn/sessions").body
    assert(listed:find('class="msg fn runs by-user"', 1, true) ~= nil and listed:find('href="/s/4"', 1, true) ~= nil, listed)
    local set = ui_post(client, "/ui/do", { cmd = "connect", arg = "" }).body
    assert(set:find('class="connections"', 1, true) ~= nil and set:find('class="msg fn runs by-user"', 1, true) ~= nil, set)
    -- Functions in a row: the one before folds into a shut "Ran 1 action" row in its place; the newest shows open.
    assert(set:find('id="fg-2" hx-swap-oob="outerHTML:#fn-1"', 1, true) ~= nil and set:find(">Ran 1 action<", 1, true) ~= nil, set)
    assert(set:find('id="fn-2" open', 1, true) ~= nil, set)
    -- The calls ran since the last prompt open the next one.
    assert(ui_post(client, "/ui/do", { cmd = "effort", arg = "high" }).status == 204)
    assert(ui_post(client, "/ui/send", { text = "hi" }).status == 204)
    local said = fx.sent[#fx.sent]!
    assert(said:find("[you ran /sessions]\\n[you ran /connect]\\n[you ran /effort high]\\nhi", 1, true) ~= nil, said)
    -- A line that names no function has no rows: the page sends it as a prompt.
    assert(get(client, "/ui/line", { query = { text = "etc/hosts is gone" } }).body == "")
  end)
end

local function test_every_function_of_the_line_is_a_command_the_server_runs()
  local fx = fixture()
  Web.with_client(fx.built.app, function(client: Web.TestClient)
    signed_in(client)
    for _, command in ipairs(Line.commands()) do
      local body = ui_post(client, "/ui/do", { cmd = command, arg = "" }).body
      assert(body:find("not a command", 1, true) == nil, command .. ": " .. body)
    end
    assert(ui_post(client, "/ui/do", { cmd = "no-such", arg = "" }).body:find("not a command", 1, true) ~= nil)
  end)
end

local function test_the_server_paints_the_theme_of_its_cookie_and_the_picker_runs_a_model()
  local fx = fixture()
  Web.with_client(fx.built.app, function(client: Web.TestClient)
    signed_in(client)
    assert(get(client, "/").body:find('data-theme="github-dark-colorblind"', 1, true) ~= nil)
    local light = get(client, "/", { headers = { cookie = "agent_theme=github-light-colorblind" } }).body
    assert(light:find('data-theme="github-light-colorblind"', 1, true) ~= nil, light)
    local picked = get(client, "/ui/palette", { query = { q = "haiku" } }).body
    local row = picked:find(">Haiku<", 1, true)
    assert(row ~= nil and picked:find("&quot;arg&quot;:&quot;haiku&quot;", 1, true) ~= nil, picked)
  end)
end

--- The page is painted with the reader's choices: language, times, clock and less motion (which sends replies whole).
local function test_the_server_paints_the_readers_prefs()
  local fx = fixture()
  Web.with_client(fx.built.app, function(client: Web.TestClient)
    signed_in(client)
    local plain = get(client, "/").body
    assert(plain:find('<html lang="en" ', 1, true) ~= nil and plain:find('data-reveal="words" data-times="off" data-clock="" data-motion=""', 1, true) ~= nil, plain)
    local mine = get(client, "/", { headers = { cookie = "agent_times=on; agent_clock=24; agent_motion=reduce; agent_tz=America/Los_Angeles",
      ["accept-language"] = "en-GB,en;q=0.8" } }).body
    assert(mine:find('<html lang="en-GB" ', 1, true) ~= nil, mine)
    assert(mine:find('data-reveal="off" data-times="on" data-clock="24" data-motion="reduce"', 1, true) ~= nil, mine)
    local odd = get(client, "/", { headers = { cookie = "agent_clock=13", ["accept-language"] = '"><script>' } }).body
    assert(odd:find('<html lang="en" ', 1, true) ~= nil and odd:find('data-clock=""', 1, true) ~= nil, odd)
    local res = ui_post(client, "/ui/do", { cmd = "clock", arg = "12" })
    assert((res.headers["set-cookie"] or ""):find("agent_clock=12", 1, true) ~= nil, tostring(res.headers["set-cookie"]))
    assert((res.headers["hx-trigger"] or ""):find('"clock":"12"', 1, true) ~= nil, tostring(res.headers["hx-trigger"]))
    assert(ui_post(client, "/ui/do", { cmd = "clock", arg = "13" }).headers["hx-retarget"] == "#notice")
  end)
end

--- /restart is the person's own ask, so it runs at once: serve's supervisor starts it again once the turns end.
local function test_restart_asks_the_supervisor_and_says_so_where_none_would()
  local asked = 0
  local onto = ""
  local fx = fixture(nil, nil, nil, nil, nil, nil, nil, function(tool?: string): string?, string
    asked = asked + 1
    onto = tool or ""
    return "the server restarts once the turns end", ""
  end)
  Web.with_client(fx.built.app, function(client: Web.TestClient)
    signed_in(client)
    local done = ui_post(client, "/ui/do", { cmd = "restart" })
    assert(asked == 1 and onto == "" and done.body:find("restarts once the turns end", 1, true) ~= nil, done.body)
    assert(ui_post(client, "/ui/do", { cmd = "restart", arg = "/work/new/cosmic" }).status == 200 and onto == "/work/new/cosmic")
    assert(ui_post(client, "/ui/do", { cmd = "restart", arg = "overlay" }).status == 200 and onto == "overlay")
    local relative = ui_post(client, "/ui/do", { cmd = "restart", arg = "o/bin/cosmic" })
    assert(relative.headers["hx-retarget"] == "#notice" and asked == 3, relative.body)
  end)
  local none = fixture()
  Web.with_client(none.built.app, function(client: Web.TestClient)
    signed_in(client)
    local refused = ui_post(client, "/ui/do", { cmd = "restart" })
    assert(refused.headers["hx-retarget"] == "#notice" and refused.body:find("--restart-file", 1, true) ~= nil, refused.body)
  end)
end

local function test_connect_saves_a_key_and_tells_no_one_it()
  local store: mut {string: string} = {}
  local calls = 0
  local fx = fixture(keeping(store), nil, function() calls = calls + 1 end)
  Web.with_client(fx.built.app, function(client: Web.TestClient)
    signed_in(client)
    local saved = connecting(client, "anthropic sk-ant-1")
    assert(saved.body:find("connected (a key is saved). New sessions use it.", 1, true) ~= nil and saved.body:find("The Anthropic key", 1, true) == nil, saved.body)
    assert(store["ANTHROPIC_API_KEY"] == "sk-ant-1" and calls == 1)
    assert(saved.body:find("sk-ant-1", 1, true) == nil, saved.body)
    local token = connecting(client, "GitHub ghp_abc")
    assert(store["GITHUB_TOKEN"] == "ghp_abc" and token.body:find("ghp_abc", 1, true) == nil, token.body)
    -- The next prompt says a key was saved, and never which.
    assert(ui_post(client, "/ui/send", { text = "hi" }).status == 204)
    local said = fx.sent[#fx.sent]!
    assert(said:find("/connect anthropic (a key was saved)", 1, true) ~= nil and said:find("sk-ant-1", 1, true) == nil, said)
    assert(said:find("ghp_abc", 1, true) == nil, said)
    local forgot = connecting(client, "anthropic off")
    assert(forgot.body:find("not connected", 1, true) ~= nil and store["ANTHROPIC_API_KEY"] == nil and calls == 3)
    -- /context shows and sets the target.
    local target = ui_post(client, "/ui/do", { cmd = "context", arg = "300,000" })
    assert(target.body:find("now 300000 tokens", 1, true) ~= nil and store["CONTEXT_TARGET"] == "300000", target.body)
    assert(ui_post(client, "/ui/do", { cmd = "context", arg = "lots" }).headers["hx-retarget"] == "#notice")
    -- /model --default and /effort --default keep the defaults of new sessions, checked as a config is.
    local model = ui_post(client, "/ui/do", { cmd = "model", arg = "--default haiku" })
    assert(model.body:find("start with model haiku", 1, true) ~= nil and store["AGENT_MODEL"] == "haiku", model.body)
    local effort = ui_post(client, "/ui/do", { cmd = "effort", arg = "--default high" })
    assert(effort.body:find("start with effort high", 1, true) ~= nil and store["AGENT_EFFORT"] == "high", effort.body)
    assert(ui_post(client, "/ui/do", { cmd = "effort", arg = "--default loud" }).headers["hx-retarget"] == "#notice")
    assert(ui_post(client, "/ui/do", { cmd = "model", arg = "--default a b<" }).headers["hx-retarget"] == "#notice")
    assert(store["AGENT_EFFORT"] == "high")
    local shown = ui_post(client, "/ui/do", { cmd = "effort", arg = "--default" })
    assert(shown.body:find("default effort is high", 1, true) ~= nil, shown.body)
    assert(ui_post(client, "/ui/do", { cmd = "model", arg = "--default reset" }).status == 200 and store["AGENT_MODEL"] == nil)
    local prefix = ui_post(client, "/ui/do", { cmd = "branch-prefix", arg = "cosmic-agent/" })
    assert(prefix.body:find("cosmic-agent/", 1, true) ~= nil and
        store["COSMIC_AGENT_BRANCH_PREFIX"] == "cosmic-agent/", prefix.body)
    assert(ui_post(client, "/ui/do", { cmd = "branch-prefix", arg = "agent//" }).headers["hx-retarget"] == "#notice")
  end)
end

local function test_the_theme_command_sets_a_cookie_that_paints_the_next_page()
  local fx = fixture()
  Web.with_client(fx.built.app, function(client: Web.TestClient)
    signed_in(client)
    local res = ui_post(client, "/ui/do", { cmd = "theme", arg = "github-light-colorblind" })
    assert(res.status == 200 and (res.headers["set-cookie"] or ""):find("agent_theme=github-light-colorblind", 1, true) ~= nil,
      tostring(res.headers["set-cookie"]))
    assert((res.headers["hx-trigger"] or ""):find("theme", 1, true) ~= nil)
    assert(ui_post(client, "/ui/do", { cmd = "theme", arg = "neon" }).headers["hx-retarget"] == "#notice")
  end)
end

--- /reveal keeps its choice in a cookie the page reads (not HttpOnly), and tells the open page at once.
local function test_the_reveal_command_sets_a_cookie_the_page_reads()
  local fx = fixture()
  Web.with_client(fx.built.app, function(client: Web.TestClient)
    signed_in(client)
    local res = ui_post(client, "/ui/do", { cmd = "reveal", arg = "off" })
    local cookie = res.headers["set-cookie"] or ""
    assert(res.status == 200 and cookie:find("agent_reveal=off", 1, true) ~= nil and cookie:find("HttpOnly", 1, true) == nil, cookie)
    assert((res.headers["hx-trigger"] or ""):find('"mode":"off"', 1, true) ~= nil, tostring(res.headers["hx-trigger"]))
    assert(ui_post(client, "/ui/do", { cmd = "reveal", arg = "maybe" }).headers["hx-retarget"] == "#notice")
    assert(get(client, "/reveal.js").status == 200)
  end)
end

--- /times keeps its choice in a cookie the page reads, and tells the open page at once.
local function test_the_times_command_sets_a_cookie_the_page_reads()
  local fx = fixture()
  Web.with_client(fx.built.app, function(client: Web.TestClient)
    signed_in(client)
    local res = ui_post(client, "/ui/do", { cmd = "times", arg = "on" })
    local cookie = res.headers["set-cookie"] or ""
    assert(res.status == 200 and cookie:find("agent_times=on", 1, true) ~= nil and cookie:find("HttpOnly", 1, true) == nil, cookie)
    assert((res.headers["hx-trigger"] or ""):find('"on":true', 1, true) ~= nil, tostring(res.headers["hx-trigger"]))
    assert(ui_post(client, "/ui/do", { cmd = "times", arg = "maybe" }).headers["hx-retarget"] == "#notice")
    assert(get(client, "/times.js").status == 200)
  end)
end

--- Approve and deny answer a proposal through the server's `decide`; a refusal shows as a notice, and a page that
--- answers none says so.
local function test_approve_and_deny_answer_a_proposal()
  local decided: mut {string} = {}
  local fx = Serve.build{
    token = TOKEN,
    port = 8765,
    library = LIBRARY,
    send = function(_line: string): boolean, string return true, "" end,
    decide = function(id: integer, approve: boolean): boolean, string
      local entry = tostring(id) .. (if approve then "+" else "-" end)
      decided[#decided + 1] = entry
      if id == 9 then return false, "session #3 is working: approve once its turn ends" end
      return true, ""
    end,
  }
  fx.feed('{"type":"session","id":7,"model":"m"}')
  Web.with_client(fx.app, function(client: Web.TestClient)
    signed_in(client)
    assert(ui_post(client, "/ui/do", { cmd = "approve", arg = "4" }).status == 204)
    assert(ui_post(client, "/ui/do", { cmd = "deny", arg = "5" }).status == 204)
    assert(table.concat(decided, ",") == "4+,5-", table.concat(decided, ","))
    local refused = ui_post(client, "/ui/do", { cmd = "approve", arg = "9" })
    assert(refused.body:find("approve once its turn ends", 1, true) ~= nil, refused.body)
    local none = ui_post(client, "/ui/do", { cmd = "approve", arg = "x" })
    assert(none.body:find("name a proposal", 1, true) ~= nil, none.body)
  end)
  local plain = Serve.build{ token = TOKEN, port = 8765, library = LIBRARY,
    send = function(_line: string): boolean, string return true, "" end }
  plain.feed('{"type":"session","id":7,"model":"m"}')
  Web.with_client(plain.app, function(client: Web.TestClient)
    signed_in(client)
    local res = ui_post(client, "/ui/do", { cmd = "approve", arg = "4" })
    assert(res.body:find("answers no proposal", 1, true) ~= nil, res.body)
  end)
end

local function test_the_balance_is_data_for_the_footer_and_there_is_no_usage_function()
  local library: Serve.Library = {
    list = LIBRARY.list, load = LIBRARY.load, settings = LIBRARY.settings, set = LIBRARY.set,
    value = function(name: string): string?
      return (if name == "CONTEXT_TARGET" then "100k" else nil end)
    end,
    usage = function(): Budget.Reading?, string
      return { provider = "openrouter", connection = "key", exposes = "", note = "", label = "k", spent = 10, limit = 40,
        left = 30, credits = 50, used = 5, balance = 45 }, ""
    end,
  }
  local fx = fixture(library)
  Web.with_client(fx.built.app, function(client: Web.TestClient)
    signed_in(client)
    assert(get(client, "/ui/fn/usage").headers["hx-retarget"] == "#notice")
    local bal = get(client, "/ui/balance").body
    assert(bal:find('<span id="st-budget" hx-swap-oob="true" title="budget: $30.00 left">', 1, true) ~= nil and
        bal:find("<span>25%</span>", 1, true) ~= nil, bal)
    assert(get(client, "/ui/line", { query = { text = "usa" } }).body:find("/usage", 1, true) == nil)
  end)
  local plain = fixture()
  Web.with_client(plain.built.app, function(client: Web.TestClient)
    signed_in(client)
    local bal = get(client, "/ui/balance").body
    assert(bal:find('<span id="st-budget" hx-swap-oob="true" title="budget: " hidden>', 1, true) ~= nil, bal)
    assert(get(client, "/ui/fn/usage").headers["hx-retarget"] == "#notice")
  end)
end

local function test_openrouter_sign_in_sends_the_browser_with_a_challenge()
  local store: mut {string: string} = {}
  local fx = fixture(keeping(store))
  Web.with_client(fx.built.app, function(client: Web.TestClient)
    signed_in(client)
    local shown = connecting(client, "openrouter").body
    assert(shown:find('href="/ui/openrouter/start"', 1, true) ~= nil, shown)
    local went = get(client, "/ui/openrouter/start")
    assert(went.status == 302, tostring(went.status))
    local location = went.headers["location"] or ""
    assert(location:find("^https://openrouter%.ai/auth%?") ~= nil, location)
    assert(location:find("code_challenge_method=S256", 1, true) ~= nil and location:find("callback_url=", 1, true) ~= nil, location)
    assert(location:find("%%2Fopenrouter%%2Fcallback") ~= nil, location)
  end)
end

local function test_openrouter_callback_takes_no_code_it_did_not_ask_for()
  local store: mut {string: string} = {}
  local fx = fixture(keeping(store))
  Web.with_client(fx.built.app, function(client: Web.TestClient)
    signed_in(client)
    local back = get(client, "/openrouter/callback?code=theirs")
    assert(back.status == 400 and back.body:find("no OpenRouter sign-in waits", 1, true) ~= nil, back.body)
    assert(store["OPENROUTER_API_KEY"] == nil)
  end)
end

local function test_an_openrouter_sign_in_outlasts_a_restart()
  -- The verifier is held by the library (settings.db), so a server built afresh takes the callback.
  local store: mut {string: string} = {}
  local held: mut {string: string} = {}
  local base = keeping(store)
  local library: Serve.Library = { list = base.list, load = base.load, settings = base.settings, set = base.set,
    held = function(name: string): string? return held[name] end,
    hold = function(name: string, value?: string): boolean, string
      if value == nil then held[name] = nil else held[name] = value end
      return true, ""
    end }
  Web.with_client(fixture(library).built.app, function(client: Web.TestClient)
    signed_in(client)
    assert(get(client, "/ui/openrouter/start").status == 302)
  end)
  local text = assert(held["openrouter-verifier"])
  assert(text:find('"verifier"', 1, true) ~= nil and text:find('"until"', 1, true) ~= nil, text)
  Web.with_client(fixture(library).built.app, function(client: Web.TestClient)
    signed_in(client)
    -- No network here: the exchange fails, but it is tried, so the verifier was found; it is let go either way.
    local back = get(client, "/openrouter/callback")
    assert(back.status == 400 and back.body:find("sent no code", 1, true) ~= nil, back.body)
    assert(held["openrouter-verifier"] == nil)
    local again = get(client, "/openrouter/callback?code=c")
    assert(again.status == 400 and again.body:find("no OpenRouter sign-in waits", 1, true) ~= nil, again.body)
  end)
end

local function test_the_line_completes_connect_and_never_shows_a_token()
  local fx = fixture()
  Web.with_client(fx.built.app, function(client: Web.TestClient)
    signed_in(client)
    local all = get(client, "/ui/line", { query = { text = "connect " } }).body
    assert(all:find("/connect github", 1, true) ~= nil and all:find("/connect openrouter", 1, true) ~= nil and
        all:find("/connect anthropic", 1, true) ~= nil, all)
    local some = get(client, "/ui/line", { query = { text = "connect git" } }).body
    assert(some:find("/connect github", 1, true) ~= nil and some:find("/connect anthropic", 1, true) == nil, some)
    local token = get(client, "/ui/line", { query = { text = "connect github ghp_secret" } }).body
    assert(token:find("save this token", 1, true) ~= nil, token)
    -- The token is nowhere in the row: it carries "<secret>", which the page fills from the line as it posts.
    assert(token:find("ghp_secret", 1, true) == nil and token:find("&lt;secret&gt;", 1, true) ~= nil, token)
  end)
end
