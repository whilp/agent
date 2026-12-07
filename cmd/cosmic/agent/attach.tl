--- Files a prompt carries: the herdr mod's + glyph, a drop on its window, or a path typed as `[attach /path]` on the
--- prompt's first lines. The mod sends paths, never bytes ([`Attach.split`]); cosmic reads each file here, where the
--- chat runs, and makes the prompt the model gets ([`Attach.expand`]): an image goes as an image block, a text file's
--- words go in the prompt, and any other file is named with its path, which the model can read itself. The prompt
--- keeps one line for each file (`[attached image /a/shot.png (PNG, 120 KB)]`), so the model knows its path, and the
--- view draws those lines as chips ([`Attach.shown`]), never the bytes. Chat and bridge mode take the same path.
---
---     local paths, rest = Attach.split("[attach /tmp/a.png]\nwhat is this?")
---     assert(paths[1] == "/tmp/a.png" and rest == "what is this?")

local Codec = require("cosmic.codec")
local Fs = require("cosmic.fs")
local Hash = require("cosmic.hash")
local Image = require("cosmic.agent.image")
local Json = require("cosmic.json")
local String = require("cosmic.string")

local record Attach
  --- One file of a prompt, as the view shows it: its name, where it is, what it is, its size in words, and why it was
  --- not taken where it was not.
  record File
    name: string
    path: string
    --- "image", "text" or "file" (named only).
    kind: string
    size: string
    why: string
    --- An image's pixels across and down, which the mod opens it at; 0 where unknown.
    width: integer
    height: integer
  end

  --- A comment on an image ([`Attach.expand`]): its number in the prompt, the image (and its size, 0 where
  --- unknown), the pixel it points at, and its words.
  --- A comment on a text file is the same, with `kind` "text": the bytes it covers (`start` to `stop`, from 0, the
  --- end left out), the lines they are on, and their words (`quote`, cut).
  record Point
    n: integer
    path: string
    width: integer
    height: integer
    x: integer
    y: integer
    text: string
    kind?: string
    start?: integer
    stop?: integer
    line?: integer
    last_line?: integer
    quote?: string
    who?: string
  end

  --- Reads up to `most` bytes of the file at `path`: its bytes, or nil and why.
  type Read = function(path: string, most: integer): string?, string

  --- The images of a chat that no prompt attached, as chips the view shows ([`Attach.pictures`]): a picture in the
  --- conversation (a tool's result, Claude Code reading a screenshot) and an image file a reply or a run names.
  record Pictures
    --- The image block with `media_type` and base64 `data`, as a file: nil where it is no image.
    block: function(media_type: string, data: string): Attach.File?
    --- The image file at the absolute `path`, as a file: nil where there is none the chat can read.
    path: function(path: string): Attach.File?
  end

  --- The most bytes of a text file a prompt takes in its words; a larger one is named, with its path.
  TEXT_MOST: integer
  --- The most files one prompt carries.
  MOST: integer
  --- How the file at `path` on this machine is now (size and mtime), for [`pictures`]; nil where there is none.
  look: function(path: string): string?
  --- The [`Read`] of this machine's files.
  read: function(path: string, most: integer): string?, string
  --- The most bytes of a file [`stage`] copies; a larger one keeps its own path.
  STAGE_MOST: integer
  --- How long a staged copy stays, in seconds.
  STAGE_KEEP: integer
  --- The folder under <data>/agent that [`stage`] copies into, and the link to it in herdr-app's home, the only place
  --- herdr draws a mod's images from.
  FOLDER: string
  LINK: string
  --- Copies the files at `paths` into a folder of their own under `dir` (named by `now`, in milliseconds), where a
  --- held chat can read them, as the chat's own sandbox reaches its data folder and not the person's files: the copies'
  --- paths, in order; a path that cannot be copied stays as it is (the chat says why it cannot read it). Copies older
  --- than STAGE_KEEP go ([`prune`]).
  stage: function(dir: string, paths: {string}, now: integer): {string}
  --- Takes away what is older than STAGE_KEEP under `dir` (`now` in milliseconds): staged copies, and the image copies
  --- in its seen and fetched folders. A chat drawing an image it copied earlier copies it again when it starts.
  prune: function(dir: string, now: integer)

  --- The paths of the `[attach /path]` lines that start `line`, and the rest of it.
  split: function(line: string): {string}, string
  --- `line` with each of its lines that is only paths of files that exist (`is_file`) made `[attach /path]` lines,
  --- after any it starts with: herdr pastes a file dropped or pasted on a terminal as its path, and its phone app
  --- types a photo's path, so a chat takes them as the mod's + does. A path may be quoted ('...' or "..."), have
  --- its spaces escaped (`\ `), or be a file:// URL; several go on one line, split by spaces.
  pasted: function(line: string, is_file: function(path: string): boolean): string
  --- Whether a regular file is at `path` on this machine.
  is_file: function(path: string): boolean
  --- The comments that start `line` (after its `[attach]` lines, which [`split`] took), numbered in order, and the
  --- rest of it: `[point /path x y] words` on an image; `[note /path start stop "words"] words` on a text file's
  --- bytes from `start` to `stop`, which held the quoted words (a JSON string); and
  --- `[quote reply|prompt "words"] words` on words of the chat itself, a reply's or the person's own prompt's.
  split_points: function(line: string): {Attach.Point}, string
  --- Whether `line` starts with an `[attach]`, `[point]`, `[note]` or `[quote]` line: a prompt [`expand`] changes.
  carries: function(line: string): boolean
  --- `line` as the model gets it: the rest of it after those lines, behind one line for each file (and the words of
  --- each text file), then the comments: image by image (where each points, in pixels and as a share across and
  --- down), file by file ([`say_notes`]), then those on the chat ([`say_quotes`]), each with its words; and the
  --- images: each file's, and each image a comment is on. With no such lines, `line` as it is and no images.
  expand: function(line: string, read: Attach.Read): string, {Image.Picture}
  --- The files `text` (a prompt [`expand`] made) starts with, the rest of it (the person's own words), and its
  --- comments.
  shown: function(text: string): {Attach.File}, string, {Attach.Point}
  --- Adds to `out` the lines that tell the model of the comments `list` on the text file at `path` ([`expand`]):
  --- the file, then each comment's lines, the words it is on, and what it says. Words the file no longer holds where
  --- they were are looked for in it; where they are gone, or the file is not readable, the comment names bytes.
  say_notes: function(out: mut {string}, path: string, list: {Attach.Point}, read: Attach.Read)
  --- Adds to `out` the lines that tell the model of the comments `list` on the chat's own words ([`expand`]).
  say_quotes: function(out: mut {string}, list: {Attach.Point})
  --- The comments of [`shown`] as the view's JSON.
  points_json: function(points: {Attach.Point}): Json.Value
  --- Where herdr's image() finds the copy at `path`: its path under herdr-app's home, through the [`LINK`] to the
  --- [`FOLDER`]; nil for a file that is no copy [`stage`] made. The mod draws an image only where this is given.
  asset: function(path: string): string?
  --- An image's pixels across and down, read from its header (PNG, GIF, WebP, JPEG); nil where it says none.
  dimensions: function(data: string): integer?, integer?
  --- The files of [`shown`] as the view's JSON.
  json: function(files: {Attach.File}): Json.Value
  --- One file of [`json`].
  file_json: function(f: Attach.File): Json.Value
  --- The [`Pictures`] that copy each image once into `dir`/seen (under the [`FOLDER`], so herdr draws it), in a
  --- folder named by its bytes' hash, through `write` (which makes the folders); `read` reads a named file. Each
  --- answer is kept, so a view drawn again reads and writes nothing.
  --- `look`, where given, says how a file is now (its size and mtime; nil where there is none), so an answer, a file or
  --- none, is kept only while the file stays so; without it a path that gave none is asked again.
  pictures: function(dir: string, read: Attach.Read, write: function(path: string, data: string): boolean,
    look?: function(path: string): string?): Attach.Pictures
  --- The paths `text` names that end in one of `endings`, each once, at most `most`.
  named_paths: function(text: string, most: integer, endings: {string: boolean}): {string}
  --- The absolute paths of image files (.png, .jpg, .jpeg, .gif, .webp) and of the text files the reader opens
  --- ([`TEXT_ENDINGS`]) that `text` names, each once, at most `most`.
  named_files: function(text: string, most: integer): {string}
  --- The file endings of the text files a reply or run names that show as chips the reader opens, each with how the
  --- reader shows it: "markdown", "text", or the language its code is highlighted as.
  TEXT_ENDINGS: {string: string}
  --- How many lines `text` has: a last line without its line end counts.
  lines: function(text: string): integer
  --- Whether `data` is text: UTF-8 with no zero byte.
  is_text: function(data: string): boolean
  --- The most bytes of a text file the reader opens, and a comment on one reads.
  DOC_MOST: integer
end

Attach.TEXT_MOST = 256 * 1024
Attach.MOST = 20
Attach.STAGE_MOST = 64 * 1024 * 1024
Attach.STAGE_KEEP = 7 * 24 * 3600
Attach.FOLDER = "herdr-files"
Attach.LINK = "cosmic-files"
Attach.DOC_MOST = 1024 * 1024
Attach.TEXT_ENDINGS = { md = "markdown", markdown = "markdown", txt = "text", lua = "lua", tl = "lua",
  js = "javascript", mjs = "javascript", ts = "typescript", py = "python", go = "go", rs = "rust", c = "c", h = "c",
  zig = "zig", json = "json", yaml = "yaml", yml = "yaml", toml = "toml", sh = "bash", css = "css", html = "html",
  sql = "sql" }

--- `n` bytes in words: "812 B", "3 KB", "1.2 MB".
local function size_of(n: integer): string
  if n < 1024 then return tostring(n) .. " B" end
  if n < 1024 * 1024 then return tostring((n + 512) // 1024) .. " KB" end
  return string.format("%.1f MB", n / (1024 * 1024))
end

function Attach.look(path: string): string?
  local st, _ = Fs.stat(path)
  if st == nil then return nil end
  return tostring(st.size) .. ":" .. tostring(st.mtime) .. "." .. tostring(st.mtime_ns)
end

function Attach.read(path: string, most: integer): string?, string
  local data, why = Fs.read(path, most)
  if data == nil then return nil, tostring(why) end
  return data, ""
end

local function name_of(path: string): string
  return path:match("([^/]+)/*$") or path
end

function Attach.prune(dir: string, now: integer)
  for _, name in ipairs((Fs.list(dir)) or {}) do
    local made = math.tointeger(tonumber(name:match("^(%d+)%-") or ""))
    if made ~= nil and made < now - Attach.STAGE_KEEP * 1000 then
      local _, _ = Fs.remove_tree(dir .. "/" .. name)
    end
  end
  -- Copies named by their bytes: gone a STAGE_KEEP after their folder was made.
  for _, under in ipairs({ "seen", "fetched" }) do
    local folder = dir .. "/" .. under
    for _, name in ipairs((Fs.list(folder)) or {}) do
      local st, _ = Fs.stat(folder .. "/" .. name)
      if st ~= nil and st.mtime < now // 1000 - Attach.STAGE_KEEP then
        local _, _ = Fs.remove_tree(folder .. "/" .. name)
      end
    end
  end
end

function Attach.stage(dir: string, paths: {string}, now: integer): {string}
  Attach.prune(dir, now)
  local out: mut {string} = {}
  for i, path in ipairs(paths) do
    local copy = path
    local data, _ = Fs.read(path, Attach.STAGE_MOST + 1)
    if data ~= nil and #data <= Attach.STAGE_MOST then
      local folder = dir .. "/" .. tostring(now) .. "-" .. tostring(i)
      local made, _ = Fs.mkdirs(folder, 0x1c0)
      local to = folder .. "/" .. name_of(path)
      if made ~= nil then
        local wrote, _ = Fs.write(to, data, 0x180)
        if wrote ~= nil then copy = to end
      end
    end
    out[#out + 1] = copy
  end
  return out
end

function Attach.split(line: string): {string}, string
  local paths: mut {string} = {}
  local rest = line
  while true do
    local path, after = rest:match("^%[attach (/[^\n]-)%]\n?(.*)$")
    if path == nil or after == nil then break end
    paths[#paths + 1] = path
    rest = after
  end
  return paths, rest
end

-- The words of `line` as a shell splits them (quotes, backslashes), or nil where a quote is left open.
local function shell_words(line: string): {string}?
  local words: mut {string} = {}
  local word: mut {string} = {}
  local started = false
  local i = 1
  local n = #line
  while i <= n do
    local c = line:sub(i, i)
    if c == " " or c == "\t" then
      if started then words[#words + 1] = table.concat(word) end
      word, started = {}, false
      i = i + 1
    elseif c == "'" then
      local close = line:find("'", i + 1, true)
      if close == nil then return nil end
      local quoted = line:sub(i + 1, close - 1)
      word[#word + 1] = quoted
      started = true
      i = close + 1
    elseif c == "\"" then
      i = i + 1
      while true do
        if i > n then return nil end
        local d = line:sub(i, i)
        if d == "\"" then break end
        if d == "\\" and i < n then
          i = i + 1
          d = line:sub(i, i)
        end
        word[#word + 1] = d
        i = i + 1
      end
      started = true
      i = i + 1
    elseif c == "\\" and i < n then
      local escaped = line:sub(i + 1, i + 1)
      word[#word + 1] = escaped
      started = true
      i = i + 2
    else
      word[#word + 1] = c
      started = true
      i = i + 1
    end
  end
  if started then words[#words + 1] = table.concat(word) end
  return words
end

-- The path a pasted word names: itself where absolute, a file:// URL's path (%XX decoded), else nil.
local function path_of(word: string): string?
  if word:sub(1, 1) == "/" then return word end
  local url = word:match("^file://[^/]*(/.*)$")
  if url == nil then return nil end
  return (url:gsub("%%(%x%x)", function(hex: string): string
    return string.char(tonumber(hex, 16) or 63)
  end))
end

function Attach.pasted(line: string, is_file: function(path: string): boolean): string
  local paths, rest = Attach.split(line)
  local found: mut {string} = {}
  local kept: mut {string} = {}
  for text in (rest .. "\n"):gmatch("([^\n]*)\n") do
    local words = if text:match("^%s*$") == nil and #text <= 4096 then shell_words(text) else nil end
    local named: mut {string} = {}
    for _, word in ipairs(words or {}) do
      local path = path_of(word)
      -- A path with "]" or a line break cannot stand in an [attach] line.
      if path == nil or path:find("[%]\n]") ~= nil or not is_file(path) then
        named = {}
        break
      end
      named[#named + 1] = path
    end
    if #named > 0 then
      for _, path in ipairs(named) do
        found[#found + 1] = path
      end
    else
      kept[#kept + 1] = text
    end
  end
  if #found == 0 then return line end
  local out: mut {string} = {}
  for _, path in ipairs(paths) do
    out[#out + 1] = "[attach " .. path .. "]"
  end
  for _, path in ipairs(found) do
    out[#out + 1] = "[attach " .. path .. "]"
  end
  local words = table.concat(kept, "\n"):gsub("^%s+", ""):gsub("%s+$", "")
  if words ~= "" then out[#out + 1] = words end
  return table.concat(out, "\n")
end

function Attach.is_file(path: string): boolean
  local st, _ = Fs.status(path)
  return st ~= nil and st.exists and not st.is_dir
end

-- The marks around a text file's words in the prompt.
local OPEN <const> = "<attached path=\""
local CLOSE <const> = "</attached>"

-- The integer `digits` spell, or 0.
local function int(digits?: string): integer
  return math.tointeger(tonumber(digits or "")) or 0
end

-- The end of the JSON string that starts at `at` in `s` (its closing quote), or nil.
local function string_end(s: string, at: integer): integer?
  if s:sub(at, at) ~= '"' then return nil end
  local i = at + 1
  while i <= #s do
    local c = s:sub(i, i)
    if c == "\\" then
      i = i + 2
    elseif c == '"' then
      return i
    elseif c == "\n" then
      return nil
    else
      i = i + 1
    end
  end
  return nil
end

-- A bracketed line's head ends in a JSON string (`"..."]`): the string, the words after the head, and the rest after
-- the line.
local record Tail
  quote: string
  text: string
  after: string
end

-- The [`Tail`] whose JSON string starts at `at` in `rest`; nil where there is none.
local function quoted_tail(rest: string, at: integer): Tail?
  local stop = string_end(rest, at)
  if stop == nil or rest:sub(stop + 1, stop + 1) ~= "]" then return nil end
  local decoded, _ = Json.decode(rest:sub(at, stop))
  local quote = Json.string_of(decoded)
  local text, after = rest:sub(stop + 2):match("^ ?([^\n]*)\n?(.*)$")
  if quote == nil or text == nil or after == nil then return nil end
  return { quote = quote, text = text, after = after }
end

-- Adds the `[quote who "words"] words` or `[note /path start stop "words"] words` line that starts `rest` to
-- `points`, as a comment: the rest after it; nil where `rest` starts with neither.
local function quoted_line(rest: string, points: mut {Attach.Point}): string?
  local _, opens, who = rest:find('^%[quote (%a+) "')
  if opens ~= nil and (who == "reply" or who == "prompt") then
    local tail = quoted_tail(rest, opens)
    if tail == nil then return nil end
    local pt: Attach.Point = { n = #points + 1, path = "", width = 0, height = 0, x = 0, y = 0, text = tail.text,
      kind = "chat", who = who, quote = tail.quote }
    points[#points + 1] = pt
    return tail.after
  end
  local _, ends, path, a, b = rest:find('^%[note (/[^\n]-) (%d+) (%d+) "')
  if ends == nil or path == nil then return nil end
  local tail = quoted_tail(rest, ends)
  if tail == nil then return nil end
  local first, second = int(a), int(b)
  local pt: Attach.Point = { n = #points + 1, path = path, width = 0, height = 0, x = 0, y = 0, text = tail.text,
    kind = "text", start = math.min(first, second), stop = math.max(first, second), quote = tail.quote }
  points[#points + 1] = pt
  return tail.after
end

function Attach.split_points(line: string): {Attach.Point}, string
  local points: mut {Attach.Point} = {}
  local rest = line
  while true do
    local after_quote = quoted_line(rest, points)
    if after_quote ~= nil then
      rest = after_quote
      continue
    end
    local path, a, b, text, after = rest:match("^%[point (/[^\n]-) (%d+) (%d+)%] ?([^\n]*)\n?(.*)$")
    if path == nil or after == nil then break end
    local pt: Attach.Point = { n = #points + 1, path = path, width = 0, height = 0, x = int(a), y = int(b),
      text = text or "" }
    points[#points + 1] = pt
    rest = after
  end
  return points, rest
end

-- A share of `whole` in percent, for the model: "44%".
local function share(at: integer, whole: integer): string
  if whole <= 0 then return "?" end
  return tostring(math.floor(at * 100 / whole + 0.5)) .. "%"
end

-- The line `at` (a byte, from 0) is on in `data`, from 1.
local function line_at(data: string, at: integer): integer
  local n = 1
  for _ in data:sub(1, at):gmatch("\n") do
    n = n + 1
  end
  return n
end

function Attach.lines(text: string): integer
  return line_at(text, #text) - (if text == "" or text:sub(-1) == "\n" then 1 else 0 end)
end

function Attach.is_text(data: string): boolean
  return data:find("\0", 1, true) == nil and utf8.len(data) ~= nil
end

-- Where `words` are in `data` nearest the byte `near` (both from 0); nil where they are not there.
local function nearest(data: string, words: string, near: integer): integer?
  local best: integer? = nil
  local from = 1
  while true do
    local at = data:find(words, from, true)
    if at == nil then break end
    if best == nil or math.abs(at - 1 - near) < math.abs(best - near) then best = at - 1 end
    if at - 1 >= near then break end
    from = at + 1
  end
  return best
end

-- `text` on one line, without double quotes, cut at `most` characters ("…").
local function quoted(text: string, most: integer): string
  local one = text:gsub("%s+", " "):gsub('"', "'"):gsub("^ ", ""):gsub(" $", "")
  local n = utf8.len(one)
  if n ~= nil and n > most then
    one = one:sub(1, (utf8.offset(one, most + 1) or (#one + 1)) - 1) .. "…"
  end
  return one
end

function Attach.say_notes(out: mut {string}, path: string, list: {Attach.Point}, read: Attach.Read)
  local read_data, why = read(path, Attach.DOC_MOST + 1)
  -- Only a file the reader could open has lines: else each comment names its bytes.
  local data: string? = read_data
  if read_data ~= nil and (#read_data > Attach.DOC_MOST or not Attach.is_text(read_data)) then
    data, why = nil, if #read_data > Attach.DOC_MOST then "more than 1 MB" else "not text" end
  end
  if data == nil then
    local head = "[comments on file " .. path .. " (not readable: " .. why:gsub("[()%[%]]", "") .. ")]"
    out[#out + 1] = head
  else
    local head = "[comments on file " .. path .. " (" .. String.counted(Attach.lines(data), "line") .. ")]"
    out[#out + 1] = head
  end
  for _, pt in ipairs(list) do
    local start, stop = pt.start or 0, pt.stop or 0
    local words = pt.quote or ""
    -- The words the person chose, where the file still holds them: at their place, else where they are now (the
    -- place nearest the old one).
    local here = data
    if here ~= nil and words ~= "" and here:sub(start + 1, stop) ~= words then
      local at = nearest(here, words, start)
      if at ~= nil then start, stop = at, at + #words else here = nil end
    end
    local where: string
    if here == nil then
      where = "bytes " .. tostring(start) .. "-" .. tostring(stop)
    else
      local first = line_at(here, start)
      local last = line_at(here, math.max(start, stop - 1))
      where = if first == last then "line " .. tostring(first) else "lines " .. tostring(first) .. "-" .. tostring(last) end
      if words == "" then words = here:sub(start + 1, stop) end
    end
    local said = tostring(pt.n) .. ". " .. where .. ', on "' .. quoted(words, 120) .. '"'
    out[#out + 1] = said .. ": " .. pt.text
  end
end

function Attach.say_quotes(out: mut {string}, list: {Attach.Point})
  out[#out + 1] = "[comments on this chat]"
  for _, pt in ipairs(list) do
    local whose = if pt.who == "prompt" then "my prompt" else "your reply" end
    local said = tostring(pt.n) .. ". on " .. whose .. ', "' .. quoted(pt.quote or "", 300) .. '": ' .. pt.text
    out[#out + 1] = said
  end
end

function Attach.carries(line: string): boolean
  local paths, rest = Attach.split(line)
  local points, _ = Attach.split_points(rest)
  return #paths + #points > 0
end

function Attach.expand(line: string, read: Attach.Read): string, {Image.Picture}
  local paths, after_files = Attach.split(line)
  local points, rest = Attach.split_points(after_files)
  if #paths == 0 and #points == 0 then return line, {} end
  local out: mut {string} = {}
  local images: mut {Image.Picture} = {}
  for i, path in ipairs(paths) do
    -- One byte past the most tells a file that is too big without reading all of it.
    local data, why: string?, string = nil, ""
    if i <= Attach.MOST then
      data, why = read(path, math.max(Image.MAX_BYTES, Attach.TEXT_MOST) + 1)
    end
    local function named(kind: string, about: string)
      out[#out + 1] = "[attached " .. kind .. " " .. path .. " (" .. about .. ")]"
    end
    if i > Attach.MOST then
      named("file", "not included: a prompt takes at most " .. String.counted(Attach.MOST, "file"))
    elseif data == nil then
      named("file", "not included: " .. why)
    else
      local picture, _ = Image.new(data)
      local size = size_of(#data)
      if #data > math.max(Image.MAX_BYTES, Attach.TEXT_MOST) then
        size = "more than " .. size_of(#data - 1)
      end
      if picture ~= nil then
        images[#images + 1] = picture
        local format = picture.media_type:match("/(%w+)$") or picture.media_type
        local w, h = Attach.dimensions(data)
        local dims = if w ~= nil and h ~= nil then tostring(w) .. "x" .. tostring(h) .. ", " else "" end
        named("image", format:upper() .. ", " .. dims .. size)
      elseif not Attach.is_text(data) then
        named("file", size .. ", not text: read it at its path")
      elseif #data > Attach.TEXT_MOST then
        named("file", size .. ", too long to include: read it at its path")
      elseif data:find(CLOSE, 1, true) ~= nil then
        named("file", size .. ", holds " .. CLOSE .. ": read it at its path")
      else
        named("text", size)
        local block = OPEN .. path .. "\">\n" .. data .. (if data:sub(-1) == "\n" then "" else "\n" end) .. CLOSE
        out[#out + 1] = block
      end
    end
  end
  -- The comments, image by image in the order first named; each image goes once, after the files'.
  local order: mut {string} = {}
  local by: mut {string: mut {Attach.Point}} = {}
  for _, pt in ipairs(points) do
    if by[pt.path] == nil then
      by[pt.path] = {}
      order[#order + 1] = pt.path
    end
    local list = by[pt.path]!
    list[#list + 1] = pt
  end
  local attached: mut {string: boolean} = {}
  for _, path in ipairs(paths) do
    attached[path] = true
  end
  for _, path in ipairs(order) do
    local list = by[path]!
    if list[1]!.kind == "chat" then
      Attach.say_quotes(out, list)
      continue
    end
    if list[1]!.kind == "text" then
      Attach.say_notes(out, path, list, read)
      continue
    end
    do
      local data, why = read(path, Image.MAX_BYTES + 1)
      local w, h: integer?, integer? = nil, nil
      local picture: Image.Picture? = nil
      local refused = why
      if data ~= nil then
        w, h = Attach.dimensions(data)
        picture, refused = Image.new(data)
      end
      local size = if w ~= nil and h ~= nil then tostring(w) .. "x" .. tostring(h) else "size unknown" end
      local note = ""
      -- Without brackets, so [`shown`] reads the line back.
      if picture == nil then note = ", not included: " .. refused:gsub("[()%[%]]", "") end
      out[#out + 1] = "[comments on image " .. path .. " (" .. size .. note .. ")]"
      for _, pt in ipairs(by[path]!) do
        local at = "x=" .. tostring(pt.x) .. ", y=" .. tostring(pt.y)
        if w ~= nil and h ~= nil then
          at = at .. " (" .. share(pt.x, w) .. " across, " .. share(pt.y, h) .. " down)"
        end
        local said = tostring(pt.n) .. ". at " .. at .. ": " .. pt.text
        out[#out + 1] = said
      end
      if picture ~= nil and attached[path] == nil and #images < Image.MAX_COUNT then
        images[#images + 1] = picture
      end
    end
  end
  if rest:match("^%s*$") == nil then out[#out + 1] = rest end
  return table.concat(out, "\n"), images
end

local function be16(data: string, at: integer): integer
  local a, b = data:byte(at, at + 1)
  return (a or 0) * 256 + (b or 0)
end

local function le(data: string, at: integer, n: integer): integer
  local v = 0
  for k = n - 1, 0, -1 do
    v = v * 256 + (data:byte(at + k) or 0)
  end
  return v
end

function Attach.dimensions(data: string): integer?, integer?
  if data:sub(1, 8) == "\137PNG\r\n\26\n" and #data >= 24 then
    return be16(data, 17) * 65536 + be16(data, 19), be16(data, 21) * 65536 + be16(data, 23)
  end
  if data:sub(1, 3) == "GIF" and #data >= 10 then return le(data, 7, 2), le(data, 9, 2) end
  if data:sub(1, 4) == "RIFF" and data:sub(9, 12) == "WEBP" and #data >= 30 then
    local chunk = data:sub(13, 16)
    if chunk == "VP8 " then return le(data, 27, 2) & 0x3fff, le(data, 29, 2) & 0x3fff end
    if chunk == "VP8L" then
      local bits = le(data, 22, 4)
      return (bits & 0x3fff) + 1, ((bits >> 14) & 0x3fff) + 1
    end
    if chunk == "VP8X" then return le(data, 25, 3) + 1, le(data, 28, 3) + 1 end
    return nil, nil
  end
  if data:sub(1, 2) == "\255\216" then
    -- JPEG: walk the segments to the frame header (SOF0..SOF15 but DHT, JPG and DAC), which holds the size.
    local at = 3
    while at + 9 <= #data do
      if data:byte(at) ~= 0xff then return nil, nil end
      local marker = data:byte(at + 1) or 0
      if marker >= 0xc0 and marker <= 0xcf and marker ~= 0xc4 and marker ~= 0xc8 and marker ~= 0xcc then
        return be16(data, at + 7), be16(data, at + 5)
      end
      at = at + 2 + be16(data, at + 2)
    end
  end
  return nil, nil
end

function Attach.shown(text: string): {Attach.File}, string, {Attach.Point}
  local files: mut {Attach.File} = {}
  local points: mut {Attach.Point} = {}
  local rest = text
  while true do
    local kind, head, after = rest:match("^%[attached (%a+) ([^\n]-)%]\n?(.*)$")
    if kind == nil or head == nil or after == nil then break end
    local named_path, named_about = head:match("^(.-) %(([^()\n]*)%)$")
    local path = named_path or head
    local about = named_about or ""
    local size, why = about:match("^([^,]*), (.*)$")
    local width, height = 0, 0
    if kind == "image" then
      size = (about:match("([^,]*)$") or about):gsub("^%s+", "")
      local w, h = about:match(", (%d+)x(%d+),")
      width, height = int(w), int(h)
    end
    if about:match("^not included: ") ~= nil then size, why = "", about:sub(15) end
    files[#files + 1] = { name = name_of(path), path = path, kind = kind, size = size or about,
      why = if kind == "image" or kind == "text" then "" else why or "" end, width = width, height = height }
    rest = after
    if kind == "text" and rest:sub(1, #OPEN) == OPEN then
      local close = rest:find("\n" .. CLOSE, 1, true)
      if close == nil then break end
      rest = rest:sub(close + #CLOSE + 1):gsub("^\n", "")
    end
  end
  while true do
    local qafter = rest:match("^%[comments on this chat%]\n?(.*)$")
    if qafter ~= nil then
      rest = qafter
      while true do
        local n, whose, quote, words, later = rest:match('^(%d+)%. on (%a+ %a+), "([^"\n]*)": ([^\n]*)\n?(.*)$')
        if n == nil or later == nil or (whose ~= "my prompt" and whose ~= "your reply") then
          break
        end
        local pt: Attach.Point = { n = int(n), path = "", width = 0, height = 0, x = 0, y = 0,
          text = words or "", kind = "chat", who = if whose == "my prompt" then "prompt" else "reply" end,
          quote = quote or "" }
        points[#points + 1] = pt
        rest = later
      end
      continue
    end
    local fpath, about, fafter = rest:match("^%[comments on file (/[^\n]-) %(([^()\n]*)%)%]\n?(.*)$")
    if fpath ~= nil and about ~= nil and fafter ~= nil then
      rest = fafter
      while true do
        local n, word, first, last, quote, words, later = rest:match(
          '^(%d+)%. (%a+) (%d+)%-?(%d*), on "([^"\n]*)": ([^\n]*)\n?(.*)$')
        if n == nil or later == nil or (word ~= "line" and word ~= "lines" and word ~= "bytes") then
          break
        end
        -- Words no longer in the file, or a file not readable, have bytes, not lines: line 0.
        local from = if word == "bytes" then 0 else int(first) end
        local pt: Attach.Point = { n = int(n), path = fpath, width = 0, height = 0, x = 0,
          y = 0, text = words or "", kind = "text", line = from,
          last_line = if word == "bytes" or last == "" then from else int(last) end, quote = quote or "" }
        points[#points + 1] = pt
        rest = later
      end
      continue
    end
    do
      local path, size, after = rest:match("^%[comments on image (/[^\n]-) %(([^()\n]*)%)%]\n?(.*)$")
      if path == nil or size == nil or after == nil then break end
      local w, h = size:match("^(%d+)x(%d+)")
      rest = after
      while true do
        local n, x, y, words, later = rest:match("^(%d+)%. at x=(%d+), y=(%d+)[^:\n]*: ([^\n]*)\n?(.*)$")
        if n == nil or later == nil then break end
        local pt: Attach.Point = { n = int(n), path = path, width = int(w), height = int(h), x = int(x), y = int(y),
          text = words or "" }
        points[#points + 1] = pt
        rest = later
      end
    end
  end
  return files, rest, points
end

function Attach.points_json(points: {Attach.Point}): Json.Value
  local out: mut {Json.Value} = {}
  for _, pt in ipairs(points) do
    local one: mut {string: Json.Value} = { n = pt.n, text = pt.text }
    if pt.kind ~= "chat" then one["path"], one["name"] = pt.path, name_of(pt.path) end
    if pt.kind == "chat" then
      one["kind"], one["who"], one["quote"] = "chat", pt.who or "reply", pt.quote or ""
    elseif pt.kind == "text" then
      one["kind"], one["line"], one["last_line"], one["quote"] = "text", pt.line or 0, pt.last_line or 0, pt.quote or ""
    else
      one["x"], one["y"] = pt.x, pt.y
    end
    if pt.width > 0 and pt.height > 0 then one["width"], one["height"] = pt.width, pt.height end
    local asset = if pt.kind == nil then Attach.asset(pt.path) else nil end
    if asset ~= nil then one["asset"] = asset end
    out[#out + 1] = one
  end
  return Json.array(out)
end

function Attach.asset(path: string): string?
  local mark = "/agent/" .. Attach.FOLDER .. "/"
  local _, ends = path:find(mark, 1, true)
  return if ends ~= nil and ends < #path then Attach.LINK .. "/" .. path:sub(ends + 1) else nil end
end

function Attach.file_json(f: Attach.File): Json.Value
  local one: mut {string: Json.Value} = { name = f.name, path = f.path, kind = f.kind, size = f.size }
  if f.why ~= "" then one["why"] = f.why end
  if f.width > 0 and f.height > 0 then one["width"], one["height"] = f.width, f.height end
  local asset = Attach.asset(f.path)
  if f.kind == "image" and asset ~= nil then one["asset"] = asset end
  return one
end

function Attach.json(files: {Attach.File}): Json.Value
  local out: mut {Json.Value} = {}
  for _, f in ipairs(files) do
    local one = Attach.file_json(f)
    out[#out + 1] = one
  end
  return Json.array(out)
end

-- An image's file ending, by its first bytes; nil for none Attach.dimensions reads.
local function ending_of(data: string): string?
  if data:sub(1, 8) == "\137PNG\r\n\26\n" then return "png" end
  if data:sub(1, 3) == "GIF" then return "gif" end
  if data:sub(1, 4) == "RIFF" and data:sub(9, 12) == "WEBP" then return "webp" end
  if data:sub(1, 2) == "\255\216" then return "jpg" end
  return nil
end

local SEEN_MOST <const> = 512

function Attach.pictures(dir: string, read: Attach.Read, write: function(path: string, data: string): boolean,
                         look?: function(path: string): string?): Attach.Pictures
  -- What each block (by a hash of its base64) and each path came to: a file, or false for a block that holds none. A
  -- path that gave none is asked again, unless `look` says it is unchanged. Past SEEN_MOST answers, all are forgotten.
  local seen: mut {string: Attach.File | boolean} = {}
  local kept = 0
  local function remember(key: string, got: Attach.File | boolean)
    if kept >= SEEN_MOST then seen, kept = {}, 0 end
    seen[key], kept = got, kept + 1
  end
  local function keep(data: string, name: string): Attach.File | boolean
    local ending = ending_of(data)
    local w, h = Attach.dimensions(data)
    if ending == nil or w == nil or h == nil or w <= 0 or h <= 0 then return false end
    -- In a folder named by its bytes, under its own name, so a chip (and a comment on it) shows that name.
    local named = if name ~= "" and name:match("^[^/]+$") ~= nil then name else "picture." .. ending end
    local to = dir .. "/seen/" .. Hash.hex_sha256(data):sub(1, 24) .. "/" .. named
    if not write(to, data) then return false end
    return { name = named, path = to, kind = "image", size = size_of(#data), why = "", width = w, height = h }
  end
  local function answer(got: Attach.File | boolean): Attach.File?
    if got is Attach.File then return got end
    return nil
  end
  return {
    block = function(media_type: string, data: string): Attach.File?
      local key = Hash.hex_sha256(data)
      local known = seen[key]
      if known ~= nil then return answer(known) end
      local bytes = if media_type:match("^image/") ~= nil then Codec.unbase64(data) else nil end
      local got: Attach.File | boolean = false
      if bytes ~= nil then got = keep(bytes, "") end
      remember(key, got)
      return answer(got)
    end,
    path = function(path: string): Attach.File?
      -- With `look`, an answer holds while the file is as it was (none, without a file); without, only files are kept.
      local stamp = if look ~= nil then look(path) else nil end
      if look ~= nil and stamp == nil then return nil end
      local key = if stamp ~= nil then path .. "\n" .. stamp else path end
      local known = seen[key]
      if known ~= nil then return answer(known) end
      local got: Attach.File | boolean = false
      -- A text file stays where it is: the reader opens it there (`cosmic agent herdr doc`), as it is now.
      if Attach.TEXT_ENDINGS[(path:match("%.(%w+)$") or ""):lower()] ~= nil then
        local text, _ = read(path, Attach.DOC_MOST + 1)
        if text ~= nil and #text <= Attach.DOC_MOST and Attach.is_text(text) then
          got = { name = name_of(path), path = path, kind = "text", size = size_of(#text), why = "", width = 0, height = 0 }
        end
        if got ~= false or stamp ~= nil then remember(key, got) end
        return answer(got)
      end
      local data, _ = read(path, Attach.STAGE_MOST + 1)
      if data ~= nil and #data <= Attach.STAGE_MOST then
        if Attach.asset(path) ~= nil then
          -- A copy already: drawn where it is.
          local w, h = Attach.dimensions(data)
          if ending_of(data) ~= nil and w ~= nil and h ~= nil and w > 0 and h > 0 then
            got = { name = name_of(path), path = path, kind = "image", size = size_of(#data), why = "", width = w, height = h }
          end
        else
          got = keep(data, name_of(path))
        end
      end
      if got ~= false or stamp ~= nil then remember(key, got) end
      return answer(got)
    end,
  }
end

-- The endings of the files a reply or run names that show as chips: images, and the text files the reader opens.
local FILE_ENDINGS <const>: {string: boolean} = (function(): {string: boolean}
  local all: mut {string: boolean} = { png = true, jpg = true, jpeg = true, gif = true, webp = true }
  for ending in pairs(Attach.TEXT_ENDINGS) do
    all[ending] = true
  end
  return all
end)()

function Attach.named_files(text: string, most: integer): {string}
  return Attach.named_paths(text, most, FILE_ENDINGS)
end

function Attach.named_paths(text: string, most: integer, endings: {string: boolean}): {string}
  local out: mut {string} = {}
  local had: mut {string: boolean} = {}
  -- A path starts a word (after a space, a quote, a bracket, a backtick or the text's start), and ends at one.
  for path in ("\n" .. text):gmatch("[%s`'\"(%[<=]+(/[^%s`'\"()<>%[%]{}|,;]+)") do
    local p = path:gsub("[.:]+$", "")
    local ending = (p:match("%.(%w+)$") or ""):lower()
    if endings[ending] == true and had[p] == nil and p:sub(1, 2) ~= "//" and p:find("/../", 1, true) == nil then
      had[p] = true
      out[#out + 1] = p
      if #out >= most then break end
    end
  end
  return out
end

return Attach
