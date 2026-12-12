import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts

Dialog {
    id: dlg
    objectName: "searchDialog"
    anchors.centerIn: Overlay.overlay
    modal: true
    focus: true
    padding: 14
    header: null
    footer: null
    Material.roundedScale: theme.radius

    signal eventSelected(string dateKey, string eventKey)

    readonly property color borderColor: Qt.alpha(theme.foreground, 0.15)
    readonly property color mutedColor: Qt.alpha(theme.foreground, 0.55)
    readonly property color hoverBg: Qt.alpha(theme.foreground, 0.06)
    readonly property color popoverBg: Qt.tint(theme.background, Qt.alpha(theme.foreground, 0.04))

    background: Rectangle {
        color: dlg.popoverBg
        border.color: dlg.borderColor
        border.width: 1
        radius: theme.radius
    }

    onOpened: {
        searchField.text = ""
        backend.clearSearch()
        searchField.forceActiveFocus()
    }

    contentItem: Item {
        implicitWidth: 460
        implicitHeight: 380

        ColumnLayout {
            anchors.fill: parent
            spacing: 10

            RenInput {
                id: searchField
                objectName: "searchField"
                Layout.fillWidth: true
                placeholderText: qsTr("Search events...")
                onTextChanged: searchDebounce.restart()
                Keys.onDownPressed: resultList.incrementCurrentIndex()
                Keys.onUpPressed: resultList.decrementCurrentIndex()
                onAccepted: {
                    if (resultList.currentIndex >= 0 && resultList.selectedEventKey !== "") {
                        dlg.eventSelected(resultList.selectedDateKey, resultList.selectedEventKey)
                        dlg.close()
                    }
                }
            }

            Timer {
                id: searchDebounce
                interval: 120
                onTriggered: backend.search(searchField.text)
            }

            Item {
                Layout.fillWidth: true
                Layout.fillHeight: true

                ListView {
                    id: resultList
                    anchors.fill: parent
                    clip: true
                    spacing: 2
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

                        readonly property bool isCurrent: ListView.isCurrentItem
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
                        height: 44
                        radius: Math.min(4, theme.radius)
                        color: ListView.isCurrentItem || resHover.hovered ? dlg.hoverBg : "transparent"

                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 8
                            anchors.rightMargin: 8
                            spacing: 8

                            Rectangle {
                                Layout.preferredWidth: 3
                                Layout.preferredHeight: 24
                                radius: 1
                                color: resRow.eventColor || theme.accent
                            }

                            ColumnLayout {
                                Layout.fillWidth: true
                                spacing: 1

                                Label {
                                    Layout.fillWidth: true
                                    text: resRow.summary
                                    font.pixelSize: 13
                                    color: theme.foreground
                                    maximumLineCount: 1
                                    elide: Text.ElideRight
                                }

                                Label {
                                    Layout.fillWidth: true
                                    text: resRow.dateLabel + " · " + resRow.timeLabel + " · " + resRow.calendarName
                                    font.pixelSize: 11
                                    color: dlg.mutedColor
                                    maximumLineCount: 1
                                    elide: Text.ElideRight
                                }
                            }
                        }

                        HoverHandler { id: resHover }
                        MouseArea {
                            anchors.fill: parent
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
                    text: searchField.text.trim() === "" ? qsTr("Type to search all calendars") : qsTr("No matching events")
                    font.pixelSize: 12
                    color: dlg.mutedColor
                }
            }
        }
    }
}
