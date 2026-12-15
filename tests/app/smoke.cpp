// Launch the actual dashboard against the real collectors: saved options, live memory, pause and resume, disk scan,
// the shrew's mood, ping, network apps, heat slowdowns, and resting. Readings that would load the CPU are faked.
#include "dashboard.h"

#include <QDir>
#include <QFile>
#include <QGuiApplication>
#include <QQmlApplicationEngine>
#include <QQuickItem>
#include <QQuickWindow>
#include <QTemporaryDir>
#include <QTest>
#include <QTimer>

using namespace shrew;

namespace {

QTemporaryDir *testDir;

// An item by objectName anywhere in the visual tree. A Control's contentItem isn't a QObject child, so findChild misses it.
QQuickItem *findItem(QQuickItem *root, const QString &name)
{
    if (root->objectName() == name)
        return root;
    for (QQuickItem *child : root->childItems()) {
        if (QQuickItem *found = findItem(child, name))
            return found;
    }
    return nullptr;
}

QVariantList list(const QJSValue &value)
{
    return value.toVariant().toList();
}

}  // namespace

class SmokeTest : public QObject
{
    Q_OBJECT

private slots:
    void initTestCase()
    {
        testDir = new QTemporaryDir;
        QVERIFY(testDir->isValid());
        qputenv("XDG_CONFIG_HOME", testDir->path().toUtf8());
        qputenv("SHREW_STATE_DIR", (testDir->path() + QStringLiteral("/state")).toUtf8());
    }

    void cleanupTestCase() { delete testDir; }

