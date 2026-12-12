#include "cal_models.h"

#include <QLocale>
#include <algorithm>
#include <map>

namespace {

QString cleanSingleLine(const QString &s) {
    QString out = s;
    out.replace(QLatin1Char('\r'), QLatin1Char(' '));
    out.replace(QLatin1Char('\n'), QLatin1Char(' '));
    return out.trimmed().isEmpty() ? QStringLiteral("(Untitled)") : out.trimmed();
}

QString formatAgendaDateLabel(const QDate &d, const QDate &today) {
    const QLocale loc;
    const QString formatted = loc.toString(d, QStringLiteral("ddd, MMM d"));
    if (d == today)
        return QStringLiteral("Today · ") + formatted;
    if (d == today.addDays(1))
        return QStringLiteral("Tomorrow · ") + formatted;
    if (d == today.addDays(-1))
        return QStringLiteral("Yesterday · ") + formatted;
    return formatted;
}

QDate startOfGridWeek(const QDate &date, bool weekStartsMonday) {
    // Qt dayOfWeek(): Mon=1 .. Sun=7.
    const int offset = weekStartsMonday ? (date.dayOfWeek() - 1) : (date.dayOfWeek() % 7);
    return date.addDays(-offset);
}

QString providerDisplayName(const QString &slug) {
    if (slug == QStringLiteral("google")) return QStringLiteral("Google");
    if (slug == QStringLiteral("icloud")) return QStringLiteral("iCloud");
    if (slug == QStringLiteral("outlook")) return QStringLiteral("Outlook");
    if (slug == QStringLiteral("caldav")) return QStringLiteral("CalDAV");
    if (slug == QStringLiteral("webcal")) return QStringLiteral("Webcal");
    if (slug.isEmpty()) return QStringLiteral("Local-only");
    return slug.left(1).toUpper() + slug.mid(1);
}

// Packs timed events for a single day into side-by-side columns per overlap cluster.
QVariantList layoutTimedEventsForDay(const QVector<const EventItem *> &dayTimed, const QDate &day) {
    struct Block {
        const EventItem *ev;
        int startMin;
        int endMin;
        int col = 0;
        int colCount = 1;
    };

    QVector<Block> blocks;
    blocks.reserve(dayTimed.size());
    for (const EventItem *ev : dayTimed) {
        int s = (ev->startDate < day) ? 0 : ev->startMinutes;
        int e = (ev->endDate > day) ? 24 * 60 : ev->endMinutes;
        if (e <= s)
            e = std::min(24 * 60, s + 30);
        blocks.push_back(Block{ev, s, e, 0, 1});
    }

    std::sort(blocks.begin(), blocks.end(), [](const Block &a, const Block &b) {
        if (a.startMin != b.startMin) return a.startMin < b.startMin;
        return a.endMin > b.endMin;
    });

    // Partition into connected overlapping clusters, then greedily assign columns.
    int clusterStart = 0;
    while (clusterStart < blocks.size()) {
        int clusterEnd = clusterStart + 1;
        int maxEnd = blocks[clusterStart].endMin;
        while (clusterEnd < blocks.size() && blocks[clusterEnd].startMin < maxEnd) {
            maxEnd = std::max(maxEnd, blocks[clusterEnd].endMin);
            ++clusterEnd;
        }

        QVector<int> colEnds;
        for (int i = clusterStart; i < clusterEnd; ++i) {
            int assigned = -1;
            for (int c = 0; c < colEnds.size(); ++c) {
                if (colEnds[c] <= blocks[i].startMin) {
                    assigned = c;
                    colEnds[c] = blocks[i].endMin;
                    break;
                }
            }
            if (assigned < 0) {
                assigned = colEnds.size();
                colEnds.push_back(blocks[i].endMin);
            }
            blocks[i].col = assigned;
        }
        const int totalCols = std::max(1, static_cast<int>(colEnds.size()));
        for (int i = clusterStart; i < clusterEnd; ++i)
            blocks[i].colCount = totalCols;

        clusterStart = clusterEnd;
    }

    QVariantList result;
    result.reserve(blocks.size());
    for (const Block &b : blocks) {
        result.append(QVariantMap{
            {"key", b.ev->key},
            {"summary", cleanSingleLine(b.ev->summary)},
            {"timeLabel", b.ev->startTimeLabel},
            {"endTimeLabel", b.ev->endTimeLabel},
            {"location", b.ev->location},
            {"color", b.ev->color},
            {"readOnly", b.ev->readOnly},
            {"startMinutes", b.startMin},
            {"endMinutes", b.endMin},
            {"col", b.col},
            {"colCount", b.colCount},
        });
    }
    return result;
}

} // namespace

