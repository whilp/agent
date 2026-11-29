#!/bin/sh
# Runs as user agent: keeps `cosmic agent serve` up, reloading on request
# and rolling back to the previous release when a release fails.
#
#   /work/releases/live      -> /work/releases/<sha>/cosmic   (what runs)
#   /work/releases/previous  -> /work/releases/<sha>/cosmic   (rollback target)
#   /work/run/reload         touch it to reload: the loop TERMs serve
#   /work/run/serve.pid      serve's pid
#   /work/run/serve-loop.log this loop's decisions
#   /work/run/login          the tailnet login serve signs in (one line)
#
# A rollback is taken once: if the release it went back to fails too
# before it has run 60 s, the loop keeps that one and retries it, waiting
# 30 s, then twice as long each time up to 5 min, rather than flip between
# two broken releases. A reload, or a run of 60 s or more, resets this.
#
# The agent asks for a reload with a file rather than a signal, so that
# it never has to find serve's pid.
set -u
umask 077
rel=/work/releases
live=$rel/live
prev=$rel/previous
run=/work/run
pidfile=$run/serve.pid
log=$run/serve-loop.log
starts=""
child=""
watcher=""
rolled=""
backoff=30

say() { printf '%s serve-loop: %s\n' "$(date -u +%FT%TZ)" "$*" | tee -a "$log" >&2; }

stop() {
  say "stopping (container stop)"
  [ -n "$watcher" ] && kill "$watcher" 2>/dev/null
  [ -n "$child" ] && kill -TERM "$child" 2>/dev/null && wait "$child"
  rm -f "$pidfile"
  exit 0
}
trap stop TERM INT

rollback() {
  cur=$(readlink "$live" || true)
  if [ -n "$rolled" ]; then
    say "$cur fails too, after a rollback; not flipping back: retrying it in $backoff s"
    sleep "$backoff" & wait $!  # so a container stop is not held for the whole wait
    backoff=$((backoff * 2)); [ "$backoff" -gt 300 ] && backoff=300
    return
  fi
  old=$(readlink "$prev" || true)
  if [ -z "$old" ] || [ "$old" = "$cur" ] || [ ! -x "$old" ]; then
    say "would roll back from $cur, but no usable previous release; retrying it in 30 s"
    sleep 30 & wait $!
    return
  fi
  ln -sfn "$old" "$live.new" && mv -f "$live.new" "$live"
  ln -sfn "$cur" "$prev.new" && mv -f "$prev.new" "$prev"
  say "rolled back: $cur -> $old (previous now $cur)"
  rolled=1
}

# Whether the checkout's own tool is what runs (see dev-reload.sh), and the way back to `live`.
dev_active() { [ -f "$run/dev" ] && [ -x "$(cat "$run/dev" 2>/dev/null)" ]; }
drop_dev() { say "dev tool failed: back to $(readlink "$live")"; rm -f "$run/dev"; }

# TERM serve when /work/run/reload appears.
watch_reload() {
  while :; do
    if [ -e "$run/reload" ]; then
      rm -f "$run/reload"
      p=$(cat "$pidfile" 2>/dev/null || true)
      if [ -n "$p" ]; then
        say "reload requested: TERM serve $p"
        kill -TERM "$p" 2>/dev/null
      fi
    fi
    sleep 0.2
  done
}

mkdir -p "$run"
rm -f "$run/reload"
watch_reload &
watcher=$!

cd /work/cosmic || exit 1
while :; do
  now=$(date +%s)
  recent=""
  for t in $starts; do [ $((now - t)) -lt 60 ] && recent="$recent $t"; done
  starts="$recent $now"
  if [ "$(echo $starts | wc -w)" -gt 3 ]; then
    say "more than 3 starts in 60 s"
    if dev_active; then drop_dev; else rollback; fi
    starts=""
  fi
  # Dev mode: $run/dev names the checkout's own tool (it rebuilds itself when
  # the .tl files changed); else the release `live`.
  prog=$live
  dev_active && prog=$(cat "$run/dev")
  say "starting $(dev_active && echo "dev $prog" || readlink "$live")"
  # Will chose --sandbox off here (2026-11-28): the Linux VM is the boundary.
  # Behind the container's own `tailscale serve` (node neo-cosmic), at a
  # unix socket: serve trusts Tailscale-User-Login only there.
  rm -f /run/cosmic/cosmic.sock
  # A dev tool runs with the checkout's changed .tl files laid over its own (build/overlay.tl); the
  # overlay is compiled again at each start, so a reload always runs what the checkout holds.
  over=""
  dev_active && over="--overlay $run/overlay"
  # shellcheck disable=SC2086
  COSMIC_AUTO_BOOT=0 "$prog" $over agent serve --commands --sandbox off --socket /run/cosmic/cosmic.sock \
    --assets /work/cosmic/cmd/cosmic/static/agent --login "$(cat "$run/login")" --origin https://neo-cosmic.taild731e.ts.net &
  child=$!
  began=$(date +%s)
  echo "$child" > "$pidfile"
  wait "$child"
  status=$?
  child=""
  rm -f "$pidfile"
  if [ $(($(date +%s) - began)) -ge 60 ]; then rolled=""; backoff=30; fi
  case $status in
    0|143) say "serve exited $status: reloading"; rolled=""; backoff=30 ;;
    *) if dev_active; then say "serve exited $status: failed dev tool"; drop_dev; else
         say "serve exited $status: failed release"; rollback; fi
       starts="" ;;
  esac
  sleep 0.2
done
