#include "backend.h"

#include <QClipboard>
#include <QCoreApplication>
#include <QDebug>
#include <QDesktopServices>
#include <QDir>
#include <QElapsedTimer>
#include <QGuiApplication>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QLocale>
#include <QMetaObject>
#include <QPointer>
#include <QRegularExpression>
#include <QStandardPaths>
#include <QRunnable>
#include <QSet>
#include <QUrl>

#include <algorithm>
#include <functional>

#ifdef __GLIBC__
#include <malloc.h>
#endif

namespace {

void trimHeap() {
#ifdef __GLIBC__
    malloc_trim(0);
#endif
}

class FnTask : public QRunnable {
public:
    explicit FnTask(std::function<void()> fn) : m_fn(std::move(fn)) { setAutoDelete(true); }
    void run() override { m_fn(); }

private:
    std::function<void()> m_fn;
};

QString normalizeLocalPath(const QString &pathOrUrl) {
    const QString trimmed = pathOrUrl.trimmed();
    if (trimmed.startsWith(QStringLiteral("file://"), Qt::CaseInsensitive))
        return QUrl(trimmed).toLocalFile();
    return trimmed;
}

QJsonObject parseBridgeJson(char *raw, QString *errorOut) {
    if (!raw) {
        if (errorOut) *errorOut = QStringLiteral("Bridge returned null response");
        return {};
    }
    const QByteArray bytes(raw);
    rencal_bridge_free_string(raw);

    QJsonParseError err;
    const QJsonDocument doc = QJsonDocument::fromJson(bytes, &err);
    if (err.error != QJsonParseError::NoError || !doc.isObject()) {
        if (errorOut) *errorOut = QStringLiteral("Invalid JSON from bridge: ") + err.errorString();
        return {};
    }
    const QJsonObject obj = doc.object();
    if (!obj.value("ok").toBool()) {
        if (errorOut) *errorOut = obj.value("error").toString(QStringLiteral("Unknown bridge error"));
        return {};
    }
    return obj;
}

QString defaultExtraProviderDir() {
    // Allow finding bundled providers when run from build/ inside the rencal repo.
    const QString appDir = QCoreApplication::applicationDirPath();
    const QStringList candidates = {
        QDir(appDir).filePath(QStringLiteral("../../src-tauri/providers")),
        QDir(appDir).filePath(QStringLiteral("../providers")),
        QStringLiteral("/usr/lib/renCal/providers"),
    };
    for (const QString &dir : candidates) {
        if (QDir(dir).exists())
            return QDir(dir).canonicalPath();
    }
    return {};
}

} // namespace

Backend::Backend(
    const QString &caldirConfigPath,
    const QString &rencalConfigPath,
    const QString &extraProviderDir,
    QObject *parent)
    : QObject(parent) {
    // One worker thread serializes local bridge reads/writes while keeping the GUI unblocked.
    // Remote network sync runs on its own dedicated pool so it never blocks search, edits, or navigation.
    m_pool.setMaxThreadCount(1);
    m_syncPool.setMaxThreadCount(1);

    const QByteArray caldirUtf8 = caldirConfigPath.toUtf8();
    const QByteArray rencalUtf8 = rencalConfigPath.toUtf8();
    const QString providerDir = extraProviderDir.isEmpty() ? defaultExtraProviderDir() : extraProviderDir;
    const QByteArray provUtf8 = providerDir.toUtf8();

    const bool profile = qEnvironmentVariableIsSet("RENCAL_PROFILE");
    QElapsedTimer tInit;
    if (profile) tInit.start();

    if (auto *rawBridge = rencal_bridge_init(
            caldirConfigPath.isEmpty() ? nullptr : caldirUtf8.constData(),
            rencalConfigPath.isEmpty() ? nullptr : rencalUtf8.constData(),
            providerDir.isEmpty() ? nullptr : provUtf8.constData())) {
        m_bridge = std::shared_ptr<RencalBridge>(rawBridge, &rencal_bridge_destroy);
    }

    if (profile) qInfo().noquote() << QStringLiteral("[profile] bridge_init: %1 ms").arg(tInit.elapsed());

    m_watchDebounce.setSingleShot(true);
    m_watchDebounce.setInterval(300);
    connect(&m_watchDebounce, &QTimer::timeout, this, [this] {
        if (!m_bridge)
            return;
        m_pool.start(new FnTask([this] {
            rencal_bridge_invalidate_cache(m_bridge.get(), nullptr);
            QMetaObject::invokeMethod(this, &Backend::loadSnapshotAndEvents, Qt::QueuedConnection);
        }));
    });
    connect(&m_watcher, &QFileSystemWatcher::directoryChanged, &m_watchDebounce, qOverload<>(&QTimer::start));

    m_autoSyncDebounce.setSingleShot(true);
    m_autoSyncDebounce.setInterval(3000);
    connect(&m_autoSyncDebounce, &QTimer::timeout, this, &Backend::flushPendingSync);

    m_autoSyncMaxWait.setSingleShot(true);
    m_autoSyncMaxWait.setInterval(12000);
    connect(&m_autoSyncMaxWait, &QTimer::timeout, this, &Backend::flushPendingSync);

    connect(&m_reminders, &ReminderScheduler::joinMeetingRequested, this, &Backend::openExternalUrl);
    connect(&m_reminders, &ReminderScheduler::openEventRequested, this, [this](const QString &eventKey, const QString &dateKey) {
        if (!dateKey.isEmpty())
            selectDate(dateKey);
        if (!eventKey.isEmpty()) {
            selectEvent(eventKey);
            emit notificationOpenEventRequested(eventKey);
        }
    });

    // Pre-populate calendar structure immediately so the grid chrome renders on frame 0
    // while events cold-load in the background with animated skeletons.
    m_monthModel.rebuild(m_activeDate, m_activeDate, weekStartsMonday(), m_events);
    m_monthWeekModel.setAnchorAndConfig(QDate::currentDate(), weekStartsMonday());
    m_monthWeekModel.setSelectedDate(m_activeDate);
    m_monthWeekModel.setFocusedMonth(m_visibleMonthDate.year(), m_visibleMonthDate.month());
    m_weekModel.rebuild(m_activeDate, m_viewMode == DayView, weekStartsMonday(), m_events);

    if (!m_bridge) {
        m_initialLoading = false;
        setError(tr("Failed to initialize caldir storage"));
        return;
    }

    // Don't fire desktop notifications during automated tests / offscreen runs.
    if (qEnvironmentVariable("QT_QPA_PLATFORM") == QStringLiteral("offscreen"))
        m_reminders.setEnabled(false);

    loadSnapshotAndEvents();
}

Backend::~Backend() {
    m_pool.waitForDone();
    // m_bridge is shared_ptr-managed so an in-flight network sync in m_syncPool
    // never blocks app shutdown and never hits use-after-free.
    m_bridge.reset();
}

void Backend::waitForIdle() {
    for (int i = 0; i < 8; ++i) {
        m_pool.waitForDone();
        QCoreApplication::processEvents();
        if (m_pool.activeThreadCount() == 0 && !m_loading)
            break;
    }
    m_pool.waitForDone();
    QCoreApplication::processEvents();
}

QString Backend::headerTitle() const {
    const QLocale loc;
    if (m_viewMode == YearView)
        return QString::number(m_activeDate.year());
    if (m_viewMode == DayView)
        return loc.toString(m_activeDate, QStringLiteral("dddd, MMMM d, yyyy"));
    const QDate ref = (m_viewMode == MonthView && m_visibleMonthDate.isValid()) ? m_visibleMonthDate : m_activeDate;
    return loc.toString(ref, QStringLiteral("MMMM yyyy"));
}

QString Backend::defaultCalendarColor() const {
    for (const CalendarInfo &c : m_calendars) {
        if (!c.readOnly && c.slug == m_defaultCalendar)
            return c.color;
    }
    for (const CalendarInfo &c : m_calendars) {
        if (!c.readOnly)
            return c.color;
    }
    return QStringLiteral("#7e9cd8");
}

QString Backend::formatMinutes(int minutes) const {
    const int clamped = std::clamp(minutes, 0, 24 * 60);
    const int h = (clamped / 60) % 24;
    const int m = clamped % 60;
    if (m_timeFormat == QStringLiteral("12h")) {
        const QString suffix = h >= 12 ? QStringLiteral("PM") : QStringLiteral("AM");
        const int h12 = (h % 12) == 0 ? 12 : (h % 12);
        return m == 0
            ? QStringLiteral("%1 %2").arg(h12).arg(suffix)
            : QStringLiteral("%1:%2 %3").arg(h12).arg(m, 2, 10, QLatin1Char('0')).arg(suffix);
    }
    return QStringLiteral("%1:%2").arg(h, 2, 10, QLatin1Char('0')).arg(m, 2, 10, QLatin1Char('0'));
}

QVariantMap Backend::selectedEvent() const {
    if (m_selectedEventKey.isEmpty())
        return {};
    auto it = m_eventByKey.constFind(m_selectedEventKey);
    return it != m_eventByKey.constEnd() ? it->toVariantMap() : QVariantMap{};
}

QStringList Backend::weekdayLabels() const {
    const QLocale loc;
    QStringList out;
    const int startDay = weekStartsMonday() ? 1 : 7;
    for (int i = 0; i < 7; ++i) {
        const int dow = ((startDay - 1 + i) % 7) + 1;
        out.append(loc.dayName(dow, QLocale::ShortFormat).toUpper());
    }
    return out;
}

QStringList Backend::groups() const {
    QStringList keys = m_groups.keys();
    if (!keys.contains(QStringLiteral("default")))
        keys.prepend(QStringLiteral("default"));
    keys.removeAll(QStringLiteral("default"));
    keys.sort(Qt::CaseInsensitive);
    keys.prepend(QStringLiteral("default"));
    return keys;
}

QVariantList Backend::writableCalendars() const {
    QVariantList list;
    for (const CalendarInfo &c : m_calendars) {
        if (!c.readOnly) {
            list.append(QVariantMap{
                {"slug", c.slug},
                {"name", c.name},
                {"color", c.color},
                {"provider", c.provider},
                {"isDefault", c.slug == m_defaultCalendar},
            });
        }
    }
    return list;
}

static QString caldirProvidersConfigDir() {
    const QString cfgBase = QStandardPaths::writableLocation(QStandardPaths::GenericConfigLocation);
    return QDir(cfgBase).filePath(QStringLiteral("caldir/providers"));
}

static bool accountUsesLocalAuth(const QString &provider, const QString &account) {
    if (provider.isEmpty() || account.isEmpty())
        return false;
    const QString sessionPath = QDir(caldirProvidersConfigDir())
        .filePath(QStringLiteral("%1/session/%2.toml").arg(provider, account));
    QFile f(sessionPath);
    if (f.open(QIODevice::ReadOnly | QIODevice::Text)) {
        const QString content = QString::fromUtf8(f.readAll());
        if (content.contains(QStringLiteral("auth_mode = \"local\"")))
            return true;
        if (content.contains(QStringLiteral("auth_mode = \"hosted\"")))
            return false;
    }
    if (provider == QStringLiteral("google")) {
        const QString appCfg = QDir(caldirProvidersConfigDir())
            .filePath(QStringLiteral("google/app_config.toml"));
        return QFileInfo::exists(appCfg);
    }
    return false;
}

bool Backend::hasSavedGoogleOAuthConfig() const {
    const QString appCfg = QDir(caldirProvidersConfigDir())
        .filePath(QStringLiteral("google/app_config.toml"));
    return QFileInfo::exists(appCfg);
}

QVariantList Backend::accounts() const {
    QHash<QString, QVariantMap> byKey;
    QStringList order;
    for (const CalendarInfo &c : m_calendars) {
        if (c.provider.isEmpty() || c.account.isEmpty())
            continue;
        const QString key = c.provider + QLatin1Char('/') + c.account;
        if (!byKey.contains(key)) {
            order.push_back(key);
            byKey.insert(key, QVariantMap{
                {"provider", c.provider},
                {"account", c.account},
                {"calendarCount", 0},
                {"localAuth", accountUsesLocalAuth(c.provider, c.account)},
            });
        }
        auto m = byKey.value(key);
        m["calendarCount"] = m["calendarCount"].toInt() + 1;
        byKey.insert(key, m);
    }
    QVariantList out;
    for (const QString &k : order)
        out.append(byKey.value(k));
    return out;
}

QStringList Backend::knownContacts() const {
    QSet<QString> seen;
    QStringList out;
    for (const EventItem &ev : m_events) {
        if (!ev.organizerEmail.isEmpty()) {
            const QString lower = ev.organizerEmail.toLower();
            if (!seen.contains(lower)) {
                seen.insert(lower);
                out.append(ev.organizerEmail);
            }
        }
        for (const QVariant &v : ev.attendees) {
            const QString email = v.toMap().value("email").toString().trimmed();
            if (!email.isEmpty()) {
                const QString lower = email.toLower();
                if (!seen.contains(lower)) {
                    seen.insert(lower);
                    out.append(email);
                }
            }
        }
    }
    out.sort(Qt::CaseInsensitive);
    return out;
}

