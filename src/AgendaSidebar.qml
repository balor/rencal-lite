import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

Rectangle {
    id: sidebar
    // Matches renCal's --sidebar: var(--background) (never Omarchy's tinted lighter_background).
    color: theme.background

    signal newEventRequested(string dateKey)
    signal eventClicked(string eventKey)

    readonly property color borderColor: Qt.alpha(theme.foreground, 0.15)
    readonly property color mutedColor: Qt.alpha(theme.foreground, 0.55)
    readonly property color hoverBg: Qt.alpha(theme.foreground, 0.05)
    readonly property color selectedBg: Qt.alpha(theme.foreground, 0.15)
    readonly property color todayColor: theme.colors.blue || theme.accent

    function contrastingOn(c) {
        const lum = 0.299 * c.r + 0.587 * c.g + 0.114 * c.b
        return lum > 0.52 ? "#111116" : "#f5f5f5"
    }

    function scrollAgendaTo(dateKey) {
        const idx = backend.agendaRowForDate(dateKey)
        if (idx >= 0)
            agendaList.positionViewAtIndex(idx, ListView.Beginning)
    }

    Connections {
        target: backend
        function onActiveDateChanged() { sidebar.scrollAgendaTo(backend.activeDateKey) }
        function onEventsLoaded() { sidebar.scrollAgendaTo(backend.activeDateKey) }
    }

    ColumnLayout {
        anchors.fill: parent
        spacing: 0

        // Top action button
        Item {
            Layout.fillWidth: true
            Layout.preferredHeight: 48

            RenButton {
                id: newBtn
                objectName: "newEventButton"
                anchors.fill: parent
                anchors.leftMargin: 12
                anchors.rightMargin: 12
                anchors.topMargin: 8
                anchors.bottomMargin: 8
                text: qsTr("+ New event")
                variant: "primary"
                uppercase: true
                onClicked: sidebar.newEventRequested(backend.activeDateKey)
            }
        }

        // Compact Mini-Calendar
        Item {
            Layout.fillWidth: true
            Layout.preferredHeight: 196

            ColumnLayout {
                anchors.fill: parent
                anchors.leftMargin: 12
                anchors.rightMargin: 12
                anchors.bottomMargin: 8
                spacing: 4

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 2
                    Repeater {
                        model: backend.weekdayLabels
                        delegate: Label {
                            required property string modelData
                            Layout.fillWidth: true
                            text: modelData.slice(0, 2)
                            font.pixelSize: 10
                            font.weight: Font.Medium
                            color: sidebar.mutedColor
                            horizontalAlignment: Text.AlignHCenter
                        }
                    }
                }

                GridLayout {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    columns: 7
                    rowSpacing: 1
                    columnSpacing: 1

                    Repeater {
                        model: backend.monthModel
                        delegate: Item {
                            required property string dateKey
                            required property int dayNumber
                            required property bool isCurrentMonth
                            required property bool isToday
                            required property bool isSelected
                            required property bool hasEvents

                            Layout.fillWidth: true
                            Layout.fillHeight: true

                            Rectangle {
                                anchors.centerIn: parent
                                width: 24
                                height: 24
                                radius: isToday ? 12 : Math.min(4, theme.radius)
                                color: isToday
                                    ? sidebar.todayColor
                                    : (isSelected
                                        ? sidebar.selectedBg
                                        : (miniHover.hovered ? sidebar.hoverBg : "transparent"))

                                Label {
                                    anchors.centerIn: parent
                                    text: dayNumber
                                    font.pixelSize: 11
                                    font.weight: isToday || isSelected ? Font.DemiBold : Font.Normal
                                    color: isToday
                                        ? sidebar.contrastingOn(sidebar.todayColor)
                                        : (isCurrentMonth ? theme.foreground : sidebar.mutedColor)
                                }

                                Rectangle {
                                    visible: hasEvents && !isToday
                                    width: 3
                                    height: 3
                                    radius: 2
                                    color: sidebar.todayColor
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    anchors.bottom: parent.bottom
                                    anchors.bottomMargin: 1
                                }
                            }

                            HoverHandler { id: miniHover }
                            MouseArea {
                                anchors.fill: parent
                                onClicked: backend.selectDate(dateKey)
                            }
                        }
                    }
                }
            }
        }

        Rectangle {
            Layout.fillWidth: true
            Layout.preferredHeight: 1
            color: sidebar.borderColor
        }

        // Virtualized Agenda ListView
        Item {
            Layout.fillWidth: true
            Layout.fillHeight: true

            ListView {
                id: agendaList
                objectName: "agendaList"
                anchors.fill: parent
                anchors.leftMargin: 8
                anchors.rightMargin: 8
                anchors.topMargin: 6
                anchors.bottomMargin: 6
                clip: true
                spacing: 2
                boundsBehavior: Flickable.StopAtBounds
                model: backend.agendaModel

                ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

                delegate: Item {
                    id: rowItem
                    required property int index
                    required property bool isHeader
                    required property string dateKey
                    required property string dateLabel
                    required property bool isToday
                    required property string eventKey
                    required property string summary
                    required property string timeLabel
                    required property string eventColor
                    required property bool isAllDay

                    width: ListView.view.width
                    height: isHeader ? 28 : 32

                    readonly property bool isEventSelected: !isHeader && backend.selectedEventKey === eventKey

                    Label {
                        visible: rowItem.isHeader
                        anchors.fill: parent
                        anchors.leftMargin: 6
                        anchors.topMargin: 6
                        text: rowItem.dateLabel
                        font.pixelSize: 11
                        font.weight: Font.DemiBold
                        font.capitalization: Font.AllUppercase
                        color: rowItem.isToday ? sidebar.todayColor : sidebar.mutedColor
                        verticalAlignment: Text.AlignVCenter
                        elide: Text.ElideRight
                    }

                    Rectangle {
                        visible: !rowItem.isHeader
                        anchors.fill: parent
                        radius: Math.min(4, theme.radius)
                        color: rowItem.isEventSelected
                            ? Qt.alpha(rowItem.eventColor || theme.accent, 0.25)
                            : (rowHover.hovered ? sidebar.hoverBg : "transparent")
                        border.width: rowItem.isEventSelected ? 1 : 0
                        border.color: rowItem.eventColor || theme.accent

                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 6
                            anchors.rightMargin: 6
                            spacing: 6

                            Rectangle {
                                Layout.preferredWidth: 3
                                Layout.preferredHeight: 18
                                radius: 1
                                color: rowItem.eventColor || theme.accent
                            }

                            Label {
                                Layout.fillWidth: true
                                text: rowItem.summary
                                font.pixelSize: 12
                                color: theme.foreground
                                maximumLineCount: 1
                                elide: Text.ElideRight
                            }

                            Label {
                                text: rowItem.timeLabel
                                font.pixelSize: 10
                                color: sidebar.mutedColor
                            }
                        }

                        HoverHandler { id: rowHover }
                        MouseArea {
                            anchors.fill: parent
                            onClicked: {
                                backend.selectDate(rowItem.dateKey)
                                sidebar.eventClicked(rowItem.eventKey)
                            }
                        }
                    }
                }
            }

            Label {
                anchors.centerIn: parent
                visible: agendaList.count === 0 && !backend.loading
                text: qsTr("No events in this range")
                font.pixelSize: 12
                color: sidebar.mutedColor
            }
        }
    }

    Rectangle {
        width: 1
        anchors.top: parent.top
        anchors.bottom: parent.bottom
        anchors.right: parent.right
        color: sidebar.borderColor
    }
}
