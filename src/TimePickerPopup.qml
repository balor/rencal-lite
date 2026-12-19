import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts

Popup {
    id: picker
    padding: 6
    focus: true
    closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutside
    Material.roundedScale: Material.NotRounded

    property int selectedMinutes: 540
    property int referenceStartMinutes: -1 // >= 0 for end-time mode (shows durations)
    property var slots: []

    signal timePicked(int minutes)

    readonly property color borderColor: Qt.alpha(theme.foreground, 0.18)
    readonly property color mutedColor: Qt.alpha(theme.foreground, 0.55)
    readonly property color popoverBg: Qt.tint(theme.background, Qt.alpha(theme.foreground, 0.06))
    readonly property color hoverBg: Qt.alpha(theme.foreground, 0.15)
    readonly property bool use12h: backend.timeFormat === "12h"

    function formatSlot(mins) {
        const clamped = Math.max(0, Math.min(23 * 60 + 59, mins))
        const h24 = Math.floor(clamped / 60)
        const m = clamped % 60
        const mm = (m < 10 ? "0" : "") + m
        if (use12h) {
            const suffix = h24 >= 12 ? "pm" : "am"
            const h12 = (h24 % 12 === 0) ? 12 : (h24 % 12)
            return h12 + ":" + mm + " " + suffix
        }
        return (h24 < 10 ? "0" : "") + h24 + ":" + mm
    }

    function formatDuration(diffMins) {
        if (diffMins <= 0) return ""
        if (diffMins < 60) return qsTr("%1m").arg(diffMins)
        const hrs = diffMins / 60
        if (diffMins % 60 === 0) return qsTr("%1h").arg(hrs)
        return qsTr("%1h %2m").arg(Math.floor(diffMins / 60)).arg(diffMins % 60)
    }

    function parseTypedTime(raw) {
        const s = (raw || "").trim().toLowerCase()
        const m = s.match(/^(\d{1,2})(?::(\d{2}))?\s*(am|pm)?$/)
        if (!m) return -1
        let h = parseInt(m[1], 10)
        const mins = m[2] !== undefined ? parseInt(m[2], 10) : 0
        const mer = m[3] || ""
        if (isNaN(h) || isNaN(mins) || mins < 0 || mins > 59) return -1
        if (mer === "pm" && h < 12) h += 12
        else if (mer === "am" && h === 12) h = 0
        if (h < 0 || h > 23) return -1
        return h * 60 + mins
    }

    function openForTime(currentMins, refStartMins, anchorItem) {
        selectedMinutes = currentMins
        referenceStartMinutes = refStartMins !== undefined ? refStartMins : -1
        const out = []
        const startFrom = (referenceStartMinutes >= 0) ? Math.min(23 * 60 + 45, referenceStartMinutes + 15) : 0
        const firstStep = Math.ceil(startFrom / 15) * 15
        for (let m = firstStep; m < 24 * 60; m += 15) {
            out.push({
                mins: m,
                label: formatSlot(m),
                duration: referenceStartMinutes >= 0 ? formatDuration(m - referenceStartMinutes) : ""
            })
        }
        slots = out
        customTimeField.text = formatSlot(currentMins)

        if (anchorItem && picker.parent) {
            const pt = anchorItem.mapToItem(picker.parent, 0, anchorItem.height + 4)
            const w = referenceStartMinutes >= 0 ? 176 : 124
            x = Math.max(8, Math.min(pt.x, picker.parent.width - w - 8))
            y = Math.max(8, Math.min(pt.y, picker.parent.height - 270))
        }
        open()

        // Scroll list to closest slot and sync keyboard highlight
        let targetIdx = 0
        for (let i = 0; i < out.length; ++i) {
            if (out[i].mins >= currentMins) {
                targetIdx = i
                break
            }
        }
        slotList.currentIndex = targetIdx
        slotList.positionViewAtIndex(targetIdx, ListView.Center)
        slotList.forceActiveFocus()
    }

    function commitSlotIndex(idx) {
        if (idx >= 0 && idx < slots.length) {
            timePicked(slots[idx].mins)
            close()
        }
    }

    background: Rectangle {
        color: picker.popoverBg
        border.color: picker.borderColor
        border.width: 1
        radius: 0
    }

    contentItem: ColumnLayout {
        implicitWidth: picker.referenceStartMinutes >= 0 ? 164 : 112
        spacing: 4

        RenInput {
            id: customTimeField
            Layout.fillWidth: true
            implicitHeight: 28
            fontSize: 12
            placeholderText: "HH:MM"
            Keys.onDownPressed: {
                slotList.forceActiveFocus()
                if (slotList.currentIndex + 1 < slotList.count) {
                    slotList.currentIndex += 1
                    slotList.positionViewAtIndex(slotList.currentIndex, ListView.Contain)
                }
            }
            Keys.onUpPressed: {
                slotList.forceActiveFocus()
                if (slotList.currentIndex > 0) {
                    slotList.currentIndex -= 1
                    slotList.positionViewAtIndex(slotList.currentIndex, ListView.Contain)
                }
            }
            onAccepted: {
                const parsed = picker.parseTypedTime(text)
                if (parsed >= 0) {
                    picker.timePicked(parsed)
                    picker.close()
                }
            }
        }

        ListView {
            id: slotList
            Layout.fillWidth: true
            Layout.preferredHeight: 224
            clip: true
            focus: true
            boundsBehavior: Flickable.StopAtBounds
            model: picker.slots
            ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

            Keys.onUpPressed: {
                if (currentIndex > 0) {
                    currentIndex -= 1
                    positionViewAtIndex(currentIndex, ListView.Contain)
                }
            }
            Keys.onDownPressed: {
                if (currentIndex + 1 < count) {
                    currentIndex += 1
                    positionViewAtIndex(currentIndex, ListView.Contain)
                }
            }
            Keys.onReturnPressed: picker.commitSlotIndex(currentIndex)
            Keys.onEnterPressed: picker.commitSlotIndex(currentIndex)
            Keys.onSpacePressed: picker.commitSlotIndex(currentIndex)

            delegate: Rectangle {
                id: slotRow
                required property var modelData
                required property int index
                readonly property bool isSel: modelData.mins === picker.selectedMinutes
                readonly property bool isHighlighted: index === slotList.currentIndex
                width: slotList.width
                height: 28
                radius: 0
                color: isSel
                    ? Qt.alpha(theme.accent, isHighlighted ? 0.32 : 0.22)
                    : (isHighlighted || slotHover.hovered ? picker.hoverBg : "transparent")

                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 8
                    anchors.rightMargin: 8
                    spacing: 6

                    Label {
                        text: slotRow.modelData.label
                        font.pixelSize: 12
                        font.weight: slotRow.isSel ? Font.DemiBold : Font.Normal
                        color: slotRow.isSel ? theme.accent : theme.foreground
                    }

                    Item { Layout.fillWidth: true }

                    Label {
                        visible: slotRow.modelData.duration !== ""
                        text: slotRow.modelData.duration
                        font.pixelSize: 11
                        color: picker.mutedColor
                    }
                }

                HoverHandler {
                    id: slotHover
                    onHoveredChanged: if (hovered) slotList.currentIndex = slotRow.index
                }
                MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        picker.timePicked(slotRow.modelData.mins)
                        picker.close()
                    }
                }
            }
        }
    }
}
