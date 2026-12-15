//! Readings into what the window shows: CPU use, rates, drive waits, per-process use, apps on the network, heat
//! slowdowns, battery drain and the charts' recent history. Moved from MonitorWindow.qml's acceptSample, which now only
//! takes the result. Every window, Qt or not, gets the same numbers.
//!
//! Values follow the collector contract: null is unknown, never zero (docs/COLLECTORS.md).

use serde_json::{json, Map, Value};
use std::collections::HashMap;

/// Points each chart keeps.
pub const TREND_POINTS: usize = 60;
/// Seconds a heat slowdown stays shown after it ends, so a brief dip is readable.
pub const SLOWED_HOLD: f64 = 10.0;
/// Seconds of battery readings kept for the measured drain.
pub const ENERGY_SECONDS: f64 = 180.0;

fn number(value: Option<&Value>) -> Option<f64> {
    value.and_then(Value::as_f64)
}

fn at(value: &Value, index: usize) -> Option<f64> {
    number(value.get(index))
}

/// Adds a reading to a chart's history, keeping the last 60. Unknown readings leave a gap-free history unchanged.
pub fn append_sample(history: Option<&Value>, reading: Option<f64>) -> Value {
    let mut points: Vec<Value> = history.and_then(Value::as_array).cloned().unwrap_or_default();
    if let Some(reading) = reading {
        points.push(json!(reading));
        let excess = points.len().saturating_sub(TREND_POINTS);
        points.drain(..excess);
    }
    Value::Array(points)
}

/// CPU use in percent between two [total, idle] counters.
pub fn usage(current: &Value, old: Option<&Value>) -> Option<f64> {
    let old = old?;
    let (total, idle) = (at(current, 0)?, at(current, 1)?);
    let (old_total, old_idle) = (at(old, 0)?, at(old, 1)?);
    if total <= old_total || idle < old_idle {
        return None;
    }
    Some((100.0 * (1.0 - (idle - old_idle) / (total - old_total))).max(0.0))
}

/// Average milliseconds per finished request between two drive counters: 0 when nothing was asked of the drive.
pub fn drive_wait(now: &Value, old: Option<&Value>) -> Option<f64> {
    let old = old?;
    if now.as_array()?.len() < 8 || old.as_array()?.len() < 8 {
        return None;
    }
    let requests = at(now, 3)? + at(now, 5)? - at(old, 3)? - at(old, 5)?;
    let spent = at(now, 4)? + at(now, 6)? - at(old, 4)? - at(old, 6)?;
    if requests < 0.0 || spent < 0.0 {
        None
    } else if requests != 0.0 {
        Some(spent / requests)
    } else {
        Some(0.0)
    }
}

/// Network adapters or drives: rates per second, busy share and request wait, by name.
pub fn io_rows(counters: &Value, before: Option<&Value>, seconds: f64) -> Vec<Value> {
    let Some(counters) = counters.as_object() else { return Vec::new() };
    let mut names: Vec<&String> = counters.keys().collect();
    names.sort();
    names
        .into_iter()
        .map(|name| {
            let now = &counters[name];
            let old = before.and_then(|before| before.get(name.as_str())).filter(|old| !old.is_null());
            let delta = |index: usize| -> Option<f64> {
                let (current, previous) = (at(now, index)?, at(old?, index)?);
                (seconds > 0.0 && current >= previous).then(|| (current - previous) / seconds)
            };
            let length = now.as_array().map_or(0, Vec::len);
            let active = if length > 2 { delta(2) } else { None };
            json!({
                "name": name, "down": delta(0), "up": delta(1),
                "received": now.get(0).cloned().unwrap_or(Value::Null), "sent": now.get(1).cloned().unwrap_or(Value::Null),
                "busy": active.map(|active| (active / 10.0).min(100.0)), "wait": drive_wait(now, old),
            })
        })
        .collect()
}

/// The sum of a column, or null when no row knows it.
pub fn total(rows: &[Value], key: &str) -> Option<f64> {
    let known: Vec<f64> = rows.iter().filter_map(|row| number(row.get(key))).collect();
    (rows.iter().any(|row| row.get(key).is_some_and(|value| !value.is_null()))).then(|| known.iter().sum())
}

