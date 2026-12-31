pragma Singleton

import QtQuick
import QtQml.Models
import Quickshell
import "../system"

// Fonts.qml -- the faces the shell is drawn in, from assets/fonts/ where the machine has not installed them: Inter, Audiowide, Exo 2 and the
// Symbols Nerd Font (each with its licence beside it). A family that IS installed is left alone and nothing is read. Theme holds this object, so
// the faces are there before the first text of whatever draws with the theme: the shell, the lock, a mockup.
//
// `mono` is the face of code and terminal text: Consolas where it is installed (it may not be passed on), else the system's own monospace.
Singleton {
    id: root

    readonly property var files: ({
            "Inter": ["Inter-Regular.ttf", "Inter-Bold.ttf", "Inter-SemiBold.ttf", "Inter-Light.ttf", "Inter-Italic.ttf", "Inter-BoldItalic.ttf"],
            "Audiowide": ["Audiowide-Regular.ttf"],
            "Exo 2": ["Exo2-Regular.otf", "Exo2-Bold.otf", "Exo2-Italic.otf", "Exo2-BoldItalic.otf"],
            "Symbols Nerd Font": ["SymbolsNerdFont-Regular.ttf"]
        })
    // asked once: what the shell adds itself does not change the answer
    readonly property var installed: Qt.fontFamilies()
    readonly property string mono: root.installed.indexOf("Consolas") >= 0 ? "Consolas" : "monospace"
    readonly property var missing: Object.keys(root.files).filter(f => root.installed.indexOf(f) < 0)

    Instantiator {
        model: [].concat(...root.missing.map(f => root.files[f]))
        delegate: FontLoader {
            required property string modelData
            source: "file://" + RepoRoot.dir + "/assets/fonts/" + modelData
        }
    }
}
