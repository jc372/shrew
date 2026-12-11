//! The battery, from sysfs every sample and from UPower for its history, plus the power profile.

use crate::util::*;
use serde_json::{json, Map, Value};
use std::path::PathBuf;

pub fn battery_supplies() -> Vec<PathBuf> {
    glob(&sys(), "class/power_supply/*")
        .into_iter()
        .filter(|supply| {
            read(supply.join("type")) == "Battery" && read(supply.join("scope")) != "Device" && read(supply.join("present")) != "0"
        })
        .collect()
}

/// The largest battery's live reading, or an empty object.
pub fn battery_sysfs() -> Map<String, Value> {
    let mut best: Option<Map<String, Value>> = None;
    for supply in battery_supplies() {
        let value = |file: &str, divisor: f64| numeric(supply.join(file), divisor);
        let charge = value("energy_now", 1e6);
        let full = value("energy_full", 1e6);
        let voltage = value("voltage_now", 1e6);
        let current = value("current_now", 1e6);
        let mut watts = value("power_now", 1e6);
        if watts.is_none() {
            if let (Some(current), Some(voltage)) = (current, voltage) {
                watts = Some(current * voltage);
            }
        }
        let watts = watts.map(f64::abs);
        let mut percent = value("capacity", 1.0);
        if percent.is_none() {
            if let (Some(charge), Some(full)) = (charge, full.filter(|full| *full > 0.0)) {
                percent = Some((100.0 * charge / full).min(100.0));
            }
        }
        let state = read(supply.join("status"));
        let discharging = state == "Discharging";
        let remaining = if discharging {
            charge
        } else if state == "Charging" && full.is_some_and(|full| full != 0.0) {
            charge.map(|charge| full.unwrap() - charge)
        } else {
            None
        };
        let seconds = match (remaining, watts) {
            (Some(remaining), Some(watts)) if watts > 0.1 => Some((remaining / watts * 3600.0).max(0.0)),
            _ => None,
        };
        let model = read(supply.join("model_name"));
        let row = json!({
            "name": if model.is_empty() { name(&supply) } else { model }, "state": state,
            "percentage": percent, "watts": watts, "energy": charge, "full": full,
            "design": value("energy_full_design", 1e6), "voltage": voltage, "cycles": value("cycle_count", 1.0),
            "start": value("charge_control_start_threshold", 1.0), "end": value("charge_control_end_threshold", 1.0),
            "temperature": value("temp", 10.0), "onBattery": discharging, "seconds": seconds,
        });
        let size = |row: &Map<String, Value>| get_f64(&Value::Object(row.clone()), "full").unwrap_or(0.0);
        let row = row.as_object().cloned().unwrap();
        if best.as_ref().is_none_or(|best| size(&row) > size(best)) {
            best = Some(row);
        }
    }
    best.unwrap_or_default()
}

const UPOWER: &str = "org.freedesktop.UPower";
const UPOWER_PATH: &str = "/org/freedesktop/UPower";
const DEVICE: &str = "org.freedesktop.UPower.Device";

