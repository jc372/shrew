#include "dashboard.h"
#include "graphics.h"
#include "platform.h"

#include <QDir>
#include <QFile>
#include <QFontDatabase>
#include <QGuiApplication>
#include <QIcon>
#include <QLoggingCategory>
#include <QProcess>
#include <QQmlApplicationEngine>
#include <QQuickWindow>
#include <QRegularExpression>
#include <QScreen>
#include <QSet>
#include <QStyleHints>
#include <QTimer>
#include <QUrl>
#include <algorithm>

#if defined(__GLIBC__)
#include <malloc.h>
#endif

namespace shrew {

// QT_LOGGING_RULES="shrew.budget.info=true" shows each reading and the speed it chose.
Q_LOGGING_CATEGORY(lcBudget, "shrew.budget", QtWarningMsg)

namespace {

// Everything the window remembers between launches.
const QStringList Options = {
    QStringLiteral("startPage"), QStringLiteral("lastPage"), QStringLiteral("processView"), QStringLiteral("coreView"),
    QStringLiteral("sensorView"), QStringLiteral("hiddenSensors"), QStringLiteral("refreshMs"), QStringLiteral("batteryRefreshMs"),
    QStringLiteral("aioEnabled"), QStringLiteral("pumpSensorId"), QStringLiteral("theme"), QStringLiteral("themeLooks"),
    QStringLiteral("motion"), QStringLiteral("drawWith"), QStringLiteral("sortKey"), QStringLiteral("descending"),
    QStringLiteral("heatmapMetric"), QStringLiteral("batteryHours"), QStringLiteral("pingTarget"), QStringLiteral("pingCount"),
};
constexpr int RestAfterMs = 4000;
constexpr int BaselineFollowUpMs = 500;  // the reading after a baseline, so rates show within about a second
constexpr int PowerCheckMs = 2000;  // how soon a plugged-in charger brings back the normal sampling interval

QString gnomeSetting(const QString &key)
{
    QProcess process;
    process.start(QStringLiteral("gsettings"), {QStringLiteral("get"), QStringLiteral("org.gnome.desktop.interface"), key});
    if (!process.waitForFinished(2000) || process.exitCode() != 0) {
        process.kill();
        return {};
    }
    QString text = QString::fromUtf8(process.readAllStandardOutput()).trimmed();
    if (text.size() >= 2 && text.startsWith(u'\'') && text.endsWith(u'\''))
        text = text.mid(1, text.size() - 2);
    return text;
}

// The CPU counters from /proc/stat in the collector's form, {"cpu": [total, idle], "cpu0": ...}, or undefined without
// /proc. Taken as the window opens, they let the first reading show CPU use at once.
QJSValue cpuCounters(QJSEngine *engine)
{
    QFile stat(QStringLiteral("/proc/stat"));
    if (!stat.open(QIODevice::ReadOnly | QIODevice::Text))
        return QJSValue::UndefinedValue;
    QJSValue counters = engine->newObject();
    for (const QByteArray &line : stat.readAll().split('\n')) {
        const QList<QByteArray> cells = line.simplified().split(' ');
        if (cells.size() < 2 || !cells.first().startsWith("cpu"))
            continue;
        double total = 0;
        for (qsizetype index = 1; index < std::min<qsizetype>(cells.size(), 9); ++index)
            total += cells[index].toDouble();
        const double idle = (cells.size() > 4 ? cells[4].toDouble() : 0) + (cells.size() > 5 ? cells[5].toDouble() : 0);
        QJSValue pair = engine->newArray(2);
        pair.setProperty(0, total);
        pair.setProperty(1, idle);
        counters.setProperty(QString::fromLatin1(cells.first()), pair);
    }
    return counters;
}

}  // namespace

QQuickWindow *createWindow(QGuiApplication &app, QQmlApplicationEngine &engine)
{
    app.setApplicationName(QStringLiteral("Shrew"));
    app.setApplicationVersion(QStringLiteral(SHREW_VERSION));
    app.setDesktopFileName(QString::fromLatin1(AppId));
    QString icon = dataDir() + QStringLiteral("/%1.svg").arg(QLatin1String(AppId));
    if (!QFile::exists(icon))
        icon = dataDir() + QStringLiteral("/../data/%1.svg").arg(QLatin1String(AppId));
    app.setWindowIcon(QIcon(icon));

    if (qEnvironmentVariable("XDG_CURRENT_DESKTOP").contains(QLatin1String("gnome"), Qt::CaseInsensitive)) {
        static const QRegularExpression fontName(QStringLiteral(R"(^(.+) (\d+)$)"));
        const auto font = fontName.match(gnomeSetting(QStringLiteral("font-name")));
        if (font.hasMatch())
            app.setFont(QFont(font.captured(1), font.captured(2).toInt()));
        const QString scheme = gnomeSetting(QStringLiteral("color-scheme"));
        if (scheme == QLatin1String("prefer-dark") || scheme == QLatin1String("prefer-light"))
            app.styleHints()->setColorScheme(scheme == QLatin1String("prefer-dark") ? Qt::ColorScheme::Dark : Qt::ColorScheme::Light);
    }

    const QDir fonts(dataDir() + QStringLiteral("/fonts"));
    for (const QString &file : fonts.entryList({QStringLiteral("*.ttf")}, QDir::Files, QDir::Name))
        QFontDatabase::addApplicationFont(fonts.filePath(file));

    // Before loading, which takes a moment: by the first reading the counters have moved, even on a fast machine.
    const QJSValue counters = cpuCounters(&engine);
    engine.load(QUrl::fromLocalFile(dataDir() + QStringLiteral("/ui/MonitorWindow.qml")));
    if (engine.rootObjects().isEmpty())
        return nullptr;
    auto *window = qobject_cast<QQuickWindow *>(engine.rootObjects().constFirst());
    if (!window)
        return nullptr;
    window->setProperty("cpuBaseline", QVariant::fromValue(counters));
    const QRect screen = app.primaryScreen()->availableGeometry();
    window->resize(std::min(window->width(), screen.width()), std::min(window->height(), screen.height()));
    // About's "Licenses": installed next to ui/, or at the top of the source tree.
    for (const QString &path : {dataDir() + QStringLiteral("/THIRD-PARTY-NOTICES.md"), dataDir() + QStringLiteral("/../THIRD-PARTY-NOTICES.md")}) {
        if (QFile::exists(path)) {
            window->setProperty("noticesUrl", QUrl::fromLocalFile(QDir::cleanPath(path)));
            break;
        }
    }
    return window;
}

Dashboard::Dashboard(QQmlApplicationEngine *engine, QQuickWindow *window, QObject *parent)
    : QObject(parent), settings(QStringLiteral("jc372"), QStringLiteral("Shrew Standalone")), m_engine(engine), m_window(window)
{
    QJSEngine::setObjectOwnership(window, QJSEngine::CppOwnership);  // the engine's garbage collector must not take it
    m_js = engine->newQObject(window);
    m_clock.start();
    for (const QString &key : Options) {
        const QVariant saved = settings.value(key);
        if (!saved.isValid())
            continue;
        const QJSValue value = parse(saved.toString().toUtf8());
        if (!value.isError())
            m_js.setProperty(key, value);
    }
    // Before themeLooks, one outfit and background applied to every theme. They become the current theme's, and stay in
    // the file for older versions.
    if (!settings.contains(QStringLiteral("themeLooks"))) {
        QJSValue look = engine->newObject();
        for (const char *key : {"outfit", "wallpaper", "wallpaperPicture"}) {
            const QJSValue value = parse(settings.value(QLatin1String(key)).toString().toUtf8());
            if (value.isString())
                look.setProperty(QLatin1String(key), value);
        }
        if (!look.property(QStringLiteral("outfit")).isUndefined() || !look.property(QStringLiteral("wallpaper")).isUndefined()
            || !look.property(QStringLiteral("wallpaperPicture")).isUndefined()) {
            QJSValue looks = engine->newObject();
            looks.setProperty(m_js.property(QStringLiteral("theme")).toString(), look);
            m_js.setProperty(QStringLiteral("themeLooks"), looks);
            saveJson(QStringLiteral("themeLooks"), looks);
        }
    }

    const QJSValue size = parse(settings.value(QStringLiteral("windowSize")).toString().toUtf8());
    if (size.isArray() && size.property(QStringLiteral("length")).toInt() == 2) {
        const QRect screen = window->screen()->availableGeometry();
        window->resize(std::min(size.property(0).toInt(), screen.width()), std::min(size.property(1).toInt(), screen.height()));
    }
    if (settings.value(QStringLiteral("windowMaximized")).toString() == QLatin1String("true"))
        window->showMaximized();
    else
        window->show();

    connect(window, SIGNAL(optionChanged(QString,QVariant)), this, SLOT(saveOption(QString,QVariant)));
    connect(window, SIGNAL(checkVulkanRequested()), this, SLOT(checkVulkan()));
    connect(window, SIGNAL(scanDirectory(QString)), this, SLOT(scan(QString)));
    connect(window, SIGNAL(pageChanged()), this, SLOT(pageChanged()));
    connect(window, SIGNAL(pausedChanged()), this, SLOT(pauseChanged()));
    connect(window, SIGNAL(batteryHoursChanged()), this, SLOT(battery()));
    connect(window, SIGNAL(sampleMsChanged()), this, SLOT(setInterval()));
    connect(window, SIGNAL(startPing()), this, SLOT(startPing()));
    connect(window, SIGNAL(stopPing()), this, SLOT(stopPing()));

    liveTimer = new QTimer(this);
    liveTimer->setInterval(property("sampleMs").toInt());
    connect(liveTimer, &QTimer::timeout, this, &Dashboard::sample);
    liveTimer->start();
    // Samples slow down on battery, so the charger is noticed here rather than at the next slow sample.
    powerSource = [] { return batteryDischarging(); };
    discharging = powerSource();
    powerTimer = new QTimer(this);
    powerTimer->setInterval(PowerCheckMs);
    connect(powerTimer, &QTimer::timeout, this, &Dashboard::checkPower);
    if (discharging.has_value())
        powerTimer->start();
    m_sensorTimer = new QTimer(this);
    m_sensorTimer->setInterval(15000);
    connect(m_sensorTimer, &QTimer::timeout, this, &Dashboard::sensors);
    m_sensorTimer->start();
    m_sizeTimer = new QTimer(this);
    m_sizeTimer->setSingleShot(true);
    m_sizeTimer->setInterval(800);
    connect(m_sizeTimer, &QTimer::timeout, this, &Dashboard::saveSize);
    auto later = [this] { m_sizeTimer->start(); };
    connect(window, &QWindow::widthChanged, this, later);
    connect(window, &QWindow::heightChanged, this, later);
    connect(window, &QWindow::visibilityChanged, this, later);

    // Wayland doesn't tell apps they're minimized, only that they're no longer exposed.
    m_restTimer = new QTimer(this);
    m_restTimer->setSingleShot(true);
    m_restTimer->setInterval(RestAfterMs);
    connect(m_restTimer, &QTimer::timeout, this, &Dashboard::rest);
    window->installEventFilter(this);
    pulseTimer = new QTimer(this);
    pulseTimer->setInterval(1000);
    connect(pulseTimer, &QTimer::timeout, this, &Dashboard::pulse);
    pulseTimer->start();
    m_budgetTimer = new QTimer(this);
    m_budgetTimer->setInterval(5000);
    connect(m_budgetTimer, &QTimer::timeout, this, &Dashboard::keepBudget);
    m_budgetTimer->start();
    pulse();  // the shrew's mood, likewise: a starting point now, and a first figure soon
    QTimer::singleShot(300, this, &Dashboard::pulse);
    refreshDashboard();
}

Dashboard::~Dashboard()
{
    for (QProcess *process : std::as_const(jobs)) {
        process->disconnect(this);
        process->kill();
        process->waitForFinished(300);
    }
    if (ping) {
        ping->disconnect(this);
        ping->kill();
        ping->waitForFinished(300);
    }
}

QVariant Dashboard::property(const char *name) const
{
    return m_window->property(name);
}

bool Dashboard::eventFilter(QObject *watched, QEvent *event)
{
    if (event->type() == QEvent::Expose) {
        auto *window = qobject_cast<QWindow *>(watched);
        if (window && !window->isExposed()) {
            m_restTimer->start();
        } else {
            m_restTimer->stop();
            if (property("resting").toBool())
                wake();
        }
    }
    return false;
}

void Dashboard::rest()
{
    // Out of sight: drop the pages, scenes and caches, and only keep the charts' history going.
    m_window->setProperty("resting", true);
    m_window->setProperty("cpuNow", -1);  // don't come back in an old mood
    m_window->setProperty("sustainedCpu", 0);
    liveTimer->setInterval(std::max(5000, property("sampleMs").toInt()));
    QTimer::singleShot(500, this, &Dashboard::trim);
}

void Dashboard::trim()
{
    if (!property("resting").toBool())
        return;
    m_window->releaseResources();
    m_engine->collectGarbage();
    m_engine->trimComponentCache();
#if defined(__GLIBC__)
    malloc_trim(0);
#endif
}

void Dashboard::wake()
{
    m_window->setProperty("resting", false);
    setInterval();
    refreshDashboard();
}

void Dashboard::pulse()
{
    // The CPU load that drives the animation, apart from the refresh setting.
    if (!m_window->isVisible() || property("resting").toBool() || property("paused").toBool()) {
        cpuTimes.reset();
        loads.clear();
        return;
    }
    QFile stat(QStringLiteral("/proc/stat"));
    if (!stat.open(QIODevice::ReadOnly | QIODevice::Text))
        return;  // no /proc: the sample's own counters drive the animation instead
    const QStringList cells = QString::fromLatin1(stat.readLine()).split(u' ', Qt::SkipEmptyParts);
    if (cells.size() < 9)
        return;
    double total = 0;
    for (int index = 1; index <= 8; ++index)
        total += cells[index].toDouble();
    countCpu(total, cells[4].toDouble() + cells[5].toDouble());  // all, idle and I/O wait
}

void Dashboard::countCpu(double total, double idle)
{
    if (cpuTimes && total > cpuTimes->first) {
        const double share = (idle - cpuTimes->second) / (total - cpuTimes->first);
        feel(100 * std::clamp(1 - share, 0.0, 1.0));
    }
    cpuTimes = std::pair{total, idle};
}

void Dashboard::feel(double load)
{
    loads.append(load);
    while (loads.size() > 6)
        loads.removeFirst();
    const auto recent = loads.mid(std::max<qsizetype>(0, loads.size() - 3));
    double recentSum = 0, sum = 0;
    for (double value : recent)
        recentSum += value;
    for (double value : std::as_const(loads))
        sum += value;
    m_window->setProperty("cpuNow", recentSum / recent.size());
    m_window->setProperty("sustainedCpu", loads.size() == 6 ? sum / 6 : 0);
}

void Dashboard::keepBudget()
{
    // Slow the scenes down when the window uses too much CPU, settling on the fastest speed that fits.
    const double used = processCpuSeconds();
    const double now = m_clock.nsecsElapsed() / 1e9;
    if (m_cpuUsed && (property("moving").toBool() || m_budget.level() == 4)) {
        const double share = (used - m_cpuUsed->first) / std::max(0.001, now - m_cpuUsed->second);
        const double allowance = FrameBudget::allowance(property("cpuNow").toDouble());
        const int level = m_budget.update(share, now, allowance);
        qCInfo(lcBudget, "window %.1f%% of a core, allowed %.0f%%, speed level %d", share * 100, allowance * 100, level);
        if (level != property("strain").toInt())
            m_window->setProperty("strain", level);
    }
    m_cpuUsed = std::pair{used, now};
}

void Dashboard::saveSize()
{
    const Qt::WindowStates state = m_window->windowStates();
    const bool normal = !(state & (Qt::WindowMinimized | Qt::WindowMaximized | Qt::WindowFullScreen));
    if (normal) {
        QJSValue size = m_engine->newArray(2);
        size.setProperty(0, m_window->width());
        size.setProperty(1, m_window->height());
        saveJson(QStringLiteral("windowSize"), size);
    }
    if (normal || state == Qt::WindowMaximized)
        saveJson(QStringLiteral("windowMaximized"), QJSValue(state == Qt::WindowMaximized));
}

QJSValue Dashboard::parse(const QByteArray &json)
{
    if (json.trimmed().isEmpty())
        return m_engine->newErrorObject(QJSValue::SyntaxError, QStringLiteral("empty"));
    // JSON.parse, not evaluate: collector output is data and must never run as code.
    QJSValue result = m_engine->globalObject().property(QStringLiteral("JSON")).property(QStringLiteral("parse"))
                          .call({QJSValue(QString::fromUtf8(json))});
    return result;
}

QJSValue Dashboard::call(const QString &method, const QJSValueList &arguments)
{
    return m_js.property(method).callWithInstance(m_js, arguments);
}

void Dashboard::set(const QString &name, const QJSValue &value)
{
    m_js.setProperty(name, value);
}

// Asks the Vulkan loader again, when the user picks Vulkan in About: a driver may have been installed or removed since
// Shrew started. Direct, so the window sees the answer as soon as its signal returns.
void Dashboard::checkVulkan()
{
    m_window->setProperty("vulkanAvailable", pickVulkanDevice(vulkanDevices()) >= 0);
}

void Dashboard::saveOption(const QString &name, const QVariant &value)
{
    const QJSValue script = value.metaType() == QMetaType::fromType<QJSValue>() ? value.value<QJSValue>()
                                                                                 : m_engine->toScriptValue(value);
    saveJson(name, script);
}

void Dashboard::saveJson(const QString &name, const QJSValue &value)
{
    const QString text = m_engine->globalObject().property(QStringLiteral("JSON")).property(QStringLiteral("stringify"))
                             .call({value}).toString();
    if (settings.value(name).toString() != text) {
        settings.setValue(name, text);
        settings.sync();  // now, not at exit: a freeze shouldn't lose a preference
    }
}

void Dashboard::run(const QString &key, const QStringList &arguments, Receive receive, Failure failure, bool disk)
{
    if (jobs.contains(key))
        return;
    const auto command = collectorCommand(disk ? QStringLiteral("diskmap") : QStringLiteral("sample"), collectorDir());
    if (!command) {
        if (failure)
            failure();
        return;
    }
    auto *process = new QProcess(this);
    jobs.insert(key, process);
    // Stop a collector that hangs, on every system.
    auto *limit = new QTimer(process);
    limit->setSingleShot(true);
    connect(limit, &QTimer::timeout, process, &QProcess::kill);

    connect(process, &QProcess::finished, this, [=, this](int exitCode, QProcess::ExitStatus status) {
        limit->stop();
        const QByteArray output = process->readAllStandardOutput();
        if (jobs.value(key) == process)
            jobs.remove(key);
        process->deleteLater();
        const QJSValue data = parse(output);
        if (data.isError()) {
            if (failure)
                failure();
            return;
        }
        if ((exitCode == 0 && status == QProcess::NormalExit) || disk)
            receive(data);
        else if (failure)
            failure();
    });
    connect(process, &QProcess::errorOccurred, this, [=, this](QProcess::ProcessError error) {
        if (error != QProcess::FailedToStart)
            return;
        limit->stop();
        if (jobs.value(key) == process)
            jobs.remove(key);
        process->deleteLater();
        if (failure)
            failure();
    });
    process->start(command->program, command->arguments + arguments);
    limit->start(CollectorSeconds * 1000);
}

void Dashboard::sample()
{
    if (!m_window->isVisible() || property("paused").toBool())
        return;
    QStringList arguments = {QStringLiteral("--graphics"), QStringLiteral("--track")};
    const bool resting = property("resting").toBool();
    const int page = property("page").toInt();
    if (!resting && property("needsDetails").toBool())
        arguments << QStringLiteral("--details");
    if (!resting && page == property("networkPage").toInt())
        arguments << QStringLiteral("--apps");
    if (!resting && (page == property("overviewPage").toInt() || page == property("networkPage").toInt()))
        arguments << QStringLiteral("--wifi");
    // Listing every process is the most expensive reading, so only the page that shows them asks.
    if (!resting && page == property("processesPage").toInt())
        arguments << QStringLiteral("--process-gpu");
    // The power page ranks apps, so it lists processes too, with GPU time but not network connections.
    else if (!resting && page == property("powerPage").toInt())
        arguments << QStringLiteral("--power");
    else
        arguments << QStringLiteral("--quick");

    run(QStringLiteral("live"), arguments, [this](const QJSValue &data) {
        const QJSValue counters = data.property(QStringLiteral("cpu")).property(QStringLiteral("cpu"));
        if (!QFile::exists(QStringLiteral("/proc/stat")) && counters.isArray())
            countCpu(counters.property(0).toNumber(), counters.property(1).toNumber());
        if (m_window->isVisible() && !property("paused").toBool()) {
            // Rates (CPU, network, disks) compare two readings. After opening, waking or a pause the first is only a
            // baseline, so take the next one soon rather than a whole refresh interval (5 s or more on battery) later.
            const bool baseline = m_js.property(QStringLiteral("previous")).isNull();
            const QJSValue result = call(QStringLiteral("acceptSample"), {data});
            if (result.isError())
                qWarning("acceptSample: %s", qPrintable(result.toString()));
            set(QStringLiteral("sampleFailed"), false);
            if (baseline && !result.isError())
                QTimer::singleShot(BaselineFollowUpMs, this, &Dashboard::sample);
        }
    }, [this] { set(QStringLiteral("sampleFailed"), true); });
}

void Dashboard::open(const QString &token)
{
    if (!token.isEmpty())
        qputenv("XDG_ACTIVATION_TOKEN", token.toUtf8());  // lets the compositor raise the window for the click that asked
    if (m_window->windowStates() & Qt::WindowMinimized)
        m_window->showNormal();
    m_window->raise();
    m_window->requestActivate();
}

void Dashboard::showPage(const QString &page)
{
    if (!page.isEmpty())
        call(QStringLiteral("showPage"), {page});
}

void Dashboard::refreshDashboard()
{
    run(QStringLiteral("system"), {QStringLiteral("--system")}, [this](const QJSValue &data) { set(QStringLiteral("system"), data); });
    pageChanged();
    sensors();
}

void Dashboard::battery()
{
    const int hours = property("batteryHours").toInt();
    run(QStringLiteral("battery"), {QStringLiteral("--battery"), QString::number(hours)}, [this, hours](const QJSValue &data) {
        set(QStringLiteral("batteryStats"), data);
        if (hours != property("batteryHours").toInt())
            battery();
    });
}

void Dashboard::sensors()
{
    if (m_window->isVisible() && !property("paused").toBool() && !property("resting").toBool()) {
        fans();
        battery();
    }
}

void Dashboard::fans()
{
    auto receive = [this](const QJSValue &data) {
        if (!property("paused").toBool())
            set(QStringLiteral("fans"), data);
    };
    run(QStringLiteral("fans"), {QStringLiteral("--fans")}, receive, [this, receive] { receive(m_engine->newArray()); });
}

void Dashboard::stopPing()
{
    QProcess *process = ping;
    ping = nullptr;
    m_window->setProperty("pingRunning", false);
    if (process) {
        process->kill();
        process->waitForFinished(300);
        process->deleteLater();
    }
}

void Dashboard::startPing()
{
    // A short run the user asked for, one packet a second. Never repeats by itself: servers block endless pings.
    stopPing();
    call(QStringLiteral("clearPings"));
    const QString target = property("pingTarget").toString();
    if (target == QLatin1String("off"))
        return;
    const QString host = target == QLatin1String("router") ? router()
        : target == QLatin1String("cloudflare")            ? QStringLiteral("1.1.1.1")
        : target == QLatin1String("google")                ? QStringLiteral("8.8.8.8")
                                                           : QString();
    if (host.isEmpty()) {
        set(QStringLiteral("pingProblem"), QStringLiteral("offline"));
        return;
    }
    int count = property("pingCount").toInt();
    if (count != 10 && count != 30 && count != 60)
        count = 10;
    auto *process = new QProcess(this);
    ping = process;
    QProcessEnvironment environment = QProcessEnvironment::systemEnvironment();
    environment.insert(QStringLiteral("LC_ALL"), QStringLiteral("C"));
    process->setProcessEnvironment(environment);
    auto seen = std::make_shared<QSet<int>>();

    auto receive = [this, process, seen] {
        while (ping == process && process->canReadLine()) {
            const auto reply = pingReply(QString::fromUtf8(process->readLine()));
            if (!reply)
                continue;
            seen->insert(reply->number);
            call(QStringLiteral("acceptPing"), {reply->number, reply->ms ? QJSValue(*reply->ms) : QJSValue(QJSValue::NullValue)});
        }
    };
    connect(process, &QProcess::readyReadStandardOutput, this, receive);
    connect(process, &QProcess::finished, this, [this, process, seen, count, receive](int code, QProcess::ExitStatus) {
        if (ping != process)
            return;
        receive();
        if (code > 1 && seen->isEmpty()) {
            set(QStringLiteral("pingProblem"), QStringLiteral("offline"));
        } else if (code <= 1) {
            for (int number = 1; number <= count; ++number)  // ping doesn't report a lost last packet
                if (!seen->contains(number))
                    call(QStringLiteral("acceptPing"), {number, QJSValue(QJSValue::NullValue)});
        }
        ping = nullptr;
        m_window->setProperty("pingRunning", false);
        process->deleteLater();
    });
    connect(process, &QProcess::errorOccurred, this, [this, process](QProcess::ProcessError error) {
        if (ping == process && error == QProcess::FailedToStart) {
            set(QStringLiteral("pingProblem"), QStringLiteral("missing"));
            stopPing();
        }
    });
    m_window->setProperty("pingRunning", true);
    process->start(QStringLiteral("ping"), {QStringLiteral("-n"), QStringLiteral("-O"), QStringLiteral("-i"), QStringLiteral("1"),
                                            QStringLiteral("-W"), QStringLiteral("2"), QStringLiteral("-c"), QString::number(count), host});
}

void Dashboard::setInterval()
{
    // Hidden, it samples every 5 s at most often, as rest() set.
    liveTimer->setInterval(std::max(property("resting").toBool() ? 5000 : 0, property("sampleMs").toInt()));
}

void Dashboard::checkPower()
{
    const std::optional<bool> now = powerSource();
    if (now != discharging) {
        discharging = now;
        sample();  // its battery reading switches the interval
    }
}

void Dashboard::pageChanged()
{
    sample();
    m_budget.reset();  // pages cost differently to redraw
    m_window->setProperty("strain", 0);
    const int page = property("page").toInt();
    if (page == property("aioPage").toInt() && !property("paused").toBool())
        fans();
    if (page == property("storagePage").toInt()) {
        run(QStringLiteral("smart"), {QStringLiteral("--smart")}, [this](const QJSValue &data) { set(QStringLiteral("smart"), data); });
        run(QStringLiteral("drive-log"), {QStringLiteral("--drive-log")},
            [this](const QJSValue &data) { set(QStringLiteral("driveLog"), data); });
    }
}

void Dashboard::pauseChanged()
{
    call(QStringLiteral("resetBaseline"));
    m_js.setProperty(QStringLiteral("cpuBaseline"), cpuCounters(m_engine));
    if (property("paused").toBool())
        stopPing();
    sample();
    sensors();
}

void Dashboard::scan(const QString &path)
{
    run(QStringLiteral("scan"), {path}, [this](const QJSValue &data) { call(QStringLiteral("showDiskResult"), {data}); },
        [this] {
            QJSValue error = m_engine->newObject();
            error.setProperty(QStringLiteral("error"), QStringLiteral("The folder scan did not finish."));
            call(QStringLiteral("showDiskResult"), {error});
        },
        true);
}

void Dashboard::close()
{
    stopPing();
    liveTimer->stop();
    m_sensorTimer->stop();
    powerTimer->stop();
    m_budgetTimer->stop();
    pulseTimer->stop();
    m_restTimer->stop();
    if (m_sizeTimer->isActive()) {
        m_sizeTimer->stop();
        saveSize();
    }
    settings.sync();  // written now, not left for later: an upgrade may stop Shrew next
}

}  // namespace shrew
