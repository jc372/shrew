//! Kernel trouble, for the Kernel page: PCIe error counters (sysfs), the kernel log's warnings and errors this boot
//! (journalctl, read from where the last run stopped), grouped by where they come from, whether the previous boot
//! ended cleanly, and alerts for what is unusual. `sample --kernel`.

use crate::history::folders;
use crate::util::*;
use serde_json::{json, Map, Value};
use std::fs;
use std::path::Path;

/// Seconds a warning keeps its alert after its last line.
const RECENT: f64 = 30.0 * 60.0;
/// Lines from one source within FLOOD_WINDOW that count as a flood.
const FLOOD_LINES: usize = 100;
const FLOOD_WINDOW: f64 = 10.0 * 60.0;
/// Errors first seen after this much uptime are new trouble, not start-up noise.
const SETTLED: f64 = 5.0 * 60.0;
const KEPT_LINES: usize = 40;
const KEPT_GROUPS: usize = 200;
/// The most lines read in one run: a flood is counted from its newest lines, not replayed in full.
const READ_LIMIT: &str = "20000";

/// What a line is about, and how bad that kind is: "bad", "warn" or "info".
pub fn classify(message: &str) -> (&'static str, &'static str) {
    if regex!(r"(?i)\b(oops|kernel panic|soft lockup|hard lockup|blocked for more than \d+ seconds|rcu_\w*.*stall|watchdog: bug)\b|\bBUG:").is_match(message) {
        ("crash", "bad")
    } else if message.starts_with("Kernel warning: ") {
        ("crash", "warn")
    } else if regex!(r"\bAER\b|PCIe Bus Error").is_match(message) {
        ("pcie", if regex!(r"(?i)uncorrect|fatal").is_match(message) { "bad" } else { "warn" })
    } else if regex!(r"(?i)nvme\S* .*(timeout|reset|abort)|I/O error|blk_update_request|EXT4-fs error|BTRFS (error|critical)").is_match(message) {
        ("storage", "bad")
    } else if regex!(r"(?i)\busb .*(error -71|error -110|unable to enumerate|device descriptor read|not accepting address)").is_match(message) {
        ("usb", "warn")
    } else if regex!(r"(?i)critical temperature|thermal.*(shutdown|critical)|temperature above threshold").is_match(message) {
        ("thermal", "warn")
    } else if regex!(r"(?i)out of memory|oom-kill|page allocation failure").is_match(message) {
        ("memory", "warn")
    } else if regex!(r"(?i)firmware").is_match(message) {
        ("firmware", "info")
    } else {
        ("other", "info")
    }
}

/// The device or driver a kernel line names before its first ": ", such as "nvme nvme0" or "pcieport 0005:00:00.0".
pub fn source(message: &str) -> String {
    if message.starts_with("Kernel warning: ") {
        return "kernel".into();
    }
    match message.split_once(": ") {
        Some((head, _)) if head.len() <= 64 && head.split(' ').count() <= 3 && !head.contains('[') => head.to_owned(),
        _ => message.split([' ', ':']).next().unwrap_or("").to_owned(),
    }
}

