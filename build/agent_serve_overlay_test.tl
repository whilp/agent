--- `/restart overlay` end to end ([`cmd.cosmic.agent.web.serve`]): serve, run from a
--- checkout with a changed .tl file, compiles the change (`cosmic --overlay`) and
--- starts itself again on it in place, keeping its pid; the page's rows then show
--- the change, with no rebuild. A module of its own, since it starts the tool (a
--- program and loopback), which the page's other tests do not.

local Child = require("cosmic.child")
local Clock = require("cosmic.clock")
local Fs = require("cosmic.fs")
local Http = require("cosmic.http")
local Stream = require("cosmic.stream")
local Test = require("cosmic.test")

Test.policy{ profiles = { "cosmic", "system" }, env = { "PATH" }, loopback = { "127.0.0.1" },
  grants = { { path = "o/bin", letters = "rx" }, { path = "cmd/cosmic/agent/web/line.tl", letters = "r" },
    { path = "build/dispatch.tl", letters = "r" } } }

local PORT <const> = 39853
local ORIGIN <const> = "http://127.0.0.1:" .. tostring(PORT)

--- A request to serve, as the page sends it, with no redirect followed.
local function request(method: string, target: string, headers: {string: string}, body?: string): Http.Body?, string
  local got, why = Http.request(method, ORIGIN .. target, { headers = headers, body = body, follow = false,
    timeout_ns = Clock.seconds(60) })
  return got, tostring(why)
end

--- Waits until `ready` answers true, up to `seconds`.
local function until_true(seconds: integer, ready: function(): boolean): boolean
  local deadline = Clock.monotonic_ns() + Clock.seconds(seconds)
  while Clock.monotonic_ns() < deadline do
    if ready() then return true end
    local _, _ = Clock.sleep(Clock.ms(50))
  end
  return false
end

local function test_restart_overlay_runs_the_checkouts_change_in_place(tmp: string)
  -- A checkout of one changed file: the overlay leaves every module the checkout has no file of to the tool.
  local mark = "(v" .. tostring(Clock.monotonic_ns()) .. ")"
  local line = assert(Fs.read("cmd/cosmic/agent/web/line.tl"))
  local edited, n = line:gsub("restart the server once the turns end\"", "restart the server once the turns end " .. mark .. "\"")
  assert(n == 1, "line.tl says how /restart restarts")
  assert(Fs.mkdirs(tmp .. "/build"))
  assert(Fs.mkdirs(tmp .. "/cmd/cosmic/agent/web"))
  -- The file that marks a checkout, as the tool has it.
  assert(Fs.write(tmp .. "/build/dispatch.tl", assert(Fs.read("build/dispatch.tl"))))
  local env = Test.environment()
  env["HOME"] = tmp
  env["ANTHROPIC_API_KEY"] = "sk-test"
  local started = Test.cosmic({ "agent", "serve", "--port", tostring(PORT), "--sandbox", "off",
    "--restart-file", tmp .. "/reload" }, { env = env, cwd = tmp, stdout = "stream", stderr = "stdout",
      timeout_ns = Clock.seconds(240) })
  local child = assert(Child.start(started.argv, started.options))
  local output = assert(child.stdout_stream)
  local seen: mut {string} = {}
  --- Serve's lines up to the first that has `wanted`, or all of them where it ends first.
  local function read_until(wanted: string): boolean
    for got in Stream.lines(output):each() do
      seen[#seen + 1] = got
      if got:find(wanted, 1, true) ~= nil then return true end
    end
    return false
  end
  local function said(): string
    local _, _ = child:stop()
    local _ = read_until("\0")
    local _, _ = child:wait(Clock.seconds(5))
    return table.concat(seen, "\n")
  end
  -- The sign-in URL serve prints, and the cookie it signs in with.
  if not read_until("serve: open ") then error("serve opens: " .. said()) end
  local url = assert((seen[#seen] or ""):match("(http://%S+)"), table.concat(seen, "\n"))
  local target = url:match("^http://[^/]+(/.*)$") or ""
  local login, login_why = request("GET", target, {})
  if login == nil then error(url .. ": " .. login_why .. "\n" .. said()) end
  local signed = login
  local cookie = (signed.headers["set-cookie"] or ""):match("^([^;]+)")
  assert(signed.status == 303 or signed.status == 302, "login: " .. tostring(signed.status))
  assert(cookie ~= nil, "a sign-in cookie")
  local headers: {string: string} = { ["cookie"] = cookie, ["x-agent-ui"] = "1", ["origin"] = ORIGIN }
  local function rows(): string
    local got, _ = request("GET", "/ui/line?text=res", headers)
    return if got ~= nil and got.status == 200 then got.body else "" end
  end
  local before = rows()
  assert(before:find("once the turns end", 1, true) ~= nil and before:find(mark, 1, true) == nil, before)
  assert(Fs.write(tmp .. "/cmd/cosmic/agent/web/line.tl", edited))
  -- The person's own /restart overlay runs at once: serve checks the change loads, then starts again on it.
  local asked = Clock.monotonic_ns()
  local done = assert(request("POST", "/ui/do", headers, "cmd=restart&arg=overlay"))
  assert(done.status == 200 and done.body:find("overlay: 1 changed", 1, true) ~= nil, done.body)
  local shown = until_true(60, function(): boolean return rows():find(mark, 1, true) ~= nil end)
  local took = (Clock.monotonic_ns() - asked) // 1000000
  if not shown then error("the rows show the change: " .. said()) end
  -- In place: the process that started is the one serving, so a supervisor sees no restart.
  local status = assert(child:try_wait())
  assert(not status.finished, "serve keeps its pid")
  local log = said()
  assert(log:find("restart requested in place (overlay)", 1, true) ~= nil, log)
  assert(took < 30000, "the change shows " .. tostring(took) .. " ms after the ask")
end
