#pragma once

#include <QHash>
#include <QObject>
#include <QSet>
#include <QString>
#include <QStringList>
#include <QTimer>
#include <QVector>
#include <functional>

#include "cal_types.h"

// Fires native desktop notifications over D-Bus (org.freedesktop.Notifications)
// when upcoming event reminders come due, with interactive Open / Join actions.
class ReminderScheduler : public QObject {
    Q_OBJECT

public:
    struct NotificationTarget {
        QString eventKey;
        QString dateKey;
        QString conferenceUrl;
    };

    using NotifyFn = std::function<void(const QString &title, const QString &body)>;
    using ActionNotifyFn = std::function<quint32(
        const QString &title,
        const QString &body,
        const QStringList &actions)>;

    explicit ReminderScheduler(QObject *parent = nullptr);

    void setEvents(const QVector<EventItem> &events);
    void setDefaultReminderMinutes(int minutes);
    void setEnabled(bool enabled);
    void setNotifierForTest(NotifyFn fn);
    void setActionNotifierForTest(ActionNotifyFn fn);

    // Evaluates reminders against `nowMs` (epoch ms); returns number of notifications fired.
    int checkAt(qint64 nowMs);

public slots:
    void handleActionInvoked(quint32 id, const QString &actionKey);
    void handleNotificationClosed(quint32 id, quint32 reason);

signals:
    void openEventRequested(const QString &eventKey, const QString &dateKey);
    void joinMeetingRequested(const QString &url);

private:
    void checkNow();
    void sendDbusNotification(
        const QString &title,
        const QString &body,
        const QStringList &actions,
        const NotificationTarget &target);
    static QString joinActionLabel(const QString &url);

    QTimer m_timer;
    QVector<EventItem> m_events;
    QSet<QString> m_firedKeys;
    QHash<quint32, NotificationTarget> m_activeNotifications;
    int m_defaultReminderMinutes = 10;
    bool m_enabled = true;
    NotifyFn m_notifier;
    ActionNotifyFn m_actionNotifier;
};
