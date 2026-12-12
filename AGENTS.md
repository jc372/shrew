# Shrew — agent instructions

Shrew is a standalone system monitor extracted from Widgets, written in C++, QML and Rust: free and MIT on Linux. Repo `jc372/shrew`, owned by jc. Follow the shared AIShare rules in the user-level
context and read [project state](docs/STATE.md) before changing it.


## Build, run, test

    cmake -S . -B build -DBUILD_TESTING=ON
    cmake --build build -j8
    build/shrew                    # runs from the source tree's src/ until installed
    ctest --test-dir build --output-on-failure
    cpack --config build/CPackConfig.cmake -B dist

Releases: set the version in `CMakeLists.txt` (and the two `Cargo.toml`s, then `cargo update -w`), add the release to
the AppStream file, and push a tag `vX.Y.Z`. `.github/workflows/release.yml` builds, installs and runs the Debian, Fedora
and portable packages for x86_64 and aarch64 and the Arch x86_64 package, and drafts the release; jc publishes it.
Arch's aarch64 package comes from an Arch ARM machine: `PKGEXT=.pkg.tar.zst makepkg -f` in the build directory (it needs `PKGBUILD` and `shrew.install` together), then
`gh release upload` it and its line in `SHA256SUMS`. The README links to the latest release, so it needs no change.

## Project rules

- This repo is private for now (public 2026-12-08 to 2026-12-09) and may go public again, so treat it as public,
  history included. Business plans, pricing, storefront and launch plans, competitors, legal, trademark and domain
  findings, and anything naming other private projects go in jc's private notes, never here, not even
  in a commit you later revert. In every clone, run `git config core.hooksPath .githooks` before the first push, and commit with
  a GitHub no-reply email. `.githooks/pre-push` stops personal emails, keys, private IPs and home paths. If it stops
  you, fix the commits. Use `--no-verify` only when jc agrees it's a false alarm. It can't read images: look at those yourself.
- Preserve the standalone app's ability to run outside Plasma and GNOME Shell.
- The window never reads hardware itself: it runs the collectors (`collectors/`, Rust), per
  [the collector contract](docs/COLLECTORS.md). Keep `src/app/` and the QML free of Linux-only calls, or guard them.
- Treat missing hardware, UPower, UDisks, and vendor tools as unavailable
  readings. Keep collectors bounded and run them without elevated privileges.
- Widgets retains its own dashboard and collectors. Changes here do not
  modify its copies automatically.
- One install provides the app and its Plasma tray widget (`plasma/`). The widget only reads from and opens
  the app, through `shrew --panel`, which must not start Qt's GUI: it finds the collectors and hands over to `sample --panel`. Its right-click "Exit Shrew" runs `shrew --quit`, which asks the running window to exit over D-Bus (`Quit` in `session.cpp`) without starting Qt's GUI. The retired widget is the separate one in `jc372/widgets`.
- Scenes move only through `sceneClock` (20 fps; on battery still by default, the `motion` option `battery`, or 8 fps when set to on; stopped when hidden, paused, or turned off). Any motion keeps the display and GPU awake, which on the A16 can cost more than the window's own CPU.
  Its speed and the rage come from `pulse` in `dashboard.cpp`, once a second, never from the refresh setting.
  Scenes run at 15 fps; on Overview only the big panel's scene moves, and the window's background holds still. `keepBudget` (`FrameBudget` in `core/src/budget.rs`) steps them through 15, 11, 7.5 and 5 fps when the window, without its collectors, uses more than its allowance: 6% of one core when the computer is idle, rising with the computer's CPU use to 50% at full load (jc, 2026-12-11), so the scenes never slow down when the computer is busy. It skips the first reading after a start or page change, needs two readings over in a row, keeps the fastest speed that fits, and stops only when 5 fps is far over. `QT_LOGGING_RULES="shrew.budget.info=true"` logs its readings. A monitor must not top its own
  process list: measure the window and its collectors before and after adding anything that runs per sample or frame.
- Only the open page exists (`LazyPage`). Keep state a page must remember on `monitor`, and add saved choices to
  `Options` in `dashboard.cpp`.
  Never rename or reformat a saved key: settings must survive every update. Migrate old keys on start, as
  `themeLooks` does, and leave them in place. Tests must never read or write the user's real settings: set
  `XDG_CONFIG_HOME` and `SHREW_STATE_DIR`.
