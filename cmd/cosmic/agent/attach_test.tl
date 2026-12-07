--- cmd.cosmic.agent.attach: the files a prompt carries become one line each, a text file's words and images, and the
--- view gets them back as files without their bytes.

local Attach = require("cmd.cosmic.agent.attach")
local Fs = require("cosmic.fs")
local Json = require("cosmic.json")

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

-- herdr pastes a dropped file as its path, and its phone types a photo's: a line of only such paths attaches them.
local function test_a_pasted_path_attaches_its_file()
  local there: {string: boolean} = { ["/p/shot.png"] = true, ["/p/my notes.txt"] = true, ["/q/a b.png"] = true }
  local function is_file(path: string): boolean return there[path] == true end
  assert(Attach.pasted("/p/shot.png\nwhat is this?", is_file) == "[attach /p/shot.png]\nwhat is this?")
  -- Quoted, escaped, a file:// URL, several on one line, and after the words.
  local got = Attach.pasted("look at these\n'/p/my notes.txt' /q/a\\ b.png\nfile:///p/shot.png", is_file)
  assert(got == "[attach /p/my notes.txt]\n[attach /q/a b.png]\n[attach /p/shot.png]\nlook at these", got)
  -- Lines already attached stay first; a line with one word not a file, or a missing file, stays words.
  assert(Attach.pasted("[attach /x.png]\n\"/p/shot.png\"", is_file) == "[attach /x.png]\n[attach /p/shot.png]")
  assert(Attach.pasted("/p/shot.png is broken", is_file) == "/p/shot.png is broken")
  assert(Attach.pasted("/p/gone.png", is_file) == "/p/gone.png")
  assert(Attach.pasted("/stop", is_file) == "/stop")
  -- The prompt the model gets carries the file.
  local text, images = Attach.expand(Attach.pasted("/p/shot.png\nwhat?", is_file), reader({ ["/p/shot.png"] = PNG }))
  assert(#images == 1 and text:find("[attached image /p/shot.png", 1, true) ~= nil and text:find("what?", 1, true) ~= nil)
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

local function test_named_files_finds_absolute_image_and_text_paths()
  local text = "Saved it to /tmp/out/shot.png. See `/a/b c.png`, (/x/y.JPG) and /tmp/notes.md; /tmp/out/shot.png again;" ..
    " not rel/a.png or http://h/z.gif or /a/../etc.png or /a/b.exe"
  local paths = Attach.named_files(text, 8)
  assert(#paths == 3 and paths[1] == "/tmp/out/shot.png" and paths[2] == "/x/y.JPG" and paths[3] == "/tmp/notes.md",
    table.concat(paths, " "))
  assert(#Attach.named_files("/a.png /b.png /c.png", 2) == 2)
end

local function test_pictures_copy_each_image_once_where_herdr_draws_it()
  local wrote: mut {string: string} = {}
  local writes = 0
  local read = reader({ ["/tmp/shot.png"] = PNG, ["/tmp/notes.png"] = "not an image" })
  local pictures = Attach.pictures("/d/agent/herdr-files", read, function(path: string, data: string): boolean
    wrote[path] = data
    writes = writes + 1
    return true
  end)
  local f = assert(pictures.path("/tmp/shot.png"))
  assert(f.name == "shot.png" and f.kind == "image" and f.width == 32 and f.height == 16)
  assert(f.path:match("^/d/agent/herdr%-files/seen/%x+/shot%.png$") ~= nil and wrote[f.path] == PNG, f.path)
  assert(Attach.asset(f.path) ~= nil)
  assert(pictures.path("/tmp/shot.png") == f and writes == 1)
  assert(pictures.path("/tmp/notes.png") == nil and pictures.path("/tmp/gone.png") == nil)
  local b = assert(pictures.block("image/png", "iVBORw0KGgoAAAANSUhEUgAAACAAAAAQ"))
  assert(b.width == 32 and b.height == 16 and b.name == "picture.png")
  assert(pictures.block("image/png", "AAAA") == nil)
  -- A copy already under the folder is drawn where it is.
  local staged = "/d/agent/herdr-files/1-1/a.png"
  local kept = Attach.pictures("/d/agent/herdr-files", reader({ [staged] = PNG }), function(_p: string, _d: string): boolean
    error("no copy")
  end)
  assert(assert(kept.path(staged)).path == staged)
  -- With `look`, a file that gave none is not read again while it stays as it was; a missing one is not read at all.
  local reads = 0
  local stamps: mut {string: string} = { ["/tmp/big.txt"] = "1", ["/tmp/notes.png"] = "1" }
  local looked = Attach.pictures("/d/agent/herdr-files", function(path: string, most: integer): string?, string
    reads = reads + 1
    return read(path, most)
  end, function(_p: string, _d: string): boolean return true end, function(path: string): string?
    return stamps[path]
  end)
  assert(looked.path("/tmp/notes.png") == nil and looked.path("/tmp/notes.png") == nil and reads == 1)
  assert(looked.path("/tmp/gone.png") == nil and reads == 1)
  stamps["/tmp/notes.png"] = "2"
  assert(looked.path("/tmp/notes.png") == nil and reads == 2)
end

local function test_comments_tell_the_model_where_and_bring_the_image()
  local read = reader({ ["/d/shot.png"] = PNG, ["/d/other.png"] = PNG })
  local line = "[attach /d/other.png]\n[point /d/shot.png 8 4] make this blue\n[point /d/other.png 16 8] and this\n" ..
    "[point /d/shot.png 31 15] remove it\nplease"
  local text, images = Attach.expand(line, read)
  assert(#images == 2, "the attached image once, then the commented one: " .. tostring(#images))
  local want = "[attached image /d/other.png (PNG, 32x16, 108 B)]\n" ..
    "[comments on image /d/shot.png (32x16)]\n1. at x=8, y=4 (25% across, 25% down): make this blue\n" ..
    "3. at x=31, y=15 (97% across, 94% down): remove it\n" ..
    "[comments on image /d/other.png (32x16)]\n2. at x=16, y=8 (50% across, 50% down): and this\nplease"
  assert(text == want, text)
  local files, words, points = Attach.shown(text)
  assert(#files == 1 and words == "please" and #points == 3)
  assert(points[1].n == 1 and points[1].path == "/d/shot.png" and points[1].x == 8 and points[1].width == 32)
  assert(points[3].text == "and this" and points[3].path == "/d/other.png")
  -- Comments alone, on an image the chat cannot read.
  local alone, none = Attach.expand("[point /d/gone.png 1 2] here", read)
  assert(#none == 0 and alone:find("[comments on image /d/gone.png (size unknown, not included: ", 1, true) == 1, alone)
  local _, _, back = Attach.shown(alone)
  assert(#back == 1 and back[1].x == 1 and back[1].y == 2 and back[1].text == "here")
end

local function test_comments_on_the_chat_quote_its_words()
  local read = reader({})
  local text, images = Attach.expand('[quote reply "Use \\"peas\\"\\nnot beans"] why peas?\n[quote prompt "my words"] meant it\n' ..
      "[quote other \"x\"] kept\nok", read)
  assert(#images == 0)
  local want = "[comments on this chat]\n1. on your reply, \"Use 'peas' not beans\": why peas?\n" ..
    "2. on my prompt, \"my words\": meant it\n[quote other \"x\"] kept\nok"
  assert(text == want, text)
  local _, words, points = Attach.shown(text)
  assert(words == "[quote other \"x\"] kept\nok" and #points == 2, words)
  assert(points[1].kind == "chat" and points[1].who == "reply" and points[1].quote == "Use 'peas' not beans")
  assert(points[2].who == "prompt" and points[2].text == "meant it")
end

local function test_comments_on_a_text_file_name_its_lines_and_words()
  local doc = "# Plan\n\nWe ship it \"soon\".\nThen more.\n"
  local read = reader({ ["/d/plan.md"] = doc, ["/d/shot.png"] = PNG })
  local s = doc:find("ship", 1, true)! - 1
  local e = doc:find("more", 1, true)! + 3
  local quote = Json.encode(doc:sub(s + 1, e))
  local text, images = Attach.expand("[point /d/shot.png 1 2] here\n[note /d/plan.md " .. tostring(s) .. " " .. tostring(e) ..
      " " .. tostring(quote) .. "] why so long?\nplease", read)
  assert(#images == 1)
  local want = "[comments on image /d/shot.png (32x16)]\n1. at x=1, y=2 (3% across, 13% down): here\n" ..
    "[comments on file /d/plan.md (4 lines)]\n2. lines 3-4, on \"ship it 'soon'. Then more\": why so long?\nplease"
  assert(text == want, text)
  local _, words, points = Attach.shown(text)
  assert(words == "please" and #points == 2)
  assert(points[2].kind == "text" and points[2].line == 3 and points[2].last_line == 4 and points[2].quote ==
      "ship it 'soon'. Then more" and points[2].text == "why so long?")
  local gone, _ = Attach.expand('[note /d/gone.md 1 5 "We s"] hm\n[quote reply "x"] and', read)
  assert(gone == "[comments on file /d/gone.md (not readable: /d/gone.md: No such file or directory)]\n" ..
      "1. bytes 1-5, on \"We s\": hm\n[comments on this chat]\n2. on your reply, \"x\": and", gone)
  local _, rest, kept = Attach.shown(gone)
  assert(rest == "" and #kept == 2 and kept[1].line == 0 and kept[1].quote == "We s", rest)
  -- The words chosen are found where the file moved them, and named by bytes where it no longer holds them.
  local moved, _ = Attach.expand('[note /d/plan.md 0 4 "Then more"] a\n[note /d/plan.md 0 4 "gone words"] b', read)
  assert(moved == "[comments on file /d/plan.md (4 lines)]\n1. line 4, on \"Then more\": a\n" ..
      "2. bytes 0-4, on \"gone words\": b", moved)
  -- Words the file holds twice are found at the place nearest their old one.
  local twice = reader({ ["/d/two.md"] = "go\nstop\ngo\nstop\n" })
  local near, _ = Attach.expand('[note /d/two.md 12 16 "go"] a', twice)
  assert(near == "[comments on file /d/two.md (4 lines)]\n1. line 3, on \"go\": a", near)
  assert(Attach.carries('[note /d/plan.md 0 4 "x"] a') and Attach.carries('[quote prompt "x"] a') and
      Attach.carries("[point /d/shot.png 1 2] a") and not Attach.carries("[note] a"))
  assert(#Attach.named_files("see /d/plan.md and /d/x.tl and /d/a.png", 8) == 3)
end
