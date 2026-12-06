local Child = require("cosmic.child")

local function test_uncooked_clears_canonical_input_and_echo_on_linux_and_macos()
  -- Linux: the local flags are the fourth 32-bit word (ISIG 0x1, ICANON 0x2, ECHO 0x8, ECHONL 0x40).
  local linux = string.pack("<I4I4I4I4", 1, 2, 3, 0x1 | 0x2 | 0x8 | 0x40) .. string.rep("\0", 44)
  local raw = Child.uncooked(linux)!
  assert(#raw == 60 and string.unpack("<I4", raw, 13) == 0x1 and raw:sub(1, 12) == linux:sub(1, 12))
  assert(Child.uncooked(raw) == raw)
  -- macOS: the fourth 64-bit word (ISIG 0x80, ICANON 0x100, ECHO 0x8, ECHONL 0x10).
  local mac = string.pack("<I8I8I8I8", 1, 2, 3, 0x80 | 0x100 | 0x8 | 0x10) .. string.rep("\0", 40)
  local mac_raw = Child.uncooked(mac)!
  assert(#mac_raw == 72 and string.unpack("<I8", mac_raw, 25) == 0x80)
  assert(Child.uncooked("short") == nil)
end

local function test_unechoed_clears_echo_alone()
  local linux = string.pack("<I4I4I4I4", 1, 2, 3, 0x1 | 0x2 | 0x8 | 0x40) .. string.rep("\0", 44)
  local quiet = Child.unechoed(linux)!
  assert(string.unpack("<I4", quiet, 13) == 0x1 | 0x2 | 0x40)
  local mac = string.pack("<I8I8I8I8", 1, 2, 3, 0x80 | 0x100 | 0x8 | 0x10) .. string.rep("\0", 40)
  assert(string.unpack("<I8", Child.unechoed(mac)!, 25) == 0x80 | 0x100 | 0x10)
  assert(Child.unechoed("short") == nil)
end
