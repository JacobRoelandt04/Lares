pragma ComponentBehavior: Bound

import QtQuick
import "../common/popup"

// =============================================================================
// PickerBarOwner.qml -- the emoji / symbol picker's owner (docs/contracts/popup_owner.md). It opens by its key only, over the window it
// will paste into (PastePopupOwner), and pastes through the clipboard service.
//
// HYPRLAND BIND (the user's keybinds.lua):  hl.bind("ALT + PERIOD", hl.dsp.global("lares:picker"))
// =============================================================================
PastePopupOwner {
    id: owner
    ownerId: "picker"

    property PickerStyle style: null          // every number of the grid, built by the host
    property string fontFamily: "Inter"
    // What picker.jsonc says (PickerPopup, the same names).
    property var tabList: ["emoji", "symbols", "nerd"]
    property string openTab: "emoji"
    property string nerdPick: "glyph"
    property bool recents: true

    popupComponent: Component {
        PickerPopup {
            id: content
            service: owner.service
            style: owner.style
            keys: owner.keys
            fontFamily: owner.fontFamily
            tabList: owner.tabList
            openTab: owner.openTab
            nerdPick: owner.nerdPick
            recents: owner.recents
            onCloseRequested: owner.close()
            Component.onCompleted: owner.adopt(content)
        }
    }
}
