pragma ComponentBehavior: Bound

import QtQuick

import "../../common/components"
import "../../common/theme"

// =============================================================================
// LtopHelp.qml -- the keys (F1, ? or h; Escape or a click closes it): btop's, ltop's own (g apps, o options, the
// swipe), and the one rule btop does not have: no letter ever closes ltop.
// =============================================================================
Item {
    id: h

    signal dismissed

    readonly property var keys: [
        ["Esc", "close a dialog, the filter, the options or details, then ltop"],
        ["1 – 8", "boxes: cpu mem net proc gpu disks sensors npu"],
        ["p  P", "next / previous preset (or swipe sideways)"],
        ["+  -", "update interval (in the tree with a selection: open / close)"],
        ["↑ ↓ PgUp PgDn Home End", "select a process"],
        ["← →", "sort column (or click a header)"],
        ["r", "reverse the order"],
        ["f  /", "filter (! for a regular expression)"],
        ["Delete", "clear the filter"],
        ["e", "tree   (space: open / close a branch, E all)"],
        ["g", "apps: one row per app"],
        ["Enter", "details (a secondary popup)"],
        ["o  F2", "options: the table's columns, interval, graphs"],
        ["t  k  s", "terminate, kill, any signal"],
        ["u", "pause the list"],
        ["F", "follow the selected process"],
        ["c", "cpu per core"],
        ["%", "memory as bytes / percent"],
        ["i  d", "disks: i/o per device, disks on / off"],
        ["b  n  a  y  z", "interface prev / next, auto, sync scales, zero totals"],
        ["wheel", "over a graph: its time window"],
        ["click", "any word on a box's border does what its key does"]
    ]
    // As wide as its longest line (a key column of 150 and the words), never wider than the popup it stands in.
    property real maxWidth: 10000
    FontMetrics {
        id: fm
        font.family: "Inter"
        font.pixelSize: 11
        font.features: { "tnum": 1 }
    }
    function _need(): real {
        const f = fm.font;   // the dependency (FontMetrics' methods capture nothing)
        void f;
        let w = 0;
        for (let i = 0; i < h.keys.length; i++)
            w = Math.max(w, fm.advanceWidth(h.keys[i][1]));
        return 150 + Math.ceil(w) + 1 + 28;
    }
    readonly property real need: h._need()
    width: Math.min(h.need, h.maxWidth)
    height: Math.ceil(col.implicitHeight) + 28

    MouseArea {
        anchors.fill: parent
        onClicked: h.dismissed()
    }
    ShadowBox {
        anchors.fill: parent
        raised: true
        baseRadius: 14
        surfaceColor: Theme.listBox
        backgroundColor: Theme.surface
        shadowColor: Theme.shadowDeep
        bevelColor: Theme.bevel
        shadowWidth: 5
        bevelWidth: 1.5
    }
    Column {
        id: col
        x: 14
        y: 14
        width: h.width - 28
        spacing: 3
        LtopFig {
            big: true
            text: "ltop keys"
        }
        Repeater {
            model: h.keys.length
            delegate: Item {
                id: kr
                required property int index
                width: col.width
                height: 16
                LtopFig {
                    width: 150
                    color: Theme.accent
                    text: h.keys[kr.index][0]
                }
                LtopFig {
                    x: 150
                    width: kr.width - 150
                    text: h.keys[kr.index][1]
                }
            }
        }
    }
}
