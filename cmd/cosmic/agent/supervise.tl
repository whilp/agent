--- `cosmic agent serve --supervise`: keeps serve up, as a container's first process. It starts serve from the release
--- `live` (serve --releases), starts it again when it exits, and points `live` back at `previous` when a release
--- fails: serve exits with an error, or starts more than 3 times in 60 s. A rollback is taken once: if the release it
--- went back to fails too before it has run 60 s, it keeps that one and retries it, waiting 30 s, then twice as long
--- each time up to 5 min, rather than flip between two broken releases. A clean exit, or a run of 60 s or more,
--- resets this. SIGTERM or SIGINT is passed to serve, which ends its turns and exits; then this exits 0. With
--- `--tailscaled <dir>` it also keeps the container's tailscaled up, so `--reach tailnet` finds a node.

local Child = require("cosmic.child")
local Clock = require("cosmic.clock")
local Env = require("cosmic.env")
local Fs = require("cosmic.fs")
local Proc = require("cosmic.proc")
local Signal = require("cosmic.signal")
local sys = require("cosmic.sys")
local Testing = require("cosmic.internal.testing")

local record Supervise
  --- What the supervisor remembers across starts.
  record State
    --- The times (s) of the starts in the last minute.
    mut starts: mut {integer}
    --- Whether the release running now is one it rolled back to.
    mut rolled: boolean
    --- How long (s) the next retry of a release that failed after a rollback waits.
    mut backoff: integer
  end
  --- What to do after serve exits: start it again (at once, or after `wait` s), having rolled back first or not.
  record Step
    rollback: boolean
    wait: integer
    note: string
  end
  --- What the supervisor runs: serve's command line, the releases it starts from, and where it says what it does.
  record Setup
    --- serve's words after the program: `agent serve ...` with no `--supervise`.
    args: {string}
    --- The releases directory, whose `live` is the program; nil runs this program.
    releases?: string
    --- With --tailscaled: the directory of the container's own tailscaled (`bin/tailscaled`, its `state`), which runs
    --- in userspace networking beside serve, at its usual socket, and outlives serve's restarts.
    tailscaled?: string
    --- The socket tailscaled serves at, where [`cosmic.tailscale`] looks (/run/tailscale/tailscaled.sock) by default.
    socket?: string
    --- With --user: the user and group serve runs as. The supervisor then runs as root (a container's first
    --- process): it unmasks /proc for cosmic's sandbox, makes `own` the user's, keeps tailscaled as root, and starts
    --- serve as the user, with no capabilities and no_new_privs.
    user?: integer
    group?: integer
    --- Directories made for the user before serve starts (the directory of --socket).
    own?: {string}
    --- For tests: how many times serve is started before the supervisor stops; nil for no end.
    rounds?: integer
    say: function(line: string)
  end
end

local type State = Supervise.State
local type Step = Supervise.Step

local WINDOW <const> = 60
local MOST_STARTS <const> = 3
local FIRST_BACKOFF <const> = 30
local LONGEST_BACKOFF <const> = 300

function Supervise.state(): State
  return { starts = {}, rolled = false, backoff = FIRST_BACKOFF }
end

