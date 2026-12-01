#!/bin/sh
# Browser-only checks of the page (keys, focus, scroll, layout, the theme in a real browser). What the server
# renders is tested by bin/cosmic test cmd/cosmic/agent/web/view_test.tl cmd/cosmic/agent/web/serve_test.tl; add that kind of check there.
# Starts the page over the fake rpc child on a free port, runs the playtest, and stops it.
#   test/agent_ui/run.sh [screenshot dir]
set -eu
cd "$(dirname "$0")/../.."
port=${PORT:-8199}
log=$(mktemp)
# The server runs again whenever it stops, so the playtest can restart it under an open page
# (it kills the serve process); the loop ends when the playtest is done.
( while [ ! -e "$log.done" ]; do FAKE_SESSIONS="$log.sessions" FAKE_SPEED=${FAKE_SPEED:-3} bin/cosmic test/agent_ui/serve.tl "$port" 2>>"$log" || true; done ) &
pid=$!
trap 'touch "$log.done"; pkill -f "test/agent_ui/serve.tl $port" 2>/dev/null; kill $pid 2>/dev/null; [ -n "${KEEP_LOG:-}" ] && cp "$log" "$KEEP_LOG"; rm -f "$log" "$log.done" "$log.sessions"' EXIT
for _ in $(seq 1 240); do grep -q "serve: open" "$log" && break; sleep 0.5; done
url=$(grep -o 'http://[^ ]*' "$log" | head -1)
[ -n "$url" ] || { cat "$log"; exit 1; }
export NODE_PATH=${NODE_PATH:-$(npm root -g)} SERVE_MATCH="test/agent_ui/serve.tl $port"
node test/agent_ui/playtest.mjs "$url" "${1:-}"
# the playtest may have restarted the server, which prints a new login URL
url=$(grep -o 'http://[^ ]*' "$log" | tail -1)
node test/agent_ui/mobile.mjs "$url" "${1:-}"
node test/agent_ui/boot.mjs "$url"
# A long log (FAKE_MANY prompts) on a server of its own: it comes a page at a time.
port2=$((port + 1))
log2=$(mktemp)
FAKE_MANY=400 bin/cosmic test/agent_ui/serve.tl "$port2" 2>>"$log2" &
pid2=$!
for _ in $(seq 1 240); do grep -q "serve: open" "$log2" && break; sleep 0.5; done
url2=$(grep -o 'http://[^ ]*' "$log2" | head -1)
node test/agent_ui/older.mjs "$url2" "${1:-}" || { kill $pid2; rm -f "$log2"; exit 1; }
kill $pid2; rm -f "$log2"
