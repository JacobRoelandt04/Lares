import QtQuick

import "../../common/theme"

// LtopFig.qml -- a figure or label in ltop's table type: Inter with tabular figures (the user's pick, 2026-12-15), so
// numbers never jitter in their slots. `big` is the box's headline figure in Audiowide.
Text {
    property bool big: false
    property bool muted: false
    font.family: big ? "Audiowide" : "Inter"
    font.pixelSize: big ? 15 : 11
    font.features: { "tnum": 1 }
    color: muted ? Theme.textMuted : Theme.textPrimary
    elide: Text.ElideRight
}
