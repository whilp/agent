--- cosmic.agent.github against canned replies: a push's from `script`, the API's from a fake `request`. No git
--- program runs and no network is reached.

local AgentGithub = require("cosmic.agent.github")
local Codec = require("cosmic.codec")
local Failure = require("cosmic.failure")
local Fs = require("cosmic.fs")
local Git = require("cosmic.git")
local Github = require("cosmic.github")
local GithubDevice = require("cosmic.github_device")
local GithubFixture = require("build.github_fixture")
local Http = require("cosmic.http")
local Key = require("cosmic.key")
local Test = require("cosmic.test")

Test.policy{ grants = { { path = "testdata/git", letters = "r" } } }

--- HEAD and HEAD~1 of testdata/git/scratch.
local THIRD <const> = "3ab7507e4992b4aa44687aecc2574bb09d6cf168"
local SECOND <const> = "b3209d672ef8550a275cec65a026cb24b8df9ca0"
local ORIGIN <const> = "https://github.com/whilp/scratch"

--- An App key, made once: RSA, as GitHub makes them.
local KEY <const> = Key.generate("rsa")

local type Sent = GithubFixture.Sent
local fake = GithubFixture.fake

--- What `vars` sets, as [`Env.get`] reads it.
local function env(vars: {string: string}): function(string): string?
  return function(name: string): string? return vars[name] end
end

--- Why `got` and `why` are not a refusal that says `want`.
local function refused(got: any, why: Failure?, want: string)
  assert(got == nil and tostring(why):find(want, 1, true) ~= nil, tostring(why))
end

--- A copy of the scratch repository at `tmp`, with `origin` as its remote origin where given.
local function scratch(tmp: string, origin?: string): Git.Repo

local function pkt(line: string): string

local function reply(kind: string, body: string): string
--- A receive-pack advertisement of `refs` (name, oid pairs), as GitHub sends one.
local function advertised(refs: {{string}}): string
--- A receive-pack report that `ref` was set.
local function reported(ref: string): string
--- The forge `vars` sets up, which must be one.
local function set_up(vars: {string: string}, read?: function(string): (string) | (nil, Failure),
  if made == nil or made == false then error("no forge: " .. tostring(why)) end
--- `forge`, pushing against `script`: what it pushed is shared with it.
local function scripted(forge: AgentGithub.Forge, script: {string}, sent?: mut {string}): AgentGithub.Forge
--- A forge with the fine-grained token `t`, pushing against `script`.
local function forge_of(script: {string}, sent?: mut {string}, github?: Github.Options): AgentGithub.Forge
local function test_from_reads_one_credential()
local function test_an_app_token_is_made_once()
local function test_an_app_token_is_made_once()
  local function read_key(pem: string): function(string): (string) | (nil, Failure)
local function test_push_makes_a_branch_and_moves_it_forward(tmp: string)
local function test_push_refusals_say_the_real_reason(tmp: string)
local function test_push_moves_a_fetched_branch_forward_from_its_fetched_tip(tmp: string)
local function test_push_refuses_before_sending(tmp: string)
local function test_pull_opens_a_draft_into_the_default_branch(tmp: string)
