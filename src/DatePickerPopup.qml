import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts

Popup {
    id: picker
    padding: 12
    focus: true
    closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutside
    Material.roundedScale: Material.NotRounded

    property string selectedIso: ""
    property int viewYear: 2026
    property int viewMonth: 1 // 1..12
    property var dayCells: []

    signal datePicked(string isoDate)

    readonly property color borderColor: Qt.alpha(theme.foreground, 0.18)
    readonly property color mutedColor: Qt.alpha(theme.foreground, 0.52)
    readonly property color popoverBg: Qt.tint(theme.background, Qt.alpha(theme.foreground, 0.06))
    readonly property color hoverBg: Qt.alpha(theme.foreground, 0.15)
    readonly property bool mondayFirst: backend.firstDayOfWeek !== "sunday"
    readonly property string todayIso: Qt.formatDate(new Date(), "yyyy-MM-dd")

    function pad2(n) {
        return (n < 10 ? "0" : "") + n
    }

    function toIso(y, m, d) {
        return y + "-" + pad2(m) + "-" + pad2(d)
    }

    function openForDate(isoDate, anchorItem) {
        selectedIso = isoDate || todayIso
        const parts = selectedIso.split("-")
        if (parts.length === 3) {
            const y = parseInt(parts[0], 10)
            const m = parseInt(parts[1], 10)
            if (!isNaN(y) && !isNaN(m) && m >= 1 && m <= 12) {
                viewYear = y
                viewMonth = m
            }
        } else {
            const now = new Date()
            viewYear = now.getFullYear()
            viewMonth = now.getMonth() + 1
        }
        rebuildGrid()
        if (anchorItem && picker.parent) {
            const pt = anchorItem.mapToItem(picker.parent, 0, anchorItem.height + 4)
            x = Math.max(8, Math.min(pt.x, picker.parent.width - 252))
            y = Math.max(8, Math.min(pt.y, picker.parent.height - 270))
        }
        open()
    }

    function stepMonth(delta) {
        let m = viewMonth + delta
        let y = viewYear
        while (m < 1) { m += 12; y -= 1 }
        while (m > 12) { m -= 12; y += 1 }
        viewYear = y
        viewMonth = m
        rebuildGrid()
    }

    function rebuildGrid() {
        const first = new Date(viewYear, viewMonth - 1, 1)
        const dow = first.getDay() // 0=Sun..6=Sat
        const offset = mondayFirst ? ((dow + 6) % 7) : dow
        const start = new Date(viewYear, viewMonth - 1, 1 - offset)
        const cells = []
        for (let i = 0; i < 42; ++i) {
            const dt = new Date(start.getFullYear(), start.getMonth(), start.getDate() + i)
            const y = dt.getFullYear()
            const m = dt.getMonth() + 1
            const d = dt.getDate()
            const iso = toIso(y, m, d)
            cells.push({
                iso: iso,
                day: d,
                inMonth: m === viewMonth,
                isToday: iso === todayIso
            })
        }
        dayCells = cells
    }

    function monthHeaderText() {
        return Qt.formatDate(new Date(viewYear, viewMonth - 1, 1), "MMMM yyyy")
    }

    background: Rectangle {
        color: picker.popoverBg
        border.color: picker.borderColor
        border.width: 1
        radius: 0
    }

    contentItem: ColumnLayout {
        implicitWidth: 222
        spacing: 8

        // Month navigation header
        RowLayout {
            Layout.fillWidth: true
            spacing: 4

            Label {
                Layout.fillWidth: true
                text: picker.monthHeaderText()
                font.pixelSize: 13
                font.weight: Font.DemiBold
                color: theme.foreground
            }

            RenButton {
                iconName: "chevron-left"
                iconSize: 12
                variant: "ghost"
                Layout.preferredWidth: 26
                Layout.preferredHeight: 26
                onClicked: picker.stepMonth(-1)
            }

            RenButton {
                iconName: "chevron-right"
                iconSize: 12
                variant: "ghost"
                Layout.preferredWidth: 26
                Layout.preferredHeight: 26
                onClicked: picker.stepMonth(1)
            }
        }

        // Weekday headers + day cells (strictly uniform 30x30 square cells)
        GridLayout {
            Layout.fillWidth: true
            columns: 7
            uniformCellWidths: true
            columnSpacing: 2
            rowSpacing: 2

            Repeater {
                model: picker.mondayFirst
                    ? ["M", "T", "W", "T", "F", "S", "S"]
                    : ["S", "M", "T", "W", "T", "F", "S"]
                delegate: Label {
                    required property string modelData
                    Layout.fillWidth: true
                    Layout.preferredWidth: 30
                    Layout.preferredHeight: 22
                    text: modelData
                    font.pixelSize: 10
                    font.weight: Font.DemiBold
                    color: picker.mutedColor
                    horizontalAlignment: Text.AlignHCenter
                    verticalAlignment: Text.AlignVCenter
                }
            }

            Repeater {
                model: picker.dayCells
                delegate: Rectangle {
                    id: cell
                    required property var modelData
                    readonly property bool isSel: modelData.iso === picker.selectedIso
                    Layout.fillWidth: true
                    Layout.preferredWidth: 30
                    Layout.preferredHeight: 30
                    radius: 0
                    color: isSel
                        ? theme.accent
                        : (cellHover.hovered
                            ? picker.hoverBg
                            : (modelData.isToday ? Qt.alpha(theme.accent, 0.20) : "transparent"))
                    border.width: (!isSel && modelData.isToday) ? 1 : 0
                    border.color: Qt.alpha(theme.accent, 0.72)

                    Label {
                        anchors.centerIn: parent
                        text: String(cell.modelData.day)
                        font.pixelSize: 12
                        font.weight: cell.isSel || cell.modelData.isToday ? Font.DemiBold : Font.Normal
                        color: cell.isSel
                            ? theme.accentForeground
                            : (cell.modelData.inMonth ? theme.foreground : Qt.alpha(theme.foreground, 0.28))
                    }

                    HoverHandler { id: cellHover }
                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            picker.selectedIso = cell.modelData.iso
                            picker.datePicked(cell.modelData.iso)
                            picker.close()
                        }
                    }
                }
            }
        }
    }
}
