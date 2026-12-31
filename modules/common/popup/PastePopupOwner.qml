import QtQuick
import "../system"
import "../system/HyprWs.js" as HyprWs

// =============================================================================
// PastePopupOwner.qml -- the owner of a popup that pastes into the window it was opened over: the clipboard shelf, the picker. It has no
// button; it rises from the middle of its bar by its key.
//
// Before it opens, the window that has the focus is asked for (WindowUnder), for three answers that must be had before the popup takes the
// keyboard: which window the paste is FOR (`service.origin`: { address, cls }, the one thing an owner writes on its service, once, by the
// act of opening), whether it is fullscreen (no open over it unless `openOverFullscreen`), and none at all: it opens anyway with
// `service.origin = null`, and the service then only copies, never sends a key. The service sends the paste key once the popup has let go
// of the keyboard (`sharedFlags.popupOpen` -> `service.hostOpen`).
//
// THE KEYS: a focus grab over the host's window, the layer asking for no keyboard of its own meanwhile, and a click outside closes it;
// with no window to grab for (a mockup) they are held.
// =============================================================================
PopupOwner {
    id: owner
    anchorAlong: -1
    popup {
        keys: owner.grabWindows.length > 0 ? "keyGrab" : "held"
        grabRequest: "none"
        stack: true
        asksFirst: true
    }
    onGrabCleared: owner.close()
    onAsked: {
        if (owner.liveWindow)
            under.ask();
        else
            owner.open();
    }

    // clipboard.jsonc's openOverFullscreen (the service reads the config): the shell's window is raised for this popup, which floats there
    property bool openOverFullscreen: !!owner.service && owner.service.openOverFullscreen === true
    // ask Hyprland; a mockup or a probe turns it off, and the service keeps the origin it was given
    property bool liveWindow: true

    WindowUnder {
        id: under
        onAnswered: w => {
            if (!owner.service || (HyprWs.isFullscreen(w) && !owner.openOverFullscreen))
                return;
            const a = w ? String(w.address) : "";
            owner.service.origin = w ? { address: a.indexOf("0x") === 0 ? a : "0x" + a, cls: String(w["class"] || "") } : null;
            owner.open();
        }
    }
}
