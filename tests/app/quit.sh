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
# Its own settings and history too, never the user's.
export XDG_CONFIG_HOME="$bus/config" SHREW_STATE_DIR="$bus/state"
for _ in $(seq 50); do [[ -S $bus/bus ]] && break; sleep 0.1; done
"$shrew" >"$bus/log" 2>&1 & pid=$!
# Everything the bus started (portals, the accessibility bus) goes too: left behind, a portal whose bus is gone spins
# at 100% of a core.
cleanup() {
    kill $pid 2>/dev/null
    for other in $(pgrep -u "$(id -u)" .); do
        tr '\0' '\n' <"/proc/$other/environ" 2>/dev/null | grep -qF "DBUS_SESSION_BUS_ADDRESS=$DBUS_SESSION_BUS_ADDRESS" \
            && [[ $other != $$ ]] && kill "$other" 2>/dev/null
    done
    kill $daemon 2>/dev/null
    wait $daemon 2>/dev/null
    rm -rf "$bus"
}
trap cleanup EXIT
for _ in $(seq 100); do
    busctl --user status io.github.jc372.shrew >/dev/null 2>&1 && break
    kill -0 $pid 2>/dev/null || { echo "Shrew stopped before registering on D-Bus"; exit 1; }
    sleep 0.1
done
"$shrew" --running || { echo "--running says no with Shrew running"; exit 1; }
# A second launch with a page hands it to the running window (the tray's Configure and About) and exits.
timeout 10 "$shrew" --about || { echo "--about didn't reach the running Shrew"; exit 1; }
kill -0 $pid 2>/dev/null || { echo "Shrew stopped after --about"; exit 1; }
"$shrew" --quit || { echo "--quit failed with Shrew running"; exit 1; }
for _ in $(seq 50); do kill -0 $pid 2>/dev/null || break; sleep 0.1; done
if kill -0 $pid 2>/dev/null; then echo "Shrew still running after --quit"; exit 1; fi
wait $pid || { echo "Shrew exited with $?"; exit 1; }
"$shrew" --quit || { echo "--quit failed with nothing running"; exit 1; }
if "$shrew" --running; then echo "--running says yes after --quit"; exit 1; fi
# An upgrade stops Shrew with SIGTERM: it must exit normally, saving its settings, not die mid-write.
"$shrew" --page system >>"$bus/log" 2>&1 & pid=$!
for _ in $(seq 100); do busctl --user status io.github.jc372.shrew >/dev/null 2>&1 && break; sleep 0.1; done
kill -TERM $pid
wait $pid || { echo "Shrew exited with $? on SIGTERM"; exit 1; }
grep -q 'lastPage=\\"system\\"' "$XDG_CONFIG_HOME/jc372/Shrew Standalone.conf" || { echo "settings not saved on SIGTERM"; exit 1; }
echo "Exit Shrew verified."
