# Flatpak preview

This preview builds the same Shrew app against the Freedesktop 26.08 runtime
from Flathub. The manifest uses the local checkout and checksum-pinned
PySide6 Essentials and Shiboken 6.12.0 wheels. It has been tested on ARM64.
The x86-64 wheel entries are included for a later build test.

With Flathub already configured as a per-user remote:

```sh
flatpak install --user flathub org.freedesktop.Platform//26.08 org.freedesktop.Sdk//26.08
mkdir -p dist
flatpak-builder --user --disable-rofiles-fuse --force-clean --repo=dist/flatpak-repo \
  dist/flatpak-build io.github.jc372.shrew.yml
flatpak install --user --no-deps --no-related ./dist/flatpak-repo io.github.jc372.shrew
flatpak run io.github.jc372.shrew
```

Disabling the optional FUSE cache was needed in the test VM. The explicit
local install skips an unrelated locale update after the required runtime
has been installed.

## What the sandbox exposes

Tested on Fedora 45 ARM64 with GNOME Shell 51.1, Flatpak 1.18.4, and
flatpak-builder 1.4.12. The Wayland window opened and plotted live data.
The native and sandboxed collectors were compared against the same guest.

| Reading | Result |
| --- | --- |
| CPU and memory | Same CPU counter count and total RAM as the native collector |
| Block devices and graphics | Both collectors found three block-counter records and one virtual GPU |
| Processes | A test process was visible natively and absent in the sandbox. The collector saw 240 processes natively and two in the sandbox during the probe |
| Network | Host interfaces were absent with the manifest permissions. A one-off `--share=network` test restored the interface readings |
| Disk map | A test directory in the user's home required an explicit read-only grant. The shipped manifest does not request host filesystem access |
| Operating system | Shrew identified the Flatpak runtime. The sandbox exposes the host's release file at `/run/host/os-release` |
| Battery and SMART | The runtime lacks `busctl`, which the current collectors use. The VM cannot validate physical battery, sensor, or GPU readings |

The one-off network and folder grants left the host test process hidden.
Before a submission, decide whether Shrew can offer a useful reduced mode
with clear labels, or whether it needs a separately installed host collector.
The store manifest would also need a pinned public source release, a public
screenshot, review of permissions, and an x86-64 test.
