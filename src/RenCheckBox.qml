import QtQuick
import QtQuick.Controls

AbstractButton {
    id: cb
    checkable: true
    hoverEnabled: true

    property color boxColor: theme.accent

    implicitWidth: text !== "" ? (16 + 8 + textLbl.implicitWidth) : 18
    implicitHeight: 20

    function contrastingColor(c) {
        const lum = 0.299 * c.r + 0.587 * c.g + 0.114 * c.b
        return lum > 0.52 ? "#111116" : "#f5f5f5"
    }

    background: Item {}

    contentItem: Row {
        spacing: 8

        Rectangle {
            width: 16
            height: 16
            anchors.verticalCenter: parent.verticalCenter
            radius: 0
            color: cb.checked ? cb.boxColor : (cb.hovered ? Qt.alpha(theme.foreground, 0.14) : "transparent")
            border.width: 1
            border.color: cb.checked
                ? cb.boxColor
                : Qt.alpha(theme.foreground, cb.hovered ? 0.65 : 0.32)

            Label {
                visible: cb.checked
                anchors.centerIn: parent
                text: "✓"
                font.pixelSize: 11
                font.weight: Font.Bold
                color: cb.contrastingColor(cb.boxColor)
            }
        }

        Label {
            id: textLbl
            visible: cb.text !== ""
            anchors.verticalCenter: parent.verticalCenter
            text: cb.text
            font.pixelSize: 13
            color: theme.foreground
        }
    }
}
