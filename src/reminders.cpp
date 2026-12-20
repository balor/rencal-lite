#include "reminders.h"

#include <QDBusConnection>
#include <QDBusInterface>
#include <QDBusPendingCall>
#include <QDBusPendingCallWatcher>
#include <QDBusPendingReply>
#include <QDateTime>
#include <QVariantMap>

ReminderScheduler::ReminderScheduler(QObject *parent)
    : QObject(parent) {
    auto bus = QDBusConnection::sessionBus();
    if (bus.isConnected()) {
        bus.connect(
            QStringLiteral("org.freedesktop.Notifications"),
            QStringLiteral("/org/freedesktop/Notifications"),
            QStringLiteral("org.freedesktop.Notifications"),
            QStringLiteral("ActionInvoked"),
            this,
            SLOT(handleActionInvoked(quint32,QString)));
        bus.connect(
            QStringLiteral("org.freedesktop.Notifications"),
            QStringLiteral("/org/freedesktop/Notifications"),
            QStringLiteral("org.freedesktop.Notifications"),
            QStringLiteral("NotificationClosed"),
            this,
            SLOT(handleNotificationClosed(quint32,quint32)));
    }

    m_timer.setInterval(20 * 1000);
    connect(&m_timer, &QTimer::timeout, this, &ReminderScheduler::checkNow);
    m_timer.start();
}

void ReminderScheduler::setEvents(const QVector<EventItem> &events) {
    m_events = events;
    checkNow();
}

void ReminderScheduler::setDefaultReminderMinutes(int minutes) {
    m_defaultReminderMinutes = minutes;
}

void ReminderScheduler::setEnabled(bool enabled) {
    m_enabled = enabled;
}

void ReminderScheduler::setNotifierForTest(NotifyFn fn) {
    m_notifier = std::move(fn);
    m_actionNotifier = nullptr;
}

void ReminderScheduler::setActionNotifierForTest(ActionNotifyFn fn) {
    m_actionNotifier = std::move(fn);
    m_notifier = nullptr;
}

void ReminderScheduler::checkNow() {
    checkAt(QDateTime::currentMSecsSinceEpoch());
}

QString ReminderScheduler::joinActionLabel(const QString &url) {
    const QString lower = url.toLower();
    if (lower.contains(QStringLiteral("meet.google.com")))
        return QStringLiteral("Join Google Meet");
    if (lower.contains(QStringLiteral("zoom.us")))
        return QStringLiteral("Join Zoom");
    if (lower.contains(QStringLiteral("teams.microsoft.com")) || lower.contains(QStringLiteral("teams.live.com")))
        return QStringLiteral("Join Teams");
    return QStringLiteral("Join meeting");
}

int ReminderScheduler::checkAt(qint64 nowMs) {
    if (!m_enabled)
        return 0;

    constexpr qint64 kGraceWindowMs = 90 * 1000;
    int firedCount = 0;

    for (const EventItem &ev : m_events) {
        if (ev.isAllDay || ev.rsvp == QStringLiteral("declined") || ev.startMs <= 0)
            continue;
        // Skip events already well in the past or more than 25h away.
        if (ev.startMs < nowMs - kGraceWindowMs || ev.startMs > nowMs + 25LL * 3600 * 1000)
            continue;

        QVector<int> minsList;
        for (const QVariant &v : ev.reminders)
            minsList.push_back(v.toInt());
        if (minsList.isEmpty() && m_defaultReminderMinutes >= 0)
            minsList.push_back(m_defaultReminderMinutes);

        for (int mins : minsList) {
            if (mins < 0)
                continue;
            const qint64 triggerMs = ev.startMs - static_cast<qint64>(mins) * 60 * 1000;
            if (nowMs < triggerMs || nowMs > triggerMs + kGraceWindowMs)
                continue;

            const QString dedupKey = ev.key + QLatin1Char('#') + QString::number(mins);
            if (m_firedKeys.contains(dedupKey))
                continue;
            m_firedKeys.insert(dedupKey);

            const QString title = ev.summary.isEmpty() ? QStringLiteral("(Untitled)") : ev.summary;
            QString body;
            if (mins == 0)
                body = QStringLiteral("Starting now");
            else if (mins < 60)
                body = QStringLiteral("In %1 min").arg(mins);
            else if (mins % 60 == 0)
                body = QStringLiteral("In %1 h").arg(mins / 60);
            else
                body = QStringLiteral("In %1 min").arg(mins);

            if (!ev.startTimeLabel.isEmpty())
                body += QStringLiteral(" · ") + ev.startTimeLabel;
            if (!ev.location.isEmpty())
                body += QStringLiteral(" · ") + ev.location;

            QStringList actions{QStringLiteral("default"), QStringLiteral("Open")};
            if (!ev.conferenceUrl.isEmpty()) {
                actions.append(QStringLiteral("join"));
                actions.append(joinActionLabel(ev.conferenceUrl));
            }

            const NotificationTarget target{ev.key, ev.startDateStr, ev.conferenceUrl};
            if (m_actionNotifier) {
                const quint32 id = m_actionNotifier(title, body, actions);
                if (id > 0)
                    m_activeNotifications.insert(id, target);
            } else if (m_notifier) {
                m_notifier(title, body);
            } else {
                sendDbusNotification(title, body, actions, target);
            }
            ++firedCount;
        }
    }
    return firedCount;
}

void ReminderScheduler::handleActionInvoked(quint32 id, const QString &actionKey) {
    if (!m_activeNotifications.contains(id))
        return;
    const NotificationTarget target = m_activeNotifications.value(id);
    if (actionKey == QStringLiteral("join") && !target.conferenceUrl.isEmpty()) {
        emit joinMeetingRequested(target.conferenceUrl);
    } else if (!target.eventKey.isEmpty()) {
        emit openEventRequested(target.eventKey, target.dateKey);
    }
}

void ReminderScheduler::handleNotificationClosed(quint32 id, quint32 /*reason*/) {
    m_activeNotifications.remove(id);
}

void ReminderScheduler::sendDbusNotification(
    const QString &title,
    const QString &body,
    const QStringList &actions,
    const NotificationTarget &target) {
    QDBusInterface notify(
        QStringLiteral("org.freedesktop.Notifications"),
        QStringLiteral("/org/freedesktop/Notifications"),
        QStringLiteral("org.freedesktop.Notifications"),
        QDBusConnection::sessionBus());
    if (!notify.isValid())
        return;

    QVariantMap hints;
    hints.insert(QStringLiteral("desktop-entry"), QStringLiteral("rencal-lite"));
    hints.insert(QStringLiteral("category"), QStringLiteral("x-gnome.event"));
    QDBusPendingCall call = notify.asyncCall(
        QStringLiteral("Notify"),
        QStringLiteral("renCal Lite"),
        static_cast<quint32>(0),
        QStringLiteral("rencal-lite"),
        title,
        body,
        actions,
        hints,
        10000);
    auto *watcher = new QDBusPendingCallWatcher(call, this);
    connect(watcher, &QDBusPendingCallWatcher::finished, this, [this, watcher, target] {
        QDBusPendingReply<quint32> reply = *watcher;
        if (reply.isValid()) {
            const quint32 id = reply.value();
            if (id > 0)
                m_activeNotifications.insert(id, target);
        }
        watcher->deleteLater();
    });
}
