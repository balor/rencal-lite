#pragma once

#include <QAbstractListModel>
#include <QDate>
#include <QHash>
#include <QVector>

#include "cal_types.h"

// Virtualized Agenda ListView model: mixes day header rows and event rows so
// thousands of events render only the ~20 visible delegates at 60/120 fps.
class AgendaModel : public QAbstractListModel {
    Q_OBJECT
public:
    enum Roles {
        IsHeaderRole = Qt::UserRole + 1,
        DateKeyRole,
        DateLabelRole,
        IsTodayRole,
        EventKeyRole,
        SummaryRole,
        TimeLabelRole,
        EndTimeLabelRole,
        ColorRole,
        IsAllDayRole,
        LocationRole,
        CalendarSlugRole,
        ReadOnlyRole,
        RsvpRole,
    };

    explicit AgendaModel(QObject *parent = nullptr) : QAbstractListModel(parent) {}

    int rowCount(const QModelIndex &parent = QModelIndex()) const override;
    QVariant data(const QModelIndex &index, int role) const override;
    QHash<int, QByteArray> roleNames() const override;

    void rebuild(const QVector<EventItem> &events, const QDate &rangeStart, const QDate &rangeEnd);
    int rowForDate(const QDate &date) const;

private:
    struct Row {
        bool isHeader = false;
        QDate date;
        QString dateKey;
        QString dateLabel;
        bool isToday = false;
        QString eventKey;
        QString summary;
        QString timeLabel;
        QString endTimeLabel;
        QString color;
        bool isAllDay = false;
        QString location;
        QString calendarSlug;
        bool readOnly = false;
        QString rsvp;
    };

    QVector<Row> m_rows;
    QHash<QString, int> m_dateRowIndex;
};

// 42-cell (6x7) month grid model with pre-computed visible events + overflow per day.
class MonthGridModel : public QAbstractListModel {
    Q_OBJECT
public:
    enum Roles {
        DateKeyRole = Qt::UserRole + 1,
        DayNumberRole,
        MonthLabelRole,
        IsCurrentMonthRole,
        IsTodayRole,
        IsSelectedRole,
        IsWeekendRole,
        VisibleEventsRole,
        AllEventsRole,
        OverflowCountRole,
        HasEventsRole,
        DotColorsRole,
    };

    explicit MonthGridModel(QObject *parent = nullptr) : QAbstractListModel(parent) {}

    int rowCount(const QModelIndex &parent = QModelIndex()) const override;
    QVariant data(const QModelIndex &index, int role) const override;
    QHash<int, QByteArray> roleNames() const override;

    void rebuild(
        const QDate &anchorMonth,
        const QDate &selectedDate,
        bool weekStartsMonday,
        const QVector<EventItem> &events);
    void updateSelection(const QDate &selectedDate);

private:
    struct Cell {
        QDate date;
        QString dateKey;
        int dayNumber = 1;
        QString monthLabel;
        bool isCurrentMonth = false;
        bool isToday = false;
        bool isSelected = false;
        bool isWeekend = false;
        QVariantList visibleEvents;
        QVariantList allEvents;
        QStringList dotColors;
        int overflowCount = 0;
    };

    QVector<Cell> m_cells;
};

// Virtualized infinite-scroll Month View model: 520 week rows (~10 years) centered
// on the anchor week. Updating events emits dataChanged instead of resetting the
// model so ListView never loses scroll position while loading new months.
class MonthWeekModel : public QAbstractListModel {
    Q_OBJECT
public:
    static constexpr int kTotalWeeks = 520;
    static constexpr int kCenterWeek = kTotalWeeks / 2;

    enum Roles {
        WeekStartDateKeyRole = Qt::UserRole + 1,
        DaysRole,
        MonthStartColRole,
        DominantMonthRole,
        DominantYearRole,
    };

    explicit MonthWeekModel(QObject *parent = nullptr);

