import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

Item {
    id: root

    signal eventClicked(string eventKey)
    signal eventContextMenuRequested(string eventKey, real sceneX, real sceneY)
    signal dayDoubleClicked(string dateKey)
    signal createDayRangeSelected(string startDateKey, string endDateKey)
    signal overflowClicked(string dateKey, var events)

    readonly property color borderColor: Qt.alpha(theme.foreground, 0.15)
    readonly property color monthBoundaryColor: Qt.alpha(theme.foreground, 0.34)
    readonly property color mutedColor: Qt.alpha(theme.foreground, 0.55)
    readonly property color weekendBg: Qt.alpha(theme.foreground, 0.04)
    readonly property color selectedBg: Qt.alpha(theme.accent, 0.20)
    readonly property color hoverBg: Qt.alpha(theme.foreground, 0.15)
    readonly property color todayColor: theme.colors.blue || theme.accent

    // Active drag state: "" | "move" | "create"
    property string dragKind: ""
    property string dragEventKey: ""
    property string dragSummary: ""
    property string dragColor: ""
    property string dragAnchorDate: ""
    property string dragHoverDate: ""
    property real dragPointerX: 0
    property real dragPointerY: 0

    readonly property string createStartDate: (dragKind === "create" && dragAnchorDate !== "" && dragHoverDate !== "")
        ? (dragAnchorDate <= dragHoverDate ? dragAnchorDate : dragHoverDate)
        : ""
    readonly property string createEndDate: (dragKind === "create" && dragAnchorDate !== "" && dragHoverDate !== "")
        ? (dragAnchorDate <= dragHoverDate ? dragHoverDate : dragAnchorDate)
        : ""

    function cancelDrag() {
        dragKind = ""
        dragEventKey = ""
        dragAnchorDate = ""
        dragHoverDate = ""
        autoScrollTimer.stop()
    }

    function contrastingOn(c) {
        const lum = 0.299 * c.r + 0.587 * c.g + 0.114 * c.b
        return lum > 0.52 ? "#111116" : "#f5f5f5"
    }

    function dateKeyAtListPoint(lx, ly) {
        const idx = monthList.indexAt(Math.max(1, Math.min(monthList.width - 1, lx)), monthList.contentY + ly)
        if (idx < 0) return ""
        const col = Math.max(0, Math.min(6, Math.floor((lx / Math.max(1, monthList.width)) * 7)))
        return backend.monthWeekDateKey(idx, col)
    }

    function scrollToDate(isoDate) {
        const row = backend.monthWeekRowForDate(isoDate)
        if (row >= 0) {
            // Place the target month's first week near the top of the viewport.
            monthList.positionViewAtIndex(Math.max(0, row), ListView.Beginning)
        }
    }

    function updateAutoScroll(ly) {
        if (dragKind === "") { autoScrollTimer.stop(); return }
        if (ly < 40 || ly > monthList.height - 40) {
            if (!autoScrollTimer.running) autoScrollTimer.start()
        } else {
            autoScrollTimer.stop()
        }
    }

    Timer {
        id: autoScrollTimer
        interval: 16
        repeat: true
        onTriggered: {
            if (root.dragKind === "") { stop(); return }
            let delta = 0
            if (root.dragPointerY < 40) delta = -10
            else if (root.dragPointerY > monthList.height - 40) delta = 10
            if (delta !== 0) {
                const maxY = Math.max(0, monthList.contentHeight - monthList.height)
                monthList.contentY = Math.max(0, Math.min(maxY, monthList.contentY + delta))
                const hovered = root.dateKeyAtListPoint(root.dragPointerX, root.dragPointerY)
                if (hovered !== "") root.dragHoverDate = hovered
            }
        }
    }

    Shortcut {
        sequence: "Escape"
        enabled: root.dragKind !== ""
        onActivated: root.cancelDrag()
    }

    Connections {
        target: backend
        function onScrollMonthToDateRequested(isoDate) {
            root.scrollToDate(isoDate)
        }
    }

    property bool initialScrollDone: false

    Component.onCompleted: {
        // Position the infinite-scroll track on the current month immediately if laid out.
        if (monthList.height > 0) {
            initialScrollDone = true
            const d = backend.activeDateKey
            if (d.length >= 7)
                scrollToDate(d.slice(0, 7) + "-01")
        }
    }

    ColumnLayout {
        anchors.fill: parent
        spacing: 0

        // Weekday header strip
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

        // Virtualized infinite-scroll Month ListView (520 week rows)
        Item {
            Layout.fillWidth: true
            Layout.fillHeight: true

            ListView {
                id: monthList
                objectName: "monthGrid"
                anchors.fill: parent
                clip: true
                boundsBehavior: Flickable.StopAtBounds
                interactive: root.dragKind === ""
                cacheBuffer: 420
                model: backend.monthWeekModel

                readonly property int rowHeight: Math.max(96, Math.floor(height / 5.5))

                onHeightChanged: {
                    if (!root.initialScrollDone && height > 0) {
                        root.initialScrollDone = true
                        const d = backend.activeDateKey
                        if (d.length >= 7)
                            root.scrollToDate(d.slice(0, 7) + "-01")
                    }
                }

                ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

                Timer {
                    id: scrollNotifyTimer
                    interval: 60
                    onTriggered: {
                        if (!root.initialScrollDone) return
                        const centerIdx = monthList.indexAt(monthList.width / 2, monthList.contentY + monthList.height * 0.45)
                        if (centerIdx < 0) return
                        const midKey = backend.monthWeekDateKey(centerIdx, 3)
                        if (midKey !== "")
                            backend.onMonthScrollChanged(midKey)
                    }
                }

                onContentYChanged: scrollNotifyTimer.restart()

                delegate: Item {
                    id: weekRow
                    required property int index
                    required property string weekStartDateKey
                    required property var days
                    required property int monthStartCol

                    width: monthList.width
                    height: monthList.rowHeight

                    RowLayout {
                        anchors.fill: parent
                        spacing: 0

                        Repeater {
                            model: weekRow.days
                            delegate: Rectangle {
                                id: cell
                                required property int index
                                required property var modelData

                                readonly property string dateKey: modelData.dateKey
                                readonly property int dayNumber: modelData.dayNumber
                                readonly property string monthLabel: modelData.monthLabel
                                readonly property bool isFocusedMonth: modelData.isFocusedMonth
                                readonly property bool isToday: modelData.isToday
                                readonly property bool isSelected: modelData.isSelected
                                readonly property bool isWeekend: modelData.isWeekend
                                readonly property var allEvents: modelData.allEvents

                                readonly property bool isDropTarget: root.dragKind === "move" && root.dragHoverDate === dateKey
                                readonly property bool isInCreateRange: root.dragKind === "create"
                                    && root.createStartDate !== ""
                                    && dateKey >= root.createStartDate
                                    && dateKey <= root.createEndDate

                                readonly property int maxVisiblePills: Math.max(1, Math.min(4, Math.floor((height - 46) / 20)))
                                readonly property var shownEvents: allEvents.slice(0, maxVisiblePills)
                                readonly property int shownOverflow: Math.max(0, allEvents.length - maxVisiblePills)

                                Layout.fillWidth: true
                                Layout.fillHeight: true
                                clip: true
                                color: isInCreateRange
                                    ? Qt.alpha(backend.defaultCalendarColor, 0.22)
                                    : (isDropTarget
                                        ? Qt.alpha(root.dragColor || theme.accent, 0.16)
                                        : (isSelected
                                            ? root.selectedBg
                                            : (isWeekend ? root.weekendBg : theme.background)))

                                // Subtle day dividers
                                Rectangle {
                                    anchors.right: parent.right
                                    anchors.top: parent.top
                                    anchors.bottom: parent.bottom
                                    width: 1
                                    visible: cell.index !== 6
                                    color: root.borderColor
                                }
                                Rectangle {
                                    anchors.left: parent.left
                                    anchors.right: parent.right
                                    anchors.bottom: parent.bottom
                                    height: 1
                                    color: root.borderColor
                                }

                                // Crisp month boundary highlight (horizontal above 1st-week days, vertical before day 1)
                                Rectangle {
                                    visible: cell.dayNumber <= 7
                                    anchors.left: parent.left
                                    anchors.right: parent.right
                                    anchors.top: parent.top
                                    height: 2
                                    color: root.monthBoundaryColor
                                }
                                Rectangle {
                                    visible: cell.dayNumber === 1 && cell.index > 0
                                    anchors.left: parent.left
                                    anchors.top: parent.top
                                    anchors.bottom: parent.bottom
                                    width: 2
                                    color: root.monthBoundaryColor
                                }

                                // Drop target highlight ring
                                Rectangle {
                                    visible: cell.isDropTarget
                                    anchors.fill: parent
                                    color: "transparent"
                                    border.width: 2
                                    border.color: root.dragColor || theme.accent
                                    z: 5
                                }

                                // Click to select, double-click to create, drag across cells to create multi-day event
                                MouseArea {
                                    anchors.fill: parent
                                    acceptedButtons: Qt.LeftButton
                                    preventStealing: true

                                    property real pressX: 0
                                    property real pressY: 0
                                    property bool creating: false

                                    onPressed: function(mouse) {
                                        pressX = mouse.x
                                        pressY = mouse.y
                                        creating = false
                                    }

                                    onPositionChanged: function(mouse) {
                                        if (!(mouse.buttons & Qt.LeftButton)) return
                                        if (!creating && Math.hypot(mouse.x - pressX, mouse.y - pressY) < 6)
                                            return
                                        const pt = cell.mapToItem(monthList, mouse.x, mouse.y)
                                        if (!creating) {
                                            creating = true
                                            root.dragKind = "create"
                                            root.dragAnchorDate = cell.dateKey
                                            root.dragHoverDate = cell.dateKey
                                        }
                                        root.dragPointerX = pt.x
                                        root.dragPointerY = pt.y
                                        const hit = root.dateKeyAtListPoint(pt.x, pt.y)
                                        if (hit !== "") root.dragHoverDate = hit
                                        root.updateAutoScroll(pt.y)
                                    }

                                    onReleased: {
                                        if (creating && root.dragKind === "create") {
                                            const s = root.createStartDate
                                            const e = root.createEndDate
                                            root.cancelDrag()
                                            creating = false
                                            if (s !== "" && e !== "")
                                                root.createDayRangeSelected(s, e)
                                            return
                                        }
                                        creating = false
                                        backend.selectDate(cell.dateKey)
                                    }

                                    onCanceled: {
                                        if (creating) root.cancelDrag()
                                        creating = false
                                    }

                                    onDoubleClicked: {
                                        if (!creating) root.dayDoubleClicked(cell.dateKey)
                                    }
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
                                            radius: 0
                                            color: cell.isToday ? root.todayColor : "transparent"

                                            Label {
                                                id: dayNumLbl
                                                anchors.centerIn: parent
                                                text: cell.monthLabel !== ""
                                                    ? (cell.monthLabel + " " + cell.dayNumber)
                                                    : String(cell.dayNumber)
                                                font.pixelSize: 11
                                                font.weight: cell.isToday || cell.isSelected || cell.monthLabel !== "" ? Font.DemiBold : Font.Normal
                                                color: cell.isToday
                                                    ? root.contrastingOn(root.todayColor)
                                                    : (cell.isFocusedMonth ? theme.foreground : root.mutedColor)
                                            }
                                        }
                                        Item { Layout.fillWidth: true }

                                        Label {
                                            visible: backend.showWeekNumbers && cell.index === 0
                                            text: {
                                                const parts = cell.dateKey.split("-")
                                                if (parts.length !== 3) return ""
                                                const d = new Date(Date.UTC(parseInt(parts[0], 10), parseInt(parts[1], 10) - 1, parseInt(parts[2], 10)))
                                                const dayNum = d.getUTCDay() || 7
                                                d.setUTCDate(d.getUTCDate() + 4 - dayNum)
                                                const yearStart = new Date(Date.UTC(d.getUTCFullYear(), 0, 1))
                                                const weekNo = Math.ceil((((d - yearStart) / 86400000) + 1) / 7)
                                                return "W" + weekNo
                                            }
                                            font.pixelSize: 10
                                            color: Qt.alpha(theme.foreground, 0.35)
                                        }
                                    }

                                    Repeater {
                                        model: cell.shownEvents
                                        delegate: Rectangle {
                                            id: evPill
                                            required property var modelData
                                            readonly property bool isSel: backend.selectedEventKey === modelData.key
                                            readonly property bool isMoving: root.dragKind === "move" && root.dragEventKey === modelData.key
                                            readonly property bool canDrag: !modelData.readOnly
                                            readonly property string rsvp: modelData.rsvp || ""
                                            readonly property bool isDeclined: rsvp === "declined"
                                            readonly property bool isUnconfirmed: isDeclined || rsvp === "needs-action"
                                            readonly property color evColor: modelData.color || theme.accent

                                            Layout.fillWidth: true
                                            Layout.preferredHeight: 19
                                            clip: true
                                            opacity: isMoving ? 0.35 : (isUnconfirmed ? 0.5 : 1.0)
                                            radius: 0
                                            color: modelData.isAllDay
                                                ? (isUnconfirmed
                                                    ? (evMouse.containsMouse ? root.hoverBg : "transparent")
                                                    : Qt.tint(theme.background, Qt.alpha(evColor, isSel ? 0.46 : (evMouse.containsMouse ? 0.40 : 0.24))))
                                                : (isSel
                                                    ? Qt.alpha(evColor, 0.32)
                                                    : (evMouse.containsMouse ? root.hoverBg : "transparent"))
                                            border.width: !isUnconfirmed && (isSel || (modelData.isAllDay && evMouse.containsMouse)) ? 1 : 0
                                            border.color: isSel ? evColor : Qt.alpha(evColor, 0.78)

                                            DashedBorder {
                                                visible: evPill.modelData.isAllDay && evPill.isUnconfirmed
                                                anchors.fill: parent
                                                borderColor: evPill.evColor
                                            }

                                            RowLayout {
                                                anchors.fill: parent
                                                anchors.leftMargin: 4
                                                anchors.rightMargin: 4
                                                spacing: 5

                                                Rectangle {
                                                    visible: !evPill.modelData.isAllDay
                                                    Layout.preferredWidth: 5
                                                    Layout.preferredHeight: 5
                                                    radius: 0
                                                    color: evPill.isUnconfirmed ? "transparent" : evPill.evColor
                                                    border.width: evPill.isUnconfirmed ? 1 : 0
                                                    border.color: evPill.evColor
                                                }

                                                Label {
                                                    Layout.fillWidth: true
                                                    text: evPill.modelData.summary
                                                    font.pixelSize: 11
                                                    font.weight: evPill.modelData.isAllDay ? Font.Medium : Font.Normal
                                                    font.strikeout: evPill.isDeclined
                                                    color: theme.foreground
                                                    maximumLineCount: 1
                                                    elide: Text.ElideRight
                                                }

                                                Label {
                                                    visible: evPill.modelData.timeLabel !== ""
                                                    text: evPill.modelData.timeLabel
                                                    font.pixelSize: 10
                                                    font.strikeout: evPill.isDeclined
                                                    color: root.mutedColor
                                                }
                                            }

                                            MouseArea {
                                                id: evMouse
                                                anchors.fill: parent
                                                hoverEnabled: true
                                                acceptedButtons: Qt.LeftButton | Qt.RightButton
                                                preventStealing: true
                                                cursorShape: dragging ? Qt.ClosedHandCursor : Qt.PointingHandCursor

                                                property real pressX: 0
                                                property real pressY: 0
                                                property bool dragging: false

                                                onPressed: function(mouse) {
                                                    mouse.accepted = true
                                                    if (mouse.button === Qt.RightButton) {
                                                        dragging = false
                                                        const pt = evPill.mapToItem(null, mouse.x, mouse.y)
                                                        root.eventContextMenuRequested(evPill.modelData.key, pt.x, pt.y)
                                                        return
                                                    }
                                                    pressX = mouse.x
                                                    pressY = mouse.y
                                                    dragging = false
                                                }

                                                onPositionChanged: function(mouse) {
                                                    if (!(mouse.buttons & Qt.LeftButton) || !evPill.canDrag) return
                                                    if (!dragging && Math.hypot(mouse.x - pressX, mouse.y - pressY) < 6)
                                                        return
                                                    const pt = evPill.mapToItem(monthList, mouse.x, mouse.y)
                                                    if (!dragging) {
                                                        dragging = true
                                                        root.dragKind = "move"
                                                        root.dragEventKey = evPill.modelData.key
                                                        root.dragSummary = evPill.modelData.summary
                                                        root.dragColor = evPill.modelData.color || theme.accent
                                                        root.dragHoverDate = cell.dateKey
                                                    }
                                                    root.dragPointerX = pt.x
                                                    root.dragPointerY = pt.y
                                                    const hit = root.dateKeyAtListPoint(pt.x, pt.y)
                                                    if (hit !== "") root.dragHoverDate = hit
                                                    root.updateAutoScroll(pt.y)
                                                }

                                                onReleased: function(mouse) {
                                                    if (mouse.button === Qt.RightButton)
                                                        return
                                                    if (!dragging) {
                                                        backend.selectDate(cell.dateKey)
                                                        root.eventClicked(evPill.modelData.key)
                                                        return
                                                    }
                                                    const key = root.dragEventKey
                                                    const targetDate = root.dragHoverDate
                                                    root.cancelDrag()
                                                    dragging = false
                                                    if (targetDate !== "")
                                                        backend.rescheduleEvent(key, targetDate, 0, true)
                                                }

                                                onCanceled: {
                                                    if (dragging) root.cancelDrag()
                                                    dragging = false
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
            }

            // Animated skeleton overlay during initial cold load (sits below day numbers)
            Item {
                id: monthSkeleton
                objectName: "monthSkeleton"
                anchors.fill: parent
                z: 15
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
                    running: monthSkeleton.visible
                }

                readonly property int rowsVisible: Math.max(5, Math.ceil(height / Math.max(96, monthList.rowHeight)))
                readonly property real cellW: width / 7.0
                readonly property int cellH: monthList.rowHeight

                Repeater {
                    model: monthSkeleton.rowsVisible * 7
                    delegate: Item {
                        id: mSkCell
                        required property int index
                        readonly property int rowIdx: Math.floor(index / 7)
                        readonly property int colIdx: index % 7
                        // Deterministic organic pattern of 0..3 pills per cell.
                        readonly property int pillCount: [2, 1, 3, 2, 1, 0, 1,
                                                          1, 2, 2, 3, 2, 1, 0,
                                                          2, 3, 1, 2, 2, 0, 1,
                                                          1, 2, 2, 1, 3, 1, 0,
                                                          2, 1, 2, 2, 1, 0, 1,
                                                          1, 2, 1, 2, 1, 0, 0][index % 42]

                        x: colIdx * monthSkeleton.cellW
                        y: rowIdx * monthSkeleton.cellH
                        width: monthSkeleton.cellW
                        height: monthSkeleton.cellH

                        Column {
                            anchors.fill: parent
                            anchors.leftMargin: 5
                            anchors.rightMargin: 6
                            anchors.topMargin: 28
                            spacing: 3

                            Repeater {
                                model: mSkCell.pillCount
                                delegate: SkeletonBlock {
                                    required property int index
                                    width: Math.max(24, parent.width * ([0.82, 0.64, 0.74][(mSkCell.index + index) % 3]))
                                    height: 15
                                    accentBar: index === 0 && (mSkCell.index % 3 === 0)
                                    phase: monthSkeleton.shimmerPhase
                                    phaseOffset: mSkCell.rowIdx * 0.06 + mSkCell.colIdx * 0.045 + index * 0.025
                                }
                            }
                        }
                    }
                }
            }

            // Floating drag pill following pointer during Month drag-to-reschedule
            Rectangle {
                visible: root.dragKind === "move"
                x: Math.max(4, Math.min(monthList.width - width - 4, root.dragPointerX - width / 2))
                y: Math.max(4, Math.min(monthList.height - height - 4, root.dragPointerY - height / 2))
                width: Math.min(200, floatLbl.implicitWidth + 22)
                height: 24
                z: 30
                radius: 0
                color: Qt.tint(theme.background, Qt.alpha(root.dragColor || theme.accent, 0.35))
                border.width: 1
                border.color: root.dragColor || theme.accent

                Label {
                    id: floatLbl
                    anchors.fill: parent
                    leftPadding: 8
                    rightPadding: 8
                    text: root.dragSummary
                    font.pixelSize: 11
                    font.weight: Font.Medium
                    color: theme.foreground
                    verticalAlignment: Text.AlignVCenter
                    maximumLineCount: 1
                    elide: Text.ElideRight
                }
            }
        }
    }
}
