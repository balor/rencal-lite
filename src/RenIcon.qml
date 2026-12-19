import QtQuick
import QtQuick.Shapes

Item {
    id: icon
    property string name: ""
    property color color: theme.foreground
    property real iconSize: 16
    property bool animated: false

    implicitWidth: iconSize
    implicitHeight: iconSize
    width: iconSize
    height: iconSize

    readonly property bool isStroke: name === "sidebar" || name === "settings" || name === "cloud"
        || name === "video" || name === "map-pin" || name === "users" || name === "bell"
        || name === "calendar" || name === "clock" || name === "repeat" || name === "align-left"
        || name === "copy" || name === "edit" || name === "trash" || name === "close"
        || name === "duplicate" || name === "question"
    readonly property bool isCloudSpin: name === "cloud" && animated
    readonly property real viewBoxW: name === "cloud" ? 17 : ((name === "sidebar" || name === "search") ? 16 : 24)
    readonly property real viewBoxH: name === "cloud" ? 13 : ((name === "sidebar" || name === "search") ? 16 : 24)
    readonly property real scaleFactor: Math.min(width / viewBoxW, height / viewBoxH)

    readonly property string svgPath: {
        if (name === "sidebar")
            return "M 1.5 2.5 H 14.5 V 13.5 H 1.5 Z M 5.5 2.5 V 13.5"
        if (name === "settings")
            return "M 6 0 V 14 M 6 24 V 17 M 18 24 V 10 M 18 0 V 7 M 1 17 H 11 M 13 7 H 23"
        if (name === "cloud")
            return "M 0.68 7.5 C 0.68 9.76 2.51 11.59 4.77 11.59 H 12.27 C 14.16 11.59 15.68 10.06 15.68 8.18 C 15.68 6.30 14.16 4.77 12.27 4.77 C 12.27 2.51 10.44 0.68 8.18 0.68 C 6.39 0.68 4.87 1.83 4.31 3.43 C 2.27 3.66 0.68 5.40 0.68 7.5 Z"
        if (name === "search")
            return "m 12.02 11.08 2.86 2.86 -0.94 0.94 -2.86 -2.86 C 10.05 12.84 8.75 13.33 7.33 13.33 c -3.31 0 -6 -2.69 -6 -6 s 2.69 -6 6 -6 6 2.69 6 6 c 0 1.42 -0.49 2.72 -1.31 3.74 Z m -1.34 -0.49 C 11.50 9.74 12 8.60 12 7.33 c 0 -2.58 -2.09 -4.67 -4.67 -4.67 s -4.67 2.09 -4.67 4.67 2.09 4.67 4.67 4.67 c 1.26 0 2.41 -0.50 3.25 -1.32 l 0.10 -0.10 Z"
        if (name === "plus")
            return "M 13 11 H 19 V 13 H 13 V 19 H 11 V 13 H 5 V 11 H 11 V 5 H 13 Z"
        if (name === "chevron-down")
            return "m 21.71 8.21 -9 9 c -0.37 0.37 -0.95 0.39 -1.34 0.07 l -0.08 -0.07 -9 -9 1.41 -1.41 L 12 15.09 l 8.29 -8.29 Z"
        if (name === "chevron-up")
            return "m 21.71 15.79 -1.41 1.41 L 12 8.91 3.71 17.21 l -1.41 -1.41 L 12 6.09 Z"
        if (name === "chevron-left")
            return "M 16.71 3.71 8.41 12 l 8.29 8.29 -1.41 1.41 -9 -9 c -0.39 -0.39 -0.39 -1.02 0 -1.41 l 9 -9 Z"
        if (name === "chevron-right")
            return "M 16.71 11.29 c 0.39 0.39 0.39 1.02 0 1.41 l -9 9 -1.41 -1.41 8.29 -8.29 -8.29 -8.29 1.41 -1.41 Z"
        if (name === "check")
            return "M 20.21 7.21 9.75 17.66 4.29 12.21 l 1.41 -1.41 L 9.75 14.84 l 9.04 -9.04 Z"
        if (name === "close")
            return "M 6 6 L 18 18 M 18 6 L 6 18"
        if (name === "question")
            return "M 9.1 9 A 3 3 0 0 1 15 9.8 C 15 11.8 12 12.2 12 14.5 M 12 18 V 18.4"
        if (name === "video")
            return "M 2 7 H 15 V 17 H 2 Z M 15 10.5 L 22 7 V 17 L 15 13.5 Z"
        if (name === "map-pin")
            return "M 12 21 C 12 21 5 14.8 5 9.5 A 7 7 0 0 1 19 9.5 C 19 14.8 12 21 12 21 Z M 12 7 A 2.5 2.5 0 1 0 12 12 A 2.5 2.5 0 1 0 12 7 Z"
        if (name === "users")
            return "M 16 20 V 18 A 4 4 0 0 0 12 14 H 6 A 4 4 0 0 0 2 18 V 20 M 9 10 A 3.5 3.5 0 1 0 9 3 A 3.5 3.5 0 1 0 9 10 Z M 22 20 V 18 A 3.5 3.5 0 0 0 19 14.6 M 16 3.3 A 3.5 3.5 0 0 1 16 9.8"
        if (name === "bell")
            return "M 18 8 A 6 6 0 0 0 6 8 C 6 14 3 16 3 16 H 21 C 21 16 18 14 18 8 Z M 10 20 A 2.2 2.2 0 0 0 14 20"
        if (name === "calendar")
            return "M 3 5 H 21 V 20 H 3 Z M 3 10 H 21 M 8 2 V 6 M 16 2 V 6"
        if (name === "clock")
            return "M 12 3 A 9 9 0 1 0 12 21 A 9 9 0 1 0 12 3 Z M 12 7 V 12 L 15.5 14"
        if (name === "repeat")
            return "M 17 2 L 21 6 L 17 10 M 3 11 V 9 A 3 3 0 0 1 6 6 H 21 M 7 22 L 3 18 L 7 14 M 21 13 V 15 A 3 3 0 0 1 18 18 H 3"
        if (name === "align-left")
            return "M 3 6 H 21 M 3 11 H 16 M 3 16 H 19 M 3 21 H 13"
        if (name === "copy")
            return "M 9 9 H 20 V 20 H 9 Z M 5 15 H 4 V 4 H 15 V 5"
        if (name === "duplicate")
            return "M 8 8 H 20 V 20 H 8 Z M 4 16 V 4 H 16 M 14 11 V 17 M 11 14 H 17"
        if (name === "edit")
            return "M 16.5 3.5 L 20.5 7.5 L 8 20 H 4 V 16 Z M 14 6 L 18 10"
        if (name === "trash")
            return "M 4 6 H 20 M 9 6 V 3 H 15 V 6 M 6 6 L 7 21 H 17 L 18 6 M 10 10 V 17 M 14 10 V 17"
        return ""
    }

    Shape {
        anchors.centerIn: parent
        width: icon.viewBoxW * icon.scaleFactor
        height: icon.viewBoxH * icon.scaleFactor
        preferredRendererType: Shape.CurveRenderer
        layer.enabled: false

        // Base outline (dimmed underlayer when chasing-dash sync animation is active)
        ShapePath {
            strokeColor: icon.isStroke
                ? (icon.isCloudSpin ? Qt.alpha(icon.color, 0.25) : icon.color)
                : "transparent"
            fillColor: icon.isStroke ? "transparent" : icon.color
            strokeWidth: icon.isStroke ? (icon.name === "settings" ? 2.0 : (icon.viewBoxW >= 24 ? 1.75 : 1.35)) : 0
            capStyle: ShapePath.SquareCap
            joinStyle: ShapePath.MiterJoin

            PathSvg {
                path: icon.svgPath
            }
        }

        // Animated marching highlight along the cloud outline during sync
        ShapePath {
            strokeColor: icon.isCloudSpin ? icon.color : "transparent"
            fillColor: "transparent"
            strokeWidth: icon.isCloudSpin ? 1.55 : 0
            strokeStyle: ShapePath.DashLine
            dashPattern: [12, 16]
            capStyle: ShapePath.RoundCap
            joinStyle: ShapePath.RoundJoin

            NumberAnimation on dashOffset {
                from: 28
                to: 0
                duration: 850
                loops: Animation.Infinite
                running: icon.isCloudSpin && icon.visible
            }

            PathSvg {
                path: icon.isCloudSpin ? icon.svgPath : ""
            }
        }

        transform: Scale {
            xScale: icon.scaleFactor
            yScale: icon.scaleFactor
        }
    }
}
