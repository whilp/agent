--- cmd.cosmic.agent.live: when the lines heard go to the session, and how they read.

local Live = require("cmd.cosmic.agent.live")

local function heard(st: Live.State, text: string, at_ms: integer, typed?: boolean)
  st.heard[#st.heard + 1] = { text = text, clock = "15:32:04", at_ms = at_ms, typed = typed == true }
end

local function test_nothing_heard_is_never_due()
  assert(not Live.due(Live.state(), 100000))
end

local function test_speech_waits_for_a_pause()
  local st = Live.state()
  heard(st, "so the plan is", 1000)
  assert(not Live.due(st, 1000 + Live.QUIET_MS - 1))
  assert(Live.due(st, 1000 + Live.QUIET_MS))
end

local function test_talk_that_goes_on_is_sent_after_a_while()
  local st = Live.state()
  heard(st, "one", 1000)
  heard(st, "two", 1000 + Live.MOST_MS - 500)
  assert(not Live.due(st, 1000 + Live.MOST_MS - 1))
  assert(Live.due(st, 1000 + Live.MOST_MS))
end

local function test_a_typed_line_goes_at_once_but_never_during_a_turn()
  local st = Live.state()
  heard(st, "make a table", 1000, true)
  assert(Live.due(st, 1000))
  st.running = true
  assert(not Live.due(st, 1000))
end

local function test_only_lines_not_sent_count()
  local st = Live.state()
  heard(st, "one", 1000)
  st.sent = 1
  assert(not Live.due(st, 100000))
end

local function test_the_prompt_is_a_line_each()
  local st = Live.state()
  heard(st, "old", 0)
  heard(st, "what is two plus two", 10)
  heard(st, "show it big", 20, true)
  assert(Live.prompt(st.heard, 2, 3) == "[15:32:04] what is two plus two\n[typed] show it big")
end

local LiveAudio = require("cmd.cosmic.agent.live_audio")

--- `ms` milliseconds of samples, all at `level` (a square wave, so its RMS is the level).
local function sound(ms: integer, level: integer): string
  local parts: mut {string} = {}
  for i = 1, LiveAudio.RATE * ms // 1000 do
    local v = if i % 2 == 0 then level else -level end
    parts[#parts + 1] = string.pack("<i2", v)
  end
  return table.concat(parts)
end

local function test_an_utterance_ends_at_a_pause()
  local c = LiveAudio.cutter()
  local ended, speaking = LiveAudio.feed(c, sound(400, 10) .. sound(600, 3000))
  assert(#ended == 0 and speaking)
  ended, speaking = LiveAudio.feed(c, sound(1000, 10))
  assert(#ended == 1 and not speaking)
  -- The quiet before it is kept, so its first sound is whole: 200 ms before, 600 of speech, 700 of quiet after.
  assert(#ended[1]! == (200 + 600 + 700) * 32, tostring(#ended[1]!))
end

local function test_a_click_is_no_utterance()
  local c = LiveAudio.cutter()
  local ended, speaking = LiveAudio.feed(c, sound(300, 10) .. sound(60, 5000) .. sound(1000, 10))
  assert(#ended == 0 and not speaking)
end

local function test_samples_split_anywhere_are_the_same()
  local whole = sound(200, 10) .. sound(500, 3000) .. sound(900, 10)
  local a, b = LiveAudio.cutter(), LiveAudio.cutter()
  local at_once, _ = LiveAudio.feed(a, whole)
  local pieces: mut {string} = {}
  local at = 1
  while at <= #whole do
    local got, _ = LiveAudio.feed(b, whole:sub(at, at + 332))
    for _, u in ipairs(got) do
      pieces[#pieces + 1] = u
    end
    at = at + 333
  end
  assert(#at_once == 1 and #pieces == 1 and at_once[1] == pieces[1])
end

local function test_a_wav_names_its_rate_and_length()
  local w = LiveAudio.wav(sound(100, 1))
  assert(w:sub(1, 4) == "RIFF" and w:sub(9, 16) == "WAVEfmt ")
  assert(string.unpack("<I4", w, 25) == 16000 and string.unpack("<I4", w, 41) == 3200 and #w == 44 + 3200)
end

local function test_what_a_model_says_of_quiet_is_noise()
  assert(Live.noise("[BLANK_AUDIO]") and Live.noise(" (wind blowing) ") and Live.noise("you") and Live.noise("..."))
  assert(not Live.noise("what is two plus two") and not Live.noise("[laughs] okay go"))
end

local function test_speech_under_way_holds_the_turn()
  local st = Live.state()
  heard(st, "so the plan is", 1000)
  st.speaking = true
  assert(not Live.due(st, 1000 + Live.QUIET_MS))
  st.speaking, st.transcribing = false, 1
  assert(not Live.due(st, 1000 + Live.QUIET_MS))
  assert(Live.due(st, 1000 + Live.MOST_MS))
end

local function test_a_transcript_line_is_one_line()
  assert(Live.transcript_line({ text = "two\n lines", clock = "15:32:04", at_ms = 0, typed = false }) == "- 15:32:04: two lines\n")
  assert(Live.transcript_line({ text = "go", clock = "15:32:05", at_ms = 0, typed = true }) == "- 15:32:05 typed: go\n")
end

local function test_a_viewport_reads_as_one_line()
  assert(Live.viewport_line({ w = 390, h = 844, dpr = 3, touch = true }) == "390x844 css px, portrait, touch, dpr 3")
  assert(Live.viewport_line({ w = 1440.5, h = 900 }) == "1440x900 css px, landscape")
  assert(Live.viewport_line({ w = 0, h = 900 }) == nil and Live.viewport_line({ h = 900 }) == nil)
end

local function test_a_view_picture_is_two_screens_tall()
  local w, h = Live.shot_size("390x844 css px, portrait, touch, dpr 3")
  assert(w == 390 and h == 1688)
  w, h = Live.shot_size("2560x1440 css px, landscape")
  assert(w == 2560 and h == 2400)
  w, h = Live.shot_size("")
  assert(w == 1024 and h == 1536)
  assert(Live.browser("none") == nil and Live.browser("/x/chrome") == "/x/chrome")
end

local function test_a_line_from_another_agent_says_whose()
  local h: Live.Heard = { text = "check the build", clock = "15:32:06", at_ms = 0, typed = true, from = "claude-code" }
  assert(Live.label(h) == "[from claude-code] ")
  assert(Live.transcript_line(h) == "- 15:32:06 from claude-code: check the build\n")
end
