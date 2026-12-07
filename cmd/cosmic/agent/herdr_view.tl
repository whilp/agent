--- The herdr kit's own parts of what cosmic gives it, beside the chat protocol ([`cmd.cosmic.agent.chat_view`]): the
--- line's herdr functions ([`HerdrView.functions`]), the layout's props ([`HerdrView.layout`]), and what the kit's
--- commands print (`cosmic agent herdr wait`, `attach`, `fetch`, `folder`, `shell`, `doc`). [`cmd.cosmic.agent.herdr_schema`]
--- is its schema, and doc/guides/internal/herdr-contract.md's doctest builds each of these here and holds it to that schema. Pure: it reads and writes
--- nothing. `cmd.cosmic.agent.herdr` writes the views' frontend glue, reports to herdr-core and installs the kit.
---
---     local fs = Json.array_of(HerdrView.functions("cosmic"))!
---     assert(Json.object_of(fs[1])!["call"] == "/agent")
--- @public

local Attach = require("cmd.cosmic.agent.attach")
local ChatView = require("cmd.cosmic.agent.chat_view")
local Json = require("cosmic.json")
local Kinds = require("cmd.cosmic.agent.chat_kinds")
local LineKeys = require("cmd.cosmic.agent.line_keys")

local record HerdrView
  type Function = ChatView.Function
  --- herdr's functions on the line, after the chat's own ([`ChatView.FUNCTIONS`]), in the order the mod lists them.
  FUNCTIONS: {Function}
  --- The app name every chat cosmic writes a view of reports to herdr (OSC 7501), whatever agent answers in it: the
  --- mod knows its chats by it (the layout's `app`).
  APP: string
  --- The role of a chat /help starts (`--role herdr-help`), and its first prompt where /help is given none.
  HELP_ROLE: string
  --- One session a kind keeps where no herdr pane may hold it (a service's): its id, title, state and when it last
  --- changed (ms).
  record Session
    id: string
    title: string
    state: string
    at: integer
  end
  --- A kind's sessions, as its hook gave them, or why it could not.
  record Kept
    --- The kind's name, or an exec agent's ([`cmd.cosmic.agent.exec_agents`]), which herdr shows by each session.
    kind: string
    command: string
    --- The flag its command takes a session's id by: --resume, --session for cosmic's chat.
    flag?: string
    --- The words after `program agent` that open a session, before its id, where `command` and `flag` are not
    --- enough: an exec agent's `exec --agent NAME --resume`.
    opens?: {string}
    sessions: {Session}
    error?: string
  end
  HELP_FIRST: string
end

HerdrView.FUNCTIONS = {
  { call = "/agent", act = "agents", about = "Pick an agent of this space in the line, or show one by its title or number: /agent login", word = "may" },
  { call = "/space", act = "spaces", about = "Pick a space in the line, or show one by its name: /space docs", word = "may" },
  { call = "/space new", act = "new_space", about = "Make a space in a folder, its first chat a new agent", word = "must",
    args = { { name = "folder", ask = "Which folder? Such as ~/src/api", required = true, rest = true } } },
  { call = "/rename", act = "rename", about = "Name this tab (in a list, its space): /rename fix login", word = "must",
    args = { { name = "name", ask = "Its new name", required = true, rest = true } } },
  { call = "/close", act = "close", about = "Close this chat's pane and end its terminal (the tab, where it is the last pane)" },
  { call = "/terminal", act = "terminal", about = "Show or hide this chat's own terminal, as the phone shows it (cmd-j)" },
  { call = "/pin", act = "pin", about = "Pin this chat, or unpin it: herdr's pin, which every herdr client shows" },
  { call = "/shell", act = "shell", about = "Switch to this chat's shell, in its folder, and back (ctrl-`)" },
  { call = "/theme", act = "theme", about = "Use another theme: /theme atom-one-dark", word = "must",
    args = { { name = "theme", ask = "Which theme?", required = true, more = true } } },
  { call = "/zoom", act = "zoom", about = "Make everything bigger or smaller: /zoom in, out or reset", word = "must",
    args = { { name = "how", ask = "Bigger, smaller or as it was?", required = true, choices = {
      { value = "in", about = "Bigger" }, { value = "out", about = "Smaller" }, { value = "reset", about = "As it was" } } } } },
  { call = "/settings", act = "settings", about = "Open herdr's Settings window" },
}
HerdrView.APP = "cosmic"
HerdrView.HELP_ROLE = "herdr-help"
HerdrView.HELP_FIRST = "How do I use cosmic in herdr? Show me around."

--- herdr's functions on the line, as the mod takes them: [`HerdrView.FUNCTIONS`] and /help, which starts a chat with
--- `program` that knows cosmic in herdr. The mod lists them after the chat's own, leaving out a call the chat has.
function HerdrView.functions(program: string): Json.Value
  local out: mut {Json.Value} = {}
  for _, f in ipairs(HerdrView.FUNCTIONS) do
    out[#out + 1] = ChatView.function_json(f)
  end
  out[#out + 1] = { call = "/help", act = "help",
    about = "Ask a new chat about cosmic and herdr; the rest of the line is your question", word = "may",
    argv = Json.array({ program, "agent", "chat", "--new", "--role", HerdrView.HELP_ROLE }), first = HerdrView.HELP_FIRST }
  return Json.array(out)
end

--- What `cosmic agent herdr wait` prints, for a mod on another machine that cannot watch the folder: {dir, now,
--- changed}, `changed` the names of `files` (name -> modified at, in ms) modified at or after `since` (all where
--- nil), sorted; `now` is the `since` of the next wait. At, not after: a write in the same millisecond as the last
--- look is read again, never missed.
---
---     local out = HerdrView.changes("/d", { ["t3.json"] = 20, ["t4.json"] = 5 }, 30, 10)
---     assert(Json.string_of(Json.array_of(out["changed"])[1]) == "t3.json" and out["now"] == 30)
function HerdrView.changes(dir: string, files: {string: integer}, now: integer, since?: integer): {string: Json.Value}
  local changed: mut {string} = {}
  for name, at in pairs(files) do
    if since == nil or at >= since then changed[#changed + 1] = name end
  end
  table.sort(changed)
  local names: mut {Json.Value} = {}
  for _, name in ipairs(changed) do
    names[#names + 1] = name
  end
  return { dir = dir, now = now, changed = Json.array(names) }
end

--- `text` as it goes between a JSON string's quotes.
local function in_json(text: string): string
  return Json.quote(text):sub(2, -2)
end

--- The kit's layout `text` (its layout.json) with the cosmic mod's props filled in: `dir` the folder of the views,
--- `perf` the folder beside it the mod writes what it measures to (the views' folder, "-perf", beside the chats' perf
--- lines), `app` the app name cosmic's own chats report ([`HerdrView.APP`]), `apps` every kind's, `argv` starting new chats with `program`, `functions` the line's before any chat says (the chat's own, then herdr's), and `line_keys` the
--- keys that edit the line ([`LineKeys.KEYS`]).
---
---     local text = HerdrView.layout('{"dir": "@VIEWS@", "perf": "@PERF@"}', "/v", "cosmic")
---     assert(text == '{"dir": "/v", "perf": "/v-perf"}')
function HerdrView.layout(text: string, views: string, program: string): string
  local out = text:gsub("@VIEWS@", function(): string return in_json(views) end)
  out = out:gsub("@PERF@", function(): string return in_json(views .. "-perf") end)
  out = out:gsub("@PROGRAM@", function(): string return in_json(program) end)
  out = out:gsub("@APP@", function(): string return in_json(HerdrView.APP) end)
  -- Every kind's app name, once each: a chat of any kind may report one ([`Kinds.Kind`] `app`).
  local apps: mut {Json.Value} = {}
  local had: mut {string: boolean} = {}
  for _, k in ipairs(Kinds.ALL) do
    if had[k.app] == nil then
      had[k.app] = true
      apps[#apps + 1] = k.app
    end
  end
  local apps_json, _ = Json.encode(Json.array(apps))
  out = out:gsub("\"@APPS@\"", function(): string return apps_json or "[]" end)
  -- Before any chat says: the chat's own functions, then herdr's.
  local all: mut {Json.Value} = {}
  for _, list in ipairs({ ChatView.functions(program), HerdrView.functions(program) }) do
    for _, f in ipairs(Json.array_of(list) or {}) do
      all[#all + 1] = f
    end
  end
  local functions, _ = Json.encode(Json.array(all))
  out = out:gsub("\"@FUNCTIONS@\"", function(): string return functions or "[]" end)
  local keys: mut {string: Json.Value} = {}
  for key, edit in pairs(LineKeys.KEYS) do
    keys[key] = edit
  end
  local line_keys, _ = Json.encode(keys)
  out = out:gsub("\"@LINE_KEYS@\"", function(): string return line_keys or "{}" end)
  return out
end

--- What `cosmic agent herdr folder PATH` prints (doc/guides/internal/herdr-contract.md, `folder`): `path` as an absolute
--- folder, ~ being `home` and a relative path under it, where `is_dir` finds one; else why not.
function HerdrView.folder(path: string, home: string, is_dir: function(path: string): boolean): {string: Json.Value}
  local p = path:gsub("^%s+", ""):gsub("%s+$", "")
  if p == "" then return { error = "name a folder" } end
  if p == "~" then
    p = home
  elseif p:sub(1, 2) == "~/" then
    p = home .. p:sub(2)
  elseif p:sub(1, 1) ~= "/" then
    p = home .. "/" .. p
  end
  p = p:gsub("/+", "/")
  if #p > 1 then p = p:gsub("/$", "") end
  if not is_dir(p) then return { error = "no folder " .. path } end
  return { folder = p }
end

--- What `cosmic agent herdr sessions` prints (doc/guides/internal/herdr-contract.md, `sessions`): each kind's sessions that
--- a service keeps, newest first, each with the argv that opens it in a new terminal (`program agent <command>
--- --resume <id>`, or the kind's `opens` and the id), and the kinds that could not say, with why. /agent lists those no pane holds.
---
---     local out = HerdrView.sessions({ { kind = "bridge", command = "bridge", sessions = {
---       { id = "s1", title = "Fix login", state = "idle", at = 5 } } } }, "cosmic")
---     local one = Json.object_of(Json.array_of(out["sessions"])![1])!
---     assert(one["id"] == "s1" and Json.array_of(one["argv"])![4] == "--resume")
function HerdrView.sessions(kept: {HerdrView.Kept}, program: string): {string: Json.Value}
  local rows: mut {Json.Value} = {}
  local trouble: mut {Json.Value} = {}
  for _, k in ipairs(kept) do
    if k.error ~= nil then trouble[#trouble + 1] = { kind = k.kind, error = k.error } end
    for _, one in ipairs(k.sessions) do
      local argv: mut {Json.Value} = { program, "agent" }
      for _, w in ipairs(k.opens or { k.command, k.flag or "--resume" }) do
        argv[#argv + 1] = w
      end
      argv[#argv + 1] = one.id
      rows[#rows + 1] = { kind = k.kind, id = one.id, title = one.title, state = one.state, at = one.at,
        argv = Json.array(argv) }
    end
  end
  table.sort(rows, function(a: Json.Value, b: Json.Value): boolean
    return (math.tointeger((Json.object_of(a) or {})["at"]) or 0) > (math.tointeger((Json.object_of(b) or {})["at"]) or 0)
  end)
  return { sessions = Json.array(rows), errors = Json.array(trouble) }
end

--- The label herdr-core keeps on the shell of the chat in terminal `chat`: `cosmic.shell=<chat>`.
function HerdrView.shell_label(chat: string): string
  return "cosmic.shell=" .. chat
end

--- The address of the first live terminal `listed` (what `hc ls --json` prints) shows; nil where none.
function HerdrView.live_address(listed: string): string?
  local got = Json.object_of((Json.decode(listed))) or {}
  for _, t in ipairs(Json.array_of(got["terminals"]) or {}) do
    local one = Json.object_of(t) or {}
    local address = Json.string_of(one["address"])
    if one["state"] == "live" and address ~= nil then return address end
  end
  return nil
end

--- What `cosmic agent herdr shell CHAT` prints (doc/guides/internal/herdr-contract.md, `shell`): the address of the chat's
--- shell and whether it was started now, or why there is none.
function HerdrView.shell(address: string?, started: boolean, why?: string): {string: Json.Value}
  if address == nil then return { error = why or "no shell" } end
  return { shell = address, started = started }
end

--- What `cosmic agent herdr doc PATH` prints (doc/guides/internal/herdr-contract.md, `doc`): the text file at `path`, its
--- `text` (nil and `why` where it could not be read), changed at `mtime` (ms), as the reader opens it: {path, name,
--- kind = "markdown" (drawn as Markdown), "code" (with `lang`, highlighted) or "text", text, lines, mtime}; else
--- {path, error}.
---
---     local d = HerdrView.doc("/a/plan.md", "# Plan\nship it\n", "", 7)
---     assert(d["kind"] == "markdown" and d["lines"] == 2 and d["name"] == "plan.md")
function HerdrView.doc(path: string, text: string?, why: string, mtime: integer): {string: Json.Value}
  if text == nil then return { path = path, error = why } end
  if #text > Attach.DOC_MOST then return { path = path, error = "it is more than 1 MB" } end
  if not Attach.is_text(text) then return { path = path, error = "it is not text" } end
  local ending = (path:match("%.(%w+)$") or ""):lower()
  local out: mut {string: Json.Value} = { path = path, name = path:match("([^/]+)/*$") or path, text = text,
    lines = Attach.lines(text), mtime = mtime, kind = "text" }
  local shown = Attach.TEXT_ENDINGS[ending] or "text"
  if shown == "markdown" or shown == "text" then
    out["kind"] = shown
  else
    out["kind"], out["lang"] = "code", shown
  end
  return out
end

--- What `cosmic agent herdr doc --since MTIME PATH` prints where the file at `path` still has that `mtime`.
function HerdrView.doc_same(path: string, mtime: integer): {string: Json.Value}
  return { path = path, mtime = mtime, same = true }
end

--- What `cosmic agent herdr attach` prints for the `copies` [`Attach.stage`] made, `read` reading each: {paths, files},
--- `paths` the copies (the prompt's `[attach]` lines) and `files` each as the line's chip takes it, {path, kind =
--- "image", width, height, asset} where it is an image, else {path}.
--- `lines`, where given, are what the prompt's `[attach]` lines name in place of the copies: the copies made on the
--- chat's machine, where it is another ([`ChatView.input`]); the chips stay this machine's copies, which it draws.
function HerdrView.attached(copies: {string}, read: Attach.Read, lines?: {string}): {string: Json.Value}
  local files: mut {Json.Value} = {}
  for _, copy in ipairs(copies) do
    local head, _ = read(copy, 256 * 1024)
    local w, h = Attach.dimensions(head or "")
    local one: mut {string: Json.Value} = { path = copy }
    local asset = Attach.asset(copy)
    if w ~= nil and h ~= nil then
      one["kind"], one["width"], one["height"] = "image", w, h
      if asset ~= nil then one["asset"] = asset end
    end
    files[#files + 1] = one
  end
  return { paths = Json.array(lines or copies), files = Json.array(files) }
end

--- What `cosmic agent herdr fetch --on MACHINE PATH` prints: where herdr finds a copy here of the image at `path` on
--- that machine (`copy`, read with `read`), as a chip of a chat there draws it: {path, asset, width, height}; else
--- {path, error}.
---
---     local got = HerdrView.fetched("/w/a.png", nil, function(_p: string, _m: integer): string?, string return nil, "" end, "gone")
---     assert(got["error"] == "gone" and got["path"] == "/w/a.png")
function HerdrView.fetched(path: string, copy: string?, read: Attach.Read, why?: string): {string: Json.Value}
  if copy == nil then return { path = path, error = why or "no copy" } end
  local head, _ = read(copy, 256 * 1024)
  local w, h = Attach.dimensions(head or "")
  local asset = Attach.asset(copy)
  if w == nil or h == nil or asset == nil then
    return { path = path, error = "not an image cosmic can show" }
  end
  return { path = path, asset = asset, width = w, height = h }
end

return HerdrView
