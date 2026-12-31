pragma ComponentBehavior: Bound

import QtQuick
import "../common/popup"

// =============================================================================
// LtopOwner.qml -- ltop's owner (docs/ltop.md; docs/contracts/popup_owner.md). There is no button: ltop opens by its key only, out of a
// slim bar (lares.jsonc `outlets.ltop`, the bottom bar's start by default) and joins the left bar there (the engine's wall).
//
// THE KEYBOARD ("keyHeld", docs/contracts/popup_keys.md). Opened by the key, ltop has the keys at once through an EXCLUSIVE layer
// keyboard, and the POINTER stays the windows': a wheel over the window under it scrolls that window. Once the pointer has moved onto
// ltop the keys follow the pointer, so a click in another window gives that window the typing; ltop STAYS OPEN. No letter ever closes
// it (LtopModel.keyAction); the key again or Escape does. tools/dev/ltop_keys_env_probe.sh.
//
// HYPRLAND BIND (the user's keybinds.lua; it replaces btop in kitty):
//
//     hl.bind("CTRL + SHIFT + ESCAPE", hl.dsp.global("lares:ltop"))
// =============================================================================
PopupOwner {
    id: owner
    ownerId: "ltop"
    // corner: out of the corner of the bars on both axes at once, as the toasts
    popup { keys: "hover"; keyMode: "keyHeld"; stack: true; corner: true }

    property var config: ({})
    // The links in the cpu / gpu / net boxes: the shell hands the owners they open.
    property var siliconLink: null
    property var aerialLink: null

    // ---- the interval: ltopd beats faster only while ltop is OPEN (nothing runs faster in the background), so the hold follows the
    // popup being this owner's, not the content's life (a content can stay parked).
    property bool _rateHeld: false
    onPopupMineChanged: owner._syncRate()
    function _syncRate(): void {
        const want = owner.popupMine && !!owner.service;
        if (want && !owner._rateHeld)
            owner.service.holdRate();
        else if (!want && owner._rateHeld && owner.service)
            owner.service.releaseRate();
        owner._rateHeld = want;
    }
    Component.onDestruction: if (owner._rateHeld && owner.service) owner.service.releaseRate()

    popupComponent: Component {
        LtopPopup {
            id: content
            service: owner.service
            config: owner.config
            savedSize: owner.service ? owner.service.savedSize : null
            room: owner.room
            keys: owner.keys
            // the list lands once the open is at rest (LtopPopup.openSettled): latched by the content
            openSettled: !!owner.engine && !!owner.engine.thePopup && owner.engine.thePopup.phase === "open"
            canOpenSilicon: !!owner.siliconLink && owner.siliconLink.ready
            canOpenAerial: !!owner.aerialLink && owner.aerialLink.ready
            onSizeCommitted: (w, h, shift) => {
                if (owner.service)
                    owner.service.saveSize(w, h, shift);
            }
            onCloseRequested: owner.close()
            onOpenSiliconRequested: if (owner.siliconLink) owner.siliconLink.open()
            onOpenAerialRequested: if (owner.aerialLink) owner.aerialLink.open()
            Component.onCompleted: owner.adopt(content)
        }
    }
}
