# Collectors

Shrew's window never reads the hardware itself. It runs a **collector**, a short-lived program that prints one JSON
object and exits. Linux's collectors are in `collectors/` (Rust). A collector for another system prints the same JSON, so the dashboard, themes and history work unchanged on every system.

## Finding the collector

The app looks in the folder named by `SHREW_COLLECTORS`, then in the installed `libexec/shrew`, then in the build's
`cargo/release`. For a collector called `sample` it runs, in this order:

1. `sample.py`, with `python3` (or `SHREW_PYTHON`), for trying a collector out without building it;
2. `sample.exe` or `sample`, a native program, run directly.

The same applies to `diskmap`. Shrew stops a collector that runs longer than 12 seconds and treats it as failed. A
missing collector also counts as failed, and the page shows that no reading is available.

## Rules for every collector

- Print exactly one JSON object on standard output and exit with status 0. Anything else counts as a failure.
- **Unknown is not zero.** Leave out a reading you can't get, or set it to `null`. Never print `0` for "don't know".
- Run without administrator or root rights. A reading that needs them is optional and appears only when it is
  available without asking.
- Finish well under a second for `sample --quick`. Never start a slow program on every sample.
- Units: bytes, seconds, degrees Celsius, watts, MHz and RPM. Counters (CPU time, network and disk bytes) are
  cumulative since boot; the dashboard works out rates.

## `sample`: the live reading

Arguments: `--quick` (no process list), `--details` (drive and network names and sizes), `--graphics` (GPUs),
`--process-gpu` (GPU use per process), `--npu-apps` (the processes with an NPU open, for the GPU page), `--power` (the Power page: processes with GPU use but no network connections,
plus `powerParts`), `--apps` (apps using the network), `--wifi`, and `--track` (add `history`).

The field names follow Linux's own today, so other systems fill in the same names.

| Field | Shape |
|---|---|
| `time` | Monotonic seconds, any start |
| `boot` | Optional. A string that changes at every boot (Linux reads `/proc/sys/kernel/random/boot_id`) |
| `ticksPerSecond` | Units of the `cpu` counters per second |
| `cpu` | `{"cpu": [total, idle], "cpu0": [total, idle], ...}`, cumulative counters for all cores, then each core |
| `cores` | `{"cpu0": MHz or null, ...}` |
| `mem` | Bytes. Uses `MemTotal`, `MemAvailable`, `MemFree`, `Cached`, `Buffers`, `SReclaimable`, `Shmem`, `SwapTotal`, `SwapFree` |
| `net` | `{"name": [received bytes, sent bytes]}` |
| `disks` | `{"name": [read bytes, written bytes, busy ms, reads, read ms, writes, write ms, waiting]}` |
| `physicalDisks` | Names in `disks` that are real drives |
| `diskInfo`, `networkInfo` | With `--details`: `{"name": {"model", "capacity"}}` and `{"name": {"state", "speed", ...}}`. Each adapter may add `receiveSpeed` and `sendSpeed` (Mbit/s), `errors` and `dropped` ([received, sent]), `kind` ("Ethernet", "Wi-Fi", "Mobile broadband", "Tunnel", "Loopback" or null), `description`, `mac`, `mtu`, `ipv4` and `ipv6` (lists of "address/prefix"), `routers`, `dns` (lists), and `dnsSuffix`. The Network page shows them when `ipv4` is there |
| `mounts` | With `--details`: the storage list |
| `temperatures`, `temperatureAlerts` | Sensors grouped for display, and any at their limit |
| `gpus` | One record per GPU: name, driver, load, memory used and total, temperature, clocks (each may be null) |
| `npus` | One record per neural processor (on Linux, Qualcomm's Hexagon NPU, the `cdsp` remote processor): `id`, `name`, `vendor`, `soc`, `state`, `firmware`, `temp`, `vectorTemp`, `matrixTemp` (°C, null when unknown), `device`, `access` (`ready`, `no access` or `missing`), `runtime` (FastRPC library installed), `apps` (`[{pid, name, service}]` with `--npu-apps`, else null). No load: the platform doesn't report one. Empty when there is none |
| `power`, `slowdown` | Power readings, and whether heat is slowing the CPU or GPU |
| `processes` | Empty with `--quick` |
| `powerParts` | With `--power`, else `null`: `clusters` (per CPU cluster: `cpus`, `residency` as [[MHz, ms], ...] since boot, `clock`, `idle` µs), `buses` (memory and cache clocks: `label`, `residency`, `clock`) and `backlight` (% or `null`). Counters are cumulative; the window compares two samples |
| `load`, `tasks`, `pressure` | Linux load average, task counts and pressure. Other systems may print `null` |
| `uptime`, `kernel`, `arch`, `model`, `profile` | Seconds, OS version, CPU architecture, computer or CPU name, power profile |
| `laptopBattery`, `batteryNow` | Whether there is a battery, and its `percentage`, `watts`, `state`, `onBattery`, `seconds`, `energy` (Wh) |
| `networkApps`, `wifi` | With `--apps` and `--wifi`, else `null` |

`collectors/src/sample.rs` is the reference: when this table and the code disagree, the code is right, and this table
should be fixed.

## Slow sensors

A failing driver can take seconds to answer (on the A16, a broken bus to the ASUS embedded controller took 4.6 s per
temperature). A hwmon reading (temperature, power or fan) that takes over half a second skips that sensor and the rest of
its chip for ten minutes: the reading shows the sensor's last value, or `null`, with `"stale": true`. The list is
`slow-sensors.json` in the runtime folder (`$XDG_RUNTIME_DIR/shrew`, or `SHREW_STATE_DIR`), so a reboot clears it.
See `collectors/src/slow.rs`.

## Other modes

`sample --system` (hardware details page), `--battery HOURS` (battery history), `--fans`, `--smart` (drive health),
`--drive-log` (drive errors), `--panel` (one reading for the Plasma widget), and `diskmap PATH` (folder sizes). A collector that can't do a mode prints `null` or
`{"available": false}` and exits 0.

`--panel` prints `cpu` and `memory` (percent), `gpus`, `temperatures` and `alerts` (as in a sample), `onBattery`,
`time` (seconds, as a sample's), `received` and `sent` (bytes over every interface since boot), `read` and `written`
(bytes on physical disks since boot), and `battery` (`percentage`, `state`, `watts`, `seconds`, or `null` without a
laptop battery). The desktop widget turns two readings' counters into rates; any of them may be `null`.
It also prints `kernel`: `{"level", "text", "count"}`, the worst `--kernel` alert (`"bad"`, `"warn"` or `""`), its text,
and how many there are. The tray blinks and opens the Kernel page while `level` is `"bad"`.

`--kernel` (Kernel page) prints `alerts` as `[{"severity", "kind", "text", "key", "mark"}]`, worst first, and `level`.
`"bad"` (red) is for what needs attention now: a crash report, uncorrectable PCIe or storage errors, a device that
refused to suspend, one source with over 1,000 lines this boot still writing 100 in ten minutes, and an unclean end to
the previous boot with trouble in its log (`previous.trouble`). `"warn"` (yellow) is for the rest that is unusual, including 100 or more correctable PCIe errors on one link this boot.
`"info"` (grey) is for fewer correctable PCIe errors: the hardware resent the data itself; it is left out of `level`;
errors also seen in an earlier boot are never "new". `--clear` hides today's alerts until there is more of them.
