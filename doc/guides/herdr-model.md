# the chat model in herdr

This page maps cosmic's chat parts onto herdr's parts, on the desktop and
on the phone. It says where cosmic follows herdr's defaults, where it
keeps state of its own, and what to change. The other pages say how each
part works: [the chat protocol](chat-protocol.md) (what the bridge
writes), [the herdr contract](herdr-contract.md) (what only the herdr kit
reads), [adding an agent](chat-backends.md) and [cosmic in
herdr](herdr.md) (for a person).

Checked against `cosmic-agent/main` at da2af87b8 (kit 78) and herdr-app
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
   knows no frontend: no herdr module, no `HC_TERMINAL_ID`.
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

Cosmic: one chat per tab. `/agent new` and cmd-n call `tab.new` (or
`space.new` with no space). The mod also renames a tab after its chat's
title (`nameTabs` in `main.js`). See difference 2.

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

Cosmic: every chat reports through [`Herdr.direct`]. Blocked says on what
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

Cosmic: the cosmic layout draws no terminal, so herdr-app never marks a
chat seen there. The mod runs `cosmic agent herdr seen <terminal>` for
the chat on screen when `agents()` says done. That raises the label with
`hc get` and `hc label`, never lowers it. The unseen dot follows herdr's
done and idle. See differences 3 and 4.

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
layout takes cmd-[ and cmd-] for itself (difference 9).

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
cloud. [`Front.forget`] clears it when the person ends the chat. Once an
agent names its session, herdr's front also sets the label
`cosmic.session=<id>`.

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
  or `/agent new`.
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
- Phone: compose uploads a photo and types its path. See difference 7.

## where cosmic differs from herdr, and what to do

1. **Claude Code chats say they are cosmic.** [`Herdr.direct`] reports
   `app=cosmic` for every kind. herdr's program table takes an agent's
   own report first, so a bridge chat shows as "Cosmic" in herdr's
   sidebar, its toasts and the phone, not as Claude Code. The mod finds
   its chats by that app name (`mine` in `main.js`). Recommend: add an
   `app` field to each `Kind` (`claude-code` for the bridge, as Claude
   Code reports itself) and report it. Let the mod find its chats by the
   view file it already reads, or by a terminal label (`cosmic.chat=1`)
   that the chat sets at start.
2. **The mod names tabs.** `nameTabs` calls `tab.rename` with the chat's
   title. That writes a name into herdr's shared layout document and
   marks the tab named, so it stops following the live title. herdr's
   tab bar already shows the agent's live title for an unnamed tab, and
   the chat now writes that title by OSC 2. Recommend: remove
   `nameTabs`. Let [`Front.title`] carry the name.
3. **The mod keeps its own seen times.** `markSeen` writes
   `chats.seen` (when the person last looked at each chat) beside the
   views, and `unseenSince` uses it for a working chat. That is a second
   copy of herdr's read state, and other clients never see it.
   Recommend: drop `chats.seen`, and take unseen from herdr's status and
   `herdr.seen` alone. Keep `chats.place` (where each chat was read to):
   that is this screen's own state, which herdr says stays local.
4. **Seen goes through a process.** herdr gives mods `terminal.pin` but
   no command to mark an agent seen, so the mod runs `cosmic agent herdr
   seen`, which runs `hc get` and `hc label`. Recommend: keep it, and ask
   herdr for a `terminal.seen` command, as `terminal.pin` is for pins.
5. **The views are files cosmic owns.** herdr has no place for a
   transcript: labels are for small values, and `doc.get`/`doc.set` for
   small app-wide state. So the views stay files, polled on remote
   machines. Recommend: keep. This is the one big state cosmic must own,
   and the phone does not need it because the terminal draws the chat.
6. **Claude Code's + menu entry runs the bridge.** [`Herdr.programs`] adds
   `claude = { run = cosmic agent bridge }` to `programs.json` where the
   person has no `claude` entry. That changes herdr's Claude Code entry
   in every layout, not only the cosmic one. Will chose this, and with
   `ChatTerm` the bridge now draws in any layout. Recommend: keep, and
   say it in the herdr guide, with how to undo it (a `claude` entry of
   the person's own).
7. **Phone pictures arrive as bare paths.** The chat takes files only
   from `[attach <path>]` lines ([`Attach.split`]). A path the phone types
   reaches the model as text, and a held chat's sandbox may not read it.
   Not checked on a real phone. Recommend: try it on the phone, then let
   [`Attach.split`] take a lone line that names an image file that exists.
8. **Closed chats leave herdr.** herdr forgets a terminal that is
   closed. `/agent`'s "Not open" group lists only sessions a service
   keeps (`KEPT` in `init.tl`, the cloud kind today). A closed cosmic or
   Claude Code chat can be reopened only by its command line. Recommend:
   add `KEPT` hooks for cosmic's sessions (sessions.db) and Claude Code's
   transcripts, each for the space's folder, so `/agent` can reopen
   them. The phone still cannot reopen them; that needs herdr.
9. **The cosmic layout rebinds herdr's keys.** The `layout:cosmic`
   section points cmd-n, cmd-t, cmd-p, cmd-w, cmd-j and herdr's dialog
   keys at the mod. It applies only in the cosmic layout, and only to a
   `keys.json` that exists. One clash: on macOS herdr walks agents with
   cmd-[ and cmd-], and the cosmic layout takes those for back and
   forward. Recommend: keep the section, but give cmd-[ and cmd-] back
   to herdr; alt-[ and alt-] already go back and forward.

## not yet checked live

- Cosmic's own chat drawing `ChatTerm` in a herdr terminal (since
  1867ba869). Tests cover it. No one has looked at it in herdr.
- Any of this on a real phone. The terminal faces were checked in a
  46 by 40 pty with Claude Code and a mock API.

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
[`Herdr.programs`]: ../../cmd/cosmic/agent/herdr.tl
[`Herdr.TITLE_MOST`]: ../../cmd/cosmic/agent/herdr.tl
[`Host.terminal_start`]: ../../cosmic/agent/host.tl
[`Kinds.OFFERED`]: ../../cmd/cosmic/agent/chat_kinds.tl
[`Proc.exec`]: ../../cosmic/proc.tl
