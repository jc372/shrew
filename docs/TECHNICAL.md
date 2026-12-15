# Shrew technical overview

Shrew is a standalone Linux system monitor for x86-64 and ARM64. It combines live process and hardware readings with local history, storage diagnostics and optional Plasma widgets.

## Architecture and technology choices

| Layer | Role |
| --- | --- |
| C++ and Qt Quick/QML | C++ manages the window, sampling, settings and desktop integration. QML draws the dashboard, charts and themes. Qt provides the desktop UI across Wayland and X11. |
| Rust core | A statically linked library turns counter samples into rates, tracks recent readings and manages the animation budget. It has no Qt dependency. |
| Rust collectors | Short-lived programs read Linux interfaces such as `/proc` and `/sys` and return JSON. The dashboard requests the data needed for the open page. A missing, failed or timed-out collector leaves the reading unavailable. |
| Plasma integration | The optional tray and desktop widgets get readings through `shrew --panel`, which does not start the dashboard. |

On Linux, Shrew uses Vulkan when it finds a suitable GPU and falls back to OpenGL if Vulkan is unavailable or fails at startup. Versions up to 0.1.2 were written in Python with PySide6; from 0.2.0 Shrew is native C++ and Rust. See the [collector contract](COLLECTORS.md) and [build instructions](../README.md#build-and-package).

## Distributions and desktops

| Distribution | Release package |
| --- | --- |
| Arch Linux and derivatives, including Arch Linux ARM | Pacman package for x86-64 and ARM64 |
| Fedora 45 | RPM for x86-64 and ARM64 |
| Debian 13 and Ubuntu 26.04 or newer | DEB for amd64 and arm64 |
| Other Linux distributions with Qt 6.8 or newer | Portable archive for x86-64 and ARM64 |

The standalone dashboard can run on KDE Plasma, GNOME, Hyprland and other Qt-capable Linux desktops. The bundled tray and desktop widgets require Plasma 6. The [download table](../README.md#downloads) lists package links. The [install notes](STATE.md#install-and-launch-tests) record which environments were exercised and with which versions.

### Tested distributions

| Distribution | Environment | Shrew version | Checks |
| --- | --- | --- | --- |
| CachyOS | Physical x86-64 desktop | 0.2.4 native | Published portable archive launched offscreen with Qt 6.12.1. |
| Arch Linux ARM | Physical ARM64 Zenbook A16 | December 11 native development builds | Live readings, battery sampling and graphics startup. |
| Debian 13 and Fedora 45 | Local x86-64 QEMU guests | 0.2.4 native | DEB and RPM upgraded from 0.2.3, returned panel readings and launched offscreen. The portable archive also launched on both guests. |
| Ubuntu Server 26.04.1 LTS | Local x86-64 QEMU guest | 0.2.4 native | APT installed the published DEB in a fresh guest. The installed app and extracted portable archive both returned panel readings and launched offscreen with Qt 6.10.2. |
| Arch Linux | Local x86-64 QEMU guest | 0.2.4 native | Built the proposed AUR recipe from the tagged source, installed it with Pacman and checked panel output and offscreen launch. The published Arch package and portable archive also returned panel data. |
| Debian 13 and Fedora 45 | GitHub Actions containers on x86-64 and native ARM64 runners | 0.2.4 native | Packages built, installed and launched offscreen. |
| Arch Linux and Arch Linux ARM | GitHub Actions container on x86-64 and Arch Linux ARM chroot on a native ARM64 runner | 0.2.4 native | Pacman packages built, installed and launched offscreen. |

The [main release build](https://github.com/thinhammer/shrew/actions/runs/49356075028) and [Arch ARM build](https://github.com/thinhammer/shrew/actions/runs/49356411710) provide the v0.2.4 CI logs.

## Hardware coverage

| Hardware | What was exercised |
| --- | --- |
| Qualcomm Snapdragon ARM64 laptop, Adreno X2-90 | Arch Linux ARM testing on an ASUS Zenbook A16 covered live readings, battery sampling and graphics startup with Vulkan and OpenGL. |
| Intel Core Ultra 5 250K Plus and Intel Arc B580 | CPU and memory benchmarks ran on CachyOS x86-64. On a desktop with two Arc B580 cards, the `xe` collector reported used and total GPU memory for both without elevated privileges. |
| AMD Radeon | The Linux collector recognizes AMD GPUs and the `amdgpu` sensor driver. The Radeon readings in the launch demo are example data. A physical Ryzen or Radeon test is still outstanding in the documented test results. |

## CPU and memory benchmarks

### Intel CachyOS, December 14

These are medians from three Shrew 0.2.2 runs on the Intel CachyOS system above, with a two-second sampling interval and Qt running offscreen with software rendering.

| Open page | Window<br>(% of one core) | Collectors<br>(% of one core) | Total<br>(% of one core) | Total<br>(% of whole 18-core CPU) | Window memory (RSS) |
| --- | ---: | ---: | ---: | ---: | ---: |
| Overview | 4.00% | 0.53% | 4.53% | 0.25% | 101.4 MiB |
| Processes | 1.60% | 0.77% | 2.37% | 0.13% | 112.5 MiB |

**How to read the CPU columns:** "% of one core" is the scale `top` and `htop` use, where 100% means one CPU core fully busy. Opening Overview costs 4.53% of one core, which is 0.25% of this 18-core CPU as a whole (the scale most desktop system monitors show). This CPU has no hyperthreading, so each core is one logical CPU. RSS includes shared resident pages and measures the window process. Hardware acceleration, the desktop compositor, sampling frequency and the number of processes can change these results. See the [benchmark method and detailed results](PERFORMANCE.md).

### ASUS Zenbook A16, December 11

These measurements are from an earlier development build on the Snapdragon A16 with Adreno X2-90 graphics. The machine, build and rendering conditions differed from the Intel test above. Memory is shown in the original reported units.

| Overview renderer | CPU (% of one core) | Reported memory |
| --- | ---: | ---: |
| Vulkan | 6.2% | 149 MB |
| OpenGL | 7.3% | 181 MB |

Separate measurements from the same day show the cost of animating the Night Drive scene on Overview at 1100 × 800. [Development measurements](STATE.md#in-flight)

| Overview renderer | Moving (% of one core) | Still (% of one core) |
| --- | ---: | ---: |
| Vulkan | 7.3% | 1.9% |
| OpenGL | 10.6% | 2.2% |

### Notes on these numbers

- The Intel figures are from Shrew 0.2.2, not the current 0.2.4, and were measured with Qt's offscreen platform and software renderer rather than in a normal desktop session with GPU rendering. They show the app's own overhead under controlled conditions, not exactly what you will see on your desktop.
- The A16 figures came from an earlier development build under different conditions and are higher. The two sets are not directly comparable.
- RSS counts shared pages such as the Qt libraries, which other Qt apps already running also use, so it overstates the memory Shrew alone adds.
- Still to do: measure 0.2.4 in a normal desktop session on both the Intel desktop and the A16, with the same method.

## Battery and resource management

| Setting or condition | Default behavior |
| --- | --- |
| Sampling on external power | Every 2 seconds |
| Sampling while the battery is discharging | Every 10 seconds |
| Scene animation on external power | Starts at about 15 FPS |
| Scene animation on battery | Disabled. If explicitly enabled, it starts at about 8 FPS. |
| Reduced animation rates on external power | About 11, 7.5 and 5 FPS |
| Scene animation when the window is hidden or sampling is paused | Disabled |

The two sampling intervals can be set separately. Shrew measures the window’s own CPU use and slows moving scenes if it repeatedly exceeds an allowance that adjusts with overall CPU load. Motion can pause if the slowest rate still uses too much CPU. The frame rate adjusts independently of the sampling interval. The dashboard creates the open page on demand and collects expensive details only when needed.

## Kernel diagnostics and freeze detection

The Kernel page shows the running kernel release and CPU architecture. It groups readable kernel journal messages and shows alerts for events such as failed suspend or resume, storage errors, PCIe errors and unusually noisy log sources. For PCIe devices that expose error counters, Shrew uses these thresholds for the current boot.

| PCIe errors per device | Shrew behavior |
| --- | --- |
| 1–99 correctable errors | Informational |
| 100 or more correctable errors | Warning |
| Any uncorrectable error | Serious alert, including when correctable errors are also present |

These thresholds determine how Shrew displays alerts. Hardware health depends on the device, the error pattern and other symptoms.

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