// --- AgendaModel ---

int AgendaModel::rowCount(const QModelIndex &parent) const {
    return parent.isValid() ? 0 : m_rows.size();
}

QVariant AgendaModel::data(const QModelIndex &index, int role) const {
    if (!index.isValid() || index.row() < 0 || index.row() >= m_rows.size())
        return {};
    const Row &r = m_rows[index.row()];
    switch (role) {
    case IsHeaderRole: return r.isHeader;
    case DateKeyRole: return r.dateKey;
    case DateLabelRole: return r.dateLabel;
    case IsTodayRole: return r.isToday;
    case EventKeyRole: return r.eventKey;
    case SummaryRole: return r.summary;
    case TimeLabelRole: return r.timeLabel;
    case EndTimeLabelRole: return r.endTimeLabel;
    case ColorRole: return r.color;
    case IsAllDayRole: return r.isAllDay;
    case LocationRole: return r.location;
    case CalendarSlugRole: return r.calendarSlug;
    case ReadOnlyRole: return r.readOnly;
    }
    return {};
}

QHash<int, QByteArray> AgendaModel::roleNames() const {
    return {
        {IsHeaderRole, "isHeader"},
        {DateKeyRole, "dateKey"},
        {DateLabelRole, "dateLabel"},
        {IsTodayRole, "isToday"},
        {EventKeyRole, "eventKey"},
        {SummaryRole, "summary"},
        {TimeLabelRole, "timeLabel"},
        {EndTimeLabelRole, "endTimeLabel"},
        {ColorRole, "eventColor"},
        {IsAllDayRole, "isAllDay"},
        {LocationRole, "location"},
        {CalendarSlugRole, "calendarSlug"},
        {ReadOnlyRole, "readOnly"},
    };
}

void AgendaModel::rebuild(const QVector<EventItem> &events, const QDate &rangeStart, const QDate &rangeEnd) {
    std::map<QDate, QVector<const EventItem *>> byDay;
    for (const EventItem &ev : events) {
        if (!ev.startDate.isValid())
            continue;
        const QDate first = std::max(ev.startDate, rangeStart);
        const QDate last = std::min(ev.endDate.isValid() ? ev.endDate : ev.startDate, rangeEnd);
        for (QDate d = first; d <= last; d = d.addDays(1))
            byDay[d].push_back(&ev);
    }

    const QDate today = QDate::currentDate();
    QVector<Row> nextRows;
    QHash<QString, int> nextIndex;
    nextRows.reserve(static_cast<int>(byDay.size()) + events.size());

    for (auto &[day, dayEvents] : byDay) {
        std::sort(dayEvents.begin(), dayEvents.end(), [](const EventItem *a, const EventItem *b) {
            if (a->isAllDay != b->isAllDay) return a->isAllDay > b->isAllDay;
            if (a->startMinutes != b->startMinutes) return a->startMinutes < b->startMinutes;
            return a->summary.compare(b->summary, Qt::CaseInsensitive) < 0;
        });

        const QString dKey = day.toString(Qt::ISODate);
        nextIndex.insert(dKey, nextRows.size());

        Row header;
        header.isHeader = true;
        header.date = day;
        header.dateKey = dKey;
        header.dateLabel = formatAgendaDateLabel(day, today);
        header.isToday = (day == today);
        nextRows.push_back(header);

        for (const EventItem *ev : dayEvents) {
            Row row;
            row.isHeader = false;
            row.date = day;
            row.dateKey = dKey;
            row.isToday = (day == today);
            row.eventKey = ev->key;
            row.summary = cleanSingleLine(ev->summary);
            row.timeLabel = ev->isAllDay ? QStringLiteral("All day") : ev->startTimeLabel;
            row.endTimeLabel = ev->endTimeLabel;
            row.color = ev->color;
            row.isAllDay = ev->isAllDay;
            row.location = ev->location;
            row.calendarSlug = ev->calendarSlug;
            row.readOnly = ev->readOnly;
            nextRows.push_back(row);
        }
    }

    beginResetModel();
    m_rows = std::move(nextRows);
    m_dateRowIndex = std::move(nextIndex);
    endResetModel();
}

