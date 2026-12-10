"""Read Linux counters without retaining state or requiring elevated access."""

import csv
import ctypes
import errno
import fcntl
import json
import math
import os
import pwd
import re
import shutil
import struct
import subprocess
import time
from functools import lru_cache
from pathlib import Path

PROC = Path("/proc")
SYS = Path("/sys")
PAGE = os.sysconf("SC_PAGE_SIZE")
# Files whose read timed out: a power-supply or sensor driver whose firmware stopped answering.
TIMED_OUT = set()


def read(path):
    # Plain descriptors: a sample reads thousands of tiny files, and text streams cost three times as much.
    try:
        descriptor = os.open(path, os.O_RDONLY | os.O_CLOEXEC)
        try:
            chunks = []
            while chunk := os.read(descriptor, 65536):
                chunks.append(chunk)
        finally:
            os.close(descriptor)
        return b"".join(chunks).decode(errors="replace").replace("\r\n", "\n").strip()
    except OSError as error:
        if error.errno == errno.ETIMEDOUT:
            TIMED_OUT.add(str(path))
        return ""


@lru_cache(maxsize=None)
def username(uid):
    try:
        return pwd.getpwuid(uid).pw_name
    except KeyError:
        return str(uid)


def process_io(entry):
    """Bytes read from and written to drives. Only your own processes are readable."""
    values = re.findall(r"^(?:read_bytes|write_bytes): (\d+)", read(entry + "/io"), re.M)
    return list(map(int, values)) if len(values) == 2 else None


def process_gpu(entry, seen):
    """GPU time in ns on the busiest engine, where the driver reports it in fdinfo."""
    engines = {}
    try:
        for descriptor in os.scandir(entry + "/fd"):
            if not os.readlink(descriptor.path).startswith("/dev/dri/"):
                continue
            info = read(f"{entry}/fdinfo/{descriptor.name}")
            client = re.search(r"^drm-client-id:\s*(\d+)", info, re.M)
            device = re.search(r"^drm-pdev:\s*(\S+)", info, re.M)
            key = (device and device[1], client and client[1])
            # Duplicated descriptors report the same client again.
            if not client or key in seen:
                continue
            seen.add(key)
            for engine, value in re.findall(r"^drm-engine-(?!capacity-)(\S+):\s*(\d+) ns", info, re.M):
                engines[engine] = engines.get(engine, 0) + int(value)
    except OSError:
        return None
    return max(engines.values()) if engines else None


def app_sockets(text):
    """{pid: {connection: bytes sent and received}} from `ss -tinpHO`, without traffic inside this computer."""
    apps = {}
    for line in text.splitlines():
        cells = line.split()
        owner = re.search(r"\bpid=(\d+)", line)
        if len(cells) < 5 or not owner or re.match(r"127\.|\[::1\]|\[::ffff:127\.", cells[4]):
            continue
        counts = re.findall(r"\bbytes_(?:sent|received):(\d+)", line)
        apps.setdefault(int(owner[1]), {})[cells[3] + ">" + cells[4]] = sum(map(int, counts))
    return apps


def network_apps():
    """Your apps with open connections, for the Network page. None without `ss`."""
    if not shutil.which("ss"):
        return None
    return [{"pid": pid, "name": read(PROC / str(pid) / "comm"), "sockets": sockets}
            for pid, sockets in app_sockets(command_line("ss", "-tinpHO")).items()]


def processes(gpu=False, network=True):
    rows = []
    clients = set()
    # Only TCP keeps a byte count per connection, and only your own apps are visible.
    sockets = app_sockets(command_line("ss", "-tinpHO")) if gpu and network and shutil.which("ss") else None
    me = os.getuid()
    for entry in os.scandir(PROC):
        if not entry.name.isdecimal() or int(entry.name) == os.getpid():
            continue
        stat = read(entry.path + "/stat")
        opening, closing = stat.find("("), stat.rfind(")")
        parts = stat[closing + 2:].split()
        if len(parts) < 22 or opening == -1:
            continue
        try:
            uid = os.stat(entry.path).st_uid
        except OSError:
            continue
        # Protected processes look root-owned from outside; kernel threads (PF_KTHREAD) really are.
        if uid == 0 and not int(parts[6]) & 0x200000:
            match = re.search(r"^Uid:\s+\d+\s+(\d+)", read(entry.path + "/status"), re.M)
            uid = int(match[1]) if match else uid
        mine = me in (0, uid)
        rows.append({
            "pid": int(entry.name), "name": stat[opening + 1:closing],
            "status": parts[0], "threads": int(parts[17]),
            "ticks": int(parts[11]) + int(parts[12]), "start": parts[19],
            "rss": max(0, int(parts[21])) * PAGE, "user": username(uid),
            "io": process_io(entry.path) if mine else None,
            "gpuTime": process_gpu(entry.path, clients) if gpu and mine else None,
            "sockets": sockets.get(int(entry.name), {}) if sockets is not None and mine else None,
        })
    return rows


def storage():
    rows = []
    seen = set()
    for line in read(PROC / "self/mountinfo").splitlines():
        left, right = line.split(" - ", 1)
        fields = left.split()
        kind, device, _ = right.split(maxsplit=2)
        if kind in {"nfs", "nfs4", "cifs", "smb3", "autofs", "fuse.sshfs"}:
            continue
        if not device.startswith("/dev/") and kind not in {"overlay", "zfs"}:
            continue
        # Bind mounts share filesystem capacity. Keep distinct subvolumes only when
        # they have a different device (e.g. separately mounted datasets).
        identity = (fields[2], device)
        if identity in seen:
            continue
        mount = re.sub(r"\\([0-7]{3})", lambda m: chr(int(m[1], 8)), fields[4])
        try:
            stat = os.statvfs(mount)
        except OSError:
            continue
        if stat.f_blocks:
            seen.add(identity)
            rows.append({
                "name": mount, "device": device, "kind": kind,
                "total": stat.f_blocks * stat.f_frsize,
                "used": (stat.f_blocks - stat.f_bfree) * stat.f_frsize,
                "available": stat.f_bavail * stat.f_frsize,
            })
    return sorted(rows, key=lambda row: row["name"])


def number(value):
    try:
        result = float(value)
        return result if math.isfinite(result) else None
    except (ValueError, TypeError):
        return None


def numeric(path, divisor=1):
    value = read(path)
    return int(value) / divisor if value.lstrip("-").isdigit() else None


def cpu_sensor_rank(name):
    """Prefer measured package temperature, then control or core sensors."""
    name = name.lower().replace("_", "-")
    driver, _, label = name.partition(" · ")
    if driver in {"coretemp", "k10temp", "zenpower"}:
        if label == "tdie" or label.startswith("package id "):
            return 3
        return 2 if label == "tctl" else 1
    if driver in {"x86-pkg-temp", "cpu-package", "cpu-die"}:
        return 3
    if driver == "cpu" or driver.startswith("cpu-"):
        return 1
    if driver.startswith(("cpullc-", "cpuillc-")):
        return 0
    return None


