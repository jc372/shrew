#!/bin/bash
# The tray's menu: `shrew --about` (and --page) reach the running window over D-Bus, and `shrew --quit` closes it,
# doing nothing when none runs.
# It starts its own session bus, so it never touches a real Shrew. Services the bus starts (portals) get no output to
# hold open, or CTest would wait for them.
set -u
shrew=$1
bus=$(mktemp -d)
dbus-daemon --session --address="unix:path=$bus/bus" --nofork --nopidfile </dev/null >/dev/null 2>&1 & daemon=$!
export DBUS_SESSION_BUS_ADDRESS="unix:path=$bus/bus"
for _ in $(seq 50); do [[ -S $bus/bus ]] && break; sleep 0.1; done
"$shrew" >"$bus/log" 2>&1 & pid=$!
trap 'kill $pid $daemon 2>/dev/null; wait $daemon 2>/dev/null; rm -rf "$bus"' EXIT
for _ in $(seq 100); do
    busctl --user status io.github.jc372.shrew >/dev/null 2>&1 && break
    kill -0 $pid 2>/dev/null || { echo "Shrew stopped before registering on D-Bus"; exit 1; }
    sleep 0.1
done
# A second launch with a page hands it to the running window (the tray's Configure and About) and exits.
timeout 10 "$shrew" --about || { echo "--about didn't reach the running Shrew"; exit 1; }
kill -0 $pid 2>/dev/null || { echo "Shrew stopped after --about"; exit 1; }
"$shrew" --quit || { echo "--quit failed with Shrew running"; exit 1; }
for _ in $(seq 50); do kill -0 $pid 2>/dev/null || break; sleep 0.1; done
if kill -0 $pid 2>/dev/null; then echo "Shrew still running after --quit"; exit 1; fi
wait $pid || { echo "Shrew exited with $?"; exit 1; }
"$shrew" --quit || { echo "--quit failed with nothing running"; exit 1; }
echo "Exit Shrew verified."