QStringList Backend::visibleSlugs() const {
    if (m_groups.contains(m_activeGroup)) {
        const QStringList list = m_groups.value(m_activeGroup);
        const QSet<QString> allowed(list.begin(), list.end());
        QStringList slugs;
        for (const CalendarInfo &c : m_calendars) {
            if (allowed.contains(c.slug))
                slugs.append(c.slug);
        }
        return slugs;
    }
    QStringList all;
    for (const CalendarInfo &c : m_calendars)
        all.append(c.slug);
    return all;
}

bool Backend::hasRemoteCalendars() const {
    for (const CalendarInfo &c : m_calendars) {
        if (!c.provider.isEmpty())
            return true;
    }
    return false;
}

bool Backend::isRemoteCalendar(const QString &slug) const {
    for (const CalendarInfo &c : m_calendars) {
        if (c.slug == slug)
            return !c.provider.isEmpty();
    }
    return false;
}

void Backend::scheduleAutoSyncForSlugs(const QStringList &slugs) {
    if (!m_bridge || !m_autoSyncEnabled || qEnvironmentVariableIsSet("RENCAL_NO_AUTO_SYNC"))
        return;
    const bool wasPending = syncPending();
    bool addedAny = false;
    for (const QString &slug : slugs) {
        if (!slug.isEmpty() && isRemoteCalendar(slug)) {
            m_pendingSyncSlugs.insert(slug);
            addedAny = true;
        }
    }
    if (!addedAny)
        return;
    if (!wasPending)
        emit syncingChanged();
    if (!m_syncing) {
        m_autoSyncDebounce.start();
        if (!m_autoSyncMaxWait.isActive())
            m_autoSyncMaxWait.start();
    }
}

void Backend::flushPendingSync() {
    m_autoSyncDebounce.stop();
    m_autoSyncMaxWait.stop();
    if (!m_bridge || m_syncing)
        return;
    if (m_pendingFullSync) {
        m_pendingFullSync = false;
        m_pendingSyncSlugs.clear();
        startSync({});
        return;
    }
    if (!m_pendingSyncSlugs.isEmpty()) {
        const QStringList slugs(m_pendingSyncSlugs.begin(), m_pendingSyncSlugs.end());
        m_pendingSyncSlugs.clear();
        startSync(slugs);
    }
}

void Backend::setAutoSyncDelaysForTesting(int debounceMs, int maxWaitMs) {
    m_autoSyncDebounce.setInterval(debounceMs);
    m_autoSyncMaxWait.setInterval(maxWaitMs);
}

static bool isGoogleAuthExpiredError(const QString &rawMessage) {
    const QString lower = rawMessage.toLower();
    if (lower.contains(QStringLiteral("invalid_grant"))
        || lower.contains(QStringLiteral("credentials_missing"))
        || lower.contains(QStringLiteral("unauthenticated"))
        || lower.contains(QStringLiteral("401 unauthorized"))) {
        return true;
    }
    if (lower.contains(QStringLiteral("403 forbidden"))
        && (lower.contains(QStringLiteral("permission denied on the service"))
            || lower.contains(QStringLiteral("access_denied")))) {
        return true;
    }
    return false;
}

static QString summarizeSyncFailureMessage(const QString &rawMessage) {
    QString msg = rawMessage.trimmed();
    // Extract concise error text from embedded Google / HTTP JSON payloads.
    const int jsonStart = msg.indexOf(QLatin1Char('{'));
    if (jsonStart >= 0) {
        const QString prefix = msg.left(jsonStart).trimmed()
            .remove(QRegularExpression(QStringLiteral("[,:\\s]+message:\\s*$"), QRegularExpression::CaseInsensitiveOption))
            .trimmed();
        const QJsonDocument doc = QJsonDocument::fromJson(msg.mid(jsonStart).toUtf8());
        if (doc.isObject()) {
            const QJsonObject root = doc.object();
            const QJsonObject errObj = root.value(QStringLiteral("error")).isObject()
                ? root.value(QStringLiteral("error")).toObject()
                : root;
            QString detail = errObj.value(QStringLiteral("message")).toString().trimmed();
            const QString status = errObj.value(QStringLiteral("status")).toString().trimmed();
            if (detail.isEmpty() && errObj.value(QStringLiteral("errors")).isArray()) {
                const QJsonArray errs = errObj.value(QStringLiteral("errors")).toArray();
                if (!errs.isEmpty() && errs.first().isObject())
                    detail = errs.first().toObject().value(QStringLiteral("message")).toString().trimmed();
            }
            if (!detail.isEmpty()) {
                QString clean = prefix.isEmpty() ? detail : QStringLiteral("%1 — %2").arg(prefix, detail);
                if (!status.isEmpty() && !clean.contains(status, Qt::CaseInsensitive))
                    clean += QStringLiteral(" (%1)").arg(status);
                msg = clean;
            }
        }
    }
    return msg.replace(QRegularExpression(QStringLiteral("\\s+")), QStringLiteral(" ")).trimmed();
}

void Backend::setError(const QString &msg, const QString &details, bool suggestsReconnect) {
    const QString clean = msg.trimmed().isEmpty()
        ? QString()
        : QString(msg).replace(QRegularExpression(QStringLiteral("\\s+")), QStringLiteral(" ")).trimmed();
    const QString cleanDetails = clean.isEmpty() ? QString() : details.trimmed();
    const bool cleanReconnect = !clean.isEmpty() && suggestsReconnect;
    if (m_errorMessage != clean || m_errorDetails != cleanDetails || m_errorSuggestsReconnect != cleanReconnect) {
        m_errorMessage = clean;
        m_errorDetails = cleanDetails;
        m_errorSuggestsReconnect = cleanReconnect;
        emit errorMessageChanged();
    }
}

void Backend::clearError() {
    setError({});
}

void Backend::reload() {
    if (!m_bridge)
        return;
    m_pool.start(new FnTask([this] {
        rencal_bridge_invalidate_cache(m_bridge.get(), nullptr);
        QMetaObject::invokeMethod(this, &Backend::loadSnapshotAndEvents, Qt::QueuedConnection);
    }));
}

void Backend::loadSnapshotAndEvents() {
    if (!m_bridge)
        return;

    m_loading = true;
    emit loadingChanged();

    m_pool.start(new FnTask([this] {
        const bool profile = qEnvironmentVariableIsSet("RENCAL_PROFILE");
        QElapsedTimer t;
        if (profile) t.start();
        QString err;
        const QJsonObject env = parseBridgeJson(rencal_bridge_get_snapshot(m_bridge.get()), &err);
        if (profile) qInfo().noquote() << QStringLiteral("[profile] get_snapshot: %1 ms").arg(t.elapsed());
        QMetaObject::invokeMethod(this, [this, env, err] {
            if (!err.isEmpty()) {
                setError(err);
                m_loading = false;
                emit loadingChanged();
                if (m_initialLoading) {
                    m_initialLoading = false;
                    emit initialLoadingChanged();
                }
                return;
            }
            const QJsonObject data = env.value("data").toObject();
            m_calendarDir = data.value("calendar_dir").toString();
            m_timeFormat = data.value("time_format").toString(QStringLiteral("24h"));
            m_defaultCalendar = data.value("default_calendar").toString();
            m_firstDayOfWeek = data.value("first_day_of_week").toString(QStringLiteral("monday"));
            m_defaultView = data.value("default_view").toString(QStringLiteral("week"));
            m_autoSyncEnabled = data.value("auto_sync_enabled").toBool(true);
            m_showWeekNumbers = data.value("show_week_numbers").toBool(false);
            m_defaultReminderMinutes = data.value("default_reminder_minutes").toInt(10);
            m_reminders.setDefaultReminderMinutes(m_defaultReminderMinutes);
            m_viewerTzid = data.value("viewer_tzid").toString();

            m_providers.clear();
            for (const auto &v : data.value("providers").toArray())
                m_providers.append(v.toString());

            if (!m_initialViewApplied) {
                m_initialViewApplied = true;
                int targetMode = WeekView;
                if (m_defaultView == QStringLiteral("month"))
                    targetMode = MonthView;
                else if (m_defaultView == QStringLiteral("day"))
                    targetMode = DayView;
                else if (m_defaultView == QStringLiteral("year"))
                    targetMode = YearView;
                if (m_viewMode != targetMode) {
                    m_viewMode = targetMode;
                    emit viewModeChanged();
                    emit headerTitleChanged();
                }
            }
            if (m_initialLoading) {
                // Keep calendar chrome aligned with loaded config (e.g. firstDayOfWeek / DayView)
                // while events are still loading.
                m_monthModel.rebuild(m_activeDate, m_activeDate, weekStartsMonday(), m_events);
                m_monthWeekModel.setAnchorAndConfig(QDate::currentDate(), weekStartsMonday());
                m_monthWeekModel.setSelectedDate(m_activeDate);
                m_monthWeekModel.setFocusedMonth(m_visibleMonthDate.year(), m_visibleMonthDate.month());
                m_weekModel.rebuild(m_activeDate, m_viewMode == DayView, weekStartsMonday(), m_events);
            }

            m_groups.clear();
            const QJsonObject groupsObj = data.value("groups").toObject();
            for (auto it = groupsObj.constBegin(); it != groupsObj.constEnd(); ++it) {
                QStringList slugs;
                for (const auto &v : it.value().toArray())
                    slugs.append(v.toString());
                m_groups.insert(it.key(), slugs);
            }

            m_calendars.clear();
            const QJsonArray calArr = data.value("calendars").toArray();
            for (const auto &v : calArr) {
                const QJsonObject o = v.toObject();
                CalendarInfo ci;
                ci.slug = o.value("slug").toString();
                ci.name = o.value("name").toString();
                ci.color = o.value("color").toString();
                ci.provider = o.value("provider").toString();
                ci.account = o.value("account").toString();
                ci.email = o.value("email").toString();
                ci.readOnly = o.value("read_only").toBool();
                m_calendars.push_back(std::move(ci));
            }

            const QSet<QString> visSet = [&] {
                const QStringList v = visibleSlugs();
                return QSet<QString>(v.begin(), v.end());
            }();
            for (CalendarInfo &c : m_calendars)
                c.visible = visSet.contains(c.slug);

            m_calendarListModel.rebuild(m_calendars);
            updateFileWatcher();
            emit settingsChanged();
            emit calendarsChanged();

            if (m_initialLoading)
                loadVisibleEventsFast();
            else
                loadEventsForCurrentRange();
        }, Qt::QueuedConnection);
    }));
}

void Backend::loadVisibleEventsFast() {
    if (!m_bridge)
        return;

    const QDate anchor = (m_viewMode == MonthView && m_visibleMonthDate.isValid())
        ? m_visibleMonthDate
        : m_activeDate;
    QDate rangeStart;
    QDate rangeEnd;
    if (m_viewMode == YearView) {
        rangeStart = QDate(anchor.year(), 1, 1);
        rangeEnd = QDate(anchor.year() + 1, 1, 1);
    } else if (m_viewMode == DayView) {
        rangeStart = anchor.addDays(-1);
        rangeEnd = anchor.addDays(2);
    } else if (m_viewMode == MonthView) {
        const QDate monthStart(anchor.year(), anchor.month(), 1);
        rangeStart = monthStart.addDays(-7);
        rangeEnd = monthStart.addMonths(1).addDays(8);
    } else {
        const int offset = weekStartsMonday() ? (anchor.dayOfWeek() - 1) : (anchor.dayOfWeek() % 7);
        const QDate weekStart = anchor.addDays(-offset);
        rangeStart = weekStart.addDays(-1);
        rangeEnd = weekStart.addDays(8);
    }

    const QStringList slugs = visibleSlugs();
    const quint64 gen = ++m_loadGeneration;

    QHash<QString, QString> calNames;
    for (const CalendarInfo &c : m_calendars)
        calNames.insert(c.slug, c.name);

    m_loading = true;
    emit loadingChanged();

    const QByteArray slugsBytes = QJsonDocument(QJsonArray::fromStringList(slugs)).toJson(QJsonDocument::Compact);
    const QByteArray startBytes = (rangeStart.toString(Qt::ISODate) + QStringLiteral("T00:00:00Z")).toUtf8();
    const QByteArray endBytes = (rangeEnd.toString(Qt::ISODate) + QStringLiteral("T00:00:00Z")).toUtf8();

    m_pool.start(new FnTask([this, slugsBytes, startBytes, endBytes, rangeStart, rangeEnd, calNames, gen] {
        const bool profile = qEnvironmentVariableIsSet("RENCAL_PROFILE");
        QElapsedTimer t;
        if (profile) t.start();
        QString err;
        const QJsonObject env = parseBridgeJson(
            rencal_bridge_list_events_fast(
                m_bridge.get(),
                slugsBytes.constData(),
                startBytes.constData(),
                endBytes.constData()),
            &err);
        if (profile) qInfo().noquote() << QStringLiteral("[profile] list_events_fast: %1 ms").arg(t.elapsed());

        QVector<EventItem> parsed;
        if (err.isEmpty()) {
            const QJsonArray arr = env.value("data").toArray();
            parsed.reserve(arr.size());
            for (const auto &v : arr)
                parsed.push_back(EventItem::fromJson(v.toObject(), calNames));
        }

        QMetaObject::invokeMethod(this, [this, parsed = std::move(parsed), err, rangeStart, rangeEnd, gen] {
            if (gen != m_loadGeneration)
                return;
            if (err.isEmpty()) {
                setError({});
                m_loadedStart = rangeStart;
                m_loadedEnd = rangeEnd;
                m_events = parsed;
                m_eventByKey.clear();
                m_eventByKey.reserve(m_events.size());
                for (const EventItem &e : m_events)
                    m_eventByKey.insert(e.key, e);

                rebuildViews();
                if (m_initialLoading) {
                    m_initialLoading = false;
                    emit initialLoadingChanged();
                }
                emit eventsLoaded();
            }
            // Follow up immediately with authoritative full reconcile + [-3, +4] month backfill.
            loadEventsForCurrentRange();
        }, Qt::QueuedConnection);
    }));
}

