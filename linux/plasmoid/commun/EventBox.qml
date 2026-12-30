import QtQuick
import "poul"

// An event as in the app: outline of its colour, pale inside. The travel time
// is the paler end of the same box.
Item {
    id: box
    required property Tones tones
    property real unit: 1
    property color tint
    property bool faint: false
    // Travel time above and below, in pixels.
    property real before: 0
    property real after: 0
    readonly property real corner: Math.min(9 * unit, height / 2)
    signal clicked()

    Rectangle {
        anchors.fill: parent
        radius: box.corner
        color: box.tones.background
    }
    Rectangle {
        anchors.fill: parent
        radius: box.corner
        color: box.tones.fade(box.tint, box.before + box.after > 0 ? (box.faint ? 0.04 : 0.08) : 0)
    }
    Rectangle {
        y: box.before
        width: parent.width
        height: parent.height - box.before - box.after
        topLeftRadius: box.before > 0 ? 0 : box.corner
        topRightRadius: topLeftRadius
        bottomLeftRadius: box.after > 0 ? 0 : box.corner
        bottomRightRadius: bottomLeftRadius
        color: box.tones.fade(box.tint, box.faint ? 0.1 : 0.2)
    }
    Rectangle {
        anchors.fill: parent
        radius: box.corner
        color: "transparent"
        border.width: 1.8 * box.unit
        border.color: box.tones.fade(box.tint, box.faint ? 0.45 : 1)
    }
    MouseArea {
        anchors.fill: parent
        cursorShape: Qt.PointingHandCursor
        onClicked: box.clicked()
    }
}