def temperature_group(sensor):
    name = sensor["name"]
    cpu_rank = cpu_sensor_rank(name)
    if cpu_rank is not None:
        return "CPU", cpu_rank

    normalized = name.lower().replace("_", "-")
    driver, _, label = normalized.partition(" · ")
    if driver == "nvme" or driver.startswith("nvme") and driver[4:].isdigit():
        return sensor.get("device", "NVMe"), 1 if label == "composite" else 0
    if driver.startswith(("gpuss-", "gpu-", "adreno-")) or driver in {"gpu", "amdgpu"}:
        return "GPU", 0
    if re.match(r"^pm(?:cx|h)\d+", driver):
        return "Power management", 0

    # Numbered probes within a Linux thermal-zone family describe one block.
    family = re.sub(r"(?:-\d+)*-thermal$", "", driver)
    names = {
        "aoss": "AOSS", "camera": "Camera", "ddr": "Memory (DDR)",
        "nsphmx": "NSP HMX", "nsphvx": "NSP HVX", "qmx": "QMX",
        "video": "Video", "ath12k-hwmon": "Wi-Fi",
        "qcom-battmgr-bat": "Battery", "wsa884x": "Audio amplifier",
    }
    if family in names:
        return names[family], 0
    if family != driver:
        return family, 0
    return name, 0


def display_temperatures(sensors):
    display = {}
    alerts = {}
    for sensor in sensors:
        group, rank = temperature_group(sensor)
        reading = {**sensor, "name": group}
        value, limit = sensor["value"], sensor["limit"]
        choice = (rank, value)
        if group not in display or choice > display[group][0]:
            display[group] = (choice, reading)
        if limit is not None and limit > 0 and value >= limit:
            excess = value - limit
            if group not in alerts or excess > alerts[group][0]:
                alerts[group] = (excess, reading)

    summaries = sorted(display.values(), key=lambda item: (-item[1]["value"], item[1]["name"]))
    warnings = sorted(alerts.values(), key=lambda item: (-item[0], item[1]["name"]))
    return [reading for _, reading in summaries], [reading for _, reading in warnings]


def hardware():
    temperatures, power = [], []
    sampled_zones = set()
    for zone in sorted(SYS.glob("class/thermal/thermal_zone*")):
        value = numeric(zone / "temp", 1000)
        limits = [
            numeric(f"{zone}/{trip[:-5]}_temp", 1000) for trip in os.listdir(zone)
            if trip.startswith("trip_point_") and trip.endswith("_type") and read(f"{zone}/{trip}") in {"hot", "critical"}
        ]
        if value is not None:
            sampled_zones.add(zone.resolve())
            temperatures.append({"name": read(zone / "type") or zone.name,
                                 "value": value, "limit": min((v for v in limits if v and v > 0), default=None)})
    for chip in sorted(SYS.glob("class/hwmon/hwmon*")):
        chip_path = chip.resolve()
        chip_name = read(chip / "name") or chip.name
        nvme_device = next((part for part in reversed(chip_path.parts) if re.fullmatch(r"nvme\d+", part)), "")
        for prefix, results, divisor in (("temp", temperatures, 1000), ("power", power, 1000000)):
            # The thermal subsystem can mirror the same sensor through hwmon.
            if prefix == "temp" and chip_path.parent in sampled_zones:
                continue
            for sensor in sorted(chip.glob(f"{prefix}*_input")):
                value = numeric(sensor, divisor)
                if value is None:
                    continue
                channel = sensor.stem.split("_")[0]
                label = read(chip / f"{channel}_label") or channel
                results.append({
                    "name": chip_name + " · " + label,
                    "value": value, "limit": numeric(chip / f"{channel}_crit", divisor),
                    **({"device": "NVMe " + nvme_device} if nvme_device else {}),
                })
    return temperatures, power


def fan_speeds():
    fans = []
    for chip in sorted(SYS.glob("class/hwmon/hwmon*")):
        chip_name = read(chip / "name") or chip.name
        # hwmon indices can change between boots. Use the underlying device path.
        device = (chip / "device").resolve() if (chip / "device").exists() else chip.resolve().parent
        for sensor in sorted(chip.glob("fan*_input")):
            channel = sensor.name.removesuffix("_input")
            label = read(chip / (channel + "_label")) or channel
            value = numeric(sensor)
            fans.append({"id": f"{device}:{chip_name}:{channel}",
                         "channel": channel, "name": chip_name + " · " + label,
                         "value": value if value is not None and value >= 0 else None})
    return fans


def first_known(*values):
    return next((value for value in values if value is not None), None)


def pci_address(value):
    match = re.fullmatch(r"(?:0*)([0-9a-f]{4}:[0-9a-f]{2}:[0-9a-f]{2}\.[0-7])", value.lower())
    return match[1] if match else ""


def gpu_record(name, address, driver, **readings):
    values = dict.fromkeys(("busy", "memoryBusy", "clock", "maxClock", "memoryClock", "memory",
                            "total", "temp", "hotspot", "memoryTemp", "watts", "powerLimit", "fanRpm",
                            "fanPercent", "linkWidth"))
    values.update(readings)
    return {"name": name, "id": address, "address": pci_address(address), "driver": driver, **values}


def clock_state(path):
    match = re.search(r"^\d+:\s*(\d+)\s*Mhz\s*\*", read(path), re.M | re.I)
    return float(match[1]) if match else None


def clock_residency(devfreq):
    """Milliseconds spent at each clock since boot, from devfreq's trans_stat: [[MHz, ms], ...]."""
    rows = []
    for line in read(devfreq / "trans_stat").splitlines():
        match = re.match(r"^\*?\s*(\d+):.*?(\d+)\s*$", line)
        if match:
            rows.append([int(match[1]) / 1000000, int(match[2])])
    return sorted(rows)


# Memory and cache clocks that devfreq names after their bus, not a device.
BUS_NAMES = {"ddr": "Memory", "llcc": "System cache", "l3": "CPU cache", "cpu-llcc": "CPU to cache",
             "llcc-ddr": "Cache to memory"}


def cpu_clusters():
    """Per cpufreq policy: its CPUs, ms at each clock since boot ([[MHz, ms], ...]) and its CPUs' idle µs."""
    rows = []
    for policy in sorted(SYS.glob("devices/system/cpu/cpufreq/policy*"),
                         key=lambda path: int(path.name[6:]) if path.name[6:].isdecimal() else 0):
        cpus = [int(cpu) for cpu in read(policy / "related_cpus").split() if cpu.isdecimal()]
        # time_in_state counts 10 ms units, by kHz.
        residency = sorted([int(khz) / 1000, int(units) * 10] for khz, units in
                           re.findall(r"^(\d+)\s+(\d+)$", read(policy / "stats/time_in_state"), re.M))
        idle = 0
        for cpu in cpus:
            for state in SYS.glob(f"devices/system/cpu/cpu{cpu}/cpuidle/state*"):
                idle += numeric(state / "time") or 0
        rows.append({"name": policy.name, "cpus": cpus, "residency": residency,
                     "clock": numeric(policy / "scaling_cur_freq", 1000), "idle": idle})
    return rows


