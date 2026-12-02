--- @public
--- An image a prompt carries: what [`Agent.Session.prompt`] takes as its
--- `images`, and `cosmic agent ask --image` loads from a file. A model
--- that takes images reads it with the prompt's words.
---
---     local Image = require("cosmic.agent.image")
---     local picture = assert(Image.from_file("screenshot.png"))
---     assert(agent:prompt("what is wrong with this page?", { picture }))
---
--- An image is PNG, JPEG, GIF or WebP, found by its first bytes, not by
--- its name, and at most 3.75 MiB (5 MiB in base64, the most the Messages
--- API takes for one image). A prompt takes at most 20 images and 20 MiB
--- in all. The conversation keeps the image as the Messages API
--- writes it, a block of type `image` with its bytes in base64, and each
--- request sends it again (the cache holds it), so a long session that
--- carries many images costs more input. [`cosmic.agent.openrouter`]
--- sends it as an `image_url` of a data URL; a model there that takes no
--- images is refused by the provider, and the error says so.

local Codec = require("cosmic.codec")
local Fs = require("cosmic.fs")
local Json = require("cosmic.json")
local String = require("cosmic.string")

local record Image
  --- An image: its bytes and what they are.
  record Picture
    --- `image/png`, `image/jpeg`, `image/gif` or `image/webp`.
    media_type: string
    --- The file's bytes, as they are (not base64).
    data: string
  end

  --- The most bytes one image may be.
  MAX_BYTES: integer
  --- The most images one prompt may carry.
  MAX_COUNT: integer
  --- The most bytes the images of one prompt may be, all together.
  MAX_TOTAL: integer
  --- The image the file at `path` is, or nil and why.
Image.MAX_BYTES = 5 * 1024 * 1024 * 3 // 4
--- What the first bytes of `data` say it is, as a media type, or nil.
local function sniff(data: string): string?
  if #data > Image.MAX_BYTES then
    return nil, "the image is more than " .. String.counted(Image.MAX_BYTES, "byte") ..
  local data, why = Fs.read(path, Image.MAX_BYTES + 1)
    if #image.data > Image.MAX_BYTES then
        String.counted(Image.MAX_BYTES, "byte")
