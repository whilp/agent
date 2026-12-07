--- How a conversation becomes the entries of a herdr view ([`cmd.cosmic.agent.chat_view`]): a message's text as
--- prose and code parts, tool calls joined to their results and folded into groups, what each run does and why it
--- failed, and a chat's title. Private to cmd/cosmic/agent; the view module is the contract's public face.

local Attach = require("cmd.cosmic.agent.attach")
local Json = require("cosmic.json")
local Name = require("cmd.cosmic.agent.name")

local record Entries
  --- How the mod shows one tool call: its one line, its code's language and its code. An agent kind says it of its
  --- own tools ([`cmd.cosmic.agent.chat_kinds`]); [`Entries.call`] says it of any tool.
  record Call
    summary: string
    lang: string
    code: string
    --- Words for the person the call carries (cosmic's run: its reply), said after the call.
    reply?: string
    --- Whether the call did nothing to show but its reply: then only the reply shows.
    quiet?: boolean
    --- The code as it shows when the run is open: the command laid out, then heredoc bodies and programs, each
    --- with its label. `code` stays the whole text, for Copy.
    parts?: {Part}
    --- How the call's result reads (an agent kind's words for its tool): nil where [`Entries.failure`] says it.
    ended?: function(output: string, failed: boolean): Ending
  end
  --- One box of a run's code: its label, language and text.
  record Part
    label: string
    lang: string
    text: string
  end
  --- How a call ended, as an agent kind reads its result: its words ("exit 1: 1 failed", "timed out after 2s",
  --- "in background"; nil where it simply ran), its output as it shows, and whether a long output shows its end.
  record Ending
    ending?: string
    output: string
    from_end: boolean
  end
  --- What says how a tool call shows: an agent kind's ([`cmd.cosmic.agent.chat_kinds`]).
  type Describe = function(name: string, input: {string: Json.Value}): Entries.Call

  --- The most messages a view holds: the newest.
  MOST_MESSAGES: integer
  --- The most bytes of one tool output a view holds.
  MOST_OUTPUT: integer
  --- The most bytes of one text a view holds: a prompt, a reply, a run's code, the words streaming in.
  MOST_TEXT: integer
  --- The most image chips one reply or run shows.
  MOST_PICTURES: integer
end

Entries.MOST_MESSAGES = 400
Entries.MOST_OUTPUT = 4000
Entries.MOST_TEXT = 64 * 1024
Entries.MOST_PICTURES = 8

-- The most bytes of words beside a reply-only call that are left out as an aside about it.
local ASIDE_MOST <const> = 300

--- `text` cut to `most` bytes at a character's edge, "…" marking the cut.
function Entries.cut(text: string, most: integer): string
  if #text <= most then return text end
  local i = most
  while i > 0 do
    local byte = text:byte(i + 1) or 0
    if byte < 0x80 or byte >= 0xc0 then break end
    i = i - 1
  end
  return text:sub(1, i) .. "\n…"
end

--- The first line of `text` that is not blank, trimmed; nil where there is none.
function Entries.first_line(text: string): string?
  for line in text:gmatch("[^\n]+") do
    local trimmed = line:match("^%s*(.-)%s*$")
    if trimmed ~= "" then return trimmed end
  end
  return nil
end

