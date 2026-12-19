#pragma once

#include <QDate>
#include <QElapsedTimer>
#include <QFileSystemWatcher>
#include <QHash>
#include <QObject>
#include <QSet>
#include <QStringList>
#include <QThreadPool>
#include <QTimer>
#include <QVariantList>
#include <QVariantMap>
#include <memory>

#include "cal_models.h"
#include "cal_types.h"
#include "reminders.h"
#include "rencal_bridge.h"

class Backend : public QObject {
    Q_OBJECT

    Q_PROPERTY(QString activeDateKey READ activeDateKey NOTIFY activeDateChanged)
    Q_PROPERTY(QString headerTitle READ headerTitle NOTIFY headerTitleChanged)
    Q_PROPERTY(QString defaultCalendarColor READ defaultCalendarColor NOTIFY calendarsChanged)
    Q_PROPERTY(int viewMode READ viewMode WRITE setViewMode NOTIFY viewModeChanged)
    Q_PROPERTY(bool sidebarVisible READ sidebarVisible NOTIFY sidebarVisibleChanged)
    Q_PROPERTY(QString selectedEventKey READ selectedEventKey NOTIFY selectedEventChanged)
    Q_PROPERTY(QVariantMap selectedEvent READ selectedEvent NOTIFY selectedEventChanged)
    Q_PROPERTY(bool loading READ loading NOTIFY loadingChanged)
    Q_PROPERTY(bool initialLoading READ initialLoading NOTIFY initialLoadingChanged)
    Q_PROPERTY(bool syncing READ syncing NOTIFY syncingChanged)
    Q_PROPERTY(bool syncPending READ syncPending NOTIFY syncingChanged)
    Q_PROPERTY(QString syncStatusText READ syncStatusText NOTIFY syncingChanged)
    Q_PROPERTY(QString errorMessage READ errorMessage NOTIFY errorMessageChanged)
    Q_PROPERTY(QString errorDetails READ errorDetails NOTIFY errorMessageChanged)
    Q_PROPERTY(bool errorSuggestsReconnect READ errorSuggestsReconnect NOTIFY errorMessageChanged)
    Q_PROPERTY(int totalEventsLoaded READ totalEventsLoaded NOTIFY eventsLoaded)
    Q_PROPERTY(int calendarCount READ calendarCount NOTIFY calendarsChanged)

    Q_PROPERTY(QString timeFormat READ timeFormat NOTIFY settingsChanged)
    Q_PROPERTY(QString firstDayOfWeek READ firstDayOfWeek NOTIFY settingsChanged)
    Q_PROPERTY(QString defaultView READ defaultView NOTIFY settingsChanged)
    Q_PROPERTY(QString defaultCalendarSlug READ defaultCalendarSlug NOTIFY settingsChanged)
    Q_PROPERTY(bool autoSyncEnabled READ autoSyncEnabled NOTIFY settingsChanged)
    Q_PROPERTY(bool showWeekNumbers READ showWeekNumbers NOTIFY settingsChanged)
    Q_PROPERTY(int defaultReminderMinutes READ defaultReminderMinutes NOTIFY settingsChanged)
    Q_PROPERTY(QString calendarDir READ calendarDir NOTIFY settingsChanged)
    Q_PROPERTY(QString viewerTzid READ viewerTzid NOTIFY settingsChanged)
    Q_PROPERTY(QStringList weekdayLabels READ weekdayLabels NOTIFY settingsChanged)
    Q_PROPERTY(QStringList availableProviders READ availableProviders NOTIFY settingsChanged)
    Q_PROPERTY(QVariantList pendingMassDeletes READ pendingMassDeletes NOTIFY syncingChanged)
    Q_PROPERTY(bool connectingAccount READ connectingAccount NOTIFY connectStateChanged)
    Q_PROPERTY(bool connectSucceeded READ connectSucceeded NOTIFY connectStateChanged)
    Q_PROPERTY(bool hasSavedGoogleOAuthConfig READ hasSavedGoogleOAuthConfig NOTIFY connectStateChanged)
    Q_PROPERTY(QString connectMessage READ connectMessage NOTIFY connectStateChanged)
    Q_PROPERTY(QVariantList connectFields READ connectFields NOTIFY connectStateChanged)
    Q_PROPERTY(QVariantMap importPreview READ importPreview NOTIFY importStateChanged)
    Q_PROPERTY(QString importResultMessage READ importResultMessage NOTIFY importStateChanged)
    Q_PROPERTY(bool importingIcs READ importingIcs NOTIFY importStateChanged)

