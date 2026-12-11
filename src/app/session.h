// Linux only: one window per user. A second launch asks the first, over D-Bus, to come forward; `shrew --quit` asks it
// to exit.
#pragma once

#include <QDBusConnection>
#include <QDBusError>
#include <QObject>

namespace shrew {

class Dashboard;

class SessionService : public QObject
{
    Q_OBJECT
    Q_CLASSINFO("D-Bus Interface", "io.github.jc372.shrew")

public:
    explicit SessionService(Dashboard *dashboard) : m_dashboard(dashboard) {}

public slots:
    void Open(const QString &token);
    void Quit();

private:
    Dashboard *m_dashboard;
};

inline constexpr auto BusPath = "/io/github/jc372/shrew";
// Ask the running Shrew to come forward. Returns whether it answered.
bool openExisting(QDBusConnection &bus, const QString &token);
// Ask the running Shrew to exit. Returns whether one was running.
bool quitExisting(QDBusConnection &bus);

}  // namespace shrew
