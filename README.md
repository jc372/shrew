# Shrew
![Shrew dashboard showing example CPU, memory, graphics, disk, network, and temperature readings](docs/shrew-overview.png)

Shrew is a standalone Linux system monitor. It brings live CPU, memory, GPU,
storage, network, and sensor readings into one window. Browse running
processes, inspect hardware details, or open the disk map to see which folders
use space.

Shrew started as a dashboard in [Widgets](https://github.com/jc372/widgets).
It works on GNOME, Hyprland, and other Linux desktops with Qt available, and
includes a live tray widget for Plasma 6.

## Themes

![The Customize page with seven themes](docs/shrew-themes.png)

Open **Customize** to pick a world, or press Ctrl+T to flip through them. Burrow,
Night Drive, Arcade, Reef, Comic and Hacker each have their own scene, chart
style, lettering and shrew outfit. **My desktop** follows your desktop's colors.

The shrew runs as hard as your CPU does, naps when it's idle, and lets you know
when a sensor reaches its limit. Mix any background with any theme, or drag your
own picture onto the window. When the CPU stays busy, the scene turns red and the
shrew rages until things calm down.

Animations slow down on battery and back off if Shrew itself uses too much CPU.
Turn them off with **Customize → Moving animations**.

## Records and freeze log

Overview keeps today's records: busiest CPU, hottest sensor, and fastest download
and upload. Storage charts each drive's response time and lists stalls, drive
errors, and times the computer stopped without shutting down. Processes can show
disk, network and GPU use per app where the kernel and drivers report it. Network
use counts TCP connections of your own apps.

A banner tells you when heat is slowing down the CPU or GPU.

## Ping, Wi-Fi and games

The Network page shows Wi-Fi signal and can ping your router, Cloudflare or Google
10, 30 or 60 times, once a second. It never pings until you ask. The same page lists the
apps using your connection.

The Games page shows frame rate, 1% lows and stutter. Install
[MangoHud](https://github.com/flightlessmango/MangoHud), then set a game's Steam
launch options to:

```
shrew --game %command%
```

For other games, put `shrew --game` in front of the command. Without MangoHud the
game starts normally. Flatpak Steam can't run this command.

Themes and the features in these two sections are in development builds after 0.1.1.

## Downloads

The published [v0.1.1 release](https://github.com/jc372/shrew/releases/tag/v0.1.1)
contains the standalone app. To try the Plasma widget, build Shrew from this
checkout using the [source install](#install-from-source).

The same package files can be used on ARM64 and x86-64 where the required
Python and Qt packages are available. Download
[SHA256SUMS](https://github.com/jc372/shrew/releases/download/v0.1.1/SHA256SUMS)
alongside your package and verify it:

```sh
sha256sum --ignore-missing -c SHA256SUMS
```

| Distribution | Download | Install command |
| --- | --- | --- |
| Arch Linux and derivatives | [Arch package](https://github.com/jc372/shrew/releases/download/v0.1.1/shrew-0.1.1-1-any.pkg.tar.zst) | `sudo pacman -U ./shrew-0.1.1-1-any.pkg.tar.zst` |
| Fedora with PySide6 6.11 or newer | [RPM](https://github.com/jc372/shrew/releases/download/v0.1.1/shrew-0.1.1-1.noarch.rpm) | `sudo dnf install ./shrew-0.1.1-1.noarch.rpm` |
| Debian unstable or a compatible distribution with PySide6 6.11 or newer | [DEB](https://github.com/jc372/shrew/releases/download/v0.1.1/shrew_0.1.1-1_all.deb) | `sudo apt install ./shrew_0.1.1-1_all.deb` |
| Linux with Python and Qt installed | [Portable archive](https://github.com/jc372/shrew/releases/download/v0.1.1/shrew-0.1.1.tar.gz) | See [portable archive instructions](#portable-archive). |

After installation, open Shrew from your app menu or run `shrew`.
See the [install and launch test results](docs/STATE.md#install-and-launch-tests)
for the machines and package formats tested.

### Portable archive

You need Python 3.11 or newer, PySide6 6.11 or newer with Qt Quick Controls
and SVG support, and GNU coreutils. Builds from this checkout also use
PySide6 QtDBus (the `python3-pyside6.qtdbus` package on Debian). Use the
Qt Wayland plugin on Wayland. On
Fedora, the Qt packages are `python3-pyside6` and `qt6-qtwayland`. Shrew
uses `busctl` to read extra battery and drive-health data when UPower and
UDisks are available. Hardware readings vary with the hardware, drivers, and
the files readable by your user.

Extract `shrew-0.1.1.tar.gz` and run it as your regular user.

```sh
tar -xzf shrew-0.1.1.tar.gz
./shrew-0.1.1/bin/shrew
```

Keep the extracted `bin/` and `share/` directories together.

### Install from source

Run from a checkout with `python3 src/shrew.py`, or use CMake to install it
with a desktop launcher for your user.

```sh
cmake -S . -B build -DBUILD_TESTING=OFF
cmake --install build --prefix ~/.local
~/.local/bin/shrew
```

If PySide6 lives in a virtual environment, add
`-DSHREW_PYTHON=/path/to/venv/bin/python` to the first command.

### Plasma 6 tray widget

Installing Shrew on Plasma 6 also installs its tray widget, and the system tray
turns it on the first time it sees it. You may need to log out and back in. To
hide it, right-click the tray arrow and open **Configure System Tray → Entries**.

The icon shows live CPU and memory use and highlights temperature alerts. Hover
for GPU and sensor readings, and click to open Shrew. The widget needs
Plasma5Support and `busctl`. For a user-prefix install, the prefix's `bin`
directory must be on Plasma's `PATH`. Other desktops ignore the widget files;
add `-DSHREW_WITH_PLASMA=OFF` when configuring to leave them out.

## Build and package

```sh
cmake -S . -B build -DBUILD_TESTING=ON
ctest --test-dir build --output-on-failure
cpack --config build/CPackConfig.cmake -B dist
```

The tests launch the real dashboard offscreen, check live readings, and run
desktop-entry and AppStream validation when those tools are installed.

If PySide6 is installed in a virtual environment, pass its Python executable
as `-DPython3_EXECUTABLE=/path/to/venv/bin/python` when configuring tests.

With `dpkg-deb` or `rpmbuild` installed, use the corresponding CPack
generator.

```sh
cpack --config "build/CPackConfig.cmake" -G DEB -B "dist"
cpack --config "build/CPackConfig.cmake" -G RPM -B "dist"
```

On Arch, install the build dependencies and use the PKGBUILD generated by CMake.

```sh
mkdir -p "dist"
(cd "build" && PKGDEST="$PWD/../dist" PKGEXT=.pkg.tar.zst makepkg)
```

## License

MIT. See [LICENSE](LICENSE). The display fonts in `src/fonts/` are under the SIL Open
Font License 1.1, with each font's license beside it.
