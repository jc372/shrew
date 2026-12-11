// How fast the scenes may move, from the window's own CPU use. A monitor must not top its own process list.
#pragma once

#include <algorithm>
#include <optional>

namespace shrew {

// Level 0 is full speed, 1 to 3 slower (see frameMs in MonitorWindow.qml), 4 stopped. It reads the window's CPU share
// every few seconds, skips the first one after a start or page change, smooths it over about 15 s, needs two
// readings over budget in a row before slowing down, and settles on the fastest level that fits, instead of going back to
// full speed, overshooting and stopping again.
class FrameBudget
{
public:
    FrameBudget() = default;
    int level() const { return m_level; }
    // The window's allowance, as a share of one core, for the whole computer's CPU use in percent (or -1 before the
    // first reading). 6% when idle, rising to 50% at full load: the busier the computer, the faster the scenes move,
    // and the worse a slowdown would look.
    static double allowance(double systemCpu) { return 0.06 + 0.44 * std::clamp(systemCpu, 0.0, 100.0) / 100; }
    // `share` is the window's CPU use since the last reading, as a share of one core; `now` is in seconds; `budget`
    // is the current allowance.
    int update(double share, double now, double budget)
    {
        // A speed that didn't fit is tried again at once when the allowance has grown by a quarter since.
        if (budget > m_floorBudget * 1.25)
            m_floorUntil = 0;
        m_budget = budget;
        if (m_level == 4) {  // stopped: try the slowest speed again after two minutes
            if (now - m_stoppedAt >= 120) {
                m_level = 3;
                m_average.reset();
            }
            return m_level;
        }
        if (m_warmup > 0) {  // starting up or opening a page costs more than the frames that follow
            --m_warmup;
            return m_level;
        }
        m_average = m_average ? *m_average * 0.6 + share * 0.4 : share;
        m_over = *m_average > m_budget ? m_over + 1 : 0;
        if (m_over >= 2) {  // two readings in a row: one busy moment doesn't count
            m_over = 0;
            if (m_level < 3) {
                ++m_level;
                m_floor = m_level;  // the faster level didn't fit: don't try it again for ten minutes
                m_floorUntil = now + 600;
                m_floorBudget = budget;
                m_average.reset();
            } else if (*m_average > m_budget * 1.5) {
                m_level = 4;
                m_stoppedAt = now;
            }
        } else if (*m_average < m_budget * 0.6 && m_level > (now < m_floorUntil ? m_floor : 0)) {
            --m_level;
            m_average.reset();
        }
        return m_level;
    }
    // A different page costs differently: start again at full speed.
    void reset()
    {
        m_level = m_floor = m_over = 0;
        m_warmup = 1;
        m_floorUntil = 0;
        m_average.reset();
    }

private:
    double m_budget = 0.06;
    double m_floorBudget = 0;
    int m_level = 0;
    int m_floor = 0;
    int m_over = 0;     // smoothed readings over budget in a row
    int m_warmup = 1;   // readings to skip after starting or changing page
    double m_floorUntil = 0;
    double m_stoppedAt = 0;
    std::optional<double> m_average;
};

}  // namespace shrew
