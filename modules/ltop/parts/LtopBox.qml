pragma ComponentBehavior: Bound

import QtQuick

import "../../common/components"
import "../../common/theme"
import "../../common/components/Mix.js" as Mix
import "../data/LtopLayout.js" as L

// =============================================================================
// LtopBox.qml -- one of ltop's boxes: a carved ShadowBox whose inset shadow carries the box's hue (btop's coloured box
// lines, subtle: the hue mixed into the border's shade, `hueShare`), with btop's labels on its top border (and on its
// foot for the process list): the title ("¹cpu") and the box's switches, fitted so none ever overlaps (LtopLabels).
// Children go in the content (`body`): the rectangle inside the chrome (LtopLayout.CH), where the box's plan lives.
//
//   labels   LtopLayout.boxLabels(name, state): { top, foot }     host   what the labels read and click (the popup)
//   hue      the box's colour (cpu ok, mem warn, net flatpak, proc error, gpu multilib, disks aur, sensors/npu accent)
// =============================================================================
Item {
    id: b

    property var labels: ({ top: [] })
    property var host: null
    property var metrics: null
    property color hue: Theme.accent
    property real hueShare: 0.4
    readonly property bool footed: !!b.labels.foot
    default property alias body: inner.data
    // The content's size (what the box's plan was made for).
    readonly property real contentWidth: inner.width
    readonly property real contentHeight: inner.height

    ShadowBox {
        id: box
        x: 0
        y: Math.round(L.NOTCH.h / 2)
        width: b.width
        height: b.height - y - (b.footed ? Math.round(L.NOTCH.h / 2) : 0)
        baseRadius: 10
        surfaceColor: Theme.surface
        backgroundColor: Theme.listBox
        shadowColor: Mix.c(Theme.border, b.hue, b.hueShare)
        bevelColor: Theme.bevel
        bevelWidth: 1
        shadowWidth: 3
    }
    Item {
        id: inner
        x: L.CH.side
        y: L.CH.top
        width: b.width - 2 * L.CH.side
        height: b.height - L.CH.top - L.CH.bottom - (b.footed ? L.CH.foot : 0)
    }
    LtopLabels {
        x: L.NOTCH.inset
        y: 0
        width: b.width - 2 * L.NOTCH.inset
        specs: b.labels.top || []
        metrics: b.metrics
        host: b.host
        ground: Theme.surface
    }
    LtopLabels {
        visible: b.footed
        x: L.NOTCH.inset
        y: b.height - L.NOTCH.h
        width: b.width - 2 * L.NOTCH.inset
        specs: b.labels.foot || []
        metrics: b.metrics
        host: b.host
        ground: Theme.surface
    }
}
