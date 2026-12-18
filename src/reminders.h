#pragma once

#include <QObject>
#include <QSet>
#include <QString>
#include <QTimer>
#include <QVector>
#include <functional>

#include "cal_types.h"

// Fires native desktop notifications over D-Bus (org.freedesktop.Notifications)
// when upcoming event reminders come due.
class ReminderScheduler : public QObject {
    Q_OBJECT

public:
    using NotifyFn = std::function<void(const QString &title, const QString &body)>;

    explicit ReminderScheduler(QObject *parent = nullptr);

    void setEvents(const QVector<EventItem> &events);
    void setDefaultReminderMinutes(int minutes);
    void setEnabled(bool enabled);
    void setNotifierForTest(NotifyFn fn);

    // Evaluates reminders against `nowMs` (epoch ms); returns number of notifications fired.
    int checkAt(qint64 nowMs);

private:
    void checkNow();
    static void sendDbusNotification(const QString &title, const QString &body);

    QTimer m_timer;
    QVector<EventItem> m_events;
    QSet<QString> m_firedKeys;
    int m_defaultReminderMinutes = 10;
    bool m_enabled = true;
    NotifyFn m_notifier;
};
