# Shrew technical overview

Shrew is a standalone Linux system monitor for x86-64 and ARM64. It combines live process and hardware readings with local history, storage diagnostics and optional Plasma widgets.

## Architecture and technology choices

| Layer | Role |
| --- | --- |
| C++ and Qt Quick/QML | C++ manages the window, sampling, settings and desktop integration. QML draws the dashboard, charts and themes. Qt provides the desktop UI across Wayland and X11. |
| Rust core | A statically linked library turns counter samples into rates, tracks recent readings and manages the animation budget. It has no Qt dependency. |
| Rust collectors | Short-lived programs read Linux interfaces such as `/proc` and `/sys` and return JSON. The dashboard requests the data needed for the open page. A missing, failed or timed-out collector leaves the reading unavailable. |
| Plasma integration | The optional tray and desktop widgets get readings through `shrew --panel`, which does not start the dashboard. |

The native release packages do not require Python. On Linux, Shrew can use Vulkan when it finds a suitable GPU and falls back to OpenGL when Vulkan is unavailable or fails at startup. See the [collector contract](COLLECTORS.md) and [build instructions](../README.md#build-and-package).

## Distributions and desktops

| Distribution | Release package |
| --- | --- |
| Arch Linux and derivatives, including Arch Linux ARM | Pacman package for x86-64 and ARM64 |
| Fedora 45 | RPM for x86-64 and ARM64 |
| Debian 13 and Ubuntu 26.04 or newer | DEB for amd64 and arm64 |
| Other Linux distributions with Qt 6.8 or newer | Portable archive for x86-64 and ARM64 |

The standalone dashboard can run on KDE Plasma, GNOME, Hyprland and other Qt-capable Linux desktops. The bundled tray and desktop widgets require Plasma 6. The [download table](../README.md#downloads) lists package links. The [install notes](STATE.md#install-and-launch-tests) record which environments were exercised and with which versions.

## Hardware coverage

| Hardware | What was exercised |
| --- | --- |
| Qualcomm Snapdragon ARM64 laptop, Adreno X2-90 | Arch Linux ARM testing on an ASUS Zenbook A16 covered live readings, battery sampling and graphics startup with Vulkan and OpenGL. |
| Intel Core Ultra 5 250K Plus and Intel Arc B580 | CPU and memory benchmarks ran on CachyOS x86-64. On a desktop with two Arc B580 cards, the `xe` collector reported used and total GPU memory for both without elevated privileges. |
| AMD Radeon | The Linux collector recognizes AMD GPUs and the `amdgpu` sensor driver. The Radeon readings in the launch demo are example data. A physical Ryzen or Radeon test is still outstanding in the documented test results. |

## CPU and memory benchmarks

These are medians from three Shrew 0.2.2 runs on the Intel CachyOS system above, with a two-second sampling interval and Qt running offscreen with software rendering.

| Open page | Window CPU | Collector CPU | Combined CPU | Window RSS |
| --- | ---: | ---: | ---: | ---: |
| Overview | 4.00% | 0.53% | 4.53% | 101.4 MiB |
| Processes | 1.60% | 0.77% | 2.37% | 112.5 MiB |

CPU percentages are shares of **one logical CPU**. RSS includes shared resident pages and measures the window process. Hardware acceleration, the desktop compositor, sampling frequency and the number of processes can change these results. See the [benchmark method and detailed results](PERFORMANCE.md).

## Battery and resource management

- The default sampling interval is two seconds on external power and ten seconds while the battery is discharging. Each interval can be set separately.
- Scenes stay still on battery by default. Users can enable motion on battery or disable it everywhere. Animation stops when the window is hidden or sampling is paused.
- When a scene is moving, Shrew measures the window’s own CPU use and reduces the animation frame rate if it repeatedly exceeds its budget. The budget adjusts with overall CPU load. On external power the scene runs at roughly 15, 11, 7.5 or 5 frames per second, and can pause if the slowest rate still uses too much CPU. The frame rate adjusts independently of the sampling interval.
- The dashboard creates the open page on demand and avoids collecting expensive details on pages that do not need them.

## Kernel diagnostics and freeze detection

The Kernel page shows the running kernel release and CPU architecture. It groups readable kernel journal messages and shows alerts for events such as failed suspend or resume, storage errors, PCIe errors and unusually noisy log sources. It also uses PCIe error counters exposed by Linux. A small number of correctable PCIe errors is displayed for information. Higher counts or uncorrectable errors receive more prominent alerts.

The collector looks for normal shutdown markers in the previous boot’s journal and can summarize warnings or errors recorded before an apparently unclean end. Separately, storage history records likely drive stalls inferred from changes in kernel I/O counters between samples. An unclean boot can follow a freeze, a crash or power loss. Journal evidence alone cannot distinguish those causes reliably, and an unreadable or missing previous journal leaves the outcome unknown.

## Privacy, permissions and network access

The dashboard and collectors run with the user’s existing permissions. Network rates come from local kernel counters, and per-app connection counts come from visible local TCP sockets. Disk Map reads directory entries and file metadata in the folder the user selects. Settings and reading history are stored locally. Shrew has no telemetry or account requirement.

The release indicator requests GitHub’s public latest-release endpoint once when the dashboard opens. GitHub receives the connection IP and a user agent with the Shrew version. Readings, files and logs stay local. Clicking an available version opens GitHub Releases in the browser. Ping traffic is sent only when the user starts a ping. See [privacy and network access](PRIVACY.md).

## Known limitations

- GPU, temperature, fan, battery and drive health coverage varies by hardware, driver and permissions. Optional tools and services such as `iw`, UPower and UDisks can provide additional readings.
- Per-app network activity counts visible TCP connections. It does not measure every app’s traffic, and UDP traffic is outside that view.
- Containers and restricted sessions can expose only part of the host. Journal diagnostics depend on retained logs and read access. Disk Map skips inaccessible paths and can return partial results when a scan reaches its time limit.
- The Power page reports measured battery draw when available. Its component and process activity readings help explain what is busy, while individual component wattage requires separate measurements.

See [supported hardware and limitations](SUPPORT.md) for details by feature.
