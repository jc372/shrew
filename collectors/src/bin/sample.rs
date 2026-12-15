//! `sample`: the live reading, and the other modes in docs/COLLECTORS.md.

use shrew_collectors::{history, kernel, panel, power, sample, sensors, system};

fn main() {
    let arguments: Vec<String> = std::env::args().skip(1).collect();
    let has = |flag: &str| arguments.iter().any(|argument| argument == flag);
    let result = if let Some(index) = arguments.iter().position(|argument| argument == "--battery") {
        let hours = arguments.get(index + 1).and_then(|text| text.parse().ok()).unwrap_or(24);
        power::battery_snapshot(hours)
    } else if has("--smart") {
        system::smart_info()
    } else if has("--system") {
        system::system_info()
    } else if has("--fans") {
        serde_json::json!(sensors::fan_speeds())
    } else if has("--kernel") {
        kernel::kernel_report(has("--clear"))
    } else if has("--drive-log") {
        history::drive_log()
    } else if has("--panel") {
        panel()
    } else {
        let mut data = sample::sample(sample::Options {
            details: has("--details"),
            quick: has("--quick"),
            graphics: has("--graphics"),
            process_graphics: has("--process-gpu"),
            apps: has("--apps"),
            wifi: has("--wifi"),
            power: has("--power"),
            npu_apps: has("--npu-apps"),
        });
        if has("--track") {
            let tracked = history::observe(&data);
            data.insert("history".into(), tracked);
        }
        serde_json::Value::Object(data)
    };
    println!("{result}");
}