int AgendaModel::rowForDate(const QDate &date) const {
    if (!date.isValid() || m_rows.isEmpty())
        return -1;
    const QString key = date.toString(Qt::ISODate);
    if (auto it = m_dateRowIndex.constFind(key); it != m_dateRowIndex.constEnd())
        return it.value();
    // Nearest header at or after date.
    for (int i = 0; i < m_rows.size(); ++i) {
        if (m_rows[i].isHeader && m_rows[i].date >= date)
            return i;
    }
    return m_rows.size() - 1;
}

// --- MonthGridModel ---

int MonthGridModel::rowCount(const QModelIndex &parent) const {
    return parent.isValid() ? 0 : m_cells.size();
}

QVariant MonthGridModel::data(const QModelIndex &index, int role) const {
    if (!index.isValid() || index.row() < 0 || index.row() >= m_cells.size())
        return {};
    const Cell &c = m_cells[index.row()];
    switch (role) {
    case DateKeyRole: return c.dateKey;
    case DayNumberRole: return c.dayNumber;
    case MonthLabelRole: return c.monthLabel;
    case IsCurrentMonthRole: return c.isCurrentMonth;
    case IsTodayRole: return c.isToday;
    case IsSelectedRole: return c.isSelected;
    case IsWeekendRole: return c.isWeekend;
    case VisibleEventsRole: return c.visibleEvents;
    case AllEventsRole: return c.allEvents;
    case OverflowCountRole: return c.overflowCount;
    case HasEventsRole: return !c.allEvents.isEmpty();
    }
    return {};
}

QHash<int, QByteArray> MonthGridModel::roleNames() const {
    return {
        {DateKeyRole, "dateKey"},
        {DayNumberRole, "dayNumber"},
        {MonthLabelRole, "monthLabel"},
        {IsCurrentMonthRole, "isCurrentMonth"},
        {IsTodayRole, "isToday"},
        {IsSelectedRole, "isSelected"},
        {IsWeekendRole, "isWeekend"},
        {VisibleEventsRole, "visibleEvents"},
        {AllEventsRole, "allEvents"},
        {OverflowCountRole, "overflowCount"},
        {HasEventsRole, "hasEvents"},
    };
}

