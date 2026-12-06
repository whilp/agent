--- cosmic.git's fetch side: packs kept with an index of their own, the
--- smart-HTTP exchange against a remote whose replies are canned
--- (`script`), and a fast-forward of the worktree. The tests run no git
--- and reach no network.

local Clock = require("cosmic.clock")
local Codec = require("cosmic.codec")
local Compress = require("cosmic.compress")
local Fs = require("cosmic.fs")
local Git = require("cosmic.git")
local Hash = require("cosmic.hash")
local Test = require("cosmic.test")

Test.policy{ grants = { { path = "testdata/git", letters = "r" } }, loopback = { "127.0.0.1" } }

--- HEAD, HEAD~1 and HEAD~2 of testdata/git/scratch.
local THIRD <const> = "3ab7507e4992b4aa44687aecc2574bb09d6cf168"
local SECOND <const> = "b3209d672ef8550a275cec65a026cb24b8df9ca0"
local FIRST <const> = "f0f5f8b007a63964697ba58b7f7b0119a6b800f6"
local URL <const> = "http://cosmic.test/owner/repo.git"
local ZERO <const> = string.rep("0", 40)
local WHO <const>: Git.Person = { name = "Test", email = "test@example.com", time = 1767225900, tz = "+0000" }

--- A copy of the scratch repository at `tmp`/`name`.
local function scratch(tmp: string, name?: string): string
  local root = tmp .. "/" .. (name or "repo")
  assert(Fs.copy_tree("testdata/git/scratch", root))
  assert(Fs.rename(root .. "/dotgit", root .. "/.git"))
  return root
end

--- An empty repository at `root`, as `git init` makes one.
local function empty(root: string)
  assert(Fs.mkdirs(root .. "/.git/objects"))
  assert(Fs.mkdirs(root .. "/.git/refs/heads"))
  assert(Fs.write(root .. "/.git/HEAD", "ref: refs/heads/main\n"))
  assert(Fs.write(root .. "/.git/config", "[core]\n\trepositoryformatversion = 0\n\tbare = false\n" ..
      "[user]\n\tname = Test\n\temail = test@example.com\n"))
end

