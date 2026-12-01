#!/bin/sh
# The self-edit loop end to end, timed: a prompt, the session edits line.tl, rebuilds the checkout's tool and asks to
# restart on it (Host.restart with a tool); the OK? line; Enter approves; serve restarts on the new release under
# deploy/neo/serve-loop.sh; the page shows the change. A stand-in for the Anthropic API answers the prompt with that
# snippet, so no key is needed. Prints each step's time since the prompt.
#   test/agent_ui/self_edit/run.sh [screenshot dir]
# MODE=overlay asks instead for a restart onto the checkout's changes, with no rebuild (Host.restart{overlay=true}):
# serve compiles the changed files and starts itself again in place on them.
# It edits cmd/cosmic/agent/web/line.tl and puts back the copy it took at the start.
set -eu
cd "$(dirname "$0")/../../.."
root=$PWD
here=$root/test/agent_ui/self_edit
work=$(mktemp -d)
port=${PORT:-8197}
api=${API_PORT:-9997}
mark="(v$(date +%s))"
mkdir -p "$work/run" "$work/releases" "$work/home"
cp cmd/cosmic/agent/web/line.tl "$work/line.tl"
# The build directory is the user's, so the session's rebuild is the checkout's own.
[ -d "$HOME/.cache" ] && ln -s "$HOME/.cache" "$work/home/.cache"
cleanup() {
  [ -f "$work/run/serve.pid" ] && kill "$(cat "$work/run/serve.pid")" 2>/dev/null || true
  [ -n "${loop:-}" ] && kill "$loop" 2>/dev/null || true
  [ -n "${fake:-}" ] && kill "$fake" 2>/dev/null || true
  cp "$work/line.tl" "$root/cmd/cosmic/agent/web/line.tl"
  [ -n "${KEEP:-}" ] && echo "kept $work" || rm -rf "$work"
}
trap cleanup EXIT
# The release that runs first: the checkout's tool as it is now.
out=$(bin/cosmic-bootstrap --standalone build/paths.tl "$root")
COSMIC_AUTO_BOOT=0 bin/cosmic help >/dev/null
mkdir -p "$work/releases/first" && cp "$out/bin/cosmic" "$work/releases/first/cosmic"
ln -s "$work/releases/first/cosmic" "$work/releases/live"
# The run call the stand-in model makes: what deploy/neo/CLAUDE.md tells the agent, after an edit. MARK is the change.
cat > "$work/snippet.tl" <<'SNIP'
local _ = Host.bash("sed -i -E 's/once the turns end( \\([a-z0-9]*\\))?\"/once the turns end MARK\"/' cmd/cosmic/agent/web/line.tl")
local built = Host.bash("bin/cosmic help >/dev/null && bin/cosmic-bootstrap --standalone build/paths.tl \"$PWD\"")
assert(built.ok, built.output)
Host.restart("the /restart row says MARK", { tool = built.output:match("(/%S+)%s*$")! .. "/bin/cosmic" })
SNIP
if [ "${MODE:-}" = overlay ]; then
  cat > "$work/snippet.tl" <<'SNIP'
local _ = Host.bash("sed -i -E 's/once the turns end( \\([a-z0-9]*\\))?\"/once the turns end MARK\"/' cmd/cosmic/agent/web/line.tl")
Host.restart("the /restart row says MARK", { overlay = true })
SNIP
fi
sed -i "s/MARK/$mark/g" "$work/snippet.tl"
SNIPPET=$work/snippet.tl node "$here/fake_anthropic.mjs" "$api" > "$work/fake.log" 2>&1 &
fake=$!
# The loop neo runs, at a port with a token instead of the tailnet socket.
sed -e "s#/work/cosmic#$root#g" -e "s#rel=/work/releases#rel=$work/releases#" -e "s#run=/work/run#run=$work/run#" \
  -e "s#--socket /run/cosmic/cosmic.sock#--port $port#" -e 's#--login "$(cat "$run/login")" --origin [^ ]*##' \
  -e 's#rm -f /run/cosmic/cosmic.sock##' deploy/neo/serve-loop.sh > "$work/serve-loop.sh"
HOME=$work/home ANTHROPIC_API_KEY=sk-stand-in ANTHROPIC_BASE_URL=http://127.0.0.1:$api sh "$work/serve-loop.sh" > "$work/loop.log" 2>&1 &
loop=$!
for _ in $(seq 1 100); do grep -q "serve: open" "$work/loop.log" && break; sleep 0.2; done
url=$(grep -o 'http://[^ ]*login[^ ]*' "$work/loop.log" | head -1)
[ -n "$url" ] || { cat "$work/loop.log"; exit 1; }
export NODE_PATH=${NODE_PATH:-$(npm root -g)}
SHOTS=${1:-$work} node "$here/loop.mjs" "$url" "$mark"
grep "serve-loop:" "$work/loop.log"
