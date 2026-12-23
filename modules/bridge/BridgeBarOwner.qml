pragma ComponentBehavior: Bound

import QtQuick
import Quickshell.Hyprland

import "../common/popup"
import "../common/scroll/HeldPointer.js" as Look

// =============================================================================
// BridgeBarOwner.qml -- the bridge popup's owner (docs/contracts/popup_owner.md). The devices, the jobs and the page on show are the
// BridgeService's. `sendFiles(paths)`: files dropped on the bar's glyph are sent to the current phone, and the popup opens so the send
// is seen (the service says what happened either way: its toast).
// =============================================================================
PopupOwner {
    id: owner
    ownerId: "bridge"
    popup.prebuild: true
    // A whole middle: the popup rests about it, and the phone in it is laid out on whole pixels from its corner.

    property string fontFamily: "Inter"

    popupComponent: Component {
        BridgePopup {
            service: owner.service
            fontFamily: owner.fontFamily
            onLookPointer: what => owner._lookPointer(what)
        }
    }

    // The popup's free look keeps the hidden pointer where the look began: Hyprland moves it (HeldPointer.js). Only for a
    // LIVE service: a mock shell, a mockup or a probe never moves anybody's pointer.
    function _lookPointer(what: string) {
        if (owner.service && owner.service.live === true)
            Hyprland.dispatch(Look.expr(what));
    }

    function sendFiles(paths: var) {
        if (!owner.service || !paths || paths.length === 0)
            return;
        const key = owner.service.currentKey;
        if (key === "")
            return;
        owner.service.send(key, paths);
        owner.open();
    }
}
