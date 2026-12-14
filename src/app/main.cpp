// Shrew: the standalone window. Collectors run as separate programs (docs/COLLECTORS.md).
#include "dashboard.h"
#include "graphics.h"
#include "platform.h"

#include <QCommandLineParser>
#include <QLoggingCategory>
#include <QProcess>
#include <QOpenGLContext>
#include <QOpenGLFunctions>
#include <QSettings>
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
#include <QDBusConnectionInterface>
#endif

namespace {

// QT_LOGGING_RULES="shrew.graphics.info=true" says whether Shrew draws with Vulkan or OpenGL, and why.
Q_LOGGING_CATEGORY(lcGraphics, "shrew.graphics", QtWarningMsg)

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
        if (std::strcmp(argv[index], "--running") == 0) {
            // For the tray: exit status 0 if a Shrew window is running in this session.
#ifdef SHREW_WITH_DBUS
            int count = 1;
            QCoreApplication core(count, argv);
            QDBusConnection bus = QDBusConnection::sessionBus();
            return bus.isConnected() && bus.interface()->isServiceRegistered(QString::fromLatin1(shrew::AppId)) ? 0 : 1;
#else
            return 1;
#endif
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
    parser.addOption({QStringLiteral("running"), QStringLiteral("Exit with status 0 if Shrew is running.")});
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

    QSettings settings(QStringLiteral("jc372"), QStringLiteral("Shrew Standalone"));
    QString choice = settings.value(QStringLiteral("drawWith")).toString();  // saved as JSON: "\"vulkan\""
    if (choice.size() >= 2 && choice.startsWith(u'"') && choice.endsWith(u'"'))
        choice = choice.mid(1, choice.size() - 2);
    const shrew::GraphicsStart graphics = shrew::chooseGraphics(choice, settings.value(QStringLiteral("vulkanFailed")).toString());
    qCInfo(lcGraphics, "chose %s for the setting %s%s", graphics.vulkan ? "Vulkan" : "OpenGL", qPrintable(graphics.choice),
           graphics.reason.isEmpty() ? "" : qPrintable(QStringLiteral(" (") + graphics.reason + u')'));

    QQmlApplicationEngine engine;
    QQuickWindow *window = shrew::createWindow(app, engine);
    if (!window) {
        std::fprintf(stderr, "Unable to load the Shrew dashboard\n");
        return 1;
    }
    window->setProperty("graphicsStarted", graphics.choice);
    window->setProperty("graphicsReason", graphics.reason);
    window->setProperty("vulkanAvailable", graphics.vulkanAvailable);
    // What Qt actually draws with, and on which GPU, once the window has started drawing. This runs on the render thread,
    // where the OpenGL context is current.
    QObject::connect(window, &QQuickWindow::sceneGraphInitialized, window, [window, device = graphics.device] {
        const QSGRendererInterface *renderer = window->rendererInterface();
        QString name;
        QString gpu;
        switch (renderer ? renderer->graphicsApi() : QSGRendererInterface::Unknown) {
        case QSGRendererInterface::Vulkan:
            name = QStringLiteral("Vulkan");
            gpu = device;
            break;
        case QSGRendererInterface::OpenGL:
            name = QStringLiteral("OpenGL");
            if (QOpenGLContext *context = QOpenGLContext::currentContext())
                gpu = QString::fromLatin1(reinterpret_cast<const char *>(context->functions()->glGetString(GL_RENDERER)));
            break;
        case QSGRendererInterface::Software: name = QStringLiteral("Software"); break;
        default: name = QStringLiteral("Other"); break;
        }
        gpu = gpu.trimmed();
        const QString text = gpu.isEmpty() ? name : name + QStringLiteral(" · ") + gpu;
        qCInfo(lcGraphics, "drawing with %s", qPrintable(text));
        QMetaObject::invokeMethod(window, [window, text] { window->setProperty("graphicsInUse", text); }, Qt::QueuedConnection);
    }, Qt::DirectConnection);

    // Starts a new Shrew in this one's place, on `startPage`, with SHREW_GRAPHICS set to `forced` (or removed if empty).
    const auto relaunch = [&](const QString &startPage, const QString &forced) {
#ifdef SHREW_WITH_DBUS
        if (registered)
            bus.unregisterService(QString::fromLatin1(shrew::AppId));
#endif
        QStringList arguments;
        if (!startPage.isEmpty())
            arguments << QStringLiteral("--page") << startPage;
        QProcess again;
        again.setProgram(QCoreApplication::applicationFilePath());
        again.setArguments(arguments);
        QProcessEnvironment environment = QProcessEnvironment::systemEnvironment();
        if (forced.isEmpty())
            environment.remove(QStringLiteral("SHREW_GRAPHICS"));
        else
            environment.insert(QStringLiteral("SHREW_GRAPHICS"), forced);
        again.setProcessEnvironment(environment);
        again.startDetached();
    };
    // If the graphics can't start (a Vulkan driver that fails late), remember it for this version and start again with
    // OpenGL, instead of Qt's default of aborting.
    QObject::connect(window, &QQuickWindow::sceneGraphError, &app, [&](QQuickWindow::SceneGraphError, const QString &message) {
        qWarning("Shrew: the graphics failed to start: %s", qPrintable(message));
        if (QQuickWindow::graphicsApi() != QSGRendererInterface::Vulkan) {
            QCoreApplication::exit(1);
            return;
        }
        settings.setValue(QStringLiteral("vulkanFailed"), QStringLiteral(SHREW_VERSION));
        settings.sync();
        relaunch(page, QStringLiteral("opengl"));  // never Vulkan again, even if forced
        QCoreApplication::exit(0);
    }, Qt::QueuedConnection);
    // About's "Restart Shrew" after changing the graphics. Picking Vulkan again forgets an earlier failure, so it is tried.
    QObject::connect(window, SIGNAL(restartRequested()), &app, SLOT(quit()));
    bool restarting = false;
    QObject::connect(&app, &QCoreApplication::aboutToQuit, &app, [&] {
        if (!window->property("restarting").toBool() || restarting)
            return;
        restarting = true;
        if (window->property("drawWith").toString() == QLatin1String("vulkan"))
            settings.remove(QStringLiteral("vulkanFailed"));
        settings.sync();
        relaunch(QStringLiteral("about"), QString());
    });
    shrew::Dashboard dashboard(&engine, window);
#ifdef SHREW_WITH_DBUS
    shrew::SessionService service(&dashboard);
    if (registered && !bus.registerObject(QString::fromLatin1(shrew::BusPath), &service, QDBusConnection::ExportAllSlots)) {
        std::fprintf(stderr, "%s\n", qPrintable(bus.lastError().message()));
        return 1;
    }
#endif
    dashboard.showPage(page);
    shrew::checkForRelease(window);
    const int result = app.exec();
    dashboard.close();
    return result;
}

