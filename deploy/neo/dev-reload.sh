#!/bin/sh
# Reload serve on the checkout's own .tl files, with no release build.
#
#   deploy/neo/dev-reload.sh
#
# 1. Runs the checkout's tool once: it rebuilds itself where a .tl file changed
#    (about 5 to 10 s), while serve keeps running. A build the checker refuses
#    stops here with its findings, and nothing restarts.
# 2. Points the serve loop's /work/run/dev at that tool and asks it to reload:
#    serve waits for the turn to end (so run this as the turn's last step),
#    the loop starts the new tool, and the page reconnects.
# A start that fails drops /work/run/dev, and the loop runs the release `live`
# again (a "failed dev tool" line in /work/run/serve-loop.log). A change to the
# C core needs a boot, which this refuses (exit 3): make a release instead.
set -eu
cd "$(dirname "$0")/../.."
out=$(bin/cosmic-bootstrap --standalone build/paths.tl "$PWD")
tool=$out/bin/cosmic
[ -x "$tool" ] || { echo "dev-reload: no tool at $tool: boot first (bin/zig build boot)" >&2; exit 1; }
# `help` runs the self-rebuild check; `--version` does not.
COSMIC_AUTO_BOOT=0 "$tool" help >/dev/null
printf '%s\n' "$tool" > /work/run/dev.new && mv -f /work/run/dev.new /work/run/dev
touch /work/run/reload
echo "dev-reload: reloading on $tool"
