#include "platform.h"

#include <QCoreApplication>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QRegularExpression>

#ifdef Q_OS_WIN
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

QString router(const QString &routeTable)
{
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

}  // namespace shrew
