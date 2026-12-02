--- Fuzz properties for the signed-cookie store, which reads a token the
--- browser chose: no token that the store did not sign loads, none makes it
--- raise, and a token it signed loads back what it held.

local Fuzz = require("cosmic.fuzz")
local Session = require("cosmic.web.session")
local SessionCookie = require("cosmic.web.session.cookie")

local KEY <const> = "k3Jf9Lq0Zx7Rw2Ub8Tn5Vc1Hd6Ym4Ga0Pe7Sx2Wq9Ac"

local store = SessionCookie.store{ keys = { KEY } }

local function fuzz_an_arbitrary_token_never_loads_and_never_raises(): Fuzz.Target
  local good = assert(store:save("", { values = { user = "ada" }, created = 1, expires = 100 },
    { set = {}, removed = {} }, 1, "session"))
  return Fuzz.target({
    name = "session cookie token",
    gen = function(src: Fuzz.Source): string
      local kind = src:int(0, 3)
      if kind == 0 then return Fuzz.bytes(src, 60) end
      if kind == 1 then return Fuzz.mutate(src, good, 3) end
      return good
    end,
    requires = { "mac_bad", "mac_ok" },
    shares = { mac_bad = 0.2, mac_ok = 0.1 },
    check = function(input: string): boolean, string
      local got, why = store:load(input, 50, "session")
      if got == nil then
        return false, "a bad token is a failure of the store: " .. tostring(why)
      end
      if got == false then
        Fuzz.label("mac_bad")
        return true, ""
      end
      if input ~= good then return false, ("%q loaded as a session"):format(input) end
      Fuzz.label("mac_ok")
      return true, ""
    end,
  })
end

local function fuzz_what_the_store_signs_it_loads_back(): Fuzz.Target