void MonthGridModel::rebuild(
    const QDate &anchorMonth,
    const QDate &selectedDate,
    bool weekStartsMonday,
    const QVector<EventItem> &events) {
    const QDate firstOfMonth(anchorMonth.year(), anchorMonth.month(), 1);
    const QDate gridStart = startOfGridWeek(firstOfMonth, weekStartsMonday);
    const QDate gridEnd = gridStart.addDays(41);
    const QDate today = QDate::currentDate();
    const QLocale loc;

    QHash<QDate, QVector<const EventItem *>> byDay;
    for (const EventItem &ev : events) {
        if (!ev.startDate.isValid())
            continue;
        const QDate end = ev.endDate.isValid() ? ev.endDate : ev.startDate;
        if (end < gridStart || ev.startDate > gridEnd)
            continue;
        const QDate first = std::max(ev.startDate, gridStart);
        const QDate last = std::min(end, gridEnd);
        for (QDate d = first; d <= last; d = d.addDays(1))
            byDay[d].push_back(&ev);
    }

    QVector<Cell> nextCells;
    nextCells.reserve(42);
    constexpr int kMaxVisible = 4;

    for (int i = 0; i < 42; ++i) {
        const QDate d = gridStart.addDays(i);
        Cell cell;
        cell.date = d;
        cell.dateKey = d.toString(Qt::ISODate);
        cell.dayNumber = d.day();
        cell.monthLabel = (d.day() == 1 || i == 0) ? loc.monthName(d.month(), QLocale::ShortFormat) : QString();
        cell.isCurrentMonth = (d.month() == anchorMonth.month() && d.year() == anchorMonth.year());
        cell.isToday = (d == today);
        cell.isSelected = (d == selectedDate);
        cell.isWeekend = (d.dayOfWeek() == 6 || d.dayOfWeek() == 7);

        auto dayEvents = byDay.value(d);
        std::sort(dayEvents.begin(), dayEvents.end(), [](const EventItem *a, const EventItem *b) {
            if (a->isAllDay != b->isAllDay) return a->isAllDay > b->isAllDay;
            if (a->startMinutes != b->startMinutes) return a->startMinutes < b->startMinutes;
            return a->summary.compare(b->summary, Qt::CaseInsensitive) < 0;
        });

        for (int idx = 0; idx < dayEvents.size(); ++idx) {
            const EventItem *ev = dayEvents[idx];
            QVariantMap m{
                {"key", ev->key},
                {"summary", cleanSingleLine(ev->summary)},
                {"timeLabel", ev->isAllDay ? QString() : ev->startTimeLabel},
                {"color", ev->color},
                {"isAllDay", ev->isAllDay},
            };
            cell.allEvents.append(m);
            if (idx < kMaxVisible)
                cell.visibleEvents.append(m);
        }
        cell.overflowCount = std::max(0, static_cast<int>(dayEvents.size()) - kMaxVisible);
        nextCells.push_back(std::move(cell));
    }

    beginResetModel();
    m_cells = std::move(nextCells);
    endResetModel();
}

void MonthGridModel::updateSelection(const QDate &selectedDate) {
    for (int i = 0; i < m_cells.size(); ++i) {
        const bool next = (m_cells[i].date == selectedDate);
        if (m_cells[i].isSelected != next) {
            m_cells[i].isSelected = next;
            const QModelIndex idx = index(i);
            emit dataChanged(idx, idx, {IsSelectedRole});
        }
    }
}

// --- MonthWeekModel ---

MonthWeekModel::MonthWeekModel(QObject *parent) : QAbstractListModel(parent) {
    setAnchorAndConfig(QDate::currentDate(), true);
}

int MonthWeekModel::rowCount(const QModelIndex &parent) const {
    return parent.isValid() ? 0 : kTotalWeeks;
}

QDate MonthWeekModel::weekStartForRow(int row) const {
    return m_trackStart.addDays(static_cast<qint64>(row) * 7);
}

int MonthWeekModel::rowForDate(const QDate &date) const {
    if (!date.isValid() || !m_trackStart.isValid())
        return kCenterWeek;
    const qint64 days = m_trackStart.daysTo(date);
    const int row = static_cast<int>(days >= 0 ? (days / 7) : ((days - 6) / 7));
    return std::clamp(row, 0, kTotalWeeks - 1);
}

void MonthWeekModel::setAnchorAndConfig(const QDate &anchorDate, bool weekStartsMonday) {
    const QDate anchor = anchorDate.isValid() ? anchorDate : QDate::currentDate();
    const QDate anchorWeekStart = startOfGridWeek(anchor, weekStartsMonday);
    const QDate nextTrackStart = anchorWeekStart.addDays(-static_cast<qint64>(kCenterWeek) * 7);
    const bool trackChanged = (nextTrackStart != m_trackStart || weekStartsMonday != m_weekStartsMonday);
    m_weekStartsMonday = weekStartsMonday;
    m_trackStart = nextTrackStart;
    if (trackChanged && kTotalWeeks > 0)
        emit dataChanged(index(0), index(kTotalWeeks - 1));
}