/// The part of the computer a line is about, for grouping on the Kernel page. Checked in order: the first match wins.
pub fn area(source: &str, message: &str, kind: &str) -> &'static str {
    let text = format!("{source} {message}");
    let matches = |pattern: &regex::Regex| pattern.is_match(&text);
    match kind {
        "crash" => return "Kernel",
        "pcie" => return "PCIe",
        "storage" => return "Storage",
        "usb" => return "USB",
        "thermal" => return "Heat",
        "memory" => return "Memory",
        _ => {}
    }
    if matches(regex!(r"(?i)^(snd|alsa|asoc|wsa|wcd|q6apm|q6prm|q6asm|apr\b|soundwire|sdw|hdmi-audio|audio|lpass)")) {
        "Audio"
    } else if matches(regex!(r"(?i)^(msm|drm|dpu|msm_dpu|adreno|gpu|panel|edp|\[drm\]|display|backlight|hdmi|dp\b)")) {
        "Display & GPU"
    } else if matches(regex!(r"(?i)^(ath\d+|wl\w+|wlan|cfg80211|mac80211|iwl|mt7\w*|rtw|brcm|bluetooth|hci\d|btqca|btusb|r8169|igc|e1000|eth\d|en\w+:)|wireless extensions")) {
        "Wi-Fi & Bluetooth"
    } else if matches(regex!(r"(?i)^(qcom-camss|camss|qcom-iris|iris|venus|v4l2|uvcvideo|ov\w+|hm\d+|imx\d+|video)")) {
        "Camera & video"
    } else if matches(regex!(r"(?i)^(nvme|ata|scsi|sd \d|blk|btrfs|ext4|xfs|ufs|mmc|dm-|device-mapper)")) {
        "Storage"
    } else if matches(regex!(r"(?i)^(pci|pcieport|qcom-pcie|nvidia-pci)")) {
        "PCIe"
    } else if matches(regex!(r"(?i)^(usb|xhci|dwc3|typec|ucsi|qcom_pmic_glink|pmic_glink|ps883x|thunderbolt|ptn3222)")) {
        "USB"
    } else if matches(regex!(r"(?i)^(i2c_hid|hid|input|atkbd|psmouse|asus|keyboard|touchpad|elan|goodix)")) {
        "Keyboard & input"
    } else if matches(regex!(r"(?i)^(qcom_battmgr|battery|power_supply|regulator|.*regulator|arm-scmi|scmi|cpufreq|qcom-cpufreq|pmic|qcom_pm|rpm|interconnect|icc)")) {
        "Power"
    } else if matches(regex!(r"(?i)^(thermal|tsens|qcom-spmi-temp)")) {
        "Heat"
    } else if matches(regex!(r"(?i)^(qcom_q6v5|remoteproc|rproc|firmware|faux_driver|efi|acpi|platform|deferred|i2c|geni|spi|gpio|pinctrl|clk|smp2p|qcom_|qcom-smem|qrtr|gicv\d|pm\b|arm-smmu|iommu|cpu features|integrity)")) {
        "System & firmware"
    } else {
        "Other"
    }
}

/// The parts of a crash report around its headline: module list, registers, stack frames.
fn trace_detail(message: &str) -> bool {
    message.starts_with([' ', '\t'])
        || regex!(r"^(Call trace:|---\[ end trace|Modules linked in:|CPU: \d+ |Tainted: |Hardware name:|Workqueue:|pstate:|pc :|lr :|sp :|x\d+ *:|Code: )").is_match(message)
}

/// The line with its numbers taken out, so repeats with a different count or address group together.
fn pattern(message: &str) -> String {
    regex!(r"0x[0-9a-fA-F]+|\d+").replace_all(message, "#").into_owned()
}

fn message_text(entry: &Value) -> String {
    match &entry["MESSAGE"] {
        Value::String(text) => text.clone(),
        Value::Array(bytes) => String::from_utf8_lossy(&bytes.iter().filter_map(|byte| byte.as_u64().map(|b| b as u8)).collect::<Vec<_>>()).into_owned(),
        _ => String::new(),
    }
}

fn number_field(entry: &Value, key: &str) -> f64 {
    entry[key].as_str().and_then(|text| text.parse::<f64>().ok()).unwrap_or(0.0)
}

