# cosmic agent in herdr

[Herdr](https://github.com/herdrdev/herdr-app) is a desktop app for
terminals and coding agents. Its core, herdr-core (`hc`), keeps the
terminals running when the window closes and starts them again after a
reboot. `cosmic agent chat` knows when it runs in a herdr terminal. It
tells herdr what it is doing, asks to be started again after a reboot,
and writes the chat to a file that cosmic's own herdr mod draws. The mod
is the whole window: the chat, an input line, the model and where you
are. There is no terminal pane to look at.

This guide installs herdr, installs cosmic's kit in it, starts a chat,
and then explains what each part does.

## install herdr

On Linux or macOS (Apple silicon):

```text
curl -fsSL https://releases.herdr.dev/app/install.sh | sh
```

The installer puts `herdr-app` in `~/.local/bin`, and installs herdr-core
(`hc`) beside it when it is missing. Linux needs a desktop session and a
working Vulkan driver. On macOS, `brew install --cask herdr-app` also
works. Start the app once, so that it makes its home folder
(`~/.config/herdr-app` on every system, or `$HERDR_APP_HOME`).

## give the agent a key

Keep the key once, on the machine the chats run on:

```text
cosmic agent login anthropic
```

It asks for the key without showing it (or reads it from standard input:
`pbpaste | cosmic agent login anthropic`) and keeps it in settings.db
beside the sessions, readable by you alone. Every chat, and `cosmic agent
serve`'s page, reads it from there. `openrouter`, `anthropic-admin` and
`github` are kept the same way; `cosmic agent login` alone says which
are kept, and `--remove` lets one go.

In a chat, `/login anthropic <key>` does the same. The key never reaches
the model, the chat's log or the line's history, but it shows in the line
as you type it and goes to the chat through `hc send`: on a screen others
can see, use the command.

A variable in the environment wins over a kept key. A herdr terminal gets
the environment herdr-core started with, so `ANTHROPIC_API_KEY` (or
another credential; see `cosmic docs cosmic.agent.auth`) set where your
login shell sets it, or when the core starts, works too:

```text
ANTHROPIC_API_KEY=... hc server restart --fresh
```

Pass a key in the environment or on standard input, never as an
argument: arguments show in the process list.

## install cosmic's kit

```text
cosmic agent herdr
```

This writes cosmic's kit into herdr-app's home:

- `mods/cosmic/`: the mod (`main.js` and its parts `reader.js`, `ui.js`, `sky.js`, `shell.js`, `bar.js`, `line.js`, `form.js`, `draft.js`, `feed.js`, `lists.js`; `mod.json`, `icon.svg`),
  and its type in `fonts/`: IBM Plex Sans and Mono, as IBM publishes them,
  with their license (SIL Open Font License 1.1). herdr loads them at
  start, so the look does not depend on the fonts the machine has.
- `mods/cosmic-toast/`: a small mod that sends the layout's notifications
  to the line under the input box.
- `layouts/cosmic.json`: the `cosmic` layout, one block that holds the mod.
- `themes/pierre-dark-colorblind.json` (the layout's theme) and
  `themes/github-dark-colorblind.json`.
- `programs.json`: a Cosmic entry in herdr's + menu, which starts a new
  chat, and a `run` for herdr's own Claude Code entry, which starts
  bridge mode.
- `keys.json`: a `layout:cosmic` section, so that herdr's keys that
  would open a dialog open cosmic's line instead ("use the line" lists
  them). It goes only into a `keys.json` the app already made. A later
  install adds the keys the section lacks and keeps the ones you bound.

A chat (or a bridge) in a herdr terminal does the same at its start, so a new cosmic
updates the kit by itself. Each install rewrites only the files it wrote
before. A file you edit stays yours, and cosmic stops updating it; delete
it to get cosmic's copy back.

## start a chat

Switch to the cosmic layout (Ctrl+Shift+L cycles the layouts), or pick
Cosmic in the + menu. Type a prompt in the line at the bottom and press
Enter. With no chat yet, the line starts one in a new tab of the
focused space (a new space when there is none). From a shell in a herdr terminal,
`cosmic agent chat` works too.

A chat starts in the space's folder, as herdr keeps it. A cosmic chat
does not start in your home folder, where herdr's first space is: there
the line says so, and `/space new ~/src/api` makes a space in a
project folder for your chats.

## use the line

The line takes prompts, cosmic's functions and herdr's commands:

- A prompt goes to the chat. A prompt sent while the model works steers it.
  It shows in the log at once, dim with a dashed rule, until the chat has
  it; a dashed rule says it waits for the turn to take it, a plain one
  that the turn took it. While the turn waits on the model, "Thinking"
  breathes at the log's end with the seconds so far.
  Typing anywhere in the window types into the line. The empty line says
  what Enter does there: message cosmic (or Claude Code), filter a list,
  or answer what waits.
- Sending a prompt shows the log's end. While you read further up, new
  words do not move the log: a quiet "↓ new" at its foot takes you down.
- `/` lists the functions: `/agent` (this space's agents, below;
  `/agent login` or `/agent 2` shows one), `/tab new` (a new agent:
  `cosmic`, `claude` for Claude Code in bridge mode, or another agent
  herdr's + menu starts, such as `codex`, in a new tab; then its first
  prompt), `/space` (the spaces, below; `/space docs` shows one),
  `/space new ~/src/api` (a new space in that folder), `/rename` and
  `/close` (this tab; close asks OK? in the line first, as its
  terminals end; in the space list or an agent list, `/rename` names
  the space),
  `/stop` (stop the turn, listed only while one runs), `/exit` (end the
  chat), `/login` (keep a key, as `cosmic agent login` does),
  `/default` (what new chats start with), `/theme` and `/zoom` (the
  look) and `/settings` (herdr's Settings window), and `/help`: a new
  chat that has read this guide and answers your questions (`/help how
  do I resume a chat?`), or shows you around when you ask nothing. Its
  role (`--role herdr-help`) is herdr's, so a chat outside herdr
  refuses it. `/tab new` with the chat's own kind and `/help` keep the
  model and effort of the chat on screen. `/tab new` of an empty
  chat's kind gives that chat the prompt, and an empty chat you leave
  closes, so the lists show only chats that began. Enter on a function
  that takes no words runs it (`/ag` Enter opens `/agent`). A chat is
  named after its first turn, in a few words; until then it is "New
  chat". Esc stops a turn and keeps the words already written. Type on
  and it finds herdr's own commands too (`/layout.switch`), under a
  "herdr" rule, by a part of their name or by a word of what they do (4
  letters or more). Past 8 rows, a line says how many more. Up and Down
  pick, Tab fills the line, Enter runs.
- A function that needs words you did not type asks for them in the
  line, one at a time, like a form: `/tab new` asks which agent (its
  choices listed above the line), then the first prompt (Enter for
  none); `/space new` asks for the folder; `/login` the service, then
  the key (dots as you type it). A strip at the top of the box
  says the function, what you answered and what it asks now, as a
  usage line writes it: `<key>` where it is needed, `[prompt]` where
  Enter can leave it out. Enter
  answers, Backspace on an empty line goes back one, Esc puts the form
  away. Typing the words after the call works too: `/tab new claude
  fix the login test`.
- Esc steps back one thing at a time: the rows, then what is typed, then
  the turn (it stops it, and the log says "Stopped.").
- `/agent ` lists the agents of this space by title (type part of one;
  another program's agent is peeked at), `/space ` the spaces by name
  (Enter shows the space's latest chat), `/theme ` herdr's themes
  (starting on the one in use; one of the other lightness says when it
  would show) and `/tab new ` the agents it can start, each filtered
  as you type.
- `/agent` lists the agents of the shown space, one row each (herdr's
  tabs and panes are layout; a tab with no agent, a shell, stays in
  herdr's tab bar), and `/space` the spaces, in place of the chat; the
  line stays. First come the New rows: a new agent of each kind, or a
  new space; Enter on one asks for its first prompt, or its folder.
  Each row has how long since its last action finished
  ("now", "3m"), its title, and under the title a lighter line on what
  it does now (a cosmic chat's summary by the namer, else its last
  prompt). Rows come in groups by herdr's status, most done first, each
  named in one word: Ready (finished while you were away), Idle (waits
  for the next prompt), Asking (needs an answer), Working, New; in a
  group, newest activity first. Pinned agents (`/pin`, herdr's own
  pin, which every herdr client shows) come first, under Pinned. Under
  Not open come the sessions a service keeps that no tab holds (the
  cloud kind's): Enter opens one in a new tab. Agents of settled tabs fold at the end. A space goes in the group of its most done tab. Type
  to filter, Up and Down pick, Enter opens (a space lists its agents, a
  cosmic chat shows, another agent is peeked at), Esc goes back. One
  line under the box says where this is (cosmic / space / chat, each
  opening its level: the spaces, the space's agents, the chat), the
  model as people say it (Opus 5.5) and its effort, how the chat stands,
  and which of the chats it is. A tab that holds one cosmic chat takes the chat's title
  as its name, unless you named it yourself.
- In the cosmic layout no herdr dialog opens from a key. The keys that
  would open one open the line instead: the command palette
  (Ctrl+Shift+P) and Settings (Ctrl+,) at `/`, help at `/help `, the terminal picker
  (Ctrl+Shift+K) at `/agent `, a new tab or space asks which agent
  (`/tab new`), rename (F2)
  at `/rename ` and close tab at `/close`. On macOS the same keys with
  Cmd do the same.

## attach files

While the line is empty, the send ring shows a + in place of the send
star: click it to open the system's file picker, and pick one file or
several. Once you type or attach, it is the send ring again. While a
turn runs, the ring is a stop square when the line is empty (click to
stop, as Esc does) and a star with a spark when you have typed: Enter
steers the turn. Files dropped anywhere on the window attach too.
Each shows as a chip in the box, with its size; its × (or Backspace on
an empty line) takes it back. The next prompt carries them, and a prompt
of files alone is sent as it is. A function (`/allow`) leaves them for
the next prompt.

The mod sends only paths, never bytes. It first runs `cosmic agent
herdr attach`, which copies each file into
`<data>/agent/herdr-files/` (copies go after 7 days): a chat runs held
in a sandbox that reaches its data folder but not your files. The copies'
paths go as `[attach /path]` lines before the prompt, and the chat reads
each file, in a cosmic chat and in bridge mode alike:

- An image (PNG, JPEG, GIF or WebP, at most 3.75 MiB) goes to the model
  as an image. A model that takes no images refuses it, and the chat
  says so.
- A text file of at most 256 KB goes in the prompt, with its path.
- Any other file (a larger text, a PDF, a binary) is named with its
  path and size, so the model can read it itself where its tools reach.

The prompt keeps one line for each file, such as `[attached image
/home/me/shot.png (PNG, 120 KB)]`. The log draws those lines as chips
above your words, never the file's bytes. Click an image's chip, in the log or in the box, and the image pops out
over the chat at its own size, inside the window; a click or Esc puts it
away. herdr draws a mod's images only from its own home, so `cosmic agent
herdr attach` links `cosmic-files` there to the copies. Hover over a chip for its
path, and a file the chat could not take has a border in the theme's warning color and says why.

herdr gives a mod no image from the clipboard, so a pasted screenshot
does not attach: save it as a file, and pick or drop it. A path typed in
the line is only words; the + and a drop are the ways to attach.

For a chat on another machine, `cosmic agent herdr attach --to` also
sends each copy there (`hc put`), and the prompt names the copies
there. Its image chips come here with `cosmic agent herdr fetch`, so
herdr can draw them, and the reader opens its files there. Files and
comments kept for one chat stay with it: the mod sends them to no
other chat.

## images in the chat, and comments on them

Images the chat did not get from you show as chips too: a picture in
the conversation (a tool's result, a screenshot Claude Code read), and
an image file a reply or a run's output names by its absolute path
(.png, .jpg, .gif or .webp) where the chat can read it. cosmic copies
each once into `<data>/agent/herdr-files/seen/`, named by its bytes, so
herdr can draw it.

A popped-out image zooms: pinch, or hold cmd or ctrl and scroll, zooms
about the pointer, up to 8 times its own pixels. Zoomed in, scroll or
drag to pan. A double click goes between the whole image and twice
its fitted size.

Click the image to comment there: a numbered pin drops and a small box
opens beside it. Enter keeps the comment for the next prompt, as a chip
in the line (a click on the chip opens it again; its × or Backspace on
an empty line takes it back). cmd-Enter sends it now, alone. Esc closes
the box. Each comment goes as a `[point /path x y] words` line, before
the prompt's words, and the chat turns them into what the model reads,
image by image, with the image itself:

```text
[comments on image /…/herdr-files/seen/ab12/shot.png (1440x900)]
1. at x=640, y=212 (44% across, 24% down): make this button blue
```

x and y are in the image's own pixels. Your sent prompt shows its
comments as chips; a click pops the image out with those pins on it.
Comments kept for one chat go only to that chat.

## read files in the chat, and comment on them

A text file a reply or a run's output names by its absolute path
(.md, .txt and code: .lua, .tl, .js, .ts, .py, .go, .rs, .c, .zig,
.json, .yaml, .toml, .sh, .css, .html, .sql and a few more) shows as a
chip when the chat can read it, it is UTF-8, and it is at most 1 MiB.
cosmic does not copy it: the chip names the file itself.

Click the chip to open the file in the reader, over the chat. The
reader draws Markdown as Markdown, colors code by its language, and
shows other text as it is. It reads the file again while it is open,
so an edit the chat makes shows at once. `cosmic agent herdr doc PATH`
prints what the reader gets.

Select words to comment on them: a box opens where the selection
ends. Enter keeps the comment for the next prompt (a chip in the line),
and cmd-Enter sends it now, as for images. Markdown paints the words
of the comments you have not sent yet; sent comments live only in the
chat. Each one goes as a `[note /path start stop "words"] comment`
line (byte offsets in the file, end not included, and the words chosen
as a JSON string). If the file changes before you send, the paint
follows the words, and the chat finds them where they moved; words
that are gone are named by bytes. The chat turns them into:

```text
[comments on file /home/me/proj/notes.md (11 lines)]
1. line 8, on "Beans go in the middle bed.": use peas here instead
```

## comment on the chat itself

Select words in a reply, or in one of your own prompts, and a Comment
button shows where the selection ends (so words selected to copy keep
the keys); click it for the same comment box. Enter keeps the comment as
a chip in the line ("reply" or "your prompt"); cmd-Enter sends it now.
The words of comments you have not sent yet stay painted. Each goes as
a `[quote reply|prompt "words"] comment` line (the words as a JSON
string), and the chat turns them into:

```text
[comments on this chat]
1. on your reply, "Host.reply is needed to end the turn": why say this?
```

## read a chat

- Your prompts have a rule on their left. Hover over a prompt for its
  line of time and Copy, and over a reply for its own "Copy reply" line;
  each block shows only its own. Times read as how long ago ("now", "4m ago"); hover over one for its whole date.
- Runs that follow one another fold into one line, "Ran 3 actions". Click
  it to list the runs, and click a run to see its code and output. A run's
  line says what it does (the model's description, else what it runs or
  reads), and why it failed where it did; each line says how long it
  took, and hovering that adds when it began, in parens. Every line starts at
  the column's one left edge; its ▸/▾ mark stands at the right, after its
  words, as on every line that folds.
- Code is highlighted by herdr's editor. Teal is shown as Lua. Code past
  30 lines shows its first 30, with "Show all N lines" under it. The
  wheel over code scrolls the log; click the code to select in it.
- A run's output wraps, under a quiet "output" with Copy.
- A turn that failed says why in one sentence (an API's answer: what its
  status means and its message), with the whole answer under "Details".
- Copy shows on hover: beside a prompt's time (its Markdown), as "Copy
  reply" under a reply (its Markdown), at the
  corner of a code block (its code), on an open run line (its code), and
  on a run's output.
  The clipboard gets plain text.
- A new chat opens in five steps: black; a full starfield fades in;
  "cosmic" (in Plex Mono stars) shows in the middle as the rest fades,
  with no box yet; the word slides down to where the line's box is; its
  stars drift apart to the sides and the box fades in. The first key
  you press cuts it short and lands in the line.
- The box grows as you write, up to ten rows, then scrolls; long lines
  wrap. Enter sends; shift-Enter starts a new line. Line breaks show in
  the chat as written.
- The ring around the send mark fills as the chat uses its context, up
  to `CONTEXT_TARGET`. While the line is empty the ring holds a +
  (attach files; hovered, the box says so). Stars come in from the edges as it fills, and a
  shooting star passes at each tenth of the target. A chat's stars are
  its own.
- Below the line: cosmic / space / chat, then the agent, its model and
  effort, and which of the space's chats it is. A notification
  (a chat done, an agent that needs you) takes the model's line for six
  seconds, with a dot in its color; click it to go there. News of the
  chat on screen shows no notification: it is on screen already.
- In a narrow window (under 560 px, such as a split or a phone-sized
  window) the column fills the width, and the lists leave out their
  facts column.

## the chat's own terminal

Every chat also draws itself in its own terminal, as text: what herdr's
phone app and its other layouts show. cmd-j (ctrl-shift-j, or
`/terminal`) shows that terminal under the chat's line; cmd-j again
hides it, from a list too. The line keeps the keys; click the terminal
to type in it. In the cosmic layout ctrl-shift-j is cosmic's, so a
program in the terminal never gets it.
Drag its top edge to size it. In Settings > Look, "The chat's terminal"
can show it in place of the chat instead, with a bar under it; there
cmd-j, or "Chat" on the bar, comes back. Both are the same chat: type
or answer an ask in either one and the other follows. While the
terminal shows, herdr counts the chat read and focused, as it does for
any terminal.

## the chat's shell

`/shell` (or ctrl-`) switches the column to the chat's shell: a real
terminal, in the chat's folder, that fills the line's box. Type straight
into it; the keys go to the shell, so Esc and Ctrl-C are its own. Click
into it to give it the keyboard (selecting text, mouse programs). The
stars come in as the shell prints, as they do as a chat's context
fills. ctrl-`, `/shell` or the chat's crumb goes back to the chat.

Each chat has one shell. `cosmic agent herdr shell CHAT` finds it by
its label (`cosmic.shell=<terminal>`) or starts it: this machine's own
shell, with no parent, so herdr types no note of it into the chat, and
kept, so herdr-core gives it back after a reboot. Exit the shell to end
it; the next `/shell` starts a new one. Chats on other machines get a
shell there.

## Bridge mode: Claude Code in the mod

`cosmic agent bridge` runs Claude Code in a herdr terminal, and the mod
draws it as it draws a cosmic chat. `/tab new claude` in the line starts one,
and so does herdr's own Claude Code entry in the + menu once the kit is
installed (unless your `programs.json` already gives that entry a `run`
of its own). That entry is herdr's in every layout, so herdr's other
layouts start bridge mode too; there the chat draws in its terminal. To
get plain Claude Code back from the + menu, give the entry your own
`run` in `programs.json`: `"claude": { "run": ["claude"] }` inside
`programs`. A bridge chat reports itself as Claude Code (`claude-code`),
so herdr's lists, its notifications and the phone show Claude Code's
name and icon. It needs `claude` on PATH, signed in as usual. Outside
herdr it refuses: nothing would draw it, so run `claude` there.

Cosmic starts `claude -p` in stream-json mode as its child. Your prompts
go to it as messages, and its replies, runs and streamed words come back
to the view. A prompt sent during a turn steers it, as in Claude Code's
own screen: Claude Code adds it beside the next tool result, and Claude
goes on with your words within the same turn. A prompt sent after the
turn's last tool call runs as the next turn. Until Claude Code takes a
prompt, the log shows it at its end; then it moves to where Claude saw it.

Each permission Claude Code asks for shows as an OK? box in the line:
the tool, what it does (paths in mono) and its code (left out where it
only repeats the path), with Allow, Always (keeps the rule
Claude Code suggests) and Deny where the send mark was. Enter on an
empty line takes the first. Typing `/allow`, `/always` or `/deny [why]`
with the ask's number does the same, and `/answer 2 1` answers ask 2
with its option 1. A question shows one at a time: cosmic asks Claude
Code to ask each question on its own. Any other line typed while an ask waits denies it with
that line as the reason, as Claude Code's own "tell Claude what to do
differently" does, so Claude goes on with your words; for a question,
the line is the answer. Esc (or `hc interrupt`, which presses Esc) stops
the turn, denying any ask first. A prompt Claude Code has not taken yet
still runs after it, as the next turn.

Each answer stays in the log: the run's line says "you allowed" or "you
denied", and words you gave follow the run as your own message, under
the ask they answer. Claude Code's transcript has no record of the
answers, so cosmic keeps them in `<data>/agent/claude/<session>.asked.jsonl`.

The chat asks herdr to start `cosmic agent bridge --resume <id>` again
after a reboot or a crash; it reads its earlier messages from Claude
Code's own transcript, and the answers from cosmic's file. Only `/exit`
ends it for good. If Claude Code fails (a bad sign-in, a crash), the
chat stays open and says why, with what Claude Code wrote last; the
next line you type starts Claude Code again, with that line as its
prompt. `claude --resume <id>` in a plain terminal
opens the same session in Claude Code's own screen.

## chats on other machines

A space on another machine (one from `hc machine ls`, reached over ssh)
runs its chats there: cosmic, Claude Code, their keys, the repository
and the views all stay on that machine. `cosmic` must be on its PATH.
New chats in such a space start `cosmic` by name.

The mod runs here and cannot watch a folder there, so for each machine
with a chat it runs `cosmic agent herdr wait` on that machine (through
herdr-core). The command answers as soon as a view or its live file
changes, or after 50 seconds, and names the files; the mod reads them
with herdr's `readTextFile(path, {on})`. Prompts, answers and the stop
key go by the chat's full address (`box/t1`), as herdr routes them. The
cosmic there must be new enough to have `herdr wait`; until it answers,
the mod asks again every 5 seconds. The poll ends when the machine has
no cosmic chat (or bridge) left.

## upgrade running chats

A running chat keeps the cosmic it started with. Once a newer cosmic is
put in place, each chat moves onto it by itself between turns: it ends
its agent, starts again on the new cosmic in the same terminal (the
same process), and resumes its conversation. Claude Code goes on with
`--resume`, and cosmic's own agent with `--session`. A turn under way,
an ask, or a prompt waiting is finished first. `/upgrade` does it as
soon as the new cosmic is checked, or when the turn ends.

Install a new cosmic by renaming it over the old file
(`cp cosmic /opt/cosmic/cosmic.new && mv /opt/cosmic/cosmic.new
/opt/cosmic/cosmic`), never by copying over it: a running chat reads its
own file as it goes, and breaks when the file changes under it. A chat
watches the `cosmic` its PATH finds (a link is followed to its target),
the one it starts again with. Cosmic's chat keeps the options it was
started with but those that pick its session, and so does herdr's
restart after a reboot, `--sandbox off` and `--commands` among them;
a Claude Code chat keeps its `--effort`, and Claude Code its model. A chat
first checks that the new cosmic starts (`--version`), before it ends
its agent: where it does not, the chat stays on the old one and says
why. Each chat watches the
cosmic on its own machine, so chats on other machines upgrade when that
machine gets the new cosmic. Chats started before upgrades existed must
be started again once.

## change the look

The layout's `theme` names a file in `themes/`. Type `/theme ` in the
line to pick another (herdr keeps your pick for this layout), or set
`theme` in `layouts/cosmic.json` (an edited layout is yours from then
on). The mod takes every color from the theme's names, and the code
colors from its ANSI colors, so a theme changes all of it. `/zoom in`,
`/zoom out` and `/zoom reset` change the size of everything.

## how it works

```text
cosmic agent chat ──OSC 7501──▶ herdr-core: working, idle, error
                  ──OSC 7577──▶ herdr-core: how to start this chat again
                  ──writes────▶ <data>/agent/herdr/<terminal>.json (the view)
                  ──writes────▶ <data>/agent/herdr/<terminal>.live.json (words streaming in)
mod ──watches, reads──▶ those files, draws them
mod ──hc send──▶ the chat's terminal (the line's prompts, files as [attach /path] lines)

held chat (Linux sandbox) ──lines──▶ <data>/agent/herdr-reports/<terminal>.lines (reports)
                          ──lines──▶ <data>/agent/chat-calls/<terminal>.calls (terminal calls)
outer process ──reads──▶ them: signs the OSC reports, runs hc for the calls
```

- **Status.** The chat writes OSC 7501 to its terminal: working while a
  turn runs, idle when it ends (herdr shows the chat as done until you
  look at it), blocked while an ask waits (bridge mode), error when a
  turn fails.
- **Resume.** herdr-core gives each terminal a token
  (`OSC7577_TOKEN`). The chat signs an OSC 7577 report with it that says
  `cosmic agent chat --session <id>` (bridge mode: `cosmic agent bridge
  --resume <id>`) in its folder. After a reboot or a
  crash, the core starts that command again and the chat goes on. The
  core does this only for a kept terminal: herdr-app keeps the terminals
  it shows, and `hc run --keep` (or `hc keep <t>`) keeps one started from
  a shell. The core turns resume off when it runs as root.
- **The view.** The chat writes one JSON file for each terminal under
  `<data>/agent/herdr/` (`<data>` is cosmic's data folder,
  `~/.local/share/cosmic` on Linux). The file holds all the mod draws:
  the entries (prompts, replies split into prose and code, run groups),
  the model, the state, the context and the functions. A long chat moves
  its older turns, about 128 KB at a time, to page files beside the view
  (`<terminal>.p1.json` and on), each written once; the view lists them
  and keeps only the turns since. The mod draws the newest 60 entries,
  and reads a page only when you scroll back to it. [The chat protocol]
  defines the view and the pages, field by field; [the herdr contract]
  adds all else the kit reads from cosmic.
- **The live file.** While the model streams, the chat writes only the
  new words, at most every 150 ms, to `<terminal>.live.json` beside the
  view. It never rewrites the whole view for a stream. A code block shows
  only once its closing fence arrives, so it is highlighted from its
  first frame; until then the mod says "Writing code… N lines". The next
  view empties the live file.
- **The mod** draws. It watches the folder, rereads the files that
  changed, sends what you type with `hc send`, and writes what it
  measures. The logic stays in cosmic: the mod and the layout read
  nothing of cosmic's but [the chat protocol] and [the herdr contract],
  and tests hold cosmic's views to them.
- **A held chat.** On Linux a chat runs in a sandbox that drops every
  OSC its program writes. Its reports go as lines to
  `<data>/agent/herdr-reports/<terminal>.lines` instead, and the process
  outside the sandbox signs them and writes them to the terminal.

## herdr from a chat

A chat in herdr knows it: its prompt names its terminal and the calls its
runs reach herdr with.

- [`Host.terminals()`] lists the terminals, and `Host.terminal_read(t, lines)`
  reads one's screen.
- `Host.terminal_start(task, name)` starts a helper: a cosmic chat in a
  terminal of its own, a child of this one, with the parent's model. The
  task is the helper's first prompt, never its options: a helper gets no
  flags from the chat. `Host.terminal_send(t, text)`
  gives a helper its next prompt (only the chat's own helpers take one),
  and `Host.terminal_wait(t, seconds)` waits until it stops working (Esc
  ends the wait too).
- herdr types notes about a chat's helpers into it ("t9 fixer exited").
  The mod shows them as quiet lines, and the chat reads the helper.
- `Host.hc(args)` runs any `hc` command, but only in a chat started with
  `--commands` or `--sandbox off`: hc runs programs outside the sandbox,
  so a chat gets it only where its runs may run anything already.

A held chat cannot reach herdr-core from its sandbox. Its calls go as
lines to `<data>/agent/chat-calls/<terminal>.calls`, and the process
outside the sandbox runs `hc` and writes each answer beside it. That
process makes the calls file only where it answers it (an interactive
`cosmic agent chat`), so a held chat without one, such as `ask`, has no
herdr calls and its prompt does not name them.

## measure it

Each turn appends one JSON line to
`<data>/agent/herdr-perf/<terminal>.jsonl`: the turn's time, the time to
the first words, and how many views it wrote, their bytes and their time.
Every view carries `perf.at_ms`, the time it was written. The mod writes
what reading and drawing cost to `<data>/agent/herdr-perf/<terminal>.ui.json`
every 10 seconds, so the lag from write to screen can be read.

## when something is wrong

- **No chat appears.** Check that the chat runs in a herdr terminal:
  `hc ls` lists it, with `agent` cosmic. Outside herdr, chat writes no
  view, and bridge refuses to start.
- **A Claude Code chat says Claude Code exited.** What follows is what
  Claude Code wrote last: often a sign-in to renew (run `claude` once in
  a terminal there). Then type a line to start it again.
- **The chat fails at once.** The chat has no key: type `/login
  anthropic <key>`, or see "give the agent a key".
- **A key opens a herdr dialog in the cosmic layout.** `keys.json` lacks
  that key in its `layout:cosmic` section: run `cosmic agent herdr` once
  the app has made `keys.json`. A key you bound there yourself stays
  yours.
- **The text is not in Plex.** herdr loads the kit's fonts at start:
  restart the app after the first `cosmic agent herdr`.
- **The mod does not change after an update.** You edited a kit file, so
  it is yours. Delete it and run `cosmic agent herdr`.
- **The mod shows an error.** `herdr-app check ~/.config/herdr-app/mods/cosmic`
  checks it, and the mod's `console.log` goes to herdr-app's log.

[`Host.terminals()`]: ../../cosmic/agent/host.tl
[The herdr contract]: internal/herdr-contract.md
[The chat protocol]: internal/chat-protocol.md
