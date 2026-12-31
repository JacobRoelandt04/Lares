pragma Singleton

import QtQuick
import Quickshell

// =============================================================================
// ShellEdge -- the shell's one edge: the shadow round everything that is the shell and the ring just outside its surface (lares.jsonc
// `shadow` and `border`), and the corner radius of what floats or hangs. The bars and popups take it from here (ShellFrame -> GooeyField)
// and so does every plate that floats outside them (ShellPlate), so there is one look and one place to change it.
//
//   config        the merged lares.jsonc (ShellConfig.config: `shadow` { reach, strength, spread, softness, color }, `border` { width,
//                 color }). ShellServices feeds it, hot. A mockup or a probe with a pill of its own feeds a ShellConfig's; with none there
//                 is no edge.
//   extent        px past the surface the edge is seen: what a window leaves round a plate
// Widths are px of the bar window's frame: an item under a popup's ratio divides by it (ShellPlate.ratio), as the field does not scale them.
// =============================================================================
Singleton {
    id: root

    property var config: null
    readonly property var _shadow: root.config && root.config.shadow ? root.config.shadow : null
    readonly property var _border: root.config && root.config.border ? root.config.border : null

    readonly property real radius: 20

    readonly property real reach: root._shadow ? root._shadow.reach : 0
    readonly property real strength: root._shadow ? root._shadow.strength : 0
    readonly property real spread: root._shadow ? root._shadow.spread : 0
    readonly property real softness: root._shadow ? root._shadow.softness : 1
    readonly property color shadowColor: root._colour(root._shadow ? root._shadow.color : null, Theme.shellShadow)
    readonly property real ring: root._border ? root._border.width : 0
    readonly property color ringColor: root._colour(root._border ? root._border.color : null, Theme.shellBorder)
    readonly property bool shadowOn: root.reach > 0 && root.strength > 0
    readonly property real extent: Math.max(root.ring, root.shadowOn ? root.reach + root.spread + root.ring : 0)

    // A colour of the file's: "#rrggbb", or the name of a Theme token; anything else is the theme's own (`fallback`).
    function _colour(spec: var, fallback: color): color {
        if (spec === null || spec === undefined)
            return fallback;
        if (String(spec).charAt(0) === "#")
            return spec;
        const v = Theme[spec]; // qmllint disable missing-property
        return v !== undefined && String(v).charAt(0) === "#" ? v : fallback;
    }
}
