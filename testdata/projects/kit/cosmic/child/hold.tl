--- The checks and the parts of the hold of a start that [`cosmic.child`]'s `held_to` makes of a policy (its
--- `Sandbox` option): what a start may run and reach, the user it runs as, the cores it shares, the relay it holds,
--- and the scratch directory it is given. Use [`cosmic.child`]. Apart from it only to keep that module smaller.

local Codec = require("cosmic.codec")
local Fs = require("cosmic.fs")
local Hash = require("cosmic.hash")
local Proc = require("cosmic.proc")
local RelayConfig = require("cosmic.internal.relay_config")
local Rules = require("cosmic.sandbox")
local Seatbelt = require("cosmic.sandbox.seatbelt")
local sys = require("cosmic.sys")
local type raw_process = require("cosmic.internal.process")
local raw = require("cosmic.internal.process")

--- The unprivileged user and group a root caller's program runs as.
local record MappedUser
  uid: integer
  gid: integer
end

--- What a policy makes of a start.
local record Held
  --- The file to run.
  path: string
  --- The child's whole environment.
  env: mut {string:string}
  --- What spawn is handed to hold the child to it.
  sandbox: raw_process.Sandbox
  --- The temporary directory made for the child, "" for none: made by
  --- [`make_tmp`], the last step before the spawn.
  mut tmp: string
  --- Whether the policy asks for one: not under `isolate` file, whose
  --- /tmp is a tmpfs of the sandbox's own.
  wants_tmp: boolean
  --- The grants the core of a cosmic child holds itself to at boot, the
  --- policy's without the start's `rx` on that core ([`layer_text`]), by
  --- the names the root binds them at under `isolate` file; nil for a host
  --- program, and under `nest`.
  layer?: mut {raw_process.Grant}
-- TODO: let a policy say how large its /tmp is (a field beside `limits`),