/// The battery page: the live reading improved by UPower, the power profile, and `hours` of charge and draw history.
pub fn battery_snapshot(hours: i64) -> Value {
    let mut battery = battery_sysfs();
    let devices = bus_json(&["call", UPOWER, UPOWER_PATH, UPOWER, "EnumerateDevices"]);
    let mut device = String::new();
    let mut best = Map::new();
    let candidates = devices.as_ref().and_then(|reply| reply.get(0)).and_then(Value::as_array).cloned().unwrap_or_default();
    for candidate in candidates.iter().filter_map(Value::as_str) {
        if !candidate.contains("/battery_") {
            continue;
        }
        let result = bus_json(&["call", UPOWER, candidate, "org.freedesktop.DBus.Properties", "GetAll", "s", DEVICE]);
        let props: Map<String, Value> = result
            .as_ref()
            .and_then(|reply| reply.get(0))
            .and_then(Value::as_object)
            .map(|all| all.iter().map(|(key, value)| (key.clone(), value.get("data").cloned().unwrap_or(Value::Null))).collect())
            .unwrap_or_default();
        let energy = |props: &Map<String, Value>| props.get("EnergyFull").and_then(Value::as_f64).unwrap_or(0.0);
        if truthy(props.get("PowerSupply")) && truthy(props.get("IsPresent")) && (best.is_empty() || energy(&props) > energy(&best)) {
            device = candidate.to_owned();
            best = props;
        }
    }
    if !best.is_empty() {
        let state = best.get("State").and_then(Value::as_i64);
        let on_battery = bus_json(&["get-property", UPOWER, UPOWER_PATH, UPOWER, "OnBattery"]);
        let model = best.get("Model").and_then(Value::as_str).filter(|text| !text.is_empty()).map(str::to_owned)
            .or_else(|| battery.get("name").and_then(Value::as_str).filter(|text| !text.is_empty()).map(str::to_owned))
            .unwrap_or_else(|| "Battery".into());
        battery.insert("name".into(), json!(model));
        let named = match state {
            Some(1) => "Charging",
            Some(2) => "Discharging",
            Some(3) => "Empty",
            Some(4) => "Fully charged",
            Some(5) => "Pending charge",
            Some(6) => "Pending discharge",
            _ => "",
        };
        if !named.is_empty() {
            battery.insert("state".into(), json!(named));
        } else if !battery.contains_key("state") {
            battery.insert("state".into(), Value::Null);
        }
        let percentage = best.get("Percentage").cloned().unwrap_or_else(|| battery.get("percentage").cloned().unwrap_or(Value::Null));
        battery.insert("percentage".into(), percentage);
        battery.insert("onBattery".into(), match on_battery {
            Some(Value::Bool(flag)) => json!(flag),
            _ => json!(state == Some(2)),
        });
        for (key, prop) in [("watts", "EnergyRate"), ("energy", "Energy"), ("full", "EnergyFull"), ("design", "EnergyFullDesign"),
                            ("voltage", "Voltage"), ("cycles", "ChargeCycles"), ("start", "ChargeStartThreshold"),
                            ("end", "ChargeEndThreshold"), ("temperature", "Temperature")] {
            let Some(value) = best.get(prop).filter(|value| value.is_number()).and_then(Value::as_f64) else { continue };
            let positive = !["full", "design", "temperature"].contains(&key) || value > 0.0;
            let percent = !["start", "end"].contains(&key) || value <= 100.0;
            if value >= 0.0 && positive && percent {
                battery.insert(key.into(), best[prop].clone());
            }
        }
        let seconds = match state {
            Some(2) => best.get("TimeToEmpty"),
            Some(1) => best.get("TimeToFull"),
            _ => None,
        }
        .and_then(Value::as_f64)
        .filter(|seconds| *seconds > 0.0 && *seconds <= 7.0 * 86400.0);
        battery.insert("seconds".into(), seconds.map_or(Value::Null, |_| best[if state == Some(2) { "TimeToEmpty" } else { "TimeToFull" }].clone()));
    }

    let mut profile = Value::Null;
    for (provider, object) in [("org.freedesktop.UPower.PowerProfiles", format!("{UPOWER_PATH}/PowerProfiles")),
                               ("net.hadess.PowerProfiles", "/net/hadess/PowerProfiles".to_owned())] {
        profile = bus_json(&["get-property", provider, &object, provider, "ActiveProfile"]).unwrap_or(Value::Null);
        if profile.as_str().is_some_and(|text| !text.is_empty()) {
            break;
        }
    }
    let home = std::env::var_os("HOME").map(PathBuf::from).unwrap_or_default();
    let mut state = std::env::var_os("XDG_STATE_HOME").filter(|text| !text.is_empty()).map_or_else(|| home.join(".local/state"), PathBuf::from);
    if which("omarchy-powerprofiles-set").is_some() {
        state = std::env::var_os("OMARCHY_POWERPROFILES_STATE_DIR")
            .filter(|text| !text.is_empty())
            .map_or_else(|| state.join("omarchy/powerprofiles"), PathBuf::from);
    } else {
        state = state.join("com.github.jc372.power");
    }

    let history = |metric: &str| -> Vec<Value> {
        if device.is_empty() {
            return Vec::new();
        }
        let span = (hours * 3600).to_string();
        let result = bus_json(&["call", UPOWER, &device, DEVICE, "GetHistory", "suu", metric, &span, "60"]);
        let mut rows: Vec<Value> = result
            .as_ref()
            .and_then(|reply| reply.get(0))
            .and_then(Value::as_array)
            .into_iter()
            .flatten()
            .filter(|row| row.get(2).and_then(Value::as_f64) != Some(0.0))
            .map(|row| json!([row[0], row[1]]))
            .collect();
        rows.sort_by(|a, b| a[0].as_f64().partial_cmp(&b[0].as_f64()).unwrap_or(std::cmp::Ordering::Equal));
        rows
    };

    // A battery whose firmware stopped answering times out, or keeps returning a frozen reading:
    // under half a watt while discharging is not something a running laptop draws.
    let problem = if timed_out().iter().any(|path| path.contains("/power_supply/")) {
        "timeout"
    } else if battery.get("state").and_then(Value::as_str) == Some("Discharging")
        && battery.get("watts").and_then(Value::as_f64).is_some_and(|watts| watts < 0.5)
    {
        "implausible"
    } else {
        ""
    };
    battery.insert("problem".into(), json!(problem));
    json!({"battery": battery, "profile": profile, "savedAc": read(state.join("ac")), "savedBattery": read(state.join("battery")),
           "charge": history("charge"), "rate": history("rate")})
}

