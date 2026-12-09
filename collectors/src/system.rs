//! Mostly static facts about the machine, and drive health through UDisks.

use crate::sample::meminfo_bytes;
use crate::util::*;
use serde_json::{json, Map, Value};
use std::path::Path;

// Device-tree SoC codenames that don't say which product they are.
const SOC_NAMES: [(&str, &str); 13] = [
    ("qcom,glymur", "Snapdragon X2 Elite"), ("qcom,x1e80100", "Snapdragon X Elite"), ("qcom,x1e78100", "Snapdragon X Elite"),
    ("qcom,x1p42100", "Snapdragon X Plus"), ("qcom,x1p64100", "Snapdragon X Plus"), ("qcom,sc8280xp", "Snapdragon 8cx Gen 3"),
    ("qcom,sc8180x", "Snapdragon 8cx"), ("apple,t8103", "Apple M1"), ("apple,t8112", "Apple M2"), ("apple,t6000", "Apple M1 Pro"),
    ("apple,t6001", "Apple M1 Max"), ("rockchip,rk3588", "Rockchip RK3588"), ("brcm,bcm2712", "Broadcom BCM2712"),
];

// /proc/cpuinfo "CPU implementer" codes.
fn cpu_vendor(code: &str) -> &'static str {
    match code.to_lowercase().as_str() {
        "0x41" => "Arm",
        "0x42" => "Broadcom",
        "0x43" => "Cavium",
        "0x48" => "HiSilicon",
        "0x4e" => "NVIDIA",
        "0x50" | "0xc0" => "Ampere",
        "0x51" => "Qualcomm",
        "0x61" => "Apple",
        "0x63" => "Arm China",
        _ => "",
    }
}

/// Expand a kernel CPU list like "0-5,8" into numbers.
pub fn cpu_list(text: &str) -> Vec<i64> {
    let mut cpus = Vec::new();
    for part in text.split(',') {
        let (first, last) = partition(part.trim(), "-");
        if let Ok(first) = first.parse::<i64>() {
            let last = if last.is_empty() { first } else { last.parse().unwrap_or(first) };
            cpus.extend(first..=last);
        }
    }
    cpus
}

/// {"cpu0": "efficiency", ...} on CPUs with two kinds of core, else {}. Intel hybrid CPUs list their P and E cores;
/// ARM reports each core's relative capacity; otherwise differing top clocks.
fn core_types(root: &Path) -> Map<String, Value> {
    let performance = cpu_list(&read(root.join("devices/cpu_core/cpus")));
    let efficiency = cpu_list(&read(root.join("devices/cpu_atom/cpus")));
    let mut types = Map::new();
    if !performance.is_empty() && !efficiency.is_empty() {
        for (cpus, kind) in [(performance, "performance"), (efficiency, "efficiency")] {
            for cpu in cpus {
                types.insert(format!("cpu{cpu}"), json!(kind));
            }
        }
        return types;
    }
    for source in ["cpu_capacity", "cpufreq/cpuinfo_max_freq"] {
        let values: Vec<(String, f64)> = glob(root, "devices/system/cpu/cpu[0-9]*")
            .iter()
            .filter_map(|path| Some((name(path), numeric(path.join(source), 1.0)?)))
            .collect();
        let top = largest(values.iter().map(|(_, value)| *value));
        if values.iter().any(|(_, value)| Some(*value) != top) {
            for (cpu, value) in values {
                types.insert(cpu, json!(if Some(value) == top { "performance" } else { "efficiency" }));
            }
            return types;
        }
    }
    types
}