void Backend::loadEventsForCurrentRange() {
    loadEventsForRange(m_viewMode == MonthView && m_visibleMonthDate.isValid() ? m_visibleMonthDate : m_activeDate);
}

void Backend::loadEventsForRange(const QDate &centerDate) {
    if (!m_bridge)
        return;

    const QDate anchor = centerDate.isValid() ? centerDate : m_activeDate;
    QDate rangeStart;
    QDate rangeEnd;
    if (m_viewMode == YearView) {
        rangeStart = QDate(anchor.year(), 1, 1);
        rangeEnd = QDate(anchor.year() + 1, 1, 1);
    } else {
        const QDate monthStart(anchor.year(), anchor.month(), 1);
        rangeStart = monthStart.addMonths(-3);
        rangeEnd = monthStart.addMonths(4);
    }
    const QStringList slugs = visibleSlugs();
    const quint64 gen = ++m_loadGeneration;

    QHash<QString, QString> calNames;
    for (const CalendarInfo &c : m_calendars)
        calNames.insert(c.slug, c.name);

    m_loading = true;
    emit loadingChanged();

    const QByteArray slugsBytes = QJsonDocument(QJsonArray::fromStringList(slugs)).toJson(QJsonDocument::Compact);
    const QByteArray startBytes = (rangeStart.toString(Qt::ISODate) + QStringLiteral("T00:00:00Z")).toUtf8();
    const QByteArray endBytes = (rangeEnd.toString(Qt::ISODate) + QStringLiteral("T00:00:00Z")).toUtf8();

    m_pool.start(new FnTask([this, slugsBytes, startBytes, endBytes, rangeStart, rangeEnd, calNames, gen] {
        const bool profile = qEnvironmentVariableIsSet("RENCAL_PROFILE");
        QElapsedTimer t;
        if (profile) t.start();
        QString err;
        const QJsonObject env = parseBridgeJson(
            rencal_bridge_list_events(
                m_bridge.get(),
                slugsBytes.constData(),
                startBytes.constData(),
                endBytes.constData()),
            &err);
        if (profile) qInfo().noquote() << QStringLiteral("[profile] list_events_full: %1 ms").arg(t.elapsed());

        QVector<EventItem> parsed;
        if (err.isEmpty()) {
            const QJsonArray arr = env.value("data").toArray();
            parsed.reserve(arr.size());
            for (const auto &v : arr)
                parsed.push_back(EventItem::fromJson(v.toObject(), calNames));
        }

        QMetaObject::invokeMethod(this, [this, parsed = std::move(parsed), err, rangeStart, rangeEnd, gen] {
            if (gen != m_loadGeneration)
                return;
            m_loading = false;
            emit loadingChanged();
            if (!err.isEmpty()) {
                setError(err);
                if (m_initialLoading) {
                    m_initialLoading = false;
                    emit initialLoadingChanged();
                }
                return;
            }
            setError({});
            m_loadedStart = rangeStart;
            m_loadedEnd = rangeEnd;
            m_events = parsed;
            m_eventByKey.clear();
            m_eventByKey.reserve(m_events.size());
            for (const EventItem &e : m_events)
                m_eventByKey.insert(e.key, e);

            rebuildViews();
            if (m_initialLoading) {
                m_initialLoading = false;
                emit initialLoadingChanged();
            }
            emit eventsLoaded();
            if (!m_selectedEventKey.isEmpty())
                emit selectedEventChanged();

            if (!m_initialSyncTriggered) {
                m_initialSyncTriggered = true;
                if (m_autoSyncEnabled
                    && hasRemoteCalendars()
                    && !qEnvironmentVariableIsSet("RENCAL_NO_AUTO_SYNC")) {
                    syncNow();
                }
            }
            trimHeap();
        }, Qt::QueuedConnection);
    }));
}

void Backend::rebuildViews() {
    m_agendaModel.rebuild(m_events, m_loadedStart, m_loadedEnd);
    m_monthModel.rebuild(m_activeDate, m_activeDate, weekStartsMonday(), m_events);
    m_monthWeekModel.setAnchorAndConfig(QDate::currentDate(), weekStartsMonday());
    m_monthWeekModel.setSelectedDate(m_activeDate);
    m_monthWeekModel.setFocusedMonth(m_visibleMonthDate.year(), m_visibleMonthDate.month());
    m_monthWeekModel.setEvents(m_events);
    m_weekModel.rebuild(m_activeDate, m_viewMode == DayView, weekStartsMonday(), m_events);
    m_reminders.setEvents(m_events);
}

void Backend::updateFileWatcher() {
    if (m_calendarDir.isEmpty() || !QDir(m_calendarDir).exists())
        return;
    const QStringList existing = m_watcher.directories();
    if (!existing.isEmpty())
        m_watcher.removePaths(existing);
    m_watcher.addPath(m_calendarDir);
    for (const CalendarInfo &c : m_calendars) {
        const QString calPath = QDir(m_calendarDir).filePath(c.slug);
        if (QDir(calPath).exists())
            m_watcher.addPath(calPath);
    }
}

void Backend::goToday() {
    const QDate today = QDate::currentDate();
    m_visibleMonthDate = today;
    m_monthWeekModel.setFocusedMonth(today.year(), today.month());
    selectDate(today.toString(Qt::ISODate));
    emit headerTitleChanged();
    emit scrollMonthToDateRequested(QDate(today.year(), today.month(), 1).toString(Qt::ISODate));
}

void Backend::navigatePrev() {
    QDate next = m_activeDate;
    if (m_viewMode == MonthView) {
        const QDate base = m_visibleMonthDate.isValid() ? m_visibleMonthDate : m_activeDate;
        next = QDate(base.year(), base.month(), 1).addMonths(-1);
        m_visibleMonthDate = next;
        m_monthWeekModel.setFocusedMonth(next.year(), next.month());
        selectDate(next.toString(Qt::ISODate));
        emit headerTitleChanged();
        emit scrollMonthToDateRequested(next.toString(Qt::ISODate));
        return;
    }
    if (m_viewMode == YearView) next = m_activeDate.addYears(-1);
    else if (m_viewMode == WeekView) next = m_activeDate.addDays(-7);
    else next = m_activeDate.addDays(-1);
    selectDate(next.toString(Qt::ISODate));
}

void Backend::navigateNext() {
    QDate next = m_activeDate;
    if (m_viewMode == MonthView) {
        const QDate base = m_visibleMonthDate.isValid() ? m_visibleMonthDate : m_activeDate;
        next = QDate(base.year(), base.month(), 1).addMonths(1);
        m_visibleMonthDate = next;
        m_monthWeekModel.setFocusedMonth(next.year(), next.month());
        selectDate(next.toString(Qt::ISODate));
        emit headerTitleChanged();
        emit scrollMonthToDateRequested(next.toString(Qt::ISODate));
        return;
    }
    if (m_viewMode == YearView) next = m_activeDate.addYears(1);
    else if (m_viewMode == WeekView) next = m_activeDate.addDays(7);
    else next = m_activeDate.addDays(1);
    selectDate(next.toString(Qt::ISODate));
}

void Backend::selectDate(const QString &isoDate) {
    const QDate d = QDate::fromString(isoDate, Qt::ISODate);
    if (!d.isValid())
        return;

    const bool changed = (d != m_activeDate);
    const bool monthChanged = (d.year() != m_activeDate.year() || d.month() != m_activeDate.month());
    m_activeDate = d;
    if (monthChanged) {
        m_visibleMonthDate = d;
        m_monthWeekModel.setFocusedMonth(d.year(), d.month());
    }
    if (changed) {
        emit activeDateChanged();
        emit headerTitleChanged();
    }

    const bool outsideLoaded = !m_loadedStart.isValid()
        || (m_viewMode == YearView
            ? (QDate(d.year(), 1, 1) < m_loadedStart || QDate(d.year(), 12, 31) >= m_loadedEnd)
            : (d < m_loadedStart.addDays(28) || d > m_loadedEnd.addDays(-28)));

    if (outsideLoaded) {
        loadEventsForRange(d);
        return;
    }

    if (monthChanged)
        m_monthModel.rebuild(m_activeDate, m_activeDate, weekStartsMonday(), m_events);
    else
        m_monthModel.updateSelection(m_activeDate);

    m_monthWeekModel.setSelectedDate(m_activeDate);
    m_weekModel.rebuild(m_activeDate, m_viewMode == DayView, weekStartsMonday(), m_events);
}

void Backend::setViewMode(int mode) {
    if (mode < MonthView || mode > YearView || mode == m_viewMode)
        return;
    m_viewMode = mode;
    emit viewModeChanged();
    emit activeDateChanged();
    emit headerTitleChanged();
    if (m_viewMode == MonthView) {
        m_visibleMonthDate = m_activeDate;
        m_monthWeekModel.setFocusedMonth(m_activeDate.year(), m_activeDate.month());
        emit scrollMonthToDateRequested(QDate(m_activeDate.year(), m_activeDate.month(), 1).toString(Qt::ISODate));
    } else if (m_viewMode == YearView) {
        const QDate yStart(m_activeDate.year(), 1, 1);
        const QDate yEnd(m_activeDate.year(), 12, 31);
        if (!m_loadedStart.isValid() || yStart < m_loadedStart || yEnd >= m_loadedEnd)
            loadEventsForRange(m_activeDate);
    }
    m_weekModel.rebuild(m_activeDate, m_viewMode == DayView, weekStartsMonday(), m_events);
}

int Backend::monthWeekRowForDate(const QString &isoDate) const {
    return m_monthWeekModel.rowForDate(QDate::fromString(isoDate, Qt::ISODate));
}

QString Backend::monthWeekDateKey(int row, int col) const {
    if (col < 0 || col > 6)
        return {};
    const QDate start = m_monthWeekModel.weekStartForRow(row);
    return start.isValid() ? start.addDays(col).toString(Qt::ISODate) : QString();
}

QString Backend::weekColumnDateKey(int col) const {
    return m_weekModel.dateKeyForCol(col);
}

void Backend::onMonthScrollChanged(const QString &centerDateIso) {
    const QDate d = QDate::fromString(centerDateIso, Qt::ISODate);
    if (!d.isValid())
        return;
    if (d.year() != m_visibleMonthDate.year() || d.month() != m_visibleMonthDate.month()) {
        m_visibleMonthDate = d;
        m_monthWeekModel.setFocusedMonth(d.year(), d.month());
        emit headerTitleChanged();
    }
    const bool nearEdge = !m_loadedStart.isValid()
        || d < m_loadedStart.addDays(35)
        || d > m_loadedEnd.addDays(-35);
    if (nearEdge && !m_loading)
        loadEventsForRange(d);
}

void Backend::toggleSidebar() {
    m_sidebarVisible = !m_sidebarVisible;
    emit sidebarVisibleChanged();
}

void Backend::selectEvent(const QString &eventKey) {
    if (m_selectedEventKey == eventKey)
        return;
    m_selectedEventKey = eventKey;
    emit selectedEventChanged();
}

void Backend::clearSelectedEvent() {
    if (m_selectedEventKey.isEmpty())
        return;
    m_selectedEventKey.clear();
    emit selectedEventChanged();
}

int Backend::agendaRowForDate(const QString &isoDate) const {
    return m_agendaModel.rowForDate(QDate::fromString(isoDate, Qt::ISODate));
}

