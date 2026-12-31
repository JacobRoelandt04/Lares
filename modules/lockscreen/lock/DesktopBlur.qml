pragma ComponentBehavior: Bound

import QtQuick

// A texture for the veil, also the whole ground once it is up. The film used
// a 20 px Gaussian on a 1600 x 900 still. Keep that proportion on large
// outputs and at least that radius in logical pixels on small ones. At four
// texels per sigma the two passes only need a 320 x 180 texture at 16:9.
// The mipmapped input averages the fine print before the first pass.
ShaderEffect {
    id: root

    property Item sharp: null
    property real strength: 1

    readonly property real _sigma: Math.max(20, root.height / 45)
    readonly property size _grid: Qt.size(Math.max(1, Math.round(4 * root.width / root._sigma)),
                                          Math.max(1, Math.round(4 * root.height / root._sigma)))

    property Item src: horizontal
    property vector2d stride: Qt.vector2d(0, root.strength / root._grid.height)
    property var source: null
    fragmentShader: Qt.resolvedUrl("../shaders/lock_gaussian.frag.qsb")
    layer.enabled: true
    layer.smooth: true
    layer.textureSize: root._grid

    ShaderEffect {
        id: horizontal
        anchors.fill: parent
        visible: false
        property Item src: root.sharp
        property vector2d stride: Qt.vector2d(root.strength / root._grid.width, 0)
        fragmentShader: "../shaders/lock_gaussian.frag.qsb"
        layer.enabled: true
        layer.smooth: true
        layer.textureSize: root._grid
    }
}
