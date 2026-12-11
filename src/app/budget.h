// How fast the scenes may move, from the window's own CPU use. A monitor must not top its own process list.
#pragma once

#include <optional>

namespace shrew {

// Level 0 is full speed, 1 to 3 slower (see frameMs in MonitorWindow.qml), 4 stopped. It reads the window's CPU share
// every few seconds, smooths it over about 15 s, and settles on the fastest level that fits, instead of going back to
// full speed, overshooting and stopping again.
class FrameBudget
{
public:
    explicit FrameBudget(double budget) : m_budget(budget) {}
    int level() const { return m_level; }
    // `share` is the window's CPU use since the last reading, as a share of one core; `now` is in seconds.
    int update(double share, double now)
    {
        if (m_level == 4) {  // stopped: try the slowest speed again after two minutes
            if (now - m_stoppedAt >= 120) {
                m_level = 3;
                m_average.reset();
            }
            return m_level;
        }
        m_average = m_average ? *m_average * 0.6 + share * 0.4 : share;
        if (*m_average > m_budget) {
            if (m_level < 3) {
                ++m_level;
                m_floor = m_level;  // the faster level didn't fit: don't try it again for ten minutes
                m_floorUntil = now + 600;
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
        m_level = m_floor = 0;
        m_floorUntil = 0;
        m_average.reset();
    }

private:
    double m_budget;
    int m_level = 0;
    int m_floor = 0;
    double m_floorUntil = 0;
    double m_stoppedAt = 0;
    std::optional<double> m_average;
};

}  // namespace shrew
