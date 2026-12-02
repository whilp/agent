--- GitHub's device flow, for a program that acts as the person who runs it: it shows a code, the person enters it
--- at github.com/login/device, and the program gets a user access token of a GitHub App (or an OAuth App). No
--- client secret is needed, so a client id may ship in the program. A token of an App that expires lasts 8 hours,
--- and its refresh token, 6 months; a refresh of a token made by the device flow takes no secret either.
---
---     local opts = { timeout_ns = Clock.seconds(30) }
---     local code = assert(GithubDevice.start(client_id, opts))
---     print("enter " .. code.user_code .. " at " .. code.verification_uri)
---     local token: GithubDevice.Token
---     while token == nil do
---       Clock.sleep(Clock.seconds(code.interval))
---       local got = assert(GithubDevice.poll(client_id, code.device_code, opts))
---       if got.token ~= nil then token = got.token end
---       if got.interval ~= nil then code.interval = got.interval end
---     end
---
--- No error names a token or a code: what GitHub answers is shown, and what was sent is not.
--- @public

local Clock = require("cosmic.clock")
local Failure = require("cosmic.failure")
local Http = require("cosmic.http")
local type Github = require("cosmic.github")
local Json = require("cosmic.json")

local record GithubDevice
  --- What each call takes.
  record Options
    --- How long each request may take.
    timeout_ns: integer
    --- github.com's root, for the device flow's endpoints: `https://github.com` when nil.
    web?: string
    --- The API's root: `https://api.github.com` when nil.
    api?: string
    --- Sends a request: [`Http.request`] when nil. A test hands its own.
    request?: Github.Request
  end

  --- What [`GithubDevice.start`] gives: the codes, and how often to poll.
  record Code

local function refuse(why: string): nil, Failure
--- POSTs `body` as JSON to `path` of github.com (or `opts.api`'s web root for a test) and reads a JSON object back.
local function post(path: string, body: {string: Json.Value}, opts: GithubDevice.Options): ({string: Json.Value}) | (nil, Failure)
--- The token of a reply to `/login/oauth/access_token`, made at `now` (Unix seconds), or nil where it has none.
local function token_of(object: {string: Json.Value}, now: integer): GithubDevice.Token?

local function now_s(): integer
--- Sends `method` to `path` of the API with `token`: the reply's JSON object, or nil and why. `want` is the status taken (200).
local function api(method: string, path: string, token: string, opts: GithubDevice.Options, want?: integer):
