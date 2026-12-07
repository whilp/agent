# adding an agent under the bridge

The bridge hosts one agent per chat and writes that chat in [the chat
protocol](internal/chat-protocol.md). Two agents run under it today: cosmic's own
(`cosmic agent chat`, in-process, [`cmd/cosmic/agent/cosmic_chat.tl`]) and
Claude Code (`cosmic agent bridge`, a `claude -p` child process,
[`cmd/cosmic/agent/bridge.tl`]). This page says how to add a third. No
frontend changes: herdr's mod and any other frontend draw a new agent's
chats as they draw the first two.

A new agent is three things: a **kind** (one record that says how its
chats look and what starts them), a **process** (a `cosmic agent
<command>` that speaks the agent's own protocol below and writes the
chat above), and one line that names the process's function.

## 1. the kind

Add one `Kind` record to [`cmd/cosmic/agent/chat_kinds.tl`] and put it in
[`Kinds.ALL`]. Every list of kinds reads that list: `cosmic agent new
--kind`, `/default`, the help, the command list and the line's functions.

- `name`: the word `cosmic agent new --kind` and `/default` take.
- `agent`: who answers, as the person says it ("Claude Code").
- `app`: the app name its chats report to a frontend (herdr's OSC 7501
  `app`), as the agent reports itself where it runs alone (`claude-code`
  for Claude Code), so herdr shows the agent's name and icon.
- `command`: the command that runs a chat of the kind (`bridge` runs
  `cosmic agent bridge`).
- `start`: the command line after the program that starts a new chat
  (`{ "agent", "bridge" }`).
- `help`: the command's help and options, as [`Flags.Command`]. The
  command line refuses a command with no help, so a new kind needs it.
- `pick`: the word that picks the kind in the line's `/tab new`
  (`claude` for Claude Code), and what it is, for a person.
- `routed_models`: whether it takes OpenRouter models (`vendor/name`).
  Where it does not, a default model of that form is left out of its
  command line.
- `call`: how one tool call shows: name and input to a summary line, a
  code language, the code, and optionally a reply. [`Entries.call`] (the
  name and the input as JSON) is a good start.
- `ask` and `answers`: only where the agent asks the person for
  permission. `ask` turns a waiting request into the view's `ask`
  (summary, code, choices); `answers` are the line's functions that
  answer it (`/allow`, `/deny`).
- `once`: how to run a one-shot call of the agent, so the process that
  hosts it can ask it for the helpers in [`Kinds.HELPERS`]: `name` (the
  chat's title) and `summarize` (the lists' line on what the chat does
  now). Give the command line for `program` and a system prompt; the
  chat's words go on standard input, and the answer comes back on
  standard output (Claude Code: `claude -p` on Haiku, no tools). Leave
  it out where the chat names and sums itself up in its own process, as
  cosmic's does with its namer.

[`ChatView.view`] and [`cmd/cosmic/agent/chat_entries.tl`] have no branch
for any kind. Keep it so: what differs goes into the record.

## 2. the process

Write the command in its own module beside `bridge.tl` (Claude Code)
and `exec.tl` (a program that reaches a remote service,
over [the exec wire](exec-wire.md)). It takes the options `new` passes
it: `--model`, `--effort` and, after `--`, the first prompt's words. It
runs unheld, as the bridge does: only cosmic's own chat runs in the
sandbox, because its agent runs snippets in the same process.

The command does three things and leaves the rest to
[`ChatLoop.run`]:

1. **Find the frontend first,** before it reads or writes anything.
   Call `Fronts.open(r, again)`. `again` is the whole command line,
   program first, that starts this chat again. It names the chat by
   something this process knows now: a session id the agent takes
   (`--resume <uuid>` for Claude Code), or a key of the chat's own that
   the program makes its session by (`--key K`, sent as CreateSession's
   `key`). Where [`Fronts.open`] gives nil, refuse, with the reason
   it gives.
2. **Make the chat's state.** A record that `is ChatState.Chat`, plus
   what the agent's protocol needs (ids, a stream position). Translate
   the agent's events into it with the [`ChatState`] steps (`add`,
   `delta`, `taken`, `asking`, `answered`, `turn_ended`), and each line
   the person types with [`ChatState.typed`], which answers the line's
   own functions (`/rename`, `/login`, `/default`, trim) and says what
   the line asks of the agent: a prompt, an answer to an ask, or a
   stop. Keep these steps apart from the process ([`BridgeState`],
   [`ExecState`]), so that a test drives them with plain lines.
3. **Give a [`ChatLoop.Backend`]** and call `ChatLoop.run(r, backend,
   chat, again, { first = first_words })`. The backend has the kind, the state, and
   `connect(io)`: start one link to the agent (a child, a stream), or
   nil and why. A link has `typed(line)` (send what the line asks),
   `pump()` (run in a task of its own: take the agent's events into the
   state and call `io.changed("live" | "view")`, until the link ends),
   `close()` and, where it is needed, `start()` (resend the prompts an
   earlier link never took). The backend's hooks are optional:
   `helper(name, system, words)` for [`Kinds.HELPERS`], `save()` for
   what must outlive the process, `ended(by_person)`, and
   `rename(title)` where the agent itself takes a title.

