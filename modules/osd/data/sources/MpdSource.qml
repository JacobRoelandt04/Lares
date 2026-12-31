pragma ComponentBehavior: Bound

import QtQuick
import "../../../common/components"
import "../../../audio/airplay"

// =============================================================================
// MpdSource.qml -- the track card: the media keys, and the player's own track changes.
//
//   media(verb)                "next" | "prev" | "toggle" | "stop": does it on
//                              MPD and asks for a track card
//   others                     () -> the player that has the keys while the backend has no song in play, or null (osd.jsonc media.keys "auto"; below)
//   signal request(var req)    one partial CONTRACT section 1 request
//
// WHAT SHOWS. The song changing while MPD plays (a key, the queue running on,
// another client) -- not the first song the service reports after it connects
// (the baseline), not a song nobody hears. A media key shows the card whatever
// came of it: `next` / `prev` show the new song when it arrives, and when
// nothing arrives (`prev` after three seconds of a song only restarts it, `next`
// on the last song of a non-repeating queue stops) the card is shown anyway
// after `fallbackMs`, with the action on it; `toggle` and `stop` show the card
// with the state they reached.
//
// AIRPLAY. While mpd plays into an AirPlay speaker the sound lags mpd's own facts by the sink's buffer (AirplayDelay.delayMs, 0
// otherwise): a song change that came by itself shows its card that much later, so it arrives with the music. A media key's card
// is the key's own feedback and shows at once. A newer change during the wait replaces the pending card, a stop, a disconnect or a
// key's own card drops it.
//
// THE BACKEND is the player that is on the record (PlayerChoice.player: mpd, or another program's), or mpd alone (osd.jsonc media.keys "mpd").
// It may change under way: what the new one plays by then is a baseline, not a song change.
//
// NOTHING ON THE RECORD (`others`). It plays or is paused in a song: the keys are its. Else the key goes to what `others()` names (a video in a
// browser, which never gets onto the record), and the card says what that one has. Nobody at all: the key is the backend's again.
//
// The card's `art` is the song's cover URL. A cover that was not on disk yet
// lands a moment later (`coverArtResolved`): the same request goes out again,
// in place, with the picture in it.
//
// `live: false` has no MPD: simulateReady(state, songId) is the baseline,
// simulateSong(song, state) the service saying a different song is current,
// simulateState(state) the play state moving. `backend` hands in the shell's
// own MpdService.
// =============================================================================
Item {
    id: root

    property bool live: true
    property var backend: null
    property int fallbackMs: 450

    signal request(var req)

    // The facts, as the service reads them (simulated or live).
    property var _song: null           // { id, title, artist, album, file, coverUrl }
    property string _state: "stop"
    property int _lastId: -2           // -2 = nothing read yet
    property string _action: ""        // the verb a key is waiting on
    property bool _answered: false
    property string _shownFile: ""
    property string _shownArt: "x"
    property bool _shownByKey: false

    // ---- observers --------------------------------------------------------------
    function _observeSong(song, state) {
        root._song = song;
        root._state = state;
        const id = song ? song.id : -1;
        const first = root._lastId === -2;
        const changed = id !== root._lastId;
        root._lastId = id;
        if (first || !changed || !song)
            return;
        // A song that comes up while stopped or paused is not a track change
        // anybody hears -- unless a key asked for it.
        if (state !== "play" && root._action === "")
            return;
        if (root._action === "" && AirplayDelay.delayMs > 0) {
            root._pendingId = id;
            lag.interval = AirplayDelay.delayMs;
            lag.restart();
            return;
        }
        root._dropPending();
        root._emit(root._action, root._action !== "");
    }

    // A card waiting for the sound (AirPlay): the song it is for, so the answer is dropped if that is no longer the song.
    property int _pendingId: -1
    function _dropPending() {
        lag.stop();
        root._pendingId = -1;
    }
    Timer {
        id: lag
        onTriggered: {
            const id = root._pendingId;
            root._pendingId = -1;
            if (id >= 0 && root._song && root._song.id === id && root._state === "play")
                root._emit("", false);
        }
    }

    function _observeState(state) {
        root._state = state;
        if (state === "stop")
            root._dropPending();
        if (root._action === "toggle" || root._action === "stop")
            root._emit(root._action, true);
    }

    // `byKey`: the card is a media key's, or updates one that is.
    function _emit(action, byKey) {
        const s = root._song;
        if (!s)
            return;
        if (action !== "")
            root._answered = true;
        root._shownFile = s.file || "";
        root._shownArt = s.coverUrl || "";
        root._shownByKey = byKey;
        root.request({
            kind: "track",
            key: "track",
            source: action !== "" ? "key" : "external",
            event: byKey ? "key" : "change",
            track: {
                title: s.title || "",
                artist: s.artist || "",
                album: s.album || "",
                art: s.coverUrl || "",
                state: root._state,
                action: action
            }
        });
    }

    // A cover that arrived after the card went out.
    function _artLanded(file) {
        const s = root._song;
        if (!s || s.file !== file || root._shownFile !== file)
            return;
        if ((s.coverUrl || "") === root._shownArt || !s.coverUrl)
            return;
        root._emit("", root._shownByKey);
    }

    // ---- the media keys -----------------------------------------------------------
    function media(verb) {
        if (["next", "prev", "toggle", "stop"].indexOf(verb) < 0)
            return false;
        const other = root.others !== null && !root._inPlay() ? root.others() : null;
        if (other) {
            root._act(other, verb);
            otherSettle.verb = verb;
            otherSettle.player = other;
            otherSettle.restart();
            return true;
        }
        return root._mpdKey(verb);
    }

    function _mpdKey(verb) {
        if (root.live) {
            const m = root._svc;
            if (!m || !m.connected)
                return false;
            root._act(m, verb);
        }
        root._dropPending();
        root._action = verb;
        root._answered = false;
        settle.restart();
        return true;
    }

    function _act(m, verb) {
        if (verb === "next") m.next();
        else if (verb === "prev") m.prev();
        else if (verb === "toggle") m.toggle();
        else m.stop();
    }

    // ---- another player (the header) ------------------------------------------------
    property var others: null

    // The backend has a song in play: it plays, or is paused in one.
    function _inPlay() {
        const m = root.live ? root._svc : null;
        return !!m && m.connected && m.playState !== "stop" && !!m.current;
    }
    // A moment for it to answer, then its card.
    Timer {
        id: otherSettle
        property var player: null
        property string verb: ""
        interval: root.fallbackMs
        onTriggered: {
            const p = otherSettle.player;
            otherSettle.player = null;
            if (!p || !p.current)
                return;
            root.request({
                kind: "track", key: "track", source: "key", event: "key",
                track: { title: p.current.title, artist: p.current.artist, album: p.current.album, art: p.current.coverUrl, state: p.playState, action: otherSettle.verb }
            });
        }
    }

    // A key's answer window: `next` / `prev` are answered by the song change,
    // `toggle` / `stop` by the state change; if neither came, the card is shown
    // with what is there. Then the key's claim on the next change ends.
    Timer {
        id: settle
        interval: root.fallbackMs
        onTriggered: {
            if (!root._answered && root._song)
                root._emit(root._action, true);
            root._action = "";
        }
    }

    // ---- the live half --------------------------------------------------------------
    // THE FALLBACK. A source with no backend can build a service of its own (an MpdService). SHELL-HOSTED
    // (CONTRACT section 4): the backend is the shell's one MpdService, injected, and a null one means the
    // feature is ABSENT -- a hosted source never builds a service of its own -- said once in the log,
    // because it is a wiring fault, not a state.
    property bool shellHosted: false
    // How many services this source has built for itself (a probe reads it; nothing binds to it).
    property int builds: 0
    Component.onCompleted: {
        if (root.shellHosted && root.live && root.backend === null)
            console.warn("OsdService: shell-hosted but the mpd source got no backend; it stays absent (it does not build its own MpdService)");
    }

    Loader {
        id: loader
        active: root.live && root.backend === null && !root.shellHosted
        sourceComponent: MpdService {}
        onLoaded: root.builds++
    }
    readonly property var _svc: root.backend !== null ? root.backend : loader.item

    on_SvcChanged: {
        root._dropPending();
        root._lastId = -2;
        if (root.live && root._svc && root._svc.current)
            root._observeSong(root._svc.current, root._svc.playState);
    }

    Connections {
        target: root.live ? root._svc : null
        ignoreUnknownSignals: true
        function onSongChanged() {
            root._observeSong(root._svc.current, root._svc.playState);
        }
        function onPlayStateChanged() {
            root._observeState(root._svc.playState);
        }
        function onCoverArtResolved(file) {
            root._song = root._svc.current;
            root._artLanded(file);
        }
        function onConnectedChanged() {
            // A (re)connection re-reads the song: that is a baseline, not a track change.
            if (!root._svc.connected) {
                root._lastId = -2;
                root._dropPending();
            }
        }
    }

    // ---- simulation (live: false) ------------------------------------------------------
    function simulateReady(state, songId) {
        root._observeSong({ id: songId, title: "", artist: "", album: "", file: "", coverUrl: "" }, state);
    }
    function simulateSong(song, state) {
        root._observeSong(song, state);
    }
    function simulateState(state) {
        root._observeState(state);
    }
}