/// Adds journal entries (journalctl -o json lines) to the saved state: groups, the newest lines and the cursor.
pub fn absorb(state: &mut Map<String, Value>, lines: &str, now: f64) {
    let mut groups = state.remove("groups").and_then(|groups| groups.as_object().cloned()).unwrap_or_default();
    let mut recent: Vec<Value> = state.remove("lines").and_then(|lines| lines.as_array().cloned()).unwrap_or_default();
    for line in lines.lines() {
        let Ok(entry) = serde_json::from_str::<Value>(line) else { continue };
        if let Some(cursor) = entry["__CURSOR"].as_str() {
            state.insert("cursor".into(), json!(cursor));
        }
        let mut message = message_text(&entry);
        // A kernel warning spans many lines, from "cut here" to "end trace": keep its reason and where it fired as
        // one line, and drop the module list, registers and stack.
        if message.contains("------------[ cut here ]------------") {
            state.insert("report".into(), json!({}));
            continue;
        }
        if let Some(Value::Object(report)) = state.get_mut("report") {
            if let Some(place) = message.strip_prefix("WARNING: ") {
                let place = place.split(", CPU#").next().unwrap_or(place).split(" at ").last().unwrap_or(place);
                report.insert("place".into(), json!(place));
            } else if !report.contains_key("reason") && !trace_detail(&message) {
                report.insert("reason".into(), json!(message));
            }
            if !message.starts_with("---[ end trace") {
                continue;
            }
            let reason = report.get("reason").and_then(Value::as_str).unwrap_or("no reason given").to_owned();
            message = match report.get("place").and_then(Value::as_str) {
                Some(place) => format!("Kernel warning: {reason} (in {place})"),
                None => format!("Kernel warning: {reason}"),
            };
            state.remove("report");
        } else if trace_detail(&message) {
            continue;
        }
        if message.is_empty() {
            continue;
        }
        let at = number_field(&entry, "__MONOTONIC_TIMESTAMP") / 1e6;
        let clock = number_field(&entry, "__REALTIME_TIMESTAMP") / 1e6;
        let priority = number_field(&entry, "PRIORITY") as i64;
        let (kind, severity) = classify(&message);
        let from = source(&message);
        let key = format!("{from}\u{1}{}", pattern(&message));
        let group = groups.entry(key).or_insert_with(|| json!({
            "source": from, "kind": kind, "severity": severity, "priority": priority, "count": 0, "first": at, "times": [],
            "area": area(&from, &message, kind),
        }));
        let group = group.as_object_mut().unwrap();
        group.insert("count".into(), json!(group["count"].as_i64().unwrap_or(0) + 1));
        group.insert("last".into(), json!(at));
        group.insert("clock".into(), json!(clock));
        group.insert("message".into(), json!(message));
        if priority < group["priority"].as_i64().unwrap_or(7) {
            group.insert("priority".into(), json!(priority));
        }
        if let Some(Value::Array(times)) = group.get_mut("times") {
            times.push(json!(at));
        }
        recent.push(json!({"time": clock, "priority": priority, "source": from, "kind": kind, "message": message}));
    }
    // Keep only what the alerts need: timestamps within the flood window, the newest lines, the busiest groups.
    for group in groups.values_mut() {
        if let Some(Value::Array(times)) = group.get_mut("times") {
            times.retain(|time| time.as_f64().unwrap_or(0.0) > now - FLOOD_WINDOW);
        }
    }
    if groups.len() > KEPT_GROUPS {
        let mut ranked: Vec<(String, Value)> = groups.into_iter().collect();
        ranked.sort_by(|a, b| b.1["last"].as_f64().partial_cmp(&a.1["last"].as_f64()).unwrap_or(std::cmp::Ordering::Equal));
        ranked.truncate(KEPT_GROUPS);
        groups = ranked.into_iter().collect();
    }
    let skip = recent.len().saturating_sub(KEPT_LINES);
    recent.drain(..skip);
    state.insert("groups".into(), Value::Object(groups));
    state.insert("lines".into(), Value::Array(recent));
}

