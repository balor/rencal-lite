#include <QDir>
#include <QFile>
#include <QJsonDocument>
#include <QJsonObject>
#include <QLocalServer>
#include <QLocalSocket>
#include <QQmlApplicationEngine>
#include <QQmlContext>
#include <QQuickItem>
#include <QQuickStyle>
#include <QQuickWindow>
#include <QRegularExpression>
#include <QTemporaryDir>
#include <QWheelEvent>
#include <QtTest>

#include "backend.h"
#include "reminders.h"
#include "theme.h"
#include "translator.h"

namespace {

bool write(const QString &path, const QByteArray &contents) {
    QFile file(path);
    return file.open(QIODevice::WriteOnly) && file.write(contents) == contents.size();
}

int lines(const QString &path) {
    QFile file(path);
    return file.open(QIODevice::ReadOnly) ? file.readAll().count('\n') : 0;
}

// The window's item with this objectName. What a Repeater, ListView or Loader
// makes isn't a QObject child of the window, so findChild never finds it; walk
// the items instead. Popups aren't items: find those with findChild.
QQuickItem *item(QQuickItem *from, const QString &name) {
    for (auto *child : from->childItems()) {
        if (child->objectName() == name)
            return child;
        if (auto *found = item(child, name))
            return found;
    }
    return nullptr;
}

// A hyprctl that answers with response.json beside it and counts its calls.
QString fakeHyprctl(const QString &directory) {
    const QString command = directory + "/hyprctl";
    write(command, "#!/bin/bash\necho >> '" + directory.toUtf8() + "/calls'\ncat '" + directory.toUtf8()
                       + "/response.json'\n");
    QFile::setPermissions(command, QFile::ReadOwner | QFile::WriteOwner | QFile::ExeOwner);
    return command;
}

QJsonObject readCatalog(const QString &path) {
    QFile file(path);
    return file.open(QIODevice::ReadOnly) ? QJsonDocument::fromJson(file.readAll()).object() : QJsonObject();
}

// The placeholders in a text, sorted: %1 to %99, and the count (%n, %Ln).
QStringList placeholders(const QString &text) {
    static const QRegularExpression placeholder("%L?(?:[1-9][0-9]?|n)");
    QStringList found;
    for (auto it = placeholder.globalMatch(text); it.hasNext();)
        found << it.next().captured();
    found.sort();
    return found;
}

// Every text the sources hand to qsTr() or tr(), and whether a call passes it
// a count. It walks the code a token at a time, so a string never hides a
// comment or the other way round, C++'s adjacent literals join, and QML's
// single quotes count. A text that isn't a literal can't be in a catalog.
QMap<QString, bool> translatables(const QString &folder, QStringList *problems) {
    QMap<QString, bool> found;
    for (const QFileInfo &info : QDir(folder).entryInfoList({"*.qml", "*.js", "*.cpp", "*.h"}, QDir::Files)) {
        QFile file(info.filePath());
        if (!file.open(QIODevice::ReadOnly))
            continue;
        const QString code = QString::fromUtf8(file.readAll());
        qsizetype i = 0;
        auto literal = [&](QString *text) {
            const QChar quote = code[i++];
            for (; i < code.size() && code[i] != quote; ++i) {
                if (code[i] == '\\' && i + 1 < code.size()) {
                    const QChar escaped = code[++i];
                    const int digits = escaped == 'u' ? 4 : escaped == 'x' ? 2 : 0;
                    bool hex = false;
                    const ushort unit = code.mid(i + 1, digits).toUShort(&hex, 16);
                    if (digits && hex) {
                        *text += QChar(unit);
                        i += digits;
                    } else {
                        *text += escaped == 'n' ? QChar('\n') : escaped == 't' ? QChar('\t') : escaped;
                    }
                } else {
                    *text += code[i];
                }
            }
            ++i;
        };
        auto skipSpace = [&] {
            while (i < code.size() && code[i].isSpace())
                ++i;
        };
        while (i < code.size()) {
            const QChar c = code[i];
            if (code.mid(i, 2) == "//") {
                i = code.indexOf('\n', i);
                if (i < 0)
                    break;
            } else if (code.mid(i, 2) == "/*") {
                i = code.indexOf("*/", i + 2);
                if (i < 0)
                    break;
                i += 2;
            } else if (c == '"' || c == '\'') {
                QString skipped;
                literal(&skipped);
            } else if (c.isLetter() || c == '_') {
                const qsizetype start = i;
                while (i < code.size() && (code[i].isLetterOrNumber() || code[i] == '_'))
                    ++i;
                const QString word = code.mid(start, i - start);
                skipSpace();
                if ((word != "qsTr" && word != "tr") || i >= code.size() || code[i] != '(')
                    continue;
                ++i;
                skipSpace();
                if (i >= code.size() || (code[i] != '"' && code[i] != '\'')) {
                    *problems << info.fileName() + ": not a literal: " + code.mid(start, 40);
                    continue;
                }
                QString text;
                do {
                    literal(&text);
                    skipSpace();
                } while (i < code.size() && code[i] == '"');
                // The arguments after the text, to the call's closing parenthesis.
                int depth = 0, commas = 0;
                while (i < code.size()) {
                    const QChar d = code[i];
                    if (d == '"' || d == '\'') {
                        QString skipped;
                        literal(&skipped);
                        continue;
                    }
                    if (d == '(' || d == '[' || d == '{')
                        ++depth;
                    else if ((d == ')' || d == ']' || d == '}') && depth-- == 0)
                        break;
                    else if (d == ',' && depth == 0)
                        ++commas;
                    ++i;
                }
                found[text] = found.value(text) || commas >= 2;
            } else {
                ++i;
            }
        }
    }
    return found;
}

} // namespace

class renCalTests : public QObject {
    Q_OBJECT

private slots:
    void initTestCase() { QQuickStyle::setStyle("Material"); }

    void backendCreatesListsSearchesAndDeletesEvents() {
        QTemporaryDir dir;
        const QString calData = dir.filePath("calendars");
        QVERIFY(QDir().mkpath(calData));
        const QString caldirCfg = dir.filePath("caldir.toml");
        QVERIFY(write(caldirCfg, QString("calendar_dir = \"%1\"\ntime_format = \"24h\"\n").arg(calData).toUtf8()));
        const QString rencalCfg = dir.filePath("rencal.toml");

        Backend backend(caldirCfg, rencalCfg);
        backend.waitForIdle();
        QCOMPARE(backend.calendarCount(), 0);

        backend.createLocalCalendar("Personal", "#33b679");
        QTRY_COMPARE(backend.calendarCount(), 1);
        backend.waitForIdle();

        const QString todayIso = QDate::currentDate().toString(Qt::ISODate);
        backend.createEvent(QVariantMap{
            {"calendarSlug", "personal"},
            {"summary", "Standup"},
            {"description", "Daily sync"},
            {"location", "Room A"},
            {"isAllDay", false},
            {"startDate", todayIso},
            {"endDate", todayIso},
            {"startMinutes", 9 * 60},
            {"endMinutes", 9 * 60 + 30},
        });
        QTRY_COMPARE(backend.totalEventsLoaded(), 1);
        backend.waitForIdle();

        backend.search("standup");
        auto *searchModel = qobject_cast<QAbstractItemModel *>(backend.searchModel());
        QVERIFY(searchModel);
        QTRY_COMPARE(searchModel->rowCount(), 1);

        const QString evKey = searchModel->data(searchModel->index(0, 0), SearchModel::EventKeyRole).toString();
        backend.selectEvent(evKey);
        QCOMPARE(backend.selectedEvent().value("summary").toString(), QString("Standup"));

        const QString evId = backend.selectedEvent().value("id").toString();
        backend.deleteEvent("personal", evId);
        QTRY_COMPARE(backend.totalEventsLoaded(), 0);
        backend.waitForIdle();
    }

