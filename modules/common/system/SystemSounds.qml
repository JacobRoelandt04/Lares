pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io

// =============================================================================
// SystemSounds.qml -- where the system's own sounds are (the package sound-theme-freedesktop): the folder in the first data folder that has them.
// That is /usr/share on most systems and the system's profile on NixOS, which has no /usr/share; a theme in the user's own folder is the last asked.
//
//   dir            "<folder>/", /usr/share's where there is none
//   file(name)     "complete.oga" -> its path
//
// Looked up once, by the theme's index of a few lines, when the first sound is wanted.
// =============================================================================
Singleton {
    id: root

    readonly property string dir: {
        const own = Quickshell.env("XDG_DATA_HOME") || (Quickshell.env("HOME") + "/.local/share");
        const folders = ["/usr/share"].concat((Quickshell.env("XDG_DATA_DIRS") || "").split(":").filter(d => d !== ""), [own]).map(d => d + "/sounds/freedesktop/");
        return (folders.find(d => root._there(d + "index.theme")) ?? folders[0]) + "stereo/";
    }
    function file(name: string): string {
        return root.dir + name;
    }

    function _there(path: string): bool {
        const f = look.createObject(root, { path: path }) as FileView;
        const there = f.text() !== "";
        f.destroy();
        return there;
    }
    Component {
        id: look
        FileView {
            blockLoading: true
            printErrors: false
        }
    }
}