void MonthWeekModel::setEvents(const QVector<EventItem> &events) {
    QHash<QDate, QVector<EventItem>> byDay;
    for (const EventItem &ev : events) {
        if (!ev.startDate.isValid())
            continue;
        const QDate end = ev.endDate.isValid() ? ev.endDate : ev.startDate;
        // Guard against corrupt multi-century dates.
        const QDate clampedEnd = std::min(end, ev.startDate.addDays(366));
        for (QDate d = ev.startDate; d <= clampedEnd; d = d.addDays(1))
            byDay[d].push_back(ev);
    }
    for (auto it = byDay.begin(); it != byDay.end(); ++it) {
        auto &list = it.value();
        std::sort(list.begin(), list.end(), [](const EventItem &a, const EventItem &b) {
            if (a.isAllDay != b.isAllDay) return a.isAllDay > b.isAllDay;
            if (a.startMinutes != b.startMinutes) return a.startMinutes < b.startMinutes;
            return a.summary.compare(b.summary, Qt::CaseInsensitive) < 0;
        });
    }
    m_eventsByDay = std::move(byDay);
    emit dataChanged(index(0), index(kTotalWeeks - 1), {DaysRole});
}

void MonthWeekModel::setSelectedDate(const QDate &selectedDate) {
    if (!selectedDate.isValid() || selectedDate == m_selectedDate)
        return;
    const int oldRow = rowForDate(m_selectedDate);
    const int newRow = rowForDate(selectedDate);
    m_selectedDate = selectedDate;
    emit dataChanged(index(oldRow), index(oldRow), {DaysRole});
    if (newRow != oldRow)
        emit dataChanged(index(newRow), index(newRow), {DaysRole});
}

void MonthWeekModel::setFocusedMonth(int year, int month) {
    if (year == m_focusedYear && month == m_focusedMonth)
        return;
    m_focusedYear = year;
    m_focusedMonth = month;
    // Refresh visible range around focused month without resetting ListView scroll.
    const QDate first(year, month, 1);
    const int r0 = std::max(0, rowForDate(first) - 6);
    const int r1 = std::min(kTotalWeeks - 1, rowForDate(first) + 12);
    emit dataChanged(index(r0), index(r1), {DaysRole});
}

QVariant MonthWeekModel::data(const QModelIndex &idx, int role) const {
    if (!idx.isValid() || idx.row() < 0 || idx.row() >= kTotalWeeks)
        return {};
    const QDate weekStart = weekStartForRow(idx.row());

    switch (role) {
    case WeekStartDateKeyRole:
        return weekStart.toString(Qt::ISODate);
    case MonthStartColRole: {
        for (int c = 0; c < 7; ++c) {
            if (weekStart.addDays(c).day() == 1)
                return c;
        }
        return -1;
    }
    case DominantMonthRole:
        return weekStart.addDays(3).month();
    case DominantYearRole:
        return weekStart.addDays(3).year();
    case DaysRole: {
        const QDate today = QDate::currentDate();
        const QLocale loc;
        QVariantList days;
        days.reserve(7);
        for (int c = 0; c < 7; ++c) {
            const QDate d = weekStart.addDays(c);
            QVariantList allEvents;
            if (auto it = m_eventsByDay.constFind(d); it != m_eventsByDay.constEnd()) {
                allEvents.reserve(it.value().size());
                for (const EventItem &ev : it.value()) {
                    allEvents.append(QVariantMap{
                        {"key", ev.key},
                        {"summary", cleanSingleLine(ev.summary)},
                        {"timeLabel", ev.isAllDay ? QString() : ev.startTimeLabel},
                        {"color", ev.color},
                        {"isAllDay", ev.isAllDay},
                        {"readOnly", ev.readOnly},
                    });
                }
            }
            days.append(QVariantMap{
                {"dateKey", d.toString(Qt::ISODate)},
                {"dayNumber", d.day()},
                {"monthLabel", d.day() == 1 ? loc.monthName(d.month(), QLocale::ShortFormat) : QString()},
                {"isFocusedMonth", d.month() == m_focusedMonth && d.year() == m_focusedYear},
                {"isToday", d == today},
                {"isSelected", d == m_selectedDate},
                {"isWeekend", d.dayOfWeek() == 6 || d.dayOfWeek() == 7},
                {"allEvents", allEvents},
            });
        }
        return days;
    }
    }
    return {};
}

QHash<int, QByteArray> MonthWeekModel::roleNames() const {
    return {
        {WeekStartDateKeyRole, "weekStartDateKey"},
        {DaysRole, "days"},
        {MonthStartColRole, "monthStartCol"},
        {DominantMonthRole, "dominantMonth"},
        {DominantYearRole, "dominantYear"},
    };
}

