//! Temperatures, power sensors, fans, and heat slowdowns, from the kernel's thermal and hwmon classes.

use crate::util::*;
use serde_json::{json, Value};
use std::collections::{HashMap, HashSet};
use std::fs;

/// Prefer a measured package temperature, then control or core sensors.
pub fn cpu_sensor_rank(name: &str) -> Option<i32> {
    let name = name.to_lowercase().replace('_', "-");
    let (driver, label) = partition(&name, " · ");
    if ["coretemp", "k10temp", "zenpower"].contains(&driver) {
        if label == "tdie" || label.starts_with("package id ") {
            return Some(3);
        }
        return Some(if label == "tctl" { 2 } else { 1 });
    }
    if ["x86-pkg-temp", "cpu-package", "cpu-die"].contains(&driver) {
        return Some(3);
    }
    if driver == "cpu" || driver.starts_with("cpu-") {
        return Some(1);
    }
    if driver.starts_with("cpullc-") || driver.starts_with("cpuillc-") {
        return Some(0);
    }
    None
}

/// The display group a sensor belongs to, and how much it is preferred within it.
pub fn temperature_group(sensor: &Value) -> (String, i32) {
    let name = get_str(sensor, "name");
    if let Some(rank) = cpu_sensor_rank(name) {
        return ("CPU".into(), rank);
    }
    let normalized = name.to_lowercase().replace('_', "-");
    let (driver, label) = partition(&normalized, " · ");
    if driver == "nvme" || (driver.starts_with("nvme") && is_digits(&driver[4..])) {
        let group = sensor.get("device").and_then(Value::as_str).unwrap_or("NVMe");
        return (group.into(), i32::from(label == "composite"));
    }
    if ["gpuss-", "gpu-", "adreno-"].iter().any(|prefix| driver.starts_with(prefix)) || driver == "gpu" || driver == "amdgpu" {
        return ("GPU".into(), 0);
    }
    if regex!(r"^pm(?:cx|h)\d+").is_match(driver) {
        return ("Power management".into(), 0);
    }
    // Numbered probes within a Linux thermal-zone family describe one block.
    let family = regex!(r"(?:-\d+)*-thermal$").replace(driver, "");
    let known = match family.as_ref() {
        "aoss" => "AOSS",
        "camera" => "Camera",
        "ddr" => "Memory (DDR)",
        "nsphmx" => "NSP HMX",
        "nsphvx" => "NSP HVX",
        "qmx" => "QMX",
        "video" => "Video",
        "ath12k-hwmon" => "Wi-Fi",
        "qcom-battmgr-bat" => "Battery",
        "wsa884x" => "Audio amplifier",
        _ => "",
    };
    if !known.is_empty() {
        return (known.into(), 0);
    }
    if family != driver {
        return (family.into_owned(), 0);
    }
    (name.into(), 0)
}

/// The hottest sensor of each group, hottest first, and the groups at their limit.
pub fn display_temperatures(sensors: &[Value]) -> (Vec<Value>, Vec<Value>) {
    let mut display: HashMap<String, ((i32, f64), Value)> = HashMap::new();
    let mut alerts: HashMap<String, (f64, Value)> = HashMap::new();
    for sensor in sensors {
        let (group, rank) = temperature_group(sensor);
        let mut reading = sensor.clone();
        reading["name"] = json!(group);
        let value = get_f64(sensor, "value").unwrap_or(0.0);
        let choice = (rank, value);
        if display.get(&group).is_none_or(|(best, _)| choice.0 > best.0 || (choice.0 == best.0 && choice.1 > best.1)) {
            display.insert(group.clone(), (choice, reading.clone()));
        }
        if let Some(limit) = get_f64(sensor, "limit").filter(|limit| *limit > 0.0 && value >= *limit) {
            let excess = value - limit;
            if alerts.get(&group).is_none_or(|(worst, _)| excess > *worst) {
                alerts.insert(group, (excess, reading));
            }
        }
    }
    let mut summaries: Vec<Value> = display.into_values().map(|(_, reading)| reading).collect();
    summaries.sort_by(|a, b| {
        let key = |row: &Value| (-get_f64(row, "value").unwrap_or(0.0), get_str(row, "name").to_owned());
        key(a).partial_cmp(&key(b)).unwrap_or(std::cmp::Ordering::Equal)
    });
    let mut warnings: Vec<(f64, Value)> = alerts.into_values().collect();
    warnings.sort_by(|a, b| {
        (-a.0, get_str(&a.1, "name")).partial_cmp(&(-b.0, get_str(&b.1, "name"))).unwrap_or(std::cmp::Ordering::Equal)
    });
    (summaries, warnings.into_iter().map(|(_, reading)| reading).collect())
}

