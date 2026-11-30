--- @public
--- What lets cosmic agent push a branch to GitHub and open a pull request of it, in the agent's own process: the
--- credential, read from the agent's environment, never reaches a snippet or the model. A snippet asks by
--- [`Host.git_push`] and [`Host.github_pr`]; the repository is the worktree's `origin`, which a snippet cannot
--- change, since it holds `.git` to read alone.
---
--- One credential is used, the first of:
---
---     GITHUB_TOKEN           a token the person set: fine-grained, Contents and Pull requests to write
---     GITHUB_APP_CLIENT_ID   a GitHub App's client ID, with
---     GITHUB_APP_KEY_FILE    the App's private key (the PEM GitHub gives)
---     a signed-in user       the person's own token, from the device flow ([`AgentGithub.user`]), kept in settings.db
---
--- `cosmic agent` is single-tenant: the person who runs it is the one it acts for, so a signed-in user's token is
--- the usual one. It is made again from its refresh token before it ends.
---
--- An App's installation token is narrowed to the origin repository, with Contents and Pull requests to write, and
--- made again before its hour ends. Every branch pushed starts with COSMIC_AGENT_BRANCH_PREFIX (`agent/` where it
--- is not set), which ends with `/`, and is not the origin's default branch. A branch is made new, or moved forward
--- from what this session pushed to it or fetched from it: never forced.
---
---     local forge = assert(AgentGithub.from(Env.get))
---     if forge then
---       local repo = assert(Git.open("."))
---       local pushed = assert(AgentGithub.push(forge, repo, "agent/trim"))
---       print(assert(AgentGithub.pull(forge, repo, { branch = pushed.branch, title = "Trim lines" })).url)
---     end
---
--- [`AgentGithub.fetch`] brings a branch of the origin to `refs/remotes/origin/<branch>`, and
--- [`AgentGithub.fast_forward`] moves HEAD's branch forward to it, both by [`cosmic.git`] with no git program;
--- [`AgentGithub.comment`], [`AgentGithub.comments`] and [`AgentGithub.pull_state`] talk on a pull request and
--- read how it stands.

local Clock = require("cosmic.clock")
local GithubDevice = require("cosmic.github_device")
local Failure = require("cosmic.failure")
local Fs = require("cosmic.fs")
local type Git = require("cosmic.git")
local Github = require("cosmic.github")
local Key = require("cosmic.key")

local record AgentGithub
  --- What pushes and opens pull requests for a session: its credential, behind `token`.
  record Forge
    --- What every branch pushed starts with: `agent/`.
    prefix: string
    --- The token for a push to `repo` and a pull request on it.
    token: function(repo: Github.Repository): (string) | (nil, Failure)
    --- How each call reaches GitHub's API.
    github: Github.Options
    --- How long a push's each request may take.
    timeout_ns: integer
    --- For tests: the remote's replies to a push, as [`Git.PushOptions`] `script`.
    script?: {string}
    --- For tests with a `script`: what each push request wrote.
    sent?: mut {string}
    --- For tests with a `script`: the `http://` URL a push goes to in place of the origin's, which a script cannot
    --- answer over TLS.
    url?: string
    --- Whether the token is a signed-in user's, which reaches only the repositories the App is installed on.
    user?: boolean
    --- Each branch this session pushed, and the commit it pushed to it.
    pushed: mut {string: string}
  end

  --- What gives a token, made again where it ended.
  type Source = function(): (string) | (nil, Failure)

  --- Where a signed-in user's token is kept, as [`GithubDevice.encode`] writes it.
  record Saved
    --- The kept text: nil where none is.
    read: function(): string?
    --- Keeps `text` in place of what was there, or lets it go where nil: true, or false and why.
    write: function(text?: string): boolean, string
  end

  --- The client ID of the public GitHub App that `cosmic agent` signs in with (a-cosmic-agent, of cosmic-lua). The
  --- setting GITHUB_CLIENT_ID takes its place.
  CLIENT_ID: string
  --- Where a person installs that App on their repositories: a user token reaches only those.
  INSTALL: string

  --- A branch [`AgentGithub.push`] pushed.
  record Pushed
    --- The branch: `agent/trim`.
    branch: string
    --- The commit it is at now.
    oid: string
  end

  --- A pull request to open of a pushed branch.
  record NewPull
    --- The branch with the changes: one that starts with the prefix.
    branch: string
    --- Its title.
    title: string
    --- Its description, in Markdown.
    body?: string
    --- The branch to merge into: the origin's default (`refs/remotes/origin/HEAD`) where nil.
    base?: string
    --- Whether it opens as a draft: true where nil.
    draft?: boolean
  end

  --- A branch [`AgentGithub.fetch`] fetched, or [`AgentGithub.fast_forward`] moved HEAD to.
  record Fetched
    --- The branch on the origin: `main`.
    branch: string
    --- The commit it is at there, and `refs/remotes/origin/<branch>` now.
    oid: string
    --- How many objects came: 0 when the store held them all.
    objects: integer
  end