/// CPU name, vendor and core layout. ARM kernels have no "model name", so the name comes from the SoC (device tree)
/// or the implementer code.
fn cpu_identity(root: &Path) -> Value {
    let info = read("/proc/cpuinfo");
    let field = |pattern: &regex::Regex| pattern.captures(&info).map(|found| found[1].trim().to_owned());
    let model = field(regex!(r"(?m)^model name\s*:\s*(.+)$"));
    let vendor_code = field(regex!(r"(?m)^CPU implementer\s*:\s*(\S+)"));
    let part = field(regex!(r"(?m)^CPU part\s*:\s*(\S+)"));
    let vendor = field(regex!(r"(?m)^vendor_id\s*:\s*(.+)$"));
    let compatible = read(root.join("firmware/devicetree/base/compatible"));
    let soc = compatible.split('\0').find_map(|item| SOC_NAMES.iter().find(|(code, _)| *code == item));
    let soc_family = read(root.join("devices/soc0/family"));
    let mut cpu_name = model.unwrap_or_default();
    if cpu_name.is_empty() {
        if let Some((code, product)) = soc {
            cpu_name = format!("{product} ({})", code.split(',').nth(1).unwrap_or_default());
        }
    }
    if cpu_name.is_empty() {
        let maker = vendor_code.as_deref().map(cpu_vendor).unwrap_or_default();
        let first = if soc_family.is_empty() { maker.to_owned() } else { soc_family.clone() };
        cpu_name = [first, part.map(|part| format!("part {part}")).unwrap_or_default()]
            .into_iter()
            .filter(|text| !text.is_empty())
            .collect::<Vec<_>>()
            .join(" ");
        if cpu_name.is_empty() {
            cpu_name = uname().machine;
        }
    }
    let mut policies = glob(root, "devices/system/cpu/cpufreq/policy*");
    policies.sort_by_key(|path| name(path)[6..].parse::<i64>().unwrap_or(0));
    let clusters: Vec<Value> = policies
        .iter()
        .map(|policy| {
            let related = read(policy.join("related_cpus"));
            let cpus: Vec<&str> = related.split_whitespace().collect();
            json!({"cpus": cpus.len(), "first": cpus.first().and_then(|text| text.parse::<i64>().ok()),
                   "maxMHz": numeric(policy.join("cpuinfo_max_freq"), 1000.0), "minMHz": numeric(policy.join("cpuinfo_min_freq"), 1000.0)})
        })
        .collect();
    let threads = sysconf(libc::_SC_NPROCESSORS_ONLN).max(0);
    // Core ids restart in each cluster on ARM, so the cluster is part of a core's identity.
    let cores: std::collections::HashSet<(String, String, String)> = glob(root, "devices/system/cpu/cpu[0-9]*")
        .iter()
        .filter(|path| path.join("topology/core_id").exists())
        .map(|path| (read(path.join("topology/physical_package_id")), read(path.join("topology/cluster_id")), read(path.join("topology/core_id"))))
        .collect();
    let top = clusters.iter().map(|cluster| get_f64(cluster, "maxMHz").unwrap_or(0.0)).fold(0.0, f64::max);
    json!({
        "name": cpu_name,
        "vendor": vendor.unwrap_or_else(|| vendor_code.as_deref().map(cpu_vendor).unwrap_or_default().to_owned()),
        "soc": soc_family, "cores": if cores.is_empty() { threads } else { cores.len() as i64 }, "threads": threads,
        "clusters": clusters, "coreTypes": core_types(root), "maxMHz": if top > 0.0 { json!(top) } else { Value::Null },
    })
}

fn count_lines(program: &str, arguments: &[&str]) -> usize {
    command_line(program, arguments).lines().count()
}