// --- WeekModel ---

int WeekModel::rowCount(const QModelIndex &parent) const {
    return parent.isValid() ? 0 : m_days.size();
}

QVariant WeekModel::data(const QModelIndex &index, int role) const {
    if (!index.isValid() || index.row() < 0 || index.row() >= m_days.size())
        return {};
    const DayCol &c = m_days[index.row()];
    switch (role) {
    case DateKeyRole: return c.dateKey;
    case DayNameRole: return c.dayName;
    case DayNumberRole: return c.dayNumber;
    case IsTodayRole: return c.isToday;
    case IsSelectedRole: return c.isSelected;
    case IsWeekendRole: return c.isWeekend;
    case AllDayEventsRole: return c.allDayEvents;
    case TimedEventsRole: return c.timedEvents;
    }
    return {};
}

QHash<int, QByteArray> WeekModel::roleNames() const {
    return {
        {DateKeyRole, "dateKey"},
        {DayNameRole, "dayName"},
        {DayNumberRole, "dayNumber"},
        {IsTodayRole, "isToday"},
        {IsSelectedRole, "isSelected"},
        {IsWeekendRole, "isWeekend"},
        {AllDayEventsRole, "allDayEvents"},
        {TimedEventsRole, "timedEvents"},
    };
}

void WeekModel::rebuild(
    const QDate &activeDate,
    bool singleDay,
    bool weekStartsMonday,
    const QVector<EventItem> &events) {
    const QDate start = singleDay ? activeDate : startOfGridWeek(activeDate, weekStartsMonday);
    const int count = singleDay ? 1 : 7;
    const QDate end = start.addDays(count - 1);
    const QDate today = QDate::currentDate();
    const QLocale loc;

    QVector<DayCol> nextDays;
    nextDays.reserve(count);

    for (int i = 0; i < count; ++i) {
        const QDate d = start.addDays(i);
        DayCol col;
        col.date = d;
        col.dateKey = d.toString(Qt::ISODate);
        col.dayName = loc.dayName(d.dayOfWeek(), QLocale::ShortFormat).toUpper();
        col.dayNumber = d.day();
        col.isToday = (d == today);
        col.isSelected = (d == activeDate);
        col.isWeekend = (d.dayOfWeek() == 6 || d.dayOfWeek() == 7);

        QVector<const EventItem *> timed;
        for (const EventItem &ev : events) {
            if (!ev.startDate.isValid())
                continue;
            const QDate evEnd = ev.endDate.isValid() ? ev.endDate : ev.startDate;
            if (evEnd < start || ev.startDate > end)
                continue;
            if (d < ev.startDate || d > evEnd)
                continue;
            if (ev.isAllDay || (ev.startDate < d && evEnd > d)) {
                col.allDayEvents.append(QVariantMap{
                    {"key", ev.key},
                    {"summary", cleanSingleLine(ev.summary)},
                    {"color", ev.color},
                    {"readOnly", ev.readOnly},
                });
            } else {
                timed.push_back(&ev);
            }
        }
        col.timedEvents = layoutTimedEventsForDay(timed, d);
        nextDays.push_back(std::move(col));
    }

    beginResetModel();
    m_days = std::move(nextDays);
    endResetModel();
}

void WeekModel::updateSelection(const QDate &selectedDate) {
    for (int i = 0; i < m_days.size(); ++i) {
        const bool next = (m_days[i].date == selectedDate);
        if (m_days[i].isSelected != next) {
            m_days[i].isSelected = next;
            const QModelIndex idx = index(i);
            emit dataChanged(idx, idx, {IsSelectedRole});
        }
    }
}

// --- CalendarListModel ---

int CalendarListModel::rowCount(const QModelIndex &parent) const {
    return parent.isValid() ? 0 : m_rows.size();
}

