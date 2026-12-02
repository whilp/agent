--- @public
--- A sound a prompt carries: what [`Agent.Session.prompt`] takes as its
--- `audio`, and `cosmic agent ask --audio` loads from a file. A model
--- that takes audio hears it with the prompt's words. Only
--- [`cosmic.agent.openrouter`] sends it: the Messages API takes no audio, so
--- a session on that provider refuses a prompt that carries it.
---
---     local Audio = require("cosmic.agent.audio")
---     local clip = assert(Audio.from_file("memo.wav"))
---     assert(agent:prompt("what does the speaker ask for?", nil, { clip }))
---
--- A clip is WAV or MP3, found by its first bytes, not by its name, and at
--- most 10 MiB. A prompt takes at most 5 clips and 20 MiB in all. The
--- conversation keeps a clip as a block of type `input_audio` with its
--- bytes in base64 (the form OpenRouter takes), and each request sends it
--- again, so a long session that carries many clips costs more input.

local Codec = require("cosmic.codec")
local Fs = require("cosmic.fs")
local Json = require("cosmic.json")
local String = require("cosmic.string")

local record Audio
  --- A clip: its bytes and what they are.
  record Clip
    --- `wav` or `mp3`.
    format: string
    --- The file's bytes, as they are (not base64).
    data: string
  end

  --- The most bytes one clip may be.
  MAX_BYTES: integer
  --- The most clips one prompt may carry.
  MAX_COUNT: integer
  --- The most bytes the clips of one prompt may be, all together.
  MAX_TOTAL: integer
  --- The clip the file at `path` is, or nil and why.
  from_file: function(path: string): Audio.Clip?, string
  --- The clip `data` is, or nil and why: its format is read from its first bytes.
Audio.MAX_BYTES = 10 * 1024 * 1024
--- What the first bytes of `data` say it is, `wav` or `mp3`, or nil.
local function sniff(data: string): string?
  if #data > Audio.MAX_BYTES then
    return nil, "the clip is more than " .. String.counted(Audio.MAX_BYTES, "byte") .. " (10 MiB): make it shorter"
  local data, why = Fs.read(path, Audio.MAX_BYTES + 1)
    if #clip.data > Audio.MAX_BYTES then
        String.counted(Audio.MAX_BYTES, "byte")