    Q_PROPERTY(QStringList groups READ groups NOTIFY calendarsChanged)
    Q_PROPERTY(QString activeGroup READ activeGroup WRITE setActiveGroup NOTIFY calendarsChanged)
    Q_PROPERTY(QVariantList writableCalendars READ writableCalendars NOTIFY calendarsChanged)
    Q_PROPERTY(QVariantList accounts READ accounts NOTIFY calendarsChanged)
    Q_PROPERTY(QStringList knownContacts READ knownContacts NOTIFY eventsLoaded)

    Q_PROPERTY(QObject *agendaModel READ agendaModel CONSTANT)
    Q_PROPERTY(QObject *monthModel READ monthModel CONSTANT)
    Q_PROPERTY(QObject *monthWeekModel READ monthWeekModel CONSTANT)
    Q_PROPERTY(QObject *weekModel READ weekModel CONSTANT)
    Q_PROPERTY(QObject *calendarListModel READ calendarListModel CONSTANT)
    Q_PROPERTY(QObject *searchModel READ searchModel CONSTANT)

public:
    enum ViewMode { MonthView = 0, WeekView = 1, DayView = 2, YearView = 3 };
    Q_ENUM(ViewMode)

    explicit Backend(
        const QString &caldirConfigPath = {},
        const QString &rencalConfigPath = {},
        const QString &extraProviderDir = {},
        QObject *parent = nullptr);
    ~Backend() override;

    QString activeDateKey() const { return m_activeDate.toString(Qt::ISODate); }
    QString headerTitle() const;
    QString defaultCalendarColor() const;
    int viewMode() const { return m_viewMode; }
    bool sidebarVisible() const { return m_sidebarVisible; }
    QString selectedEventKey() const { return m_selectedEventKey; }
    QVariantMap selectedEvent() const;
    bool loading() const { return m_loading; }
    bool initialLoading() const { return m_initialLoading; }
    bool syncing() const { return m_syncing; }
    bool syncPending() const { return !m_pendingSyncSlugs.isEmpty() || m_pendingFullSync; }
    QString syncStatusText() const { return m_syncStatusText; }
    QString errorMessage() const { return m_errorMessage; }
    QString errorDetails() const { return m_errorDetails; }
    bool errorSuggestsReconnect() const { return m_errorSuggestsReconnect; }
    int totalEventsLoaded() const { return m_events.size(); }
    int calendarCount() const { return m_calendars.size(); }

    QString timeFormat() const { return m_timeFormat; }
    QString firstDayOfWeek() const { return m_firstDayOfWeek; }
    QString defaultView() const { return m_defaultView; }
    QString defaultCalendarSlug() const { return m_defaultCalendar; }
    bool autoSyncEnabled() const { return m_autoSyncEnabled; }
    bool showWeekNumbers() const { return m_showWeekNumbers; }
    int defaultReminderMinutes() const { return m_defaultReminderMinutes; }
    QString calendarDir() const { return m_calendarDir; }
    QString viewerTzid() const { return m_viewerTzid; }
    QStringList weekdayLabels() const;
    QStringList availableProviders() const { return m_providers; }
    QVariantList pendingMassDeletes() const { return m_pendingMassDeletes; }
    bool connectingAccount() const { return m_connectingAccount; }
    bool connectSucceeded() const { return m_connectSucceeded; }
    bool hasSavedGoogleOAuthConfig() const;
    QString connectMessage() const { return m_connectMessage; }
    QVariantList connectFields() const { return m_connectFields; }
    QVariantMap importPreview() const { return m_importPreview; }
    QString importResultMessage() const { return m_importResultMessage; }
    bool importingIcs() const { return m_importingIcs; }

    QStringList groups() const;
    QString activeGroup() const { return m_activeGroup; }
    QVariantList writableCalendars() const;
    QVariantList accounts() const;
    QStringList knownContacts() const;

    QObject *agendaModel() { return &m_agendaModel; }
    QObject *monthModel() { return &m_monthModel; }
    QObject *monthWeekModel() { return &m_monthWeekModel; }
    QObject *weekModel() { return &m_weekModel; }
    QObject *calendarListModel() { return &m_calendarListModel; }
    QObject *searchModel() { return &m_searchModel; }

