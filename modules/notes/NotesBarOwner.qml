pragma ComponentBehavior: Bound

import QtQuick

import "../common/float"
import "../common/popup"
import "browse"

// =============================================================================
// NotesBarOwner.qml -- the notes popup's owner (docs/contracts/popup_owner.md). The view, the open documents and their undo, the sizes and
// the session are the NotesStore's (`store`, one for every screen: a second one would watch the same folder twice); here are the tunables
// the popup is built with. Everything is written the moment the popup stops being ours.
//
//   openNew()       a new note (lares.jsonc "clicks": "new")
//   springLoad()    a file dragged onto the bar button opens the popup so it can be dropped on it (never on a new note)
//
// THE KEYS HELD (notes.jsonc `holdKeys`, on by default; feedback/notes.md "Scrolling while open"). While the popup is out
// it asks the layer for an EXCLUSIVE keyboard and takes no focus grab, however it was opened: everything typed is the
// note's (no hover first), the compositor's binds still fire, and the pointer is the other windows' -- a click or a wheel
// in the browser beside it reaches the browser and closes nothing (measured on Hyprland 0.57.2: an exclusive layer
// keyboard leaves the pointer alone and a click in a window does not even move the compositor's focus; the old focus grab
// ate a click on the focused window and closed notes, and let a click on another window through with the keys). A window that OPENS, or the focus moved by a keybind, takes the keys as
// for every popup (the engine's KEYS LET GO), and the pointer moving back into the note gives them back.
// tools/dev/notes_keys_env_probe.sh.
// Off, a click opens it with the pulse, and the key with the keyboard held by a focus grab ("keyGrab"): a popup opened by Alt+N has no
// pointer on it, and the pulse would hand the keyboard straight back to whatever window lies under the pointer. A click outside clears
// the grab, which closes the popup.
// =============================================================================
PopupOwner {
    id: owner
    ownerId: "notes"
    ready: !!owner.store
    popup { keys: owner.holdKeys ? "held" : "hoverPulse"; keyMode: owner.holdKeys ? "held" : "keyGrab" }
    onGrabCleared: owner.close()
    onOpening: {
        owner.store.arriveAt(owner._arriveAt !== "" ? owner._arriveAt : owner.openAt);
        owner._arriveAt = "";
    }
    onPopupMineChanged: {
        if (!owner.popupMine && owner.store)
            owner.store.saveAll();
    }
    Component.onDestruction: {
        if (owner.store)
            owner.store.saveAll();
    }

    property var store: null                  // NotesStore
    // "Send to LLM" in a note's menu: offered when the host says the chat is there (`llmEnabled`), and answered by the host, which hands
    // the path to the LLM owner of its own screen.
    property bool llmEnabled: false
    signal sendToLlm(string path)
    // notes.jsonc `holdKeys` (THE KEYS HELD, above)
    property bool holdKeys: true

    // ---- What notes.jsonc says -------------------------------------------------------------------
    // What the popup opens on: "last" | "root" | "new" (NotesStore.arriveAt).
    property string openAt: "last"
    // Escape in an open note goes back to the tiles; closes the popup otherwise.
    property bool escapeBack: false
    // Deleting a note or a group asks first.
    property bool confirmDelete: true
    // What opens a link: "ctrl" | "click".
    property string linkClick: "ctrl"

    // ---- What the popup is built with (the mockup's panel writes these) --------
    property string fontFamily: "Inter"
    property string editorFontFamily: "Inter"
    property real editorBodySize: 12
    property real editorTitleSize: 22
    // Landscape tiles (longer than they are high), three across the default browse size (NotesStore), which is wider than it is tall for that.
    property real minTile: 150
    property real maxTile: 210
    property real tileAspect: 0.7
    property real tileGap: 12
    property real minWidth: 300
    property real minHeight: 280
    // Opening a tile and going back (NotesPopup's morph), and the two-finger
    // swipe that scrubs going back.
    property int morphMs: 320
    property real swipeBackUnits: 900
    property real swipeBackSign: 1

    // ---- the tiles' float -----------------------------------------------------------------------
    property FloatStyle floatStyle: NotesFloatStyle {}

    popupComponent: Component {
        NotesPopup {
            id: notesContent
            store: owner.store
            fontFamily: owner.fontFamily
            editorFontFamily: owner.editorFontFamily
            editorBodySize: owner.editorBodySize
            editorTitleSize: owner.editorTitleSize
            minWidth: owner.minWidth
            minHeight: owner.minHeight
            cornerRadii: owner.engine ? owner.engine.popupCornerRadii : [0, 0, 0, 0]
            morphMs: owner.morphMs
            swipeBackUnits: owner.swipeBackUnits
            swipeBackSign: owner.swipeBackSign
            keys: owner.keys
            Component.onCompleted: owner.adopt(notesContent)
            gridOptions: ({
                    pad: 12,
                    gap: owner.tileGap,
                    minTile: owner.minTile,
                    maxTile: owner.maxTile,
                    aspect: owner.tileAspect,
                    hysteresis: 6
                })
            escapeBack: owner.escapeBack
            confirmDelete: owner.confirmDelete
            linkClick: owner.linkClick
            llmEnabled: owner.llmEnabled
            motionRunning: owner.motionRunning
            floatStyle: owner.floatStyle
            onSendToLlm: path => owner.sendToLlm(path)
            onCloseRequested: owner.close()
        }
    }

    // where this open arrives instead of `openAt` ("" = there)
    property string _arriveAt: ""
    function _openOn(where: string): void {
        owner._arriveAt = where;
        owner.open();
        owner._arriveAt = "";
    }
    // the popup opens on a new note; one that is out already is left as it is
    function openNew(): void {
        owner._openOn("new");
    }
    function springLoad(): void {
        owner._openOn(owner.openAt === "new" ? "root" : owner.openAt);
    }
}