--- Notes a start at `now` (s): true where it makes more than 3 in 60 s, which counts as a failure, and the count
--- starts again.
function Supervise.started(s: State, now: integer): boolean
  local kept: mut {integer} = {}
  for _, t in ipairs(s.starts) do
    if now - t < WINDOW then kept[#kept + 1] = t end
  end
  kept[#kept + 1] = now
  s.starts = kept
  if #kept > MOST_STARTS then
    s.starts = {}
    return true
  end
  return false
end

--- After a failure: roll back once; after a rollback, retry what runs, waiting longer each time.
function Supervise.failed(s: State, why: string): Step
  if s.rolled then
    local wait = s.backoff
    s.backoff = math.min(s.backoff * 2, LONGEST_BACKOFF)
    return { rollback = false, wait = wait, note = why .. ", after a rollback: not flipping back; retrying in " ..
        tostring(wait) .. " s" }
  end
  return { rollback = true, wait = 0, note = why .. ": rolling back" }
end

--- After serve ran `ran` s and exited with `code` (or was ended by `signal`): what to do next.
function Supervise.exited(s: State, code: integer, signal: integer, ran: integer): Step
  if ran >= WINDOW then
    s.rolled, s.backoff = false, FIRST_BACKOFF
  end
  -- 0: a restart serve asked for (its restart file, an approved restart); 143 or SIGTERM: ended from outside.
  if code == 0 or code == 143 or signal == 15 then
    s.rolled, s.backoff = false, FIRST_BACKOFF
    return { rollback = false, wait = 0, note = "serve exited " .. tostring(code) .. ": starting it again" }
  end
  s.starts = {}
  local said = if signal ~= 0 then "signal " .. tostring(signal) else tostring(code) end
  return Supervise.failed(s, "serve exited " .. said)
end

--- Points `live` under `dir` at `previous` and `previous` at what `live` was, each link by a rename: "" or why not.
function Supervise.rollback(dir: string): string
  local live, _ = Fs.readlink(dir .. "/live")
  local old, _ = Fs.readlink(dir .. "/previous")
  if live == nil then return "no live release" end
  if old == nil or old == live then return "no previous release other than " .. live end
  local there, _ = Fs.status(old)
  if there == nil or not there.exists then return "the previous release " .. old .. " is gone" end
  local function point(name: string, target: string): string
    local staged = dir .. "/" .. name .. ".new"
    local _, _ = Fs.remove(staged)
    local linked, link_why = Fs.symlink(target, staged)
    if linked == nil then return tostring(link_why) end
    local moved, move_why = Fs.rename(staged, dir .. "/" .. name)
    if moved == nil then return tostring(move_why) end
    return ""
  end
  local why = point("live", old)
  if why ~= "" then return "the live link: " .. why end
  why = point("previous", live)
  if why ~= "" then return "the previous link: " .. why end
  return ""
end

--- What the link at `path` names, or `path` where it is no link.
local function named(path: string): string
  local target, _ = Fs.readlink(path)
  return target or path
end

--- Sleeps `seconds`, ending early on a signal the guard caught: whether one was.
local function rest(guard: Signal.Guard, seconds: integer): boolean
  local deadline = Clock.monotonic_ns() + Clock.seconds(seconds)
  while Clock.monotonic_ns() < deadline do
    if guard:cancelled() ~= 0 then return true end
    local _, _ = Clock.sleep(Clock.ms(100))
  end
  return guard:cancelled() ~= 0
end

--- The masks a container runtime puts over /proc and /sys, which keep cosmic's sandbox from mounting a /proc of its
--- own: what a root supervisor unmounts before it drops to the user.
local MASKS <const>: {string} = { "/proc/keys", "/proc/timer_list", "/proc/bus", "/proc/fs", "/proc/irq", "/proc/sys",
  "/sys/firmware" }

--- As root: unmounts the masks, and makes each of `own` a directory of `user` alone. "" or why not.
function Supervise.prepare(user: integer, group: integer, own: {string}, say: function(string)): string
  if sys.getuid() ~= 0 then
    return "--user is for a supervisor that runs as root (a container's first process); this one runs as " ..
      tostring(sys.getuid())
  end
  local MNT_DETACH <const> = 2
  for _, path in ipairs(MASKS) do
    local ok, why, errno = Testing.umount2(path, MNT_DETACH)
    -- EINVAL: no mask there; ENOENT: no such path.
    if not ok and errno ~= sys.EINVAL and errno ~= sys.ENOENT then
      say("supervise: " .. path .. " stays masked: " .. why)
    end
  end
  for _, dir in ipairs(own) do
    -- Its parents as anyone may pass through (a fresh container has no /run), the directory itself the user's alone.
    local up, up_why = Fs.mkdirs(Fs.dirname(dir), tonumber("755", 8))
    if up == nil then return dir .. ": " .. tostring(up_why) end
    local made, made_why = Fs.mkdirs(dir, tonumber("700", 8))
    if made == nil then return dir .. ": " .. tostring(made_why) end
    local owned, owned_why = sys.chown(dir, user, group)
    if not owned then return dir .. ": " .. tostring(owned_why) end
  end
  return ""
end

--- The socket tailscaled serves its API at, where [`cosmic.tailscale`] looks for it.
local TAILSCALED_SOCKET <const> = "/run/tailscale/tailscaled.sock"

--- Starts the tailscaled of `dir`, its output to `<dir>/tailscaled.log`, and waits up to 10 s for its socket.
local function start_tailscaled(dir: string, socket: string, say: function(string)): Child.Handle?
  local made, made_why = Fs.mkdirs(Fs.dirname(socket), tonumber("755", 8))
  if made == nil then
    say("supervise: no tailscaled: " .. tostring(made_why))
    return nil
  end
  local log, log_why = Fs.open_write(dir .. "/tailscaled.log", tonumber("600", 8))
  if log == nil then say("supervise: tailscaled logs nowhere: " .. tostring(log_why)) end
  local argv = { dir .. "/bin/tailscaled", "--tun=userspace-networking", "--statedir=" .. dir .. "/state",
    "--socket=" .. socket }
  local options: Child.Options = if log ~= nil then { timeout_ns = Child.FOREVER, stdout = log, stderr = "stdout" }
    else { timeout_ns = Child.FOREVER, stdout = "null", stderr = "null" } end
  local ts, why = Child.start(argv, options)
  if log ~= nil then local _, _ = Fs.close(log) end
  if ts == nil then
    say("supervise: tailscaled did not start: " .. tostring(why))
    return nil
  end
  say("supervise: tailscaled started (" .. dir .. ")")
  local deadline = Clock.monotonic_ns() + Clock.seconds(10)
  while Clock.monotonic_ns() < deadline do
    local there, _ = Fs.status(socket)
    if there ~= nil and there.exists then break end
    local _, _ = Clock.sleep(Clock.ms(100))
  end
  return ts
end

function Supervise.main(setup: Supervise.Setup): integer
  local say = setup.say
  local guard, guard_why = Signal.guard()
  if guard == nil then
    say("supervise: signals cannot be held: " .. tostring(guard_why))
    return 1
  end
  local own, _ = Proc.executable()
  local s = Supervise.state()
  local dir = setup.releases
  local user, group = setup.user, setup.group
  local credentials: Child.Credentials? = nil
  if user ~= nil then
    local why = Supervise.prepare(user, group or user, setup.own or {}, say)
    if why ~= "" then
      say("supervise: " .. why)
      local _, _ = guard:close()
      return 1
    end
    credentials = { user = user, group = group or user }
  else
    -- Already the user (a container run as it): serve's directories are made all the same, its own already.
    for _, mine in ipairs(setup.own or {}) do
      local up, up_why = Fs.mkdirs(Fs.dirname(mine), tonumber("755", 8))
      local made, made_why = Fs.mkdirs(mine, tonumber("700", 8))
      if up == nil or made == nil then
        say("supervise: " .. mine .. ": " .. tostring(if up == nil then up_why else made_why end))
        local _, _ = guard:close()
        return 1
      end
    end
  end
  local ts_dir = setup.tailscaled
  local ts: Child.Handle? = if ts_dir ~= nil then start_tailscaled(ts_dir, setup.socket or TAILSCALED_SOCKET, say) else nil end
  --- Starts tailscaled again where it has ended.
  local function keep_tailscaled()
    if ts_dir == nil then return end
    local running = ts
    if running ~= nil then
      local status, _ = running:try_wait()
      if status == nil or not status.finished then return end
      say("supervise: tailscaled ended; starting it again")
    end
    ts = start_tailscaled(ts_dir, setup.socket or TAILSCALED_SOCKET, say)
  end
  local round = 0
  while true do
    round = round + 1
    local rounds = setup.rounds
    if rounds ~= nil and round > rounds then break end
    if Supervise.started(s, Clock.now_ns() // 1000000000) then
      local step = Supervise.failed(s, "more than " .. tostring(MOST_STARTS) .. " starts in " .. tostring(WINDOW) .. " s")
      say("supervise: " .. step.note)
      if step.rollback and dir ~= nil then
        local why = Supervise.rollback(dir)
        if why == "" then s.rolled = true else say("supervise: no rollback: " .. why) end
      end
      if step.wait > 0 and rest(guard, step.wait) then break end
    end
    local program = if dir ~= nil then dir .. "/live" else own or "cosmic" end
    say("supervise: starting " .. named(program))
    local argv: mut {string} = { program }
    for _, word in ipairs(setup.args) do
      argv[#argv + 1] = word
    end
    local began = Clock.monotonic_ns()
    -- The supervisor's own cache of cores, where a root supervisor is given one (COSMIC_PORTABLE_CACHE): the launcher
    -- takes a cache only of its own user, and serve, as the user, keeps its own in its HOME.
    local env = Env.all()
    env["COSMIC_PORTABLE_CACHE"] = nil
    local child, start_why = Child.start(argv, { timeout_ns = Child.FOREVER, credentials = credentials, env = env })
    local code, signal = 1, 0
    local stopping = false
    if child == nil then
      say("supervise: serve did not start: " .. tostring(start_why))
    else
      -- Polled, not waited on: a wait the guard ends would end serve at once, where serve should end its turns first.
      while true do
        if guard:take() ~= 0 and not stopping then
          stopping = true
          say("supervise: stopping serve")
          local _, _ = child:stop()
        end
        local status, status_why = child:try_wait()
        if status == nil then
          say("supervise: serve could not be watched: " .. tostring(status_why))
          break
        end
        local result = status.result
        if status.finished and result ~= nil then
          code, signal = result.code or 1, result.signal or 0
          break
        end
        keep_tailscaled()
        local _, _ = Clock.sleep(Clock.ms(100))
      end
    end
    if stopping or guard:cancelled() ~= 0 then
      say("supervise: serve ended; stopping")
      break
    end
    local step = Supervise.exited(s, code, signal, (Clock.monotonic_ns() - began) // 1000000000)
    say("supervise: " .. step.note)
    if step.rollback then
      if dir == nil then
        say("supervise: no releases to roll back to (serve --releases): starting the same program in 30 s")
        if rest(guard, 30) then break end
      else
        local why = Supervise.rollback(dir)
        if why == "" then
          s.rolled = true
          say("supervise: rolled back to " .. named(dir .. "/live"))
        else
          say("supervise: no rollback (" .. why .. "): retrying in 30 s")
          if rest(guard, 30) then break end
        end
      end
    end
    if step.wait > 0 and rest(guard, step.wait) then break end
    local _, _ = Clock.sleep(Clock.ms(200))
  end
  local running = ts
  if running ~= nil then
    local _, _ = running:stop()
    local _, _ = running:wait(Clock.seconds(10))
  end
  local _, _ = guard:close()
  return 0
end

return Supervise
