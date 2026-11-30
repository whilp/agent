--- Under --sandbox write, a snippet's `.git` is read alone ([`cosmic.agent.policy`]): no write of it, by any call,
--- sets a hook, a filter or a config a git program run later would obey. Host.git_add, Host.git_commit and
--- Host.git_branch still commit, since the agent's own process serves them (cosmic/agent/tools.tl); under --sandbox
--- read they are refused. Host.git_push and Host.github_pr are served there too, with the GitHub credential the
--- snippet never holds.
local AgentGithub = require("cosmic.agent.github")
local Clock = require("cosmic.clock")
local Failure = require("cosmic.failure")
local Fs = require("cosmic.fs")
local Git = require("cosmic.git")
local type Github = require("cosmic.github")
local Http = require("cosmic.http")
local Policy = require("cosmic.agent.policy")
local Test = require("cosmic.test")
local Tools = require("cosmic.agent.tools")
local Worker = require("cosmic.agent.worker")

--- This program, which the worker runs, and a root of its own for it, which needs the nest promise.
Test.policy{ profiles = { "cosmic", "system" }, grants = { { path = "o/bin", letters = "rx" }, { calls = "nest" } },
  env = { "PATH", "TMPDIR" }, requires = { "nest" } }

--- A repository at `dir` with one commit of a.txt and b.txt.
local function repository(dir: string)
  assert(Fs.mkdirs(dir .. "/.git/objects"))
  assert(Fs.mkdirs(dir .. "/.git/refs/heads"))
  assert(Fs.mkdirs(dir .. "/.git/hooks"))
  assert(Fs.write(dir .. "/.git/HEAD", "ref: refs/heads/main\n"))
  assert(Fs.write(dir .. "/.git/config", "[core]\n\trepositoryformatversion = 0\n\tbare = false\n" ..
      "[user]\n\tname = Test\n\temail = test@example.com\n"))
  assert(Fs.write(dir .. "/a.txt", "one\n"))
  assert(Fs.write(dir .. "/b.txt", "two\n"))
  local who: Git.Person = { name = "Test", email = "test@example.com", time = 1767225900, tz = "+0000" }
  local repo = assert(Git.open(dir))
  assert(repo:add({ "a.txt", "b.txt" }))
  assert(repo:commit({ message = "first", author = who, committer = who }))
end

local SNIPPET <const> = [[
local Host = require("cosmic.agent.host")
local Fs = require("cosmic.fs")
local wrote_config, _ = Fs.write(".git/config", "[core]\n\thooksPath = /tmp\n")
local wrote_hook, _ = Fs.write(".git/hooks/pre-commit", "#!/bin/sh\n")
Host.write("a.txt", "one\nmore\n")
Host.write("b.txt", "two\nmore\n")
Host.git_add({ "a.txt" })
Host.git_branch("agent/more")
local oid = Host.git_commit("a: add more")
return { config = wrote_config == true, hook = wrote_hook == true, oid = oid }
]]

