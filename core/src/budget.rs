//! How fast the scenes may move, from the window's own CPU use. A monitor must not top its own process list.
//!
//! Level 0 is full speed, 1 to 3 slower (see frameMs in MonitorWindow.qml), 4 stopped. It reads the window's CPU share
//! every few seconds, skips the first one after a start or page change, smooths it over about 15 s, needs two readings
//! over budget in a row before slowing down, and settles on the fastest level that fits, instead of going back to full
//! speed, overshooting and stopping again.

#[derive(Debug, Clone)]
pub struct FrameBudget {
    budget: f64,
    floor_budget: f64,
    level: i32,
    floor: i32,
    over: i32,   // smoothed readings over budget in a row
    warmup: i32, // readings to skip after starting or changing page
    floor_until: f64,
    stopped_at: f64,
    average: Option<f64>,
}

impl Default for FrameBudget {
    fn default() -> Self {
        Self { budget: 0.06, floor_budget: 0.0, level: 0, floor: 0, over: 0, warmup: 1, floor_until: 0.0, stopped_at: 0.0, average: None }
    }
}

impl FrameBudget {
    pub fn level(&self) -> i32 {
        self.level
    }

    /// The window's allowance, as a share of one core, for the whole computer's CPU use in percent (or -1 before the
    /// first reading). 6% when idle, rising to 50% at full load: the busier the computer, the faster the scenes move,
    /// and the worse a slowdown would look.
    pub fn allowance(system_cpu: f64) -> f64 {
        0.06 + 0.44 * system_cpu.clamp(0.0, 100.0) / 100.0
    }

    /// `share` is the window's CPU use since the last reading, as a share of one core; `now` is in seconds; `budget`
    /// is the current allowance.
    pub fn update(&mut self, share: f64, now: f64, budget: f64) -> i32 {
        // A speed that didn't fit is tried again at once when the allowance has grown by a quarter since.
        if budget > self.floor_budget * 1.25 {
            self.floor_until = 0.0;
        }
        self.budget = budget;
        if self.level == 4 {
            // stopped: try the slowest speed again after two minutes
            if now - self.stopped_at >= 120.0 {
                self.level = 3;
                self.average = None;
            }
            return self.level;
        }
        if self.warmup > 0 {
            // starting up or opening a page costs more than the frames that follow
            self.warmup -= 1;
            return self.level;
        }
        let average = match self.average {
            Some(average) => average * 0.6 + share * 0.4,
            None => share,
        };
        self.average = Some(average);
        self.over = if average > self.budget { self.over + 1 } else { 0 };
        if self.over >= 2 {
            // two readings in a row: one busy moment doesn't count
            self.over = 0;
            if self.level < 3 {
                self.level += 1;
                self.floor = self.level; // the faster level didn't fit: don't try it again for ten minutes
                self.floor_until = now + 600.0;
                self.floor_budget = budget;
                self.average = None;
            } else if average > self.budget * 1.5 {
                self.level = 4;
                self.stopped_at = now;
            }
        } else if average < self.budget * 0.6 && self.level > if now < self.floor_until { self.floor } else { 0 } {
            self.level -= 1;
            self.average = None;
        }
        self.level
    }

    /// A different page costs differently: start again at full speed.
    pub fn reset(&mut self) {
        self.level = 0;
        self.floor = 0;
        self.over = 0;
        self.warmup = 1;
        self.floor_until = 0.0;
        self.average = None;
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn allowance_grows_with_load() {
        assert_eq!(FrameBudget::allowance(-1.0), 0.06);
        assert_eq!(FrameBudget::allowance(0.0), 0.06);
        assert_eq!(FrameBudget::allowance(100.0), 0.5);
        assert!((FrameBudget::allowance(74.0) - 0.3856).abs() < 1e-9);
    }

    #[test]
    fn settles_on_the_fastest_speed_that_fits() {
        // The same readings as tests/app/platform.cpp once checked against the C++ version.
        let mut budget = FrameBudget::default();
        let mut now = 0.0;
        let mut allowed = 0.06;
        let mut reading = |budget: &mut FrameBudget, share: f64, allowed: f64, skip: f64| {
            now += 5.0 + skip;
            budget.update(share, now, allowed)
        };
        let steps: &[(f64, i32)] = &[(0.30, 0), (0.03, 0), (0.12, 0), (0.03, 0), (0.10, 0), (0.10, 1), (0.07, 1), (0.07, 2)];
        for &(share, level) in steps {
            assert_eq!(reading(&mut budget, share, allowed, 0.0), level, "share {share}");
        }
        for _ in 0..20 {
            assert_eq!(reading(&mut budget, 0.05, allowed, 0.0), 2); // fits: settles here, no flapping
        }
        assert_eq!(reading(&mut budget, 0.02, allowed, 0.0), 2); // the faster speed didn't fit ten minutes ago
        assert_eq!(reading(&mut budget, 0.02, allowed, 600.0), 1); // later it tries one step faster
        for level in [1, 2, 2, 3, 3, 3] {
            assert_eq!(reading(&mut budget, 0.08, allowed, 0.0), level);
        }
        assert_eq!(reading(&mut budget, 0.20, allowed, 0.0), 3);
        assert_eq!(reading(&mut budget, 0.20, allowed, 0.0), 4); // far over at the slowest speed, twice: stops
        assert_eq!(reading(&mut budget, 0.0, allowed, 0.0), 4);
        assert_eq!(reading(&mut budget, 0.0, allowed, 120.0), 3); // tries the slowest speed after two minutes
        allowed = FrameBudget::allowance(74.0); // a busier computer allows more: the slower speeds are left at once
        for (share, level) in [(0.10, 2), (0.10, 1), (0.10, 0), (0.30, 0), (0.30, 0)] {
            assert_eq!(reading(&mut budget, share, allowed, 0.0), level); // 30% of a core fits at 74%
        }
        budget.reset();
        assert_eq!(budget.level(), 0);
        assert_eq!(reading(&mut budget, 0.50, 0.06, 0.0), 0); // a new page's first reading is skipped too
    }
}
