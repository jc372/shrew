# Flatpak preview

This preview builds the same Shrew app against the Freedesktop 26.08 runtime
from Flathub. The manifest uses the local checkout and checksum-pinned
PySide6 Essentials and Shiboken 6.12.0 wheels. The x86-64 wheel needs
`libgssapi_krb5.so.2`, so the manifest builds MIT Kerberos for x86-64.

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

| Environment | Build, install, and launch result |
| --- | --- |
| Fedora 45 ARM64 QEMU guest, GNOME Shell 51.1 | The original 0.1.0 preview built, installed, opened under Wayland, and plotted live data. Flatpak 1.18.4 and flatpak-builder 1.4.12. |
| CachyOS x86-64 host, KDE Plasma Wayland | The original manifest built and installed, then failed at startup because the x86-64 Qt wheel needed GSSAPI. With the Kerberos module, the 0.1.0 preview installed from both the local build repository and the exported `.flatpak` bundle. The dashboard launched and passed the live-memory, pause/resume, and disk-scan smoke checks with software rendering after each install. Flatpak 1.18.6 and flatpak-builder 1.4.12. |

The CachyOS test used an isolated user Flatpak installation and private
session bus. The test environment lacked FUSE and GPU device access, so
document-portal integration and hardware-accelerated rendering remain
unverified there.

The native and sandboxed collectors were compared on each system.

| Reading | Result |
| --- | --- |
| CPU and memory | CPU counter count and total RAM matched on both systems |
| Block devices and graphics | Counts matched on each system. Fedora reported three block-counter records and one virtual GPU. CachyOS reported four block-counter records, two GPU records, and matching temperature record counts |
| Processes | Fedora's host test process was absent in the sandbox. The collector saw 240 processes natively and two in the sandbox. On CachyOS, the already isolated native test shell reported three process records and the Flatpak reported one |
| Network | Host interfaces were absent with the manifest permissions on both systems. A one-off Fedora test with `--share=network` restored the interface readings |
| Disk map | Fedora needed an explicit read-only grant to inspect a home folder. On CachyOS, the sandbox-local scan passed and a file elsewhere in the user's home stayed hidden |
| Operating system | Shrew identified the Flatpak runtime. The sandbox exposes the host's release file at `/run/host/os-release` |
| Battery and SMART | Both sandbox probes lacked `busctl`, which the current collectors use. Physical battery and SMART readings remain unverified |

The one-off network and folder grants left the host test process hidden.
Before a submission, decide whether Shrew can offer a useful reduced mode
with clear labels, or whether it needs a separately installed host collector.
The store manifest would also need a pinned public source release, a public
screenshot, and review of permissions.
