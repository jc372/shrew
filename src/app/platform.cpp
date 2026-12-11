#include "platform.h"

#include <QCoreApplication>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QRegularExpression>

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
    const QDir dir(folder);
    const QString script = dir.filePath(name + QStringLiteral(".py"));
    if (QFileInfo(script).isFile())
        return Command{pythonCommand(), {QStringLiteral("-S"), script}};
    for (const QString &candidate : {name + QStringLiteral(".exe"), name}) {
        const QFileInfo program(dir.filePath(candidate));
        if (program.isFile() && program.isExecutable())
            return Command{program.filePath(), {}};
    }
    return std::nullopt;
}

std::optional<PingReply> pingReply(const QString &line)
{
    static const QRegularExpression number(QStringLiteral(R"(icmp_seq=(\d+))"));
    static const QRegularExpression spent(QStringLiteral(R"(time=([\d.]+) ms)"));
    static const QRegularExpression lost(QStringLiteral("no answer yet|Unreachable|exceeded|prohibited"));
    const auto key = number.match(line);
    if (!key.hasMatch())
        return std::nullopt;
    const int sequence = key.captured(1).toInt();
    const auto time = spent.match(line);
    if (time.hasMatch())
        return PingReply{sequence, time.captured(1).toDouble()};
    if (lost.match(line).hasMatch())
        return PingReply{sequence, std::nullopt};
    return std::nullopt;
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
    const QStringList lines = QString::fromUtf8(file.readAll()).split(u'\n');
    for (qsizetype index = 1; index < lines.size(); ++index) {
        const QStringList cells = lines[index].split(QRegularExpression(QStringLiteral("\\s+")), Qt::SkipEmptyParts);
        if (cells.size() < 3 || cells[1] != QLatin1String("00000000") || cells[2] == QLatin1String("00000000"))
            continue;
        bool ok = false;
        const quint32 address = cells[2].toUInt(&ok, 16);  // little-endian in the table
        if (!ok)
            continue;
        return QStringLiteral("%1.%2.%3.%4")
            .arg(address & 0xff).arg((address >> 8) & 0xff).arg((address >> 16) & 0xff).arg(address >> 24);
    }
    return {};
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
    const auto text = [](const QString &path) {
        QFile file(path);
        return file.open(QIODevice::ReadOnly) ? QString::fromUtf8(file.readAll()).trimmed() : QString();
    };
    const QDir folder(supplies);
    for (const QString &supply : folder.entryList(QDir::Dirs | QDir::NoDotAndDotDot, QDir::Name)) {
        const QString path = folder.filePath(supply);
        if (text(path + QStringLiteral("/type")) != QLatin1String("Battery") || text(path + QStringLiteral("/scope")) == QLatin1String("Device"))
            continue;
        const QString status = text(path + QStringLiteral("/status"));
        if (!status.isEmpty())
            return status == QLatin1String("Discharging");
    }
    return std::nullopt;
}

}  // namespace shrew