    void backendReschedulesAndResizesEvents() {
        QTemporaryDir dir;
        const QString calData = dir.filePath("calendars");
        QVERIFY(QDir().mkpath(calData));
        const QString caldirCfg = dir.filePath("caldir.toml");
        QVERIFY(write(caldirCfg, QString("calendar_dir = \"%1\"\ntime_format = \"24h\"\n").arg(calData).toUtf8()));
        const QString rencalCfg = dir.filePath("rencal.toml");

        Backend backend(caldirCfg, rencalCfg);
        backend.waitForIdle();
        backend.createLocalCalendar("Work", "#039be5");
        QTRY_COMPARE(backend.calendarCount(), 1);
        backend.waitForIdle();

        const QDate today = QDate::currentDate();
        const QString todayIso = today.toString(Qt::ISODate);
        const QString tomorrowIso = today.addDays(1).toString(Qt::ISODate);
        const QString dayAfterIso = today.addDays(2).toString(Qt::ISODate);

        backend.createEvent(QVariantMap{
            {"calendarSlug", "work"},
            {"summary", "Design Review"},
            {"isAllDay", false},
            {"startDate", todayIso},
            {"endDate", todayIso},
            {"startMinutes", 9 * 60},
            {"endMinutes", 10 * 60},
        });
        QTRY_COMPARE(backend.totalEventsLoaded(), 1);
        backend.waitForIdle();

        backend.search("Design Review");
        auto *searchModel = qobject_cast<QAbstractItemModel *>(backend.searchModel());
        QVERIFY(searchModel);
        QTRY_COMPARE(searchModel->rowCount(), 1);
        const QString evKey = searchModel->data(searchModel->index(0, 0), SearchModel::EventKeyRole).toString();
        backend.selectEvent(evKey);

        // Week-view style reschedule: move to tomorrow 14:15 (preserving 60m duration).
        backend.rescheduleEvent(evKey, tomorrowIso, 14 * 60 + 15, false);
        QCOMPARE(backend.selectedEvent().value("startDate").toString(), tomorrowIso);
        QCOMPARE(backend.selectedEvent().value("startMinutes").toInt(), 14 * 60 + 15);
        QCOMPARE(backend.selectedEvent().value("endMinutes").toInt(), 15 * 60 + 15);
        backend.waitForIdle();

        // Reload from disk to confirm persistence.
        backend.reload();
        backend.waitForIdle();
        QTRY_COMPARE(backend.totalEventsLoaded(), 1);
        QCOMPARE(backend.selectedEvent().value("startDate").toString(), tomorrowIso);
        QCOMPARE(backend.selectedEvent().value("startMinutes").toInt(), 14 * 60 + 15);

        // Month-view style reschedule (preserveTime = true): move to dayAfter, keep 14:15-15:15.
        backend.rescheduleEvent(evKey, dayAfterIso, 0, true);
        QCOMPARE(backend.selectedEvent().value("startDate").toString(), dayAfterIso);
        QCOMPARE(backend.selectedEvent().value("startMinutes").toInt(), 14 * 60 + 15);
        QCOMPARE(backend.selectedEvent().value("endMinutes").toInt(), 15 * 60 + 15);
        backend.waitForIdle();

        // Resize top + bottom edges to 13:30 - 16:00.
        backend.resizeEvent(evKey, 13 * 60 + 30, 16 * 60);
        QCOMPARE(backend.selectedEvent().value("startMinutes").toInt(), 13 * 60 + 30);
        QCOMPARE(backend.selectedEvent().value("endMinutes").toInt(), 16 * 60);
        backend.waitForIdle();

        // Minimum 15-min duration clamp.
        backend.resizeEvent(evKey, 15 * 60, 15 * 60 + 5);
        QCOMPARE(backend.selectedEvent().value("startMinutes").toInt(), 15 * 60);
        QCOMPARE(backend.selectedEvent().value("endMinutes").toInt(), 15 * 60 + 15);
        backend.waitForIdle();
    }

    void monthWeekModelInfiniteScrollAndHeader() {
        QTemporaryDir dir;
        const QString calData = dir.filePath("calendars");
        QVERIFY(QDir().mkpath(calData));
        const QString caldirCfg = dir.filePath("caldir.toml");
        QVERIFY(write(caldirCfg, QString("calendar_dir = \"%1\"\ntime_format = \"24h\"\n").arg(calData).toUtf8()));
        const QString rencalCfg = dir.filePath("rencal.toml");

        Backend backend(caldirCfg, rencalCfg);
        backend.waitForIdle();

        auto *mwModel = qobject_cast<QAbstractItemModel *>(backend.monthWeekModel());
        QVERIFY(mwModel);
        QCOMPARE(mwModel->rowCount(), MonthWeekModel::kTotalWeeks);

        const QDate today = QDate::currentDate();
        const QString todayIso = today.toString(Qt::ISODate);
        const int row = backend.monthWeekRowForDate(todayIso);
        QVERIFY(row >= 0 && row < MonthWeekModel::kTotalWeeks);

        bool foundTodayInRow = false;
        for (int col = 0; col < 7; ++col) {
            if (backend.monthWeekDateKey(row, col) == todayIso)
                foundTodayInRow = true;
        }
        QVERIFY(foundTodayInRow);

        QSignalSpy resetSpy(mwModel, &QAbstractItemModel::modelReset);
        backend.setViewMode(Backend::MonthView);
        backend.onMonthScrollChanged("2027-02-15");
        backend.waitForIdle();
        QVERIFY(backend.headerTitle().contains("2027"));
        QCOMPARE(resetSpy.count(), 0);
    }

    void weekModelCascadingOverlapLayout() {
        const QDate day(2026, 12, 14);
        auto makeEv = [&](const QString &key, int startMin, int endMin, const QString &rsvp = {}) {
            EventItem e;
            e.key = key;
            e.summary = key;
            e.startDate = day;
            e.endDate = day;
            e.startMinutes = startMin;
            e.endMinutes = endMin;
            e.color = "#33b679";
            e.rsvp = rsvp;
            return e;
        };

        // Case 1: Event starting >=30m later nests indented on top of earlier event.
        WeekModel model;
        model.rebuild(day, true, true, {
            makeEv("base", 9 * 60, 11 * 60),
            makeEv("nested", 10 * 60 + 30, 11 * 60 + 30, "declined"),
        });
        QCOMPARE(model.rowCount(), 1);
        const QVariantList timed = model.data(model.index(0), WeekModel::TimedEventsRole).toList();
        QCOMPARE(timed.size(), 2);
        const QVariantMap first = timed[0].toMap();
        const QVariantMap second = timed[1].toMap();
        QCOMPARE(first.value("key").toString(), QString("base"));
        QCOMPARE(second.value("key").toString(), QString("nested"));
        QVERIFY(std::abs(first.value("leftFrac").toDouble() - 0.0) < 1e-4);
        QVERIFY(std::abs(first.value("widthFrac").toDouble() - 1.0) < 1e-4);
        QVERIFY(std::abs(second.value("leftFrac").toDouble() - 0.1) < 1e-4);
        QVERIFY(std::abs(second.value("widthFrac").toDouble() - 0.9) < 1e-4);
        QCOMPARE(second.value("rsvp").toString(), QString("declined"));

        // Case 2: Events starting together share columns side by side with 40% neighbour overlap.
        model.rebuild(day, true, true, {
            makeEv("left", 18 * 60, 19 * 60),
            makeEv("right", 18 * 60, 19 * 60),
        });
        const QVariantList pair = model.data(model.index(0), WeekModel::TimedEventsRole).toList();
        QCOMPARE(pair.size(), 2);
        QVERIFY(std::abs(pair[0].toMap().value("leftFrac").toDouble() - 0.0) < 1e-4);
        QVERIFY(std::abs(pair[0].toMap().value("coveredFrac").toDouble() - 0.2) < 1e-4);
        QVERIFY(std::abs(pair[0].toMap().value("widthFrac").toDouble() - 0.7) < 1e-4);
        QVERIFY(std::abs(pair[1].toMap().value("leftFrac").toDouble() - 0.5) < 1e-4);
        QVERIFY(std::abs(pair[1].toMap().value("widthFrac").toDouble() - 0.5) < 1e-4);
    }

    void themeFallsBack() {
        QTemporaryDir dir;
        Theme theme(dir.path());
        QCOMPARE(theme.accent(), QColor("#FFD60A"));
        QCOMPARE(theme.accentForeground(), QColor("black"));
        QVERIFY(!theme.light());
        QCOMPARE(theme.radius(), 0);
    }

    void themeReadsThePalette() {
        QTemporaryDir dir;
        QVERIFY(QDir(dir.path()).mkpath("theme"));
        QVERIFY(write(dir.path() + "/theme/colors.toml", "mode = \"light\"\n"
                                                         "theme_type = \"dark\"\n"
                                                         "accent = \"#112233\"\n"
                                                         "bg = #fafafa # paper\n"
                                                         "foreground = '#202020'\n"
                                                         "color1 = \"#aa0000\"\n"));

        Theme theme(dir.path());
        QCOMPARE(theme.accent(), QColor("#112233"));
        QCOMPARE(theme.accentForeground(), QColor("white"));
        QCOMPARE(theme.background(), QColor("#fafafa"));
        QCOMPARE(theme.foreground(), QColor("#202020"));
        QCOMPARE(theme.colors().value("red").value<QColor>(), QColor("#aa0000"));
        QVERIFY(theme.light());
    }

    void themeAsksHyprlandAgainOnlyWhenItReloads() {
        // The fake Hyprland lives outside the theme directory, whose changes
        // the Theme also follows.
        QTemporaryDir dir, hypr;
        const QString command = fakeHyprctl(hypr.path());
        QVERIFY(write(hypr.filePath("response.json"), "{\"int\":4}"));
        QLocalServer events;
        QVERIFY(events.listen(hypr.filePath("events.sock")));

        // Once on start, and once more when the event socket connects.
        Theme theme(dir.path(), nullptr, command, events.fullServerName());
        QTRY_VERIFY(events.hasPendingConnections());
        QLocalSocket *hyprland = events.nextPendingConnection();
        QTRY_COMPARE(lines(hypr.filePath("calls")), 2);
        QTRY_COMPARE(theme.radius(), 4);

        QVERIFY(write(hypr.filePath("response.json"), "{\"int\":10}"));
        QTest::qWait(300);
        QCOMPARE(lines(hypr.filePath("calls")), 2);
        // Events arrive in pieces; only a whole configreloaded line counts.
        hyprland->write("activewindow>>kitty,~\nconfigrel");
        hyprland->flush();
        QTest::qWait(100);
        QCOMPARE(lines(hypr.filePath("calls")), 2);
        hyprland->write("oaded>>\n");
        QTRY_COMPARE(theme.radius(), 10);
        QCOMPARE(lines(hypr.filePath("calls")), 3);
    }

