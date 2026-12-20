import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

Item {
    id: root

    signal daySelected(string dateKey, bool openDayView)
    signal monthSelected(string dateKey)

    readonly property color borderColor: Qt.alpha(theme.foreground, 0.14)
    readonly property color mutedColor: Qt.alpha(theme.foreground, 0.45)
    readonly property color hoverBg: Qt.alpha(theme.foreground, 0.15)

    property int activeYear: parseInt(backend.activeDateKey.slice(0, 4), 10) || new Date().getFullYear()
    property var monthsData: []

    function refreshMonths() {
        if (!visible)
            return
        const y = parseInt(backend.activeDateKey.slice(0, 4), 10)
        if (!isNaN(y) && y > 0)
            activeYear = y
        monthsData = backend.yearMonths(activeYear)
    }

    onVisibleChanged: if (visible) refreshMonths()
    Component.onCompleted: refreshMonths()

    Connections {
        target: backend
        function onEventsLoaded() { root.refreshMonths() }
        function onActiveDateChanged() { root.refreshMonths() }
        function onSettingsChanged() { root.refreshMonths() }
        function onViewModeChanged() {
            if (backend.viewMode === 3)
                root.refreshMonths()
        }
    }

    Flickable {
        id: flick
        anchors.fill: parent
        contentWidth: width
        contentHeight: gridWrap.implicitHeight + 24
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

        Item {
            id: gridWrap
            width: flick.width
            implicitHeight: yearGrid.implicitHeight + 16

            GridLayout {
                id: yearGrid
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.margins: 12
                columns: root.width >= 980 ? 4 : (root.width >= 680 ? 3 : 2)
                uniformCellWidths: true
                columnSpacing: 12
                rowSpacing: 12

                Repeater {
                    model: root.monthsData

                    delegate: Rectangle {
                        id: monthCard
                        required property var modelData
                        Layout.fillWidth: true
                        Layout.preferredHeight: 204
                        radius: 0
                        color: Qt.tint(theme.background, Qt.alpha(theme.foreground, 0.02))
                        border.color: root.borderColor
                        border.width: 1

                        ColumnLayout {
                            anchors.fill: parent
                            anchors.margins: 8
                            spacing: 4

                            // Month title (click opens Month view for that month)
                            Rectangle {
                                Layout.fillWidth: true
                                Layout.preferredHeight: 22
                                radius: 0
                                color: mTitleHover.hovered ? root.hoverBg : "transparent"

                                Label {
                                    anchors.verticalCenter: parent.verticalCenter
                                    anchors.left: parent.left
                                    anchors.leftMargin: 2
                                    text: monthCard.modelData.name
                                    font.pixelSize: 11
                                    font.weight: Font.DemiBold
                                    font.letterSpacing: 0.6
                                    color: theme.foreground
                                }

                                HoverHandler { id: mTitleHover }
                                MouseArea {
                                    anchors.fill: parent
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        const mm = monthCard.modelData.month
                                        const mStr = (mm < 10 ? "0" : "") + mm
                                        root.monthSelected(root.activeYear + "-" + mStr + "-01")
                                    }
                                }
                            }

                            // Weekday micro-header
                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 0

                                Repeater {
                                    model: backend.weekdayLabels
                                    delegate: Label {
                                        required property string modelData
                                        Layout.fillWidth: true
                                        horizontalAlignment: Text.AlignHCenter
                                        text: modelData.slice(0, 2)
                                        font.pixelSize: 9
                                        font.weight: Font.Medium
                                        color: root.mutedColor
                                    }
                                }
                            }

                            // 6x7 days grid
                            GridLayout {
                                Layout.fillWidth: true
                                Layout.fillHeight: true
                                columns: 7
                                uniformCellWidths: true
                                columnSpacing: 1
                                rowSpacing: 1

                                Repeater {
                                    model: monthCard.modelData.days

                                    delegate: Rectangle {
                                        id: dayCell
                                        required property var modelData
                                        Layout.fillWidth: true
                                        Layout.fillHeight: true
                                        radius: 0
                                        color: modelData.isToday
                                            ? theme.accent
                                            : (modelData.isSelected
                                                ? Qt.alpha(theme.accent, 0.22)
                                                : (dayHover.hovered && modelData.inMonth ? root.hoverBg : "transparent"))
                                        border.color: modelData.isSelected && !modelData.isToday
                                            ? theme.accent
                                            : "transparent"
                                        border.width: modelData.isSelected && !modelData.isToday ? 1 : 0

                                        Label {
                                            anchors.centerIn: parent
                                            anchors.verticalCenterOffset: dayCell.modelData.eventColors.length > 0 ? -2 : 0
                                            text: dayCell.modelData.day
                                            font.pixelSize: 10
                                            font.weight: dayCell.modelData.isToday ? Font.Bold : Font.Normal
                                            color: dayCell.modelData.isToday
                                                ? theme.background
                                                : (dayCell.modelData.inMonth ? theme.foreground : Qt.alpha(theme.foreground, 0.22))
                                        }

                                        // Sharp square event indicator bars along the bottom
                                        Row {
                                            visible: dayCell.modelData.inMonth && dayCell.modelData.eventColors.length > 0
                                            anchors.horizontalCenter: parent.horizontalCenter
                                            anchors.bottom: parent.bottom
                                            anchors.bottomMargin: 2
                                            spacing: 2

                                            Repeater {
                                                model: dayCell.modelData.eventColors
                                                delegate: Rectangle {
                                                    required property string modelData
                                                    width: 4
                                                    height: 2
                                                    radius: 0
                                                    color: dayCell.modelData.isToday ? theme.background : modelData
                                                }
                                            }
                                        }

                                        HoverHandler { id: dayHover }
                                        MouseArea {
                                            anchors.fill: parent
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: root.daySelected(dayCell.modelData.dateKey, false)
                                            onDoubleClicked: root.daySelected(dayCell.modelData.dateKey, true)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
