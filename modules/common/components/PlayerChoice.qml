pragma ComponentBehavior: Bound

import QtQuick
import QtQml
import "PlayerRules.js" as Rules

// =============================================================================
// PlayerChoice.qml -- which player is on the record. The shell has one (ShellServices.players), and everything that shows music or takes a media
// key binds to its `player`: mpd's service, or an OtherPlayer.
//
//   mpd        MpdService, its mock, or null (the module is off)
//   source     the bus's players as a model (Mpris.players), or null: mpd alone
//   player     the one that has it, never undefined; null when there is nobody
//   choices    [{ id, name, playing }], mpd first: whoever may be chosen by hand
//   pick(id)   the hand's choice
//   hold       true: it stays where it is (the popup's library is out: a record that left would take the list from under the hand)
//   keyTarget  the player a media key means when nothing is on the record: also a browser, which never gets onto it by itself
//
// Whose turn it is: PlayerRules.choose. A program that pauses for a moment between two songs does not lose the record to another that was
// playing all along (`yieldMs`); one that BEGINS after the pause has it at once.
// =============================================================================
Item {
    id: root

    property var mpd: null
    property var source: null
    property var apps: null
    property var covers: null
    property bool browsers: false
    property var ignore: []
    property bool hold: false
    property int yieldMs: 1200

    readonly property var player: root._other !== null ? root._other : root.mpd
    readonly property string currentId: root._other !== null ? root._now : root.mpd ? "mpd" : ""
    // The one on the record is a browser: what a page is called is nobody's business on a locked screen.
    readonly property bool browser: root._other !== null && root._other.kind === "browser"
    readonly property var choices: root._choices
    // Every OtherPlayer, ignored ones too (a probe reads it).
    readonly property var all: root._all

    property var _all: []
    property var _other: null
    property string _now: ""
    property var _pick: null
    property var _choices: []
    // The order in which players began to play (`_since[id]`, kept after they stop), and where that count stood when the one on the record
    // went quiet (-1: it plays). `_playing[id]`: it plays now; `_endedAt[id]`: when it last stopped.
    property int _count: 0
    property int _quietAt: -1
    property var _since: ({})
    property var _playing: ({})
    property var _endedAt: ({})

    function pick(id: string): void {
        if (!root._choices.some(c => c.id === id))
            return;
        root._pick = { id: id, at: root._count };
        root._seat(id);
        root.look();
    }
    function keyTarget(): var {
        const may = root._here().filter(p => p.inPlay && (p.kind === "app" || p.kind === "browser"));
        may.sort((a, b) => (b.playing ? 1 : 0) - (a.playing ? 1 : 0) || (root._since[b.playerId] || 0) - (root._since[a.playerId] || 0));
        return may.length > 0 ? may[0] : null;
    }

    function _mpdHasSong(): bool {
        return !!root.mpd.current && root.mpd.playState !== "stop";
    }
    // the players on the bus, each program once
    function _here(): var {
        const ids = root._all.map(p => p.playerId);
        return root._all.filter(p => !Rules.twin(p.playerId, ids));
    }
    function _list(): var {
        const out = [];
        if (root.mpd && root.mpd.connected)
            out.push({ id: "mpd", name: "mpd", inPlay: root._mpdHasSong(), playing: root.mpd.playing === true, since: root._since.mpd || 0 });
        for (const p of root._here())
            if (p.kind === "app" || (p.kind === "browser" && root.browsers))
                out.push({ id: p.playerId, name: p.name, inPlay: p.inPlay, playing: p.inPlay && p.playing, since: root._since[p.playerId] || 0 });
        return out;
    }
    // Called after anything moved, once per turn of the event loop: a state read half-way through a change is nobody's.
    function look(): void {
        Qt.callLater(root._look);
    }
    function _look(): void {
        root._decide(false);
    }
    function _decide(waited: bool): void {
        const list = root._list();
        for (const p of list) {
            // the breath between two songs is no new beginning
            if (p.playing && !root._playing[p.id] && Date.now() - (root._endedAt[p.id] || 0) > root.yieldMs)
                p.since = root._since[p.id] = ++root._count;
            if (!p.playing && root._playing[p.id])
                root._endedAt[p.id] = Date.now();
            root._playing[p.id] = p.playing;
        }
        const here = list.find(p => p.id === root._now);
        if (here && here.playing)
            root._quietAt = -1;
        else if (root._quietAt < 0)
            root._quietAt = root._count;
        root._sayChoices(list);

        const next = Rules.choose(list, root._now, root._pick);
        if (next === root._now) {
            yielding.stop();
            return;
        }
        if (here && root.hold && (here.inPlay || here.id === "mpd"))
            return;
        // Off the bus: there is nothing to wait for. Between two songs: only for one that began since.
        const p = list.find(o => o.id === next);
        if (here && !waited && !(p && p.playing && p.since > root._quietAt)) {
            if (!yielding.running)
                yielding.start();
            return;
        }
        root._seat(next);
    }
    function _sayChoices(list: var): void {
        const out = [];
        const seen = {};
        for (const p of list) {
            if (!p.inPlay && p.id !== "mpd")
                continue;
            seen[p.name] = (seen[p.name] || 0) + 1;
            out.push({ id: p.id, name: seen[p.name] > 1 ? p.name + " " + seen[p.name] : p.name, playing: p.playing });
        }
        if (JSON.stringify(out) !== JSON.stringify(root._choices))
            root._choices = out;
    }
    Timer {
        id: yielding
        interval: root.yieldMs
        onTriggered: root._decide(true)
    }
    function _seat(id: string): void {
        yielding.stop();
        root._quietAt = -1;
        if (root._pick && root._pick.id !== id)
            root._pick = null;
        root._now = id;
        // a bridge that says mpd over again sits on the bus under this very name
        root._other = id === "mpd" ? null : root._all.find(p => p.playerId === id) || null;
    }

    Connections {
        target: root.mpd
        ignoreUnknownSignals: true
        function onPlayStateChanged(): void { root.look(); }
        function onCurrentChanged(): void { root.look(); }
        function onConnectedChanged(): void { root.look(); }
    }
    onMpdChanged: root.look()
    onBrowsersChanged: root.look()
    onHoldChanged: root.look()

    Instantiator {
        model: root.source
        delegate: OtherPlayer {
            id: other
            required property var modelData
            source: other.modelData
            apps: root.apps
            covers: root.covers
            ignore: root.ignore
            onPlayStateChanged: root.look()
            onCurrentChanged: root.look()
            onKindChanged: root.look()
            onNameChanged: root.look()
        }
        onObjectAdded: (index, object) => {
            root._all = root._all.concat([object]);
            root.look();
        }
        onObjectRemoved: (index, object) => {
            root._all = root._all.filter(p => p !== object);
            delete root._since[object.playerId];
            delete root._playing[object.playerId];
            delete root._endedAt[object.playerId];
            // now, not in the next turn: the object is about to be destroyed under everything bound to it
            if (root._other === object) {
                root._other = null;
                root._now = "";
            }
            root.look();
        }
    }
}