def bus_clocks():
    """devfreq clocks that aren't a graphics card's (the GPU page has those): memory, caches and interconnects."""
    rows = []
    for devfreq in sorted(SYS.glob("class/devfreq/*")):
        if (devfreq / "device/drm").exists() or "gpu" in devfreq.name:
            continue
        residency = clock_residency(devfreq)
        # Some entries count votes or percentages rather than Hz: a "clock" under 1 MHz isn't one.
        if not residency or residency[-1][0] < 1:
            continue
        rows.append({"name": devfreq.name, "label": BUS_NAMES.get(devfreq.name, devfreq.name),
                     "residency": residency, "clock": numeric(devfreq / "cur_freq", 1000000)})
    return rows


def screen_backlight():
    """The built-in screen's brightness as a share of its maximum, or None without a backlight."""
    for light in sorted(SYS.glob("class/backlight/*")):
        level, top = numeric(light / "actual_brightness"), numeric(light / "max_brightness")
        if level is None:
            level = numeric(light / "brightness")
        if level is not None and top:
            return 100 * level / top
    return None


def power_parts():
    """What keeps the hardware awake. Cumulative counters; the dashboard compares two samples."""
    return {"clusters": cpu_clusters(), "buses": bus_clocks(), "backlight": screen_backlight()}


