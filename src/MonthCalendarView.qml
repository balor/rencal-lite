import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

Item {
    id: root

    signal eventClicked(string eventKey)
    signal dayDoubleClicked(string dateKey)
    signal overflowClicked(string dateKey, var events)

    readonly property color borderColor: Qt.alpha(theme.foreground, 0.15)
    readonly property color mutedColor: Qt.alpha(theme.foreground, 0.55)
    readonly property color weekendBg: Qt.alpha(theme.foreground, 0.04)
    readonly property color selectedBg: Qt.alpha(theme.foreground, 0.14)
    readonly property color hoverBg: Qt.alpha(theme.foreground, 0.06)
    readonly property color todayColor: theme.colors.blue || theme.accent

    function contrastingOn(c) {
        const lum = 0.299 * c.r + 0.587 * c.g + 0.114 * c.b
        return lum > 0.52 ? "#111116" : "#f5f5f5"
    }

    ColumnLayout {
        anchors.fill: parent
        spacing: 0

        // Weekday column headers
        Rectangle {
            Layout.fillWidth: true
            Layout.preferredHeight: 28
            color: theme.background

            RowLayout {
                anchors.fill: parent
                spacing: 0
                Repeater {
                    model: backend.weekdayLabels
                    delegate: Label {
                        required property string modelData
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        text: modelData
                        font.pixelSize: 11
                        font.weight: Font.Medium
                        color: root.mutedColor
                        horizontalAlignment: Text.AlignHCenter
                        verticalAlignment: Text.AlignVCenter
                    }
                }
            }

            Rectangle {
                height: 1
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                color: root.borderColor
            }
        }

        // 6x7 Month Grid
        GridView {
            id: monthGrid
            objectName: "monthGrid"
            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true
            interactive: false
            cellWidth: Math.floor(width / 7)
            cellHeight: Math.max(80, Math.floor(height / 6))
            model: backend.monthModel

            delegate: Rectangle {
                id: cell
                required property int index
                required property string dateKey
                required property int dayNumber
                required property string monthLabel
                required property bool isCurrentMonth
                required property bool isToday
                required property bool isSelected
                required property bool isWeekend
                required property var visibleEvents
                required property var allEvents
                required property int overflowCount

                width: monthGrid.cellWidth
                height: monthGrid.cellHeight
                clip: true
                color: isSelected
                    ? root.selectedBg
                    : (isWeekend ? root.weekendBg : theme.background)

                readonly property int maxVisiblePills: Math.max(1, Math.min(4, Math.floor((height - 46) / 20)))
                readonly property var shownEvents: allEvents.slice(0, maxVisiblePills)
                readonly property int shownOverflow: Math.max(0, allEvents.length - maxVisiblePills)

                Rectangle {
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.bottom: parent.bottom
                    width: 1
                    visible: (cell.index % 7) !== 6
                    color: root.borderColor
                }
                Rectangle {
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.bottom: parent.bottom
                    height: 1
                    color: root.borderColor
                }

                MouseArea {
                    anchors.fill: parent
                    onClicked: backend.selectDate(cell.dateKey)
                    onDoubleClicked: root.dayDoubleClicked(cell.dateKey)
                }

                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 4
                    spacing: 1

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 4

                        Rectangle {
                            Layout.preferredWidth: cell.isToday ? 22 : Math.max(18, dayNumLbl.implicitWidth + 4)
                            Layout.preferredHeight: 20
                            radius: cell.isToday ? 10 : Math.min(4, theme.radius)
                            color: cell.isToday ? root.todayColor : "transparent"

                            Label {
                                id: dayNumLbl
                                anchors.centerIn: parent
                                text: cell.monthLabel !== ""
                                    ? (cell.monthLabel + " " + cell.dayNumber)
                                    : String(cell.dayNumber)
                                font.pixelSize: 11
                                font.weight: cell.isToday || cell.isSelected ? Font.DemiBold : Font.Normal
                                color: cell.isToday
                                    ? root.contrastingOn(root.todayColor)
                                    : (cell.isCurrentMonth ? theme.foreground : root.mutedColor)
                            }
                        }
                        Item { Layout.fillWidth: true }
                    }

                    Repeater {
                        model: cell.shownEvents
                        delegate: Rectangle {
                            id: evPill
                            required property var modelData
                            readonly property bool isSel: backend.selectedEventKey === modelData.key

                            Layout.fillWidth: true
                            Layout.preferredHeight: 19
                            clip: true
                            radius: Math.min(4, theme.radius)
                            color: modelData.isAllDay
                                ? Qt.alpha(modelData.color || theme.accent, evHover.hovered || isSel ? 0.36 : 0.24)
                                : (isSel
                                    ? Qt.alpha(modelData.color || theme.accent, 0.28)
                                    : (evHover.hovered ? root.hoverBg : "transparent"))
                            border.width: isSel ? 1 : 0
                            border.color: modelData.color || theme.accent

                            RowLayout {
                                anchors.fill: parent
                                anchors.leftMargin: 4
                                anchors.rightMargin: 4
                                spacing: 4

                                Rectangle {
                                    visible: !evPill.modelData.isAllDay
                                    Layout.preferredWidth: 6
                                    Layout.preferredHeight: 6
                                    radius: 3
                                    color: evPill.modelData.color || theme.accent
                                }

                                Label {
                                    Layout.fillWidth: true
                                    text: evPill.modelData.summary
                                    font.pixelSize: 11
                                    font.weight: evPill.modelData.isAllDay ? Font.Medium : Font.Normal
                                    color: theme.foreground
                                    maximumLineCount: 1
                                    elide: Text.ElideRight
                                }

                                Label {
                                    visible: evPill.modelData.timeLabel !== ""
                                    text: evPill.modelData.timeLabel
                                    font.pixelSize: 10
                                    color: root.mutedColor
                                }
                            }

                            HoverHandler { id: evHover }
                            MouseArea {
                                anchors.fill: parent
                                onClicked: function(mouse) {
                                    mouse.accepted = true
                                    backend.selectDate(cell.dateKey)
                                    root.eventClicked(evPill.modelData.key)
                                }
                            }
                        }
                    }

                    Label {
                        visible: cell.shownOverflow > 0
                        Layout.fillWidth: true
                        leftPadding: 4
                        text: qsTr("+%1 more").arg(cell.shownOverflow)
                        font.pixelSize: 10
                        font.weight: Font.Medium
                        color: moreHover.hovered ? theme.foreground : root.mutedColor

                        HoverHandler { id: moreHover }
                        MouseArea {
                            anchors.fill: parent
                            onClicked: function(mouse) {
                                mouse.accepted = true
                                root.overflowClicked(cell.dateKey, cell.allEvents)
                            }
                        }
                    }

                    Item { Layout.fillHeight: true }
                }
            }
        }
    }
}
