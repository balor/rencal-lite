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
    title: "renCal Lite"
    color: theme.background

    Material.theme: theme.light ? Material.Light : Material.Dark
    Material.accent: theme.accent
    Material.background: theme.background
    Material.foreground: theme.foreground
    Material.roundedScale: Material.NotRounded

    readonly property bool rightToLeft: Qt.application.layoutDirection === Qt.RightToLeft
    readonly property color borderColor: Qt.alpha(theme.foreground, 0.15)
    readonly property color mutedColor: Qt.alpha(theme.foreground, 0.55)
    readonly property color hoverBg: Qt.alpha(theme.foreground, 0.15)
    readonly property color popoverBg: Qt.tint(theme.background, Qt.alpha(theme.foreground, 0.05))

    property EventDialog eventDialog: null
    property SettingsDialog settingsDialog: null
    property ImportDialog importDialog: null

    readonly property bool typing: (eventDialog !== null && eventDialog.opened)
        || searchDialog.opened
        || (settingsDialog !== null && settingsDialog.opened)
        || (importDialog !== null && importDialog.opened)
        || errorDetailsDialog.opened
        || overflowPopup.opened
        || viewMenu.opened
        || groupMenu.opened
        || eventContextMenu.opened

    function ensureEventDialog() {
        if (eventDialog === null)
            eventDialog = eventDialogComponent.createObject(win)
        return eventDialog
    }

    function openSettings(tab) {
        if (settingsDialog === null) {
            settingsDialog = settingsDialogComponent.createObject(win)
            settingsDialog.importIcsRequested.connect(win.openImportPicker)
        }
        if (tab !== undefined)
            settingsDialog.tabIndex = tab
        settingsDialog.open()
    }

    function openImportFile(path) {
        if (importDialog === null)
            importDialog = importDialogComponent.createObject(win)
        importDialog.openForFile(path)
    }

    function openImportPicker() {
        if (importDialog === null)
            importDialog = importDialogComponent.createObject(win)
        importDialog.openPicker()
    }

    onActiveChanged: {
        if (active)
            backend.onWindowFocused()
        else
            backend.onWindowDeactivated()
    }

    Connections {
        target: backend
        function onIcsImportRequested(path) {
            win.openImportFile(path)
        }
        function onNotificationOpenEventRequested(eventKey) {
            win.raise()
            win.requestActivate()
            const ev = backend.eventByKey(eventKey)
            if (ev && ev.key)
                win.ensureEventDialog().openForView(ev)
        }
    }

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
    Shortcut { sequence: "Y"; enabled: !win.typing; onActivated: backend.setViewMode(3) }
    Shortcut { sequence: "4"; enabled: !win.typing; onActivated: backend.setViewMode(3) }
    Shortcut { sequence: "N"; enabled: !win.typing; onActivated: win.ensureEventDialog().openForCreate(backend.activeDateKey, 9 * 60, false) }
    Shortcut { sequence: "C"; enabled: !win.typing; onActivated: win.ensureEventDialog().openForCreate(backend.activeDateKey, 9 * 60, false) }
    Shortcut { sequence: "A"; enabled: !win.typing; onActivated: win.ensureEventDialog().openForQuickAdd(backend.activeDateKey) }
    Shortcut { sequence: "S"; enabled: !win.typing; onActivated: backend.syncNow() }
    Shortcut { sequence: ","; enabled: !win.typing; onActivated: win.openSettings() }
    Shortcut { sequence: "?"; enabled: !win.typing; onActivated: help.opened ? help.close() : help.open() }
    Shortcut { sequence: "Delete"; enabled: !win.typing && backend.selectedEventKey !== ""; onActivated: win.deleteSelectedEvent() }
    Shortcut { sequence: "Backspace"; enabled: !win.typing && backend.selectedEventKey !== ""; onActivated: win.deleteSelectedEvent() }
    Shortcut { sequence: "Q"; enabled: !win.typing && !help.opened; onActivated: Qt.quit() }

    function openEventByKey(key) {
        backend.selectEvent(key)
        const ev = backend.selectedEvent
        if (ev && ev.key)
            win.ensureEventDialog().openForView(ev)
    }

    function openEventContextMenu(key, sceneX, sceneY) {
        backend.selectEvent(key)
        const ev = backend.selectedEvent
        if (!ev || !ev.key)
            return
        eventContextMenu.targetEvent = ev
        const menuW = 200
        const menuH = 210
        eventContextMenu.x = Math.max(8, Math.min(win.width - menuW - 8, sceneX))
        eventContextMenu.y = Math.max(8, Math.min(win.height - menuH - 8, sceneY))
        eventContextMenu.open()
    }

    function deleteSelectedEvent() {
        const ev = backend.selectedEvent
        if (!ev || !ev.key || ev.readOnly)
            return
        if (ev.isRecurring) {
            const dlg = win.ensureEventDialog()
            dlg.openForView(ev)
            dlg.requestDelete()
        } else {
            backend.deleteEvent(ev.calendarSlug, ev.id)
        }
    }

    Item {
        anchors.fill: parent
        LayoutMirroring.enabled: win.rightToLeft
        LayoutMirroring.childrenInherit: true

        RowLayout {
            anchors.fill: parent
            spacing: 0

            // Full-height left sidebar (matches renCal layout)
            AgendaSidebar {
                visible: backend.sidebarVisible
                Layout.preferredWidth: 280
                Layout.fillHeight: true
                onNewEventRequested: function(dateKey) {
                    win.ensureEventDialog().openForCreate(dateKey, 9 * 60, false)
                }
                onEventClicked: function(eventKey) { win.openEventByKey(eventKey) }
                onEventContextMenuRequested: function(eventKey, sx, sy) { win.openEventContextMenu(eventKey, sx, sy) }
            }

            // Right main pane: symbolic 44px toolbar + calendar view
            ColumnLayout {
                Layout.fillWidth: true
                Layout.fillHeight: true
                spacing: 0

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
                            iconName: "sidebar"
                            iconSize: 16
                            variant: "ghost"
                            Layout.preferredWidth: 32
                            ToolTip.visible: hovered
                            ToolTip.delay: 350
                            ToolTip.text: qsTr("Toggle sidebar (Ctrl+B)")
                            onClicked: backend.toggleSidebar()
                        }

                        RenButton {
                            visible: !backend.sidebarVisible
                            iconName: "plus"
                            iconSize: 16
                            variant: "secondary"
                            Layout.preferredWidth: 32
                            ToolTip.visible: hovered
                            ToolTip.delay: 350
                            ToolTip.text: qsTr("New event (N)")
                            onClicked: win.ensureEventDialog().openForCreate(backend.activeDateKey, 9 * 60, false)
                        }

                        RenButton {
                            objectName: "todayButton"
                            text: qsTr("Today")
                            variant: "secondary"
                            uppercase: true
                            onClicked: backend.goToday()
                        }

                        RenButton {
                            objectName: "settingsButton"
                            iconName: "settings"
                            iconSize: 15
                            variant: "ghost"
                            Layout.preferredWidth: 32
                            ToolTip.visible: hovered
                            ToolTip.delay: 350
                            ToolTip.text: qsTr("Settings")
                            onClicked: win.openSettings()
                        }

                        RenButton {
                            id: syncBtn
                            objectName: "syncButton"
                            iconName: "cloud"
                            iconSize: 16
                            iconAnimated: backend.syncing
                            text: backend.syncing ? qsTr("Syncing...") : ""
                            uppercase: true
                            fontSize: 11
                            variant: backend.syncing ? "info" : "ghost"
                            ToolTip.visible: hovered
                            ToolTip.delay: 350
                            ToolTip.text: backend.syncing
                                ? qsTr("Syncing...")
                                : (backend.syncPending
                                    ? qsTr("Pending changes — syncing shortly (click to sync now)")
                                    : backend.syncStatusText)
                            onClicked: if (!backend.syncing) backend.syncNow()

                            // Subtle pending-changes dot while trailing auto-sync debounce counts down
                            Rectangle {
                                visible: backend.syncPending && !backend.syncing
                                anchors.top: parent.top
                                anchors.right: parent.right
                                anchors.topMargin: 5
                                anchors.rightMargin: 5
                                width: 6
                                height: 6
                                radius: 0
                                color: theme.accent
                            }
                        }

                        // Compact period title + nav when sidebar is collapsed
                        RowLayout {
                            visible: !backend.sidebarVisible
                            spacing: 4
                            Layout.leftMargin: 6

                            RenButton {
                                iconName: "chevron-left"
                                iconSize: 13
                                variant: "ghost"
                                Layout.preferredWidth: 26
                                onClicked: backend.navigatePrev()
                            }

                            RenButton {
                                iconName: "chevron-right"
                                iconSize: 13
                                variant: "ghost"
                                Layout.preferredWidth: 26
                                onClicked: backend.navigateNext()
                            }

                            Label {
                                text: backend.headerTitle
                                font.pixelSize: 14
                                font.weight: Font.DemiBold
                                font.capitalization: Font.AllUppercase
                                color: theme.foreground
                                leftPadding: 4
                            }
                        }

                        Item { Layout.fillWidth: true }

                        // Calendar group switcher (only when >=2 groups)
                        RenButton {
                            id: groupSwitcherBtn
                            visible: backend.groups.length > 1
                            text: backend.activeGroup
                            variant: "secondary"
                            trailingIconName: "chevron-down"
                            onClicked: groupMenu.opened ? groupMenu.close() : groupMenu.open()
                        }

                        // View mode dropdown (Month / Week / Day / Year)
                        RenButton {
                            id: viewModeBtn
                            objectName: "viewModeButton"
                            text: backend.viewMode === 0
                                ? qsTr("Month")
                                : (backend.viewMode === 1
                                    ? qsTr("Week")
                                    : (backend.viewMode === 2 ? qsTr("Day") : qsTr("Year")))
                            variant: "secondary"
                            uppercase: true
                            trailingIconName: "chevron-down"
                            Layout.preferredWidth: 96
                            onClicked: viewMenu.opened ? viewMenu.close() : viewMenu.open()
                        }

                        RenButton {
                            objectName: "searchButton"
                            iconName: "search"
                            iconSize: 15
                            variant: "ghost"
                            Layout.preferredWidth: 32
                            ToolTip.visible: hovered
                            ToolTip.delay: 350
                            ToolTip.text: qsTr("Search events (Ctrl+K)")
                            onClicked: searchDialog.open()
                        }
                    }

                    Rectangle {
                        height: 1
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.bottom: parent.bottom
                        color: win.borderColor
                    }

                    // Subtle indeterminate progress sweep for background reloads and active sync
                    Item {
                        id: bgLoadBar
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.bottom: parent.bottom
                        height: 2
                        clip: true
                        visible: (backend.loading && !backend.initialLoading) || backend.syncing

                        Rectangle {
                            id: bgLoadSweep
                            width: Math.max(96, parent.width * 0.24)
                            height: parent.height
                            radius: 0
                            color: theme.colors.blue || theme.accent

                            NumberAnimation on x {
                                from: -bgLoadSweep.width
                                to: bgLoadBar.width
                                duration: 1050
                                easing.type: Easing.InOutCubic
                                loops: Animation.Infinite
                                running: bgLoadBar.visible
                            }
                        }
                    }
                }

                // Error banner (single-line clipped with Reconnect / Details / Dismiss actions)
                Rectangle {
                    visible: backend.errorMessage !== ""
                    Layout.fillWidth: true
                    Layout.preferredHeight: 36
                    clip: true
                    color: Qt.alpha(theme.colors.red || "#c34043", 0.20)

                    Rectangle {
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.bottom: parent.bottom
                        height: 1
                        color: Qt.alpha(theme.colors.red || "#c34043", 0.45)
                    }

                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 12
                        anchors.rightMargin: 8
                        spacing: 6

                        Label {
                            Layout.fillWidth: true
                            text: backend.errorMessage
                            font.pixelSize: 12
                            color: theme.foreground
                            maximumLineCount: 1
                            elide: Text.ElideRight

                            HoverHandler { id: errBannerHover }
                            ToolTip.visible: errBannerHover.hovered && truncated
                            ToolTip.delay: 350
                            ToolTip.text: backend.errorMessage
                        }

                        RenButton {
                            visible: backend.errorSuggestsReconnect
                            text: qsTr("Reconnect")
                            variant: "secondary"
                            fontSize: 11
                            uppercase: true
                            Layout.preferredHeight: 26
                            onClicked: win.openSettings(1)
                        }

                        RenButton {
                            visible: backend.errorDetails !== ""
                            text: qsTr("Details")
                            variant: "ghost"
                            fontSize: 11
                            uppercase: true
                            Layout.preferredHeight: 26
                            onClicked: errorDetailsDialog.open()
                        }

                        RenButton {
                            iconName: "close"
                            iconSize: 13
                            variant: "ghost"
                            Layout.preferredWidth: 26
                            Layout.preferredHeight: 26
                            ToolTip.visible: hovered
                            ToolTip.delay: 350
                            ToolTip.text: qsTr("Dismiss")
                            onClicked: backend.clearError()
                        }
                    }
                }

                // Mass-delete confirmation banner (>=10 outgoing deletions paused for safety)
                Rectangle {
                    visible: backend.pendingMassDeletes.length > 0
                    Layout.fillWidth: true
                    Layout.preferredHeight: 38
                    color: Qt.alpha(theme.colors.yellow || theme.accent, 0.18)

                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 12
                        anchors.rightMargin: 10
                        spacing: 8

                        Label {
                            Layout.fillWidth: true
                            text: qsTr("Sync paused: large number of deletions pending confirmation.")
                            font.pixelSize: 12
                            color: theme.foreground
                            elide: Text.ElideRight
                        }

                        RenButton {
                            text: qsTr("Confirm deletes")
                            variant: "destructive"
                            fontSize: 11
                            uppercase: true
                            onClicked: backend.confirmMassDeleteSync()
                        }

                        RenButton {
                            text: qsTr("Dismiss")
                            variant: "ghost"
                            fontSize: 11
                            uppercase: true
                            onClicked: backend.dismissMassDeleteSync()
                        }
                    }
                }

                StackLayout {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    currentIndex: backend.viewMode === 0 ? 0 : (backend.viewMode === 3 ? 2 : 1)

                    MonthCalendarView {
                        onEventClicked: function(eventKey) { win.openEventByKey(eventKey) }
                        onEventContextMenuRequested: function(eventKey, sx, sy) { win.openEventContextMenu(eventKey, sx, sy) }
                        onDayDoubleClicked: function(dateKey) {
                            win.ensureEventDialog().openForCreate(dateKey, 9 * 60, false)
                        }
                        onCreateDayRangeSelected: function(startDateKey, endDateKey) {
                            win.ensureEventDialog().openForCreate(startDateKey, 0, true, endDateKey, 24 * 60)
                        }
                        onOverflowClicked: function(dateKey, events) {
                            overflowPopup.dateKey = dateKey
                            overflowPopup.events = events
                            overflowPopup.open()
                        }
                    }

                    WeekCalendarView {
                        onEventClicked: function(eventKey) { win.openEventByKey(eventKey) }
                        onEventContextMenuRequested: function(eventKey, sx, sy) { win.openEventContextMenu(eventKey, sx, sy) }
                        onSlotDoubleClicked: function(dateKey, startMinutes) {
                            win.ensureEventDialog().openForCreate(dateKey, startMinutes, false)
                        }
                        onCreateRangeSelected: function(dateKey, startMinutes, endMinutes) {
                            win.ensureEventDialog().openForCreate(dateKey, startMinutes, false, dateKey, endMinutes)
                        }
                    }

                    Loader {
                        id: yearViewLoader
                        active: backend.viewMode === 3
                        source: "YearCalendarView.qml"

                        Connections {
                            target: yearViewLoader.item
                            function onDaySelected(dateKey, openDayView) {
                                backend.selectDate(dateKey)
                                backend.setViewMode(openDayView ? 2 : 1)
                            }
                            function onMonthSelected(dateKey) {
                                backend.selectDate(dateKey)
                                backend.setViewMode(0)
                            }
                        }
                    }
                }
            }
        }
    }

    // View mode dropdown popup
    Popup {
        id: viewMenu
        parent: viewModeBtn
        x: viewModeBtn.width - width
        y: viewModeBtn.height + 4
        width: 156
        padding: 4
        closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutsideParent
        Material.roundedScale: Material.NotRounded

        background: Rectangle {
            color: win.popoverBg
            border.color: win.borderColor
            border.width: 1
            radius: 0
        }

        contentItem: ColumnLayout {
            spacing: 2

            Repeater {
                model: [
                    { mode: 0, label: qsTr("Month"), key: "M" },
                    { mode: 1, label: qsTr("Week"), key: "W" },
                    { mode: 2, label: qsTr("Day"), key: "D" },
                    { mode: 3, label: qsTr("Year"), key: "Y" }
                ]
                delegate: Rectangle {
                    id: vmItem
                    required property var modelData
                    Layout.fillWidth: true
                    Layout.preferredHeight: 30
                    radius: 0
                    color: vmHover.hovered ? win.hoverBg : "transparent"

                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 8
                        anchors.rightMargin: 8
                        spacing: 8

                        Item {
                            Layout.preferredWidth: 14
                            Layout.preferredHeight: 14
                            RenIcon {
                                visible: backend.viewMode === vmItem.modelData.mode
                                anchors.centerIn: parent
                                name: "check"
                                iconSize: 13
                                color: theme.foreground
                            }
                        }

                        Label {
                            Layout.fillWidth: true
                            text: vmItem.modelData.label
                            font.pixelSize: 12
                            color: theme.foreground
                        }

                        Label {
                            text: vmItem.modelData.key
                            font.pixelSize: 11
                            color: win.mutedColor
                        }
                    }

                    HoverHandler { id: vmHover }
                    MouseArea {
                        anchors.fill: parent
                        onClicked: {
                            backend.setViewMode(vmItem.modelData.mode)
                            viewMenu.close()
                        }
                    }
                }
            }
        }
    }

    // Group switcher dropdown popup
    Popup {
        id: groupMenu
        parent: groupSwitcherBtn
        x: groupSwitcherBtn.width - width
        y: groupSwitcherBtn.height + 4
        width: 170
        padding: 4
        closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutsideParent
        Material.roundedScale: Material.NotRounded

        background: Rectangle {
            color: win.popoverBg
            border.color: win.borderColor
            border.width: 1
            radius: 0
        }

        contentItem: ColumnLayout {
            spacing: 2

            Repeater {
                model: backend.groups
                delegate: Rectangle {
                    id: grpItem
                    required property string modelData
                    Layout.fillWidth: true
                    Layout.preferredHeight: 30
                    radius: 0
                    color: grpHover.hovered ? win.hoverBg : "transparent"

                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 8
                        anchors.rightMargin: 8
                        spacing: 8

                        Item {
                            Layout.preferredWidth: 14
                            Layout.preferredHeight: 14
                            RenIcon {
                                visible: backend.activeGroup === grpItem.modelData
                                anchors.centerIn: parent
                                name: "check"
                                iconSize: 13
                                color: theme.foreground
                            }
                        }

                        Label {
                            Layout.fillWidth: true
                            text: grpItem.modelData
                            font.pixelSize: 12
                            color: theme.foreground
                            elide: Text.ElideRight
                        }
                    }

                    HoverHandler { id: grpHover }
                    MouseArea {
                        anchors.fill: parent
                        onClicked: {
                            backend.setActiveGroup(grpItem.modelData)
                            groupMenu.close()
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
        Material.roundedScale: Material.NotRounded

        property string dateKey: ""
        property var events: []

        background: Rectangle {
            color: win.popoverBg
            border.color: win.borderColor
            border.width: 1
            radius: 0
        }

        Overlay.modal: Rectangle {
            color: Qt.rgba(0, 0, 0, 0.5)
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
                    readonly property string rsvp: modelData.rsvp || ""
                    readonly property bool isDeclined: rsvp === "declined"
                    readonly property bool isUnconfirmed: isDeclined || rsvp === "needs-action"
                    width: ListView.view.width
                    height: 28
                    radius: 0
                    opacity: isUnconfirmed ? 0.5 : 1.0
                    color: ovHover.hovered ? win.hoverBg : "transparent"

                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 6
                        anchors.rightMargin: 6
                        spacing: 6

                        Rectangle {
                            Layout.preferredWidth: 6
                            Layout.preferredHeight: 6
                            radius: 0
                            color: ovRow.modelData.color || theme.accent
                        }

                        Label {
                            Layout.fillWidth: true
                            text: ovRow.modelData.summary
                            font.pixelSize: 12
                            font.strikeout: ovRow.isDeclined
                            color: theme.foreground
                            maximumLineCount: 1
                            elide: Text.ElideRight
                        }

                        Label {
                            text: ovRow.modelData.timeLabel
                            font.pixelSize: 11
                            font.strikeout: ovRow.isDeclined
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

    Component {
        id: eventDialogComponent
        EventDialog {}
    }

    SearchDialog {
        id: searchDialog
        onEventSelected: function(dateKey, eventKey) {
            backend.selectDate(dateKey)
            win.openEventByKey(eventKey)
        }
    }

    Component {
        id: settingsDialogComponent
        SettingsDialog {}
    }

    // Full error details dialog (selectable log + actionable Google OAuth recovery tip)
    Dialog {
        id: errorDetailsDialog
        anchors.centerIn: Overlay.overlay
        width: 560
        modal: true
        focus: true
        padding: 0
        header: null
        footer: null
        Material.roundedScale: Material.NotRounded

        property bool copiedError: false

        Timer {
            id: errorCopyTimer
            interval: 1500
            onTriggered: errorDetailsDialog.copiedError = false
        }

        background: Rectangle {
            color: win.popoverBg
            border.color: win.borderColor
            border.width: 1
            radius: 0
        }

        Overlay.modal: Rectangle {
            color: Qt.rgba(0, 0, 0, 0.52)
        }

        contentItem: ColumnLayout {
            width: errorDetailsDialog.width
            spacing: 0

            RowLayout {
                Layout.fillWidth: true
                Layout.leftMargin: 18
                Layout.rightMargin: 12
                Layout.topMargin: 14
                Layout.bottomMargin: 10
                spacing: 8

                Label {
                    Layout.fillWidth: true
                    text: qsTr("Error details")
                    font.pixelSize: 13
                    font.weight: Font.DemiBold
                    font.capitalization: Font.AllUppercase
                    color: theme.foreground
                }

                RenButton {
                    iconName: "close"
                    iconSize: 15
                    variant: "ghost"
                    Layout.preferredWidth: 28
                    Layout.preferredHeight: 28
                    ToolTip.visible: hovered
                    ToolTip.delay: 350
                    ToolTip.text: qsTr("Close")
                    onClicked: errorDetailsDialog.close()
                }
            }

            ColumnLayout {
                Layout.fillWidth: true
                Layout.leftMargin: 18
                Layout.rightMargin: 18
                Layout.bottomMargin: 16
                spacing: 12

                // Actionable Google OAuth recovery guide
                Rectangle {
                    visible: backend.errorSuggestsReconnect
                    Layout.fillWidth: true
                    implicitHeight: oauthTipCol.implicitHeight + 20
                    radius: 0
                    color: Qt.alpha(theme.accent, 0.12)
                    border.width: 1
                    border.color: Qt.alpha(theme.accent, 0.45)

                    ColumnLayout {
                        id: oauthTipCol
                        anchors.fill: parent
                        anchors.margins: 10
                        spacing: 6

                        Label {
                            Layout.fillWidth: true
                            text: qsTr("How to fix expired Google OAuth sessions")
                            font.pixelSize: 12
                            font.weight: Font.DemiBold
                            color: theme.accent
                            wrapMode: Text.Wrap
                        }

                        Label {
                            Layout.fillWidth: true
                            text: qsTr("1. Open Settings → Accounts and reconnect your Google account.\n2. If using custom Google Cloud OAuth credentials, switch your app's Audience from Testing to In production (Publish app) so refresh tokens do not expire every 7 days.")
                            font.pixelSize: 12
                            color: Qt.alpha(theme.foreground, 0.90)
                            wrapMode: Text.Wrap
                        }
                    }
                }

                // Full selectable raw error log
                Rectangle {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 260
                    radius: 0
                    color: Qt.alpha(theme.foreground, 0.04)
                    border.width: 1
                    border.color: win.borderColor

                    ScrollView {
                        id: errDetailsScroll
                        anchors.fill: parent
                        anchors.margins: 10
                        contentWidth: availableWidth
                        clip: true
                        ScrollBar.horizontal.policy: ScrollBar.AlwaysOff
                        ScrollBar.vertical.policy: ScrollBar.AsNeeded

                        TextEdit {
                            width: errDetailsScroll.availableWidth - 10
                            readOnly: true
                            selectByMouse: true
                            text: backend.errorDetails !== "" ? backend.errorDetails : backend.errorMessage
                            font.pixelSize: 11
                            font.family: "monospace"
                            color: Qt.alpha(theme.foreground, 0.88)
                            selectionColor: Qt.alpha(theme.accent, 0.35)
                            selectedTextColor: theme.foreground
                            wrapMode: TextEdit.WrapAnywhere
                        }
                    }
                }
            }

            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: 1
                color: win.borderColor
            }

            RowLayout {
                Layout.fillWidth: true
                Layout.leftMargin: 18
                Layout.rightMargin: 18
                Layout.topMargin: 12
                Layout.bottomMargin: 12
                spacing: 8

                RenButton {
                    iconName: errorDetailsDialog.copiedError ? "check" : "copy"
                    iconSize: 13
                    text: errorDetailsDialog.copiedError ? qsTr("Copied") : qsTr("Copy error")
                    variant: "secondary"
                    uppercase: true
                    onClicked: {
                        backend.copyToClipboard(backend.errorDetails !== "" ? backend.errorDetails : backend.errorMessage)
                        errorDetailsDialog.copiedError = true
                        errorCopyTimer.restart()
                    }
                }

                Item { Layout.fillWidth: true }

                RenButton {
                    visible: backend.errorSuggestsReconnect
                    text: qsTr("Open Accounts")
                    variant: "primary"
                    uppercase: true
                    onClicked: {
                        errorDetailsDialog.close()
                        win.openSettings(1)
                    }
                }

                RenButton {
                    text: qsTr("Close")
                    variant: "ghost"
                    uppercase: true
                    onClicked: errorDetailsDialog.close()
                }
            }
        }
    }

    Component {
        id: importDialogComponent
        ImportDialog {}
    }

    // Window-wide .ics drag-and-drop overlay
    DropArea {
        id: icsDropArea
        anchors.fill: parent
        onEntered: function(drag) {
            let hasIcs = false
            if (drag.hasUrls) {
                for (let i = 0; i < drag.urls.length; ++i) {
                    if (drag.urls[i].toString().toLowerCase().endsWith(".ics")) {
                        hasIcs = true
                        break
                    }
                }
            }
            drag.accepted = hasIcs
        }
        onDropped: function(drop) {
            if (!drop.hasUrls)
                return
            for (let i = 0; i < drop.urls.length; ++i) {
                const u = drop.urls[i].toString()
                if (u.toLowerCase().endsWith(".ics")) {
                    win.openImportFile(u)
                    break
                }
            }
        }

        Rectangle {
            visible: icsDropArea.containsDrag
            anchors.fill: parent
            anchors.margins: 12
            radius: 0
            color: Qt.alpha(theme.background, 0.86)
            border.color: theme.accent
            border.width: 2

            Label {
                anchors.centerIn: parent
                text: qsTr("Drop .ics file to import")
                font.pixelSize: 16
                font.weight: Font.DemiBold
                font.capitalization: Font.AllUppercase
                color: theme.accent
            }
        }
    }

    // Right-click event context menu
    Popup {
        id: eventContextMenu
        objectName: "eventContextMenu"
        parent: Overlay.overlay
        width: 200
        padding: 4
        closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutside
        Material.roundedScale: Material.NotRounded

        property var targetEvent: ({})

        background: Rectangle {
            color: win.popoverBg
            border.color: win.borderColor
            border.width: 1
            radius: 0
        }

        contentItem: ColumnLayout {
            spacing: 2

            RenButton {
                visible: !eventContextMenu.targetEvent.readOnly
                Layout.fillWidth: true
                text: qsTr("Edit")
                variant: "ghost"
                onClicked: {
                    const ev = eventContextMenu.targetEvent
                    eventContextMenu.close()
                    win.ensureEventDialog().openForEdit(ev)
                }
            }

            RenButton {
                visible: !eventContextMenu.targetEvent.readOnly
                Layout.fillWidth: true
                text: qsTr("Duplicate")
                variant: "ghost"
                onClicked: {
                    const key = eventContextMenu.targetEvent.key
                    eventContextMenu.close()
                    backend.duplicateEvent(key)
                }
            }

            RenButton {
                visible: (eventContextMenu.targetEvent.conferenceUrl || "") !== ""
                Layout.fillWidth: true
                text: qsTr("Join meeting")
                variant: "ghost"
                onClicked: {
                    const url = eventContextMenu.targetEvent.conferenceUrl
                    eventContextMenu.close()
                    backend.openExternalUrl(url)
                }
            }

            RenButton {
                visible: (eventContextMenu.targetEvent.conferenceUrl || "") !== ""
                Layout.fillWidth: true
                text: qsTr("Copy meeting link")
                variant: "ghost"
                onClicked: {
                    const url = eventContextMenu.targetEvent.conferenceUrl
                    eventContextMenu.close()
                    backend.copyToClipboard(url)
                }
            }

            RowLayout {
                visible: (eventContextMenu.targetEvent.rsvp || "") !== "" && !eventContextMenu.targetEvent.readOnly
                Layout.fillWidth: true
                spacing: 4

                RenButton {
                    Layout.fillWidth: true
                    text: qsTr("Yes")
                    fontSize: 11
                    variant: eventContextMenu.targetEvent.rsvp === "accepted" ? "active" : "secondary"
                    activeColor: theme.colors.green || "#98bb6c"
                    onClicked: {
                        const ev = eventContextMenu.targetEvent
                        eventContextMenu.close()
                        if (ev.rsvp !== "accepted")
                            backend.respondToInvite(ev.calendarSlug, ev.id, "accepted")
                    }
                }
                RenButton {
                    Layout.fillWidth: true
                    text: qsTr("Maybe")
                    fontSize: 11
                    variant: eventContextMenu.targetEvent.rsvp === "tentative" ? "active" : "secondary"
                    activeColor: theme.colors.yellow || "#e6c384"
                    onClicked: {
                        const ev = eventContextMenu.targetEvent
                        eventContextMenu.close()
                        if (ev.rsvp !== "tentative")
                            backend.respondToInvite(ev.calendarSlug, ev.id, "tentative")
                    }
                }
                RenButton {
                    Layout.fillWidth: true
                    text: qsTr("No")
                    fontSize: 11
                    variant: eventContextMenu.targetEvent.rsvp === "declined" ? "active" : "secondary"
                    activeColor: theme.colors.red || "#e46876"
                    onClicked: {
                        const ev = eventContextMenu.targetEvent
                        eventContextMenu.close()
                        if (ev.rsvp !== "declined")
                            backend.respondToInvite(ev.calendarSlug, ev.id, "declined")
                    }
                }
            }

            Rectangle {
                visible: !eventContextMenu.targetEvent.readOnly
                Layout.fillWidth: true
                Layout.preferredHeight: 1
                color: win.borderColor
            }

            RenButton {
                visible: !eventContextMenu.targetEvent.readOnly
                Layout.fillWidth: true
                text: qsTr("Delete")
                variant: "ghost"
                onClicked: {
                    const ev = eventContextMenu.targetEvent
                    eventContextMenu.close()
                    if (ev.isRecurring) {
                        const dlg = win.ensureEventDialog()
                        dlg.openForView(ev)
                        dlg.requestDelete()
                    } else {
                        backend.deleteEvent(ev.calendarSlug, ev.id)
                    }
                }
            }
        }
    }

    // Keyboard shortcuts overlay (`?`)
    Popup {
        id: help
        objectName: "help"
        anchors.centerIn: Overlay.overlay
        modal: true
        focus: true
        padding: 20
        Material.roundedScale: Material.NotRounded
        background: Rectangle {
            color: win.popoverBg
            border.color: win.borderColor
            border.width: 1
            radius: 0
        }

        Overlay.modal: Rectangle {
            color: Qt.rgba(0, 0, 0, 0.5)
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
                Label { text: "M / W / D / Y"; font.weight: Font.DemiBold; color: theme.accent }
                Label { text: qsTr("Month / Week / Day / Year view"); color: theme.foreground }
                Label { text: "N / A"; font.weight: Font.DemiBold; color: theme.accent }
                Label { text: qsTr("New event / Quick add"); color: theme.foreground }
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