/// Every temperature and power sensor: thermal zones, then hwmon chips.
pub fn hardware() -> (Vec<Value>, Vec<Value>) {
    let root = sys();
    let (mut temperatures, mut power) = (Vec::new(), Vec::new());
    let mut sampled_zones = HashSet::new();
    for zone in glob(&root, "class/thermal/thermal_zone*") {
        let value = numeric(zone.join("temp"), 1000.0);
        let mut limits = Vec::new();
        for entry in fs::read_dir(&zone).into_iter().flatten().flatten() {
            let trip = entry.file_name().to_string_lossy().into_owned();
            if trip.starts_with("trip_point_") && trip.ends_with("_type") && matches!(read(zone.join(&trip)).as_str(), "hot" | "critical") {
                limits.push(numeric(zone.join(format!("{}_temp", &trip[..trip.len() - 5])), 1000.0));
            }
        }
        if let Some(value) = value {
            sampled_zones.insert(resolve(&zone));
            let kind = read(zone.join("type"));
            let limit = largest(limits.into_iter().flatten().filter(|limit| *limit > 0.0).map(|limit| -limit)).map(|limit| -limit);
            temperatures.push(json!({"name": if kind.is_empty() { name(&zone) } else { kind }, "value": value, "limit": limit}));
        }
    }
    let mut slow = crate::slow::SlowSensors::open();
    for chip in glob(&root, "class/hwmon/hwmon*") {
        let chip_path = resolve(&chip);
        let chip_name = Some(read(chip.join("name"))).filter(|text| !text.is_empty()).unwrap_or_else(|| name(&chip));
        let nvme_device = chip_path
            .components()
            .rev()
            .map(|part| part.as_os_str().to_string_lossy().into_owned())
            .find(|part| regex!(r"^nvme\d+$").is_match(part))
            .unwrap_or_default();
        for (prefix, divisor) in [("temp", 1000.0), ("power", 1_000_000.0)] {
            // The thermal subsystem can mirror the same sensor through hwmon.
            if prefix == "temp" && chip_path.parent().is_some_and(|parent| sampled_zones.contains(parent)) {
                continue;
            }
            for sensor in glob(&chip, &format!("{prefix}*_input")) {
                let reading = slow.read(&sensor, divisor);
                let Some(value) = reading.value else { continue };
                let file = name(&sensor);
                let channel = file.split('_').next().unwrap_or_default();
                let label = Some(read(chip.join(format!("{channel}_label")))).filter(|text| !text.is_empty()).unwrap_or_else(|| channel.into());
                let mut row = json!({"name": format!("{chip_name} · {label}"), "value": value,
                                     "limit": numeric(chip.join(format!("{channel}_crit")), divisor)});
                if !nvme_device.is_empty() {
                    row["device"] = json!(format!("NVMe {nvme_device}"));
                }
                if reading.stale {
                    row["stale"] = json!(true);
                }
                if prefix == "temp" { temperatures.push(row) } else { power.push(row) }
            }
        }
    }
    slow.save();
    (temperatures, power)
}

pub fn fan_speeds() -> Vec<Value> {
    let mut fans = Vec::new();
    let mut slow = crate::slow::SlowSensors::open();
    for chip in glob(&sys(), "class/hwmon/hwmon*") {
        let chip_name = Some(read(chip.join("name"))).filter(|text| !text.is_empty()).unwrap_or_else(|| name(&chip));
        // hwmon numbers can change between boots, so the id uses the device path.
        let device = if chip.join("device").exists() {
            resolve(&chip.join("device"))
        } else {
            resolve(&chip).parent().map(|parent| parent.to_path_buf()).unwrap_or_default()
        };
        for sensor in glob(&chip, "fan*_input") {
            let file = name(&sensor);
            let channel = file.trim_end_matches("_input");
            let label = Some(read(chip.join(format!("{channel}_label")))).filter(|text| !text.is_empty()).unwrap_or_else(|| channel.into());
            let reading = slow.read(&sensor, 1.0);
            let value = reading.value.filter(|value| *value >= 0.0);
            let mut row = json!({"id": format!("{}:{chip_name}:{channel}", device.display()), "channel": channel,
                                 "name": format!("{chip_name} · {label}"), "value": value});
            if reading.stale {
                row["stale"] = json!(true);
            }
            fans.push(row);
        }
    }
    slow.save();
    fans
}

