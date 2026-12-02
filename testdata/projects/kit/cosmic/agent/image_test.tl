--- The image a prompt carries: how a file or bytes are read, and the block the Messages API takes.

local agent_fixture = require("build.agent_fixture")
local Codec = require("cosmic.codec")
local Fs = require("cosmic.fs")
local Image = require("cosmic.agent.image")
local Json = require("cosmic.json")
local Test = require("cosmic.test")

Test.policy{ env = { "TMPDIR" } }

local PNG <const> = "\137PNG\r\n\26\n" .. "rest"

local function has(text: string, part: string): boolean
  return text:find(part, 1, true) ~= nil
end

local function test_the_first_bytes_say_what_an_image_is()
  assert(assert(Image.new(PNG)).media_type == "image/png")
  assert(assert(Image.new("\255\216\255\224jfif")).media_type == "image/jpeg")
  assert(assert(Image.new("GIF89a....")).media_type == "image/gif")
  assert(assert(Image.new("GIF87a....")).media_type == "image/gif")
  assert(assert(Image.new("RIFF\0\0\0\0WEBPVP8 ")).media_type == "image/webp")
  local none, why = Image.new("hello")
  assert(none == nil and has(why, "PNG, JPEG, GIF or WebP"), why)
  local wave, wave_why = Image.new("RIFF\0\0\0\0WAVEfmt ")
  assert(wave == nil and has(wave_why, "not an image"), wave_why)
end

local function test_an_image_that_is_too_big_is_refused()
  local big, why = Image.new(PNG .. string.rep("x", Image.MAX_BYTES))
  assert(big == nil and has(why, "3.75 MiB"), why)
end

local function test_a_file_is_read_with_its_path_in_the_error()
  local dir = agent_fixture.scratch()
  local path = dir .. "/a.png"
  assert(Fs.write(path, PNG))
  local image = assert(Image.from_file(path))
  assert(image.media_type == "image/png" and image.data == PNG)
local function test_the_block_holds_the_bytes_in_base64()
local function test_a_prompt_takes_at_most_twenty_images()
local function test_a_prompt_sends_its_images_after_the_words()
local function test_too_many_images_end_the_prompt_before_anything_is_kept()
