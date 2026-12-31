pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import "../theme"

// Only a mockup may override the theme's wallpaper with a test fixture.
Item {
    id: root

    visible: false
    readonly property string override: Quickshell.env("WALL") || ""
    readonly property string source: root.override !== "" ? root.override : ThemeWallpaper.source
    readonly property string fileName: root.source === "" ? "" : decodeURIComponent(root.source.split("/").pop())
}