// Memory and cache clocks that devfreq names after their bus, not a device.
const BUS_NAMES: [(&str, &str); 5] =
    [("ddr", "Memory"), ("llcc", "System cache"), ("l3", "CPU cache"), ("cpu-llcc", "CPU to cache"), ("llcc-ddr", "Cache to memory")];

/// Per cpufreq policy: its CPUs, ms at each clock since boot ([[MHz, ms], ...]) and its CPUs' idle µs.
fn cpu_clusters() -> Vec<Value> {
    let root = sys();
    let mut policies = glob(&root, "devices/system/cpu/cpufreq/policy*");
    policies.sort_by_key(|policy| name(policy)[6..].parse::<i64>().unwrap_or(0));
    policies
        .iter()
        .map(|policy| {
            let cpus: Vec<i64> = read(policy.join("related_cpus")).split_whitespace().filter_map(|cpu| cpu.parse().ok()).collect();
            // time_in_state counts 10 ms units, by kHz.
            let mut residency: Vec<(f64, i64)> = regex!(r"(?m)^(\d+)\s+(\d+)$")
                .captures_iter(&read(policy.join("stats/time_in_state")))
                .filter_map(|found| Some((found[1].parse::<f64>().ok()? / 1000.0, found[2].parse::<i64>().ok()? * 10)))
                .collect();
            residency.sort_by(|a, b| a.partial_cmp(b).unwrap_or(std::cmp::Ordering::Equal));
            let idle: i64 = cpus
                .iter()
                .flat_map(|cpu| glob(&root, &format!("devices/system/cpu/cpu{cpu}/cpuidle/state*")))
                .filter_map(|state| integer(&read(state.join("time"))))
                .sum::<i128>() as i64;
            json!({"name": name(policy), "cpus": cpus, "residency": residency,
                   "clock": numeric(policy.join("scaling_cur_freq"), 1000.0), "idle": idle})
        })
        .collect()
}