/// GPU or bus clock residency between two samples: ms spent at each clock since the last sample.
pub fn residency_delta(now: Option<&Value>, old: Option<&Value>) -> Option<Vec<(f64, f64)>> {
    let (now, old) = (now?.as_array()?, old?.as_array()?);
    if now.len() != old.len() {
        return None;
    }
    let delta: Vec<(f64, f64)> = now
        .iter()
        .zip(old)
        .map(|(row, before)| (at(row, 0).unwrap_or(0.0), (at(row, 1).unwrap_or(0.0) - at(before, 1).unwrap_or(0.0)).max(0.0)))
        .collect();
    (delta.iter().map(|row| row.1).sum::<f64>() > 0.0).then_some(delta)
}

/// Average clock from the ms spent at each clock between two samples.
pub fn average_clock(recent: Option<&[(f64, f64)]>) -> Option<f64> {
    let recent = recent?;
    let time: f64 = recent.iter().map(|row| row.1).sum();
    (time > 0.0).then(|| recent.iter().map(|row| row.0 * row.1).sum::<f64>() / time)
}

fn residency_json(rows: &[(f64, f64)]) -> Value {
    Value::Array(rows.iter().map(|&(clock, ms)| json!([clock, ms])).collect())
}

fn object(value: Option<&Value>) -> &Map<String, Value> {
    static EMPTY: std::sync::OnceLock<Map<String, Value>> = std::sync::OnceLock::new();
    value.and_then(Value::as_object).unwrap_or_else(|| EMPTY.get_or_init(Map::new))
}

/// The readings of one window, from one sample to the next.
#[derive(Debug, Default)]
pub struct Tracker {
    previous: Option<Value>,
    baseline: Option<Value>,
    core_trends: Map<String, Value>,
    net_trends: Map<String, Value>,
    disk_trends: Map<String, Value>,
    graphics_trends: Map<String, Value>,
    network_apps: Value,
    slowed: Vec<String>,
    slowed_at: f64,
    energy_log: Vec<(f64, f64)>,
}

impl Tracker {
    pub fn new() -> Self {
        Self { network_apps: json!([]), ..Default::default() }
    }

    /// Whether the next sample is only a baseline: rates need two.
    pub fn has_previous(&self) -> bool {
        self.previous.is_some()
    }

    /// After a pause or waking up: the next sample starts again from nothing.
    pub fn reset_baseline(&mut self) {
        self.previous = None;
    }

    /// CPU counters taken as the window opens, {"cpu": [total, idle], ...}, so the first sample shows CPU use.
    pub fn set_cpu_baseline(&mut self, counters: Option<Value>) {
        self.baseline = counters;
    }

    /// Apps with open connections, busiest first. Processes of the same app are added together; connections opened
    /// since the last sample count from zero. Unchanged when the sample doesn't list them.
    pub fn note_apps(&mut self, next: &Value, old: Option<&Value>, seconds: f64) {
        let Some(listed) = next.get("networkApps").and_then(Value::as_array) else { return };
        let earlier_apps = old.and_then(|old| old.get("networkApps")).and_then(Value::as_array);
        let before: HashMap<i64, &Value> =
            earlier_apps.into_iter().flatten().filter_map(|app| Some((app.get("pid")?.as_i64()?, app))).collect();
        let counting = earlier_apps.is_some() && seconds > 0.0;
        let mut order: Vec<String> = Vec::new();
        let mut apps: HashMap<String, (Option<f64>, usize)> = HashMap::new();
        for app in listed {
            let name = app.get("name").and_then(Value::as_str).unwrap_or("").to_string();
            let sockets = object(app.get("sockets"));
            let earlier = app.get("pid").and_then(Value::as_i64).and_then(|pid| before.get(&pid));
            let row = apps.entry(name.clone()).or_insert_with(|| {
                order.push(name.clone());
                (None, 0)
            });
            row.1 += sockets.len();
            if counting {
                // An app's first connection may be older than its first sample, so start from its next one.
                let grown: f64 = match earlier {
                    Some(earlier) => {
                        let old_sockets = object(earlier.get("sockets"));
                        sockets
                            .iter()
                            .map(|(key, value)| (value.as_f64().unwrap_or(0.0) - number(old_sockets.get(key)).unwrap_or(0.0)).max(0.0))
                            .sum()
                    }
                    None => 0.0,
                };
                row.0 = Some(row.0.unwrap_or(0.0) + grown / seconds);
            }
        }
        let mut rows: Vec<(String, Option<f64>, usize)> =
            order.into_iter().map(|name| { let (rate, connections) = apps[&name]; (name, rate, connections) }).collect();
        rows.sort_by(|a, b| {
            let (rate_a, rate_b) = (a.1.unwrap_or(0.0), b.1.unwrap_or(0.0));
            rate_b.total_cmp(&rate_a).then(b.2.cmp(&a.2)).then_with(|| a.0.to_lowercase().cmp(&b.0.to_lowercase()))
        });
        self.network_apps =
            Value::Array(rows.into_iter().map(|(name, rate, connections)| json!({"name": name, "rate": rate, "connections": connections})).collect());
    }

