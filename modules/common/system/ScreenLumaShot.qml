pragma ComponentBehavior: Bound

import QtQuick
import Quickshell.Wayland

import "../components"

// ScreenLumaShot.qml -- ONE still of an output, judged for its mean luminance (ScreenLuma builds one per sample and drops it after).
// The ScreencopyView fills the window (whatever its own fit, the item covers the whole output), the ShaderEffectSource draws it into a
// 128 x 72 texture, PictureProbe grabs that at 32 x 18 and reads `luma`. Its grab's pass is what brings the scheduled copy in.
Item {
    id: root

    property var output: null
    property string file: ""
    readonly property bool hasContent: view.hasContent

    signal judged(string verdict, real luma)

    function capture(): void {
        view.captureFrame();
    }
    function judge(): void {
        tex.scheduleUpdate();
        probe.judge();
    }

    ScreencopyView {
        id: view
        anchors.fill: parent
        // qmllint disable incompatible-type
        captureSource: root.output
        // qmllint enable incompatible-type
        live: false
        paintCursor: false
        opacity: 0
    }
    // scale-ok: a measurement, never drawn; a tiny texture on purpose
    ShaderEffectSource {
        id: tex
        anchors.fill: parent
        sourceItem: view
        live: false
        mipmap: true
        textureSize: Qt.size(128, 72)
        visible: false
    }
    PictureProbe {
        id: probe
        source: tex
        cols: 32
        rows: 18
        file: root.file
        onJudged: (verdict, inked, samples) => root.judged(verdict, probe.luma)
    }
}