/// devfreq clocks that aren't a graphics card's (the GPU page has those): memory, caches and interconnects.
fn bus_clocks() -> Vec<Value> {
    let mut rows = Vec::new();
    for devfreq in glob(&sys(), "class/devfreq/*") {
        let device = name(&devfreq);
        if devfreq.join("device/drm").exists() || device.contains("gpu") {
            continue;
        }
        let residency = crate::gpu::clock_residency(&devfreq);
        // Some entries count votes or percentages rather than Hz: a "clock" under 1 MHz isn't one.
        if residency.last().is_none_or(|(clock, _)| *clock < 1.0) {
            continue;
        }
        let label = BUS_NAMES.iter().find(|(bus, _)| *bus == device).map_or(device.as_str(), |(_, label)| label);
        rows.push(json!({"name": device, "label": label, "residency": residency,
                         "clock": numeric(devfreq.join("cur_freq"), 1e6)}));
    }
    rows
}

/// The built-in screen's brightness as a share of its maximum, or None without a backlight.
fn screen_backlight() -> Option<f64> {
    for light in glob(&sys(), "class/backlight/*") {
        let level = numeric(light.join("actual_brightness"), 1.0).or_else(|| numeric(light.join("brightness"), 1.0));
        if let (Some(level), Some(top)) = (level, numeric(light.join("max_brightness"), 1.0).filter(|top| *top != 0.0)) {
            return Some(100.0 * level / top);
        }
    }
    None
}

/// What keeps the hardware awake. Cumulative counters; the dashboard compares two samples.
pub fn power_parts() -> Value {
    json!({"clusters": cpu_clusters(), "buses": bus_clocks(), "backlight": screen_backlight()})
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::fs;

    #[test]
    fn parts() {
        let folder = std::env::temp_dir().join(format!("shrew-power-parts-{}", std::process::id()));
        let policy = folder.join("devices/system/cpu/cpufreq/policy4");
        fs::create_dir_all(policy.join("stats")).unwrap();
        fs::write(policy.join("related_cpus"), "4 5\n").unwrap();
        fs::write(policy.join("scaling_cur_freq"), "1200000\n").unwrap();
        fs::write(policy.join("stats/time_in_state"), "600000 300\n1200000 50\n").unwrap();
        for (cpu, times) in [(4, [100, 900]), (5, [50, 0])] {
            for (index, value) in times.iter().enumerate() {
                let state = folder.join(format!("devices/system/cpu/cpu{cpu}/cpuidle/state{index}"));
                fs::create_dir_all(&state).unwrap();
                fs::write(state.join("time"), format!("{value}\n")).unwrap();
            }
        }
        for (device, table) in [
            ("ddr", "*  547000000:  0  0  4000\n  2736000000:  0  0  250\n"),
            ("ddr-qos", "*  1:  0  0  10\n  100:  0  0  5\n"),
            ("3d00000.gpu", "*  310000000:  0  0  10\n"),
        ] {
            let devfreq = folder.join("class/devfreq").join(device);
            fs::create_dir_all(&devfreq).unwrap();
            fs::write(devfreq.join("trans_stat"), format!("     From  :   To\n{table}Total transition : 3\n")).unwrap();
            fs::write(devfreq.join("cur_freq"), "547000000\n").unwrap();
        }
        let light = folder.join("class/backlight/panel");
        fs::create_dir_all(&light).unwrap();
        fs::write(light.join("actual_brightness"), "512\n").unwrap();
        fs::write(light.join("max_brightness"), "2048\n").unwrap();
        set_sys(&folder);
        let parts = power_parts();
        assert_eq!(parts["clusters"], json!([{"name": "policy4", "cpus": [4, 5], "residency": [[600.0, 3000], [1200.0, 500]],
                                              "clock": 1200.0, "idle": 1050}]));
        // Vote counts and the GPU's own clock are left out; the GPU page has the GPU.
        assert_eq!(parts["buses"], json!([{"name": "ddr", "label": "Memory", "residency": [[547.0, 4000], [2736.0, 250]], "clock": 547.0}]));
        assert_eq!(parts["backlight"], json!(25.0));
        set_sys(&folder.join("missing"));
        assert_eq!(power_parts(), json!({"clusters": [], "buses": [], "backlight": null}));
        fs::remove_dir_all(folder).unwrap();
    }
}
