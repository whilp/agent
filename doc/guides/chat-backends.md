# adding an agent under the bridge

The bridge hosts one agent per chat and writes that chat in [the chat
protocol](chat-protocol.md). Two agents run under it today: cosmic's own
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
- `command`: the command that runs a chat of the kind (`bridge` runs
  `cosmic agent bridge`).
- `start`: the command line after the program that starts a new chat
  (`{ "agent", "bridge" }`).
- `help`: the command's help and options, as [`Flags.Command`]. The
  command line refuses a command with no help, so a new kind needs it.
- `pick`: the word that picks the kind in the line's `/agent new`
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

Write the command in its own module beside `bridge.tl`. It takes the
options `new` passes it: `--model`, `--effort` and, after `--`, the
first prompt's words. It runs unheld, as the bridge does: only cosmic's
own chat runs in the sandbox, because its agent runs snippets in the
same process. Its loop:

1. **Find the frontend first,** before it reads or writes anything.
   Call `Fronts.open(r, again)`. `again` is the whole command line,
   program first, that starts this chat again
   (`{ program, "agent", "<command>", "--resume", id }`). Where it gives
   nil, refuse, with the reason it gives where there is one (such as a
   relative `COSMIC_CHAT_DIR`).
2. **Say where it stands.** Call `chat.front.resume(0)` at start: with
   `again` given, the session number is not used. Call
   `chat.front.status(state)` on each change (idle, working, blocked,
   error). When the person ends the chat (`/exit` or the end of
   standard input), call `forget()` and then `status("clear")`.
3. **Read prompts.** One prompt comes at a time on standard input, as a
   bracketed paste: join its lines with [`Paste.joined`]. Expand the
   comment lines (`[attach]`, `[point]`, `[note]`, `[quote]`) with
   [`Attach.expand`], so the agent gets words and images. Answer the
   line's own functions yourself: `/stop` stops the turn and keeps the
   words so far, `/rename` names the chat ([`Name.rename`]), `/login` and
   `/default` go to [`Login.line`] and [`Defaults.line`].
4. **Keep the conversation as the Messages API has it.** Turn each of
   the agent's events into user and assistant messages with text,
   `tool_use` and `tool_result` blocks, plus the time each came. This
   one shape is what the view is built from.
5. **Write the chat.** Call `chat.show(view, now)` with a
   `ChatView.View`: `terminal = chat.name`, `cwd`, `model`, `effort`,
   `state`, `messages`, `ats`, `title`, `ask` and `kind = <your Kind>`.
   While words stream, put them in `live` and pass `now = false`:
   `ChatFiles` paces those writes (150 ms) and handles pages. Pass `now
   = true` when a message lands or the state changes.

6. **Upgrade between turns.** Take `Upgrade.watch(program)` at start.
   While idle (no turn, no ask, no prompt waiting, no helper at work),
   once `Upgrade.due(watch)` is true, or the person typed `/upgrade`
   (set `watch.asked`), check the new cosmic with
   `Upgrade.ready(program)` (where it does not start, show why in `note`
   and call `Upgrade.seen(watch)`), end the agent cleanly and call
   `Upgrade.restart(again, watch)`. It replaces the process with
   `again` on the newest cosmic, which resumes the chat. It returns
   only where the exec fails: show why in `note` and go
   on.

Keep the steps apart from the process, as [`BridgeState.take`] (one line from
the agent) and [`BridgeState.typed`] (one line from the person) are, so that a
test drives them with plain lines and no child process.

## 3. the one line

Name the process's function in `CHATS` in [`cmd/cosmic/agent/init.tl`]
(`bridge = Bridge.chat`). The build follows a require by its literal
name alone, so the record cannot name its module. A kind with no entry
there stops `cosmic agent` at its start. `layers_test.tl` finds the new
module by its require of [`cmd.cosmic.agent.fronts`], and holds it to the
bridge's rules (no herdr module, no `HC_TERMINAL_ID`).

A + menu entry in herdr is herdr's, not the kind's: add one to
[`Herdr.programs`] in [`cmd/cosmic/agent/herdr.tl`], with its own name and
icon, if herdr should offer the kind there.

## 4. the checks

- `bin/cosmic test cmd/cosmic/agent/layers_test.tl`: the new module
  names no frontend.
- `bin/cosmic test --all doc/guides/chat-protocol.md`: the views it
  writes fit the schema. A field the view does not have goes into that
  page's schema first.
- A live check: start a chat with `COSMIC_CHAT_DIR` (an absolute
  folder) and `COSMIC_CHAT_NAME` set, type a prompt, and read
  `<dir>/<name>.json`. Then try it in herdr.

[`Attach.expand`]: ../../cmd/cosmic/agent/attach.tl
[`BridgeState.take`]: ../../cmd/cosmic/agent/bridge_state.tl
[`BridgeState.typed`]: ../../cmd/cosmic/agent/bridge_state.tl
[`ChatView.view`]: ../../cmd/cosmic/agent/chat_view.tl
[`cmd.cosmic.agent.fronts`]: ../../cmd/cosmic/agent/fronts.tl
[`cmd/cosmic/agent/bridge.tl`]: ../../cmd/cosmic/agent/bridge.tl
[`cmd/cosmic/agent/chat_entries.tl`]: ../../cmd/cosmic/agent/chat_entries.tl
[`cmd/cosmic/agent/chat_kinds.tl`]: ../../cmd/cosmic/agent/chat_kinds.tl
[`cmd/cosmic/agent/cosmic_chat.tl`]: ../../cmd/cosmic/agent/cosmic_chat.tl
[`cmd/cosmic/agent/herdr.tl`]: ../../cmd/cosmic/agent/herdr.tl
[`cmd/cosmic/agent/init.tl`]: ../../cmd/cosmic/agent/init.tl
[`Defaults.line`]: ../../cmd/cosmic/agent/defaults.tl
[`Entries.call`]: ../../cmd/cosmic/agent/chat_entries.tl
[`Flags.Command`]: ../../cosmic/flags.tl
[`Herdr.programs`]: ../../cmd/cosmic/agent/herdr.tl
[`Kinds.ALL`]: ../../cmd/cosmic/agent/chat_kinds.tl
[`Login.line`]: ../../cmd/cosmic/agent/login.tl
[`Name.rename`]: ../../cmd/cosmic/agent/name.tl
[`Paste.joined`]: ../../cmd/cosmic/agent/paste.tl