pub fn system_info() -> Value {
    let root = sys();
    let mut release = Map::new();
    for line in read("/etc/os-release").lines() {
        let (key, value) = partition(line, "=");
        release.insert(key.into(), json!(value.trim().trim_matches('"')));
    }
    let os = |keys: &[&str]| keys.iter().find_map(|key| release.get(*key).and_then(Value::as_str).filter(|text| !text.is_empty())).unwrap_or("").to_owned();
    let dmi = |key: &str| read(root.join("class/dmi/id").join(key));
    let secure_boot = glob(&root, "firmware/efi/efivars/SecureBoot-*")
        .first()
        .map_or(Value::Null, |file| std::fs::read(file).ok().and_then(|bytes| bytes.get(4).map(|byte| json!(*byte == 1))).unwrap_or(Value::Null));
    let mut packages = Vec::new();
    if which("pacman").is_some() {
        packages.push(format!("{} (pacman)", count_lines("pacman", &["-Qq"])));
    } else if which("rpm").is_some() {
        packages.push(format!("{} (rpm)", count_lines("rpm", &["-qa"])));
    } else if which("dpkg-query").is_some() {
        packages.push(format!("{} (dpkg)", count_lines("dpkg-query", &["-f", ".\n", "-W"])));
    }
    if which("flatpak").is_some() {
        let apps = count_lines("flatpak", &["list", "--app", "--columns=application"]);
        if apps > 0 {
            packages.push(format!("{apps} (flatpak)"));
        }
    }
    let log = read("/var/log/pacman.log");
    let mut stamps: Vec<String> = regex!(r"(?m)^\[([^\]]+)\] \[PACMAN\] Running 'pacman -S[^']*u")
        .captures_iter(&log).map(|found| found[1].to_owned()).collect();
    if stamps.is_empty() {
        stamps = regex!(r"(?m)^\[([^\]]+)\] \[ALPM\] (?:upgraded|installed) ").captures_iter(&log).map(|found| found[1].to_owned()).collect();
    }
    let mut qt: Vec<String> = ["/usr/lib", "/usr/lib64", "/usr/lib/aarch64-linux-gnu", "/usr/lib/x86_64-linux-gnu"]
        .iter()
        .flat_map(|folder| glob(Path::new(folder), "libQt6Core.so.6.*"))
        .map(|path| name(&path).rsplit(".so.").next().unwrap_or_default().to_owned())
        .collect();
    qt.sort();
    let plasma = command_line("plasmashell", &["--version"]);
    let plasma = plasma.strip_prefix("plasmashell ").unwrap_or(&plasma).trim().to_owned();
    let zone = std::fs::canonicalize("/etc/localtime")
        .map(|path| path.to_string_lossy().rsplit("zoneinfo/").next().unwrap_or_default().to_owned())
        .unwrap_or_default();
    let memory = meminfo_bytes();
    let swaps: Vec<String> = read("/proc/swaps").lines().skip(1).filter_map(|line| line.split_whitespace().next().map(str::to_owned)).collect();
    let uptime = read("/proc/uptime").split_whitespace().next().and_then(|text| text.parse::<f64>().ok()).unwrap_or(0.0);
    let omarchy = if which("omarchy-version").is_some() { command_line("omarchy-version", &[]) } else { String::new() };
    let system = uname();
    let env = |key: &str| std::env::var(key).unwrap_or_default();
    let desktop = [env("XDG_CURRENT_DESKTOP"), if plasma.is_empty() { String::new() } else { format!("Plasma {plasma}") }]
        .into_iter().filter(|text| !text.is_empty()).collect::<Vec<_>>().join(" ");
    let disks: Vec<Value> = glob(&root, "class/block/*")
        .iter()
        .filter(|block| {
            let disk = name(block);
            block.join("device").exists() && !block.join("partition").exists()
                && !["loop", "ram", "zram"].iter().any(|prefix| disk.starts_with(prefix))
                && numeric(block.join("size"), 1.0).unwrap_or(0.0) > 0.0
        })
        .map(|block| {
            let model = read(block.join("device/model"));
            json!({"name": name(block), "model": if model.is_empty() { read(block.join("device/name")) } else { model },
                   "size": numeric(block.join("size"), 1.0).unwrap_or(0.0) * 512.0,
                   "kind": if read(block.join("queue/rotational")) == "0" { "SSD" } else { "HDD" }})
        })
        .collect();
    let product = dmi("product_name");
    json!({
        "os": {"name": Some(os(&["PRETTY_NAME", "NAME"])).filter(|text| !text.is_empty()).unwrap_or_else(|| "Linux".into()),
               "version": os(&["VERSION", "VERSION_ID", "BUILD_ID"]), "id": os(&["ID"]), "like": os(&["ID_LIKE"]), "omarchy": omarchy},
        "kernel": system.release, "arch": system.machine, "hostname": system.node,
        "desktop": desktop, "session": env("XDG_SESSION_TYPE"), "qt": qt.last().cloned().unwrap_or_default(),
        "init": command_line("systemctl", &["--version"]).lines().next().unwrap_or_default().split(" (").next().unwrap_or_default(),
        "shell": Path::new(&env("SHELL")).file_name().map(|file| file.to_string_lossy().into_owned()).unwrap_or_default(),
        "locale": env("LANG"), "timezone": zone, "packages": packages.join(", "), "lastUpdate": stamps.last().cloned().unwrap_or_default(),
        "bootTime": unix_time() - uptime, "uptime": uptime,
        "machine": {"vendor": dmi("sys_vendor"),
                    "model": if product.is_empty() { read(root.join("firmware/devicetree/base/model")).trim_end_matches('\0').to_owned() } else { product },
                    "version": dmi("product_version")},
        "firmware": {"vendor": dmi("bios_vendor"), "version": dmi("bios_version"), "date": dmi("bios_date"),
                     "uefi": root.join("firmware/efi").exists(), "secureBoot": secure_boot},
        "cpu": cpu_identity(&root),
        "memory": {"total": memory.get("MemTotal"), "swap": memory.get("SwapTotal"), "swapDevices": swaps},
        "disks": disks,
    })
}

