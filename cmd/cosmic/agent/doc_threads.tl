--- A chat's doc (Will: doc-first): one Markdown file the person writes in and comments on, and the comment threads
--- on it. The person's comments come as lines of a prompt (`[note PATH START STOP "QUOTE"] words` opens a thread on
--- words, `[re N] words` replies in thread N, other words are a comment on the whole doc); [`DocThreads.prompt`]
--- turns them, with what changed in the file since the agent last saw it, into the words the agent reads. The agent
--- answers each comment as a paragraph `[re N] words` (`[re N done]` where it resolved it), which
--- [`DocThreads.replied`] puts in the threads. A thread whose last word is the agent's question waits on the person
--- ([`DocThreads.asking`]): herdr shows the chat blocked. Threads follow their words as the file changes
--- ([`DocThreads.refind`]): the nearest copy of the words, else the nearest paragraph, marked moved.
---
---     local d = DocThreads.new("/src/plan.md")
---     local said = DocThreads.prompt(d, '[note /src/plan.md 2 6 "Plan"] why?', "# Plan\n", 1)
---     assert(said:find("comment 1", 1, true) ~= nil and #d.threads == 1)
---     DocThreads.replied(d, "[re 1 done] It is the title.", 2)
---     assert(d.threads[1]!.state == "done" and #d.threads[1]!.entries == 2)

local Json = require("cosmic.json")

local record DocThreads
  --- One word in a thread: the person's ("you") or the agent's ("agent"), and when, in seconds since 1970.
  record Entry
    who: string
    text: string
    at: integer
  end

  --- A comment thread: on words of the doc (`quote`, at bytes `start` to `stop` of the file, from 0, `stop` not
  --- included), or on the whole doc (no quote). `moved` where its words are gone and it stands on the paragraph
  --- nearest where they were. open, asked (the agent asked the person something) or done.
  record Thread
    id: integer
    quote?: string
    mut start?: integer
    mut stop?: integer
    mut line?: integer
    mut moved?: boolean
    mut state: string
    entries: mut {Entry}
  end

  --- The chat's doc: its file, how many times the person sent the agent comments (its revision), the threads, and
  --- the file's words as last read.
  record Doc
    path: string
    mut rev: integer
    threads: mut {Thread}
    mut text?: string
  end

  --- A paragraph of a doc: bytes `start` to `stop` (from 0, `stop` not included) and its words.
  record Paragraph
    start: integer
    stop: integer
    text: string
  end

  --- What the agent reads first in each prompt that carries comments: what the doc is and how to answer.
  ASK: string
  --- The most a diff may hold, in bytes: past it the agent is told to read the file.
  MOST_DIFF: integer
end

DocThreads.ASK = "This chat's doc. Act on the comments by editing the file. Then answer each comment in your " ..
  "reply as its own paragraph starting [re N] (write [re N done] where you resolved it). Keep each answer to one " ..
  "or two sentences. Where you need the person to decide, ask in that comment's answer and end it with a question mark."
DocThreads.MOST_DIFF = 4096

--- A doc at `path` with no threads.
function DocThreads.new(path: string): DocThreads.Doc
  return { path = path, rev = 0, threads = {} }
end

--- The doc's paragraphs: blocks between blank lines, each list item and each heading its own.
---
---     local ps = DocThreads.paragraphs("# A\n\nOne\ntwo\n\n- x\n- y\n")
---     assert(#ps == 4 and ps[2]!.text == "One two" and ps[4]!.text == "- y")
function DocThreads.paragraphs(text: string): {DocThreads.Paragraph}
  local out: mut {DocThreads.Paragraph} = {}
  local at = 0
  local blank, joinable = true, false
  for line in (text .. "\n"):gmatch("(.-)\n") do
    local start = at
    at = at + #line + 1
    if line:match("^%s*$") then
      blank = true
    else
      local item = line:match("^%s*[-*+]%s") ~= nil or line:match("^%s*%d+[.)]%s") ~= nil
      local heading = line:match("^#") ~= nil
      local last = out[#out]
      if last ~= nil and not blank and not item and not heading and joinable then
        table.remove(out)
        local joined: DocThreads.Paragraph = { start = last.start, stop = start + #line,
          text = last.text .. " " .. (line:match("^%s*(.-)%s*$") or line) }
        out[#out + 1] = joined
      else
        out[#out + 1] = { start = start, stop = start + #line, text = line:match("^%s*(.-)%s*$") or line }
      end
      joinable = not item and not heading
      blank = false
    end
  end
  return out
end

-- The line (from 1) of byte `at` (from 0) in `text`.
local function line_at(text: string, at: integer): integer
  local n = 1
  for _ in text:sub(1, at):gmatch("\n") do
    n = n + 1
  end
  return n
end

--- Moves each thread on words to where its words are now in `text`: the copy nearest where they were; where they
--- are gone, the paragraph nearest, marked moved (its quote stays, so the agent and the person know what it was on).
---
---     local d = DocThreads.new("/p.md")
---     local _ = DocThreads.prompt(d, '[note /p.md 6 9 "two"] hm', "one\n\ntwo\n", 1)
---     DocThreads.refind(d, "zero\n\none\n\ntwo\n")
---     assert(d.threads[1]!.start == 11 and not d.threads[1]!.moved)
---     DocThreads.refind(d, "zero\n\none\n\nthree\n")
---     assert(d.threads[1]!.moved and d.threads[1]!.start == 11 and d.threads[1]!.line == 5)
function DocThreads.refind(d: DocThreads.Doc, text: string)
  d.text = text
  for _, th in ipairs(d.threads) do
    local quote, was = th.quote, th.start or 0
    if quote ~= nil and quote ~= "" then
      if text:sub(was + 1, was + #quote) == quote then
        th.stop, th.moved = was + #quote, nil
      else
        local best: integer? = nil
        local from = 1
        while true do
          local i = text:find(quote, from, true)
          if i == nil then break end
          if best == nil or math.abs(i - 1 - was) < math.abs(best - was) then best = i - 1 end
          from = i + 1
        end
        if best ~= nil then
          th.start, th.stop, th.moved = best, best + #quote, nil
        else
          local near: DocThreads.Paragraph? = nil
          for _, p in ipairs(DocThreads.paragraphs(text)) do
            local gap = if was < p.start then p.start - was elseif was > p.stop then was - p.stop else 0 end
            local near_gap = if near == nil then math.huge elseif was < near.start then near.start - was
              elseif was > near.stop then was - near.stop else 0 end
            if gap < near_gap then near = p end
          end
          if near ~= nil then th.start, th.stop = near.start, near.stop end
          th.moved = true
        end
      end
      th.line = line_at(text, th.start or 0)
    end
  end
end

--- What changed from `a` to `b`, line by line: `-N: line` where line N of `a` went, `+N: line` where line N of `b`
--- came; "" where nothing did, nil where the files are too long to compare.
---
---     assert(DocThreads.diff("a\nb\n", "a\nc\n") == "-2: b\n+2: c")
function DocThreads.diff(a: string, b: string): string?
  local x, y: mut {string}, mut {string} = {}, {}
  for l in a:gmatch("([^\n]*)\n?") do
    x[#x + 1] = l
  end
  for l in b:gmatch("([^\n]*)\n?") do
    y[#y + 1] = l
  end
  if x[#x] == "" then table.remove(x) end
  if y[#y] == "" then table.remove(y) end
  if #x * #y > 400000 then return nil end
  local L: mut {integer: mut {integer: integer}} = {}
  for i = #x + 1, 1, -1 do
    L[i] = {}
    for j = #y + 1, 1, -1 do
      if i > #x or j > #y then
        L[i]![j] = 0
      elseif x[i] == y[j] then
        L[i]![j] = L[i + 1]![j + 1]! + 1
      else
        L[i]![j] = math.max(L[i + 1]![j]!, L[i]![j + 1]!)
      end
    end
  end
  local out: mut {string} = {}
  local i, j = 1, 1
  while i <= #x or j <= #y do
    if i <= #x and j <= #y and x[i] == y[j] then
      i, j = i + 1, j + 1
    elseif j <= #y and (i > #x or L[i]![j + 1]! >= L[i + 1]![j]!) then
      out[#out + 1] = "+" .. tostring(j) .. ": " .. y[j]!
      j = j + 1
    else
      out[#out + 1] = "-" .. tostring(i) .. ": " .. x[i]!
      i = i + 1
    end
  end
  return table.concat(out, "\n")
end

local function thread(d: DocThreads.Doc, id: integer): DocThreads.Thread?
  for _, th in ipairs(d.threads) do
    if th.id == id then return th end
  end
  return nil
end

local function next_id(d: DocThreads.Doc): integer
  local n = 0
  for _, th in ipairs(d.threads) do
    n = math.max(n, th.id)
  end
  return n + 1
end

local function cut(s: string, most: integer): string
  local w = s:gsub("%s+", " "):match("^%s*(.-)%s*$") or s
  if #w <= most then return w end
  return w:sub(1, most - 3) .. "..."
end

--- Whether `line` (a prompt, its key gone) carries comments on the doc at `path`: a `[note]` on it or a `[re N]`.
function DocThreads.carries(path: string, line: string): boolean
  for l in (line .. "\n"):gmatch("(.-)\n") do
    if l:match("^%[re %d+%]") then return true end
    local p = l:match("^%[note (%S+) %d+ %d+ ")
    if p == path then return true end
  end
  return false
end

--- Takes the comments in `line` (a prompt the person sent, its key gone) at `at`: each `[note]` on the doc opens a
--- thread, each `[re N] words` replies in thread N, and the other words (lines that are no other bracketed part) open
--- a thread on the whole doc. `now` is the file's words now, `base` its words when the agent last saw them (nil the
--- first time). The words the agent reads: what the doc is and how to answer, what changed, each comment by its
--- thread's number, then the line's other parts ([attach], [point]...) as they were.
function DocThreads.prompt(d: DocThreads.Doc, line: string, now: string, at: integer, base?: string): string
  local comments: mut {string} = {}
  local rest: mut {string} = {}
  local plain: mut {string} = {}
  local function said(th: DocThreads.Thread, words: string)
    th.entries[#th.entries + 1] = { who = "you", text = words, at = at }
    th.state = "open"
  end
  for l in (line .. "\n"):gmatch("(.-)\n") do
    local n, words = l:match("^%[re (%d+)%]%s*(.*)$")
    local path, s, e, quote_json, note_words = l:match('^%[note (%S+) (%d+) (%d+) ("[^\n]*")%]%s*(.*)$')
    if n ~= nil and words ~= nil then
      local th = thread(d, math.tointeger(tonumber(n)) or 0)
      if th ~= nil and words ~= "" then
        local last = th.entries[#th.entries]
        said(th, words)
        local before = if last ~= nil and last.who == "agent" then ' (you said: "' .. cut(last.text, 200) .. '")' else "" end
        comments[#comments + 1] = "comment " .. tostring(th.id) .. ", a reply" .. before .. ": " .. words
      end
    elseif path ~= nil and path == d.path and quote_json ~= nil and note_words ~= nil then
      -- The quote is the last JSON string before "]": the words may hold quotes of their own.
      local q = Json.string_of((Json.decode(quote_json))) or ""
      local start = math.tointeger(tonumber(s)) or 0
      local th: DocThreads.Thread = { id = next_id(d), quote = q, start = start,
        stop = math.tointeger(tonumber(e)) or start, state = "open", entries = {} }
      th.line = line_at(now, start)
      d.threads[#d.threads + 1] = th
      said(th, note_words)
      comments[#comments + 1] = "comment " .. tostring(th.id) .. ", on line " .. tostring(th.line) .. ' ("' ..
        cut(q, 300) .. '"): ' .. note_words
    elseif l:match("^%[%a+ ") ~= nil then
      rest[#rest + 1] = l
    elseif l:match("%S") then
      plain[#plain + 1] = l
    end
  end
  if #plain > 0 then
    local words = table.concat(plain, "\n")
    local th: DocThreads.Thread = { id = next_id(d), state = "open", entries = {} }
    d.threads[#d.threads + 1] = th
    said(th, words)
    comments[#comments + 1] = "comment " .. tostring(th.id) .. ", on the whole doc: " .. words
  end
  local from = d.rev
  d.rev = d.rev + 1
  local out: mut {string} = { "[doc " .. d.path .. " r" .. tostring(from) .. " r" .. tostring(d.rev) .. "] " ..
      DocThreads.ASK }
  if base == nil then
    out[#out + 1] = "(Your first look at it: read the file.)"
  else
    local changed = DocThreads.diff(base, now)
    if changed == nil or #changed > DocThreads.MOST_DIFF then
      out[#out + 1] = "The person changed a lot since you last saw it: read the file."
    elseif changed ~= "" then
      out[#out + 1] = "What the person changed since you last saw it (line numbers of the file now):\n" .. changed
    end
  end
  for _, c in ipairs(comments) do
    out[#out + 1] = c
  end
  for _, r in ipairs(rest) do
    out[#out + 1] = r
  end
  DocThreads.refind(d, now)
  return table.concat(out, "\n")
end

--- Puts the agent's answers in `text` (its reply) into the threads they name, at `at`: `[re N] words` answers,
--- `[re N done]` resolves, and an answer ending in a question mark asks the person. How many it took.
---
---     local d = DocThreads.new("/p.md")
---     local _ = DocThreads.prompt(d, "tidy it", "x\n", 1)
---     assert(DocThreads.replied(d, "Done.\n\n[re 1] Which part?", 2) == 1)
---     assert(DocThreads.asking(d) == d.threads[1])
function DocThreads.replied(d: DocThreads.Doc, text: string, at: integer): integer
  local took = 0
  local marked = "\n" .. text
  local pos = 1
  while true do
    local s, e, n, done = marked:find("\n%s*%[re (%d+)( ?d?o?n?e?)%]", pos)
    if s == nil or e == nil then break end
    local next_s = marked:find("\n%s*%[re %d+", e + 1)
    local body = marked:sub(e + 1, (next_s or (#marked + 1)) - 1):match("^%s*(.-)%s*$") or ""
    -- A paragraph after a blank line is no longer the answer.
    body = body:match("^(.-)\n%s*\n") or body
    local th = thread(d, math.tointeger(tonumber(n)) or 0)
    -- An answer the thread holds already (a reply read again after a restart) is not taken twice.
    local held = false
    if th ~= nil then
      for _, one in ipairs(th.entries) do
        if one.who == "agent" and one.text == body then held = true end
      end
    end
    if th ~= nil and body ~= "" and not held then
      th.entries[#th.entries + 1] = { who = "agent", text = body, at = at }
      th.state = if (done or ""):match("done") then "done" elseif (body .. " "):match("%?[\"')]*%s") then "asked" else "open" end
      took = took + 1
    end
    pos = e + 1
  end
  return took
end

--- The first thread that waits on the person (the agent asked something), or nil.
function DocThreads.asking(d: DocThreads.Doc): DocThreads.Thread?
  for _, th in ipairs(d.threads) do
    if th.state == "asked" then return th end
  end
  return nil
end

--- The doc as the view gives it (doc/guides/internal/chat-protocol.md, `doc`).
function DocThreads.view(d: DocThreads.Doc): Json.Value
  local threads: mut {Json.Value} = {}
  for _, th in ipairs(d.threads) do
    local entries: mut {Json.Value} = {}
    for _, e in ipairs(th.entries) do
      entries[#entries + 1] = { who = e.who, text = e.text, at = e.at }
    end
    local o: mut {string: Json.Value} = { id = th.id, state = th.state, entries = Json.array(entries) }
    if th.quote ~= nil then
      o["quote"] = th.quote
      o["start"] = th.start or 0
      o["stop"] = th.stop or th.start or 0
      o["line"] = th.line or 1
    end
    if th.moved == true then o["moved"] = true end
    threads[#threads + 1] = o
  end
  return { path = d.path, rev = d.rev, threads = Json.array(threads) }
end

--- The doc an earlier run of the chat had, from the text of the view file it wrote (nil for none): nil where it had
--- none.
---
---     local d = DocThreads.new("/p.md")
---     local _ = DocThreads.prompt(d, "hi", "x\n", 1)
---     local back = DocThreads.kept(Json.encode({ doc = DocThreads.view(d) })!)!
---     assert(back.path == "/p.md" and back.rev == 1 and back.threads[1]!.entries[1]!.text == "hi")
function DocThreads.kept(view?: string): DocThreads.Doc?
  if view == nil then return nil end
  local o = Json.object_of((Json.decode(view)))
  local doc = if o ~= nil then Json.object_of(o["doc"]) else nil end
  local path = if doc ~= nil then Json.string_of(doc["path"]) else nil end
  if doc == nil or path == nil then return nil end
  local d = DocThreads.new(path)
  d.rev = Json.integer_of(doc["rev"]) or 0
  for _, one in ipairs(Json.array_of(doc["threads"]) or {}) do
    local t = Json.object_of(one) or {}
    local entries: mut {DocThreads.Entry} = {}
    for _, e in ipairs(Json.array_of(t["entries"]) or {}) do
      local eo = Json.object_of(e) or {}
      entries[#entries + 1] = { who = Json.string_of(eo["who"]) or "you", text = Json.string_of(eo["text"]) or "",
        at = Json.integer_of(eo["at"]) or 0 }
    end
    local th: DocThreads.Thread = { id = Json.integer_of(t["id"]) or 0, quote = Json.string_of(t["quote"]),
      start = Json.integer_of(t["start"]), stop = Json.integer_of(t["stop"]), line = Json.integer_of(t["line"]),
      moved = Json.boolean_of(t["moved"]), state = Json.string_of(t["state"]) or "open", entries = entries }
    d.threads[#d.threads + 1] = th
  end
  return d
end

return DocThreads
