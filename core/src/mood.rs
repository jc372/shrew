//! The shrew's mood: the CPU load that drives the scenes and the rage, apart from the refresh setting.

/// CPU counters in the collector's form: name ("cpu", "cpu0", ...), total and idle (idle plus I/O wait), from the text
/// of Linux's /proc/stat. Taken as the window opens, they let the first reading show CPU use at once.
pub fn cpu_counters(stat: &str) -> Vec<(String, f64, f64)> {
    let mut counters = Vec::new();
    for line in stat.lines() {
        let cells: Vec<&str> = line.split_whitespace().collect();
        if cells.len() < 2 || !cells[0].starts_with("cpu") {
            continue;
        }
        let value = |index: usize| cells.get(index).and_then(|cell| cell.parse::<f64>().ok()).unwrap_or(0.0);
        let total: f64 = (1..cells.len().min(9)).map(value).sum();
        counters.push((cells[0].to_string(), total, value(4) + value(5)));
    }
    counters
}

/// What the scenes show: the load over the last three seconds, and over six for the rage (0 until there are six).
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct Feeling {
    pub now: f64,
    pub sustained: f64,
}

#[derive(Debug, Clone, Default)]
pub struct Mood {
    times: Option<(f64, f64)>, // all, idle
    loads: Vec<f64>,
}

impl Mood {
    /// Forget the mood: out of sight, paused, or a test starting over.
    pub fn reset(&mut self) {
        self.times = None;
        self.loads.clear();
    }

    /// Forget recent loads but keep the counters.
    pub fn clear_loads(&mut self) {
        self.loads.clear();
    }

    /// Cumulative CPU counters: a feeling from the second reading on.
    pub fn count(&mut self, total: f64, idle: f64) -> Option<Feeling> {
        let feeling = match self.times {
            Some((old_total, old_idle)) if total > old_total => {
                let share = (idle - old_idle) / (total - old_total);
                Some(self.feel(100.0 * (1.0 - share).clamp(0.0, 1.0)))
            }
            _ => None,
        };
        self.times = Some((total, idle));
        feeling
    }

    /// One load reading, in percent.
    pub fn feel(&mut self, load: f64) -> Feeling {
        self.loads.push(load);
        if self.loads.len() > 6 {
            self.loads.remove(0);
        }
        let recent = &self.loads[self.loads.len().saturating_sub(3)..];
        let now = recent.iter().sum::<f64>() / recent.len() as f64;
        let sustained = if self.loads.len() == 6 { self.loads.iter().sum::<f64>() / 6.0 } else { 0.0 };
        Feeling { now, sustained }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn reads_proc_stat() {
        let stat = "cpu  10 0 10 70 10 0 0 0 0 0\ncpu0 5 0 5 35 5 0 0 0 0 0\nintr 1 2 3\n";
        assert_eq!(cpu_counters(stat), vec![("cpu".into(), 100.0, 80.0), ("cpu0".into(), 50.0, 40.0)]);
    }

    #[test]
    fn rage_needs_six_busy_seconds() {
        let mut mood = Mood::default();
        assert_eq!(mood.count(100.0, 50.0), None);
        assert_eq!(mood.count(200.0, 100.0).unwrap().now, 50.0);
        mood.reset();
        for _ in 0..5 {
            assert_eq!(mood.feel(95.0).sustained, 0.0);
        }
        assert_eq!(mood.feel(95.0).sustained, 95.0);
        assert_eq!(mood.feel(5.0).now, 65.0);
    }
}
