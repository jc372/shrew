#!/bin/sh
# Build Shrew from this checkout and install it as an Arch Linux package, replacing the installed Shrew.
# The install closes a running Shrew (its settings are saved) and reloads Plasma's tray. Settings and history stay.
# makepkg asks for your password to install build dependencies and the package. Don't run this as root.
set -eu
cd "$(dirname "$0")"
if ! command -v makepkg >/dev/null 2>&1; then
    echo "install.sh needs makepkg (Arch Linux). On other systems, see \"Install from source\" in README.md." >&2
    exit 1
fi
rm -rf build
cmake -S . -B build -DBUILD_TESTING=OFF
cd build
makepkg -fsi
