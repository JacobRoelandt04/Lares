import QtQuick
import Quickshell
import "modules/silicon/scene"
import "modules/silicon/scene/SceneGeometry.js" as Geo
import "modules/silicon/scene/SoloGeometry.js" as Solo

// silicon_silk_probe -- SilkPrint's texture, one texel a pixel, for each of the names in $NAMES ([{ cpu, gpu, board }]): $OUT/<i>.png; SOLO=1: on the small board. Without
// them (no runner) it draws one with no names and writes nothing.
Window {
    id: root
    readonly property var all: JSON.parse(Quickshell.env("NAMES") || '[{"cpu":"","gpu":"","board":""}]')
    property int at: 0
    visible: true
    width: silkPrint.maskW
    height: silkPrint.maskH
    SilkPrint {
        id: silkPrint
        geo: JSON.parse(Quickshell.env("SOLO") ? Solo.json() : Geo.json())
        names: root.all[root.at]
    }
    ShaderEffect {
        id: view
        anchors.fill: parent
        blending: false
        property var source: silkPrint.silk
    }
    Timer {
        interval: 700
        running: !!Quickshell.env("OUT")
        repeat: true
        onTriggered: view.grabToImage(r => {
            r.saveToFile(Quickshell.env("OUT") + "/" + root.at + ".png");
            if (root.at + 1 < root.all.length)
                root.at++;
            else {
                console.log("SILK RENDERED");
                Qt.quit();
            }
        })
    }
}
