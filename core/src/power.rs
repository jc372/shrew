//! Whether the computer runs on its battery, for the window's sampling interval between readings.

use std::fs;
use std::path::Path;

fn text(path: &Path) -> String {
    fs::read_to_string(path).map(|text| text.trim().to_string()).unwrap_or_default()
}

/// The collectors' onBattery rule over a power_supply folder (Linux's /sys/class/power_supply): the first system
/// battery that reports a status, by name. None where no battery says.
pub fn battery_discharging(supplies: &Path) -> Option<bool> {
    let mut names: Vec<_> = fs::read_dir(supplies).ok()?.flatten().filter(|entry| entry.path().is_dir()).map(|entry| entry.file_name()).collect();
    names.sort();
    for name in names {
        let path = supplies.join(name);
        if text(&path.join("type")) != "Battery" || text(&path.join("scope")) == "Device" {
            continue;
        }
        let status = text(&path.join("status"));
        if !status.is_empty() {
            return Some(status == "Discharging");
        }
    }
    None
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn system_battery_status() {
        let root = std::env::temp_dir().join(format!("shrew-core-power-{}", std::process::id()));
        let _ = fs::remove_dir_all(&root);
        assert_eq!(battery_discharging(&root), None);
        let write = |name: &str, file: &str, value: &str| {
            fs::create_dir_all(root.join(name)).unwrap();
            fs::write(root.join(name).join(file), value).unwrap();
        };
        write("AC", "type", "Mains\n");
        write("hid-mouse", "type", "Battery\n");
        write("hid-mouse", "scope", "Device\n");
        write("hid-mouse", "status", "Discharging\n");
        assert_eq!(battery_discharging(&root), None);
        write("BAT0", "type", "Battery\n");
        write("BAT0", "status", "Charging\n");
        assert_eq!(battery_discharging(&root), Some(false));
        write("BAT0", "status", "Discharging\n");
        assert_eq!(battery_discharging(&root), Some(true));
        fs::remove_dir_all(&root).unwrap();
    }
}
