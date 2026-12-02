--- GitHub's REST API, as much of it as a program that pushes a branch,
--- opens a pull request, reads how it stands and talks on it needs. A token is one of two kinds: a
--- fine-grained personal token the caller holds, or a GitHub App's
--- installation token, which [`Github.installation_token`] makes and
--- narrows to one repository.
---
---     local repo = assert(Github.repository("https://github.com/owner/name.git"))
---     local opts = { timeout_ns = Clock.seconds(30) }
---     local token = assert(Github.installation_token(app, repo, nil, opts))
---     -- push the branch to repo.url with Github.push_headers(token.token)
---     local pull = assert(Github.create_pull(token.token, repo, {
---       title = "Add the feature", head = "agent/feature", base = "main",
---     }, opts))
---     print(pull.url)
---
--- No error names a token: what GitHub answers is shown, and what was
--- sent is not; a transport error that holds one has it cut out.
--- @public

local Clock = require("cosmic.clock")
local Codec = require("cosmic.codec")
local Failure = require("cosmic.failure")
local Http = require("cosmic.http")
local Jose = require("cosmic.jose")
local Json = require("cosmic.json")
local Key = require("cosmic.key")

local record Github
  --- What sends a request: [`Http.request`] is one.
  type Request = function(method: string, url: string, opts: Http.RequestOptions): (Http.Body) | (nil, Failure)

  --- What each call that reaches GitHub takes.
  record Options
    --- How long each request may take.
    timeout_ns: integer
    --- The API's root, an `https://` URL: `https://api.github.com` when
    --- nil.
    api?: string
    --- Sends a request: [`Http.request`] when nil. A test hands its own.
    request?: Request

local function refuse(why: string): nil, Failure
-- TODO: read SSH remotes and GitHub Enterprise hosts once an agent
--- its `errors`.
local function said(response: Http.Body): string
