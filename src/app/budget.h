// How fast the scenes may move, from the window's own CPU use. A monitor must not top its own process list.
// The logic is in Rust (core/src/budget.rs); this is the window's handle on it.
#pragma once
#include "core.h"

namespace shrew {

// Level 0 is full speed, 1 to 3 slower (see frameMs in MonitorWindow.qml), 4 stopped. See core/src/budget.rs.
class FrameBudget
{
public:
    int level() const { return shrew_budget_level(m_budget.get()); }
    // The window's allowance, as a share of one core, for the whole computer's CPU use in percent (or -1 before the
    // first reading): 6% when idle, rising to 50% at full load.
    static double allowance(double systemCpu) { return shrew_budget_allowance(systemCpu); }
    // `share` is the window's CPU use since the last reading, as a share of one core; `now` is in seconds; `budget`
    // is the current allowance.
    int update(double share, double now, double budget) { return shrew_budget_update(m_budget.get(), share, now, budget); }
    // A different page costs differently: start again at full speed.
    void reset() { shrew_budget_reset(m_budget.get()); }

private:
    core::Owned<ShrewBudget, shrew_budget_new, shrew_budget_free> m_budget;
};

}  // namespace shrew
