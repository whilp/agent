--- Files a prompt carries: the herdr mod's + glyph, a drop on its window, or a path typed as `[attach /path]` on the
--- prompt's first lines. The mod sends paths, never bytes ([`Attach.split`]); cosmic reads each file here, where the
--- chat runs, and makes the prompt the model gets ([`Attach.expand`]): an image goes as an image block, a text file's
--- words go in the prompt, and any other file is named with its path, which the model can read itself. The prompt
--- keeps one line for each file (`[attached image /a/shot.png (PNG, 120 KB)]`), so the model knows its path, and the
--- view draws those lines as chips ([`Attach.shown`]), never the bytes. Chat and bridge mode take the same path.
---
---     local paths, rest = Attach.split("[attach /tmp/a.png]\nwhat is this?")
---     assert(paths[1] == "/tmp/a.png" and rest == "what is this?")

local Fs = require("cosmic.fs")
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

  --- Reads up to `most` bytes of the file at `path`: its bytes, or nil and why.
  type Read = function(path: string, most: integer): string?, string

  --- The most bytes of a text file a prompt takes in its words; a larger one is named, with its path.
  TEXT_MOST: integer
  --- The most files one prompt carries.
  MOST: integer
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
  --- than STAGE_KEEP go.
  stage: function(dir: string, paths: {string}, now: integer): {string}

  --- The paths of the `[attach /path]` lines that start `line`, and the rest of it.
  split: function(line: string): {string}, string
  --- `line` as the model gets it: the rest of it after its `[attach]` lines, behind one line for each file (and the
  --- words of each text file), and the images. With no `[attach]` lines, `line` as it is and no images.
  expand: function(line: string, read: Attach.Read): string, {Image.Picture}
  --- The files `text` (a prompt [`expand`] made) starts with, and the rest of it: the person's own words.
  shown: function(text: string): {Attach.File}, string
  --- An image's pixels across and down, read from its header (PNG, GIF, WebP, JPEG); nil where it says none.
  dimensions: function(data: string): integer?, integer?
  --- The files of [`shown`] as the view's JSON.
  json: function(files: {Attach.File}): Json.Value
end

Attach.TEXT_MOST = 256 * 1024
Attach.MOST = 20
Attach.STAGE_MOST = 64 * 1024 * 1024
Attach.STAGE_KEEP = 7 * 24 * 3600
Attach.FOLDER = "herdr-files"
Attach.LINK = "cosmic-files"

--- `n` bytes in words: "812 B", "3 KB", "1.2 MB".
local function size_of(n: integer): string
  if n < 1024 then return tostring(n) .. " B" end
  if n < 1024 * 1024 then return tostring((n + 512) // 1024) .. " KB" end
  return string.format("%.1f MB", n / (1024 * 1024))
end

function Attach.read(path: string, most: integer): string?, string
  local data, why = Fs.read(path, most)
  if data == nil then return nil, tostring(why) end
  return data, ""
end

local function name_of(path: string): string
  return path:match("([^/]+)/*$") or path
end

function Attach.stage(dir: string, paths: {string}, now: integer): {string}
  for _, name in ipairs((Fs.list(dir)) or {}) do
    local made = math.tointeger(tonumber(name:match("^(%d+)%-") or ""))
    if made ~= nil and made < now - Attach.STAGE_KEEP * 1000 then
      local _, _ = Fs.remove_tree(dir .. "/" .. name)
    end
  end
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

-- The marks around a text file's words in the prompt.
local OPEN <const> = "<attached path=\""
local CLOSE <const> = "</attached>"

function Attach.expand(line: string, read: Attach.Read): string, {Image.Picture}
  local paths, rest = Attach.split(line)
  if #paths == 0 then return line, {} end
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
      elseif data:find("\0", 1, true) ~= nil or utf8.len(data) == nil then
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

function Attach.shown(text: string): {Attach.File}, string
  local files: mut {Attach.File} = {}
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
      width, height = math.tointeger(tonumber(w or "")) or 0, math.tointeger(tonumber(h or "")) or 0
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
  return files, rest
end

--- Where herdr's image() finds the copy at `path`: its path under herdr-app's home, through the [`LINK`] to the
--- [`FOLDER`]; nil for a file that is no copy [`stage`] made. The mod draws an image only where this is given.
function Attach.asset(path: string): string?
  local mark = "/agent/" .. Attach.FOLDER .. "/"
  local _, ends = path:find(mark, 1, true)
  return if ends ~= nil and ends < #path then Attach.LINK .. "/" .. path:sub(ends + 1) else nil end
end

function Attach.json(files: {Attach.File}): Json.Value
  local out: mut {Json.Value} = {}
  for _, f in ipairs(files) do
    local one: mut {string: Json.Value} = { name = f.name, path = f.path, kind = f.kind, size = f.size }
    if f.why ~= "" then one["why"] = f.why end
    if f.width > 0 and f.height > 0 then one["width"], one["height"] = f.width, f.height end
    local asset = Attach.asset(f.path)
    if f.kind == "image" and asset ~= nil then one["asset"] = asset end
    out[#out + 1] = one
  end
  return Json.array(out)
end

--- What `cosmic agent herdr attach` prints for the `copies` [`stage`] made, `read` reading each: {paths, files},
--- `paths` the copies (the prompt's `[attach]` lines) and `files` each as the line's chip takes it, {path, kind =
--- "image", width, height, asset} where it is an image, else {path}.
function Attach.staged(copies: {string}, read: Attach.Read): {string: Json.Value}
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
  return { paths = Json.array(copies), files = Json.array(files) }
end

return Attach