    Q_INVOKABLE void reload();
    Q_INVOKABLE void goToday();
    Q_INVOKABLE void navigatePrev();
    Q_INVOKABLE void navigateNext();
    Q_INVOKABLE void selectDate(const QString &isoDate);
    Q_INVOKABLE void setViewMode(int mode);
    Q_INVOKABLE void toggleSidebar();
    Q_INVOKABLE void selectEvent(const QString &eventKey);
    Q_INVOKABLE void clearSelectedEvent();
    Q_INVOKABLE int agendaRowForDate(const QString &isoDate) const;
    Q_INVOKABLE int monthWeekRowForDate(const QString &isoDate) const;
    Q_INVOKABLE QString monthWeekDateKey(int row, int col) const;
    Q_INVOKABLE QString weekColumnDateKey(int col) const;
    Q_INVOKABLE void onMonthScrollChanged(const QString &centerDateIso);
    Q_INVOKABLE QVariantList yearMonths(int year) const;
    Q_INVOKABLE QVariantMap parseQuickAdd(const QString &text, const QString &refDateIso = {}) const;
    Q_INVOKABLE QString formatEventDateTime(const QVariantMap &ev) const;
    Q_INVOKABLE QString describeRrule(const QString &rrule, const QString &startDateIso = {}) const;
    Q_INVOKABLE QVariantMap parseRruleForEditor(const QString &rrule, const QString &startDateIso = {}) const;
    Q_INVOKABLE QString buildRruleFromEditor(const QVariantMap &spec) const;
    Q_INVOKABLE QString formatMinutes(int minutes) const;

    Q_INVOKABLE void createEvent(const QVariantMap &input);
    Q_INVOKABLE void duplicateEvent(const QString &eventKey);
    Q_INVOKABLE void updateEvent(const QVariantMap &input);
    Q_INVOKABLE void rescheduleEvent(
        const QString &eventKey,
        const QString &targetDateKey,
        int targetStartMinutes,
        bool preserveTime);
    Q_INVOKABLE void resizeEvent(const QString &eventKey, int newStartMinutes, int newEndMinutes);
    Q_INVOKABLE void deleteEvent(const QString &calendarSlug, const QString &eventId);
    Q_INVOKABLE void deleteEventScoped(
        const QString &calendarSlug,
        const QString &eventId,
        const QString &uid,
        const QString &scope);
    Q_INVOKABLE void respondToInvite(
        const QString &calendarSlug,
        const QString &eventId,
        const QString &status);
    Q_INVOKABLE void copyToClipboard(const QString &text);

    Q_INVOKABLE void search(const QString &query);
    Q_INVOKABLE void clearSearch();
    Q_INVOKABLE void syncNow();
    Q_INVOKABLE void onWindowFocused();
    Q_INVOKABLE void onWindowDeactivated();
    Q_INVOKABLE void confirmMassDeleteSync();
    Q_INVOKABLE void dismissMassDeleteSync();
    Q_INVOKABLE void clearError();
    Q_INVOKABLE void previewIcsFile(const QString &filePathOrUrl);
    Q_INVOKABLE void importIcsFile(const QString &filePathOrUrl, const QString &calendarSlug);
    Q_INVOKABLE void clearImportState();
    Q_INVOKABLE void requestIcsImport(const QString &filePathOrUrl);

    Q_INVOKABLE void setActiveGroup(const QString &group);
    Q_INVOKABLE void toggleCalendarVisible(const QString &slug, bool enabled);
    Q_INVOKABLE void createGroup(const QString &name);
    Q_INVOKABLE void renameGroup(const QString &oldName, const QString &newName);
    Q_INVOKABLE void deleteGroup(const QString &name);
    Q_INVOKABLE void createLocalCalendar(const QString &name, const QString &color);
    Q_INVOKABLE void renameCalendar(const QString &slug, const QString &newName);
    Q_INVOKABLE void setCalendarColor(const QString &slug, const QString &color);
    Q_INVOKABLE void deleteCalendar(const QString &slug);
    Q_INVOKABLE void setDefaultCalendar(const QString &slug);
    Q_INVOKABLE void deleteAccount(const QString &provider, const QString &account);
    Q_INVOKABLE void connectAccount(const QString &provider, bool hosted, const QVariantMap &credentials);
    Q_INVOKABLE void reconnectAccount(const QString &provider, const QString &account);
    Q_INVOKABLE void clearConnectState();
    Q_INVOKABLE void setTimeFormat(const QString &fmt);
    Q_INVOKABLE void setFirstDayOfWeek(const QString &day);
    Q_INVOKABLE void setDefaultView(const QString &view);
    Q_INVOKABLE void setAutoSyncEnabled(bool enabled);
    Q_INVOKABLE void setShowWeekNumbers(bool enabled);
    Q_INVOKABLE void setDefaultReminderMinutes(int minutes);
    Q_INVOKABLE void openExternalUrl(const QString &url);