/// Alerts from the groups and PCIe counters: `[{"severity", "kind", "text"}]`, worst first.
pub fn alerts(state: &Map<String, Value>, pcie: &[Value], now: f64) -> Vec<Value> {
    let mut found: Vec<Value> = Vec::new();
    // Each alert has a key and a mark that grows when there is more of it, so a cleared alert comes back only for
    // something new: a later line, more PCIe errors.
    let mut add = |severity: &str, kind: &str, text: String, key: &str, mark: f64| {
        found.push(json!({"severity": severity, "kind": kind, "text": text, "key": key, "mark": mark}))
    };
    for device in pcie {
        let (fatal, nonfatal, correctable) = (device["fatal"].as_i64().unwrap_or(0), device["nonfatal"].as_i64().unwrap_or(0), device["correctable"].as_i64().unwrap_or(0));
        let name = format!("{}{}", get_str(device, "address"), device["label"].as_str().map(|label| format!(" ({label})")).unwrap_or_default());
        if fatal + nonfatal > 0 {
            add("bad", "pcie", format!("{} uncorrectable PCIe errors on {name}", fatal + nonfatal), &format!("pcie {name}"), (fatal + nonfatal + correctable) as f64);
        } else if correctable > 0 {
            add("warn", "pcie", format!("{correctable} correctable PCIe errors on {name} this boot"), &format!("pcie {name}"), correctable as f64);
        }
    }
    let empty = Map::new();
    let groups = state.get("groups").and_then(Value::as_object).unwrap_or(&empty);
    for (key, group) in groups {
        let (kind, severity) = (get_str(group, "kind"), get_str(group, "severity"));
        let last = group["last"].as_f64().unwrap_or(0.0);
        let first = group["first"].as_f64().unwrap_or(0.0);
        let count = group["count"].as_i64().unwrap_or(0);
        let summary = format!("{}: {}", get_str(group, "source"), get_str(group, "message"));
        let flood = group["times"].as_array().map_or(0, Vec::len);
        let mut add = |severity: &str, kind: &str, text: String| add(severity, kind, text, key, last);
        if kind == "crash" && severity == "bad" {
            add("bad", kind, format!("Crash report this boot: {summary}"));
        } else if kind == "crash" {
            add("warn", kind, if count > 1 { format!("{count}× {}", get_str(group, "message")) } else { get_str(group, "message").to_owned() });
        } else if kind == "pcie" && severity == "bad" {
            add("bad", kind, summary);
        } else if flood >= FLOOD_LINES {
            add("warn", kind, format!("{flood} lines in 10 minutes: {summary}"));
        } else if severity != "info" && now - last < RECENT {
            add(severity, kind, if count > 1 { format!("{count}× {summary}") } else { summary });
        } else if group["priority"].as_i64().unwrap_or(7) <= 3 && first > SETTLED && now - last < RECENT {
            add("warn", kind, format!("New error: {summary}"));
        }
    }
    if let Some(previous) = state.get("previous").and_then(Value::as_object) {
        if previous.get("clean") == Some(&json!(false)) && now < RECENT {
            add("warn", "boot", "The previous boot ended without a clean shutdown (a freeze, crash or power loss)".into(), "boot", 1.0);
        }
    }
    if let Some(cleared) = state.get("cleared").and_then(Value::as_object) {
        found.retain(|alert| cleared.get(get_str(alert, "key")).and_then(Value::as_f64).is_none_or(|seen| alert["mark"].as_f64().unwrap_or(0.0) > seen));
    }
    found.sort_by_key(|alert| if alert["severity"] == "bad" { 0 } else { 1 });
    found.truncate(12);
    found
}

/// PCIe devices that report error counters (AER), with each kind's total since boot.
pub fn pcie_errors(root: &Path) -> Vec<Value> {
    let mut devices = Vec::new();
    for device in glob(root, "bus/pci/devices/*") {
        let total = |kind: &str| {
            regex!(r"(?m)^TOTAL_ERR_\w+ (\d+)").captures(&read(device.join(format!("aer_dev_{kind}")))).and_then(|found| found[1].parse::<i64>().ok())
        };
        let Some(correctable) = total("correctable") else { continue };
        let driver = |path: &Path| fs::read_link(path.join("driver")).map(|link| name(&link)).ok();
        // A root port's own driver is pcieport: name it after the device behind it, such as the SSD.
        let behind = glob(&device, "[0-9a-f]*:[0-9a-f]*:[0-9a-f]*.[0-9a-f]").into_iter().find_map(|child| driver(&child));
        let label = match behind.as_deref().or(driver(&device).as_deref()) {
            Some("nvme") => Some("SSD".to_owned()),
            Some(driver) if driver.starts_with("ath") || driver.contains("wifi") => Some("Wi-Fi".to_owned()),
            Some("pcieport") | None => None,
            Some(driver) => Some(driver.to_owned()),
        };
        devices.push(json!({"address": name(&device), "label": label, "correctable": correctable,
                            "nonfatal": total("nonfatal").unwrap_or(0), "fatal": total("fatal").unwrap_or(0)}));
    }
    devices
}

