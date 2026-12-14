# Supported hardware and limitations

Shrew provides Linux release builds for x86-64 and ARM64. It needs Qt 6.8 or newer. The dashboard works on Wayland and X11. The bundled tray and desktop widgets require Plasma 6. See the [download table](../README.md#downloads) for package formats and the [install test notes](STATE.md#install-and-launch-tests) for tested environments.

| Feature | What to expect |
| --- | --- |
| CPU, memory, disks and interfaces | System counters come from the Linux kernel. Containers or restricted sessions may see only part of the host. |
| GPU, temperatures and fans | Metrics depend on driver and kernel interfaces and permissions. A detected graphics device may expose only some readings. Sensor labels depend on the hardware and driver. |
| Battery and drive health | Only exposed readings appear. UPower and UDisks can provide additional information when present. |
| Wi-Fi and per-app network | Wi-Fi details need the relevant driver and `iw`. The per-app connection view counts TCP sockets visible to the current user. It cannot attribute all traffic to apps. |
| Per-process disk and GPU activity | Visibility depends on process permissions, kernel counters and driver support. |
| Disk Map | Scans the selected directory as the current user. Inaccessible paths are skipped, and a scan that reaches its time limit can show partial results. |

Shrew's ordinary dashboard and collectors run as your regular user. Missing readings appear as unavailable. Install-time privileges are handled by your package manager.