    pub fn network_apps(&self) -> &Value {
        &self.network_apps
    }

    /// Parts slowed down by heat, held for ten seconds so a brief dip is readable.
    pub fn note_slowdown(&mut self, next: &Value, old: Option<&Value>) {
        let now = object(next.get("slowdown"));
        let before = object(old.and_then(|old| old.get("slowdown")));
        let mut parts: Vec<String> =
            now.get("active").and_then(Value::as_array).into_iter().flatten().filter_map(|part| part.as_str().map(String::from)).collect();
        // Intel: throttled for more than 5% of the time since the last sample.
        if let (Some(spent), Some(spent_before), Some(old)) = (number(now.get("cpuMs")), number(before.get("cpuMs")), old) {
            let seconds = number(next.get("time")).unwrap_or(0.0) - number(old.get("time")).unwrap_or(0.0);
            if spent - spent_before > seconds * 50.0 && !parts.iter().any(|part| part == "CPU") {
                parts.insert(0, "CPU".into());
            }
        }
        let time = number(next.get("time")).unwrap_or(0.0);
        if !parts.is_empty() {
            self.slowed = parts;
            self.slowed_at = time;
        } else if !self.slowed.is_empty() && time - self.slowed_at > SLOWED_HOLD {
            self.slowed.clear();
        }
    }

    pub fn slowed(&self) -> &[String] {
        &self.slowed
    }

    /// Battery energy while discharging, for the measured drain: batteries count in steps and can hold one for
    /// seconds, so the window needs a minute or more of it.
    pub fn note_energy(&mut self, next: &Value) {
        let live = object(next.get("batteryNow"));
        let time = number(next.get("time")).unwrap_or(0.0);
        let energy = number(live.get("energy"));
        let last = self.energy_log.last().copied();
        let discharging = live.get("state").and_then(Value::as_str) == Some("Discharging");
        match energy {
            Some(energy) if discharging && energy > 0.0 && last.is_none_or(|last| energy <= last.1) => {
                self.energy_log.push((time, energy));
                self.energy_log.retain(|row| time - row.0 <= ENERGY_SECONDS);
            }
            _ => self.energy_log.clear(),
        }
    }

