pragma ComponentBehavior: Bound

import QtQuick
import "../components"

// =============================================================================
// PopupOwner.qml -- the base of every owner: the piece of a module that stands beside its bar button and opens its popup in the bar's
// engine (contract and recipe: docs/contracts/popup_owner.md). An owner is this plus what is its own:
//
//     PopupOwner {
//         id: owner
//         ownerId: "weather"
//         popup.prebuild: true
//         popupComponent: Component { WeatherPopup { service: owner.service; motionRunning: owner.motionRunning } }
//     }
//
// The shell mounts it with `host: frame; anchorItem: weatherButton` and its services; a mockup or a probe, which has no frame, writes
// `engine`, `bar` and `anchorItem` itself. An owner builds no service, writes nothing on one and registers no shortcut: the host does
// (ShellServices reads `sharedFlags`, ShortcutRouter calls `toggleByKey()`).
// =============================================================================
Item {
    id: base

    // ---- who, and where it hangs ------------------------------------------------------------------------------------------------
    property string ownerId: ""
    property var host: null                   // the screen's frame: engine, barOf(zone), keyGrabWindows
    property string zone: base.ownerId        // the module's name in lares.jsonc's zones
    property Item anchorItem: null            // the bar button: the popup hangs from its middle, and is built ahead when the pointer rests on it
    // a place on another bar, { bar, along: 0 .. 1 from the bar's start on the SCREEN, its left or top end }: the popup hangs from it instead
    property var outlet: base.host && base.host.outletOf ? base.host.outletOf(base.ownerId) : null
    property real anchorAlong: NaN            // no button: where along the bar (bar-local px); -1 = its middle

    property var engine: base.host ? base.host.engine : null
    property var bar: base._outside ? base.outlet.bar : base.host ? base.host.barOf(base.zone) : null
    property string barId: base.bar && base.bar.barId ? base.bar.barId : ""
    property var grabWindows: base.host ? base.host.keyGrabWindows : []
    readonly property bool _outside: !!base.outlet && !!base.outlet.bar
    // A bar's own x runs against the screen on the bottom and left edges (BarSpot's rule).
    function _outletAlong(): real {
        const b = base.outlet.bar;
        return (b.edge === "bottom" || b.edge === "left" ? 1 - base.outlet.along : base.outlet.along) * b.width;
    }

    // ---- what it opens -----------------------------------------------------------------------------------------------------------
    property Component popupComponent: null
    // the shell's one service, injected (null: the module is absent, nothing opens)
    property var service: null
    // there is something to build the popup from; an owner that calls its service something else, or needs more, says it itself
    property bool ready: !!base.service

    // HOW IT BEHAVES. One line per owner: `popup { keys: "hover"; keyMode: "keyHeld"; stack: true }`.
    component Profile: QtObject {
        // how it holds the keyboard, opened by the pointer / by its key (PopupKeys' names). "": the content asks for itself.
        property string keys: ""
        property string keyMode: ""
        property string grabRequest: "onDemand"
        // it opens over another popup without closing that one for good (the engine's THE POPUP STACK)
        property bool stack: false
        // the content is built, parked, once the pointer has rested on the button (its content declares `parked`)
        property bool prebuild: false
        // it grows out of its bar's corner on both axes at once
        property bool corner: false
        // toggle() only says `asked`: the owner opens when it knows enough (which window is under it)
        property bool asksFirst: false
    }
    readonly property Profile popup: Profile {}
    // not now: a build would land on something that moves (the LLM's answer streaming in)
    property bool prebuildHeld: false

    // the user asked for it, with the button or the key: choose what it shows. Not emitted by open().
    signal asked(bool byKey)
    // it is about to open, whoever asked
    signal opening
    // it is about to be built ahead of a click
    signal prebuilding
    // a click outside took the keys from a "keyGrab"
    signal grabCleared

    // ---- what is true of it now ----------------------------------------------------------------------------------------------------
    readonly property bool popupMine: !!base.engine && base.engine.popupOpen && base.engine.popupOwnerId === base.ownerId
    // ... and not under a fullscreen window, where nobody sees it: asked for there, it opens over that window (GooeyEngine.popupCovered)
    readonly property bool popupUp: base.popupMine && !base.engine.popupCovered
    // on screen: opening, open, moving or closing (the content lives until the close ends)
    readonly property bool popupPresent: !!base.engine && !!base.engine.thePopup && base.engine.thePopup.ownerId === base.ownerId
                                         && base.engine.thePopup.phase !== "closed"
    // its content is being seen
    readonly property bool popupShown: base.popupMine && !!base.engine.thePopup && base.engine.thePopup.contentOpacity > 0
    // a loop in the popup may run: it is on screen in a window that is (`shown`: the host's own word on that)
    property bool shown: true
    readonly property bool motionRunning: base.popupPresent && base.shown && (!base.Window.window || base.Window.window.visible !== false)
    // its key opened it (the engine's fact, false once it is given back from under another popup)
    readonly property bool keyOpened: !!base.engine && !!base.engine.keyOwners && base.engine.keyOwners.indexOf(base.ownerId) >= 0
    // DEVICE px per design px
    property real renderScale: base.engine && base.engine.renderScale > 0 ? base.engine.renderScale : 1
    // what the host ORs over its screens and writes on the shell's one service
    property var sharedFlags: ({ popupOpen: base.popupMine })

    // THE CONTENT while it exists, for an owner whose popup calls `owner.adopt(content)` as it completes; one that is still there at the
    // next open (it was closing, or parked) starts afresh: its `freshen()`.
    property Item content: null
    function adopt(item: Item): void {
        base.content = item;
        item.Component.destruction.connect(() => {
            if (base.content === item)
                base.content = null;
        });
    }

    // The most the popup can be on this screen, { w, h } in its content's units: read at each open, for a content that has a size of the user's
    // (ltop) and would rather ask for less than be drawn smaller (the engine's THE FIT).
    property var room: null

    // ---- opening and closing ---------------------------------------------------------------------------------------------------------
    function toggle(): void {
        base._ask(false);
    }
    function toggleByKey(): void {
        base._ask(true);
    }
    function open(): void {
        base._open(false);
    }
    function openByKey(): void {
        base._open(true);
    }
    function close(): void {
        if (base.popupMine)
            base.engine.close();
    }

    function _ask(byKey: bool): void {
        if (base.popupUp) {
            base.close();
            return;
        }
        base.asked(byKey);
        if (!base.popup.asksFirst)
            base._open(byKey);
    }
    function _open(byKey: bool): void {
        const from = base.anchorItem;
        if (!base.engine || !base.bar || !base.ready || base.popupUp || (!from && !base._outside && isNaN(base.anchorAlong)))
            return;
        // (one that stands under a fullscreen window goes, unseen, and this one opens over it)
        if (base.popupMine)
            base.engine.dropCovered();
        base.room = base.engine.roomFor ? base.engine.roomFor(base.ownerId, base.barId) : null;
        base.opening();
        base._freshen(base.content);
        // Read at the moment of opening, not bound: a mapToItem in a binding does not follow the layout that moved it.
        // On a whole pixel, every popup alike: the engine rests the box about this point, and on a half one every text in it is blurred.
        const along = base._outside ? base._outletAlong()
            : !isNaN(base.anchorAlong) ? (base.anchorAlong >= 0 ? base.anchorAlong : base.bar.width / 2)
            : from.mapToItem(base.bar, from.width / 2, from.height / 2).x;
        base.engine.open(base.ownerId, base.barId, Math.round(along), null, null, base.popup.corner,
                         base.popupComponent, 1, { byKey: byKey });
    }
    function _freshen(it: var): void {
        if (it && typeof it.freshen === "function")
            it.freshen();
    }

    // ---- the keyboard, and the build ahead --------------------------------------------------------------------------------------------
    readonly property PopupKeys keys: keysLoader.item as PopupKeys
    Loader {
        id: keysLoader
        active: base.popup.keys !== ""
        sourceComponent: Component {
            PopupKeys {
                mode: base.popup.keys
                keyMode: base.popup.keyMode !== "" ? base.popup.keyMode : base.popup.keys
                grabRequest: base.popup.grabRequest
                target: base.content
                live: base.popupMine
                keyOpened: base.keyOpened
                grabWindows: base.grabWindows
                released: !!base.engine && base.engine.keysReleased === true
                onGrabCleared: base.grabCleared()
            }
        }
    }
    Loader {
        active: base.popup.prebuild && !!base.anchorItem
        sourceComponent: Component {
            HoverIntent {
                target: base.anchorItem
                enabled: base.ready && base.shown
                armed: !!base.engine && !base.popupMine && !base.prebuildHeld
                onIntent: {
                    base.prebuilding();
                    base.engine.prebuild(base.ownerId, base.popupComponent, { parked: true });
                }
            }
        }
    }
}
