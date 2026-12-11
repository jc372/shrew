// Shrew: the standalone window. Collectors run as separate programs (docs/COLLECTORS.md).
#include "dashboard.h"
#include "platform.h"

#include <QCommandLineParser>
#include <QGuiApplication>
#include <QQmlApplicationEngine>
#include <QQuickWindow>
#include <cstdio>
#include <cstring>
#include <vector>

#ifdef __linux__
#include <QSocketNotifier>
#include <csignal>
#include <sys/prctl.h>
#include <unistd.h>
#endif
#ifdef SHREW_WITH_DBUS
#include "session.h"
#endif

namespace {

#ifdef __linux__
// The tray asks for a reading every few seconds: run the panel collector without starting Qt.
[[noreturn]] void runPanel(const char *program)
{
    const auto command = shrew::collectorCommand(QStringLiteral("sample"), shrew::collectorDir());
    if (!command) {
        std::fprintf(stderr, "%s: no collector in %s\n", program, qPrintable(shrew::collectorDir()));
        std::_Exit(127);
    }
    QList<QByteArray> parts = {command->program.toLocal8Bit()};
    for (const QString &argument : command->arguments + QStringList{QStringLiteral("--panel")})
        parts.append(argument.toLocal8Bit());
    std::vector<const char *> limited = {"timeout", "-k", "2s", "12s"};
    for (const QByteArray &part : parts)
        limited.push_back(part.constData());
    limited.push_back(nullptr);
    execvp("timeout", const_cast<char *const *>(limited.data()));
    execv(parts.constFirst().constData(), const_cast<char *const *>(limited.data() + 4));
    std::perror(program);
    std::_Exit(127);
}
#endif

#ifdef __linux__
// SIGTERM (an upgrade, logging out) and SIGINT end the event loop, so settings are saved as on a normal exit.
int signalPipe[2] = {-1, -1};

void quitOnSignals(QCoreApplication &app)
{
    if (pipe(signalPipe) != 0)
        return;
    auto *notifier = new QSocketNotifier(signalPipe[0], QSocketNotifier::Read, &app);
    QObject::connect(notifier, &QSocketNotifier::activated, &app, [notifier] {
        notifier->setEnabled(false);
        QCoreApplication::quit();
    });
    struct sigaction action = {};
    action.sa_handler = [](int) {
        const char byte = 1;
        [[maybe_unused]] const ssize_t written = write(signalPipe[1], &byte, 1);
    };
    sigemptyset(&action.sa_mask);
    action.sa_flags = SA_RESTART;
    sigaction(SIGTERM, &action, nullptr);
    sigaction(SIGINT, &action, nullptr);
    sigaction(SIGHUP, &action, nullptr);
}
#endif

}  // namespace

int main(int argc, char *argv[])
{
#ifdef __linux__
    // Huge pages round Qt's many small heaps up by over 100 MB. This has to run before Qt loads.
    prctl(PR_SET_THP_DISABLE, 1, 0, 0, 0);
    if (argc > 1 && std::strcmp(argv[1], "--panel") == 0) {
        // collectorDir() needs the application's folder, which needs a QCoreApplication.
        int count = 1;
        QCoreApplication probe(count, argv);
        runPanel(argv[0]);
    }
#endif
    // Answered before Qt's GUI starts, so they work without a display.
    for (int index = 1; index < argc; ++index) {
        if (std::strcmp(argv[index], "--version") == 0) {
            std::printf("Shrew %s\n", SHREW_VERSION);
            return 0;
        }
        if (std::strcmp(argv[index], "--quit") == 0) {
            // The tray's "Exit Shrew". Nothing running is nothing to do.
#ifdef SHREW_WITH_DBUS
            int count = 1;
            QCoreApplication core(count, argv);
            QDBusConnection bus = QDBusConnection::sessionBus();
            if (bus.isConnected())
                shrew::quitExisting(bus);
            return 0;
#else
            std::fprintf(stderr, "%s: --quit needs D-Bus\n", argv[0]);
            return 1;
#endif
        }
    }
    const QByteArray token = qgetenv("XDG_ACTIVATION_TOKEN");  // Qt clears it at startup
    QGuiApplication app(argc, argv);
#ifdef __linux__
    quitOnSignals(app);
#endif
    QCommandLineParser parser;
    parser.setApplicationDescription(QStringLiteral("Shrew system monitor"));
    parser.addHelpOption();
    parser.addOption({QStringLiteral("version"), QStringLiteral("Show the version.")});
    parser.addOption({QStringLiteral("quit"), QStringLiteral("Close the running Shrew.")});
    const QCommandLineOption pageOption(QStringLiteral("page"),
        QStringLiteral("Open on this page: overview, processes, cpu, gpu, power, storage, diskmap, network, sensors, system, "
                       "aio, customize, or about."), QStringLiteral("page"));
    parser.addOption(pageOption);
    parser.addOption({QStringLiteral("about"), QStringLiteral("Open on About Shrew (the same as --page about).")});
    parser.process(app);
    const QString page = parser.isSet(QStringLiteral("about")) ? QStringLiteral("about") : parser.value(pageOption);

#ifdef SHREW_WITH_DBUS
    QDBusConnection bus = QDBusConnection::sessionBus();
    const bool registered = bus.isConnected() && bus.registerService(QString::fromLatin1(shrew::AppId));
    if (bus.isConnected() && !registered)
        return shrew::openExisting(bus, QString::fromUtf8(token), page) ? 0 : 1;
#endif

    QQmlApplicationEngine engine;
    QQuickWindow *window = shrew::createWindow(app, engine);
    if (!window) {
        std::fprintf(stderr, "Unable to load the Shrew dashboard\n");
        return 1;
    }
    shrew::Dashboard dashboard(&engine, window);
#ifdef SHREW_WITH_DBUS
    shrew::SessionService service(&dashboard);
    if (registered && !bus.registerObject(QString::fromLatin1(shrew::BusPath), &service, QDBusConnection::ExportAllSlots)) {
        std::fprintf(stderr, "%s\n", qPrintable(bus.lastError().message()));
        return 1;
    }
#endif
    dashboard.showPage(page);
    const int result = app.exec();
    dashboard.close();
    return result;
}

