import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts

Popup {
    id: dlg
    objectName: "settingsDialog"
    anchors.centerIn: Overlay.overlay
    modal: true
    focus: true
    padding: 1
    topPadding: 1
    bottomPadding: 1
    leftPadding: 1
    rightPadding: 1
    Material.roundedScale: Material.NotRounded

    property int tabIndex: 2
    signal importIcsRequested()
    property string editingCalSlug: ""
    property string editingCalName: ""
    property string editingCalColor: ""
    property string selectedProvider: "google"
    property bool useCustomGoogleOAuth: false
    property var dynamicCredValues: ({})

    readonly property color borderColor: Qt.alpha(theme.foreground, 0.15)
    readonly property color mutedColor: Qt.alpha(theme.foreground, 0.55)
    readonly property color surfaceBg: Qt.tint(theme.background, Qt.alpha(theme.foreground, 0.03))
    readonly property color hoverBg: Qt.alpha(theme.foreground, 0.14)
    readonly property color activeNavBg: Qt.alpha(theme.accent, 0.22)
    readonly property var colorSwatches: [
        "#7986cb", "#33b679", "#8e24aa", "#e67c73",
        "#f6bf26", "#f4511e", "#039be5", "#0b8043",
        "#d81b60", "#616161"
    ]
    readonly property var defaultReminderOptions: [
        { label: qsTr("Off"), mins: -1 },
        { label: qsTr("0m"), mins: 0 },
        { label: qsTr("5m"), mins: 5 },
        { label: qsTr("10m"), mins: 10 },
        { label: qsTr("15m"), mins: 15 },
        { label: qsTr("30m"), mins: 30 },
        { label: qsTr("1h"), mins: 60 }
    ]

    background: Rectangle {
        color: theme.background
        border.color: dlg.borderColor
        border.width: 1
        radius: 0
    }

    Overlay.modal: Rectangle {
        color: Qt.rgba(0, 0, 0, 0.5)
    }

    function startConnect() {
        const creds = {}
        let hosted = true
        if (selectedProvider === "google" && useCustomGoogleOAuth) {
            hosted = false
            const cid = customClientIdField.text.trim()
            const csec = customClientSecretField.text.trim()
            if (cid !== "" && csec !== "") {
                creds["client_id"] = cid
                creds["client_secret"] = csec
            } else if (!backend.hasSavedGoogleOAuthConfig || cid !== "" || csec !== "") {
                return
            }
        } else if (backend.connectFields.length > 0) {
            for (const k in dynamicCredValues)
                creds[k] = dynamicCredValues[k]
        }
        backend.connectAccount(selectedProvider, hosted, creds)
    }

    contentItem: Item {
        implicitWidth: 720
        implicitHeight: 540

        RowLayout {
            anchors.fill: parent
            spacing: 0

            // Left navigation column (General -> Accounts -> Calendars)
            Rectangle {
                Layout.preferredWidth: 168
                Layout.fillHeight: true
                color: dlg.surfaceBg

                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 10
                    spacing: 2

                    Label {
                        text: qsTr("Settings")
                        font.pixelSize: 11
                        font.weight: Font.DemiBold
                        font.capitalization: Font.AllUppercase
                        color: dlg.mutedColor
                        leftPadding: 8
                        topPadding: 4
                        bottomPadding: 8
                    }

                    Repeater {
                        model: [
                            { idx: 2, label: qsTr("General") },
                            { idx: 1, label: qsTr("Accounts") },
                            { idx: 0, label: qsTr("Calendars") },
                        ]
                        delegate: Rectangle {
                            id: navItem
                            required property var modelData
                            readonly property bool active: dlg.tabIndex === modelData.idx

                            Layout.fillWidth: true
                            Layout.preferredHeight: 32
                            radius: 0
                            color: active ? dlg.activeNavBg : (navHover.hovered ? dlg.hoverBg : "transparent")

                            Rectangle {
                                visible: navItem.active
                                anchors.left: parent.left
                                anchors.top: parent.top
                                anchors.bottom: parent.bottom
                                width: 2
                                color: theme.accent
                            }

                            Label {
                                anchors.fill: parent
                                leftPadding: 10
                                rightPadding: 10
                                text: navItem.modelData.label
                                font.pixelSize: 13
                                font.weight: navItem.active ? Font.DemiBold : Font.Normal
                                color: navItem.active ? theme.accent : (navHover.hovered ? theme.foreground : dlg.mutedColor)
                                verticalAlignment: Text.AlignVCenter
                            }

                            HoverHandler { id: navHover }
                            MouseArea {
                                anchors.fill: parent
                                onClicked: dlg.tabIndex = navItem.modelData.idx
                            }
                        }
                    }

                    Item { Layout.fillHeight: true }

                    RenButton {
                        Layout.fillWidth: true
                        text: qsTr("Done")
                        variant: "secondary"
                        uppercase: true
                        onClicked: dlg.close()
                    }
                }

                Rectangle {
                    width: 1
                    anchors.top: parent.top
                    anchors.bottom: parent.bottom
                    anchors.right: parent.right
                    color: dlg.borderColor
                }
            }

            // Right content pane
            StackLayout {
                Layout.fillWidth: true
                Layout.fillHeight: true
                currentIndex: dlg.tabIndex

                // Tab 0: Calendars
                Item {
                    ColumnLayout {
                        anchors.fill: parent
                        anchors.margins: 16
                        spacing: 10

                        // Group selector + Rename / Delete / Add
                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 6

                            Label {
                                text: qsTr("Group")
                                font.pixelSize: 12
                                font.capitalization: Font.AllUppercase
                                color: dlg.mutedColor
                            }

                            RenSelect {
                                id: groupCombo
                                Layout.preferredWidth: 140
                                Layout.preferredHeight: 32
                                fontSize: 13
                                model: backend.groups
                                currentIndex: Math.max(0, backend.groups.indexOf(backend.activeGroup))
                                onActivated: function(idx) {
                                    if (idx >= 0 && idx < backend.groups.length)
                                        backend.setActiveGroup(backend.groups[idx])
                                }
                            }

                            RenButton {
                                visible: backend.activeGroup !== "default"
                                text: qsTr("Delete")
                                variant: "ghost"
                                fontSize: 11
                                uppercase: true
                                onClicked: backend.deleteGroup(backend.activeGroup)
                            }

                            RenInput {
                                id: newGroupField
                                Layout.fillWidth: true
                                placeholderText: qsTr("New group name...")
                                onAccepted: {
                                    if (text.trim() !== "") {
                                        backend.createGroup(text.trim())
                                        text = ""
                                    }
                                }
                            }

                            RenButton {
                                text: qsTr("Add group")
                                variant: "secondary"
                                uppercase: true
                                enabled: newGroupField.text.trim() !== ""
                                onClicked: {
                                    backend.createGroup(newGroupField.text.trim())
                                    newGroupField.text = ""
                                }
                            }
                        }

                        Rectangle {
                            Layout.fillWidth: true
                            Layout.preferredHeight: 1
                            color: dlg.borderColor
                        }

                        // Calendars grouped by Provider · Account with inline Edit / Default / Delete
                        ListView {
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            clip: true
                            spacing: 2
                            model: backend.calendarListModel
                            ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

                            delegate: Item {
                                id: calRow
                                required property bool isHeader
                                required property string title
                                required property string subtitle
                                required property string slug
                                required property string calColor
                                required property bool calVisible
                                required property bool readOnly

                                readonly property bool isDefault: !isHeader && backend.defaultCalendarSlug === slug

                                width: ListView.view.width
                                height: isHeader ? 28 : 32

                                RowLayout {
                                    visible: calRow.isHeader
                                    anchors.fill: parent
                                    anchors.topMargin: 6
                                    spacing: 6

                                    Label {
                                        text: calRow.title
                                        font.pixelSize: 12
                                        font.weight: Font.DemiBold
                                        color: dlg.mutedColor
                                    }

                                    Label {
                                        visible: calRow.subtitle !== ""
                                        Layout.fillWidth: true
                                        text: "· " + calRow.subtitle
                                        font.pixelSize: 12
                                        color: dlg.mutedColor
                                        elide: Text.ElideRight
                                    }
                                }

                                RowLayout {
                                    visible: !calRow.isHeader
                                    anchors.fill: parent
                                    anchors.leftMargin: 2
                                    anchors.rightMargin: 4
                                    spacing: 6

                                    RenCheckBox {
                                        checked: calRow.calVisible
                                        boxColor: calRow.calColor || theme.accent
                                        onToggled: backend.toggleCalendarVisible(calRow.slug, checked)
                                    }

                                    Label {
                                        Layout.fillWidth: true
                                        text: calRow.title
                                        font.pixelSize: 13
                                        color: theme.foreground
                                        maximumLineCount: 1
                                        elide: Text.ElideRight

                                        MouseArea {
                                            anchors.fill: parent
                                            onClicked: backend.toggleCalendarVisible(calRow.slug, !calRow.calVisible)
                                        }
                                    }

                                    Label {
                                        visible: calRow.readOnly
                                        text: qsTr("Read-only")
                                        font.pixelSize: 10
                                        color: dlg.mutedColor
                                    }

                                    RenButton {
                                        visible: !calRow.readOnly
                                        text: calRow.isDefault ? qsTr("Default") : qsTr("Set default")
                                        fontSize: 10
                                        uppercase: true
                                        variant: calRow.isDefault ? "active" : "ghost"
                                        onClicked: backend.setDefaultCalendar(calRow.slug)
                                    }

                                    RenButton {
                                        text: qsTr("Edit")
                                        fontSize: 10
                                        uppercase: true
                                        variant: "ghost"
                                        onClicked: {
                                            dlg.editingCalSlug = calRow.slug
                                            dlg.editingCalName = calRow.title
                                            dlg.editingCalColor = calRow.calColor || "#7986cb"
                                            editCalNameField.text = calRow.title
                                            editCalPopup.open()
                                        }
                                    }
                                }
                            }
                        }

                        Rectangle {
                            Layout.fillWidth: true
                            Layout.preferredHeight: 1
                            color: dlg.borderColor
                        }

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 8

                            RenInput {
                                id: newCalField
                                Layout.fillWidth: true
                                placeholderText: qsTr("New local calendar name...")
                                onAccepted: {
                                    if (text.trim() !== "") {
                                        backend.createLocalCalendar(text.trim(), "#7986cb")
                                        text = ""
                                    }
                                }
                            }

                            RenButton {
                                text: qsTr("Create local")
                                variant: "secondary"
                                uppercase: true
                                enabled: newCalField.text.trim() !== ""
                                onClicked: {
                                    backend.createLocalCalendar(newCalField.text.trim(), "#7986cb")
                                    newCalField.text = ""
                                }
                            }

                            RenButton {
                                text: qsTr("Import .ics")
                                variant: "ghost"
                                uppercase: true
                                onClicked: {
                                    dlg.close()
                                    dlg.importIcsRequested()
                                }
                            }
                        }
                    }
                }

                // Tab 1: Accounts (clean list with Reconnect / Remove + Add Account modal trigger)
                Item {
                    ColumnLayout {
                        anchors.fill: parent
                        anchors.margins: 16
                        spacing: 12

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 8

                            Label {
                                Layout.fillWidth: true
                                text: qsTr("Connected accounts")
                                font.pixelSize: 11
                                font.weight: Font.DemiBold
                                font.capitalization: Font.AllUppercase
                                color: dlg.mutedColor
                            }

                            RenButton {
                                iconName: "plus"
                                iconSize: 13
                                text: qsTr("Add account")
                                variant: "primary"
                                fontSize: 11
                                uppercase: true
                                Layout.preferredHeight: 28
                                onClicked: {
                                    dlg.selectedProvider = "google"
                                    dlg.useCustomGoogleOAuth = false
                                    dlg.dynamicCredValues = ({})
                                    customClientIdField.text = ""
                                    customClientSecretField.text = ""
                                    backend.clearConnectState()
                                    connectModal.open()
                                }
                            }
                        }

                        // Empty state
                        Rectangle {
                            visible: backend.accounts.length === 0
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            radius: 0
                            color: Qt.alpha(theme.foreground, 0.03)
                            border.width: 1
                            border.color: dlg.borderColor

                            ColumnLayout {
                                anchors.centerIn: parent
                                spacing: 10

                                Label {
                                    Layout.alignment: Qt.AlignHCenter
                                    text: qsTr("No accounts connected yet")
                                    font.pixelSize: 13
                                    color: dlg.mutedColor
                                }

                                RenButton {
                                    Layout.alignment: Qt.AlignHCenter
                                    iconName: "plus"
                                    iconSize: 13
                                    text: qsTr("Add account")
                                    variant: "secondary"
                                    fontSize: 11
                                    uppercase: true
                                    onClicked: {
                                        dlg.selectedProvider = "google"
                                        dlg.useCustomGoogleOAuth = false
                                        dlg.dynamicCredValues = ({})
                                        customClientIdField.text = ""
                                        customClientSecretField.text = ""
                                        backend.clearConnectState()
                                        connectModal.open()
                                    }
                                }
                            }
                        }

                        // Connected accounts list (properly aligned actions)
                        ListView {
                            visible: backend.accounts.length > 0
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            clip: true
                            spacing: 8
                            boundsBehavior: Flickable.StopAtBounds
                            model: backend.accounts
                            ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

                            delegate: Rectangle {
                                id: accRow
                                required property var modelData
                                width: ListView.view.width
                                height: 58
                                radius: 0
                                color: Qt.alpha(theme.foreground, 0.04)
                                border.width: 1
                                border.color: dlg.borderColor

                                RowLayout {
                                    anchors.fill: parent
                                    anchors.leftMargin: 12
                                    anchors.rightMargin: 10
                                    spacing: 10

                                    ColumnLayout {
                                        Layout.fillWidth: true
                                        spacing: 3

                                        Label {
                                            Layout.fillWidth: true
                                            text: accRow.modelData.account
                                            font.pixelSize: 13
                                            font.weight: Font.Medium
                                            color: theme.foreground
                                            elide: Text.ElideRight
                                        }

                                        RowLayout {
                                            Layout.fillWidth: true
                                            spacing: 6

                                            Label {
                                                text: String(accRow.modelData.provider || "").toUpperCase()
                                                font.pixelSize: 10
                                                font.weight: Font.DemiBold
                                                color: theme.accent
                                            }

                                            Label {
                                                visible: !!accRow.modelData.localAuth
                                                text: "· " + qsTr("Custom OAuth")
                                                font.pixelSize: 11
                                                color: dlg.mutedColor
                                            }

                                            Label {
                                                Layout.fillWidth: true
                                                text: "· " + qsTr("%Ln calendars", "", accRow.modelData.calendarCount)
                                                font.pixelSize: 11
                                                color: dlg.mutedColor
                                                elide: Text.ElideRight
                                            }
                                        }
                                    }

                                    RenButton {
                                        text: qsTr("Reconnect")
                                        fontSize: 11
                                        uppercase: true
                                        variant: "secondary"
                                        Layout.preferredHeight: 28
                                        enabled: !backend.connectingAccount
                                        onClicked: {
                                            dlg.selectedProvider = accRow.modelData.provider
                                            dlg.useCustomGoogleOAuth = !!accRow.modelData.localAuth
                                            dlg.dynamicCredValues = ({})
                                            backend.reconnectAccount(accRow.modelData.provider, accRow.modelData.account)
                                        }
                                    }

                                    RenButton {
                                        text: qsTr("Remove")
                                        fontSize: 11
                                        uppercase: true
                                        variant: "ghost"
                                        Layout.preferredHeight: 28
                                        enabled: !backend.connectingAccount
                                        onClicked: backend.deleteAccount(accRow.modelData.provider, accRow.modelData.account)
                                    }
                                }
                            }
                        }

                        // Live connection / reconnect status strip
                        Rectangle {
                            visible: backend.connectMessage !== "" && !connectModal.opened
                            Layout.fillWidth: true
                            implicitHeight: accStatusLbl.implicitHeight + 16
                            radius: 0
                            color: backend.connectSucceeded
                                ? Qt.alpha(theme.colors.green || theme.accent, 0.14)
                                : (backend.connectingAccount
                                    ? Qt.alpha(theme.colors.blue || theme.accent, 0.14)
                                    : Qt.alpha(theme.colors.red || "#c34043", 0.16))
                            border.width: 1
                            border.color: backend.connectSucceeded
                                ? Qt.alpha(theme.colors.green || theme.accent, 0.45)
                                : (backend.connectingAccount
                                    ? Qt.alpha(theme.colors.blue || theme.accent, 0.45)
                                    : Qt.alpha(theme.colors.red || "#c34043", 0.45))

                            Label {
                                id: accStatusLbl
                                anchors.fill: parent
                                anchors.margins: 8
                                text: backend.connectMessage
                                font.pixelSize: 12
                                color: theme.foreground
                                wrapMode: Text.Wrap
                            }
                        }
                    }
                }

                // Tab 2: General
                Item {
                    ColumnLayout {
                        anchors.fill: parent
                        anchors.margins: 16
                        spacing: 12

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 8

                            Label {
                                Layout.fillWidth: true
                                text: qsTr("Time format")
                                font.pixelSize: 13
                                color: theme.foreground
                            }

                            RenButton {
                                text: qsTr("24h")
                                variant: backend.timeFormat === "24h" ? "active" : "secondary"
                                uppercase: true
                                onClicked: backend.setTimeFormat("24h")
                            }

                            RenButton {
                                text: qsTr("12h")
                                variant: backend.timeFormat === "12h" ? "active" : "secondary"
                                uppercase: true
                                onClicked: backend.setTimeFormat("12h")
                            }
                        }

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 8

                            Label {
                                Layout.fillWidth: true
                                text: qsTr("First day of week")
                                font.pixelSize: 13
                                color: theme.foreground
                            }

                            RenButton {
                                text: qsTr("Monday")
                                variant: backend.firstDayOfWeek === "monday" ? "active" : "secondary"
                                uppercase: true
                                onClicked: backend.setFirstDayOfWeek("monday")
                            }

                            RenButton {
                                text: qsTr("Sunday")
                                variant: backend.firstDayOfWeek === "sunday" ? "active" : "secondary"
                                uppercase: true
                                onClicked: backend.setFirstDayOfWeek("sunday")
                            }
                        }

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 8

                            Label {
                                Layout.fillWidth: true
                                text: qsTr("Default view")
                                font.pixelSize: 13
                                color: theme.foreground
                            }

                            RenButton {
                                text: qsTr("Month")
                                variant: backend.defaultView === "month" ? "active" : "secondary"
                                uppercase: true
                                onClicked: backend.setDefaultView("month")
                            }

                            RenButton {
                                text: qsTr("Week")
                                variant: backend.defaultView === "week" ? "active" : "secondary"
                                uppercase: true
                                onClicked: backend.setDefaultView("week")
                            }

                            RenButton {
                                text: qsTr("Day")
                                variant: backend.defaultView === "day" ? "active" : "secondary"
                                uppercase: true
                                onClicked: backend.setDefaultView("day")
                            }

                            RenButton {
                                text: qsTr("Year")
                                variant: backend.defaultView === "year" ? "active" : "secondary"
                                uppercase: true
                                onClicked: backend.setDefaultView("year")
                            }
                        }

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 6

                            Label {
                                Layout.fillWidth: true
                                text: qsTr("Default reminder")
                                font.pixelSize: 13
                                color: theme.foreground
                            }

                            Repeater {
                                model: dlg.defaultReminderOptions
                                delegate: RenButton {
                                    required property var modelData
                                    text: modelData.label
                                    fontSize: 11
                                    variant: backend.defaultReminderMinutes === modelData.mins ? "active" : "secondary"
                                    onClicked: backend.setDefaultReminderMinutes(modelData.mins)
                                }
                            }
                        }

                        RenCheckBox {
                            text: qsTr("Auto-sync remote calendars")
                            checked: backend.autoSyncEnabled
                            onToggled: backend.setAutoSyncEnabled(checked)
                        }

                        RenCheckBox {
                            text: qsTr("Show week numbers")
                            checked: backend.showWeekNumbers
                            onToggled: backend.setShowWeekNumbers(checked)
                        }

                        Rectangle {
                            Layout.fillWidth: true
                            Layout.preferredHeight: 1
                            color: dlg.borderColor
                        }

                        Label {
                            Layout.fillWidth: true
                            text: qsTr("Calendar directory: %1").arg(backend.calendarDir)
                            font.pixelSize: 12
                            color: dlg.mutedColor
                            wrapMode: Text.Wrap
                        }

                        Label {
                            Layout.fillWidth: true
                            text: qsTr("Time zone: %1").arg(backend.viewerTzid)
                            font.pixelSize: 12
                            color: dlg.mutedColor
                        }

                        Item { Layout.fillHeight: true }
                    }
                }
            }
        }
    }

    // Calendar rename / color / delete sub-popup
    Popup {
        id: editCalPopup
        anchors.centerIn: Overlay.overlay
        modal: true
        focus: true
        padding: 16
        Material.roundedScale: Material.NotRounded

        background: Rectangle {
            color: theme.background
            border.color: dlg.borderColor
            border.width: 1
            radius: 0
        }

        Overlay.modal: Rectangle {
            color: Qt.rgba(0, 0, 0, 0.5)
        }

        contentItem: ColumnLayout {
            implicitWidth: 320
            spacing: 10

            Label {
                text: qsTr("Edit calendar")
                font.pixelSize: 13
                font.weight: Font.DemiBold
                font.capitalization: Font.AllUppercase
                color: theme.foreground
            }

            RenInput {
                id: editCalNameField
                Layout.fillWidth: true
                placeholderText: qsTr("Calendar name")
            }

            RowLayout {
                Layout.fillWidth: true
                spacing: 6

                Repeater {
                    model: dlg.colorSwatches
                    delegate: Rectangle {
                        required property string modelData
                        Layout.preferredWidth: 22
                        Layout.preferredHeight: 22
                        radius: 0
                        color: modelData
                        border.width: dlg.editingCalColor.toLowerCase() === modelData.toLowerCase() ? 2 : 0
                        border.color: theme.foreground

                        MouseArea {
                            anchors.fill: parent
                            onClicked: dlg.editingCalColor = modelData
                        }
                    }
                }
            }

            RowLayout {
                Layout.fillWidth: true
                spacing: 8

                RenButton {
                    text: qsTr("Delete")
                    variant: "destructive"
                    uppercase: true
                    onClicked: {
                        backend.deleteCalendar(dlg.editingCalSlug)
                        editCalPopup.close()
                    }
                }

                Item { Layout.fillWidth: true }

                RenButton {
                    text: qsTr("Cancel")
                    variant: "ghost"
                    uppercase: true
                    onClicked: editCalPopup.close()
                }

                RenButton {
                    text: qsTr("Save")
                    variant: "primary"
                    uppercase: true
                    onClicked: {
                        if (editCalNameField.text.trim() !== "" && editCalNameField.text.trim() !== dlg.editingCalName)
                            backend.renameCalendar(dlg.editingCalSlug, editCalNameField.text.trim())
                        if (dlg.editingCalColor !== "")
                            backend.setCalendarColor(dlg.editingCalSlug, dlg.editingCalColor)
                        editCalPopup.close()
                    }
                }
            }
        }
    }

    Connections {
        target: backend
        function onConnectStateChanged() {
            if (backend.connectSucceeded && connectModal.opened)
                connectModal.close()
            else if (backend.connectFields.length > 0 && !connectModal.opened)
                connectModal.open()
        }
    }

    // Dedicated Connect Account modal
    Dialog {
        id: connectModal
        anchors.centerIn: Overlay.overlay
        width: 452
        modal: true
        focus: true
        padding: 0
        header: null
        footer: null
        Material.roundedScale: Material.NotRounded

        readonly property bool googleCredsValid: {
            if (dlg.selectedProvider !== "google" || !dlg.useCustomGoogleOAuth)
                return true
            const hasId = customClientIdField.text.trim() !== ""
            const hasSec = customClientSecretField.text.trim() !== ""
            if (hasId && hasSec) return true
            if (!hasId && !hasSec && backend.hasSavedGoogleOAuthConfig) return true
            return false
        }

        background: Rectangle {
            color: Qt.tint(theme.background, Qt.alpha(theme.foreground, 0.05))
            border.color: dlg.borderColor
            border.width: 1
            radius: 0
        }

        Overlay.modal: Rectangle {
            color: Qt.rgba(0, 0, 0, 0.55)
        }

        contentItem: ColumnLayout {
            width: connectModal.width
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
                    text: qsTr("Connect account")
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
                    onClicked: connectModal.close()
                }
            }

            ColumnLayout {
                Layout.fillWidth: true
                Layout.leftMargin: 18
                Layout.rightMargin: 18
                Layout.bottomMargin: 16
                spacing: 12

                Flow {
                    Layout.fillWidth: true
                    spacing: 6

                    Repeater {
                        model: backend.availableProviders.length > 0
                            ? backend.availableProviders
                            : ["google", "outlook", "icloud", "caldav", "webcal"]
                        delegate: RenButton {
                            required property string modelData
                            text: modelData
                            uppercase: true
                            fontSize: 11
                            variant: dlg.selectedProvider === modelData ? "active" : "secondary"
                            onClicked: {
                                dlg.selectedProvider = modelData
                                dlg.dynamicCredValues = ({})
                                backend.clearConnectState()
                            }
                        }
                    }
                }

                // Unobtrusive self-hosted Google OAuth option (bypasses caldir.org)
                ColumnLayout {
                    visible: dlg.selectedProvider === "google"
                    Layout.fillWidth: true
                    spacing: 8

                    RenCheckBox {
                        id: customOAuthCheck
                        text: qsTr("Use custom OAuth credentials")
                        checked: dlg.useCustomGoogleOAuth
                        onToggled: dlg.useCustomGoogleOAuth = checked
                    }

                    ColumnLayout {
                        visible: dlg.useCustomGoogleOAuth
                        Layout.fillWidth: true
                        spacing: 8

                        Label {
                            Layout.fillWidth: true
                            text: backend.hasSavedGoogleOAuthConfig
                                ? qsTr("Saved custom OAuth credentials found. Leave blank to reuse them, or enter new credentials to replace.")
                                : qsTr("Use your own Google Cloud Desktop OAuth credentials to authenticate directly via localhost without caldir.org.")
                            font.pixelSize: 11
                            color: dlg.mutedColor
                            wrapMode: Text.Wrap
                        }

                        RenInput {
                            id: customClientIdField
                            Layout.fillWidth: true
                            placeholderText: qsTr("Google OAuth Client ID")
                        }

                        RenInput {
                            id: customClientSecretField
                            Layout.fillWidth: true
                            echoMode: TextInput.Password
                            placeholderText: qsTr("Google OAuth Client Secret")
                        }
                    }
                }

                // Dynamic credential fields (for iCloud / CalDAV / Webcal)
                ColumnLayout {
                    visible: backend.connectFields.length > 0
                    Layout.fillWidth: true
                    spacing: 8

                    Repeater {
                        model: backend.connectFields
                        delegate: RenInput {
                            required property var modelData
                            Layout.fillWidth: true
                            placeholderText: modelData.label
                            echoMode: modelData.secret ? TextInput.Password : TextInput.Normal
                            onTextEdited: {
                                const next = Object.assign({}, dlg.dynamicCredValues)
                                next[modelData.id] = text
                                dlg.dynamicCredValues = next
                            }
                        }
                    }
                }

                Label {
                    Layout.fillWidth: true
                    text: backend.connectMessage !== ""
                        ? backend.connectMessage
                        : qsTr("Uses your existing caldir provider configuration and sessions.")
                    font.pixelSize: 11
                    color: backend.connectMessage !== "" && !backend.connectingAccount && !backend.connectSucceeded
                        ? (theme.colors.red || "#e46876")
                        : dlg.mutedColor
                    wrapMode: Text.Wrap
                }
            }

            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: 1
                color: dlg.borderColor
            }

            RowLayout {
                Layout.fillWidth: true
                Layout.leftMargin: 18
                Layout.rightMargin: 18
                Layout.topMargin: 12
                Layout.bottomMargin: 12
                spacing: 8

                Item { Layout.fillWidth: true }

                RenButton {
                    text: qsTr("Cancel")
                    variant: "ghost"
                    uppercase: true
                    onClicked: connectModal.close()
                }

                RenButton {
                    text: backend.connectingAccount ? qsTr("Connecting...") : qsTr("Connect")
                    variant: "primary"
                    uppercase: true
                    enabled: !backend.connectingAccount && connectModal.googleCredsValid
                    onClicked: dlg.startConnect()
                }
            }
        }
    }
}
