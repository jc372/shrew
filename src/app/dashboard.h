// Runs the collectors and feeds the QML window, as shrew.py's Dashboard did.
#pragma once

#include "budget.h"
#include "core.h"

#include <QElapsedTimer>
#include <QHash>
#include <QJSValue>
#include <QObject>
#include <QSettings>
#include <QStringList>
#include <functional>
#include <optional>

class QProcess;
class QQmlApplicationEngine;
class QQuickWindow;
class QTimer;
class QGuiApplication;

namespace shrew {

// Load the dashboard QML into a new engine. Returns the window, or nullptr if the QML failed to load.
QQuickWindow *createWindow(QGuiApplication &app, QQmlApplicationEngine &engine);

void checkForRelease(QQuickWindow *window);

class Dashboard : public QObject
{
    Q_OBJECT

public:
    using Receive = std::function<void(const QJSValue &)>;
    using Failure = std::function<void()>;

    Dashboard(QQmlApplicationEngine *engine, QQuickWindow *window, QObject *parent = nullptr);
    ~Dashboard() override;

    // Run a collector and hand its JSON to `receive`; `failure` runs when it can't start, fails or prints no JSON.
    void run(const QString &key, const QStringList &arguments, Receive receive, Failure failure = {}, bool disk = false);
    // The same with the collector's output as it printed it; `receive` returns false when it isn't usable.
    void runRaw(const QString &key, const QStringList &arguments, std::function<bool(const QByteArray &)> receive,
                Failure failure = {}, bool disk = false);
    QJSValue call(const QString &method, const QJSValueList &arguments = {});
    void set(const QString &name, const QJSValue &value);
    QJSValue parse(const QByteArray &json);  // JSON text to a JavaScript value, or an error value
    QJSValue window() const { return m_js; }
    void open(const QString &token = {});
    void showPage(const QString &page);  // a page key, or "about" for the About section of Customize
    void close();

    // State the tests look at.
    QHash<QString, QProcess *> jobs;
    QProcess *ping = nullptr;
    core::Owned<ShrewMood, shrew_mood_new, shrew_mood_free> mood;  // the shrew's mood (core/src/mood.rs)
    core::Owned<ShrewTracker, shrew_tracker_new, shrew_tracker_free> tracker;  // readings (core/src/readings.rs)
    QSettings settings;
    QTimer *liveTimer;
    QTimer *pulseTimer;
    QTimer *powerTimer;
    std::function<std::optional<bool>()> powerSource;  // whether on battery; tests replace it
    std::optional<bool> discharging;

public slots:
    void saveOption(const QString &name, const QVariant &value);
    void checkVulkan();
    void scan(const QString &path);
    void pageChanged();
    void pauseChanged();
    void battery();
    void setInterval();
    void checkPower();
    void startPing();
    void stopPing();
    void sample();
    void sensors();
    void clearKernelAlerts();
    void fans();
    void rest();
    void wake();
    void pulse();
    void feel(double load);
    void countCpu(double total, double idle);
    void keepBudget();
    void saveSize();
    void refreshDashboard();
    void trim();

protected:
    bool eventFilter(QObject *watched, QEvent *event) override;

private:
    QVariant property(const char *name) const;
    void saveJson(const QString &name, const QJSValue &value);
    void showFeeling(double now, double sustained);

    QQmlApplicationEngine *m_engine;
    QQuickWindow *m_window;
    QJSValue m_js;
    QTimer *m_sensorTimer;
    QTimer *m_sizeTimer;
    QTimer *m_restTimer;
    QTimer *m_budgetTimer;
    QElapsedTimer m_clock;
    QElapsedTimer m_kernelClock;
    std::optional<std::pair<double, double>> m_cpuUsed;  // process CPU seconds, clock seconds
    FrameBudget m_budget;
};

}  // namespace shrew
