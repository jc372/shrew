#!/usr/bin/env python3
"""Write cargo-sources.json for the Flatpak build from collectors/Cargo.lock.

flatpak-builder has no network while building, so it fetches every crate listed here beforehand, checked against the
lock file's checksums, and Cargo builds offline from that vendor folder. Run again whenever Cargo.lock changes.
"""
import json
import sys
import tomllib
from pathlib import Path

root = Path(__file__).resolve().parents[2]
lock = tomllib.loads((root / "collectors/Cargo.lock").read_text())
sources = []
for package in lock["package"]:
    if not package.get("source", "").startswith("registry+https://github.com/rust-lang/crates.io-index"):
        continue  # Shrew's own crate
    name, version, checksum = package["name"], package["version"], package["checksum"]
    folder = f"cargo/vendor/{name}-{version}"
    sources += [
        {"type": "archive", "archive-type": "tar-gzip", "url": f"https://static.crates.io/crates/{name}/{name}-{version}.crate",
         "sha256": checksum, "dest": folder},
        {"type": "inline", "contents": json.dumps({"package": checksum, "files": {}}), "dest": folder,
         "dest-filename": ".cargo-checksum.json"},
    ]
sources.append({"type": "inline", "dest": "cargo", "dest-filename": "config.toml", "contents":
                '[source.crates-io]\nreplace-with = "vendored-sources"\n\n'
                '[source.vendored-sources]\ndirectory = "cargo/vendor"\n\n[net]\noffline = true\n'})
out = Path(sys.argv[1]) if len(sys.argv) > 1 else root / "packaging/flatpak/cargo-sources.json"
out.write_text(json.dumps(sources, indent=2) + "\n")
print(f"{out}: {len(sources) // 2} crates")
