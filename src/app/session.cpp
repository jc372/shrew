#include "session.h"
#include "dashboard.h"
#include "platform.h"

#include <QDBusError>
#include <QDBusMessage>

namespace shrew {

void SessionService::Open(const QString &token)
{
    m_dashboard->open(token);
}

bool openExisting(QDBusConnection &bus, const QString &token)
{
    QDBusMessage message = QDBusMessage::createMethodCall(QString::fromLatin1(AppId), QString::fromLatin1(BusPath),
                                                          QString::fromLatin1(AppId), QStringLiteral("Open"));
    message.setArguments({token});
    return bus.call(message, QDBus::Block, 2000).type() == QDBusMessage::ReplyMessage;
}

}  // namespace shrew