def xe_vram(device):
    """Device-local memory (used, total) in bytes from the Intel xe driver's memory-region query.

    xe exposes no VRAM files in sysfs; the DRM_XE_DEVICE_QUERY ioctl on the render node is
    available to any user who can open it."""
    node = next(iter(sorted(device.glob("drm/renderD*"))), None)
    if not node:
        return None, None
    # DRM_IOWR(DRM_COMMAND_BASE + DRM_XE_DEVICE_QUERY, struct drm_xe_device_query), 40 bytes.
    request = 0xC0000000 | (40 << 16) | (ord("d") << 8) | 0x40
    query_mem_regions, region_size, vram_class = 1, 88, 1
    try:
        fd = os.open(Path("/dev/dri") / node.name, os.O_RDWR | os.O_CLOEXEC)
    except OSError:
        return None, None
    try:
        header = bytearray(struct.pack("QIIQQQ", 0, query_mem_regions, 0, 0, 0, 0))
        fcntl.ioctl(fd, request, header)
        size = struct.unpack_from("QII", header)[2]
        if size < 8:
            return None, None
        buffer = ctypes.create_string_buffer(size)
        header = bytearray(struct.pack("QIIQQQ", 0, query_mem_regions, size, ctypes.addressof(buffer), 0, 0))
        fcntl.ioctl(fd, request, header)
    except OSError:
        return None, None
    finally:
        os.close(fd)

    used = total = 0
    count = struct.unpack_from("I", buffer, 0)[0]
    for index in range(min(count, (size - 8) // region_size)):
        kind, _instance, _page, region_total, region_used = struct.unpack_from("HHIQQ", buffer, 8 + region_size * index)
        if kind == vram_class:
            used += region_used
            total += region_total
    return (used, total) if total else (None, None)


def linux_gpu(node, device, adreno_temperatures):
    address = device.name
    driver = (device / "driver").resolve().name if (device / "driver").exists() else ""
    if driver == "msm_dpu":
        return None

    devfreq = next(iter(sorted(device.glob("devfreq/*"))), None)
    clock = numeric(devfreq / "cur_freq", 1000000) if devfreq else None
    max_clock = numeric(devfreq / "max_freq", 1000000) if devfreq else None
    steps = len(read(devfreq / "available_frequencies").split()) if devfreq else 0
    residency = clock_residency(devfreq) if devfreq else []
    busy = numeric(device / "gpu_busy_percent")
    if busy is None and devfreq:
        match = re.fullmatch(r"(\d+)%?", read(devfreq / "gpu_load"))
        if match:
            busy = float(match[1])

    gt_paths = sorted(device.glob("tile*/gt*/freq0"))
    gt_clocks = [value for gt in gt_paths if (value := numeric(gt / "act_freq")) is not None]
    gt_max = [value for gt in gt_paths if (value := numeric(gt / "max_freq")) is not None]
    if node:
        clock = first_known(clock, numeric(node / "gt_act_freq_mhz"), numeric(node / "gt_cur_freq_mhz"))
        max_clock = first_known(max_clock, numeric(node / "gt_max_freq_mhz"))

    vendor = {"0x10de": "NVIDIA", "0x1002": "AMD", "0x8086": "Intel"}.get(read(device / "vendor"), "")
    model = read(device / "product_name") or read(device / "label")
    chips = sorted(device.glob("hwmon/hwmon*"))

    def telemetry(name, divisor=1):
        return first_known(*(numeric(chip / name, divisor) for chip in chips))

    temps = {}
    for chip in chips:
        for sensor in sorted(chip.glob("temp*_input")):
            channel = sensor.name.removesuffix("_input")
            label = read(chip / (channel + "_label")).lower() or channel
            value = numeric(sensor, 1000)
            if value is not None:
                temps[label] = value

    if driver == "adreno" or address.endswith(".gpu"):
        compatible = read(device / "of_node/compatible").split("\0")
        model = next((item.removeprefix("qcom,") for item in compatible if item.startswith("qcom,adreno")), "")
        vendor = "Qualcomm"

    vram_used = numeric(device / "mem_info_vram_used")
    vram_total = numeric(device / "mem_info_vram_total")
    if driver == "xe" and vram_total is None:
        vram_used, vram_total = xe_vram(device)

    identity = ((read(device / "vendor").removeprefix("0x") + ":")
                + read(device / "device").removeprefix("0x")) if pci_address(address) else ""
    return gpu_record(model or (vendor + " GPU" if vendor else driver or address), address, driver,
                      busy=busy, memoryBusy=numeric(device / "mem_busy_percent"),
                      clock=first_known(clock, max(gt_clocks, default=None), telemetry("freq1_input", 1000000),
                                        clock_state(device / "pp_dpm_sclk")),
                      maxClock=first_known(max_clock, max(gt_max, default=None)),
                      memoryClock=first_known(telemetry("freq2_input", 1000000), clock_state(device / "pp_dpm_mclk")),
                      memory=vram_used, total=vram_total,
                      temp=first_known(temps.get("edge"), temps.get("gpu"), temps.get("temp1"),
                                       max(adreno_temperatures, default=None) if vendor == "Qualcomm" else None),
                      hotspot=temps.get("junction"), memoryTemp=temps.get("mem"),
                      watts=first_known(telemetry("power1_average", 1000000), telemetry("power1_input", 1000000)),
                      powerLimit=telemetry("power1_cap", 1000000), fanRpm=telemetry("fan1_input"),
                      linkSpeed=read(device / "current_link_speed"),
                      linkWidth=numeric(device / "current_link_width"), pciId=identity,
                      governor=read(devfreq / "governor") if devfreq else "",
                      clockSteps=steps or None, residency=residency)


def graphics_devices(temperatures, include_nvidia):
    devices = {}
    adreno = [sensor["value"] for sensor in temperatures
              if sensor["name"].lower().startswith(("gpu-", "gpuss-", "adreno-"))]

    def add(device, node=None):
        if not device.exists():
            return
        device = device.resolve()
        if device.name not in devices:
            gpu = linux_gpu(node, device, adreno)
            if gpu:
                devices[device.name] = gpu

    for node in sorted(SYS.glob("class/drm/*")):
        if re.fullmatch(r"(?:card|renderD)\d+", node.name):
            add(node / "device", node)
    for node in sorted(SYS.glob("subsystem/pci/devices/*")) or sorted(SYS.glob("bus/pci/devices/*")):
        if read(node / "class").startswith("0x03"):
            add(node)
    for devfreq in sorted(SYS.glob("class/devfreq/*.gpu")):
        add(devfreq / "device")

    if include_nvidia:
        for gpu in nvidia_gpus():
            address = gpu["address"] or gpu["id"]
            devices[address] = {**gpu, **devices.get(address, {}),
                                **{key: value for key, value in gpu.items() if value is not None}}
    return list(devices.values())


def bus_json(*arguments):
    try:
        reply = subprocess.check_output(
            ["busctl", "--system", "--json=short", *arguments],
            text=True, stderr=subprocess.DEVNULL, timeout=0.65,
        )
        return json.loads(reply).get("data")
    except (OSError, subprocess.SubprocessError, ValueError):
        return None


def battery_supplies():
    return [supply for supply in sorted(SYS.glob("class/power_supply/*"))
            if read(supply / "type") == "Battery" and read(supply / "scope") != "Device"
            and read(supply / "present") != "0"]


def battery_sysfs():
    rows = []
    for supply in battery_supplies():
        charge = numeric(supply / "energy_now", 1000000)
        full = numeric(supply / "energy_full", 1000000)
        design = numeric(supply / "energy_full_design", 1000000)
        voltage = numeric(supply / "voltage_now", 1000000)
        watts = numeric(supply / "power_now", 1000000)
        current = numeric(supply / "current_now", 1000000)
        if watts is None and current is not None and voltage is not None:
            watts = current * voltage
        watts = abs(watts) if watts is not None else None
        percent = numeric(supply / "capacity")
        if percent is None and charge is not None and full and full > 0:
            percent = min(100, 100 * charge / full)
        state = read(supply / "status")
        discharging = state == "Discharging"
        remaining = charge if discharging else full - charge if state == "Charging" and charge is not None and full else None
        rows.append({
            "name": read(supply / "model_name") or supply.name, "state": state,
            "percentage": percent, "watts": watts, "energy": charge, "full": full,
            "design": design, "voltage": voltage, "cycles": numeric(supply / "cycle_count"),
            "start": numeric(supply / "charge_control_start_threshold"),
            "end": numeric(supply / "charge_control_end_threshold"),
            "temperature": numeric(supply / "temp", 10), "onBattery": discharging,
            "seconds": max(0, remaining / watts * 3600) if remaining is not None and watts and watts > 0.1 else None,
        })
    return max(rows, key=lambda row: row["full"] or 0, default={})


def battery_snapshot(hours):
    service, path, iface = "org.freedesktop.UPower", "/org/freedesktop/UPower", "org.freedesktop.UPower.Device"
    battery = battery_sysfs()
    devices = bus_json("call", service, path, service, "EnumerateDevices") or [[]]
    device = ""
    best = {}
    for candidate in devices[0]:
        if "/battery_" not in candidate:
            continue
        result = bus_json("call", service, candidate, "org.freedesktop.DBus.Properties", "GetAll", "s", iface) or [{}]
        props = {key: value["data"] for key, value in result[0].items()}
        if props.get("PowerSupply") and props.get("IsPresent") and (
                not best or (props.get("EnergyFull") or 0) > (best.get("EnergyFull") or 0)):
            device, best = candidate, props
    if best:
        state = best.get("State")
        on_battery = bus_json("get-property", service, path, service, "OnBattery")
        battery.update({
            "name": best.get("Model") or battery.get("name") or "Battery",
            "state": {1: "Charging", 2: "Discharging", 3: "Empty", 4: "Fully charged",
                      5: "Pending charge", 6: "Pending discharge"}.get(state) or battery.get("state"),
            "percentage": best.get("Percentage", battery.get("percentage")),
            "onBattery": on_battery if isinstance(on_battery, bool) else state == 2,
        })
        for key, prop in {"watts": "EnergyRate", "energy": "Energy", "full": "EnergyFull",
                          "design": "EnergyFullDesign", "voltage": "Voltage", "cycles": "ChargeCycles",
                          "start": "ChargeStartThreshold", "end": "ChargeEndThreshold",
                          "temperature": "Temperature"}.items():
            value = best.get(prop)
            if isinstance(value, (float, int)) and value >= 0 and (key not in {"full", "design", "temperature"} or value > 0):
                if key not in {"start", "end"} or value <= 100:
                    battery[key] = value
        seconds = best.get("TimeToEmpty") if state == 2 else best.get("TimeToFull") if state == 1 else None
        battery["seconds"] = seconds if seconds and 0 < seconds <= 7 * 86400 else None

    profile = ""
    for provider, object_path in (("org.freedesktop.UPower.PowerProfiles", path + "/PowerProfiles"),
                                  ("net.hadess.PowerProfiles", "/net/hadess/PowerProfiles")):
        profile = bus_json("get-property", provider, object_path, provider, "ActiveProfile")
        if isinstance(profile, str) and profile:
            break
    state = Path(os.environ.get("XDG_STATE_HOME") or Path.home() / ".local/state")
    if shutil.which("omarchy-powerprofiles-set"):
        state = Path(os.environ.get("OMARCHY_POWERPROFILES_STATE_DIR") or state / "omarchy/powerprofiles")
    else:
        state /= "com.github.jc372.power"

    def history(metric):
        if not device:
            return []
        result = bus_json("call", service, device, iface, "GetHistory", "suu", metric, str(hours * 3600), "60")
        return sorted((row[:2] for row in (result[0] if result else []) if row[2] != 0),
                      key=lambda row: row[0])

    # A battery whose firmware stopped answering times out, or keeps returning a frozen reading:
    # under half a watt while discharging is not something a running laptop draws.
    problem = ""
    if any("/power_supply/" in path for path in TIMED_OUT):
        problem = "timeout"
    elif battery.get("state") == "Discharging" and battery.get("watts") is not None and battery["watts"] < 0.5:
        problem = "implausible"
    battery["problem"] = problem

    return {"battery": battery, "profile": profile, "savedAc": read(state / "ac"),
            "savedBattery": read(state / "battery"), "charge": history("charge"), "rate": history("rate")}


def nvidia_gpus():
    if not shutil.which("nvidia-smi"):
        return []
    base = {"name": "name", "address": "pci.bus_id", "busy": "utilization.gpu",
            "clock": "clocks.gr", "memory": "memory.used", "total": "memory.total",
            "temp": "temperature.gpu", "watts": "power.draw"}
    extras = {"driverVersion": "driver_version", "memoryBusy": "utilization.memory",
              "maxClock": "clocks.max.graphics", "memoryClock": "clocks.mem",
              "fanPercent": "fan.speed", "powerLimit": "power.limit", "performance": "pstate",
              "linkGeneration": "pcie.link.gen.current", "linkWidth": "pcie.link.width.current"}
    heat = {"heatSlowdown": "clocks_throttle_reasons.sw_thermal_slowdown",
            "heatSlowdownHard": "clocks_throttle_reasons.hw_thermal_slowdown"}

    for fields in ({**base, **extras, **heat}, {**base, **extras}, base):
        try:
            output = subprocess.check_output(
                ["nvidia-smi", "--query-gpu=" + ",".join(fields.values()), "--format=csv,noheader,nounits"],
                text=True, stderr=subprocess.DEVNULL, timeout=1.5,
            )
            break
        except subprocess.CalledProcessError:
            continue
        except (OSError, subprocess.TimeoutExpired):
            return []
    else:
        return []

    rows = []
    for line in csv.reader(output.splitlines(), skipinitialspace=True):
        if len(line) != len(fields):
            continue
        row = dict(zip(fields, (part.strip() for part in line)))
        name = row.pop("name")
        address = pci_address(row.pop("address")) or f"nvidia:{len(rows)}"
        values = {}
        for key, part in row.items():
            if key in heat:
                values[key] = part == "Active"
            elif key in {"driverVersion", "performance"}:
                if part and not part.startswith("["):
                    values[key] = part
            else:
                value = number(part)
                if value is not None:
                    values[key] = value * 1048576 if key in {"memory", "total"} else value
        rows.append(gpu_record(name, address, "nvidia", **values))
    return rows


def slowdowns(gpus):
    """Parts the kernel or a driver is slowing down because of heat. Ordinary power limits don't count."""
    active, available = set(), False
    for device in SYS.glob("class/thermal/cooling_device*"):
        kind = read(device / "type")
        if re.match(r"(thermal-)?(cpufreq|cpuidle|devfreq)-|Processor$|intel_powerclamp$", kind):
            available = True
            if (numeric(device / "cur_state") or 0) > 0:
                active.add("CPU" if "devfreq" not in kind else "GPU" if "gpu" in kind else kind.split("devfreq-")[-1])
    # Intel counts the time spent throttled; the dashboard compares two samples.
    cpu_ms = numeric(SYS / "devices/system/cpu/cpu0/thermal_throttle/package_throttle_total_time_ms")
    for card in SYS.glob("class/drm/card[0-9]"):
        # Asking a sleeping GPU would wake it.
        if read(card / "device/power/runtime_status") not in {"active", "unsupported"}:
            continue
        for pattern in ("gt/gt*/throttle_reason_thermal", "gt/gt*/throttle_reason_prochot",
                        "device/tile*/gt*/freq*/throttle/reason_thermal", "device/tile*/gt*/freq*/throttle/reason_prochot"):
            for path in card.glob(pattern):
                available = True
                if read(path) == "1":
                    active.add("GPU")
    for gpu in gpus:
        if "heatSlowdown" in gpu:
            available = True
            if gpu["heatSlowdown"] or gpu["heatSlowdownHard"]:
                active.add("GPU")
    return {"active": sorted(active), "available": available or cpu_ms is not None, "cpuMs": cpu_ms}


def wifi_link(text):
    """Network name, signal, channel and link speeds from `iw dev NAME link`."""
    def find(pattern):
        match = re.search(r"^\s*" + pattern, text, re.M)
        return float(match[1]) if match else None
    signal = find(r"signal: (-?\d+)")
    if signal is None:
        return None
    clock = find(r"freq: ([\d.]+)")
    band = channel = None
    if clock is not None:
        band, base = ("2.4", 2407) if clock < 3000 else ("5", 5000) if clock < 5925 else ("6", 5950)
        channel = 14 if clock == 2484 else round((clock - base) / 5)
    ssid = re.search(r"^\s*SSID: (.*)$", text, re.M)
    # iw writes anything but plain ASCII as \xNN bytes.
    name = re.sub(rb"\\x([0-9a-f]{2})", lambda match: bytes.fromhex(match[1].decode()), ssid[1].encode()) if ssid else b""
    return {"ssid": name.decode(errors="replace"), "signal": signal, "band": band, "channel": channel,
            "width": find(r"tx bitrate:.* (\d+)MHz"), "receive": find(r"rx bitrate: ([\d.]+)"), "send": find(r"tx bitrate: ([\d.]+)")}


def ipv4(name):
    import socket  # only needed here, and slow to load
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as probe:
        try:
            SIOCGIFADDR = 0x8915
            return socket.inet_ntoa(fcntl.ioctl(probe, SIOCGIFADDR, struct.pack("256s", name.encode()[:15]))[20:24])
        except OSError:
            return ""


def wifi_links():
    links = []
    for device in sorted(SYS.glob("class/net/*/phy80211")):
        name = device.parent.name
        link = wifi_link(command_line("iw", "dev", name, "link"))
        if link:
            links.append({"name": name, "address": ipv4(name), **link})
    return links


def sample(details, quick, graphics, process_graphics=False, apps=False, wifi=False, power=False):
    cpu = {}
    for line in read(PROC / "stat").splitlines():
        key, *values = line.split()
        if key.startswith("cpu"):
            counters = list(map(int, values[:8]))
            cpu[key] = [sum(counters), sum(counters[3:5])]
    cores = {}
    for core in sorted((key for key in cpu if key != "cpu"), key=lambda key: int(key[3:])):
        freq = read(SYS / f"devices/system/cpu/{core}/cpufreq/scaling_cur_freq")
        cores[core] = int(freq) / 1000 if freq.isdigit() else None
    mem = {}
    for line in read(PROC / "meminfo").splitlines():
        key, value = line.split(":", 1)
        mem[key] = int(value.split()[0]) * 1024
    net = {}
    for line in read(PROC / "net/dev").splitlines()[2:]:
        name, counters = line.rsplit(":", 1)
        values = counters.split()
        if name.strip() != "lo":
            net[name.strip()] = [int(values[0]), int(values[8])]
    disks = {}
    physical_disks = []
    for line in read(PROC / "diskstats").splitlines():
        values = line.split()
        name = values[2]
        if not name.startswith(("loop", "ram")) and not (SYS / "class/block" / name / "partition").exists():
            # Bytes read and written, busy ms, then reads, read ms, writes, write ms, requests waiting.
            disks[name] = [int(values[5]) * 512, int(values[9]) * 512, int(values[12]),
                           *(int(values[index]) for index in (3, 6, 7, 10, 11))]
            if (SYS / "class/block" / name / "device").exists():
                physical_disks.append(name)
    disk_info = {}
    network_info = {}
    if details:
        for name in disks:
            device = SYS / "class/block" / name
            sectors = numeric(device / "size")
            disk_info[name] = {
                "model": read(device / "device/model") or read(device / "dm/name"),
                "capacity": sectors * 512 if sectors is not None else None,
            }
        for name in net:
            device = SYS / "class/net" / name
            network_info[name] = {
                "state": read(device / "operstate"), "speed": numeric(device / "speed"),
            }
    load = read(PROC / "loadavg").split()
    pressure = {}
    for resource in ("cpu", "memory", "io"):
        match = re.search(r"^some avg10=([\d.]+)", read(PROC / "pressure" / resource), re.M)
        pressure[resource] = float(match[1]) if match else None
    raw_temperatures, power_sensors = hardware()
    temperatures, temperature_alerts = display_temperatures(raw_temperatures)
    gpus = graphics_devices(raw_temperatures, graphics)
    model = re.search(r"^(?:model name|Hardware)\s*:\s*(.+)$", read(PROC / "cpuinfo"), re.M)
    profile = read(SYS / "firmware/acpi/platform_profile")
    # The battery's live draw and charge from sysfs, every sample, so the dashboard can chart it.
    now = battery_sysfs()
    battery_now = {key: now.get(key) for key in ("percentage", "watts", "state", "onBattery", "seconds", "energy")} if now else {}
    return {
        "profile": profile, "laptopBattery": bool(battery_supplies()), "batteryNow": battery_now,
        "time": time.monotonic(), "ticksPerSecond": os.sysconf("SC_CLK_TCK"),
        "cpu": cpu, "cores": cores, "mem": mem, "net": net, "disks": disks,
        "physicalDisks": physical_disks, "diskInfo": disk_info, "networkInfo": network_info,
        "load": load[:3], "tasks": [sum(name.isdecimal() for name in os.listdir(PROC)), int(load[3].split("/")[1])],
        "uptime": float(read(PROC / "uptime").split()[0]),
        "kernel": os.uname().release, "arch": os.uname().machine,
        "model": model[1] if model else read(SYS / "devices/virtual/dmi/id/product_name"),
        "pressure": pressure, "processes": processes(True, network=False) if power else [] if quick else processes(process_graphics),
        "mounts": storage() if details else [], "temperatures": temperatures, "temperatureAlerts": temperature_alerts,
        "gpus": gpus, "power": power_sensors, "slowdown": slowdowns(gpus), "powerParts": power_parts() if power else None,
        "networkApps": network_apps() if apps else None, "wifi": wifi_links() if wifi else None,
    }


# Device-tree SoC codenames that don't say which product they are.
SOC_NAMES = {
    "qcom,glymur": "Snapdragon X2 Elite", "qcom,x1e80100": "Snapdragon X Elite", "qcom,x1e78100": "Snapdragon X Elite",
    "qcom,x1p42100": "Snapdragon X Plus", "qcom,x1p64100": "Snapdragon X Plus", "qcom,sc8280xp": "Snapdragon 8cx Gen 3",
    "qcom,sc8180x": "Snapdragon 8cx", "apple,t8103": "Apple M1", "apple,t8112": "Apple M2", "apple,t6000": "Apple M1 Pro",
    "apple,t6001": "Apple M1 Max", "rockchip,rk3588": "Rockchip RK3588", "brcm,bcm2712": "Broadcom BCM2712",
}
# /proc/cpuinfo "CPU implementer" codes.
CPU_VENDORS = {"0x41": "Arm", "0x42": "Broadcom", "0x43": "Cavium", "0x48": "HiSilicon", "0x4e": "NVIDIA",
               "0x50": "Ampere", "0x51": "Qualcomm", "0x61": "Apple", "0x63": "Arm China", "0xc0": "Ampere"}


def command_line(*arguments, timeout=1.5):
    try:
        return subprocess.check_output(arguments, text=True, stderr=subprocess.DEVNULL, timeout=timeout).strip()
    except (OSError, subprocess.SubprocessError):
        return ""


def cpu_list(text):
    """Expand a kernel CPU list like "0-5,8" into numbers."""
    cpus = []
    for part in text.split(","):
        first, _, last = part.strip().partition("-")
        if first.isdigit():
            cpus.extend(range(int(first), int(last or first) + 1))
    return cpus


def core_types():
    """{"cpu0": "efficiency", ...} on CPUs with two kinds of core, else {}. Intel hybrid CPUs list
    their P and E cores; ARM reports each core's relative capacity; otherwise differing top clocks."""
    performance = cpu_list(read(SYS / "devices/cpu_core/cpus"))
    efficiency = cpu_list(read(SYS / "devices/cpu_atom/cpus"))
    if performance and efficiency:
        return {**{f"cpu{n}": "performance" for n in performance}, **{f"cpu{n}": "efficiency" for n in efficiency}}
    for source in ("cpu_capacity", "cpufreq/cpuinfo_max_freq"):
        values = {}
        for path in SYS.glob("devices/system/cpu/cpu[0-9]*"):
            value = numeric(path / source)
            if value is not None:
                values[path.name] = value
        if len(set(values.values())) > 1:
            top = max(values.values())
            return {name: "performance" if value == top else "efficiency" for name, value in values.items()}
    return {}


def cpu_identity():
    """CPU name, vendor and core layout. ARM kernels have no "model name", so the name comes from
    the SoC (device tree) or the implementer code."""
    info = read(PROC / "cpuinfo")
    model = re.search(r"^model name\s*:\s*(.+)$", info, re.M)
    vendor_code = re.search(r"^CPU implementer\s*:\s*(\S+)", info, re.M)
    part = re.search(r"^CPU part\s*:\s*(\S+)", info, re.M)
    vendor = re.search(r"^vendor_id\s*:\s*(.+)$", info, re.M)
    compatible = read(SYS / "firmware/devicetree/base/compatible").split("\0") or []
    soc_code = next((item for item in compatible if item in SOC_NAMES), "")
    soc_family = read(SYS / "devices/soc0/family")
    name = model[1].strip() if model else ""
    if not name and soc_code:
        name = f"{SOC_NAMES[soc_code]} ({soc_code.split(',')[1]})"
    if not name:
        maker = CPU_VENDORS.get(vendor_code[1].lower(), "") if vendor_code else ""
        name = " ".join(filter(None, [soc_family or maker, f"part {part[1]}" if part else ""])) or os.uname().machine
    clusters = []
    for policy in sorted(SYS.glob("devices/system/cpu/cpufreq/policy*"), key=lambda path: int(path.name[6:])):
        cpus = read(policy / "related_cpus").split()
        top = numeric(policy / "cpuinfo_max_freq", 1000)
        clusters.append({"cpus": len(cpus), "first": int(cpus[0]) if cpus else None, "maxMHz": top,
                         "minMHz": numeric(policy / "cpuinfo_min_freq", 1000)})
    threads = os.cpu_count() or 0
    # Core ids restart in each cluster on ARM, so the cluster is part of a core's identity.
    cores = len({(read(path / "topology/physical_package_id"), read(path / "topology/cluster_id"),
                  read(path / "topology/core_id"))
                 for path in SYS.glob("devices/system/cpu/cpu[0-9]*") if (path / "topology/core_id").exists()}) or threads
    return {"name": name, "vendor": vendor[1].strip() if vendor else CPU_VENDORS.get(vendor_code[1].lower(), "") if vendor_code else "",
            "soc": soc_family, "cores": cores, "threads": threads, "clusters": clusters, "coreTypes": core_types(),
            "maxMHz": max((cluster["maxMHz"] or 0 for cluster in clusters), default=None) or None}


def system_info():
    """Mostly static facts about the machine and OS, read once when the dashboard opens."""
    release = {}
    for line in read(Path("/etc/os-release")).splitlines():
        key, _, value = line.partition("=")
        release[key] = value.strip().strip('"')
    dmi = {key: read(SYS / "class/dmi/id" / key) for key in
           ("sys_vendor", "product_name", "product_version", "bios_vendor", "bios_version", "bios_date")}
    secure = next(iter(SYS.glob("firmware/efi/efivars/SecureBoot-*")), None)
    try:
        secure_boot = secure.read_bytes()[4] == 1 if secure else None
    except (OSError, IndexError):
        secure_boot = None
    packages = []
    if shutil.which("pacman"):
        count = len(command_line("pacman", "-Qq").splitlines())
        packages.append(f"{count} (pacman)")
    elif shutil.which("rpm"):
        packages.append(f"{len(command_line('rpm', '-qa').splitlines())} (rpm)")
    elif shutil.which("dpkg-query"):
        count = len(command_line("dpkg-query", "-f", ".\n", "-W").splitlines())
        packages.append(f"{count} (dpkg)")
    if shutil.which("flatpak"):
        apps = command_line("flatpak", "list", "--app", "--columns=application").splitlines()
        if apps:
            packages.append(f"{len(apps)} (flatpak)")
    last_update = ""
    log = read(Path("/var/log/pacman.log"))
    if log:
        stamps = re.findall(r"^\[([^\]]+)\] \[PACMAN\] Running 'pacman -S[^']*u", log, re.M) \
            or re.findall(r"^\[([^\]]+)\] \[ALPM\] (?:upgraded|installed) ", log, re.M)
        last_update = stamps[-1] if stamps else ""
    qt = sorted(Path(path).name.split(".so.")[-1] for path in
                [*map(str, Path("/usr/lib").glob("libQt6Core.so.6.*")), *map(str, Path("/usr/lib64").glob("libQt6Core.so.6.*")),
                 *map(str, Path("/usr/lib/aarch64-linux-gnu").glob("libQt6Core.so.6.*")),
                 *map(str, Path("/usr/lib/x86_64-linux-gnu").glob("libQt6Core.so.6.*"))])
    plasma = command_line("plasmashell", "--version").removeprefix("plasmashell ").strip()
    zone = os.path.realpath("/etc/localtime").split("zoneinfo/")[-1] if os.path.exists("/etc/localtime") else ""
    mem = {}
    for line in read(PROC / "meminfo").splitlines():
        key, value = line.split(":", 1)
        mem[key] = int(value.split()[0]) * 1024
    swaps = [line.split()[0] for line in read(PROC / "swaps").splitlines()[1:]]
    uptime = float(read(PROC / "uptime").split()[0] or 0)
    omarchy = command_line("omarchy-version") if shutil.which("omarchy-version") else ""
    return {
        "os": {"name": release.get("PRETTY_NAME") or release.get("NAME") or "Linux",
               "version": release.get("VERSION") or release.get("VERSION_ID") or release.get("BUILD_ID") or "",
               "id": release.get("ID", ""), "like": release.get("ID_LIKE", ""), "omarchy": omarchy},
        "kernel": os.uname().release, "arch": os.uname().machine, "hostname": os.uname().nodename,
        "desktop": " ".join(filter(None, [os.environ.get("XDG_CURRENT_DESKTOP", ""), plasma and f"Plasma {plasma}"])),
        "session": os.environ.get("XDG_SESSION_TYPE", ""), "qt": qt[-1] if qt else "",
        "init": command_line("systemctl", "--version").split("\n")[0].split(" (")[0],
        "shell": os.path.basename(os.environ.get("SHELL", "")), "locale": os.environ.get("LANG", ""), "timezone": zone,
        "packages": ", ".join(packages), "lastUpdate": last_update,
        "bootTime": time.time() - uptime, "uptime": uptime,
        "machine": {"vendor": dmi["sys_vendor"], "model": dmi["product_name"] or read(SYS / "firmware/devicetree/base/model").rstrip("\0"),
                    "version": dmi["product_version"].strip()},
        "firmware": {"vendor": dmi["bios_vendor"], "version": dmi["bios_version"], "date": dmi["bios_date"],
                     "uefi": (SYS / "firmware/efi").exists(), "secureBoot": secure_boot},
        "cpu": cpu_identity(),
        "memory": {"total": mem.get("MemTotal"), "swap": mem.get("SwapTotal"), "swapDevices": swaps},
        "disks": [{"name": block.name, "model": read(block / "device/model") or read(block / "device/name"),
                   "size": (numeric(block / "size") or 0) * 512,
                   "kind": "SSD" if read(block / "queue/rotational") == "0" else "HDD"}
                  for block in sorted(SYS.glob("class/block/*"))
                  if (block / "device").exists() and not (block / "partition").exists()
                  and not block.name.startswith(("loop", "ram", "zram")) and (numeric(block / "size") or 0) > 0],
    }


def unwrap(value):
    """busctl --json wraps variants as {"type", "data"}; return the plain data."""
    while isinstance(value, dict) and set(value) == {"type", "data"}:
        value = value["data"]
    return value


def kelvin(value):
    return round(value - 273.15, 1) if isinstance(value, (int, float)) and value > 0 else None


# ATA SMART attribute ids worth showing by name.
ATA_KEY_ATTRIBUTES = {5: "Reallocated sectors", 9: "Power-on hours", 12: "Power cycles", 177: "Wear levelling count",
                      187: "Reported uncorrectable", 194: "Temperature", 196: "Reallocation events",
                      197: "Pending sectors", 198: "Offline uncorrectable", 199: "CRC errors", 231: "SSD life left",
                      233: "Media wearout", 241: "Total written (LBAs)", 242: "Total read (LBAs)"}


def smart_info():
    """SMART health for every drive that reports it, read through UDisks (no root needed)."""
    objects = bus_json("call", "org.freedesktop.UDisks2", "/org/freedesktop/UDisks2",
                       "org.freedesktop.DBus.ObjectManager", "GetManagedObjects")
    if not objects:
        return {"available": False, "drives": []}
    objects = objects[0]
    devices = {}
    for path, interfaces in objects.items():
        block = interfaces.get("org.freedesktop.UDisks2.Block")
        if block and "org.freedesktop.UDisks2.Partition" not in interfaces:
            drive = unwrap(block.get("Drive"))
            device = bytes(unwrap(block.get("PreferredDevice")) or []).rstrip(b"\0").decode(errors="replace")
            if drive and drive != "/" and device:
                devices.setdefault(drive, device.removeprefix("/dev/"))
    drives = []
    for path, interfaces in sorted(objects.items()):
        info = {key: unwrap(value) for key, value in interfaces.get("org.freedesktop.UDisks2.Drive", {}).items()}
        nvme = {key: unwrap(value) for key, value in interfaces.get("org.freedesktop.UDisks2.NVMe.Controller", {}).items()}
        ata = {key: unwrap(value) for key, value in interfaces.get("org.freedesktop.UDisks2.Drive.Ata", {}).items()}
        if not info or not (nvme or ata.get("SmartSupported")):
            continue
        drive = {"model": info.get("Model") or "", "serial": info.get("Serial") or "", "size": info.get("Size"),
                 "device": devices.get(path, ""), "kind": "nvme" if nvme else "ata",
                 "rotational": (info.get("RotationRate") or 0) > 0, "problems": []}
        if nvme:
            attributes = bus_json("call", "org.freedesktop.UDisks2", path, "org.freedesktop.UDisks2.NVMe.Controller",
                                  "SmartGetAttributes", "a{sv}", "0")
            values = {key: unwrap(value) for key, value in (attributes[0] if attributes else {}).items()}
            warnings = [item for item in (nvme.get("SmartCriticalWarning") or []) if item]
            drive.update({
                "updated": nvme.get("SmartUpdated"), "temperature": kelvin(nvme.get("SmartTemperature")),
                "warningTemp": kelvin(values.get("wctemp")), "criticalTemp": kelvin(values.get("cctemp")),
                "powerOnHours": nvme.get("SmartPowerOnHours"), "selftest": nvme.get("SmartSelftestStatus") or "",
                "percentUsed": values.get("percent_used"), "spare": values.get("avail_spare"),
                "spareThreshold": values.get("spare_thresh"), "dataRead": values.get("total_data_read"),
                "dataWritten": values.get("total_data_written"), "powerCycles": values.get("power_cycles"),
                "unsafeShutdowns": values.get("unsafe_shutdowns"), "mediaErrors": values.get("media_errors"),
                "errorLogEntries": values.get("num_err_log_entries"), "busyMinutes": values.get("ctrl_busy_time"),
                "warningTempMinutes": values.get("warning_temp_time"), "criticalTempMinutes": values.get("critical_temp_time"),
                "criticalWarnings": warnings,
            })
            drive["problems"] += [f"critical warning: {item}" for item in warnings]
            if (values.get("media_errors") or 0) > 0:
                drive["problems"].append(f"{values['media_errors']} media errors")
            if values.get("avail_spare") is not None and values.get("spare_thresh") is not None \
                    and values["avail_spare"] <= values["spare_thresh"]:
                drive["problems"].append("spare capacity at its threshold")
            if (values.get("percent_used") or 0) >= 90:
                drive["problems"].append(f"{values['percent_used']}% of rated life used")
        else:
            rows = bus_json("call", "org.freedesktop.UDisks2", path, "org.freedesktop.UDisks2.Drive.Ata",
                            "SmartGetAttributes", "a{sv}", "0")
            attributes = []
            for row in (rows[0] if rows else []):
                ident, name, _flags, value, worst, threshold, pretty, unit = row[:8]
                # UDisks' "pretty" value comes with a unit: 2 = ms, 3 = sectors, 4 = mK.
                shown = (f"{pretty / 3600000:.0f} h" if unit == 2 else f"{pretty} sectors" if unit == 3
                         else f"{pretty / 1000 - 273.15:.0f} °C" if unit == 4 else str(pretty))
                attributes.append({"id": ident, "name": ATA_KEY_ATTRIBUTES.get(ident) or name, "value": value,
                                   "worst": worst, "threshold": threshold, "raw": pretty, "unit": unit, "shown": shown,
                                   "failing": threshold > 0 and 0 < value <= threshold, "key": ident in ATA_KEY_ATTRIBUTES})
            drive.update({
                "updated": ata.get("SmartUpdated"), "temperature": kelvin(ata.get("SmartTemperature")),
                "powerOnHours": round((ata.get("SmartPowerOnSeconds") or 0) / 3600) or None,
                "selftest": ata.get("SmartSelftestStatus") or "", "badSectors": ata.get("SmartNumBadSectors"),
                "failing": bool(ata.get("SmartFailing")), "attributesFailing": ata.get("SmartNumAttributesFailing"),
                "attributes": attributes,
            })
            if ata.get("SmartFailing"):
                drive["problems"].append("the drive predicts it will fail")
            if (ata.get("SmartNumBadSectors") or 0) > 0:
                drive["problems"].append(f"{ata['SmartNumBadSectors']} bad sectors")
            if (ata.get("SmartNumAttributesFailing") or 0) > 0:
                drive["problems"].append(f"{ata['SmartNumAttributesFailing']} attributes failing")
        drives.append(drive)
    return {"available": True, "drives": drives}


if __name__ == "__main__":
    import sys

    if "--battery" in sys.argv:
        result = battery_snapshot(int(sys.argv[sys.argv.index("--battery") + 1]))
    elif "--smart" in sys.argv:
        result = smart_info()
    elif "--system" in sys.argv:
        result = system_info()
    elif "--fans" in sys.argv:
        result = fan_speeds()
    elif "--drive-log" in sys.argv:
        from history import drive_log
        result = drive_log()
    else:
        result = sample("--details" in sys.argv, "--quick" in sys.argv, "--graphics" in sys.argv, "--process-gpu" in sys.argv,
                        "--apps" in sys.argv, "--wifi" in sys.argv, "--power" in sys.argv)
        if "--track" in sys.argv:
            from history import observe
            result["history"] = observe(result)
    print(json.dumps(result, separators=(",", ":")))