    int rowCount(const QModelIndex &parent = QModelIndex()) const override;
    QVariant data(const QModelIndex &index, int role) const override;
    QHash<int, QByteArray> roleNames() const override;

    void setAnchorAndConfig(const QDate &anchorDate, bool weekStartsMonday);
    void setEvents(const QVector<EventItem> &events);
    void setSelectedDate(const QDate &selectedDate);
    void setFocusedMonth(int year, int month);

    int rowForDate(const QDate &date) const;
    QDate weekStartForRow(int row) const;

private:
    QDate m_trackStart;
    bool m_weekStartsMonday = true;
    QDate m_selectedDate = QDate::currentDate();
    int m_focusedYear = QDate::currentDate().year();
    int m_focusedMonth = QDate::currentDate().month();
    QHash<QDate, QVector<EventItem>> m_eventsByDay;
};

// Week (7 columns) or Day (1 column) model with C++-computed side-by-side overlap layout.
class WeekModel : public QAbstractListModel {
    Q_OBJECT
public:
    enum Roles {
        DateKeyRole = Qt::UserRole + 1,
        DayNameRole,
        DayNumberRole,
        IsTodayRole,
        IsSelectedRole,
        IsWeekendRole,
        AllDayEventsRole,
        TimedEventsRole,
    };

    explicit WeekModel(QObject *parent = nullptr) : QAbstractListModel(parent) {}

    int rowCount(const QModelIndex &parent = QModelIndex()) const override;
    QVariant data(const QModelIndex &index, int role) const override;
    QHash<int, QByteArray> roleNames() const override;

    void rebuild(
        const QDate &activeDate,
        bool singleDay,
        bool weekStartsMonday,
        const QVector<EventItem> &events);
    void updateSelection(const QDate &selectedDate);
    QString dateKeyForCol(int col) const {
        return (col >= 0 && col < m_days.size()) ? m_days[col].dateKey : QString();
    }

private:
    struct DayCol {
        QDate date;
        QString dateKey;
        QString dayName;
        int dayNumber = 1;
        bool isToday = false;
        bool isSelected = false;
        bool isWeekend = false;
        QVariantList allDayEvents;
        QVariantList timedEvents;
    };

    QVector<DayCol> m_days;
};

// Settings -> Calendars model grouped by "Provider · Account" (or "Local-only").
class CalendarListModel : public QAbstractListModel {
    Q_OBJECT
public:
    enum Roles {
        IsHeaderRole = Qt::UserRole + 1,
        TitleRole,
        SubtitleRole,
        SlugRole,
        ColorRole,
        VisibleRole,
        ReadOnlyRole,
    };

    explicit CalendarListModel(QObject *parent = nullptr) : QAbstractListModel(parent) {}

    int rowCount(const QModelIndex &parent = QModelIndex()) const override;
    QVariant data(const QModelIndex &index, int role) const override;
    QHash<int, QByteArray> roleNames() const override;

    void rebuild(const QVector<CalendarInfo> &calendars);

private:
    struct Row {
        bool isHeader = false;
        QString title;
        QString subtitle;
        QString slug;
        QString color;
        bool visible = true;
        bool readOnly = false;
    };

    QVector<Row> m_rows;
};

// Instant search results list model (Ctrl+K / '/').
class SearchModel : public QAbstractListModel {
    Q_OBJECT
public:
    enum Roles {
        EventKeyRole = Qt::UserRole + 1,
        SummaryRole,
        DateKeyRole,
        DateLabelRole,
        TimeLabelRole,
        ColorRole,
        LocationRole,
        CalendarNameRole,
        RsvpRole,
        IsAllDayRole,
    };

    explicit SearchModel(QObject *parent = nullptr) : QAbstractListModel(parent) {}

    int rowCount(const QModelIndex &parent = QModelIndex()) const override;
    QVariant data(const QModelIndex &index, int role) const override;
    QHash<int, QByteArray> roleNames() const override;

    void setResults(const QVector<EventItem> &events);
    void clear();

private:
    QVector<EventItem> m_items;
};
