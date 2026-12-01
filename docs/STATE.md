# State

As of: 2026-11-30

## Working

- Standalone Shrew 0.1.0 packages its Python launcher, Qt Quick dashboard,
  collectors, desktop entry, icon, and AppStream metadata. It has separate
  settings and runs without Plasma or the GNOME extension.
- Sources were extracted from Widgets main at `19ef627`, with the standalone
  launcher adapted from `gnome-port` at `be9a079`. Widgets retains both copies.
- Offscreen tests on the ARM64 Zenbook passed with PySide6 6.12.0, including
  live memory data, pause and resume, refresh interval, and a disk scan.
  The desktop file and AppStream metadata passed validation.
- The archive launched on Fedora 45 ARM64 with GNOME Shell 51.1 on Wayland
  using the guest's PySide6 6.11.2.

## In flight

- The project is a standalone preview. The CPack archive assumes the system
  provides Python, PySide6, and Qt Quick.
- The [Flatpak preview](flatpak.md) built from the Flathub Freedesktop 26.08
  runtime, installed as a user Flatpak, and rendered under GNOME Wayland on
  Fedora ARM64 and KDE Plasma Wayland on CachyOS x86-64. The x86-64 build
  bundles the GSSAPI library required by its Qt wheel. No store submission
  was made.

## Known problems

- Host process, GPU, disk, and sensor readings are hardware- and
  permissions-dependent. The sandbox trial confirmed that host processes
  stay hidden and that host network and folder data require additional
  access. The VM has no physical battery, GPU telemetry, or thermal sensors.

## Next

- Choose the first public store or distribution channel and verify installation
  on a clean system for that channel. For Flathub, settle the reduced-mode
  or host-collector design before submission.
- Attach the development archive to a release once the repository is ready
  for public distribution. Add the public screenshot URL to AppStream then.