/// Parts the kernel or a driver is slowing down because of heat. Ordinary power limits don't count.
pub fn slowdowns(gpus: &[Value]) -> Value {
    let root = sys();
    let mut active = std::collections::BTreeSet::new();
    let mut available = false;
    for device in glob(&root, "class/thermal/cooling_device*") {
        let kind = read(device.join("type"));
        if regex!(r"^(?:(thermal-)?(cpufreq|cpuidle|devfreq)-|Processor$|intel_powerclamp$)").is_match(&kind) {
            available = true;
            if numeric(device.join("cur_state"), 1.0).unwrap_or(0.0) > 0.0 {
                active.insert(if !kind.contains("devfreq") {
                    "CPU".to_owned()
                } else if kind.contains("gpu") {
                    "GPU".to_owned()
                } else {
                    kind.rsplit("devfreq-").next().unwrap_or_default().to_owned()
                });
            }
        }
    }
    // Intel counts the time spent throttled; the dashboard compares two samples.
    let cpu_ms = numeric(root.join("devices/system/cpu/cpu0/thermal_throttle/package_throttle_total_time_ms"), 1.0);
    for card in glob(&root, "class/drm/card[0-9]") {
        // Asking a sleeping GPU would wake it.
        if !matches!(read(card.join("device/power/runtime_status")).as_str(), "active" | "unsupported") {
            continue;
        }
        for pattern in ["gt/gt*/throttle_reason_thermal", "gt/gt*/throttle_reason_prochot",
                        "device/tile*/gt*/freq*/throttle/reason_thermal", "device/tile*/gt*/freq*/throttle/reason_prochot"] {
            for path in glob(&card, pattern) {
                available = true;
                if read(path) == "1" {
                    active.insert("GPU".to_owned());
                }
            }
        }
    }
    for gpu in gpus {
        if gpu.get("heatSlowdown").is_some() {
            available = true;
            if truthy(gpu.get("heatSlowdown")) || truthy(gpu.get("heatSlowdownHard")) {
                active.insert("GPU".to_owned());
            }
        }
    }
    json!({"active": active, "available": available || cpu_ms.is_some(), "cpuMs": cpu_ms})
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn heat_slowdowns() {
        let folder = std::env::temp_dir().join(format!("shrew-slowdowns-{}", std::process::id()));
        for (index, (kind, state)) in [("cpufreq-cpu0", 3), ("devfreq-3d00000.gpu", 0), ("Fan", 5), ("intel_powerclamp", -1)].iter().enumerate() {
            let device = folder.join(format!("class/thermal/cooling_device{index}"));
            fs::create_dir_all(&device).unwrap();
            fs::write(device.join("type"), kind).unwrap();
            fs::write(device.join("cur_state"), state.to_string()).unwrap();
        }
        set_sys(&folder);
        assert_eq!(slowdowns(&[]), json!({"active": ["CPU"], "available": true, "cpuMs": null}));
        assert_eq!(slowdowns(&[json!({"heatSlowdown": true, "heatSlowdownHard": false})])["active"], json!(["CPU", "GPU"]));
        fs::remove_dir_all(folder).unwrap();
    }

    #[test]
    fn groups() {
        let group = |name: &str| temperature_group(&json!({"name": name})).0;
        assert_eq!(temperature_group(&json!({"name": "k10temp · Tctl"})), ("CPU".into(), 2));
        assert_eq!(group("nvme · Composite"), "NVMe");
        assert_eq!(temperature_group(&json!({"name": "nvme · Composite", "device": "NVMe nvme0"})), ("NVMe nvme0".into(), 1));
        assert_eq!(group("gpuss-3-thermal"), "GPU");
        assert_eq!(group("pmh0110-thermal"), "Power management");
        assert_eq!(group("camera-0-thermal"), "Camera");
        assert_eq!(group("mystery-2-thermal"), "mystery");
        assert_eq!(group("acpitz · temp1"), "acpitz · temp1");
        let (shown, alerts) = display_temperatures(&[
            json!({"name": "cpu-0-0-thermal", "value": 60.0, "limit": 95.0}),
            json!({"name": "x86_pkg_temp", "value": 55.0, "limit": 50.0}),
            json!({"name": "acpitz", "value": 70.0, "limit": null}),
        ]);
        assert_eq!(shown.iter().map(|row| get_str(row, "name")).collect::<Vec<_>>(), ["acpitz", "CPU"]);
        assert_eq!(shown[1]["value"], json!(55.0));
        assert_eq!(alerts.len(), 1);
    }
}