/// busctl --json wraps variants as {"type", "data"}; the plain data.
fn unwrap(value: &Value) -> Value {
    let mut value = value;
    while let Value::Object(map) = value {
        if map.len() == 2 && map.contains_key("type") && map.contains_key("data") {
            value = &map["data"];
        } else {
            break;
        }
    }
    value.clone()
}

fn unwrapped(interface: Option<&Value>) -> Map<String, Value> {
    interface.and_then(Value::as_object).map(|all| all.iter().map(|(key, value)| (key.clone(), unwrap(value))).collect()).unwrap_or_default()
}

fn kelvin(value: Option<&Value>) -> Value {
    match value.and_then(Value::as_f64) {
        Some(value) if value > 0.0 && !value.is_nan() => json!(((value - 273.15) * 10.0).round_ties_even() / 10.0),
        _ => Value::Null,
    }
}

// ATA SMART attribute ids worth showing by name.
fn ata_key_attribute(id: i64) -> Option<&'static str> {
    Some(match id {
        5 => "Reallocated sectors",
        9 => "Power-on hours",
        12 => "Power cycles",
        177 => "Wear levelling count",
        187 => "Reported uncorrectable",
        194 => "Temperature",
        196 => "Reallocation events",
        197 => "Pending sectors",
        198 => "Offline uncorrectable",
        199 => "CRC errors",
        231 => "SSD life left",
        233 => "Media wearout",
        241 => "Total written (LBAs)",
        242 => "Total read (LBAs)",
        _ => return None,
    })
}

fn shown(value: &Value) -> String {
    match value {
        Value::String(text) => text.clone(),
        other => other.to_string(),
    }
}