    /// Takes a sample from the `sample` collector and returns everything the window shows from it:
    /// `snapshot` (the sample, its processes given cpu, disk, gpu and net rates), `cpuLoads`, `networkRows`, `diskRows`, `coreTrends`, `netTrends`, `diskTrends`, `graphicsTrends`, `networkApps`, `slowed`,
    /// `energyLog` and `baseline` (whether this was only the first of two).
    pub fn accept(&mut self, mut next: Value) -> Value {
        let old = self.previous.take();
        let baseline = old.is_none();
        let time = number(next.get("time")).unwrap_or(0.0);
        let seconds = old.as_ref().map_or(0.0, |old| time - number(old.get("time")).unwrap_or(0.0));

        let mut loads = Map::new();
        for (name, counters) in object(next.get("cpu")) {
            let before = match &old {
                Some(old) => old.get("cpu").and_then(|cpu| cpu.get(name)),
                None => self.baseline.as_ref().and_then(|baseline| baseline.get(name)),
            };
            loads.insert(name.clone(), json!(usage(counters, before)));
        }

        let ticks_per_second = number(next.get("ticksPerSecond")).unwrap_or(100.0);
        let prior: HashMap<i64, &Value> = old
            .as_ref()
            .and_then(|old| old.get("processes"))
            .and_then(Value::as_array)
            .into_iter()
            .flatten()
            .filter_map(|row| Some((row.get("pid")?.as_i64()?, row)))
            .collect();
        if let Some(rows) = next.get_mut("processes").and_then(Value::as_array_mut) {
            for row in rows.iter_mut() {
                let earlier = row.get("pid").and_then(Value::as_i64).and_then(|pid| prior.get(&pid)).copied();
                let same = earlier.filter(|earlier| seconds > 0.0 && earlier.get("start") == row.get("start"));
                let cpu = same.and_then(|earlier| {
                    Some(100.0 * (number(row.get("ticks"))? - number(earlier.get("ticks"))?).max(0.0) / (ticks_per_second * seconds))
                });
                let disk = same.and_then(|earlier| {
                    let (io, before) = (row.get("io")?, earlier.get("io")?);
                    Some((at(io, 0)? + at(io, 1)? - at(before, 0)? - at(before, 1)?).max(0.0) / seconds)
                });
                let gpu = same.and_then(|earlier| {
                    Some(((number(row.get("gpuTime"))? - number(earlier.get("gpuTime"))?).max(0.0) / (seconds * 1e7)).min(100.0))
                });
                // Per connection, because a closed one takes its count with it.
                let net = same.and_then(|earlier| {
                    let (sockets, before) = (row.get("sockets")?.as_object()?, earlier.get("sockets")?.as_object()?);
                    Some(sockets.iter().map(|(key, value)| (value.as_f64().unwrap_or(0.0) - number(before.get(key)).unwrap_or(0.0)).max(0.0)).sum::<f64>() / seconds)
                });
                if let Some(row) = row.as_object_mut() {
                    row.insert("cpu".into(), json!(cpu));
                    row.insert("disk".into(), json!(disk));
                    row.insert("gpu".into(), json!(gpu));
                    row.insert("net".into(), json!(net));
                }
            }
        }

        self.note_slowdown(&next, old.as_ref());
        self.note_apps(&next, old.as_ref(), seconds);
        self.note_energy(&next);
        let network_rows = io_rows(next.get("net").unwrap_or(&Value::Null), old.as_ref().and_then(|old| old.get("net")), seconds);
        let disk_rows = io_rows(next.get("disks").unwrap_or(&Value::Null), old.as_ref().and_then(|old| old.get("disks")), seconds);

        let mut cores = Map::new();
        for (name, load) in &loads {
            if name != "cpu" {
                cores.insert(name.clone(), append_sample(self.core_trends.get(name), load.as_f64()));
            }
        }
        self.core_trends = cores;
        self.net_trends = io_trends(&self.net_trends, &network_rows);
        self.disk_trends = io_trends(&self.disk_trends, &disk_rows);

        let old_gpus: HashMap<String, &Value> = old
            .as_ref()
            .and_then(|old| old.get("gpus"))
            .and_then(Value::as_array)
            .into_iter()
            .flatten()
            .map(|gpu| (gpu.get("id").map(Value::to_string).unwrap_or_default(), gpu))
            .collect();
        let mut gpu_history = Map::new();
        for gpu in next.get("gpus").and_then(Value::as_array).into_iter().flatten() {
            let id = gpu.get("id").map(Value::to_string).unwrap_or_default();
            let key = gpu.get("id").and_then(Value::as_str).map(String::from).unwrap_or_else(|| id.clone());
            let before = object(self.graphics_trends.get(&key));
            let recent = residency_delta(gpu.get("residency"), old_gpus.get(&id).and_then(|old| old.get("residency")));
            // Share of the interval spent above the lowest clock: an activity estimate for drivers (like Adreno's)
            // that don't report utilization.
            let active = recent.as_ref().map(|recent| {
                let spent: f64 = recent.iter().map(|row| row.1).sum();
                100.0 * (spent - recent[0].1) / spent
            });
            gpu_history.insert(key, json!({
                "busy": append_sample(before.get("busy"), number(gpu.get("busy"))),
                "clock": append_sample(before.get("clock"), number(gpu.get("clock"))),
                "temp": append_sample(before.get("temp"), number(gpu.get("temp"))),
                "active": append_sample(before.get("active"), active),
                "recent": recent.as_deref().map(residency_json).or_else(|| before.get("recent").cloned()).unwrap_or(Value::Null),
            }));
        }
        // NPUs report no load, so their chart is temperature, kept under their id ("cdsp") next to the GPUs.
        for npu in next.get("npus").and_then(Value::as_array).into_iter().flatten() {
            let Some(key) = npu.get("id").and_then(Value::as_str).map(String::from) else { continue };
            let before = object(self.graphics_trends.get(&key));
            gpu_history.insert(key, json!({"temp": append_sample(before.get("temp"), number(npu.get("temp")))}));
        }
        self.graphics_trends = gpu_history;

        let result = json!({
            "baseline": baseline,
            "cpuLoads": loads,
            "networkRows": network_rows,
            "diskRows": disk_rows,
            "coreTrends": self.core_trends,
            "netTrends": self.net_trends,
            "diskTrends": self.disk_trends,
            "graphicsTrends": self.graphics_trends,
            "networkApps": self.network_apps,
            "slowed": self.slowed,
            "energyLog": self.energy_log.iter().map(|&(time, energy)| json!([time, energy])).collect::<Vec<_>>(),
            "snapshot": next,
        });
        self.previous = result.get("snapshot").cloned();
        self.baseline = None;
        result
    }
}