    void dashboard()
    {
        QSettings settings(QStringLiteral("jc372"), QStringLiteral("Shrew Standalone"));
        settings.setValue(QStringLiteral("startPage"), QStringLiteral("\"processes\""));
        settings.setValue(QStringLiteral("refreshMs"), QStringLiteral("5000"));
        settings.setValue(QStringLiteral("batteryRefreshMs"), QStringLiteral("7000"));
        settings.sync();

        QQmlApplicationEngine engine;
        QQuickWindow *window = createWindow(*qGuiApp, engine);
        QVERIFY(window);
        Dashboard dashboard(&engine, window);
        const QJSValue js = dashboard.window();

        QVERIFY(QTest::qWaitFor([&] {
            return window->property("memoryPercent").toDouble() > 0 && !dashboard.jobs.contains(QStringLiteral("system"));
        }, 9000));
        QVERIFY(window->isVisible());
        // CPU use shows with the first reading, like memory, from counters taken as the window opened; not a reading
        // (a whole refresh interval, 5 s here) later.
        QVERIFY(js.property(QStringLiteral("trends")).property(QStringLiteral("cpu")).property(QStringLiteral("length")).toInt() > 0);
        QVERIFY(!window->property("sampleFailed").toBool());
        QCOMPARE(window->property("page"), window->property("processesPage"));
        QVERIFY(!window->property("processHeatmap").toBool());
        // Try the heatmap without saving it, then make it the favorite.
        window->setProperty("processHeatmap", true);
        settings.sync();
        QVERIFY(!settings.value(QStringLiteral("processView")).isValid());
        QVERIFY(QMetaObject::invokeMethod(window->findChild<QObject *>(QStringLiteral("favoriteView")), "click"));
        settings.sync();
        QCOMPARE(settings.value(QStringLiteral("processView")).toString(), QStringLiteral("\"heatmap\""));
        const auto cores = list(js.property(QStringLiteral("coreNames"))).size();
        QCOMPARE(dashboard.call(QStringLiteral("wholeCpu"), {100}).toNumber(), 100.0 / cores);
        // On battery the interval has its own setting, whatever this computer runs on now.
        const bool onBattery = window->property("batteryPowered").toBool();
        QCOMPARE(dashboard.liveTimer->interval(), onBattery ? 7000 : 5000);
        // It follows the power source both ways. Paused, so no real sample replaces the made-up readings.
        window->setProperty("paused", true);
        for (const bool discharging : {!onBattery, onBattery}) {
            window->setProperty("snapshot", QVariantMap{{QStringLiteral("batteryNow"),
                QVariantMap{{QStringLiteral("percentage"), 50}, {QStringLiteral("onBattery"), discharging}}}});
            QCOMPARE(dashboard.liveTimer->interval(), discharging ? 7000 : 5000);
        }
        // A charger plugged in or pulled out asks for a sample at once, not at the next slow one.
        const std::optional<bool> wasDischarging = dashboard.discharging;
        dashboard.powerSource = [&] { return std::optional<bool>(!wasDischarging.value_or(false)); };
        dashboard.checkPower();
        QCOMPARE(dashboard.discharging, std::optional<bool>(!wasDischarging.value_or(false)));
        window->setProperty("paused", false);
        QTest::qWait(10);

        const QString active = onBattery ? QStringLiteral("batteryRefreshMs") : QStringLiteral("refreshMs");
        dashboard.call(QStringLiteral("setOption"), {active, 1000});
        QCOMPARE(dashboard.liveTimer->interval(), 1000);
        settings.sync();
        QCOMPARE(settings.value(active).toString(), QStringLiteral("1000"));
        QCOMPARE(settings.value(onBattery ? QStringLiteral("refreshMs") : QStringLiteral("batteryRefreshMs")).toString(),
                 onBattery ? QStringLiteral("5000") : QStringLiteral("7000"));
        window->setProperty("paused", true);
        QVERIFY(js.property(QStringLiteral("previous")).isNull());
        window->setProperty("paused", false);
        QVERIFY(QTest::qWaitFor([&] { return !js.property(QStringLiteral("previous")).isNull(); }, 9000));

        // The disk map scans through its own collector.
        QDir folder(testDir->path());
        QVERIFY(folder.mkpath(QStringLiteral("folder")));
        QFile example(folder.filePath(QStringLiteral("folder/example.txt")));
        QVERIFY(example.open(QIODevice::WriteOnly));
        example.write("Example data\n");
        example.close();
        QJSValue scanned;
        dashboard.run(QStringLiteral("scan"), {folder.filePath(QStringLiteral("folder"))},
                      [&](const QJSValue &data) { scanned = data; }, {}, true);
        QVERIFY(QTest::qWaitFor([&] { return !scanned.isUndefined(); }, 9000));
        QCOMPARE(scanned.property(QStringLiteral("path")).toString(), folder.filePath(QStringLiteral("folder")));

        // Duplicate labels and an unreadable channel exercise persistent selection.
        window->setProperty("paused", true);
        dashboard.set(QStringLiteral("fans"), dashboard.parse(R"([
            {"id": "a", "name": "test · Pump", "channel": "fan1", "value": 0},
            {"id": "b", "name": "test · Pump", "channel": "fan7", "value": 2818},
            {"id": "c", "name": "test · Other", "channel": "fan3", "value": null}])"));
        dashboard.call(QStringLiteral("setOption"), {QStringLiteral("aioEnabled"), true});
        dashboard.call(QStringLiteral("setOption"), {QStringLiteral("pumpSensorId"), QStringLiteral("b")});
        dashboard.call(QStringLiteral("setOption"), {QStringLiteral("startPage"), QStringLiteral("aio")});
        window->setProperty("page", window->property("aioPage"));
        QObject *picker = window->findChild<QObject *>(QStringLiteral("pumpSensorPicker"));
        QVERIFY(picker);
        QCOMPARE(picker->property("currentIndex").toInt(), 2);
        QCOMPARE(js.property(QStringLiteral("pumpSensor")).property(QStringLiteral("value")).toInt(), 2818);
        dashboard.set(QStringLiteral("fans"), dashboard.parse("[]"));
        QVERIFY(js.property(QStringLiteral("pumpSensor")).isNull());
        settings.sync();
        QCOMPARE(settings.value(QStringLiteral("pumpSensorId")).toString(), QStringLiteral("\"b\""));

        window->setProperty("sortKey", QStringLiteral("disk"));
        window->setProperty("descending", false);
        window->setProperty("heatmapMetric", QStringLiteral("rss"));
        window->setProperty("batteryHours", 6);
        window->setProperty("page", window->property("storagePage"));
        dashboard.call(QStringLiteral("setOption"), {QStringLiteral("startPage"), QStringLiteral("last")});
        window->setProperty("page", window->property("aioPage"));
        QVERIFY(js.property(QStringLiteral("history")).hasProperty(QStringLiteral("today")));

        // Moving animations: still on battery by default, moving on a charger or when set to on, and off really
        // stops the clock.
        window->setProperty("paused", false);
        QCOMPARE(window->property("motion").toString(), QStringLiteral("battery"));
        const auto battery = [&](bool discharging) {
            window->setProperty("snapshot", QVariantMap{{QStringLiteral("batteryNow"),
                QVariantMap{{QStringLiteral("percentage"), 50}, {QStringLiteral("onBattery"), discharging}}}});
        };
        for (const bool discharging : {true, false}) {
            battery(discharging);
            QCOMPARE(window->property("moving").toBool(), !discharging);
        }
        battery(true);
        dashboard.call(QStringLiteral("setOption"), {QStringLiteral("motion"), QStringLiteral("on")});
        QVERIFY(window->property("moving").toBool());
        dashboard.call(QStringLiteral("setOption"), {QStringLiteral("motion"), QStringLiteral("off")});
        const QVariant clock = window->property("sceneClock");
        QTest::qWait(300);
        QVERIFY(!window->property("moving").toBool());
        QCOMPARE(window->property("sceneClock"), clock);

        // The shrew has its own CPU reading: the 5-second refresh doesn't hold it up.
        dashboard.pulseTimer->stop();
        shrew_mood_reset(dashboard.mood.get());
        window->setProperty("cpuNow", -1);
        dashboard.pulse();
        QTest::qWait(200);
        dashboard.pulse();
        const double now = window->property("cpuNow").toDouble();
        QVERIFY2(now >= 0 && now <= 100, qPrintable(QString::number(now)));

        // A busy CPU has to last six seconds to start the rage. These readings are fake.
        window->setProperty("paused", true);
        shrew_mood_clear_loads(dashboard.mood.get());
        const QList<std::pair<QList<double>, bool>> moods = {
            {{95, 95, 95, 95, 95}, false}, {{10, 10, 10, 10, 10, 10}, false}, {{95, 90, 95, 90, 95, 90}, true},
            {{70, 70, 70, 70, 70, 70}, true}, {{20, 20, 20, 20, 20, 20}, false}};
        for (const auto &[readings, raging] : moods) {
            for (double value : readings)
                dashboard.feel(value);
            QCOMPARE(window->property("raging").toBool(), raging);
        }

        // Out of sight, the shrew forgets its mood.
        for (int index = 0; index < 6; ++index)
            dashboard.feel(95);
        QVERIFY(window->property("raging").toBool());
        dashboard.rest();
        QVERIFY(!window->property("raging").toBool());
        QCOMPARE(window->property("cpuNow").toDouble(), -1.0);
        window->setProperty("resting", false);

        // A late reply replaces "no answer yet".
        QCOMPARE(window->property("pingTarget").toString(), QStringLiteral("off"));
        QVERIFY(!dashboard.ping);
        for (const auto &[key, spent] : QList<std::pair<int, QJSValue>>{
                 {1, QJSValue(10)}, {2, QJSValue(QJSValue::NullValue)}, {3, QJSValue(14)}, {2, QJSValue(900)}})
            dashboard.call(QStringLiteral("acceptPing"), {key, spent});
        QCOMPARE(list(js.property(QStringLiteral("pingTimes"))), (QVariantList{10, 900, 14}));

        // A run is capped, and nothing pings until asked.
        QFile tool(folder.filePath(QStringLiteral("ping")));
        QVERIFY(tool.open(QIODevice::WriteOnly));
        tool.write("#!/bin/sh\nprintf \"%s\\n\" \"$*\" >> \"$0.log\"\necho \"64 bytes from x: icmp_seq=1 ttl=1 time=5 ms\"\n");
        tool.close();
        tool.setPermissions(tool.permissions() | QFile::ExeOwner);
        const QByteArray path = qgetenv("PATH");
        qputenv("PATH", testDir->path().toUtf8() + ':' + path);
        dashboard.call(QStringLiteral("setOption"), {QStringLiteral("pingTarget"), QStringLiteral("cloudflare")});
        QVERIFY(!dashboard.ping);
        QCOMPARE(window->property("pingCount").toInt(), 10);
        dashboard.call(QStringLiteral("setOption"), {QStringLiteral("pingCount"), 30});
        dashboard.call(QStringLiteral("startPing"));
        QVERIFY(window->property("pingRunning").toBool());
        QVERIFY(QTest::qWaitFor([&] { return !window->property("pingRunning").toBool(); }, 9000));
        qputenv("PATH", path);
        QFile log(folder.filePath(QStringLiteral("ping.log")));
        QVERIFY(log.open(QIODevice::ReadOnly));
        QCOMPARE(log.readAll(), QByteArray("-n -O -i 1 -W 2 -c 30 1.1.1.1\n"));
        const QVariantList pings = list(js.property(QStringLiteral("pings")));
        QCOMPARE(pings.size(), 30);
        QCOMPARE(pings[0].toMap().value(QStringLiteral("ms")).toInt(), 5);
        QVERIFY(pings[1].toMap().value(QStringLiteral("ms")).isNull());

        // Apps on the network and heat slowdowns are worked out in the core: see core/src/readings.rs's tests.

        // Out of sight, the open page is dropped; coming back rebuilds it with the same choice.
        dashboard.rest();
        QTest::qWait(700);
        QVERIFY(!window->findChild<QObject *>(QStringLiteral("pumpSensorPicker")));
        dashboard.wake();
        QVERIFY(window->findChild<QObject *>(QStringLiteral("pumpSensorPicker")));

        // The tray's Configure and About open Customize, About scrolled into view. Unknown pages change nothing.
        dashboard.showPage(QStringLiteral("system"));
        QCOMPARE(window->property("page"), window->property("systemPage"));
        dashboard.showPage(QStringLiteral("nowhere"));
        QCOMPARE(window->property("page"), window->property("systemPage"));
        dashboard.showPage(QStringLiteral("about"));
        QCOMPARE(window->property("page"), window->property("customizePage"));
        QVERIFY(QTest::qWaitFor([&] { return !window->property("aboutRequested").toBool(); }, 3000));
        QQuickItem *about = window->findChild<QQuickItem *>(QStringLiteral("aboutPanel"));
        QVERIFY(about);
        const QPointF top = about->mapToItem(window->contentItem(), QPointF(0, 0));
        QVERIFY2(top.y() < window->height(), "About is scrolled into view");
        QVERIFY(window->findChild<QObject *>(QStringLiteral("copyVersion")));
        QVERIFY(window->property("noticesUrl").toUrl().isLocalFile());  // About's "Licenses" has a file to open
        dashboard.showPage(QStringLiteral("customize"));
        QCOMPARE(window->property("page"), window->property("customizePage"));
        // On Overview only the big panel's scene moves; the window's background holds still, and moves elsewhere.
        window->setProperty("paused", false);
        window->setProperty("motion", QStringLiteral("on"));
        window->setProperty("strain", 0);
        QCOMPARE(window->property("frameMs").toInt(), window->property("batteryPowered").toBool() ? 125 : 66);
        QQuickItem *background = findItem(window->contentItem(), QStringLiteral("windowBackdrop"));
        QVERIFY(background);
        dashboard.showPage(QStringLiteral("overview"));
        QVERIFY(QTest::qWaitFor([&] { return window->property("moving").toBool(); }, 3000));
        const double held = background->property("clock").toDouble();
        QVERIFY(QTest::qWaitFor([&] { return window->property("sceneClock").toDouble() > held + 0.05; }, 5000));
        QCOMPARE(background->property("clock").toDouble(), held);
        dashboard.showPage(QStringLiteral("system"));
        QVERIFY(QTest::qWaitFor([&] { return background->property("clock").toDouble() > held; }, 5000));
        window->setProperty("motion", QStringLiteral("off"));
        window->setProperty("paused", true);
        // About's graphics switch: Vulkan only after a fresh driver check; a change waits for a restart.
        QCOMPARE(window->property("drawWith").toString(), QStringLiteral("auto"));
        dashboard.showPage(QStringLiteral("about"));
        QQuickItem *restart = nullptr;
        QVERIFY(QTest::qWaitFor([&] { return (restart = findItem(window->contentItem(), QStringLiteral("restartShrew"))); }, 3000));
        QQuickItem *unused = findItem(window->contentItem(), QStringLiteral("restartShrew"));
        QVERIFY(restart);
        QVERIFY(!restart->isVisible());
        window->setProperty("vulkanAvailable", false);
        QMetaObject::invokeMethod(window, "pickGraphics", Q_ARG(QVariant, QStringLiteral("vulkan")));
        const bool vulkan = window->property("vulkanAvailable").toBool();  // what this machine's driver check found
        QCOMPARE(window->property("drawWith").toString(), vulkan ? QStringLiteral("vulkan") : QStringLiteral("auto"));
        QCOMPARE(window->property("graphicsNote").toString().isEmpty(), vulkan);
        QMetaObject::invokeMethod(window, "pickGraphics", Q_ARG(QVariant, QStringLiteral("opengl")));
        QCOMPARE(window->property("drawWith").toString(), QStringLiteral("opengl"));
        QVERIFY(window->property("graphicsNote").toString().isEmpty());
        QVERIFY(restart->isVisible());
        QMetaObject::invokeMethod(window, "pickGraphics", Q_ARG(QVariant, QStringLiteral("auto")));
        QVERIFY(!restart->isVisible());
        dashboard.showPage(QStringLiteral("aio"));  // the page the restored window below expects to reopen on
        QCOMPARE(window->property("page"), window->property("aioPage"));

        {
            QQmlApplicationEngine restoredEngine;
            QQuickWindow *restoredWindow = createWindow(*qGuiApp, restoredEngine);
            QVERIFY(restoredWindow);
            Dashboard restored(&restoredEngine, restoredWindow);
            QCOMPARE(restoredWindow->property("page"), restoredWindow->property("aioPage"));
            QCOMPARE(restoredWindow->property("pumpSensorId").toString(), QStringLiteral("b"));
            QCOMPARE(restoredWindow->property("motion").toString(), QStringLiteral("off"));
            QCOMPARE(restoredWindow->property("pingCount").toInt(), 30);
            QVERIFY(!restored.ping);  // remembered, not restarted
            QCOMPARE(restoredWindow->property("sortKey").toString(), QStringLiteral("disk"));
            QCOMPARE(restoredWindow->property("descending").toBool(), false);
            QCOMPARE(restoredWindow->property("heatmapMetric").toString(), QStringLiteral("rss"));
            QCOMPARE(restoredWindow->property("batteryHours").toInt(), 6);
            restored.close();
            restoredWindow->close();
        }
        dashboard.close();
        window->close();
    }

