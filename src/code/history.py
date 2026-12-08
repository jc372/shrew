"""Remember records and drive stalls between samples.

The app and the tray each take short-lived samples, so the running state lives in a small file in the
runtime directory (memory, not disk). History reaches the disk only after a stall, or every five
minutes when something changed.
"""

import fcntl
import json
import os
from pathlib import Path
import re
import subprocess
import time

SYS = Path("/sys")
FLUSH_SECONDS = 300
KEPT_DAYS = 7
KEPT_EVENTS = 60


def folders():
    override = os.environ.get("SHREW_STATE_DIR")
    if override:
        return Path(override), Path(override)
    state = Path(os.environ.get("XDG_STATE_HOME") or Path.home() / ".local/state") / "shrew"
    runtime = os.environ.get("XDG_RUNTIME_DIR")
    return (Path(runtime) / "shrew" if runtime else state), state


def load(path):
    try:
        data = json.loads(path.read_text())
        return data if isinstance(data, dict) else {}
    except (OSError, ValueError):
        return {}


def save(path, data):
    path.parent.mkdir(parents=True, exist_ok=True)
    temporary = path.with_suffix(".new")
    temporary.write_text(json.dumps(data, separators=(",", ":")))
    temporary.replace(path)


def hidden_sensors():
    """Sensors hidden in the app, from its settings file."""
    config = Path(os.environ.get("XDG_CONFIG_HOME") or Path.home() / ".config") / "jc372/Shrew Standalone.conf"
    try:
        match = re.search(r"^hiddenSensors=(.*)$", config.read_text(), re.M)
        # QSettings wraps the JSON in an INI string: quotes and backslashes are escaped, and
        # non-ASCII characters arrive as JSON \u escapes.
        text = match[1].strip() if match else "[]"
        if text.startswith('"') and text.endswith('"'):
            text = text[1:-1]
        return json.loads(re.sub(r'\\(["\\])', r"\1", text))
    except (OSError, ValueError):
        return []


def solid_state(name):
    queue = SYS / "class/block" / name
    try:
        return (queue / "queue/rotational").read_text().strip() == "0" and (queue / "removable").read_text().strip() == "0"
    except OSError:
        return False


def drive_stall(name, now, old, seconds):
    """Longest credible wait in seconds if the drive stalled between two samples, else None."""
    reads, read_ms, writes, write_ms = (now[index] - old[index] for index in (3, 4, 5, 6))
    if min(reads, read_ms, writes, write_ms) < 0:
        return None
    if reads + writes == 0:
        # Requests were waiting at both samples and nothing finished in between.
        return seconds if now[7] > 0 and old[7] > 0 and seconds >= 1.5 else None
    # Hard disks and USB sticks queue writes for seconds in normal use, so only judge SSDs by them.
    waits = [read_ms / reads / 1000 if reads else 0, write_ms / writes / 1000 if writes and solid_state(name) else 0]
    return max(waits) if waits[0] >= 0.5 or waits[1] >= 1 else None


def observe(sample):
    """Update the history with a sample. Returns what the dashboard shows."""
    runtime, state = folders()
    try:
        runtime.mkdir(parents=True, exist_ok=True)
        with open(runtime / "lock", "w") as lock:
            fcntl.flock(lock, fcntl.LOCK_EX)
            return update(sample, runtime / "live.json", state / "history.json")
    except OSError:
        return {}


