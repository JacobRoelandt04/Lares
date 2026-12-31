pragma ComponentBehavior: Bound

import QtQuick

import "../common/popup"
import "../common/system"
import "../common/system/Terminals.js" as Terminals
import "FlourishPresets.js" as Presets

// =============================================================================
// LauncherBarOwner.qml -- the application launcher's owner (docs/contracts/popup_owner.md). The apps, favourites, frecency, the folders, the
// sort and the layout are the LauncherService's (one for the shell); here are the tunables, how it opens, and the ConfirmFlourish, which
// drives this screen's engine and outlives the popup's content.
//
// How it opens:
//   * by its key (`hl.bind("ALT + SPACE", hl.dsp.global("lares:launcher"))`); pressed again it closes; over a fullscreen window too, where
//     it floats as a pill (the engine's THE FLOATING POPUP). The keyboard is the launcher's at once.
//   * hovering the slim bottom bar (`barHovered`, which a host sets; the shell does not) -- after `tune.hoverOpenMs` at rest. A
//     hover-opened launcher closes when the pointer has been off the bar and the popup for `tune.hoverCloseMs`, UNTIL the user engages
//     (types, moves the highlight, drags, opens a menu); from then on only Escape, a launch or the key close it.
//
// A FILE DRAGGED ONTO IT. The popup's DropArea links a dropped file in; what would make a drop
// impossible is the launcher itself holding the keyboard through a HyprlandFocusGrab, which an outside click clears -- and the click that STARTS a
// drag is an outside click. So:
//   * a click outside does not close a shortcut-opened launcher (launcher.jsonc `clickOutsideCloses`, off): the
//     grab clearing only means the keyboard has gone elsewhere (`_grabLost`), and the launcher asks
//     the layer for on-demand keys only -- the compositor hands them back when the pointer returns
//     (and the popup's hover pulse helps). The click that cleared the grab is the compositor's and is
//     not delivered, so the first click on a drag source is spent (open, kb=onDemand, no click delivered, the next keys go to the
//     application). Escape (while it has the keys, or the shell's Escape bind), the shortcut again, a
//     launch and the hover rules still close it.
//   * opened over the user's file browser -- the focused window is one of launcher.jsonc's
//     `keysFree`, a file manager in a terminal, say -- the launcher takes NO keys and holds no
//     grab (`keysFree`): arrows, space and the rest stay with the browser, the launcher is a drop
//     target, and a click ON it gives it the keyboard (on-demand). Asked once, when the shortcut is pressed
//     (WindowUnder; `liveWindow`; no answer in 250 ms opens it normally). A hover-opened launcher is never keys-free: it never held the keys.
// Every open starts fresh: at the root, no query, no pinned folder and no
// new folder held at its cell (the service's session, ended once the closed
// popup's content is gone -- not when its close starts, or the list rebuilt
// under the fading popup and under a launch's departing row).
//
//
// A launch plays the CONFIRM FLOURISH (ConfirmFlourish, held here: it
// outlives the popup's content): the row detaches from the closing launcher and
// is thrown -- up to the screen's centre, no speed at its apex, back down as a
// ball into this bar (it waits for nothing, not the launched window either). A reopen while it plays waits for the
// ball to merge (bounded), so the ball never falls through the growing
// launcher.
// =============================================================================
PopupOwner {
    id: owner
    ownerId: "launcher"
    anchorAlong: -1
    // Hovered open: the keys in a pulse when the pointer comes on, then on demand. By its key: a focus grab, or held where there is no
    // window to grab for; over the file browser its keys stay with the browser until the launcher is clicked; once the grab has cleared
    // there is none to take again.
    popup {
        keys: "hoverPulse"
        keyMode: owner.keysFree ? "hover" : owner._grabLost ? "hoverPulse" : owner.grabWindows.length > 0 ? "keyGrab" : "held"
        grabRequest: "none"
        stack: true
        asksFirst: true
    }

    property LauncherTune tune: LauncherTune {}

    // launcher.jsonc, as the service read it.
    readonly property var _file: owner.service && owner.service.config ? owner.service.config : null
    // THE FLOURISH PRESET: launcher.jsonc's `"flourish": "<name>"` (FlourishPresets.js: honey, syrup, dew, classic; "off" plays none).
    // "" (no key) leaves the tune as it is -- LauncherTune's own values ARE honey's, and a mockup's panel is the
    // tune's author -- so the preset is written only when the file names one, or takes the name away again (then
    // the default's values come back). A name the file spells wrongly says so once and plays the default.
    readonly property string _flourishWanted: owner._file ? owner._file.flourish : ""
    property string _flourishApplied: ""
    on_FlourishWantedChanged: owner._applyFlourish()
    function _applyFlourish() {
        const want = owner._flourishWanted;
        if (want === owner._flourishApplied || want === "off")
            return;
        let name = want;
        if (name !== "" && !Presets.values(name)) {
            console.log("LauncherBarOwner: launcher.jsonc: \"flourish\": \"" + want + "\" is not a preset (" + Presets.names().join(", ") + ") -- " + Presets.DEFAULT + " plays");
            name = Presets.DEFAULT;
        } else if (name === "") {
            name = Presets.DEFAULT;
        }
        Presets.apply(owner.tune, name);
        owner._flourishApplied = want;
    }
    Component.onCompleted: owner._applyFlourish()

    // the wiki's service: with one, the popup's foot carries a line with today's Discover article (LauncherPopup)
    property var wiki: null
    // Ask Hyprland for the focused window when the key opens the launcher (see "A FILE DRAGGED ONTO IT"). A mockup or a probe turns it off:
    // the launcher then always takes its keys.
    property bool liveWindow: true

    readonly property alias flourish: flourishItem
    ConfirmFlourish {
        id: flourishItem
        engine: owner.engine
        tune: owner.tune
        ownerId: owner.ownerId
        barId: owner.barId
    }

    popupComponent: Component {
        LauncherPopup {
            id: content
            service: owner.service
            wiki: owner.wiki
            tune: owner.tune
            flourishOff: owner._flourishWanted === "off"
            answerTakesEnter: !owner._file || owner._file.answers.takesEnter
            keys: owner.keys
            cornerRadii: owner.engine ? owner.engine.popupCornerRadii : [0, 0, 0, 0]
            flourish: owner.flourish
            onCloseRequested: owner.close()
            onEngaged: owner.engaged = true
            onHoveredChanged: owner.popupHovered = hovered
            Component.onCompleted: owner.adopt(content)
        }
    }

    // ---- Opening ------------------------------------------------------------------------------------
    // hovering opened it, and the user has not touched it yet
    property bool _hoverOpened: false
    property bool engaged: false
    property bool barHovered: false
    property bool popupHovered: false
    // "key" | "hover": a reopen held for the flourish's merge, and how it was asked for
    property string _waiting: ""

    onAsked: byKey => {
        // A second press while a reopen waits takes it back: the launcher the user asked for is not open yet, so this is the "close" of
        // the pair.
        if (owner._waiting !== "") {
            owner._waiting = "";
            flourishItem.cancelReopen();
        } else if (byKey && owner.liveWindow) {
            under.ask();
        } else {
            owner.openWhenClear(true);
        }
    }
    // the open a host calls (a mockup, the hover below): once the flourish's ball has merged into the bar
    function openWhenClear(byKey: bool): void {
        if (!owner.engine || !owner.bar || !owner.ready || owner.popupUp)
            return;
        // Asked again while a reopen waits: a key's ask outranks a hover's (a hover's gives up if the pointer left the bar).
        if (owner._waiting !== "") {
            if (byKey)
                owner._waiting = "key";
            return;
        }
        if (flourishItem.holdReopen(() => owner._openHeld())) {
            owner._waiting = byKey ? "key" : "hover";
            return;
        }
        owner._openNow(byKey);
    }
    function _openHeld(): void {
        const byKey = owner._waiting === "key";
        owner._waiting = "";
        // A hover-open whose pointer has left the bar while it waited: none.
        if (byKey || owner.barHovered)
            owner._openNow(byKey);
    }
    function _openNow(byKey: bool): void {
        owner._hoverOpened = !byKey;
        owner.engaged = false;
        owner.keysFree = byKey && owner._keysFreeNext;
        owner._keysFreeNext = false;
        owner._grabLost = false;
        if (byKey)
            owner.openByKey();
        else
            owner.open();
    }
    onOpening: {
        // Still closing: the engine reopens this very content, so its session ends now rather than when it would have been gone; gone, a
        // reset still waiting for its turn is made now, before the new one opens.
        if (owner.content)
            owner._endSession();
        else
            owner._flushEnd();
        // A rescan per open: the apps and the scripts root as they are now.
        owner.service.refresh();
        // The query the last session left, while it is young enough (launcher.jsonc `keepQuerySec`).
        if (owner._left !== null && owner._file && Date.now() - owner._left.at < owner._file.keepQuerySec * 1000)
            owner.service.setQuery(owner._left.query);
        owner._left = null;
    }
    onPopupMineChanged: {
        if (owner.popupMine) {
            owner._launched = false;
            return;
        }
        owner._closedAt = Date.now();
        owner._hoverOpened = false;
        owner.engaged = false;
        owner.popupHovered = false;
        owner.keysFree = false;
        owner._grabLost = false;
    }

    // ---- The session ----------------------------------------------------------------------------------
    // The content is gone (its close has finished): the session ends -- the
    // query, the folder, the pins and held places. Not at the close's start:
    // the list rebuilt at once under the content still fading out, and under a
    // launch's row as it left for the flourish. Nor inside the
    // content's destruction: the rows being torn down heard the service change
    // (a folder row's minis) and built new icons in a dying tree ("Cannot
    // find member data", four per run). So after it, in the next turn -- or
    // at once when a reopen comes first.
    property bool _endPending: false
    onContentChanged: {
        if (!owner.content && !owner.popupMine && !owner._endPending) {
            owner._endPending = true;
            Qt.callLater(owner._flushEnd);
        }
    }
    function _flushEnd() {
        if (!owner._endPending)
            return;
        owner._endPending = false;
        if (!owner.popupMine)
            owner._endSession();
    }
    // The query of the session that ended and when it was closed; a launch leaves none.
    property var _left: null
    property real _closedAt: 0
    Connections {
        target: owner.service
        function onLaunched(key, keepOpen) {
            if (!keepOpen)
                owner._launched = true;
        }
    }
    property bool _launched: false
    function _endSession() {
        if (!owner.service)
            return;
        owner._left = owner._launched || owner.service.query === "" ? null : { query: owner.service.query, at: owner._closedAt };
        owner.service.endSession();
        owner.service.setQuery("");
        if (owner.service.folder !== "")
            owner.service.closeFolder();
    }

    // ---- The user's file browser keeps its keys ----------------------------------------------------------
    // The launcher is open WITHOUT the keyboard (see "A FILE DRAGGED ONTO IT").
    property bool keysFree: false
    property bool _keysFreeNext: false
    // The focus grab cleared (a click outside): the keyboard has gone to what was clicked.
    property bool _grabLost: false
    function _freeKeysFor(w) {
        if (!w || !owner._file)
            return false;
        const inCls = String(w["class"] || "").toLowerCase();
        const inTitle = String(w.title || "").toLowerCase();
        for (const free of owner._file.keysFree) {
            const cls = String(free["class"] || "").toLowerCase();
            const word = String(free.title || "").toLowerCase();
            if ((cls !== "" || word !== "") && (cls === "" || inCls === cls || cls === "terminal" && Terminals.has(inCls)) && (word === "" || inTitle.indexOf(word) >= 0))
                return true;
        }
        return false;
    }
    WindowUnder {
        id: under
        timeoutMs: 250
        onAnswered: w => {
            // consumed by _openNow, which a reopen waiting for the flourish's merge reaches later
            owner._keysFreeNext = owner._freeKeysFor(w);
            owner.openWhenClear(true);
        }
    }
    // An outside click clears the grab and is not delivered. It only lets the keyboard go
    // (launcher.jsonc `clickOutsideCloses` makes it close the launcher).
    onGrabCleared: {
        if (owner._file && owner._file.clickOutsideCloses)
            owner.close();
        else
            owner._grabLost = true;
    }

    // Hover on the bar: open after a rest; a hover-opened launcher the user
    // has not engaged closes once the pointer has left bar and popup alike.
    onBarHoveredChanged: {
        if (owner.barHovered && !owner.popupMine)
            hoverOpen.restart();
        else
            hoverOpen.stop();
        owner._checkLeave();
    }
    onPopupHoveredChanged: owner._checkLeave()
    onEngagedChanged: owner._checkLeave()
    Timer {
        id: hoverOpen
        interval: owner.tune.hoverOpenMs
        onTriggered: {
            if (owner.barHovered && !owner.popupMine)
                owner.openWhenClear(false);
        }
    }
    function _checkLeave() {
        if (owner.popupMine && owner._hoverOpened && !owner.engaged && !owner.barHovered && !owner.popupHovered)
            hoverClose.restart();
        else
            hoverClose.stop();
    }
    Timer {
        id: hoverClose
        interval: owner.tune.hoverCloseMs
        onTriggered: {
            if (owner._hoverOpened && !owner.engaged && !owner.barHovered && !owner.popupHovered)
                owner.close();
        }
    }
}
