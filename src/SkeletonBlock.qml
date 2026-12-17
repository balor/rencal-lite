import QtQuick

// Sharp square Omarchy-styled animated shimmer skeleton block.
// Driven by a single parent phase (0..1) so all blocks ripple in a smooth wave.
Rectangle {
    id: skel

    property real phase: 0.0
    property real phaseOffset: 0.0
    property bool accentBar: false
    property real baseAlpha: theme.light ? 0.07 : 0.085
    property real highlightAlpha: theme.light ? 0.11 : 0.12

    readonly property real localPhase: (phase - phaseOffset + 10.0) % 1.0
    readonly property real pulse: 0.84 + 0.16 * Math.sin(localPhase * Math.PI * 2)

    radius: 0
    clip: true
    color: Qt.alpha(theme.foreground, baseAlpha * pulse)

    Rectangle {
        visible: skel.accentBar
        width: 3
        anchors.left: parent.left
        anchors.top: parent.top
        anchors.bottom: parent.bottom
        color: Qt.alpha(theme.foreground, Math.min(0.24, skel.baseAlpha * 2.2 * skel.pulse))
    }

    Rectangle {
        y: 0
        height: parent.height
        width: Math.max(44, parent.width * 0.55)
        x: -width + skel.localPhase * (parent.width + width)
        gradient: Gradient {
            orientation: Gradient.Horizontal
            GradientStop { position: 0.0; color: "transparent" }
            GradientStop { position: 0.5; color: Qt.alpha(theme.foreground, skel.highlightAlpha) }
            GradientStop { position: 1.0; color: "transparent" }
        }
    }
}