    // A red alert in the kernel log (a failed suspend, an unclean end to the previous boot) flashes the Kernel entry
    // and shows what the previous boot was full of. SHREW_TEST_SHOTS names a folder to save pictures of it in.
    void kernelRedAlert()
    {
        QStringList warnings;
        static QStringList *seen;
        seen = &warnings;
        qInstallMessageHandler([](QtMsgType, const QMessageLogContext &, const QString &text) {
            if (text.contains(QLatin1String(".qml:")))
                *seen << text;
        });
        QQmlApplicationEngine engine;
        QQuickWindow *window = createWindow(*qGuiApp, engine);
        QVERIFY(window);
        Dashboard dashboard(&engine, window);
        QVERIFY(QTest::qWaitFor([&] { return window->property("memoryPercent").toDouble() > 0 && dashboard.jobs.isEmpty(); }, 9000));
        // Paused, the collectors can't replace the reading below with this computer's own.
        window->setProperty("paused", true);
        QVERIFY(QTest::qWaitFor([&] { return dashboard.jobs.isEmpty(); }, 9000));
        const QString suspend = QStringLiteral("asus-glymur-ec 9-0076: PM: failed to suspend async: error -5");
        const QJSValue reading = engine.toScriptValue(QVariantMap{
            {QStringLiteral("uptime"), 600}, {QStringLiteral("errors"), 3}, {QStringLiteral("warnings"), 1}, {QStringLiteral("level"), QStringLiteral("bad")},
            {QStringLiteral("previous"), QVariantMap{{QStringLiteral("clean"), false}, {QStringLiteral("ended"), 1797132412.0},
                {QStringLiteral("partial"), true}, {QStringLiteral("trouble"), QVariantList{
                    QVariantMap{{QStringLiteral("source"), QStringLiteral("asus-glymur-ec 9-0076")}, {QStringLiteral("message"), suspend},
                                {QStringLiteral("count"), 1470}, {QStringLiteral("since"), 1797132000.0}, {QStringLiteral("last"), 1797132412.0}},
                    QVariantMap{{QStringLiteral("source"), QStringLiteral("geni_i2c a84000.i2c")},
                                {QStringLiteral("message"), QStringLiteral("geni_i2c a84000.i2c: GPI transfer failed: -5")},
                                {QStringLiteral("count"), 13336}, {QStringLiteral("since"), 1797100384.0}, {QStringLiteral("last"), 1797132412.0}}}}}},
            {QStringLiteral("alerts"), QVariantList{
                QVariantMap{{QStringLiteral("severity"), QStringLiteral("bad")}, {QStringLiteral("kind"), QStringLiteral("boot")}, {QStringLiteral("key"), QStringLiteral("boot")},
                            {QStringLiteral("text"), QStringLiteral("The previous boot ended without a clean shutdown (a freeze, crash or power loss). Before it ended: 1470× ") + suspend}},
                QVariantMap{{QStringLiteral("severity"), QStringLiteral("warn")}, {QStringLiteral("kind"), QStringLiteral("pcie")}, {QStringLiteral("key"), QStringLiteral("pcie")},
                            {QStringLiteral("text"), QStringLiteral("6 correctable PCIe errors on 0005:00:00.0 (SSD) this boot")}}}}});
        window->setProperty("kernel", QVariant::fromValue(reading));
        QCOMPARE(window->property("kernelTrouble").toString(), QStringLiteral("bad"));
        window->setProperty("page", window->property("overviewPage"));
        QQuickItem *flash = nullptr;
        QVERIFY(QTest::qWaitFor([&] { return (flash = findItem(window->contentItem(), QStringLiteral("kernelFlash"))); }, 3000));
        QVERIFY(flash->isVisible());
        QVERIFY(QTest::qWaitFor([&] { return flash->opacity() > 0.3; }, 3000));
        const QString shots = qEnvironmentVariable("SHREW_TEST_SHOTS");
        if (!shots.isEmpty())
            window->grabWindow().save(shots + QStringLiteral("/kernel-alert-overview.png"));
        window->setProperty("page", window->property("kernelPage"));
        QQuickItem *before = nullptr;
        QVERIFY(QTest::qWaitFor([&] { return (before = findItem(window->contentItem(), QStringLiteral("kernelBefore"))); }, 3000));
        QVERIFY(before->isVisible());
        QTest::qWait(300);
        if (!shots.isEmpty())
            window->grabWindow().save(shots + QStringLiteral("/kernel-alert-page.png"));
        // Yellow only: no flashing.
        QJSValue calm = engine.toScriptValue(QVariantMap{{QStringLiteral("uptime"), 600}, {QStringLiteral("alerts"), QVariantList{
            QVariantMap{{QStringLiteral("severity"), QStringLiteral("warn")}, {QStringLiteral("kind"), QStringLiteral("pcie")}, {QStringLiteral("key"), QStringLiteral("pcie")},
                        {QStringLiteral("text"), QStringLiteral("6 correctable PCIe errors")}}}}});
        window->setProperty("kernel", QVariant::fromValue(calm));
        QCOMPARE(window->property("kernelTrouble").toString(), QStringLiteral("warn"));
        QVERIFY(!flash->isVisible());
        qInstallMessageHandler(nullptr);
        QVERIFY2(warnings.isEmpty(), qPrintable(warnings.join(u'\n')));
        dashboard.close();
        window->close();
    }

