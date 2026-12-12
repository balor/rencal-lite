import QtQuick
import QtQuick.Controls

TextField {
    id: field

    implicitHeight: 32
    leftPadding: 10
    rightPadding: 10
    topPadding: 0
    bottomPadding: 0
    verticalAlignment: TextInput.AlignVCenter
    font.pixelSize: 13
    color: theme.foreground
    placeholderTextColor: Qt.alpha(theme.foreground, 0.45)
    selectionColor: Qt.alpha(theme.accent, 0.35)
    selectedTextColor: theme.foreground

    background: Rectangle {
        radius: Math.min(4, theme.radius)
        color: Qt.alpha(theme.foreground, 0.05)
        border.width: 1
        border.color: field.activeFocus
            ? theme.accent
            : Qt.alpha(theme.foreground, field.hovered ? 0.24 : 0.15)
    }
}
