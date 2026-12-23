pragma ComponentBehavior: Bound

import QtQuick
import Quickshell.Hyprland

// =============================================================================
// PopupKeys.qml -- how a popup holds and gives the keyboard: ONE component with NAMED behaviours, so a module picks one
// instead of writing its own focus grab, pulse and hover rule (contract: docs/contracts/popup_keys.md).
//
// It lives in the popup's OWNER when it holds a grab or must outlive a parked content, or in the content itself (`target: root`,
// `live` the content's own "I am up") when the behaviour is the content's alone. The content answers the engine with it:
//
//     popup { keys: "hover"; keyMode: "keyHeld" }          // in the owner: PopupOwner builds and wires it
//     PopupKeys { id: keys; target: root; mode: "armed" }  // in the content
//     // in the content:   readonly property string keyboardFocusRequest: pop.keys ? pop.keys.request : "onDemand"
//
// THE BEHAVIOURS (`mode` for a popup opened by the pointer, `keyMode` for one opened by its key; keyMode defaults to mode):
//   "none"        never asks for the keys
//   "hover"       "onDemand": the keys while the pointer is on the popup (the layer's own rule), a click elsewhere takes them
//   "hoverPulse"  "hover" plus a 120 ms "exclusive" pulse when the pointer comes onto the popup, so typing works straight away
//                 without a click (skipped while the layer already has the keyboard)
//   "held"        "exclusive" for the popup's whole life: everything typed is the popup's, the POINTER stays the windows'
//                 (a wheel or a click in a window beside it reaches the window; Hyprland 0.57.2, notes_keys_env_probe.sh)
//   "keyHeld"     "held" until the pointer has MOVED onto the popup once (HoverArm: a motion, never a surface appearing under a
//                 resting pointer), then "hover": a key-opened popup has the keys at once and the pointer stays free, and once
//                 the user has been on it the keys follow the pointer and a click in another window gives that window the keys
//                 (ltop, feedback/ltop.md "Active window behaviour"). The engine letting the keys go ends the held half too.
//   "keyGrab"     a HyprlandFocusGrab over `grabWindows` (the bar window of this screen) while the popup is live, the request
//                 `grabRequest` while it holds ("onDemand", notes; "none", the launcher, clipboard and picker) and "onDemand"
//                 otherwise, no pulse; a click outside clears the grab: `grabCleared()` (the owner closes, as notes does).
//                 A focus grab takes the POINTER from every other window too: a wheel over a window does nothing until a click.
//   "armed"       "exclusive" while the pointer has MOVED onto the popup and stays (HoverArm `armed`), else "none": the keys are
//                 the popup's only while the user is on it, and never taken from a window typed in (the player's Space, the
//                 theme and presets popups, the auth card's idiom). `latch()` / `release()` / `outsidePressed` pass HoverArm's.
//
// AND OVER ANY BEHAVIOUR: `hold` true asks "exclusive" (a field being typed into: the presets' rename); `pulseOnHover` false
// keeps "hoverPulse"'s pulse to `pulse()` alone (a popup that pulses when a field appears, not when the pointer comes).
//
// THE ENGINE'S RULES STAND OVER IT: the engine hands the layer `popupKeyboardHeld`, which is "none" while `keysReleased` (a
// window opened or took the focus: THE KEYS LET GO) whatever `request` says; ShellFrame empties `grabWindows` then, so a grab
// lets go too. An "exclusive" request clears a HyprlandFocusGrab at once, so a behaviour never asks for both.
// =============================================================================
Item {
    id: keys

    // ---- inputs ------------------------------------------------------------------------------------------------------------
    // the behaviour of a popup opened by the pointer / by its key
    property string mode: "hover"
    property string keyMode: keys.mode
    // the content the pointer is judged against (hover, motion); null while no content is built
    property Item target: null
    // the popup is the owner's and up (the owner's `popupMine`)
    property bool live: false
    // this opening came from the key: the owner sets it BEFORE engine.open (a content built in the open already sees it) and
    // clears it when the popup stops being its own (and when the open did not happen)
    property bool keyOpened: false
    // the windows a "keyGrab" holds the keyboard for (the host's `grabWindows`: empty while the keys are let go)
    property var grabWindows: []
    // the engine's `keysReleased` (THE KEYS LET GO)
    property bool released: false
    // "exclusive" whatever the behaviour (a field typed into)
    property bool hold: false
    // "hoverPulse" pulses when the pointer comes onto the popup (false: only at `pulse()`)
    property bool pulseOnHover: true
    // what "keyGrab" asks while its grab holds
    property string grabRequest: "onDemand"
    // "armed": HoverArm's rules (an outside press lets go of a latch)
    property bool releaseOnOutsidePress: true

    // ---- outputs -----------------------------------------------------------------------------------------------------------
    // the behaviour in force now
    readonly property string behaviour: keys._keyHalf ? keys.keyMode : keys.mode
    // what the content hands the engine as `keyboardFocusRequest`
    readonly property string request: {
        if (keys.hold)
            return "exclusive";
        switch (keys.behaviour) {
        case "none":
            return "none";
        case "held":
            return "exclusive";
        case "keyHeld":
            return keys._visited ? "onDemand" : "exclusive";
        case "hoverPulse":
            return keys._pulse ? "exclusive" : "onDemand";
        case "keyGrab":
            return keys._grab.active ? keys.grabRequest : "onDemand";
        case "armed":
            return keys._arm.armed ? "exclusive" : "none";
        default:  // "hover"
            return "onDemand";
        }
    }
    // a "keyGrab" is holding the keys (the grab is active)
    readonly property bool grabbing: keys._grab.active
    // the grab, for a probe that clears it by hand
    readonly property HyprlandFocusGrab grab: keys._grab
    // the pointer has moved onto the popup since this opening ("keyHeld" turned "hover")
    readonly property bool visited: keys._visited
    // "armed": the pointer moved onto the popup and is on it (or a latch holds)
    readonly property bool armed: keys.behaviour === "armed" && keys._arm.armed
    // the pointer is on the popup (any behaviour with a target)
    readonly property bool hovered: keys._arm.hovered
    // "armed": held by `latch()` (typed into) whatever the pointer does, until `release()`
    readonly property bool sticky: keys._arm.sticky
    // a click outside cleared the "keyGrab"
    signal grabCleared
    // "armed": a press outside the popup (HoverArm's)
    signal outsidePressed
    function latch(): void {
        keys._arm.latch();
    }
    function release(needMotion: bool): void {
        keys._arm.release(needMotion);
    }

    // ---- the state ---------------------------------------------------------------------------------------------------------
    readonly property bool _keyHalf: keys.keyOpened
    property bool _visited: false
    property bool _pulse: false

    on_KeyHalfChanged: keys._visited = false
    onReleasedChanged: {
        // the keys let go: a "keyHeld" has done its held half (the pointer moving back in reclaims them as "hover")
        if (keys.released && keys.behaviour === "keyHeld")
            keys._visited = true;
    }

    // the motion onto the popup (HoverArm: the FIRST point is where the pointer stands, never a motion)
    readonly property HoverArm _arm: HoverArm {
        target: keys.target
        active: keys.live && (keys.behaviour === "keyHeld" || keys.behaviour === "armed")
        releaseOnOutsidePress: keys.behaviour === "armed" && keys.releaseOnOutsidePress
        onOutsidePressed: keys.outsidePressed()
        onArmedChanged: {
            if (keys._arm.armed && keys.behaviour === "keyHeld")
                keys._visited = true;
        }
        // notes' pulse rule, kept as it was: the pointer coming onto the popup (hover, no motion asked)
        onHoveredChanged: {
            if (keys._arm.hovered && keys.pulseOnHover)
                keys.pulse();
        }
    }

    // A 120 ms "exclusive" pulse ("hoverPulse"): the keys come to the popup, then the layer is "onDemand" again so a click
    // elsewhere still takes them. Nothing when the layer already has the keyboard.
    function pulse(): void {
        if (keys.behaviour !== "hoverPulse" || (keys.target && keys.target.Window.active))
            return;
        keys._pulse = true;
        pulseTimer.restart();
    }
    Timer {
        id: pulseTimer
        interval: 120
        onTriggered: keys._pulse = false
    }

    readonly property HyprlandFocusGrab _grab: HyprlandFocusGrab {
        active: keys.live && keys.behaviour === "keyGrab" && keys.grabWindows.length > 0
        windows: keys.grabWindows
        onCleared: keys.grabCleared()
    }
}