    void themeReachesHyprlandOnceItListens() {
        QTemporaryDir dir, hypr;
        const QString command = fakeHyprctl(hypr.path());
        QVERIFY(write(hypr.filePath("response.json"), "{\"int\":4}"));
        Theme theme(dir.path(), nullptr, command, hypr.filePath("events.sock"));
        QTRY_COMPARE(theme.radius(), 4);

        QVERIFY(write(hypr.filePath("response.json"), "{\"int\":8}"));
        QLocalServer events;
        QVERIFY(events.listen(hypr.filePath("events.sock")));
        QTRY_VERIFY_WITH_TIMEOUT(events.hasPendingConnections(), 5000);
        QTRY_COMPARE(theme.radius(), 8);
    }

    void translatorFallsBackToEnglish() {
        QTemporaryDir dir;
        Translator translator(dir.path() + "/language", dir.path());
        QCOMPARE(translator.language(), QString("en"));
        QVERIFY(translator.translate("Main", "Save").isNull());
    }

    void translatorFollowsTheLanguageFile() {
        QTemporaryDir dir;
        QVERIFY(write(dir.path() + "/language", "pt-BR\n"));
        QVERIFY(write(dir.path() + "/pt.json", R"({"Save": "Guardar", "Open": "Abrir"})"));
        QVERIFY(write(dir.path() + "/pt-BR.json", R"({"Save": "Salvar"})"));

        Translator translator(dir.path() + "/language", dir.path());
        QCOMPARE(translator.language(), QString("pt-BR"));
        QCOMPARE(translator.translate("Main", "Save"), QString("Salvar"));
        QCOMPARE(translator.translate("Main", "Open"), QString("Abrir"));
        QVERIFY(translator.translate("Main", "Quit").isNull());
    }

    void translatorSeesAFirstPick() {
        // Before the first pick there is no ~/.config/omarchy to watch.
        QTemporaryDir dir;
        QVERIFY(write(dir.path() + "/da.json", R"({"Save": "Gem"})"));
        Translator translator(dir.path() + "/omarchy/language", dir.path());
        QVERIFY(QDir(dir.path()).mkpath("omarchy"));
        QVERIFY(write(dir.path() + "/omarchy/language", "da\n"));
        QTRY_COMPARE(translator.translate("Main", "Save"), QString("Gem"));
    }

    void translatorPicksPluralForms() {
        QTemporaryDir dir;
        QVERIFY(write(dir.path() + "/language", "ru\n"));
        QVERIFY(write(dir.path() + "/en.json", R"({"%n clips": {"one": "%n clip", "other": "%n clips"},
                                                   "%n files": {"one": "%n file", "other": "%n files"}})"));
        QVERIFY(write(dir.path() + "/ru.json", R"({"%n clips": {"one": "%n клип", "few": "%n клипа", "many": "%n клипов", "other": "%n клипа"}})"));

        Translator translator(dir.path() + "/language", dir.path());
        QCOMPARE(translator.translate("Main", "%n clips", nullptr, 21), QString("%n клип"));
        QCOMPARE(translator.translate("Main", "%n clips", nullptr, 22), QString("%n клипа"));
        QCOMPARE(translator.translate("Main", "%n clips", nullptr, 25), QString("%n клипов"));
        // An untranslated counted string falls back to English, with English rules.
        QCOMPARE(translator.translate("Main", "%n files", nullptr, 21), QString("%n files"));
    }

    void englishCatalogListsEveryString() {
        // en.json is what translators work from: every text the sources
        // translate is in it, as itself or, when counted, as its English
        // plural forms, and nothing else is.
        const QString sources = QFileInfo(QFINDTESTDATA("../src/Main.qml")).absolutePath();
        QStringList problems;
        const QMap<QString, bool> used = translatables(sources, &problems);
        const QJsonObject english = readCatalog(sources + "/i18n/en.json");
        for (auto it = used.begin(); it != used.end(); ++it) {
            const QJsonValue value = english.value(it.key());
            if (value.isUndefined())
                problems << "missing from en.json: " + it.key();
            else if (it.value() && (value.toObject().keys() != QStringList{"one", "other"}
                                    || value.toObject().value("other").toString() != it.key()))
                problems << "counted, so needs its one and other forms: " + it.key();
            else if (!it.value() && value.toString() != it.key())
                problems << "should be itself: " + it.key();
        }
        for (const QString &key : english.keys())
            if (!used.contains(key))
                problems << "in en.json but no source translates it: " + key;
        QVERIFY2(problems.isEmpty(), qPrintable(problems.join('\n')));
    }

    void catalogsMatchTheEnglishOne() {
        // A catalog may lack a string (it shows in English meanwhile), but what
        // it has translates something in en.json, with the same placeholders,
        // and a counted string has every form its language uses.
        const QString folder = QFileInfo(QFINDTESTDATA("../src/i18n/en.json")).absolutePath();
        const QJsonObject english = readCatalog(folder + "/en.json");
        QStringList problems;
        for (const QFileInfo &file : QDir(folder).entryInfoList({"*.json"}, QDir::Files)) {
            const QString code = file.completeBaseName();
            const QJsonObject catalog = readCatalog(file.filePath());
            if (catalog.isEmpty())
                problems << code + ": not a JSON object, or empty";
            // Some languages reach a form only at a million ("many" in French).
            QSet<QString> categories{"other", Translator::pluralCategory(code, 1000000)};
            for (long long n = 0; n <= 1000; ++n)
                categories << Translator::pluralCategory(code, n);
            for (auto it = catalog.begin(); it != catalog.end(); ++it) {
                const QString where = code + ": " + it.key() + ": ";
                const QJsonValue source = english.value(it.key());
                if (source.isUndefined()) {
                    problems << where + "not in en.json";
                } else if (source.isString()) {
                    if (!it.value().isString() || it.value().toString().isEmpty())
                        problems << where + "needs a translation";
                    else if (placeholders(it.value().toString()) != placeholders(it.key()))
                        problems << where + "has other placeholders than the English";
                } else {
                    const QJsonObject forms = it.value().toObject();
                    const QStringList wanted = placeholders(source.toObject().value("other").toString());
                    for (const QString &category : categories)
                        if (forms.value(category).toString().isEmpty())
                            problems << where + "needs its " + category + " form";
                    // A form other than "other" may say its number in words.
                    for (auto form = forms.begin(); form != forms.end(); ++form) {
                        const QStringList has = placeholders(form.value().toString());
                        QStringList needed = wanted;
                        if (form.key() != "other")
                            needed.removeIf([&](const QString &p) { return p.endsWith('n') && !has.contains(p); });
                        if (has != needed)
                            problems << where + form.key() + " has other placeholders than the English";
                    }
                }
            }
        }
        QVERIFY2(problems.isEmpty(), qPrintable(problems.join('\n')));
    }

