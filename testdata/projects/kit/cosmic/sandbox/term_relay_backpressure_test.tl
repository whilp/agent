--- The pty relay (cosmic/sandbox/term_relay.tl) while the caller's terminal takes no
--- output: a caller pty whose master nobody reads fills, and the relay
--- must go on serving signals and the program's exit, put the termios and
--- the terminal's blocking mode back, and end. The relay runs in this
--- process, on a pty pair of the test's making; the program signals this
--- process itself, as a user's kill would.

local Signal = require("cosmic.signal")
local Clock = require("cosmic.clock")
local Poll = require("cosmic.poll")
local Test = require("cosmic.test")
local TermRelay = require("cosmic.sandbox.term_relay")
local sys = require("cosmic.sys")

--- The system's own paths, which the program's shell is run from.
Test.policy{ env = { "TMPDIR" }, profiles = { "system" } }

--- A relay that waits on the terminal for longer than this has stopped
--- serving it (a run that is not stuck takes about a second, the stall of 1 s included).
local BOUND_MS <const> = 4000

--- Two termios states are the same terminal setting. A BSD kernel
--- (macOS) sets PENDIN in the local flags by itself as a terminal leaves
--- raw mode, so it is left out there, from the fourth 8-byte word.
local PENDIN <const> = 0x20000000
local function same(a: string, b: string): boolean
  if a == b then return true end
  if (assert(sys.uname())).sysname ~= "Darwin" or #a ~= #b or #a < 32 then return false end
  local function plain(state: string): string
    local flags = string.unpack("<I8", state, 25)
    return state:sub(1, 24) .. string.pack("<I8", flags & ~PENDIN) .. state:sub(33)
  end
  return plain(a) == plain(b)
end

local record Caller
  master: integer
  slave: integer
  before: string
end

local function caller_pty(): Caller
  -- TODO: run these on Linux workers too, once a test policy can grant a

local function finish(caller: Caller)

local function blocking(fd: integer): boolean
local function test_a_signal_is_served_while_the_terminal_takes_no_output()
local function test_a_program_that_ends_does_not_wait_for_a_terminal_that_takes_nothing()
local function test_a_non_blocking_terminal_is_left_non_blocking()
