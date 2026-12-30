import QtQuick
import "poul"

// What PoulPlan exports for its widgets (widget.json, written by
// lib/features/widgets/widget_exporter.dart), and how to call the app.
Item {
    id: plan

    property string launchCommand
    property var snapshot: null
    property date now: new Date()
    readonly property string today: dayKey(now)
    readonly property int nowMinute: now.getHours() * 60 + now.getMinutes()
    readonly property var locale: Qt.locale("fr_FR")
    readonly property string readCommand:
        "cat \"$HOME/.local/share/org.poulapp.poulplan/widget.json\" 2>/dev/null"
        + " || cat \"$HOME/.var/app/org.poulapp.poulplan/data/org.poulapp.poulplan/widget.json\""

    Runner {
        id: runner
        onFinished: (command, output) => {
            if (command === plan.readCommand) plan.load(output);
        }
    }

    // Every minute: picks up the changes, goes to the next day at midnight,
    // moves the « now » line and what is finished.
    Timer {
        interval: 60000
        running: true
        repeat: true
        triggeredOnStart: true
        onTriggered: {
            plan.now = new Date();
            runner.run(plan.readCommand);
        }
    }

    function load(text) {
        try {
            snapshot = JSON.parse(text);
        } catch (error) {
            snapshot = null;
        }
    }

    function dayKey(date) {
        const pad = n => (n < 10 ? "0" : "") + n;
        return date.getFullYear() + "-" + pad(date.getMonth() + 1) + "-" + pad(date.getDate());
    }

    function capitalised(text) {
        return text.charAt(0).toUpperCase() + text.slice(1);
    }

    // « Aujourd'hui », « Demain » or « Mar. 5 nov. ».
    function dayLabel(key) {
        if (key === today) return "Aujourd'hui";
        const next = new Date(now.getFullYear(), now.getMonth(), now.getDate() + 1);
        if (key === dayKey(next)) return "Demain";
        const parts = key.split("-");
        return capitalised(locale.toString(new Date(parts[0], parts[1] - 1, parts[2]), "ddd d MMM"));
    }

    // Times of an entry, or what is said in their place (« Midi », a task).
    function times(entry, separator) {
        return entry.label || [entry.time, entry.endTime].filter(t => t).join(separator);
    }

    function finished(entry) {
        return !entry.allDay && entry.end <= now.getTime();
    }

    // Not over yet: the file may be a few hours old. An all-day event ends at
    // midnight UTC of the day after its last one.
    function upcoming(limit) {
        const list = snapshot && snapshot.upcoming ? snapshot.upcoming : [];
        return list.filter(e => e.allDay
            ? e.localDay >= today || new Date(e.end).toISOString().slice(0, 10) > today
            : e.end > now.getTime()).slice(0, limit);
    }

    // Asks the running app over D-Bus (it stays in the background); starts it
    // when it is not running.
    function action(name, args) {
        const dbus = "gdbus call --session --dest org.poulapp.poulplan"
            + " --object-path /org/poulapp/poulplan --method org.gtk.Actions.Activate"
            + " widget-action \"[<'" + name + "'>]\" \"{}\"";
        const launch = launchCommand
            ? launchCommand + args
            : "{ test -x \"$HOME/.local/bin/poulplan\" && \"$HOME/.local/bin/poulplan\"" + args
                + "; } || flatpak run org.poulapp.poulplan" + args;
        runner.run(dbus + " >/dev/null 2>&1 || " + launch);
    }

    function open(entry) {
        // The id goes through a shell: nothing but plain characters.
        if (entry && entry.openable && /^[\w.:@+-]+$/.test(entry.id)) {
            action("event/" + entry.id, " --open-event=" + entry.id);
        } else {
            action("open", "");
        }
    }

    function create() {
        action("new", " --new-event");
    }
}
