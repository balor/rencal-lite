import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

Item {
    id: root

    signal eventClicked(string eventKey)
    signal slotDoubleClicked(string dateKey, int startMinutes)

    readonly property int hourHeight: 56
    readonly property int gutterWidth: 52
    readonly property color borderColor: Qt.alpha(theme.foreground, 0.15)
    readonly property color mutedColor: Qt.alpha(theme.foreground, 0.55)
    readonly property color weekendBg: Qt.alpha(theme.foreground, 0.04)
    readonly property color todayColor: theme.colors.blue || theme.accent
    readonly property color brandColor: theme.colors.red || theme.accent
    readonly property int currentMinutes: {
        const now = new Date()
        return now.getHours() * 60 + now.getMinutes()
    }

    function contrastingOn(c) {
        const lum = 0.299 * c.r + 0.587 * c.g + 0.114 * c.b
        return lum > 0.52 ? "#111116" : "#f5f5f5"
    }

    Component.onCompleted: {
        timeFlick.contentY = 7.5 * hourHeight
    }

    function formatHour(h) {
        if (backend.timeFormat === "12h") {
            const suffix = h >= 12 ? "PM" : "AM"
            const h12 = (h % 12) === 0 ? 12 : (h % 12)
            return h12 + " " + suffix
        }
        return (h < 10 ? "0" : "") + h + ":00"
    }

    ColumnLayout {
        anchors.fill: parent
        spacing: 0

        Rectangle {
            Layout.fillWidth: true
            Layout.preferredHeight: headerCol.implicitHeight + 1
            color: theme.background

            ColumnLayout {
                id: headerCol
                anchors.left: parent.left
                anchors.right: parent.right
                spacing: 0

                RowLayout {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 44
                    spacing: 0

                    Item { Layout.preferredWidth: root.gutterWidth; Layout.fillHeight: true }

                    Repeater {
                        model: backend.weekModel
                        delegate: Item {
                            required property string dateKey
                            required property string dayName
                            required property int dayNumber
                            required property bool isToday
                            required property bool isSelected

                            Layout.fillWidth: true
                            Layout.fillHeight: true

                            RowLayout {
                                anchors.centerIn: parent
                                spacing: 6

                                Label {
                                    text: dayName
                                    font.pixelSize: 11
                                    font.weight: Font.Medium
                                    color: isToday ? root.todayColor : root.mutedColor
                                }

                                Rectangle {
                                    Layout.preferredWidth: 24
                                    Layout.preferredHeight: 24
                                    radius: 12
                                    color: isToday ? root.todayColor : "transparent"

                                    Label {
                                        anchors.centerIn: parent
                                        text: dayNumber
                                        font.pixelSize: 12
                                        font.weight: Font.DemiBold
                                        color: isToday ? root.contrastingOn(root.todayColor) : theme.foreground
                                    }
                                }
                            }

                            MouseArea {
                                anchors.fill: parent
                                onClicked: backend.selectDate(dateKey)
                            }
                        }
                    }
                }

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 0

                    Label {
                        Layout.preferredWidth: root.gutterWidth
                        text: qsTr("All day")
                        font.pixelSize: 10
                        color: root.mutedColor
                        horizontalAlignment: Text.AlignRight
                        rightPadding: 6
                    }

                    Repeater {
                        model: backend.weekModel
                        delegate: Item {
                            required property string dateKey
                            required property var allDayEvents

                            Layout.fillWidth: true
                            Layout.preferredHeight: Math.max(24, Math.min(allDayEvents.length, 3) * 22 + 4)

                            ColumnLayout {
                                anchors.fill: parent
                                anchors.margins: 2
                                spacing: 2

                                Repeater {
                                    model: allDayEvents.slice(0, 3)
                                    delegate: Rectangle {
                                        id: adBar
                                        required property var modelData
                                        readonly property bool isSel: backend.selectedEventKey === modelData.key
                                        Layout.fillWidth: true
                                        Layout.preferredHeight: 20
                                        radius: Math.min(4, theme.radius)
                                        color: Qt.alpha(modelData.color || theme.accent, isSel ? 0.42 : 0.26)
                                        border.width: isSel ? 1 : 0
                                        border.color: modelData.color || theme.accent

                                        Label {
                                            anchors.fill: parent
                                            leftPadding: 5
                                            rightPadding: 5
                                            text: adBar.modelData.summary
                                            font.pixelSize: 11
                                            font.weight: Font.Medium
                                            color: theme.foreground
                                            verticalAlignment: Text.AlignVCenter
                                            maximumLineCount: 1
                                            elide: Text.ElideRight
                                        }

                                        MouseArea {
                                            anchors.fill: parent
                                            onClicked: root.eventClicked(adBar.modelData.key)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }

            Rectangle {
                height: 1
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                color: root.borderColor
            }
        }

        Flickable {
            id: timeFlick
            objectName: "weekTimeGrid"
            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true
            contentWidth: width
            contentHeight: 24 * root.hourHeight
            boundsBehavior: Flickable.StopAtBounds

            ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

            Item {
                width: timeFlick.width
                height: 24 * root.hourHeight

                Repeater {
                    model: 24
                    delegate: Item {
                        required property int index
                        x: 0
                        y: index * root.hourHeight
                        width: parent.width
                        height: root.hourHeight

                        Label {
                            x: 0
                            y: -7
                            width: root.gutterWidth - 8
                            visible: index > 0
                            text: root.formatHour(index)
                            font.pixelSize: 10
                            color: root.mutedColor
                            horizontalAlignment: Text.AlignRight
                        }

                        Rectangle {
                            x: root.gutterWidth
                            y: 0
                            width: parent.width - root.gutterWidth
                            height: 1
                            color: root.borderColor
                        }
                    }
                }

                RowLayout {
                    x: root.gutterWidth
                    y: 0
                    width: parent.width - root.gutterWidth
                    height: parent.height
                    spacing: 0

                    Repeater {
                        model: backend.weekModel
                        delegate: Rectangle {
                            id: dayCol
                            required property string dateKey
                            required property bool isToday
                            required property bool isWeekend
                            required property var timedEvents

                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            color: isWeekend ? root.weekendBg : "transparent"

                            Rectangle {
                                width: 1
                                anchors.left: parent.left
                                anchors.top: parent.top
                                anchors.bottom: parent.bottom
                                color: root.borderColor
                            }

                            MouseArea {
                                anchors.fill: parent
                                onDoubleClicked: function(mouse) {
                                    const mins = Math.floor((mouse.y / root.hourHeight) * 60 / 30) * 30
                                    root.slotDoubleClicked(dayCol.dateKey, Math.max(0, Math.min(23 * 60, mins)))
                                }
                            }

                            Repeater {
                                model: dayCol.timedEvents
                                delegate: Rectangle {
                                    id: block
                                    required property var modelData
                                    readonly property bool isSel: backend.selectedEventKey === modelData.key
                                    readonly property int colCount: Math.max(1, modelData.colCount)
                                    readonly property real colW: (dayCol.width - 4) / colCount

                                    x: 2 + modelData.col * colW
                                    y: (modelData.startMinutes / 60.0) * root.hourHeight
                                    width: Math.max(24, colW - 2)
                                    height: Math.max(22, ((modelData.endMinutes - modelData.startMinutes) / 60.0) * root.hourHeight - 2)
                                    clip: true
                                    radius: Math.min(4, theme.radius)
                                    color: Qt.alpha(modelData.color || theme.accent, blockHover.hovered || isSel ? 0.36 : 0.24)
                                    border.width: 1
                                    border.color: isSel
                                        ? (modelData.color || theme.accent)
                                        : Qt.alpha(modelData.color || theme.accent, 0.55)

                                    Rectangle {
                                        width: 3
                                        anchors.left: parent.left
                                        anchors.top: parent.top
                                        anchors.bottom: parent.bottom
                                        radius: 1
                                        color: block.modelData.color || theme.accent
                                    }

                                    ColumnLayout {
                                        anchors.fill: parent
                                        anchors.leftMargin: 7
                                        anchors.rightMargin: 4
                                        anchors.topMargin: 2
                                        anchors.bottomMargin: 2
                                        spacing: 0

                                        Label {
                                            Layout.fillWidth: true
                                            text: block.modelData.summary
                                            font.pixelSize: 11
                                            font.weight: Font.Medium
                                            color: theme.foreground
                                            maximumLineCount: 1
                                            elide: Text.ElideRight
                                        }

                                        Label {
                                            visible: block.height >= 34
                                            Layout.fillWidth: true
                                            text: block.modelData.timeLabel + (block.modelData.location !== "" ? (" · " + block.modelData.location) : "")
                                            font.pixelSize: 10
                                            color: root.mutedColor
                                            maximumLineCount: 1
                                            elide: Text.ElideRight
                                        }

                                        Item { Layout.fillHeight: true }
                                    }

                                    HoverHandler { id: blockHover }
                                    MouseArea {
                                        anchors.fill: parent
                                        onClicked: function(mouse) {
                                            mouse.accepted = true
                                            root.eventClicked(block.modelData.key)
                                        }
                                    }
                                }
                            }

                            Rectangle {
                                visible: dayCol.isToday
                                x: 0
                                y: (root.currentMinutes / 60.0) * root.hourHeight
                                width: parent.width
                                height: 2
                                color: root.brandColor
                                z: 10

                                Rectangle {
                                    width: 8
                                    height: 8
                                    radius: 4
                                    anchors.verticalCenter: parent.verticalCenter
                                    x: -4
                                    color: parent.color
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
