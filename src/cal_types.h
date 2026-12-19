#pragma once

#include <QDate>
#include <QJsonArray>
#include <QJsonObject>
#include <QString>
#include <QVariantList>
#include <QVariantMap>

struct CalendarInfo {
    QString slug;
    QString name;
    QString color;
    QString provider;
    QString account;
    QString email;
    bool readOnly = false;
    bool visible = true;
};

struct EventItem {
    QString key;
    QString id;
    QString uid;
    QString calendarSlug;
    QString calendarName;
    QString summary;
    QString description;
    QString location;
    QString url;
    QString conferenceUrl;
    bool isAllDay = false;
    QDate startDate;
    QDate endDate;
    QString startDateStr;
    QString endDateStr;
    int startMinutes = 0;
    int endMinutes = 60;
    qint64 startMs = 0;
    qint64 endMs = 0;
    QString startTimeLabel;
    QString endTimeLabel;
    QString color;
    QString eventColor;
    bool readOnly = false;
    bool isRecurring = false;
    QString rrule;
    QString tzid;
    QString rsvp;
    QString organizerName;
    QString organizerEmail;
    QVariantList attendees;
    QVariantList reminders;

    QVariantMap toVariantMap() const {
        return {
            {"key", key},
            {"id", id},
            {"uid", uid},
            {"calendarSlug", calendarSlug},
            {"calendarName", calendarName},
            {"summary", summary},
            {"description", description},
            {"location", location},
            {"url", url},
            {"conferenceUrl", conferenceUrl},
            {"isAllDay", isAllDay},
            {"startDate", startDateStr},
            {"endDate", endDateStr},
            {"startMinutes", startMinutes},
            {"endMinutes", endMinutes},
            {"startTimeLabel", startTimeLabel},
            {"endTimeLabel", endTimeLabel},
            {"color", color},
            {"eventColor", eventColor},
            {"readOnly", readOnly},
            {"isRecurring", isRecurring},
            {"rrule", rrule},
            {"tzid", tzid},
            {"rsvp", rsvp},
            {"organizerName", organizerName},
            {"organizerEmail", organizerEmail},
            {"attendees", attendees},
            {"reminders", reminders},
        };
    }

    static EventItem fromJson(const QJsonObject &obj, const QHash<QString, QString> &calNames) {
        EventItem e;
        e.key = obj.value("key").toString();
        e.id = obj.value("id").toString();
        e.uid = obj.value("uid").toString();
        e.calendarSlug = obj.value("calendar_slug").toString();
        e.calendarName = calNames.value(e.calendarSlug, e.calendarSlug);
        e.summary = obj.value("summary").toString();
        e.description = obj.value("description").toString();
        e.location = obj.value("location").toString();
        e.url = obj.value("url").toString();
        e.conferenceUrl = obj.value("conference_url").toString();
        e.isAllDay = obj.value("is_all_day").toBool();
        e.startDateStr = obj.value("start_date").toString();
        e.endDateStr = obj.value("end_date").toString();
        e.startDate = QDate::fromString(e.startDateStr, Qt::ISODate);
        e.endDate = QDate::fromString(e.endDateStr, Qt::ISODate);
        e.startMinutes = obj.value("start_minutes").toInt();
        e.endMinutes = obj.value("end_minutes").toInt();
        e.startMs = static_cast<qint64>(obj.value("start_ms").toDouble());
        e.endMs = static_cast<qint64>(obj.value("end_ms").toDouble());
        e.startTimeLabel = obj.value("start_time_label").toString();
        e.endTimeLabel = obj.value("end_time_label").toString();
        e.color = obj.value("color").toString();
        e.eventColor = obj.value("event_color").toString();
        e.readOnly = obj.value("read_only").toBool();
        e.isRecurring = obj.value("is_recurring").toBool();
        e.rrule = obj.value("rrule").toString();
        e.tzid = obj.value("tzid").toString();
        e.rsvp = obj.value("rsvp").toString();
        e.organizerName = obj.value("organizer_name").toString();
        e.organizerEmail = obj.value("organizer_email").toString();
        for (const auto &v : obj.value("attendees").toArray()) {
            const auto ao = v.toObject();
            e.attendees.append(QVariantMap{
                {"name", ao.value("name").toString()},
                {"email", ao.value("email").toString()},
                {"status", ao.value("status").toString()},
            });
        }
        for (const auto &v : obj.value("reminders").toArray())
            e.reminders.append(v.toInt());
        return e;
    }
};
