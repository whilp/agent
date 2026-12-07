# the chat model in herdr

This page maps cosmic's chat parts onto herdr's parts, on the desktop and
on the phone. It says where cosmic follows herdr's defaults, where it
keeps state of its own, and what to change. The other pages say how each
part works: [the chat protocol](chat-protocol.md) (what the bridge
writes), [the herdr contract](herdr-contract.md) (what only the herdr kit
reads), [adding an agent](chat-backends.md) and [cosmic in
herdr](herdr.md) (for a person).

Checked against `cosmic-agent/main` at 564e8697a (kit 79) and herdr-app
a5b0c75 (its `defaults/AGENTS.md` and `docs/labels.md`).

## the one rule

**The terminal is the chat.** A chat is one process in one herdr-core
terminal. Everything herdr shares between its clients hangs off that
terminal: its status, its title, its labels, its parent, its resume
command. The desktop mod is a richer way to look at the same terminal.
The phone shows the terminal itself. Neither one holds the chat.

## the layers

Four layers, top to bottom. `layers_test.tl` holds each to its rules.

1. **Agent.** Who answers. Cosmic's own agent
   ([`cmd/cosmic/agent/session.tl`] and `cosmic/agent`), Claude Code (a
   `claude -p` child), or a remote service (the cloud kind). The agent
   knows no frontend: no herdr module, no `HC_TERMINAL_ID`. That is a
   rule about code, not about the environment. The herdr variables do
   pass down: Claude Code inherits them, so its Bash can run `hc`, and
   helpers it starts get the chat as their parent. A held cosmic chat
   gets them too, but its sandbox cannot reach herdr-core's socket, so
   its terminal calls go out through the process outside
   (`host_calls.tl`). A sandbox policy that grants that socket would let
   it call `hc` itself.
2. **Kind.** One `Kind` record for each agent, in
   `cmd/cosmic/agent/chat_kinds.tl`: its name, its command, how its tool
   calls and asks show, what the line offers. Today: `cosmic` (`agent
   chat --new`), `bridge` (`agent bridge`, Claude Code) and `cloud`
   (experimental, left out of [`Kinds.OFFERED`]).
3. **Bridge.** The process in the terminal. Each kind's command is a
   backend of one loop, [`ChatLoop.run`] in `chat_loop.tl`. The backend
   turns its agent's events into `ChatState`. The loop does the rest the
   same for every kind: input, views, status, Esc, `/stop`, `/exit`,
   upgrade, restart. Backends: `cosmic_link.tl` (cosmic's agent,
   in-process), `bridge.tl` (Claude Code), `cloud.tl`. The bridge knows
   no herdr either: it asks [`Fronts.open`] for its frontend.
4. **Frontend.** Who draws the chat. [`Fronts.open`] picks one from the
   environment: herdr where `HC_TERMINAL_ID` is set, else any reader that
   sets `COSMIC_CHAT_DIR` and `COSMIC_CHAT_NAME`, else none. Each chat
   reports to its frontend through a `Front` (status, resume, again,
   forget, title) and writes its files through `ChatFiles`.

In herdr, one chat has three faces at once:

- **The terminal.** The loop draws the chat there with `ChatTerm`
  (`chat_term.tl`), from the same views, and reads keys there. This is
  what the phone and herdr's own layouts show.
- **The reports.** OSC 7501 status, OSC 2 title, OSC 7577 resume, and
  terminal labels (`hc label`). herdr-core keeps these for every client.
- **The files.** The view, the live words and the pages, in
  `<data>/agent/herdr/<terminal>.json` and beside it. Only the desktop
  mod reads them.