    void windowLoadsAndAnswersTheKeyboard() {
        // A temp language, theme, and caldir so the test never touches user data.
        QTemporaryDir dir;
        const QString calData = dir.filePath("calendars");
        QVERIFY(QDir().mkpath(calData));
        const QString caldirCfg = dir.filePath("caldir.toml");
        QVERIFY(write(caldirCfg, QString("calendar_dir = \"%1\"\ntime_format = \"24h\"\n").arg(calData).toUtf8()));
        const QString rencalCfg = dir.filePath("rencal.toml");

        Translator translator(dir.path() + "/language");
        QCoreApplication::installTranslator(&translator);
        Theme theme(dir.path());
        Backend backend(caldirCfg, rencalCfg);
        backend.waitForIdle();

        QQmlApplicationEngine engine;
        QStringList warnings;
        connect(&engine, &QQmlEngine::warnings, this, [&](const QList<QQmlError> &errors) {
            for (const auto &error : errors)
                warnings << error.toString();
        });
        engine.rootContext()->setContextProperty("translator", &translator);
        engine.rootContext()->setContextProperty("theme", &theme);
        engine.rootContext()->setContextProperty("backend", &backend);
        engine.load(QUrl("qrc:/Main.qml"));
        QVERIFY(!engine.rootObjects().isEmpty());
        auto *window = qobject_cast<QQuickWindow *>(engine.rootObjects().first());
        QVERIFY(window);
        QVERIFY(QTest::qWaitForWindowExposed(window));
        window->requestActivate();
        QVERIFY(QTest::qWaitForWindowActive(window));

        // Defaults to Week view, and switches Month -> Week -> Day via keyboard shortcuts.
        QCOMPARE(backend.viewMode(), static_cast<int>(Backend::WeekView));
        QTest::keyClick(window, Qt::Key_M);
        QCOMPARE(backend.viewMode(), static_cast<int>(Backend::MonthView));
        QTest::keyClick(window, Qt::Key_W);
        QCOMPARE(backend.viewMode(), static_cast<int>(Backend::WeekView));
        QTest::keyClick(window, Qt::Key_D);
        QCOMPARE(backend.viewMode(), static_cast<int>(Backend::DayView));

        // Toggle sidebar with Ctrl+B.
        QVERIFY(backend.sidebarVisible());
        QTest::keyClick(window, Qt::Key_B, Qt::ControlModifier);
        QVERIFY(!backend.sidebarVisible());
        QTest::keyClick(window, Qt::Key_B, Qt::ControlModifier);
        QVERIFY(backend.sidebarVisible());

        // New event button uses crisp foreground icon color on dark secondary button.
        auto *button = item(window->contentItem(), "newEventButton");
        QVERIFY(button);
        QCOMPARE(button->property("contentItem").value<QQuickItem *>()->property("color").value<QColor>(),
                 theme.foreground());

        // Help overlay opens with ? and closes with Escape.
        auto *help = window->findChild<QObject *>("help");
        QVERIFY(help);
        QTest::keyClick(window, '?');
        QTRY_VERIFY(help->property("opened").toBool());
        QTest::keyClick(window, Qt::Key_Escape);
        QTRY_VERIFY(!help->property("visible").toBool());

        // Skeleton overlays exist and are hidden after initial load completes.
        QVERIFY(!backend.initialLoading());
        auto *agendaSkel = item(window->contentItem(), "agendaSkeleton");
        auto *weekSkel = item(window->contentItem(), "weekSkeleton");
        auto *monthSkel = item(window->contentItem(), "monthSkeleton");
        QVERIFY(agendaSkel);
        QVERIFY(weekSkel);
        QVERIFY(monthSkel);
        QTRY_VERIFY(!agendaSkel->isVisible());
        QTRY_VERIFY(!weekSkel->isVisible());
        QTRY_VERIFY(!monthSkel->isVisible());

        QVERIFY2(warnings.isEmpty(), qPrintable(warnings.join('\n')));
        QCoreApplication::removeTranslator(&translator);
    }

    void backendInitialChromeAndLoadingTransition() {
        QTemporaryDir dir;
        const QString calData = dir.filePath("calendars");
        QVERIFY(QDir().mkpath(calData));
        const QString caldirCfg = dir.filePath("caldir.toml");
        QVERIFY(write(caldirCfg, QString("calendar_dir = \"%1\"\ntime_format = \"24h\"\n").arg(calData).toUtf8()));
        const QString rencalCfg = dir.filePath("rencal.toml");

        Backend backend(caldirCfg, rencalCfg);
        // Frame 0: grid chrome is already populated before async loading completes.
        auto *weekModel = qobject_cast<QAbstractItemModel *>(backend.weekModel());
        auto *monthModel = qobject_cast<QAbstractItemModel *>(backend.monthModel());
        QVERIFY(weekModel);
        QVERIFY(monthModel);
        QCOMPARE(weekModel->rowCount(), 7);
        QCOMPARE(monthModel->rowCount(), 42);
        QVERIFY(backend.initialLoading());

        backend.waitForIdle();
        QTRY_VERIFY(!backend.initialLoading());
    }

    void weekAndDayHorizontalWheelNavigates() {
        QTemporaryDir dir;
        const QString calData = dir.filePath("calendars");
        QVERIFY(QDir().mkpath(calData));
        const QString caldirCfg = dir.filePath("caldir.toml");
        QVERIFY(write(caldirCfg, QString("calendar_dir = \"%1\"\ntime_format = \"24h\"\n").arg(calData).toUtf8()));
        const QString rencalCfg = dir.filePath("rencal.toml");

        Translator translator(dir.path() + "/language");
        QCoreApplication::installTranslator(&translator);
        Theme theme(dir.path());
        Backend backend(caldirCfg, rencalCfg);
        backend.waitForIdle();

        QQmlApplicationEngine engine;
        engine.rootContext()->setContextProperty("translator", &translator);
        engine.rootContext()->setContextProperty("theme", &theme);
        engine.rootContext()->setContextProperty("backend", &backend);
        engine.load(QUrl("qrc:/Main.qml"));
        QVERIFY(!engine.rootObjects().isEmpty());
        auto *window = qobject_cast<QQuickWindow *>(engine.rootObjects().first());
        QVERIFY(window);
        QVERIFY(QTest::qWaitForWindowExposed(window));

        auto *grid = item(window->contentItem(), "weekTimeGrid");
        QVERIFY(grid);
        const QPointF center = grid->mapToScene(QPointF(grid->width() / 2.0, grid->height() / 2.0));
        const QPointF globalPos = window->mapToGlobal(center);

        auto sendWheel = [&](const QPoint &pixelDelta, const QPoint &angleDelta, Qt::ScrollPhase phase) {
            QWheelEvent ev(
                center, globalPos, pixelDelta, angleDelta,
                Qt::NoButton, Qt::NoModifier, phase, false);
            QCoreApplication::sendEvent(window, &ev);
        };

        const QDate initialDate = QDate::fromString(backend.activeDateKey(), Qt::ISODate);
        QVERIFY(initialDate.isValid());
        QCOMPARE(backend.viewMode(), static_cast<int>(Backend::WeekView));

        // Vertical-dominant scroll must NOT navigate weeks.
        sendWheel(QPoint(-15, -90), QPoint(-15, -90), Qt::ScrollUpdate);
        QCOMPARE(backend.activeDateKey(), initialDate.toString(Qt::ISODate));

        // 2-finger horizontal swipe left (negative dx) moves to NEXT week (+7 days).
        sendWheel(QPoint(-35, -2), QPoint(-35, -2), Qt::ScrollBegin);
        sendWheel(QPoint(-35, -2), QPoint(-35, -2), Qt::ScrollUpdate);
        QCOMPARE(backend.activeDateKey(), initialDate.addDays(7).toString(Qt::ISODate));

        // Post-flick momentum must be ignored (no double jump).
        sendWheel(QPoint(-80, 0), QPoint(-80, 0), Qt::ScrollMomentum);
        sendWheel(QPoint(-80, 0), QPoint(-80, 0), Qt::ScrollMomentum);
        QCOMPARE(backend.activeDateKey(), initialDate.addDays(7).toString(Qt::ISODate));

        // New gesture swiping right (positive dx) returns to PREV week (-7 days).
        sendWheel(QPoint(70, 0), QPoint(70, 0), Qt::ScrollBegin);
        QCOMPARE(backend.activeDateKey(), initialDate.toString(Qt::ISODate));

        // Switch to Day view: horizontal swipe advances/rewinds by 1 day.
        backend.setViewMode(Backend::DayView);
        sendWheel(QPoint(-70, 0), QPoint(-70, 0), Qt::ScrollBegin);
        QCOMPARE(backend.activeDateKey(), initialDate.addDays(1).toString(Qt::ISODate));
        sendWheel(QPoint(70, 0), QPoint(70, 0), Qt::ScrollBegin);
        QCOMPARE(backend.activeDateKey(), initialDate.toString(Qt::ISODate));

        QCoreApplication::removeTranslator(&translator);
    }

    void backendPersistsDefaultView() {
        QTemporaryDir dir;
        const QString calData = dir.filePath("calendars");
        QVERIFY(QDir().mkpath(calData));
        const QString caldirCfg = dir.filePath("caldir.toml");
        QVERIFY(write(caldirCfg, QString("calendar_dir = \"%1\"\ntime_format = \"24h\"\n").arg(calData).toUtf8()));
        const QString rencalCfg = dir.filePath("rencal.toml");

        {
            Backend backend(caldirCfg, rencalCfg);
            backend.waitForIdle();
            QCOMPARE(backend.defaultView(), QString("week"));
            QCOMPARE(backend.viewMode(), static_cast<int>(Backend::WeekView));

            backend.setDefaultView("day");
            backend.waitForIdle();
            QCOMPARE(backend.defaultView(), QString("day"));
            QCOMPARE(backend.viewMode(), static_cast<int>(Backend::DayView));
        }

        {
            Backend reloaded(caldirCfg, rencalCfg);
            reloaded.waitForIdle();
            QCOMPARE(reloaded.defaultView(), QString("day"));
            QCOMPARE(reloaded.viewMode(), static_cast<int>(Backend::DayView));
        }
    }

