pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Window
import QtTest
import Quickshell

import "modules/common/theme"
import "modules/common/components"
import "modules/bar/player/components"

// =============================================================================
// player_swap_probe.qml -- the player's popup while the PLAYER changes under it (AudioPlayerPopup.onPlayerChanged, PlayerNameChip): the REAL popup over
// PlayerChoice, PlayerMockRun (albums from PSW_MUSIC, made by the runner) and two OtherPlayerMocks. The hand is TestCase's: real clicks and keys on the
// window. PSW_SHOTS=<dir>: pictures of the swap. Run by tools/dev/player_swap_probe.sh; bare it quits at once.
// =============================================================================
ShellRoot {
    id: probe
    settings.watchFiles: false
    readonly property bool run: (Quickshell.env("PSW_MUSIC") || "") !== ""
    readonly property string shots: Quickshell.env("PSW_SHOTS") || ""
    property int checks: 0
    property int fails: 0
    function check(id: string, ok: bool, detail: string): void {
        probe.checks++;
        if (!ok)
            probe.fails++;
        console.log("PSW " + (ok ? "ok   " : "FAIL ") + id + (ok ? "" : "  [" + detail + "]"));
    }
    Timer { interval: 0; running: !probe.run; onTriggered: Qt.quit() }

    PlayerMockRun {
        id: mpd
        musicDir: Quickshell.env("PSW_MUSIC") || "/nonexistent"
    }
    OtherPlayerMock {
        id: spotify
        dbusName: "org.mpris.MediaPlayer2.spotify"
        identity: "Spotify"
        readonly property string cover: "file://" + Quickshell.env("PSW_MUSIC") + "/Albums/The Low Tides - Salt/cover.jpg"
        songs: [
            { title: "Slow Tide", artist: "The Paper Boats", album: "Harbour Lights", length: 214, art: spotify.cover },
            { title: "Lanterns", artist: "The Paper Boats", album: "Harbour Lights", length: 187, art: spotify.cover },
            { title: "Northbound", artist: "Mira Lund", album: "Station to Sea", length: 243 }
        ]
    }
    OtherPlayerMock {
        id: vlc
        dbusName: "org.mpris.MediaPlayer2.vlc"
        identity: "VLC media player"
        canGoPrevious: false
        songs: [{ title: "A film", artist: "", album: "", length: 0 }]
    }
    ScriptModel {
        id: bus
        values: [spotify, vlc].slice(0, probe.others)
    }
    property int others: 0
    PlayerChoice {
        id: choice
        mpd: mpd
        source: bus
    }

    Window {
        id: win
        visible: probe.run
        width: 1000
        height: 820
        color: Theme.surface
        AudioPlayerPopup {
            id: popup
            player: choice.player
            choice: choice
            levelTapEnabled: false
            width: implicitWidth
            height: implicitHeight
            Behavior on width { NumberAnimation { duration: 260; easing.type: Easing.OutCubic } }
        }
        TestCase {
            id: tc
            when: false
        }
    }
    function find(item: Item, name: string): var {
        if (item.objectName === name)
            return item;
        for (const c of item.children) {
            const r = probe.find(c, name);
            if (r)
                return r;
        }
        return null;
    }
    function byType(item: var, type: string): var {
        if (String(item).indexOf(type) === 0)
            return item;
        for (const c of item.children || []) {
            const r = probe.byType(c, type);
            if (r)
                return r;
        }
        return null;
    }
    function click(item: Item): void {
        const p = item.mapToItem(win.contentItem, item.width / 2, item.height / 2);
        tc.mouseClick(win.contentItem, p.x, p.y, Qt.LeftButton);
    }
    function rowText(text: string): var {
        const look = i => {
            if (i.visible && i.text === text && i.width > 0)
                return i;
            for (const c of i.children) {
                const r = look(c);
                if (r)
                    return r;
            }
            return null;
        };
        return look(win.contentItem);
    }

    readonly property Item chip: probe.run ? probe.find(popup, "trackPlayer") : null
    property var menu: null
    property Item stage: null
    property Item transport: null
    // every phase the record goes through, with the album it wears
    property var phases: []
    Connections {
        target: probe.stage
        ignoreUnknownSignals: true
        function onPhaseChanged(): void { probe.phases = probe.phases.concat([probe.stage.phase + ":" + popup._onPlatter]); }   // qmllint disable missing-property
    }
    function facts(): string {
        return JSON.stringify({ on: choice.currentId, platter: popup._onPlatter, phase: probe.stage ? probe.stage.phase : "?", phases: probe.phases, w: popup.width, name: popup._playerName, choices: choice.choices, mpd: mpd.playState });   // qmllint disable missing-property
    }
    property int shotN: 0
    Timer {
        interval: 400
        repeat: true
        running: probe.shots !== "" && probe.filming
        onTriggered: {
            const n = String(probe.shotN++).padStart(2, "0");
            win.contentItem.grabToImage(r => r.saveToFile(probe.shots + "/swap-" + n + ".png"));
        }
    }
    property bool filming: false
    property bool shooting: false
    property bool owed: false               // the next step waits for the picture
    function shot(name: string): void {
        if (probe.shots === "")
            return;
        probe.shooting = true;
        win.contentItem.grabToImage(r => { r.saveToFile(probe.shots + "/" + name + ".png"); probe.shooting = false; if (probe.owed) { probe.owed = false; probe.next(); } });
    }

    // ---- steps: act, wait for cond (16 s: a record put away and another laid down is 8), then judge ----
    property var steps: []
    property int at: -1
    property real began: 0
    property bool busy: false
    property int nudge: 0
    function step(name: string, act: var, cond: var, judge: var): void { probe.steps.push({ name: name, act: act, cond: cond, judge: judge }); }
    function after(ms: int): var { return () => Date.now() - probe.began > ms; }
    Timer {
        interval: 25
        repeat: true
        running: probe.at >= 0
        onTriggered: {
            if (probe.busy || probe.shooting)
                return;
            probe.busy = true;
            const s = probe.steps[probe.at];
            const ok = s.cond();
            if (ok || Date.now() - probe.began > 16000) {
                probe.check(s.name, ok && (!s.judge || s.judge()), (ok ? "" : "never came: ") + probe.facts());
                // what follows stands on this: a run that lost its way ends here
                probe.at = ok ? probe.at : probe.steps.length;
                probe.next();
            }
            probe.busy = false;
        }
    }
    function next(): void {
        if (probe.shooting) {
            probe.owed = true;
            return;
        }
        probe.at++;
        if (probe.at >= probe.steps.length) {
            probe.at = -1;
            console.log("PSW DONE " + (probe.fails === 0 ? "PASS" : "FAIL") + " (" + (probe.checks - probe.fails) + "/" + probe.checks + ")");
            Qt.quit();
            return;
        }
        probe.began = Date.now();
        probe.steps[probe.at].act();
    }

    Component.onCompleted: {
        if (!probe.run)
            return;
        const playing = key => () => probe.stage.phase === "playing" && popup._onPlatter === key && !probe.stage.sequenceRunning;
        const SP = "The Paper Boats — Harbour Lights";
        let own = "";
        probe.step("built: mpd's popup, no name on it", () => {}, () => mpd.libraryLoaded && probe.byType(popup, "VinylStage") !== null, () => {
            probe.stage = probe.byType(popup, "VinylStage");
            probe.transport = probe.byType(popup, "PlayerTransport");
            return !probe.chip.visible && probe.transport.showBrowse;
        });
        probe.step("mpd plays: its record is down", () => { mpd.loadAlbumIntoQueue(0); mpd.play(); popup.browseOpen = true; }, () => popup._onPlatter !== "" && probe.stage.phase === "playing" && popup.width === popup.implicitWidth,
            () => { own = popup._onPlatter; probe.shot("mpd"); return popup.browsing; });
        const wide = () => popup.playerWidth + popup.bodyGap + popup.browsePanelWidth;
        probe.step("Spotify began first, and mpd pauses: its record is put away in its own sleeve, the new one comes", () => {
            probe.filming = true; probe.phases = []; probe.others = 1; spotify.play(); mpd.pause();
        }, playing(SP), () => {
            probe.filming = false;
            const p = probe.phases;
            const idle = p.findIndex(x => x.indexOf("idle:") === 0);
            return idle > 0 && p.slice(0, idle).every(x => x.endsWith(own)) && p.slice(idle + 1).every(x => x.endsWith(SP)) && popup._platterArt === spotify.cover;
        });
        probe.step("the sidebar went in with the library, and the burger with it", () => {}, () => popup.width === popup.playerWidth, () => !popup.browsing && popup.browseOpen && !probe.transport.showBrowse && popup._shelf === mpd);
        probe.step("the card names it, and there is a choice", () => {}, () => probe.chip.visible, () => popup._playerName === "Spotify" && probe.chip.choosable);
        probe.step("the pointer moves onto it: the keys are its", () => { probe.nudge = 0; }, () => { tc.mouseMove(win.contentItem, 200 + (probe.nudge++ % 40) * 3, 300); return probe.find(popup, "playerKeys").activeFocus; });
        probe.step("letters open no search, space is its pause", () => { probe.busy = true; tc.keyClick(Qt.Key_A); tc.keyClick(Qt.Key_Space); probe.busy = false; }, () => !spotify.isPlaying, () => !popup.browsing);
        probe.step("the middle button plays, Shift and the arrow is its next song: the same album, the record stays", () => { probe.phases = []; probe.click(probe.transport); tc.keyClick(Qt.Key_Right, Qt.ShiftModifier); }, () => spotify.isPlaying && spotify.at === 1 && probe.after(600)(), () => popup._cur.title === "Lanterns" && popup._onPlatter === SP);
        probe.step("a click on the name: the list, under it", () => probe.click(probe.chip), () => { probe.menu = probe.find(popup, "playerMenu"); return probe.menu !== null && probe.menu.open && probe.rowText("mpd") !== null && probe.after(400)(); }, () => { probe.shot("menu"); return choice.choices.length === 2; });
        probe.step("Escape takes the list, nothing else", () => tc.keyClick(Qt.Key_Escape), () => !probe.menu.open, () => choice.currentId === "spotify");
        probe.step("mpd by hand, while Spotify plays: the sidebar is back as it was, and the record", () => { probe.click(probe.chip); }, () => probe.menu.open && probe.rowText("mpd") !== null && probe.after(400)(), () => { probe.click(probe.rowText("mpd")); return true; });
        probe.step("...", () => {}, () => choice.currentId === "mpd" && playing(own)() && popup.width === wide(), () => popup.browsing && !probe.menu.open && probe.transport.showBrowse);
        probe.step("the small view: both chips stand between the two times", () => { popup.viewMode = "mini"; }, () => popup.width === popup.miniWidth && probe.after(700)(), () => {
            probe.shot("mini");
            const row = probe.chip.parent, at = probe.chip.mapToItem(row, 0, 0).x, slot = row.parent._timeSlot;   // qmllint disable missing-property
            return probe.chip.visible && at > slot && at + probe.chip.width < row.width - slot;
        });
        probe.step("and large again", () => { popup.viewMode = "player"; }, () => popup.width === wide() && probe.after(500)(), () => popup.browsing);
        probe.step("VLC begins: it has no previous, no length and no album", () => { probe.others = 2; vlc.play(); }, () => choice.currentId === "vlc" && playing(popup._keyOf(popup._cur))(),
            () => { probe.shot("vlc"); return popup._playerName === "VLC media player" && !probe.transport.canPrev && probe.transport.canNext === choice.player.canNext && popup._duration === 0; });
        probe.step("both quit: mpd, no name", () => { probe.others = 0; }, () => playing(own)(), () => choice.player === mpd && !probe.chip.visible);
        probe.step("the same album in another program: the record stays where it is", () => { probe.phases = []; probe.others = 1; spotify.at = 2; spotify.play(); }, () => choice.currentId === "spotify" && probe.after(1200)(), () => probe.phases.length === 0 && popup._onPlatter === own && popup._cur.title === "Northbound");
        probe.step("and back", () => { probe.others = 0; }, () => choice.player === mpd && probe.after(600)(), () => probe.phases.length === 0);
        probe.step("a change before the first is done: the last one wins", () => { probe.others = 1; spotify.at = 0; spotify.play(); }, () => choice.currentId === "spotify" && probe.stage.sequenceRunning, () => { probe.others = 0; return true; });
        probe.step("....", () => {}, () => playing(own)(), () => choice.player === mpd);
        Qt.callLater(probe.next);
    }
}
