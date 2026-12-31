import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.Mpris

import "modules/common/components"
import "modules/osd/data/sources"

// tools/dev/qml/player_others_probe.qml -- other programs' players on a real (private) bus: PlayerChoice, OtherPlayer, WebCovers and the media keys of
// MpdSource (tools/dev/player_others_probe.sh runs it, player_others_bus.py plays the programs). mpd is a stub. Prints "PLO ok|FAIL <name>"
// and "PLO RESULT PASS|FAIL (n/n checks)".
Scope {
    id: root
    readonly property string fifo: Quickshell.env("PLO_FIFO") || ""
    readonly property string logPath: Quickshell.env("PLO_LOG") || ""
    property int fails: 0
    property int checks: 0
    function check(name: string, ok: bool, detail: string): void {
        root.checks++;
        if (!ok)
            root.fails++;
        console.log("PLO " + (ok ? "ok  " : "FAIL") + " " + name + (ok ? "" : "  [" + detail + "]"));
    }

    QtObject {
        id: daemon
        property bool connected: true
        property string playState: "stop"
        readonly property bool playing: daemon.playState === "play"
        property var current: null
        property var calls: []
        function play(): void { daemon.playState = "play"; }
        function toggle(): void { daemon.calls = daemon.calls.concat(["toggle"]); daemon.playState = daemon.playing ? "pause" : "play"; }
        function next(): void { daemon.calls = daemon.calls.concat(["next"]); }
    }
    readonly property var mpdSong: ({ id: 1, title: "Mpd's own", artist: "A", album: "B", file: "x", coverUrl: "" })

    WebCovers {
        id: webCovers
        maxBytes: 200000
    }
    AppLookup { id: appLookup }
    PlayerChoice {
        id: choice
        mpd: daemon
        source: Mpris.players
        apps: appLookup
        covers: webCovers
        ignore: ["kdeconnect"]
    }
    property var songs: []
    property var cards: []
    MpdSource {
        id: osd
        live: true
        shellHosted: true
        backend: choice.player
        others: () => choice.keyTarget()
        onRequest: req => root.cards = root.cards.concat([req])
    }
    QtObject { id: holder }

    // every id that had the record, and every song it was asked to show, in order
    property var seats: []
    Connections {
        target: choice
        function onCurrentIdChanged(): void { root.seats = root.seats.concat([choice.currentId]); }
    }
    Connections {
        target: choice.player
        ignoreUnknownSignals: true
        function onSongChanged(id: int): void { root.songs = root.songs.concat([choice.player.current.title + "/" + choice.player.current.album]); }
    }

    // ---- the bus's side ----
    property string said: ""
    Process {
        id: teller
        property var queue: []
        onExited: teller.pump()
        function pump(): void {
            if (teller.running || teller.queue.length === 0)
                return;
            teller.command = ["sh", "-c", 'printf "%s\\n" "$1" > "$2"', "sh", teller.queue.shift(), root.fifo];
            teller.running = true;
        }
    }
    function tell(line: string): void { teller.queue.push(line); teller.pump(); }
    Process {
        id: reader
        stdout: StdioCollector { onStreamFinished: root.said = text }
    }
    Timer {
        interval: 100
        repeat: true
        running: root.fifo !== ""
        onTriggered: if (!reader.running) { reader.command = ["cat", root.logPath]; reader.running = true; }
    }
    function heard(line: string): bool { return root.said.split("\n").indexOf(line) >= 0; }
    function count(line: string): int { return root.said.split("\n").filter(l => l === line).length; }

    // ---- steps: act, wait for cond, then judge ----
    property var steps: []
    property int at: -1
    property real began: 0
    function step(name: string, act: var, cond: var, judge: var): void { root.steps.push({ name: name, act: act, cond: cond, judge: judge }); }
    function after(ms: int): var { return () => Date.now() - root.began > ms; }
    function facts(): string {
        const p = choice.player;
        return JSON.stringify({ id: choice.currentId, seats: root.seats, choices: choice.choices, state: p ? p.playState : "", current: p ? p.current : null, songs: root.songs, cards: root.cards, mpd: daemon.calls });
    }
    Timer {
        interval: 20
        repeat: true
        running: root.at >= 0
        onTriggered: {
            const s = root.steps[root.at];
            const ok = s.cond();
            if (!ok && Date.now() - root.began < 8000)
                return;
            root.check(s.name, ok && (!s.judge || s.judge()), (ok ? "" : "never came: ") + root.facts());
            root.next();
        }
    }
    function next(): void {
        root.at++;
        if (root.at >= root.steps.length) {
            root.at = -1;
            console.log("PLO RESULT " + (root.fails === 0 ? "PASS" : "FAIL") + " (" + (root.checks - root.fails) + "/" + root.checks + " checks)");
            Qt.callLater(Qt.quit);
            return;
        }
        root.began = Date.now();
        root.steps[root.at].act();
    }

    Component.onCompleted: {
        if (root.fifo === "") {
            console.log("PLO RESULT PASS (not driven: no runner env)");
            Qt.callLater(Qt.quit);
            return;
        }
        const is = id => () => choice.currentId === id;
        const S = "spotify", V = "vlc.instance9", F = "firefox.instance_1_7";

        root.step("alone: mpd has the record, and nobody else is named", () => {}, root.after(300), () => choice.player === daemon && choice.currentId === "mpd" && choice.choices.length === 1);
        root.step("a program that is stopped is no choice", () => root.tell("add spotify Spotify -"), () => choice.all.length === 1, () => choice.player === daemon && choice.choices.length === 1);
        root.step("it begins to play: it has the record", () => {
            daemon.current = root.mpdSong; daemon.playState = "pause"; root.seats = [];
            root.tell("song spotify First|Band|Album|WEB/slow.png|100"); root.tell("state spotify Playing");
        }, is(S), () => choice.player.playing && choice.player.hasLibrary === false && choice.choices.map(c => c.name).join() === "mpd,Spotify");
        root.step("a song said in three pieces is one song, whole", () => {}, () => choice.player.current && choice.player.current.album !== "" && choice.player.duration === 100,
            () => choice.player.current.title === "First" && choice.player.current.artist === "Band");
        root.step("its cover is waited for, then it is a file of the cache", () => {}, () => choice.player.current.coverUrl !== "",
            () => choice.player.current.coverPending === false && /^file:\/\/.*\/web-covers\/[0-9a-f]{32}\.png$/.test(choice.player.current.coverUrl) && root.count("GET /slow.png") <= 1);
        root.step("the position counts while it is held, and only then", () => choice.player.holdTick(holder), () => choice.player.ticking && choice.player.elapsed > 0.2, () => { choice.player.releaseTick(holder); return !choice.player.ticking; });
        root.step("seek reaches it, and shows at once", () => choice.player.seek(42), () => root.heard("spotify SetPosition 42"), () => choice.player.elapsed >= 42 && choice.player.elapsed < 45);

        root.step("a song of its own accord: one song, one card", () => { root.songs = []; root.cards = []; root.tell("song spotify Other|Band|Album|WEB/good.png|90"); },
            () => root.cards.length > 0 && choice.player.current.coverUrl !== "", () => root.songs.length === 1 && root.songs[0] === "Other/Album" && root.cards[0].track.title === "Other" && root.cards[0].source === "external");
        root.step("the media key goes to who has the record, its card is the new song", () => { root.cards = []; daemon.calls = []; osd.media("next"); }, () => root.cards.length > 0,
            () => root.heard("spotify Next") && daemon.calls.length === 0 && root.cards[0].track.title === "Second" && root.cards[0].track.action === "next");
        root.step("shuffle and repeat are its own", () => { choice.player.setShuffleMode(true); choice.player.setRepeat(true); choice.player.setSingle(false); choice.player.setSingle(true); }, () => root.heard("spotify Set LoopStatus Track"),
            () => root.heard("spotify Set Shuffle 1") && choice.player.shuffleMode && choice.player.singleOn);

        root.step("mpd begins while it plays: it keeps the record", () => { root.seats = []; daemon.playState = "play"; }, root.after(400), () => root.seats.length === 0 && choice.currentId === S);
        root.step("it stops for a breath between two songs: it still has it, mpd playing", () => { root.tell("gap spotify"); }, () => root.count("DID gap spotify") === 1 && Date.now() - root.began > 900, () => root.seats.length === 0 && choice.player.playing);
        root.step("it is paused for good: mpd, which plays", () => { root.tell("state spotify Paused"); }, is("mpd"), () => Date.now() - root.began >= 1000);
        root.step("the hand: back to the paused one", () => choice.pick(S), is(S), () => choice.player.playState === "pause");
        root.step("the hand's choice stands beside one that plays", () => { root.seats = []; }, root.after(1600), () => root.seats.length === 0 && choice.currentId === S);
        root.step("another BEGINS: that one, at once. VLC has two names on the bus and is named once", () => {
            for (const v of ["vlc", V])
                root.tell("add " + v + " VLC media player vlc");
            for (const v of ["vlc", V]) {
                root.tell("song " + v + " A film||||0");
                root.tell("state " + v + " Playing");
            }
        }, is(V), () => choice.all.length === 3 && choice.choices.length === 3 && choice.player.duration === 0 && choice.player.current.recordKey !== "");
        root.step("the library is out: the record stays", () => { choice.pick("mpd"); daemon.playState = "stop"; choice.hold = true; root.tell("state vlc.instance9 Paused"); root.tell("state vlc.instance9 Playing"); root.tell("state spotify Playing"); },
            () => root.heard("DID state spotify Playing") && root.after(1800)(), () => choice.currentId === "mpd");
        root.step("the library goes in: who plays", () => { choice.hold = false; }, () => choice.currentId !== "mpd", () => choice.currentId === S);

        root.step("a browser never has it, but is there for a key", () => {
            root.seats = [];
            root.tell("state spotify Stopped"); root.tell("quit vlc"); root.tell("quit vlc.instance9"); root.tell("add " + F + " Mozilla Firefox -"); root.tell("song " + F + " A page|Channel|||60"); root.tell("state " + F + " Playing");
        }, () => choice.currentId === "mpd" && choice.keyTarget() !== null && choice.all.length === 2, () => choice.keyTarget().playerId === F && choice.choices.length === 1);
        root.step("nothing on the record: the key goes to the browser, the card says what it has", () => { root.cards = []; daemon.calls = []; daemon.current = null; osd.media("toggle"); }, () => root.cards.length > 0,
            () => root.heard(F + " Pause") && daemon.calls.length === 0 && root.cards[0].track.title === "A page" && root.cards[0].track.state === "pause" && root.cards[0].track.art === "");
        root.step("others.browsers: it has the record as any other, and says it is one", () => { choice.browsers = true; root.tell("state " + F + " Playing"); }, is(F), () => choice.browser);
        root.step("the phone's player is ignored, for the keys too", () => { choice.browsers = false; root.tell("quit " + F); root.tell("add kdeconnect.mpris_000001 Spotify - Phone -"); root.tell("song kdeconnect.mpris_000001 Far|Away|||9"); root.tell("state kdeconnect.mpris_000001 Playing"); },
            () => choice.all.some(p => p.kind === "ignored" && p.inPlay) && !choice.all.some(p => p.kind === "browser"), () => choice.currentId === "mpd" && choice.keyTarget() === null);
        root.step("mpd again, said by a bridge: not twice", () => { root.tell("add mpd Music Player Daemon -"); root.tell("song mpd Same|One|||9"); root.tell("state mpd Playing"); }, () => choice.all.some(p => p.kind === "echo" && p.inPlay), () => choice.choices.length === 1 && choice.player === daemon);

        root.step("a cover that is no picture, and one that is too big: none, and the song goes on", () => { root.tell("song spotify Third|Band|One|WEB/not.png|50"); root.tell("state spotify Playing"); }, () => choice.currentId === S && choice.player.current.title === "Third" && !choice.player.current.coverPending && root.heard("GET /not.png"),
            () => choice.player.current.coverUrl === "");
        root.step("too big", () => root.tell("song spotify Fourth|Band|Two|WEB/big.png|50"), () => choice.player.current.title === "Fourth" && !choice.player.current.coverPending && root.heard("GET /big.png"), () => choice.player.current.coverUrl === "");
        root.step("a cover that is known is not fetched again", () => root.tell("song spotify Fifth|Band|Album|WEB/slow.png|50"), () => choice.player.current.title === "Fifth" && choice.player.current.coverUrl !== "", () => root.count("GET /slow.png") === 1);
        root.step("others.webCovers false: nothing is fetched", () => { webCovers.allowed = false; root.tell("song spotify Sixth|Band|Six|WEB/good.png?six|50"); }, () => choice.player.current.title === "Sixth" && root.after(700)(), () => choice.player.current.coverUrl === "" && !root.heard("GET /good.png?six"));
        root.step("it leaves the bus: mpd, at once, and nothing is bound to what is gone", () => { root.tell("quit spotify"); }, () => choice.player === daemon, () => Date.now() - root.began < 1100);
        root.step("mpd goes too (not installed): another program is alone and still has a name", () => { daemon.connected = false; root.tell("add strawberry Strawberry -"); root.tell("song strawberry S|T|U||7"); root.tell("state strawberry Paused"); }, is("strawberry"), () => choice.choices.length === 1);
        Qt.callLater(root.next);
    }
}
