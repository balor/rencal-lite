import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts

Dialog {
    id: dlg
    objectName: "eventDialog"
    anchors.centerIn: Overlay.overlay
    modal: true
    focus: true
    padding: 0
    header: null
    footer: null
    Material.roundedScale: Material.NotRounded

    property bool editMode: false
    property bool isCreating: false
    property var currentEvent: ({})
    property string pendingScopeAction: "" // "save" | "delete"
    property var pendingSavePayload: ({})

    // Structured recurrence editor state (no raw RRULE exposed to user)
    property string recFreq: "WEEKLY"
    property int recInterval: 1
    property var recByDays: ["MO"]
    property string recEndMode: "never" // "never" | "until" | "count"
    property string recUntilDate: ""
    property int recCount: 10
    property var editAttendees: []
    property var editReminders: []
    property bool copiedConfLink: false
    property bool copiedLocation: false
    property bool copiedGuests: false

    readonly property color borderColor: Qt.alpha(theme.foreground, 0.15)
    readonly property color mutedColor: Qt.alpha(theme.foreground, 0.58)
    readonly property color popoverBg: Qt.tint(theme.background, Qt.alpha(theme.foreground, 0.04))
    readonly property color surfaceBg: Qt.alpha(theme.foreground, 0.04)
    readonly property color acceptedColor: theme.colors.green || "#98bb6c"
    readonly property color declinedColor: theme.colors.red || "#e46876"
    readonly property color tentativeColor: theme.colors.yellow || "#e6c384"
    readonly property color meetColor: theme.colors.blue || theme.accent
    readonly property color activeEventColor: {
        if (editMode) {
            const cals = backend.writableCalendars
            if (calCombo.currentIndex >= 0 && calCombo.currentIndex < cals.length)
                return cals[calCombo.currentIndex].color || theme.accent
        }
        return currentEvent.color || theme.accent
    }

    readonly property var weekDayButtons: [
        { code: "MO", label: "M" },
        { code: "TU", label: "T" },
        { code: "WE", label: "W" },
        { code: "TH", label: "T" },
        { code: "FR", label: "F" },
        { code: "SA", label: "S" },
        { code: "SU", label: "S" }
    ]

    readonly property var customFreqOptions: [
        { code: "DAILY", label: qsTr("day(s)") },
        { code: "WEEKLY", label: qsTr("week(s)") },
        { code: "MONTHLY", label: qsTr("month(s)") },
        { code: "YEARLY", label: qsTr("year(s)") }
    ]

    readonly property var reminderPresets: [
        { label: qsTr("Add notification..."), mins: -1 },
        { label: qsTr("At time of event"), mins: 0 },
        { label: qsTr("5 min before"), mins: 5 },
        { label: qsTr("10 min before"), mins: 10 },
        { label: qsTr("15 min before"), mins: 15 },
        { label: qsTr("30 min before"), mins: 30 },
        { label: qsTr("1 hour before"), mins: 60 },
        { label: qsTr("2 hours before"), mins: 120 },
        { label: qsTr("1 day before"), mins: 1440 },
        { label: qsTr("1 week before"), mins: 10080 }
    ]

    // Dynamic human-readable recurrence presets tied to the selected start date
    property var rrulePresets: buildRrulePresets(startDateField.text || backend.activeDateKey)

    function isoToRruleDayCode(isoDate) {
        const d = new Date((isoDate || backend.activeDateKey) + "T12:00:00")
        if (isNaN(d.getTime())) return "MO"
        const codes = ["SU", "MO", "TU", "WE", "TH", "FR", "SA"]
        return codes[d.getDay()] || "MO"
    }

    function buildRrulePresets(isoDate) {
        const ref = isoDate || backend.activeDateKey
        const dayCode = isoToRruleDayCode(ref)
        return [
            { id: "none", label: qsTr("Does not repeat"), value: "" },
            { id: "daily", label: backend.describeRrule("FREQ=DAILY", ref) || qsTr("Daily"), value: "FREQ=DAILY" },
            { id: "weekly", label: backend.describeRrule("FREQ=WEEKLY;BYDAY=" + dayCode, ref) || qsTr("Weekly"), value: "FREQ=WEEKLY;BYDAY=" + dayCode },
            { id: "weekdays", label: backend.describeRrule("FREQ=WEEKLY;BYDAY=MO,TU,WE,TH,FR", ref) || qsTr("Every weekday (Mon–Fri)"), value: "FREQ=WEEKLY;BYDAY=MO,TU,WE,TH,FR" },
            { id: "monthly", label: backend.describeRrule("FREQ=MONTHLY", ref) || qsTr("Monthly"), value: "FREQ=MONTHLY" },
            { id: "yearly", label: backend.describeRrule("FREQ=YEARLY", ref) || qsTr("Annually"), value: "FREQ=YEARLY" },
            { id: "custom", label: qsTr("Custom..."), value: "__custom__" }
        ]
    }

    function conferenceButtonLabel(url) {
        const u = (url || "").toLowerCase()
        if (u.indexOf("meet.google.com") >= 0) return qsTr("Join with Google Meet")
        if (u.indexOf("zoom.us") >= 0) return qsTr("Join Zoom meeting")
        if (u.indexOf("teams.microsoft.com") >= 0 || u.indexOf("teams.live.com") >= 0) return qsTr("Join Teams meeting")
        return qsTr("Join meeting")
    }

    function shortUrl(url) {
        return (url || "").replace(/^https?:\/\//i, "").replace(/\/$/, "")
    }

    function guestSummaryText(attendees) {
        if (!attendees || attendees.length === 0) return ""
        let yes = 0, no = 0, maybe = 0, pending = 0
        for (let i = 0; i < attendees.length; ++i) {
            const st = (attendees[i].status || "").toLowerCase()
            if (st === "accepted") yes++
            else if (st === "declined") no++
            else if (st === "tentative") maybe++
            else pending++
        }
        const parts = []
        if (yes > 0) parts.push(qsTr("%1 yes").arg(yes))
        if (maybe > 0) parts.push(qsTr("%1 maybe").arg(maybe))
        if (no > 0) parts.push(qsTr("%1 no").arg(no))
        if (pending > 0) parts.push(qsTr("%1 awaiting").arg(pending))
        return parts.join(" · ")
    }

    function guestStatusLabel(status) {
        const st = (status || "").toLowerCase()
        if (st === "accepted") return qsTr("Accepted")
        if (st === "declined") return qsTr("Declined")
        if (st === "tentative") return qsTr("Maybe")
        return qsTr("Awaiting response")
    }

    function recurrenceLabel(ev) {
        if (!ev || !ev.isRecurring) return ""
        const desc = backend.describeRrule(ev.rrule || "", ev.startDate || "")
        if (desc && desc !== "")
            return qsTr("Repeats: %1").arg(desc)
        return qsTr("Recurring")
    }

    function hasSeparateOrganizer() {
        const orgName = (currentEvent.organizerName || "").trim()
        const calName = (currentEvent.calendarName || "").trim()
        return orgName !== "" && orgName.toLowerCase() !== calName.toLowerCase()
    }

    function isGroupOrRoomEmail(email) {
        const e = (email || "").toLowerCase()
        return e.indexOf("@group.calendar.google.com") >= 0 || e.indexOf("@resource.calendar.google.com") >= 0
    }

    function primaryCalendarLine() {
        const orgName = (currentEvent.organizerName || "").trim()
        const calName = (currentEvent.calendarName || "").trim()
        if (hasSeparateOrganizer())
            return orgName
        return calName
    }

    function secondaryCalendarLine() {
        const orgEmail = (currentEvent.organizerEmail || "").trim()
        const calName = (currentEvent.calendarName || "").trim()
        if (hasSeparateOrganizer())
            return calName !== "" ? qsTr("Calendar: %1").arg(calName) : ""
        if (orgEmail !== "" && !isGroupOrRoomEmail(orgEmail) && orgEmail.toLowerCase() !== calName.toLowerCase())
            return qsTr("Organized by %1").arg(orgEmail)
        return ""
    }

    Timer {
        id: copyResetTimer
        interval: 1500
        onTriggered: {
            dlg.copiedConfLink = false
            dlg.copiedLocation = false
            dlg.copiedGuests = false
        }
    }

    background: Rectangle {
        color: dlg.popoverBg
        border.color: dlg.borderColor
        border.width: 1
        radius: 0
    }

    Overlay.modal: Rectangle {
        color: Qt.rgba(0, 0, 0, 0.52)
    }

    function openForView(ev) {
        currentEvent = ev || ({})
        isCreating = false
        editMode = false
        copiedConfLink = false
        copiedLocation = false
        copiedGuests = false
        populateFields(ev)
        open()
    }

    function openForEdit(ev) {
        currentEvent = ev || ({})
        isCreating = false
        editMode = true
        populateFields(ev)
        open()
        summaryField.forceActiveFocus()
    }

    function openForCreate(dateKey, startMinutes, isAllDay, endDateKey, endMinutes, initialTitle) {
        const cals = backend.writableCalendars
        let defaultSlug = cals.length > 0 ? cals[0].slug : ""
        let defaultColor = cals.length > 0 ? cals[0].color : theme.accent
        for (let i = 0; i < cals.length; ++i) {
            if (cals[i].isDefault) {
                defaultSlug = cals[i].slug
                defaultColor = cals[i].color
                break
            }
        }
        const sMin = startMinutes >= 0 ? startMinutes : 9 * 60
        const eMin = (endMinutes !== undefined && endMinutes > sMin)
            ? Math.min(24 * 60, endMinutes)
            : Math.min(23 * 60 + 30, sMin + 60)
        const sDate = dateKey || backend.activeDateKey
        const eDate = (endDateKey && endDateKey !== "") ? endDateKey : sDate
        currentEvent = {
            id: "",
            uid: "",
            calendarSlug: defaultSlug,
            color: defaultColor,
            summary: initialTitle || "",
            description: "",
            location: "",
            url: "",
            isAllDay: !!isAllDay,
            startDate: sDate,
            endDate: eDate,
            startMinutes: sMin,
            endMinutes: eMin,
            readOnly: false,
            isRecurring: false,
            rrule: "",
            tzid: backend.viewerTzid || "",
            rsvp: "",
            attendees: [],
            reminders: []
        }
        isCreating = true
        editMode = true
        quickAddField.text = ""
        populateFields(currentEvent)
        open()
        summaryField.forceActiveFocus()
    }

    function openForQuickAdd(dateKey) {
        openForCreate(dateKey, 9 * 60, false)
        quickAddField.forceActiveFocus()
    }

    function applyQuickAdd(submitAfter) {
        const raw = quickAddField.text.trim()
        if (raw === "")
            return
        const parsed = backend.parseQuickAdd(raw, startDateField.text || backend.activeDateKey)
        if (parsed.summary && parsed.summary !== "")
            summaryField.text = parsed.summary
        if (parsed.startDate)
            startDateField.text = parsed.startDate
        if (parsed.endDate)
            endDateField.text = parsed.endDate
        allDayCheck.checked = !!parsed.isAllDay
        if (!parsed.isAllDay) {
            startTimeField.text = formatMins(parsed.startMinutes)
            endTimeField.text = formatMins(parsed.endMinutes)
        }
        if (parsed.location && parsed.location !== "")
            locationField.text = parsed.location
        if (submitAfter && summaryField.text.trim() !== "")
            save()
    }

    function formatMins(m) {
        const hh = Math.floor(m / 60)
        const mm = m % 60
        return (hh < 10 ? "0" : "") + hh + ":" + (mm < 10 ? "0" : "") + mm
    }

    function parseMins(text, fallback) {
        const parts = text.trim().split(":")
        if (parts.length !== 2) return fallback
        const h = parseInt(parts[0], 10)
        const m = parseInt(parts[1], 10)
        if (isNaN(h) || isNaN(m) || h < 0 || h > 23 || m < 0 || m > 59) return fallback
        return h * 60 + m
    }

    function formatReminderMinutes(m) {
        const mins = parseInt(m, 10)
        if (isNaN(mins) || mins < 0) return ""
        if (mins === 0) return qsTr("At time of event")
        if (mins % 10080 === 0) {
            const w = mins / 10080
            return w === 1 ? qsTr("1 week before") : qsTr("%1 weeks before").arg(w)
        }
        if (mins % 1440 === 0) {
            const d = mins / 1440
            return d === 1 ? qsTr("1 day before") : qsTr("%1 days before").arg(d)
        }
        if (mins % 60 === 0) {
            const h = mins / 60
            return h === 1 ? qsTr("1 hour before") : qsTr("%1 hours before").arg(h)
        }
        return qsTr("%1 min before").arg(mins)
    }

    function sortedUniqueReminders(list) {
        if (!list || list.length === 0) return []
        const seen = {}
        const out = []
        for (let i = 0; i < list.length; ++i) {
            const v = parseInt(list[i], 10)
            if (isNaN(v) || v < 0) continue
            if (!seen[v]) {
                seen[v] = true
                out.push(v)
            }
        }
        out.sort(function(a, b) { return a - b })
        return out
    }

    function addEditReminder(mins) {
        const v = parseInt(mins, 10)
        if (isNaN(v) || v < 0) return
        const next = editReminders.slice()
        if (next.indexOf(v) < 0) {
            next.push(v)
            next.sort(function(a, b) { return a - b })
            editReminders = next
        }
    }

    function removeEditReminder(mins) {
        const next = []
        for (let i = 0; i < editReminders.length; ++i) {
            if (editReminders[i] !== mins)
                next.push(editReminders[i])
        }
        editReminders = next
    }

    function populateFields(ev) {
        if (!ev) return
        summaryField.text = ev.summary || ""
        allDayCheck.checked = !!ev.isAllDay
        startDateField.text = ev.startDate || backend.activeDateKey
        endDateField.text = ev.endDate || ev.startDate || backend.activeDateKey
        startTimeField.text = formatMins(ev.startMinutes !== undefined ? ev.startMinutes : 540)
        endTimeField.text = formatMins(ev.endMinutes !== undefined ? ev.endMinutes : 600)
        locationField.text = ev.location || ""
        descArea.text = ev.description || ""
        tzField.text = ev.tzid || backend.viewerTzid || ""

        // Populate structured attendees chips
        const atts = ev.attendees || []
        const list = []
        for (let i = 0; i < atts.length; ++i) {
            if (atts[i].email) {
                list.push({
                    email: atts[i].email,
                    name: atts[i].name || "",
                    status: atts[i].status || "needs-action"
                })
            }
        }
        editAttendees = list
        attendeesField.text = ""

        // Populate structured recurrence editor
        rrulePresets = buildRrulePresets(startDateField.text)
        const parsedRec = backend.parseRruleForEditor(ev.rrule || "", startDateField.text)
        recFreq = parsedRec.freq || "WEEKLY"
        recInterval = parsedRec.interval || 1
        recByDays = parsedRec.byDays && parsedRec.byDays.length > 0 ? parsedRec.byDays : [isoToRruleDayCode(startDateField.text)]
        recEndMode = parsedRec.endMode || "never"
        recUntilDate = parsedRec.untilDate || ""
        recCount = parsedRec.count || 10
        recIntervalField.text = String(recInterval)
        recUntilField.text = recUntilDate
        recCountField.text = String(recCount)

        for (let f = 0; f < customFreqOptions.length; ++f) {
            if (customFreqOptions[f].code === recFreq) {
                customFreqCombo.currentIndex = f
                break
            }
        }

        let ruleIdx = 0
        for (let i = 0; i < rrulePresets.length; ++i) {
            if (rrulePresets[i].id === parsedRec.preset) {
                ruleIdx = i
                break
            }
        }
        rruleCombo.currentIndex = ruleIdx

        // Populate all reminders (preserving multiple & custom minute values)
        editReminders = sortedUniqueReminders(ev.reminders || [])
        reminderCombo.currentIndex = 0

        const cals = backend.writableCalendars
        let idx = 0
        for (let i = 0; i < cals.length; ++i) {
            if (cals[i].slug === ev.calendarSlug) { idx = i; break }
        }
        calCombo.currentIndex = idx
    }

    function toggleRecDay(code) {
        const next = recByDays.slice()
        const idx = next.indexOf(code)
        if (idx >= 0) {
            if (next.length > 1) next.splice(idx, 1)
        } else {
            next.push(code)
        }
        recByDays = next
    }

    function currentRruleValue() {
        const idx = rruleCombo.currentIndex
        if (idx < 0 || idx >= rrulePresets.length) return ""
        const preset = rrulePresets[idx]
        if (preset.value !== "__custom__") return preset.value
        return backend.buildRruleFromEditor({
            freq: recFreq,
            interval: Math.max(1, parseInt(recIntervalField.text, 10) || recInterval || 1),
            byDays: recByDays,
            endMode: recEndMode,
            untilDate: recUntilField.text.trim(),
            count: Math.max(1, parseInt(recCountField.text, 10) || recCount || 1)
        })
    }

    function currentRemindersValue() {
        return editReminders.slice()
    }

    function addAttendeeEmails(rawText) {
        const parts = (rawText || "").split(/[,;\s]+/)
        const next = editAttendees.slice()
        let added = false
        for (let i = 0; i < parts.length; ++i) {
            const e = parts[i].trim()
            if (e === "" || e.indexOf("@") <= 0) continue
            let exists = false
            for (let j = 0; j < next.length; ++j) {
                if (next[j].email.toLowerCase() === e.toLowerCase()) {
                    exists = true
                    break
                }
            }
            if (!exists) {
                next.push({ email: e, name: "", status: "needs-action" })
                added = true
            }
        }
        if (added) editAttendees = next
    }

    function removeAttendee(email) {
        const next = []
        for (let i = 0; i < editAttendees.length; ++i) {
            if (editAttendees[i].email.toLowerCase() !== email.toLowerCase())
                next.push(editAttendees[i])
        }
        editAttendees = next
    }

    function collectAttendeesEmails() {
        if (attendeesField.text.trim() !== "")
            addAttendeeEmails(attendeesField.text)
        const out = []
        for (let i = 0; i < editAttendees.length; ++i)
            out.push(editAttendees[i].email)
        return out
    }

    function contactSuggestions() {
        const last = attendeesField.text.trim().toLowerCase()
        if (last.length < 2) return []
        const all = backend.knownContacts || []
        const hits = []
        for (let i = 0; i < all.length && hits.length < 4; ++i) {
            const c = all[i]
            if (c.toLowerCase().indexOf(last) < 0) continue
            let already = false
            for (let j = 0; j < editAttendees.length; ++j) {
                if (editAttendees[j].email.toLowerCase() === c.toLowerCase()) {
                    already = true
                    break
                }
            }
            if (!already) hits.push(c)
        }
        return hits
    }

    function buildSavePayload() {
        const title = summaryField.text.trim()
        const cals = backend.writableCalendars
        const chosenSlug = (calCombo.currentIndex >= 0 && calCombo.currentIndex < cals.length)
            ? cals[calCombo.currentIndex].slug
            : (currentEvent.calendarSlug || "")
        return {
            id: currentEvent.id || "",
            calendarSlug: isCreating ? chosenSlug : (currentEvent.calendarSlug || chosenSlug),
            newCalendarSlug: chosenSlug,
            summary: title,
            description: descArea.text,
            location: locationField.text.trim(),
            url: currentEvent.url || "",
            isAllDay: allDayCheck.checked,
            startDate: startDateField.text.trim(),
            endDate: endDateField.text.trim() || startDateField.text.trim(),
            startMinutes: parseMins(startTimeField.text, 540),
            endMinutes: parseMins(endTimeField.text, 600),
            rrule: currentRruleValue(),
            attendees: collectAttendeesEmails(),
            reminders: currentRemindersValue(),
            tzid: tzField.text.trim()
        }
    }

    function save() {
        const payload = buildSavePayload()
        if (payload.summary === "" || payload.calendarSlug === "") return
        if (isCreating) {
            backend.createEvent(payload)
            close()
            return
        }
        if (currentEvent.isRecurring) {
            pendingScopeAction = "save"
            pendingSavePayload = payload
            scopePopup.open()
            return
        }
        backend.updateEvent(payload)
        close()
    }

    function requestDelete() {
        if (currentEvent.isRecurring) {
            pendingScopeAction = "delete"
            scopePopup.open()
            return
        }
        backend.deleteEvent(currentEvent.calendarSlug, currentEvent.id)
        close()
    }

    function commitScope(scope) {
        scopePopup.close()
        if (pendingScopeAction === "save") {
            const p = pendingSavePayload
            p.recurrenceScope = scope
            backend.updateEvent(p)
        } else if (pendingScopeAction === "delete") {
            backend.deleteEventScoped(currentEvent.calendarSlug, currentEvent.id, currentEvent.uid || "", scope)
        }
        pendingScopeAction = ""
        close()
    }

    function applyRsvp(status) {
        if (!currentEvent || !currentEvent.id) return
        backend.respondToInvite(currentEvent.calendarSlug, currentEvent.id, status)
        const updated = Object.assign({}, currentEvent, { rsvp: status })
        currentEvent = updated
    }

    onClosed: {
        if (!isCreating)
            backend.clearSelectedEvent()
    }

    contentItem: ColumnLayout {
        implicitWidth: dlg.editMode ? 488 : 452
        spacing: 0

        // Top calendar color accent bar
        Rectangle {
            Layout.fillWidth: true
            Layout.preferredHeight: 3
            color: dlg.activeEventColor
        }

        // ============================================================
        // VIEW MODE — Google Calendar inspired 2-column detail card
        // ============================================================
        ColumnLayout {
            visible: !dlg.editMode
            Layout.fillWidth: true
            spacing: 0

            // Top bar: calendar badge on the left, Edit / Duplicate / Delete / Close on the right
            RowLayout {
                Layout.fillWidth: true
                Layout.topMargin: 10
                Layout.leftMargin: 18
                Layout.rightMargin: 10
                spacing: 4

                // Calendar identity badge
                Rectangle {
                    visible: (dlg.currentEvent.calendarName || "") !== ""
                    Layout.maximumWidth: 260
                    implicitWidth: calBadgeRow.implicitWidth + 14
                    implicitHeight: 24
                    radius: 0
                    color: Qt.alpha(dlg.activeEventColor, 0.14)
                    border.width: 1
                    border.color: Qt.alpha(dlg.activeEventColor, 0.48)

                    HoverHandler { id: calBadgeHover }
                    ToolTip.visible: calBadgeHover.hovered
                    ToolTip.delay: 200
                    ToolTip.text: qsTr("Calendar: %1").arg(dlg.currentEvent.calendarName || "")

                    RowLayout {
                        id: calBadgeRow
                        anchors.fill: parent
                        anchors.leftMargin: 7
                        anchors.rightMargin: 7
                        spacing: 6

                        RenIcon {
                            name: "calendar"
                            iconSize: 12
                            color: dlg.activeEventColor
                        }

                        Label {
                            Layout.fillWidth: true
                            text: dlg.currentEvent.calendarName || ""
                            font.pixelSize: 11
                            font.weight: Font.Medium
                            color: theme.foreground
                            elide: Text.ElideRight
                        }

                        Label {
                            visible: !!dlg.currentEvent.readOnly
                            text: "· " + qsTr("Read-only")
                            font.pixelSize: 10
                            color: dlg.mutedColor
                        }
                    }
                }

                Item { Layout.fillWidth: true }

                RenButton {
                    visible: !dlg.currentEvent.readOnly
                    iconName: "edit"
                    iconSize: 15
                    variant: "ghost"
                    Layout.preferredWidth: 30
                    Layout.preferredHeight: 30
                    ToolTip.visible: hovered
                    ToolTip.delay: 350
                    ToolTip.text: qsTr("Edit")
                    onClicked: {
                        dlg.editMode = true
                        summaryField.forceActiveFocus()
                    }
                }

                RenButton {
                    visible: !dlg.currentEvent.readOnly && (dlg.currentEvent.key || "") !== ""
                    iconName: "duplicate"
                    iconSize: 15
                    variant: "ghost"
                    Layout.preferredWidth: 30
                    Layout.preferredHeight: 30
                    ToolTip.visible: hovered
                    ToolTip.delay: 350
                    ToolTip.text: qsTr("Duplicate")
                    onClicked: {
                        const k = dlg.currentEvent.key
                        dlg.close()
                        backend.duplicateEvent(k)
                    }
                }

                RenButton {
                    visible: !dlg.currentEvent.readOnly
                    iconName: "trash"
                    iconSize: 15
                    variant: "ghost"
                    Layout.preferredWidth: 30
                    Layout.preferredHeight: 30
                    ToolTip.visible: hovered
                    ToolTip.delay: 350
                    ToolTip.text: qsTr("Delete")
                    onClicked: dlg.requestDelete()
                }

                RenButton {
                    iconName: "close"
                    iconSize: 15
                    variant: "ghost"
                    Layout.preferredWidth: 30
                    Layout.preferredHeight: 30
                    ToolTip.visible: hovered
                    ToolTip.delay: 350
                    ToolTip.text: qsTr("Close")
                    onClicked: dlg.close()
                }
            }

            // Detail rows body
            ColumnLayout {
                Layout.fillWidth: true
                Layout.leftMargin: 18
                Layout.rightMargin: 18
                Layout.topMargin: 4
                Layout.bottomMargin: 16
                spacing: 14

                // 1. Title + formatted Date/Time + human Recurrence
                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 4

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 12

                        Item {
                            Layout.preferredWidth: 22
                            Layout.preferredHeight: 22
                            Layout.alignment: Qt.AlignTop
                            Layout.topMargin: 3

                            Rectangle {
                                anchors.centerIn: parent
                                width: 13
                                height: 13
                                radius: 0
                                color: dlg.activeEventColor

                                HoverHandler { id: titleSwatchHover }
                                ToolTip.visible: titleSwatchHover.hovered && (dlg.currentEvent.calendarName || "") !== ""
                                ToolTip.delay: 200
                                ToolTip.text: qsTr("Calendar: %1").arg(dlg.currentEvent.calendarName || "")
                            }
                        }

                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 3

                            Label {
                                Layout.fillWidth: true
                                text: dlg.currentEvent.summary || qsTr("(Untitled)")
                                font.pixelSize: 18
                                font.weight: Font.DemiBold
                                color: theme.foreground
                                wrapMode: Text.Wrap
                            }

                            Label {
                                Layout.fillWidth: true
                                text: backend.formatEventDateTime(dlg.currentEvent)
                                font.pixelSize: 13
                                color: Qt.alpha(theme.foreground, 0.80)
                                wrapMode: Text.Wrap
                            }
                        }
                    }

                    // Recurrence row with repeat icon aligned in the left gutter
                    RowLayout {
                        visible: !!dlg.currentEvent.isRecurring
                        Layout.fillWidth: true
                        spacing: 12

                        Item {
                            Layout.preferredWidth: 22
                            Layout.preferredHeight: 18
                            Layout.alignment: Qt.AlignTop

                            RenIcon {
                                anchors.centerIn: parent
                                name: "repeat"
                                iconSize: 13
                                color: dlg.mutedColor
                            }
                        }

                        Label {
                            Layout.fillWidth: true
                            text: dlg.recurrenceLabel(dlg.currentEvent)
                            font.pixelSize: 12
                            color: dlg.mutedColor
                            wrapMode: Text.Wrap
                        }
                    }
                }

                // 2. Conference link (Google Meet / Zoom / Teams)
                RowLayout {
                    visible: (dlg.currentEvent.conferenceUrl || "") !== ""
                    Layout.fillWidth: true
                    spacing: 12

                    Item {
                        Layout.preferredWidth: 22
                        Layout.preferredHeight: 30
                        Layout.alignment: Qt.AlignTop

                        RenIcon {
                            anchors.centerIn: parent
                            name: "video"
                            iconSize: 17
                            color: dlg.meetColor
                        }
                    }

                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 4

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 6

                            RenButton {
                                text: dlg.conferenceButtonLabel(dlg.currentEvent.conferenceUrl)
                                variant: "primary"
                                onClicked: backend.openExternalUrl(dlg.currentEvent.conferenceUrl)
                            }

                            Item { Layout.fillWidth: true }

                            RenButton {
                                iconName: dlg.copiedConfLink ? "check" : "copy"
                                iconSize: 15
                                variant: "ghost"
                                Layout.preferredWidth: 30
                                Layout.preferredHeight: 30
                                ToolTip.visible: hovered
                                ToolTip.delay: 350
                                ToolTip.text: qsTr("Copy meeting link")
                                onClicked: {
                                    backend.copyToClipboard(dlg.currentEvent.conferenceUrl)
                                    dlg.copiedConfLink = true
                                    copyResetTimer.restart()
                                }
                            }
                        }

                        Label {
                            Layout.fillWidth: true
                            text: dlg.shortUrl(dlg.currentEvent.conferenceUrl)
                            font.pixelSize: 11
                            color: dlg.mutedColor
                            elide: Text.ElideRight
                        }
                    }
                }

                // 3. Location
                RowLayout {
                    visible: (dlg.currentEvent.location || "") !== ""
                    Layout.fillWidth: true
                    spacing: 12

                    Item {
                        Layout.preferredWidth: 22
                        Layout.preferredHeight: 22
                        Layout.alignment: Qt.AlignTop

                        RenIcon {
                            anchors.centerIn: parent
                            name: "map-pin"
                            iconSize: 16
                            color: dlg.mutedColor
                        }
                    }

                    Label {
                        Layout.fillWidth: true
                        text: dlg.currentEvent.location || ""
                        font.pixelSize: 13
                        color: theme.foreground
                        wrapMode: Text.Wrap
                    }

                    RenButton {
                        iconName: dlg.copiedLocation ? "check" : "copy"
                        iconSize: 14
                        variant: "ghost"
                        Layout.preferredWidth: 28
                        Layout.preferredHeight: 28
                        ToolTip.visible: hovered
                        ToolTip.delay: 350
                        ToolTip.text: qsTr("Copy location")
                        onClicked: {
                            backend.copyToClipboard(dlg.currentEvent.location || "")
                            dlg.copiedLocation = true
                            copyResetTimer.restart()
                        }
                    }
                }

                // 4. Guests / Attendees with colored status symbols
                RowLayout {
                    visible: (dlg.currentEvent.attendees || []).length > 0
                    Layout.fillWidth: true
                    spacing: 12

                    Item {
                        Layout.preferredWidth: 22
                        Layout.preferredHeight: 22
                        Layout.alignment: Qt.AlignTop

                        RenIcon {
                            anchors.centerIn: parent
                            name: "users"
                            iconSize: 16
                            color: dlg.mutedColor
                        }
                    }

                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 4

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 6

                            ColumnLayout {
                                Layout.fillWidth: true
                                spacing: 1

                                Label {
                                    text: qsTr("%1 guests").arg((dlg.currentEvent.attendees || []).length)
                                    font.pixelSize: 13
                                    font.weight: Font.Medium
                                    color: theme.foreground
                                }

                                Label {
                                    visible: text !== ""
                                    text: dlg.guestSummaryText(dlg.currentEvent.attendees)
                                    font.pixelSize: 11
                                    color: dlg.mutedColor
                                }
                            }

                            RenButton {
                                iconName: dlg.copiedGuests ? "check" : "copy"
                                iconSize: 14
                                variant: "ghost"
                                Layout.preferredWidth: 28
                                Layout.preferredHeight: 28
                                ToolTip.visible: hovered
                                ToolTip.delay: 350
                                ToolTip.text: qsTr("Copy guest emails")
                                onClicked: {
                                    const list = dlg.currentEvent.attendees || []
                                    const emails = []
                                    for (let i = 0; i < list.length; ++i) {
                                        if (list[i].email) emails.push(list[i].email)
                                    }
                                    backend.copyToClipboard(emails.join(", "))
                                    dlg.copiedGuests = true
                                    copyResetTimer.restart()
                                }
                            }
                        }

                        ScrollView {
                            id: guestScroll
                            Layout.fillWidth: true
                            Layout.topMargin: 4
                            Layout.preferredHeight: Math.min(184, (dlg.currentEvent.attendees || []).length * 26)
                            clip: true
                            ScrollBar.horizontal.policy: ScrollBar.AlwaysOff

                            ColumnLayout {
                                width: guestScroll.availableWidth
                                spacing: 4

                                Repeater {
                                    model: dlg.currentEvent.attendees || []

                                    delegate: RowLayout {
                                        id: guestRow
                                        required property var modelData
                                        readonly property string st: (modelData.status || "").toLowerCase()
                                        readonly property bool isAccepted: st === "accepted"
                                        readonly property bool isDeclined: st === "declined"
                                        readonly property bool isTentative: st === "tentative"
                                        readonly property bool isOrg: (dlg.currentEvent.organizerEmail || "").toLowerCase() === (modelData.email || "").toLowerCase()
                                        Layout.fillWidth: true
                                        Layout.preferredHeight: 22
                                        spacing: 8

                                        // Colored square RSVP status badge with tooltip
                                        Rectangle {
                                            Layout.preferredWidth: 16
                                            Layout.preferredHeight: 16
                                            radius: 0
                                            color: guestRow.isAccepted
                                                ? Qt.alpha(dlg.acceptedColor, 0.20)
                                                : (guestRow.isDeclined
                                                    ? Qt.alpha(dlg.declinedColor, 0.20)
                                                    : (guestRow.isTentative
                                                        ? Qt.alpha(dlg.tentativeColor, 0.20)
                                                        : "transparent"))
                                            border.width: 1
                                            border.color: guestRow.isAccepted
                                                ? dlg.acceptedColor
                                                : (guestRow.isDeclined
                                                    ? dlg.declinedColor
                                                    : (guestRow.isTentative
                                                        ? dlg.tentativeColor
                                                        : Qt.alpha(theme.foreground, 0.28)))

                                            HoverHandler { id: badgeHover }
                                            ToolTip.visible: badgeHover.hovered
                                            ToolTip.delay: 150
                                            ToolTip.text: dlg.guestStatusLabel(guestRow.st)

                                            RenIcon {
                                                visible: guestRow.isAccepted || guestRow.isDeclined || guestRow.isTentative
                                                anchors.centerIn: parent
                                                name: guestRow.isAccepted ? "check" : (guestRow.isDeclined ? "close" : "question")
                                                iconSize: 11
                                                color: guestRow.isAccepted
                                                    ? dlg.acceptedColor
                                                    : (guestRow.isDeclined ? dlg.declinedColor : dlg.tentativeColor)
                                            }

                                            // Pending / awaiting response: three crisp horizontal dots
                                            Row {
                                                visible: !guestRow.isAccepted && !guestRow.isDeclined && !guestRow.isTentative
                                                anchors.centerIn: parent
                                                spacing: 2

                                                Repeater {
                                                    model: 3
                                                    delegate: Rectangle {
                                                        width: 2
                                                        height: 2
                                                        radius: 0
                                                        color: dlg.mutedColor
                                                    }
                                                }
                                            }
                                        }

                                        Label {
                                            Layout.fillWidth: true
                                            text: (guestRow.modelData.name && guestRow.modelData.name !== "")
                                                ? guestRow.modelData.name
                                                : (guestRow.modelData.email || "")
                                            font.pixelSize: 12
                                            font.strikeout: guestRow.isDeclined
                                            color: guestRow.isDeclined
                                                ? dlg.mutedColor
                                                : (guestRow.isAccepted ? theme.foreground : Qt.alpha(theme.foreground, 0.78))
                                            elide: Text.ElideRight
                                        }

                                        Label {
                                            visible: guestRow.isOrg
                                            text: qsTr("Organizer")
                                            font.pixelSize: 10
                                            color: dlg.mutedColor
                                        }
                                    }
                                }
                            }
                        }
                    }
                }

                // 5. Description
                RowLayout {
                    visible: (dlg.currentEvent.description || "") !== ""
                    Layout.fillWidth: true
                    spacing: 12

                    Item {
                        Layout.preferredWidth: 22
                        Layout.preferredHeight: 22
                        Layout.alignment: Qt.AlignTop

                        RenIcon {
                            anchors.centerIn: parent
                            name: "align-left"
                            iconSize: 16
                            color: dlg.mutedColor
                        }
                    }

                    ScrollView {
                        id: descScroll
                        Layout.fillWidth: true
                        Layout.maximumHeight: 130
                        clip: true
                        ScrollBar.horizontal.policy: ScrollBar.AlwaysOff

                        Label {
                            width: descScroll.availableWidth
                            text: dlg.currentEvent.description || ""
                            font.pixelSize: 12
                            color: Qt.alpha(theme.foreground, 0.85)
                            wrapMode: Text.Wrap
                        }
                    }
                }

                // 6. Reminders (supports multiple alerts)
                RowLayout {
                    id: remindersRow
                    readonly property var reminderList: dlg.sortedUniqueReminders(dlg.currentEvent.reminders)
                    visible: reminderList.length > 0
                    Layout.fillWidth: true
                    spacing: 12

                    Item {
                        Layout.preferredWidth: 22
                        Layout.preferredHeight: 20
                        Layout.alignment: Qt.AlignTop

                        RenIcon {
                            anchors.centerIn: parent
                            name: "bell"
                            iconSize: 15
                            color: dlg.mutedColor
                        }
                    }

                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 3

                        Repeater {
                            model: remindersRow.reminderList
                            delegate: Label {
                                required property var modelData
                                Layout.fillWidth: true
                                text: dlg.formatReminderMinutes(modelData)
                                font.pixelSize: 12
                                color: Qt.alpha(theme.foreground, 0.85)
                            }
                        }
                    }
                }

                // 7. Calendar / Room / Organizer (bottom detail row like Google Calendar)
                RowLayout {
                    visible: dlg.primaryCalendarLine() !== ""
                    Layout.fillWidth: true
                    spacing: 12

                    Item {
                        Layout.preferredWidth: 22
                        Layout.preferredHeight: 20
                        Layout.alignment: Qt.AlignTop

                        RenIcon {
                            anchors.centerIn: parent
                            name: "calendar"
                            iconSize: 15
                            color: dlg.mutedColor
                        }
                    }

                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 3

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 6

                            Rectangle {
                                visible: !dlg.hasSeparateOrganizer()
                                Layout.preferredWidth: 8
                                Layout.preferredHeight: 8
                                radius: 0
                                color: dlg.activeEventColor
                            }

                            Label {
                                Layout.fillWidth: true
                                text: dlg.primaryCalendarLine()
                                font.pixelSize: 13
                                color: theme.foreground
                                elide: Text.ElideRight
                            }
                        }

                        RowLayout {
                            visible: dlg.secondaryCalendarLine() !== ""
                            Layout.fillWidth: true
                            spacing: 6

                            Rectangle {
                                visible: dlg.hasSeparateOrganizer()
                                Layout.preferredWidth: 7
                                Layout.preferredHeight: 7
                                radius: 0
                                color: dlg.activeEventColor
                            }

                            Label {
                                Layout.fillWidth: true
                                text: dlg.secondaryCalendarLine()
                                font.pixelSize: 11
                                color: dlg.mutedColor
                                elide: Text.ElideRight
                            }
                        }
                    }
                }
            }

            // Bottom RSVP bar (separated cleanly like Google Calendar)
            Rectangle {
                visible: (dlg.currentEvent.rsvp || "") !== "" && !dlg.currentEvent.readOnly
                Layout.fillWidth: true
                Layout.preferredHeight: 1
                color: dlg.borderColor
            }

            RowLayout {
                visible: (dlg.currentEvent.rsvp || "") !== "" && !dlg.currentEvent.readOnly
                Layout.fillWidth: true
                Layout.leftMargin: 18
                Layout.rightMargin: 18
                Layout.topMargin: 10
                Layout.bottomMargin: 12
                spacing: 6

                Label {
                    text: qsTr("Going?")
                    font.pixelSize: 12
                    font.weight: Font.Medium
                    color: dlg.mutedColor
                }

                Item { Layout.fillWidth: true }

                RenButton {
                    objectName: "rsvpYesButton"
                    iconName: "check"
                    iconSize: 12
                    text: qsTr("Yes")
                    variant: dlg.currentEvent.rsvp === "accepted" ? "active" : "secondary"
                    uppercase: true
                    onClicked: dlg.applyRsvp("accepted")
                }

                RenButton {
                    objectName: "rsvpMaybeButton"
                    iconName: "question"
                    iconSize: 12
                    text: qsTr("Maybe")
                    variant: dlg.currentEvent.rsvp === "tentative" ? "active" : "secondary"
                    uppercase: true
                    onClicked: dlg.applyRsvp("tentative")
                }

                RenButton {
                    objectName: "rsvpNoButton"
                    iconName: "close"
                    iconSize: 12
                    text: qsTr("No")
                    variant: dlg.currentEvent.rsvp === "declined" ? "active" : "secondary"
                    uppercase: true
                    onClicked: dlg.applyRsvp("declined")
                }
            }
        }

        // ============================================================
        // CREATE / EDIT MODE — Structured Google-style 2-column form
        // ============================================================
        ColumnLayout {
            visible: dlg.editMode
            Layout.fillWidth: true
            spacing: 0

            // Top bar
            RowLayout {
                Layout.fillWidth: true
                Layout.leftMargin: 18
                Layout.rightMargin: 10
                Layout.topMargin: 12
                Layout.bottomMargin: 8
                spacing: 8

                Label {
                    Layout.fillWidth: true
                    text: dlg.isCreating ? qsTr("New event") : qsTr("Edit event")
                    font.pixelSize: 13
                    font.weight: Font.DemiBold
                    font.capitalization: Font.AllUppercase
                    color: dlg.mutedColor
                }

                RenButton {
                    iconName: "close"
                    iconSize: 15
                    variant: "ghost"
                    Layout.preferredWidth: 28
                    Layout.preferredHeight: 28
                    onClicked: dlg.close()
                }
            }

            ScrollView {
                id: editScroll
                Layout.fillWidth: true
                Layout.maximumHeight: 560
                clip: true
                ScrollBar.horizontal.policy: ScrollBar.AlwaysOff

                ColumnLayout {
                    width: editScroll.availableWidth - 36
                    x: 18
                    spacing: 10

                    // Natural-language quick-add bar (create mode only)
                    RowLayout {
                        visible: dlg.isCreating
                        Layout.fillWidth: true
                        spacing: 6

                        RenInput {
                            id: quickAddField
                            objectName: "quickAddField"
                            Layout.fillWidth: true
                            placeholderText: qsTr("Quick add: e.g. Lunch tomorrow 13:00-14:30 @Bistro")
                            onTextEdited: dlg.applyQuickAdd(false)
                            onAccepted: dlg.applyQuickAdd(true)
                        }

                        RenButton {
                            text: qsTr("Parse")
                            variant: "secondary"
                            fontSize: 11
                            uppercase: true
                            enabled: quickAddField.text.trim() !== ""
                            onClicked: dlg.applyQuickAdd(false)
                        }
                    }

                    // 1. Title row with calendar color square
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 12

                        Item {
                            Layout.preferredWidth: 22
                            Layout.preferredHeight: 32

                            Rectangle {
                                anchors.centerIn: parent
                                width: 13
                                height: 13
                                radius: 0
                                color: dlg.activeEventColor
                            }
                        }

                        RenInput {
                            id: summaryField
                            objectName: "eventSummaryField"
                            Layout.fillWidth: true
                            placeholderText: qsTr("Add title")
                            onAccepted: dlg.save()
                        }
                    }

                    // 2. Date / Time / All-day / Timezone block
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 12

                        Item {
                            Layout.preferredWidth: 22
                            Layout.preferredHeight: 32
                            Layout.alignment: Qt.AlignTop

                            RenIcon {
                                anchors.centerIn: parent
                                name: "clock"
                                iconSize: 16
                                color: dlg.mutedColor
                            }
                        }

                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 6

                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 6

                                RenInput {
                                    id: startDateField
                                    Layout.fillWidth: true
                                    placeholderText: qsTr("Start date (YYYY-MM-DD)")
                                    onTextEdited: {
                                        const keepIdx = rruleCombo.currentIndex
                                        dlg.rrulePresets = dlg.buildRrulePresets(text)
                                        rruleCombo.currentIndex = keepIdx
                                    }
                                }

                                RenInput {
                                    id: startTimeField
                                    visible: !allDayCheck.checked
                                    Layout.preferredWidth: 74
                                    placeholderText: qsTr("Start (HH:MM)")
                                }

                                Label {
                                    visible: !allDayCheck.checked
                                    text: "–"
                                    color: dlg.mutedColor
                                }

                                RenInput {
                                    id: endTimeField
                                    visible: !allDayCheck.checked
                                    Layout.preferredWidth: 74
                                    placeholderText: qsTr("End (HH:MM)")
                                }

                                RenInput {
                                    id: endDateField
                                    Layout.fillWidth: true
                                    placeholderText: qsTr("End date (YYYY-MM-DD)")
                                }
                            }

                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 8

                                RenCheckBox {
                                    id: allDayCheck
                                    text: qsTr("All day")
                                }

                                Item { Layout.fillWidth: true }

                                RenInput {
                                    id: tzField
                                    visible: !allDayCheck.checked
                                    Layout.preferredWidth: 190
                                    placeholderText: qsTr("Timezone (IANA)")
                                }
                            }
                        }
                    }

                    // 3. Structured Recurrence Editor (no raw RRULE!)
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 12

                        Item {
                            Layout.preferredWidth: 22
                            Layout.preferredHeight: 32
                            Layout.alignment: Qt.AlignTop

                            RenIcon {
                                anchors.centerIn: parent
                                name: "repeat"
                                iconSize: 15
                                color: dlg.mutedColor
                            }
                        }

                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 8

                            ComboBox {
                                id: rruleCombo
                                Layout.fillWidth: true
                                Layout.preferredHeight: 32
                                font.pixelSize: 12
                                model: dlg.rrulePresets
                                textRole: "label"
                                Material.roundedScale: Material.NotRounded
                                background: Rectangle {
                                    radius: 0
                                    color: Qt.alpha(theme.foreground, 0.05)
                                    border.width: 1
                                    border.color: dlg.borderColor
                                }
                            }

                            // Custom recurrence builder panel
                            Rectangle {
                                visible: rruleCombo.currentIndex === dlg.rrulePresets.length - 1
                                Layout.fillWidth: true
                                implicitHeight: customRecCol.implicitHeight + 16
                                radius: 0
                                color: dlg.surfaceBg
                                border.color: dlg.borderColor
                                border.width: 1

                                ColumnLayout {
                                    id: customRecCol
                                    anchors.fill: parent
                                    anchors.margins: 8
                                    spacing: 8

                                    // Repeat every N [day(s)/week(s)/month(s)/year(s)]
                                    RowLayout {
                                        Layout.fillWidth: true
                                        spacing: 6

                                        Label {
                                            text: qsTr("Repeat every")
                                            font.pixelSize: 12
                                            color: dlg.mutedColor
                                        }

                                        RenInput {
                                            id: recIntervalField
                                            Layout.preferredWidth: 52
                                            text: "1"
                                            onTextEdited: {
                                                const v = parseInt(text, 10)
                                                if (!isNaN(v) && v >= 1) dlg.recInterval = v
                                            }
                                        }

                                        ComboBox {
                                            id: customFreqCombo
                                            Layout.fillWidth: true
                                            Layout.preferredHeight: 30
                                            font.pixelSize: 12
                                            model: dlg.customFreqOptions
                                            textRole: "label"
                                            Material.roundedScale: Material.NotRounded
                                            onActivated: function(idx) {
                                                if (idx >= 0 && idx < dlg.customFreqOptions.length)
                                                    dlg.recFreq = dlg.customFreqOptions[idx].code
                                            }
                                            background: Rectangle {
                                                radius: 0
                                                color: Qt.alpha(theme.foreground, 0.05)
                                                border.width: 1
                                                border.color: dlg.borderColor
                                            }
                                        }
                                    }

                                    // Weekday selector when repeating weekly
                                    RowLayout {
                                        visible: dlg.recFreq === "WEEKLY"
                                        Layout.fillWidth: true
                                        spacing: 4

                                        Label {
                                            text: qsTr("Repeat on")
                                            font.pixelSize: 12
                                            color: dlg.mutedColor
                                            rightPadding: 4
                                        }

                                        Repeater {
                                            model: dlg.weekDayButtons
                                            delegate: RenButton {
                                                required property var modelData
                                                readonly property bool activeDay: dlg.recByDays.indexOf(modelData.code) >= 0
                                                Layout.preferredWidth: 30
                                                Layout.preferredHeight: 28
                                                text: modelData.label
                                                fontSize: 11
                                                variant: activeDay ? "active" : "secondary"
                                                onClicked: dlg.toggleRecDay(modelData.code)
                                            }
                                        }

                                        Item { Layout.fillWidth: true }
                                    }

                                    // Ends: Never / On date / After N times
                                    RowLayout {
                                        Layout.fillWidth: true
                                        spacing: 6

                                        Label {
                                            text: qsTr("Ends")
                                            font.pixelSize: 12
                                            color: dlg.mutedColor
                                            rightPadding: 4
                                        }

                                        RenButton {
                                            text: qsTr("Never")
                                            fontSize: 11
                                            variant: dlg.recEndMode === "never" ? "active" : "secondary"
                                            onClicked: dlg.recEndMode = "never"
                                        }

                                        RenButton {
                                            text: qsTr("On date")
                                            fontSize: 11
                                            variant: dlg.recEndMode === "until" ? "active" : "secondary"
                                            onClicked: {
                                                dlg.recEndMode = "until"
                                                if (recUntilField.text.trim() === "")
                                                    recUntilField.text = endDateField.text || startDateField.text
                                            }
                                        }

                                        RenButton {
                                            text: qsTr("After")
                                            fontSize: 11
                                            variant: dlg.recEndMode === "count" ? "active" : "secondary"
                                            onClicked: dlg.recEndMode = "count"
                                        }

                                        Item { Layout.fillWidth: true }
                                    }

                                    RowLayout {
                                        visible: dlg.recEndMode === "until"
                                        Layout.fillWidth: true
                                        spacing: 6

                                        RenInput {
                                            id: recUntilField
                                            Layout.preferredWidth: 140
                                            placeholderText: "YYYY-MM-DD"
                                            onTextEdited: dlg.recUntilDate = text.trim()
                                        }
                                    }

                                    RowLayout {
                                        visible: dlg.recEndMode === "count"
                                        Layout.fillWidth: true
                                        spacing: 6

                                        RenInput {
                                            id: recCountField
                                            Layout.preferredWidth: 64
                                            text: "10"
                                            onTextEdited: {
                                                const v = parseInt(text, 10)
                                                if (!isNaN(v) && v >= 1) dlg.recCount = v
                                            }
                                        }

                                        Label {
                                            text: qsTr("occurrences")
                                            font.pixelSize: 12
                                            color: dlg.mutedColor
                                        }
                                    }

                                    // Live human-readable summary of the custom rule
                                    Label {
                                        Layout.fillWidth: true
                                        text: backend.describeRrule(dlg.currentRruleValue(), startDateField.text)
                                        font.pixelSize: 11
                                        font.italic: true
                                        color: theme.accent
                                        wrapMode: Text.Wrap
                                    }
                                }
                            }
                        }
                    }

                    // 4. Location
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 12

                        Item {
                            Layout.preferredWidth: 22
                            Layout.preferredHeight: 32

                            RenIcon {
                                anchors.centerIn: parent
                                name: "map-pin"
                                iconSize: 16
                                color: dlg.mutedColor
                            }
                        }

                        RenInput {
                            id: locationField
                            Layout.fillWidth: true
                            placeholderText: qsTr("Add location")
                        }
                    }

                    // 5. Guests / Attendees with removable chips + autocomplete
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 12

                        Item {
                            Layout.preferredWidth: 22
                            Layout.preferredHeight: 32
                            Layout.alignment: Qt.AlignTop

                            RenIcon {
                                anchors.centerIn: parent
                                name: "users"
                                iconSize: 16
                                color: dlg.mutedColor
                            }
                        }

                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 6

                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 6

                                RenInput {
                                    id: attendeesField
                                    Layout.fillWidth: true
                                    placeholderText: qsTr("Add guests (email)")
                                    onAccepted: {
                                        dlg.addAttendeeEmails(text)
                                        text = ""
                                    }
                                }

                                RenButton {
                                    text: qsTr("Add")
                                    variant: "secondary"
                                    fontSize: 11
                                    uppercase: true
                                    enabled: attendeesField.text.trim().indexOf("@") > 0
                                    onClicked: {
                                        dlg.addAttendeeEmails(attendeesField.text)
                                        attendeesField.text = ""
                                    }
                                }
                            }

                            // Autocomplete contact suggestions
                            Flow {
                                readonly property var suggestions: dlg.contactSuggestions()
                                visible: suggestions.length > 0
                                Layout.fillWidth: true
                                spacing: 4

                                Repeater {
                                    model: parent.suggestions
                                    delegate: RenButton {
                                        required property string modelData
                                        text: modelData
                                        fontSize: 11
                                        variant: "secondary"
                                        onClicked: {
                                            dlg.addAttendeeEmails(modelData)
                                            attendeesField.text = ""
                                            attendeesField.forceActiveFocus()
                                        }
                                    }
                                }
                            }

                            // Added guests list with status icons and remove button
                            Flow {
                                visible: dlg.editAttendees.length > 0
                                Layout.fillWidth: true
                                spacing: 4

                                Repeater {
                                    model: dlg.editAttendees
                                    delegate: Rectangle {
                                        id: chip
                                        required property var modelData
                                        readonly property string st: (modelData.status || "").toLowerCase()
                                        height: 24
                                        width: chipRow.implicitWidth + 12
                                        radius: 0
                                        color: dlg.surfaceBg
                                        border.color: dlg.borderColor
                                        border.width: 1

                                        RowLayout {
                                            id: chipRow
                                            anchors.centerIn: parent
                                            spacing: 5

                                            Rectangle {
                                                Layout.preferredWidth: 6
                                                Layout.preferredHeight: 6
                                                radius: 0
                                                color: chip.st === "accepted"
                                                    ? dlg.acceptedColor
                                                    : (chip.st === "declined"
                                                        ? dlg.declinedColor
                                                        : (chip.st === "tentative" ? dlg.tentativeColor : dlg.mutedColor))

                                                HoverHandler { id: chipStatusHover }
                                                ToolTip.visible: chipStatusHover.hovered
                                                ToolTip.delay: 150
                                                ToolTip.text: dlg.guestStatusLabel(chip.st)
                                            }

                                            Label {
                                                text: chip.modelData.email
                                                font.pixelSize: 11
                                                color: theme.foreground
                                            }

                                            MouseArea {
                                                Layout.preferredWidth: 14
                                                Layout.preferredHeight: 14
                                                cursorShape: Qt.PointingHandCursor
                                                onClicked: dlg.removeAttendee(chip.modelData.email)

                                                RenIcon {
                                                    anchors.centerIn: parent
                                                    name: "close"
                                                    iconSize: 10
                                                    color: dlg.mutedColor
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }

                    // 6. Reminders (supports multiple alerts)
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 12

                        Item {
                            Layout.preferredWidth: 22
                            Layout.preferredHeight: 32
                            Layout.alignment: Qt.AlignTop

                            RenIcon {
                                anchors.centerIn: parent
                                name: "bell"
                                iconSize: 15
                                color: dlg.mutedColor
                            }
                        }

                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 6

                            Flow {
                                visible: dlg.editReminders.length > 0
                                Layout.fillWidth: true
                                spacing: 4

                                Repeater {
                                    model: dlg.editReminders
                                    delegate: Rectangle {
                                        id: remChip
                                        required property int modelData
                                        height: 24
                                        width: remChipRow.implicitWidth + 12
                                        radius: 0
                                        color: dlg.surfaceBg
                                        border.color: dlg.borderColor
                                        border.width: 1

                                        RowLayout {
                                            id: remChipRow
                                            anchors.centerIn: parent
                                            spacing: 6

                                            Label {
                                                text: dlg.formatReminderMinutes(remChip.modelData)
                                                font.pixelSize: 11
                                                color: theme.foreground
                                            }

                                            MouseArea {
                                                Layout.preferredWidth: 14
                                                Layout.preferredHeight: 14
                                                cursorShape: Qt.PointingHandCursor
                                                onClicked: dlg.removeEditReminder(remChip.modelData)

                                                RenIcon {
                                                    anchors.centerIn: parent
                                                    name: "close"
                                                    iconSize: 10
                                                    color: dlg.mutedColor
                                                }
                                            }
                                        }
                                    }
                                }
                            }

                            ComboBox {
                                id: reminderCombo
                                Layout.fillWidth: true
                                Layout.preferredHeight: 32
                                font.pixelSize: 12
                                model: dlg.reminderPresets
                                textRole: "label"
                                Material.roundedScale: Material.NotRounded
                                onActivated: function(idx) {
                                    if (idx > 0 && idx < dlg.reminderPresets.length) {
                                        dlg.addEditReminder(dlg.reminderPresets[idx].mins)
                                    }
                                    currentIndex = 0
                                }
                                background: Rectangle {
                                    radius: 0
                                    color: Qt.alpha(theme.foreground, 0.05)
                                    border.width: 1
                                    border.color: dlg.borderColor
                                }
                            }
                        }
                    }

                    // 7. Description
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 12

                        Item {
                            Layout.preferredWidth: 22
                            Layout.preferredHeight: 32
                            Layout.alignment: Qt.AlignTop

                            RenIcon {
                                anchors.centerIn: parent
                                name: "align-left"
                                iconSize: 15
                                color: dlg.mutedColor
                            }
                        }

                        Rectangle {
                            Layout.fillWidth: true
                            Layout.preferredHeight: 72
                            radius: 0
                            color: Qt.alpha(theme.foreground, 0.05)
                            border.width: 1
                            border.color: descArea.activeFocus ? theme.accent : dlg.borderColor

                            ScrollView {
                                anchors.fill: parent
                                anchors.margins: 4

                                TextArea {
                                    id: descArea
                                    placeholderText: qsTr("Add description")
                                    placeholderTextColor: Qt.alpha(theme.foreground, 0.45)
                                    color: theme.foreground
                                    font.pixelSize: 13
                                    wrapMode: TextArea.Wrap
                                    background: Item {}
                                }
                            }
                        }
                    }

                    // 8. Destination Calendar
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 12

                        Item {
                            Layout.preferredWidth: 22
                            Layout.preferredHeight: 32

                            RenIcon {
                                anchors.centerIn: parent
                                name: "calendar"
                                iconSize: 15
                                color: dlg.mutedColor
                            }
                        }

                        ComboBox {
                            id: calCombo
                            Layout.fillWidth: true
                            Layout.preferredHeight: 32
                            font.pixelSize: 12
                            model: backend.writableCalendars
                            textRole: "name"
                            Material.roundedScale: Material.NotRounded
                            background: Rectangle {
                                radius: 0
                                color: Qt.alpha(theme.foreground, 0.05)
                                border.width: 1
                                border.color: dlg.borderColor
                            }
                        }
                    }

                    Item { Layout.preferredHeight: 4 }
                }
            }

            // Footer Cancel / Save
            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: 1
                color: dlg.borderColor
            }

            RowLayout {
                Layout.fillWidth: true
                Layout.leftMargin: 18
                Layout.rightMargin: 18
                Layout.topMargin: 10
                Layout.bottomMargin: 12
                spacing: 8

                Item { Layout.fillWidth: true }

                RenButton {
                    text: qsTr("Cancel")
                    variant: "ghost"
                    uppercase: true
                    onClicked: dlg.close()
                }

                RenButton {
                    objectName: "saveEventButton"
                    text: qsTr("Save")
                    variant: "primary"
                    uppercase: true
                    enabled: summaryField.text.trim() !== "" && backend.writableCalendars.length > 0
                    onClicked: dlg.save()
                }
            }
        }
    }

    // Recurring event scope prompt (This / Following / All)
    Popup {
        id: scopePopup
        anchors.centerIn: Overlay.overlay
        modal: true
        focus: true
        padding: 18
        Material.roundedScale: Material.NotRounded

        background: Rectangle {
            color: dlg.popoverBg
            border.color: dlg.borderColor
            border.width: 1
            radius: 0
        }

        Overlay.modal: Rectangle {
            color: Qt.rgba(0, 0, 0, 0.5)
        }

        contentItem: ColumnLayout {
            implicitWidth: 300
            spacing: 10

            Label {
                text: dlg.pendingScopeAction === "delete"
                    ? qsTr("Delete recurring event")
                    : qsTr("Edit recurring event")
                font.pixelSize: 14
                font.weight: Font.DemiBold
                font.capitalization: Font.AllUppercase
                color: theme.foreground
            }

            RenButton {
                Layout.fillWidth: true
                text: qsTr("This event")
                variant: "secondary"
                onClicked: dlg.commitScope("this")
            }

            RenButton {
                Layout.fillWidth: true
                text: qsTr("This and following")
                variant: "secondary"
                onClicked: dlg.commitScope("following")
            }

            RenButton {
                Layout.fillWidth: true
                text: qsTr("All events")
                variant: dlg.pendingScopeAction === "delete" ? "destructive" : "secondary"
                onClicked: dlg.commitScope("all")
            }

            RenButton {
                Layout.fillWidth: true
                text: qsTr("Cancel")
                variant: "ghost"
                uppercase: true
                onClicked: scopePopup.close()
            }
        }
    }
}
