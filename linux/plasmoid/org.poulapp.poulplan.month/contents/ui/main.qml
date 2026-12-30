import QtQuick
import QtQuick.Layouts
import org.kde.plasma.core as PlasmaCore
import org.kde.plasma.plasmoid

import "poul"

// « Mois »: the days of the month, with the colours of what is planned.
PlasmoidItem {
    id: root

    // Months from the current one: PoulPlan exports the one before and the
    // two after.
    property int shift: 0
    readonly property date first: new Date(plan.now.getFullYear(), plan.now.getMonth() + shift, 1)
    readonly property int firstDayOfWeek: plan.snapshot && plan.snapshot.firstDayOfWeek || 1
    readonly property int offset: ((first.getDay() || 7) - firstDayOfWeek + 7) % 7
    readonly property int length: new Date(first.getFullYear(), first.getMonth() + 1, 0).getDate()
    readonly property int weeks: Math.ceil((offset + length) / 7)

    Plasmoid.icon: "org.poulapp.poulplan"
    Plasmoid.backgroundHints: PlasmaCore.Types.NoBackground
    toolTipMainText: "PoulPlan — Mois"
    toolTipSubText: plan.capitalised(plan.locale.toString(plan.now, "dddd d MMMM yyyy"))

    PlanData {
        id: plan
        launchCommand: Plasmoid.configuration.launchCommand || ""
        onTodayChanged: root.shift = 0
    }

    compactRepresentation: PoulIcon {
        app: "plan"
        onClicked: root.expanded = !root.expanded
    }

    fullRepresentation: PoulCard {
        id: card
        app: "plan"
        title: plan.capitalised(plan.locale.toString(root.first, "MMMM yyyy"))
        addLabel: "Nouvel événement"
        dark: PoulTheme.dark
        onAddClicked: plan.create()
        onOpenClicked: plan.open(null)

        Layout.minimumWidth: 300 * unit
        Layout.preferredWidth: 340 * unit
        Layout.minimumHeight: 230 * unit
        Layout.preferredHeight: 320 * unit

        tools: [
            PoulButton {
                tones: card.tones
                unit: card.unit
                width: 28 * card.unit
                height: 36 * card.unit
                label: "Mois précédent"
                path: "M15,5l-7,7l7,7"
                strokeWidth: 2.6
                enabled: root.shift > -1
                onClicked: root.shift--
            },
            PoulButton {
                tones: card.tones
                unit: card.unit
                width: 28 * card.unit
                height: 36 * card.unit
                label: "Mois suivant"
                path: "M9,5l7,7l-7,7"
                strokeWidth: 2.6
                enabled: root.shift < 2
                onClicked: root.shift++
            }
        ]

        Item {
            id: grid
            anchors.fill: parent
            readonly property real names: 20 * card.unit
            readonly property real cellWidth: width / 7
            readonly property real cellHeight: (height - names) / root.weeks

            Repeater {
                model: 7
                delegate: PoulText {
                    required property int index
                    x: index * grid.cellWidth
                    width: grid.cellWidth
                    height: grid.names
                    horizontalAlignment: Text.AlignHCenter
                    text: "LMMJVSD".charAt((root.firstDayOfWeek - 1 + index) % 7)
                    color: card.tones.dim
                    size: 12 * card.unit
                    weight: 750
                }
            }
            Repeater {
                model: root.length
                delegate: Item {
                    id: cell
                    required property int index
                    readonly property string key: plan.dayKey(
                        new Date(root.first.getFullYear(), root.first.getMonth(), index + 1))
                    readonly property bool today: key === plan.today
                    readonly property var colours: plan.snapshot && plan.snapshot.busyDays
                        ? plan.snapshot.busyDays[key] || [] : []
                    readonly property real round: Math.min(width, height * 0.72, 34 * card.unit)
                    x: (root.offset + index) % 7 * grid.cellWidth
                    y: grid.names + Math.floor((root.offset + index) / 7) * grid.cellHeight
                    width: grid.cellWidth
                    height: grid.cellHeight

                    Rectangle {
                        anchors.horizontalCenter: parent.horizontalCenter
                        width: cell.round
                        height: width
                        radius: width / 2
                        visible: cell.today
                        color: card.tones.yellow
                        border.width: 2 * card.unit
                        border.color: card.tones.navy
                    }
                    PoulText {
                        width: parent.width
                        height: cell.round
                        horizontalAlignment: Text.AlignHCenter
                        verticalAlignment: Text.AlignVCenter
                        text: cell.index + 1
                        color: cell.today ? card.tones.navy : card.tones.text
                        size: 14 * card.unit
                        weight: cell.today ? 850 : 650
                    }
                    Row {
                        anchors.horizontalCenter: parent.horizontalCenter
                        y: cell.round + 1.5 * card.unit
                        spacing: 2 * card.unit
                        Repeater {
                            model: cell.colours
                            delegate: Rectangle {
                                required property var modelData
                                width: 5 * card.unit
                                height: width
                                radius: width / 2
                                color: card.tones.solid(modelData)
                            }
                        }
                    }
                }
            }
            MouseArea {
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                onClicked: plan.open(null)
            }
        }
    }
}