    // Each theme keeps its own outfit and background, the Customize cards and the dressing preview show them, and they
    // survive a restart. Settings from before per-theme looks become the current theme's.
    void npuReadings()
    {
        QStringList warnings;
        static QStringList *seen;
        seen = &warnings;
        qInstallMessageHandler([](QtMsgType, const QMessageLogContext &, const QString &text) {
            if (text.contains(QLatin1String(".qml:")))
                *seen << text;
        });
        QQmlApplicationEngine engine;
        QQuickWindow *window = createWindow(*qGuiApp, engine);
        QVERIFY(window);
        Dashboard dashboard(&engine, window);
        QVERIFY(QTest::qWaitFor([&] { return window->property("memoryPercent").toDouble() > 0 && dashboard.jobs.isEmpty(); }, 9000));
        // Paused, the collectors can't replace the reading below with this computer's own.
        window->setProperty("paused", true);
        QVERIFY(QTest::qWaitFor([&] { return dashboard.jobs.isEmpty(); }, 9000));
        const auto app = [](int pid, const char *name, bool service) {
            return QVariantMap{{QStringLiteral("pid"), pid}, {QStringLiteral("name"), QString::fromLatin1(name)}, {QStringLiteral("service"), service}};
        };
        const QVariantMap npu{{QStringLiteral("id"), QStringLiteral("cdsp")}, {QStringLiteral("name"), QStringLiteral("Hexagon NPU")},
            {QStringLiteral("vendor"), QStringLiteral("Qualcomm")}, {QStringLiteral("soc"), QStringLiteral("glymur")},
            {QStringLiteral("state"), QStringLiteral("running")}, {QStringLiteral("firmware"), QStringLiteral("qccdsp8480.mbn")},
            {QStringLiteral("temp"), 52.4}, {QStringLiteral("vectorTemp"), 52.4}, {QStringLiteral("matrixTemp"), 50.1},
            {QStringLiteral("device"), QStringLiteral("/dev/fastrpc-cdsp")}, {QStringLiteral("access"), QStringLiteral("ready")},
            {QStringLiteral("runtime"), false},
            {QStringLiteral("apps"), QVariantList{app(4242, "llama-server", false), app(812, "cdsprpcd", true)}}};
        const QVariant none = QVariant::fromValue(nullptr);   // null in QML (an empty QVariant is undefined)
        // Every field the collector sends, null where an Adreno reports nothing (docs/COLLECTORS.md).
        QVariantMap gpu;
        for (const char *key : {"busy", "memoryBusy", "memoryClock", "memory", "total", "hotspot", "memoryTemp", "watts",
                                "powerLimit", "fanRpm", "fanPercent", "linkWidth"})
            gpu.insert(QString::fromLatin1(key), none);
        gpu.insert(QStringLiteral("id"), QStringLiteral("3d00000.gpu"));
        gpu.insert(QStringLiteral("name"), QStringLiteral("adreno-44070001"));
        gpu.insert(QStringLiteral("driver"), QStringLiteral("adreno"));
        gpu.insert(QStringLiteral("linkSpeed"), QString());
        gpu.insert(QStringLiteral("pciId"), QString());
        gpu.insert(QStringLiteral("address"), QString());
        gpu.insert(QStringLiteral("governor"), QStringLiteral("simple_ondemand"));
        gpu.insert(QStringLiteral("clockSteps"), 3);
        gpu.insert(QStringLiteral("temp"), 48.0);
        gpu.insert(QStringLiteral("clock"), 547.0);
        gpu.insert(QStringLiteral("maxClock"), 1200.0);
        gpu.insert(QStringLiteral("residency"), QVariantList{QVariantList{300, 750}, QVariantList{547, 200}, QVariantList{1200, 50}});
        window->setProperty("snapshot", QVariantMap{{QStringLiteral("npus"), QVariantList{npu}}, {QStringLiteral("gpus"), QVariantList{gpu}}});
        window->setProperty("graphicsTrends", QVariantMap{{QStringLiteral("cdsp"),
            QVariantMap{{QStringLiteral("temp"), QVariantList{45.5, 46.0, 49.2, 52.4}}}}});
        const int gpuPage = window->property("gpuPage").toInt();
        QCOMPARE(window->property("pageTitles").toList().at(gpuPage).toString(), QStringLiteral("GPU & NPU"));
        const QString shots = qEnvironmentVariable("SHREW_TEST_SHOTS");

        window->setProperty("page", window->property("overviewPage"));
        QQuickItem *card = nullptr;
        QVERIFY(QTest::qWaitFor([&] { return (card = findItem(window->contentItem(), QStringLiteral("npuCard"))); }, 3000));
        QVERIFY(card->isVisible());
        QTest::qWait(300);
        if (!shots.isEmpty())
            window->grabWindow().save(shots + QStringLiteral("/npu-overview.png"));

        window->setProperty("page", gpuPage);
        QQuickItem *panel = nullptr;
        QVERIFY(QTest::qWaitFor([&] { return (panel = findItem(window->contentItem(), QStringLiteral("npuPanel"))); }, 3000));
        QVERIFY(panel->isVisible());
        QCOMPARE(panel->property("apps").toList().size(), 1);
        QCOMPARE(panel->property("services").toList().size(), 1);
        QVERIFY(panel->property("listed").toBool());
        QTest::qWait(300);
        if (!shots.isEmpty())
            window->grabWindow().save(shots + QStringLiteral("/npu-gpu-page.png"));
        // Time at each clock: below the NPU, closed until opened.
        QQuickItem *clockTimes = findItem(window->contentItem(), QStringLiteral("clockTimes"));
        QVERIFY(clockTimes && clockTimes->isVisible());
        QVERIFY(clockTimes->y() > panel->y());
        QVERIFY(!window->property("clockTimesOpen").toBool());
        const qreal closedHeight = clockTimes->height();
        window->setProperty("clockTimesOpen", true);
        QVERIFY(QTest::qWaitFor([&] { return clockTimes->height() > closedHeight + 40; }, 3000));
        if (!shots.isEmpty()) {
            const int height = window->height();
            window->setHeight(1700);   // tall enough to show the section below the NPU
            QTest::qWait(400);
            window->grabWindow().save(shots + QStringLiteral("/clock-times-open.png"));
            window->setHeight(height);
        }

        // Without an NPU, the page keeps its old name.
        window->setProperty("snapshot", QVariantMap{});
        QCOMPARE(window->property("pageTitles").toList().at(gpuPage).toString(), QStringLiteral("GPU"));
        qInstallMessageHandler(nullptr);
        QVERIFY2(warnings.isEmpty(), qPrintable(warnings.join(u'\n')));
    }