QVariant CalendarListModel::data(const QModelIndex &index, int role) const {
    if (!index.isValid() || index.row() < 0 || index.row() >= m_rows.size())
        return {};
    const Row &r = m_rows[index.row()];
    switch (role) {
    case IsHeaderRole: return r.isHeader;
    case TitleRole: return r.title;
    case SubtitleRole: return r.subtitle;
    case SlugRole: return r.slug;
    case ColorRole: return r.color;
    case VisibleRole: return r.visible;
    case ReadOnlyRole: return r.readOnly;
    }
    return {};
}

QHash<int, QByteArray> CalendarListModel::roleNames() const {
    return {
        {IsHeaderRole, "isHeader"},
        {TitleRole, "title"},
        {SubtitleRole, "subtitle"},
        {SlugRole, "slug"},
        {ColorRole, "calColor"},
        {VisibleRole, "calVisible"},
        {ReadOnlyRole, "readOnly"},
    };
}

void CalendarListModel::rebuild(const QVector<CalendarInfo> &calendars) {
    // Group remote calendars by provider/account, keeping local calendars last.
    QVector<QString> groupOrder;
    QHash<QString, QVector<const CalendarInfo *>> grouped;
    QVector<const CalendarInfo *> locals;

    for (const CalendarInfo &c : calendars) {
        if (c.provider.isEmpty()) {
            locals.push_back(&c);
            continue;
        }
        const QString key = c.provider + QLatin1Char('/') + c.account;
        if (!grouped.contains(key))
            groupOrder.push_back(key);
        grouped[key].push_back(&c);
    }

    QVector<Row> nextRows;
    for (const QString &key : groupOrder) {
        const auto &cals = grouped[key];
        Row hdr;
        hdr.isHeader = true;
        hdr.title = providerDisplayName(cals.first()->provider);
        hdr.subtitle = cals.first()->account;
        nextRows.push_back(hdr);

        for (const CalendarInfo *c : cals) {
            Row r;
            r.isHeader = false;
            r.title = c->name;
            r.slug = c->slug;
            r.color = c->color;
            r.visible = c->visible;
            r.readOnly = c->readOnly;
            nextRows.push_back(r);
        }
    }

    if (!locals.isEmpty()) {
        Row hdr;
        hdr.isHeader = true;
        hdr.title = QStringLiteral("Local-only");
        nextRows.push_back(hdr);
        for (const CalendarInfo *c : locals) {
            Row r;
            r.isHeader = false;
            r.title = c->name;
            r.slug = c->slug;
            r.color = c->color;
            r.visible = c->visible;
            r.readOnly = c->readOnly;
            nextRows.push_back(r);
        }
    }

    beginResetModel();
    m_rows = std::move(nextRows);
    endResetModel();
}

// --- SearchModel ---

int SearchModel::rowCount(const QModelIndex &parent) const {
    return parent.isValid() ? 0 : m_items.size();
}

QVariant SearchModel::data(const QModelIndex &index, int role) const {
    if (!index.isValid() || index.row() < 0 || index.row() >= m_items.size())
        return {};
    const EventItem &e = m_items[index.row()];
    switch (role) {
    case EventKeyRole: return e.key;
    case SummaryRole: return cleanSingleLine(e.summary);
    case DateKeyRole: return e.startDateStr;
    case DateLabelRole: return QLocale().toString(e.startDate, QStringLiteral("ddd, MMM d yyyy"));
    case TimeLabelRole: return e.isAllDay ? QStringLiteral("All day") : e.startTimeLabel;
    case ColorRole: return e.color;
    case LocationRole: return e.location;
    case CalendarNameRole: return e.calendarName;
    }
    return {};
}

QHash<int, QByteArray> SearchModel::roleNames() const {
    return {
        {EventKeyRole, "eventKey"},
        {SummaryRole, "summary"},
        {DateKeyRole, "dateKey"},
        {DateLabelRole, "dateLabel"},
        {TimeLabelRole, "timeLabel"},
        {ColorRole, "eventColor"},
        {LocationRole, "location"},
        {CalendarNameRole, "calendarName"},
    };
}

void SearchModel::setResults(const QVector<EventItem> &events) {
    beginResetModel();
    m_items = events;
    endResetModel();
}

void SearchModel::clear() {
    beginResetModel();
    m_items.clear();
    endResetModel();
}
