--- `cosmic agent <command> ...`: a
--- small coding agent, after pi. It is Claude, with one tool, run: it
--- checks and runs snippets in the cosmic environment, in a worker kept
--- for the session, which read, edit and write files, run programs where
--- `--commands` lets them, and query what the agent has kept. Every
--- snippet is held to a sandbox.
---
--- To start, keep your Anthropic API key with `cosmic agent login anthropic`
--- (or set `ANTHROPIC_API_KEY`; for other credentials, see `cosmic docs
--- cosmic.agent.auth`), then go to the directory to work in:
---
---     cosmic agent ask 'what does this repository do?'
---     cosmic agent chat                      a conversation, a prompt a line
---     cosmic agent sessions                  what was kept, newest first
---     cosmic agent ask 'and now?'            go on with the newest session here
---     cosmic agent ask --new 'start over'    a fresh session
---
--- Commands:
---
--- - `ask [prompt...]` runs one prompt to the end. The prompt is the
---   words, else all of standard input. A word `-` stands for standard
---   input (`cat log | cosmic agent ask 'why does this fail:' -`).
---   `--image path` sends an image (PNG, JPEG, GIF or WebP, up to 3.75 MiB)
---   with it; repeat it for more, up to 20
---   (`cosmic agent ask --image shot.png 'what is wrong here?'`).
---   `--audio path` sends a sound (WAV or MP3, up to 10 MiB) the same way,
---   to a model that hears it, with `--provider openrouter`: the Claude
---   API takes no audio.
--- - `chat` takes one prompt a line until `/exit`, the words given first. A line typed at a
---   terminal while the model works steers it. `/later <prompt>` waits
---   for the turn to end. A failed turn does not end the chat.
--- - `resume` finishes the turn that a run left unfinished.
--- - In a herdr terminal (herdr-core sets `HC_TERMINAL_ID`), `chat` tells
---   herdr what it does (OSC 7501: working, idle, error) and how to start
---   it again after a reboot (OSC 7577: `chat --session <id>` in the same
---   directory), and writes the session to
---   `<data>/agent/herdr/<terminal>.json` for the cosmic mod to draw. At
---   its start it puts the mod (and the cosmic-toast mod), the `cosmic`
---   layout, its themes (Pierre and GitHub Dark Colorblind), a Cosmic
---   entry of the + menu and a `run` for herdr's Claude Code entry in
---   herdr-app's home, rewriting only what it wrote before; `herdr` does
---   that alone. Each turn appends what it and its views cost to
---   `<data>/agent/herdr-perf/<terminal>.jsonl`; the mod writes what
---   reading and drawing cost beside it, as `<terminal>.ui.json`.
--- - `bridge` (bridge mode) runs Claude Code (`claude -p`) in a herdr
---   terminal and draws it with the same mod: cosmic writes its view,
---   reports its status, and asks herdr to start `bridge --resume <id>`
---   again after a reboot. It puts the kit in herdr-app's home as `chat`
---   does. Each permission Claude Code asks for waits in the mod's line as
---   an OK? ask. Outside herdr it refuses.
--- - `herdr wait` answers once a view in `<data>/agent/herdr/` changes
---   (or after `--timeout` seconds): the mod runs it on another machine,
---   where it cannot watch the folder.
--- - `herdr attach PATH...` copies files into `<data>/agent/herdr-files/`,
---   where a chat held in its sandbox can read them, and prints their new
---   paths as JSON: the mod runs it for the files a prompt attaches.
--- - `herdr attach --to box/t3 PATH...` also sends the copies to the
---   chat's machine (`hc put`), where cosmic stages them, and prints the
---   paths there. `herdr fetch --on box PATH` copies an image from that
---   machine to this one, where herdr draws it: the mod runs it for the
---   chips of a chat on another machine.
--- - `herdr doc PATH` prints the text file at PATH as JSON, with its kind
---   (Markdown, code and its language, or text) and when it changed: the
---   mod runs it to open a file's chip in its reader. With `--since
---   MTIME`, a file not changed since prints only that it is the same.
--- - `herdr shell CHAT` prints the address of the shell of the chat in
---   terminal CHAT, starting one in the chat's folder where none is live:
---   the mod runs it for /shell.
--- - `herdr seen CHAT` marks the chat in terminal CHAT seen where herdr
---   keeps it (its `herdr.seen` label), so every herdr client, the phone
---   app too, shows it read: the mod runs it for the chat on screen.
--- - `rpc` runs one session for another program. It reads commands as
---   JSON lines on standard input and writes events on standard output.
---   A failed turn does not end the session.
--- - While `chat` or `rpc` waits for a line, it sends the last request
---   again every 4.5 minutes, asking for no reply, for up to an hour
---   (`--keep-warm`). The API then keeps the conversation in its cache:
---   each such request costs 0.05x of the conversation's input price, and
---   the cache miss it saves costs 1.25x. rpc tells each as a request
---   event, with `"warm": true`.
--- - `serve` runs one session, as `rpc` does, and shows it as a web page on
---   this machine (`--port`, default 8765). It prints a URL with a secret
---   token: open it once, and the browser keeps a cookie. The page sends
---   prompts, steers and stops a turn. The server holds no key and runs no
---   tool; the session behind it does, held to the sandbox as every
---   session is. Close the page and the session goes on; reopen it and the
---   page shows what happened. `--reach` says how the page is reached:
---   `local` (the default) at 127.0.0.1; `proxy`, behind a proxy you run
---   at `--origin https://name`; `tailnet`, where serve files the
---   machine's tailscaled Serve for the node's name itself and signs in the
---   node owner's login (or `--login`'s) with no token. The token is kept
---   in settings.db, so the URL stays the same from run to run, and
---   `serve --url` prints it again (`--new-token` makes a new one).
---   `--reach proxy --socket path --login you@example.com` serves a Unix
---   socket that a Serve filed by hand passes requests to.
---   A TERM signal during a turn waits for the turn to end, up to ten
---   minutes, so an agent can rebuild serve and signal it, and a service
---   manager that restarts it goes on with the same session.
---   The sign-in cookie is kept in settings.db, so a page stays signed in
---   when serve starts again; `--open` opens the login URL only when no
---   page comes back, so a restart opens no new tab. In a container
---   whose port the host publishes (at its own 127.0.0.1), `--bind
---   0.0.0.0` binds the port where the published port reaches it.
---   `cosmic docs doc.guides.agent-container` sets serve up in a container on a Mac,
---   behind its own Tailscale node.
--- - `login [service]` keeps an API key or token in settings.db (beside
---   the sessions, 0600), where every command and the page find it: the
---   key is asked for unechoed at a terminal, else read from standard
---   input, never from the command line. Services: anthropic, openrouter,
---   anthropic-admin and github. With no service it says which are kept;
---   `--remove` lets one go. A variable of the same name in the
---   environment wins over it. A chat's `/login <service> <key>` does the
---   same. Bridge mode signs in as Claude Code does.
--- - `new [prompt...]` starts a chat as the defaults say: `chat --new` or
---   `bridge`, with the default model and effort. `default` shows them,
---   or sets them: `default bridge opus high`, `default clear`. They are
---   AGENT_KIND, AGENT_MODEL and AGENT_EFFORT in settings.db; a chat's
---   `/default` does the same. In herdr's cosmic layout cmd-n runs `new`.
--- - `sessions` lists the newest sessions in this directory.
--- - `prompt` prints the system prompt that the model reads.
--- - `policy` prints, path by path, the sandbox that the tools would run
---   under here. `policy clear-home` empties the commands' kept home.
--- - `worker` (internal) is the worker's process, which runs the
---   snippets. The agent starts it.
---
--- Model and session:
---
--- - `--model opus|sonnet|haiku` picks the latest of each (default sonnet). A name with a
---   slash (`openai/gpt-5`) is an OpenRouter model, called with OPENROUTER_API_KEY
---   (`cosmic docs cosmic.agent.openrouter`).
--- - `--provider anthropic|openrouter` says where the conversation goes where no
---   `--model` names it (default anthropic, or `COSMIC_AGENT_PROVIDER`). With
---   openrouter, `--model` names any OpenRouter model that takes tools.
--- - `--effort low|medium|high|xhigh|max` sets how hard it thinks
---   (default low for haiku, medium for the rest).
--- - `--budget tokens=N,cost=USD,turns=N,time=N[s|m|h]` caps what each
---   turn may spend, any of the four; turns counts requests. The model
---   reads the limits with the prompt. The first limit reached ends the
---   turn for good, and the agent says which.
--- - `ask` and `chat` go on with the newest session in the directory,
---   and say so on standard error. `--new` starts a fresh one,
---   `--session <id>` goes on with any session, and `--fork` copies the
---   newest (or `--session`'s) and goes on in the copy. `rpc` goes on
---   with one only when told (`--continue`).
--- - The model's one tool is run. Its snippets run no program unless
---   `--commands` lets them (Host.bash).
---
--- Events and rpc commands:
---
--- `rpc` and `ask --json` print events. Each event is one JSON object on
--- a line, printed once what it tells of is kept:
---
--- - `{"type":"session","id":7}` names the session. rpc adds
---   `unfinished`.
--- - `message`: a message joined the conversation, in the form the API
---   takes.
--- - `tool`: a call starts (`name`, `input`).
--- - `result`: a call ended (`name`, `is_error`).
--- - `request`: a request ended (its model, status, ms, tokens and cost).
--- - `end`: the turn ended (`ok`, and `error` when `ok` is false).
--- - `error`: a command was refused.
---
--- The rpc commands are:
---
--- - `{"type":"prompt","text":"..."}` runs a turn.
--- - `steer` goes to the model after the running tool, and skips the
---   calls after it.
--- - `follow_up` runs after the turn.
--- - `abort` stops the turn at its next step.
--- - `resume` finishes an unfinished turn.
---
--- Between turns, `steer` and `follow_up` run as prompts.
---
--- The sandbox (`cosmic docs cosmic.agent.policy`):
---
--- - Snippets can read and change the working directory. Their programs
---   have a home of their own, which outlives each command. They reach
---   nothing else, not even the network.
--- - Without `--commands`, no program runs: on Linux the sandbox refuses
---   every file but cosmic's own the right to run. On macOS, or with
---   `--sandbox off`, a snippet may still run one.
--- - `--modules` says what snippets load code from: `cosmic`, the
---   standard library, and a directory, whose tree's modules they require
---   as a file at its root does (`.`, the working directory, by default;
---   another needs a `--grant`). `--modules none` loads no code but Host,
---   Fs and Shell (a snippet's file calls) and the MCP servers' modules. A snippet has no `load`, `loadfile`
---   or `dofile` in any case. The default is `cosmic,.`. This holds the
---   snippets' own code; a program `--commands` lets run (`cosmic -e`
---   too) loads what the sandbox lets it.
--- - `--sandbox read` lets them change nothing.
--- - `--sandbox off` runs them with your user's rights and environment,
---   your API key included.
--- - `--network` lets snippets and their programs reach the network. Your SSL_CERT_FILE goes with it (and with
---   `--connect`), so a proxy that signs with its own root is trusted.
--- - `--connect host:port` lets them reach one more target. An address
---   written out, loopback or private too (`--connect 127.0.0.1:8123`),
---   is reached directly; a name reaches only public addresses, as
---   `--network` does. A port of `*` opens every port of the host.
---   Behind an `https_proxy`, an address `no_proxy` does not name is
---   asked of the proxy, which reaches its own host's loopback.
--- - `--grant path[:rwxc]` adds a path.
---
--- GitHub (`cosmic docs cosmic.agent.github`): set `GITHUB_TOKEN` (a
--- fine-grained token with Contents and Pull requests to write), or
--- `GITHUB_APP_CLIENT_ID` and `GITHUB_APP_KEY_FILE` (a GitHub App's), and
--- snippets push HEAD to a branch of the working directory's `origin`
--- with Host.git_push and open draft pull requests with Host.github_pr.
--- The agent's own process holds the credential: no snippet reads it,
--- unless `--sandbox off`, or the key file is in a folder snippets read
--- (the working directory): keep it outside. Each branch starts with
--- `COSMIC_AGENT_BRANCH_PREFIX` (`agent/`, ending with `/`), is not the
--- origin's default branch, and none is forced.
---
--- Output and sessions:
---
--- - The turn's answer goes to standard output. Each tool call, as
---   Markdown (run's code in a teal fence), the first lines of what run
---   printed, and what the model
---   says on the way, go to standard error.
--- - Everything is kept in sessions.db, in `$XDG_DATA_HOME/cosmic/agent`
---   (or `~/.local/share/cosmic/agent`), before it is shown: each
---   message, each tool's whole output, and each request with its usage
---   and cost (`cosmic docs cosmic.agent.sessions`). The model reads it
---   with Host.output and Host.history in run.
--- - A run that ends mid-turn loses nothing: `cosmic agent resume` takes
---   the turn up again (`cosmic docs cosmic.agent`).
--- - A program runs the loop itself with [`cosmic.agent`].
--- @public

local Flags = require("cosmic.flags")
local Kinds = require("cmd.cosmic.agent.chat_kinds")

local model: Flags.Option = { value = "name", about = "the latest of opus, sonnet or haiku, or an OpenRouter model such as openai/gpt-5 (needs OPENROUTER_API_KEY; default sonnet, or the session's own)" }
local provider: Flags.Option = { value = "name", about = "where the conversation goes: anthropic (the default) or " ..
    "openrouter, which needs OPENROUTER_API_KEY (default COSMIC_AGENT_PROVIDER)",
  choices = { "anthropic", "openrouter" } }
local effort: Flags.Option = { value = "level", about = "how hard it thinks (default low for haiku, medium for the rest, as cosmic.agent sets it)",
  choices = { "low", "medium", "high", "xhigh", "max" } }
local continue_: Flags.Option = { about = "go on with the newest session in this directory " ..
    "(ask and chat do unless --new)" }
local new: Flags.Option = { about = "start a fresh session, not the newest one here" }
local fork: Flags.Option = { about = "copy the newest session here, or --session's, " ..
    "and go on in the copy" }
local session: Flags.Option = { value = "id", about = "go on with the session of this id" }
local parent: Flags.Option = { value = "id", about = "with --new: start the session as a child of the session of this id" }
local project: Flags.Option = { value = "id|name", about = "with --new: start the session in this project " ..
    "(default the first, home; under --root, the meta session's)" }
local sandbox: Flags.Option = { value = "mode", about = "what the tools may change",
  choices = { "write", "read", "off" }, default = "write" }
local network: Flags.Option = { about = "let snippets (cosmic.fetch, cosmic.http) and their programs reach the network" }
local connect: Flags.Option = { value = "host:port", about = "let the tools reach this target too: an address " ..
    "written out may be loopback or private (127.0.0.1:8123); a port of * opens every port" }
local grant: Flags.Option = { value = "path[:rwxc]",
  about = "let the tools reach this path too, read alone unless letters say more" }
-- The kinds as `new --kind` and `default` take them: "cosmic|bridge", and who answers in each.
local kinds = table.concat(Kinds.names(), "|")
local answers: mut {string} = {}
for _, k in ipairs(Kinds.OFFERED) do
  answers[#answers + 1] = k.name .. " (" .. k.agent .. ")"
end

local commands: Flags.Option = { about = "let snippets run programs (Host.bash), as the grants below let them; " ..
    "by default none runs" }
local modules: Flags.Option = { value = "list",
  about = "what snippets may load code from, by commas: cosmic (the standard library), a directory (its tree's " ..
    "modules, . the working directory's; --grant another), or none (default cosmic,.)" }
local budget: Flags.Option = { value = "limits",
  about = "the most each turn may spend, such as tokens=200000,cost=0.50,turns=20,time=10m; the first reached ends it" }
local role: Flags.Option = { value = "name",
  about = "a role whose brief follows the system prompt: tutorial (teach the web page, one step at a time), herdr-help (answer questions about cosmic in herdr, from its guide)" }
local mcp: Flags.Option = { value = "file",
  about = "the MCP servers snippets may call (default ~/.config/cosmic/mcp.json; see cosmic.agent.mcp)" }

--- The options of a command that runs a session.
local function session_spec(): mut {string: Flags.Option}
  return {
    ["--model"] = model, ["--provider"] = provider, ["--effort"] = effort, ["--continue"] = continue_, ["--session"] = session,
    ["--new"] = new, ["--fork"] = fork, ["--parent"] = parent, ["--project"] = project,
    ["--sandbox"] = sandbox, ["--network"] = network, ["--connect"] = connect, ["--grant"] = grant, ["--mcp"] = mcp,
    ["--commands"] = commands, ["--modules"] = modules, ["--budget"] = budget, ["--role"] = role,
  }
end

--- The options of a session that waits for its next prompt: chat's and rpc's.
local function waiting_spec(): mut {string: Flags.Option}
  local spec = session_spec()
  spec["--keep-warm"] = { value = "minutes",
    about = "keep the conversation in the API's cache this long while idle (default 60; 0 for never)" }
  return spec
end

--- The options of `serve`: a waiting session's, and the port.
local function serve_spec(): mut {string: Flags.Option}
  local spec = waiting_spec()
  spec["--port"] = { value = "port", integer = { min = 1, max = 65535 }, about = "the port of the page, at 127.0.0.1 (default 8765)" }
  spec["--origin"] = { value = "url", about = "the address a proxy in front serves the page at (https://pi.example.ts.net); https unless it is this machine's loopback" }
  spec["--socket"] = { value = "path", about = "with --reach proxy: serve at this Unix socket (made 0600), not the port, for a Serve filed by hand" }
  spec["--restart-file"] = { value = "path", about = "exit after ongoing turns when this file appears; a supervisor restarts serve" }
  spec["--releases"] = { value = "dir", about = "with --restart-file: an approved restart onto a new tool copies it to <dir>/<digest>/cosmic and points <dir>/live at it (<dir>/previous at the old one)" }
  spec["--login"] = { value = "logins", about = "with --reach tailnet (default: the node's owner) or --socket: sign in these tailnet logins (comma-separated) by the Tailscale-User-Login header of tailscaled's Serve, with no token" }
  spec["--reach"] = { value = "how", about = "how the page is reached: local (the default; 127.0.0.1 with the token), proxy (behind --origin, https), or tailnet (serve files tailscaled's Serve for the node's name itself)" }
  spec["--supervise"] = { about = "keep serve up, as a container's first process: start it from <releases>/live, start it again when it exits, and point live back at previous when a release fails" }
  spec["--tailscaled"] = { value = "dir", about = "with --supervise: keep the container's own tailscaled (<dir>/bin/tailscaled, state in <dir>/state) up in userspace networking, for --reach tailnet" }
  spec["--user"] = { value = "uid:gid", about = "with --supervise, run as root (a container's first process): unmask /proc for the sandbox, then run serve as this user, with no capabilities" }
  spec["--url"] = { about = "print the sign-in URL of the server at --port, and exit" }
  spec["--lines"] = { about = "print, as JSON, the command lines serve would start the meta session ({meta}) and each other session ({child}) with, and exit" }
  spec["--new-token"] = { about = "with --url: make a new token and cookie, signing every page out when serve starts again" }
  spec["--assets"] = { value = "dir", about = "read the page's files from this directory (cmd/cosmic/static/agent in a checkout), so an edit shows in the browser at once, with no rebuild or restart" }
  spec["--bind"] = { value = "address", about = "the address the port is bound at (default 127.0.0.1; 0.0.0.0 in a container whose port the host publishes)" }
  spec["--manager"] = { about = "hold the meta session tight, as a session manager: the sandbox reads alone, with no network, programs or code of its own, " ..
      "so it observes and manages other sessions; the sessions it starts keep the flags given here" }
  spec["--open"] = { about = "open the login URL in the browser (open, or xdg-open) when no page comes back within 3 seconds of the start" }
  return spec
end

--- rpc's: a waiting session's, and whether it is the meta session or a sibling of it, as serve runs them.
local rpc_spec = waiting_spec()
rpc_spec["--children"] = { about = "the meta session, as serve runs it: snippets start and message sibling sessions " ..
    "(Host.session_start, Host.session_send), name, pin and archive sessions (Host.session_rename, Host.session_pin, " ..
    "Host.session_archive) and projects (Host.project_rename, Host.project_archive), and ask the person for a session's " ..
    "config (Host.session_configure, Host.session_propose); the program that reads the events runs them" }
rpc_spec["--root"] = { value = "id", about = "as --children, for a sibling of the meta session of this id: it asks " ..
    "for no config" }

local ask_spec = session_spec()
ask_spec["--image"] = { value = "path", dash = "input", about = "send this image (PNG, JPEG, GIF or WebP, up to 3.75 MiB) with the prompt; " ..
    "may be repeated, up to 20" }
ask_spec["--audio"] = { value = "path", dash = "input", about = "send this sound (WAV or MP3, up to 10 MiB) with the prompt, to a model that hears; " ..
    "needs --provider openrouter; may be repeated, up to 5" }
ask_spec["--json"] = { about = "print each event as a line of JSON, not the model's words" }

local live_spec = waiting_spec()
live_spec["--port"] = { value = "port", integer = { min = 1, max = 65535 }, about = "the port the page is served at (default 8790)" }
live_spec["--bind"] = { value = "address", about = "the address the port is bound at (default 127.0.0.1)" }
live_spec["--speech"] = { value = "url", about = "the local speech model: a whisper.cpp whisper-server's /inference URL (http://127.0.0.1:8178/inference); without it only typed lines are heard" }
live_spec["--helper-model"] = { value = "model", about = "the model of the helpers the live session starts for harder work (default opus); the live session's own is --model (default haiku)" }
live_spec["--browser"] = { value = "path", about = "the headless Chrome or Chromium that pictures the view for the agent where the page sends no picture of its own (default: google-chrome, chromium or Chrome.app where found; none for no pictures)" }
live_spec["--components"] = { value = "dir", about = "the components the view's <c-name> tags stand for, which the agent keeps and grows (default: components/ in this directory)" }
live_spec["--assets"] = { value = "dir", about = "read the page's files from this directory (cmd/cosmic/static/live in a checkout), so an edit shows at a reload" }

local subcommands: mut {string: Flags.Command} = {
  live = { about = "a page the agent draws while you talk: speech (or typed lines) goes to the session as you pause, " ..
      "and the agent answers only by changing view.html in this directory, which the page shows",
    spec = live_spec },
  ask = { about = "run one prompt to the end: the words, where `-` is standard input, or with none, standard input",
    usage = "[options] [prompt...]", spec = ask_spec },
  chat = { about = "a conversation, a prompt a line, until /exit; words given are the first prompt",
    usage = "[options] [prompt...]", spec = waiting_spec() },
  resume = { about = "finish the turn a run left unfinished", spec = session_spec() },
  rpc = { about = "one session for another program, as JSON lines", spec = rpc_spec },
  serve = { about = "one session as a web page on this machine", spec = serve_spec() },
  sessions = { about = "the newest sessions in this directory" },
  login = { about = "keep an API key or token (read from standard input, unechoed at a terminal) for every command and the page",
    usage = "[--remove] [anthropic|openrouter|anthropic-admin|github]",
    spec = { ["--remove"] = { about = "let the service's key go" } } },
  show = { about = "a kept session as Markdown: the newest in this directory, or --session's",
    spec = { ["--session"] = session, ["--full"] = { about = "show every line of each tool result and call input" } } },
  prompt = { about = "the system prompt the model reads",
    spec = { ["--commands"] = commands, ["--modules"] = modules } },
  policy = { about = "the sandbox the tools would run under here; clear-home empties their kept home",
    usage = "[options] [clear-home]",
    spec = { ["--sandbox"] = sandbox, ["--network"] = network, ["--connect"] = connect, ["--grant"] = grant,
      ["--commands"] = commands } },
  worker = { about = "the process that runs the snippets; the agent starts it", spec = { ["--modules"] = modules } },
  herdr = { about = "put cosmic's mod, layout and + menu entry in herdr-app's home (chat in a herdr terminal does at its start); " ..
      "wait prints the views that changed, for the mod on another machine",
    usage = "[wait [--since ms] [--timeout s]]",
    spec = { ["--since"] = { value = "ms",
      about = "wait: name the views changed at or after this time (the last wait's now); doc: say only same where the file has this mtime" },
      ["--to"] = { value = "chat", about = "attach: the chat the files go to; on another machine (box/t3), they are sent there" },
      ["--on"] = { value = "machine", about = "fetch: the machine the image is on" },
      ["--folder"] = { value = "dir", about = "sessions: the space's folder, whose cosmic and Claude Code sessions are listed" },
      ["--timeout"] = { value = "s", about = "wait: return after this many seconds with nothing changed (default 50)" } } },
  new = { about = "a new chat as the defaults say (cosmic agent default), of any kind; words given are the first prompt",
    usage = "[--kind " .. kinds .. "] [--model m] [--effort e] [prompt...]",
    spec = { ["--kind"] = { value = "kind", about = "the kind of agent: " .. table.concat(answers, ", "), choices = Kinds.names() },
      ["--model"] = { value = "model", about = "the model, in place of the default" },
      ["--effort"] = { value = "level", about = "the effort, in place of the default", choices = { "low", "medium", "high", "xhigh", "max" } } } },
  default = { about = "what new chats start with (cosmic agent new, cmd-n in herdr): a kind (" .. kinds .. "), a model, an effort, or clear",
    usage = "[" .. kinds .. "] [model] [low|medium|high|xhigh|max] | clear" },
}

-- Each kind's own command, where its record holds its help (cosmic's chat is above: it shares ask's options). A
-- command with no help is one the command line refuses, so a kind with neither stops here.
for _, k in ipairs(Kinds.ALL) do
  local help = k.help
  if help ~= nil then subcommands[k.command] = help end
  assert(subcommands[k.command] ~= nil, "agent: kind " .. k.name .. " has no help for its command " .. k.command)
end
-- TODO: remove once no herdr keeps a `cosmic agent claude --resume` from the first builds (2026-12-06).
local bridge = Kinds.BRIDGE.help
if bridge ~= nil then
  subcommands["claude"] = { about = "bridge's old name, kept for chats herdr starts again", usage = bridge.usage,
    spec = bridge.spec }
end

local command: Flags.Command = {
  about = "a coding agent, Claude, held to a sandbox",
  usage = "<command> ...",
  examples = {
    { line = "ask 'what does this repository do?'", about = "ask Claude about this directory" },
    { line = "chat", about = "a conversation, a prompt a line" },
    { line = "sessions", about = "list the kept sessions" },
    { line = "show --session 3", about = "print a kept session as Markdown" },
  },
  subcommands = subcommands,
}

return command
