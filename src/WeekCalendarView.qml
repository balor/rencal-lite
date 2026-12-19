import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

Item {
    id: root

    signal eventClicked(string eventKey)
    signal eventContextMenuRequested(string eventKey, real sceneX, real sceneY)
    signal slotDoubleClicked(string dateKey, int startMinutes)
    signal createRangeSelected(string dateKey, int startMinutes, int endMinutes)

    readonly property int hourHeight: 56
    readonly property int gutterWidth: 52
    readonly property color borderColor: Qt.alpha(theme.foreground, 0.15)
    readonly property color mutedColor: Qt.alpha(theme.foreground, 0.55)
    readonly property color weekendBg: Qt.alpha(theme.foreground, 0.04)
    readonly property color todayColor: theme.colors.blue || theme.accent
    readonly property color brandColor: theme.colors.red || theme.accent
    readonly property int currentMinutes: {
        const now = new Date()
        return now.getHours() * 60 + now.getMinutes()
    }

    // Active drag state: "" | "move" | "resize-top" | "resize-bottom" | "create"
    property string dragKind: ""
    property string dragEventKey: ""
    property string dragSummary: ""
    property string dragColor: ""
    property int dragGrabOffsetMins: 0
    property int dragDurationMins: 60
    property int dragOrigStartMins: 0
    property int dragOrigEndMins: 0
    property int dragTargetCol: -1
    property string dragTargetDateKey: ""
    property int dragPreviewStartMins: 0
    property int dragPreviewEndMins: 0
    property int dragAnchorMins: 0
    property real dragPointerViewY: -1

    // Horizontal 2-finger swipe navigation + directional slide animation state
    property real slideOffsetX: 0
    property real slideOpacity: 1.0
    property real swipeAccumX: 0
    property bool swipeLocked: false
    property string lastStartDateKey: ""
    property int lastColCount: 0

    function playSlideAnimation(direction) {
        // direction > 0 => moved forward (next): new content enters from right (+X -> 0)
        // direction < 0 => moved backward (prev): new content enters from left (-X -> 0)
        springBackAnim.stop()
        slideAnim.stop()
        slideAnim.startX = direction * 176
        slideOffsetX = slideAnim.startX
        slideOpacity = 0.25
        slideAnim.start()
    }

    ParallelAnimation {
        id: slideAnim
        property real startX: 0

        NumberAnimation {
            target: root
            property: "slideOffsetX"
            from: slideAnim.startX
            to: 0
            duration: 220
            easing.type: Easing.OutCubic
        }
        NumberAnimation {
            target: root
            property: "slideOpacity"
            from: 0.25
            to: 1.0
            duration: 220
            easing.type: Easing.OutCubic
        }
    }

    NumberAnimation {
        id: springBackAnim
        target: root
        property: "slideOffsetX"
        to: 0
        duration: 150
        easing.type: Easing.OutCubic
    }

    Timer {
        id: swipeResetTimer
        interval: 170
        onTriggered: {
            root.swipeAccumX = 0
            root.swipeLocked = false
            if (!slideAnim.running && root.slideOffsetX !== 0)
                springBackAnim.start()
        }
    }

    Connections {
        target: backend.weekModel
        function onModelReset() {
            const firstKey = backend.weekColumnDateKey(0)
            const cols = backend.viewMode === 2 ? 1 : 7
            if (!backend.initialLoading
                && root.lastStartDateKey !== ""
                && firstKey !== ""
                && firstKey !== root.lastStartDateKey
                && cols === root.lastColCount) {
                root.playSlideAnimation(firstKey > root.lastStartDateKey ? 1 : -1)
            }
            if (firstKey !== "") {
                root.lastStartDateKey = firstKey
                root.lastColCount = cols
            }
        }
    }

    function handleHorizontalWheel(event) {
        if (root.dragKind !== "" || backend.initialLoading)
            return
        const dx = event.pixelDelta.x !== 0 ? event.pixelDelta.x : event.angleDelta.x * 0.6
        const dy = event.pixelDelta.y !== 0 ? event.pixelDelta.y : event.angleDelta.y * 0.6
        if (Math.abs(dx) < 0.5 || Math.abs(dx) <= Math.abs(dy) * 1.35) {
            event.accepted = false
            return
        }

        event.accepted = true
        swipeResetTimer.restart()

        if (event.phase === Qt.ScrollBegin) {
            root.swipeLocked = false
            root.swipeAccumX = 0
        }
        // Ignore post-flick inertia so one 2-finger swipe moves exactly one week/day.
        if (event.phase === Qt.ScrollMomentum)
            return

        if (event.phase === Qt.ScrollEnd) {
            root.swipeAccumX = 0
            if (!slideAnim.running && root.slideOffsetX !== 0)
                springBackAnim.start()
            return
        }

        if (root.swipeLocked)
            return

        root.swipeAccumX += dx
        const threshold = 55
        if (Math.abs(root.swipeAccumX) >= threshold) {
            const goNext = root.swipeAccumX < 0
            root.swipeAccumX = 0
            root.swipeLocked = true
            if (goNext)
                backend.navigateNext()
            else
                backend.navigatePrev()
        } else if (!slideAnim.running) {
            // Subtle damped rubber-band feedback following the fingers before threshold.
            springBackAnim.stop()
            root.slideOffsetX = Math.max(-28, Math.min(28, root.swipeAccumX * 0.45))
        }
    }

    function cancelDrag() {
        dragKind = ""
        dragEventKey = ""
        dragTargetCol = -1
        dragPointerViewY = -1
        autoScrollTimer.stop()
    }

    function snap15(mins) {
        return Math.round(mins / 15) * 15
    }

    function yToMinutes(y) {
        return Math.max(0, Math.min(24 * 60, (y / hourHeight) * 60))
    }

    function colDateKey(colIdx) {
        return backend.weekColumnDateKey(colIdx)
    }

    function updateAutoScroll(viewY) {
        dragPointerViewY = viewY
        if (dragKind === "") {
            autoScrollTimer.stop()
            return
        }
        const edge = 44
        if (viewY < edge || viewY > timeFlick.height - edge) {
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
            const edge = 44
            let delta = 0
            if (root.dragPointerViewY < edge) delta = -10
            else if (root.dragPointerViewY > timeFlick.height - edge) delta = 10
            if (delta !== 0) {
                const maxY = Math.max(0, timeFlick.contentHeight - timeFlick.height)
                timeFlick.contentY = Math.max(0, Math.min(maxY, timeFlick.contentY + delta))
            }
        }
    }

    Shortcut {
        sequence: "Escape"
        enabled: root.dragKind !== ""
        onActivated: root.cancelDrag()
    }

    function contrastingOn(c) {
        const lum = 0.299 * c.r + 0.587 * c.g + 0.114 * c.b
        return lum > 0.52 ? "#111116" : "#f5f5f5"
    }

    Component.onCompleted: {
        timeFlick.contentY = 7.5 * hourHeight
        lastStartDateKey = backend.weekColumnDateKey(0)
        lastColCount = backend.viewMode === 2 ? 1 : 7
    }

    function formatHour(h) {
        if (backend.timeFormat === "12h") {
            const suffix = h >= 12 ? "PM" : "AM"
            const h12 = (h % 12) === 0 ? 12 : (h % 12)
            return h12 + " " + suffix
        }
        return (h < 10 ? "0" : "") + h + ":00"
    }

    ColumnLayout {
        anchors.fill: parent
        spacing: 0

        // Day headers + All-day strip
        Rectangle {
            Layout.fillWidth: true
            Layout.preferredHeight: headerCol.implicitHeight + 1
            color: theme.background

            ColumnLayout {
                id: headerCol
                anchors.left: parent.left
                anchors.right: parent.right
                spacing: 0

                RowLayout {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 44
                    spacing: 0

                    Item { Layout.preferredWidth: root.gutterWidth; Layout.fillHeight: true }

                    Item {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        clip: true

                        RowLayout {
                            x: root.slideOffsetX
                            y: 0
                            width: parent.width
                            height: parent.height
                            spacing: 0
                            opacity: root.slideOpacity

                            Repeater {
                                model: backend.weekModel
                                delegate: Item {
                                    required property string dateKey
                                    required property string dayName
                                    required property int dayNumber
                                    required property bool isToday
                                    required property bool isSelected

                                    Layout.fillWidth: true
                                    Layout.fillHeight: true

                                    RowLayout {
                                        anchors.centerIn: parent
                                        spacing: 6

                                        Label {
                                            text: dayName
                                            font.pixelSize: 11
                                            font.weight: Font.Medium
                                            color: isToday ? root.todayColor : root.mutedColor
                                        }

                                        Rectangle {
                                            Layout.preferredWidth: 24
                                            Layout.preferredHeight: 24
                                            radius: 0
                                            color: isToday ? root.todayColor : "transparent"

                                            Label {
                                                anchors.centerIn: parent
                                                text: dayNumber
                                                font.pixelSize: 12
                                                font.weight: Font.DemiBold
                                                color: isToday ? root.contrastingOn(root.todayColor) : theme.foreground
                                            }
                                        }
                                    }

                                    MouseArea {
                                        anchors.fill: parent
                                        onClicked: backend.selectDate(dateKey)
                                    }
                                }
                            }
                        }
                    }
                }

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 0

                    Label {
                        Layout.preferredWidth: root.gutterWidth
                        text: qsTr("All day")
                        font.pixelSize: 10
                        color: root.mutedColor
                        horizontalAlignment: Text.AlignRight
                        rightPadding: 6
                    }

                    Item {
                        Layout.fillWidth: true
                        Layout.preferredHeight: allDayRow.implicitHeight
                        clip: true

                        RowLayout {
                            id: allDayRow
                            x: root.slideOffsetX
                            y: 0
                            width: parent.width
                            spacing: 0
                            opacity: root.slideOpacity

                            Repeater {
                                model: backend.weekModel
                                delegate: Item {
                                    required property int index
                                    required property string dateKey
                                    required property var allDayEvents

                                    Layout.fillWidth: true
                                    Layout.preferredHeight: Math.max(24, Math.min(allDayEvents.length, 3) * 22 + 4)

                                    SkeletonBlock {
                                        visible: backend.initialLoading && (dateKey !== "") && ((index === 1) || (index === 4))
                                        anchors.fill: parent
                                        anchors.margins: 2
                                        phase: weekSkeleton.shimmerPhase
                                        phaseOffset: index * 0.08
                                        baseAlpha: theme.light ? 0.08 : 0.095
                                    }

                                    ColumnLayout {
                                        anchors.fill: parent
                                        anchors.margins: 2
                                        spacing: 2

                                        Repeater {
                                            model: allDayEvents.slice(0, 3)
                                            delegate: Rectangle {
                                                id: adBar
                                                required property var modelData
                                                readonly property bool isSel: backend.selectedEventKey === modelData.key
                                                readonly property string rsvp: modelData.rsvp || ""
                                                readonly property bool isDeclined: rsvp === "declined"
                                                readonly property bool isUnconfirmed: isDeclined || rsvp === "needs-action"
                                                readonly property color evColor: modelData.color || theme.accent
                                                Layout.fillWidth: true
                                                Layout.preferredHeight: 20
                                                radius: 0
                                                opacity: isUnconfirmed ? 0.55 : 1.0
                                                color: isUnconfirmed
                                                    ? (adMouse.containsMouse ? Qt.alpha(theme.foreground, 0.14) : "transparent")
                                                    : Qt.tint(theme.background, Qt.alpha(evColor, isSel ? 0.48 : (adMouse.containsMouse ? 0.42 : 0.28)))
                                                border.width: !isUnconfirmed && (isSel || adMouse.containsMouse) ? 1 : 0
                                                border.color: isSel ? evColor : Qt.alpha(evColor, 0.80)

                                                DashedBorder {
                                                    visible: adBar.isUnconfirmed
                                                    anchors.fill: parent
                                                    borderColor: adBar.evColor
                                                }

                                                Label {
                                                    anchors.fill: parent
                                                    leftPadding: 5
                                                    rightPadding: 5
                                                    text: adBar.modelData.summary
                                                    font.pixelSize: 11
                                                    font.weight: Font.Medium
                                                    font.strikeout: adBar.isDeclined
                                                    color: theme.foreground
                                                    verticalAlignment: Text.AlignVCenter
                                                    maximumLineCount: 1
                                                    elide: Text.ElideRight
                                                }

                                                MouseArea {
                                                    id: adMouse
                                                    anchors.fill: parent
                                                    hoverEnabled: true
                                                    acceptedButtons: Qt.LeftButton | Qt.RightButton
                                                    onClicked: function(mouse) {
                                                        if (mouse.button === Qt.RightButton) {
                                                            const pt = adBar.mapToItem(null, mouse.x, mouse.y)
                                                            root.eventContextMenuRequested(adBar.modelData.key, pt.x, pt.y)
                                                        } else {
                                                            root.eventClicked(adBar.modelData.key)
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
            }

            Rectangle {
                height: 1
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                color: root.borderColor
            }
        }

        // Scrollable 24-hour time grid
        Flickable {
            id: timeFlick
            objectName: "weekTimeGrid"
            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true
            contentWidth: width
            contentHeight: 24 * root.hourHeight
            flickableDirection: Flickable.VerticalFlick
            boundsBehavior: Flickable.StopAtBounds
            interactive: root.dragKind === ""

            ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

            Item {
                id: gridContent
                width: timeFlick.width
                height: 24 * root.hourHeight

                Repeater {
                    model: 24
                    delegate: Item {
                        required property int index
                        x: 0
                        y: index * root.hourHeight
                        width: parent.width
                        height: root.hourHeight

                        Label {
                            x: 0
                            y: -7
                            width: root.gutterWidth - 8
                            visible: index > 0
                            text: root.formatHour(index)
                            font.pixelSize: 10
                            color: root.mutedColor
                            horizontalAlignment: Text.AlignRight
                        }

                        Rectangle {
                            x: root.gutterWidth
                            y: 0
                            width: parent.width - root.gutterWidth
                            height: 1
                            color: root.borderColor
                        }
                    }
                }

                // Columns container (used as coordinate anchor for cross-column drag)
                Item {
                    id: columnsArea
                    x: root.gutterWidth
                    y: 0
                    width: parent.width - root.gutterWidth
                    height: parent.height
                    clip: true

                    RowLayout {
                        x: root.slideOffsetX
                        y: 0
                        width: parent.width
                        height: parent.height
                        spacing: 0
                        opacity: root.slideOpacity

                        Repeater {
                            id: dayColsRepeater
                            model: backend.weekModel
                            delegate: Rectangle {
                                id: dayCol
                                required property int index
                                required property string dateKey
                                required property bool isToday
                                required property bool isWeekend
                                required property var timedEvents

                                Layout.fillWidth: true
                                Layout.fillHeight: true
                                color: isWeekend ? root.weekendBg : "transparent"

                                Rectangle {
                                    width: 1
                                    anchors.left: parent.left
                                    anchors.top: parent.top
                                    anchors.bottom: parent.bottom
                                    color: root.borderColor
                                }

                                // Drag-to-create on empty column space + double-click to create
                                MouseArea {
                                    anchors.fill: parent
                                    acceptedButtons: Qt.LeftButton
                                    preventStealing: true

                                    property real pressY: 0
                                    property bool dragActive: false

                                    onPressed: function(mouse) {
                                        pressY = mouse.y
                                        dragActive = false
                                        const m = Math.floor(root.yToMinutes(mouse.y) / 15) * 15
                                        root.dragAnchorMins = Math.max(0, Math.min(23 * 60 + 45, m))
                                    }

                                    onPositionChanged: function(mouse) {
                                        if (!(mouse.buttons & Qt.LeftButton)) return
                                        if (!dragActive && Math.abs(mouse.y - pressY) < 6) return
                                        if (!dragActive) {
                                            dragActive = true
                                            root.dragKind = "create"
                                            root.dragTargetCol = dayCol.index
                                            root.dragTargetDateKey = dayCol.dateKey
                                            root.dragColor = backend.defaultCalendarColor
                                            root.dragSummary = qsTr("New event")
                                        }
                                        const curMins = root.snap15(root.yToMinutes(mouse.y))
                                        if (curMins >= root.dragAnchorMins) {
                                            root.dragPreviewStartMins = root.dragAnchorMins
                                            root.dragPreviewEndMins = Math.max(root.dragAnchorMins + 15, Math.min(24 * 60, curMins))
                                        } else {
                                            root.dragPreviewStartMins = Math.max(0, curMins)
                                            root.dragPreviewEndMins = Math.min(24 * 60, root.dragAnchorMins + 15)
                                        }
                                        const ptInFlick = dayCol.mapToItem(timeFlick, mouse.x, mouse.y)
                                        root.updateAutoScroll(ptInFlick.y)
                                    }

                                    onReleased: {
                                        if (dragActive && root.dragKind === "create") {
                                            const dKey = root.dragTargetDateKey
                                            const sMin = root.dragPreviewStartMins
                                            const eMin = root.dragPreviewEndMins
                                            root.cancelDrag()
                                            root.createRangeSelected(dKey, sMin, eMin)
                                        }
                                        dragActive = false
                                    }

                                    onCanceled: {
                                        if (dragActive) root.cancelDrag()
                                        dragActive = false
                                    }

                                    onDoubleClicked: function(mouse) {
                                        if (dragActive) return
                                        const mins = Math.floor((mouse.y / root.hourHeight) * 60 / 30) * 30
                                        root.slotDoubleClicked(dayCol.dateKey, Math.max(0, Math.min(23 * 60, mins)))
                                    }
                                }

                                // Timed events (renCal cascading overlap layout + drag/resize + RSVP styles)
                                Repeater {
                                    model: dayCol.timedEvents
                                    delegate: Rectangle {
                                        id: block
                                        required property int index
                                        required property var modelData
                                        readonly property bool isSel: backend.selectedEventKey === modelData.key
                                        readonly property bool isBeingMoved: root.dragKind === "move" && root.dragEventKey === modelData.key
                                        readonly property bool isBeingResized: (root.dragKind === "resize-top" || root.dragKind === "resize-bottom") && root.dragEventKey === modelData.key
                                        readonly property bool canEdit: !modelData.readOnly
                                        readonly property string rsvp: modelData.rsvp || ""
                                        readonly property bool isDeclined: rsvp === "declined"
                                        readonly property bool isUnconfirmed: isDeclined || rsvp === "needs-action"
                                        readonly property color evColor: modelData.color || theme.accent
                                        readonly property real usableW: Math.max(1, dayCol.width - 2)
                                        readonly property real coveredPx: (modelData.coveredFrac || 0) * usableW
                                        readonly property bool isCompact: height < 34

                                        x: 1 + (modelData.leftFrac || 0) * usableW
                                        y: (modelData.startMinutes / 60.0) * root.hourHeight
                                        width: Math.max(24, (modelData.widthFrac || 1.0) * usableW - 1)
                                        height: Math.max(20, ((modelData.endMinutes - modelData.startMinutes) / 60.0) * root.hourHeight - 1)
                                        z: 2 + index
                                        clip: true
                                        opacity: isBeingResized ? 0.15 : (isBeingMoved ? 0.35 : (isUnconfirmed ? 0.55 : 1.0))
                                        radius: 0
                                        color: isUnconfirmed
                                            ? (blockMouse.containsMouse ? Qt.alpha(theme.foreground, 0.12) : "transparent")
                                            : Qt.tint(theme.background, Qt.alpha(evColor, isSel ? 0.50 : (blockMouse.containsMouse ? 0.42 : 0.25)))
                                        border.width: isUnconfirmed ? 0 : 1
                                        border.color: isSel ? evColor : (blockMouse.containsMouse ? Qt.alpha(evColor, 0.82) : theme.background)

                                        DashedBorder {
                                            visible: block.isUnconfirmed
                                            anchors.fill: parent
                                            borderColor: block.evColor
                                        }

                                        Rectangle {
                                            visible: !block.isUnconfirmed
                                            width: 3
                                            anchors.left: parent.left
                                            anchors.leftMargin: 1
                                            anchors.top: parent.top
                                            anchors.topMargin: 1
                                            anchors.bottom: parent.bottom
                                            anchors.bottomMargin: 1
                                            radius: 0
                                            color: block.evColor
                                        }

                                        // Single-line compact layout for short events (<34px)
                                        RowLayout {
                                            visible: block.isCompact
                                            anchors.fill: parent
                                            anchors.leftMargin: block.isUnconfirmed ? 6 : 8
                                            anchors.rightMargin: Math.max(4, Math.min(block.width - 28, block.coveredPx + 4))
                                            spacing: 4

                                            Label {
                                                Layout.fillWidth: true
                                                text: block.modelData.summary
                                                font.pixelSize: 11
                                                font.weight: Font.Medium
                                                font.strikeout: block.isDeclined
                                                color: theme.foreground
                                                maximumLineCount: 1
                                                elide: Text.ElideRight
                                            }

                                            Label {
                                                visible: block.width - block.coveredPx > 75
                                                text: block.modelData.timeLabel
                                                font.pixelSize: 10
                                                font.strikeout: block.isDeclined
                                                color: Qt.alpha(theme.foreground, 0.65)
                                            }
                                        }

                                        // Multi-line layout for standard events (>=34px)
                                        ColumnLayout {
                                            visible: !block.isCompact
                                            anchors.fill: parent
                                            anchors.leftMargin: block.isUnconfirmed ? 6 : 8
                                            anchors.rightMargin: Math.max(4, Math.min(block.width - 28, block.coveredPx + 4))
                                            anchors.topMargin: 3
                                            anchors.bottomMargin: 2
                                            spacing: 1

                                            Label {
                                                Layout.fillWidth: true
                                                text: block.modelData.summary
                                                font.pixelSize: 11
                                                font.weight: Font.Medium
                                                font.strikeout: block.isDeclined
                                                color: theme.foreground
                                                maximumLineCount: 1
                                                elide: Text.ElideRight
                                            }

                                            Label {
                                                Layout.fillWidth: true
                                                text: block.modelData.endTimeLabel !== ""
                                                    ? (block.modelData.timeLabel + " – " + block.modelData.endTimeLabel)
                                                    : block.modelData.timeLabel
                                                font.pixelSize: 10
                                                font.strikeout: block.isDeclined
                                                color: Qt.alpha(theme.foreground, 0.68)
                                                maximumLineCount: 1
                                                elide: Text.ElideRight
                                            }

                                            Item { Layout.fillHeight: true }
                                        }

                                        MouseArea {
                                            id: blockMouse
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            acceptedButtons: Qt.LeftButton | Qt.RightButton
                                            preventStealing: true

                                            property real pressX: 0
                                            property real pressY: 0
                                            property string pendingMode: ""
                                            property bool activated: false

                                            function edgeForY(localY) {
                                                if (!block.canEdit) return ""
                                                if (localY >= block.height - 6) return "resize-bottom"
                                                if (block.height >= 26 && localY <= 6) return "resize-top"
                                                return ""
                                            }

                                            cursorShape: {
                                                if (!block.canEdit) return Qt.PointingHandCursor
                                                if (activated && pendingMode === "move") return Qt.ClosedHandCursor
                                                if (edgeForY(mouseY) !== "" || (activated && pendingMode !== "move"))
                                                    return Qt.SizeVerCursor
                                                return Qt.PointingHandCursor
                                            }

                                            onPressed: function(mouse) {
                                                mouse.accepted = true
                                                if (mouse.button === Qt.RightButton) {
                                                    pendingMode = ""
                                                    activated = false
                                                    const pt = block.mapToItem(null, mouse.x, mouse.y)
                                                    root.eventContextMenuRequested(block.modelData.key, pt.x, pt.y)
                                                    return
                                                }
                                                pressX = mouse.x
                                                pressY = mouse.y
                                                activated = false
                                                if (!block.canEdit) {
                                                    pendingMode = ""
                                                    return
                                                }
                                                const edge = edgeForY(mouse.y)
                                                pendingMode = edge !== "" ? edge : "move"
                                            }

                                            onPositionChanged: function(mouse) {
                                                if (!(mouse.buttons & Qt.LeftButton) || pendingMode === "") return
                                                if (!activated && Math.hypot(mouse.x - pressX, mouse.y - pressY) < 5)
                                                    return

                                                const ptInCols = block.mapToItem(columnsArea, mouse.x, mouse.y)
                                                const ptInFlick = block.mapToItem(timeFlick, mouse.x, mouse.y)

                                                if (!activated) {
                                                    activated = true
                                                    root.dragKind = pendingMode
                                                    root.dragEventKey = block.modelData.key
                                                    root.dragSummary = block.modelData.summary
                                                    root.dragColor = block.modelData.color || theme.accent
                                                    root.dragOrigStartMins = block.modelData.startMinutes
                                                    root.dragOrigEndMins = block.modelData.endMinutes
                                                    root.dragDurationMins = Math.max(15, block.modelData.endMinutes - block.modelData.startMinutes)
                                                    root.dragGrabOffsetMins = Math.max(0, root.yToMinutes(pressY))
                                                    root.dragTargetCol = dayCol.index
                                                    root.dragTargetDateKey = dayCol.dateKey
                                                }

                                                if (pendingMode === "move") {
                                                    const cols = Math.max(1, dayColsRepeater.count)
                                                    const colW = columnsArea.width / cols
                                                    const colIdx = Math.max(0, Math.min(cols - 1, Math.floor(ptInCols.x / colW)))
                                                    const startM = root.snap15(root.yToMinutes(ptInCols.y) - root.dragGrabOffsetMins)
                                                    const clampedStart = Math.max(0, Math.min(24 * 60 - 15, startM))
                                                    root.dragTargetCol = colIdx
                                                    root.dragTargetDateKey = root.colDateKey(colIdx)
                                                    root.dragPreviewStartMins = clampedStart
                                                    root.dragPreviewEndMins = Math.min(24 * 60, clampedStart + root.dragDurationMins)
                                                } else if (pendingMode === "resize-bottom") {
                                                    const endM = root.snap15(root.yToMinutes(ptInCols.y))
                                                    root.dragPreviewStartMins = root.dragOrigStartMins
                                                    root.dragPreviewEndMins = Math.max(root.dragOrigStartMins + 15, Math.min(24 * 60, endM))
                                                } else if (pendingMode === "resize-top") {
                                                    const startM = root.snap15(root.yToMinutes(ptInCols.y))
                                                    root.dragPreviewStartMins = Math.max(0, Math.min(root.dragOrigEndMins - 15, startM))
                                                    root.dragPreviewEndMins = root.dragOrigEndMins
                                                }

                                                root.updateAutoScroll(ptInFlick.y)
                                            }

                                            onReleased: function(mouse) {
                                                if (mouse.button === Qt.RightButton)
                                                    return
                                                if (!activated) {
                                                    pendingMode = ""
                                                    root.eventClicked(block.modelData.key)
                                                    return
                                                }
                                                const kind = root.dragKind
                                                const key = root.dragEventKey
                                                const dKey = root.dragTargetDateKey
                                                const sMin = root.dragPreviewStartMins
                                                const eMin = root.dragPreviewEndMins
                                                root.cancelDrag()
                                                activated = false
                                                pendingMode = ""

                                                if (kind === "move" && dKey !== "")
                                                    backend.rescheduleEvent(key, dKey, sMin, false)
                                                else if (kind === "resize-top" || kind === "resize-bottom")
                                                    backend.resizeEvent(key, sMin, eMin)
                                            }

                                            onCanceled: {
                                                if (activated) root.cancelDrag()
                                                activated = false
                                                pendingMode = ""
                                            }
                                        }
                                    }
                                }

                                // Current time indicator line
                                Rectangle {
                                    visible: dayCol.isToday
                                    x: 0
                                    y: (root.currentMinutes / 60.0) * root.hourHeight
                                    width: parent.width
                                    height: 2
                                    color: root.brandColor
                                    z: 10

                                    Rectangle {
                                        width: 7
                                        height: 7
                                        radius: 0
                                        anchors.verticalCenter: parent.verticalCenter
                                        x: -3
                                        color: parent.color
                                    }
                                }
                            }
                        }
                    }

                    // Animated skeleton overlay during initial cold load (aligned to real columns & hours)
                    Item {
                        id: weekSkeleton
                        objectName: "weekSkeleton"
                        anchors.fill: parent
                        z: 15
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
                            running: weekSkeleton.visible
                        }

                        readonly property int colCount: Math.max(1, dayColsRepeater.count)
                        readonly property real colWidth: width / colCount

                        Repeater {
                            model: [
                                // Mon (col 0)
                                { col: 0, startMin:  9 * 60,      durMin: 60,  leftFrac: 0.0,  widthFrac: 1.0,  titleFrac: 0.64 },
                                { col: 0, startMin: 11 * 60,      durMin: 90,  leftFrac: 0.0,  widthFrac: 1.0,  titleFrac: 0.52 },
                                { col: 0, startMin: 14 * 60 + 30, durMin: 60,  leftFrac: 0.0,  widthFrac: 1.0,  titleFrac: 0.72 },
                                // Tue (col 1)
                                { col: 1, startMin:  8 * 60 + 30, durMin: 90,  leftFrac: 0.0,  widthFrac: 1.0,  titleFrac: 0.58 },
                                { col: 1, startMin: 10 * 60 + 30, durMin: 60,  leftFrac: 0.0,  widthFrac: 1.0,  titleFrac: 0.70 },
                                { col: 1, startMin: 13 * 60,      durMin: 120, leftFrac: 0.0,  widthFrac: 1.0,  titleFrac: 0.48 },
                                { col: 1, startMin: 14 * 60,      durMin: 60,  leftFrac: 0.1,  widthFrac: 0.9,  titleFrac: 0.62 },
                                // Wed (col 2)
                                { col: 2, startMin:  9 * 60 + 30, durMin: 60,  leftFrac: 0.0,  widthFrac: 1.0,  titleFrac: 0.66 },
                                { col: 2, startMin: 12 * 60,      durMin: 60,  leftFrac: 0.0,  widthFrac: 1.0,  titleFrac: 0.46 },
                                { col: 2, startMin: 15 * 60,      durMin: 90,  leftFrac: 0.0,  widthFrac: 1.0,  titleFrac: 0.68 },
                                // Thu (col 3)
                                { col: 3, startMin:  9 * 60,      durMin: 120, leftFrac: 0.0,  widthFrac: 1.0,  titleFrac: 0.60 },
                                { col: 3, startMin: 13 * 60 + 30, durMin: 60,  leftFrac: 0.0,  widthFrac: 1.0,  titleFrac: 0.54 },
                                { col: 3, startMin: 16 * 60,      durMin: 60,  leftFrac: 0.0,  widthFrac: 1.0,  titleFrac: 0.72 },
                                // Fri (col 4)
                                { col: 4, startMin:  8 * 60 + 30, durMin: 60,  leftFrac: 0.0,  widthFrac: 1.0,  titleFrac: 0.56 },
                                { col: 4, startMin: 11 * 60,      durMin: 90,  leftFrac: 0.0,  widthFrac: 1.0,  titleFrac: 0.68 },
                                { col: 4, startMin: 14 * 60,      durMin: 90,  leftFrac: 0.0,  widthFrac: 1.0,  titleFrac: 0.50 },
                                // Sat (col 5)
                                { col: 5, startMin: 10 * 60 + 30, durMin: 90,  leftFrac: 0.0,  widthFrac: 1.0,  titleFrac: 0.58 },
                                // Sun (col 6)
                                { col: 6, startMin: 12 * 60,      durMin: 60,  leftFrac: 0.0,  widthFrac: 1.0,  titleFrac: 0.50 }
                            ]
                            delegate: SkeletonBlock {
                                id: skBlock
                                required property int index
                                required property var modelData
                                readonly property real usableW: Math.max(1, weekSkeleton.colWidth - 2)

                                visible: modelData.col < weekSkeleton.colCount
                                x: modelData.col * weekSkeleton.colWidth + 1 + modelData.leftFrac * usableW
                                y: (modelData.startMin / 60.0) * root.hourHeight
                                width: Math.max(24, modelData.widthFrac * usableW - 1)
                                height: Math.max(24, (modelData.durMin / 60.0) * root.hourHeight - 1)
                                accentBar: true
                                border.width: 1
                                border.color: theme.background
                                phase: weekSkeleton.shimmerPhase
                                phaseOffset: modelData.col * 0.075 + (modelData.startMin / 1440.0) * 0.25

                                Rectangle {
                                    x: 9
                                    y: 7
                                    width: Math.max(20, (parent.width - 18) * skBlock.modelData.titleFrac)
                                    height: 8
                                    radius: 0
                                    color: Qt.alpha(theme.foreground, theme.light ? 0.10 : 0.12)
                                }

                                Rectangle {
                                    visible: parent.height >= 42
                                    x: 9
                                    y: 20
                                    width: Math.min(parent.width - 18, 56)
                                    height: 7
                                    radius: 0
                                    color: Qt.alpha(theme.foreground, theme.light ? 0.06 : 0.075)
                                }
                            }
                        }
                    }

                    // Live snapped preview overlay for drag-to-reschedule, resize, and drag-to-create
                    Rectangle {
                        id: dragPreview
                        visible: root.dragKind !== "" && root.dragTargetCol >= 0 && dayColsRepeater.count > 0
                        z: 20
                        readonly property real colW: columnsArea.width / Math.max(1, dayColsRepeater.count)
                        x: root.dragTargetCol * colW + 2
                        y: (root.dragPreviewStartMins / 60.0) * root.hourHeight
                        width: Math.max(24, colW - 4)
                        height: Math.max(22, ((root.dragPreviewEndMins - root.dragPreviewStartMins) / 60.0) * root.hourHeight - 2)
                        radius: 0
                        color: Qt.tint(theme.background, Qt.alpha(root.dragColor || theme.accent, root.dragKind === "create" ? 0.30 : 0.42))
                        border.width: 2
                        border.color: root.dragColor || theme.accent

                        ColumnLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 6
                            anchors.rightMargin: 4
                            anchors.topMargin: 2
                            spacing: 0

                            Label {
                                Layout.fillWidth: true
                                text: root.dragSummary
                                font.pixelSize: 11
                                font.weight: Font.DemiBold
                                color: theme.foreground
                                maximumLineCount: 1
                                elide: Text.ElideRight
                            }

                            Label {
                                visible: dragPreview.height >= 32
                                Layout.fillWidth: true
                                text: backend.formatMinutes(root.dragPreviewStartMins) + " – " + backend.formatMinutes(root.dragPreviewEndMins)
                                font.pixelSize: 10
                                color: theme.foreground
                                maximumLineCount: 1
                                elide: Text.ElideRight
                            }

                            Item { Layout.fillHeight: true }
                        }
                    }
                }
            }
        }
    }

    // Intercept horizontal 2-finger trackpad / tilt-wheel scroll above Flickable
    // without blocking clicks, hovers, drags, or vertical scrolling.
    Item {
        anchors.fill: parent
        z: 50

        WheelHandler {
            orientation: Qt.Horizontal
            blocking: false
            target: null
            acceptedDevices: PointerDevice.AllDevices
            onWheel: function(event) { root.handleHorizontalWheel(event) }
        }
    }
}
