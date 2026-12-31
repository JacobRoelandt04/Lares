// qmllint disable import unresolved-type required
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Hyprland

import "../common/flourish"

// =============================================================================
// ShortcutRouter.qml -- the shell's keys, registered ONCE (CONTRACT section 2).
//
// GlobalShortcuts of the appid "lares", bound in Hyprland's Lua config (lares_keys, or a bind of the user's own; `lares binds` checks them).
// `keys` is the whole table, every popup's name in it: a row names the popup's owner (and its module, where lares.jsonc calls that something else), and
// does one thing: `toggleByKey()` on the focused screen's (docs/contracts/popup_owner.md). Which key it gets is the user's; the same names are the
// actions of tools/shell/lares.lua. The strips (power, idle, the tray) have none: they are the pointer's. The others say what they do in `_acts`:
//
//   bars       every screen's bars hide / show together
//   lock       the lock, through the power reel's own path (ReelActions.firePower("lock"): the same command, and every
//              screen's padlock plays its flourish while the lock comes up); nothing while the session is locked.
//              The user binds it: hl.bind("SUPER + L", hl.dsp.global("lares:lock"))
//   escape     no config bind: EscapeBind holds a bare Escape while a popup is open (and its keys are not let go to a window): the
//              focused screen's popup closes (or its content's `handleEscape()` takes the key)
//
// A KEY THAT OPENS A POPUP PLAYS THE MODULE'S BAR GLYPH, as a hover would (`_keyFlourish`): the glyph's flourish is registered in
// FlourishRegistry under its `group`, and a key opens the popup of the owner whose key name IS that group ("notes"), so the entry under
// the screen the popup opens on plays its `demo()` -- the hover's own motion, with the hover's own rules (armed, not while it plays).
// Only a key that OPENS (a close plays nothing) and only a module whose glyph has a flourish (the launcher, the clipboard and the picker have
// none: nothing plays). A module that gets a key later needs NOTHING here when its flourish `group` is its key's name; a different group
// is one more line in `_flourishGroup`. The lock key has its own (every padlock plays through ReelActions.firePower).
//
// One registration per name per shell, however many screens. A shortcut acts on PRESS (`hyprctl dispatch` of a global sends a press and
// no release; a held key sends both). The linter cannot resolve GlobalShortcut (Quickshell's _GlobalShortcuts qmldir does not declare
// `depends Quickshell`), hence line 1; it resolves at runtime.
// =============================================================================
Scope {
    id: root

    property var services: null
    property bool enabled: true

    // For a probe: the key presses that arrived, oldest first.
    property var presses: []

    // The flourish group of a key's glyph, when it is not the key's own name ("" = the key's name).
    readonly property var _flourishGroup: ({ notifications: "bell" })

    // The screen (its frame) an owner is on: the one whose `owners` holds it.
    function _frameOf(key: string, o: var): var {
        const frames = root.services.frames || {};
        const names = Object.keys(frames);
        for (let i = 0; i < names.length; i++) {
            if (root.services.ownerOn(names[i], key) === o)
                return frames[names[i]];
        }
        return null;
    }

    // The key opened `o`'s popup: play the glyph of that module on that screen only. Returns how many flourishes it started.
    function _keyFlourish(key: string, o: var): int {
        const frame = root._frameOf(key, o);
        if (!frame || !FlourishRegistry.keyPlays)
            return 0;
        const group = root._flourishGroup[key] || key;
        let n = 0;
        const mine = FlourishRegistry.entriesUnder(frame);
        for (let i = 0; i < mine.length; i++) {
            if (mine[i].group === group && mine[i].shown && mine[i].demo())
                n++;
        }
        return n;
    }

    readonly property var keys: [
        { name: "launcher", does: "Open the application launcher", owner: "launcher" },
        { name: "clipboard", does: "Open the clipboard shelf", owner: "clipboard" },
        { name: "picker", does: "Open the emoji and symbol picker", owner: "picker" },
        { name: "ltop", does: "Open ltop, the system monitor", owner: "ltop" },
        { name: "notes", does: "Open the notes", owner: "notes" },
        { name: "clock", does: "Open the clock and the calendar", owner: "clock" },
        { name: "weather", does: "Open the weather", owner: "weather" },
        { name: "stocks", does: "Open the stocks", owner: "stocks" },
        { name: "player", does: "Open the music player", owner: "player" },
        { name: "audio", does: "Open the sound devices and volumes", owner: "audio", module: "volume" },
        { name: "aerial", does: "Open the network and Bluetooth", owner: "aerial" },
        { name: "bridge", does: "Open the phone", owner: "bridge" },
        { name: "panorama", does: "Open the displays", owner: "panorama" },
        { name: "silicon", does: "Open the battery, processor and graphics card", owner: "silicon" },
        { name: "notifications", does: "Open the notifications", owner: "notifications" },
        { name: "llm", does: "Open the chat with the local model", owner: "llm" },
        { name: "theme", does: "Open the themes", owner: "theme" },
        { name: "update", does: "Open the system update", owner: "update" },
        { name: "popup-escape", does: "Close the open popup (Escape, bound while one is open)", act: "escape" },
        { name: "bars", does: "Hide or show all the bars", act: "bars" },
        { name: "lock", does: "Lock the session (the power reel's Lock)", act: "lock" }
    ]
    readonly property var _acts: ({
        escape: () => root.services.escapePressed(),
        bars: () => root.services.barsShown = !root.services.barsShown,
        lock: () => {
            if (root.services.reelActions && !(root.services.lock && root.services.lock.locked))
                root.services.reelActions.firePower("lock");
        }
    })

    function press(name: string): void {
        root.presses = root.presses.concat([name]);
        const row = root.keys.find(k => k.name === name || k.act === name);
        if (!root.services || !row)
            return;
        if (row.act) {
            root._acts[row.act]();
            return;
        }
        const key = row.owner;
        // a module that is switched off (lares.jsonc `modules`) has no popup to open
        if (root.services.moduleOn && !root.services.moduleOn(row.module || key))
            return;
        const o = root.services.focusedOwner(key);
        if (!o)
            return;
        const was = o.popupMine === true;
        o.toggleByKey();
        // a key that OPENED the popup plays its module's glyph, if it has a flourish
        if (!was && o.popupMine === true)
            root._keyFlourish(key, o);
    }

    LazyLoader {
        active: root.enabled
        Variants {
            model: root.keys
            delegate: GlobalShortcut {
                required property var modelData
                appid: "lares"
                name: modelData.name
                description: modelData.does
                onPressed: root.press(modelData.name)
            }
        }
    }
}