A held chat (cosmic's own, in its sandbox) cannot write OSC. It writes
report lines to `<data>/agent/herdr-reports/<terminal>.lines`, and the
process outside the sandbox signs and sends them ([`Front.lines`],
[`Front.relay`]).

## herdr's parts, and what cosmic puts in each

### machine

herdr: each machine runs its own herdr-core. A space is on one machine.

Cosmic: a chat runs on the space's machine. The mod reads local views
with `watchFolder`, and remote views with `cosmic agent herdr wait` (a
long poll) and `readTextFile {on}`. Attachments go to a remote chat with
`herdr attach --to <machine>/<terminal>`.

Phone: connects to each machine's herdr-core over SSH. It reads no files.

A remote service (the cloud kind, or any service behind an API) is not a
herdr machine. Its chat is a local process, `cosmic agent cloud`, in a
local terminal, which talks to the service. So it works like any other
chat: status, title, resume and the phone all go through that local
terminal. Only a host that runs its own herdr-core is a machine.

### space

herdr: a place to work, on one machine. Unnamed, it is called after its
first terminal's folder.

Cosmic: no space state of its own. `/space` lists herdr's spaces.
`/space new` calls `space.new` with a folder that `cosmic agent herdr
folder` finds (it expands `~`). The mod's folder layer is gone (kit 70).

Phone: shows each space's name on its rows.

### tab

herdr: a piece of work in a space. Unnamed, the tab bar shows its
agent's live terminal title. The + menu opens agents in unnamed tabs.

Cosmic: one chat per tab. `/tab new` and cmd-n call `tab.new` (or
`space.new` with no space). The mod names no tab: herdr's tab bar shows
the chat's title, which the chat writes by OSC 2. A tab an older kit
named after its chat goes back to herdr's name once (`unnameTabs`).

Phone: has no tabs. It lists terminals.

### terminal and pane

herdr: every pane that runs a program is a core terminal. herdr-app
keeps it (`keep`). Closing the pane ends the terminal.

Cosmic: the chat process is the terminal's program. In herdr's own
layouts the pane shows `ChatTerm`. In the cosmic layout the stack shows
the mod in front, and the same terminal sits behind it (`agent:
focused`): cmd-j shows it under the line, or in place of the chat.

Phone: shows the terminal, about 46 columns wide in portrait. `ChatTerm`
cuts run lines to the width.

### agent and status

herdr: a terminal is an agent once its program reports OSC 7501. States:
working, blocked, idle, error. Idle after a turn shows as done until a
person looks.

Cosmic: every chat reports through [`Herdr.direct`], with its kind's
app ([`Kind.app`]): `cosmic` for cosmic's own and the cloud kind,
`claude-code` for the bridge, as Claude Code reports itself. So herdr
shows a bridge chat with Claude Code's name and icon. Blocked says on what
(`kind=permission` or `question`) and what it asks (`msg`). An error says
why. The chat clears its status when it ends.

Phone: the Inbox groups by this status: needs you, done, working, idle.

### title

herdr: the terminal's title (OSC 0 or 2). The tab bar, the agents list
and the phone's rows all show it.

Cosmic: once the chat is named, `ChatFiles` calls [`Front.title`], which
writes OSC 2 (at most 60 characters, [`Herdr.TITLE_MOST`]). A held chat
sends a `title` line instead.

### read state (seen)

herdr: the label `herdr.seen=<turn>` on the terminal. A client writes it
when a person really looks at the agent. herdr-app writes it for
terminals it draws, in an active window.

Cosmic: in herdr's own layouts the chat is a terminal on screen, so
herdr-app marks it seen itself. In the cosmic layout the mod is in
front and the terminal is hidden, and herdr-app marks only terminals it
draws. So the mod marks the chat on screen: when `agents()` says done,
it runs `cosmic agent herdr seen <terminal>`, which raises the label
with `hc get` and `hc label`, never lowers it. herdr has `terminal.pin`
for pins but no command for seen, so this must go through `hc`. The
unseen dot is herdr's done; the mod keeps no seen state of its own.

Phone: reads and writes the same label (swipe right marks read).

### pin

herdr: the label `herdr.pinned=1`. Mods pin with `terminal.pin` and read
`pinned` from `agents()`.

Cosmic: `/pin` runs `terminal.pin`. `/agent` lists pinned chats first.
No pin state of its own.

Phone: reads and writes the same label (swipe right pins).

### order

herdr: mods publish the agent order with `setAgentOrder`, and
`agent.next`, `agent.prev` and `agent.select` follow it.

Cosmic: `/agent` publishes its rows' order. herdr's keys walk it:
alt-up and alt-down on Linux, cmd-[ and cmd-] on macOS. The cosmic
layout leaves both alone; alt-[ and alt-] go back and forward in the
mod.

### helpers

herdr: terminals an agent starts with `hc run` are its sub-agents
(`parent`). They belong to the parent's tab, without a pane.

Cosmic: [`Host.terminal_start`] runs `hc run --bg -- cosmic agent chat
--new ...`, so herdr records the chat as the parent. A held chat asks the
process outside to run it (`host_calls.tl`).

Phone: lists them under the parent ("Helpers of ...").

### resume after a reboot

herdr: a kept terminal that is lost reruns its OSC 7577 command, else
gets a shell. The core refuses 7577 when it runs as root.

Cosmic: [`Front.resume`] and [`Front.again`] send the command: `cosmic agent
chat --session <n>` for cosmic's chats, `cosmic agent bridge --resume
<uuid>` for Claude Code, `cosmic agent cloud --resume <id>` for the
cloud. [`Front.forget`] clears it when the person ends the chat.

Once an agent names its session, herdr's front also sets the label
`cosmic.session=<id>`. That is not a second resume: it is how `/agent`
knows a session is open. herdr-core keeps a terminal's 7577 command
private (`resume` is in its `PRIVATE` list in `terminals.rs`, and a test
holds that it is never shown), so no client can read it back. Where a
chat starts with `--resume <id>`, its command line already says it;
the label covers a chat whose agent names the session later.

### upgrade

Not a herdr part. A chat that sees a newer cosmic file replaces itself
between turns ([`Proc.exec`]), so the process id, the terminal and the
resume record stay. `/upgrade` does it now.

### layout, keys, + menu, theme

herdr: layouts, `keys.json`, `programs.json` and themes are files in
herdr-app's home. Shipped ones are herdr's.

Cosmic: a chat's start installs the kit there ([`Herdr.install`]): the
`cosmic` and `cosmic-toast` mods, `layouts/cosmic.json`, two themes, the
Plex fonts, a `layout:cosmic` keys section and two + menu entries.
Files the person changed are left. A kit from an older cosmic leaves a
newer one alone ([`Herdr.KIT_VERSION`]). The phone uses none of these.

### the line

Not a herdr part. The mod's line sends a prompt with `hc send` (one
bracketed paste). The phone's compose button sends the same. `Paste`
joins a paste into one prompt in every chat.

## desktop and phone, side by side

Starting a chat.
- Desktop: + menu (Cosmic, or Claude Code, which runs the bridge), cmd-n,
  or `/tab new`.
- Phone: not from cosmic. A chat started on the desktop shows up.

Reading a chat.
- Desktop, cosmic layout: the mod draws the view. cmd-j shows the
  terminal.
- Desktop, herdr's layouts: the terminal shows `ChatTerm`.
- Phone: the terminal shows `ChatTerm`.

Typing.
- Desktop, mod: the line, sent with `hc send`.
- Terminal and phone: `ChatTerm` reads keys. The phone's compose sends a
  bracketed paste.

Answering an ask.
- Desktop, mod: OK? in the line, or `/allow`, `/deny`.
- Terminal and phone: the ask shows in the live area. A number answers
  it.

Stopping a turn.
- Desktop: Esc, or `/stop`.
- Phone: swipe left sends Esc.

Lists.
- Desktop: `/agent` and `/space` in the mod, from herdr's `agents()` and
  `spaces()`. herdr's own sidebar shows the same agents.
- Phone: the Inbox, from status, title and labels.

Seen and pins.
- Both: the labels `herdr.seen` and `herdr.pinned`.

Pictures.
- Desktop: + or a drop. `cosmic agent herdr attach` copies the file to
  `<data>/agent/herdr-files` and sends `[attach <path>]`.
- Phone: compose uploads a photo and types its path. See difference 4.

## where cosmic differs from herdr, and what to do

Fixed in 564e8697a (kit 79), after review:

- Bridge chats report `claude-code`, so herdr shows Claude Code, not
  "Cosmic". Layout props carry every kind's app (`apps`); the mod knows
  a chat of another app by its view.
- The mod names no tabs.
- The mod keeps no seen times (`chats.seen` is gone). `chats.place`,
  where each chat was read to, stays: it is this screen's own state.
- `/agent new` is `/tab new`.
- cmd-[ and cmd-] are herdr's again in the cosmic layout and the line.
- The herdr guide says how to give the + menu's Claude Code entry back
  to plain `claude`.

Still open:

1. **Seen goes through a process.** The mod runs `cosmic agent herdr
   seen`, because herdr has no mod command for it. Recommend: ask herdr
   for `terminal.seen`, as `terminal.pin` is for pins, or for herdr-app
   to count a terminal as seen while the agent's mod view of it is on
   screen.
2. **The views are files cosmic owns.** herdr has no place for a
   transcript: labels are for small values, and `doc.get`/`doc.set` for
   small app-wide state. Recommend: keep. The phone does not need them,
   because the terminal draws the chat.
3. **Claude Code's + menu entry runs the bridge,** in every layout.
   Will chose this. Recommend: keep.
4. **Pictures arrive as paths.** herdr's own way: a file dropped or
   pasted on a terminal is pasted as its path (`terminal.paste`); on
   another machine herdr copies it there first (`terminal.paste_image`).
   The phone's compose does the same with a photo. The program reads the
   path itself, as Claude Code does. Cosmic takes files only from
   `[attach <path>]` lines ([`Attach.split`]), so a bare path reaches the
   model as text. Recommend: let [`Attach.split`] take a pasted line that
   is only the path of a file that exists (shell-quoted or not), so the
   terminal, herdr's drops and the phone all work as herdr means. The
   mod's `[attach]` can stay for files it copies.
5. **Closed chats leave herdr.** `/agent`'s "Not open" lists only
   sessions a service keeps (`KEPT` in `init.tl`, the cloud kind
   today). Recommend: add `KEPT` hooks for cosmic's sessions
   (sessions.db) and Claude Code's transcripts, each for the space's
   folder. The phone still cannot reopen them; that needs herdr.
6. **The cosmic layout rebinds herdr's dialog keys** (cmd-n, cmd-t,
   cmd-p, cmd-w, cmd-j and the rest). Only in the cosmic layout, and only
   in a `keys.json` that exists. Recommend: keep.

## checked live

In herdr-app with herdr-core as an unprivileged user, at 564e8697a with
Haiku and Claude Code:

- Cosmic's own chat in herdr's main layout draws `ChatTerm` in its
  terminal. A prompt sent with `hc send`, and one typed in the terminal,
  both ran. The tab bar showed the chat's title from OSC 2, on an
  unnamed tab.
- The same chat in the cosmic layout: the mod drew it.
- `/tab new claude` started a bridge chat. herdr's tab bar and pane
  header showed Claude Code's name and icon (`app=claude-code`). The mod
  drew it, and marked it seen (`herdr.seen=1`).

Not yet checked: any of this on a real phone. The terminal face was
checked in a 46 by 40 pty with Claude Code and a mock API.

[`Attach.split`]: ../../cmd/cosmic/agent/attach.tl
[`ChatLoop.run`]: ../../cmd/cosmic/agent/chat_loop.tl
[`cmd/cosmic/agent/session.tl`]: ../../cmd/cosmic/agent/session.tl
[`Front.again`]: ../../cmd/cosmic/agent/front.tl
[`Front.forget`]: ../../cmd/cosmic/agent/front.tl
[`Front.lines`]: ../../cmd/cosmic/agent/front.tl
[`Front.relay`]: ../../cmd/cosmic/agent/front.tl
[`Front.resume`]: ../../cmd/cosmic/agent/front.tl
[`Front.title`]: ../../cmd/cosmic/agent/front.tl
[`Fronts.open`]: ../../cmd/cosmic/agent/fronts.tl
[`Herdr.direct`]: ../../cmd/cosmic/agent/herdr.tl
[`Herdr.install`]: ../../cmd/cosmic/agent/herdr.tl
[`Herdr.KIT_VERSION`]: ../../cmd/cosmic/agent/herdr.tl
[`Herdr.TITLE_MOST`]: ../../cmd/cosmic/agent/herdr.tl
[`Host.terminal_start`]: ../../cosmic/agent/host.tl
[`Kind.app`]: ../../cmd/cosmic/agent/chat_kinds.tl
[`Kinds.OFFERED`]: ../../cmd/cosmic/agent/chat_kinds.tl
[`Proc.exec`]: ../../cosmic/proc.tl