void Backend::createEvent(const QVariantMap &input) {
    if (!m_bridge)
        return;
    QJsonObject obj;
    obj["calendar_slug"] = input.value("calendarSlug").toString();
    obj["summary"] = input.value("summary").toString().trimmed();
    obj["description"] = input.value("description").toString();
    obj["location"] = input.value("location").toString();
    obj["url"] = input.value("url").toString();
    obj["is_all_day"] = input.value("isAllDay").toBool();
    obj["start_date"] = input.value("startDate").toString();
    obj["end_date"] = input.value("endDate").toString();
    obj["start_minutes"] = input.value("startMinutes").toInt();
    obj["end_minutes"] = input.value("endMinutes").toInt();
    if (input.contains("rrule"))
        obj["rrule"] = input.value("rrule").toString();
    if (input.contains("tzid"))
        obj["tzid"] = input.value("tzid").toString();
    if (input.contains("eventColor"))
        obj["event_color"] = input.value("eventColor").toString();
    if (input.contains("attendees")) {
        QJsonArray arr;
        for (const QVariant &v : input.value("attendees").toList())
            arr.append(v.toString());
        obj["attendees"] = arr;
    }
    if (input.contains("reminders")) {
        QJsonArray arr;
        for (const QVariant &v : input.value("reminders").toList())
            arr.append(v.toInt());
        obj["reminders"] = arr;
    }

    const QString calSlug = input.value("calendarSlug").toString();
    const QByteArray payload = QJsonDocument(obj).toJson(QJsonDocument::Compact);
    m_pool.start(new FnTask([this, payload, calSlug] {
        QString err;
        parseBridgeJson(rencal_bridge_create_event(m_bridge.get(), payload.constData()), &err);
        QMetaObject::invokeMethod(this, [this, err, calSlug] {
            if (!err.isEmpty()) {
                setError(err);
                return;
            }
            setError({});
            emit eventSaved();
            loadEventsForCurrentRange();
            scheduleAutoSyncForSlugs({calSlug});
        }, Qt::QueuedConnection);
    }));
}

void Backend::duplicateEvent(const QString &eventKey) {
    if (!m_eventByKey.contains(eventKey))
        return;
    const EventItem ev = m_eventByKey.value(eventKey);
    if (ev.readOnly)
        return;
    QVariantList emails;
    for (const QVariant &v : ev.attendees) {
        const QString email = v.toMap().value("email").toString();
        if (!email.isEmpty())
            emails.append(email);
    }
    createEvent(QVariantMap{
        {"calendarSlug", ev.calendarSlug},
        {"summary", ev.summary},
        {"description", ev.description},
        {"location", ev.location},
        {"url", ev.url},
        {"isAllDay", ev.isAllDay},
        {"startDate", ev.startDateStr},
        {"endDate", ev.endDateStr},
        {"startMinutes", ev.startMinutes},
        {"endMinutes", ev.endMinutes},
        {"tzid", ev.tzid},
        {"attendees", emails},
        {"reminders", ev.reminders},
    });
}

void Backend::updateEvent(const QVariantMap &input) {
    if (!m_bridge)
        return;
    QJsonObject obj;
    obj["id"] = input.value("id").toString();
    obj["calendar_slug"] = input.value("calendarSlug").toString();
    if (input.contains("newCalendarSlug"))
        obj["new_calendar_slug"] = input.value("newCalendarSlug").toString();
    obj["summary"] = input.value("summary").toString().trimmed();
    obj["description"] = input.value("description").toString();
    obj["location"] = input.value("location").toString();
    obj["url"] = input.value("url").toString();
    obj["is_all_day"] = input.value("isAllDay").toBool();
    obj["start_date"] = input.value("startDate").toString();
    obj["end_date"] = input.value("endDate").toString();
    obj["start_minutes"] = input.value("startMinutes").toInt();
    obj["end_minutes"] = input.value("endMinutes").toInt();
    if (input.contains("rrule"))
        obj["rrule"] = input.value("rrule").toString();
    if (input.contains("tzid"))
        obj["tzid"] = input.value("tzid").toString();
    if (input.contains("eventColor"))
        obj["event_color"] = input.value("eventColor").toString();
    if (input.contains("recurrenceScope"))
        obj["recurrence_scope"] = input.value("recurrenceScope").toString();
    if (input.contains("attendees")) {
        QJsonArray arr;
        for (const QVariant &v : input.value("attendees").toList())
            arr.append(v.toString());
        obj["attendees"] = arr;
    }
    if (input.contains("reminders")) {
        QJsonArray arr;
        for (const QVariant &v : input.value("reminders").toList())
            arr.append(v.toInt());
        obj["reminders"] = arr;
    }

    QStringList syncSlugs{input.value("calendarSlug").toString()};
    if (input.contains("newCalendarSlug"))
        syncSlugs.append(input.value("newCalendarSlug").toString());

    const QByteArray payload = QJsonDocument(obj).toJson(QJsonDocument::Compact);
    m_pool.start(new FnTask([this, payload, syncSlugs] {
        QString err;
        parseBridgeJson(rencal_bridge_update_event(m_bridge.get(), payload.constData()), &err);
        QMetaObject::invokeMethod(this, [this, err, syncSlugs] {
            if (!err.isEmpty()) {
                setError(err);
                return;
            }
            setError({});
            emit eventSaved();
            loadEventsForCurrentRange();
            scheduleAutoSyncForSlugs(syncSlugs);
        }, Qt::QueuedConnection);
    }));
}

void Backend::persistEventChange(const EventItem &ev) {
    if (!m_bridge)
        return;
    QJsonObject obj;
    obj["id"] = ev.id;
    obj["calendar_slug"] = ev.calendarSlug;
    obj["summary"] = ev.summary;
    obj["description"] = ev.description;
    obj["location"] = ev.location;
    obj["url"] = ev.url;
    obj["is_all_day"] = ev.isAllDay;
    obj["start_date"] = ev.startDateStr;
    obj["end_date"] = ev.endDateStr;
    obj["start_minutes"] = ev.startMinutes;
    obj["end_minutes"] = ev.endMinutes;

    const QString calSlug = ev.calendarSlug;
    const QByteArray payload = QJsonDocument(obj).toJson(QJsonDocument::Compact);
    m_pool.start(new FnTask([this, payload, calSlug] {
        QString err;
        parseBridgeJson(rencal_bridge_update_event(m_bridge.get(), payload.constData()), &err);
        QMetaObject::invokeMethod(this, [this, err, calSlug] {
            if (!err.isEmpty()) {
                setError(err);
                loadEventsForCurrentRange();
                return;
            }
            setError({});
            emit eventSaved();
            // Refresh from caldir so recurring instance IDs and timestamps stay exact.
            loadEventsForCurrentRange();
            scheduleAutoSyncForSlugs({calSlug});
        }, Qt::QueuedConnection);
    }));
}

void Backend::rescheduleEvent(
    const QString &eventKey,
    const QString &targetDateKey,
    int targetStartMinutes,
    bool preserveTime) {
    const QDate targetDate = QDate::fromString(targetDateKey, Qt::ISODate);
    if (!targetDate.isValid() || !m_eventByKey.contains(eventKey))
        return;

    EventItem ev = m_eventByKey.value(eventKey);
    if (ev.readOnly)
        return;

    const qint64 spanDays = ev.startDate.isValid() && ev.endDate.isValid()
        ? std::max<qint64>(0, ev.startDate.daysTo(ev.endDate))
        : 0;

    if (preserveTime || ev.isAllDay) {
        if (targetDate == ev.startDate)
            return;
        ev.startDate = targetDate;
        ev.endDate = targetDate.addDays(spanDays);
    } else {
        const int snappedStart = std::clamp(((targetStartMinutes + 7) / 15) * 15, 0, 23 * 60 + 45);
        const int duration = std::max(15, (spanDays > 0 ? 60 : (ev.endMinutes - ev.startMinutes)));
        const int rawEnd = snappedStart + duration;
        if (targetDate == ev.startDate && snappedStart == ev.startMinutes && rawEnd == ev.endMinutes)
            return;
        ev.startDate = targetDate;
        if (rawEnd <= 24 * 60) {
            ev.endDate = targetDate;
            ev.startMinutes = snappedStart;
            ev.endMinutes = rawEnd;
        } else {
            ev.endDate = targetDate.addDays(rawEnd / (24 * 60));
            ev.startMinutes = snappedStart;
            ev.endMinutes = rawEnd % (24 * 60);
        }
        ev.startTimeLabel = formatMinutes(ev.startMinutes);
        ev.endTimeLabel = formatMinutes(ev.endMinutes);
    }
    ev.startDateStr = ev.startDate.toString(Qt::ISODate);
    ev.endDateStr = ev.endDate.toString(Qt::ISODate);

    // Optimistic update so the event snaps into place immediately with zero latency.
    m_eventByKey.insert(ev.key, ev);
    for (EventItem &item : m_events) {
        if (item.key == ev.key) {
            item = ev;
            break;
        }
    }
    rebuildViews();
    if (m_selectedEventKey == ev.key)
        emit selectedEventChanged();

    persistEventChange(ev);
}

void Backend::resizeEvent(const QString &eventKey, int newStartMinutes, int newEndMinutes) {
    if (!m_eventByKey.contains(eventKey))
        return;
    EventItem ev = m_eventByKey.value(eventKey);
    if (ev.readOnly || ev.isAllDay)
        return;

    const int s = std::clamp(((newStartMinutes + 7) / 15) * 15, 0, 23 * 60 + 45);
    const int e = std::clamp(((newEndMinutes + 7) / 15) * 15, s + 15, 24 * 60);
    if (s == ev.startMinutes && e == ev.endMinutes)
        return;

    ev.startMinutes = s;
    ev.endMinutes = e;
    ev.endDate = ev.startDate;
    ev.endDateStr = ev.startDateStr;
    ev.startTimeLabel = formatMinutes(ev.startMinutes);
    ev.endTimeLabel = formatMinutes(ev.endMinutes);

    // Optimistic update (<1ms).
    m_eventByKey.insert(ev.key, ev);
    for (EventItem &item : m_events) {
        if (item.key == ev.key) {
            item = ev;
            break;
        }
    }
    rebuildViews();
    if (m_selectedEventKey == ev.key)
        emit selectedEventChanged();

    persistEventChange(ev);
}

void Backend::deleteEvent(const QString &calendarSlug, const QString &eventId) {
    deleteEventScoped(calendarSlug, eventId, {}, QStringLiteral("this"));
}

void Backend::deleteEventScoped(
    const QString &calendarSlug,
    const QString &eventId,
    const QString &uid,
    const QString &scope) {
    if (!m_bridge)
        return;
    const QByteArray slugBytes = calendarSlug.toUtf8();
    const QByteArray idBytes = eventId.toUtf8();
    const QByteArray uidBytes = uid.toUtf8();
    const QByteArray scopeBytes = (scope.isEmpty() ? QStringLiteral("this") : scope).toUtf8();
    m_pool.start(new FnTask([this, slugBytes, idBytes, uidBytes, scopeBytes, calendarSlug] {
        QString err;
        parseBridgeJson(
            rencal_bridge_delete_event_scoped(
                m_bridge.get(),
                slugBytes.constData(),
                idBytes.constData(),
                uidBytes.isEmpty() ? nullptr : uidBytes.constData(),
                scopeBytes.constData()),
            &err);
        QMetaObject::invokeMethod(this, [this, err, calendarSlug] {
            if (!err.isEmpty()) {
                setError(err);
                return;
            }
            setError({});
            clearSelectedEvent();
            loadEventsForCurrentRange();
            scheduleAutoSyncForSlugs({calendarSlug});
        }, Qt::QueuedConnection);
    }));
}

void Backend::respondToInvite(
    const QString &calendarSlug,
    const QString &eventId,
    const QString &status) {
    if (!m_bridge)
        return;
    // Skip no-op RSVP clicks so re-clicking the active response doesn't write or sync.
    const QString key = calendarSlug + QLatin1Char(':') + eventId;
    if (m_eventByKey.contains(key) && m_eventByKey.value(key).rsvp == status)
        return;
    // Optimistically update RSVP state in-memory so the grid & dialog react in <1ms.
    if (m_eventByKey.contains(key)) {
        EventItem ev = m_eventByKey.value(key);
        ev.rsvp = status;
        m_eventByKey.insert(key, ev);
        for (EventItem &item : m_events) {
            if (item.key == key) {
                item.rsvp = status;
                break;
            }
        }
        rebuildViews();
        if (m_selectedEventKey == key)
            emit selectedEventChanged();
    }

    const QByteArray slugBytes = calendarSlug.toUtf8();
    const QByteArray idBytes = eventId.toUtf8();
    const QByteArray statusBytes = status.toUtf8();
    m_pool.start(new FnTask([this, slugBytes, idBytes, statusBytes, calendarSlug] {
        QString err;
        parseBridgeJson(
            rencal_bridge_rsvp(
                m_bridge.get(),
                slugBytes.constData(),
                idBytes.constData(),
                statusBytes.constData()),
            &err);
        QMetaObject::invokeMethod(this, [this, err, calendarSlug] {
            if (!err.isEmpty()) {
                setError(err);
                loadEventsForCurrentRange();
                return;
            }
            setError({});
            loadEventsForCurrentRange();
            scheduleAutoSyncForSlugs({calendarSlug});
        }, Qt::QueuedConnection);
    }));
}

