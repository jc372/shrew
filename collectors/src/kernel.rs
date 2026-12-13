//! Kernel trouble, for the Kernel page: PCIe error counters (sysfs), the kernel log's warnings and errors this boot
//! (journalctl, read from where the last run stopped), grouped by where they come from, whether the previous boot
//! ended cleanly, and alerts for what is unusual. `sample --kernel`.

use crate::history::folders;
use crate::util::*;
use serde_json::{json, Map, Value};
use std::collections::HashSet;
use std::fs;
use std::path::Path;

/// Seconds a warning keeps its alert after its last line.
const RECENT: f64 = 30.0 * 60.0;
/// Lines from one source within FLOOD_WINDOW that count as a flood.
const FLOOD_LINES: usize = 100;
const FLOOD_WINDOW: f64 = 10.0 * 60.0;
/// A source with this many lines this boot that is still flooding is a red alert, not a yellow one.
const BIG_FLOOD: i64 = 1000;
/// Error kinds remembered from earlier boots, so only ones never seen before count as new.
const KNOWN_LIMIT: usize = 2000;
/// Correctable PCIe errors in one boot that make a struggling link: below this they are information, not trouble.
const MANY_CORRECTABLE: i64 = 100;
/// Errors first seen this long after the boot's first kernel line are new trouble, not start-up noise.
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
    } else if regex!(r"\bAER\b|PCIe Bus Error|error status/mask=|\[\s*\d+\]\s+\S.*\|\s*(Receiver|Transmitter)\b").is_match(message) {
        // A PCIe error report and its detail lines, such as "nvme 0005:01:00.0:   [12] Timeout | Transmitter | Data
        // Link Layer": checked before storage, whose "nvme ... timeout" it would otherwise match (A16, 2026-12-13).
        // A correctable error is one the hardware fixed itself by sending the data again: information, not trouble.
        // Its counter (`alerts`) says when there are many.
        ("pcie", if regex!(r"(?i)uncorrect|fatal").is_match(message) { "bad" } else { "info" })
    } else if regex!(r"(?i)nvme\S* .*(timeout|reset|abort)|I/O error|blk_update_request|EXT4-fs error|BTRFS (error|critical)").is_match(message) {
        ("storage", "bad")
    } else if regex!(r"(?i)PM: Some devices failed to (suspend|resume)").is_match(message) {
        // Also printed for an ordinary wake-up during suspend, so only a warning on its own.
        ("power", "warn")
    } else if regex!(r"(?i)\bPM: .*(failed to (suspend|resume|freeze)|dpm_run_callback\(\).*returns -\d+)|PM: Device .* failed to (suspend|resume)").is_match(message) {
        // A device refused to suspend: the computer stays awake, retrying, and can hang (A16, 2026-12-11 and 12).
        ("power", "bad")
    } else if regex!(r"(?i)\bi2c\b.*(timeout|timed out)|GPI transfer failed|dma-controller.*timeout|failed to read EC|\bEC\b.*(timeout|timed out)").is_match(message) {
        // A stuck bus to the embedded controller (battery, keyboard, power events) on the A16 preceded both crashes.
        ("bus", "warn")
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
        "power" => return "Power",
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
            "source": from, "kind": kind, "severity": severity, "priority": priority, "count": 0, "first": at, "since": clock, "times": [],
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

/// Alerts from the groups and PCIe counters: `[{"severity", "kind", "text"}]`, worst first. "bad" (red) is for what
/// needs attention now: a crash report, uncorrectable PCIe errors, storage errors, a failed suspend, a source flooding
/// the log with thousands of lines, an unclean end to the previous boot with trouble before it. "warn" (yellow) is for
/// the rest that is unusual. `earlier` holds the groups seen in earlier boots: those never count as new errors.
pub fn alerts(state: &Map<String, Value>, pcie: &[Value], now: f64, earlier: &HashSet<String>) -> Vec<Value> {
    let start = state.get("start").and_then(Value::as_f64).unwrap_or(0.0);
    let mut found: Vec<Value> = Vec::new();
    // Each alert has a key and a mark that grows when there is more of it, so a cleared alert comes back only for
    // something new: a later line, more PCIe errors.
    let mut add = |severity: &str, kind: &str, text: String, key: &str, mark: f64| {
        found.push(json!({"severity": severity, "kind": kind, "text": text, "key": key, "mark": mark}))
    };
    for device in pcie {
        let (fatal, nonfatal, correctable) = (device["fatal"].as_i64().unwrap_or(0), device["nonfatal"].as_i64().unwrap_or(0), device["correctable"].as_i64().unwrap_or(0));
        let name = format!("{}{}", get_str(device, "address"), device["label"].as_str().map(|label| format!(" ({label})")).unwrap_or_default());
        let key = format!("pcie {name}");
        let errors = |count: i64| if count == 1 { "error" } else { "errors" };
        if fatal + nonfatal > 0 {
            add("bad", "pcie", format!("{} uncorrectable PCIe {} on {name}: data on this link may have been lost or the device \
                reset. Save your work, restart, and check for firmware and kernel updates.", fatal + nonfatal, errors(fatal + nonfatal)), &key, (fatal + nonfatal + correctable) as f64);
        } else if correctable >= MANY_CORRECTABLE {
            add("warn", "pcie", format!("{correctable} correctable PCIe errors on {name} this boot: the hardware still fixes each \
                one, but this many means the link is struggling. Restart, check for firmware and kernel updates, and watch for \
                freezes."), &key, correctable as f64);
        } else if correctable > 0 {
            add("info", "pcie", format!("{correctable} correctable PCIe {} on {name} this boot: the hardware sent the data \
                again by itself, so nothing was lost. Only a concern if they climb into the hundreds, or come with freezes or \
                uncorrectable errors.", errors(correctable)), &key, correctable as f64);
        }
    }
    let empty = Map::new();
    let groups = state.get("groups").and_then(Value::as_object).unwrap_or(&empty);
    for (key, group) in groups {
        let (kind, severity) = (get_str(group, "kind"), get_str(group, "severity"));
        let last = group["last"].as_f64().unwrap_or(0.0);
        let first = group["first"].as_f64().unwrap_or(0.0);
        let count = group["count"].as_i64().unwrap_or(0);
        // The message already starts with its source.
        let summary = get_str(group, "message").to_owned();
        let flood = group["times"].as_array().map_or(0, Vec::len);
        let mut add = |severity: &str, kind: &str, text: String| add(severity, kind, text, key, last);
        if kind == "crash" && severity == "bad" {
            add("bad", kind, format!("Crash report this boot: {summary}"));
        } else if kind == "crash" {
            add("warn", kind, if count > 1 { format!("{count}× {}", get_str(group, "message")) } else { get_str(group, "message").to_owned() });
        } else if kind == "pcie" && severity == "bad" {
            add("bad", kind, summary);
        } else if kind == "pcie" {
            // Correctable errors and detail lines: the counters above speak for them.
        } else if count >= BIG_FLOOD && flood >= FLOOD_LINES {
            add("bad", kind, format!("Flooding the log: {count} lines this boot, {flood} in the last 10 minutes: {summary}"));
        } else if kind == "power" && severity == "bad" {
            // Stays for the whole boot: once a device refuses to suspend it usually keeps refusing.
            add("bad", kind, format!("Suspend failed{}: {summary}", if count > 1 { format!(" {count} times") } else { String::new() }));
        } else if flood >= FLOOD_LINES {
            add("warn", kind, format!("{flood} lines in 10 minutes: {summary}"));
        } else if severity != "info" && now - last < RECENT {
            add(severity, kind, if count > 1 { format!("{count}× {summary}") } else { summary });
        } else if group["priority"].as_i64().unwrap_or(7) <= 3 && first - start > SETTLED && now - last < RECENT && !earlier.contains(key) {
            add("warn", kind, format!("New error: {summary}"));
        }
    }
    if let Some(previous) = state.get("previous").and_then(Value::as_object) {
        if previous.get("clean") == Some(&json!(false)) {
            let trouble = previous.get("trouble").and_then(Value::as_array).cloned().unwrap_or_default();
            let text = "The previous boot ended without a clean shutdown (a freeze, crash or power loss)";
            match trouble.first() {
                Some(worst) => add("bad", "boot", format!("{text}. Before it ended: {}× {}", worst["count"], get_str(worst, "message")), "boot", 1.0),
                None => add("warn", "boot", text.into(), "boot", 1.0),
            }
        }
    }
    if let Some(cleared) = state.get("cleared").and_then(Value::as_object) {
        found.retain(|alert| cleared.get(get_str(alert, "key")).and_then(Value::as_f64).is_none_or(|seen| alert["mark"].as_f64().unwrap_or(0.0) > seen));
    }
    found.sort_by_key(|alert| match alert["severity"].as_str() { Some("bad") => 0, Some("warn") => 1, _ => 2 });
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

/// What was going wrong before a boot ended: its kernel warnings and errors (journalctl -o json lines), grouped, with
/// the floods and serious kinds first. `[{"source", "message", "count", "since", "last"}]`, at most three.
pub fn trouble_before(lines: &str) -> Vec<Value> {
    let mut state = Map::new();
    let end = lines.lines().filter_map(|line| serde_json::from_str::<Value>(line).ok())
        .map(|entry| number_field(&entry, "__MONOTONIC_TIMESTAMP") / 1e6).fold(0.0, f64::max);
    absorb(&mut state, lines, end);
    let mut found: Vec<Value> = state.get("groups").and_then(Value::as_object).into_iter().flatten()
        .map(|(_, group)| group)
        .filter(|group| group["count"].as_i64().unwrap_or(0) >= FLOOD_LINES as i64 || group["severity"] == "bad")
        .map(|group| json!({"source": group["source"], "message": group["message"], "count": group["count"],
                            "since": group["since"], "last": group["clock"]}))
        .collect();
    // Serious kinds (a failed suspend, a crash report) explain more than the busiest line, so they come first.
    let serious = |group: &Value| classify(get_str(group, "message")).1 == "bad";
    found.sort_by_key(|group| (!serious(group), std::cmp::Reverse(group["count"].as_i64().unwrap_or(0))));
    found.truncate(3);
    found
}

/// Error kinds seen in earlier boots, from the saved list, and the list with this boot's kinds added.
fn known_kinds(path: &Path, boot: &str, groups: Option<&Map<String, Value>>) -> HashSet<String> {
    let mut known: Map<String, Value> = fs::read(path).ok().and_then(|text| serde_json::from_slice(&text).ok()).unwrap_or_default();
    let earlier: HashSet<String> = known.iter().filter(|(_, seen)| seen[0].as_str() != Some(boot)).map(|(key, _)| key.clone()).collect();
    let mut changed = false;
    for (key, group) in groups.into_iter().flatten() {
        if group["priority"].as_i64().unwrap_or(7) <= 4 && !known.contains_key(key) {
            known.insert(key.clone(), json!([boot, group["clock"]]));
            changed = true;
        }
    }
    if changed {
        if known.len() > KNOWN_LIMIT {
            let mut oldest: Vec<(String, f64)> = known.iter().map(|(key, seen)| (key.clone(), seen[1].as_f64().unwrap_or(0.0))).collect();
            oldest.sort_by(|a, b| a.1.partial_cmp(&b.1).unwrap_or(std::cmp::Ordering::Equal));
            for (key, _) in oldest.iter().take(known.len() - KNOWN_LIMIT) {
                known.remove(key);
            }
        }
        save(path, &Value::Object(known));
    }
    earlier
}

/// Writes through a temporary file, so the window and the tray never read half a file.
fn save(path: &Path, value: &Value) {
    if let Some(parent) = path.parent() {
        let _ = fs::create_dir_all(parent);
    }
    let temporary = path.with_extension(format!("tmp{}", std::process::id()));
    if fs::write(&temporary, value.to_string()).is_ok() && fs::rename(&temporary, path).is_err() {
        let _ = fs::remove_file(&temporary);
    }
}

/// For the tray: `{"level": "bad" | "warn" | "", "text"}` from the newest Kernel reading, read again from the journal
/// when that is over a minute old (the window takes one every 30 s while it is open).
pub fn trouble() -> Value {
    let (runtime, _) = folders();
    let path = runtime.join("kernel-log.json");
    let fresh = fs::metadata(&path).and_then(|data| data.modified()).ok()
        .and_then(|time| time.elapsed().ok()).is_some_and(|age| age.as_secs() < 60);
    let state: Value = if fresh {
        fs::read(&path).ok().and_then(|text| serde_json::from_slice(&text).ok()).unwrap_or(Value::Null)
    } else {
        Value::Null
    };
    if state.get("summary").is_some() && state.get("boot").and_then(Value::as_str) == Some(read("/proc/sys/kernel/random/boot_id").as_str()) {
        return state["summary"].clone();
    }
    let report = kernel_report(false);
    summary(report["alerts"].as_array().map_or(&[][..], Vec::as_slice))
}

/// The tray's reading: "info" alerts (such as a few correctable PCIe errors) are left out.
fn summary(alerts: &[Value]) -> Value {
    let trouble: Vec<&Value> = alerts.iter().filter(|alert| alert["severity"] != "info").collect();
    let level = if trouble.iter().any(|alert| alert["severity"] == "bad") { "bad" } else if trouble.is_empty() { "" } else { "warn" };
    json!({"level": level, "text": trouble.first().map_or("", |alert| get_str(alert, "text")), "count": trouble.len()})
}

/// `sample --kernel`: `{"available", "pcie", "groups", "lines", "previous", "alerts", "warnings", "errors"}`. With
/// `clear`, today's alerts are marked as seen: they stay hidden until there is more of them, or the next boot.
pub fn kernel_report(clear: bool) -> Value {
    let now = number(read("/proc/uptime").split_whitespace().next().unwrap_or("")).unwrap_or(0.0);
    let pcie = pcie_errors(&sys());
    let (runtime, saved) = folders();
    let path = runtime.join("kernel-log.json");
    let boot = read("/proc/sys/kernel/random/boot_id");
    let mut state: Map<String, Value> = fs::read(&path).ok().and_then(|text| serde_json::from_slice(&text).ok()).unwrap_or_default();
    if state.get("boot").and_then(Value::as_str) != Some(boot.as_str()) {
        state = Map::new();
        state.insert("boot".into(), json!(boot));
    }
    // Groups keep the kind they were given when first seen: give them today's, after an update in the same boot.
    if let Some(Value::Object(groups)) = state.get_mut("groups") {
        for group in groups.values_mut() {
            let message = get_str(group, "message").to_owned();
            let (kind, severity) = classify(&message);
            let place = area(get_str(group, "source"), &message, kind);
            group["kind"] = json!(kind);
            group["severity"] = json!(severity);
            group["area"] = json!(place);
        }
    }
    let available = which("journalctl").is_some();
    let fields = "--output-fields=MESSAGE,PRIORITY";
    if available {
        // Uptime can't place start-up: on some machines (the A16 after a crash) the clock doesn't restart at zero.
        // The boot's first kernel line can.
        if !state.contains_key("start") {
            let first = command_line("journalctl", &["-k", "-b", "-o", "json", "-q", "--no-pager", "-n", "+1", fields]);
            let start = serde_json::from_str::<Value>(&first).map_or(0.0, |entry| number_field(&entry, "__MONOTONIC_TIMESTAMP") / 1e6);
            state.insert("start".into(), json!(start));
        }
        let mut arguments = vec!["-k", "-b", "-p", "warning", "-o", "json", "-q", "--no-pager", "-n", READ_LIMIT, fields];
        let cursor = state.get("cursor").and_then(Value::as_str).map(|cursor| format!("--after-cursor={cursor}"));
        if let Some(cursor) = &cursor {
            arguments.push(cursor);
        }
        let lines = command_line("journalctl", &arguments);
        absorb(&mut state, &lines, now);
        if !state.contains_key("previous") {
            let mut previous = previous_boot(&command_line("journalctl", &["-b", "-1", "-n", "60", "-o", "json", "-q", "--no-pager"]));
            // Once a boot: what the previous boot's kernel log was full of before it stopped without a shutdown.
            if previous.get("clean") == Some(&json!(false)) {
                let before = run("journalctl", &["-k", "-b", "-1", "-p", "warning", "-o", "json", "-q", "--no-pager", "-n", READ_LIMIT, fields], 5.0)
                    .map(|(_, output)| output).unwrap_or_default();
                previous["trouble"] = json!(trouble_before(&before));
                // Only the newest lines were read: counts and start times are a lower bound.
                previous["partial"] = json!(before.lines().count() >= READ_LIMIT.parse().unwrap_or(usize::MAX));
            }
            state.insert("previous".into(), previous);
        }
    }
    let earlier = known_kinds(&saved.join("kernel-known.json"), &boot, state.get("groups").and_then(Value::as_object));
    if clear {
        let mut cleared = state.get("cleared").and_then(Value::as_object).cloned().unwrap_or_default();
        for alert in alerts(&state, &pcie, now, &earlier) {
            cleared.insert(get_str(&alert, "key").to_owned(), alert["mark"].clone());
        }
        state.insert("cleared".into(), Value::Object(cleared));
    }
    let alerts = alerts(&state, &pcie, now, &earlier);
    state.insert("summary".into(), summary(&alerts));
    save(&path, &Value::Object(state.clone()));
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
        "alerts": alerts, "level": state["summary"]["level"], "errors": count(3), "warnings": count(4) - count(3),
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
        assert_eq!(classify("pcieport 0005:00:00.0: AER: Correctable error message received from 0005:01:00.0"), ("pcie", "info"));
        assert_eq!(classify("nvme 0005:01:00.0: PCIe Bus Error: severity=Correctable, type=Data Link Layer, (Transmitter ID)"), ("pcie", "info"));
        // The A16's false "drive error", 2026-12-13: a correctable error's detail line, not a storage timeout.
        assert_eq!(classify("nvme 0005:01:00.0:   [12] Timeout           | Transmitter | Data Link Layer"), ("pcie", "info"));
        assert_eq!(classify("nvme 0005:01:00.0:   device [144d:a80c] error status/mask=00001000/0000c000"), ("pcie", "info"));
        assert_eq!(classify("nvme 0005:01:00.0: PCIe Bus Error: severity=Uncorrected (Non-Fatal), type=Transaction Layer"), ("pcie", "bad"));
        assert_eq!(classify("nvme nvme0: controller is down; will reset: CSTS=0xffffffff"), ("storage", "bad"));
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
        let found = alerts(&state, &pcie, 3300.0, &HashSet::new());
        let texts: Vec<&str> = found.iter().map(|alert| alert["text"].as_str().unwrap()).collect();
        assert!(texts.iter().any(|text| text.starts_with("150 lines in 10 minutes: usb 1-1")), "{texts:?}");
        assert!(found.iter().any(|alert| alert["severity"] == "info" && get_str(alert, "text").contains("2 correctable PCIe errors on 0005:00:00.0 (SSD)")), "{found:?}");
        assert_eq!(summary(&found)["level"], json!("warn"), "the USB flood, not the PCIe information");
        let many = vec![json!({"address": "0005:00:00.0", "label": "SSD", "correctable": 150, "nonfatal": 0, "fatal": 0})];
        assert!(alerts(&state, &many, 3300.0, &HashSet::new()).iter().any(|alert| alert["severity"] == "warn" && get_str(alert, "text").contains("struggling")));
        let few: Vec<Value> = found.iter().filter(|alert| alert["kind"] == "pcie").cloned().collect();
        assert_eq!(summary(&few)["level"], json!(""), "a few correctable errors don't light the tray");
        assert!(!texts.iter().any(|text| text.contains("video-codec")), "start-up firmware noise isn't an alert: {texts:?}");
        // Cleared alerts stay hidden until there is more of them.
        let mut cleared = state.clone();
        cleared.insert("cleared".into(), Value::Object(found.iter().map(|alert| (get_str(alert, "key").to_owned(), alert["mark"].clone())).collect()));
        assert!(alerts(&cleared, &pcie, 3300.0, &HashSet::new()).is_empty());
        let more = vec![json!({"address": "0005:00:00.0", "label": "SSD", "correctable": 3, "nonfatal": 0, "fatal": 0})];
        assert_eq!(alerts(&cleared, &more, 3300.0, &HashSet::new()).len(), 1);
        // An hour later the flood has passed and only the counters remain.
        absorb(&mut state, "", 7000.0);
        let later = alerts(&state, &pcie, 7000.0, &HashSet::new());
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

    // The A16, 2026-12-12: the bus to the embedded controller stuck at 13:53 and flooded the log for hours; at 22:20
    // the EC refused to suspend, suspend retried in a loop, and the laptop hung.
    const STUCK: &str = "geni_i2c a84000.i2c: GPI transfer failed: -5";
    const REFUSED: &str = "asus-glymur-ec 9-0076: PM: dpm_run_callback(): asus_glymur_ec_suspend [asus_glymur_ec] returns -5";

    #[test]
    fn suspend_and_bus_kinds() {
        assert_eq!(classify(REFUSED), ("power", "bad"));
        assert_eq!(classify("asus-glymur-ec 9-0076: PM: failed to suspend async: error -5"), ("power", "bad"));
        assert_eq!(classify("PM: Some devices failed to suspend, or early wake event detected"), ("power", "warn"));
        assert_eq!(classify("geni_i2c a84000.i2c: geni_i2c_gpi_xfer:I2C timeout"), ("bus", "warn"));
        assert_eq!(classify(STUCK), ("bus", "warn"));
        assert_eq!(area(&source(REFUSED), REFUSED, "power"), "Power");
    }

    #[test]
    fn red_alerts() {
        let none = HashSet::new();
        // A hundred lines in ten minutes is yellow; past a thousand this boot, still going, it is red.
        let mut state = Map::new();
        let lines: Vec<String> = (0..300).map(|index| entry(1000.0 + index as f64, 3, STUCK)).collect();
        absorb(&mut state, &lines.join("\n"), 1300.0);
        let found = alerts(&state, &[], 1300.0, &none);
        assert_eq!((found[0]["severity"].as_str(), found.len()), (Some("warn"), 1), "{found:?}");
        let more: Vec<String> = (0..900).map(|index| entry(1300.0 + index as f64 / 3.0, 3, STUCK)).collect();
        absorb(&mut state, &more.join("\n"), 1600.0);
        let found = alerts(&state, &[], 1600.0, &none);
        assert_eq!(found[0]["severity"], json!("bad"), "{found:?}");
        assert!(found[0]["text"].as_str().unwrap().starts_with("Flooding the log: 1200 lines this boot"), "{found:?}");
        // A device that refuses to suspend is red at once, and stays red after the half hour other warnings last.
        let mut state = Map::new();
        absorb(&mut state, &entry(5000.0, 3, REFUSED), 5000.0);
        let found = alerts(&state, &[], 9000.0, &none);
        assert_eq!((found[0]["severity"].as_str(), found[0]["kind"].as_str()), (Some("bad"), Some("power")), "{found:?}");
    }

    #[test]
    fn new_errors() {
        let message = "qcom-iris aa00000.video-codec: core init failed";
        // Start-up is measured from the boot's first kernel line, not from zero: after a crash the A16's clock
        // started at 27551 s, which made every start-up error look new.
        let mut state = Map::new();
        state.insert("start".into(), json!(27551.0));
        absorb(&mut state, &entry(27560.0, 3, message), 27600.0);
        assert!(alerts(&state, &[], 27600.0, &HashSet::new()).is_empty());
        // Late in the boot it is new, unless an earlier boot had it too.
        let mut state = Map::new();
        state.insert("start".into(), json!(27551.0));
        absorb(&mut state, &entry(30000.0, 3, message), 30010.0);
        assert_eq!(alerts(&state, &[], 30010.0, &HashSet::new()).len(), 1);
        let key = state["groups"].as_object().unwrap().keys().next().unwrap().clone();
        assert!(alerts(&state, &[], 30010.0, &HashSet::from([key])).is_empty());
    }

    #[test]
    fn known_across_boots() {
        let folder = std::env::temp_dir().join(format!("shrew-kernel-known-{}", std::process::id()));
        let path = folder.join("kernel-known.json");
        let mut state = Map::new();
        absorb(&mut state, &entry(10.0, 3, STUCK), 10.0);
        let groups = state["groups"].as_object().unwrap();
        assert!(known_kinds(&path, "first", Some(groups)).is_empty());
        assert!(known_kinds(&path, "first", Some(groups)).is_empty(), "this boot's own errors aren't from an earlier boot");
        assert_eq!(known_kinds(&path, "second", None).len(), 1);
        fs::remove_dir_all(folder).unwrap();
    }

    #[test]
    fn before_an_unclean_end() {
        let mut lines: Vec<String> = (0..500).map(|index| entry(100.0 + index as f64, 3, STUCK)).collect();
        lines.push(entry(700.0, 3, REFUSED));
        lines.push(entry(701.0, 4, "Bluetooth: hci0: unexpected event for opcode 0xfc48"));
        let trouble = trouble_before(&lines.join("\n"));
        assert_eq!(trouble.len(), 2, "{trouble:?}");
        assert_eq!((trouble[0]["count"].as_i64(), trouble[0]["message"].as_str()), (Some(1), Some(REFUSED)), "a failed suspend first");
        assert_eq!((trouble[1]["count"].as_i64(), trouble[1]["source"].as_str()), (Some(500), Some("geni_i2c a84000.i2c")));
        let trouble: Vec<Value> = trouble.into_iter().rev().collect();
        let mut state = Map::new();
        state.insert("previous".into(), json!({"clean": false, "ended": 1.0, "trouble": trouble}));
        let found = alerts(&state, &[], 10.0, &HashSet::new());
        assert_eq!(found[0]["severity"], json!("bad"));
        assert!(found[0]["text"].as_str().unwrap().contains("Before it ended: 500× geni_i2c a84000.i2c: GPI transfer failed"), "{found:?}");
        // An unclean end with nothing in the log before it (a battery running out, say) stays yellow.
        state.insert("previous".into(), json!({"clean": false, "ended": 1.0, "trouble": []}));
        assert_eq!(alerts(&state, &[], 10.0, &HashSet::new())[0]["severity"], json!("warn"));
    }
}
