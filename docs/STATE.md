# State

As of: 2026-11-30

## Working

- Standalone Shrew 0.1.1 packages its Python launcher, Qt Quick dashboard,
  collectors, desktop entry, icon, and AppStream metadata. It has separate
  settings and runs without Plasma or the GNOME extension.
- Sources were extracted from Widgets main at `19ef627`, with the standalone
  launcher adapted from `gnome-port` at `be9a079`. Verified against Widgets
  main at `48cbd46` (Shrew widget 1.9.0). The collectors and shared UI
  components match; the dashboard has the standalone title and handles
  tab selection without resetting the open page when battery data arrives.
- Offscreen tests on the ARM64 Zenbook passed with PySide6 6.12.0, including
  restored view options and refresh interval, live memory data, pause and
  resume, and a disk scan. The extracted 0.1.1 archive ran offscreen.
  The desktop file and AppStream metadata passed validation.
- The 0.1.0 archive launched on Fedora 45 ARM64 with GNOME Shell 51.1 on Wayland
  using the guest's PySide6 6.11.2.

## In flight

- The first public release has a portable archive and native Arch, Fedora,
  and Debian packages. The packages use the distro's Python, PySide6,
  and Qt Quick. The portable archive uses the installed dependencies.

## Known problems

- Host process, GPU, disk, and sensor readings are hardware- and
  permissions-dependent. The separate Flatpak preview has reduced host
  visibility, including limited process, network, and filesystem readings.

## Next

- For the GitHub release, make the repository public, tag the release
  commit as `v0.1.1`, attach the archive, native packages, and `SHA256SUMS`, and verify the
  tagged AppStream screenshot URL.
