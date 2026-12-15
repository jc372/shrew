# Shrew
![Animated Shrew dashboard showing example CPU, memory, graphics, disk, network, and temperature readings](docs/shrew-overview.gif)

[Watch the 30-second demo](docs/shrew-demo.mp4). The demo uses example readings.

Shrew is a standalone Linux system monitor. It brings live CPU, memory, GPU,
storage, network, and sensor readings into one window. Browse running
processes, inspect hardware details, or open the disk map to see which folders
use space.

Shrew started as a dashboard in [Fixtures (formerly Widgets)](https://github.com/thinhammer/fixtures).
It works on GNOME, Hyprland, and other Linux desktops with Qt available, and
includes a live tray widget for Plasma 6.

## Free and open source

Shrew is free and open source under the MIT license, and it will stay that way: the app, its
collectors and the tray widget.

## Themes

![The Customize page with seven themes](docs/shrew-themes.png)

Open **Customize** to pick a world, or press Ctrl+T to flip through them. Burrow,
Night Drive, Arcade, Reef, Comic and Hacker each have their own scene, chart
style, lettering and shrew outfit. **My desktop** follows your desktop's colors.

The shrew runs as hard as your CPU does, naps when it's idle, and lets you know
when a sensor reaches its limit. Mix any background with any theme, or drag your
own picture onto the window. When the CPU stays busy, the scene turns red and the
shrew rages until things calm down.

Animations don't depend on the refresh setting. They slow down on battery and back off
if Shrew's window uses too much CPU.
Turn them off with **Customize → Moving animations**.

## Records and freeze log

Overview keeps today's records: busiest CPU, hottest sensor, and fastest download
and upload. Storage charts each drive's response time and lists stalls, drive
errors, and times the computer stopped without shutting down. Processes can show
disk, network and GPU use per app where the kernel and drivers report it. Network
use counts TCP connections of your own apps.

A banner tells you when heat is slowing down the CPU or GPU.

## Ping and Wi-Fi

Overview and Network show Wi-Fi signal, channel and link speed. Network can ping your router, Cloudflare or Google
10, 30 or 60 times, once a second. It never pings until you ask. The same page lists the
apps using your connection.

## Downloads

Get Shrew from the [latest release](https://github.com/thinhammer/shrew/releases/latest). Shrew is a native program
(C++ and Rust) built on Qt 6.8 or newer, the version in Debian 13; the packages bring in what it needs. Each package
includes the Plasma 6 tray widget.

Pick the file for your distribution and processor: `x86_64` (or `amd64`) for most PCs, `aarch64` (or `arm64`) for
ARM computers such as Snapdragon laptops. Download `SHA256SUMS` from the same release alongside your package and
verify it:

```sh
sha256sum --ignore-missing -c SHA256SUMS
```

Direct downloads for v0.2.4. [SHA256SUMS](https://github.com/thinhammer/shrew/releases/download/v0.2.4/SHA256SUMS).

| Distribution | x86-64 | ARM64 | Install command |
| --- | --- | --- | --- |
| Arch Linux and derivatives | [x86_64](https://github.com/thinhammer/shrew/releases/download/v0.2.4/shrew-0.2.4-1-x86_64.pkg.tar.zst) | [aarch64](https://github.com/thinhammer/shrew/releases/download/v0.2.4/shrew-0.2.4-1-aarch64.pkg.tar.zst) | `sudo pacman -U ./shrew-*.pkg.tar.zst` |
| Fedora 45 | [x86_64](https://github.com/thinhammer/shrew/releases/download/v0.2.4/shrew-0.2.4-1.x86_64.rpm) | [aarch64](https://github.com/thinhammer/shrew/releases/download/v0.2.4/shrew-0.2.4-1.aarch64.rpm) | `sudo dnf install ./shrew-*.rpm` |
| Debian 13 and Ubuntu 26.04 or newer | [amd64](https://github.com/thinhammer/shrew/releases/download/v0.2.4/shrew_0.2.4-1_amd64.deb) | [arm64](https://github.com/thinhammer/shrew/releases/download/v0.2.4/shrew_0.2.4-1_arm64.deb) | `sudo apt install ./shrew_*.deb` |
| Other Linux (Qt 6.8+) | [x86_64](https://github.com/thinhammer/shrew/releases/download/v0.2.4/shrew-0.2.4-x86_64.tar.gz) | [aarch64](https://github.com/thinhammer/shrew/releases/download/v0.2.4/shrew-0.2.4-aarch64.tar.gz) | [Portable archive instructions](#portable-archive) |

After installation, open Shrew from your app menu or run `shrew`.
See the [install and launch test results](docs/STATE.md#install-and-launch-tests)
for the machines and package formats tested. Version 0.1.2 and older were Python programs that needed PySide6.

### Portable archive

If the v0.2.3 portable launcher reports a Qt copy relocation error at startup, download v0.2.4 or newer and
extract it into a new directory.

You need Qt 6.8 or newer with Qt Quick Controls, Qt Quick Shapes and SVG support, and GNU coreutils. Use the Qt
Wayland plugin on Wayland. On Fedora, the Qt packages are `qt6-qtdeclarative`, `qt6-qtsvg` and `qt6-qtwayland`.
Shrew uses `busctl` to read extra battery and drive-health data when UPower and UDisks are available. Hardware
readings vary with the hardware, drivers, and the files readable by your user.

Extract the archive for your processor and run it as your regular user:

```sh
tar -xzf shrew-*-x86_64.tar.gz
./shrew-*-x86_64/bin/shrew
```

Keep the extracted folders together.

### Install from source

On Arch Linux, `./install.sh` builds a package from the checkout and installs it with pacman, replacing the
installed Shrew. Your settings and history are kept.

You need a C++20 compiler, CMake, Rust 1.85 or newer with Cargo, and Qt 6.8 or newer (Qt Quick, and Qt D-Bus on
Linux). On Debian 13 that is `g++ cmake cargo qt6-base-dev qt6-declarative-dev` plus the `qml6-module-*` packages
listed in `.github/workflows/test.yml`; on Arch, `gcc cmake rust qt6-base qt6-declarative qt6-svg`.

```sh
cmake -S . -B build -DBUILD_TESTING=OFF
cmake --build build -j8
build/shrew                                  # straight from the build folder, or install it:
cmake --install build --prefix ~/.local
~/.local/bin/shrew
```

Users of the packages need only Qt: Rust and the compiler are for building.

### Plasma 6 tray and desktop widget

Installing Shrew on Plasma 6 also installs its tray widget, and the system tray
turns it on the first time it sees it. You may need to log out and back in. To
hide it, right-click the tray arrow and open **Configure System Tray → Entries**.

The icon shows live CPU and memory use and highlights temperature alerts. Hover
for GPU and sensor readings, and click to open Shrew. The widget needs
Plasma5Support and `busctl`. For a user-prefix install, the prefix's `bin`
directory must be on Plasma's `PATH`. Other desktops ignore the widget files;
add `-DSHREW_WITH_PLASMA=OFF` when configuring to leave them out.

The same widget also goes on the desktop: right-click the desktop, choose
**Add or Manage Widgets**, and drag Shrew out. There it shows CPU, memory, GPU,
the hottest sensor, network, disk activity and battery, each with five minutes
of history, under a shrew that naps or runs with the CPU. Click a reading to
open that page in Shrew. **Configure** picks what each copy shows, so you can
add it more than once.

## Support and privacy

See the [technical overview](docs/TECHNICAL.md) for architecture, hardware coverage,
benchmarks, resource management and kernel diagnostics.

See [supported hardware and limitations](docs/SUPPORT.md),
[privacy and network access](docs/PRIVACY.md), and the
[comparison with other Linux monitors](docs/COMPARISON.md).
See [measured CPU and memory overhead](docs/PERFORMANCE.md) for the test conditions and results.

## Build and package

```sh
cmake -S . -B build -DBUILD_TESTING=ON
cmake --build build -j8
ctest --test-dir build --output-on-failure
cpack --config build/CPackConfig.cmake -B dist
```

The tests launch the real dashboard offscreen, check live readings, and run
desktop-entry and AppStream validation when those tools are installed.

The collectors have their own tests too, run by `ctest` through `cargo test`.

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
