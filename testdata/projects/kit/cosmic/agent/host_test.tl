--- What a snippet reads of the library from the binary's docs, with no call to the agent.
local Host = require("cosmic.agent.host")
local Test = require("cosmic.test")

-- Host.docs reads the docs of the store, which a test holds none of.
Test.policy{ store_text = true }

local Fs = require("cosmic.fs")

--- The modules are a line each, the first clause of what each is for, but the agent's own and tooling's.
local function test_the_modules_a_snippet_may_require_are_listed_short()
  local modules = Host.modules({
    { module = "cosmic.fs", text = "Files and\n directories.", closed = "" },
    { module = "cosmic.web.route", text = "Routes.", closed = "" },
    { module = "cosmic.test", text = "Tests.", closed = "" },
    { module = "cosmic.long", text = string.rep("word ", 40), closed = "" },
    { module = "cosmic.bare", text = "", closed = "" },
    { module = "cosmic.comma", text = string.rep("a", 80) .. " b, ccccccccccc", closed = "" },
    { module = "cosmic.wide", text = string.rep("\u{e9}", 60), closed = "" },
    { module = "cosmic.csv", text = "CSV and TSV text as records and rows: an RFC 4180 reader. More.", closed = "" },
    { module = "cosmic.key", text = "Keys: keys that sign and keys that check -- and more.", closed = "" },
  })
  local lines: mut {string} = {}
  for line in modules:gmatch("[^\n]+") do
    lines[#lines + 1] = line
  end
  assert(#lines == 7 and lines[1] == "cosmic.fs: Files and directories" and lines[3] == "cosmic.bare", modules)
  assert(lines[4] == "cosmic.comma: " .. string.rep("a", 58) .. "...", modules)
  -- With no space to cut at, the cut ends at a character's end.
  assert(lines[5] == "cosmic.wide: " .. string.rep("\u{e9}", 29) .. "...", modules)
  assert(#lines[2] <= 60 + #"cosmic.long: " and lines[2]:sub(-7) == "word...", modules)
  -- The first clause past its first few words: a short head keeps what follows it.
  assert(lines[6] == "cosmic.csv: CSV and TSV text as records and rows", modules)
  assert(lines[7] == "cosmic.key: Keys: keys that sign and keys that check", modules)
end

--- Where the docs cannot be read, or nothing is asked, docs say so, as a string to print, and raise nothing.
local function test_docs_say_why_there_are_none()
  assert(Host.docs("zzqqxx"):find("host: docs: ", 1, true) == 1)
  assert(Host.docs("  ") == "host: docs: name a module, a function or words to search for")
local function test_check_reads_a_data_file_by_its_type(tmp: string)
local function test_the_helpers_do_as_their_commands_do(tmp: string)
  Host.write(tmp .. "/d/a.tl", { "local x = 1", "-- TODO one" })
  Host.write(tmp .. "/d/sub/b.tl", "-- TODO two\nlast")
  local hits = Host.grep("TODO", files, true)
  assert(#hits == 2 and hits[2].path == files[2] and hits[2].line == 1 and hits[2].text == "-- TODO two")
  assert(#Host.grep("TODO|^local", files) == 3 and #Host.grep("^local %a+", files) == 0)
local function test_git_calls_commit_one_file_and_guard_dot_git(tmp: string)
  local sys = require("cosmic.sys")
  local Git = require("cosmic.git")
