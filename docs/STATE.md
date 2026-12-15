# State

As of: 2026-12-15

## Working

- Moved to thinhammer (2026-12-15, 0.2.6): the repo is `thinhammer/shrew`; old `jc372/shrew` links redirect. The
  update check (`checkForRelease` in `src/app/dashboard.cpp`) follows a redirect only when it stays on
  `https://api.github.com`, and aborts any other. Builds up to 0.2.5 don't follow redirects, so they no longer see new
  releases (the user accepted this: Shrew had not been published). Settings stay in `~/.config/jc372/`.

- NPU (2026-12-15, 0.2.5): `collectors/src/npu.rs` reports Qualcomm's Hexagon NPU (the `cdsp` remote processor) as
  `npus`: state, firmware, the hottest `nsphvx`/`nsphmx` sensors, whether `/dev/fastrpc-cdsp` opens for this user,
  whether libcdsprpc is installed, and, with `--npu-apps` (GPU page only), this user's processes holding it open
  (`cdsprpcd`-style daemons flagged `service`). No load: nothing unprivileged reports one. Overview has an NPU card;
  the GPU page is titled "GPU & NPU" when there is one, and keeps the key `gpu`. The core keeps its temperature
  history in `graphicsTrends` under the NPU's id. Checked on the A16 with llama.cpp running on the NPU (it lists
  `llama-bench`). Offscreen, 40 s, two runs each against 0.2.2 (measured before rebasing onto 0.2.4): Overview window
  5.9 and 6.1% against 5.8 and 5.6%, GPU page window 5.3 and 5.8% against 5.0 and 5.1%, GPU page collectors 2.0 and
  1.1% against 0.8 and 0.7% (the open-files scan, about 10 ms a sample).

- Desktop widget (2026-12-11): the Plasma widget, placed on the desktop (`formFactor` Planar), shows
  `plasma/contents/ui/DesktopView.qml`: tiles for CPU, memory, GPU, hottest sensor, network, disk and battery with
  five-minute sparklines (`Spark.qml`), and a still `RunningShrew` that poses per reading (no animation, so the GPU
  and display can sleep). It uses the same `shrew --panel` reading every 5 s (10 s on battery) as the tray icon;
  `--panel` now also carries byte counters, `time` and `battery`, and the widget turns counters into rates.
  Per-copy settings (`config/main.xml`: readings shown, mascot). Rendered offscreen on light and dark and loaded in
  plasmawindowed with no QML errors; not yet seen on a real desktop.
- Standalone Shrew 0.1.2 packages its Python launcher, Qt Quick dashboard,
  collectors, desktop entry, icon, and AppStream metadata. It has separate
  settings and runs without Plasma or the GNOME extension.
- Sources were extracted from Widgets main at `19ef627`, with the standalone
  launcher adapted from `gnome-port` at `be9a079`. Verified against Widgets
  main at `48cbd46` (Shrew widget 1.9.0). The collectors and shared UI
  components match; the dashboard has the standalone title and handles
  tab selection without resetting the open page when battery data arrives.

## Install and launch tests

