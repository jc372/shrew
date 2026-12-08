"""Read frame rates from the MangoHud logs that `shrew --game` asks for."""

import os
from pathlib import Path
import re
import shutil
import time

WINDOW = 60  # seconds of play to show
TAIL = 2 << 20


def folder():
    # Under the home folder because Steam's container hides most of the runtime directory.
    return Path(os.environ.get("XDG_CACHE_HOME") or Path.home() / ".cache") / "shrew/games"


def frames(text):
    """(seconds, milliseconds per frame) for each complete line of a log's tail."""
    rows = []
    for line in text.splitlines():
        cells = line.split(",")
        if len(cells) < 16:
            continue
        try:
            fps, elapsed = float(cells[0]), int(cells[-1])
        except ValueError:  # headers
            continue
        if fps > 0:
            rows.append((elapsed / 1e9, 1000 / fps))
    return rows


def summary(rows):
    """What the last minute felt like. The 1% low averages the slowest 1% of frames."""
    end = rows[-1][0]
    rows = [row for row in rows if row[0] > end - WINDOW]
    times = sorted((row[1] for row in rows), reverse=True)
    slowest = times[:max(1, len(times) // 100)]
    seconds = {}
    for moment, frame in rows:
        seconds.setdefault(int(end - moment), []).append(frame)
    steps = [seconds[key] for key in sorted(seconds, reverse=True)]
    return {"fps": 1000 * len(steps[-1]) / sum(steps[-1]), "average": 1000 * len(times) / sum(times),
            "low": 1000 * len(slowest) / sum(slowest), "worst": times[0], "played": end,
            "rates": [1000 * len(step) / sum(step) for step in steps], "stutters": [max(step) for step in steps]}


def latest():
    result = {"installed": bool(shutil.which("mangohud")), "game": None}
    logs = []
    for path in folder().glob("*.csv"):
        try:
            if not path.name.endswith("_summary.csv"):
                logs.append((path.stat().st_mtime, path))
        except OSError:
            continue
    for modified, path in sorted(logs, reverse=True):
        try:
            with open(path, "rb") as log:
                log.seek(max(0, path.stat().st_size - TAIL))
                # The first line may start mid-number after the seek, and the last may be half written.
                lines = log.read().decode(errors="replace").split("\n")[1:-1]
        except OSError:
            continue
        rows = frames("\n".join(lines))
        if rows:
            name = re.sub(r"_\d{4}-\d\d-\d\d_\d\d-\d\d-\d\d\.csv$", "", path.name)
            result["game"] = {"name": re.sub(r"\.exe$", "", name, flags=re.I), "time": modified,
                              "active": time.time() - modified < 5, **summary(rows)}
            break
    return result
