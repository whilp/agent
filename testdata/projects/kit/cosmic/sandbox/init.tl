--- A policy for a program held to nothing at all, and what it is built
--- from: plain typed records and pure functions. A [`Sandbox.Policy`]
--- names the paths a program reads, writes, runs and creates, the system
--- calls it makes, the environment it sees and the resources it spends;
--- what it does not name is refused. [`Child.start`] runs a child under
--- one (`Child.start(argv, { timeout_ns = limit, policy = p })`), and a policy is met or the
--- program does not start: there is no best-effort mode.
---
--- - [`Sandbox.union`] joins policies into one: it resolves profile grants,
---   joins the letters of a path, unions the lists, and refuses two values
---   for one `set_env` name or one limit.
--- - [`Sandbox.intersect`] is what stacked layers hold: only what each
---   allows. [`Sandbox.held`] is that for this process's restrictions.
--- - [`Sandbox.allows`] says whether a policy gives letters at a path.
--- - [`Sandbox.permits`] says whether a policy lets a program read, write,
---   run, create or remove a path by its real name ([`Sandbox.real`]), for
---   code that acts for a held program outside the sandbox.
--- - [`Sandbox.profile`] is what a named profile holds on this host:
---   "system", "programs" and "proc".
--- - [`Sandbox.loaders`] is what a program needs read and run to start.
--- - [`Sandbox.restrict`] holds the calling process, and what it starts,
---   to a policy for good.
--- - [`Sandbox.check`] says whether a policy's values are ones a policy
---   may hold.
---
--- A policy's JSON text, read and written, is [`cosmic.policy`]'s,
--- apart from this module so that a program that only runs a child under a
--- policy does not carry a JSON reader and a schema checker.
---
---     local policy = { grants = { { path = "data", letters = "r" } }, setup = { tmp = true } }
---     local merged = assert(Sandbox.union(policy, { grants = { { calls = "fork" } } }))
---     print(Sandbox.paths(merged)[1].path, Sandbox.calls(merged)[1]) -- data  fork
---
--- Nothing here raises on a policy's contents: a function that fails
--- returns `nil` and why, under the module's name.
---
--- This is the policy's data and the host paths it names. What holds a
--- program to it is [`Child.start`]'s, or [`Sandbox.restrict`]'s for the
--- running process: Landlock for the paths (the root of `isolate` file
--- alone, under the `nest` promise, which Landlock's refusal of mounts
local Failure = require("cosmic.failure")
local Fs = require("cosmic.fs")
local Proc = require("cosmic.proc")
local rules = require("cosmic.sandbox.policy")
local Seatbelt = require("cosmic.sandbox.seatbelt")
local Store = require("cosmic.store")
local String = require("cosmic.string")
local sys = require("cosmic.sys")
local type raw_process = require("cosmic.internal.process")
local raw = require("cosmic.internal.process")
--- under its name.
local function refuse(why: string): nil, Failure
