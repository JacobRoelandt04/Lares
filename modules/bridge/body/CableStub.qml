pragma ComponentBehavior: Bound

import QtQuick

import "../../common/theme"
import "../../common/components"
import "../../common/components/Lighting.js" as Lighting

// =============================================================================
// CableStub.qml -- the brandless 90-degree braided USB-C cable plugged into the
// phone's port: one instance of bridge_cable.frag (flush matte-black L-elbow,
// bead-blasted titanium-silver aluminum cylinder, smooth tapered matte silicone
// cableguard, and obsidian braided nylon cord running leftward along the foot
// and fading cleanly before the popup border).
//
// Drawn in DEVICE pixels inside a host scaled back by 1/dev.value, and cached as
// a GPU layer at rest (zero per-frame cost when still; goes live only while
// sliding in/out, hovered, or while the pointer slides the phone's light).
// =============================================================================
Item {
    id: stub

    // 0 out of the port .. 1 home (slides straight out of the USB-C port along +y).
    property real seat: 0
    // true while the cable's hit zone is hovered: subtle lighting lift (160 ms ease).
    property bool hovered: false
    // PhoneStage's live scale & geometry (stage px per mm, phone half thickness & half height, zoom, quarter roll).
    property real pxPerMm: 3.7
    property real phoneHalfT: 16.5
    property real phoneHalfH: 302.0
    property real zoom: 1.0
    property real rollCos: 1.0
    property real rollSin: 0.0
    // Distance from the port centre (x = 0) to the popup's left edge (or bottom edge when lying).
    property real leftReach: 171.0
    // The phone's BodyLayer, whose lamps, room, shadow and pointer-slid strip light this cable shares.
    property var body: null
    // Held as a cached layer at rest (follows BodyLayer.cached when neither seating nor hover-easing).
    property bool cached: true

    // Pad 2 px above y = 0 (port edge) so the flush port join is never clipped by the quad's top edge.
    readonly property real _padTop: 2
    // Room to the right of the port centre for the elbow's +5.45 mm end cap plus its cast shadow.
    readonly property real _shadowPad: stub.body ? (stub.body.shadowSoftness + Math.max(Math.abs(stub.body.shadowOffsetX), Math.abs(stub.body.shadowOffsetY)) + 8) : 26
    readonly property real rightReach: Math.ceil(6.2 * stub.pxPerMm + stub._shadowPad)

    width: Math.ceil(stub.leftReach + stub.rightReach)
    visible: stub.seat > 0.002
    opacity: Math.pow(Math.max(0, Math.min(1, stub.seat)), 1.25)

    property real _hoverF: stub.hovered ? 1 : 0
    Behavior on _hoverF {
        NumberAnimation {
            id: hoverAnim
            duration: 160
            easing.type: Easing.OutCubic
        }
    }

    DeviceScale {
        id: dev
    }

    // Device-pixel host so the cached layer is 1:1 on the glass at any fractional scale (1.25, 1.5625).
    Item {
        id: fxHost
        x: 0
        y: -stub._padTop
        scale: 1 / dev.value
        transformOrigin: Item.TopLeft
        width: Math.ceil(stub.width * dev.value - 1e-3)
        height: Math.ceil((stub.height + stub._padTop) * dev.value - 1e-3)

        ShaderEffect {
            id: fx
            anchors.fill: parent

            property var source: null
            vertexShader: Qt.resolvedUrl("../shaders/bridge_cable.vert.qsb")
            fragmentShader: Qt.resolvedUrl("../shaders/bridge_cable.frag.qsb")

            readonly property var b: stub.body
            function _lamp(angleDeg: real, elevation: real, w: real): vector4d {
                const v = Lighting.dirOf(angleDeg, elevation);
                return Qt.vector4d(v.x, -v.y, v.z, w);
            }

            property vector4d view: Qt.vector4d(fx.width / dev.value, fx.height / dev.value, dev.value, fx.b ? fx.b.view.w : 2000 * stub.zoom)
            property vector4d geom: Qt.vector4d(stub.leftReach, stub._padTop, stub.pxPerMm, stub.phoneHalfT)
            property vector4d poseA: Qt.vector4d(stub.seat, stub._hoverF, stub.phoneHalfH, stub.rollCos)
            property vector4d poseB: Qt.vector4d(stub.rollSin, stub.zoom, 0, 0)
            property vector4d lightA: fx.b ? fx.b.lightA : fx._lamp(118, 0.55, 1.0)
            property vector4d lightB: fx.b ? fx.b.lightB : fx._lamp(-35, 0.62, 0.42)
            property vector4d stripA: fx.b ? fx.b.stripA : fx._lamp(100, 0.80, 0.85)
            property vector4d stripB: fx.b ? fx.b.stripB : Qt.vector4d(Math.cos(16 * Math.PI / 180), -Math.sin(16 * Math.PI / 180), 0, 0.62)
            property vector4d skyC: fx.b ? fx.b.skyC : Qt.vector4d(Theme.surface.r, Theme.surface.g, Theme.surface.b, 0.92)
            property vector4d groundC: fx.b ? fx.b.groundC : Qt.vector4d(Theme.shadowDeep.r, Theme.shadowDeep.g, Theme.shadowDeep.b, 0.38)
            property vector4d shadowA: fx.b ? fx.b.shadowA : Qt.vector4d(Theme.shadowDeep.r, Theme.shadowDeep.g, Theme.shadowDeep.b, 0.42)
            property vector4d shadowB: fx.b ? fx.b.shadowB : Qt.vector4d(0, 5, 13, 26)
            property vector4d tune: fx.b ? Qt.vector4d(fx.b.stripSharpness, fx.b.frameMirror, fx.b.sideStrength, 0) : Qt.vector4d(90, 0.62, 1.9, 0)

            readonly property bool _steady: stub.cached && !hoverAnim.running && (stub.seat <= 0.002 || stub.seat >= 0.998)
            layer.enabled: fx._steady
            layer.textureSize: Qt.size(Math.round(fx.width), Math.round(fx.height))
            layer.smooth: false
        }
    }
}
