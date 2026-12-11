//! Sensors whose driver takes too long to answer. A failing embedded controller can take seconds per read, which would
//! hold up every reading; such a sensor, and the rest of its chip, is skipped for ten minutes, showing its last value,
//! marked stale.
//!
//! The list lives in the runtime folder, so a reboot (which usually fixes the driver) clears it.

use serde_json::{json, Map, Value};
use std::path::{Path, PathBuf};
use std::time::{Instant, SystemTime, UNIX_EPOCH};

/// A read slower than this marks the sensor as slow.
pub const SLOW_SECONDS: f64 = 0.5;
/// How long a slow sensor is skipped before it is tried again.
pub const SKIP_SECONDS: f64 = 600.0;

pub struct SlowSensors {
    file: Option<PathBuf>,
    entries: Map<String, Value>,
    changed: bool,
}

/// One sensor's value, and whether it is a remembered one rather than read just now.
pub struct Reading {
    pub value: Option<f64>,
    pub stale: bool,
}

impl SlowSensors {
    /// The list shared by every collector run.
    pub fn open() -> Self {
        Self::at(Some(crate::history::folders().0.join("slow-sensors.json")))
    }

    /// A list kept in `file`, or only in memory.
    pub fn at(file: Option<PathBuf>) -> Self {
        let entries = file
            .as_ref()
            .and_then(|file| std::fs::read(file).ok())
            .and_then(|text| serde_json::from_slice::<Value>(&text).ok())
            .and_then(|data| data.as_object().cloned())
            .unwrap_or_default();
        Self { file, entries, changed: false }
    }

    /// Reads `sensor` (a whole number divided by `divisor`), unless it was slow within the last ten minutes.
    pub fn read(&mut self, sensor: &Path, divisor: f64) -> Reading {
        let now = SystemTime::now().duration_since(UNIX_EPOCH).map_or(0.0, |time| time.as_secs_f64());
        self.read_with(&sensor.display().to_string(), now, || {
            let start = Instant::now();
            let value = crate::util::numeric(sensor, divisor);
            (value, start.elapsed().as_secs_f64())
        })
    }

    /// `reader` returns the value and how many seconds the read took.
    pub fn read_with(&mut self, key: &str, now: f64, reader: impl FnOnce() -> (Option<f64>, f64)) -> Reading {
        // A slow driver is slow for every sensor on its chip (the files in one folder): one slow read skips them all.
        let chip = Path::new(key).parent();
        let skipped = self.entries.iter().any(|(other, entry)| {
            (other == key || (chip.is_some() && Path::new(other).parent() == chip)) && now < entry["until"].as_f64().unwrap_or(0.0)
        });
        if skipped {
            return Reading { value: self.entries.get(key).and_then(|entry| entry["value"].as_f64()), stale: true };
        }
        let (value, seconds) = reader();
        if seconds > SLOW_SECONDS {
            let kept = value.or_else(|| self.entries.get(key).and_then(|entry| entry["value"].as_f64()));
            self.entries.insert(key.to_owned(), json!({"until": now + SKIP_SECONDS, "value": kept}));
            self.changed = true;
        } else if self.entries.remove(key).is_some() {
            self.changed = true;  // answering quickly again
        }
        Reading { value, stale: false }
    }

    /// Writes the list if it changed. Collectors run side by side; the last to finish wins, which is fine for a cache.
    pub fn save(&self) {
        let Some(file) = &self.file else { return };
        if !self.changed {
            return;
        }
        if let Some(parent) = file.parent() {
            let _ = std::fs::create_dir_all(parent);
        }
        let temporary = file.with_extension(format!("{}.new", std::process::id()));
        if std::fs::write(&temporary, Value::Object(self.entries.clone()).to_string()).is_ok() {
            let _ = std::fs::rename(&temporary, file);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn skips_slow_sensors() {
        let folder = std::env::temp_dir().join(format!("shrew-slow-{}", std::process::id()));
        let file = folder.join("slow-sensors.json");
        let mut sensors = SlowSensors::at(Some(file.clone()));
        // Quick: read every time.
        let reading = sensors.read_with("a", 0.0, || (Some(40.0), 0.01));
        assert_eq!((reading.value, reading.stale), (Some(40.0), false));
        // Slow: this value is used, then remembered without reading for ten minutes.
        let reading = sensors.read_with("b", 0.0, || (Some(55.0), 4.6));
        assert_eq!((reading.value, reading.stale), (Some(55.0), false));
        let reading = sensors.read_with("b", 60.0, || panic!("read while skipped"));
        assert_eq!((reading.value, reading.stale), (Some(55.0), true));
        // Another collector run sees the same list.
        sensors.save();
        let mut later = SlowSensors::at(Some(file.clone()));
        assert!(later.read_with("b", 120.0, || panic!("read while skipped")).stale);
        // After ten minutes it is tried again; still slow and empty, it keeps the last good value.
        let reading = later.read_with("b", SKIP_SECONDS + 1.0, || (None, 2.0));
        assert_eq!((reading.value, reading.stale), (None, false));
        assert_eq!(later.read_with("b", SKIP_SECONDS + 2.0, || panic!("read while skipped")).value, Some(55.0));
        // Quick again: off the list.
        let reading = later.read_with("b", 2.0 * SKIP_SECONDS + 2.0, || (Some(50.0), 0.01));
        assert_eq!((reading.value, reading.stale), (Some(50.0), false));
        assert_eq!(later.read_with("b", 2.0 * SKIP_SECONDS + 3.0, || (Some(51.0), 0.01)).value, Some(51.0));
        // The other sensors on a slow chip are skipped too, without a value of their own.
        let mut chip = SlowSensors::at(None);
        chip.read_with("hwmon7/temp1_input", 0.0, || (Some(60.0), 4.6));
        let reading = chip.read_with("hwmon7/temp2_input", 1.0, || panic!("read a slow chip's other sensor"));
        assert_eq!((reading.value, reading.stale), (None, true));
        assert_eq!(chip.read_with("hwmon8/temp1_input", 1.0, || (Some(30.0), 0.01)).value, Some(30.0));
        let _ = std::fs::remove_dir_all(folder);
    }
}
