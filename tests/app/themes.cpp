// Every theme: readable text, visible series, installed fonts, and every page rendered without QML warnings.
#include "dashboard.h"

#include <QColor>
#include <QFontDatabase>
#include <QGuiApplication>
#include <QQmlApplicationEngine>
#include <QQuickWindow>
#include <QTemporaryDir>
#include <QTest>
#include <cmath>

using namespace shrew;

namespace {

QStringList problems;

void capture(QtMsgType, const QMessageLogContext &, const QString &text)
{
    if (text.contains(QLatin1String(".qml:")))
        problems << text;
}

double luminance(const QColor &color)
{
    auto linear = [](double value) { return value <= 0.04045 ? value / 12.92 : std::pow((value + 0.055) / 1.055, 2.4); };
    return 0.2126 * linear(color.redF()) + 0.7152 * linear(color.greenF()) + 0.0722 * linear(color.blueF());
}

double contrast(const QColor &first, const QColor &second)
{
    const double a = luminance(first), b = luminance(second);
    return (std::max(a, b) + 0.05) / (std::min(a, b) + 0.05);
}

QVariant plain(QVariant value)
{
    return value.metaType() == QMetaType::fromType<QJSValue>() ? value.value<QJSValue>().toVariant() : value;
}

QColor color(const QVariant &value)
{
    const QVariant variant = plain(value);
    return variant.canConvert<QColor>() ? variant.value<QColor>() : QColor(variant.toString());
}

}  // namespace

class ThemesTest : public QObject
{
    Q_OBJECT

private slots:
    void everyTheme()
    {
        QTemporaryDir testDir;
        qputenv("XDG_CONFIG_HOME", testDir.path().toUtf8());
        qputenv("SHREW_STATE_DIR", (testDir.path() + QStringLiteral("/state")).toUtf8());
        qInstallMessageHandler(capture);
        QQmlApplicationEngine engine;
        QQuickWindow *window = createWindow(*qGuiApp, engine);
        QVERIFY(window);
        Dashboard dashboard(&engine, window);
        const QJSValue js = dashboard.window();
        QTest::qWait(2500);

        QStringList seen;
        const QStringList families = QFontDatabase::families();
        auto property = [&](const char *name) { return color(window->property(name)); };
        for (;;) {
            const QVariantMap theme = js.property(QStringLiteral("look")).toVariant().toMap();
            const QString key = theme.value(QStringLiteral("key")).toString();
            if (seen.contains(key))
                break;
            seen << key;
            const QString font = theme.value(QStringLiteral("font")).toString();
            if (!font.isEmpty() && !families.contains(font))
                problems << QStringLiteral("%1: font %2 is missing").arg(key, font);

            const QColor surface = property("surface"), ink = property("ink"), background = property("color");
            QList<std::tuple<QString, QColor, QColor, double>> checks = {
                {QStringLiteral("ink"), ink, surface, 4.5}, {QStringLiteral("ink on window"), ink, background, 4.5},
                {QStringLiteral("muted"), property("muted"), surface, 4.5},
                {QStringLiteral("menu selection"), surface, property("accent"), 4.5}};
            const QVariantList heat = plain(window->property("heatColors")).toList();
            for (qsizetype index = 0; index < heat.size(); ++index)
                checks.append({QStringLiteral("heat tile %1").arg(index), ink, color(heat[index]), 4.5});
            for (const char *name : {"accent", "mint", "blue", "amber", "violet"})
                checks.append({QString::fromLatin1(name), property(name), surface, 3});
            for (const char *name : {"heatGreen", "heatYellow", "heatRed"})
                checks.append({QString::fromLatin1(name), property(name), surface, 4.5});
            // At its reddest, the rage wash shows through a 66% scrim behind headings.
            const QColor red = property("rageColor");
            auto mix = [](double a, double b) { return a * 0.66 + (b * 0.74 + a * 0.26) * 0.34; };
            const QColor wash = QColor::fromRgbF(mix(background.redF(), red.redF()), mix(background.greenF(), red.greenF()),
                                                 mix(background.blueF(), red.blueF()));
            checks.append({QStringLiteral("ink on rage"), ink, wash, 4.5});
            checks.append({QStringLiteral("muted on rage"), property("muted"), wash, 4.5});
            for (const auto &[name, front, back, minimum] : checks) {
                if (contrast(front, back) < minimum)
                    problems << QStringLiteral("%1: %2 contrast %3 is below %4").arg(key, name).arg(contrast(front, back), 0, 'f', 2).arg(minimum);
            }
            for (int page = 0; page <= window->property("customizePage").toInt(); ++page) {
                window->setProperty("page", page);
                QTest::qWait(30);
            }
            dashboard.call(QStringLiteral("cycleTheme"));
        }
        QCOMPARE(seen.size(), 7);
        dashboard.settings.sync();
        QCOMPARE(dashboard.settings.value(QStringLiteral("theme")).toString(), QStringLiteral("\"burrow\""));
        qInstallMessageHandler(nullptr);
        QVERIFY2(problems.isEmpty(), qPrintable(problems.join(u'\n')));
        dashboard.close();
        window->close();
    }
};

QTEST_MAIN(ThemesTest)
#include "themes.moc"
