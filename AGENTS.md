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

- Preserve the standalone app's ability to run outside Plasma and GNOME Shell.
- Treat missing hardware, UPower, UDisks, and vendor tools as unavailable
  readings. Keep collectors bounded and run them without elevated privileges.
- Widgets retains its own dashboard and collectors. Changes here do not
  modify its copies automatically.
- AppStream, the desktop entry, the installed icon, and the Qt application
  must agree on `io.github.jc372.shrew`.

## Where things are

- `src/shrew.py` — application entry point and asynchronous sample dispatch.
- `src/ui/` — Qt Quick dashboard and components.
- `src/code/` — Linux data collectors and disk scanner.
- `data/` — launcher, icon, and AppStream metadata.
- `tests/smoke.py` — offscreen dashboard smoke test.

## Tools and settings

| Tool | Last used | Notes |
| --- | --- | --- |
| Python | 3.14.10 | Requires 3.11 or later |
| Qt and PySide6 | 6.12 | Qt Quick Controls and SVG, plus Wayland platform support where needed |
| CMake | 4.5.1 | Configures tests, installation, and CPack archive |
| Flatpak / flatpak-builder | 1.18.4 / 1.4.12 | Optional local preview, Freedesktop runtime 26.08 |

CTest sets `QT_QPA_PLATFORM=offscreen`, `QT_QUICK_BACKEND=software`, and
`QT_FORCE_STDERR_LOGGING=1`. Set `Python3_EXECUTABLE` at configure time if
PySide6 is in a virtual environment. The launcher uses `python3` from PATH.
