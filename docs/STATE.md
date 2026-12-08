# State

As of: 2026-12-08

## Working

- Standalone Shrew 0.1.1 packages its Python launcher, Qt Quick dashboard,
  collectors, desktop entry, icon, and AppStream metadata. It has separate
  settings and runs without Plasma or the GNOME extension.
- Sources were extracted from Widgets main at `19ef627`, with the standalone
  launcher adapted from `gnome-port` at `be9a079`. Verified against Widgets
  main at `48cbd46` (Shrew widget 1.9.0). The collectors and shared UI
  components match; the dashboard has the standalone title and handles
  tab selection without resetting the open page when battery data arrives.

## Install and launch tests

| Environment | Shrew build | Install and launch result |
| --- | --- | --- |
| CachyOS x86-64 host, PySide6 6.12.0 | 0.1.1 at `92b7aae` | CMake user-prefix install and portable archive launched offscreen. Dashboard, desktop entry, and AppStream tests passed. |
| Arch Linux x86-64 QEMU guest, PySide6 6.12.0 | 0.1.1 at `92b7aae` | `pacman -U` installed the native package. The native and portable launchers and dashboard checks passed under Weston Wayland. |
| Debian sid x86-64 QEMU guest, PySide6 6.11.2 | 0.1.1 at `92b7aae` | APT installed the DEB. The native and portable launchers and dashboard checks passed under Weston Wayland. |
| Fedora 45 x86-64 QEMU guest, PySide6 6.11.2 | 0.1.1 at `92b7aae` | DNF installed the RPM. The native and portable launchers and dashboard checks passed under Weston Wayland. |
| ARM64 Zenbook, PySide6 6.12.0 | 0.1.1 | Offscreen dashboard tests verified saved view options, refresh interval, live memory, pause and resume, and a disk scan. The extracted archive launched offscreen. Desktop entry and AppStream validation passed. |
| Fedora 45 ARM64 QEMU guest, GNOME Shell 51.1 | 0.1.0 | Portable archive launched under GNOME Wayland with PySide6 6.11.2. |

The x86-64 VM checks verified live memory, restored settings, pause and
resume, and a disk scan for both native packages and the portable archive.
The Arch guest disk was expanded to fit the Qt dependencies. The Debian
smoke test used a QtCore event loop because QtTest is packaged separately.
App-menu launch and ARM64 native package installation remain unverified for
0.1.1.

## In flight

- Branch `themes` (2026-12-08) starts from `6e408b9`, the newest app code before the
  Plasma widget merge on `release/0.1.1`. It adds seven themes, live scenes, the running
  shrew, a side menu, and the Customize page. Checked offscreen on ARM64 with Vulkan and
  software rendering. Motion costs about 7-8% of one core, against 3-4% held still.
  Installed for the user on the ARM64 Zenbook and opened from its desktop entry under Plasma Wayland.
  Not yet tried on other machines.
- The bundled Plasma widget was reverted on `release/0.1.1` (`fb458dc`). The Widgets repo dropped its Shrew widget too.
- The first public release has a portable archive and native Arch, Fedora,
  and Debian packages. The packages use the distro's Python, PySide6,
  and Qt Quick. The portable archive uses the installed dependencies.

## Known problems

- Host process, GPU, disk, and sensor readings are hardware- and
  permissions-dependent.

## Next

- For the GitHub release, make the repository public, tag the release
  commit as `v0.1.1`, attach the archive, native packages, and `SHA256SUMS`, and verify the
  tagged AppStream screenshot URL.
