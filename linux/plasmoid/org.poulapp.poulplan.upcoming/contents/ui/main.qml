import QtQuick
import QtQuick.Layouts
import org.kde.plasma.core as PlasmaCore
import org.kde.plasma.plasmoid

import "poul"

// « À venir »: the next events, tasks and meals of PoulPlan.
PlasmoidItem {
    id: root

    readonly property var entries: plan.upcoming(Plasmoid.configuration.maxEvents || 10)

    Plasmoid.icon: "org.poulapp.poulplan"
    Plasmoid.backgroundHints: PlasmaCore.Types.NoBackground
    toolTipMainText: "PoulPlan — À venir"
    toolTipSubText: entries.length > 0
        ? entries[0].title + " — " + whenText(entries[0]) : "Aucun événement à venir"

    function whenText(entry) {
        return plan.dayLabel(entry.localDay) + " · " + (entry.label || entry.time || "Journée");
    }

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
        app: "plan"
        suffix: "Plan"
        subtitle: "À venir"
        addLabel: "Nouvel événement"
        openLabel: "Ouvrir PoulPlan"
        dark: PoulTheme.dark
        onAddClicked: plan.create()
        onOpenClicked: plan.open(null)

        Layout.minimumWidth: 240 * unit
        Layout.preferredWidth: 340 * unit
        Layout.minimumHeight: 130 * unit
        Layout.preferredHeight: (74 + Math.max(1, Math.min(8, root.entries.length)) * 52) * unit
        Layout.maximumHeight: 1000 * unit

        PoulText {
            anchors.centerIn: parent
            visible: root.entries.length === 0
            text: "Aucun événement à venir"
            color: card.tones.dim
            size: 14 * card.unit
            weight: 650
        }

        PoulScrollBar {
            list: list
            tones: card.tones
            unit: card.unit
        }
        ListView {
            id: list
            anchors.fill: parent
            clip: true
            spacing: 6 * card.unit
            boundsBehavior: Flickable.StopAtBounds
            model: root.entries
            delegate: EventBox {
                id: row
                required property var modelData
                tones: card.tones
                unit: card.unit
                tint: card.tones.solid(modelData.color)
                width: ListView.view.width
                height: 46 * card.unit
                onClicked: plan.open(modelData)
                Column {
                    anchors.verticalCenter: parent.verticalCenter
                    x: 11 * card.unit
                    width: parent.width - (source.visible ? 48 : 20) * card.unit
                    PoulText {
                        width: parent.width
                        text: row.modelData.title
                        color: card.tones.text
                        size: 14 * card.unit
                        weight: 750
                    }
                    PoulText {
                        width: parent.width
                        text: root.whenText(row.modelData)
                            + (row.modelData.location ? " · " + row.modelData.location : "")
                        color: card.tones.text
                        size: 12 * card.unit
                        weight: 550
                    }
                }
                PoulpeImage {
                    id: source
                    app: row.modelData.from || ""
                    anchors.right: parent.right
                    anchors.rightMargin: 9 * card.unit
                    anchors.verticalCenter: parent.verticalCenter
                    width: 26 * card.unit
                }
            }
        }
    }
}
