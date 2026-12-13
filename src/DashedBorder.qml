import QtQuick
import QtQuick.Shapes

Shape {
    id: dashed
    property color borderColor: theme.foreground
    property real borderWidth: 1

    preferredRendererType: Shape.CurveRenderer

    ShapePath {
        strokeColor: dashed.borderColor
        strokeWidth: dashed.borderWidth
        strokeStyle: ShapePath.DashLine
        dashPattern: [3, 3]
        fillColor: "transparent"

        startX: 0.5
        startY: 0.5
        PathLine { x: Math.max(0.5, dashed.width - 0.5); y: 0.5 }
        PathLine { x: Math.max(0.5, dashed.width - 0.5); y: Math.max(0.5, dashed.height - 0.5) }
        PathLine { x: 0.5; y: Math.max(0.5, dashed.height - 0.5) }
        PathLine { x: 0.5; y: 0.5 }
    }
}
