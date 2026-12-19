import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts

Rectangle {
    id: sel

    property var model: []
    property string textRole: ""
    property int currentIndex: 0
    property int fontSize: 12
    property bool hovered: triggerHover.hovered
    activeFocusOnTab: true

    signal activated(int index)

    function openMenu() {
        if (!sel.model || sel.model.length === 0)
            return
        const overlay = Overlay.overlay
        if (overlay) {
            const pt = sel.mapToItem(overlay, 0, sel.height + 2)
            const popupW = Math.max(sel.width, 140)
            const estH = Math.min(248, sel.model.length * 30 + 10)
            menuPopup.width = popupW
            menuPopup.x = Math.max(8, Math.min(pt.x, overlay.width - popupW - 8))
            // Flip upward if not enough space below
            if (pt.y + estH > overlay.height - 8)
                menuPopup.y = Math.max(8, pt.y - sel.height - estH - 4)
            else
                menuPopup.y = Math.max(8, pt.y)
        }
        menuPopup.open()
    }

    Keys.onPressed: function(event) {
        if (event.key === Qt.Key_Space || event.key === Qt.Key_Return || event.key === Qt.Key_Enter
                || event.key === Qt.Key_Down || event.key === Qt.Key_Up) {
            openMenu()
            event.accepted = true
        }
    }

    implicitHeight: 30
    implicitWidth: 140
    radius: 0
    color: Qt.alpha(theme.foreground, menuPopup.opened ? 0.14 : (triggerHover.hovered ? 0.14 : 0.05))
    border.width: 1
    border.color: (menuPopup.opened || sel.activeFocus)
        ? theme.accent
        : Qt.alpha(theme.foreground, triggerHover.hovered ? 0.36 : 0.15)

    readonly property color popoverBg: Qt.tint(theme.background, Qt.alpha(theme.foreground, 0.06))
    readonly property color borderColor: Qt.alpha(theme.foreground, 0.18)
    readonly property color hoverBg: Qt.alpha(theme.foreground, 0.15)
    readonly property color mutedColor: Qt.alpha(theme.foreground, 0.58)

    function labelFor(item) {
        if (item === undefined || item === null) return ""
        if (textRole !== "" && typeof item === "object")
            return String(item[textRole] || "")
        return String(item)
    }

    readonly property string currentText: {
        if (!model || model.length === 0) return ""
        const idx = Math.max(0, Math.min(currentIndex, model.length - 1))
        return labelFor(model[idx])
    }

    RowLayout {
        anchors.fill: parent
        anchors.leftMargin: 10
        anchors.rightMargin: 8
        spacing: 6

        Label {
            Layout.fillWidth: true
            text: sel.currentText
            font.pixelSize: sel.fontSize
            color: theme.foreground
            elide: Text.ElideRight
        }

        RenIcon {
            name: menuPopup.opened ? "chevron-up" : "chevron-down"
            iconSize: 11
            color: sel.mutedColor
        }
    }

    HoverHandler { id: triggerHover }
    MouseArea {
        anchors.fill: parent
        cursorShape: Qt.PointingHandCursor
        onClicked: {
            if (menuPopup.opened)
                menuPopup.close()
            else
                sel.openMenu()
        }
    }

    Popup {
        id: menuPopup
        parent: Overlay.overlay
        padding: 4
        focus: true
        closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutside
        Material.roundedScale: Material.NotRounded

        onOpened: {
            const idx = Math.max(0, Math.min(sel.currentIndex, optList.count - 1))
            optList.currentIndex = idx
            optList.positionViewAtIndex(idx, ListView.Contain)
            optList.forceActiveFocus()
        }

        function commitIndex(idx) {
            if (idx >= 0 && idx < optList.count) {
                sel.currentIndex = idx
                menuPopup.close()
                sel.activated(idx)
            }
        }

        background: Rectangle {
            color: sel.popoverBg
            border.color: sel.borderColor
            border.width: 1
            radius: 0
        }

        contentItem: ListView {
            id: optList
            implicitWidth: Math.max(132, menuPopup.availableWidth)
            implicitHeight: Math.min(240, count * 30)
            clip: true
            focus: true
            spacing: 0
            boundsBehavior: Flickable.StopAtBounds
            model: sel.model
            ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

            Keys.onPressed: function(event) {
                if (event.key === Qt.Key_Up) {
                    if (currentIndex > 0) {
                        currentIndex -= 1
                        positionViewAtIndex(currentIndex, ListView.Contain)
                    }
                    event.accepted = true
                } else if (event.key === Qt.Key_Down) {
                    if (currentIndex + 1 < count) {
                        currentIndex += 1
                        positionViewAtIndex(currentIndex, ListView.Contain)
                    }
                    event.accepted = true
                } else if (event.key === Qt.Key_Home) {
                    if (count > 0) {
                        currentIndex = 0
                        positionViewAtIndex(0, ListView.Beginning)
                    }
                    event.accepted = true
                } else if (event.key === Qt.Key_End) {
                    if (count > 0) {
                        currentIndex = count - 1
                        positionViewAtIndex(count - 1, ListView.End)
                    }
                    event.accepted = true
                } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space) {
                    menuPopup.commitIndex(currentIndex)
                    event.accepted = true
                }
            }

            delegate: Rectangle {
                id: optRow
                required property var modelData
                required property int index
                readonly property bool isSel: index === sel.currentIndex
                readonly property bool isHighlighted: index === optList.currentIndex
                width: optList.width
                height: 30
                radius: 0
                color: isSel
                    ? Qt.alpha(theme.accent, isHighlighted ? 0.32 : 0.22)
                    : (isHighlighted || optHover.hovered ? sel.hoverBg : "transparent")

                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 8
                    anchors.rightMargin: 8
                    spacing: 6

                    Label {
                        Layout.fillWidth: true
                        text: sel.labelFor(optRow.modelData)
                        font.pixelSize: sel.fontSize
                        font.weight: optRow.isSel ? Font.DemiBold : Font.Normal
                        color: optRow.isSel ? theme.accent : theme.foreground
                        elide: Text.ElideRight
                    }

                    RenIcon {
                        visible: optRow.isSel
                        name: "check"
                        iconSize: 11
                        color: theme.accent
                    }
                }

                HoverHandler {
                    id: optHover
                    onHoveredChanged: if (hovered) optList.currentIndex = optRow.index
                }
                MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: menuPopup.commitIndex(optRow.index)
                }
            }
        }
    }
}
