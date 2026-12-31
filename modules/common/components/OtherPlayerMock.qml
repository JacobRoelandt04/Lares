import QtQuick
import Quickshell.Services.Mpris

// OtherPlayerMock.qml -- a player that is on no bus: MprisPlayer's members as plain properties, with a clock of its own, for mockups, mock shells
// and probes (OtherPlayer's `source`). `songs` is what next() and previous() walk through: [{ title, artist, album, art, length, url }].
QtObject {
    id: root

    property string dbusName: "org.mpris.MediaPlayer2.spotify"
    property string identity: "Spotify"
    property string desktopEntry: ""
    property var songs: [
        { title: "Slow Tide", artist: "The Paper Boats", album: "Harbour Lights", length: 214 },
        { title: "Lanterns", artist: "The Paper Boats", album: "Harbour Lights", length: 187 },
        { title: "Northbound", artist: "Mira Lund", album: "Station to Sea", length: 243 },
        { title: "One Take", artist: "Mira Lund", album: "", length: 158 }
    ]
    property int at: 0
    property int playbackState: MprisPlaybackState.Stopped
    readonly property bool isPlaying: root.playbackState === MprisPlaybackState.Playing
    property var metadata: root.metadataOf(root.songs[root.at])
    property bool canControl: true
    property bool canPlay: true
    property bool canPause: true
    readonly property bool canTogglePlaying: root.playbackState === MprisPlaybackState.Playing ? root.canPause : root.canPlay
    property bool canSeek: true
    property bool canGoNext: root.at < root.songs.length - 1
    property bool canGoPrevious: root.at > 0
    property bool positionSupported: true
    property bool volumeSupported: true
    property real volume: 1
    property bool shuffleSupported: true
    property bool shuffle: false
    property bool loopSupported: true
    property int loopState: MprisLoopState.None

    property real position: 0

    function metadataOf(s: var): var {
        if (!s)
            return {};
        const m = { "xesam:title": s.title || "", "xesam:album": s.album || "", "mpris:artUrl": s.art || "", "xesam:url": s.url || "" };
        if (s.artist)
            m["xesam:artist"] = [s.artist];
        if (s.length > 0)
            m["mpris:length"] = s.length * 1e6;
        return m;
    }
    function play(): void { root.playbackState = MprisPlaybackState.Playing; }
    function pause(): void { root.playbackState = MprisPlaybackState.Paused; }
    function stop(): void { root.playbackState = MprisPlaybackState.Stopped; root.position = 0; }
    function _go(i: int): void { root.at = i; root.position = 0; }
    function next(): void { root._go(root.at + 1); }
    function previous(): void { root._go(root.at - 1); }

    property Timer _clock: Timer {
        interval: 50
        repeat: true
        running: root.playbackState === MprisPlaybackState.Playing
        property real was: 0
        onRunningChanged: was = Date.now()
        onTriggered: {
            const now = Date.now();
            root.position += (now - was) / 1000;
            was = now;
            const s = root.songs[root.at];
            if (s && s.length > 0 && root.position >= s.length) {
                if (root.canGoNext)
                    root.next();
                else
                    root.stop();
            }
        }
    }
}
