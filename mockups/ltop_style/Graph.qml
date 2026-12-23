pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Shapes

import "../modules/common/theme"

// =============================================================================
// Graph.qml -- the STYLE mockups' history graph (a still: no clock). `symbol` is the future
// `graphSymbol` key: "smooth" (a filled curve with the low -> high gradient), "dots" (a dot grid,
// btop's braille as dots), "blocks" (one bar per sample). `invert` hangs it from the top (btop's
// upload graph under the download one). `engraved` draws the trace cut into the surface (the
// skeuomorphic chart recorder) instead of a fill.
// =============================================================================
Item {
    id: g

    property var values: []
    property string symbol: "smooth"
    property bool invert: false
    property bool engraved: false
    property color low: Theme.ok
    property color mid: Theme.warn
    property color high: Theme.error
    property real fillAlpha: 0.55
    property real dotPitch: 3

    readonly property int n: g.values.length
    function _x(i: int): real {
        return g.n < 2 ? 0 : i * g.width / (g.n - 1);
    }
    function _y(v: real): real {
        return g.invert ? v * g.height : g.height - v * g.height;
    }
    readonly property var _pts: {
        const out = [];
        for (let i = 0; i < g.n; i++)
            out.push(Qt.point(g._x(i), g._y(g.values[i])));
        return out;
    }
    readonly property var _area: {
        if (g.n < 2)
            return [];
        const base = g.invert ? 0 : g.height;
        return [Qt.point(0, base)].concat(g._pts, [Qt.point(g.width, base)]);
    }

    // ---- smooth: the filled area with the gradient, its edge a line of the mid colour ----
    Shape {
        anchors.fill: parent
        visible: g.symbol === "smooth" && !g.engraved
        preferredRendererType: Shape.CurveRenderer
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
        ShapePath {
            strokeWidth: 1.5
            strokeColor: g.low
            fillColor: "transparent"
            joinStyle: ShapePath.RoundJoin
            PathPolyline {
                path: g._pts
            }
        }
    }

    // ---- engraved: the trace cut into the paper (a light lip under a dark groove) ----
    Shape {
        anchors.fill: parent
        visible: g.engraved
        preferredRendererType: Shape.CurveRenderer
        ShapePath {
            strokeWidth: 2.2
            strokeColor: Theme.bevel
            fillColor: "transparent"
            joinStyle: ShapePath.RoundJoin
            capStyle: ShapePath.RoundCap
            PathPolyline {
                path: g._pts.map(p => Qt.point(p.x, p.y + 1.1))
            }
        }
        ShapePath {
            strokeWidth: 1.8
            strokeColor: Theme.textMuted
            fillColor: "transparent"
            joinStyle: ShapePath.RoundJoin
            capStyle: ShapePath.RoundCap
            PathPolyline {
                path: g._pts
            }
        }
    }

    // ---- dots / blocks: a still, so a Canvas painted once ----
    Canvas {
        anchors.fill: parent
        visible: !g.engraved && (g.symbol === "dots" || g.symbol === "blocks")
        onPaint: {
            const ctx = getContext("2d");
            ctx.reset();
            const p = g.dotPitch;
            const cols = Math.floor(width / p);
            const rows = Math.floor(height / p);
            for (let c = 0; c < cols; c++) {
                const i = Math.min(g.n - 1, Math.round(c * (g.n - 1) / Math.max(1, cols - 1)));
                const v = g.values[i] || 0;
                const filled = Math.round(v * rows);
                if (g.symbol === "blocks") {
                    const h = filled * p;
                    const t = v;
                    ctx.fillStyle = t > 0.66 ? g.high : t > 0.33 ? g.mid : g.low;
                    ctx.globalAlpha = 0.75;
                    ctx.fillRect(c * p, g.invert ? 0 : height - h, p - 1, h);
                    continue;
                }
                for (let r = 0; r < filled; r++) {
                    const t = r / Math.max(1, rows - 1);
                    ctx.fillStyle = t > 0.66 ? g.high : t > 0.33 ? g.mid : g.low;
                    ctx.globalAlpha = 0.85;
                    const y = g.invert ? r * p : height - (r + 1) * p;
                    ctx.beginPath();
                    ctx.arc(c * p + p / 2, y + p / 2, p * 0.33, 0, 2 * Math.PI);
                    ctx.fill();
                }
            }
        }
    }
}