void Backend::copyToClipboard(const QString &text) {
    if (auto *cb = QGuiApplication::clipboard())
        cb->setText(text);
}

void Backend::search(const QString &query) {
    if (!m_bridge || query.trimmed().isEmpty()) {
        m_searchModel.clear();
        return;
    }
    const QByteArray slugsBytes = QJsonDocument(QJsonArray::fromStringList(visibleSlugs())).toJson(QJsonDocument::Compact);
    const QByteArray qBytes = query.trimmed().toUtf8();
    QHash<QString, QString> calNames;
    for (const CalendarInfo &c : m_calendars)
        calNames.insert(c.slug, c.name);

    m_pool.start(new FnTask([this, slugsBytes, qBytes, calNames] {
        QString err;
        const QJsonObject env = parseBridgeJson(
            rencal_bridge_search_events(m_bridge.get(), slugsBytes.constData(), qBytes.constData()), &err);
        QVector<EventItem> results;
        if (err.isEmpty()) {
            const QJsonArray arr = env.value("data").toArray();
            results.reserve(arr.size());
            for (const auto &v : arr)
                results.push_back(EventItem::fromJson(v.toObject(), calNames));
        }
        QMetaObject::invokeMethod(this, [this, results = std::move(results)] {
            m_searchModel.setResults(results);
        }, Qt::QueuedConnection);
    }));
}

void Backend::clearSearch() {
    m_searchModel.clear();
}

void Backend::syncNow() {
    if (!m_bridge)
        return;
    if (m_syncing) {
        m_pendingFullSync = true;
        emit syncingChanged();
        return;
    }
    m_autoSyncDebounce.stop();
    m_autoSyncMaxWait.stop();
    m_pendingSyncSlugs.clear();
    m_pendingFullSync = false;
    startSync({});
}

void Backend::startSync(const QStringList &slugs, bool forceDeletes) {
    if (!m_bridge || m_syncing)
        return;
    m_syncing = true;
    m_syncStatusText = tr("Syncing...");
    emit syncingChanged();

    const QPointer<Backend> self(this);
    const auto bridge = m_bridge;
    const QByteArray slugsBytes = slugs.isEmpty()
        ? QByteArray()
        : QJsonDocument(QJsonArray::fromStringList(slugs)).toJson(QJsonDocument::Compact);

    m_syncPool.start(new FnTask([self, bridge, slugsBytes, forceDeletes] {
        QString err;
        char *raw = nullptr;
        if (forceDeletes && !slugsBytes.isEmpty())
            raw = rencal_bridge_sync_force_deletes(bridge.get(), slugsBytes.constData());
        else if (slugsBytes.isEmpty())
            raw = rencal_bridge_sync(bridge.get());
        else
            raw = rencal_bridge_sync_calendars(bridge.get(), slugsBytes.constData());
        const QJsonObject env = parseBridgeJson(raw, &err);
        if (!self)
            return;
        QMetaObject::invokeMethod(self, [self, env, err] {
            if (!self)
                return;
            self->m_syncing = false;
            self->m_lastSyncFinishedTimer.restart();
            if (!err.isEmpty()) {
                self->m_syncStatusText = tr("Sync failed");
                const bool authExpired = isGoogleAuthExpiredError(err);
                const QString summary = authExpired
                    ? tr("Google OAuth session expired — reconnect account in Settings → Accounts")
                    : summarizeSyncFailureMessage(err);
                self->setError(summary, err, authExpired);
            } else {
                const QJsonObject data = env.value("data").toObject();
                const QJsonArray failures = data.value("failures").toArray();
                const int changedCalendars = data.value("changed_calendars").toInt(0);
                self->m_pendingMassDeletes.clear();
                for (const auto &v : data.value("pending_mass_deletes").toArray()) {
                    const auto o = v.toObject();
                    self->m_pendingMassDeletes.append(QVariantMap{
                        {"calendarSlug", o.value("calendar_slug").toString()},
                        {"deleteCount", o.value("delete_count").toInt()},
                    });
                }
                if (failures.isEmpty()) {
                    self->m_syncStatusText = tr("Up-to-date");
                    self->setError({});
                } else {
                    self->m_syncStatusText = tr("Sync completed with %1 errors").arg(failures.size());
                    auto labelForSlug = [&](const QString &slug) {
                        for (const CalendarInfo &c : self->m_calendars) {
                            if (c.slug == slug && !c.name.isEmpty())
                                return c.name;
                        }
                        return slug;
                    };

                    bool anyAuthExpired = false;
                    QStringList detailBlocks;
                    for (const QJsonValue &fv : failures) {
                        const QJsonObject fo = fv.toObject();
                        const QString fSlug = fo.value(QStringLiteral("calendar_slug")).toString();
                        const QString fRaw = fo.value(QStringLiteral("message")).toString().trimmed();
                        if (isGoogleAuthExpiredError(fRaw))
                            anyAuthExpired = true;
                        const QString fLabel = labelForSlug(fSlug);
                        detailBlocks.append(fLabel.isEmpty()
                            ? fRaw
                            : QStringLiteral("[%1]\n%2").arg(fLabel, fRaw));
                    }

                    const QJsonObject firstFail = failures.first().toObject();
                    const QString firstLabel = labelForSlug(firstFail.value(QStringLiteral("calendar_slug")).toString());
                    const QString firstDetail = summarizeSyncFailureMessage(
                        firstFail.value(QStringLiteral("message")).toString());

                    QString banner;
                    if (anyAuthExpired) {
                        banner = tr("Google OAuth session expired — reconnect account in Settings → Accounts");
                    } else {
                        banner = firstLabel.isEmpty()
                            ? firstDetail
                            : QStringLiteral("%1: %2").arg(firstLabel, firstDetail);
                    }
                    if (failures.size() > 1)
                        banner += QStringLiteral(" (%1)").arg(tr("+%1 more").arg(failures.size() - 1));
                    self->setError(banner, detailBlocks.join(QStringLiteral("\n\n")), anyAuthExpired);
                }
                if (changedCalendars > 0)
                    self->loadEventsForCurrentRange();
            }
            emit self->syncingChanged();
            if (self->m_pendingFullSync) {
                self->flushPendingSync();
            } else if (!self->m_pendingSyncSlugs.isEmpty()) {
                self->m_autoSyncDebounce.start();
                if (!self->m_autoSyncMaxWait.isActive())
                    self->m_autoSyncMaxWait.start();
            }
            trimHeap();
        }, Qt::QueuedConnection);
    }));
}

void Backend::confirmMassDeleteSync() {
    if (m_pendingMassDeletes.isEmpty())
        return;
    QStringList slugs;
    for (const QVariant &v : m_pendingMassDeletes)
        slugs.append(v.toMap().value("calendarSlug").toString());
    m_pendingMassDeletes.clear();
    emit syncingChanged();
    startSync(slugs, true);
}

void Backend::dismissMassDeleteSync() {
    if (m_pendingMassDeletes.isEmpty())
        return;
    m_pendingMassDeletes.clear();
    emit syncingChanged();
}

void Backend::setActiveGroup(const QString &group) {
    if (group == m_activeGroup)
        return;
    m_activeGroup = group;
    const QSet<QString> visSet = [&] {
        const QStringList v = visibleSlugs();
        return QSet<QString>(v.begin(), v.end());
    }();
    for (CalendarInfo &c : m_calendars)
        c.visible = visSet.contains(c.slug);
    m_calendarListModel.rebuild(m_calendars);
    emit calendarsChanged();
    loadEventsForCurrentRange();
}

void Backend::toggleCalendarVisible(const QString &slug, bool enabled) {
    QStringList current = visibleSlugs();
    if (enabled && !current.contains(slug))
        current.append(slug);
    else if (!enabled)
        current.removeAll(slug);

    if (m_activeGroup == QStringLiteral("default") && current.size() == m_calendars.size())
        m_groups.remove(QStringLiteral("default"));
    else
        m_groups.insert(m_activeGroup, current);

    const QSet<QString> visSet(current.begin(), current.end());
    for (CalendarInfo &c : m_calendars)
        c.visible = visSet.contains(c.slug);
    m_calendarListModel.rebuild(m_calendars);
    emit calendarsChanged();

    QJsonObject groupsObj;
    for (auto it = m_groups.constBegin(); it != m_groups.constEnd(); ++it)
        groupsObj.insert(it.key(), QJsonArray::fromStringList(it.value()));
    const QByteArray payload = QJsonDocument(groupsObj).toJson(QJsonDocument::Compact);

    m_pool.start(new FnTask([this, payload] {
        QString err;
        parseBridgeJson(rencal_bridge_save_groups(m_bridge.get(), payload.constData()), &err);
        QMetaObject::invokeMethod(this, [this, err] {
            if (!err.isEmpty()) setError(err);
            loadEventsForCurrentRange();
        }, Qt::QueuedConnection);
    }));
}

void Backend::saveGroupsToDisk() {
    if (!m_bridge)
        return;
    QJsonObject groupsObj;
    for (auto it = m_groups.constBegin(); it != m_groups.constEnd(); ++it)
        groupsObj.insert(it.key(), QJsonArray::fromStringList(it.value()));
    const QByteArray payload = QJsonDocument(groupsObj).toJson(QJsonDocument::Compact);

    m_pool.start(new FnTask([this, payload] {
        QString err;
        parseBridgeJson(rencal_bridge_save_groups(m_bridge.get(), payload.constData()), &err);
        QMetaObject::invokeMethod(this, [this, err] {
            if (!err.isEmpty()) setError(err);
            loadEventsForCurrentRange();
        }, Qt::QueuedConnection);
    }));
}

void Backend::createGroup(const QString &name) {
    const QString trimmed = name.trimmed();
    if (trimmed.isEmpty() || m_groups.contains(trimmed))
        return;
    QStringList all;
    for (const CalendarInfo &c : m_calendars)
        all.append(c.slug);
    m_groups.insert(trimmed, all);
    m_activeGroup = trimmed;
    emit calendarsChanged();
    saveGroupsToDisk();
}

void Backend::renameGroup(const QString &oldName, const QString &newName) {
    const QString trimmed = newName.trimmed();
    if (oldName == QStringLiteral("default") || trimmed.isEmpty()
        || trimmed == QStringLiteral("default") || !m_groups.contains(oldName)
        || m_groups.contains(trimmed))
        return;
    const QStringList slugs = m_groups.take(oldName);
    m_groups.insert(trimmed, slugs);
    if (m_activeGroup == oldName)
        m_activeGroup = trimmed;
    emit calendarsChanged();
    saveGroupsToDisk();
}

void Backend::deleteGroup(const QString &name) {
    if (name == QStringLiteral("default") || !m_groups.contains(name))
        return;
    m_groups.remove(name);
    if (m_activeGroup == name)
        m_activeGroup = QStringLiteral("default");
    const QSet<QString> visSet = [&] {
        const QStringList v = visibleSlugs();
        return QSet<QString>(v.begin(), v.end());
    }();
    for (CalendarInfo &c : m_calendars)
        c.visible = visSet.contains(c.slug);
    m_calendarListModel.rebuild(m_calendars);
    emit calendarsChanged();
    saveGroupsToDisk();
}

void Backend::createLocalCalendar(const QString &name, const QString &color) {
    if (!m_bridge || name.trimmed().isEmpty())
        return;
    const QByteArray nameBytes = name.trimmed().toUtf8();
    const QByteArray colorBytes = color.toUtf8();
    m_pool.start(new FnTask([this, nameBytes, colorBytes] {
        QString err;
        parseBridgeJson(
            rencal_bridge_create_local_calendar(m_bridge.get(), nameBytes.constData(), colorBytes.constData()),
            &err);
        QMetaObject::invokeMethod(this, [this, err] {
            if (!err.isEmpty()) {
                setError(err);
                return;
            }
            loadSnapshotAndEvents();
        }, Qt::QueuedConnection);
    }));
}

void Backend::renameCalendar(const QString &slug, const QString &newName) {
    if (!m_bridge || slug.isEmpty() || newName.trimmed().isEmpty())
        return;
    const QByteArray slugBytes = slug.toUtf8();
    const QByteArray nameBytes = newName.trimmed().toUtf8();
    m_pool.start(new FnTask([this, slugBytes, nameBytes] {
        QString err;
        parseBridgeJson(
            rencal_bridge_rename_calendar(m_bridge.get(), slugBytes.constData(), nameBytes.constData()),
            &err);
        QMetaObject::invokeMethod(this, [this, err] {
            if (!err.isEmpty()) setError(err);
            loadSnapshotAndEvents();
        }, Qt::QueuedConnection);
    }));
}

void Backend::setCalendarColor(const QString &slug, const QString &color) {
    if (!m_bridge || slug.isEmpty() || color.trimmed().isEmpty())
        return;
    const QByteArray slugBytes = slug.toUtf8();
    const QByteArray colorBytes = color.trimmed().toUtf8();
    m_pool.start(new FnTask([this, slugBytes, colorBytes] {
        QString err;
        parseBridgeJson(
            rencal_bridge_set_calendar_color(m_bridge.get(), slugBytes.constData(), colorBytes.constData()),
            &err);
        QMetaObject::invokeMethod(this, [this, err] {
            if (!err.isEmpty()) setError(err);
            loadSnapshotAndEvents();
        }, Qt::QueuedConnection);
    }));
}

