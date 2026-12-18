import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Dialogs
import QtQuick.Layouts

Dialog {
    id: dlg
    objectName: "importDialog"
    anchors.centerIn: Overlay.overlay
    modal: true
    focus: true
    padding: 18
    header: null
    footer: null
    Material.roundedScale: Material.NotRounded

    property string selectedPath: ""
    property string targetCalendarSlug: ""

    readonly property color borderColor: Qt.alpha(theme.foreground, 0.15)
    readonly property color mutedColor: Qt.alpha(theme.foreground, 0.55)
    readonly property color popoverBg: Qt.tint(theme.background, Qt.alpha(theme.foreground, 0.04))

    function pickDefaultCalendar() {
        const cals = backend.writableCalendars
        if (cals.length === 0) {
            targetCalendarSlug = ""
            return
        }
        for (let i = 0; i < cals.length; ++i) {
            if (cals[i].isDefault) {
                targetCalendarSlug = cals[i].slug
                return
            }
        }
        targetCalendarSlug = cals[0].slug
    }

    function openPicker() {
        backend.clearImportState()
        selectedPath = ""
        pickDefaultCalendar()
        open()
        fileDialog.open()
    }

    function openForFile(path) {
        backend.clearImportState()
        selectedPath = path || ""
        pickDefaultCalendar()
        open()
        if (selectedPath !== "")
            backend.previewIcsFile(selectedPath)
    }

    background: Rectangle {
        color: dlg.popoverBg
        border.color: dlg.borderColor
        border.width: 1
        radius: 0
    }

    Overlay.modal: Rectangle {
        color: Qt.rgba(0, 0, 0, 0.5)
    }

    FileDialog {
        id: fileDialog
        title: qsTr("Choose .ics file")
        nameFilters: [qsTr("Calendar files (*.ics)"), qsTr("All files (*)")]
        onAccepted: {
            dlg.selectedPath = selectedFile.toString()
            backend.previewIcsFile(dlg.selectedPath)
        }
    }

    contentItem: ColumnLayout {
        implicitWidth: 460
        spacing: 12

        RowLayout {
            Layout.fillWidth: true
            spacing: 8

            Label {
                Layout.fillWidth: true
                text: qsTr("Import .ics file")
                font.pixelSize: 15
                font.weight: Font.DemiBold
                font.capitalization: Font.AllUppercase
                color: theme.foreground
            }

            RenButton {
                text: qsTr("Choose file")
                variant: "secondary"
                fontSize: 11
                uppercase: true
                onClicked: fileDialog.open()
            }
        }

        // File status / loading
        Label {
            visible: backend.importingIcs
            text: qsTr("Reading calendar file...")
            font.pixelSize: 12
            color: dlg.mutedColor
        }

        Label {
            visible: backend.importResultMessage !== ""
            Layout.fillWidth: true
            text: backend.importResultMessage
            font.pixelSize: 12
            color: theme.accent
            wrapMode: Text.WordWrap
        }

        // Preview card
        Rectangle {
            visible: (backend.importPreview.fileName || "") !== ""
            Layout.fillWidth: true
            implicitHeight: previewCol.implicitHeight + 16
            radius: 0
            color: Qt.alpha(theme.foreground, 0.03)
            border.color: dlg.borderColor
            border.width: 1

            ColumnLayout {
                id: previewCol
                anchors.fill: parent
                anchors.margins: 8
                spacing: 6

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 8

                    Label {
                        Layout.fillWidth: true
                        text: backend.importPreview.fileName || ""
                        font.pixelSize: 13
                        font.weight: Font.DemiBold
                        color: theme.foreground
                        elide: Text.ElideMiddle
                    }

                    Label {
                        text: qsTr("%1 events").arg(backend.importPreview.totalCount || 0)
                        font.pixelSize: 11
                        color: dlg.mutedColor
                    }
                }

                Repeater {
                    model: backend.importPreview.events || []
                    delegate: RowLayout {
                        required property var modelData
                        Layout.fillWidth: true
                        spacing: 8

                        Label {
                            text: modelData.startDate || ""
                            font.pixelSize: 11
                            color: dlg.mutedColor
                        }

                        Label {
                            Layout.fillWidth: true
                            text: modelData.summary || ""
                            font.pixelSize: 12
                            color: theme.foreground
                            elide: Text.ElideRight
                        }
                    }
                }

                Label {
                    visible: !!backend.importPreview.hasGuests
                    Layout.fillWidth: true
                    text: qsTr("Guests are stripped when importing into synced calendars so attendees aren't emailed.")
                    font.pixelSize: 11
                    color: dlg.mutedColor
                    wrapMode: Text.WordWrap
                }
            }
        }

        // Target calendar selector
        ColumnLayout {
            visible: (backend.importPreview.fileName || "") !== "" && backend.writableCalendars.length > 0
            Layout.fillWidth: true
            spacing: 6

            Label {
                text: qsTr("Destination calendar")
                font.pixelSize: 11
                font.weight: Font.DemiBold
                font.capitalization: Font.AllUppercase
                color: dlg.mutedColor
            }

            Flow {
                Layout.fillWidth: true
                spacing: 6

                Repeater {
                    model: backend.writableCalendars
                    delegate: RenButton {
                        required property var modelData
                        text: modelData.name
                        fontSize: 11
                        variant: dlg.targetCalendarSlug === modelData.slug ? "active" : "secondary"
                        onClicked: dlg.targetCalendarSlug = modelData.slug
                    }
                }
            }
        }

        // Action row
        RowLayout {
            Layout.fillWidth: true
            spacing: 8

            Item { Layout.fillWidth: true }

            RenButton {
                text: qsTr("Close")
                variant: "ghost"
                uppercase: true
                onClicked: dlg.close()
            }

            RenButton {
                visible: (backend.importPreview.fileName || "") !== ""
                enabled: !backend.importingIcs && dlg.targetCalendarSlug !== ""
                text: qsTr("Import")
                variant: "primary"
                uppercase: true
                onClicked: backend.importIcsFile(backend.importPreview.path || dlg.selectedPath, dlg.targetCalendarSlug)
            }
        }
    }
}