--- The first line of `code` that says what it does: a comment's words, else a line that is not a require or a lone
--- bracket, an open call at its end marked with "…"; nil where none.
---
---     assert(Entries.code_line('local Fs = require("cosmic.fs")\n-- list the files\nprint(1)') == "list the files")
---     assert(Entries.code_line("local r = Child.run({\n  argv = {}\n})") == "local r = Child.run(…)")
--- The files a run's Lua `code` writes with Host.edit or Host.write (a literal path, their first argument), made
--- absolute under `cwd` where relative (left out where relative with no `cwd`).
---
---     assert(Entries.written('Host.edit("calc.py", {})\nHost.write(\'/t/a.md\', "x")', "/p")[1] == "/p/calc.py")
---     assert(Entries.written('Host.edit("calc.py", {})\nHost.write(\'/t/a.md\', "x")', "/p")[2] == "/t/a.md")
---     assert(#Entries.written('Host.edit("calc.py", {})') == 0)
function Entries.written(code: string, cwd?: string): {string}
  local out: mut {string} = {}
  local had: mut {string: boolean} = {}
  local found: mut {string} = {}
  for _, call in ipairs({ "edit", "write" }) do
    for path in code:gmatch("Host%." .. call .. "%s*%(%s*[\"']([^\"'\n]+)[\"']") do
      found[#found + 1] = path
    end
  end
  for _, path in ipairs(found) do
    local abs: string? = nil
    if path:sub(1, 1) == "/" then
      abs = path
    elseif cwd ~= nil and cwd ~= "" then
      local base = cwd:gsub("/+$", "")
      local rest = path:gsub("^%./", "")
      abs = base .. "/" .. rest
    end
    if abs ~= nil and had[abs] == nil then
      had[abs] = true
      out[#out + 1] = abs
    end
  end
  return out
end

function Entries.code_line(code: string): string?
  for line in code:gmatch("[^\n]+") do
    local trimmed = line:match("^%s*(.-)%s*$") or ""
    local comment = trimmed:match("^%-%-+%s*(.-)%s*$")
    if comment ~= nil then
      if comment:find("%a") ~= nil then return comment end
    elseif trimmed ~= "" and trimmed:match("^local%s+[%w_]+%s*=%s*require%s*%(?") == nil and
        trimmed:match("^[%]%)}%[({,;]*$") == nil then
      local open = trimmed:match("^(.-)%s*[%({%[]+$")
      if open ~= nil and open ~= "" then
        local closer = if trimmed:find("%($") ~= nil or trimmed:find("%({$") ~= nil then "(…)" else " …" end
        return open:gsub("%($", "") .. closer
      end
      return trimmed
    end
  end
  return nil
end

--- The language the mod's code view knows `lang` by: Teal as Lua, which its highlighter has and Teal reads like.
local function code_language(lang: string): string
  local l = lang:lower()
  if l == "teal" or l == "tl" then return "lua" end
  return l
end

--- `text` (Markdown) as the parts the mod draws: {kind = "text", text} for prose and {kind = "code", lang, text} for
--- each fenced code block (``` or ~~~), its language as [`code_language`] names it. A fence left open runs to the end,
--- and its part says `open = true`.
---
---     local p = Entries.parts("Look:\n```lua\nprint(1)\n```\nDone.")
---     assert(#p == 3 and Json.object_of(p[2])["lang"] == "lua" and Json.object_of(p[2])["text"] == "print(1)")
function Entries.parts(text: string): {Json.Value}
  local out: mut {Json.Value} = {}
  local prose: mut {string} = {}
  local code: mut {string} = {}
  local fence: string? = nil
  local lang = ""
  local function flush_prose()
    local joined = table.concat(prose, "\n")
    if joined:match("%S") ~= nil then out[#out + 1] = { kind = "text", text = joined } end
    for i = #prose, 1, -1 do
      table.remove(prose, i)
    end
  end
  local function flush_code(open?: boolean)
    local block: mut {string: Json.Value} = { kind = "code", lang = code_language(lang), text = table.concat(code, "\n") }
    if open == true then block["open"] = true end
    out[#out + 1] = block
    for i = #code, 1, -1 do
      table.remove(code, i)
    end
  end
  for line in (text .. "\n"):gmatch("([^\n]*)\n") do
    local open = fence
    if open == nil then
      local marks, info = line:match("^ ? ? ?(```+)%s*([^`%s]*)")
      if marks == nil then marks, info = line:match("^ ? ? ?(~~~+)%s*(%S*)") end
      if marks ~= nil then
        flush_prose()
        fence, lang = marks, info or ""
      else
        prose[#prose + 1] = line
      end
    else
      local closing = line:match("^ ? ? ?([`~]+)%s*$")
      if closing ~= nil and closing:sub(1, 1) == open:sub(1, 1) and #closing >= #open then
        flush_code()
        fence = nil
      else
        code[#code + 1] = line
      end
    end
  end
  if fence ~= nil then flush_code(true) else flush_prose() end
  return Json.array(out)
end

--- The text of a tool result's content: a string, or the text of its blocks.
local function result_text(content?: Json.Value): string
  if content is string then return content end
  local out: mut {string} = {}
  for _, one in ipairs(Json.array_of(content) or {}) do
    local block = Json.object_of(one)
    local text = if block ~= nil then Json.string_of(block["text"]) else nil end
    if text ~= nil then out[#out + 1] = text end
  end
  return table.concat(out, "\n")
end

--- A prompt without the wrapper hc puts around what the person types (`<hc from="t4z">words\n</hc>`): the log shows
--- their words, and the mod knows the prompt it sent by them. herdr's own notes (`<hc>...</hc>`, no `from`) stay.
local function relayed(text: string): string
  local words = text:match('^%s*<hc from="[^"]*">(.-)</hc>%s*$')
  if words == nil then return text end
  return (words:gsub("^%s+", ""):gsub("%s+$", ""))
end

--- A prompt as the person wrote it: without the lines programs add before ("[you ran ...]") and after it ("[sent
--- ...]"); nil for one that is all such lines ("[begin]").
local function said_by_person(text: string): string?
  local left = text
  while true do
    local after = left:match("^%[[^\n]*%]\n(.*)$")
    if after == nil then break end
    left = after
  end
  while true do
    local before = left:match("^(.-)%s*\n%[[^\n]*%]%s*$")
    if before == nil then break end
    left = before
  end
  if left:match("^%[[^\n]*%]$") ~= nil or left:match("^%s*$") ~= nil then return nil end
  return left
end

--- `seconds` in words: "<1s", "4s", "1m 5s", "2h 3m".
--- How long a run took, in a few characters: "<1s", "12s", "3m 4s", "1h 2m".
function Entries.took(seconds: integer): string
  if seconds < 1 then return "<1s" end
  if seconds < 60 then return tostring(seconds) .. "s" end
  if seconds < 3600 then return string.format("%dm %ds", seconds // 60, seconds % 60) end
  return string.format("%dh %dm", seconds // 3600, seconds % 3600 // 60)
end

--- "Ran 3 actions": the title of a group of runs; "Running actions" while they run, with no count, which would
--- change with each run (Will: jarring).
local function runs_title(n: integer, running: boolean): string
  if running then return "Running actions" end
  local noun = if n == 1 then " action" else " actions" end
  return "Ran " .. tostring(n) .. noun
end

--- `entries` with each stretch of runs side by side folded into one {kind = "runs", id, title, note, at, took, runs};
--- `note` ("1 failed") is there when a run failed; `at` is when the first began and `took` ("4s") how long they all
--- took, once none runs. `ended` gives when each run's result came.
--- Runs that end a turn still going (`going`) count as running: the model may run more beside them, and the line
--- would flip between Ran and Running.
local function group_runs(entries: {Json.Value}, ended: {string: integer}, saids: {string: Json.Value},
                          going: boolean): {Json.Value}
  local out: mut {Json.Value} = {}
  local group: mut {Json.Value} = {}
  local function flush(at_end: boolean)
    if #group == 0 then return end
    local running, failed, stopped = at_end and going, 0, 0
    local first, last = 0, 0
    for _, r in ipairs(group) do
      local run = Json.object_of(r) or {}
      if run["status"] == "running" then running = true end
      if run["status"] == "failed" then failed = failed + 1 end
      if run["status"] == "stopped" then stopped = stopped + 1 end
      local at = Json.integer_of(run["at"]) or 0
      if at > 0 and first == 0 then first = at end
      local done = ended[Json.string_of(run["id"]) or ""] or 0
      if done > last then last = done end
    end
    local head = Json.object_of(group[1]) or {}
    local title = runs_title(#group, running)
    local runs = Json.array(group)
    local entry: mut {string: Json.Value} = { kind = "runs", id = "g" .. (Json.string_of(head["id"]) or ""),
      title = title, runs = runs }
    local notes: mut {string} = {}
    if failed > 0 then notes[#notes + 1] = tostring(failed) .. " failed" end
    if stopped > 0 then notes[#notes + 1] = tostring(stopped) .. " stopped" end
    if #notes > 0 and not running then entry["note"] = table.concat(notes, ", ") end
    if running then entry["running"] = true end
    local answers: mut {string} = {}
    local seen: mut {string: boolean} = {}
    for _, r in ipairs(group) do
      local said = Json.string_of((Json.object_of(r) or {})["asked"])
      if said ~= nil and seen[said] == nil then
        seen[said] = true
        answers[#answers + 1] = said
      end
    end
    if #answers > 0 then entry["asked"] = table.concat(answers, ", ") end
    if first > 0 then entry["at"] = first end
    if first > 0 and last >= first and not running then
      entry["took"] = Entries.took(last - first)
    end
    out[#out + 1] = entry
    -- The words the person gave answering a run's ask follow its runs, as their own message.
    for _, r in ipairs(group) do
      local said = saids[Json.string_of((Json.object_of(r) or {})["id"]) or ""]
      if said ~= nil then out[#out + 1] = said end
    end
    group = {}
  end
  for _, entry in ipairs(entries) do
    local e = Json.object_of(entry)
    if e ~= nil and e["kind"] == "run" then
      group[#group + 1] = entry
    else
      flush(false)
      out[#out + 1] = entry
    end
  end
  flush(true)
  return out
end

--- `text` with `mark` before each line: Edit's old and new strings as a diff.
--- Each line of `text` behind `mark` ("-", "+"), as a diff shows it.
function Entries.marked(mark: string, text: string): string
  local out: mut {string} = {}
  for line in (text .. "\n"):gmatch("([^\n]*)\n") do
    out[#out + 1] = mark .. line
  end
  return table.concat(out, "\n")
end

--- What a cosmic run does, from the Host, Fs and Shell functions it calls, in order, each with its first string
--- argument: "find ., lines money.tl, read nope.txt". Past three, "and N more". Nil when it calls none.
---
---     assert(Entries.lua_summary('print(Fs.read("a.tl")!)\nHost.write("b", "x")') == "read a.tl, write b")
---     assert(Entries.lua_summary("print(1)") == nil)
--- The modules whose calls [`Entries.lua_summary`] names: the agent's own, and those a snippet reads and writes files with.
local FILE_CALLS <const>: {string: boolean} = { Host = true, Fs = true, Shell = true }

function Entries.lua_summary(code: string): string?
  local calls: mut {string} = {}
  local seen: mut {string: boolean} = {}
  local function add(one: string)
    if seen[one] == nil then
      seen[one] = true
      calls[#calls + 1] = one
    end
  end
  for module, name, rest in code:gmatch("%f[%w_]([%a]+)%.([%a_][%w_]*)%s*(%b())") do
    if FILE_CALLS[module] == true then
      local first = rest:match('^%(%s*"([^"\n]*)"') or rest:match("^%(%s*'([^'\n]*)'")
      add(if first ~= nil and first ~= "" then name .. " " .. first else name end)
    end
  end
  -- What a snippet runs says what it does, where it calls no Host, Fs or Shell function.
  if #calls == 0 then
    for program in code:gmatch('Child%.run%s*%(?%s*{%s*argv%s*=%s*{%s*"([^"\n]+)"') do
      add("run " .. program)
    end
    for program in code:gmatch('Child%.run%s*%(?%s*{%s*"([^"\n]+)"') do
      add("run " .. program)
    end
  end
  if #calls == 0 then return nil end
  if #calls <= 3 then return table.concat(calls, ", ") end
  return table.concat({ calls[1], calls[2], calls[3] }, ", ") .. " and " .. tostring(#calls - 3) .. " more"
end

--- Why a run failed, in a few words, from its `output`: the checker's refusal, else the output's last line, cut.
---
---     assert(Entries.failure("The checker refused the snippet, so it did not run:\nrun.tl:5: bad") == "type check failed")
---     assert(Entries.failure("x\nError: run.tl:2: host: read: nope.txt: No such file") == "read: nope.txt: No such file")
function Entries.failure(output: string): string?
  if output:match("^The checker refused") ~= nil then return "type check failed" end
  local last: string? = nil
  for line in output:gmatch("[^\n]+") do
    local trimmed = line:match("^%s*(.-)%s*$")
    if trimmed ~= "" then last = trimmed end
  end
  if last == nil then return nil end
  -- Where the error rose (run.tl:5:, host:) says nothing to the person: what failed and why stays.
  last = last:gsub("^Error:%s*", ""):gsub("^[%w_./-]+%.tl:%d+:%s*", ""):gsub("^host:%s*", "")
  if #last > 72 then last = last:sub(1, 71) .. "…" end
  return last
end

--- A turn's error as one sentence the person reads, and the whole of it where that says more (the mod folds it).
--- An API answer (HTTP 400: {"error": {"message": ...}}) gives its message and what the status means.
---
---     local said, detail = Entries.error_sentence('HTTP 529: {"error":{"type":"overloaded_error","message":"Overloaded"}}')
---     assert(said == "The API is overloaded (HTTP 529): Overloaded." and detail ~= nil)
function Entries.error_sentence(why: string): string, string?
  local status, rest = why:match("^HTTP (%d+):%s*(.*)$")
  local message: string? = nil
  if rest ~= nil then
    local body = Json.decode_object(rest)
    local inner = if body ~= nil then Json.object_of(body["error"]) else nil end
    message = if inner ~= nil then Json.string_of(inner["message"]) else nil end
    message = message or Entries.first_line(rest)
  end
  local said: string
  if status ~= nil then
    local what = ({
      ["400"] = "The API refused the request", ["401"] = "The API key was refused",
      ["403"] = "The API key may not do this", ["404"] = "The API does not know this model or path",
      ["413"] = "The request is too large for the API", ["429"] = "The API limits this key's rate for now",
      ["500"] = "The API failed", ["529"] = "The API is overloaded",
    })[status] or "The API answered with an error"
    said = what .. " (HTTP " .. status .. ")" .. (if message ~= nil and message ~= "" then ": " .. message else "" end)
  else
    said = Entries.first_line(why) or why
  end
  local long = #said > 160
  if long then said = said:sub(1, 159) .. "…" end
  said = said:gsub("^%l", string.upper)
  if said:match("[.!?…]$") == nil then said = said .. "." end
  -- The whole is folded under the sentence only where it says more: an API body, more lines, or words cut.
  local whole = why:gsub("%s+$", "")
  if status == nil and not long and whole:find("\n", 1, true) == nil then return said, nil end
  return said, whole
end

--- How the mod shows a call of tool `name` that no kind has words for: its name, and its input as JSON.
---
---     local c = Entries.call("Fetch", { url = "x" })
---     assert(c.summary == "Fetch" and c.lang == "json" and c.code == '{"url":"x"}')
function Entries.call(name: string, input: {string: Json.Value}): Entries.Call
  local text, _ = Json.encode(input)
  return { summary = name, lang = "json", code = text or "" }
end

--- The entries the mod draws of the newest MOST_MESSAGES of `messages`, in order, and whether older ones were left out:
--- {kind = "you", parts, at}, {kind = "note", text, at} (herdr's note about a helper), {kind = "said", parts} (parts as
--- [`Entries.parts`] makes them, each text cut at MOST_TEXT), {kind = "run", status (running, failed, ran, or stopped
--- where `settled` says no turn runs but no result came: the chat or its machine died), summary, code = {lang, text},
--- output, at, took} (a tool call: its first line, its code, what it gave, when it began and how long it took, and
--- `asked` ("you allowed") where the person answered its permission ask), {kind = "picture"}. Words the person gave
--- answering an ask (`asked` {answer, said, at} by tool call id) follow its runs as {kind = "you", asked = the run's
--- summary}. A tool result joins its call; a run's reply is said after it. Runs side by side fold into {kind = "runs",
--- title ("Ran 2 actions"), note ("1 failed"), at, took, runs}. Each entry has an `id` that stays while the chat grows:
--- its message's place in `messages` and its block's in the message.
---
---     local e = Entries.entries({ { role = "user", content = "hi" }, { role = "assistant", content = { { type = "text", text = "**yo**" } } } })
---     assert(Json.object_of(Json.array_of(Json.object_of(e[2])["parts"])[1])["text"] == "**yo**")
function Entries.entries(messages: {Json.Value}, ats?: {integer}, asked?: {string: Json.Value}, dropped?: integer,
                         settled?: boolean, pictures?: Attach.Pictures, describe?: Entries.Describe,
                         cwd?: string): {Json.Value}, boolean
  local offset = dropped or 0
  -- The files a run's Lua writes (Host.edit, Host.write), by the call's id: chips once it ran, as Claude Code's
  -- Edit and Write show theirs.
  local writes: mut {string: {string}} = {}
  local say_call: Entries.Describe = describe or Entries.call
  -- The images a picture block, a reply or a run's output holds, as chips ([`Attach.pictures`]); none without it.
  local function block_file(block: {string: Json.Value}): Json.Value?
    local source = Json.object_of(block["source"]) or {}
    local media, data = Json.string_of(source["media_type"]), Json.string_of(source["data"])
    if pictures == nil or media == nil or data == nil then return nil end
    local f = pictures.block(media, data)
    if f == nil then return nil end
    return Attach.file_json(f)
  end
  local function named_files(text: string, into?: mut {Json.Value}): mut {Json.Value}
    local files: mut {Json.Value} = into or {}
    if pictures == nil then return files end
    for _, path in ipairs(Attach.named_files(text, Entries.MOST_PICTURES)) do
      if #files >= Entries.MOST_PICTURES then break end
      local f = pictures.path(path)
      if f ~= nil then
        local shown = false
        for _, one in ipairs(files) do
          if (Json.object_of(one) or {})["path"] == f.path then shown = true end
        end
        if not shown then
          local one = Attach.file_json(f)
          files[#files + 1] = one
        end
      end
    end
    return files
  end
  -- The images the person's words name by path, a path's spaces and all ("CleanShot 2026-12-06 at 12.11.png"): from
  -- each word that starts with "/", the shortest run to a word's end that is an image the chat can read. Each path
  -- is noted in `named`, so a run that reads it shows no second chip.
  local prompted: mut {string: boolean} = {}
  local function prompt_files(text: string): {Json.Value}
    local files: mut {Json.Value} = {}
    if pictures == nil then return files end
    for start in ("\n" .. text):gmatch("[%s`'\"(<]()/") do
      local line = text:sub(start - 1):match("^[^\n]*") or ""
      for stop in line:gmatch("%.%w+()") do
        local after = line:sub(stop, stop)
        local path = line:sub(1, stop - 1)
        if (after == "" or after:match("[%s`'\").,;:>]") ~= nil) and prompted[path] == nil then
          local f = pictures.path(path)
          if f ~= nil then
            prompted[path] = true
            if #files < Entries.MOST_PICTURES then files[#files + 1] = Attach.file_json(f) end
            break
          end
        end
      end
    end
    return files
  end
  -- The file each Read call reads, by its id: an image the prompt named shows there, not again under the run.
  local read_of: mut {string: string} = {}
  local out: mut {Json.Value} = {}
  local saids: mut {string: Json.Value} = {}
  local calls: mut {string: mut {string: Json.Value}} = {}
  -- A run's reply, shown after its run: cosmic also keeps it as the model's next message (loop.tl), which is the
  -- same words again and is left out.
  local replied: string? = nil
  local ended: mut {string: integer} = {}
  -- How each call's result reads, where its kind says it, by tool call id.
  local endings: mut {string: function(string, boolean): Entries.Ending} = {}
  -- The newest call: words Claude Code adds after a call's result (a skill's instructions) are its output.
  local last_call: mut {string: Json.Value}? = nil
  local first = math.max(1, #messages - Entries.MOST_MESSAGES + 1)
  local function id_of(call: {string: Json.Value}): string
    return Json.string_of(call["id"]) or ""
  end
  local function parts_of(text: string): {Json.Value}
    return Entries.parts(Entries.cut(text, Entries.MOST_TEXT))
  end
  for i = first, #messages do
    local message = Json.object_of(messages[i])
    local role = if message ~= nil then message["role"] else nil end
    local content = if message ~= nil then message["content"] else nil end
    local at = if ats ~= nil then ats[i] or 0 else 0 end
    -- A prompt right after a tool result came within the turn, steering it (Claude Code adds a prompt sent mid-turn
    -- beside the next tool result); one marked waiting is sent, not yet taken.
    local before = if i > 1 then Json.object_of(messages[i - 1]) else nil end
    local steered = false
    if role == "user" and before ~= nil and before["role"] == "user" then
      for _, one in ipairs(Json.array_of(before["content"]) or {}) do
        if (Json.object_of(one) or {})["type"] == "tool_result" then steered = true end
      end
    end
    local waiting = message ~= nil and message["waiting"] == true
    local function flagged(entry: mut {string: Json.Value})
      if steered then entry["steered"] = true end
      if waiting then entry["waiting"] = true end
    end
    local function noted(id: string, text: string)
      local entry: mut {string: Json.Value} = { kind = "note", id = id, text = Entries.cut(text, Entries.MOST_TEXT) }
      if at > 0 then entry["at"] = at end
      out[#out + 1] = entry
    end
    local function you(id: string, text: string)
      -- herdr types notes about a chat's helpers into it, as `<hc>t9 fixer exited (exit 0). Read: hc read t9</hc>`:
      -- herdr's words, not the person's, so they show as a note, without the command meant for the model.
      local note = text:match("^%s*<hc>(.-)</hc>%s*$")
      if note ~= nil then
        noted(id, (note:gsub("%s*Read: hc read %S+%s*$", "")))
        return
      end
      local parts = parts_of(text)
      local entry: mut {string: Json.Value} = { kind = "you", id = id, parts = parts }
      if at > 0 then entry["at"] = at end
      flagged(entry)
      out[#out + 1] = entry
    end
    -- A prompt's files show as chips above its words, never their bytes: the person's words follow them. Whether
    -- it had any.
    local function prompt(id: string, text: string): boolean
      -- Claude Code tells the model a background task ended in a turn of its own: its words, not the person's, so
      -- its summary shows as a note. Before the files: the notice names its output file.
      local notice = text:match("^%s*<task%-notification>.-</task%-notification>%s*$")
      if notice ~= nil then
        local summary = notice:match("<summary>(.-)</summary>")
        noted(id, summary or "A background task ended")
        return false
      end
      -- Claude Code compacts a chat by sending its summary as a prompt: not the person's words, so a note says so.
      if text:match("^%s*This session is being continued from a previous conversation") ~= nil then
        noted(id, "Conversation compacted")
        return false
      end
      text = relayed(text)
      local files, words, points = Attach.shown(text)
      local mine = said_by_person(words)
      local none: {Json.Value} = {}
      local named = if #files == 0 and mine ~= nil then prompt_files(mine) else none end
      if #files == 0 and #points == 0 and #named == 0 then
        if mine ~= nil then you(id, mine) end
        return false
      end
      local entry: mut {string: Json.Value} = { kind = "you", id = id, parts = parts_of(mine or "") }
      if #files > 0 then entry["files"] = Attach.json(files) end
      if #named > 0 then entry["files"] = Json.array(named) end
      if #points > 0 then entry["points"] = Attach.points_json(points) end
      if mine == nil then entry["parts"] = Json.array({}) end
      if at > 0 then entry["at"] = at end
      flagged(entry)
      out[#out + 1] = entry
      return true
    end
    local has_files = false
    if role == "user" and message ~= nil and message["meta"] == true then
      -- Claude Code's own words in a user turn (a skill's instructions, after its call): not the person's, so they
      -- show under the call that brought them, as its output; with no call before them, not at all.
      local words: mut {string} = {}
      if content is string then
        words[1] = content
      else
        for _, one in ipairs(Json.array_of(content) or {}) do
          local text = Json.string_of((Json.object_of(one) or {})["text"])
          if text ~= nil then table.insert(words, text) end
        end
      end
      local text = table.concat(words, "\n\n")
      if last_call ~= nil and text:match("^%s*$") == nil then
        local was = Json.string_of(last_call["output"])
        local joined = if was ~= nil and was ~= "" then was .. "\n\n" .. text else text end
        last_call["output"] = (Entries.cut(joined, Entries.MOST_OUTPUT):gsub("\n+$", ""))
      end
    elseif role == "user" and content is string then
      local _ = prompt(tostring(i + offset), content)
    elseif role == "user" or role == "assistant" then
      -- Short words beside a call that is only a reply (its kind says it is quiet: cosmic's run with no code) are the
      -- model's aside about it ("Host.reply ends this"), not words for the person: the reply says all of it. Longer
      -- words show. Each call is described once.
      local aside = false
      local described_at: mut {integer: Entries.Call} = {}
      local none: {Json.Value} = {}
      for b, one in ipairs(if role == "assistant" then Json.array_of(content) or none else none end) do
        local block = Json.object_of(one) or {}
        if block["type"] == "tool_use" then
          local described = say_call(Json.string_of(block["name"]) or "tool", Json.object_of(block["input"]) or {})
          described_at[b] = described
          local reply = described.reply
          if described.quiet == true and reply ~= nil and reply:match("^%s*$") == nil then
            aside = true
          end
        end
      end
      for b, one in ipairs(Json.array_of(content) or {}) do
        local id = tostring(i + offset) .. "." .. tostring(b)
        local block = Json.object_of(one) or {}
        local kind = block["type"]
        local text = Json.string_of(block["text"])
        if kind == "text" and text ~= nil then
          if role == "assistant" and text == replied then
            replied = nil
          elseif role == "assistant" and aside and #text <= ASIDE_MOST then
            -- Left out (above).
          elseif role == "assistant" then
            replied = nil
            local parts = parts_of(text)
            local said: mut {string: Json.Value} = { kind = "said", id = id, parts = parts }
            local files = named_files(text)
            if #files > 0 then said["files"] = Json.array(files) end
            out[#out + 1] = said
          else
            if prompt(id, text) then has_files = true end
          end
        elseif kind == "image" then
          -- A file the prompt carries is a chip of its prompt already.
          if not (role == "user" and has_files) then
            local picture: mut {string: Json.Value} = { kind = "picture", id = id }
            local file = block_file(block)
            if file ~= nil then picture["file"] = file end
            out[#out + 1] = picture
          end
        elseif kind == "tool_use" then
          local input = Json.object_of(block["input"]) or {}
          local name = Json.string_of(block["name"]) or "tool"
          local described = described_at[b] or say_call(name, input)
          local summary = described.summary
          local shown = Entries.cut(described.code, Entries.MOST_TEXT):gsub("\n+$", "")
          local call: mut {string: Json.Value} = { kind = "run", id = id, status = "running",
            summary = summary, code = { lang = described.lang, text = shown } }
          local boxes_of = described.parts
          if boxes_of ~= nil and #boxes_of > 0 then
            local boxes: mut {Json.Value} = {}
            for _, part in ipairs(boxes_of) do
              boxes[#boxes + 1] = { label = part.label, lang = code_language(part.lang),
                text = Entries.cut(part.text, Entries.MOST_TEXT) }
            end
            call["parts"] = Json.array(boxes)
          end
          if at > 0 then call["at"] = at end
          -- A call that did nothing to show (a run with a reply and no code): only its reply shows.
          if described.quiet ~= true then out[#out + 1] = call end
          local use = Json.string_of(block["id"])
          if use ~= nil then
            calls[use] = call
            last_call = call
            local read = if name == "Read" then Json.string_of(input["file_path"]) else nil end
            if read ~= nil then read_of[use] = read end
            local reads = described.ended
            if reads ~= nil then endings[use] = reads end
          end
          if use ~= nil and described.lang == "lua" then
            writes[use] = Entries.written(described.code, cwd)
          end
          local answered = if use ~= nil and asked ~= nil then Json.object_of(asked[use]) else nil end
          if answered ~= nil then
            local word = Json.string_of(answered["answer"]) or "answered"
            call["asked"] = "you " .. word
            -- It ran once the person answered: its time counts from then, not from the call.
            local answered_at = Json.integer_of(answered["at"]) or 0
            if answered_at > at and at > 0 then call["at"] = answered_at end
            local said = Json.string_of(answered["said"])
            if said ~= nil then
              local you_said: mut {string: Json.Value} = { kind = "you", id = id .. "y", parts = parts_of(said),
                asked = summary }
              local when = Json.integer_of(answered["at"])
              if when ~= nil and when > 0 then you_said["at"] = when end
              saids[id] = you_said
            end
          end
          local reply = described.reply
          if reply ~= nil and reply:match("^%s*$") == nil then
            local parts = parts_of(reply)
            local said: mut {string: Json.Value} = { kind = "said", id = id .. "r", parts = parts }
            local files = named_files(reply)
            if #files > 0 then said["files"] = Json.array(files) end
            out[#out + 1] = said
            replied = reply
          end
        elseif kind == "tool_result" then
          local use = Json.string_of(block["tool_use_id"])
          local call = if use ~= nil then calls[use] else nil end
          if call ~= nil then
            local whole = result_text(block["content"])
            local failed = block["is_error"] == true
            local reads = if use ~= nil then endings[use] else nil end
            local reading = if reads ~= nil then reads(whole, failed) else nil end
            local shown = if reading ~= nil then reading.output else whole end
            -- A failed output keeps its end, where the error is.
            local output = if failed and #shown > Entries.MOST_OUTPUT then
              "…\n" .. shown:sub(#shown - Entries.MOST_OUTPUT + 1) else Entries.cut(shown, Entries.MOST_OUTPUT) end
            if output ~= "" then call["output"] = output:gsub("\n+$", "") end
            if reading ~= nil then
              local ending = reading.ending
              if ending ~= nil then call["ending"] = ending end
              if reading.from_end then call["output_from"] = "end" end
            end
            -- Pictures the result holds (Claude Code reading a screenshot), then image files its output names.
            local files: mut {Json.Value} = {}
            for _, part in ipairs(Json.array_of(block["content"]) or {}) do
              local inner = Json.object_of(part) or {}
              local read = if use ~= nil then read_of[use] else nil end
              local named = read ~= nil and prompted[read] == true
              if inner["type"] == "image" and #files < Entries.MOST_PICTURES and not named then
                local file = block_file(inner)
                if file ~= nil then files[#files + 1] = file end
              end
            end
            named_files(whole, files)
            -- The files its Lua wrote, where it ran: each once.
            if block["is_error"] ~= true and pictures ~= nil and use ~= nil then
              for _, path in ipairs(writes[use] or {}) do
                local f = pictures.path(path)
                local had = false
                for _, kept in ipairs(files) do
                  if f ~= nil and (Json.object_of(kept) or {})["path"] == f.path then had = true end
                end
                if f ~= nil and not had and #files < Entries.MOST_PICTURES then
                  local chip = Attach.file_json(f)
                  files[#files + 1] = chip
                end
              end
            end
            if #files > 0 then call["files"] = Json.array(files) end
            call["status"] = if failed then "failed" else "ran" end
            local reason = if failed then Entries.failure(output) else nil end
            if reason ~= nil then call["reason"] = reason end
            local started = Json.integer_of(call["at"]) or 0
            if at > 0 and started > 0 and at >= started then
              ended[id_of(call)] = at
              call["took"] = Entries.took(at - started)
            end
          end
        end
      end
    end
  end
  -- With no turn running, a call with no result never ends: the process running it died (a reboot, a crash).
  if settled == true then
    for _, call in pairs(calls) do
      if call["status"] == "running" then call["status"] = "stopped" end
    end
  end
  return Json.array(group_runs(out, ended, saids, settled == false)), first > 1 or offset > 0
end

--- A chat's title: the first words of its first prompt that make a name ([`Name.from_prompt`]), or nil.
function Entries.named(messages: {Json.Value}): string?
  for _, m in ipairs(messages) do
    local message = Json.object_of(m)
    local content = if message ~= nil and message["role"] == "user" then message["content"] else nil end
    local first = Json.object_of((Json.array_of(content) or {})[1])
    local text = if content is string then content elseif first ~= nil then Json.string_of(first["text"]) else nil end
    if text ~= nil then
      local _, words = Attach.shown(relayed(text))
      local name = Name.from_prompt(words)
      if name ~= nil then return name end
    end
  end
  return nil
end

return Entries
