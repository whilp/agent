--- `cosmic agent`: a small coding agent, after pi. Claude, through the
--- Messages API, with one tool, run, which checks and runs snippets in
--- the cosmic environment: they read, write and edit files, run programs
--- where --commands lets them, and query what it has kept, held to a
--- sandbox. `cosmic agent worker` is the process that runs the snippets
--- (the build's worker, given in [`Cli.Kit`]); the agent starts it. [`cosmic.agent`] runs the loop; this reads the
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
--- standard error as `cosmic: agent: ...`. The build registers it as a bare verb, and gives it what only the
--- build carries ([`Cli.Kit`]): the formatter, the checker the worker runs, and the terminal relay.
--- @public

local Base = require("cmd.cosmic.agent.base")
local type SnippetWorker = require("cmd.cosmic.agent.worker")
local Flags = require("cosmic.flags")
local Held = require("cmd.cosmic.agent.held")
local Rpc = require("cmd.cosmic.agent.rpc")
local ServeCli = require("cmd.cosmic.agent.serve")
local Session = require("cmd.cosmic.agent.session")
local Verb = require("cmd.cosmic.help.agent")

--- The `cosmic agent` verb: the build's `run` calls [`Cli.run`] with its [`Cli.Kit`].
local record Cli
  type Hold = Base.Hold
  type Io = Base.Io
  type Kit = Base.Kit
  --- What the worker's snippet checker is made of, and what it gives ([`Kit`] `check`).
  type CheckerOptions = SnippetWorker.CheckerOptions
  type Checker = SnippetWorker.Checker
  type Made = SnippetWorker.Made
  type Call = SnippetWorker.Call
  type Main = SnippetWorker.Main
end

local type Run = Base.Run
local REFUSED = Base.REFUSED
local complainer = Base.complainer
local subcommands = Verb.subcommands or {}
local standard = Base.standard
local ask = Session.ask
local chat = Session.chat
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

local SUBCOMMANDS <const>: {string: function(Run, Flags.Parsed): integer} = {
  ask = ask, chat = chat, resume = resume, rpc = rpc, sessions = sessions, show = show, prompt = prompt, policy = policy,
  worker = worker,
}

--- `cosmic agent <subcommand> ...`: runs it and returns the exit code:
--- 0 ok, 1 a turn that failed or a database it could not open, 2 a
--- command line it refuses or a session it cannot start.
--- @param argv the command line, `agent` at slot 1
--- @param kit what the build gives it
--- @param io where it reads and writes; the process's own when nil
function Cli.run(argv: {string}, kit: Cli.Kit, io?: Cli.Io): integer
  local to = io or standard
  local complain = complainer("agent", to.err)
  local sub = argv[2]
  local described = if sub == nil then nil else subcommands[sub] end
  if sub == nil or described == nil then
    complain((if sub == nil then "name ask, chat, resume, rpc, serve, sessions, show, prompt, policy or worker" else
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
  local r: Run = { io = to, complain = complain, environment = environment, kit = kit }
  if sub == "serve" then return serve(r, parsed, argv) end
  if SESSIONS[sub] == true and io == nil then
    local code = held(r, parsed, argv)
    if code ~= nil then return code end
  end
  return assert(SUBCOMMANDS[sub])(r, parsed)
end

return Cli
