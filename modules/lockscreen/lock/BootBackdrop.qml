pragma ComponentBehavior: Bound

import QtQuick
import "../../common/theme"

// At boot there is no safe desktop to capture. Give the same Gaussian
// both a full ground from frame one and the selected wallpaper as it
// becomes available. Only the blurred result ever reaches the surface.
DesktopBlur {
    id: root

    required property real fadeMs
    readonly property bool ready: picture.status === Image.Ready && picture.opacity === 1
    sharp: ground

    component Wallpaper: Image {
        anchors.fill: parent
        asynchronous: true
        mipmap: true
        fillMode: ThemeWallpaper.fit === "contain" ? Image.PreserveAspectFit
                : ThemeWallpaper.fit === "tile" ? Image.Tile
                : ThemeWallpaper.fit === "fill" ? Image.Stretch : Image.PreserveAspectCrop
        sourceSize: fillMode === Image.Tile ? Qt.size(-1, -1) : ground.layer.textureSize
    }

    Rectangle {
        id: ground
        anchors.fill: parent
        visible: false
        color: Theme.surface
        layer.enabled: true
        layer.smooth: true
        layer.mipmap: true
        layer.textureSize: Qt.size(2 * root._grid.width, 2 * root._grid.height)

        // The first themectl apply can draw a new wallpaper while locked.
        // Hold the last completed image under the next until it has faded
        // in. At rest both refer to the same cached, reduced-size image.
        Wallpaper {
            id: previous
            visible: picture.status === Image.Loading || fade.running
        }
        Wallpaper {
            id: picture
            source: ThemeWallpaper.source
            opacity: 0
            onStatusChanged: {
                fade.stop();
                picture.opacity = 0;
                if (picture.status === Image.Ready)
                    fade.start();
            }
            NumberAnimation {
                id: fade
                target: picture
                property: "opacity"
                to: 1
                duration: root.fadeMs
                easing.type: Easing.InOutQuad
                onFinished: previous.source = picture.source
            }
        }
    }
}
