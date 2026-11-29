#!/bin/sh
# Reload serve on the checkout's own .tl files, with no release build.
#
#   deploy/neo/dev-reload.sh          the fast way: overlay the changed files
#   deploy/neo/dev-reload.sh --full   rebuild the checkout's tool first
#
# Fast (about 1 s): `cosmic --overlay` compiles only the .tl files that differ
# from the checkout's built tool (build/overlay.tl), and serve starts on that
# tool with them loaded over its own modules. A syntax or type error the edit
# brings in stops here, and nothing restarts. A change the overlay cannot load
# (a module loaded before it, or the build itself) falls back to --full.
#
# Full (5 to 10 s, more for a big module): the tool rebuilds itself, while serve
# keeps running. A build the checker refuses stops here.
#
# Either way it then points /work/run/dev at the tool and asks the loop to
# reload: serve waits for the turn to end (so run this as the turn's last step),
# the loop starts the tool (with --overlay /work/run/overlay), and the page
# reconnects. A start that fails drops /work/run/dev and the loop runs the
# release `live` again ("failed dev tool" in /work/run/serve-loop.log). A change
# to the C core needs a boot, which this refuses (exit 3): make a release.
set -eu
cd "$(dirname "$0")/../.."
out=$(bin/cosmic-bootstrap --standalone build/paths.tl "$PWD")
tool=$out/bin/cosmic
overlay=/work/run/overlay
[ -x "$tool" ] || { echo "dev-reload: no tool at $tool: boot first (bin/zig build boot)" >&2; exit 1; }
full=${1:-}
if [ "$full" != "--full" ]; then
  said=$(COSMIC_AUTO_BOOT=0 "$tool" --overlay "$overlay" 2>&1) && status=0 || status=$?
  printf '%s\n' "$said" >&2
  if [ "$status" -eq 0 ] && printf '%s\n' "$said" | grep -q "not checked in full"; then
    # An error the compile could not be sure of, since it cannot see every module the file requires:
    # take it as real. FORCE=1 reloads anyway.
    [ "${FORCE:-}" = 1 ] || { echo "dev-reload: fix the errors above (or FORCE=1)" >&2; exit 4; }
  fi
  if [ "$status" -ne 0 ]; then
    printf '%s\n' "$said" | grep -q -e "cannot be loaded over" -e "build the tool instead" || exit "$status"
    echo "dev-reload: the overlay cannot carry this change; rebuilding the tool" >&2
    full=--full
  fi
fi
if [ "$full" = "--full" ]; then
  # `help` runs the self-rebuild check; `--version` does not.
  COSMIC_AUTO_BOOT=0 "$tool" help >/dev/null
fi
printf '%s\n' "$tool" > /work/run/dev.new && mv -f /work/run/dev.new /work/run/dev
touch /work/run/reload
echo "dev-reload: reloading on $tool"
