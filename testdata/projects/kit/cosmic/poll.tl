--- Tasks that wait on descriptors and time together: many functions
--- running in one thread, each running until it waits, while the others
--- run in turn -- the loop a server serves many connections on.
---
---     Poll.run(function()
---       local worker = Poll.spawn(function()
---         assert(Poll.readable(fd, Clock.seconds(5)))
---         print(sys.read(fd, 4096))
---       end)
---       assert(worker:join())
---     end)
---
--- [`Poll.run`] runs its function as the first task, and returns once every
--- task has ended. A task waits by calling `wait` (`readable` and
--- `writable` are calls to it) or a Task's `join`, each of which
--- returns true once what it waits for happens, or nil and a
--- [`Failure`] of kind "timeout" once its `timeout_ns` passes first, or of
--- kind "cancelled" once the task is cancelled; `ready` waits on
--- several descriptors at once, and returns what each had, as
--- [`sys.poll`] does, or nil and the same Failures; [`Clock.sleep`]
--- waits a span, failing "cancelled" too; a Task's `kill`
--- ends one outright, for a task that goes on after its waits fail.
--- `wait` and [`Clock.sleep`] go on where there is no task to wait in --
--- outside a run, in a coroutine of its own, in a finalizer -- holding
--- the thread until they return, so a module waits with
--- one call wherever it runs; the others raise there. In a `<close>`
--- handler of a task the run ends, `wait` raises too, and [`Clock.sleep`]
--- holds the thread, as a cleanup that must wait there does. Nothing else
--- here waits: a call that blocks the thread (a blocking read, a
--- SQLite query) holds every task until it returns. [`cosmic.http`]'s
--- requests wait through the run, as [`cosmic.net`]'s waits do.
---
--- An error a task raises ends [`Poll.run`] at once: every other task is
--- closed where it waits, its `<close>` variables closed, and `run`
--- raises the error -- a message with the task's stack beneath it,
--- which the run's own stack would not show. A task that must go on
--- after a failure catches it itself.

local Array = require("cosmic.array")
local Clock = require("cosmic.clock")
local errors = require("cosmic.internal.errors")
local Failure = require("cosmic.failure")
local sys = require("cosmic.sys")
local Waits = require("cosmic.internal.waits")
--- [`Poll.TIMEOUT`] and "cancelled" for [`Poll.CANCELLED`].
local function failure_of(why: string): Failure
--- `ok` and `why` from a wait in words, as a wait returns them.
local function answered(ok: boolean, why: string): (true) | (nil, Failure)
