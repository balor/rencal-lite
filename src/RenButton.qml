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

    property color activeColor: theme.accent
    readonly property color fg: theme.foreground
    readonly property color accentColor: theme.accent
    readonly property color infoColor: theme.colors.blue || theme.accent
    readonly property color dangerColor: theme.colors.red || "#c34043"

    readonly property color bgColor: {
        if (!enabled) return Qt.alpha(fg, 0.04)
        if (variant === "primary")
            return down ? Qt.darker(accentColor, 1.12) : (hovered ? Qt.lighter(accentColor, 1.10) : accentColor)
        if (variant === "destructive")
            return down ? Qt.darker(dangerColor, 1.15) : (hovered ? Qt.lighter(dangerColor, 1.10) : dangerColor)
        if (variant === "info")
            return Qt.alpha(infoColor, hovered ? 0.28 : 0.18)
        if (variant === "active")
            return Qt.alpha(activeColor, down ? 0.38 : (hovered ? 0.32 : 0.22))
        if (variant === "secondary")
            return down ? Qt.alpha(fg, 0.24) : (hovered ? Qt.alpha(fg, 0.16) : Qt.alpha(fg, 0.06))
        // ghost
        return down ? Qt.alpha(fg, 0.22) : (hovered ? Qt.alpha(fg, 0.14) : "transparent")
    }

    readonly property color textColor: {
        if (!enabled) return Qt.alpha(fg, 0.35)
        if (variant === "primary") return theme.accentForeground
        if (variant === "destructive") return theme.background
        if (variant === "info") return infoColor
        if (variant === "active") return activeColor
        return fg
    }

    background: Rectangle {
        radius: 0
        color: btn.bgColor
        border.width: (btn.variant === "secondary" || btn.variant === "active" || btn.variant === "info" || (btn.variant === "ghost" && (btn.hovered || btn.down))) ? 1 : 0
        border.color: btn.variant === "info"
            ? Qt.alpha(btn.infoColor, btn.hovered ? 0.72 : 0.48)
            : (btn.variant === "active"
                ? Qt.alpha(btn.activeColor, btn.hovered ? 0.95 : 0.78)
                : (btn.variant === "ghost"
                    ? Qt.alpha(btn.fg, btn.down ? 0.32 : 0.24)
                    : Qt.alpha(btn.fg, btn.hovered ? 0.34 : 0.15)))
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
                font.weight: btn.variant === "primary" || btn.variant === "active" ? Font.DemiBold : Font.Normal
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