/// Whether the previous boot's journal ends with a shutdown or reboot, and when it ended.
pub fn previous_boot(tail: &str) -> Value {
    let mut last = Value::Null;
    let mut clean = false;
    for line in tail.lines() {
        let Ok(entry) = serde_json::from_str::<Value>(line) else { continue };
        last = json!(number_field(&entry, "__REALTIME_TIMESTAMP") / 1e6);
        let message = message_text(&entry);
        if regex!(r"Reached target .*(Power.Off|Reboot|Halt|Shutdown|Kexec)|systemd-shutdown|reboot: (Restarting|Power down)|Shutting down\.|System is (powering down|rebooting)").is_match(&message) {
            clean = true;
        }
    }
    if last.is_null() { Value::Null } else { json!({"clean": clean, "ended": last}) }
}

/// `sample --kernel`: `{"available", "pcie", "groups", "lines", "previous", "alerts", "warnings", "errors"}`. With
/// `clear`, today's alerts are marked as seen: they stay hidden until there is more of them, or the next boot.
pub fn kernel_report(clear: bool) -> Value {
    let now = number(read("/proc/uptime").split_whitespace().next().unwrap_or("")).unwrap_or(0.0);
    let pcie = pcie_errors(&sys());
    let (runtime, _) = folders();
    let path = runtime.join("kernel-log.json");
    let boot = read("/proc/sys/kernel/random/boot_id");
    let mut state: Map<String, Value> = fs::read(&path).ok().and_then(|text| serde_json::from_slice(&text).ok()).unwrap_or_default();
    if state.get("boot").and_then(Value::as_str) != Some(boot.as_str()) {
        state = Map::new();
        state.insert("boot".into(), json!(boot));
    }
    let available = which("journalctl").is_some();
    if available {
        let mut arguments = vec!["-k", "-b", "-p", "warning", "-o", "json", "-q", "--no-pager", "-n", READ_LIMIT];
        let cursor = state.get("cursor").and_then(Value::as_str).map(|cursor| format!("--after-cursor={cursor}"));
        if let Some(cursor) = &cursor {
            arguments.push(cursor);
        }
        let lines = command_line("journalctl", &arguments);
        absorb(&mut state, &lines, now);
        if !state.contains_key("previous") {
            state.insert("previous".into(), previous_boot(&command_line("journalctl", &["-b", "-1", "-n", "60", "-o", "json", "-q", "--no-pager"])));
        }
    }
    if clear {
        let mut cleared = state.get("cleared").and_then(Value::as_object).cloned().unwrap_or_default();
        for alert in alerts(&state, &pcie, now) {
            cleared.insert(get_str(&alert, "key").to_owned(), alert["mark"].clone());
        }
        state.insert("cleared".into(), Value::Object(cleared));
    }
    if let Some(parent) = path.parent() {
        let _ = fs::create_dir_all(parent);
    }
    let _ = fs::write(&path, Value::Object(state.clone()).to_string());
    let alerts = alerts(&state, &pcie, now);
    let groups: Vec<Value> = state.get("groups").and_then(Value::as_object).map(|groups| {
        let mut list: Vec<Value> = groups.values().cloned().map(|mut group| {
            let flood = group["times"].as_array().map_or(0, Vec::len);
            if let Some(group) = group.as_object_mut() {
                group.remove("times");
                group.insert("lastTenMinutes".into(), json!(flood));
            }
            group
        }).collect();
        list.sort_by(|a, b| b["last"].as_f64().partial_cmp(&a["last"].as_f64()).unwrap_or(std::cmp::Ordering::Equal));
        list
    }).unwrap_or_default();
    let count = |most: i64| groups.iter().filter(|group| group["priority"].as_i64().unwrap_or(7) <= most).map(|group| group["count"].as_i64().unwrap_or(0)).sum::<i64>();
    json!({
        "available": available, "uptime": now, "pcie": pcie, "groups": groups,
        "lines": state.get("lines").cloned().unwrap_or(json!([])), "previous": state.get("previous").cloned().unwrap_or(Value::Null),
        "alerts": alerts, "errors": count(3), "warnings": count(4) - count(3),
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    fn entry(at: f64, priority: i64, message: &str) -> String {
        json!({"__CURSOR": format!("c{at}"), "__MONOTONIC_TIMESTAMP": format!("{}", (at * 1e6) as i64),
               "__REALTIME_TIMESTAMP": "1797000000000000", "PRIORITY": priority.to_string(), "MESSAGE": message}).to_string()
    }

    #[test]
    fn kinds() {
        assert_eq!(classify("pcieport 0005:00:00.0: AER: Correctable error message received from 0005:01:00.0"), ("pcie", "warn"));
        assert_eq!(classify("pcieport 0005:00:00.0: AER: Uncorrectable (Non-Fatal) error received"), ("pcie", "bad"));
        assert_eq!(classify("usb 1-1: device descriptor read/64, error -71"), ("usb", "warn"));
        assert_eq!(classify("nvme nvme0: I/O tag 12 (100c) QID 3 timeout, aborting"), ("storage", "bad"));
        assert_eq!(classify("watchdog: BUG: soft lockup - CPU#3 stuck for 22s!"), ("crash", "bad"));
        assert_eq!(classify("qcom-iris aa00000.video-codec: firmware download failed"), ("firmware", "info"));
        assert_eq!(source("pcieport 0005:00:00.0: AER: Correctable error"), "pcieport 0005:00:00.0");
        assert_eq!(source("Out of memory: Killed process 42"), "Out of memory");
    }

    #[test]
    fn groups_and_alerts() {
        let mut state = Map::new();
        let mut lines = vec![entry(10.0, 3, "qcom-iris aa00000.video-codec: firmware download failed")];
        for second in 0..150 {
            lines.push(entry(3000.0 + second as f64, 3, &format!("usb 1-1: device descriptor read/64, error -{}", 71)));
        }
        lines.push(entry(3200.0, 4, "pcieport 0005:00:00.0: AER: Correctable error message received from 0005:01:00.0"));
        absorb(&mut state, &lines.join("\n"), 3300.0);
        assert_eq!(state["cursor"], json!("c3200"));
        assert_eq!(state["groups"].as_object().unwrap().len(), 3);
        assert_eq!(state["lines"].as_array().unwrap().len(), KEPT_LINES);
        let pcie = vec![json!({"address": "0005:00:00.0", "label": "SSD", "correctable": 2, "nonfatal": 0, "fatal": 0})];
        let found = alerts(&state, &pcie, 3300.0);
        let texts: Vec<&str> = found.iter().map(|alert| alert["text"].as_str().unwrap()).collect();
        assert!(texts.iter().any(|text| text.starts_with("150 lines in 10 minutes: usb 1-1")), "{texts:?}");
        assert!(texts.iter().any(|text| text.contains("2 correctable PCIe errors on 0005:00:00.0 (SSD)")), "{texts:?}");
        assert!(!texts.iter().any(|text| text.contains("video-codec")), "start-up firmware noise isn't an alert: {texts:?}");
        // Cleared alerts stay hidden until there is more of them.
        let mut cleared = state.clone();
        cleared.insert("cleared".into(), Value::Object(found.iter().map(|alert| (get_str(alert, "key").to_owned(), alert["mark"].clone())).collect()));
        assert!(alerts(&cleared, &pcie, 3300.0).is_empty());
        let more = vec![json!({"address": "0005:00:00.0", "label": "SSD", "correctable": 3, "nonfatal": 0, "fatal": 0})];
        assert_eq!(alerts(&cleared, &more, 3300.0).len(), 1);
        // An hour later the flood has passed and only the counters remain.
        absorb(&mut state, "", 7000.0);
        let later = alerts(&state, &pcie, 7000.0);
        assert_eq!(later.len(), 1, "{later:?}");
    }

    #[test]
    fn warning_report() {
        let mut state = Map::new();
        let lines = ["------------[ cut here ]------------", "driver disabled vblank in self-refresh",
            "WARNING: drivers/gpu/drm/drm_atomic_helper.c:1302 at drm_atomic_helper_commit_crtc_disable+0x250/0x2e0, CPU#6: kworker/6:0/56",
            "Modules linked in: msm", " qcom_sysmon", "CPU: 6 UID: 0 PID: 56 Comm: kworker/6:0", "Call trace:", " kthread+0x138/0x158",
            "---[ end trace 0000000000000000 ]---"];
        let text: Vec<String> = lines.iter().enumerate().map(|(index, line)| entry(400.0 + index as f64, 4, line)).collect();
        absorb(&mut state, &text.join("\n"), 500.0);
        let groups = state["groups"].as_object().unwrap();
        assert_eq!(groups.len(), 1, "{groups:?}");
        let group = groups.values().next().unwrap();
        assert_eq!(group["message"], json!("Kernel warning: driver disabled vblank in self-refresh (in drm_atomic_helper_commit_crtc_disable+0x250/0x2e0)"));
        assert_eq!((group["kind"].as_str(), group["severity"].as_str()), (Some("crash"), Some("warn")));
    }

    #[test]
    fn areas() {
        let area_of = |message: &str| { let (kind, _) = classify(message); area(&source(message), message, kind) };
        assert_eq!(area_of("pcieport 0005:00:00.0: AER: Correctable error message received"), "PCIe");
        assert_eq!(area_of("hdmi-audio-codec hdmi-audio-codec.6.auto: ASoC: sink widget TX overwritten"), "Audio");
        assert_eq!(area_of("msm_dpu ae01000.display-controller: Zap shader not enabled"), "Display & GPU");
        assert_eq!(area_of("adreno 3d00000.gpu: supply vdd not found, using dummy regulator"), "Display & GPU");
        assert_eq!(area_of("Bluetooth: hci0: QCA Failed to request file: qca/hmtbtfw11.tlv (-2)"), "Wi-Fi & Bluetooth");
        assert_eq!(area_of("qcom-iris aa00000.video-codec: core init failed"), "Camera & video");
        assert_eq!(area_of("i2c_hid_of 8-0010: supply vdd not found, using dummy regulator"), "Keyboard & input");
        assert_eq!(area_of("usb 1-1: device descriptor read/64, error -71"), "USB");
        assert_eq!(area_of("qcom_q6v5_pas d00000.remoteproc: failed to get shutdown_state: -22"), "System & firmware");
        assert_eq!(area_of("Kernel warning: driver disabled vblank in self-refresh (in drm_atomic_helper)"), "Kernel");
    }

    #[test]
    fn previous() {
        let clean = [json!({"__REALTIME_TIMESTAMP": "1797000000000000", "MESSAGE": "Reached target System Power Off."}).to_string()].join("\n");
        assert_eq!(previous_boot(&clean)["clean"], json!(true));
        let frozen = [json!({"__REALTIME_TIMESTAMP": "1797000000000000", "MESSAGE": "wlan0: something ordinary"}).to_string()].join("\n");
        assert_eq!(previous_boot(&frozen)["clean"], json!(false));
        assert_eq!(previous_boot(""), Value::Null);
    }
}
