--- Runs other programs and waits for them. [`Child.run`] runs one to its
--- end and returns a [`Child.Result`]: its exit `code` (or the `signal`
--- that ended it), `ok`, and the output it captured. [`Child.start`]
--- starts one and returns a handle to wait on or close. Each returns nil
--- and a [`Failure`] when the program cannot start. Each takes an argv and
--- runs the program with no shell, and options for the environment, the
--- directory, the descriptors and a timeout. A bare name in `argv[1]` is
--- not searched on PATH ([`Proc.find`] finds it), except under a
--- `policy` or a `sandbox`.
---
--- A child owns a new process group by default, and its Handle owns
--- that group: once a wait, a timeout, or a close returns, no
--- process of the group is left. Anything still running when the
--- child exits is sent SIGTERM, then SIGKILL, and on Linux this
--- process becomes a child subreaper the first time it starts a
--- group, so a descendant orphaned by the child's exit is reparented
--- here and reaped here too, even on a host whose PID 1 never reaps.
--- A descendant that leaves the group (`setsid`) leaves supervision
--- with it. Start a child with `process_group = false` for one meant
--- to outlive the call that started it. A child started with a
--- `sandbox` that unveils, or one the test runner confines, starts a
--- session, and so a group, of its own whatever `process_group` says, in
--- a pid namespace of its own that ends when it does: nothing it starts
--- outlives it there.
---
--- A child started with a [`cosmic.sandbox`] policy (`policy`) is held to
--- nothing but what the policy grants -- paths, system calls, environment,
--- resources -- or does not start.
---
--- Standard streams are inherited unless redirected: to a caller-owned
--- descriptor, to "null", or to "capture", which collects the stream in
--- memory -- the last `capture_limit` bytes of it -- into the Result.
--- `input` feeds bytes to stdin. Every captured stream and the input
--- are serviced by one `poll` loop while waiting, so neither side can
--- stall the other on a full pipe, and several handles can be waited on
--- together with [`Child.wait_any`]. Completion is the child's exit, never
--- end of file: a descendant that escaped the group and still holds a
--- captured pipe cannot hold up a wait.
---
--- A child started with [`Child.start`] keeps running if a signal ends this process, which then never closes
local Failure = require("cosmic.failure")
local Fs = require("cosmic.fs")
local Poll = require("cosmic.poll")
local Proc = require("cosmic.proc")
local RelayConfig = require("cosmic.internal.relay_config")
local RelayStart = require("cosmic.internal.relay_start")
local Innermost = require("cosmic.internal.innermost_guard")
local Signal = require("cosmic.signal")
local Rules = require("cosmic.sandbox")
local Tailnet = require("cosmic.sandbox.tailnet")
local type TsStatus = require("cosmic.tailscale.node")
local Seatbelt = require("cosmic.sandbox.seatbelt")
local Store = require("cosmic.store")
local sys = require("cosmic.sys")
local Stream = require("cosmic.stream")
local Clock = require("cosmic.clock")
local type raw_process = require("cosmic.internal.process")
local raw = require("cosmic.internal.process")
local Hold = require("cosmic.child.hold")
