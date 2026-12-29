import QtQuick
import QtQuick.Layouts
import org.kde.plasma.plasmoid
import org.kde.plasma.components as PlasmaComponents
import org.kde.plasma.extras as PlasmaExtras
import org.kde.plasma.plasma5support as P5Support
import org.kde.kirigami as Kirigami

import "../code/layout.js" as DayLayout

// « Journée »: every event of today (finished ones dimmed), from the
// snapshot exported by Poulplan (widget.json, agenda of the coming week).
PlasmoidItem {
    id: root

    property var snapshot: null
    property var entries: []
    property string todayKey: ""
    readonly property string readCommand:
        "cat \"$HOME/.local/share/org.poulapp.poulplan/widget.json\" 2>/dev/null"
        + " || cat \"$HOME/.var/app/org.poulapp.poulplan/data/org.poulapp.poulplan/widget.json\""

    Plasmoid.icon: "view-calendar-day"
    toolTipMainText: "Poulplan — Journée"
    toolTipSubText: entries.length > 0
        ? entries.length + (entries.length > 1 ? " événements aujourd'hui" : " événement aujourd'hui")
        : "Rien de prévu aujourd'hui"

    P5Support.DataSource {
        id: executable
        engine: "executable"
        connectedSources: []
        onNewData: (source, data) => {
            if (source === root.readCommand) root.load(data["stdout"]);
            disconnectSource(source);
        }
        function run(command) {
            connectSource(command);
        }
    }

    // Re-read every minute: picks up changes and moves to the next day at
    // midnight, and refreshes the « finished » state.
    Timer {
        interval: 60000
        running: true
        repeat: true
        triggeredOnStart: true
        onTriggered: executable.run(root.readCommand)
    }

    function dayKey(date) {
        const pad = n => (n < 10 ? "0" : "") + n;
        return date.getFullYear() + "-" + pad(date.getMonth() + 1) + "-" + pad(date.getDate());
    }

    function load(text) {
        try {
            snapshot = JSON.parse(text);
        } catch (error) {
            snapshot = null;
        }
        todayKey = dayKey(new Date());
        const agenda = snapshot && snapshot.agenda ? snapshot.agenda : {};
        // The whole day: the time line scrolls.
        entries = agenda[todayKey] || [];
    }

    function finished(entry) {
        return !entry.allDay && entry.end <= Date.now();
    }

    function timeText(entry) {
        return entry.allDay ? "Journée" : entry.time + " – " + (entry.endTime || "");
    }

    // Asks the running Poulplan (it stays in the background) over D-Bus;
    // starts it with the configured command when it is not running.
    function action(name, args) {
        const dbus = "gdbus call --session --dest org.poulapp.poulplan"
            + " --object-path /org/poulapp/poulplan --method org.gtk.Actions.Activate"
            + " widget-action \"[<'" + name + "'>]\" \"{}\"";
        const command = Plasmoid.configuration.launchCommand;
        const launch = command
            ? command + args
            : "{ test -x \"$HOME/.local/bin/poulplan\" && \"$HOME/.local/bin/poulplan\"" + args
                + "; } || flatpak run org.poulapp.poulplan" + args;
        executable.run(dbus + " >/dev/null 2>&1 || " + launch);
    }

    function open(entry) {
        if (entry && entry.openable) {
            action("event/" + entry.id, " --open-event=" + entry.id);
        } else {
            action("open", "");
        }
    }

    function create() {
        action("new", " --new-event");
    }

    property int nowMinute: 0

    function minutes(time) {
        if (!time) return 0;
        const parts = time.split(":");
        return parseInt(parts[0]) * 60 + parseInt(parts[1]);
    }

    // Timed events with their column when they overlap.
    // Same placement as the app's day view (code/layout.js).
    function layoutTimed(list) {
        const items = DayLayout.layoutDay(list.filter(e => !e.allDay), todayKey);
        const travels = [];
        for (const i of items) {
            const trip = (start, end, over, before) => travels.push({ entry: i.entry, start: start, end: end,
                over: over, before: before, column: i.column, columns: i.columns });
            if (i.blockStart < i.start) trip(i.blockStart, i.start, i.entry.start, true);
            if (i.blockEnd > i.end) trip(i.end, i.blockEnd, i.entry.end + i.entry.travel * 60000, false);
        }
        return { items: items, travels: travels };
    }

    Timer {
        interval: 60000
        running: true
        repeat: true
        triggeredOnStart: true
        onTriggered: {
            const d = new Date();
            root.nowMinute = d.getHours() * 60 + d.getMinutes();
        }
    }

    compactRepresentation: Kirigami.Icon {
        source: "view-calendar-day"
        MouseArea {
            anchors.fill: parent
            onClicked: root.expanded = !root.expanded
        }
    }

    fullRepresentation: ColumnLayout {
        id: full
        readonly property real hourHeight: Kirigami.Units.gridUnit * 2.4
        readonly property real gutter: Kirigami.Units.gridUnit * 2.6
        readonly property var timed: root.layoutTimed(root.entries)
        readonly property var allDay: root.entries.filter(e => e.allDay)

        Layout.minimumWidth: Kirigami.Units.gridUnit * 16
        Layout.preferredWidth: Kirigami.Units.gridUnit * 22
        Layout.minimumHeight: Kirigami.Units.gridUnit * 16
        Layout.preferredHeight: Kirigami.Units.gridUnit * 28
        spacing: Kirigami.Units.smallSpacing
        clip: true

        RowLayout {
            Layout.fillWidth: true
            ColumnLayout {
                Layout.fillWidth: true
                spacing: 0
                PlasmaExtras.Heading {
                    level: 4
                    text: "Journée"
                    MouseArea {
                        anchors.fill: parent
                        onClicked: root.open(null)
                    }
                }
                PlasmaComponents.Label {
                    text: Qt.locale("fr_FR").toString(new Date(), "dddd d MMMM")
                    opacity: 0.7
                }
            }
            // Pushes the buttons to the top right corner.
            Item {
                Layout.fillWidth: true
            }
            PlasmaComponents.ToolButton {
                Layout.alignment: Qt.AlignRight | Qt.AlignTop
                icon.name: "org.poulapp.poulplan"
                text: "Ouvrir Poulplan"
                display: PlasmaComponents.AbstractButton.IconOnly
                PlasmaComponents.ToolTip.text: text
                PlasmaComponents.ToolTip.visible: hovered
                onClicked: root.open(null)
            }
            PlasmaComponents.ToolButton {
                Layout.alignment: Qt.AlignRight | Qt.AlignTop
                icon.name: "list-add"
                text: "Nouvel événement"
                display: PlasmaComponents.AbstractButton.IconOnly
                PlasmaComponents.ToolTip.text: text
                PlasmaComponents.ToolTip.visible: hovered
                onClicked: root.create()
            }
        }

        // All-day events.
        Flow {
            Layout.fillWidth: true
            spacing: Kirigami.Units.smallSpacing
            visible: full.allDay.length > 0
            Repeater {
                model: full.allDay
                delegate: Rectangle {
                    required property var modelData
                    width: Math.min(allDayLabel.implicitWidth + Kirigami.Units.largeSpacing * 2, full.width)
                    height: Kirigami.Units.gridUnit * 1.4
                    radius: 4
                    color: "#" + (modelData.color >>> 0).toString(16).padStart(8, "0").slice(2)
                    PlasmaComponents.Label {
                        id: allDayLabel
                        anchors.fill: parent
                        anchors.leftMargin: Kirigami.Units.smallSpacing
                        verticalAlignment: Text.AlignVCenter
                        text: modelData.title
                        color: "white"
                        elide: Text.ElideRight
                    }
                    MouseArea {
                        anchors.fill: parent
                        onClicked: root.open(modelData)
                    }
                }
            }
        }

        // Time line of the whole day, scrolled to the current time.
        PlasmaComponents.ScrollView {
            Layout.fillWidth: true
            Layout.fillHeight: true

            Flickable {
                id: flick
                clip: true
                contentWidth: width
                contentHeight: 24 * full.hourHeight
                // The « now » line in the middle; left alone for two minutes
                // after the user scrolls.
                property bool userScrolled: false
                function centerOnNow() {
                    if (moving || userScrolled || height <= 0) return;
                    const y = root.nowMinute / 60 * full.hourHeight - height / 2;
                    contentY = Math.max(0, Math.min(y, contentHeight - height));
                }
                Component.onCompleted: centerOnNow()
                onHeightChanged: centerOnNow()
                onMovementStarted: {
                    userScrolled = true;
                    release.restart();
                }
                Connections {
                    target: root
                    function onNowMinuteChanged() { flick.centerOnNow(); }
                }
                Timer {
                    id: release
                    interval: 120000
                    onTriggered: {
                        flick.userScrolled = false;
                        flick.centerOnNow();
                    }
                }

                Repeater {
                    model: 24
                    delegate: Item {
                        required property int index
                        y: index * full.hourHeight
                        width: flick.width
                        height: full.hourHeight
                        PlasmaComponents.Label {
                            text: (index < 10 ? "0" : "") + index + ":00"
                            opacity: 0.6
                            font.pointSize: Kirigami.Theme.smallFont.pointSize
                            y: -height / 2
                            visible: index > 0
                        }
                        Rectangle {
                            x: full.gutter
                            width: parent.width - full.gutter
                            height: 1
                            color: Kirigami.Theme.textColor
                            opacity: 0.15
                        }
                    }
                }

                // Travel time: the paler ends of the event's box, same bar and
                // no gap, one activity (EventStyle.travelTintAlpha in the app).
                Repeater {
                    model: full.timed.travels
                    delegate: Rectangle {
                        id: trip
                        required property var modelData
                        readonly property real columnWidth: (flick.width - full.gutter) / modelData.columns
                        readonly property color eventColor: "#" + (modelData.entry.color >>> 0).toString(16).padStart(8, "0").slice(2)
                        readonly property bool done: modelData.over <= Date.now()
                        x: full.gutter + modelData.column * columnWidth
                        y: modelData.start / 60 * full.hourHeight + (modelData.before ? 1 : 0)
                        width: columnWidth - 2
                        height: (modelData.end - modelData.start) / 60 * full.hourHeight - 1
                        topLeftRadius: modelData.before ? 6 : 0
                        topRightRadius: topLeftRadius
                        bottomLeftRadius: modelData.before ? 0 : 6
                        bottomRightRadius: bottomLeftRadius
                        clip: true
                        color: Qt.rgba(eventColor.r, eventColor.g, eventColor.b, done ? 0.06 : 0.11)
                        Rectangle {
                            width: 3
                            height: parent.height
                            color: trip.eventColor
                            opacity: trip.done ? 0.5 : 1
                        }
                        PlasmaComponents.Label {
                            anchors.fill: parent
                            anchors.leftMargin: 7
                            anchors.rightMargin: 3
                            // Too short: the block alone, never a cut line.
                            visible: trip.height >= Kirigami.Units.gridUnit * 0.6
                            text: "Trajet · " + trip.modelData.entry.travel + " min"
                            verticalAlignment: Text.AlignVCenter
                            elide: Text.ElideRight
                            opacity: trip.done ? 0.5 : 0.75
                            font.pointSize: Kirigami.Theme.smallFont.pointSize
                        }
                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.open(trip.modelData.entry)
                        }
                    }
                }

                Repeater {
                    model: full.timed.items
                    // Same look as the app (EventStyle): event colour at 25 %
                    // behind the text, full colour in the bar on the left.
                    delegate: Rectangle {
                        id: tile
                        required property var modelData
                        readonly property real columnWidth: (flick.width - full.gutter) / modelData.columns
                        readonly property color eventColor: "#" + (modelData.entry.color >>> 0).toString(16).padStart(8, "0").slice(2)
                        readonly property bool done: root.finished(modelData.entry)
                        // Lines of text that fit, never a cut one.
                        // At least one line (« title · start », smaller in a short
                        // box: a 20 min event is not as tall as a line).
                        readonly property int lines: Math.max(1, Math.floor((height - 4) / (Kirigami.Units.gridUnit * 0.95)))
                        readonly property bool tiny: height < Kirigami.Units.gridUnit * 1.1
                        x: full.gutter + modelData.column * columnWidth
                        // Travel time right above or below: no gap nor corner.
                        readonly property bool joinTop: modelData.blockStart < modelData.start
                        readonly property bool joinBottom: modelData.blockEnd > modelData.end
                        readonly property real slot: (modelData.end - modelData.start) / 60 * full.hourHeight
                            - (joinTop ? 0 : 1) - (joinBottom ? 0 : 1)
                        y: modelData.start / 60 * full.hourHeight + (joinTop ? 0 : 1)
                        width: columnWidth - 2
                        height: joinBottom ? slot : Math.max(Kirigami.Units.gridUnit * 0.8, slot)
                        topLeftRadius: joinTop ? 0 : 6
                        topRightRadius: topLeftRadius
                        bottomLeftRadius: joinBottom ? 0 : 6
                        bottomRightRadius: bottomLeftRadius
                        clip: true
                        color: Qt.rgba(eventColor.r, eventColor.g, eventColor.b, done ? 0.12 : 0.25)
                        Rectangle {
                            width: 3
                            height: parent.height
                            color: tile.eventColor
                            opacity: tile.done ? 0.5 : 1
                        }
                        ColumnLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 7
                            anchors.rightMargin: 3
                            anchors.topMargin: tile.tiny ? 0 : 1
                            spacing: 0
                            opacity: tile.done ? 0.6 : 1
                            PlasmaComponents.Label {
                                text: tile.lines === 1
                                    ? tile.modelData.entry.title + " · " + tile.modelData.entry.time
                                    : tile.modelData.entry.title
                                elide: Text.ElideRight
                                font.weight: Font.DemiBold
                                font.pointSize: tile.tiny ? Kirigami.Theme.smallFont.pointSize : Kirigami.Theme.defaultFont.pointSize
                                Layout.fillWidth: true
                            }
                            PlasmaComponents.Label {
                                visible: tile.lines >= 2
                                text: tile.modelData.entry.time + " – " + (tile.modelData.entry.endTime || "")
                                    + (tile.modelData.entry.location ? " · " + tile.modelData.entry.location : "")
                                opacity: 0.75
                                elide: Text.ElideRight
                                font.pointSize: Kirigami.Theme.smallFont.pointSize
                                Layout.fillWidth: true
                            }
                            Item { Layout.fillHeight: true }
                        }
                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.open(tile.modelData.entry)
                        }
                    }
                }

                // « Now » line.
                Rectangle {
                    x: full.gutter - 4
                    y: root.nowMinute / 60 * full.hourHeight - 1
                    width: flick.width - full.gutter + 4
                    height: 2
                    color: "#E53935"
                    Rectangle {
                        width: 8
                        height: 8
                        radius: 4
                        color: "#E53935"
                        anchors.verticalCenter: parent.verticalCenter
                        x: -4
                    }
                }
            }
        }
    }
}
