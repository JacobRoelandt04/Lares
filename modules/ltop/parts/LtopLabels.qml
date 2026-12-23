pragma ComponentBehavior: Bound

import QtQuick

import "../../common/theme"
import "../../common/components/Mix.js" as Mix
import "../data/LtopLayout.js" as L

// =============================================================================
// LtopLabels.qml -- the labels on one border of a box (btop's: "¹cpu", "ᶠilter", "‹ cpu lazy ›", "BAT▲ 74% ■■■ 12.4W",
// "- 1000ms +"). The fit (LtopLayout.fitLabels) decides which labels stay and where: what does not fit drops by
// priority, so no two ever overlap; a resize moves the right group by arithmetic and re-reads the labels only when the
// fit's key changes (a delegate per label, never rebuilt per pixel). A key letter is the accent, a label that is
// switched on is bold, one that is off is muted; a part with an action is a click target (btop's mouse).
//
//   specs    boxLabels(...).top / .foot     host   { dyn(id) -> text, meter(id) -> 0..1, act(name) }
//   metrics  the popup's { cw, lh, tw, tt }  ground the colour the notches stand on (the border's outside)
// =============================================================================
Item {
    id: ls

    property var specs: []
    property var metrics: null
    property var host: null
    property color ground: Theme.surface
    height: L.NOTCH.h

    readonly property var fit: ls.metrics && ls.width > 0 ? L.fitLabels(ls.specs, ls.width, ls.metrics) : []
    readonly property string fitKey: L.labelKey(ls.fit)
    property var shown: []
    onFitKeyChanged: ls.shown = ls.fit
    Component.onCompleted: ls.shown = ls.fit

    Repeater {
        model: ls.shown.length
        delegate: Rectangle {
            id: notch
            required property int index
            readonly property var l: ls.shown[notch.index] || ({ parts: [], w: 0, side: "l", x: 0 })
            readonly property real center: Math.round((ls.width - notch.l.w) / 2)
            x: notch.l.side === "r" ? ls.width - notch.l.xr - notch.l.w
             : notch.l.side === "c" ? Math.max(notch.l.lo, Math.min(ls.width - notch.l.ro - notch.l.w, notch.center))
             : notch.l.x
            width: notch.l.w
            height: ls.height
            radius: 7
            color: ls.ground

            Repeater {
                model: notch.l.parts.length
                delegate: Item {
                    id: part
                    required property int index
                    readonly property var p: notch.l.parts[part.index] || ({ w: 0, x: 0 })
                    property real hover: 0
                    x: part.p.x
                    width: part.p.w
                    height: ls.height
                    Behavior on hover {
                        NumberAnimation {
                            duration: 160
                        }
                    }

                    LtopMeter {
                        visible: !!part.p.meter
                        anchors.verticalCenter: parent.verticalCenter
                        width: part.width - 4
                        x: 2
                        height: 7
                        ground: ls.ground
                        value: part.p.meter && ls.host ? ls.host.meter(part.p.id) : 0
                        low: Theme.error
                        mid: Theme.warn
                        high: Theme.ok
                    }
                    Text {
                        visible: !part.p.meter
                        width: part.width
                        y: part.p.sup ? 1 : Math.round((ls.height - implicitHeight) / 2)
                        text: part.p.id && ls.host ? ls.host.dyn(part.p.id) : (part.p.t || "")
                        font.family: part.p.title ? "Audiowide" : "Inter"
                        font.pixelSize: part.p.sup ? 8 : 11
                        font.bold: (notch.l.on === true || part.p.key === true) && !part.p.title
                        font.features: { "tnum": 1 }
                        elide: part.p.elide !== undefined ? Text.ElideRight : Text.ElideNone
                        horizontalAlignment: part.p.align === "r" ? Text.AlignRight : part.p.align === "c" ? Text.AlignHCenter : Text.AlignLeft
                        color: Mix.c(part.p.key || part.p.sup ? Theme.accent : notch.l.on === false ? Theme.textMuted : Theme.textPrimary, Theme.accent, part.hover)
                    }
                    MouseArea {
                        anchors.fill: parent
                        enabled: !!part.p.act
                        hoverEnabled: !!part.p.act
                        cursorShape: part.p.act ? Qt.PointingHandCursor : undefined
                        onContainsMouseChanged: part.hover = containsMouse ? 1 : 0
                        onClicked: if (ls.host && part.p.act) ls.host.act(part.p.act)
                    }
                }
            }
        }
    }
}
