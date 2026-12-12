import QtQuick
import QtQuick.Controls

AbstractButton {
    id: btn

    // "ghost" | "secondary" | "active" | "primary" | "destructive"
    property string variant: "secondary"
    property bool uppercase: false
    property int fontSize: 12

    implicitHeight: 32
    implicitWidth: Math.max(32, labelItem.implicitWidth + 20)
    hoverEnabled: true

    readonly property color fg: theme.foreground
    readonly property color accentColor: theme.accent
    readonly property color dangerColor: theme.colors.red || "#c34043"

    readonly property color bgColor: {
        if (!enabled) return Qt.alpha(fg, 0.04)
        if (variant === "primary")
            return down ? Qt.darker(accentColor, 1.12) : (hovered ? Qt.lighter(accentColor, 1.06) : accentColor)
        if (variant === "destructive")
            return down ? Qt.darker(dangerColor, 1.15) : (hovered ? Qt.lighter(dangerColor, 1.08) : dangerColor)
        if (variant === "active")
            return hovered ? Qt.alpha(fg, 0.18) : Qt.alpha(fg, 0.14)
        if (variant === "secondary")
            return down ? Qt.alpha(fg, 0.14) : (hovered ? Qt.alpha(fg, 0.10) : Qt.alpha(fg, 0.06))
        // ghost
        return down ? Qt.alpha(fg, 0.12) : (hovered ? Qt.alpha(fg, 0.07) : "transparent")
    }

    readonly property color textColor: {
        if (!enabled) return Qt.alpha(fg, 0.35)
        if (variant === "primary") return theme.accentForeground
        if (variant === "destructive") return theme.background
        return fg
    }

    background: Rectangle {
        radius: Math.min(4, theme.radius)
        color: btn.bgColor
        border.width: btn.variant === "secondary" || btn.variant === "active" ? 1 : 0
        border.color: Qt.alpha(btn.fg, btn.variant === "active" ? 0.22 : 0.12)
    }

    contentItem: Label {
        id: labelItem
        text: btn.text
        color: btn.textColor
        font.pixelSize: btn.fontSize
        font.weight: btn.variant === "primary" || btn.variant === "active" ? Font.Medium : Font.Normal
        font.capitalization: btn.uppercase ? Font.AllUppercase : Font.MixedCase
        horizontalAlignment: Text.AlignHCenter
        verticalAlignment: Text.AlignVCenter
    }
}
