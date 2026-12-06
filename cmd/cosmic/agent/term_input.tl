--- The terminal a chat reads what the person types from (a frontend pastes it, `hc send`): read a byte at a time
--- (`stty -icanon`), so Esc comes at once, with bracketed paste on, so a prompt of several lines comes as one.

local Base = require("cmd.cosmic.agent.base")
local Child = require("cosmic.child")
local Clock = require("cosmic.clock")
local Fs = require("cosmic.fs")
local Paste = require("cmd.cosmic.agent.paste")
local Poll = require("cosmic.poll")
local Proc = require("cosmic.proc")
local Signal = require("cosmic.signal")

local record TermInput
  --- The terminal as a chat reads it.
  record Reader
    --- Whether standard input is a terminal (stty acts on it).
    tty: boolean
    --- The bytes read and not yet taken as an input.
    mut held: string
    --- The lines of a bracketed paste under way.
    mut pasting: mut {string}
    --- Why reading failed, where it did.
    mut lost?: string
  end
end

--- Sets the terminal's line mode: `mode` "-icanon" reads a byte at a time, "icanon" a line at a time again.
local function stty(r: TermInput.Reader, mode: string)
  local program, _ = Proc.find("stty")
  if not r.tty or program == nil then return end
  -- In a group of its own it would be a background job, stopped (SIGTTOU) as it sets the terminal.
  local _, _ = Child.run({ program, mode }, { timeout_ns = Clock.seconds(5), process_group = false })
end

--- Standard input as a chat reads it, raw ([`TermInput.raw`]).
function TermInput.open(): TermInput.Reader
  local r: TermInput.Reader = { tty = Proc.is_tty(Fs.stdin), held = "", pasting = {} }
  TermInput.raw(r, true)
  return r
end

--- Reads `r` a byte at a time with bracketed paste on (`on`), or a line at a time with it off, as a program run
--- in the terminal meanwhile expects.
function TermInput.raw(r: TermInput.Reader, on: boolean)
  local _, _ = Base.put(if on then "\27[?2004h" else "\27[?2004l" end)
  stty(r, if on then "-icanon" else "icanon" end)
end

--- Whether `r` holds bytes typed and not yet taken: a line the person is typing at a plain terminal.
function TermInput.typing(r: TermInput.Reader): boolean
  return r.held ~= "" or #r.pasting > 0
end

--- The next input of `r` ([`TermInput.split`]): a line, "\27" for Esc, nil at the end of input (the terminal
--- closed: with -icanon, Ctrl-D is a byte, not the end; or it failed: `r.lost` says why), or "" once `still` says to
--- stop waiting. It asks `still` about four times a second.
function TermInput.next(r: TermInput.Reader, still: function(): boolean): string?
  local quiet = false
  while true do
    local rest, input = TermInput.split(r.held, r.pasting, quiet)
    r.held = rest
    if input ~= nil then return input end
    if not still() then return "" end
    -- An Esc at the end may begin a paste mark split across reads: it counts once no more bytes come.
    local esc = r.held:sub(-1) == "\27"
    local ready, _ = Poll.readable(Fs.stdin, if esc then Clock.seconds(1) // 20 else Clock.seconds(1) // 4 end)
    if ready then
      local chunk, why = Fs.take(Fs.stdin, 4096)
      if chunk == nil then r.lost = "reading the terminal: " .. tostring(why) end
      if chunk == nil or chunk == "" then return nil end
      r.held = r.held .. chunk
      quiet = false
    else
      quiet = esc
    end
  end
end

--- Calls `each` with each signal that comes while `still` says so, looking every `tick_ns`. A caught signal stays
--- on its guard, failing each read and write of a child's streams, so each is taken on a guard of its own, closed
--- once it has one.
function TermInput.signals(each: function(signal: integer), still: function(): boolean, tick_ns: integer)
  local guard: Signal.Guard? = (Signal.guard())
  while still() do
    local g = guard
    if g == nil then break end
    local signal, _ = g:wait(tick_ns)
    if signal ~= nil then
      local _, _ = g:release()
      guard = (Signal.guard())
      each(signal)
    end
  end
  local g = guard
  if g ~= nil then local _, _ = g:release() end
end

--- The bytes left of `held`, the bytes typed so far, and the next input in them: a line (a bracketed paste, its lines in
--- `pasting` meanwhile, joined into one), "\27" for a lone Esc, or nil where `held` holds no whole one yet. An Esc
--- that ends `held` may begin a paste mark or a key whose bytes come in the next read: it is Esc only when `quiet`
--- says none came. Esc [ and Esc O begin keys and marks, not Esc.
---
---     local rest, line = TermInput.split("hi\nthere", {}, false)
---     assert(line == "hi" and rest == "there")
function TermInput.split(held: string, pasting: mut {string}, quiet: boolean): string, string?
  local rest = held
  while rest ~= "" do
    if rest:sub(1, 1) == "\27" then
      if #rest == 1 and not quiet then return rest, nil end
      local after = rest:sub(2, 2)
      if after ~= "[" and after ~= "O" then return rest:sub(2), "\27" end
    end
    local nl = rest:find("\n", 1, true)
    if nl == nil then return rest, nil end
    local typed = rest:sub(1, nl - 1):gsub("\r$", "")
    rest = rest:sub(nl + 1)
    local line = Paste.joined(pasting, typed)
    if line ~= nil and not line:match("^%s*$") then return rest, line end
  end
  return rest, nil
end

return TermInput
