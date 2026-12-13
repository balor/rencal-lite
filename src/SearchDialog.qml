import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts

Popup {
    id: dlg
    objectName: "searchDialog"
    x: parent ? Math.round((parent.width - width) / 2) : 0
    y: 24
    width: parent ? Math.min(640, parent.width - 48) : 640
    modal: true
    focus: true
    padding: 1
    topPadding: 1
    bottomPadding: 1
    leftPadding: 1
    rightPadding: 1
    Material.roundedScale: Material.NotRounded

    signal eventSelected(string dateKey, string eventKey)

    readonly property color borderColor: Qt.alpha(theme.foreground, 0.16)
    readonly property color dividerColor: Qt.alpha(theme.foreground, 0.08)
    readonly property color mutedColor: Qt.alpha(theme.foreground, 0.55)
    readonly property color activeRowBg: Qt.alpha(theme.foreground, 0.10)
    readonly property color hoverRowBg: Qt.alpha(theme.foreground, 0.05)
    readonly property color popoverBg: Qt.tint(theme.background, Qt.alpha(theme.foreground, 0.04))
    readonly property bool hasQuery: searchField.text.trim().length >= 2

    background: Rectangle {
        color: dlg.popoverBg
        border.color: dlg.borderColor
        border.width: 1
        radius: 0
    }

    Overlay.modal: Rectangle {
        color: Qt.rgba(0, 0, 0, 0.5)
    }

    property string initialQuery: ""

    onOpened: {
        searchField.text = initialQuery
        resultList.currentIndex = 0
        if (initialQuery.trim().length >= 2) {
            backend.search(initialQuery.trim())
        } else {
            backend.clearSearch()
        }
        initialQuery = ""
        searchField.forceActiveFocus()
    }

    contentItem: ColumnLayout {
        width: dlg.width - 2
        spacing: 0

        // Clean borderless search bar (matches renCal SearchPalette)
        Item {
            Layout.fillWidth: true
            Layout.preferredHeight: 48

            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: 16
                anchors.rightMargin: 16
                spacing: 12

                RenIcon {
                    name: "search"
                    iconSize: 18
                    color: dlg.mutedColor
                }

                RenInput {
                    id: searchField
                    objectName: "searchField"
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    borderless: true
                    fontSize: 16
                    placeholderText: qsTr("Search your events...")
                    onTextChanged: searchDebounce.restart()
                    Keys.onDownPressed: {
                        if (resultList.count > 0)
                            resultList.currentIndex = Math.min(resultList.count - 1, resultList.currentIndex + 1)
                    }
                    Keys.onUpPressed: {
                        if (resultList.count > 0)
                            resultList.currentIndex = Math.max(0, resultList.currentIndex - 1)
                    }
                    onAccepted: {
                        if (resultList.currentIndex >= 0 && resultList.selectedEventKey !== "") {
                            dlg.eventSelected(resultList.selectedDateKey, resultList.selectedEventKey)
                            dlg.close()
                        }
                    }
                }
            }
        }

        Timer {
            id: searchDebounce
            interval: 120
            onTriggered: {
                const q = searchField.text.trim()
                if (q.length < 2) {
                    backend.clearSearch()
                } else {
                    resultList.currentIndex = 0
                    backend.search(q)
                }
            }
        }

        Rectangle {
            visible: dlg.hasQuery
            Layout.fillWidth: true
            Layout.preferredHeight: 1
            color: dlg.borderColor
        }

        // Results list (auto-sized up to 440px, edge-to-edge rows)
        Item {
            visible: dlg.hasQuery
            Layout.fillWidth: true
            Layout.preferredHeight: resultList.count > 0
                ? Math.min(440, resultList.count * 54)
                : 64
            clip: true

            ListView {
                id: resultList
                anchors.fill: parent
                clip: true
                spacing: 0
                boundsBehavior: Flickable.StopAtBounds
                model: backend.searchModel
                currentIndex: 0
                property string selectedDateKey: ""
                property string selectedEventKey: ""
                ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

                delegate: Rectangle {
                    id: resRow
                    required property int index
                    required property string eventKey
                    required property string summary
                    required property string dateKey
                    required property string dateLabel
                    required property string timeLabel
                    required property string eventColor
                    required property string location
                    required property string calendarName
                    required property string rsvp
                    required property bool isAllDay

                    readonly property bool isCurrent: ListView.isCurrentItem
                    readonly property bool isDeclined: rsvp === "declined"
                    readonly property bool isUnconfirmed: isDeclined || rsvp === "needs-action"

                    onIsCurrentChanged: {
                        if (isCurrent) {
                            resultList.selectedDateKey = dateKey
                            resultList.selectedEventKey = eventKey
                        }
                    }
                    Component.onCompleted: {
                        if (ListView.isCurrentItem) {
                            resultList.selectedDateKey = dateKey
                            resultList.selectedEventKey = eventKey
                        }
                    }

                    width: ListView.view.width
                    height: 54
                    radius: 0
                    color: isCurrent
                        ? dlg.activeRowBg
                        : (resHover.hovered ? dlg.hoverRowBg : "transparent")

                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 14
                        anchors.rightMargin: 14
                        anchors.topMargin: 8
                        anchors.bottomMargin: 8
                        spacing: 10
                        opacity: resRow.isUnconfirmed ? 0.5 : 1.0

                        Rectangle {
                            Layout.preferredWidth: 3
                            Layout.fillHeight: true
                            radius: 0
                            color: resRow.eventColor || theme.accent
                        }

                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 2

                            Label {
                                Layout.fillWidth: true
                                text: resRow.summary
                                font.pixelSize: 14
                                font.weight: Font.Medium
                                font.strikeout: resRow.isDeclined
                                color: theme.foreground
                                maximumLineCount: 1
                                elide: Text.ElideRight
                            }

                            Label {
                                Layout.fillWidth: true
                                text: resRow.isAllDay
                                    ? resRow.dateLabel
                                    : (resRow.dateLabel + " · " + resRow.timeLabel)
                                font.pixelSize: 12
                                font.strikeout: resRow.isDeclined
                                color: dlg.mutedColor
                                maximumLineCount: 1
                                elide: Text.ElideRight
                            }
                        }
                    }

                    Rectangle {
                        visible: resRow.index < resultList.count - 1
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.bottom: parent.bottom
                        height: 1
                        color: dlg.dividerColor
                    }

                    HoverHandler { id: resHover }
                    MouseArea {
                        anchors.fill: parent
                        hoverEnabled: true
                        onEntered: resultList.currentIndex = resRow.index
                        onClicked: {
                            dlg.eventSelected(resRow.dateKey, resRow.eventKey)
                            dlg.close()
                        }
                    }
                }
            }

            Label {
                anchors.centerIn: parent
                visible: resultList.count === 0
                text: qsTr("No matching events")
                font.pixelSize: 13
                color: dlg.mutedColor
            }
        }
    }
}
