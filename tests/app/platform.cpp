// Choosing a collector, reading ping output, finding the router, and whether the computer runs on its battery.
#include "platform.h"

#include <QDir>
#include <QFile>
#include <QTemporaryDir>
#include <QTest>

using namespace shrew;

class PlatformTest : public QObject
{
    Q_OBJECT

private slots:
    void collectors()
    {
        QTemporaryDir folder;
        QVERIFY(folder.isValid());
        QVERIFY2(!collectorCommand(QStringLiteral("sample"), folder.path()), "an empty folder has no collector");

        QFile native(folder.filePath(QStringLiteral("sample")));
        QVERIFY(native.open(QIODevice::WriteOnly));
        native.write("#!/bin/sh\necho {}\n");
        native.close();
        native.setPermissions(native.permissions() | QFile::ExeOwner);
        QCOMPARE(collectorCommand(QStringLiteral("sample"), folder.path()), (Command{native.fileName(), {}}));

        QFile script(folder.filePath(QStringLiteral("sample.py")));
        QVERIFY(script.open(QIODevice::WriteOnly));
        script.write("print('{}')\n");
        script.close();
        QCOMPARE(collectorCommand(QStringLiteral("sample"), folder.path()),
                 (Command{pythonCommand(), {QStringLiteral("-S"), script.fileName()}}));

        const auto fallback = collectorCommand(QStringLiteral("sample"), collectorDir());
        QVERIFY2(fallback && fallback->program.endsWith(QStringLiteral("/sample")) && fallback->arguments.isEmpty(),
                 "the native Linux collectors by default");
    }

    void ping()
    {
        QCOMPARE(pingReply(QStringLiteral("64 bytes from 1.1.1.1: icmp_seq=7 ttl=57 time=12.5 ms")), (PingReply{7, 12.5}));
        QCOMPARE(pingReply(QStringLiteral("no answer yet for icmp_seq=8")), (PingReply{8, std::nullopt}));
        QCOMPARE(pingReply(QStringLiteral("From 192.0.2.2 icmp_seq=9 Destination Host Unreachable")), (PingReply{9, std::nullopt}));
        QVERIFY(!pingReply(QStringLiteral("PING 1.1.1.1 (1.1.1.1) 56(84) bytes of data.")));
    }

    void gateway()
    {
        QTemporaryDir folder;
        QFile table(folder.filePath(QStringLiteral("route")));
        QVERIFY(table.open(QIODevice::WriteOnly));
        table.write("Iface\tDestination\tGateway \tFlags\n"
                    "wlan0\t000200C0\t00000000\t0001\n"
                    "wlan0\t00000000\t010200C0\t0003\n");
        table.close();
        QCOMPARE(router(table.fileName()), QStringLiteral("192.0.2.1"));
        QCOMPARE(router(folder.filePath(QStringLiteral("missing"))), QString());
    }

    void powerSource()
    {
        QTemporaryDir folder;
        const auto supply = [&](const QString &name, const QStringList &files) {
            QDir(folder.path()).mkpath(name);
            for (int index = 0; index + 1 < files.size(); index += 2) {
                QFile file(folder.filePath(name + QLatin1Char('/') + files[index]));
                QVERIFY(file.open(QIODevice::WriteOnly));
                file.write(files[index + 1].toUtf8() + '\n');
            }
        };
        QCOMPARE(batteryDischarging(folder.path()), std::nullopt);
        supply(QStringLiteral("AC"), {QStringLiteral("type"), QStringLiteral("Mains")});
        // A mouse's battery says nothing about the computer's.
        supply(QStringLiteral("hid-mouse"), {QStringLiteral("type"), QStringLiteral("Battery"), QStringLiteral("scope"),
                                             QStringLiteral("Device"), QStringLiteral("status"), QStringLiteral("Discharging")});
        QCOMPARE(batteryDischarging(folder.path()), std::nullopt);
        supply(QStringLiteral("BAT0"), {QStringLiteral("type"), QStringLiteral("Battery"), QStringLiteral("status"), QStringLiteral("Charging")});
        QCOMPARE(batteryDischarging(folder.path()), std::optional<bool>(false));
        supply(QStringLiteral("BAT0"), {QStringLiteral("status"), QStringLiteral("Discharging")});
        QCOMPARE(batteryDischarging(folder.path()), std::optional<bool>(true));
    }
};

QTEST_GUILESS_MAIN(PlatformTest)
#include "platform.moc"