/// SMART health for every drive that reports it, read through UDisks (no root needed).
pub fn smart_info() -> Value {
    const UDISKS: &str = "org.freedesktop.UDisks2";
    let Some(objects) = bus_json(&["call", UDISKS, "/org/freedesktop/UDisks2", "org.freedesktop.DBus.ObjectManager", "GetManagedObjects"])
        .and_then(|reply| reply.get(0).cloned())
        .and_then(|objects| objects.as_object().cloned())
        .filter(|objects| !objects.is_empty())
    else {
        return json!({"available": false, "drives": []});
    };
    let mut devices: Map<String, Value> = Map::new();
    for interfaces in objects.values() {
        let block = interfaces.get("org.freedesktop.UDisks2.Block");
        if let Some(block) = block.filter(|_| interfaces.get("org.freedesktop.UDisks2.Partition").is_none()) {
            let drive = unwrap(block.get("Drive").unwrap_or(&Value::Null));
            let bytes: Vec<u8> = unwrap(block.get("PreferredDevice").unwrap_or(&Value::Null))
                .as_array().into_iter().flatten().filter_map(|byte| byte.as_u64().map(|byte| byte as u8)).collect();
            let device = String::from_utf8_lossy(&bytes).trim_end_matches('\0').to_owned();
            if let Some(drive) = drive.as_str().filter(|drive| *drive != "/" && !device.is_empty()) {
                devices.entry(drive.to_owned()).or_insert_with(|| json!(device.trim_start_matches("/dev/")));
            }
        }
    }
    let mut paths: Vec<&String> = objects.keys().collect();
    paths.sort();
    let mut drives = Vec::new();
    for path in paths {
        let interfaces = &objects[path];
        let info = unwrapped(interfaces.get("org.freedesktop.UDisks2.Drive"));
        let nvme = unwrapped(interfaces.get("org.freedesktop.UDisks2.NVMe.Controller"));
        let ata = unwrapped(interfaces.get("org.freedesktop.UDisks2.Drive.Ata"));
        if info.is_empty() || (nvme.is_empty() && !truthy(ata.get("SmartSupported"))) {
            continue;
        }
        let text = |map: &Map<String, Value>, key: &str| map.get(key).and_then(Value::as_str).unwrap_or("").to_owned();
        let mut drive = json!({
            "model": text(&info, "Model"), "serial": text(&info, "Serial"), "size": info.get("Size"),
            "device": devices.get(path).cloned().unwrap_or(json!("")), "kind": if nvme.is_empty() { "ata" } else { "nvme" },
            "rotational": info.get("RotationRate").and_then(Value::as_f64).unwrap_or(0.0) > 0.0,
        });
        let mut problems: Vec<String> = Vec::new();
        let null = Value::Null;
        if !nvme.is_empty() {
            let attributes = bus_json(&["call", UDISKS, path, "org.freedesktop.UDisks2.NVMe.Controller", "SmartGetAttributes", "a{sv}", "0"]);
            let values = unwrapped(attributes.as_ref().and_then(|reply| reply.get(0)));
            let value = |key: &str| values.get(key).unwrap_or(&null).clone();
            let warnings: Vec<Value> = nvme.get("SmartCriticalWarning").and_then(Value::as_array).into_iter().flatten()
                .filter(|item| truthy(Some(item))).cloned().collect();
            for (key, entry) in [
                ("updated", nvme.get("SmartUpdated").cloned().unwrap_or(Value::Null)), ("temperature", kelvin(nvme.get("SmartTemperature"))),
                ("warningTemp", kelvin(values.get("wctemp"))), ("criticalTemp", kelvin(values.get("cctemp"))),
                ("powerOnHours", nvme.get("SmartPowerOnHours").cloned().unwrap_or(Value::Null)),
                ("selftest", json!(text(&nvme, "SmartSelftestStatus"))), ("percentUsed", value("percent_used")),
                ("spare", value("avail_spare")), ("spareThreshold", value("spare_thresh")), ("dataRead", value("total_data_read")),
                ("dataWritten", value("total_data_written")), ("powerCycles", value("power_cycles")),
                ("unsafeShutdowns", value("unsafe_shutdowns")), ("mediaErrors", value("media_errors")),
                ("errorLogEntries", value("num_err_log_entries")), ("busyMinutes", value("ctrl_busy_time")),
                ("warningTempMinutes", value("warning_temp_time")), ("criticalTempMinutes", value("critical_temp_time")),
                ("criticalWarnings", json!(warnings)),
            ] {
                drive[key] = entry;
            }
            problems.extend(warnings.iter().map(|item| format!("critical warning: {}", shown(item))));
            if value("media_errors").as_f64().unwrap_or(0.0) > 0.0 {
                problems.push(format!("{} media errors", shown(&value("media_errors"))));
            }
            if let (Some(spare), Some(threshold)) = (value("avail_spare").as_f64(), value("spare_thresh").as_f64()) {
                if spare <= threshold {
                    problems.push("spare capacity at its threshold".into());
                }
            }
            if value("percent_used").as_f64().unwrap_or(0.0) >= 90.0 {
                problems.push(format!("{}% of rated life used", shown(&value("percent_used"))));
            }
        } else {
            let rows = bus_json(&["call", UDISKS, path, "org.freedesktop.UDisks2.Drive.Ata", "SmartGetAttributes", "a{sv}", "0"]);
            let mut attributes = Vec::new();
            for row in rows.as_ref().and_then(|reply| reply.get(0)).and_then(Value::as_array).into_iter().flatten() {
                let Some(row) = row.as_array().filter(|row| row.len() >= 8) else { continue };
                let id = row[0].as_i64().unwrap_or(0);
                let (value, threshold) = (row[3].as_i64().unwrap_or(0), row[5].as_i64().unwrap_or(0));
                let pretty = row[6].as_f64().unwrap_or(0.0);
                let unit = row[7].as_i64().unwrap_or(0);
                // UDisks' "pretty" value comes with a unit: 2 = ms, 3 = sectors, 4 = mK.
                let display = match unit {
                    2 => format!("{:.0} h", pretty / 3_600_000.0),
                    3 => format!("{} sectors", shown(&row[6])),
                    4 => format!("{:.0} °C", pretty / 1000.0 - 273.15),
                    _ => shown(&row[6]),
                };
                attributes.push(json!({
                    "id": id, "name": ata_key_attribute(id).map_or_else(|| row[1].clone(), |known| json!(known)), "value": row[3],
                    "worst": row[4], "threshold": row[5], "raw": row[6], "unit": unit, "shown": display,
                    "failing": threshold > 0 && 0 < value && value <= threshold, "key": ata_key_attribute(id).is_some(),
                }));
            }
            let hours = (ata.get("SmartPowerOnSeconds").and_then(Value::as_f64).unwrap_or(0.0) / 3600.0).round_ties_even() as i64;
            for (key, entry) in [
                ("updated", ata.get("SmartUpdated").cloned().unwrap_or(Value::Null)), ("temperature", kelvin(ata.get("SmartTemperature"))),
                ("powerOnHours", if hours == 0 { Value::Null } else { json!(hours) }), ("selftest", json!(text(&ata, "SmartSelftestStatus"))),
                ("badSectors", ata.get("SmartNumBadSectors").cloned().unwrap_or(Value::Null)),
                ("failing", json!(truthy(ata.get("SmartFailing")))),
                ("attributesFailing", ata.get("SmartNumAttributesFailing").cloned().unwrap_or(Value::Null)),
                ("attributes", json!(attributes)),
            ] {
                drive[key] = entry;
            }
            if truthy(ata.get("SmartFailing")) {
                problems.push("the drive predicts it will fail".into());
            }
            for (key, words) in [("SmartNumBadSectors", "bad sectors"), ("SmartNumAttributesFailing", "attributes failing")] {
                if ata.get(key).and_then(Value::as_f64).unwrap_or(0.0) > 0.0 {
                    problems.push(format!("{} {words}", shown(&ata[key])));
                }
            }
        }
        drive["problems"] = json!(problems);
        drives.push(drive);
    }
    json!({"available": true, "drives": drives})
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn lists() {
        assert_eq!(cpu_list("0-5,8"), [0, 1, 2, 3, 4, 5, 8]);
        assert_eq!(cpu_list(""), Vec::<i64>::new());
        assert_eq!(unwrap(&json!({"type": "v", "data": {"type": "s", "data": "x"}})), json!("x"));
        assert_eq!(kelvin(Some(&json!(310.15))), json!(37.0));
        assert_eq!(kelvin(Some(&json!(0))), Value::Null);
    }
}
