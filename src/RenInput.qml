import QtQuick

FocusScope {
    id: field

    property alias text: input.text
    property alias echoMode: input.echoMode
    property string placeholderText: ""
    property bool readOnly: false
    property int fontSize: 13
    property bool borderless: false

    signal accepted()
    signal textEdited()

    implicitHeight: 32
    implicitWidth: 200

    function selectAll() { input.selectAll() }

    Rectangle {
        anchors.fill: parent
        radius: 0
        color: field.borderless ? "transparent" : Qt.alpha(theme.foreground, hoverHandler.hovered && !input.activeFocus ? 0.10 : 0.05)
        border.width: field.borderless ? 0 : 1
        border.color: input.activeFocus
            ? theme.accent
            : Qt.alpha(theme.foreground, hoverHandler.hovered ? 0.36 : 0.15)

        Text {
            visible: input.text.length === 0 && field.placeholderText !== ""
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            anchors.leftMargin: field.borderless ? 0 : 10
            anchors.rightMargin: field.borderless ? 0 : 10
            text: field.placeholderText
            font.pixelSize: field.fontSize
            color: Qt.alpha(theme.foreground, 0.45)
            elide: Text.ElideRight
        }

        TextInput {
            id: input
            anchors.fill: parent
            anchors.leftMargin: field.borderless ? 0 : 10
            anchors.rightMargin: field.borderless ? 0 : 10
            verticalAlignment: TextInput.AlignVCenter
            focus: true
            clip: true
            readOnly: field.readOnly
            font.pixelSize: field.fontSize
            color: theme.foreground
            selectionColor: Qt.alpha(theme.accent, 0.35)
            selectedTextColor: theme.foreground
            selectByMouse: true
            onAccepted: field.accepted()
            onTextEdited: field.textEdited()
        }

        HoverHandler { id: hoverHandler }
    }
}
