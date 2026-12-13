//! Records and drive stalls between samples.
//!
//! The app and the tray each take short-lived samples, so the running state lives in a small file in the runtime
//! directory (memory, not disk). History reaches the disk only after a stall, or every five minutes when something
//! changed. The files are the same as the Python collectors wrote, so history carries over.

use crate::util::*;
use serde_json::{json, Map, Value};
use std::fs;
use std::os::fd::AsRawFd;
use std::path::{Path, PathBuf};

const FLUSH_SECONDS: f64 = 300.0;
const KEPT_DAYS: usize = 7;
const KEPT_EVENTS: usize = 60;

fn home() -> PathBuf {
    std::env::var_os("HOME").map(PathBuf::from).unwrap_or_default()
}

fn env_path(key: &str) -> Option<PathBuf> {
    std::env::var_os(key).filter(|value| !value.is_empty()).map(PathBuf::from)
}

/// The runtime folder (live state) and the state folder (saved history).
pub fn folders() -> (PathBuf, PathBuf) {
    if let Some(chosen) = env_path("SHREW_STATE_DIR") {
        return (chosen.clone(), chosen);
    }
    let state = env_path("XDG_STATE_HOME").unwrap_or_else(|| home().join(".local/state")).join("shrew");
    let runtime = env_path("XDG_RUNTIME_DIR").map_or_else(|| state.clone(), |runtime| runtime.join("shrew"));
    (runtime, state)
}

pub fn config_home() -> PathBuf {
    env_path("XDG_CONFIG_HOME").unwrap_or_else(|| home().join(".config"))
}

fn load(path: &Path) -> Map<String, Value> {
    fs::read(path).ok().and_then(|text| serde_json::from_slice(&text).ok()).and_then(|data: Value| data.as_object().cloned()).unwrap_or_default()
}

fn save(path: &Path, data: &Value) -> std::io::Result<()> {
    if let Some(parent) = path.parent() {
        fs::create_dir_all(parent)?;
    }
    let temporary = path.with_extension("new");
    fs::write(&temporary, data.to_string())?;
    fs::rename(temporary, path)
}

