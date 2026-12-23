pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Shapes

import "../../common/components"
import "../../common/theme"
import "../data/WatchFold.js" as Fold

// =============================================================================
// WatchStrip.qml -- one layer of the network watch: its name and live figures (p50, p95, loss in fixed slots, so nothing jitters), and
// a carved strip with the layer's run as a band: ok / slow / fail runs left to right over the watch's time span. The band is ONE Shape
// (`Shape.GeometryRenderer`, straight fills) of three paths, rebuilt only when the watch's serial moves; it stands 3 px inside the carve
// so the box keeps its inset shadow. Theme tokens only; nothing eases a colour.
//
//   watch   the service's `watch` fact          layerId   "link" | "gateway" | "rdns" | "pdns" | "net"          label   the layer's name
// =============================================================================
Item {
    id: strip

    property PanelStyle look: null
    property var watch: null
    property string layerId: "net"
    property string label: ""
    // the link layer's figure is a signal in dBm (negative), the others milliseconds
    readonly property bool _isLink: strip.layerId === "link"

    objectName: "watchStrip_" + strip.layerId
    // what the band holds: a probe asks whether a run of each state was drawn
    readonly property bool inkOk: strip._paths.ok !== ""
    readonly property bool inkFail: strip._paths.fail !== ""
    readonly property var _ly: strip.watch && strip.watch.layers ? strip.watch.layers[strip.layerId] : null
    readonly property real _dpr: dev.value
    readonly property real _boxH: 18
    readonly property real _inset: 3
    readonly property real _bandW: Math.max(1, strip.width - 2 * strip._inset)
    readonly property real _bandH: strip._boxH - 2 * strip._inset

    function _ms(v: var): string {
        return v === null || v === undefined ? "–" : strip._isLink ? Math.round(v) + " dBm" : (v < 10 ? (Math.round(v * 10) / 10) : Math.round(v)) + " ms";
    }
    function _loss(): string {
        return strip._ly && strip._ly.n > 0 ? (strip._ly.lossPct < 10 ? strip._ly.lossPct.toFixed(1) : Math.round(strip._ly.lossPct)) + " %" : "–";
    }

    DeviceScale { id: dev }

    implicitHeight: figures.height + 4 + strip._boxH
    width: parent ? parent.width : 0

    Item {
        id: figures
        width: parent.width
        height: Math.ceil(nameText.implicitHeight)
        PText {
            id: nameText
            look: strip.look
            text: strip.label
        }
        // fixed slots from the right: loss, p95, p50 (right-aligned figures, so a changing figure never moves its neighbour)
        PText {
            id: lossText
            look: strip.look
            small: true
            tone: strip._ly && strip._ly.fail > 0 ? 4 : 1
            width: 52
            x: parent.width - width
            horizontalAlignment: Text.AlignRight
            text: strip._loss()
        }
        PText {
            id: p95Text
            look: strip.look
            small: true
            tone: 1
            width: 66
            x: lossText.x - width
            horizontalAlignment: Text.AlignRight
            text: strip._isLink ? "" : "p95 " + strip._ms(strip._ly ? strip._ly.p95 : null)
        }
        PText {
            look: strip.look
            small: true
            tone: 1
            width: strip._isLink ? 66 : 66
            x: p95Text.x - width
            horizontalAlignment: Text.AlignRight
            text: (strip._isLink ? "now " : "p50 ") + strip._ms(strip._isLink ? (strip._ly && strip._ly.last ? strip._ly.last.v : null) : (strip._ly ? strip._ly.p50 : null))
        }
    }

    ShadowBox {
        y: figures.height + 4
        width: parent.width
        height: strip._boxH
        baseRadius: 4
        surfaceColor: Theme.listBox
        backgroundColor: Theme.headerBox
        bevelColor: Theme.bevel
        shadowColor: Theme.border
        bevelWidth: 1
        shadowWidth: 2
        shadowFalloff: 1
    }

    // the band: x = (ms - from) / span * width, whole device pixels; a run is at least a device pixel wide
    readonly property var _paths: {
        const w = strip.watch;
        if (!w || !strip._ly || !w.serial && w.serial !== 0)
            return { ok: "", slow: "", fail: "" };
        const b = Fold.bands(strip._ly.runs, w.spanStartMs, w.spanEndMs, strip._bandW, strip._bandH, 1 / strip._dpr);
        return b;
    }
    Shape {
        objectName: "watchBand_" + strip.layerId
        x: strip._inset
        y: figures.height + 4 + strip._inset
        width: strip._bandW
        height: strip._bandH
        preferredRendererType: Shape.GeometryRenderer
        ShapePath {
            fillColor: Theme.ok
            strokeWidth: -1
            PathSvg { path: strip._paths.ok }
        }
        ShapePath {
            fillColor: Theme.warn
            strokeWidth: -1
            PathSvg { path: strip._paths.slow }
        }
        ShapePath {
            fillColor: Theme.error
            strokeWidth: -1
            PathSvg { path: strip._paths.fail }
        }
    }
}
