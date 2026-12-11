#include "session.h"
#include "dashboard.h"
#include "platform.h"

#include <QCoreApplication>
#include <QDBusError>
#include <QDBusMessage>
#include <QTimer>

namespace shrew {

void SessionService::Open(const QString &token)
{
    m_dashboard->open(token);
}

void SessionService::OpenPage(const QString &token, const QString &page)
{
    m_dashboard->open(token);
    m_dashboard->showPage(page);
}

void SessionService::Quit()
{
    // After this call's reply has gone out.
    QTimer::singleShot(0, QCoreApplication::instance(), &QCoreApplication::quit);
}

bool openExisting(QDBusConnection &bus, const QString &token, const QString &page)
{
    QDBusMessage message = QDBusMessage::createMethodCall(QString::fromLatin1(AppId), QString::fromLatin1(BusPath),
                                                          QString::fromLatin1(AppId),
                                                          page.isEmpty() ? QStringLiteral("Open") : QStringLiteral("OpenPage"));
    message.setArguments(page.isEmpty() ? QVariantList{token} : QVariantList{token, page});
    return bus.call(message, QDBus::Block, 2000).type() == QDBusMessage::ReplyMessage;
}

bool quitExisting(QDBusConnection &bus)
{
    const QDBusMessage message = QDBusMessage::createMethodCall(QString::fromLatin1(AppId), QString::fromLatin1(BusPath),
                                                                QString::fromLatin1(AppId), QStringLiteral("Quit"));
    return bus.call(message, QDBus::Block, 2000).type() == QDBusMessage::ReplyMessage;
}

}  // namespace shrew
