# Shrew — agent instructions

Shrew is a standalone Linux system monitor extracted from Widgets. Repo
`jc372/shrew`, owned by jc. Follow the shared AIShare rules in the user-level
context and read [project state](docs/STATE.md) before changing it.

## Build, run, test

    python3 src/shrew.py
    cmake -S . -B build -DBUILD_TESTING=ON
    ctest --test-dir build --output-on-failure
    cpack --config build/CPackConfig.cmake -B dist

## Project rules

- This repo is private for now (public 2026-12-08 to 2026-12-09) and may go public again, so treat it as public. In every clone, run `git config core.hooksPath .githooks` before the first push, and commit with
  a GitHub no-reply email. `.githooks/pre-push` stops personal emails, keys, private IPs and home paths. If it stops
  you, fix the commits. Use `--no-verify` only when jc agrees it's a false alarm. It can't read images: look at those yourself.
- Preserve the standalone app's ability to run outside Plasma and GNOME Shell.
- Treat missing hardware, UPower, UDisks, and vendor tools as unavailable
  readings. Keep collectors bounded and run them without elevated privileges.
- Widgets retains its own dashboard and collectors. Changes here do not
  modify its copies automatically.
- One install provides the app and its Plasma tray widget (`plasma/`). The widget only reads from and opens
  the app, through `shrew --panel`, which must not import Qt. The retired widget is the separate one in `jc372/widgets`.
- Scenes move only through `sceneClock` (20 fps; on battery still by default, the `motion` option `battery`, or 8 fps when set to on; stopped when hidden, paused, or turned off). Any motion keeps the display and GPU awake, which on the A16 can cost more than the window's own CPU.
  Its speed and the rage come from `pulse` in `shrew.py`, once a second, never from the refresh setting.
  `keep_budget` slows it when the window, without its collectors, uses over 6% of one core. A monitor must not top its own
  process list: measure the window and its collectors before and after adding anything that runs per sample or frame.
- Only the open page exists (`LazyPage`). Keep state a page must remember on `monitor`, and add saved choices to
  `OPTIONS` in `shrew.py`.
- Check digits stay distinct before adding a display font: Pixelify Sans made 5 look like 8.
- Test rage mode with fake readings, never real CPU load: full load has hard-reset jc's A16 laptop.
- AppStream, the desktop entry, the installed icon, and the Qt application
  must agree on `io.github.jc372.shrew`.

## Where things are

- `src/shrew.py` — application entry point and asynchronous sample dispatch.
- `src/ui/` — Qt Quick dashboard and components.
- `src/ui/Themes.js` — every theme's palette, font, chart style, scene and outfit.
- `src/ui/Backdrop.qml`, `src/ui/RunningShrew.qml` — animated scenes and the mascot.
- `src/fonts/` — bundled display fonts with their OFL licenses.
- `src/code/` — Linux data collectors and disk scanner.
- `data/` — launcher, icon, and AppStream metadata.
- `src/code/history.py` — records, drive stalls and the freeze log.
- `src/code/panel.py` — one tray reading.
- `tests/collectors.py` — parsers, with made-up input.
- `tests/smoke.py` — offscreen dashboard smoke test.
- `tests/themes.py` — contrast, fonts and QML warnings for every theme and page.

## Tools and settings

| Tool | Last used | Notes |
| --- | --- | --- |
| Python | 3.14.10 | Requires 3.13 or later. Debian stable (13) sets the minimum Python and PySide6 versions |
| Qt and PySide6 | 6.12 | Qt Quick Controls and SVG, plus Wayland platform support where needed |
| CMake | 4.5.1 | Configures tests, installation, and CPack archive |
| dpkg-deb / RPM | 1.23.11 / 6.0.1 | CPack `DEB` and `RPM` generators, with architecture-independent payloads |
| makepkg | 7.1.0 | CMake generates `build/PKGBUILD` for the local checkout, with `arch=('any')` |

CTest sets `QT_QPA_PLATFORM=offscreen`, `QT_QUICK_BACKEND=software`, and
`QT_FORCE_STDERR_LOGGING=1`. Set `Python3_EXECUTABLE` at configure time if
PySide6 is in a virtual environment. The launcher uses `python3` from PATH unless
`SHREW_PYTHON` is set at configure time.