void Backend::deleteCalendar(const QString &slug) {
    if (!m_bridge || slug.isEmpty())
        return;
    const QByteArray slugBytes = slug.toUtf8();
    m_pool.start(new FnTask([this, slugBytes] {
        QString err;
        parseBridgeJson(rencal_bridge_delete_calendar(m_bridge.get(), slugBytes.constData()), &err);
        QMetaObject::invokeMethod(this, [this, err] {
            if (!err.isEmpty()) setError(err);
            loadSnapshotAndEvents();
        }, Qt::QueuedConnection);
    }));
}

void Backend::setDefaultCalendar(const QString &slug) {
    if (!m_bridge || slug == m_defaultCalendar)
        return;
    m_defaultCalendar = slug;
    emit settingsChanged();
    emit calendarsChanged();
    const QByteArray slugBytes = slug.toUtf8();
    m_pool.start(new FnTask([this, slugBytes] {
        QString err;
        parseBridgeJson(
            rencal_bridge_set_default_calendar(m_bridge.get(), slugBytes.isEmpty() ? nullptr : slugBytes.constData()),
            &err);
        QMetaObject::invokeMethod(this, [this, err] {
            if (!err.isEmpty()) setError(err);
        }, Qt::QueuedConnection);
    }));
}

void Backend::deleteAccount(const QString &provider, const QString &account) {
    if (!m_bridge || provider.isEmpty() || account.isEmpty())
        return;
    const QByteArray provBytes = provider.toUtf8();
    const QByteArray accBytes = account.toUtf8();
    m_pool.start(new FnTask([this, provBytes, accBytes] {
        QString err;
        parseBridgeJson(
            rencal_bridge_delete_account(m_bridge.get(), provBytes.constData(), accBytes.constData()),
            &err);
        QMetaObject::invokeMethod(this, [this, err] {
            if (!err.isEmpty()) setError(err);
            loadSnapshotAndEvents();
        }, Qt::QueuedConnection);
    }));
}

void Backend::connectAccount(const QString &provider, bool hosted, const QVariantMap &credentials) {
    if (!m_bridge || provider.isEmpty() || m_connectingAccount)
        return;
    m_connectingAccount = true;
    m_connectSucceeded = false;
    m_connectMessage = tr("Connecting...");
    m_connectFields.clear();
    emit connectStateChanged();

    QJsonObject credsObj;
    for (auto it = credentials.constBegin(); it != credentials.constEnd(); ++it)
        credsObj.insert(it.key(), it.value().toString());
    QJsonObject payload;
    payload["provider"] = provider;
    payload["hosted"] = hosted;
    payload["credentials"] = credsObj;
    const QByteArray payloadBytes = QJsonDocument(payload).toJson(QJsonDocument::Compact);

    const QPointer<Backend> self(this);
    const auto bridge = m_bridge;
    m_syncPool.start(new FnTask([self, bridge, payloadBytes] {
        QString err;
        const QJsonObject env = parseBridgeJson(
            rencal_bridge_connect_provider(bridge.get(), payloadBytes.constData()),
            &err);
        if (!self)
            return;
        QMetaObject::invokeMethod(self, [self, env, err] {
            if (!self)
                return;
            self->m_connectingAccount = false;
            if (!err.isEmpty()) {
                self->m_connectSucceeded = false;
                self->m_connectMessage = err;
                emit self->connectStateChanged();
                return;
            }
            const QJsonObject data = env.value("data").toObject();
            const QString status = data.value("status").toString();
            if (status == QStringLiteral("needs_credentials")) {
                self->m_connectSucceeded = false;
                self->m_connectFields.clear();
                for (const auto &v : data.value("fields").toArray()) {
                    const auto fo = v.toObject();
                    self->m_connectFields.append(QVariantMap{
                        {"id", fo.value("id").toString()},
                        {"label", fo.value("label").toString()},
                        {"secret", fo.value("secret").toBool()},
                    });
                }
                self->m_connectMessage = tr("Enter credentials to continue.");
                emit self->connectStateChanged();
                return;
            }
            const int added = data.value("added_calendars").toInt();
            self->m_connectFields.clear();
            self->m_connectSucceeded = true;
            self->m_connectMessage = added > 0
                ? tr("Connected (%1 calendars added).").arg(added)
                : tr("Account reconnected.");
            emit self->connectStateChanged();
            if (self->m_errorSuggestsReconnect)
                self->clearError();
            self->loadSnapshotAndEvents();
            self->syncNow();
        }, Qt::QueuedConnection);
    }));
}

void Backend::reconnectAccount(const QString &provider, const QString &account) {
    if (!m_bridge || provider.isEmpty() || m_connectingAccount)
        return;
    const bool hosted = !accountUsesLocalAuth(provider, account);
    connectAccount(provider, hosted, {});
}

void Backend::clearConnectState() {
    m_connectMessage.clear();
    m_connectFields.clear();
    m_connectSucceeded = false;
    emit connectStateChanged();
}

void Backend::setAutoSyncEnabled(bool enabled) {
    if (!m_bridge || enabled == m_autoSyncEnabled)
        return;
    m_autoSyncEnabled = enabled;
    emit settingsChanged();
    m_pool.start(new FnTask([this, enabled] {
        QString err;
        parseBridgeJson(rencal_bridge_set_auto_sync(m_bridge.get(), enabled ? 1 : 0), &err);
        QMetaObject::invokeMethod(this, [this, err] {
            if (!err.isEmpty()) setError(err);
        }, Qt::QueuedConnection);
    }));
}

void Backend::setShowWeekNumbers(bool enabled) {
    if (!m_bridge || enabled == m_showWeekNumbers)
        return;
    m_showWeekNumbers = enabled;
    emit settingsChanged();
    m_pool.start(new FnTask([this, enabled] {
        QString err;
        parseBridgeJson(rencal_bridge_set_show_week_numbers(m_bridge.get(), enabled ? 1 : 0), &err);
        QMetaObject::invokeMethod(this, [this, err] {
            if (!err.isEmpty()) setError(err);
        }, Qt::QueuedConnection);
    }));
}

void Backend::setDefaultReminderMinutes(int minutes) {
    if (!m_bridge || minutes == m_defaultReminderMinutes)
        return;
    m_defaultReminderMinutes = minutes;
    m_reminders.setDefaultReminderMinutes(minutes);
    emit settingsChanged();
    m_pool.start(new FnTask([this, minutes] {
        QString err;
        parseBridgeJson(rencal_bridge_set_default_reminder(m_bridge.get(), minutes), &err);
        QMetaObject::invokeMethod(this, [this, err] {
            if (!err.isEmpty()) setError(err);
        }, Qt::QueuedConnection);
    }));
}

void Backend::setTimeFormat(const QString &fmt) {
    if (!m_bridge || fmt == m_timeFormat)
        return;
    m_timeFormat = fmt;
    emit settingsChanged();
    const QByteArray bytes = fmt.toUtf8();
    m_pool.start(new FnTask([this, bytes] {
        QString err;
        parseBridgeJson(rencal_bridge_set_time_format(m_bridge.get(), bytes.constData()), &err);
        QMetaObject::invokeMethod(this, [this, err] {
            if (!err.isEmpty()) setError(err);
            loadEventsForCurrentRange();
        }, Qt::QueuedConnection);
    }));
}

void Backend::setFirstDayOfWeek(const QString &day) {
    if (!m_bridge || day == m_firstDayOfWeek)
        return;
    m_firstDayOfWeek = day;
    emit settingsChanged();
    rebuildViews();
    const QByteArray bytes = day.toUtf8();
    m_pool.start(new FnTask([this, bytes] {
        QString err;
        parseBridgeJson(rencal_bridge_set_first_day_of_week(m_bridge.get(), bytes.constData()), &err);
        QMetaObject::invokeMethod(this, [this, err] {
            if (!err.isEmpty()) setError(err);
        }, Qt::QueuedConnection);
    }));
}

void Backend::setDefaultView(const QString &view) {
    if (!m_bridge)
        return;
    if (view != QStringLiteral("month") && view != QStringLiteral("week")
        && view != QStringLiteral("day") && view != QStringLiteral("year"))
        return;
    int targetMode = WeekView;
    if (view == QStringLiteral("month"))
        targetMode = MonthView;
    else if (view == QStringLiteral("day"))
        targetMode = DayView;
    else if (view == QStringLiteral("year"))
        targetMode = YearView;
    setViewMode(targetMode);
    if (view == m_defaultView)
        return;
    m_defaultView = view;
    emit settingsChanged();
    const QByteArray bytes = view.toUtf8();
    m_pool.start(new FnTask([this, bytes] {
        QString err;
        parseBridgeJson(rencal_bridge_set_default_view(m_bridge.get(), bytes.constData()), &err);
        QMetaObject::invokeMethod(this, [this, err] {
            if (!err.isEmpty()) setError(err);
        }, Qt::QueuedConnection);
    }));
}

void Backend::onWindowFocused() {
    if (!m_bridge || !m_autoSyncEnabled || m_syncing || !m_initialSyncTriggered)
        return;
    if (!hasRemoteCalendars() || qEnvironmentVariableIsSet("RENCAL_NO_AUTO_SYNC"))
        return;
    if (m_lastSyncFinishedTimer.isValid() && m_lastSyncFinishedTimer.elapsed() < m_focusSyncCooldownMs)
        return;
    syncNow();
}

void Backend::onWindowDeactivated() {
    if (!m_bridge || !m_autoSyncEnabled || m_syncing)
        return;
    if (syncPending())
        flushPendingSync();
}

QVariantList Backend::yearMonths(int year) const {
    const QLocale loc;
    const QDate today = QDate::currentDate();
    const bool mondayFirst = weekStartsMonday();

    // Index event colors per day for the requested year.
    QHash<QDate, QStringList> dayColors;
    const QDate yearStart(year, 1, 1);
    const QDate yearEnd(year, 12, 31);
    for (const EventItem &ev : m_events) {
        if (!ev.startDate.isValid() || ev.endDate < yearStart || ev.startDate > yearEnd)
            continue;
        const QDate from = std::max(ev.startDate, yearStart);
        const QDate to = std::min(ev.endDate, yearEnd);
        for (QDate d = from; d <= to; d = d.addDays(1)) {
            auto &colors = dayColors[d];
            if (colors.size() < 3 && !colors.contains(ev.color))
                colors.append(ev.color);
        }
    }

    QVariantList months;
    months.reserve(12);
    for (int m = 1; m <= 12; ++m) {
        const QDate first(year, m, 1);
        const int offset = mondayFirst ? (first.dayOfWeek() - 1) : (first.dayOfWeek() % 7);
        const QDate gridStart = first.addDays(-offset);

        QVariantList days;
        days.reserve(42);
        for (int i = 0; i < 42; ++i) {
            const QDate d = gridStart.addDays(i);
            days.append(QVariantMap{
                {"dateKey", d.toString(Qt::ISODate)},
                {"day", d.day()},
                {"inMonth", d.month() == m},
                {"isToday", d == today},
                {"isSelected", d == m_activeDate},
                {"eventColors", dayColors.value(d)},
            });
        }
        months.append(QVariantMap{
            {"month", m},
            {"name", loc.monthName(m, QLocale::LongFormat).toUpper()},
            {"days", days},
        });
    }
    return months;
}

