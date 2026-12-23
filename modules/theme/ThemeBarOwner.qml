pragma ComponentBehavior: Bound

import QtQuick
import "../common/popup"

// =============================================================================
// ThemeBarOwner.qml -- the theme popup's owner (docs/contracts/popup_owner.md). The button's left click opens it; its right click is
// ThemeControl's light <-> dark, no popup involved.
//
// THE PICK DOES NOT CLOSE IT: the switch runs under the open popup. A close there would leave the wipe's still with nothing where the
// popup stood. And an open reads the pairs again: a theme added while the shell runs is a card the next time it is looked at.
// =============================================================================
PopupOwner {
    id: owner
    ownerId: "theme"
    ready: !!owner.control
    onOpening: owner.control.pairs.rescan()

    property var control: null                // ThemeControl: the one switch, and its `pairs`
    property string fontFamily: "Audiowide"

    popupComponent: Component {
        ThemePopup {
            control: owner.control
            fontFamily: owner.fontFamily
            renderScale: owner.renderScale
            motionRunning: owner.motionRunning
            outlineRadius: owner.engine ? owner.engine.popupRadius : 20
        }
    }
}