    void themeLooks()
    {
        QSettings settings(QStringLiteral("jc372"), QStringLiteral("Shrew Standalone"));
        settings.clear();
        settings.setValue(QStringLiteral("theme"), QStringLiteral("\"reef\""));
        settings.setValue(QStringLiteral("outfit"), QStringLiteral("\"crown\""));
        settings.setValue(QStringLiteral("wallpaper"), QStringLiteral("\"plain\""));
        settings.setValue(QStringLiteral("startPage"), QStringLiteral("\"customize\""));
        settings.sync();
        const auto text = [](QObject *object, const char *name) {
            if (!object)
                qFatal("missing item while reading %s", name);
            return object->property(name).toString();
        };
        {
            QQmlApplicationEngine engine;
            QQuickWindow *window = createWindow(*qGuiApp, engine);
            QVERIFY(window);
            Dashboard dashboard(&engine, window);
            QCOMPARE(text(window, "outfit"), QStringLiteral("crown"));
            QCOMPARE(text(window, "wallpaper"), QStringLiteral("plain"));
            settings.sync();
            QVERIFY(settings.value(QStringLiteral("themeLooks")).toString().contains(QStringLiteral("\"reef\"")));
            QCOMPARE(settings.value(QStringLiteral("outfit")).toString(), QStringLiteral("\"crown\""));  // kept for older versions

            dashboard.call(QStringLiteral("setOption"), {QStringLiteral("theme"), QStringLiteral("comic")});
            QCOMPARE(text(window, "outfit"), QStringLiteral("theme"));
            QCOMPARE(text(window, "shownOutfit"), QStringLiteral("cape"));
            dashboard.call(QStringLiteral("setOption"), {QStringLiteral("outfit"), QStringLiteral("headphones")});
            QCOMPARE(text(window, "shownOutfit"), QStringLiteral("headphones"));
            QCOMPARE(text(window, "wallpaper"), QStringLiteral("theme"));
            dashboard.call(QStringLiteral("setOption"), {QStringLiteral("theme"), QStringLiteral("reef")});
            QCOMPARE(text(window, "shownOutfit"), QStringLiteral("crown"));

            QCOMPARE(window->property("page"), window->property("customizePage"));
            QObject *dressing = nullptr;
            QVERIFY(QTest::qWaitFor([&] { return (dressing = window->findChild<QObject *>(QStringLiteral("dressingShrew"))); }, 3000));
            QCOMPARE(text(dressing, "outfit"), QStringLiteral("crown"));
            QCOMPARE(text(findItem(window->contentItem(), QStringLiteral("cardShrew-comic")), "outfit"), QStringLiteral("headphones"));
            QCOMPARE(text(findItem(window->contentItem(), QStringLiteral("cardShrew-reef")), "outfit"), QStringLiteral("crown"));
            QCOMPARE(text(findItem(window->contentItem(), QStringLiteral("cardShrew-burrow")), "outfit"), QStringLiteral("headlamp"));
            dashboard.call(QStringLiteral("setOption"), {QStringLiteral("outfit"), QStringLiteral("none")});
            QCOMPARE(text(dressing, "outfit"), QStringLiteral("none"));
            dashboard.close();
        }
        {
            QQmlApplicationEngine engine;
            QQuickWindow *window = createWindow(*qGuiApp, engine);
            Dashboard dashboard(&engine, window);
            QCOMPARE(text(window, "shownOutfit"), QStringLiteral("none"));
            QCOMPARE(text(window, "wallpaper"), QStringLiteral("plain"));
            dashboard.call(QStringLiteral("setOption"), {QStringLiteral("theme"), QStringLiteral("comic")});
            QCOMPARE(text(window, "shownOutfit"), QStringLiteral("headphones"));
            dashboard.close();
        }
        settings.clear();
    }
};

QTEST_MAIN(SmokeTest)
#include "smoke.moc"