    void diskCacheReconcilesExternalEditsAndDeletions() {
        QTemporaryDir dir;
        const QString calData = dir.filePath("calendars");
        QVERIFY(QDir().mkpath(calData));
        const QString caldirCfg = dir.filePath("caldir.toml");
        QVERIFY(write(caldirCfg, QString("calendar_dir = \"%1\"\ntime_format = \"24h\"\n").arg(calData).toUtf8()));
        const QString rencalCfg = dir.filePath("rencal.toml");
        const QString todayIso = QDate::currentDate().toString(Qt::ISODate);

        {
            Backend backend(caldirCfg, rencalCfg);
            backend.waitForIdle();
            backend.createLocalCalendar("Work", "#039be5");
            QTRY_COMPARE(backend.calendarCount(), 1);
            backend.waitForIdle();

            backend.createEvent(QVariantMap{
                {"calendarSlug", "work"},
                {"summary", "Alpha Sync"},
                {"isAllDay", false},
                {"startDate", todayIso},
                {"endDate", todayIso},
                {"startMinutes", 10 * 60},
                {"endMinutes", 11 * 60},
            });
            backend.waitForIdle();

            backend.createEvent(QVariantMap{
                {"calendarSlug", "work"},
                {"summary", "Beta DeleteMe"},
                {"isAllDay", false},
                {"startDate", todayIso},
                {"endDate", todayIso},
                {"startMinutes", 12 * 60},
                {"endMinutes", 13 * 60},
            });
            QTRY_COMPARE(backend.totalEventsLoaded(), 2);
            backend.waitForIdle();
        }

        // Verify persistent binary index was written next to rencal.toml.
        QVERIFY(QFile::exists(dir.filePath("rencal-index-v1.bin")));

        // Externally modify Alpha's .ics and delete Beta's .ics while app is closed.
        const QDir workDir(calData + "/work");
        const QStringList icsFiles = workDir.entryList({"*.ics"}, QDir::Files);
        QCOMPARE(icsFiles.size(), 2);
        bool editedAlpha = false;
        bool deletedBeta = false;
        for (const QString &fname : icsFiles) {
            const QString fullPath = workDir.filePath(fname);
            QFile f(fullPath);
            QVERIFY(f.open(QIODevice::ReadOnly));
            QByteArray content = f.readAll();
            f.close();
            if (content.contains("Alpha Sync")) {
                content.replace("Alpha Sync", "Alpha External Edit");
                QVERIFY(write(fullPath, content));
                editedAlpha = true;
            } else if (content.contains("Beta DeleteMe")) {
                QVERIFY(QFile::remove(fullPath));
                deletedBeta = true;
            }
        }
        QVERIFY(editedAlpha);
        QVERIFY(deletedBeta);

        // Fresh Backend starts from warm disk cache and reconciles against disk with zero drift.
        Backend reopened(caldirCfg, rencalCfg);
        reopened.waitForIdle();
        QTRY_COMPARE(reopened.totalEventsLoaded(), 1);

        reopened.search("Alpha External Edit");
        auto *searchModel = qobject_cast<QAbstractItemModel *>(reopened.searchModel());
        QVERIFY(searchModel);
        QTRY_COMPARE(searchModel->rowCount(), 1);
    }

    void backendAutoSyncsOnStartupWhenRemoteCalendarExists() {
        QTemporaryDir dir;
        const QString calData = dir.filePath("calendars");
        QVERIFY(QDir().mkpath(calData + "/remote-test/.caldir"));
        QVERIFY(write(
            calData + "/remote-test/.caldir/config.toml",
            "name = \"Remote Test\"\n[remote]\nprovider = \"nonexistent-test-provider\"\n"));
        const QString caldirCfg = dir.filePath("caldir.toml");
        QVERIFY(write(caldirCfg, QString("calendar_dir = \"%1\"\ntime_format = \"24h\"\n").arg(calData).toUtf8()));
        const QString rencalCfg = dir.filePath("rencal.toml");

        Backend backend(caldirCfg, rencalCfg);
        QSignalSpy syncSpy(&backend, &Backend::syncingChanged);
        // Startup auto-sync should kick off automatically for remote calendars and settle cleanly.
        QTRY_VERIFY(syncSpy.count() >= 2);
        QVERIFY(!backend.syncing());
        backend.waitForIdle();
    }