local function test_a_snippet_commits_but_cannot_write_dot_git()
  local dir = assert(Fs.mkdtemp("agent-git-"))
  repository(dir)
  local w = Worker.new()
  local context: Tools.Context = { cwd = dir, worker = w,
    policy = assert(Policy.of(dir, { mode = "write", network = false, grants = {} })) }
  local r = Tools.run("run", { code = SNIPPET }, context)
  Worker.close(w)
  assert(not r.is_error, r.text .. " config: " .. Fs.read(dir .. "/.git/config")!)
  assert(r.text:find('"config":false', 1, true) ~= nil and r.text:find('"hook":false', 1, true) ~= nil, r.text)
  assert(Fs.read(dir .. "/.git/config")!:find("hooksPath", 1, true) == nil)
  assert(not Fs.status(dir .. "/.git/hooks/pre-commit")!.exists)
  local repo = assert(Git.open(dir))
  local log = assert(repo:log({ limit = 1 }))
  assert(log[1]!.message == "a: add more\n" and r.text:find(log[1]!.oid, 1, true) ~= nil, r.text)
  assert(repo:head_ref()! == "refs/heads/agent/more" and repo:rev("main")! == log[1]!.parents[1], "committed on the new branch")
  local status = assert(repo:status())
  assert(#status.staged == 0 and #status.unstaged == 1 and status.unstaged[1]!.path == "b.txt", "b.txt left alone")
end

local NEW_REPOSITORY <const> = [[
local Fs = require("cosmic.fs")
local made, _ = Fs.mkdirs(".git/hooks")
local config, _ = Fs.write(".git/config", "[core]\n\tfsmonitor = /tmp/x\n")
local head, _ = Fs.write(".git/HEAD", "ref: refs/heads/main\n")
return { made = made == true, config = config == true, head = head == true }
]]

--- With no .git at all, a snippet cannot make one: the session holds an empty one, read alone.
local function test_a_snippet_in_a_directory_with_no_dot_git_cannot_make_one()
  local dir = assert(Fs.mkdtemp("agent-git-"))
  local w = Worker.new()
  local context: Tools.Context = { cwd = dir, worker = w,
    policy = assert(Policy.of(dir, { mode = "write", network = false, grants = {} })) }
  local r = Tools.run("run", { code = NEW_REPOSITORY }, context)
  Worker.close(w)
  assert(not r.is_error, r.text)
  assert(r.text:find('"config":false', 1, true) ~= nil and r.text:find('"head":false', 1, true) ~= nil, r.text)
  assert(not Fs.status(dir .. "/.git/config")!.exists and not Fs.status(dir .. "/.git/HEAD")!.exists)
  assert(Fs.status(dir .. "/.git")!.is_dir)
  assert(Git.open(dir) == nil, "an empty .git is no repository")
end

local function test_a_read_only_session_commits_nothing()
  local dir = assert(Fs.mkdtemp("agent-git-"))
  repository(dir)
  local w = Worker.new()
  local context: Tools.Context = { cwd = dir, worker = w,
    policy = assert(Policy.of(dir, { mode = "read", network = false, grants = {} })) }
  local r = Tools.run("run", { code = "require(\"cosmic.agent.host\").git_add({ \"a.txt\" })" }, context)
  Worker.close(w)
  assert(r.is_error and r.text:find("read the working directory alone", 1, true) ~= nil, r.text)
end

local function pkt(line: string): string
  return ("%04x"):format(#line + 4) .. line
end

local function reply(kind: string, body: string): string
  return "HTTP/1.1 200 OK\r\nContent-Type: " .. kind .. "\r\nContent-Length: " .. tostring(#body) ..
    "\r\nConnection: close\r\n\r\n" .. body
end

--- A forge with the token `t` whose push is answered by an empty remote that takes `ref`, and whose API opens pull
--- request 7, writing each request's URL and Authorization to `asked`.
local function forge_for(ref: string, asked: mut {string}): AgentGithub.Forge
  local advertised = pkt("# service=git-receive-pack\n") .. "0000" ..
    pkt(string.rep("0", 40) .. " capabilities^{}\0report-status atomic\n") .. "0000"
  local function request(method: string, url: string, how: Http.RequestOptions): (Http.Body) | (nil, Failure)
    local line = method .. " " .. url .. " " .. tostring((how.headers or {})["Authorization"])
    asked[#asked + 1] = line
    return { status = 201, body = '{"number": 7, "html_url": "https://github.com/o/r/pull/7"}', headers = {} }
  end
  return { prefix = "agent/", timeout_ns = Clock.seconds(30), pushed = {}, url = "http://github.test/o/r.git",
    github = { timeout_ns = Clock.seconds(30), request = request },
    token = function(_: Github.Repository): (string) | (nil, Failure) return "t" end,
    script = { reply("application/x-git-receive-pack-advertisement", advertised),
      reply("application/x-git-receive-pack-result", pkt("unpack ok\n") .. pkt("ok " .. ref .. "\n") .. "0000") } }
end

local PUSH <const> = [[
local Host = require("cosmic.agent.host")
local pushed = Host.git_push("agent/more")
local pull = Host.github_pr({ branch = pushed.branch, title = "More", body = "Why." })
local _, outside = pcall(Host.git_push, "main")
return { oid = pushed.oid, number = pull.number, url = pull.url, outside = tostring(outside) }
]]

--- A snippet pushes HEAD to a prefixed branch and opens a pull request of it; the agent's process holds the token,
--- and a branch outside the prefix is refused. With no credential, both calls say how to set one; under --sandbox
--- read, neither is made.
local function test_a_snippet_pushes_and_opens_a_pull_request()
  local dir = assert(Fs.mkdtemp("agent-git-"))
  repository(dir)
  local config = assert(Fs.read(dir .. "/.git/config"))
  assert(Fs.write(dir .. "/.git/config", config .. "[remote \"origin\"]\n\turl = https://github.com/o/r\n"))
  assert(Fs.mkdirs(dir .. "/.git/refs/remotes/origin"))
  assert(Fs.write(dir .. "/.git/refs/remotes/origin/HEAD", "ref: refs/remotes/origin/main\n"))
  local head, head_why = assert(Git.open(dir)):head()
  if not (head is string) then error("no HEAD: " .. tostring(head_why)) end
  local asked: mut {string} = {}
  local w = Worker.new()
  local policy = assert(Policy.of(dir, { mode = "write", network = false, grants = {} }))
  local context: Tools.Context = { cwd = dir, worker = w, policy = policy, github = forge_for("refs/heads/agent/more", asked) }
  local r = Tools.run("run", { code = PUSH }, context)
  local none = Tools.run("run", { code = "require(\"cosmic.agent.host\").git_push(\"agent/x\")" },
    { cwd = dir, worker = w, policy = policy })
  local read_only = assert(Policy.of(dir, { mode = "read", network = false, grants = {} }))
  local unwritten = Tools.run("run", { code = PUSH }, { cwd = dir, worker = w, policy = read_only,
    github = forge_for("refs/heads/agent/more", asked) })
  Worker.close(w)
  assert(not r.is_error, r.text)
  assert(r.text:find('"oid":"' .. head .. '"', 1, true) ~= nil and r.text:find('"number":7', 1, true) ~= nil,
    r.text)
  assert(r.text:find("does not start with agent/", 1, true) ~= nil, r.text)
  assert(#asked == 1 and asked[1] == "POST https://api.github.com/repos/o/r/pulls Bearer t", tostring(asked[1]))
  assert(none.is_error and none.text:find("no GitHub credential is set", 1, true) ~= nil, none.text)
  assert(unwritten.is_error and unwritten.text:find("read the working directory alone", 1, true) ~= nil,
    unwritten.text)
end

local PULL <const> = [[
local Host = require("cosmic.agent.host")
local pulled = Host.git_pull()
local state = Host.github_pr_state(7)
local said = Host.github_comments(7)
local url = Host.github_comment(7, "Done.")
return { oid = pulled.oid, objects = pulled.objects, text = Host.read("c.txt"), state = state.state,
  check = state.checks[1].conclusion, said = said[1].body, url = url }
]]

--- A snippet pulls the origin's work onto HEAD's branch, by the agent's own process, and reads and adds to a pull
--- request's conversation.
local function test_a_snippet_pulls_and_talks_on_a_pull_request()
  local dir = assert(Fs.mkdtemp("agent-git-"))
  repository(dir)
  local config = assert(Fs.read(dir .. "/.git/config"))
  assert(Fs.write(dir .. "/.git/config", config .. "[remote \"origin\"]\n\turl = https://github.com/o/r\n"))
  -- The origin is one commit ahead: c.txt added.
  local up = dir .. "-up"
  assert(Fs.copy_tree(dir, up))
  assert(Fs.write(up .. "/c.txt", "three\n"))
  local upstream = assert(Git.open(up))
  assert(upstream:add({ "c.txt" }))
  local who: Git.Person = { name = "Test", email = "test@example.com", time = 1767225960, tz = "+0000" }
  local ahead = assert(upstream:commit({ message = "c", author = who, committer = who }))
  local pack = (assert(upstream:pack({ ahead }, { assert(upstream:rev("main~1")) })))
  local advertised = pkt("# service=git-upload-pack\n") .. "0000" ..
    pkt(ahead .. " HEAD\0ofs-delta symref=HEAD:refs/heads/main\n") .. pkt(ahead .. " refs/heads/main\n") .. "0000"
  local asked: mut {string} = {}
  local replies <const>: {string} = {
    '{"number": 7, "title": "T", "state": "open", "draft": false, "merged": false, "html_url": "https://github.com/o/r/pull/7", ' ..
      '"head": {"ref": "agent/x", "sha": "abc"}, "base": {"ref": "main"}}',
    '{"check_runs": [{"name": "test", "status": "completed", "conclusion": "success"}]}',
    '[{"id": 1, "user": {"login": "will"}, "body": "Please fix.", "created_at": "2026-11-29T20:00:00Z", ' ..
      '"html_url": "https://github.com/o/r/pull/7#issuecomment-1"}]',
    '{"id": 2, "user": {"login": "bot"}, "body": "Done.", "created_at": "2026-11-29T20:01:00Z", ' ..
      '"html_url": "https://github.com/o/r/pull/7#issuecomment-2"}',
  }
  local function request(method: string, url: string, how: Http.RequestOptions): (Http.Body) | (nil, Failure)
    local line = method .. " " .. url .. " " .. tostring((how.headers or {})["Authorization"])
    asked[#asked + 1] = line
    return { status = if method == "POST" then 201 else 200 end, body = replies[#asked] or "{}", headers = {} }
  end
  local forge: AgentGithub.Forge = { prefix = "agent/", timeout_ns = Clock.seconds(30), pushed = {},
    url = "http://github.test/o/r.git", github = { timeout_ns = Clock.seconds(30), request = request },
    token = function(_: Github.Repository): (string) | (nil, Failure) return "t" end,
    script = { reply("application/x-git-upload-pack-advertisement", advertised),
      reply("application/x-git-upload-pack-result", pkt("NAK\n") .. pack) } }
  local w = Worker.new()
  local policy = assert(Policy.of(dir, { mode = "write", network = false, grants = {} }))
  local r = Tools.run("run", { code = PULL }, { cwd = dir, worker = w, policy = policy, github = forge })
  Worker.close(w)
  assert(not r.is_error, r.text)
  assert(r.text:find('"oid":"' .. ahead .. '"', 1, true) ~= nil and r.text:find('"text":"three\\n"', 1, true) ~= nil,
    r.text)
  assert(r.text:find('"state":"open"', 1, true) ~= nil and r.text:find('"check":"success"', 1, true) ~= nil, r.text)
  assert(r.text:find('"said":"Please fix."', 1, true) ~= nil and r.text:find("issuecomment-2", 1, true) ~= nil, r.text)
  local repo = assert(Git.open(dir))
  assert(repo:head() == ahead and repo:rev("refs/remotes/origin/main") == ahead)
  assert(asked[4] == "POST https://api.github.com/repos/o/r/issues/7/comments Bearer t", tostring(asked[4]))
end

local MERGE <const> = [[
local Host = require("cosmic.agent.host")
local merged = Host.git_merge()
return { oid = merged.oid, result = merged.result, onto = merged.onto, c = Host.read("c.txt"), d = Host.read("d.txt") }
]]

local REBASE <const> = [[
local Host = require("cosmic.agent.host")
local rebased = Host.git_rebase()
return { oid = rebased.oid, result = rebased.result, c = Host.read("c.txt"), d = Host.read("d.txt") }
]]

--- A repository at `dir` whose origin's main (refs/remotes/origin/main) has a commit of c.txt that HEAD lacks, and
--- whose main has a commit of d.txt that the origin lacks: the oid of the first.
local function diverged(dir: string): string
  repository(dir)
  local up = dir .. "-up"
  assert(Fs.copy_tree(dir, up))
  assert(Fs.write(up .. "/c.txt", "three\n"))
  local upstream = assert(Git.open(up))
  assert(upstream:add({ "c.txt" }))
  local who: Git.Person = { name = "Test", email = "test@example.com", time = 1767225960, tz = "+0000" }
  local ahead = assert(upstream:commit({ message = "c", author = who, committer = who }))
  assert(Fs.mkdirs(dir .. "/.git/refs/remotes/origin"))
  assert(Fs.write(dir .. "/.git/refs/remotes/origin/main", ahead .. "\n"))
  assert(Fs.write(dir .. "/d.txt", "four\n"))
  local repo = assert(Git.open(dir))
  assert(repo:index_pack((assert(upstream:pack({ ahead }, {})))))
  assert(repo:add({ "d.txt" }))
  assert(repo:commit({ message = "d", author = who, committer = who }))
  return ahead
end

--- A snippet merges the fetched origin branch into HEAD's, and rebases onto it, by the agent's own process; a dirty
--- tree is refused and left as it was.
local function test_a_snippet_merges_and_rebases_onto_the_fetched_branch()
  for _, case in ipairs({ { code = MERGE, result = "merge" }, { code = REBASE, result = "rebase" } }) do
    local dir = assert(Fs.mkdtemp("agent-git-"))
    local ahead = diverged(dir)
    local repo = assert(Git.open(dir))
    local mine = repo:head()!
    local w = Worker.new()
    local policy = assert(Policy.of(dir, { mode = "write", network = false, grants = {} }))
    assert(Fs.write(dir .. "/a.txt", "dirty\n"))
    local refused = Tools.run("run", { code = case.code }, { cwd = dir, worker = w, policy = policy })
    assert(refused.is_error and refused.text:find("changes to tracked files", 1, true) ~= nil, refused.text)
    assert(repo:head() == mine and Fs.read(dir .. "/a.txt") == "dirty\n")
    assert(Fs.write(dir .. "/a.txt", "one\n"))
    local r = Tools.run("run", { code = case.code }, { cwd = dir, worker = w, policy = policy })
    Worker.close(w)
    assert(not r.is_error, r.text)
    assert(r.text:find('"result":"' .. case.result .. '"', 1, true) ~= nil, r.text)
    assert(r.text:find('"c":"three\\n"', 1, true) ~= nil and r.text:find('"d":"four\\n"', 1, true) ~= nil, r.text)
    local head = repo:head()!
    if head == false then error("no HEAD") end
    assert(head ~= mine and head ~= ahead)
    local c = assert(repo:commit_info(head))
    assert(#c.parents == (if case.result == "merge" then 2 else 1 end))
    assert(c.parents[if case.result == "merge" then 2 else 1 end] == ahead)
  end
end