- Graphics: Vulkan where a real GPU supports it, OpenGL otherwise, with a restart into OpenGL if Vulkan fails late
  (`graphics.cpp`, `main.cpp`), and the user's choice in About (`drawWith`). Never add a hard Vulkan dependency, Qt
  private headers, or require Vulkan headers to build.
- Tests that start a private session bus must stop every process on it when done: a portal left behind spins at
  100% of a core.
- Check digits stay distinct before adding a display font: Pixelify Sans made 5 look like 8.
- Test rage mode with fake readings, never real CPU load: full load has hard-reset jc's A16 laptop.
- Package installs, upgrades and removals run `packaging/refresh-session.sh` (closes a running Shrew, restarts Plasma's
  shell). Keep it POSIX sh, never failing the install, and wired into every package format in `CMakeLists.txt`.
- AppStream, the desktop entry, the installed icon, and the Qt application
  must agree on `io.github.jc372.shrew`.

## Where things are

- `core/` — Shrew's core in Rust (`shrew-core`): logic any window needs, with no UI toolkit and no hardware access.
  `readings.rs` turns a collector's sample into what the window shows (`Tracker::accept`); also the frame budget,
  mood, ping, router, battery, collector lookup and GPU choice. The Qt window links it as a static library through
  `ffi.rs` and `src/app/core.h`. Put new logic that isn't about Qt or drawing here, with unit tests.
- `src/app/` — the C++ application: `main.cpp` (start-up, `--panel`), `dashboard.cpp` (runs collectors, feeds the
  window), `platform.cpp` (files, collectors, ping, router), `session.cpp` (Linux D-Bus single instance).
- `src/ui/` — Qt Quick dashboard and components.
- `src/ui/Themes.js` — every theme's palette, font, chart style, scene and outfit.
- `src/ui/Backdrop.qml`, `src/ui/RunningShrew.qml` — animated scenes and the mascot.
- `src/fonts/` — bundled display fonts with their OFL licenses.
- `collectors/` — the Linux collectors in Rust: `sample` (every reading; `--panel` for the tray) and `diskmap`.
  `src/history.rs` keeps records, drive stalls and the freeze log. Unit tests are next to the code.
- `docs/COLLECTORS.md` — what any collector must print, for every operating system.
- `data/` — launcher, icon, and AppStream metadata.
- `tests/app/smoke.cpp` — offscreen dashboard smoke test.
- `tests/app/themes.cpp` — contrast, fonts and QML warnings for every theme and page.
- `tests/app/platform.cpp` — choosing a collector, ping output, the router.
- `TRADEMARKS.md`, `CONTRIBUTING.md` — the name and art, and how contributions are licensed.

## Tools and settings

| Tool | Last used | Notes |
| --- | --- | --- |
| C++ compiler | GCC 16.1 | C++20 |
| Qt | 6.12.1 | Qt 6.8 minimum (Debian 13): Gui, Qml, Quick, plus DBus on Linux and Test for the tests. No PySide6 |
| Rust | 1.100.1 | 1.85 minimum (Debian 13), set as `rust-version` so Cargo picks dependencies that build with it. `Cargo.lock` is committed in `collectors/` and `core/`; builds use `--locked`. The core's crates must stay a subset of the collectors' (licenses, Flatpak sources) |
| CMake | 4.5.1 | Configures the build, tests, installation, and CPack archive |
| dpkg-deb / RPM | 1.23.11 / 6.0.1 | CPack `DEB` and `RPM` generators. Packages are per architecture now |
| makepkg | 7.1.0 | CMake generates `build/PKGBUILD` for the local checkout, for `x86_64` and `aarch64` |
| Flatpak / flatpak-builder | 1.18.4 / 1.4.12 | Optional local preview (`docs/flatpak.md`), KDE runtime 6.10 with the Rust SDK extension |

CTest sets `QT_QPA_PLATFORM=offscreen`, `QT_QUICK_BACKEND=software`, and
`QT_FORCE_STDERR_LOGGING=1`. The app finds collectors in `SHREW_COLLECTORS`, then the installed `libexec/shrew`, then the
build's `cargo/release`. `SHREW_DATA_DIR` overrides where it finds `ui/` and `fonts/`. Cargo is found on PATH or in
`~/.cargo/bin`.
