import QtQuick
import QtQuick.Layouts
import org.kde.plasma.core as PlasmaCore
import org.kde.plasma.plasmoid

import "../code/layout.js" as DayLayout
import "poul"

// « Journée »: the whole day as a time line, like in PoulPlan.
PlasmoidItem {
    id: root

    readonly property var entries: plan.snapshot && plan.snapshot.agenda
        ? plan.snapshot.agenda[plan.today] || [] : []

    Plasmoid.icon: "org.poulapp.poulplan"
    Plasmoid.backgroundHints: PlasmaCore.Types.NoBackground
    toolTipMainText: "PoulPlan — Journée"
    toolTipSubText: entries.length === 0 ? "Rien de prévu aujourd'hui"
        : entries.length + (entries.length > 1 ? " événements aujourd'hui" : " événement aujourd'hui")

    PlanData {
        id: plan
        launchCommand: Plasmoid.configuration.launchCommand || ""
    }

    compactRepresentation: PoulIcon {
        app: "plan"
        onClicked: root.expanded = !root.expanded
    }

    fullRepresentation: PoulCard {
        id: card
        readonly property real hourHeight: 46 * unit
        readonly property real gutter: 46 * unit
        readonly property var allDay: root.entries.filter(e => e.allDay)

        app: "plan"
        suffix: "Plan"
        subtitle: plan.capitalised(plan.locale.toString(plan.now, "dddd d MMMM"))
        addLabel: "Nouvel événement"
        openLabel: "Ouvrir PoulPlan"
        dark: PoulTheme.dark
        onAddClicked: plan.create()
        onOpenClicked: plan.open(null)

        Layout.minimumWidth: 240 * unit
        Layout.preferredWidth: 340 * unit
        Layout.minimumHeight: 240 * unit
        Layout.preferredHeight: 460 * unit

        PoulScrollBar {
            list: flick
            tones: card.tones
            unit: card.unit
        }
        ColumnLayout {
            anchors.fill: parent
            spacing: 6 * card.unit

            Flow {
                Layout.fillWidth: true
                spacing: 6 * card.unit
                visible: card.allDay.length > 0
                Repeater {
                    model: card.allDay
                    delegate: EventBox {
                        id: chip
                        required property var modelData
                        tones: card.tones
                        unit: card.unit
                        tint: card.tones.solid(modelData.color)
                        faint: modelData.done === true
                        width: Math.min(chipText.implicitWidth + (chipPoulpe.visible ? 40 : 20) * card.unit, parent.width)
                        height: 26 * card.unit
                        onClicked: plan.open(modelData)
                        PoulpeImage {
                            id: chipPoulpe
                            app: chip.modelData.from || ""
                            x: 6 * card.unit
                            anchors.verticalCenter: parent.verticalCenter
                            width: 18 * card.unit
                        }
                        PoulText {
                            id: chipText
                            anchors.fill: parent
                            anchors.leftMargin: (chipPoulpe.visible ? 28 : 10) * card.unit
                            anchors.rightMargin: 8 * card.unit
                            verticalAlignment: Text.AlignVCenter
                            text: chip.modelData.title
                            color: card.tones.text
                            size: 13 * card.unit
                            weight: 750
                            opacity: chip.faint ? 0.7 : 1
                            font.strikeout: chip.modelData.done === true
                        }
                    }
                }
            }

            Flickable {
                id: flick
                Layout.fillWidth: true
                Layout.fillHeight: true
                clip: true
                contentWidth: width
                contentHeight: 24 * card.hourHeight
                boundsBehavior: Flickable.StopAtBounds

                // The current time in the middle; left alone for two minutes
                // after a scroll.
                property bool handled: false
                function centre() {
                    if (moving || handled || height <= 0) return;
                    const y = plan.nowMinute / 60 * card.hourHeight - height / 2;
                    contentY = Math.max(0, Math.min(y, contentHeight - height));
                }
                Component.onCompleted: centre()
                onHeightChanged: centre()
                onMovementStarted: {
                    handled = true;
                    release.restart();
                }
                Connections {
                    target: plan
                    function onNowMinuteChanged() { flick.centre(); }
                }
                Timer {
                    id: release
                    interval: 120000
                    onTriggered: {
                        flick.handled = false;
                        flick.centre();
                    }
                }

                Repeater {
                    model: 24
                    delegate: Item {
                        required property int index
                        y: index * card.hourHeight
                        width: flick.width
                        height: card.hourHeight
                        PoulText {
                            visible: index > 0
                            y: -height / 2
                            text: (index < 10 ? "0" : "") + index + ":00"
                            color: card.tones.dim
                            size: 11 * card.unit
                            weight: 650
                        }
                        Rectangle {
                            x: card.gutter
                            width: parent.width - x
                            height: card.unit
                            color: card.tones.line
                        }
                    }
                }

                Repeater {
                    // Placed exactly like in the app's day view.
                    model: DayLayout.layoutDay(root.entries.filter(e => !e.allDay), plan.today)
                    delegate: EventBox {
                        id: tile
                        required property var modelData
                        readonly property var entry: modelData.entry
                        readonly property real perMinute: card.hourHeight / 60
                        readonly property real columnWidth: (flick.width - card.gutter) / modelData.columns
                        readonly property real room: height - before - after
                        // At least « title · start », smaller in a short box.
                        readonly property bool tiny: room < 19 * card.unit
                        readonly property bool two: room >= 34 * card.unit
                        tones: card.tones
                        unit: card.unit
                        tint: card.tones.solid(entry.color)
                        faint: plan.finished(entry) || entry.done === true
                        before: (modelData.start - modelData.blockStart) * perMinute
                        after: (modelData.blockEnd - modelData.end) * perMinute
                        x: card.gutter + modelData.column * columnWidth
                        y: modelData.blockStart * perMinute + card.unit
                        width: columnWidth - 3 * card.unit
                        height: Math.max(14 * card.unit, (modelData.blockEnd - modelData.blockStart) * perMinute - 2 * card.unit)
                        onClicked: plan.open(entry)

                        component Trip: PoulText {
                            x: 9 * card.unit
                            width: tile.width - 14 * card.unit
                            visible: height >= 11 * card.unit
                            verticalAlignment: Text.AlignVCenter
                            text: "Trajet · " + tile.entry.travel + " min"
                            color: card.tones.dim
                            size: 10.5 * card.unit
                            weight: 650
                        }
                        Trip { height: tile.before }
                        Trip { y: tile.height - tile.after; height: tile.after }

                        Column {
                            y: tile.before + (tile.tiny ? (tile.room - height) / 2 : 3 * card.unit)
                            x: 9 * card.unit
                            width: tile.width - (source.visible ? 34 : 14) * card.unit
                            opacity: tile.faint ? 0.7 : 1
                            PoulText {
                                width: parent.width
                                text: tile.two ? tile.entry.title
                                    : tile.entry.title + " · " + (tile.entry.label || tile.entry.time || "")
                                color: card.tones.text
                                size: (tile.tiny ? 11 : 13) * card.unit
                                weight: 750
                                font.strikeout: tile.entry.done === true
                            }
                            PoulText {
                                visible: tile.two
                                width: parent.width
                                text: plan.times(tile.entry, " – ")
                                    + (tile.entry.location ? " · " + tile.entry.location : "")
                                color: card.tones.text
                                size: 11.5 * card.unit
                                weight: 550
                            }
                        }
                        PoulpeImage {
                            id: source
                            app: tile.entry.from || ""
                            anchors.right: parent.right
                            anchors.rightMargin: 6 * card.unit
                            y: tile.before + (tile.two ? 5 * card.unit : (tile.room - height) / 2)
                            width: Math.min(20 * card.unit, tile.room - 2 * card.unit)
                        }
                    }
                }

                Rectangle {
                    x: card.gutter
                    y: plan.nowMinute / 60 * card.hourHeight - height / 2
                    width: flick.width - x
                    height: 2 * card.unit
                    color: card.tones.late
                    Rectangle {
                        width: 9 * card.unit
                        height: width
                        radius: width / 2
                        x: -width / 2
                        anchors.verticalCenter: parent.verticalCenter
                        color: card.tones.late
                    }
                }
            }
        }
    }
}
