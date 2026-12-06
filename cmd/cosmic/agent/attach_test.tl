--- cmd.cosmic.agent.attach: the files a prompt carries become one line each, a text file's words and images, and the
--- view gets them back as files without their bytes.

local Attach = require("cmd.cosmic.agent.attach")
local Fs = require("cosmic.fs")

local PNG <const> = "\137PNG\r\n\26\n\0\0\0\13IHDR\0\0\0\32\0\0\0\16" .. string.rep("x", 84)

local function reader(files: {string: string}): Attach.Read
  return function(path: string, most: integer): string?, string
    local data = files[path]
    if data == nil then return nil, path .. ": No such file or directory" end
    return data:sub(1, most), ""
  end
end

local function test_split_takes_the_attach_lines_first()
  local paths, rest = Attach.split("[attach /a/one.png]\n[attach /b/two words.txt]\nwhat\n[attach /c]")
  assert(#paths == 2 and paths[1] == "/a/one.png" and paths[2] == "/b/two words.txt")
  assert(rest == "what\n[attach /c]")
  local none, same = Attach.split("[attach relative]\nhi")
  assert(#none == 0 and same == "[attach relative]\nhi")
end

local function test_a_line_without_files_is_as_it_was()
  local text, images = Attach.expand("hello", reader({}))
  assert(text == "hello" and #images == 0)
end

local function test_images_text_and_other_files_expand()
  local read = reader({ ["/a/shot.png"] = PNG, ["/a/notes.md"] = "# hi\n", ["/a/blob"] = "a\0b" })
  local text, images = Attach.expand("[attach /a/shot.png]\n[attach /a/notes.md]\n[attach /a/blob]\n[attach /a/gone]\nlook",
    read)
  assert(#images == 1 and images[1].media_type == "image/png")
  assert(text:find("[attached image /a/shot.png (PNG, 32x16, 108 B)]", 1, true) == 1, text)
  assert(text:find("[attached text /a/notes.md (5 B)]\n<attached path=\"/a/notes.md\">\n# hi\n</attached>", 1, true) ~= nil)
  assert(text:find("[attached file /a/blob (3 B, not text: read it at its path)]", 1, true) ~= nil)
  assert(text:find("[attached file /a/gone (not included: /a/gone: No such file or directory)]", 1, true) ~= nil)
  assert(text:sub(-5) == "\nlook")
end

local function test_shown_gives_back_the_files_and_the_words()
  local read = reader({ ["/a/shot.png"] = PNG, ["/a/notes.md"] = "# hi", ["/a/blob"] = "a\0b" })
  local text = Attach.expand("[attach /a/shot.png]\n[attach /a/notes.md]\n[attach /a/blob]\n[attach /a/gone]\nlook\nhere",
    read)
  local files, rest = Attach.shown(text)
  assert(rest == "look\nhere", rest)
  assert(#files == 4)
  assert(files[1].name == "shot.png" and files[1].kind == "image" and files[1].size == "108 B" and files[1].why == "")
  assert(files[1].width == 32 and files[1].height == 16)
  assert(files[2].name == "notes.md" and files[2].kind == "text" and files[2].size == "4 B")
  assert(files[3].kind == "file" and files[3].size == "3 B" and files[3].why == "not text: read it at its path")
  assert(files[4].kind == "file" and files[4].size == "" and files[4].why:find("No such file", 1, true) ~= nil)
end

local function test_files_alone_make_a_prompt()
  local text, images = Attach.expand("[attach /a/shot.png]\n", reader({ ["/a/shot.png"] = PNG }))
  assert(#images == 1 and text == "[attached image /a/shot.png (PNG, 32x16, 108 B)]")
  local files, rest = Attach.shown(text)
  assert(#files == 1 and rest == "")
end

local function test_a_long_text_file_is_named_not_included()
  local text = Attach.expand("[attach /a/big.txt]\nx", reader({ ["/a/big.txt"] = string.rep("a", Attach.TEXT_MOST + 5) }))
  assert(text:find("too long to include", 1, true) ~= nil and text:find("<attached", 1, true) == nil)
end

local function test_stage_copies_files_where_a_held_chat_reads_them(tmp: string)
  local dir = tmp .. "/staged"
  local from = tmp .. "/shot.png"
  assert(Fs.write(from, PNG))
  local old = dir .. "/1000-1"
  assert(Fs.mkdirs(old))
  local now = Attach.STAGE_KEEP * 1000 + 5000
  local copies = Attach.stage(dir, { from, "/nowhere/gone.txt" }, now)
  assert(#copies == 2 and copies[1] == dir .. "/" .. tostring(now) .. "-1/shot.png" and copies[2] == "/nowhere/gone.txt")
  assert(Fs.read(copies[1]) == PNG)
  assert(not assert(Fs.status(old)).exists)
end

local function test_dimensions_read_image_headers()
  local w, h = Attach.dimensions(PNG)
  assert(w == 32 and h == 16)
  w, h = Attach.dimensions("GIF89a\64\1\128\0")
  assert(w == 320 and h == 128)
  -- A JPEG: SOI, an APP0 of 4 bytes, then SOF0 with height 0x01e0 (480) and width 0x0280 (640).
  w, h = Attach.dimensions("\255\216\255\224\0\4ab\255\192\0\17\8\1\224\2\128\3")
  assert(w == 640 and h == 480, tostring(w) .. "x" .. tostring(h))
  assert(Attach.dimensions("plain text") == nil)
end