QVariantMap Backend::parseQuickAdd(const QString &text, const QString &refDateIso) const {
    QDate ref = QDate::fromString(refDateIso, Qt::ISODate);
    if (!ref.isValid())
        ref = m_activeDate.isValid() ? m_activeDate : QDate::currentDate();

    QString working = text.trimmed();
    QDate startDate = ref;
    int startMinutes = 9 * 60;
    int endMinutes = 10 * 60;
    bool isAllDay = false;
    bool hasTime = false;
    bool hasEnd = false;
    bool matched = false;
    QString location;

    auto stripMatch = [&](const QRegularExpressionMatch &m) {
        working.replace(m.capturedStart(), m.capturedLength(), QStringLiteral(" "));
    };

    // 1. Location: @"Room 302" or @Office
    {
        static const QRegularExpression reQuotedLoc(QStringLiteral(R"(@\"([^\"]+)\")"));
        auto m = reQuotedLoc.match(working);
        if (m.hasMatch()) {
            location = m.captured(1).trimmed();
            stripMatch(m);
            matched = true;
        } else {
            static const QRegularExpression reLoc(QStringLiteral(R"((?:^|\s)@([^\s,;]+))"));
            m = reLoc.match(working);
            if (m.hasMatch()) {
                location = m.captured(1).trimmed();
                stripMatch(m);
                matched = true;
            }
        }
    }

    // 2. All-day keyword
    {
        static const QRegularExpression reAllDay(
            QStringLiteral(R"(\b(?:all[\s-]?day|ca[lł]y\s+dzie[nń])\b)"),
            QRegularExpression::CaseInsensitiveOption);
        auto m = reAllDay.match(working);
        if (m.hasMatch()) {
            isAllDay = true;
            matched = true;
            stripMatch(m);
        }
    }

    // 3. Explicit ISO date YYYY-MM-DD
    {
        static const QRegularExpression reIso(QStringLiteral(R"(\b(\d{4})-(\d{2})-(\d{2})\b)"));
        auto m = reIso.match(working);
        if (m.hasMatch()) {
            const QDate d(m.captured(1).toInt(), m.captured(2).toInt(), m.captured(3).toInt());
            if (d.isValid()) {
                startDate = d;
                matched = true;
                stripMatch(m);
            }
        }
    }

    // 4. Relative day words (today / tomorrow / weekday)
    {
        const QDate baseToday = QDate::fromString(refDateIso, Qt::ISODate).isValid()
            ? ref
            : QDate::currentDate();
        static const QRegularExpression reToday(
            QStringLiteral(R"(\b(?:today|dzi[sś])\b)"),
            QRegularExpression::CaseInsensitiveOption);
        static const QRegularExpression reTomorrow(
            QStringLiteral(R"(\b(?:tomorrow|tmrw|jutro)\b)"),
            QRegularExpression::CaseInsensitiveOption);
        static const QRegularExpression reWeekday(
            QStringLiteral(R"(\b(?:(next)\s+)?(monday|mon|tuesday|tue|wednesday|wed|thursday|thu|friday|fri|saturday|sat|sunday|sun)\b)"),
            QRegularExpression::CaseInsensitiveOption);

        if (auto m = reToday.match(working); m.hasMatch()) {
            startDate = baseToday;
            matched = true;
            stripMatch(m);
        } else if (auto m = reTomorrow.match(working); m.hasMatch()) {
            startDate = baseToday.addDays(1);
            matched = true;
            stripMatch(m);
        } else if (auto m = reWeekday.match(working); m.hasMatch()) {
            const bool forceNext = !m.captured(1).isEmpty();
            const QString wd = m.captured(2).toLower();
            int targetDow = 1;
            if (wd.startsWith(QStringLiteral("mon"))) targetDow = 1;
            else if (wd.startsWith(QStringLiteral("tue"))) targetDow = 2;
            else if (wd.startsWith(QStringLiteral("wed"))) targetDow = 3;
            else if (wd.startsWith(QStringLiteral("thu"))) targetDow = 4;
            else if (wd.startsWith(QStringLiteral("fri"))) targetDow = 5;
            else if (wd.startsWith(QStringLiteral("sat"))) targetDow = 6;
            else if (wd.startsWith(QStringLiteral("sun"))) targetDow = 7;

            int delta = (targetDow - baseToday.dayOfWeek() + 7) % 7;
            if (delta == 0 || forceNext)
                delta += 7;
            startDate = baseToday.addDays(delta);
            matched = true;
            stripMatch(m);
        }
    }

    auto toMinutes = [](int h, int min, const QString &ampm) -> int {
        const QString p = ampm.toLower();
        if (p == QStringLiteral("pm") && h < 12)
            h += 12;
        else if (p == QStringLiteral("am") && h == 12)
            h = 0;
        if (h < 0 || h > 23 || min < 0 || min > 59)
            return -1;
        return h * 60 + min;
    };

    // 5. Time range: 13:00-14:30, 9am-10:30am, 9-10am, 14:00 to 15:30
    {
        static const QRegularExpression reRange(
            QStringLiteral(R"(\b(?:at\s+|o\s+)?(\d{1,2})(?::(\d{2}))?\s*(am|pm)?\s*(?:-|–|to)\s*(\d{1,2})(?::(\d{2}))?\s*(am|pm)?\b)"),
            QRegularExpression::CaseInsensitiveOption);
        auto m = reRange.match(working);
        if (m.hasMatch()) {
            const bool hasAnyColonOrMeridiem = !m.captured(2).isEmpty() || !m.captured(3).isEmpty()
                || !m.captured(5).isEmpty() || !m.captured(6).isEmpty();
            if (hasAnyColonOrMeridiem) {
                QString startAmPm = m.captured(3);
                const QString endAmPm = m.captured(6);
                if (startAmPm.isEmpty() && !endAmPm.isEmpty())
                    startAmPm = endAmPm;
                const int s = toMinutes(m.captured(1).toInt(), m.captured(2).toInt(), startAmPm);
                const int e = toMinutes(m.captured(4).toInt(), m.captured(5).toInt(), endAmPm);
                if (s >= 0 && e > s) {
                    startMinutes = s;
                    endMinutes = e;
                    hasTime = true;
                    hasEnd = true;
                    isAllDay = false;
                    matched = true;
                    stripMatch(m);
                }
            }
        }
    }

    // 6. Single time: at 14:30, 14:30, 9am, 2:30pm
    if (!hasTime) {
        static const QRegularExpression reSingle(
            QStringLiteral(R"(\b(?:at\s+|o\s+)?(\d{1,2})(?::(\d{2}))?\s*(am|pm)\b|\b(?:at\s+|o\s+)?(\d{1,2}):(\d{2})\b)"),
            QRegularExpression::CaseInsensitiveOption);
        auto m = reSingle.match(working);
        if (m.hasMatch()) {
            int s = -1;
            if (!m.captured(1).isEmpty())
                s = toMinutes(m.captured(1).toInt(), m.captured(2).toInt(), m.captured(3));
            else if (!m.captured(4).isEmpty())
                s = toMinutes(m.captured(4).toInt(), m.captured(5).toInt(), {});
            if (s >= 0) {
                startMinutes = s;
                endMinutes = std::min(24 * 60, s + 60);
                hasTime = true;
                isAllDay = false;
                matched = true;
                stripMatch(m);
            }
        }
    }

    // 7. Duration: for 30m, for 2h, 1h30m
    if (!hasEnd) {
        static const QRegularExpression reDur(
            QStringLiteral(R"(\b(?:for\s+)?(?:(\d+)\s*h(?:ours?|r)?(?:\s*(\d+)\s*m(?:in(?:utes?)?)?)?|(\d+)\s*m(?:in(?:utes?)?)?)\b)"),
            QRegularExpression::CaseInsensitiveOption);
        auto m = reDur.match(working);
        if (m.hasMatch()) {
            const int hours = m.captured(1).toInt();
            const int mins = !m.captured(2).isEmpty() ? m.captured(2).toInt() : m.captured(3).toInt();
            const int total = hours * 60 + mins;
            if (total >= 15 && total <= 12 * 60) {
                endMinutes = std::min(24 * 60, startMinutes + total);
                hasEnd = true;
                matched = true;
                stripMatch(m);
            }
        }
    }

    const QString summary = working.simplified();
    return QVariantMap{
        {"summary", summary},
        {"startDate", startDate.toString(Qt::ISODate)},
        {"endDate", startDate.toString(Qt::ISODate)},
        {"startMinutes", startMinutes},
        {"endMinutes", endMinutes},
        {"isAllDay", isAllDay},
        {"location", location},
        {"matched", matched},
    };
}

void Backend::previewIcsFile(const QString &filePathOrUrl) {
    if (!m_bridge)
        return;
    const QString localPath = normalizeLocalPath(filePathOrUrl);
    if (localPath.isEmpty())
        return;
    m_importingIcs = true;
    m_importResultMessage.clear();
    m_importPreview.clear();
    emit importStateChanged();

    const QByteArray pathBytes = localPath.toUtf8();
    m_pool.start(new FnTask([this, pathBytes, localPath] {
        QString err;
        const QJsonObject env = parseBridgeJson(
            rencal_bridge_preview_ics(m_bridge.get(), pathBytes.constData()), &err);
        QMetaObject::invokeMethod(this, [this, env, err, localPath] {
            m_importingIcs = false;
            if (!err.isEmpty()) {
                m_importResultMessage = err;
                m_importPreview.clear();
                emit importStateChanged();
                return;
            }
            const QJsonObject data = env.value("data").toObject();
            QVariantList evList;
            for (const auto &v : data.value("events").toArray()) {
                const auto o = v.toObject();
                evList.append(QVariantMap{
                    {"uid", o.value("uid").toString()},
                    {"summary", o.value("summary").toString()},
                    {"startDate", o.value("start_date").toString()},
                    {"isAllDay", o.value("is_all_day").toBool()},
                    {"hasGuests", o.value("has_guests").toBool()},
                });
            }
            m_importPreview = QVariantMap{
                {"path", localPath},
                {"fileName", data.value("file_name").toString()},
                {"totalCount", data.value("total_count").toInt()},
                {"skippedCount", data.value("skipped_count").toInt()},
                {"hasGuests", data.value("has_guests").toBool()},
                {"events", evList},
            };
            m_importResultMessage.clear();
            emit importStateChanged();
        }, Qt::QueuedConnection);
    }));
}

void Backend::importIcsFile(const QString &filePathOrUrl, const QString &calendarSlug) {
    if (!m_bridge || calendarSlug.isEmpty())
        return;
    const QString localPath = normalizeLocalPath(filePathOrUrl);
    if (localPath.isEmpty())
        return;
    m_importingIcs = true;
    m_importResultMessage.clear();
    emit importStateChanged();

    const QByteArray pathBytes = localPath.toUtf8();
    const QByteArray slugBytes = calendarSlug.toUtf8();
    m_pool.start(new FnTask([this, pathBytes, slugBytes, calendarSlug] {
        QString err;
        const QJsonObject env = parseBridgeJson(
            rencal_bridge_import_ics(m_bridge.get(), pathBytes.constData(), slugBytes.constData()),
            &err);
        QMetaObject::invokeMethod(this, [this, env, err, calendarSlug] {
            m_importingIcs = false;
            if (!err.isEmpty()) {
                m_importResultMessage = err;
                setError(err);
                emit importStateChanged();
                return;
            }
            const QJsonObject data = env.value("data").toObject();
            const int imported = data.value("imported_count").toInt();
            const int duplicates = data.value("duplicate_count").toInt();
            const QString firstDate = data.value("first_date").toString();
            if (duplicates > 0) {
                m_importResultMessage = tr("Imported %1 events (%2 duplicates skipped).")
                    .arg(imported)
                    .arg(duplicates);
            } else {
                m_importResultMessage = tr("Imported %1 events.").arg(imported);
            }
            setError({});
            emit importStateChanged();
            if (!firstDate.isEmpty() && imported > 0)
                selectDate(firstDate);
            loadEventsForCurrentRange();
            if (imported > 0)
                scheduleAutoSyncForSlugs({calendarSlug});
        }, Qt::QueuedConnection);
    }));
}

void Backend::clearImportState() {
    m_importingIcs = false;
    m_importPreview.clear();
    m_importResultMessage.clear();
    emit importStateChanged();
}

void Backend::requestIcsImport(const QString &filePathOrUrl) {
    const QString localPath = normalizeLocalPath(filePathOrUrl);
    if (!localPath.isEmpty())
        emit icsImportRequested(localPath);
}

void Backend::openExternalUrl(const QString &url) {
    if (!url.isEmpty())
        QDesktopServices::openUrl(QUrl(url));
}

namespace {

int rruleDayCodeToQtDow(const QString &code) {
    const QString c = code.right(2).toUpper();
    if (c == QStringLiteral("MO")) return 1;
    if (c == QStringLiteral("TU")) return 2;
    if (c == QStringLiteral("WE")) return 3;
    if (c == QStringLiteral("TH")) return 4;
    if (c == QStringLiteral("FR")) return 5;
    if (c == QStringLiteral("SA")) return 6;
    if (c == QStringLiteral("SU")) return 7;
    return 0;
}

QString qtDowToRruleDayCode(int dow) {
    switch (dow) {
    case 1: return QStringLiteral("MO");
    case 2: return QStringLiteral("TU");
    case 3: return QStringLiteral("WE");
    case 4: return QStringLiteral("TH");
    case 5: return QStringLiteral("FR");
    case 6: return QStringLiteral("SA");
    case 7: return QStringLiteral("SU");
    default: return QStringLiteral("MO");
    }
}

QHash<QString, QString> splitRruleParts(const QString &rrule) {
    QHash<QString, QString> parts;
    QString clean = rrule.trimmed();
    if (clean.startsWith(QStringLiteral("RRULE:"), Qt::CaseInsensitive))
        clean = clean.mid(6);
    for (const QString &token : clean.split(QLatin1Char(';'), Qt::SkipEmptyParts)) {
        const int eq = token.indexOf(QLatin1Char('='));
        if (eq > 0)
            parts.insert(token.left(eq).trimmed().toUpper(), token.mid(eq + 1).trimmed());
    }
    return parts;
}

QDate parseRruleUntil(const QString &raw) {
    const QString digits = raw.left(8);
    if (digits.size() == 8) {
        const QDate d = QDate::fromString(digits, QStringLiteral("yyyyMMdd"));
        if (d.isValid())
            return d;
    }
    return QDate::fromString(raw.left(10), Qt::ISODate);
}

QString formatOrdinal(int n) {
    if (n == -1)
        return QStringLiteral("last");
    const int absN = std::abs(n);
    const int mod100 = absN % 100;
    QString suffix = QStringLiteral("th");
    if (mod100 < 11 || mod100 > 13) {
        if (absN % 10 == 1) suffix = QStringLiteral("st");
        else if (absN % 10 == 2) suffix = QStringLiteral("nd");
        else if (absN % 10 == 3) suffix = QStringLiteral("rd");
    }
    return QString::number(absN) + suffix;
}

} // namespace

