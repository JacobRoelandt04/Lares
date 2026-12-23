pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Shapes

import "../../common/components"
import "../../common/theme"
import "../data/LtopLayout.js" as L

// =============================================================================
// LtopGraph.qml -- a history graph. `values` oldest first (null: no figure, drawn as 0), scaled to `max` (0: the largest
// value shown, btop's auto scale for net and I/O). `symbol` (ltop.jsonc `graphSymbol`): "smooth" a filled area under its
// edge with the low -> high gradient, "dots" a dot grid (btop's braille), "blocks" one bar per column. `invert` hangs
// it from the top (btop's lower half of a mirrored graph). The newest sample is at the right edge; `span` samples fill
// the width (a wheel over a box zooms it: LtopPopup), older ones are cut; dots and blocks keep the span's SCALE instead
// (LtopLayout.dotScale: whole samples a column), so their width shows more or less of the same columns. A caller asks the
// history for LtopLayout.seriesSpan(span, symbol), never for its width in pixels, or a graph narrower than its span would
// stop part-way across.
// Fill and line are on the geometry renderer: a polyline has no curves to join (the curve-vs-line rule does not
// apply), the curve renderer resolves overlapping fills in polish (~25x the cost), and round 1's graphs, drawn by it,
// stopped part-way across on the user's desktop while offscreen they drew whole (the history was whole: 1800 samples).
// No Behavior: a graph moves by its data, once a beat.
// =============================================================================
Item {
    id: g

    property var values: []
    property real max: 100
    property int span: 120
    property string symbol: "smooth"
    property bool invert: false
    property color low: Theme.ok
    property color mid: Theme.warn
    property color high: Theme.error
    property real fillAlpha: 0.55
    property real dotPitch: 2.5
    property real lineWidth: 1.5

    // the auto scale is the largest value SHOWN (dots may be handed more history than they show)
    readonly property real _max: {
        if (g.max > 0)
            return g.max;
        let m = 1;
        const t = g._tail;
        for (let i = 0; i < t.length; i++)
            if (t[i] > m)
                m = t[i];
        return m;
    }
    // `hideFlat`: a graph whose whole visible history is 0 (or no figure) fades out, and back in at the first figure over 0
    // (round 3: the vram graphs, all zeros for most of a day). Presence, so it fades (160 ms); the figures never do.
    property bool hideFlat: false
    readonly property bool _inked: {
        if (!g.hideFlat)
            return true;
        const t = g._tail;
        for (let i = 0; i < t.length; i++)
            if (t[i] > 0)
                return true;
        return false;
    }
    opacity: g._inked ? 1 : 0
    Behavior on opacity {
        NumberAnimation {
            duration: 160
        }
    }
    readonly property bool _dotted: g.symbol === "dots" || g.symbol === "blocks"
    // how many of the newest samples are drawn: the span, or what the dots' columns hold at the span's scale (whole groups:
    // the oldest column's group, pinned to `seq`, may be part-way)
    readonly property int shown: {
        if (!g._dotted)
            return g.span;
        const gr = g._grid;
        return Math.ceil(gr.cols / gr.per) * gr.group + gr.group;
    }
    readonly property var _tail: g.values.length > g.shown ? g.values.slice(g.values.length - g.shown) : g.values
    function _v(i: int): real {
        const v = g._tail[i];
        return v === null || v === undefined || isNaN(v) ? 0 : Math.max(0, Math.min(1, v / g._max));
    }
    // x of sample i: the newest at the right edge, `span` samples across the width.
    function _x(i: int): real {
        const n = g._tail.length;
        return g.width - (n - 1 - i) * g.width / Math.max(1, g.span - 1);
    }
    function _y(v: real): real {
        return g.invert ? v * g.height : g.height - v * g.height;
    }
    // One counted loop over locals, no call per point (QV4 charges a call ~60 ns and a property read more: _x / _v / _y
    // per point were a quarter of a drag's JS, round 2's profile). Same numbers as _x(i), _y(_v(i)).
    readonly property var _pts: {
        const t = g._tail;
        const n = t.length;
        const w = g.width;
        const h = g.height;
        const mx = g._max;
        const inv = g.invert;
        const step = w / Math.max(1, g.span - 1);
        const out = new Array(n);
        for (let i = 0; i < n; i++) {
            const raw = t[i];
            const v = raw === null || raw === undefined || isNaN(raw) ? 0 : Math.max(0, Math.min(1, raw / mx));
            out[i] = Qt.point(w - (n - 1 - i) * step, inv ? v * h : h - v * h);
        }
        return out;
    }
    readonly property var _area: {
        if (g._pts.length < 2)
            return [];
        const base = g.invert ? 0 : g.height;
        return [Qt.point(g._pts[0].x, base)].concat(g._pts, [Qt.point(g.width, base)]);
    }

    Shape {
        anchors.fill: parent
        visible: g.symbol === "smooth" && g._pts.length > 1
        preferredRendererType: Shape.GeometryRenderer
        ShapePath {
            strokeWidth: 0
            strokeColor: "transparent"
            fillGradient: LinearGradient {
                x1: 0
                y1: g.invert ? g.height : 0
                x2: 0
                y2: g.invert ? 0 : g.height
                GradientStop {
                    position: 0
                    color: Qt.rgba(g.high.r, g.high.g, g.high.b, g.fillAlpha)
                }
                GradientStop {
                    position: 0.5
                    color: Qt.rgba(g.mid.r, g.mid.g, g.mid.b, g.fillAlpha * 0.8)
                }
                GradientStop {
                    position: 1
                    color: Qt.rgba(g.low.r, g.low.g, g.low.b, g.fillAlpha * 0.5)
                }
            }
            PathPolyline {
                path: g._area
            }
        }
    }
    Shape {
        anchors.fill: parent
        visible: g.symbol === "smooth" && g._pts.length > 1 && g.lineWidth > 0
        preferredRendererType: Shape.GeometryRenderer
        ShapePath {
            strokeWidth: g.lineWidth
            strokeColor: g.low
            fillColor: "transparent"
            joinStyle: ShapePath.RoundJoin
            PathPolyline {
                path: g._pts
            }
        }
    }

    // ---- dots / blocks (btop's braille and block graphs) -------------------------------------------------------------
    // THE GRID IS THE SAMPLES' (round 3, feedback/ltop.md "Dots and blocks view"): the pitch is whole DEVICE pixels, and the
    // columns are mapped to samples by whole numbers only -- `per` columns a sample when the span is short, `group` samples
    // a column when it is long (every sample's chunk the same width: round 2 rounded `(cols - 1 - c) * (span - 1) / (cols -
    // 1)` and a chunk two dots wide came out three in places). Both come from the span alone (LtopLayout.dotScale, round 4):
    // round 3 took them from the span over the columns, and toggling the per-core graphs re-profiled the cpu graph. A group is pinned to the samples' absolute
    // count (`seq`), so a column's samples never change as new ones arrive (round 2's columns took a new sample each tick
    // and the net's profile changed shape every beat); its figure is the group's highest (a peak never averages away). A
    // sample that has a figure always shows at least one dot / the smallest block (btop's: a 0 is a dot on the line; a
    // mirrored graph's two halves each show theirs). `flat`: one colour, the graph's `low` (net's download / upload).
    property int seq: 0
    property bool flat: false
    property bool minimum: true
    readonly property var _grid: {
        const rs = canvasLoader.item ? (canvasLoader.item as ScaledCanvas).renderScale : 1;
        const p = Math.max(2, Math.round(g.dotPitch * rs)) / rs;
        const cols = Math.max(1, Math.floor(g.width / p));
        const d = L.dotScale(g.span);
        return { p: p, cols: cols, per: d.per, group: d.group, rs: rs };
    }
    // The figures a column shows, newest column (the right edge) first: [{ v (0..1), has }], one entry per column.
    function _columns(): var {
        const gr = g._grid;
        const vals = g.values;
        const n = vals.length;
        const out = [];
        const mx = g._max;
        const val = i => {
            const raw = vals[i];
            return raw === null || raw === undefined || isNaN(raw) ? -1 : Math.max(0, Math.min(1, raw / mx));
        };
        if (gr.group === 1) {
            for (let c = 0; c < gr.cols; c++) {
                const i = n - 1 - Math.floor(c / gr.per);
                out.push(i < 0 ? -1 : val(i));
            }
            return out;
        }
        // groups pinned to the absolute count: the newest sample is number `seq`, its group starts at seq - seq % group
        const sq = Math.max(n - 1, g.seq);
        let hi = n - 1;
        let lo = n - 1 - (sq % gr.group);
        for (let c = 0; c < gr.cols && hi >= 0; c++) {
            let best = -1;
            for (let i = Math.max(0, lo); i <= hi; i++)
                best = Math.max(best, val(i));
            out.push(best);
            hi = lo - 1;
            lo = hi - gr.group + 1;
        }
        return out;
    }
    Loader {
        id: canvasLoader
        anchors.fill: parent
        active: g.symbol === "dots" || g.symbol === "blocks"
        sourceComponent: ScaledCanvas {
            antialiasing: true
            onDraw: (ctx, w, h) => {
                const gr = g._grid;
                const p = gr.p;
                const rows = Math.max(1, Math.floor(h / p));
                const cols = g._columns();
                // the right edge on a whole device pixel, every column a whole number of them
                const right = Math.floor(w * gr.rs) / gr.rs;
                const top = g.invert ? 0 : h - rows * p;
                for (let c = 0; c < cols.length; c++) {
                    const v = cols[c];
                    if (v < 0)
                        continue;
                    let filled = Math.round(v * rows);
                    if (g.minimum)
                        filled = Math.max(1, filled);
                    if (filled <= 0)
                        continue;
                    const x = right - (c + 1) * p;
                    if (g.symbol === "blocks") {
                        const bh = filled * p;
                        ctx.fillStyle = g.flat ? g.low : v > 0.66 ? g.high : v > 0.33 ? g.mid : g.low;
                        ctx.globalAlpha = 0.75;
                        ctx.fillRect(x, g.invert ? 0 : h - bh, p - 1 / gr.rs, bh);
                        continue;
                    }
                    ctx.globalAlpha = 0.85;
                    for (let r = 0; r < filled; r++) {
                        const t = r / Math.max(1, rows - 1);
                        ctx.fillStyle = g.flat ? g.low : t > 0.66 ? g.high : t > 0.33 ? g.mid : g.low;
                        const y = g.invert ? top + r * p : h - (r + 1) * p;
                        ctx.beginPath();
                        ctx.arc(x + p / 2, y + p / 2, p * 0.34, 0, 2 * Math.PI);
                        ctx.fill();
                    }
                }
            }
        }
    }
    on_TailChanged: if (canvasLoader.item) (canvasLoader.item as ScaledCanvas).requestPaint()
    onSymbolChanged: if (canvasLoader.item) (canvasLoader.item as ScaledCanvas).requestPaint()
}
