--- The OpenRouter provider: the request it writes, the stream it reads, and what it says of a failure.

local Json = require("cosmic.json")
local OpenRouter = require("cosmic.agent.openrouter")
local Provider = require("cosmic.agent.provider")
local Streamed = require("cosmic.agent.stream")
local Test = require("cosmic.test")

Test.policy{}

local function reading(text: string): Streamed.Read
  local left: string? = text
  return function(): string?, string
    local piece = left
    left = nil
    return piece, ""
  end
end

local function has(text: string, part: string): boolean
  return text:find(part, 1, true) ~= nil
end

local function chunk(data: string): string
  return "data: " .. data .. "\n\n"
end

local function test_the_key_and_the_base_url_come_from_the_environment()
  local none = function(_: string): string? return nil end
  local sign, why = OpenRouter.sign(none)
  assert(sign == nil and has(why, "OPENROUTER_API_KEY"), why)
  local signed = assert(OpenRouter.sign(function(name: string): string?
    if name == "OPENROUTER_API_KEY" then return "k" end
    return nil
  end))
  local headers = assert(signed())
  assert(headers["authorization"] == "Bearer k")
  assert(OpenRouter.base_url(none) == "https://openrouter.ai/api/v1")
  assert(OpenRouter.base_url(function(name: string): string?
    if name == "OPENROUTER_BASE_URL" then return "http://localhost:1/v1/" end
local function test_a_conversation_is_written_as_chat_messages()
local function test_an_image_goes_as_a_data_url_after_the_words()
local function test_audio_goes_as_input_audio_after_the_words()
local function test_a_model_with_no_image_input_is_told_so()
local function test_a_streamed_reply_is_put_back_together()
local function test_a_stream_that_fails_says_so()
local function test_a_refusal_tells_what_to_do()
local function test_parallel_calls_sent_whole_at_one_index_stay_apart()
local function test_a_picture_goes_as_an_image_url()