fn io_trends(before: &Map<String, Value>, rows: &[Value]) -> Map<String, Value> {
    let mut result = Map::new();
    for row in rows {
        let name = row.get("name").and_then(Value::as_str).unwrap_or("").to_string();
        let old = object(before.get(&name));
        result.insert(name, json!({
            "down": append_sample(old.get("down"), number(row.get("down"))),
            "up": append_sample(old.get("up"), number(row.get("up"))),
            "wait": append_sample(old.get("wait"), number(row.get("wait"))),
        }));
    }
    result
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn cpu_use_and_baseline() {
        assert_eq!(usage(&json!([200, 150]), Some(&json!([100, 100]))), Some(50.0));
        assert_eq!(usage(&json!([100, 150]), Some(&json!([100, 100]))), None);
        assert_eq!(usage(&json!([200, 150]), None), None);
        let mut tracker = Tracker::new();
        tracker.set_cpu_baseline(Some(json!({"cpu": [100, 100]})));
        let first = tracker.accept(json!({"time": 1, "cpu": {"cpu": [200, 175], "cpu0": [50, 25]}}));
        assert_eq!(first["baseline"], true);
        assert_eq!(first["cpuLoads"], json!({"cpu": 25.0, "cpu0": null}));
        let second = tracker.accept(json!({"time": 2, "cpu": {"cpu": [300, 200], "cpu0": [100, 50]}}));
        assert_eq!(second["baseline"], false);
        assert_eq!(second["cpuLoads"]["cpu0"], 50.0);
        assert_eq!(second["coreTrends"]["cpu0"], json!([50.0]));
    }

    #[test]
    fn rates_and_drive_waits() {
        let rows = io_rows(&json!({"sda": [1000, 500, 300, 10, 20, 10, 30, 0], "eth0": [10, 10]}),
            Some(&json!({"sda": [0, 0, 100, 5, 10, 5, 10, 0]})), 2.0);
        assert_eq!(rows[0]["name"], "eth0");
        assert_eq!(rows[0]["down"], Value::Null);
        assert_eq!(rows[1], json!({"name": "sda", "down": 500.0, "up": 250.0, "received": 1000, "sent": 500,
            "busy": 10.0, "wait": 3.0}));
        assert_eq!(drive_wait(&json!([0, 0, 0, 5, 9, 5, 9, 0]), Some(&json!([0, 0, 0, 5, 9, 5, 9, 0]))), Some(0.0));
        assert_eq!(total(&rows, "down"), Some(500.0));
        assert_eq!(total(&rows[..1], "down"), None);
    }

    #[test]
    fn process_rates_need_the_same_process() {
        let mut tracker = Tracker::new();
        tracker.accept(json!({"time": 10, "ticksPerSecond": 100, "processes": [
            {"pid": 1, "start": 5, "ticks": 100, "io": [0, 0], "gpuTime": 0, "sockets": {"a": 10}},
            {"pid": 2, "start": 5, "ticks": 100}]}));
        let result = tracker.accept(json!({"time": 12, "ticksPerSecond": 100, "processes": [
            {"pid": 1, "start": 5, "ticks": 150, "io": [100, 300], "gpuTime": 2e7, "sockets": {"a": 30, "b": 20}},
            {"pid": 2, "start": 9, "ticks": 300}]}));
        let rows = &result["snapshot"]["processes"];
        assert_eq!(rows[0]["cpu"], 25.0);
        assert_eq!(rows[0]["disk"], 200.0);
        assert_eq!(rows[0]["gpu"], 1.0);
        assert_eq!(rows[0]["net"], 20.0);
        assert_eq!(rows[1]["cpu"], Value::Null, "a new process with a reused pid");
    }

    #[test]
    fn apps_add_up_by_name() {
        // As tests/app/smoke.cpp checked against the QML version.
        let mut tracker = Tracker::new();
        let first = json!({"networkApps": [{"pid": 1, "name": "web", "sockets": {"a": 100}}, {"pid": 2, "name": "web", "sockets": {"b": 0}}]});
        let second = json!({"networkApps": [{"pid": 1, "name": "web", "sockets": {"a": 300, "c": 50}}, {"pid": 2, "name": "web", "sockets": {"b": 50}}]});
        tracker.note_apps(&second, Some(&first), 2.0);
        assert_eq!(tracker.network_apps(), &json!([{"name": "web", "rate": 150.0, "connections": 3}]));
        tracker.note_apps(&json!({}), None, 0.0);
        assert_eq!(tracker.network_apps().as_array().unwrap().len(), 1, "kept when the sample doesn't list apps");
    }

    #[test]
    fn slowdowns_hold_ten_seconds() {
        // As tests/app/smoke.cpp checked against the QML version.
        let mut tracker = Tracker::new();
        let mut before: Option<Value> = None;
        for (moment, active, spent, expected) in
            [(100, json!([]), 0, vec![]), (102, json!(["GPU"]), 0, vec!["GPU"]), (104, json!([]), 1000, vec!["CPU"]),
             (110, json!([]), 1000, vec!["CPU"]), (120, json!([]), 1000, vec![])]
        {
            let sample = json!({"time": moment, "slowdown": {"active": active, "cpuMs": spent}});
            tracker.note_slowdown(&sample, before.as_ref());
            before = Some(sample);
            assert_eq!(tracker.slowed(), expected.as_slice(), "at {moment}");
        }
    }

    #[test]
    fn energy_only_while_discharging() {
        let mut tracker = Tracker::new();
        let reading = |time: f64, state: &str, energy: f64| json!({"time": time, "batteryNow": {"state": state, "energy": energy}});
        tracker.note_energy(&reading(0.0, "Discharging", 50.0));
        tracker.note_energy(&reading(100.0, "Discharging", 49.0));
        tracker.note_energy(&reading(200.0, "Discharging", 48.0));
        assert_eq!(tracker.energy_log, vec![(100.0, 49.0), (200.0, 48.0)]);
        tracker.note_energy(&reading(210.0, "Discharging", 60.0)); // charged in between
        assert!(tracker.energy_log.is_empty());
    }

    #[test]
    fn gpu_activity_from_clock_residency() {
        let mut tracker = Tracker::new();
        tracker.accept(json!({"time": 1, "gpus": [{"id": "gpu0", "residency": [[300, 0], [900, 0]]}]}));
        let result = tracker.accept(json!({"time": 2, "gpus": [{"id": "gpu0", "busy": 40, "residency": [[300, 750], [900, 250]]}]}));
        let trend = &result["graphicsTrends"]["gpu0"];
        assert_eq!(trend["active"], json!([25.0]));
        assert_eq!(trend["busy"], json!([40.0]));
        assert_eq!(trend["recent"], json!([[300.0, 750.0], [900.0, 250.0]]));
        assert_eq!(average_clock(Some(&[(300.0, 750.0), (900.0, 250.0)])), Some(450.0));
    }

    #[test]
    fn npu_temperature_history() {
        let mut tracker = Tracker::new();
        tracker.accept(json!({"time": 1, "npus": [{"id": "cdsp", "temp": 45.5}]}));
        let result = tracker.accept(json!({"time": 2, "gpus": [{"id": "gpu0"}], "npus": [{"id": "cdsp", "temp": 47.0}]}));
        assert_eq!(result["graphicsTrends"]["cdsp"]["temp"], json!([45.5, 47.0]));
        assert!(result["graphicsTrends"]["gpu0"].is_object(), "GPUs keep their own history");
        // An unknown temperature adds no point.
        let result = tracker.accept(json!({"time": 3, "npus": [{"id": "cdsp", "temp": null}]}));
        assert_eq!(result["graphicsTrends"]["cdsp"]["temp"], json!([45.5, 47.0]));
    }
}
