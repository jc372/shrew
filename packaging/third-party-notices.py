#!/usr/bin/env python3
"""Write THIRD-PARTY-NOTICES.md: the licenses of everything Shrew's packages include that isn't Shrew's own code.

The Rust collectors and core build the crates below into their programs, and MIT, Apache-2.0 and Zlib ask for their notices
to travel with the binaries. The core's crates are a subset of the collectors' (core/Cargo.lock), so the collectors' list
covers both. Run again whenever a Cargo.lock changes; `--check` fails if the file is out of date.
"""
import json
import subprocess
import sys
from pathlib import Path

root = Path(__file__).resolve().parents[1]
out = root / "THIRD-PARTY-NOTICES.md"
# For a crate offered under several licenses, Shrew takes the first of these it offers.
PREFERRED = ["MIT", "Zlib", "Apache-2.0", "Unlicense"]
LICENSE_FILES = {"MIT": ["LICENSE-MIT", "LICENSE-MIT.md", "LICENSE-MIT.txt", "LICENSE", "LICENSE.md", "COPYING"],
                 "Zlib": ["LICENSE-ZLIB", "LICENSE-ZLIB.md", "LICENSE-Zlib", "LICENSE", "LICENSE.md"],
                 "Apache-2.0": ["LICENSE-APACHE", "LICENSE-APACHE.md", "LICENSE"],
                 "Unlicense": ["UNLICENSE", "LICENSE"]}


def shipped_crates():
    """Crates compiled into the collectors: normal dependencies only, not build tools or test helpers."""
    data = json.loads(subprocess.run(
        ["cargo", "metadata", "--locked", "--format-version", "1", "--manifest-path", str(root / "collectors/Cargo.toml")],
        check=True, capture_output=True, text=True).stdout)
    packages = {package["id"]: package for package in data["packages"]}
    nodes = {node["id"]: node for node in data["resolve"]["nodes"]}
    seen, todo = set(), [data["resolve"]["root"]]
    while todo:
        for dep in nodes[todo.pop()]["deps"]:
            if any(kind["kind"] is None for kind in dep["dep_kinds"]) and dep["pkg"] not in seen:
                seen.add(dep["pkg"])
                todo.append(dep["pkg"])
    return sorted((packages[id] for id in seen), key=lambda package: package["name"])


def notice(package):
    offered = [part.strip(" ()") for part in package["license"].replace("/", " OR ").split(" OR ")]
    chosen = next(name for name in PREFERRED if name in offered)
    folder = Path(package["manifest_path"]).parent
    text = next((folder / name).read_text(errors="replace").strip() for name in LICENSE_FILES[chosen] if (folder / name).is_file())
    # A license joined with AND applies as well, whichever of the alternatives is chosen.
    extra = ""
    if " AND Unicode-3.0" in package["license"]:
        chosen += " and Unicode-3.0"
        extra = "\n```text\n" + (folder / "LICENSE-UNICODE").read_text(errors="replace").strip() + "\n```\n"
    return (f"### {package['name']} {package['version']}\n\n{package.get('repository') or ''}\n\n"
            f"Offered under {package['license']}; used under {chosen}.\n\n```text\n{text}\n```\n{extra}")


crates = shipped_crates()
document = f"""# Third-party notices

Shrew's own code is under the MIT license (`LICENSE`). Shrew also includes, or runs on, the work below.

## Qt

The window is built with [Qt](https://www.qt.io/) 6, used under the GNU Lesser General Public License v3
(LGPL-3.0-only). Linux packages use the system's Qt libraries, which come with their own license files and source.

## Fonts

Audiowide, Bangers, Fredoka, Press Start 2P and VT323 are bundled under the SIL Open Font License 1.1. Each font's
license and copyright are in `fonts/OFL-*.txt` next to it.

## Rust crates

{len(crates)} crates are compiled into the `sample` and `diskmap` programs. The `shrew` program includes some of them
through Shrew's core.

""" + "\n".join(notice(package) for package in crates)

if "--check" in sys.argv:
    if not out.is_file() or out.read_text() != document:
        sys.exit("THIRD-PARTY-NOTICES.md is out of date: run packaging/third-party-notices.py")
    print("THIRD-PARTY-NOTICES.md is up to date")
else:
    out.write_text(document)
    print(f"{out}: {len(crates)} crates")
