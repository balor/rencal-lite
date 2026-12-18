import QtQuick
import QtQuick.Controls

AbstractButton {
    id: btn

    // "ghost" | "secondary" | "active" | "primary" | "destructive" | "info"
    property string variant: "secondary"
    property bool uppercase: false
    property int fontSize: 12
    property string iconName: ""
    property int iconSize: 15
    property bool iconAnimated: false
    property string trailingIconName: ""

    implicitHeight: 32
    implicitWidth: {
        if (text === "" && iconName !== "")
            return 32
        const iconW = (iconName !== "" ? iconSize + 6 : 0) + (trailingIconName !== "" ? 12 + 8 : 0)
        return Math.max(32, labelItem.implicitWidth + iconW + 20)
    }
    hoverEnabled: true

    readonly property color fg: theme.foreground
    readonly property color accentColor: theme.accent
    readonly property color infoColor: theme.colors.blue || theme.accent
    readonly property color dangerColor: theme.colors.red || "#c34043"

    readonly property color bgColor: {
        if (!enabled) return Qt.alpha(fg, 0.04)
        if (variant === "primary")
            return down ? Qt.darker(accentColor, 1.12) : (hovered ? Qt.lighter(accentColor, 1.06) : accentColor)
        if (variant === "destructive")
            return down ? Qt.darker(dangerColor, 1.15) : (hovered ? Qt.lighter(dangerColor, 1.08) : dangerColor)
        if (variant === "info")
            return Qt.alpha(infoColor, hovered ? 0.20 : 0.14)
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
        if (variant === "info") return infoColor
        return fg
    }

    background: Rectangle {
        radius: 0
        color: btn.bgColor
        border.width: (btn.variant === "secondary" || btn.variant === "active" || btn.variant === "info") ? 1 : 0
        border.color: btn.variant === "info"
            ? Qt.alpha(btn.infoColor, 0.45)
            : Qt.alpha(btn.fg, btn.variant === "active" ? 0.22 : 0.12)
    }

    contentItem: Item {
        readonly property color color: btn.textColor

        Row {
            anchors.centerIn: parent
            spacing: 6

            RenIcon {
                visible: btn.iconName !== ""
                name: btn.iconName
                iconSize: btn.iconSize
                animated: btn.iconAnimated
                color: btn.textColor
                anchors.verticalCenter: parent.verticalCenter
            }

            Label {
                id: labelItem
                visible: btn.text !== ""
                text: btn.text
                color: btn.textColor
                font.pixelSize: btn.fontSize
                font.weight: btn.variant === "primary" || btn.variant === "active" ? Font.Medium : Font.Normal
                font.capitalization: btn.uppercase ? Font.AllUppercase : Font.MixedCase
                anchors.verticalCenter: parent.verticalCenter
            }

            RenIcon {
                visible: btn.trailingIconName !== ""
                name: btn.trailingIconName
                iconSize: 12
                color: Qt.alpha(btn.textColor, 0.7)
                anchors.verticalCenter: parent.verticalCenter
            }
        }
    }
}
