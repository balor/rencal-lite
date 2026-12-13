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

    readonly property color borderColor: Qt.alpha(theme.foreground, 0.15)
    readonly property color mutedColor: Qt.alpha(theme.foreground, 0.55)
    readonly property color popoverBg: Qt.tint(theme.background, Qt.alpha(theme.foreground, 0.04))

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

    function openForCreate(dateKey, startMinutes, isAllDay, endDateKey, endMinutes) {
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
            calendarSlug: defaultSlug,
            summary: "",
            description: "",
            location: "",
            url: "",
            isAllDay: !!isAllDay,
            startDate: sDate,
            endDate: eDate,
            startMinutes: sMin,
            endMinutes: eMin,
            readOnly: false
        }
        isCreating = true
        editMode = true
        populateFields(currentEvent)
        open()
        summaryField.forceActiveFocus()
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
        const cals = backend.writableCalendars
        let idx = 0
        for (let i = 0; i < cals.length; ++i) {
            if (cals[i].slug === ev.calendarSlug) { idx = i; break }
        }
        calCombo.currentIndex = idx
    }

    function save() {
        const title = summaryField.text.trim()
        if (title === "") return
        const cals = backend.writableCalendars
        const chosenSlug = (calCombo.currentIndex >= 0 && calCombo.currentIndex < cals.length)
            ? cals[calCombo.currentIndex].slug
            : (currentEvent.calendarSlug || "")
        if (chosenSlug === "") return

        const payload = {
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
            endMinutes: parseMins(endTimeField.text, 600)
        }
        if (isCreating)
            backend.createEvent(payload)
        else
            backend.updateEvent(payload)
        close()
    }

    onClosed: {
        if (!isCreating)
            backend.clearSelectedEvent()
    }

    contentItem: ColumnLayout {
        implicitWidth: 420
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
                    return sd + "  " + st + " – " + et
                }
                font.pixelSize: 13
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

            RenButton {
                visible: (dlg.currentEvent.conferenceUrl || "") !== ""
                text: qsTr("Join meeting")
                variant: "primary"
                uppercase: true
                onClicked: backend.openExternalUrl(dlg.currentEvent.conferenceUrl)
            }

            ScrollView {
                visible: (dlg.currentEvent.description || "") !== ""
                Layout.fillWidth: true
                Layout.maximumHeight: 160
                clip: true

                Label {
                    width: 400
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
                    onClicked: {
                        backend.deleteEvent(dlg.currentEvent.calendarSlug, dlg.currentEvent.id)
                        dlg.close()
                    }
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
            spacing: 10

            Label {
                text: dlg.isCreating ? qsTr("New event") : qsTr("Edit event")
                font.pixelSize: 14
                font.weight: Font.DemiBold
                font.capitalization: Font.AllUppercase
                color: theme.foreground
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

            RenCheckBox {
                id: allDayCheck
                text: qsTr("All day")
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

            RenInput {
                id: locationField
                Layout.fillWidth: true
                placeholderText: qsTr("Location")
            }

            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: 84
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
}