    // Used by unit tests to wait for pending worker jobs cleanly.
    void waitForIdle();
    void setAutoSyncDelaysForTesting(int debounceMs, int maxWaitMs);
    void setFocusSyncCooldownMs(qint64 ms) { m_focusSyncCooldownMs = ms; }

signals:
    void activeDateChanged();
    void headerTitleChanged();
    void scrollMonthToDateRequested(const QString &isoDate);
    void viewModeChanged();
    void sidebarVisibleChanged();
    void selectedEventChanged();
    void loadingChanged();
    void initialLoadingChanged();
    void syncingChanged();
    void errorMessageChanged();
    void eventsLoaded();
    void calendarsChanged();
    void settingsChanged();
    void eventSaved();
    void connectStateChanged();
    void importStateChanged();
    void icsImportRequested(const QString &path);
    void notificationOpenEventRequested(const QString &eventKey);

private:
    void loadSnapshotAndEvents();
    void loadVisibleEventsFast();
    void loadEventsForRange(const QDate &centerDate);
    void loadEventsForCurrentRange();
    void rebuildViews();
    void updateFileWatcher();
    QStringList visibleSlugs() const;
    bool hasRemoteCalendars() const;
    bool isRemoteCalendar(const QString &slug) const;
    void scheduleAutoSyncForSlugs(const QStringList &slugs);
    void startSync(const QStringList &slugs, bool forceDeletes = false);
    void flushPendingSync();
    void saveGroupsToDisk();
    bool weekStartsMonday() const { return m_firstDayOfWeek != QStringLiteral("sunday"); }
    void setError(const QString &msg, const QString &details = {}, bool suggestsReconnect = false);
    void persistEventChange(const EventItem &ev);

    std::shared_ptr<RencalBridge> m_bridge;
    QThreadPool m_pool;
    QThreadPool m_syncPool;
    QFileSystemWatcher m_watcher;
    QTimer m_watchDebounce;
    QTimer m_autoSyncDebounce;
    QTimer m_autoSyncMaxWait;
    QSet<QString> m_pendingSyncSlugs;
    bool m_pendingFullSync = false;

    QDate m_activeDate = QDate::currentDate();
    QDate m_visibleMonthDate = QDate::currentDate();
    QDate m_loadedStart;
    QDate m_loadedEnd;
    int m_viewMode = WeekView;
    bool m_initialViewApplied = false;
    bool m_sidebarVisible = true;
    QString m_selectedEventKey;

    bool m_loading = false;
    bool m_initialLoading = true;
    bool m_autoSyncEnabled = true;
    bool m_showWeekNumbers = false;
    int m_defaultReminderMinutes = 10;
    bool m_initialSyncTriggered = false;
    bool m_syncing = false;
    QString m_syncStatusText = QStringLiteral("Up-to-date");
    QString m_errorMessage;
    QString m_errorDetails;
    bool m_errorSuggestsReconnect = false;
    QVariantList m_pendingMassDeletes;
    bool m_connectingAccount = false;
    bool m_connectSucceeded = false;
    QString m_connectMessage;
    QVariantList m_connectFields;
    QVariantMap m_importPreview;
    QString m_importResultMessage;
    bool m_importingIcs = false;
    QElapsedTimer m_lastSyncFinishedTimer;
    qint64 m_focusSyncCooldownMs = 60000;
    QStringList m_providers;
    quint64 m_loadGeneration = 0;

    QString m_timeFormat = QStringLiteral("24h");
    QString m_firstDayOfWeek = QStringLiteral("monday");
    QString m_defaultView = QStringLiteral("week");
    QString m_calendarDir;
    QString m_defaultCalendar;
    QString m_viewerTzid;

    QVector<CalendarInfo> m_calendars;
    QHash<QString, QStringList> m_groups;
    QString m_activeGroup = QStringLiteral("default");

    QVector<EventItem> m_events;
    QHash<QString, EventItem> m_eventByKey;

    AgendaModel m_agendaModel;
    MonthGridModel m_monthModel;
    MonthWeekModel m_monthWeekModel;
    WeekModel m_weekModel;
    CalendarListModel m_calendarListModel;
    SearchModel m_searchModel;
    ReminderScheduler m_reminders;
};
