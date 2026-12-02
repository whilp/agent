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

local function refuse(why: string): nil, Failure
--- Why `name` is no branch name git and GitHub take, or nil where it is one.
local function bad_branch(name: string): string?
  local at: mut {string: integer} = {}
  local function made_token(repo: Github.Repository): (string) | (nil, Failure)
