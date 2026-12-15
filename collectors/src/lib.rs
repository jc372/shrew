//! Shrew's Linux collectors. Each run prints one JSON reading and exits (docs/COLLECTORS.md).

#[macro_use]
pub mod util;
pub mod diskmap;
pub mod gpu;
pub mod history;
pub mod kernel;
pub mod network;
pub mod npu;
pub mod power;
pub mod sample;
pub mod sensors;
pub mod slow;
pub mod system;

use serde_json::{json, Value};

/// One reading for the tray widget. Runs briefly and exits, so nothing stays in memory.
pub fn panel() -> Value {
    let data = sample::sample(sample::Options { quick: true, graphics: true, ..Default::default() });
    let tracked = history::observe(&data);
    let hidden = history::hidden_sensors(&history::config_home());
    let shown = |key: &str| -> Vec<Value> {
        data[key].as_array().into_iter().flatten().filter(|row| !hidden.iter().any(|name| name == util::get_str(row, "name"))).cloned().collect()
    };
    let total = data["mem"].get("MemTotal").and_then(Value::as_f64).unwrap_or(0.0);
    let memory = match data["mem"].get("MemAvailable").and_then(Value::as_f64) {
        Some(available) if total > 0.0 => json!(100.0 * (1.0 - available / total)),
        _ => Value::Null,
    };
    // Cumulative byte counters, summed: a desktop widget turns two readings into rates.
    let physical: Vec<&str> = data["physicalDisks"].as_array().into_iter().flatten().filter_map(Value::as_str).collect();
    let sum = |key: &str, column: usize, keep: &dyn Fn(&str) -> bool| -> Value {
        let counters = data[key].as_object().into_iter().flatten().filter(|(name, _)| keep(name.as_str()));
        let values: Vec<f64> = counters.filter_map(|(_, row)| row.get(column).and_then(Value::as_f64)).collect();
        if values.is_empty() { Value::Null } else { json!(values.iter().sum::<f64>()) }
    };
    let all = |_: &str| true;
    let on_disk = |name: &str| physical.contains(&name);
    let live = &data["batteryNow"];
    let battery = if util::truthy(data.get("laptopBattery")) && live.get("percentage").is_some_and(|value| !value.is_null()) {
        json!({"percentage": live["percentage"], "state": live["state"], "watts": live["watts"], "seconds": live["seconds"]})
    } else {
        Value::Null
    };
    json!({
        "cpu": tracked.get("cpu").cloned().unwrap_or(Value::Null), "memory": memory, "gpus": data["gpus"],
        "onBattery": util::truthy(data["batteryNow"].get("onBattery")),
        "alerts": shown("temperatureAlerts"), "temperatures": shown("temperatures"),
        "time": data["time"], "received": sum("net", 0, &all), "sent": sum("net", 1, &all),
        "read": sum("disks", 0, &on_disk), "written": sum("disks", 1, &on_disk), "battery": battery,
        // Kernel trouble, so the tray can raise the alarm while the window is closed.
        "kernel": kernel::trouble(),
    })
}
