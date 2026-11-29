#!/bin/sh
# Starts the page over the fake rpc child on a free port, runs the playtest, and stops it.
#   test/agent_ui/run.sh [screenshot dir]
set -eu
cd "$(dirname "$0")/../.."
port=${PORT:-8199}
log=$(mktemp)
FAKE_SPEED=${FAKE_SPEED:-3} bin/cosmic test/agent_ui/serve.tl "$port" 2>"$log" &
pid=$!
trap 'kill $pid 2>/dev/null; rm -f "$log"' EXIT
for _ in $(seq 1 240); do grep -q "serve: open" "$log" && break; sleep 0.5; done
url=$(grep -o 'http://[^ ]*' "$log" | head -1)
[ -n "$url" ] || { cat "$log"; exit 1; }
NODE_PATH=${NODE_PATH:-$(npm root -g)} node test/agent_ui/playtest.mjs "$url" "${1:-}"