    void backendAutoSyncsRemoteCalendarAfterCreateEditAndDelete() {
        QTemporaryDir dir;
        const QString calData = dir.filePath("calendars");
        const QString provDir = dir.filePath("providers");
        const QString stateFile = dir.filePath("remote_state.json");
        const QString logFile = dir.filePath("rpc_log.txt");
        QVERIFY(QDir().mkpath(calData + "/work/.caldir"));
        QVERIFY(QDir().mkpath(provDir));

        // Stateful fake provider tracking remote events and logging every RPC command.
        const QString provPath = provDir + "/caldir-provider-fake";
        const QString script = QString(R"(#!/usr/bin/env python3
import json, os, sys
state_path = %1
log_path = %2
req = json.loads(sys.stdin.readline())
cmd = req["command"]
with open(log_path, "a") as lf:
    lf.write(cmd + "\n")
events = {}
if os.path.exists(state_path):
    with open(state_path) as sf:
        events = json.load(sf)

def extract_uid(ics):
    for line in ics.splitlines():
        if line.startswith("UID:"):
            return line[4:].strip()
    return "unknown"

if cmd == "list_events":
    print(json.dumps({"status": "success", "data": list(events.values())}))
elif cmd in ("create_event", "update_event"):
    ics = req["params"]["event"]
    events[extract_uid(ics)] = ics
    with open(state_path, "w") as sf:
        json.dump(events, sf)
    print(json.dumps({"status": "success", "data": ics}))
elif cmd == "delete_event":
    ics = req["params"]["event"]
    events.pop(extract_uid(ics), None)
    with open(state_path, "w") as sf:
        json.dump(events, sf)
    print(json.dumps({"status": "success", "data": None}))
else:
    print(json.dumps({"status": "error", "error": "unknown: " + cmd}))
)").arg(QString("\"%1\"").arg(stateFile), QString("\"%1\"").arg(logFile));
        QVERIFY(write(provPath, script.toUtf8()));
        QFile::setPermissions(provPath, QFile::ReadOwner | QFile::WriteOwner | QFile::ExeOwner);

        QVERIFY(write(
            calData + "/work/.caldir/config.toml",
            "name = \"Work\"\n[remote]\nprovider = \"fake\"\nfake_id = \"work\"\n"));
        const QString caldirCfg = dir.filePath("caldir.toml");
        QVERIFY(write(caldirCfg, QString("calendar_dir = \"%1\"\ntime_format = \"24h\"\n").arg(calData).toUtf8()));
        const QString rencalCfg = dir.filePath("rencal.toml");

        auto readLog = [&]() {
            QFile f(logFile);
            return f.open(QIODevice::ReadOnly) ? QString::fromUtf8(f.readAll()) : QString();
        };

        Backend backend(caldirCfg, rencalCfg, provDir);
        backend.setAutoSyncDelaysForTesting(80, 400);
        QSignalSpy syncSpy(&backend, &Backend::syncingChanged);
        // Wait for startup auto-sync to complete.
        QTRY_VERIFY(syncSpy.count() >= 2);
        QTRY_VERIFY(!backend.syncing());
        backend.waitForIdle();

        const QString todayIso = QDate::currentDate().toString(Qt::ISODate);

        // 1. Create event -> auto-sync pushes create_event to remote.
        backend.createEvent(QVariantMap{
            {"calendarSlug", "work"},
            {"summary", "Remote Standup"},
            {"isAllDay", false},
            {"startDate", todayIso},
            {"endDate", todayIso},
            {"startMinutes", 10 * 60},
            {"endMinutes", 11 * 60},
        });
        QTRY_VERIFY_WITH_TIMEOUT(readLog().contains("create_event"), 5000);
        QTRY_VERIFY(!backend.syncing());
        backend.waitForIdle();

        backend.search("Remote Standup");
        auto *searchModel = qobject_cast<QAbstractItemModel *>(backend.searchModel());
        QVERIFY(searchModel);
        QTRY_COMPARE(searchModel->rowCount(), 1);
        const QString evKey = searchModel->data(searchModel->index(0, 0), SearchModel::EventKeyRole).toString();
        backend.selectEvent(evKey);
        const QString evId = backend.selectedEvent().value("id").toString();

        // 2. Edit event -> auto-sync pushes update_event to remote.
        backend.updateEvent(QVariantMap{
            {"id", evId},
            {"calendarSlug", "work"},
            {"summary", "Remote Standup Edited"},
            {"isAllDay", false},
            {"startDate", todayIso},
            {"endDate", todayIso},
            {"startMinutes", 11 * 60},
            {"endMinutes", 12 * 60},
        });
        QTRY_VERIFY_WITH_TIMEOUT(readLog().contains("update_event"), 5000);
        QTRY_VERIFY(!backend.syncing());
        backend.waitForIdle();

        // 3. Delete event -> auto-sync pushes delete_event to remote.
        backend.deleteEvent("work", evId);
        QTRY_VERIFY_WITH_TIMEOUT(readLog().contains("delete_event"), 5000);
        QTRY_VERIFY(!backend.syncing());
        backend.waitForIdle();
    }

    void backendBatchesRapidMutationsFlushesOnBlurAndSkipsNoopRsvp() {
        QTemporaryDir dir;
        const QString calData = dir.filePath("calendars");
        const QString provDir = dir.filePath("providers");
        const QString stateFile = dir.filePath("remote_state.json");
        const QString logFile = dir.filePath("rpc_log.txt");
        QVERIFY(QDir().mkpath(calData + "/work/.caldir"));
        QVERIFY(QDir().mkpath(provDir));

        const QString provPath = provDir + "/caldir-provider-fake";
        const QString script = QString(R"(#!/usr/bin/env python3
import json, os, sys
state_path = %1
log_path = %2
req = json.loads(sys.stdin.readline())
cmd = req["command"]
with open(log_path, "a") as lf:
    lf.write(cmd + "\n")
events = {}
if os.path.exists(state_path):
    with open(state_path) as sf:
        events = json.load(sf)

def extract_uid(ics):
    for line in ics.splitlines():
        if line.startswith("UID:"):
            return line[4:].strip()
    return "unknown"

if cmd == "list_events":
    print(json.dumps({"status": "success", "data": list(events.values())}))
elif cmd in ("create_event", "update_event"):
    ics = req["params"]["event"]
    events[extract_uid(ics)] = ics
    with open(state_path, "w") as sf:
        json.dump(events, sf)
    print(json.dumps({"status": "success", "data": ics}))
elif cmd == "delete_event":
    ics = req["params"]["event"]
    events.pop(extract_uid(ics), None)
    with open(state_path, "w") as sf:
        json.dump(events, sf)
    print(json.dumps({"status": "success", "data": None}))
else:
    print(json.dumps({"status": "error", "error": "unknown: " + cmd}))
)").arg(QString("\"%1\"").arg(stateFile), QString("\"%1\"").arg(logFile));
        QVERIFY(write(provPath, script.toUtf8()));
        QFile::setPermissions(provPath, QFile::ReadOwner | QFile::WriteOwner | QFile::ExeOwner);

        QVERIFY(write(
            calData + "/work/.caldir/config.toml",
            "name = \"Work\"\n[remote]\nprovider = \"fake\"\nfake_account = \"me@example.com\"\nfake_id = \"work\"\n"));
        const QString caldirCfg = dir.filePath("caldir.toml");
        QVERIFY(write(caldirCfg, QString("calendar_dir = \"%1\"\ntime_format = \"24h\"\n").arg(calData).toUtf8()));
        const QString rencalCfg = dir.filePath("rencal.toml");

        auto countCmd = [&](const QString &name) {
            QFile f(logFile);
            if (!f.open(QIODevice::ReadOnly))
                return 0;
            int n = 0;
            const QStringList lines = QString::fromUtf8(f.readAll()).split('\n', Qt::SkipEmptyParts);
            for (const QString &l : lines) {
                if (l == name)
                    ++n;
            }
            return n;
        };

        Backend backend(caldirCfg, rencalCfg, provDir);
        backend.setAutoSyncDelaysForTesting(350, 1200);
        QSignalSpy syncSpy(&backend, &Backend::syncingChanged);
        QTRY_VERIFY(syncSpy.count() >= 2);
        QTRY_VERIFY(!backend.syncing());
        backend.waitForIdle();

        const int baselineLists = countCmd("list_events");
        const QString todayIso = QDate::currentDate().toString(Qt::ISODate);

        // 1. Fire 3 rapid creates within the debounce window -> batched into a single sync run.
        for (int i = 0; i < 3; ++i) {
            backend.createEvent(QVariantMap{
                {"calendarSlug", "work"},
                {"summary", QString("Batch %1").arg(i)},
                {"isAllDay", false},
                {"startDate", todayIso},
                {"endDate", todayIso},
                {"startMinutes", (9 + i) * 60},
                {"endMinutes", (10 + i) * 60},
                {"attendees", QVariantList{"me@example.com"}},
            });
            QTest::qWait(40);
        }
        QTRY_VERIFY(backend.syncPending());
        QTRY_COMPARE_WITH_TIMEOUT(countCmd("create_event"), 3, 5000);
        QTRY_VERIFY(!backend.syncing());
        QVERIFY(!backend.syncPending());
        QCOMPARE(countCmd("list_events"), baselineLists + 1);
        backend.waitForIdle();

        // 2. Long debounce flushes immediately when window is deactivated (Alt+Tab away).
        backend.setAutoSyncDelaysForTesting(10000, 30000);
        backend.createEvent(QVariantMap{
            {"calendarSlug", "work"},
            {"summary", "Blur Flush"},
            {"isAllDay", false},
            {"startDate", todayIso},
            {"endDate", todayIso},
            {"startMinutes", 14 * 60},
            {"endMinutes", 15 * 60},
        });
        QTRY_VERIFY(backend.syncPending());
        QVERIFY(!backend.syncing());
        backend.onWindowDeactivated();
        QTRY_COMPARE_WITH_TIMEOUT(countCmd("create_event"), 4, 5000);
        QTRY_VERIFY(!backend.syncing());
        QVERIFY(!backend.syncPending());
        backend.waitForIdle();

        // 3. Re-clicking the same RSVP status is a no-op (no write, no pending sync).
        backend.search("Batch 0");
        auto *searchModel = qobject_cast<QAbstractItemModel *>(backend.searchModel());
        QVERIFY(searchModel);
        QTRY_COMPARE(searchModel->rowCount(), 1);
        const QString evKey = searchModel->data(searchModel->index(0, 0), SearchModel::EventKeyRole).toString();
        backend.selectEvent(evKey);
        const QString evId = backend.selectedEvent().value("id").toString();

        backend.respondToInvite("work", evId, "accepted");
        QTRY_VERIFY(backend.syncPending());
        backend.onWindowDeactivated();
        QTRY_COMPARE_WITH_TIMEOUT(countCmd("update_event"), 1, 5000);
        QTRY_VERIFY(!backend.syncing());
        backend.waitForIdle();

        // Clicking "accepted" again must not schedule a sync or call update_event.
        backend.respondToInvite("work", evId, "accepted");
        QTest::qWait(80);
        QVERIFY(!backend.syncPending());
        QVERIFY(!backend.syncing());
        QCOMPARE(countCmd("update_event"), 1);
    }

    void backendHandlesRecurringScopesAndRsvp() {
        QTemporaryDir dir;
        const QString calData = dir.filePath("calendars");
        QVERIFY(QDir().mkpath(calData + "/team/.caldir"));
        QVERIFY(write(
            calData + "/team/.caldir/config.toml",
            "name = \"Team\"\n[remote]\nprovider = \"fake\"\nfake_account = \"me@example.com\"\n"));
        const QString caldirCfg = dir.filePath("caldir.toml");
        QVERIFY(write(caldirCfg, QString("calendar_dir = \"%1\"\ntime_format = \"24h\"\n").arg(calData).toUtf8()));
        const QString rencalCfg = dir.filePath("rencal.toml");
        QVERIFY(write(rencalCfg, "auto_sync_enabled = false\n"));

        Backend backend(caldirCfg, rencalCfg);
        backend.waitForIdle();

        const QString todayIso = QDate::currentDate().toString(Qt::ISODate);
        // Create weekly recurring event with attendee + reminder.
        backend.createEvent(QVariantMap{
            {"calendarSlug", "team"},
            {"summary", "Weekly Sync"},
            {"isAllDay", false},
            {"startDate", todayIso},
            {"endDate", todayIso},
            {"startMinutes", 10 * 60},
            {"endMinutes", 10 * 60 + 30},
            {"rrule", "FREQ=WEEKLY;COUNT=4"},
            {"attendees", QVariantList{"me@example.com", "alice@example.com"}},
            {"reminders", QVariantList{15}},
        });
        QTRY_COMPARE(backend.totalEventsLoaded(), 4);
        backend.waitForIdle();

        // Find the first occurrence key and test RSVP -> declined.
        auto *weekModel = qobject_cast<QAbstractItemModel *>(backend.weekModel());
        QVERIFY(weekModel);
        QString firstKey;
        for (int i = 0; i < weekModel->rowCount(); ++i) {
            const auto timed = weekModel->data(weekModel->index(i, 0), WeekModel::TimedEventsRole).toList();
            if (!timed.isEmpty()) {
                firstKey = timed.first().toMap().value("key").toString();
                break;
            }
        }
        QVERIFY(!firstKey.isEmpty());
        backend.selectEvent(firstKey);
        const QVariantMap ev = backend.selectedEvent();
        QVERIFY(ev.value("isRecurring").toBool());
        QCOMPARE(ev.value("rrule").toString(), QString("FREQ=WEEKLY;COUNT=4"));
        QCOMPARE(ev.value("reminders").toList().size(), 1);
        QCOMPARE(ev.value("reminders").toList().first().toInt(), 15);
        QVERIFY(backend.knownContacts().contains("alice@example.com"));

        // RSVP declined on this instance.
        backend.respondToInvite("team", ev.value("id").toString(), "declined");
        QCOMPARE(backend.selectedEvent().value("rsvp").toString(), QString("declined"));
        backend.waitForIdle();
        QCOMPARE(backend.selectedEvent().value("rsvp").toString(), QString("declined"));

        // Delete entire recurring series ("all").
        backend.deleteEventScoped("team", ev.value("id").toString(), ev.value("uid").toString(), "all");
        QTRY_COMPARE(backend.totalEventsLoaded(), 0);
        backend.waitForIdle();
    }

    void reminderSchedulerFiresOnceAndSkipsDeclined() {
        ReminderScheduler scheduler;
        QStringList fired;
        scheduler.setNotifierForTest([&](const QString &title, const QString &body) {
            fired << (title + "|" + body);
        });
        scheduler.setDefaultReminderMinutes(10);

        const qint64 baseMs = 1'766'000'000'000LL;
        EventItem normal;
        normal.key = "work:ev1";
        normal.summary = "Client Demo";
        normal.startMs = baseMs + 10LL * 60 * 1000;
        normal.startTimeLabel = "10:00";
        normal.location = "Zoom";

        EventItem declined;
        declined.key = "work:ev2";
        declined.summary = "Skipped Meeting";
        declined.startMs = baseMs + 10LL * 60 * 1000;
        declined.rsvp = "declined";

        scheduler.setEvents({normal, declined});

        // Before trigger time: nothing fires.
        QCOMPARE(scheduler.checkAt(baseMs - 5 * 60 * 1000), 0);
        // At trigger time (10 min before): fires once for normal, skips declined.
        QCOMPARE(scheduler.checkAt(baseMs + 5 * 1000), 1);
        QCOMPARE(fired.size(), 1);
        QVERIFY(fired.first().contains("Client Demo"));
        QVERIFY(fired.first().contains("In 10 min"));
        // Re-checking in same window deduplicates (fires 0).
        QCOMPARE(scheduler.checkAt(baseMs + 25 * 1000), 0);
    }

    void backendManagesCalendarsGroupsAndGeneralSettings() {
        QTemporaryDir dir;
        const QString calData = dir.filePath("calendars");
        QVERIFY(QDir().mkpath(calData));
        const QString caldirCfg = dir.filePath("caldir.toml");
        QVERIFY(write(caldirCfg, QString("calendar_dir = \"%1\"\ntime_format = \"24h\"\n").arg(calData).toUtf8()));
        const QString rencalCfg = dir.filePath("rencal.toml");

        {
            Backend backend(caldirCfg, rencalCfg);
            backend.waitForIdle();
            backend.createLocalCalendar("Scratch", "#33b679");
            QTRY_COMPARE(backend.calendarCount(), 1);
            backend.waitForIdle();

            backend.renameCalendar("scratch", "Renamed Scratch");
            backend.setCalendarColor("scratch", "#f4511e");
            backend.setDefaultCalendar("scratch");
            backend.setAutoSyncEnabled(false);
            backend.setShowWeekNumbers(true);
            backend.setDefaultReminderMinutes(15);
            backend.createGroup("Focus");
            backend.waitForIdle();
            QVERIFY(backend.groups().contains("Focus"));

            backend.renameGroup("Focus", "Deep Work");
            backend.waitForIdle();
            QVERIFY(backend.groups().contains("Deep Work"));
            QVERIFY(!backend.groups().contains("Focus"));

            backend.deleteGroup("Deep Work");
            backend.waitForIdle();
            QVERIFY(!backend.groups().contains("Deep Work"));
        }

        // Confirm persistence across restart + calendar deletion.
        {
            Backend reloaded(caldirCfg, rencalCfg);
            reloaded.waitForIdle();
            QCOMPARE(reloaded.autoSyncEnabled(), false);
            QCOMPARE(reloaded.showWeekNumbers(), true);
            QCOMPARE(reloaded.defaultReminderMinutes(), 15);
            QCOMPARE(reloaded.defaultCalendarSlug(), QString("scratch"));
            const auto writable = reloaded.writableCalendars();
            QCOMPARE(writable.size(), 1);
            QCOMPARE(writable.first().toMap().value("name").toString(), QString("Renamed Scratch"));
            QCOMPARE(writable.first().toMap().value("color").toString(), QString("#f4511e"));

            reloaded.deleteCalendar("scratch");
            QTRY_COMPARE(reloaded.calendarCount(), 0);
            reloaded.waitForIdle();
        }
    }

    void backendYearViewQuickAddIcsImportAndFocusSync() {
        QTemporaryDir dir;
        const QString calData = dir.filePath("calendars");
        const QString provDir = dir.filePath("providers");
        QVERIFY(QDir().mkpath(calData));
        QVERIFY(QDir().mkpath(provDir));
        const QString caldirCfg = dir.filePath("caldir.toml");
        QVERIFY(write(caldirCfg, QString("calendar_dir = \"%1\"\ntime_format = \"24h\"\n").arg(calData).toUtf8()));
        const QString rencalCfg = dir.filePath("rencal.toml");

        // Mock remote provider logging calls to test focus-return auto-sync cooldown.
        const QString logPath = dir.filePath("focus_sync.log");
        const QString provBin = QDir(provDir).filePath("caldir-provider-focusfake");
        QVERIFY(write(
            provBin,
            QString("#!/usr/bin/env python3\n"
                    "import json, sys\n"
                    "req = json.loads(sys.stdin.readline())\n"
                    "with open(%1, 'a') as f:\n"
                    "    f.write(req.get('command', 'call') + '\\n')\n"
                    "print(json.dumps({'status': 'success', 'data': []}))\n")
                .arg("\"" + logPath + "\"")
                .toUtf8()));
        QVERIFY(QFile::setPermissions(
            provBin,
            QFileDevice::ReadOwner | QFileDevice::WriteOwner | QFileDevice::ExeOwner
                | QFileDevice::ReadGroup | QFileDevice::ExeGroup
                | QFileDevice::ReadOther | QFileDevice::ExeOther));

        QVERIFY(QDir().mkpath(QDir(calData).filePath("remote/.caldir")));
        QVERIFY(write(
            QDir(calData).filePath("remote/.caldir/config.toml"),
            "name = \"Remote\"\ncolor = \"#039be5\"\n[remote]\nprovider = \"focusfake\"\nfocusfake_id = \"r1\"\n"));

        const QString icsPath = dir.filePath("sample.ics");
        QVERIFY(write(
            icsPath,
            "BEGIN:VCALENDAR\r\nVERSION:2.0\r\nPRODID:-//test//EN\r\n"
            "BEGIN:VEVENT\r\nUID:year-ics-1@test\r\nDTSTAMP:20260401T000000Z\r\n"
            "DTSTART:20260710T100000Z\r\nDTEND:20260710T110000Z\r\n"
            "SUMMARY:Summer Summit\r\nEND:VEVENT\r\nEND:VCALENDAR\r\n"));

        // Ensure auto-sync env override isn't blocking focus sync test.
        const bool hadNoAuto = qEnvironmentVariableIsSet("RENCAL_NO_AUTO_SYNC");
        qunsetenv("RENCAL_NO_AUTO_SYNC");

        {
            Backend backend(caldirCfg, rencalCfg, provDir);
            QSignalSpy syncSpy(&backend, &Backend::syncingChanged);
            QTRY_VERIFY(syncSpy.count() >= 2);
            QTRY_VERIFY(!backend.syncing());
            backend.waitForIdle();

            // 1. Natural-language quick-add parsing.
            const auto q1 = backend.parseQuickAdd(
                "Lunch with Alex tomorrow 13:00-14:30 @Bistro", "2026-04-15");
            QCOMPARE(q1.value("summary").toString(), QString("Lunch with Alex"));
            QCOMPARE(q1.value("startDate").toString(), QString("2026-04-16"));
            QCOMPARE(q1.value("startMinutes").toInt(), 13 * 60);
            QCOMPARE(q1.value("endMinutes").toInt(), 14 * 60 + 30);
            QCOMPARE(q1.value("location").toString(), QString("Bistro"));
            QCOMPARE(q1.value("isAllDay").toBool(), false);

            const auto q2 = backend.parseQuickAdd("Standup Mon 9am for 30m", "2026-04-15");
            QCOMPARE(q2.value("summary").toString(), QString("Standup"));
            QCOMPARE(q2.value("startDate").toString(), QString("2026-04-20"));
            QCOMPARE(q2.value("startMinutes").toInt(), 9 * 60);
            QCOMPARE(q2.value("endMinutes").toInt(), 9 * 60 + 30);

            const auto q3 = backend.parseQuickAdd("Offsite 2026-05-01 all day", "2026-04-15");
            QCOMPARE(q3.value("summary").toString(), QString("Offsite"));
            QCOMPARE(q3.value("startDate").toString(), QString("2026-05-01"));
            QCOMPARE(q3.value("isAllDay").toBool(), true);

            // 2. .ics preview & import into a local calendar.
            backend.createLocalCalendar("Local", "#33b679");
            QTRY_COMPARE(backend.calendarCount(), 2);
            backend.waitForIdle();

            backend.previewIcsFile("file://" + icsPath);
            QTRY_COMPARE(backend.importPreview().value("totalCount").toInt(), 1);
            QCOMPARE(backend.importPreview().value("fileName").toString(), QString("sample.ics"));

            backend.importIcsFile(icsPath, "local");
            QTRY_VERIFY(backend.importResultMessage().contains("1"));
            backend.waitForIdle();

            // 3. Year view renders 12 months with event color indicator on 2026-07-10.
            backend.selectDate("2026-07-10");
            backend.setViewMode(Backend::YearView);
            backend.waitForIdle();
            QCOMPARE(backend.headerTitle(), QString("2026"));

            const auto months = backend.yearMonths(2026);
            QCOMPARE(months.size(), 12);
            const auto julyDays = months.at(6).toMap().value("days").toList();
            bool foundSummitColor = false;
            for (const QVariant &dv : julyDays) {
                const auto dm = dv.toMap();
                if (dm.value("dateKey").toString() == QString("2026-07-10")) {
                    foundSummitColor = !dm.value("eventColors").toStringList().isEmpty();
                    break;
                }
            }
            QVERIFY(foundSummitColor);

            backend.navigateNext();
            QCOMPARE(backend.headerTitle(), QString("2027"));
            backend.setDefaultView("year");
            backend.waitForIdle();

            // 4. Focus-return auto-sync respects cooldown, then syncs once elapsed.
            QTRY_VERIFY(!backend.syncing());
            QFile logFile(logPath);
            QVERIFY(logFile.open(QIODevice::ReadOnly));
            const int callsBefore = QString::fromUtf8(logFile.readAll()).split('\n', Qt::SkipEmptyParts).size();
            logFile.close();
            QVERIFY(callsBefore >= 1);

            backend.onWindowFocused();
            QCoreApplication::processEvents();
            QVERIFY(!backend.syncing());

            backend.setFocusSyncCooldownMs(0);
            backend.onWindowFocused();
            QTRY_VERIFY(!backend.syncing());
            QTRY_VERIFY([&]() {
                QFile f(logPath);
                if (!f.open(QIODevice::ReadOnly)) return false;
                return QString::fromUtf8(f.readAll()).split('\n', Qt::SkipEmptyParts).size() > callsBefore;
            }());
        }

        if (hadNoAuto)
            qputenv("RENCAL_NO_AUTO_SYNC", "1");
    }

    void backendFormatsHumanRruleAndEventDateTime() {
        QTemporaryDir dir;
        const QString calData = dir.filePath("calendars");
        QVERIFY(QDir().mkpath(calData));
        const QString caldirCfg = dir.filePath("caldir.toml");
        QVERIFY(write(caldirCfg, QString("calendar_dir = \"%1\"\ntime_format = \"24h\"\n").arg(calData).toUtf8()));
        const QString rencalCfg = dir.filePath("rencal.toml");

        Backend backend(caldirCfg, rencalCfg);
        backend.waitForIdle();

        // Human-readable RRULE descriptions (never leaking raw FREQ=...).
        const QString weeklyWe = backend.describeRrule("FREQ=WEEKLY;BYDAY=WE", "2026-12-16");
        QVERIFY(!weeklyWe.contains("FREQ="));
        QVERIFY(weeklyWe.contains("Weekly"));

        QCOMPARE(
            backend.describeRrule("FREQ=WEEKLY;BYDAY=MO,TU,WE,TH,FR", "2026-12-16"),
            QString("Every weekday (Mon–Fri)"));

        const QString biweekly = backend.describeRrule("FREQ=WEEKLY;INTERVAL=2;BYDAY=MO,WE;COUNT=8", "2026-12-16");
        QVERIFY(biweekly.contains("Every 2 weeks"));
        QVERIFY(biweekly.contains("8 times"));
        QVERIFY(!biweekly.contains("FREQ="));

        // Structured editor parsing & round-trip building.
        const auto simpleParsed = backend.parseRruleForEditor("FREQ=WEEKLY;BYDAY=WE", "2026-12-16");
        QCOMPARE(simpleParsed.value("preset").toString(), QString("weekly"));

        const auto customParsed = backend.parseRruleForEditor("FREQ=WEEKLY;INTERVAL=2;BYDAY=MO,WE;COUNT=8", "2026-12-16");
        QCOMPARE(customParsed.value("preset").toString(), QString("custom"));
        QCOMPARE(customParsed.value("interval").toInt(), 2);
        QCOMPARE(customParsed.value("endMode").toString(), QString("count"));
        QCOMPARE(customParsed.value("count").toInt(), 8);
        QCOMPARE(
            backend.buildRruleFromEditor(customParsed),
            QString("FREQ=WEEKLY;INTERVAL=2;BYDAY=MO,WE;COUNT=8"));

        // Event date/time formatting.
        const QString formatted = backend.formatEventDateTime(QVariantMap{
            {"startDate", "2026-12-16"},
            {"endDate", "2026-12-16"},
            {"isAllDay", false},
            {"startTimeLabel", "13:00"},
            {"endTimeLabel", "14:00"},
        });
        QVERIFY(formatted.contains("13:00"));
        QVERIFY(formatted.contains("14:00"));
        QVERIFY(!formatted.startsWith("2026-12-16"));
    }

    void backendFormatsExpiredGoogleOAuthErrorAndFullDetails() {
        QTemporaryDir dir;
        const QString calData = dir.filePath("calendars");
        const QString provDir = dir.filePath("providers");
        QVERIFY(QDir().mkpath(calData + "/holidays/.caldir"));
        QVERIFY(QDir().mkpath(provDir));

        const QString provPath = provDir + "/caldir-provider-fake";
        const QString script = QStringLiteral(R"(#!/usr/bin/env python3
import json, sys
sys.stdin.readline()
err = 'Failed to fetch events: HTTP Error. Code: 403 Forbidden, message: {\n  "error": {\n    "code": 403,\n    "message": "Permission denied on the service.",\n    "status": "PERMISSION_DENIED"\n  }\n}'
print(json.dumps({"status": "error", "error": err}))
)");
        QVERIFY(write(provPath, script.toUtf8()));
        QFile::setPermissions(provPath, QFile::ReadOwner | QFile::WriteOwner | QFile::ExeOwner);

        QVERIFY(write(
            calData + "/holidays/.caldir/config.toml",
            "name = \"Holidays in Poland\"\n[remote]\nprovider = \"fake\"\nfake_id = \"holidays\"\n"));
        const QString caldirCfg = dir.filePath("caldir.toml");
        QVERIFY(write(caldirCfg, QString("calendar_dir = \"%1\"\ntime_format = \"24h\"\n").arg(calData).toUtf8()));
        const QString rencalCfg = dir.filePath("rencal.toml");

        Backend backend(caldirCfg, rencalCfg, provDir);
        QTRY_VERIFY_WITH_TIMEOUT(!backend.errorMessage().isEmpty(), 5000);
        QTRY_VERIFY(!backend.syncing());
        QVERIFY(backend.errorSuggestsReconnect());
        QVERIFY(backend.errorMessage().contains("Google OAuth session expired"));
        QVERIFY(!backend.errorMessage().contains('\n'));
        QVERIFY(backend.errorDetails().contains("[Holidays in Poland]"));
        QVERIFY(backend.errorDetails().contains("PERMISSION_DENIED"));

        backend.clearError();
        QVERIFY(backend.errorMessage().isEmpty());
        QVERIFY(backend.errorDetails().isEmpty());
        QVERIFY(!backend.errorSuggestsReconnect());
        backend.waitForIdle();
    }

    void reminderSchedulerExposesDbusOpenAndJoinActions() {
        ReminderScheduler sched;
        QStringList firedActions;
        quint32 nextId = 42;
        sched.setActionNotifierForTest([&](const QString &, const QString &, const QStringList &actions) {
            firedActions = actions;
            return nextId++;
        });

        const qint64 nowMs = 1700000000000LL;
        EventItem ev;
        ev.key = "work:meet1";
        ev.summary = "Design Review";
        ev.startDateStr = "2026-12-19";
        ev.startMs = nowMs + 10 * 60 * 1000;
        ev.startTimeLabel = "14:00";
        ev.conferenceUrl = "https://meet.google.com/abc-defg-hij";
        ev.reminders = QVariantList{10};

        QSignalSpy openSpy(&sched, &ReminderScheduler::openEventRequested);
        QSignalSpy joinSpy(&sched, &ReminderScheduler::joinMeetingRequested);

        sched.setEvents({ev});
        QCOMPARE(sched.checkAt(nowMs), 1);
        QVERIFY(firedActions.contains("default"));
        QVERIFY(firedActions.contains("Open"));
        QVERIFY(firedActions.contains("join"));
        QVERIFY(firedActions.contains("Join Google Meet"));

        sched.handleActionInvoked(42, "join");
        QCOMPARE(joinSpy.count(), 1);
        QCOMPARE(joinSpy.first().first().toString(), ev.conferenceUrl);

        sched.handleActionInvoked(42, "default");
        QCOMPARE(openSpy.count(), 1);
        QCOMPARE(openSpy.first().first().toString(), ev.key);

        sched.handleNotificationClosed(42, 1);
        sched.handleActionInvoked(42, "join");
        QCOMPARE(joinSpy.count(), 1);
    }
};

QTEST_MAIN(renCalTests)
#include "rencal-lite_tests.moc"
