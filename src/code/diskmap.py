"""Measure allocated space by immediate child without following symlinks or mounts."""

import json
import os
import re
import stat
import sys
import time
from pathlib import Path

SCAN_SECONDS = 5
MAX_ROWS = 250


def scan(folder):
    root = Path(folder or Path.home()).expanduser().resolve(strict=True)
    device = root.stat().st_dev
    mounts = set()
    with open("/proc/self/mountinfo", encoding="utf-8", errors="surrogateescape") as table:
        for line in table:
            target = line.split()[4]
            mounts.add(re.sub(r"\\([0-7]{3})", lambda match: os.fsdecode(bytes([int(match[1], 8)])), target))
    deadline = time.monotonic() + SCAN_SECONDS
    seen_links = set()
    skipped = 0
    partial = False

    def measure(info):
        if info.st_nlink > 1 and stat.S_ISREG(info.st_mode):
            if info.st_ino in seen_links:
                return 0
            seen_links.add(info.st_ino)
        return info.st_blocks * 512

    rows = []
    with os.scandir(root) as children:
        for child in children:
            if time.monotonic() >= deadline:
                partial = True
                break
            if child.path in mounts:
                continue
            try:
                info = child.stat(follow_symlinks=False)
            except OSError:
                skipped += 1
                continue
            if info.st_dev != device:
                continue
            is_dir = stat.S_ISDIR(info.st_mode)
            size = measure(info)
            pending = [child.path] if is_dir else []
            while pending and not partial:
                if time.monotonic() >= deadline:
                    partial = True
                    break
                try:
                    with os.scandir(pending.pop()) as entries:
                        for entry in entries:
                            if time.monotonic() >= deadline:
                                partial = True
                                break
                            if entry.path in mounts:
                                continue
                            try:
                                sub = entry.stat(follow_symlinks=False)
                            except OSError:
                                skipped += 1
                                continue
                            if sub.st_dev != device:
                                continue
                            size += measure(sub)
                            if stat.S_ISDIR(sub.st_mode):
                                pending.append(entry.path)
                except OSError:
                    skipped += 1
            rows.append({"name": child.name, "path": child.path, "bytes": size, "directory": is_dir})
            if partial:
                break

    rows.sort(key=lambda row: (-row["bytes"], row["name"]))
    return {
        "path": str(root), "parent": str(root.parent) if root != root.parent else "",
        "rows": rows[:MAX_ROWS], "partial": partial, "skipped": skipped,
        "total": sum(row["bytes"] for row in rows), "count": len(rows),
    }


if __name__ == "__main__":
    try:
        result = scan(sys.argv[1])
    except (OSError, RuntimeError, ValueError) as error:
        result = {"error": getattr(error, "strerror", None) or str(error)}
    print(json.dumps(result, separators=(",", ":")))
