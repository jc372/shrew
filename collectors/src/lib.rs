//! Shrew's Linux collectors. Each run prints one JSON reading and exits (docs/COLLECTORS.md).

#[macro_use]
pub mod util;
pub mod diskmap;
pub mod gpu;
pub mod history;
pub mod network;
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
    json!({
        "cpu": tracked.get("cpu").cloned().unwrap_or(Value::Null), "memory": memory, "gpus": data["gpus"],
        "onBattery": util::truthy(data["batteryNow"].get("onBattery")),
        "alerts": shown("temperatureAlerts"), "temperatures": shown("temperatures"),
    })
}
