.pragma library
// Port of layoutTimedEvents (lib/domain/calendar/day_layout.dart): the KDE
// « Journée » widget places events exactly like the app's day view. Checked
// against the app's reference cases (linux/plasmoid/layout_test.mjs).
// Times are read in the system's local time (the widget runs on the desktop).

var MINUTES_PER_DAY = 24 * 60;

function dayKey(date) {
    function two(n) { return (n < 10 ? "0" : "") + n; }
    return date.getFullYear() + "-" + two(date.getMonth() + 1) + "-" + two(date.getDate());
}

// events: [{id, start, end, travel?}] (epoch ms, travel in minutes); day: "yyyy-MM-dd".
// Returns [{id, start, end, blockStart, blockEnd, column, columns}] in
// wall-clock minutes; the block includes the travel time.
function layoutDay(events, day, minMinutes) {
    if (minMinutes === undefined) minMinutes = 15;
    var items = [];
    for (var i = 0; i < events.length; i++) {
        var e = events[i];
        var localStart = new Date(e.start);
        var localEnd = new Date(e.end);
        var firstDay = dayKey(localStart);
        // An event ending at midnight stays on its own day.
        var lastDay = dayKey(new Date(e.end > e.start ? e.end - 1 : e.start));
        if (day < firstDay || day > lastDay) continue;
        var start = firstDay === day ? localStart.getHours() * 60 + localStart.getMinutes() : 0;
        var end = dayKey(localEnd) === day
            ? localEnd.getHours() * 60 + localEnd.getMinutes()
            : MINUTES_PER_DAY;
        end = Math.max(end, start);
        if (end - start < minMinutes) {
            end = Math.min(start + minMinutes, MINUTES_PER_DAY);
            start = Math.min(start, end - minMinutes);
        }
        // No trip on the side where the event continues on another day.
        var travel = e.travel || 0;
        items.push({ id: e.id, entry: e, start: start, end: end,
                     blockStart: firstDay === day ? Math.max(0, start - travel) : start,
                     blockEnd: dayKey(localEnd) === day
                         ? Math.min(MINUTES_PER_DAY, end + travel) : end });
    }
    items.sort(function (a, b) {
        return a.blockStart - b.blockStart || b.blockEnd - a.blockEnd || (a.id < b.id ? -1 : a.id > b.id ? 1 : 0);
    });

    var result = [];
    var cluster = [];
    var columnEnds = [];
    var clusterEnd = -1;
    function flush() {
        for (var k = 0; k < cluster.length; k++) {
            var c = cluster[k];
            result.push({ id: c.item.id, entry: c.item.entry, start: c.item.start,
                          end: c.item.end, blockStart: c.item.blockStart,
                          blockEnd: c.item.blockEnd, column: c.column, columns: columnEnds.length });
        }
        cluster = [];
        columnEnds = [];
    }
    for (var j = 0; j < items.length; j++) {
        var item = items[j];
        if (item.blockStart >= clusterEnd) flush();
        var column = -1;
        for (var n = 0; n < columnEnds.length; n++) {
            if (columnEnds[n] <= item.blockStart) { column = n; break; }
        }
        if (column === -1) {
            column = columnEnds.length;
            columnEnds.push(item.blockEnd);
        } else {
            columnEnds[column] = item.blockEnd;
        }
        cluster.push({ item: item, column: column });
        clusterEnd = Math.max(clusterEnd, item.blockEnd);
    }
    flush();
    return result;
}