QString Backend::formatEventDateTime(const QVariantMap &ev) const {
    const QLocale loc;
    const QDate sd = QDate::fromString(ev.value("startDate").toString(), Qt::ISODate);
    const QDate ed = QDate::fromString(ev.value("endDate").toString(), Qt::ISODate);
    const bool isAllDay = ev.value("isAllDay").toBool();
    const int currentYear = QDate::currentDate().year();

    auto formatDateLong = [&](const QDate &d) {
        if (!d.isValid())
            return QString();
        const QString fmt = (d.year() == currentYear)
            ? QStringLiteral("dddd, MMMM d")
            : QStringLiteral("dddd, MMMM d, yyyy");
        return loc.toString(d, fmt);
    };
    auto formatDateShort = [&](const QDate &d) {
        if (!d.isValid())
            return QString();
        const QString fmt = (d.year() == currentYear)
            ? QStringLiteral("MMM d")
            : QStringLiteral("MMM d, yyyy");
        return loc.toString(d, fmt);
    };

    if (!sd.isValid())
        return ev.value("startDate").toString();

    const QDate effectiveEnd = ed.isValid() ? ed : sd;
    if (isAllDay) {
        if (sd == effectiveEnd)
            return QStringLiteral("%1 · %2").arg(formatDateLong(sd), tr("All day"));
        return QStringLiteral("%1 – %2 · %3")
            .arg(formatDateShort(sd), formatDateShort(effectiveEnd), tr("All day"));
    }

    const QString st = ev.value("startTimeLabel").toString();
    const QString et = ev.value("endTimeLabel").toString();
    const QString tz = ev.value("tzid").toString();
    const QString tzSuffix = (!tz.isEmpty() && tz != m_viewerTzid)
        ? QStringLiteral(" (%1)").arg(tz)
        : QString();

    if (sd == effectiveEnd) {
        return QStringLiteral("%1 · %2 – %3%4")
            .arg(formatDateLong(sd), st, et, tzSuffix);
    }
    return QStringLiteral("%1, %2 – %3, %4%5")
        .arg(formatDateShort(sd), st, formatDateShort(effectiveEnd), et, tzSuffix);
}

QString Backend::describeRrule(const QString &rrule, const QString &startDateIso) const {
    const QHash<QString, QString> parts = splitRruleParts(rrule);
    const QString freq = parts.value(QStringLiteral("FREQ")).toUpper();
    if (freq.isEmpty())
        return {};

    const QLocale loc;
    const QDate refDate = QDate::fromString(startDateIso, Qt::ISODate);
    const int interval = std::max(1, parts.value(QStringLiteral("INTERVAL"), QStringLiteral("1")).toInt());
    const QString byDayRaw = parts.value(QStringLiteral("BYDAY"));
    const QString byMonthDayRaw = parts.value(QStringLiteral("BYMONTHDAY"));

    QString base;
    if (freq == QStringLiteral("DAILY")) {
        base = (interval == 1) ? tr("Daily") : tr("Every %1 days").arg(interval);
    } else if (freq == QStringLiteral("WEEKLY")) {
        QStringList dayCodes = byDayRaw.split(QLatin1Char(','), Qt::SkipEmptyParts);
        QStringList normCodes;
        for (const QString &c : dayCodes)
            normCodes.append(c.trimmed().right(2).toUpper());

        const QSet<QString> codeSet(normCodes.begin(), normCodes.end());
        static const QSet<QString> kWeekdays = {
            QStringLiteral("MO"), QStringLiteral("TU"), QStringLiteral("WE"),
            QStringLiteral("TH"), QStringLiteral("FR")
        };

        if (interval == 1 && codeSet == kWeekdays && normCodes.size() == 5) {
            base = tr("Every weekday (Mon–Fri)");
        } else {
            QStringList dayNames;
            if (!normCodes.isEmpty()) {
                for (const QString &c : normCodes) {
                    const int dow = rruleDayCodeToQtDow(c);
                    if (dow > 0) {
                        dayNames.append(loc.dayName(
                            dow,
                            normCodes.size() == 1 ? QLocale::LongFormat : QLocale::ShortFormat));
                    }
                }
            } else if (refDate.isValid()) {
                dayNames.append(loc.dayName(refDate.dayOfWeek(), QLocale::LongFormat));
            }

            if (interval == 1) {
                base = dayNames.isEmpty()
                    ? tr("Weekly")
                    : tr("Weekly on %1").arg(dayNames.join(QStringLiteral(", ")));
            } else {
                base = dayNames.isEmpty()
                    ? tr("Every %1 weeks").arg(interval)
                    : tr("Every %1 weeks on %2").arg(interval).arg(dayNames.join(QStringLiteral(", ")));
            }
        }
    } else if (freq == QStringLiteral("MONTHLY")) {
        QString detail;
        if (!byDayRaw.isEmpty()) {
            const QString tok = byDayRaw.split(QLatin1Char(',')).first().trimmed().toUpper();
            const int dow = rruleDayCodeToQtDow(tok);
            const QString numStr = tok.left(tok.size() - 2);
            if (dow > 0) {
                const QString dayName = loc.dayName(dow, QLocale::LongFormat);
                if (!numStr.isEmpty())
                    detail = tr("on the %1 %2").arg(formatOrdinal(numStr.toInt()), dayName);
                else
                    detail = tr("on %1").arg(dayName);
            }
        } else if (!byMonthDayRaw.isEmpty()) {
            detail = tr("on day %1").arg(byMonthDayRaw.split(QLatin1Char(',')).first().trimmed());
        } else if (refDate.isValid()) {
            detail = tr("on day %1").arg(refDate.day());
        }

        if (interval == 1)
            base = detail.isEmpty() ? tr("Monthly") : tr("Monthly %1").arg(detail);
        else
            base = detail.isEmpty()
                ? tr("Every %1 months").arg(interval)
                : tr("Every %1 months %2").arg(interval).arg(detail);
    } else if (freq == QStringLiteral("YEARLY")) {
        QString detail;
        if (refDate.isValid()) {
            detail = tr("on %1").arg(loc.toString(refDate, QStringLiteral("MMMM d")));
        }
        if (interval == 1)
            base = detail.isEmpty() ? tr("Annually") : tr("Annually %1").arg(detail);
        else
            base = detail.isEmpty()
                ? tr("Every %1 years").arg(interval)
                : tr("Every %1 years %2").arg(interval).arg(detail);
    } else {
        base = tr("Recurring");
    }

    if (parts.contains(QStringLiteral("COUNT"))) {
        const int count = parts.value(QStringLiteral("COUNT")).toInt();
        if (count > 0)
            base += tr(", %1 times").arg(count);
    } else if (parts.contains(QStringLiteral("UNTIL"))) {
        const QDate until = parseRruleUntil(parts.value(QStringLiteral("UNTIL")));
        if (until.isValid())
            base += tr(", until %1").arg(loc.toString(until, QStringLiteral("MMM d, yyyy")));
    }

    return base;
}

QVariantMap Backend::parseRruleForEditor(const QString &rrule, const QString &startDateIso) const {
    const QDate refDate = QDate::fromString(startDateIso, Qt::ISODate);
    const QString refDayCode = refDate.isValid()
        ? qtDowToRruleDayCode(refDate.dayOfWeek())
        : qtDowToRruleDayCode(QDate::currentDate().dayOfWeek());

    const QHash<QString, QString> parts = splitRruleParts(rrule);
    const QString freq = parts.value(QStringLiteral("FREQ")).toUpper();
    if (freq.isEmpty()) {
        return {
            {"preset", QStringLiteral("none")},
            {"freq", QStringLiteral("WEEKLY")},
            {"interval", 1},
            {"byDays", QStringList{refDayCode}},
            {"endMode", QStringLiteral("never")},
            {"untilDate", QString()},
            {"count", 10},
        };
    }

    const int interval = std::max(1, parts.value(QStringLiteral("INTERVAL"), QStringLiteral("1")).toInt());
    QStringList byDays;
    if (parts.contains(QStringLiteral("BYDAY"))) {
        for (const QString &tok : parts.value(QStringLiteral("BYDAY")).split(QLatin1Char(','), Qt::SkipEmptyParts)) {
            const QString code = tok.trimmed().right(2).toUpper();
            if (rruleDayCodeToQtDow(code) > 0 && !byDays.contains(code))
                byDays.append(code);
        }
    }
    if (byDays.isEmpty() && freq == QStringLiteral("WEEKLY"))
        byDays.append(refDayCode);

    QString endMode = QStringLiteral("never");
    QString untilDate;
    int count = 10;
    if (parts.contains(QStringLiteral("COUNT"))) {
        endMode = QStringLiteral("count");
        count = std::max(1, parts.value(QStringLiteral("COUNT")).toInt());
    } else if (parts.contains(QStringLiteral("UNTIL"))) {
        const QDate d = parseRruleUntil(parts.value(QStringLiteral("UNTIL")));
        if (d.isValid()) {
            endMode = QStringLiteral("until");
            untilDate = d.toString(Qt::ISODate);
        }
    }

    const bool simpleEnd = (endMode == QStringLiteral("never"));
    const QSet<QString> daySet(byDays.begin(), byDays.end());
    static const QSet<QString> kWeekdays = {
        QStringLiteral("MO"), QStringLiteral("TU"), QStringLiteral("WE"),
        QStringLiteral("TH"), QStringLiteral("FR")
    };

    QString preset = QStringLiteral("custom");
    if (interval == 1 && simpleEnd) {
        if (freq == QStringLiteral("DAILY") && !parts.contains(QStringLiteral("BYDAY"))) {
            preset = QStringLiteral("daily");
        } else if (freq == QStringLiteral("WEEKLY")) {
            if (daySet == kWeekdays && byDays.size() == 5)
                preset = QStringLiteral("weekdays");
            else if (byDays.size() == 1 && byDays.first() == refDayCode)
                preset = QStringLiteral("weekly");
        } else if (freq == QStringLiteral("MONTHLY") && !parts.contains(QStringLiteral("BYDAY"))) {
            preset = QStringLiteral("monthly");
        } else if (freq == QStringLiteral("YEARLY") && !parts.contains(QStringLiteral("BYDAY"))) {
            preset = QStringLiteral("yearly");
        }
    }

    return {
        {"preset", preset},
        {"freq", freq},
        {"interval", interval},
        {"byDays", byDays},
        {"endMode", endMode},
        {"untilDate", untilDate},
        {"count", count},
    };
}

QString Backend::buildRruleFromEditor(const QVariantMap &spec) const {
    const QString freq = spec.value("freq").toString().trimmed().toUpper();
    if (freq != QStringLiteral("DAILY") && freq != QStringLiteral("WEEKLY")
        && freq != QStringLiteral("MONTHLY") && freq != QStringLiteral("YEARLY")) {
        return {};
    }

    QStringList parts;
    parts.append(QStringLiteral("FREQ=%1").arg(freq));

    const int interval = std::max(1, spec.value("interval", 1).toInt());
    if (interval > 1)
        parts.append(QStringLiteral("INTERVAL=%1").arg(interval));

    if (freq == QStringLiteral("WEEKLY")) {
        const QStringList rawDays = spec.value("byDays").toStringList();
        static const QStringList kCanonicalOrder = {
            QStringLiteral("MO"), QStringLiteral("TU"), QStringLiteral("WE"),
            QStringLiteral("TH"), QStringLiteral("FR"), QStringLiteral("SA"), QStringLiteral("SU")
        };
        QStringList ordered;
        for (const QString &d : kCanonicalOrder) {
            if (rawDays.contains(d, Qt::CaseInsensitive))
                ordered.append(d);
        }
        if (!ordered.isEmpty())
            parts.append(QStringLiteral("BYDAY=%1").arg(ordered.join(QLatin1Char(','))));
    }

    const QString endMode = spec.value("endMode").toString();
    if (endMode == QStringLiteral("count")) {
        const int count = std::max(1, spec.value("count", 1).toInt());
        parts.append(QStringLiteral("COUNT=%1").arg(count));
    } else if (endMode == QStringLiteral("until")) {
        const QDate d = QDate::fromString(spec.value("untilDate").toString().trimmed(), Qt::ISODate);
        if (d.isValid())
            parts.append(QStringLiteral("UNTIL=%1T235959Z").arg(d.toString(QStringLiteral("yyyyMMdd"))));
    }

    return parts.join(QLatin1Char(';'));
}
