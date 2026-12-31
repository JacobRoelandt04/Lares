pragma ComponentBehavior: Bound

import QtQuick
import "../../common/popup"
import "components"

// =============================================================================
// SystemUpdateBarOwner.qml -- the system update's owner (docs/contracts/popup_owner.md), and its button (SystemUpdateIcon), which it is
// as big as: the host places THIS item in the island. The run, the parser, the available updates and the askpass pair are the
// SystemUpdateService's (`updates`).
//
// THE VIEW ("quiet" | "normal" | "verbose") is the SERVICE's memory: an open takes it from there (quiet when nothing runs, the run's own
// view while one does, restarts included), and the popup's own changes come back here and go on to it: one memory for the shell, not one
// per screen (SystemUpdateService, "viewMemory").
// =============================================================================
PopupOwner {
    id: owner
    ownerId: "update"
    anchorItem: icon
    ready: !!owner.updates
    onOpening: {
        owner.verbosityMode = owner.updates.openView();
        owner.updates.noteView(owner.verbosityMode);
        // the snapshots the page lists are read again at each open (the service coalesces; null = no snapshots in this shell)
        if (owner.updates.snapshots)
            owner.updates.snapshots.refresh();
    }

    property var updates: null                // SystemUpdateService
    property string verbosityMode: "quiet"
    property string fontFamily: "Audiowide"
    property string orientation: "horizontal"
    readonly property alias button: icon

    implicitWidth: icon.implicitWidth
    implicitHeight: icon.implicitHeight

    // ---- the button -----------------------------------------------------------
    SystemUpdateIcon {
        id: icon
        anchors.fill: parent
        // The archive glyph, coloured by what waits, while idle; while a run goes the assembly of silicon's bar style with
        // the WHOLE RUN's percentage, which the service keeps (the popup may be shut).
        updatesAvailable: owner.updates ? owner.updates.avail.statusCount : 0
        accentAt: owner.updates ? owner.updates.iconAccentAt : 1
        warnAt: owner.updates ? owner.updates.iconWarnAt : 30
        errorAt: owner.updates ? owner.updates.iconErrorAt : 150
        running: owner.updates ? owner.updates.running : false
        percent: owner.updates ? owner.updates.progress.percent : 0
        mark: owner.updates ? owner.updates.progress.mark : "download"
        outcome: owner.updates ? owner.updates.progress.outcome : ""
        active: owner.popupMine
        orientation: owner.orientation
        fontFamily: owner.fontFamily
        onClicked: owner.toggle()
    }

    // ---- the popup --------------------------------------------------------------
    popupComponent: Component {
        SystemUpdatePopup {
            id: content
            backend: owner.updates ? owner.updates.backend : null
            parser: owner.updates ? owner.updates.parser : null
            availableUpdates: owner.updates ? owner.updates.avail : null
            // The snapshots (notch, line, page): the service's, null while the shell has none.
            snapshots: owner.updates ? owner.updates.snapshots : null
            // The service serves the askpass socket; the popup only reads its request.
            askpassServer: owner.updates ? owner.updates.askpassServer : null
            // Outlives this content: the link closes the popup, the lookup goes on.
            urlOpener: owner.updates ? owner.updates.urlOpener : null
            fontFamily: owner.fontFamily
            verbosityMode: owner.verbosityMode
            restView: owner.updates ? owner.updates.idleView() : "quiet"
            groupMin: owner.updates ? owner.updates.settings.list.groupMin : 3
            openCategories: owner.updates ? owner.updates.settings.list.open : []
            onVerbosityModeChanged: {
                owner.verbosityMode = content.verbosityMode;
                // the terminal it goes to by itself while the run waits there is not the view the user chose
                if (owner.updates && !content._terminalAsked && content._viewBefore.length === 0)
                    owner.updates.noteView(content.verbosityMode);
            }
            onStartUpdateRequested: {
                if (owner.updates)
                    owner.updates.startUpdate();
            }
            // The run stopped because no snapshot could be taken: the user goes on without one.
            onStartWithoutSnapshotRequested: {
                if (owner.updates)
                    owner.updates.startUpdate(true);
            }
            // The run is the service's (this content is destroyed when the popup closes).
            onUndoRequested: short => {
                if (owner.updates)
                    owner.updates.startUndo(short);
            }
            // The check of a finished run: nothing more to do in here.
            onCloseRequested: owner.close()
            onRefreshRequested: {
                if (owner.updates)
                    owner.updates.refreshIfStale();
            }
            // The recorder reads what this popup believes, for as long as it lives.
            Component.onCompleted: {
                if (owner.updates)
                    owner.updates.registerPopup(content);
            }
            Component.onDestruction: {
                if (owner.updates && owner.updates.unregisterPopup)
                    owner.updates.unregisterPopup(content);
            }
        }
    }
}
