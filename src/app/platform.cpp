#include "platform.h"
#include "core.h"

#include <QCoreApplication>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>

#ifdef Q_OS_WIN
#include <winsock2.h>
#include <ws2ipdef.h>
#include <iphlpapi.h>
#include <windows.h>
#else
#include <sys/resource.h>
#endif

namespace shrew {

QString dataDir()
{
    const QString chosen = qEnvironmentVariable("SHREW_DATA_DIR");
    if (!chosen.isEmpty())
        return chosen;
    const QString installed = QDir(QCoreApplication::applicationDirPath()).filePath(QStringLiteral(SHREW_DATA_FROM_BIN));
    if (QFileInfo::exists(installed + QStringLiteral("/ui/MonitorWindow.qml")))
        return QDir::cleanPath(installed);
    return QStringLiteral(SHREW_SOURCE_DATA);
}

QString collectorDir()
{
    const QString chosen = qEnvironmentVariable("SHREW_COLLECTORS");
    if (!chosen.isEmpty())
        return chosen;
    const QString installed = QDir(QCoreApplication::applicationDirPath()).filePath(QStringLiteral(SHREW_COLLECTORS_FROM_BIN));
    if (QFileInfo::exists(installed + QStringLiteral("/sample")) || QFileInfo::exists(installed + QStringLiteral("/sample.exe")))
        return QDir::cleanPath(installed);
    return QStringLiteral(SHREW_BUILD_COLLECTORS);
}

QString pythonCommand()
{
    const QString chosen = qEnvironmentVariable("SHREW_PYTHON");
    return chosen.isEmpty() ? QStringLiteral(SHREW_PYTHON) : chosen;
}

std::optional<Command> collectorCommand(const QString &name, const QString &folder)
{
    const QByteArray key = name.toUtf8(), place = folder.toUtf8(), python = pythonCommand().toUtf8();
    const QByteArray found = core::take(shrew_collector_command(core::bytes(key), key.size(), core::bytes(place), place.size(),
                                                                core::bytes(python), python.size()));
    if (found.isEmpty())
        return std::nullopt;
    const QJsonObject command = QJsonDocument::fromJson(found).object();
    QStringList arguments;
    for (const QJsonValue &argument : command.value(QStringLiteral("arguments")).toArray())
        arguments.append(argument.toString());
    return Command{command.value(QStringLiteral("program")).toString(), arguments};
}

std::optional<PingReply> pingReply(const QString &line)
{
    const QByteArray text = line.toUtf8();
    int32_t number = 0;
    double ms = 0;
    if (!shrew_ping_reply(core::bytes(text), text.size(), &number, &ms))
        return std::nullopt;
    return PingReply{number, ms >= 0 ? std::optional<double>(ms) : std::nullopt};
}

#ifdef Q_OS_WIN
// The IPv4 default route with the lowest metric, from the system's routing table.
static QString tableRouter()
{
    MIB_IPFORWARD_TABLE2 *table = nullptr;
    if (GetIpForwardTable2(AF_INET, &table) != NO_ERROR || !table)
        return {};
    QString best;
    ULONG bestMetric = ULONG_MAX;
    for (ULONG index = 0; index < table->NumEntries; ++index) {
        const MIB_IPFORWARD_ROW2 &row = table->Table[index];
        const ULONG hop = row.NextHop.Ipv4.sin_addr.s_addr;
        if (row.DestinationPrefix.PrefixLength != 0 || hop == 0 || row.Metric >= bestMetric)
            continue;
        bestMetric = row.Metric;
        const auto *bytes = reinterpret_cast<const unsigned char *>(&hop);
        best = QStringLiteral("%1.%2.%3.%4").arg(bytes[0]).arg(bytes[1]).arg(bytes[2]).arg(bytes[3]);
    }
    FreeMibTable(table);
    return best;
}
#endif

QString router(const QString &routeTable)
{
#ifdef Q_OS_WIN
    if (routeTable == QLatin1String("/proc/net/route"))  // the default; some systems have no such file
        return tableRouter();
#endif
    QFile file(routeTable);
    if (!file.open(QIODevice::ReadOnly | QIODevice::Text))
        return {};
    const QByteArray table = file.readAll();
    return QString::fromUtf8(core::take(shrew_router_from_table(core::bytes(table), table.size())));
}

double processCpuSeconds()
{
#ifdef Q_OS_WIN
    FILETIME created, exited, kernel, user;
    if (!GetProcessTimes(GetCurrentProcess(), &created, &exited, &kernel, &user))
        return 0;
    auto seconds = [](const FILETIME &time) {
        return ((quint64(time.dwHighDateTime) << 32) | time.dwLowDateTime) / 1e7;
    };
    return seconds(kernel) + seconds(user);
#else
    rusage usage{};
    getrusage(RUSAGE_SELF, &usage);
    auto seconds = [](const timeval &time) { return time.tv_sec + time.tv_usec / 1e6; };
    return seconds(usage.ru_utime) + seconds(usage.ru_stime);
#endif
}

std::optional<bool> batteryDischarging(const QString &supplies)
{
    const QByteArray path = supplies.toUtf8();
    const int32_t state = shrew_battery_discharging(core::bytes(path), path.size());
    return state < 0 ? std::nullopt : std::optional<bool>(state == 1);
}

}  // namespace shrew