end

AgentGithub.CLIENT_ID = "Iv23lipuPNH5Qp4zdPhJ"
AgentGithub.INSTALL = "https://github.com/apps/a-cosmic-agent/installations/new"

--- How long a request to GitHub may take.
local TIMEOUT_NS <const> = Clock.seconds(30)

--- How long an installation token is used: GitHub's last an hour, so one is made again ten minutes before.
local TOKEN_NS <const> = Clock.seconds(50 * 60)

local function refuse(why: string): nil, Failure
  return nil, Failure.new("github: " .. why)
end

--- Why `name` is no branch name git and GitHub take, or nil where it is one.
local function bad_branch(name: string): string?
  if name == "" then return "is empty" end
  if name:find("^[%w._/-]+$") == nil then
    return "holds a character other than letters, digits, '.', '_', '/' and '-'"
  end
  if name:find("..", 1, true) ~= nil or name:find("//", 1, true) ~= nil then
    return "holds '..' or '//'"
  end
  if name:find("^[-/.]") ~= nil or name:find("/[.]") ~= nil then
    return "has a part that starts with '-', '/' or '.'"
  end
  if name:find("[/.]$") ~= nil or name:find("%.lock$") ~= nil or name:find("%.lock/") ~= nil then
    return "ends a part with '/', '.' or '.lock'"
  end
  return nil
end

