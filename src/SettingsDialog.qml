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

    readonly property color borderColor: Qt.alpha(theme.foreground, 0.15)
    readonly property color mutedColor: Qt.alpha(theme.foreground, 0.55)
    readonly property color surfaceBg: Qt.tint(theme.background, Qt.alpha(theme.foreground, 0.03))
    readonly property color hoverBg: Qt.alpha(theme.foreground, 0.06)
    readonly property color activeNavBg: Qt.alpha(theme.foreground, 0.10)

    background: Rectangle {
        color: theme.background
        border.color: dlg.borderColor
        border.width: 1
        radius: 0
    }

    Overlay.modal: Rectangle {
        color: Qt.rgba(0, 0, 0, 0.5)
    }

    contentItem: Item {
        implicitWidth: 680
        implicitHeight: 500

        RowLayout {
            anchors.fill: parent
            spacing: 0

            // Left navigation column (matches renCal SettingsWindow)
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

                            Label {
                                anchors.fill: parent
                                leftPadding: 10
                                rightPadding: 10
                                text: navItem.modelData.label
                                font.pixelSize: 13
                                font.weight: navItem.active ? Font.Medium : Font.Normal
                                color: navItem.active ? theme.foreground : dlg.mutedColor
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

                // Tab 0: Calendars (Groups column + Account-grouped calendars list)
                Item {
                    ColumnLayout {
                        anchors.fill: parent
                        anchors.margins: 16
                        spacing: 12

                        // Group bar: compact uniform 32px row
                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 8

                            Label {
                                text: qsTr("Group")
                                font.pixelSize: 12
                                font.capitalization: Font.AllUppercase
                                color: dlg.mutedColor
                            }

                            ComboBox {
                                id: groupCombo
                                Layout.preferredWidth: 132
                                Layout.preferredHeight: 32
                                font.pixelSize: 13
                                model: backend.groups
                                currentIndex: Math.max(0, backend.groups.indexOf(backend.activeGroup))
                                Material.roundedScale: Material.NotRounded
                                background: Rectangle {
                                    radius: 0
                                    color: Qt.alpha(theme.foreground, 0.05)
                                    border.width: 1
                                    border.color: dlg.borderColor
                                }
                                onActivated: function(idx) {
                                    if (idx >= 0 && idx < backend.groups.length)
                                        backend.setActiveGroup(backend.groups[idx])
                                }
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

                        // Calendars grouped by Provider · Account with colored RenCheckBox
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

                                width: ListView.view.width
                                height: isHeader ? 28 : 30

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
                                    anchors.rightMargin: 8
                                    spacing: 8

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
                                }
                            }
                        }

                        Rectangle {
                            Layout.fillWidth: true
                            Layout.preferredHeight: 1
                            color: dlg.borderColor
                        }

                        // Create local calendar bar: compact uniform 32px row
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
                        }
                    }
                }

                // Tab 1: Accounts
                Item {
                    ColumnLayout {
                        anchors.fill: parent
                        anchors.margins: 16
                        spacing: 12

                        ListView {
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            clip: true
                            spacing: 6
                            model: backend.accounts

                            delegate: Rectangle {
                                required property var modelData
                                width: ListView.view.width
                                height: 48
                                radius: 0
                                color: Qt.alpha(theme.foreground, 0.05)
                                border.width: 1
                                border.color: dlg.borderColor

                                RowLayout {
                                    anchors.fill: parent
                                    anchors.leftMargin: 12
                                    anchors.rightMargin: 12
                                    spacing: 10

                                    ColumnLayout {
                                        Layout.fillWidth: true
                                        spacing: 1

                                        Label {
                                            text: modelData.provider + " · " + modelData.account
                                            font.pixelSize: 13
                                            font.weight: Font.Medium
                                            color: theme.foreground
                                            elide: Text.ElideRight
                                        }

                                        Label {
                                            text: qsTr("%Ln calendars", "", modelData.calendarCount)
                                            font.pixelSize: 11
                                            color: dlg.mutedColor
                                        }
                                    }
                                }
                            }
                        }

                        Label {
                            Layout.fillWidth: true
                            text: qsTr("Uses your existing caldir provider configuration and sessions.")
                            font.pixelSize: 11
                            color: dlg.mutedColor
                            wrapMode: Text.Wrap
                        }
                    }
                }

                // Tab 2: General
                Item {
                    ColumnLayout {
                        anchors.fill: parent
                        anchors.margins: 16
                        spacing: 14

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
}
