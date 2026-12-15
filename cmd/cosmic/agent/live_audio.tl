--- What `cosmic agent live` hears: the page sends its microphone as raw sound (16 kHz, mono, 16-bit little-endian
--- samples), and [`LiveAudio.Cutter`] cuts it into utterances where the person pauses. Each utterance goes as a WAV
--- file to a local speech model through the HTTP API of whisper.cpp's `whisper-server` (POST /inference, a multipart
--- `file`, answered with JSON `{text}`), so no sound leaves the machine the model runs on.

local Clock = require("cosmic.clock")
local Http = require("cosmic.http")
local Json = require("cosmic.json")
local Rand = require("cosmic.rand")

local record LiveAudio
  --- The samples a second.
  RATE: integer
  --- The bytes of one frame, 20 ms: what the cutter judges speech or quiet by.
  FRAME_BYTES: integer

  --- Cuts a stream of samples into utterances.
  record Cutter
    --- The bytes not yet a whole frame.
    mut rest: string
    --- The frames of the utterance under way, and the quiet frames before it (kept so its first sound is whole).
    mut frames: mut {string}
    mut before: mut {string}
    --- Whether an utterance is under way, how many of its frames were speech, and how many quiet ones end it now.
    mut speaking: boolean
    mut voiced: integer
    mut quiet: integer
    --- The level of the room's quiet (RMS), learnt from frames that are no speech.
    mut floor: number
  end

  --- How the cutter judges: a frame is speech where its level is `ratio` times the room's quiet and at least
  --- `least`; `quiet_frames` quiet ones end an utterance, one of `most_frames` is cut there, and one with fewer than
  --- `voiced_frames` of speech is dropped as a noise.
  record Options
    least: number
    ratio: number
    quiet_frames: integer
    most_frames: integer
    voiced_frames: integer
    before_frames: integer
  end

  DEFAULTS: Options
end

LiveAudio.RATE = 16000
LiveAudio.FRAME_BYTES = 640
LiveAudio.DEFAULTS = { least = 250, ratio = 2.5, quiet_frames = 35, most_frames = 1000, voiced_frames = 12,
  before_frames = 10 }

--- A new cutter, the room assumed quiet.
function LiveAudio.cutter(): LiveAudio.Cutter
  return { rest = "", frames = {}, before = {}, speaking = false, voiced = 0, quiet = 0, floor = 100 }
end

--- The level of a frame: the root mean square of its samples.
function LiveAudio.level(frame: string): number
  local n = #frame // 2
  if n == 0 then return 0 end
  local sum = 0.0
  local at = 1
  for _ = 1, n do
    local v: integer
    v, at = string.unpack("<i2", frame, at)
    sum = sum + v * v
  end
  return math.sqrt(sum / n)
end

--- Feeds `bytes` of samples to `c`. Returns the utterances it ended, each as its samples, and whether one is under
--- way after them.
function LiveAudio.feed(c: LiveAudio.Cutter, bytes: string, o?: LiveAudio.Options): ({string}, boolean)
  local opts = o or LiveAudio.DEFAULTS
  local ended: mut {string} = {}
  local data = c.rest .. bytes
  local whole = #data - #data % LiveAudio.FRAME_BYTES
  c.rest = data:sub(whole + 1)
  local at = 1
  while at <= whole do
    local frame = data:sub(at, at + LiveAudio.FRAME_BYTES - 1)
    at = at + LiveAudio.FRAME_BYTES
    local level = LiveAudio.level(frame)
    local speech = level >= opts.least and level >= c.floor * opts.ratio
    if not speech then
      -- The quiet is learnt slowly, so one loud frame does not raise it much.
      c.floor = c.floor * 0.95 + level * 0.05
    end
    if c.speaking then
      c.frames[#c.frames + 1] = frame
      if speech then
        c.voiced, c.quiet = c.voiced + 1, 0
      else
        c.quiet = c.quiet + 1
      end
      if c.quiet >= opts.quiet_frames or #c.frames >= opts.most_frames then
        if c.voiced >= opts.voiced_frames then ended[#ended + 1] = table.concat(c.frames) end
        c.speaking, c.frames, c.voiced, c.quiet, c.before = false, {}, 0, 0, {}
      end
    elseif speech then
      c.speaking, c.voiced, c.quiet = true, 1, 0
      c.frames = c.before
      c.frames[#c.frames + 1] = frame
      c.before = {}
    else
      c.before[#c.before + 1] = frame
      if #c.before > opts.before_frames then table.remove(c.before, 1) end
    end
  end
  return ended, c.speaking
end

--- `samples` as a WAV file: 16 kHz, mono, 16-bit.
function LiveAudio.wav(samples: string): string
  local rate = LiveAudio.RATE
  return "RIFF" .. string.pack("<I4", 36 + #samples) .. "WAVEfmt " ..
    string.pack("<I4I2I2I4I4I2I2", 16, 1, 1, rate, rate * 2, 2, 16) .. "data" .. string.pack("<I4", #samples) .. samples
end

--- The words of `samples`, as the whisper-server at `url` (http://127.0.0.1:8178/inference) hears them, or nil and
--- why.
function LiveAudio.transcribe(url: string, samples: string): string?, string
  local id, _ = (Rand.uuid() or "0"):gsub("%-", "")
  local boundary = "cosmic" .. id
  local body = "--" .. boundary .. "\r\n" ..
    "Content-Disposition: form-data; name=\"file\"; filename=\"heard.wav\"\r\nContent-Type: audio/wav\r\n\r\n" ..
    LiveAudio.wav(samples) .. "\r\n--" .. boundary .. "\r\n" ..
    "Content-Disposition: form-data; name=\"response_format\"\r\n\r\njson\r\n--" .. boundary .. "--\r\n"
  local got, why = Http.request("POST", url, { timeout_ns = Clock.seconds(60), body = body,
    headers = { ["Content-Type"] = "multipart/form-data; boundary=" .. boundary } })
  if got == nil then return nil, tostring(why) end
  if got.status ~= 200 then
    return nil, "the speech model answered " .. tostring(got.status) .. ": " .. got.body:sub(1, 200)
  end
  local answer, bad = Json.decode_object(got.body)
  if answer == nil then
    return nil, "the speech model's answer is no JSON object: " .. tostring(bad)
  end
  local text = answer["text"]
  if not text is string then return nil, "the speech model's answer has no text" end
  return (text:gsub("^%s+", ""):gsub("%s+$", "")), ""
end

return LiveAudio
