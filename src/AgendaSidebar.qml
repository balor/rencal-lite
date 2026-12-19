import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

Rectangle {
    id: sidebar
    // Matches renCal's --sidebar: var(--background) (never Omarchy's tinted lighter_background).
    color: theme.background

    signal newEventRequested(string dateKey)
    signal eventClicked(string eventKey)
    signal eventContextMenuRequested(string eventKey, real sceneX, real sceneY)

    readonly property color borderColor: Qt.alpha(theme.foreground, 0.15)
    readonly property color mutedColor: Qt.alpha(theme.foreground, 0.55)
    readonly property color hoverBg: Qt.alpha(theme.foreground, 0.15)
    readonly property color selectedBg: Qt.alpha(theme.accent, 0.24)
    readonly property color todayColor: theme.colors.blue || theme.accent
    readonly property color brandColor: theme.colors.red || theme.accent

    readonly property string monthHeading: {
        const parts = backend.headerTitle.trim().split(" ")
        return parts.length > 1 ? parts.slice(0, parts.length - 1).join(" ") : backend.headerTitle
    }
    readonly property string yearHeading: {
        const parts = backend.headerTitle.trim().split(" ")
        return parts.length > 1 ? parts[parts.length - 1] : ""
    }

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

        // Top sidebar toolbar (aligned with 44px main header, compact square '+' button)
        Item {
            Layout.fillWidth: true
            Layout.preferredHeight: 44

            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: 12
                anchors.rightMargin: 10
                spacing: 6

                Item { Layout.fillWidth: true }

                RenButton {
                    id: newBtn
                    objectName: "newEventButton"
                    iconName: "plus"
                    iconSize: 16
                    variant: "secondary"
                    Layout.preferredWidth: 32
                    Layout.preferredHeight: 32
                    ToolTip.visible: hovered
                    ToolTip.delay: 350
                    ToolTip.text: qsTr("New event (N)")
                    onClicked: sidebar.newEventRequested(backend.activeDateKey)
                }
            }
        }

        // Month & Year header with prev/next month chevrons (matches renCal Minical)
        Item {
            Layout.fillWidth: true
            Layout.preferredHeight: 38

            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: 12
                anchors.rightMargin: 10
                spacing: 4

                Label {
                    objectName: "headerTitle"
                    text: sidebar.monthHeading
                    font.pixelSize: 19
                    font.weight: Font.Bold
                    font.capitalization: Font.AllUppercase
                    color: theme.foreground
                    elide: Text.ElideRight
                }

                Label {
                    text: sidebar.yearHeading
                    font.pixelSize: 19
                    font.weight: Font.Normal
                    color: sidebar.brandColor
                    leftPadding: 4
                }

                Item { Layout.fillWidth: true }

                RenButton {
                    objectName: "prevButton"
                    iconName: "chevron-up"
                    iconSize: 14
                    variant: "ghost"
                    Layout.preferredWidth: 26
                    Layout.preferredHeight: 26
                    onClicked: backend.navigatePrev()
                }

                RenButton {
                    objectName: "nextButton"
                    iconName: "chevron-down"
                    iconSize: 14
                    variant: "ghost"
                    Layout.preferredWidth: 26
                    Layout.preferredHeight: 26
                    onClicked: backend.navigateNext()
                }
            }
        }

        // Compact Mini-Calendar with sharp square highlights & square event color dots
        Item {
            Layout.fillWidth: true
            Layout.preferredHeight: 204

            ColumnLayout {
                anchors.fill: parent
                anchors.leftMargin: 10
                anchors.rightMargin: 10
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
                            text: modelData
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
                    uniformCellWidths: true
                    rowSpacing: 2
                    columnSpacing: 1

                    Repeater {
                        model: backend.monthModel
                        delegate: Item {
                            id: miniCell
                            required property string dateKey
                            required property int dayNumber
                            required property bool isCurrentMonth
                            required property bool isToday
                            required property bool isSelected
                            required property bool hasEvents
                            required property var dotColors

                            Layout.fillWidth: true
                            Layout.fillHeight: true

                            Column {
                                anchors.centerIn: parent
                                spacing: 2

                                Rectangle {
                                    width: 22
                                    height: 20
                                    radius: 0
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    color: miniCell.isToday
                                        ? sidebar.todayColor
                                        : (miniCell.isSelected
                                            ? sidebar.selectedBg
                                            : (miniHover.hovered ? sidebar.hoverBg : "transparent"))
                                    border.width: !miniCell.isToday && miniCell.isSelected ? 1 : 0
                                    border.color: Qt.alpha(theme.accent, 0.72)

                                    Label {
                                        anchors.centerIn: parent
                                        text: miniCell.dayNumber
                                        font.pixelSize: 11
                                        font.weight: miniCell.isToday || miniCell.isSelected ? Font.DemiBold : Font.Normal
                                        color: miniCell.isToday
                                            ? sidebar.contrastingOn(sidebar.todayColor)
                                            : (miniCell.isCurrentMonth ? theme.foreground : sidebar.mutedColor)
                                    }
                                }

                                Row {
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    spacing: 2
                                    height: 3

                                    Repeater {
                                        model: miniCell.dotColors || []
                                        delegate: Rectangle {
                                            required property string modelData
                                            width: 3
                                            height: 3
                                            radius: 0
                                            color: modelData
                                        }
                                    }
                                }
                            }

                            HoverHandler { id: miniHover }
                            MouseArea {
                                anchors.fill: parent
                                onClicked: backend.selectDate(miniCell.dateKey)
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
                    required property string rsvp

                    readonly property bool isDeclined: rsvp === "declined"
                    readonly property bool isUnconfirmed: isDeclined || rsvp === "needs-action"
                    readonly property color evColor: eventColor || theme.accent

                    width: ListView.view.width
                    height: isHeader ? 28 : 30

                    readonly property bool isEventSelected: !isHeader && backend.selectedEventKey === eventKey

                    Label {
                        visible: rowItem.isHeader
                        anchors.fill: parent
                        anchors.leftMargin: 4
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
                        radius: 0
                        opacity: rowItem.isUnconfirmed ? 0.5 : 1.0
                        color: rowItem.isAllDay
                            ? (rowItem.isUnconfirmed
                                ? (rowHover.hovered ? sidebar.hoverBg : "transparent")
                                : Qt.tint(theme.background, Qt.alpha(rowItem.evColor, rowItem.isEventSelected ? 0.44 : (rowHover.hovered ? 0.36 : 0.22))))
                            : (rowItem.isEventSelected
                                ? Qt.alpha(rowItem.evColor, 0.28)
                                : (rowHover.hovered ? sidebar.hoverBg : "transparent"))
                        border.width: !rowItem.isUnconfirmed && (rowItem.isEventSelected || (rowItem.isAllDay && rowHover.hovered)) ? 1 : 0
                        border.color: rowItem.isEventSelected ? rowItem.evColor : Qt.alpha(rowItem.evColor, 0.75)

                        DashedBorder {
                            visible: rowItem.isAllDay && rowItem.isUnconfirmed
                            anchors.fill: parent
                            borderColor: rowItem.evColor
                        }

                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 6
                            anchors.rightMargin: 6
                            spacing: 6

                            Rectangle {
                                visible: !rowItem.isAllDay
                                Layout.preferredWidth: 3
                                Layout.preferredHeight: 16
                                radius: 0
                                color: rowItem.evColor
                            }

                            Label {
                                Layout.fillWidth: true
                                text: rowItem.summary
                                font.pixelSize: 12
                                font.strikeout: rowItem.isDeclined
                                color: theme.foreground
                                maximumLineCount: 1
                                elide: Text.ElideRight
                            }

                            Label {
                                text: rowItem.timeLabel
                                font.pixelSize: 10
                                font.strikeout: rowItem.isDeclined
                                color: sidebar.mutedColor
                            }
                        }

                        HoverHandler { id: rowHover }
                        MouseArea {
                            anchors.fill: parent
                            acceptedButtons: Qt.LeftButton | Qt.RightButton
                            onClicked: function(mouse) {
                                if (mouse.button === Qt.RightButton) {
                                    const pt = rowItem.mapToItem(null, mouse.x, mouse.y)
                                    sidebar.eventContextMenuRequested(rowItem.eventKey, pt.x, pt.y)
                                } else {
                                    backend.selectDate(rowItem.dateKey)
                                    sidebar.eventClicked(rowItem.eventKey)
                                }
                            }
                        }
                    }
                }
            }

            // Animated skeleton overlay during initial cold load
            Item {
                id: agendaSkeleton
                objectName: "agendaSkeleton"
                anchors.fill: parent
                anchors.leftMargin: 8
                anchors.rightMargin: 8
                anchors.topMargin: 6
                anchors.bottomMargin: 6
                clip: true
                opacity: backend.initialLoading ? 1.0 : 0.0
                visible: opacity > 0.01

                Behavior on opacity {
                    NumberAnimation { duration: 160; easing.type: Easing.OutCubic }
                }

                property real shimmerPhase: 0.0
                NumberAnimation on shimmerPhase {
                    from: 0.0
                    to: 1.0
                    duration: 1350
                    loops: Animation.Infinite
                    running: agendaSkeleton.visible
                }

                Column {
                    anchors.left: parent.left
                    anchors.right: parent.right
                    spacing: 2

                    Repeater {
                        model: [
                            { isHeader: true,  wFrac: 0.44, allDay: false },
                            { isHeader: false, wFrac: 0.68, allDay: true  },
                            { isHeader: false, wFrac: 0.56, allDay: false },
                            { isHeader: false, wFrac: 0.72, allDay: false },
                            { isHeader: true,  wFrac: 0.38, allDay: false },
                            { isHeader: false, wFrac: 0.62, allDay: false },
                            { isHeader: false, wFrac: 0.48, allDay: false },
                            { isHeader: true,  wFrac: 0.42, allDay: false },
                            { isHeader: false, wFrac: 0.74, allDay: true  },
                            { isHeader: false, wFrac: 0.52, allDay: false },
                            { isHeader: false, wFrac: 0.64, allDay: false },
                            { isHeader: true,  wFrac: 0.36, allDay: false },
                            { isHeader: false, wFrac: 0.58, allDay: false },
                            { isHeader: false, wFrac: 0.70, allDay: false }
                        ]
                        delegate: Item {
                            id: skRow
                            required property int index
                            required property var modelData
                            width: parent.width
                            height: modelData.isHeader ? 28 : 30

                            SkeletonBlock {
                                visible: skRow.modelData.isHeader
                                x: 4
                                y: 12
                                width: parent.width * skRow.modelData.wFrac
                                height: 10
                                phase: agendaSkeleton.shimmerPhase
                                phaseOffset: skRow.index * 0.045
                                baseAlpha: theme.light ? 0.08 : 0.09
                            }

                            Item {
                                visible: !skRow.modelData.isHeader
                                anchors.fill: parent

                                SkeletonBlock {
                                    anchors.fill: parent
                                    visible: skRow.modelData.allDay
                                    phase: agendaSkeleton.shimmerPhase
                                    phaseOffset: skRow.index * 0.045
                                    baseAlpha: theme.light ? 0.09 : 0.10
                                }

                                SkeletonBlock {
                                    visible: !skRow.modelData.allDay
                                    x: 6
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: 3
                                    height: 16
                                    phase: agendaSkeleton.shimmerPhase
                                    phaseOffset: skRow.index * 0.045
                                    baseAlpha: theme.light ? 0.14 : 0.16
                                }

                                SkeletonBlock {
                                    x: skRow.modelData.allDay ? 8 : 15
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: Math.max(48, (parent.width - 72) * skRow.modelData.wFrac)
                                    height: 10
                                    phase: agendaSkeleton.shimmerPhase
                                    phaseOffset: skRow.index * 0.045 + 0.02
                                }

                                SkeletonBlock {
                                    anchors.right: parent.right
                                    anchors.rightMargin: 6
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: 32
                                    height: 9
                                    phase: agendaSkeleton.shimmerPhase
                                    phaseOffset: skRow.index * 0.045 + 0.04
                                    baseAlpha: theme.light ? 0.055 : 0.065
                                }
                            }
                        }
                    }
                }
            }

            Label {
                anchors.centerIn: parent
                visible: agendaList.count === 0 && !backend.loading && !backend.initialLoading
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
