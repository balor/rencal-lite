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
    padding: 18
    header: null
    footer: null
    Material.roundedScale: Material.NotRounded

    property bool editMode: false
    property bool isCreating: false
    property var currentEvent: ({})
    property string pendingScopeAction: "" // "save" | "delete"
    property var pendingSavePayload: ({})

    readonly property color borderColor: Qt.alpha(theme.foreground, 0.15)
    readonly property color mutedColor: Qt.alpha(theme.foreground, 0.55)
    readonly property color popoverBg: Qt.tint(theme.background, Qt.alpha(theme.foreground, 0.04))

    readonly property var rrulePresets: [
        { label: qsTr("Does not repeat"), value: "" },
        { label: qsTr("Daily"), value: "FREQ=DAILY" },
        { label: qsTr("Weekdays"), value: "FREQ=WEEKLY;BYDAY=MO,TU,WE,TH,FR" },
        { label: qsTr("Weekly"), value: "FREQ=WEEKLY" },
        { label: qsTr("Monthly"), value: "FREQ=MONTHLY" },
        { label: qsTr("Yearly"), value: "FREQ=YEARLY" },
        { label: qsTr("Custom"), value: "__custom__" }
    ]

    readonly property var reminderPresets: [
        { label: qsTr("No reminder"), mins: -1 },
        { label: qsTr("At time of event"), mins: 0 },
        { label: qsTr("5 min before"), mins: 5 },
        { label: qsTr("10 min before"), mins: 10 },
        { label: qsTr("15 min before"), mins: 15 },
        { label: qsTr("30 min before"), mins: 30 },
        { label: qsTr("1 hour before"), mins: 60 },
        { label: qsTr("1 day before"), mins: 1440 }
    ]

    background: Rectangle {
        color: dlg.popoverBg
        border.color: dlg.borderColor
        border.width: 1
        radius: 0
    }

    Overlay.modal: Rectangle {
        color: Qt.rgba(0, 0, 0, 0.5)
    }

    function openForView(ev) {
        currentEvent = ev || ({})
        isCreating = false
        editMode = false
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
        for (let i = 0; i < cals.length; ++i) {
            if (cals[i].isDefault) { defaultSlug = cals[i].slug; break }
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

    function describeRrule(rule) {
        if (!rule) return ""
        for (let i = 0; i < rrulePresets.length; ++i) {
            if (rrulePresets[i].value === rule)
                return rrulePresets[i].label
        }
        if (rule.indexOf("FREQ=DAILY") === 0) return qsTr("Daily") + " (" + rule + ")"
        if (rule.indexOf("FREQ=WEEKLY") === 0) return qsTr("Weekly") + " (" + rule + ")"
        if (rule.indexOf("FREQ=MONTHLY") === 0) return qsTr("Monthly") + " (" + rule + ")"
        if (rule.indexOf("FREQ=YEARLY") === 0) return qsTr("Yearly") + " (" + rule + ")"
        return rule
    }

    function describeReminders(list) {
        if (!list || list.length === 0) return ""
        const m = list[0]
        for (let i = 0; i < reminderPresets.length; ++i) {
            if (reminderPresets[i].mins === m)
                return reminderPresets[i].label
        }
        return qsTr("%1 min before").arg(m)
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

        const atts = ev.attendees || []
        const emails = []
        for (let i = 0; i < atts.length; ++i) {
            if (atts[i].email) emails.push(atts[i].email)
        }
        attendeesField.text = emails.join(", ")

        // Populate recurrence preset
        const rule = ev.rrule || ""
        let ruleIdx = 0
        if (rule !== "") {
            let matched = false
            for (let i = 0; i < rrulePresets.length; ++i) {
                if (rrulePresets[i].value === rule) {
                    ruleIdx = i
                    matched = true
                    break
                }
            }
            if (!matched) {
                ruleIdx = rrulePresets.length - 1 // Custom
                customRruleField.text = rule
            } else {
                customRruleField.text = ""
            }
        } else {
            customRruleField.text = ""
        }
        rruleCombo.currentIndex = ruleIdx

        // Populate reminder preset
        const rems = ev.reminders || []
        let remIdx = 0
        if (rems.length > 0) {
            const firstM = rems[0]
            for (let i = 0; i < reminderPresets.length; ++i) {
                if (reminderPresets[i].mins === firstM) {
                    remIdx = i
                    break
                }
            }
        }
        reminderCombo.currentIndex = remIdx

        const cals = backend.writableCalendars
        let idx = 0
        for (let i = 0; i < cals.length; ++i) {
            if (cals[i].slug === ev.calendarSlug) { idx = i; break }
        }
        calCombo.currentIndex = idx
    }

    function currentRruleValue() {
        const idx = rruleCombo.currentIndex
        if (idx < 0 || idx >= rrulePresets.length) return ""
        const val = rrulePresets[idx].value
        if (val === "__custom__") return customRruleField.text.trim()
        return val
    }

    function currentRemindersValue() {
        const idx = reminderCombo.currentIndex
        if (idx <= 0 || idx >= reminderPresets.length) return []
        return [reminderPresets[idx].mins]
    }

    function parseAttendeesList() {
        const raw = attendeesField.text.split(/[,;\s]+/)
        const out = []
        for (let i = 0; i < raw.length; ++i) {
            const e = raw[i].trim()
            if (e !== "" && e.indexOf("@") > 0)
                out.push(e)
        }
        return out
    }

    function contactSuggestions() {
        const text = attendeesField.text
        const parts = text.split(",")
        const last = parts[parts.length - 1].trim().toLowerCase()
        if (last.length < 2) return []
        const all = backend.knownContacts || []
        const hits = []
        for (let i = 0; i < all.length && hits.length < 4; ++i) {
            const c = all[i]
            if (c.toLowerCase().indexOf(last) >= 0 && text.toLowerCase().indexOf(c.toLowerCase()) < 0)
                hits.push(c)
        }
        return hits
    }

    function appendSuggestedContact(email) {
        const parts = attendeesField.text.split(",")
        parts[parts.length - 1] = " " + email
        attendeesField.text = parts.map(function(p) { return p.trim() }).filter(function(p) { return p !== "" }).join(", ") + ", "
        attendeesField.forceActiveFocus()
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
            attendees: parseAttendeesList(),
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
        implicitWidth: 440
        spacing: 12

        // VIEW MODE
        ColumnLayout {
            visible: !dlg.editMode
            Layout.fillWidth: true
            spacing: 10

            RowLayout {
                Layout.fillWidth: true
                spacing: 8

                Rectangle {
                    Layout.preferredWidth: 10
                    Layout.preferredHeight: 10
                    radius: 0
                    color: dlg.currentEvent.color || theme.accent
                }

                Label {
                    Layout.fillWidth: true
                    text: dlg.currentEvent.calendarName || ""
                    font.pixelSize: 12
                    color: dlg.mutedColor
                    elide: Text.ElideRight
                }
            }

            Label {
                Layout.fillWidth: true
                text: dlg.currentEvent.summary || qsTr("(Untitled)")
                font.pixelSize: 17
                font.weight: Font.DemiBold
                color: theme.foreground
                wrapMode: Text.Wrap
            }

            Label {
                Layout.fillWidth: true
                text: {
                    const sd = dlg.currentEvent.startDate || ""
                    const ed = dlg.currentEvent.endDate || sd
                    if (dlg.currentEvent.isAllDay)
                        return sd === ed ? (sd + " · " + qsTr("All day")) : (sd + " – " + ed + " · " + qsTr("All day"))
                    const st = dlg.currentEvent.startTimeLabel || ""
                    const et = dlg.currentEvent.endTimeLabel || ""
                    const tz = dlg.currentEvent.tzid && dlg.currentEvent.tzid !== backend.viewerTzid
                        ? (" (" + dlg.currentEvent.tzid + ")")
                        : ""
                    return sd + "  " + st + " – " + et + tz
                }
                font.pixelSize: 13
                color: dlg.mutedColor
            }

            Label {
                visible: !!dlg.currentEvent.isRecurring
                Layout.fillWidth: true
                text: qsTr("Repeats: %1").arg(dlg.describeRrule(dlg.currentEvent.rrule) || qsTr("Recurring"))
                font.pixelSize: 12
                color: dlg.mutedColor
                elide: Text.ElideRight
            }

            Label {
                visible: (dlg.currentEvent.reminders || []).length > 0
                Layout.fillWidth: true
                text: qsTr("Reminder: %1").arg(dlg.describeReminders(dlg.currentEvent.reminders))
                font.pixelSize: 12
                color: dlg.mutedColor
            }

            Label {
                visible: (dlg.currentEvent.location || "") !== ""
                Layout.fillWidth: true
                text: qsTr("Location: %1").arg(dlg.currentEvent.location || "")
                font.pixelSize: 12
                color: theme.foreground
                wrapMode: Text.Wrap
            }

            RowLayout {
                visible: (dlg.currentEvent.conferenceUrl || "") !== ""
                Layout.fillWidth: true
                spacing: 8

                RenButton {
                    text: qsTr("Join meeting")
                    variant: "primary"
                    uppercase: true
                    onClicked: backend.openExternalUrl(dlg.currentEvent.conferenceUrl)
                }

                RenButton {
                    text: qsTr("Copy link")
                    variant: "secondary"
                    uppercase: true
                    onClicked: backend.copyToClipboard(dlg.currentEvent.conferenceUrl)
                }
            }

            // RSVP bar for invited events
            RowLayout {
                visible: (dlg.currentEvent.rsvp || "") !== "" && !dlg.currentEvent.readOnly
                Layout.fillWidth: true
                spacing: 6

                Label {
                    text: qsTr("Going?")
                    font.pixelSize: 12
                    font.weight: Font.Medium
                    color: dlg.mutedColor
                    rightPadding: 4
                }

                RenButton {
                    objectName: "rsvpYesButton"
                    text: qsTr("Yes")
                    variant: dlg.currentEvent.rsvp === "accepted" ? "active" : "secondary"
                    uppercase: true
                    onClicked: dlg.applyRsvp("accepted")
                }

                RenButton {
                    objectName: "rsvpMaybeButton"
                    text: qsTr("Maybe")
                    variant: dlg.currentEvent.rsvp === "tentative" ? "active" : "secondary"
                    uppercase: true
                    onClicked: dlg.applyRsvp("tentative")
                }

                RenButton {
                    objectName: "rsvpNoButton"
                    text: qsTr("No")
                    variant: dlg.currentEvent.rsvp === "declined" ? "active" : "secondary"
                    uppercase: true
                    onClicked: dlg.applyRsvp("declined")
                }

                Item { Layout.fillWidth: true }
            }

            ScrollView {
                visible: (dlg.currentEvent.description || "") !== ""
                Layout.fillWidth: true
                Layout.maximumHeight: 150
                clip: true

                Label {
                    width: 416
                    text: dlg.currentEvent.description || ""
                    font.pixelSize: 12
                    color: theme.foreground
                    wrapMode: Text.Wrap
                }
            }

            ColumnLayout {
                visible: (dlg.currentEvent.attendees || []).length > 0
                Layout.fillWidth: true
                spacing: 4

                Label {
                    text: qsTr("Attendees")
                    font.pixelSize: 11
                    font.weight: Font.DemiBold
                    font.capitalization: Font.AllUppercase
                    color: dlg.mutedColor
                }

                Repeater {
                    model: (dlg.currentEvent.attendees || []).slice(0, 6)
                    delegate: Label {
                        required property var modelData
                        Layout.fillWidth: true
                        text: (modelData.name ? (modelData.name + " <" + modelData.email + ">") : modelData.email)
                            + (modelData.status ? (" · " + modelData.status) : "")
                        font.pixelSize: 11
                        color: theme.foreground
                        elide: Text.ElideRight
                    }
                }
            }

            RowLayout {
                Layout.fillWidth: true
                spacing: 8

                RenButton {
                    visible: !dlg.currentEvent.readOnly
                    text: qsTr("Delete")
                    variant: "ghost"
                    uppercase: true
                    onClicked: dlg.requestDelete()
                }

                Item { Layout.fillWidth: true }

                RenButton {
                    visible: !dlg.currentEvent.readOnly
                    text: qsTr("Edit")
                    variant: "secondary"
                    uppercase: true
                    onClicked: {
                        dlg.editMode = true
                        summaryField.forceActiveFocus()
                    }
                }

                RenButton {
                    text: qsTr("Close")
                    variant: "secondary"
                    uppercase: true
                    onClicked: dlg.close()
                }
            }
        }

        // CREATE / EDIT MODE
        ColumnLayout {
            visible: dlg.editMode
            Layout.fillWidth: true
            spacing: 8

            Label {
                text: dlg.isCreating ? qsTr("New event") : qsTr("Edit event")
                font.pixelSize: 14
                font.weight: Font.DemiBold
                font.capitalization: Font.AllUppercase
                color: theme.foreground
            }

            // Natural-language quick-add bar (create mode only)
            ColumnLayout {
                visible: dlg.isCreating
                Layout.fillWidth: true
                spacing: 4

                RowLayout {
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
            }

            RenInput {
                id: summaryField
                objectName: "eventSummaryField"
                Layout.fillWidth: true
                placeholderText: qsTr("Title")
                onAccepted: dlg.save()
            }

            ComboBox {
                id: calCombo
                Layout.fillWidth: true
                Layout.preferredHeight: 32
                font.pixelSize: 13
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

            RowLayout {
                Layout.fillWidth: true
                spacing: 10

                RenCheckBox {
                    id: allDayCheck
                    text: qsTr("All day")
                }

                Item { Layout.fillWidth: true }

                RenInput {
                    id: tzField
                    visible: !allDayCheck.checked
                    Layout.preferredWidth: 185
                    placeholderText: qsTr("Timezone (IANA)")
                }
            }

            RowLayout {
                Layout.fillWidth: true
                spacing: 8

                RenInput {
                    id: startDateField
                    Layout.fillWidth: true
                    placeholderText: qsTr("Start date (YYYY-MM-DD)")
                }

                RenInput {
                    id: startTimeField
                    visible: !allDayCheck.checked
                    Layout.preferredWidth: 96
                    placeholderText: qsTr("Start (HH:MM)")
                }
            }

            RowLayout {
                Layout.fillWidth: true
                spacing: 8

                RenInput {
                    id: endDateField
                    Layout.fillWidth: true
                    placeholderText: qsTr("End date (YYYY-MM-DD)")
                }

                RenInput {
                    id: endTimeField
                    visible: !allDayCheck.checked
                    Layout.preferredWidth: 96
                    placeholderText: qsTr("End (HH:MM)")
                }
            }

            // Recurrence + Reminder row
            RowLayout {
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

                ComboBox {
                    id: reminderCombo
                    Layout.fillWidth: true
                    Layout.preferredHeight: 32
                    font.pixelSize: 12
                    model: dlg.reminderPresets
                    textRole: "label"
                    Material.roundedScale: Material.NotRounded
                    background: Rectangle {
                        radius: 0
                        color: Qt.alpha(theme.foreground, 0.05)
                        border.width: 1
                        border.color: dlg.borderColor
                    }
                }
            }

            RenInput {
                id: customRruleField
                visible: rruleCombo.currentIndex === dlg.rrulePresets.length - 1
                Layout.fillWidth: true
                placeholderText: qsTr("RRULE (e.g. FREQ=WEEKLY;INTERVAL=2)")
            }

            RenInput {
                id: locationField
                Layout.fillWidth: true
                placeholderText: qsTr("Location")
            }

            RenInput {
                id: attendeesField
                Layout.fillWidth: true
                placeholderText: qsTr("Attendees (comma-separated emails)")
            }

            // Clickable contact suggestions from existing events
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
                        onClicked: dlg.appendSuggestedContact(modelData)
                    }
                }
            }

            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: 74
                radius: 0
                color: Qt.alpha(theme.foreground, 0.05)
                border.width: 1
                border.color: descArea.activeFocus ? theme.accent : dlg.borderColor

                ScrollView {
                    anchors.fill: parent
                    anchors.margins: 4

                    TextArea {
                        id: descArea
                        placeholderText: qsTr("Description")
                        placeholderTextColor: Qt.alpha(theme.foreground, 0.45)
                        color: theme.foreground
                        font.pixelSize: 13
                        wrapMode: TextArea.Wrap
                        background: Item {}
                    }
                }
            }

            RowLayout {
                Layout.fillWidth: true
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
