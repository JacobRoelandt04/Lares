pragma ComponentBehavior: Bound

import QtQuick
import "../../common/popup"
import "components"

// =============================================================================
// PlayerBarOwner.qml -- the audio player's owner (docs/contracts/popup_owner.md). The player itself is the shell's (PlayerChoice.player: mpd or
// another program's, also read by the OSD's track card and the lock); here are the three things a popup forgets on its own: the view last
// chosen, whether the sidebar was out, and which panel it showed.
//
// `sharedFlags.popupOpen` tells the OSD's service, which holds the now-playing card back while the popup is up (OsdService.playerOpen).
// =============================================================================
PopupOwner {
    id: owner
    ownerId: "player"
    ready: !!owner.player
    // the library is out over mpd's record: the record stays where it is (PlayerChoice.hold)
    sharedFlags: ({ popupOpen: owner.popupMine, libraryOut: owner.popupMine && owner.browseOpen && owner.viewMode !== "mini" })
    onOpening: {
        if (owner.openRemember)
            return;
        owner.viewMode = owner.openView;
        owner.browseOpen = owner.openSidebar;
        owner.browsePanel = owner.openPanel;
    }

    property var player: null                 // MpdService | OtherPlayer | PlayerMockRun
    property var choice: null                 // PlayerChoice: who else there is, for the name on the card; null: nobody
    // HOW IT OPENS (player.jsonc open): the first open is these three; after it the popup comes back as it was left, unless
    // `openRemember` is false, when every open is these three again.
    property string openView: "player"
    property bool openSidebar: false
    property string openPanel: "queue"
    property bool openRemember: true
    property string viewMode: owner.openView
    property bool browseOpen: owner.openSidebar
    property string browsePanel: owner.openPanel
    property string fontFamily: "Audiowide"
    // The viewfinder's sparks follow the MUSIC, which costs a recorder on the daemon's own
    // PipeWire stream while the popup is open and the song plays (about a process and 25 MB):
    // the module that opens the popup decides whether that is worth it (the popup's own words).
    property bool levelTapEnabled: true
    // What the popup does by itself and how its library opens (player.jsonc autoplay, holdForRecord, library): handed on.
    property bool autoplay: true
    property bool holdForRecord: true
    property string libraryGrouping: "albums"
    property var librarySort: ({ albums: "artist", artists: "name", genres: "name", playlists: "order" })
    property bool libraryAscending: true
    property bool libraryLooseArtists: false

    // Its three states are written back on every change, so the next open starts where this one ended.
    popupComponent: Component {
        AudioPlayerPopup {
            id: content
            player: owner.player
            choice: owner.choice
            fontFamily: owner.fontFamily
            levelTapEnabled: owner.levelTapEnabled
            autoplayOnQueue: owner.autoplay
            holdPlaybackUntilDown: owner.holdForRecord
            libraryGrouping: owner.libraryGrouping
            librarySort: owner.librarySort
            libraryAscending: owner.libraryAscending
            libraryLooseArtists: owner.libraryLooseArtists
            viewMode: owner.viewMode
            browseOpen: owner.browseOpen
            browsePanel: owner.browsePanel
            onViewModeChanged: owner.viewMode = content.viewMode
            onBrowseOpenChanged: owner.browseOpen = content.browseOpen
            onBrowsePanelChanged: owner.browsePanel = content.browsePanel
        }
    }
}
