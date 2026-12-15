--- `cosmic agent`: a small coding agent, after pi. Claude, through the
--- Messages API, with one tool, run, which checks and runs snippets in
--- the cosmic environment: they read, write and edit files, run programs
--- where --commands lets them, and query what it has kept, held to a
--- sandbox. `cosmic agent worker` is the process that runs the snippets
--- ([`cmd.cosmic.agent.worker`], checking them with [`build.check`]); the agent starts it. [`cosmic.agent`] runs the loop; this reads the
--- command line, opens the sessions database and writes what the model
--- says.
---
--- `cosmic agent ask [prompt...]` runs one prompt to the end: the words
--- given, else all of standard input. `chat` takes a prompt a line, in
--- one conversation, until `/exit` or the end of standard input. `resume`
--- finishes the turn a run left unfinished. ask and chat go on with the
--- newest session here unless `--new`; `--fork` goes on in a copy of
--- one. `rpc` runs one session for
--- another program. `sessions` lists the newest sessions in the working
--- directory, `prompt` prints the system prompt the model reads (then the
--- working directory, which follows it past its cache mark), and
--- `policy` the sandbox the tools would run under (`policy clear-home`
--- empties the commands' kept home).
---
--- A snippet of the run tool may call MCP servers through the agent
--- ([`cosmic.agent.host`]): those of the config `--mcp` names, else of
--- `~/.config/cosmic/mcp.json` (`$XDG_CONFIG_HOME/cosmic/mcp.json`)
--- where it is there ([`cosmic.agent.mcp`] holds its form). Each server
--- runs sandboxed unless its config says not, starts at its first call,
--- and ends with the session. The tools cannot reach that directory, so
--- no tool chooses what a later session starts.
---
--- On Linux ask, chat, resume and rpc run the session itself held: the
--- agent starts itself again in a sandbox of its own (`cosmic docs
--- cosmic.agent.policy`'s Policy.session) that has what its tools and its
--- MCP servers are granted, its sessions and cache, the instructions
--- files and configs it reads, the API's host and the servers' at a
--- url, and nothing else. A terminal reaches it through a pty of its own
--- (as `cosmic sandbox` relays one), signals are passed on to it, and a
--- standard stream that is a file is copied through. With --sandbox off
--- it runs unheld, with your user's rights, as its tools do; with an MCP
--- server that runs unsandboxed too, and says so on standard error. A
--- host that cannot hold it (no user namespaces) refuses the session.
---
--- The turn's answer goes to standard output. Each tool call, and what
--- the model says on the way, go to standard error. `ask --json` and `rpc` print events instead, one JSON
--- object a line, each after what it tells of is kept (but a delta):
---
---     {"type":"session","id":7}            the session (rpc adds
---                                          "unfinished", true or false)
---     {"type":"message","message":{...}}   a message joined the
---                                          conversation, as the API
---                                          takes it: a prompt, a reply,
---                                          or tool results
---     {"type":"delta","text":"...","index":0}   a piece of the model's
---                                          words as they arrive, before
---                                          the message that holds them;
---                                          index is its content block.
---                                          A failed stream ends the turn
---                                          after its pieces: drop them
---     {"type":"tool","name":"run","input":{...}}   a tool call starts
---     {"type":"result","name":"run","is_error":false}   it ended
---     {"type":"request","request":{...}}   a request ended: its model,
---                                          status, ms, tokens and cost
---     {"type":"end","ok":true}             the turn ended; when ok is
---                                          false, "error" says why
---     {"type":"error","error":"..."}       a command was refused
---     {"type":"spawn","id":9,"task":"..."} rpc --children or --root: a
---                                          snippet made session 9 (Host.session_start);
---                                          the reader runs it (serve does)
---     {"type":"tell","id":9,"from":7,"text":"..."}  rpc --children or --root:
---                                          a prompt for session 9
---                                          (Host.session_send)
---     {"type":"name","id":7,"name":"..."}  rpc --children or --root: this
---                                          session named itself (Host.session_rename)
---
--- rpc reads commands, one JSON object a line, until standard input ends:
---
---     {"type":"prompt","text":"..."}       runs a turn
---     {"type":"steer","text":"..."}        during a turn: goes to the
---                                          model after the tool running,
---                                          and skips the calls after it
---     {"type":"follow_up","text":"..."}    during a turn: runs after it
---     {"type":"abort"}                     stops the turn at the next
---                                          step (SIGINT stops a tool or
---                                          a request at once)
---     {"type":"resume"}                    finishes an unfinished turn
---     {"type":"clear"}                     between turns: empties the
---                                          context ([`Sessions.clear`]);
---                                          answered by {"type":"cleared",
---                                          "id":7,"into":12}
---
--- Between turns, steer and follow_up run as prompts.
---
--- Like `cosmic json` it prints no summary: its standard output is the
--- model's words, or the events. Exit 0 is ok, 1 an ask or resume turn
--- that failed or a database it could not open (chat and rpc go on past a
--- failed turn, and say why on standard error or in its end event), 2 a command line it refuses or a session
--- it cannot start (no credential, no such session). Complaints go to
--- standard error as `cosmic: agent: ...`. It is a bare verb, and it gives the subcommands what only the build
--- carries: the formatter ([`build.fix`]) and the checker the worker runs ([`build.check`]).

local Attach = require("cmd.cosmic.agent.attach")
local Base = require("cmd.cosmic.agent.base")
local Bridge = require("cmd.cosmic.agent.bridge")
local Exec = require("cmd.cosmic.agent.exec")
local ExecAgents = require("cmd.cosmic.agent.exec_agents")
local Kinds = require("cmd.cosmic.agent.chat_kinds")
local type SnippetWorker = require("cmd.cosmic.agent.worker")
local Assets = require("cosmic.web.assets")
local Clock = require("cosmic.clock")
local Flags = require("cosmic.flags")
local Fs = require("cosmic.fs")
local Hash = require("cosmic.hash")
local Json = require("cosmic.json")
local Policy = require("cosmic.agent.policy")
local Login = require("cmd.cosmic.agent.login")
local Held = require("cmd.cosmic.agent.held")
local Defaults = require("cmd.cosmic.agent.defaults")
local Herdr = require("cmd.cosmic.agent.herdr")
local Term = require("cmd.cosmic.agent.term")
local HerdrView = require("cmd.cosmic.agent.herdr_view")
local Rpc = require("cmd.cosmic.agent.rpc")
local ServeCli = require("cmd.cosmic.agent.serve")
local Session = require("cmd.cosmic.agent.session")
local Sessions = require("cosmic.agent.sessions")
local CosmicChat = require("cmd.cosmic.agent.cosmic_chat")
local Live = require("cmd.cosmic.agent.live")
local Verb = require("cmd.cosmic.help.agent")
local verb_spec = require("cmd.cosmic.verb_spec")

--- The `cosmic agent` verb: `run` is what [`cmd/cosmic/dispatch.tl`] calls.
local record Cli
  --- The verb's registration: see cmd/cosmic/verb_spec.tl.
  mut spec: verb_spec.Spec
  type Hold = Base.Hold
  type Io = Base.Io
end

local type Run = Base.Run
local REFUSED = Base.REFUSED
local complainer = Base.complainer
local subcommands = Verb.subcommands or {}

-- The commands, as an error or the verb list names them: "ask, bridge, ... or worker" (each kind's own among them),
-- leaving out bridge's old name.
local function commands(): string
  local names: mut {string} = {}
  for name, _ in pairs(subcommands) do
    if name ~= "claude" then names[#names + 1] = name end
  end
  table.sort(names)
  return table.concat(names, ", ", 1, #names - 1) .. " or " .. (names[#names] or "")
end
local standard = Base.standard
local ask = Session.ask
local chat = CosmicChat.run
local resume = Session.resume
local rpc = Rpc.rpc
local sessions = Rpc.sessions
local show = Rpc.show
local prompt = Rpc.prompt
local policy = Rpc.policy
local worker = Rpc.worker
local SESSIONS = Held.SESSIONS
local held = Held.held
local serve = ServeCli.serve

--- Links herdr-app's `home` ([`Attach.LINK`]) to the chats' copies under `data` ([`Attach.FOLDER`]): herdr draws a
--- mod's images only from its own home, and follows links out of it, so the mod can show an image (image(asset)).
local function link_files(home: string, data: string)
  local dir = data .. "/agent/" .. Attach.FOLDER
  local there = Fs.status(home)
  local link = home .. "/" .. Attach.LINK
  if there ~= nil and there.exists and Fs.readlink(link) == nil then
    local _, _ = Fs.mkdirs(dir, 0x1c0)
    local _, _ = Fs.symlink(dir, link)
  end
end

--- Puts cosmic's herdr kit ([`Herdr.kit`]) and its + menu entry in herdr-app's home ([`Herdr.install`]): 0, or 1
--- where it could not; each file written, or left as the person's, is said unless `quiet` (a chat's own install at
--- its start, which leaves a newer kit alone).
local function herdr_install(r: Run, quiet: boolean): integer
  local home = Herdr.app_home(r.io.env)
  local data, data_why = Fs.data_dir("cosmic", { environment = r.environment })
  if home == nil or data == nil then
    r.complain("herdr: " .. (if home == nil then "no home directory" else tostring(data_why) end))
    return Base.FAILED
  end
  local carried = Assets.under(Assets.embedded(), "herdr/")
  local found, _ = carried:get("main.js")
  local source = if found ~= nil then carried else Assets.directory("cmd/cosmic/static/herdr") end
  local views = Herdr.views_dir(data)
  local program = Base.tool_program()
  local files, why = Herdr.kit(source, views, program)
  if files == nil then
    r.complain("herdr: the kit: " .. why)
    return Base.FAILED
  end
  link_files(home, data)
  local done = Herdr.install(home, files, Herdr.programs(program), function(path: string): string?
    local text, _ = Fs.read(path)
    return text
  end, function(path: string, text: string): boolean
    local made, _ = Fs.mkdirs(Fs.dirname(path))
    if not made then return false end
    local wrote, _ = Fs.write(path, text)
    return wrote == true
  end, quiet)
  -- Files an older kit wrote and this one has not (the variable Plex Sans): gone, unless changed since.
  for _, path in ipairs(Herdr.GONE) do
    local at = home .. "/" .. path
    local text, _ = Fs.read(at)
    if text ~= nil and Herdr.ours(home, path, text, function(p: string): string?
      local t, _ = Fs.read(p)
      return t
    end) then
      local _, _ = Fs.remove(at)
    end
  end
  if not quiet then
    for _, path in ipairs(done.written) do
      r.io.out("wrote " .. home .. "/" .. path)
    end
    for _, path in ipairs(done.left) do
      r.io.out("left " .. home .. "/" .. path .. " (changed since cosmic wrote it)")
    end
    if done.keys_absent then
      r.io.out("skipped " .. home .. "/keys.json (herdr has not written it yet): start herdr, then run " ..
          "`cosmic agent herdr` again for the cosmic layout's keys")
    end
    if #done.written == 0 and #done.left == 0 then r.io.out("cosmic's herdr kit is in " .. home) end
  end
  return Base.OK
end

--- `cosmic agent herdr wait [--since ms] [--timeout s]`: for the mod on another machine, which cannot watch the
--- views folder there. Prints [`HerdrView.changes`] as JSON once a view or live file changed at or after --since, or
--- when --timeout (default 50) seconds pass; with no --since, at once, naming every file (and the folder).
local function herdr_wait(r: Run, got: Flags.Parsed): integer
  local data, why = Fs.data_dir("cosmic", { environment = r.environment })
  if data == nil then
    r.complain("herdr wait: " .. tostring(why))
    return Base.FAILED
  end
  local dir = Herdr.views_dir(data)
  local since = math.tointeger(tonumber(got.values["--since"] or ""))
  local seconds = math.tointeger(tonumber(got.values["--timeout"] or "")) or 50
  local deadline = Clock.monotonic_ns() + Clock.seconds(math.max(0, math.min(seconds, 500)))
  while true do
    local now = Clock.now_ns() // 1000000
    local files: mut {string: integer} = {}
    for _, name in ipairs((Fs.list(dir)) or {}) do
      if name:match("%.json$") ~= nil then
        local st = Fs.stat(dir .. "/" .. name)
        if st ~= nil then files[name] = st.mtime * 1000 + st.mtime_ns // 1000000 end
      end
    end
    local out = HerdrView.changes(dir, files, now, since)
    if since == nil or #(Json.array_of(out["changed"]) or {}) > 0 or Clock.monotonic_ns() >= deadline then
      local text, _ = Json.encode(out)
      r.io.out(text or "{}")
      return Base.OK
    end
    local _, _ = Clock.sleep(Clock.seconds(1) // 10)
  end
end

--- The machine of chat address `to` (`box/t3`), nil where it is this one's (`t3`).
local function machine_of(to?: string): string?
  if to == nil then return nil end
  return to:match("^(.+)/[^/]+$")
end

--- `cosmic agent herdr attach [--to CHAT] PATH...`: for the mod's + glyph and drops. Copies the files into
--- <data>/agent/herdr-files ([`Attach.stage`]), where a chat held in its sandbox can read them, and prints
--- [`HerdrView.attached`] as JSON (doc/guides/internal/herdr-contract.md, `attach`). A link in herdr-app's home ([`Attach.LINK`])
--- points at the copies, so the mod can draw an image. Where CHAT is on another machine (`box/t3`), each copy also
--- goes there (`hc put`), and cosmic there stages it as this does (`hc exec`): the paths the prompt names are those.
local function herdr_attach(r: Run, paths: {string}, to?: string): integer
  local data, why = Fs.data_dir("cosmic", { environment = r.environment })
  if data == nil then
    r.complain("herdr attach: " .. tostring(why))
    return Base.FAILED
  end
  local dir = data .. "/agent/" .. Attach.FOLDER
  local copies = Attach.stage(dir, paths, Clock.now_ns() // 1000000)
  local home = Herdr.app_home(r.io.env)
  if home ~= nil then link_files(home, data) end
  local machine = machine_of(to)
  local lines: {string}? = nil
  if machine ~= nil and to ~= nil then
    local there: mut {string} = {}
    for _, copy in ipairs(copies) do
      local put, put_why = Herdr.hc_out({ "put", to, copy }, 60)
      if put == nil then
        r.complain("herdr attach: could not send " .. copy .. " to " .. machine .. ": " .. put_why)
        return Base.FAILED
      end
      -- hc prints {path, bytes} where its output is no terminal, the path alone where it is.
      local answer = Json.object_of((Json.decode(put)))
      there[#there + 1] = if answer ~= nil then Json.string_of(answer["path"]) or "" else (put:gsub("%s+$", "")) end
    end
    local args: mut {string} = { "exec", "--on", machine, "--timeout", "60", "cosmic", "agent", "herdr", "attach" }
    for _, p in ipairs(there) do
      args[#args + 1] = p
    end
    local out, out_why = Herdr.hc_out(args, 70)
    local got = if out ~= nil then Json.object_of((Json.decode(out))) else nil end
    local staged = if got ~= nil then Json.array_of(got["paths"]) else nil end
    if staged == nil or #staged ~= #copies then
      r.complain("herdr attach: cosmic on " .. machine .. " could not take the files: " .. (if out_why ~= "" then out_why else tostring(out) end))
      return Base.FAILED
    end
    local named: mut {string} = {}
    for _, p in ipairs(staged) do
      named[#named + 1] = Json.string_of(p) or ""
    end
    lines = named
  end
  local text, _ = Json.encode(HerdrView.attached(copies, Attach.read, lines))
  r.io.out(text or "{}")
  return Base.OK
end

-- The most bytes `herdr fetch` copies.
local FETCH_MOST <const> = 8 * 1024 * 1024

--- `cosmic agent herdr fetch --on MACHINE PATH`: for the mod's chips of a chat on another machine, whose images are
--- there. Copies the image at PATH there (`hc exec ... head`, at most 8 MB) beside this machine's copies, where herdr
--- draws it, and prints [`HerdrView.fetched`].
local function herdr_fetch(r: Run, machine: string, path: string): integer
  local data, why = Fs.data_dir("cosmic", { environment = r.environment })
  if data == nil then
    r.complain("herdr fetch: " .. tostring(why))
    return Base.FAILED
  end
  local home = Herdr.app_home(r.io.env)
  if home ~= nil then link_files(home, data) end
  Attach.prune(data .. "/agent/" .. Attach.FOLDER, Clock.now_ns() // 1000000)
  -- One byte past the most tells a file that is too big without sending all of it.
  local bytes, why_not = Herdr.hc_out({ "exec", "--on", machine, "--timeout", "60", "head", "-c",
    tostring(FETCH_MOST + 1), path }, 70)
  local copy: string? = nil
  if bytes ~= nil and #bytes > FETCH_MOST then
    why_not = "it is more than 8 MB"
  elseif bytes ~= nil and Attach.dimensions(bytes) == nil then
    why_not = "not an image cosmic can show"
  elseif bytes ~= nil then
    local name = path:match("([^/]+)$") or "picture"
    local to = data .. "/agent/" .. Attach.FOLDER .. "/fetched/" .. Hash.hex_sha256(machine .. ":" .. bytes):sub(1, 24) .. "/" .. name
    local made, _ = Fs.mkdirs(Fs.dirname(to), 0x1c0)
    local wrote, _ = Fs.write(to, bytes, 0x180)
    if made and wrote then copy = to else why_not = "could not keep a copy" end
  end
  local out = HerdrView.fetched(path, copy, Attach.read, why_not)
  local text, _ = Json.encode(out)
  r.io.out(text or "{}")
  return if out["error"] == nil then Base.OK else Base.FAILED end
end

--- `cosmic agent herdr doc [--since MTIME] PATH`: for the mod's reader. Prints [`HerdrView.doc`]: the text file at
--- PATH as it is now, and when it changed, or why it cannot be read; only [`HerdrView.doc_same`] where it still has
--- the mtime `since` names (the reader reloads it often, from another machine too).
local function herdr_doc(r: Run, path: string, since?: string): integer
  local st, _ = Fs.stat(path)
  local mtime = if st ~= nil then st.mtime * 1000 + st.mtime_ns // 1000000 else 0 end
  if st ~= nil and since ~= nil and since == tostring(mtime) then
    local same, _ = Json.encode(HerdrView.doc_same(path, mtime))
    r.io.out(same or "{}")
    return Base.OK
  end
  local text, why = Fs.read(path, Attach.DOC_MOST + 1)
  local out, _ = Json.encode(HerdrView.doc(path, text, tostring(why), mtime))
  r.io.out(out or "{}")
  return Base.OK
end

--- `cosmic agent herdr folder PATH`: for the mod's /space new PATH. Prints [`HerdrView.folder`]:
--- where the folder is, or why it is none.
local function herdr_folder(r: Run, path: string): integer
  local home = r.io.env("HOME") or "/"
  local text, _ = Json.encode(HerdrView.folder(path, home, function(p: string): boolean
    local st = Fs.status(p)
    return st ~= nil and st.is_dir
  end))
  r.io.out(text or "{}")
  return Base.OK
end

--- `cosmic agent herdr shell CHAT`: for the mod's /shell. Prints [`HerdrView.shell`]: the shell of the chat in
--- terminal CHAT (`owner`), the one herdr-core keeps with its label ([`HerdrView.shell_label`]) if it is live, else a new one,
--- this machine's own shell in the chat's folder. It has no parent, so herdr types no note of it into the chat,
--- and herdr-core recovers it where it is lost (--keep).
local function herdr_shell(r: Run, owner: string): integer
  local label = HerdrView.shell_label(owner)
  local listed, code = Herdr.hc({ "ls", "--json", "--label", label })
  local address = if code == 0 then HerdrView.live_address(listed) else nil end
  local out: {string: Json.Value}
  if address ~= nil then
    out = HerdrView.shell(address, false)
  else
    local args: mut {string} = { "run", "--bg", "--json", "--no-parent", "--keep", "--label", label }
    local about, got = Herdr.hc({ "get", owner })
    local cwd = if got == 0 then Json.string_of((Json.object_of((Json.decode(about))) or {})["cwd"]) else nil end
    if cwd ~= nil then
      args[#args + 1] = "--cwd"
      args[#args + 1] = cwd
    end
    local started, ran = Herdr.hc(args)
    local made = if ran == 0 then Json.string_of((Json.object_of((Json.decode(started))) or {})["address"]) else nil end
    local why: string? = nil
    if made == nil then why = (started:gsub("%s+$", "")) end
    out = HerdrView.shell(made, true, why)
  end
  local text, _ = Json.encode(out)
  r.io.out(text or "{}")
  return if out["error"] == nil then Base.OK else Base.FAILED end
end

--- `cosmic agent herdr seen CHAT`: marks the chat in terminal CHAT (`t7`, `box/t3`) seen at its turn now, where
--- herdr keeps it, so every herdr client shows it read. The cosmic layout draws no terminal pane, so herdr-app never
--- sees a chat looked at: the mod runs this for the chat on screen.
local function herdr_seen(r: Run, terminal: string): integer
  local about, got = Herdr.hc({ "get", terminal })
  if got ~= 0 then
    r.complain("herdr seen: " .. (about:gsub("%s+$", "")))
    return Base.FAILED
  end
  local label = Herdr.seen_label(about)
  if label == nil then return Base.OK end
  local said, done = Herdr.hc({ "label", terminal, label })
  if done ~= 0 then
    r.complain("herdr seen: " .. (said:gsub("%s+$", "")))
    return Base.FAILED
  end
  return Base.OK
end

--- The kinds whose sessions are kept where no herdr pane may hold them, by kind name: each one's hook, given the
--- space's folder where the mod knows it, and the sessions newest first or nil and why. `cosmic agent herdr sessions`
--- lists them for "/agent " (after the agents), which opens one again with the kind's command and its flag.
local KEPT_MOST <const> = 30
local record Kept
  flag: string
  list: function(r: Run, folder: string?): ({HerdrView.Session}?, string)
end
local KEPT <const>: {string: Kept} = {
  -- Cosmic's own chats: sessions.db's sessions begun in the folder (no helpers, none put away, none empty).
  cosmic = { flag = "--session", list = function(r: Run, folder: string?): ({HerdrView.Session}?, string)
    if folder == nil or folder == "" then return {}, "" end
    local db, why = Base.store(r)
    if db == nil then return nil, why end
    local list, list_why = Sessions.list(db, folder, KEPT_MOST)
    local _, _ = db:close()
    if list == nil then return nil, list_why end
    local out: mut {HerdrView.Session} = {}
    for _, one in ipairs(list) do
      if one.parent == nil and one.archived ~= true and one.meta ~= true and one.messages > 0 then
        local title = if one.name ~= nil and one.name ~= "" then one.name else one.first end
        out[#out + 1] = { id = tostring(one.id), title = title, state = "idle", at = (one.last or 0) * 1000 }
      end
    end
    return out, ""
  end },
  -- Claude Code's: its transcripts for the folder, which bridge mode resumes.
  bridge = { flag = "--resume", list = function(r: Run, folder: string?): ({HerdrView.Session}?, string)
    if folder == nil or folder == "" then return {}, "" end
    local data, _ = Fs.data_dir("cosmic", { environment = r.environment })
    local out: mut {HerdrView.Session} = {}
    for _, one in ipairs(Bridge.sessions(Base.env_of(r), data, folder, KEPT_MOST)) do
      out[#out + 1] = { id = one.id, title = one.title, state = "idle", at = one.at }
    end
    return out, ""
  end },
}

--- `cosmic agent herdr sessions [--folder F]`: each kind's kept sessions (for the space's folder F, where a kind
--- keeps them by folder), with how to open each ([`HerdrView.sessions`]).
local function herdr_sessions(r: Run, folder: string?): integer
  local kept: mut {HerdrView.Kept} = {}
  for _, k in ipairs(Kinds.ALL) do
    local hook = KEPT[k.name]
    if hook ~= nil then
      local list, why = hook.list(r, folder)
      kept[#kept + 1] = { kind = k.name, command = k.command, flag = hook.flag, sessions = list or {},
        error = if list == nil then why else nil end }
    end
  end
  -- Each exec agent's sessions, by its name: its program keeps them, not by folder, so each space lists them all.
  -- herdr waits for the whole list, so a program that hangs holds it up 10 s, not Exec's minute.
  for _, a in ipairs(ExecAgents.found()) do
    local list, why = Exec.sessions(r, a.program, Clock.seconds(10))
    local out: mut {HerdrView.Session} = {}
    for i, one in ipairs(list or {}) do
      if i > KEPT_MOST then break end
      out[#out + 1] = { id = one.id, title = one.title, state = one.state, at = one.updated_at_ms }
    end
    kept[#kept + 1] = { kind = a.name, command = Kinds.EXEC.command, opens = { Kinds.EXEC.command, "--agent", a.name,
      "--resume" }, sessions = out, error = if list == nil then why else nil end }
  end
  local text, _ = Json.encode(HerdrView.sessions(kept, Base.tool_program()))
  r.io.out(text or "{}")
  return Base.OK
end

local function herdr(r: Run, got: Flags.Parsed): integer
  if #got.words == 1 and got.words[1] == "sessions" then
    return herdr_sessions(r, got.values["--folder"])
  end
  if #got.words == 2 and got.words[1] == "seen" then return herdr_seen(r, got.words[2]) end
  if #got.words == 1 and got.words[1] == "wait" then return herdr_wait(r, got) end
  if #got.words == 2 and got.words[1] == "shell" then return herdr_shell(r, got.words[2]) end
  if #got.words > 1 and got.words[1] == "folder" then
    return herdr_folder(r, table.concat(got.words, " ", 2))
  end
  if #got.words == 2 and got.words[1] == "doc" then
    return herdr_doc(r, got.words[2], got.values["--since"])
  end
  if #got.words > 1 and got.words[1] == "attach" then
    return herdr_attach(r, { table.unpack(got.words, 2) }, got.values["--to"])
  end
  local on = got.values["--on"]
  if #got.words == 2 and got.words[1] == "fetch" and on ~= nil then
    return herdr_fetch(r, on, got.words[2])
  end
  if #got.words > 0 then
    r.complain("herdr: takes no words but wait, attach, fetch, folder, doc, shell, seen and sessions; " .. Flags.usage(Verb, "cosmic agent", { "herdr" }))
    return REFUSED
  end
  return herdr_install(r, false)
end

-- What runs a chat of each kind ([`Kinds.ALL`]), by its name: the one line a new kind adds here, as the build follows
-- a require by its literal name alone (doc/guides/chat-backends.md).
local CHATS <const>: {string: function(Run, Flags.Parsed): integer} = { cosmic = chat, bridge = Bridge.chat, exec = Exec.chat }

local SUBCOMMANDS <const>: mut {string: function(Run, Flags.Parsed): integer} = {
  -- claude: bridge's first name, which herdr may still start again; TODO remove with it in help/agent.tl.
  herdr = herdr, claude = Bridge.chat, ask = ask, resume = resume, rpc = rpc, sessions = sessions, show = show, prompt = prompt, policy = policy,
  worker = worker, login = Login.cli, default = Defaults.cli, live = Live.run,
}
for _, k in ipairs(Kinds.ALL) do
  SUBCOMMANDS[k.command] = assert(CHATS[k.name], "agent: kind " .. k.name .. " names no chat in CHATS")
end

--- A run call's code as `cosmic fix` lays out a Teal file, its strings of several lines written as long strings
--- ([`build.fix.long_strings`]); nil where the formatter refuses it. The session lays out
--- each snippet with it before keeping, showing and running it. The fix module is
--- required at the first call, so a turn with no run call never loads it.
local function laid_out(code: string): string?
  local laid = require("build.fix").format_snippet(code, "run.tl").text
  if laid == nil then return nil end
  return (laid:gsub("\n+$", ""))
end

local KIT <const>: Base.Kit = {
  format = laid_out,
  -- Required here alone, since it brings the checker; the worker hands it what a snippet may load.
  check = function(options: SnippetWorker.CheckerOptions): (SnippetWorker.Checker?, string)
    local Check = require("build.check")
    local words = options.words
    local c, why = Check.new({ loads = options.loads, teal = options.teal, allow = options.allow, prelude = options.prelude,
      words = { own = words.own, flag = words.flag, check = words.check } })
    if c == nil then return nil, why end
    local checker = c
    -- The last snippet as the checker made it: its load reads the Lua of the tree's modules it holds.
    local last: Check.Made? = nil
    return {
      name = Check.NAME,
      snippet = function(code: string): SnippetWorker.Made
        local made = Check.snippet(checker, code)
        last = made
        return { lua = made.lua, lines = made.lines, fixed = made.fixed }
      end,
      file = function(path: string, text: string): {string}
        return Check.file(checker, path, text)
      end,
      load = function(made: SnippetWorker.Made, values: {string: {string: SnippetWorker.Call}}): SnippetWorker.Main?, string
        local checked = last
        if checked == nil or checked.lua ~= made.lua then
          return nil, "the snippet was not the one last checked"
        end
        return Check.load(checker, checked, values)
      end,
    }, ""
  end,
}

--- `cosmic agent <subcommand> ...`: runs it and returns the exit code:
--- 0 ok, 1 a turn that failed or a database it could not open, 2 a
--- command line it refuses or a session it cannot start.
--- @param argv the command line, `agent` at slot 1
--- @param io where it reads and writes; the process's own when nil
--- `path` by its real name, where only some of it is there: its nearest
--- ancestor that is there by its real name, and the rest as written, so
--- a link on the way (macOS's /var) names what it leads to.
local function real_of(path: string): string
  local rest = ""
  local at = path
  while true do
    local real, _ = Fs.absolute(at)
    if real ~= nil then return real .. rest end
    local up = Fs.dirname(at)
    if up == at then return path end
    rest = "/" .. Fs.basename(at) .. rest
    at = up
  end
end

--- The empty .git a run of `sub` holds in its working directory under
--- --sandbox write ([`Policy.hold_git`]), for the whole run, so its end
--- can take it away: held by the outermost process alone (not the held
--- session it starts, nor a worker), and by a bare `policy` too, which
--- prints the cap on it. Nil and "" where none is wanted or there is no
--- data directory to lock in; nil and why where its lock cannot be had,
--- which refuses the run:
--- a .git made without the lock could be taken away by another run's end
--- while this one's snippets still need its name held.
local function hold_git(r: Run, sub: string, got: Flags.Parsed): Policy.Held?, string
  if SESSIONS[sub] ~= true and (sub ~= "policy" or #got.words > 0) then return nil, "" end
  if r.io.env("COSMIC_AGENT_HELD") == "1" or (got.values["--sandbox"] or "write") ~= "write" then
    return nil, ""
  end
  -- No data directory to lock in, or one the working directory holds,
  -- which Policy.of refuses: nothing is made, the run says why where it
  -- needs one, and `policy` shows what Policy.of alone holds.
  local named, _ = Fs.data_dir("cosmic", { environment = r.environment, make = false })
  local here = Base.cwd(r)
  if named == nil or Fs.within(real_of(named), here) then return nil, "" end
  local data, _ = Fs.data_dir("cosmic", { environment = r.environment })
  if data == nil then return nil, "" end
  local locks = data .. "/agent"
  local made, _ = Fs.mkdirs(locks, 0x1c0)
  if not made then return nil, "" end
  return Policy.hold_git(here, locks)
end

function Cli.run(argv: {string}, io?: Cli.Io): integer
  local to = io or standard
  local complain = complainer("agent", to.err)
  local sub = argv[2]
  local described = if sub == nil then nil else subcommands[sub] end
  if sub == nil or described == nil then
    complain((if sub == nil then "name " .. commands() else
      "no such command: " .. sub end) .. "; " .. Flags.usage(Verb, "cosmic agent"))
    return REFUSED
  end
  local got, trouble = Flags.parse(argv, 3, described.spec or {})
  if got == nil then
    complain(sub .. ": " .. trouble .. "; " .. Flags.usage(Verb, "cosmic agent", { sub }))
    return REFUSED
  end
  local parsed: Flags.Parsed = got
  local environment: mut {string: string} = {}
  for _, name in ipairs({ "HOME", "XDG_DATA_HOME", "XDG_CACHE_HOME" }) do
    local value = to.env(name)
    if value ~= nil then environment[name] = value end
  end
  local r: Run = { io = to, complain = complain, environment = environment, kit = KIT }
  if sub == "serve" then return serve(r, parsed, argv) end
  -- new stands for chat or bridge, as the defaults say (cosmic agent default): it runs that command line.
  if sub == "new" then
    local line, why = Defaults.new_argv(r, parsed)
    if line == nil then
      complain("new: " .. why)
      return REFUSED
    end
    return Cli.run(line, io)
  end
  -- In a herdr terminal the chat configures herdr first, before its sandbox, which cannot reach herdr-app's home.
  local terminal = to.env("HC_TERMINAL_ID")
  if (Kinds.BY_COMMAND[sub] ~= nil or sub == "claude") and io == nil and terminal ~= nil and terminal ~= "" and to.env("COSMIC_AGENT_HELD") ~= "1" then
    local _ = herdr_install(r, true)
    -- One dim line for a person who sees this terminal: how to get the kit, or the full view. In the cosmic layout
    -- nobody sees the terminal, so it says nothing there.
    if sub == "chat" and Term.wanted(to.env) then
      local home = Herdr.app_home(to.env)
      local stamp = if home ~= nil then (Fs.read(home .. "/mods/cosmic/.installed")) else nil end
      local no_color = to.env("NO_COLOR")
      local hint = Herdr.hint(stamp)
      local _, _ = Base.put(if no_color == nil or no_color == "" then "\27[2m" .. hint .. "\27[22m\n" else hint .. "\n" end)
    end
  end
  local git, git_why = hold_git(r, sub, parsed)
  if git == nil and git_why ~= "" then
    complain(sub .. ": the empty .git the sandbox holds: " .. git_why)
    return REFUSED
  end
  -- Let go even where the run raises, so its .git does not wait for a later run's end.
  local ran, code = pcall(function(): integer
    if SESSIONS[sub] == true and io == nil then
      local held_code = held(r, parsed, argv)
      if held_code ~= nil then return held_code end
    end
    return assert(SUBCOMMANDS[sub])(r, parsed)
  end)
  if git ~= nil then Policy.release_git(git) end
  if ran and code is integer then return code end
  error(code, 0)
end

--- The `agent` verb as [`cmd/cosmic/verb_list.tl`] lists it. It reads no
--- tree, so it is never stale-checked.
Cli.spec = {
  name = "agent",
  guide = "more quick tools",
  tests = { "cmd.cosmic.agent_test", "build.agent_held_test", "cmd.cosmic.agent.web.serve_test" },
  run = function(argv: {string}): integer return Cli.run(argv) end,
  bare = true,
  takes = commands() .. ", and its options",
  exits = "`agent` prints the model's words or its events, and nothing after; it exits 0 when it did what was asked, 1 when an ask or resume turn failed or the sessions database could not be opened, 2 when it refuses its command line or cannot start a session.",
  passthrough = "its output is the model's words, so its exit status is the verdict (cmd/cosmic/agent_test.tl)",
}

return Cli
