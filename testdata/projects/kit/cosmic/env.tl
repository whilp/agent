--- The process's environment.

local sys = require("cosmic.sys")

local record Env
  --- The variables the tree itself reads, which [`Env.read`] takes by
  --- name so that a misspelt one is a checker error.
  enum Name
    --- "0" refuses a stale tool where it would boot.
    "COSMIC_AUTO_BOOT"
    --- The nonce of the session file a replaced `cosmic lsp` hands its successor.
    "COSMIC_LSP_HANDOFF"
    --- "0" turns the build's caches off.
    "COSMIC_BUILD_CACHE"
    --- Moves the build directory.
    "COSMIC_BUILD_HOME"
    --- Names the zig to run, over the pinned one.
    "COSMIC_ZIG"
    --- Where zig keeps its project cache.
    "COSMIC_ZIG_CACHE"
    --- The directory CI restored the project cache under.
    "COSMIC_ZIG_CACHE_SEED"
    --- Where zig keeps its global cache.
    "COSMIC_ZIG_GLOBAL_CACHE"
    --- The commit a perf run measures against.
    "COSMIC_PERF_BASELINE_COMMIT"
    --- The commit a perf run measures.
    "COSMIC_PERF_CANDIDATE_COMMIT"
    --- The tree root, outright.
    "COSMIC_TREE"
    --- The count of boots.
    "COSMIC_WEB_BOOT"
    --- "1" is development mode.
    "COSMIC_WEB_DEV"
    --- The roots clients trust by default.
    "COSMIC_CA_ROOTS"
    --- The lock's path, handed to a child that would take it.
    "COSMIC_REBUILD_LOCK_HANDED"
    --- "must" fails a test that cannot be confined.
    "COSMIC_SANDBOX"
-- TODO: type the table of [`Env.all`] by [`Env.Name`] once a child's environment is built from declared
