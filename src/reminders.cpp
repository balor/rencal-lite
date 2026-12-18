#include "reminders.h"

#include <QDBusConnection>
#include <QDBusInterface>
#include <QDateTime>
#include <QVariantMap>

ReminderScheduler::ReminderScheduler(QObject *parent)
    : QObject(parent),
      m_notifier(&ReminderScheduler::sendDbusNotification) {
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
}

void ReminderScheduler::checkNow() {
    checkAt(QDateTime::currentMSecsSinceEpoch());
}

int ReminderScheduler::checkAt(qint64 nowMs) {
    if (!m_enabled || !m_notifier)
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

            m_notifier(title, body);
            ++firedCount;
        }
    }
    return firedCount;
}

void ReminderScheduler::sendDbusNotification(const QString &title, const QString &body) {
    QDBusInterface notify(
        QStringLiteral("org.freedesktop.Notifications"),
        QStringLiteral("/org/freedesktop/Notifications"),
        QStringLiteral("org.freedesktop.Notifications"),
        QDBusConnection::sessionBus());
    if (!notify.isValid())
        return;

    QVariantMap hints;
    hints.insert(QStringLiteral("desktop-entry"), QStringLiteral("rencal-qt"));
    hints.insert(QStringLiteral("category"), QStringLiteral("x-gnome.event"));
    notify.asyncCall(
        QStringLiteral("Notify"),
        QStringLiteral("renCal"),
        static_cast<quint32>(0),
        QStringLiteral("rencal-qt"),
        title,
        body,
        QStringList{},
        hints,
        8000);
}
