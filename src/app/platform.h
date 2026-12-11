// Where Shrew finds its files and collectors, and the small system facts the window needs itself.
#pragma once

#include <QString>
#include <QStringList>
#include <optional>

namespace shrew {

inline constexpr auto AppId = "io.github.jc372.shrew";
inline constexpr int CollectorSeconds = 12;

struct Command {
    QString program;
    QStringList arguments;
    bool operator==(const Command &) const = default;
};

// The folder holding ui/, fonts/ and code/: SHREW_DATA_DIR, the installed share/shrew next to the binary, or src/
// in the source tree.
QString dataDir();
// The collectors for this system (docs/COLLECTORS.md): SHREW_COLLECTORS, the installed ones, or the build's.
QString collectorDir();
// The Python that runs script collectors: SHREW_PYTHON, or the one chosen at build time.
QString pythonCommand();
// How to run collector `name` ('sample' or 'diskmap') from `folder`: a Python script first, then a native program.
std::optional<Command> collectorCommand(const QString &name, const QString &folder);

struct PingReply {
    int number;
    std::optional<double> ms;  // empty for a lost packet
    bool operator==(const PingReply &) const = default;
};
// A line of `ping` output: a reply, a lost packet, or nothing (other output).
std::optional<PingReply> pingReply(const QString &line);
// The default gateway's IPv4 address, or an empty string.
QString router(const QString &routeTable = QStringLiteral("/proc/net/route"));
// CPU seconds this process has used, user and system.
double processCpuSeconds();
// Whether the computer runs on its battery (the collectors' onBattery rule), or empty where that can't be read here.
std::optional<bool> batteryDischarging(const QString &supplies = QStringLiteral("/sys/class/power_supply"));

}  // namespace shrew