/// Sensors hidden in the app, from its settings file.
pub fn hidden_sensors(config: &Path) -> Vec<String> {
    let Ok(settings) = fs::read_to_string(config.join("jc372/Shrew Standalone.conf")) else { return Vec::new() };
    let found = regex!(r"(?m)^hiddenSensors=(.*)$").captures(&settings);
    // QSettings wraps the JSON in an INI string: quotes and backslashes are escaped, and non-ASCII characters arrive
    // as JSON \u escapes.
    let mut text = found.map_or("[]", |found| found.get(1).unwrap().as_str()).trim();
    if text.len() >= 2 && text.starts_with('"') && text.ends_with('"') {
        text = &text[1..text.len() - 1];
    }
    let text = regex!(r#"\\(["\\])"#).replace_all(text, "$1");
    serde_json::from_str::<Vec<Value>>(&text)
        .map(|names| names.into_iter().filter_map(|name| name.as_str().map(str::to_owned)).collect())
        .unwrap_or_default()
}

fn solid_state(disk: &str) -> bool {
    let queue = sys().join("class/block").join(disk);
    let (Ok(rotational), Ok(removable)) = (fs::read_to_string(queue.join("queue/rotational")), fs::read_to_string(queue.join("removable"))) else {
        return false;
    };
    rotational.trim() == "0" && removable.trim() == "0"
}

/// Longest credible wait in seconds if the drive stalled between two samples, else None.
pub fn drive_stall(disk: &str, now: &[f64], old: &[f64], seconds: f64) -> Option<f64> {
    if now.len() < 8 || old.len() < 8 {
        return None;
    }
    let [reads, read_ms, writes, write_ms] = [3, 4, 5, 6].map(|index| now[index] - old[index]);
    if [reads, read_ms, writes, write_ms].iter().any(|change| *change < 0.0) {
        return None;
    }
    if reads + writes == 0.0 {
        // Requests were waiting at both samples and nothing finished in between.
        return (now[7] > 0.0 && old[7] > 0.0 && seconds >= 1.5).then_some(seconds);
    }
    // Hard disks and USB sticks queue writes for seconds in normal use, so only judge SSDs by them.
    let read_wait = if reads > 0.0 { read_ms / reads / 1000.0 } else { 0.0 };
    let write_wait = if writes > 0.0 && solid_state(disk) { write_ms / writes / 1000.0 } else { 0.0 };
    (read_wait >= 0.5 || write_wait >= 1.0).then_some(read_wait.max(write_wait))
}

fn numbers(value: &Value) -> Vec<f64> {
    value.as_array().into_iter().flatten().map(|item| item.as_f64().unwrap_or(0.0)).collect()
}

/// Update the history with a sample. Returns what the dashboard shows.
pub fn observe(sample: &Map<String, Value>) -> Value {
    let (runtime, state) = folders();
    observe_in(sample, &runtime, &state, &config_home())
}

pub fn observe_in(sample: &Map<String, Value>, runtime: &Path, state: &Path, config: &Path) -> Value {
    let locked = fs::create_dir_all(runtime).and_then(|_| fs::File::create(runtime.join("lock")));
    let Ok(lock) = locked else { return json!({}) };
    unsafe { libc::flock(lock.as_raw_fd(), libc::LOCK_EX) };
    update(sample, &runtime.join("live.json"), &state.join("history.json"), config).unwrap_or_else(|_| json!({}))
}

fn update(sample: &Map<String, Value>, live_path: &Path, history_path: &Path, config: &Path) -> std::io::Result<Value> {
    let live = load(live_path);
    let stored = match live.get("history") {
        Some(Value::Object(history)) if !history.is_empty() => history.clone(),
        _ => load(history_path),
    };
    let pick = |key: &str, fallback: Value| stored.get(key).filter(|value| truthy(Some(value))).cloned().unwrap_or(fallback);
    let mut history = json!({"since": pick("since", json!(unix_time())), "best": pick("best", json!({})),
                             "days": pick("days", json!({})), "events": pick("events", json!([]))});
    let last = live.get("last").filter(|last| truthy(Some(last)));
    let now = unix_time();
    let boot = sample.get("boot").and_then(Value::as_str).filter(|boot| !boot.is_empty()).map(str::to_owned)
        .unwrap_or_else(|| read("/proc/sys/kernel/random/boot_id"));
    let time = sample.get("time").and_then(Value::as_f64).unwrap_or(0.0);
    let seconds = last
        .filter(|last| last.get("boot").and_then(Value::as_str) == Some(boot.as_str()))
        .and_then(|last| Some(time - last.get("time")?.as_f64()?));
    if seconds.is_some_and(|seconds| (0.0..0.8).contains(&seconds)) {
        // The app and the tray can sample moments apart; too short to measure a rate.
        let mut result = Map::new();
        result.insert("cpu".into(), live.get("cpu").cloned().unwrap_or(Value::Null));
        result.extend(summary(&history));
        return Ok(Value::Object(result));
    }

    let mut readings: Vec<(&str, f64)> = Vec::new();
    let mut stalled = false;
    let mut fresh = Vec::new();
    let mut net = Map::new();
    for (name, counters) in sample.get("net").and_then(Value::as_object).into_iter().flatten() {
        if sys().join("class/net").join(name).join("device").exists() {
            net.insert(name.clone(), counters.clone());
        }
    }
    let disks = sample.get("disks").cloned().unwrap_or(json!({}));
    let physical: Vec<String> = sample.get("physicalDisks").and_then(Value::as_array).into_iter().flatten()
        .filter_map(|name| name.as_str().map(str::to_owned)).collect();
    if let (Some(seconds), Some(last)) = (seconds.filter(|seconds| *seconds <= 60.0), last) {
        let cpu_now = numbers(&sample["cpu"]["cpu"]);
        let cpu_old = numbers(&last["cpu"]);
        if cpu_now.len() >= 2 && cpu_old.len() >= 2 {
            let (total, idle) = (cpu_now[0] - cpu_old[0], cpu_now[1] - cpu_old[1]);
            if total > 0.0 && idle >= 0.0 {
                readings.push(("cpu", (100.0 * (1.0 - idle / total)).max(0.0)));
            }
        }
        for (key, index) in [("download", 0), ("upload", 1)] {
            let change: Vec<f64> = net
                .iter()
                .filter_map(|(name, counters)| {
                    let old = last["net"].get(name)?;
                    Some(numbers(counters).get(index)? - numbers(old).get(index)?)
                })
                .collect();
            if !change.is_empty() && change.iter().all(|value| *value >= 0.0) {
                readings.push((key, change.iter().sum::<f64>() / seconds));
            }
        }
        for disk in &physical {
            let Some(old) = last["disks"].get(disk) else { continue };
            let Some(wait) = drive_stall(disk, &numbers(&disks[disk]), &numbers(old), seconds) else { continue };
            stalled = true;
            let events = history["events"].as_array_mut().unwrap();
            let open = events.iter_mut().find(|row| row["disk"] == json!(disk) && now - row["end"].as_f64().unwrap_or(0.0) < 60.0);
            if let Some(event) = open {
                let longest = event["wait"].as_f64().unwrap_or(0.0).max(wait);
                event["end"] = json!(now);
                event["wait"] = json!(longest);
            } else {
                events.insert(0, json!({"disk": disk, "start": now - wait.min(seconds), "end": now, "wait": wait}));
            }
        }
    }
    let hidden = hidden_sensors(config);
    let hottest = sample.get("temperatures").and_then(Value::as_array).into_iter().flatten()
        .find(|sensor| !hidden.iter().any(|name| name == get_str(sensor, "name")));
    if let Some(value) = hottest.and_then(|sensor| get_f64(sensor, "value")) {
        readings.push(("temperature", value));
    }

    let day = today();
    if !history["days"].get(&day).is_some_and(Value::is_object) {
        history["days"][&day] = json!({});
    }
    let mut dirty = truthy(live.get("dirty"));
    let since = history["since"].as_f64().unwrap_or(now);
    for (key, value) in &readings {
        let mut record = json!({"value": value, "time": now});
        if *key == "temperature" {
            record["note"] = hottest.map(|sensor| sensor["name"].clone()).unwrap_or(Value::Null);
        }
        let today_best = history["days"][&day].get(*key).and_then(|row| get_f64(row, "value")).unwrap_or(-1.0);
        if *value > today_best {
            history["days"][&day][*key] = record.clone();
            dirty = true;
        }
        let best = history["best"].get(*key).and_then(|row| get_f64(row, "value")).unwrap_or(-1.0);
        if *value > best {
            // Worth a party only once there's an hour of history and a clear improvement.
            if (*key == "download" || *key == "upload") && now - since > 3600.0 && *value > (best * 1.05).max(1_048_576.0) {
                fresh.push(*key);
            }
            history["best"][*key] = record;
            dirty = true;
        }
    }
    if let Some(days) = history["days"].as_object_mut() {
        let mut keys: Vec<String> = days.keys().cloned().collect();
        keys.sort();
        for old in keys.iter().take(keys.len().saturating_sub(KEPT_DAYS)) {
            days.remove(old);
        }
    }
    if let Some(events) = history["events"].as_array_mut() {
        events.truncate(KEPT_EVENTS);
    }

    let mut flushed = live.get("flushed").and_then(Value::as_f64).unwrap_or(0.0);
    if stalled || (dirty && now - flushed >= FLUSH_SECONDS) {
        save(history_path, &history)?;
        flushed = now;
        dirty = false;
    }
    let cpu = readings.iter().find(|(key, _)| *key == "cpu").map_or(Value::Null, |(_, value)| json!(value));
    let kept_disks: Map<String, Value> = physical.iter().map(|disk| (disk.clone(), disks[disk].clone())).collect();
    save(live_path, &json!({
        "last": {"time": time, "boot": boot, "cpu": sample["cpu"]["cpu"], "net": net, "disks": kept_disks},
        "cpu": cpu, "history": history, "dirty": dirty, "flushed": flushed,
    }))?;
    let mut result = Map::new();
    result.insert("cpu".into(), cpu);
    result.insert("fresh".into(), json!(fresh));
    result.extend(summary(&history));
    Ok(Value::Object(result))
}

fn summary(history: &Value) -> Map<String, Value> {
    let mut result = Map::new();
    for key in ["since", "best", "events"] {
        result.insert(key.into(), history[key].clone());
    }
    result.insert("today".into(), history["days"].get(today()).cloned().unwrap_or(json!({})));
    result
}

const DRIVE_ERRORS: &str = concat!(r"nvme.*(I/O .*timeout|resetting controller|controller is down|abort|PCIe Bus Error)|I/O error, dev|",
                                   r"ata[0-9.]+: (exception|failed command|hard resetting)|critical (medium|target) error");

fn journal(arguments: &[&str]) -> Option<String> {
    let mut all = vec!["--no-pager", "-q"];
    all.extend_from_slice(arguments);
    run("journalctl", &all, 3.0).map(|(_, output)| output)
}

/// Kernel drive errors from the last week, and recent boots that ended without a shutdown.
pub fn drive_log() -> Value {
    let mut events = Vec::new();
    let errors = journal(&["-o", "json", "--output-fields=MESSAGE", "--since=-7d", "-n", "40", "--grep", DRIVE_ERRORS, "_TRANSPORT=kernel"]);
    for line in errors.unwrap_or_default().lines() {
        let Ok(row) = serde_json::from_str::<Value>(line) else { continue };
        let Some(stamp) = row.get("__REALTIME_TIMESTAMP").and_then(Value::as_str).and_then(|text| text.parse::<f64>().ok()) else { continue };
        let Some(message) = row.get("MESSAGE") else { continue };
        let text = message.as_str().map_or_else(|| message.to_string(), str::to_owned);
        events.push(json!({"kind": "error", "time": stamp / 1e6, "text": text}));
    }
    let boots: Vec<Value> = journal(&["--list-boots", "-o", "json"])
        .and_then(|text| serde_json::from_str(if text.trim().is_empty() { "[]" } else { &text }).ok())
        .unwrap_or_default();
    let earlier: Vec<&Value> = boots.iter().filter(|boot| boot["index"].as_i64().is_some_and(|index| index < 0)).collect();
    for boot in earlier.iter().skip(earlier.len().saturating_sub(8)) {
        let ending = journal(&["-b", get_str(boot, "boot_id"), "-n", "400", "-o", "cat", "_PID=1"]).unwrap_or_default();
        let tail: String = {
            let count = ending.chars().count();
            ending.chars().skip(count.saturating_sub(12000)).collect()
        };
        // No lines from PID 1 means this user can't read the system journal, not a crash.
        // Not every "Stopped target": resuming from suspend logs "Stopped target Sleep.", which hid every crash on a
        // laptop that had ever suspended.
        let clean = regex!(r"Stopped target (Graphical Interface|Multi-User System|Basic System)|Reached target .*(Shutdown|Power|Reboot)|Journal stopped|System is (rebooting|powering)|Unmounted |Deactivating swap");
        if !ending.is_empty() && !clean.is_match(&tail) {
            events.push(json!({"kind": "crash", "time": boot["last_entry"].as_f64().unwrap_or(0.0) / 1e6, "text": ""}));
        }
    }
    events.sort_by(|a, b| b["time"].as_f64().partial_cmp(&a["time"].as_f64()).unwrap_or(std::cmp::Ordering::Equal));
    json!({"available": !boots.is_empty(), "events": events})
}

#[cfg(test)]
mod tests {
    use super::*;

    fn sample(time: f64, disk: [i64; 8], cpu: (i64, i64)) -> Map<String, Value> {
        json!({"time": time, "cpu": {"cpu": [cpu.0, cpu.1]}, "net": {}, "disks": {"sda": disk}, "physicalDisks": ["sda"],
               "temperatures": [{"name": "CPU", "value": 50.0 + time}]})
        .as_object().cloned().unwrap()
    }

    // Bytes read and written, busy ms, reads, read ms, writes, write ms, requests waiting.
    #[test]
    fn stalls_and_records() {
        let folder = std::env::temp_dir().join(format!("shrew-history-{}", std::process::id()));
        let observe = |data| observe_in(&data, &folder, &folder, &folder);
        observe(sample(0.0, [0, 0, 0, 10, 10, 0, 0, 0], (1000, 500)));
        let normal = observe(sample(2.0, [0, 0, 0, 110, 60, 0, 0, 1], (1200, 600)));
        assert_eq!(normal["cpu"], json!(50.0));
        assert_eq!(normal["events"], json!([]));
        let stuck = observe(sample(5.0, [0, 0, 0, 110, 60, 0, 0, 1], (1400, 800)));
        assert_eq!(stuck["events"].as_array().unwrap().len(), 1);
        assert_eq!(stuck["events"][0]["wait"], json!(3.0));
        assert_eq!(stuck["today"]["temperature"]["value"], json!(55.0));
        assert_eq!(stuck["best"]["cpu"]["value"], json!(50.0));
        let slow = observe(sample(8.0, [0, 0, 0, 111, 6060, 0, 0, 0], (1600, 1000)));
        assert_eq!(slow["events"].as_array().unwrap().len(), 1, "the same stall, with a longer wait");
        assert_eq!(slow["events"][0]["wait"], json!(6.0));
        assert_eq!(load(&folder.join("history.json"))["events"][0]["wait"], json!(6.0));
        fs::write(folder.join("live.json"), "broken").unwrap();
        let reloaded = observe(sample(10.0, [0, 0, 0, 111, 6060, 0, 0, 0], (1000, 500)));
        assert!(!reloaded["events"].as_array().unwrap().is_empty(), "reloaded from disk");
        fs::remove_dir_all(folder).unwrap();
    }

    #[test]
    fn hidden() {
        let folder = std::env::temp_dir().join(format!("shrew-hidden-{}", std::process::id()));
        fs::create_dir_all(folder.join("jc372")).unwrap();
        fs::write(folder.join("jc372/Shrew Standalone.conf"), "[General]\nhiddenSensors=\"[\\\"GPU\\\",\\\"Wi-Fi\\\"]\"\n").unwrap();
        assert_eq!(hidden_sensors(&folder), ["GPU", "Wi-Fi"]);
        fs::remove_dir_all(folder).unwrap();
    }
}
