pragma ComponentBehavior: Bound

import QtQuick
import "../common/popup"

// =============================================================================
// ClipboardBarOwner.qml -- the clipboard shelf's owner (docs/contracts/popup_owner.md; docs/clipboard.md, "Pasting"). It opens by its key
// only, over the window it will paste into (PastePopupOwner).
//
// HYPRLAND BIND (the user's keybinds.lua):  hl.bind("ALT + V", hl.dsp.global("lares:clipboard"))
// =============================================================================
PastePopupOwner {
    id: owner
    ownerId: "clipboard"

    property ClipStyle style: null            // every number of the shelf, built by the host
    property string fontFamily: "Inter"

    popupComponent: Component {
        ClipboardPopup {
            id: content
            service: owner.service
            style: owner.style
            keys: owner.keys
            stateDir: owner.service ? owner.service.stateDir : ""
            fontFamily: owner.fontFamily
            // The service decides how long a delete stays undoable; the header offers exactly that.
            undoMs: owner.service ? owner.service.undoWindowMs : 8000
            onCloseRequested: owner.close()
            Component.onCompleted: owner.adopt(content)
        }
    }
}
