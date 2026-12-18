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
            strokeWidth: icon.isStroke ? (icon.name === "settings" ? 2.0 : 1.35) : 0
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