local function pkt(line: string): string
  return ("%04x"):format(#line + 4) .. line
end

local function reply(status: string, kind: string, body: string): string
  return "HTTP/1.1 " .. status .. "\r\nContent-Type: " .. kind .. "\r\nContent-Length: " ..
    tostring(#body) .. "\r\nConnection: close\r\n\r\n" .. body
end

--- An upload-pack advertisement of `refs` (name, oid pairs), HEAD first
--- naming `refs/heads/main`, as GitHub sends one.
local function advertised(refs: {{string}}): string
  local lines: mut {string} = { pkt("# service=git-upload-pack\n"), "0000" }
  for i, r in ipairs(refs) do
    local caps = if i == 1 then "\0multi_ack ofs-delta shallow symref=HEAD:refs/heads/main agent=git/github-g0" else "" end
    lines[#lines + 1] = pkt(r[2]! .. " " .. r[1]! .. caps .. "\n")
  end
  lines[#lines + 1] = "0000"
  return reply("200 OK", "application/x-git-upload-pack-advertisement", table.concat(lines))
end

local function packed(pack: string): string
  return reply("200 OK", "application/x-git-upload-pack-result", pkt("NAK\n") .. pack)
end

--- The pack header and entry header of one object, and a pack's trailer.
local function entry_header(code: integer, size: integer): string
  local bytes: mut {integer} = {}
  local b = (code << 4) | (size & 15)
  size = size >> 4
  while size > 0 do
    bytes[#bytes + 1] = b | 0x80
    b = size & 0x7f
    size = size >> 7
  end
  bytes[#bytes + 1] = b
  return string.char(table.unpack(bytes))
end

local function seal(body: {string}, count: integer): string
  local data = "PACK" .. string.pack(">I4I4", 2, count) .. table.concat(body)
  return data .. Hash.digest("unsafe-sha1", data)
end

local function blob_oid(text: string): string
  return Codec.hex(Hash.digest("unsafe-sha1", "blob " .. tostring(#text) .. "\0" .. text))
end

--- A delta that copies all of `base` and adds `more`.
local function delta(base: string, more: string): string
  local function size(n: integer): string
    local out: mut {integer} = {}
    repeat
      local b = n & 0x7f
      n = n >> 7
      out[#out + 1] = if n > 0 then b | 0x80 else b end
    until n == 0
    return string.char(table.unpack(out))
  end
  -- Copy: offset 0 (no offset bytes), size in one byte.
  return size(#base) .. size(#base + #more) .. string.char(0x90, #base) .. string.char(#more) .. more
end

--- A pack of a whole history, kept in an empty store, reads back whole,
--- and its index names each entry's CRC-32 as git's does.
local function test_index_pack_keeps_a_pack_that_reads_back(tmp: string)
  local repo = assert(Git.open(scratch(tmp)))
  local pack, count = repo:pack({ "main" }, {})
  assert(pack ~= nil, tostring(count))
  local other = tmp .. "/other"
  empty(other)
  local copy = assert(Git.open(other))
  local n, why = copy:index_pack(pack)
  assert(n == count, tostring(why))
  for _, c in ipairs(assert(repo:log({ from = THIRD }))) do
    local want, got = assert(repo:read(c.oid)), assert(copy:read(c.oid))
    assert(got.data == want.data, c.oid)
    local files = assert(repo:files(c.oid))
    for path, e in pairs(files) do
      assert(copy:has(e.oid), path)
    end
  end
  local name = other .. "/.git/objects/pack/pack-" .. Codec.hex(pack:sub(-20))
  assert(Fs.read(name .. ".pack") == pack)
  local idx = assert(Fs.read(name .. ".idx"))
  assert(idx:sub(1, 8) == "\255tOc" .. string.pack(">I4", 2))
  assert(idx:sub(-20) == Hash.digest("unsafe-sha1", idx:sub(1, -21)), "index checksum")
  assert(idx:sub(-40, -21) == pack:sub(-20), "index names its pack")
  -- Kept again, nothing changes.
  n, why = copy:index_pack(pack)
  assert(n == count, tostring(why))
  -- A pack whose checksum is not its bytes' is refused.
  local bad = pack:sub(1, -2) .. string.char((pack:byte(-1)! + 1) % 256)
  local none, trouble = copy:index_pack(bad)
  assert(none == nil and tostring(trouble):find("checksum", 1, true) ~= nil, tostring(trouble))
end

--- Deltas on an entry of the pack, by offset and by name, and on an
--- object of the store alone, are resolved; a base found nowhere is
--- refused.
local function test_index_pack_resolves_deltas(tmp: string)
  local root = tmp .. "/r"
  empty(root)
  local repo = assert(Git.open(root))
  local base = "line one\nline two\n"
  local base_oid = blob_oid(base)
  local zip = function(s: string): string return assert(Compress.encode("zlib", s)) end
  local first = entry_header(3, #base) .. zip(base)
  local d1 = delta(base, "three\n")
  -- OFS_DELTA: the base is 12 bytes back from the pack's start, so its
  -- distance is this entry's offset less 12.
  local ofs_at = 12 + #first
  local back = ofs_at - 12
  assert(back < 128)
  local second = entry_header(6, #d1) .. string.char(back) .. zip(d1)
  local d2 = delta(base, "four\n")
  local third = entry_header(7, #d2) .. Codec.unhex(base_oid)! .. zip(d2)
  local n, why = repo:index_pack(seal({ first, second, third }, 3))
  assert(n == 3, tostring(why))
  for _, text in ipairs({ base, base .. "three\n", base .. "four\n" }) do
    local got = assert(repo:read(blob_oid(text)))
    assert(got.kind == "blob" and got.data == text, text)
  end
  -- A thin pack: the base is in the store, not the pack.
  local d3 = delta(base, "five\n")
  n, why = repo:index_pack(seal({ entry_header(7, #d3) .. Codec.unhex(base_oid)! .. zip(d3) }, 1))
  assert(n == 1, tostring(why))
  assert(assert(repo:read(blob_oid(base .. "five\n"))).data == base .. "five\n")
  local nowhere = Codec.unhex(blob_oid("absent"))!
  local none, trouble = repo:index_pack(seal({ entry_header(7, #d3) .. nowhere .. zip(d3) }, 1))
  assert(none == nil and tostring(trouble):find("neither in the pack nor in the store", 1, true) ~= nil,
    tostring(trouble))
end

--- A fetch into an empty store wants the ref's commit, keeps the pack the
--- remote sent and moves the tracking ref; a second fetch, with nothing
--- new, makes one request alone.
local function test_fetch_keeps_the_pack_and_moves_the_tracking_ref(tmp: string)
  local source = assert(Git.open(scratch(tmp)))
  local pack = (assert(source:pack({ THIRD }, {})))
  local root = tmp .. "/r"
  empty(root)
  local repo = assert(Git.open(root))
  local sent: mut {string} = {}
  local got, why = repo:fetch(URL, {}, {
    timeout_ns = Clock.seconds(30), remote = "origin", sent = sent,
    headers = { Authorization = "Basic eC1hY2Nlc3MtdG9rZW46dA==" },
    script = { advertised({ { "HEAD", THIRD }, { "refs/heads/main", THIRD }, { "refs/heads/old", FIRST } }),
      packed(pack) },
  })
  assert(got ~= nil, tostring(why))
  assert(got.refs["HEAD"] == THIRD and got.head == "refs/heads/main" and got.objects > 0, tostring(got.objects))
  assert(sent[1]!:find("^GET /owner/repo.git/info/refs%?service=git%-upload%-pack ") ~= nil, sent[1]!)
  assert(sent[2]!:find("^POST /owner/repo.git/git%-upload%-pack ") ~= nil, sent[2]!)
  assert(sent[2]!:find("Authorization: Basic eC1hY2Nlc3MtdG9rZW46dA==\r\n", 1, true) ~= nil, sent[2]!)
  local body = sent[2]!:match("\r\n\r\n(.*)$")!
  assert(body:find(pkt("want " .. THIRD .. " ofs-delta agent=git/cosmic\n") .. "0000", 1, true) == 1, body)
  assert(body:sub(-#pkt("done\n")) == pkt("done\n"), body)
  assert(repo:rev("refs/remotes/origin/main") == THIRD)
  assert(repo:has(FIRST) and repo:has(SECOND))
  -- Nothing new: one request, the ref left where it is.
  sent = {}
  got, why = repo:fetch(URL, { "refs/heads/main" }, {
    timeout_ns = Clock.seconds(30), remote = "origin", sent = sent,
    script = { advertised({ { "HEAD", THIRD }, { "refs/heads/main", THIRD } }) },
  })
  assert(got ~= nil and got.objects == 0, tostring(why))
  assert(#sent == 1, tostring(#sent))
end

--- What a fetch has sends as haves: the store's HEAD, and what the
--- remote has that the store holds.
local function test_fetch_says_what_the_store_has(tmp: string)
  local source = assert(Git.open(scratch(tmp)))
  local pack = (assert(source:pack({ THIRD }, { SECOND })))
  local root = scratch(tmp, "behind")
  -- The copy's main is at SECOND; THIRD is loose there, so take it out.
  assert(Fs.write(root .. "/.git/refs/heads/main", SECOND .. "\n"))
  assert(Fs.remove(root .. "/.git/objects/" .. THIRD:sub(1, 2) .. "/" .. THIRD:sub(3)))
  local repo = assert(Git.open(root))
  assert(not repo:has(THIRD))
  local sent: mut {string} = {}
  local got, why = repo:fetch(URL, { "refs/heads/main" }, {
    timeout_ns = Clock.seconds(30), remote = "up", sent = sent,
    script = { advertised({ { "HEAD", THIRD }, { "refs/heads/main", THIRD }, { "refs/heads/old", FIRST } }),
      packed(pack) },
  })
  assert(got ~= nil, tostring(why))
  local body = sent[2]!:match("\r\n\r\n(.*)$")!
  assert(body:find(pkt("have " .. SECOND .. "\n"), 1, true) ~= nil, body)
  assert(body:find(pkt("have " .. FIRST .. "\n"), 1, true) ~= nil, body)
  assert(repo:rev("refs/remotes/up/main") == THIRD)
  assert(assert(repo:commit_info(THIRD)).parents[1] == SECOND)
end

--- A ref the remote lacks, an error it sends, credentials in the URL and
--- a server that is not git's are refused.
local function test_fetch_refuses(tmp: string)
  local root = tmp .. "/r"
  empty(root)
  local repo = assert(Git.open(root))
  local function refused(refs: {string}, script: {string}, want: string, url?: string)
    local got, why = repo:fetch(url or URL, refs, { timeout_ns = Clock.seconds(30), script = script })
    assert(got == nil, "the fetch was not refused; want " .. want)
    assert(tostring(why):find(want, 1, true) ~= nil, tostring(why))
  end
  refused({ "refs/heads/nope" }, { advertised({ { "HEAD", THIRD }, { "refs/heads/main", THIRD } }) },
    "refs/heads/nope is not on " .. URL)
  refused({ "main" }, {}, "not a full ref name: main")
  refused({}, { advertised({ { "HEAD", THIRD } }),
    reply("200 OK", "application/x-git-upload-pack-result", pkt("ERR upload-pack: not our ref\n")) },
    "refused the fetch: upload-pack: not our ref")
  refused({}, {}, "has credentials in its URL", "https://me:secret@cosmic.test/r.git")
  refused({}, { reply("200 OK", "text/html", "<html></html>") }, "is not a git smart-HTTP server")
  refused({}, { reply("404 Not Found", "text/plain", "") }, "no such repository")
end

--- Every path of `oid`'s tree is in the worktree at `root` with its bytes.
local function matches(repo: Git.Repo, root: string, oid: string)
  for path, e in pairs(assert(repo:files(oid))) do
    local want = assert(repo:read(e.oid)).data
    if e.mode == "120000" then
      assert(Fs.readlink(root .. "/" .. path) == want, path)
    else
      assert(Fs.read(root .. "/" .. path) == want, path)
    end
  end
  local st = assert(repo:status())
  assert(#st.staged == 0 and #st.unstaged == 0 and #st.untracked == 0,
    "status: " .. tostring(#st.staged) .. " staged, " .. tostring(#st.unstaged) .. " unstaged, " .. tostring(#st.untracked) .. " untracked")
end

--- A fast-forward from no commit, then one commit to the next, makes the
--- worktree and the index each commit's tree and moves the branch.
local function test_fast_forward_moves_the_worktree(tmp: string)
  local source = assert(Git.open(scratch(tmp)))
  local root = tmp .. "/r"
  empty(root)
  local repo = assert(Git.open(root))
  assert(repo:index_pack((assert(source:pack({ THIRD }, {})))))
  local got, why = repo:fast_forward(FIRST, WHO)
  assert(got == FIRST, tostring(why))
  assert(repo:head() == FIRST)
  matches(repo, root, FIRST)
  got, why = repo:fast_forward(THIRD, WHO)
  assert(got == THIRD, tostring(why))
  assert(repo:head() == THIRD and repo:head_ref() == "refs/heads/main")
  matches(repo, root, THIRD)
  -- Removed files go, with the directories they leave empty.
  local first_files = assert(repo:files(FIRST))
  local third_files = assert(repo:files(THIRD))
  for path in pairs(first_files) do
    if third_files[path] == nil then
      assert(not assert(Fs.status(root .. "/" .. path)).exists, path)
    end
  end
  -- Already there: nothing moves.
  assert(repo:fast_forward(THIRD, WHO) == THIRD)
  local log = assert(Fs.read(root .. "/.git/logs/refs/heads/main"))
  assert(log:find(FIRST .. " " .. THIRD .. " Test <test@example.com> 1767225900 +0000\tmerge " .. THIRD ..
      ": Fast-forward\n", 1, true) ~= nil, log)
  assert(log:find(ZERO .. " " .. FIRST, 1, true) ~= nil, log)
end

--- A commit not ahead of HEAD, a change to a tracked file and an
--- untracked file in the way are refused, and nothing moves.
local function test_fast_forward_refuses(tmp: string)
  local root = scratch(tmp)
  local repo = assert(Git.open(root))
  local got, why = repo:fast_forward(FIRST, WHO)
  assert(got == nil and tostring(why):find("not a fast-forward", 1, true) ~= nil, tostring(why))
  assert(Fs.write(root .. "/.git/refs/heads/main", FIRST .. "\n"))
  -- The worktree is THIRD's while main says FIRST: tracked changes.
  got, why = repo:fast_forward(THIRD, WHO)
  assert(got == nil and tostring(why):find("changes to tracked files", 1, true) ~= nil, tostring(why))
  -- From an empty store: an untracked file where a new one goes.
  local other = tmp .. "/other"
  empty(other)
  local copy = assert(Git.open(other))
  assert(copy:index_pack((assert(repo:pack({ THIRD }, {})))))
  assert(Fs.write(other .. "/a.txt", "mine\n"))
  got, why = copy:fast_forward(FIRST, WHO)
  assert(got == nil and tostring(why):find("a.txt is untracked and in the way", 1, true) ~= nil, tostring(why))
  assert(Fs.read(other .. "/a.txt") == "mine\n")
  assert(copy:head() == false)
end