--- The forge `env` sets up, false where it sets no GitHub credential and `user` is nil, or why it is refused: both
--- kinds set, an App with no key file, a key that is not RSA, or a prefix that is no branch name. `read` reads the
--- key file ([`Fs.read`] where nil); `github` reaches GitHub (a test's fake `request`); `user` gives a signed-in
--- user's token ([`AgentGithub.user`]), used where `env` sets neither kind.
function AgentGithub.from(env: function(string): string?, read?: function(string): (string) | (nil, Failure),
                          github?: Github.Options, user?: AgentGithub.Source):
    (AgentGithub.Forge | false) | (nil, Failure)
  local token, client = env("GITHUB_TOKEN"), env("GITHUB_APP_CLIENT_ID")
  local key_file = env("GITHUB_APP_KEY_FILE")
  if token == "" then token = nil end
  if client == "" then client = nil end
  if key_file == "" then key_file = nil end
  if token ~= nil and client ~= nil then
    return refuse("both GITHUB_TOKEN and GITHUB_APP_CLIENT_ID are set: set one")
  end
  if client == nil then
    if token == nil and key_file ~= nil then
      return refuse("GITHUB_APP_KEY_FILE is set with no GITHUB_APP_CLIENT_ID")
    end
    if token == nil and user == nil then return false end
  end
  local prefix = env("COSMIC_AGENT_BRANCH_PREFIX") or "agent/"
  local bad = bad_branch(prefix .. "x")
  if prefix:sub(-1) ~= "/" then
    bad = "does not end with '/', so a push could name the default branch"
  end
  if bad ~= nil then return refuse("COSMIC_AGENT_BRANCH_PREFIX " .. bad) end
  local options: Github.Options = github or { timeout_ns = TIMEOUT_NS }
  if client == nil and token == nil and user ~= nil then
    return { prefix = prefix, github = options, timeout_ns = options.timeout_ns, pushed = {}, user = true,
      token = function(_: Github.Repository): (string) | (nil, Failure) return user() end }
  end
  if client == nil then
    local fixed = token
    return { prefix = prefix, github = options, timeout_ns = options.timeout_ns, pushed = {},
      token = function(_: Github.Repository): (string) | (nil, Failure)
        if fixed == nil then return refuse("no GITHUB_TOKEN is set") end
        return fixed
      end }
  end
  if key_file == nil then
    return refuse("GITHUB_APP_CLIENT_ID is set with no GITHUB_APP_KEY_FILE")
  end
  local pem, read_why = (read or Fs.read)(key_file)
  if pem == nil then return refuse("GITHUB_APP_KEY_FILE: " .. tostring(read_why)) end
  local secret, key_why = Key.read(pem)
  if secret == nil then return refuse("GITHUB_APP_KEY_FILE: " .. tostring(key_why)) end
  if secret.alg ~= "rsa" then
    return refuse("GITHUB_APP_KEY_FILE: a GitHub App's key is RSA, and this one is " .. secret.alg)
  end
  local app: Github.App = { id = client, key = secret }
  -- Each repository's token and when it was made; a session pushes to its origin alone.
  local made: mut {string: string} = {}
  local at: mut {string: integer} = {}
  local function made_token(repo: Github.Repository): (string) | (nil, Failure)
    local name = repo.owner .. "/" .. repo.name
    local held, since = made[name], at[name]
    if held ~= nil and since ~= nil and Clock.monotonic_ns() - since < TOKEN_NS then return held end
    local got, why = Github.installation_token(app, repo, nil, options)
    if got == nil then return nil, why end
    made[name], at[name] = got.token, Clock.monotonic_ns()
    return got.token
  end
  return { prefix = prefix, github = options, timeout_ns = options.timeout_ns, pushed = {}, token = made_token }
end

--- What the agent's own process connects to for a push and a pull request where `env` sets a GitHub credential
--- (as [`AgentGithub.from`] reads it) or a user is `signed_in`, for its sandbox to let it: none where neither.
function AgentGithub.reaches(env: function(string): string?, signed_in?: boolean): {string}
  if (env("GITHUB_TOKEN") or "") == "" and (env("GITHUB_APP_CLIENT_ID") or "") == "" and signed_in ~= true then
    return {}
  end
  return { "github.com:443", "api.github.com:443" }
end

--- The client ID to sign in with: the setting GITHUB_CLIENT_ID, else [`AgentGithub.CLIENT_ID`]; nil where neither is.
function AgentGithub.client_id(env: function(string): string?): string?
  local set = env("GITHUB_CLIENT_ID")
  if set ~= nil and set ~= "" then return set end
  if AgentGithub.CLIENT_ID ~= "" then return AgentGithub.CLIENT_ID end
  return nil
end

--- What gives the token of the user signed in to `saved`, made again by its refresh token when it ends within five
--- minutes, and the new one kept. A refresh token is used once, so where two processes refresh at once the one that
--- loses reads back what the other kept. Nil where no user is signed in.
function AgentGithub.user(saved: AgentGithub.Saved, client_id: string, opts: GithubDevice.Options):
    AgentGithub.Source?
  local first = saved.read()
  if first == nil or GithubDevice.decode(first) == nil then return nil end
  return function(): (string) | (nil, Failure)
    local text = saved.read()
    local held = if text ~= nil then GithubDevice.decode(text) else nil end
    if held == nil then
      return refuse("no GitHub user is signed in: sign in again with /connect github")
    end
    if not GithubDevice.stale(held) then return held.token end
    if held.refresh == nil then
      return refuse("the GitHub token ended and has no refresh token: sign in again")
    end
    local made, why = GithubDevice.refresh(client_id, held.refresh, opts)
    if made == nil then
      local again = saved.read()
      local other = if again ~= nil and again ~= text then GithubDevice.decode(again) else nil end
      if other ~= nil and not GithubDevice.stale(other) then return other.token end
      return refuse("the GitHub token ended and its refresh failed (" .. tostring(why) .. "): sign in again")
    end
    local kept, kept_why = saved.write(GithubDevice.encode(made))
    if not kept then return refuse("the new GitHub token is not kept: " .. kept_why) end
    return made.token
  end
end

--- Why `forge` refuses the branch `name`, or nil where it takes it.
local function refused_branch(forge: AgentGithub.Forge, name: string): string?
  local bad = bad_branch(name)
  if bad ~= nil then return "the branch " .. name .. " " .. bad end
  if name:sub(1, #forge.prefix) ~= forge.prefix or #name == #forge.prefix then
    return "the branch " .. name .. " does not start with " .. forge.prefix .. ": name one under it (" ..
      forge.prefix .. "feature)"
  end
  return nil
end

--- The origin of `repo`, as GitHub names it.
local function origin(repo: Git.Repo): (Github.Repository) | (nil, Failure)
  local url = repo:remote_url("origin")
  if url == nil then return refuse("the repository has no remote origin to push to") end
  return Github.repository(url)
end

--- The origin's default branch, as the clone recorded it: `main` for `refs/remotes/origin/HEAD` naming
--- `refs/remotes/origin/main`.
local function default_branch(repo: Git.Repo): (string) | (nil, Failure)
  local text, _ = Fs.read(repo.commondir .. "/refs/remotes/origin/HEAD")
  local name = if text ~= nil then text:match("^ref: refs/remotes/origin/(%S+)") else nil end
  if name == nil then
    return refuse("the repository records no default branch of origin (refs/remotes/origin/HEAD): name the base")
  end
  return name
end

--- Pushes HEAD of `repo` to its origin as `branch`: a new branch, or one moved forward from what this session pushed to
--- it or fetched from it (`refs/remotes/origin/<branch>`). Refused where the branch does not start with the prefix,
--- where it exists on the remote and this session neither pushed nor fetched it, where it is the origin's default
--- branch, or where HEAD does not descend from the commit pushed or fetched. Never forced.
--- The origin's refs are read first ([`Git.Repo.remote_refs`]), so a refusal says its own reason: the branch exists on origin and was neither pushed nor fetched (fetch
--- it first), or origin's branch moved since the commit pushed or fetched (fetch and merge again). Only a refused
--- credential (401, 403, 404) adds the guess that the App is not installed on the repository.
function AgentGithub.push(forge: AgentGithub.Forge, repo: Git.Repo, branch: string): (AgentGithub.Pushed) | (nil, Failure)
  local why_not = refused_branch(forge, branch)
  if why_not ~= nil then return refuse(why_not) end
  local default, _ = default_branch(repo)
  if default == branch then
    return refuse("the branch " .. branch .. " is the origin's default branch")
  end
  local remote, remote_why = origin(repo)
  if remote == nil then return nil, remote_why end
  local head, head_why = repo:head()
  if head == nil then return nil, head_why end
  if head == false then return refuse("HEAD has no commit to push") end
  local old = forge.pushed[branch]
  if old == nil then
    -- A branch this session did not push is moved only from the tip it fetched ([`Host.git_fetch`]): the push is
    -- then a compare-and-swap against that commit, which the remote refuses if the branch has moved since. With
    -- no fetched tip, the push says the branch is new, and the remote refuses it where it exists.
    local tip, _ = repo:rev("refs/remotes/origin/" .. branch)
    if tip ~= nil then
      local base, base_why = repo:merge_base(tip, head)
      if base == nil then return nil, base_why end
      if base ~= tip then
        return refuse("HEAD does not descend from " .. tip .. ", which this session fetched from " .. branch ..
            ": merge it first, or push to a new branch")
      end
      old = tip
    end
  end
  if old ~= nil and old ~= head then
    local base, base_why = repo:merge_base(old, head)
    if base == nil then return nil, base_why end
    if base ~= old then
      return refuse("HEAD does not descend from " .. old .. ", which this session pushed to " .. branch ..
          ": push to a new branch")
    end
  end
  local token, token_why = forge.token(remote)
  if token == nil then return nil, token_why end
  local url = forge.url or remote.url
  local opts: Git.PushOptions = { headers = Github.push_headers(token), timeout_ns = forge.timeout_ns,
    script = forge.script, sent = forge.sent }
  -- What the origin holds now, read before pushing: the push itself would refuse a branch that is there already or
  -- has moved, in words that say nothing of why. Its advertisement is the script's first reply in a test.
  local first: {string}? = nil
  if forge.script ~= nil then first = { forge.script[1]! } end
  local there_refs, refs_why = repo:remote_refs(url, { headers = opts.headers, timeout_ns = opts.timeout_ns, script = first })
  if there_refs == nil then
    -- A 401, 403 or 404 is how GitHub answers for an App that cannot see the repository, among other causes.
    if forge.user == true and tostring(refs_why):find("refused the credentials, or there is no such repository", 1, true) ~= nil then
      return refuse(tostring(refs_why) .. " (a guess: the a-cosmic-agent App may not be installed on " .. remote.owner ..
          "/" .. remote.name .. "; if so the person installs it: /connect github shows how, or " .. AgentGithub.INSTALL .. ")")
    end
    return nil, refs_why
  end
  local there = there_refs["refs/heads/" .. branch]
  if there ~= nil and there ~= head then
    if old == nil then
      return refuse("the branch " .. branch .. " exists on origin at " .. there .. "; this session has neither pushed " ..
          "nor fetched it: Host.git_fetch(\"" .. branch .. "\") first, then push again from a HEAD that descends from " ..
          "it (Host.git_merge or Host.git_rebase if it has moved), or push to a new branch")
    elseif there ~= old then
      local kind = if forge.pushed[branch] ~= nil then "pushed" else "fetched" end
      return refuse("origin's " .. branch .. " is at " .. there .. ", not the " .. kind .. " " .. old ..
          ": fetch and merge again")
    end
  end
  local done, push_why = repo:push(url, { { ref = "refs/heads/" .. branch, new = head, old = old } }, opts)
  if done == nil then return nil, push_why end
  forge.pushed[branch] = head
  return { branch = branch, oid = head }
end

--- Opens the pull request `pull` on the origin of `repo`, a draft unless `draft` is false: its number and page.
function AgentGithub.pull(forge: AgentGithub.Forge, repo: Git.Repo, pull: AgentGithub.NewPull):
    (Github.Pull) | (nil, Failure)
  local why_not = refused_branch(forge, pull.branch)
  if why_not ~= nil then return refuse(why_not) end
  local remote, remote_why = origin(repo)
  if remote == nil then return nil, remote_why end
  local base = pull.base
  if base == nil then
    local found, found_why = default_branch(repo)
    if found == nil then return nil, found_why end
    base = found
  end
  local token, token_why = forge.token(remote)
  if token == nil then return nil, token_why end
  return Github.create_pull(token, remote, { title = pull.title, head = pull.branch, base = base, body = pull.body,
    draft = pull.draft ~= false }, forge.github)
end

--- Fetches the branch `branch` of the origin of `repo` (the origin's default where nil, else what its HEAD names) to
--- `refs/remotes/origin/<branch>`.
function AgentGithub.fetch(forge: AgentGithub.Forge, repo: Git.Repo, branch?: string): (AgentGithub.Fetched) | (nil, Failure)
  if branch ~= nil then
    local bad = bad_branch(branch)
    if bad ~= nil then return refuse("the branch " .. branch .. " " .. bad) end
  else
    local default, _ = default_branch(repo)
    branch = default
  end
  local remote, remote_why = origin(repo)
  if remote == nil then return nil, remote_why end
  local token, token_why = forge.token(remote)
  if token == nil then return nil, token_why end
  local ref = if branch ~= nil then "refs/heads/" .. branch else "HEAD" end
  local got, why = repo:fetch(forge.url or remote.url, { ref }, { headers = Github.push_headers(token),
    timeout_ns = forge.timeout_ns, remote = "origin", script = forge.script, sent = forge.sent })
  if got == nil then return nil, why end
  local name = branch or (got.head or ""):match("^refs/heads/(.+)$")
  if name == nil then return refuse("the origin's HEAD names no branch: name one") end
  return { branch = name, oid = got.refs[ref]!, objects = got.objects }
end

--- Fetches the branch `branch` of the origin (HEAD's branch's name where nil) and moves HEAD's branch forward to
--- it, as `git pull --ff-only` does: refused where HEAD is not behind it, or where the worktree has changes.
function AgentGithub.fast_forward(forge: AgentGithub.Forge, repo: Git.Repo, branch?: string):
    (AgentGithub.Fetched) | (nil, Failure)
  if branch == nil then
    local head_ref, why = repo:head_ref()
    if head_ref == nil then return nil, why end
    if head_ref == false then return refuse("HEAD is detached: name the branch to pull") end
    branch = head_ref:gsub("^refs/heads/", "")
  end
  local got, why = AgentGithub.fetch(forge, repo, branch)
  if got == nil then return nil, why end
  local moved, mwhy = repo:fast_forward("refs/remotes/origin/" .. got.branch)
  if moved == nil then return nil, mwhy end
  return got
end

--- Adds `body` to the conversation of pull request (or issue) `number` on the origin of `repo`.
function AgentGithub.comment(forge: AgentGithub.Forge, repo: Git.Repo, number: integer, body: string):
    (Github.Comment) | (nil, Failure)
  local remote, remote_why = origin(repo)
  if remote == nil then return nil, remote_why end
  local token, token_why = forge.token(remote)
  if token == nil then return nil, token_why end
  return Github.comment(token, remote, number, body, forge.github)
end

--- The conversation of pull request (or issue) `number` on the origin of `repo`, oldest first.
function AgentGithub.comments(forge: AgentGithub.Forge, repo: Git.Repo, number: integer): ({Github.Comment}) | (nil, Failure)
  local remote, remote_why = origin(repo)
  if remote == nil then return nil, remote_why end
  local token, token_why = forge.token(remote)
  if token == nil then return nil, token_why end
  return Github.comments(token, remote, number, forge.github)
end

--- How pull request `number` on the origin of `repo` stands, with its checks.
function AgentGithub.pull_state(forge: AgentGithub.Forge, repo: Git.Repo, number: integer):
    (Github.PullState) | (nil, Failure)
  local remote, remote_why = origin(repo)
  if remote == nil then return nil, remote_why end
  local token, token_why = forge.token(remote)
  if token == nil then return nil, token_why end
  return Github.pull_state(token, remote, number, forge.github)
end

return AgentGithub
