import QtQuick

import "../theme"

// =============================================================================
// ShellPlate.qml -- the plate under anything of the shell that floats on its own, outside the bars' field: the OSD's pill, the toasts'
// and the password's over a fullscreen window. Flat, the shell's surface, with the shell's edge (ShellEdge: the ring and the shadow of
// the popups), drawn by the same functions (shaders/shell_edge.glsl). The item is the surface; the edge lies outside it.
//
//   radius     the corners', never over half the short side (a capsule: anything large). The popups' by default
//   ratio      the px of this item per px of the bar window's frame (the pill's scale ratio): the ring and the shadow are as wide on the
//              glass as a popup's, whose own ratio does not scale them either
//   extent     px of this item past its box that the edge is seen: the room its window leaves
// =============================================================================
Item {
    id: root

    property color color: Theme.surface
    property real radius: ShellEdge.radius
    property real ratio: 1
    readonly property real extent: ShellEdge.extent / root._r
    readonly property real _r: Math.max(0.01, root.ratio)

    ShaderEffect {
        id: fx
        readonly property real grown: Math.ceil(root.extent) + 1
        anchors.fill: parent
        anchors.margins: -fx.grown
        fragmentShader: "shaders/shell_plate.frag.qsb"

        // Uniforms, by name.
        property real margin: fx.grown
        property size box: Qt.size(root.width, root.height)
        property real radius: root.radius
        property real ring: ShellEdge.ring / root._r
        property color plateColor: root.color
        property color ringColor: ShellEdge.ringColor
        property color shadowColor: Qt.rgba(ShellEdge.shadowColor.r, ShellEdge.shadowColor.g, ShellEdge.shadowColor.b, ShellEdge.shadowOn ? ShellEdge.strength : 0)
        property vector4d shadowShape: Qt.vector4d(ShellEdge.spread / root._r, ShellEdge.shadowOn ? (ShellEdge.reach + ShellEdge.ring) / root._r : 1, ShellEdge.softness, 0)
    }
}