For [v0.2.4](https://github.com/thinhammer/shrew/releases/tag/v0.2.4), all eight downloads matched the published
`SHA256SUMS`. The published x86-64 DEB and RPM upgraded v0.2.3 in local QEMU guests, returned panel data, and
launched offscreen as a regular user. GitHub Actions also installed and launched both packages on native ARM64
runners. [Release build](https://github.com/thinhammer/shrew/actions/runs/49356075028)

| Environment | Shrew build | Install and launch result |
| --- | --- | --- |
| Debian 13 x86-64 QEMU guest | 0.2.4 | APT upgrade, panel output and offscreen launch passed. The extracted portable archive also launched offscreen. |
| Fedora 45 x86-64 QEMU guest | 0.2.4 | DNF upgrade, panel output and offscreen launch passed. The extracted portable archive also launched offscreen. |
| Ubuntu Server 26.04.1 LTS x86-64 QEMU guest, Qt 6.10.2 | 0.2.4 | APT installed the published DEB in a fresh guest. The installed and portable builds both returned panel data and launched offscreen as a regular user. |
| Arch Linux x86-64 QEMU guest, Qt 6.12.1 | 0.2.4 | Built the proposed AUR recipe in the guest, then installed the archive with Pacman and checked panel output and offscreen launch. The published portable archive also launched offscreen. |
| CachyOS x86-64 host, Qt 6.12.1 | 0.2.4 | The published portable binary launched offscreen on the same system where v0.2.3 failed at startup with a Qt copy relocation error. |
| CachyOS x86-64 host, PySide6 6.12.0 | 0.1.1 at `92b7aae` | CMake user-prefix install and portable archive launched offscreen. Dashboard, desktop entry, and AppStream tests passed. |
| Arch Linux x86-64 QEMU guest, PySide6 6.12.0 | 0.1.1 at `92b7aae` | `pacman -U` installed the native package. The native and portable launchers and dashboard checks passed under Weston Wayland. |
| Debian sid x86-64 QEMU guest, PySide6 6.11.2 | 0.1.1 at `92b7aae` | APT installed the DEB. The native and portable launchers and dashboard checks passed under Weston Wayland. |
| Fedora 45 x86-64 QEMU guest, PySide6 6.11.2 | 0.1.1 at `92b7aae` | DNF installed the RPM. The native and portable launchers and dashboard checks passed under Weston Wayland. |
| ARM64 Zenbook, PySide6 6.12.0 | 0.1.1 | Offscreen dashboard tests verified saved view options, refresh interval, live memory, pause and resume, and a disk scan. The extracted archive launched offscreen. Desktop entry and AppStream validation passed. |
| Debian sid ARM64 container, PySide6 6.11.2 | 0.1.2 at `7dabe1f` | APT installed the DEB. It launched offscreen with only its required packages, and all four Python tests passed against the installed files. |
| Fedora 45 ARM64 container, PySide6 6.11.2 | 0.1.2 at `7dabe1f` | DNF installed the RPM. Same checks and result as Debian. |
| ARM64 Zenbook, PySide6 6.12.0 | 0.1.2 at `7dabe1f` | The extracted Arch package and portable archive have identical files and launched offscreen. `pacman -U` was not run. |
| Debian 13 (PySide6 6.8.2) and Ubuntu 26.04 (6.10.2) ARM64 containers | 0.1.2 after lowering PySide6 to 6.8 | APT installed the DEB. It launched offscreen with only its required packages, and all four Python tests passed. |
| Fedora 45 ARM64 QEMU guest, GNOME Shell 51.1 | 0.1.0 | Portable archive launched under GNOME Wayland with PySide6 6.11.2. |

The x86-64 VM checks verified live memory, restored settings, pause and
resume, and a disk scan for both native packages and the portable archive.
The Arch guest disk was expanded to fit the Qt dependencies. The Debian
smoke test used a QtCore event loop because QtTest is packaged separately.
App-menu launch and ARM64 native package installation remain unverified for
0.1.1.

## In flight

- Branch `rust-core` (2026-12-11): Shrew's core is a Rust crate, `core/` (`shrew-core`, MIT, no UI toolkit, no
  hardware access), linked into the window as a static library through a C interface (`core/src/ffi.rs`,
  `src/app/core.h`). It holds what any window needs, Qt or not: the frame budget, the shrew's mood, ping lines, the
  router from Linux's route table, the battery check, finding a collector, the Vulkan device choice, and the reading
  math that was `acceptSample` in the QML (CPU use, rates, drive waits, per-process CPU, disk, GPU and network, apps on
  the network, heat slowdowns, battery drain, the charts' history). The window hands the collector's raw output to
  `Tracker::accept` and the QML takes the result; what stays in the QML depends on the window (hidden sensors,
  translated labels, the screen), including `notePower`'s rows. Checked on the ARM64 Zenbook: all 9 CTest tests and
  16 core unit tests pass (the smoke test's app and slowdown checks moved to the core's tests), and on three real
  samples the core's results equal the old QML's in every field (497 processes). Window offscreen at 1 s refresh, 40 s,
  two runs each against `main`: Processes 2.43 and 2.90 CPU s against 2.38 and 2.55; Overview 1.00 and 1.11 against
  0.95 and 0.77; peak memory 92-106 MB against 91-109 MB, so no faster yet and within noise or slightly over.
  CMake builds the core with Cargo on every system; `SHREW_LINUX_COLLECTORS` (off on other systems) replaces
  swapping Cargo for a no-op, which would now leave the core unbuilt. `processCpuSeconds`, the Vulkan probe and everything that drives Qt stay C++. Not yet built in the Flatpak (the core's crates are a subset of the collectors', so its vendored sources
  cover them).
- Branch `power-detail` (merged to `main` 2026-12-10; not yet in a release): the Power page shows what keeps the hardware awake. "What's
  keeping it busy" lists the screen's brightness and refresh rate, each CPU cluster's average clock and time asleep,
  the GPU's time above its lowest clock, memory and cache clocks (devfreq), and network traffic, each from the
  difference between two samples. "Busiest apps" groups processes by name with CPU and GPU (DRM fdinfo) shares. Under
  the live draw, an average from the battery's own energy counter over up to 3 minutes (needs 60 s: the A16 counts
  in 12 mWh steps and can hold one for several seconds). No part's watts are shown, because nothing unprivileged
  measures them; only the battery's total is measured. The page asks `sample --power`, which lists processes
  with GPU time but skips the `ss` socket scan: 97 ms per sample on the A16, against 88 ms for `--quick` and
  123 ms for the Processes page (Python collectors; the Rust port's `--power` gives the same JSON). Measured offscreen with software rendering over 40 s at 2 s refresh: window 5.2%
  of a core on Power (4.6% on Overview), collectors 3.7% (Overview 3.2%, Processes 5.3%). Checked with live data
  on the ARM64 Zenbook under Arch Linux ARM, offscreen; not yet opened in a real window or on other machines.
- Same branch: on battery (the battery discharging) the sampling interval has its own setting, `batteryRefreshMs`,
  10 s by default, with a 10 s choice in the sidebar switch, which sets the interval for the power source in use.
  The app (`checkPower` in `dashboard.cpp`) reads the battery's sysfs status every 2 s and samples at once when it changes, so a charger brings the
  normal interval back without waiting out a slow sample. Measured on the A16: the installed 0.1.2 window on the Power
  page at 5 s used 4.3% of a core plus 3.2% for collectors; the branch at 10 s on battery, offscreen, 1.8% plus 1.4%.
  The Power page's two lists sit side by side, 8 fixed rows, numbers only, with an (i) for the explanation. Shrew is
  listed in Busiest apps like any other app (jc: if it's the busiest, say so). A QML property named `onBattery` never
  updates (QML reads on… as a handler), hence `batteryPowered`.
- Branch `themes` (merged to `main` 2026-12-08) started from `23a42af`, the newest app code before the
  Plasma widget merge on `release/0.1.1`. It added seven themes, live scenes, the running
  shrew, a side menu, and the Customize page. Checked offscreen on ARM64 with Vulkan and
  software rendering. `keep_budget` holds the window to about 6% of one core.
  Installed for the user on the ARM64 Zenbook and opened from its desktop entry under Plasma Wayland.
  Not yet tried on other machines.
- Records, drive response time and the freeze log use `history.py` (`collectors/src/history.rs` on `native-app`, same files). Live state is in `$XDG_RUNTIME_DIR/shrew`,
  saved history in `~/.local/state/shrew/history.json`.
- Minimized or fully hidden, Shrew drops its open page and scenes and samples every 5 s. The tray no longer keeps
  a Shrew process running. Measured 2026-12-08 on the A16: 180 MB open (was 288), 170 MB minimized, none for the tray.
- When CPU use averages 80% over six seconds, scenes turn red and the shrew rages until it drops below 65%.
- Customize's "Moving animations" has three choices: On, Still on battery (the default, merged 2026-12-11 from
  `still-on-battery`) and Off. Any motion keeps the display and GPU awake.
- Ping, Wi-Fi signal and per-app TCP use were added 2026-12-08 and checked live on the A16. The heat alert has not been
  checked on a computer that is really throttling, including Intel `xe`/`i915` and NVIDIA.
- A Games page (frame rates through MangoHud) was removed for now at jc's request. To bring it back, start from
  `src/code/games.py` and `data/shrew.in` in the commit "Add ping, Wi-Fi signal, per-app network, heat slowdown alert and
  a Games page". It was never tried with a real game.
- Tried 2026-12-08, not kept: `setPersistentGraphics(False)` plus `setPersistentSceneGraph(False)` to free graphics
  memory while minimized. No saving the first time, about 9 MB the second, and more memory while open.
- Scene speed (2026-12-11): the scenes stopped and restarted every minute or so, because redrawing the window costs
  more than the 6% budget at 20 fps. Measured on the A16 (Adreno X2-90, Night Drive, 1100x800, Overview): 10.6% of a
  core moving against 2.2% still with OpenGL, 7.3% against 1.9% with Vulkan; the System page 5.4% against 0.5%.
  Freezing the window background on Overview saved nothing: the cost is redrawing the whole window (about 200 draw
  batches a frame), not the scene's own items. `FrameBudget` now settles on one speed instead of flapping; offscreen it
  held 7 fps for 3 minutes. Then (jc): 15 fps, and on Overview only the big panel's scene moves. In a real window on
  Overview: about 4.3% of a core, full speed throughout. The allowance grows with the computer's CPU use, from 6% of one
  core idle to 50% at full load. With 13 busy processes (73% of the CPU) the window used about 2.5% against an allowance
  of 38% and never slowed; before, a start-up reading had slowed it to 11 fps for ten minutes. 50% load: full speed.
- Graphics (2026-12-11): on Linux Shrew draws with Vulkan when the system's Vulkan loader reports a real GPU
  (integrated first, so a laptop's NVIDIA card stays asleep; never lavapipe or a virtual GPU), else OpenGL as before.
  `graphics.cpp` checks through libvulkan loaded at run time, with no Vulkan headers or new dependencies. If Vulkan
  still fails when the window starts, Shrew saves `vulkanFailed` (its version) and restarts itself with OpenGL until
  the next update. `SHREW_GRAPHICS=opengl|vulkan` overrides; `QSG_RHI_BACKEND` is left to Qt;
  `QT_LOGGING_RULES="shrew.graphics.info=true"` logs the choice. On the A16 (turnip): Overview 6.2% of a core and
  149 MB against 7.3% and 181 MB with OpenGL. Checked here: Vulkan by default, OpenGL without a Vulkan driver, and
  the restart after a forced Vulkan failure. Not yet tried on Intel or NVIDIA.
- About and tray (2026-12-11): About shows the graphics in use (e.g. "Vulkan · Adreno (TM) X2-90") and a switch,
  Automatic | Vulkan | OpenGL (setting `drawWith`, used from the next start; "Restart Shrew" relaunches on About).
  Picking Vulkan asks the Vulkan loader again first and refuses with a note if no working driver is found; picking it
  after a failure forgets the failure so it is tried again. The tray's Exit now hides the tray icon too, until the
  Shrew window runs again (`shrew --running`, polled only while hidden) or the next login. Checked in a real window:
  each setting, and after a saved failure. Known flake: `dashboard-smoke` fails intermittently on the A16 waiting for
  a sample (line 113 or 69); it fails as often on cfea43a, so it predates this work. CI passes it. `tray-exit` used
  to leave an xdg-desktop-portal behind on every run, spinning at 100% of a core once its bus was gone; it now stops
  everything on its private bus.
- Slow sensors (2026-12-11): the `dashboard-smoke` flake was not the test. At 10:22 the A16's I2C bus to the ASUS
  EC failed (kernel: "GPI transfer failed: -5"), after which each asus_glymur_ec read took 1.5-4.6 s and every
  collector run 3-8 s. The collector now skips a slow chip for ten minutes (`slow.rs`): readings went from 3-8 s to
  5-35 ms (the first one about 1.6 s), and the smoke test passed 8 of 8 while the EC was still failing.
- Licensing (2026-12-11): `THIRD-PARTY-NOTICES.md` holds the licenses of the Rust crates built into the collectors
  (MIT, Zlib, Unicode-3.0), with Qt and the fonts. `packaging/third-party-notices.py` writes it from Cargo metadata;
  the `third-party-notices` test fails when it's out of date. Packages install it with `LICENSE`, and About's
  "Licenses" button opens it. Package metadata declares MIT AND OFL-1.1 AND Zlib.
- Each theme keeps its own outfit and background (2026-12-11): the `themeLooks` option, {theme: {outfit, wallpaper,
  wallpaperPicture}}. Customize's "Dress the shrew" shows the shrew in the current theme's scene wearing the choice,
  and each theme's card shows it as dressed. The old global `outfit`, `wallpaper` and `wallpaperPicture` become the
  current theme's on first start and stay in the file for older versions. Settings live in
  `~/.config/jc372/Shrew Standalone.conf` and history in `~/.local/state/shrew`, which packages never touch. Shrew
  saves its settings on SIGTERM, SIGINT and SIGHUP (an upgrade stops it with SIGTERM); `tray-exit` checks it.
- The tray icon's right-click menu (2026-12-11): "Configure Shrew…" and "About Shrew" open the app on Customize and
  on its About section (`shrew --page customize`, `shrew --about`; a running Shrew gets them over D-Bus as
  `OpenPage`), then "Exit Shrew" at the bottom. Plasma's own Configure entry is removed: its dialog only offered a
  keyboard shortcut and an About page, and the tray puts it below the widget's own items.
- "Exit Shrew": it runs `shrew --quit`, which calls `Quit` on the
  running Shrew's D-Bus service and returns at once when none runs. The tray icon itself stays, since it only runs
  the collectors. The `tray-exit` test checks it on a private session bus. Not yet clicked in a real Plasma panel.
- Installing, upgrading or removing a package (Arch, DEB, RPM) or a plain `cmake --install` runs
  `packaging/refresh-session.sh` (2026-12-11): it closes any Shrew still running, native or the Python 0.1.2, and
  restarts `plasma-plasmashell.service` for each logged-in user, so the tray drops the old widget instead of keeping
  it until the next login. Checked with stubbed commands for user and root runs and the upgrade cases where it must do
  nothing; the Arch package carries it as its install file. Not yet run by a real `pacman -U`.
- The tray widget ships with the app. `SHREW_WITH_PLASMA` is on by default, and
  `EnabledByDefault` lets Plasma's tray add Shrew itself the first time it sees it. (It was
  reverted on `release/0.1.1` and restored the same day, 2026-12-08.) The Widgets repo
  dropped its own Shrew widget.
- v0.2.4 fixes portable startup with Qt builds that reject copy relocations. Release CI checks the portable
  binaries for Qt copy relocations. Version 0.2.3 added the running kernel release and processor architecture at
  the top of the Kernel page.
- On ARM64, the offscreen
  widget started Shrew and returned live CPU and memory readings. App and
  widget activation reused the same process.
- GPU memory for Intel `xe` adapters comes from the driver's
  memory-region query on the render node, since `xe` has no VRAM files in
  sysfs. On the CachyOS desktop (two Arc B580s), both cards report used and
  total VRAM without elevated access, and the widget tooltip shows it. That
  desktop now runs the bundled widget from a CMake user-prefix install with
  `SHREW_WITH_PLASMA=ON`, in place of the Widgets Shrew plasmoid.

- Branch `native-app` merged to `main` 2026-12-11, with the Power page and battery-interval
  work from `power-detail` ported to Rust (`power_parts` in `collectors/src/power.rs`, `--power`) and C++
  (`checkPower`, `batteryDischarging`). Checked on the ARM64 Zenbook on battery: all 6 CTest tests and the Rust unit
  tests pass, and `sample --power --graphics` printed the same keys, clusters, buses, backlight and process GPU times
  as the Python collector. Python is gone from `main`; 0.1.2 remains the last Python release.
- The window finds its collectors through `SHREW_COLLECTORS` (`docs/COLLECTORS.md`) and stops hung collectors itself
  instead of using `timeout`, which not every system has. D-Bus is optional. Without D-Bus, a second launch opens a second
  window.

- Branch `native-app` (2026-12-09): the app is C++ (`src/app/`), with no PySide6. The QML is unchanged, and the
  Linux collectors are still Python. The C++ is a line-by-line port of `shrew.py`, and the smoke and theme tests were
  ported with it. Checked on the ARM64 Zenbook: all tests pass. Offscreen, two runs each over 10 s, against the
  Python app with the same collectors: memory 92 MB against 113-119 MB, CPU 0.27 s against 0.43-0.62 s, and
  `--version` in 56 ms against 89 ms. Not yet run in a real desktop session or installed as a package.
- Also on `native-app`: the Linux collectors are Rust (`collectors/`), so Shrew needs no Python. They are a port
  of the Python ones, function by function, and write the same history files. On the ARM64 Zenbook every mode
  (`--quick`, `--details --graphics`, `--track --apps --wifi`, `--system`, `--fans`, `--battery`, `--smart`,
  `--drive-log`, `--panel`, and `diskmap` on three folders) printed the same JSON as Python, apart from readings that
  change between runs. Per run, over 20 runs: the usual refresh 8.9 ms of CPU against 45.6 ms (31 ms against 67 ms
  wall); the processes page 45 ms against 82 ms; the tray reading 9.3 ms against 39 ms. Not yet checked on x86-64,
  NVIDIA (`nvidia-smi` parsing is unit-tested only), Intel xe, or a machine with ATA drives.
- The [Flatpak preview](flatpak.md) (branch `flatpak-preview`, merged 2026-12-11) now builds the native app on the
  KDE 6.10 runtime, with the collectors' crates fetched ahead and built offline. Not yet built with flatpak-builder.
  The Python preview built from the Freedesktop 26.08 runtime, installed as a user Flatpak and rendered under GNOME
  Wayland on ARM64 (2026-11-28). No store submission was made.

## Known problems

- Debian 13 is the minimum (jc, 2026-12-08): Python 3.13 and PySide6 6.8 for 0.1.2; Qt 6.8 for the C++ app on `native-app`, tested in CI. On 6.7 `ActionButton.click()` can't be
  invoked by the smoke test; 6.6 lacks `bottomRightRadius`. Older Qt also rejects names like `short` as QML variables.
- Host process, GPU, disk, and sensor readings are hardware- and
  permissions-dependent. The Flatpak sandbox trial confirmed that host processes
  stay hidden and that host network and folder data require additional access.

## Next

- Page builder in the free core: users make their own screens from cards (numbers, dials, bars, graphs, clocks, text
  and pictures) and export and import a small file without their pictures. Layouts must be data only, never QML or
  JavaScript, so a shared file can't run code.
- Handheld screens (Steam Deck 1280x800, Legion Go S 1920x1200): the same app, not a separate build. Checked offscreen
  2026-12-09: the layout fits 1280x800, and at 1.25x scale (1024x640 logical) it reflows to two columns and scrolls.
  Needed: a handheld mode (bigger text, chosen automatically under gamescope or on a small screen), controller and
  keyboard navigation (no QML item takes focus today, so the d-pad does nothing), fullscreen under gamescope, and
  packaging for SteamOS's read-only system (Flatpak, branch `flatpak-preview`). Under gamescope one app shows at a
  time, so Shrew is a screen to switch to, not one beside the game. Not yet run on a real Deck.
- Desktop widgets beyond the Plasma tray. Every widget shows the `sample --panel` reading and never reads hardware
  itself.

- Test the 0.1.2 native installs on their target distributions, including
  adding the widget to an interactive Plasma panel.
- Flatpak: build the native manifest, then choose between a reduced mode with clear labels and a separately
  installed host collector before any Flathub submission.