Cosmic's own agent runs on the loop too, where a frontend draws its chat
([`cmd/cosmic/agent/cosmic_link.tl`]). Its link is a task that runs each
prompt as a turn of the session open in this process: a line typed
during a turn steers it, and the idle task keeps the prompt cache warm.
A held chat upgrades through the process outside the sandbox
([`Options.handoff`]), and the loop leaves the restart to the caller
([`Options.defer_restart`]), which closes the session first. With no
frontend, `cosmic agent chat` keeps its own terminal line and plain
print mode.

The loop does the rest the same for every kind: the input (pastes, or
keys where the chat draws in its own terminal), the view and status
writes, Ctrl-C and SIGTERM, `/exit`, `/stop`, Esc, the helpers, an
upgrade onto a newer cosmic between turns, and a new link where one
ends by itself (the chat shows why and waits for a line).

## 3. the one line

Name the process's function in `CHATS` in [`cmd/cosmic/agent/init.tl`]
(`bridge = Bridge.chat`). The build follows a require by its literal
name alone, so the record cannot name its module. A kind with no entry
there stops `cosmic agent` at its start. `layers_test.tl` finds the new
module by its require of [`cmd.cosmic.agent.fronts`], and holds it to the
bridge's rules (no herdr module, no `HC_TERMINAL_ID`).

A kind whose sessions are kept where no pane holds them can list them
for herdr's /agent, which knows only the agents its panes hold: add a
hook to `KEPT` in the same file, which gives the sessions newest first
(`cosmic agent herdr sessions` prints them, with `<command> --resume
<id>` to open each). Once the agent names its session, the chat calls
its frontend's `again` with a command line holding `--resume <id>`;
herdr's frontend then labels the terminal `cosmic.session=<id>`, so
/agent leaves an open session out. A held chat (one cosmic runs in a
sandbox) gets no label; /agent still knows a chat started with
`--resume <id>` by its command line.

A + menu entry in herdr is herdr's, not the kind's: add one to
[`Herdr.programs`] in [`cmd/cosmic/agent/herdr.tl`], with its own name and
icon, if herdr should offer the kind there.

## 4. the checks

- `bin/cosmic test cmd/cosmic/agent/layers_test.tl`: the new module
  names no frontend.
- `bin/cosmic test --all doc/guides/internal/chat-protocol.md`: the views it
  writes fit the schema. A field the view does not have goes into that
  page's schema first.
- A live check: start a chat with `COSMIC_CHAT_DIR` (an absolute
  folder) and `COSMIC_CHAT_NAME` set, type a prompt, and read
  `<dir>/<name>.json`. Then try it in herdr.

[`BridgeState`]: ../../cmd/cosmic/agent/bridge_state.tl
[`ChatLoop.Backend`]: ../../cmd/cosmic/agent/chat_loop.tl
[`ChatLoop.run`]: ../../cmd/cosmic/agent/chat_loop.tl
[`ChatState.typed`]: ../../cmd/cosmic/agent/chat_state.tl
[`ChatState`]: ../../cmd/cosmic/agent/chat_state.tl
[`ChatView.view`]: ../../cmd/cosmic/agent/chat_view.tl
[`cmd.cosmic.agent.fronts`]: ../../cmd/cosmic/agent/fronts.tl
[`cmd/cosmic/agent/bridge.tl`]: ../../cmd/cosmic/agent/bridge.tl
[`cmd/cosmic/agent/chat_entries.tl`]: ../../cmd/cosmic/agent/chat_entries.tl
[`cmd/cosmic/agent/chat_kinds.tl`]: ../../cmd/cosmic/agent/chat_kinds.tl
[`cmd/cosmic/agent/cosmic_chat.tl`]: ../../cmd/cosmic/agent/cosmic_chat.tl
[`cmd/cosmic/agent/cosmic_link.tl`]: ../../cmd/cosmic/agent/cosmic_link.tl
[`cmd/cosmic/agent/herdr.tl`]: ../../cmd/cosmic/agent/herdr.tl
[`cmd/cosmic/agent/init.tl`]: ../../cmd/cosmic/agent/init.tl
[`Entries.call`]: ../../cmd/cosmic/agent/chat_entries.tl
[`ExecState`]: ../../cmd/cosmic/agent/exec_state.tl
[`Flags.Command`]: ../../cosmic/flags.tl
[`Fronts.open`]: ../../cmd/cosmic/agent/fronts.tl
[`Herdr.programs`]: ../../cmd/cosmic/agent/herdr.tl
[`Kinds.ALL`]: ../../cmd/cosmic/agent/chat_kinds.tl
[`Kinds.HELPERS`]: ../../cmd/cosmic/agent/chat_kinds.tl
[`Options.defer_restart`]: ../../cmd/cosmic/agent/chat_loop.tl
[`Options.handoff`]: ../../cmd/cosmic/agent/chat_loop.tl
