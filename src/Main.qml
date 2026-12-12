import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts

ApplicationWindow {
    id: win
    width: 1280
    height: 820
    minimumWidth: 820
    minimumHeight: 540
    visible: true
    title: "renCal"
    color: theme.background

    Material.theme: theme.light ? Material.Light : Material.Dark
    Material.accent: theme.accent
    Material.background: theme.background
    Material.foreground: theme.foreground

    readonly property bool rightToLeft: Qt.application.layoutDirection === Qt.RightToLeft
    readonly property color borderColor: Qt.alpha(theme.foreground, 0.15)
    readonly property color mutedColor: Qt.alpha(theme.foreground, 0.55)
    readonly property color hoverBg: Qt.alpha(theme.foreground, 0.06)
    readonly property color popoverBg: Qt.tint(theme.background, Qt.alpha(theme.foreground, 0.05))

    readonly property bool typing: eventDialog.opened || searchDialog.opened || settingsDialog.opened || overflowPopup.opened

    Shortcut { sequence: "Ctrl+B"; onActivated: backend.toggleSidebar() }
    Shortcut { sequence: "Ctrl+K"; onActivated: searchDialog.open() }
    Shortcut { sequence: "/"; enabled: !win.typing; onActivated: searchDialog.open() }
    Shortcut { sequence: "T"; enabled: !win.typing; onActivated: backend.goToday() }
    Shortcut { sequence: "Left"; enabled: !win.typing; onActivated: backend.navigatePrev() }
    Shortcut { sequence: "Right"; enabled: !win.typing; onActivated: backend.navigateNext() }
    Shortcut { sequence: "K"; enabled: !win.typing; onActivated: backend.navigatePrev() }
    Shortcut { sequence: "J"; enabled: !win.typing; onActivated: backend.navigateNext() }
    Shortcut { sequence: "M"; enabled: !win.typing; onActivated: backend.setViewMode(0) }
    Shortcut { sequence: "1"; enabled: !win.typing; onActivated: backend.setViewMode(0) }
    Shortcut { sequence: "W"; enabled: !win.typing; onActivated: backend.setViewMode(1) }
    Shortcut { sequence: "2"; enabled: !win.typing; onActivated: backend.setViewMode(1) }
    Shortcut { sequence: "D"; enabled: !win.typing; onActivated: backend.setViewMode(2) }
    Shortcut { sequence: "3"; enabled: !win.typing; onActivated: backend.setViewMode(2) }
    Shortcut { sequence: "N"; enabled: !win.typing; onActivated: eventDialog.openForCreate(backend.activeDateKey, 9 * 60, false) }
    Shortcut { sequence: "C"; enabled: !win.typing; onActivated: eventDialog.openForCreate(backend.activeDateKey, 9 * 60, false) }
    Shortcut { sequence: "S"; enabled: !win.typing; onActivated: backend.syncNow() }
    Shortcut { sequence: ","; enabled: !win.typing; onActivated: settingsDialog.open() }
    Shortcut { sequence: "?"; enabled: !win.typing; onActivated: help.opened ? help.close() : help.open() }
    Shortcut { sequence: "Q"; enabled: !win.typing && !help.opened; onActivated: Qt.quit() }

    function openEventByKey(key) {
        backend.selectEvent(key)
        const ev = backend.selectedEvent
        if (ev && ev.key)
            eventDialog.openForView(ev)
    }

    Item {
        anchors.fill: parent
        LayoutMirroring.enabled: win.rightToLeft
        LayoutMirroring.childrenInherit: true

        ColumnLayout {
            anchors.fill: parent
            spacing: 0

            // Top Toolbar (renCal compact 44px bar)
            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: 44
                color: theme.background

                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 10
                    anchors.rightMargin: 10
                    spacing: 6

                    RenButton {
                        objectName: "sidebarToggle"
                        text: backend.sidebarVisible ? "◧" : "◨"
                        variant: "ghost"
                        fontSize: 15
                        Layout.preferredWidth: 32
                        ToolTip.visible: hovered
                        ToolTip.delay: 350
                        ToolTip.text: qsTr("Toggle sidebar (Ctrl+B)")
                        onClicked: backend.toggleSidebar()
                    }

                    RenButton {
                        objectName: "todayButton"
                        text: qsTr("Today")
                        variant: "secondary"
                        uppercase: true
                        onClicked: backend.goToday()
                    }

                    RenButton {
                        objectName: "prevButton"
                        text: "‹"
                        variant: "ghost"
                        fontSize: 17
                        Layout.preferredWidth: 30
                        onClicked: backend.navigatePrev()
                    }

                    RenButton {
                        objectName: "nextButton"
                        text: "›"
                        variant: "ghost"
                        fontSize: 17
                        Layout.preferredWidth: 30
                        onClicked: backend.navigateNext()
                    }

                    Label {
                        objectName: "headerTitle"
                        text: backend.headerTitle
                        font.pixelSize: 15
                        font.weight: Font.DemiBold
                        font.capitalization: Font.AllUppercase
                        color: theme.foreground
                        leftPadding: 4
                    }

                    Item { Layout.fillWidth: true }

                    // View mode switcher: Month / Week / Day
                    RowLayout {
                        spacing: 2

                        RenButton {
                            objectName: "monthModeButton"
                            text: qsTr("Month")
                            variant: backend.viewMode === 0 ? "active" : "ghost"
                            uppercase: true
                            onClicked: backend.setViewMode(0)
                        }

                        RenButton {
                            objectName: "weekModeButton"
                            text: qsTr("Week")
                            variant: backend.viewMode === 1 ? "active" : "ghost"
                            uppercase: true
                            onClicked: backend.setViewMode(1)
                        }

                        RenButton {
                            objectName: "dayModeButton"
                            text: qsTr("Day")
                            variant: backend.viewMode === 2 ? "active" : "ghost"
                            uppercase: true
                            onClicked: backend.setViewMode(2)
                        }
                    }

                    ComboBox {
                        visible: backend.groups.length > 1
                        Layout.preferredWidth: 124
                        Layout.preferredHeight: 32
                        model: backend.groups
                        currentIndex: Math.max(0, backend.groups.indexOf(backend.activeGroup))
                        font.pixelSize: 12
                        Material.roundedScale: theme.radius
                        onActivated: function(idx) {
                            if (idx >= 0 && idx < backend.groups.length)
                                backend.setActiveGroup(backend.groups[idx])
                        }
                    }

                    RenButton {
                        objectName: "searchButton"
                        text: qsTr("Search")
                        variant: "ghost"
                        uppercase: true
                        ToolTip.visible: hovered
                        ToolTip.delay: 350
                        ToolTip.text: qsTr("Search events (Ctrl+K)")
                        onClicked: searchDialog.open()
                    }

                    RenButton {
                        objectName: "syncButton"
                        text: backend.syncing ? qsTr("Syncing...") : qsTr("Sync")
                        variant: "ghost"
                        uppercase: true
                        enabled: !backend.syncing
                        ToolTip.visible: hovered
                        ToolTip.delay: 350
                        ToolTip.text: backend.syncStatusText
                        onClicked: backend.syncNow()
                    }

                    RenButton {
                        objectName: "settingsButton"
                        text: qsTr("Settings")
                        variant: "ghost"
                        uppercase: true
                        onClicked: settingsDialog.open()
                    }
                }

                Rectangle {
                    height: 1
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.bottom: parent.bottom
                    color: win.borderColor
                }
            }

            // Error banner
            Rectangle {
                visible: backend.errorMessage !== ""
                Layout.fillWidth: true
                Layout.preferredHeight: 32
                color: Qt.alpha(theme.colors.red || "#c34043", 0.20)

                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 12
                    anchors.rightMargin: 12

                    Label {
                        Layout.fillWidth: true
                        text: backend.errorMessage
                        font.pixelSize: 12
                        color: theme.foreground
                        elide: Text.ElideRight
                    }
                }
            }

            // Main body
            RowLayout {
                Layout.fillWidth: true
                Layout.fillHeight: true
                spacing: 0

                AgendaSidebar {
                    visible: backend.sidebarVisible
                    Layout.preferredWidth: 280
                    Layout.fillHeight: true
                    onNewEventRequested: function(dateKey) {
                        eventDialog.openForCreate(dateKey, 9 * 60, false)
                    }
                    onEventClicked: function(eventKey) { win.openEventByKey(eventKey) }
                }

                StackLayout {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    currentIndex: backend.viewMode === 0 ? 0 : 1

                    MonthCalendarView {
                        onEventClicked: function(eventKey) { win.openEventByKey(eventKey) }
                        onDayDoubleClicked: function(dateKey) {
                            eventDialog.openForCreate(dateKey, 9 * 60, false)
                        }
                        onCreateDayRangeSelected: function(startDateKey, endDateKey) {
                            eventDialog.openForCreate(startDateKey, 0, true, endDateKey, 24 * 60)
                        }
                        onOverflowClicked: function(dateKey, events) {
                            overflowPopup.dateKey = dateKey
                            overflowPopup.events = events
                            overflowPopup.open()
                        }
                    }

                    WeekCalendarView {
                        onEventClicked: function(eventKey) { win.openEventByKey(eventKey) }
                        onSlotDoubleClicked: function(dateKey, startMinutes) {
                            eventDialog.openForCreate(dateKey, startMinutes, false)
                        }
                        onCreateRangeSelected: function(dateKey, startMinutes, endMinutes) {
                            eventDialog.openForCreate(dateKey, startMinutes, false, dateKey, endMinutes)
                        }
                    }
                }
            }
        }
    }

    // "+N more" day events popup
    Popup {
        id: overflowPopup
        anchors.centerIn: Overlay.overlay
        modal: true
        focus: true
        padding: 14
        Material.roundedScale: theme.radius

        property string dateKey: ""
        property var events: []

        background: Rectangle {
            color: win.popoverBg
            border.color: win.borderColor
            border.width: 1
            radius: theme.radius
        }

        contentItem: ColumnLayout {
            implicitWidth: 320
            spacing: 8

            Label {
                text: overflowPopup.dateKey
                font.pixelSize: 13
                font.weight: Font.DemiBold
                color: theme.foreground
            }

            ListView {
                Layout.fillWidth: true
                Layout.preferredHeight: Math.min(300, overflowPopup.events.length * 30)
                clip: true
                spacing: 2
                model: overflowPopup.events
                ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

                delegate: Rectangle {
                    id: ovRow
                    required property var modelData
                    width: ListView.view.width
                    height: 28
                    radius: Math.min(4, theme.radius)
                    color: ovHover.hovered ? win.hoverBg : "transparent"

                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 6
                        anchors.rightMargin: 6
                        spacing: 6

                        Rectangle {
                            Layout.preferredWidth: 8
                            Layout.preferredHeight: 8
                            radius: 4
                            color: ovRow.modelData.color || theme.accent
                        }

                        Label {
                            Layout.fillWidth: true
                            text: ovRow.modelData.summary
                            font.pixelSize: 12
                            color: theme.foreground
                            maximumLineCount: 1
                            elide: Text.ElideRight
                        }

                        Label {
                            text: ovRow.modelData.timeLabel
                            font.pixelSize: 11
                            color: win.mutedColor
                        }
                    }

                    HoverHandler { id: ovHover }
                    MouseArea {
                        anchors.fill: parent
                        onClicked: {
                            overflowPopup.close()
                            win.openEventByKey(ovRow.modelData.key)
                        }
                    }
                }
            }
        }
    }

    EventDialog { id: eventDialog }

    SearchDialog {
        id: searchDialog
        onEventSelected: function(dateKey, eventKey) {
            backend.selectDate(dateKey)
            win.openEventByKey(eventKey)
        }
    }

    SettingsDialog { id: settingsDialog }

    // Keyboard shortcuts overlay (`?`)
    Popup {
        id: help
        objectName: "help"
        anchors.centerIn: Overlay.overlay
        modal: true
        focus: true
        padding: 20
        Material.roundedScale: theme.radius
        background: Rectangle {
            color: win.popoverBg
            border.color: win.borderColor
            border.width: 1
            radius: theme.radius
        }

        contentItem: ColumnLayout {
            implicitWidth: 320
            spacing: 8

            Label {
                text: qsTr("Keyboard shortcuts")
                font.pixelSize: 14
                font.weight: Font.DemiBold
                font.capitalization: Font.AllUppercase
                color: theme.foreground
            }

            GridLayout {
                columns: 2
                columnSpacing: 18
                rowSpacing: 6

                Label { text: "T"; font.weight: Font.DemiBold; color: theme.accent }
                Label { text: qsTr("Go to today"); color: theme.foreground }
                Label { text: "J / K"; font.weight: Font.DemiBold; color: theme.accent }
                Label { text: qsTr("Next / previous period"); color: theme.foreground }
                Label { text: "M / W / D"; font.weight: Font.DemiBold; color: theme.accent }
                Label { text: qsTr("Month / Week / Day view"); color: theme.foreground }
                Label { text: "N"; font.weight: Font.DemiBold; color: theme.accent }
                Label { text: qsTr("New event"); color: theme.foreground }
                Label { text: "Ctrl+K / /"; font.weight: Font.DemiBold; color: theme.accent }
                Label { text: qsTr("Search events"); color: theme.foreground }
                Label { text: "Ctrl+B"; font.weight: Font.DemiBold; color: theme.accent }
                Label { text: qsTr("Toggle sidebar"); color: theme.foreground }
                Label { text: "S"; font.weight: Font.DemiBold; color: theme.accent }
                Label { text: qsTr("Sync calendars"); color: theme.foreground }
                Label { text: ","; font.weight: Font.DemiBold; color: theme.accent }
                Label { text: qsTr("Settings"); color: theme.foreground }
                Label { text: "Q"; font.weight: Font.DemiBold; color: theme.accent }
                Label { text: qsTr("Quit"); color: theme.foreground }
            }
        }
    }
}
