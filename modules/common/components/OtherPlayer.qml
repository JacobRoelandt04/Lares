pragma ComponentBehavior: Bound

import QtQuick
import Quickshell.Services.Mpris
import "PlayerRules.js" as Rules

// =============================================================================
// OtherPlayer.qml -- one player of the session bus (MPRIS: Spotify, VLC, ...) with MpdService's surface, so that whatever shows or drives
// mpd shows and drives it: the bar's disc, the player popup, the OSD's track card, the lock's slot, the media keys. PlayerChoice makes
// one of these for every player there is.
//
// WHAT IT HAS NOT GOT is a queue and a library: `hasLibrary` is false (the popup keeps its sidebar in), `queue` stays empty. The can* say which
// buttons the program answers; MpdService has none of them, and a reader takes undefined for yes.
//
// A SONG IS TAKEN WHEN IT HAS SETTLED. A program says a new song in pieces (the title, then the artist and the album, the cover last),
// and every piece read as a song would bring a record of its own. So a change waits `settleMs`; more about the same song keeps its id.
// Between two songs many programs say "stopped" for a moment, or name none: the song goes only after `goneMs` of that.
//
// THE POSITION is Quickshell's: read once from the program, then counted, because MPRIS never announces it. It is copied into `elapsed`
// on a frame clock that runs only while something shows it (MpdService's holdTick) and the song plays.
// =============================================================================
Item {
    id: root

    // The MprisPlayer (or a stand-in with the same members, OtherPlayerMock).
    required property var source
    // app(id) -> { name, categories } (AppLookup), or null.
    property var apps: null
    // The covers a program only gives an address for (WebCovers), or null: such a song has none.
    property var covers: null
    property var ignore: []
    property int settleMs: 200
    property int goneMs: 700
    // How long a song waits for its cover to come down before its record goes on without.
    property int coverWaitMs: 1500

    // ---- who it is ----
    readonly property string playerId: Rules.busName(root.source.dbusName)
    readonly property var _app: root.apps && root.source.desktopEntry ? root.apps.app(root.source.desktopEntry) : null
    readonly property var _facts: ({ bus: root.source.dbusName, desktopEntry: root.source.desktopEntry, identity: root.source.identity,
                                     categories: root._app ? root._app.categories : [] })
    readonly property string kind: Rules.ignored(root._facts, root.ignore) ? "ignored" : Rules.kindOf(root._facts)
    readonly property string name: root.source.identity || (root._app ? root._app.name : "") || root.playerId.split(".")[0]
    readonly property var streamWords: Rules.streamWords(root._facts)

    // ---- MpdService's state ----
    readonly property bool connected: true
    readonly property bool hasLibrary: false
    readonly property string playState: root.source.playbackState === MprisPlaybackState.Playing ? "play"
        : root.source.playbackState === MprisPlaybackState.Paused ? "pause" : "stop"
    readonly property bool playing: root.playState === "play"
    readonly property bool inPlay: root.playState !== "stop" && root.current !== null
    property var current: null
    property int songId: -1
    readonly property int songPos: -1
    readonly property real duration: root.current ? root.current.duration : 0
    property real elapsed: 0
    readonly property var queue: []
    readonly property int queueLength: 0
    readonly property real albumProgress: 0
    readonly property var fidelity: null
    readonly property real volume: root.source.volumeSupported ? root.source.volume : 1
    readonly property bool shuffleMode: root.canShuffle && root.source.shuffle
    readonly property bool repeatOn: root.canRepeat && root.source.loopState !== MprisLoopState.None
    readonly property bool singleOn: root.canRepeat && root.source.loopState === MprisLoopState.Track

    readonly property bool canPlay: root.source.canTogglePlaying
    readonly property bool canNext: root.source.canGoNext
    readonly property bool canPrev: root.source.canGoPrevious || root.canSeek
    readonly property bool canSeek: root.source.canSeek && root.source.positionSupported && root.duration > 0
    readonly property bool canShuffle: root.source.canControl && root.source.shuffleSupported
    readonly property bool canRepeat: root.source.canControl && root.source.loopSupported

    signal songChanged(int songId)
    signal coverArtResolved(string file, string url)

    // ---- the controls ----
    function play(): void {
        if (!root.playing && root.source.canPlay)
            root.source.play();
    }
    function pause(): void {
        if (root.playing && root.source.canPause)
            root.source.pause();
    }
    function toggle(): void {
        if (root.playing)
            root.pause();
        else
            root.play();
    }
    function stop(): void {
        if (root.playState !== "stop" && root.source.canControl)
            root.source.stop();
    }
    function next(): void {
        if (root.source.canGoNext)
            root.source.next();
    }
    // Where the program takes no "previous" (a single film) the song starts again.
    function prev(): void {
        if (root.source.canGoPrevious)
            root.source.previous();
        else
            root.seek(0);
    }
    function seek(sec: real): void {
        if (!root.canSeek)
            return;
        root.source.position = Math.max(0, Math.min(root.duration, sec));
        root._readPosition();
    }
    function setVolume(v: real): void {
        if (root.source.canControl && root.source.volumeSupported)
            root.source.volume = Math.max(0, Math.min(1, v));
    }
    function setShuffleMode(on: bool): void {
        if (root.canShuffle)
            root.source.shuffle = on;
    }
    // mpd's repeat and single are two switches, MPRIS has one with three stands: each call moves it as far as that switch says.
    function setRepeat(on: bool): void {
        if (root.canRepeat && on !== root.repeatOn)
            root.source.loopState = on ? MprisLoopState.Playlist : MprisLoopState.None;
    }
    function setSingle(on: bool): void {
        if (root.canRepeat && on !== root.singleOn)
            root.source.loopState = on ? MprisLoopState.Track : MprisLoopState.Playlist;
    }
    function coverUrlFor(file: string): string {
        return root.current && root.current.file === file ? root.current.coverUrl : "";
    }

    // ---- the song ----
    property int _ids: 0
    function _take(): void {
        const s = root.playState === "stop" ? null : Rules.songOf(root.source.metadata, root._ids + 1, root.playerId);
        if (s === null) {
            if (root.current !== null && !gone.running)
                gone.start();
            return;
        }
        gone.stop();
        const same = Rules.sameSong(root.current, s);
        if (same) {
            s.id = root.current.id;
            s.file = root.current.file;
        }
        s.coverUrl = root._coverOf(s.art);
        s.coverPending = s.coverUrl === "" && !!root.covers && root.covers.coming(s.art) && (!same || root.current.coverPending);
        if (same && s.coverUrl === root.current.coverUrl && s.duration === root.current.duration && s.coverPending === root.current.coverPending)
            return;
        if (s.coverPending && !same)
            coverWait.restart();
        const landed = same && s.coverUrl !== "" && s.coverUrl !== root.current.coverUrl;
        root.current = s;
        root._readPosition();
        if (!same) {
            root._ids = s.id;
            root.songId = s.id;
            root.songChanged(s.id);
        }
        if (landed)
            root.coverArtResolved(s.file, s.coverUrl);
    }
    function _coverOf(art: string): string {
        if (art === "")
            return "";
        if (/^https?:/i.test(art))
            return root.covers ? root.covers.coverFor(art) : "";
        return art.charAt(0) === "/" ? "file://" + encodeURI(art).replace(/#/g, "%23").replace(/\?/g, "%3F") : art;
    }
    Timer {
        id: settle
        interval: root.settleMs
        onTriggered: root._take()
    }
    Timer {
        id: gone
        interval: root.goneMs
        onTriggered: {
            root.current = null;
            root.songId = -1;
        }
    }
    // The record goes on without its picture; the picture still lands on it when it comes.
    Timer {
        id: coverWait
        interval: root.coverWaitMs
        onTriggered: {
            if (root.current && root.current.coverPending)
                root.current = Object.assign({}, root.current, { coverPending: false });
        }
    }
    Connections {
        target: root.source
        ignoreUnknownSignals: true
        function onMetadataChanged(): void { settle.restart(); }
        function onPositionChanged(): void { root._readPosition(); }
    }
    Connections {
        target: root.covers
        ignoreUnknownSignals: true
        function onResolved(address: string): void {
            if (root.current && root.current.art === address)
                root._take();
        }
    }
    onPlayStateChanged: {
        root._readPosition();
        settle.restart();
    }
    Component.onCompleted: root._take()

    // ---- the position ----
    function _readPosition(): void {
        const p = root.source.positionSupported ? root.source.position : 0;
        root.elapsed = Math.max(0, root.duration > 0 ? Math.min(root.duration, p) : p);
    }
    property var _holders: []
    property int tickHolds: 0
    readonly property alias ticking: tick.running
    function holdTick(who: var): void {
        if (!who || root._holders.indexOf(who) >= 0)
            return;
        root._holders.push(who);
        root.tickHolds = root._holders.length;
        root._readPosition();
    }
    function releaseTick(who: var): void {
        const i = root._holders.indexOf(who);
        if (i < 0)
            return;
        root._holders.splice(i, 1);
        root.tickHolds = root._holders.length;
    }
    FrameAnimation {
        id: tick
        running: root.tickHolds > 0 && root.playing
        onTriggered: root._readPosition()
    }
}