def update(sample, live_path, history_path):
    live = load(live_path)
    history = live.get("history") or load(history_path)
    history = {"since": history.get("since") or time.time(), "best": history.get("best") or {},
               "days": history.get("days") or {}, "events": history.get("events") or []}
    last = live.get("last")
    now = time.time()
    boot = Path("/proc/sys/kernel/random/boot_id").read_text().strip()
    seconds = sample["time"] - last["time"] if last and last["boot"] == boot else None
    if seconds is not None and 0 <= seconds < 0.8:
        # The app and the tray can sample moments apart; too short to measure a rate.
        return {"cpu": live.get("cpu"), **summary(history)}

    readings, stalled, fresh = {}, False, []
    net = {name: counters for name, counters in sample["net"].items() if (SYS / "class/net" / name / "device").exists()}
    if seconds is not None and seconds <= 60:
        total, idle = (sample["cpu"]["cpu"][index] - last["cpu"][index] for index in (0, 1))
        if total > 0 and idle >= 0:
            readings["cpu"] = max(0, 100 * (1 - idle / total))
        for key, index in (("download", 0), ("upload", 1)):
            change = [counters[index] - last["net"][name][index] for name, counters in net.items() if name in last["net"]]
            if change and min(change) >= 0:
                readings[key] = sum(change) / seconds
        for name in sample["physicalDisks"]:
            wait = drive_stall(name, sample["disks"][name], last["disks"][name], seconds) if name in last["disks"] else None
            if wait is None:
                continue
            stalled = True
            event = next((row for row in history["events"] if row["disk"] == name and now - row["end"] < 60), None)
            if event:
                event.update(end=now, wait=max(event["wait"], wait))
            else:
                history["events"].insert(0, {"disk": name, "start": now - min(wait, seconds), "end": now, "wait": wait})
    hidden = hidden_sensors()
    hottest = next((sensor for sensor in sample["temperatures"] if sensor["name"] not in hidden), None)
    if hottest:
        readings["temperature"] = hottest["value"]

    today = history["days"].setdefault(time.strftime("%Y-%m-%d"), {})
    dirty = bool(live.get("dirty"))
    for key, value in readings.items():
        record = {"value": value, "time": now, **({"note": hottest["name"]} if key == "temperature" else {})}
        if value > today.get(key, {}).get("value", -1):
            today[key] = record
            dirty = True
        best = history["best"].get(key, {}).get("value", -1)
        if value > best:
            # Worth a party only once there's an hour of history and a clear improvement.
            if key in ("download", "upload") and now - history["since"] > 3600 and value > max(best * 1.05, 1 << 20):
                fresh.append(key)
            history["best"][key] = record
            dirty = True
    for day in sorted(history["days"])[:-KEPT_DAYS]:
        del history["days"][day]
    del history["events"][KEPT_EVENTS:]

    flushed = live.get("flushed") or 0
    if stalled or (dirty and now - flushed >= FLUSH_SECONDS):
        save(history_path, history)
        flushed, dirty = now, False
    save(live_path, {"last": {"time": sample["time"], "boot": boot, "cpu": sample["cpu"]["cpu"], "net": net,
                              "disks": {name: sample["disks"][name] for name in sample["physicalDisks"]}},
                     "cpu": readings.get("cpu"), "history": history, "dirty": dirty, "flushed": flushed})
    return {"cpu": readings.get("cpu"), "fresh": fresh, **summary(history)}


def summary(history):
    return {"since": history["since"], "best": history["best"], "events": history["events"],
            "today": history["days"].get(time.strftime("%Y-%m-%d"), {})}


DRIVE_ERRORS = (r"nvme.*(I/O .*timeout|resetting controller|controller is down|abort|PCIe Bus Error)|I/O error, dev|"
                r"ata[0-9.]+: (exception|failed command|hard resetting)|critical (medium|target) error")
CLEAN_END = re.compile(r"Stopped target|Reached target .*(Shutdown|Power|Reboot)|Journal stopped|"
                       r"System is (rebooting|powering)|Unmounted |Deactivating swap")


def journal(*arguments):
    try:
        done = subprocess.run(["journalctl", "--no-pager", "-q", *arguments], text=True, errors="replace",
                              stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, timeout=3)
        return done.stdout
    except (OSError, subprocess.SubprocessError):
        return None


def drive_log():
    """Kernel drive errors from the last week, and recent boots that ended without a shutdown."""
    events = []
    errors = journal("-o", "json", "--output-fields=MESSAGE", "--since=-7d", "-n", "40", "--grep", DRIVE_ERRORS, "_TRANSPORT=kernel")
    for line in (errors or "").splitlines():
        try:
            row = json.loads(line)
            events.append({"kind": "error", "time": int(row["__REALTIME_TIMESTAMP"]) / 1e6, "text": str(row["MESSAGE"])})
        except (ValueError, KeyError):
            continue
    try:
        boots = json.loads(journal("--list-boots", "-o", "json") or "[]")
    except ValueError:
        boots = []
    for boot in [row for row in boots if row["index"] < 0][-8:]:
        ending = journal("-b", boot["boot_id"], "-n", "400", "-o", "cat", "_PID=1")
        # No lines from PID 1 means this user can't read the system journal, not a crash.
        if ending and not CLEAN_END.search(ending[-12000:]):
            events.append({"kind": "crash", "time": boot["last_entry"] / 1e6, "text": ""})
    return {"available": bool(boots), "events": sorted(events, key=lambda row: -row["time"])}
