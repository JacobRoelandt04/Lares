pragma ComponentBehavior: Bound

import QtQuick
import Quickshell

import "modules/common/components"
import "modules/common/flourish"
import "modules/shell"

// =============================================================================
// shell_options_probe.qml -- the hand-edited config files reach the shell: the REAL ShellFrame over mock services whose config/ holds the files
// tools/dev/shell_options_probe.sh wrote. One check per key that decides what the frame builds or how it answers; a key with rules of its own has
// its own probe (bar_clicks_probe, config_watch_probe, shell_layout_cases ...). Prints `SOPT ok|FAIL <check>` and `SOPT RESULT PASS|FAIL`.
// =============================================================================
ShellRoot {
    id: root

    property int checks: 0
    property int fails: 0
    function check(name: string, ok: bool, detail: string): void {
        root.checks++;
        if (!ok)
            root.fails++;
        console.log("SOPT " + (ok ? "ok  " : "FAIL") + " " + name + (ok ? "" : "  [" + detail + "]"));
    }
    function same(name: string, got: var, want: var): void {
        root.check(name, JSON.stringify(got) === JSON.stringify(want), JSON.stringify(got) + " want " + JSON.stringify(want));
    }

    FloatingWindow {
        id: win
        implicitWidth: 2880
        implicitHeight: 1000
        visible: true
        color: "#808080"
        ShellServices {
            id: mockServices
            mode: "mock"
            windowless: true
        }
        ScaleRoot {
            factor: 1
            hostWidth: win.width
            hostHeight: win.height
            Loader {
                id: frameLoader
                anchors.fill: parent
                active: mockServices.ready
                sourceComponent: Component {
                    ShellFrame {
                        services: mockServices
                        screenName: "eDP-1"
                        renderScale: 1
                        frameScale: 1
                    }
                }
            }
        }
    }
    readonly property var frame: frameLoader.item
    OtherPlayerMock { id: spotify }
    OtherPlayerMock {
        id: page
        dbusName: "org.mpris.MediaPlayer2.firefox.instance_1_7"
        identity: "Mozilla Firefox"
    }
    readonly property var engine: root.frame ? root.frame.engine : null
    readonly property var s: mockServices

    property var railBefore: []
    // ---- the script: each step acts, then waits for its condition (polled), then judges ----
    property var steps: []
    property int at: 0
    property real since: 0
    property bool acted: false
    function step(name: string, act: var, ready: var, judge: var): void {
        root.steps.push({ name: name, act: act, ready: ready, judge: judge });
    }
    function popup(id: string): bool {
        return root.engine.popupOpen && root.engine.popupOwnerId === id && root.engine.thePopup.phase === "open";
    }
    function shut(): bool {
        return !root.engine.popupOpen && root.engine.thePopup.phase === "closed";
    }
    Timer {
        interval: 30
        repeat: true
        running: mockServices.settled
        onTriggered: {
            if (root.at >= root.steps.length) {
                console.log("SOPT RESULT " + (root.fails === 0 ? "PASS" : "FAIL") + " (" + (root.checks - root.fails) + "/" + root.checks + " checks)");
                running = false;
                Qt.quit();
                return;
            }
            const st = root.steps[root.at];
            if (!root.acted) {
                root.acted = true;
                root.since = Date.now();
                st.act();
                return;
            }
            const ok = st.ready();
            if (!ok && Date.now() - root.since < 20000)
                return;
            if (!ok)
                root.check(st.name + ": it comes to that", false, "never; popup " + root.engine.popupOwnerId + " " + root.engine.thePopup.phase);
            else
                st.judge();
            root.acted = false;
            root.at++;
        }
    }

    Component.onCompleted: {
        const now = () => true;
        root.step("the files as the frame was built", () => {}, now, () => {
            const reel = root.frame.buttons.power;
            root.same("power.jsonc items: those, in that order, and Lock", reel.items.map(i => i.id), ["reboot", "sleep", "lock"]);
            root.same("power.jsonc rest: the ring stands on it", reel.reel.selectedItem.id, "sleep");
            root.check("power.jsonc leftClickFires", reel.leftClickActivates === true, "");
            root.same("power.jsonc commands", root.s.reelActions.commandOf("sleep"), ["systemctl", "hibernate"]);
            root.check("power.jsonc waitForFlourish", root.s.reelActions.waitForFlourish === false, "");
            root.same("workspaces.jsonc shown: their dots", root.frame.workspaces.workspaceList.map(w => w.id), [1, 2, 5]);
            root.check("shell.jsonc flourishes: the registry's switches", FlourishRegistry.hoverPlays === false && FlourishRegistry.keyPlays === false, "");
            root.same("shell.jsonc recorders", root.s.shareWatch.recorders, ["gpu-screen-recorder"]);
            root.same("idle.jsonc start, autoTell", [root.s.idle.selectedMode, root.frame.idleFollow.cinematic], ["normal", false]);
            root.same("idle.jsonc download, packages: the waits and the folder", [root.s.downloadWatch.minAgeMs, root.s.downloadWatch.dir, root.s.packageJobs.minAgeMs],
                [300000, (Quickshell.env("HOME") || "~") + "/Inbox", 0]);
            root.same("idle.jsonc autoClasses", root.s.idle.classes.rules,
                { factorio: "normal", steam_app_1: { mode: "hard", when: "focused" } });
            root.same("shell.jsonc shadow.auraEvents", root.s.shellConfig.auraEvents, { llm: 20, update: false, timer: true, screencast: true });
            const u = root.s.updates;
            root.same("system_update.jsonc check, run.flags", [u.pollIntervalMs, u.avail.aurEnabled, u.avail.flatpakEnabled, u.runCommand], [0, false, true, "yay -Syu --devel"]);
            root.same("system_update.jsonc view, list", [u.openView(), u.avail.groupMin, u.settings.list.open], ["normal", 0, ["all"]]);
            root.same("shell.jsonc clicks: the buttons of the mouse the catchers take", ["theme", "clock", "weather"].map(id => root.frame.barClicks.buttonsOf(id)),
                [Qt.RightButton, Qt.MiddleButton, Qt.NoButton]);
            const t = root.s.timers, cb = root.frame.buttons.clock;
            root.same("clock.jsonc timers: snooze, ring, the countdown's first time, the sound under do-not-disturb",
                [t.snoozeMs, t.ringMaxMs, t.defaultCountdownMs, t.countdown.setMs, t.soundUnderDnd], [240000, 5000, 120000, 120000, false]);
            root.same("clock.jsonc timers.sounds: a file plays, one that is not there is silent, and so is none", t._soundPlays,
                { pomodoro: "none", countdown: "none", alarm: "/etc/os-release" });
            root.same("clock.jsonc seconds always: held out from the build (the groove's room taken once), the open tab, the wiki's side",
                [cb.forceSeconds, cb.secondsFraction, root.frame.owners.clock.openMode, root.frame.owners.clock.wikiSide], [true, 1, "timers", "far"]);
            const po = root.frame.owners.player;
            root.same("player.jsonc open, musicSparks, prevRestartSec, shuffle", [po.viewMode, po.levelTapEnabled, root.s.mpd.prevRestartSec, root.s.mpd.shuffleArtistGap],
                ["mini", false, 0, 1]);
            root.same("audio.jsonc pill: the tab each half opens", root.frame.owners.audio.halfOpens, ["playback", "playback"]);
        });
        // another program's player on the record: every part of the shell that shows music has the same one; the lock, no browser's
        root.step("another player begins", () => { spotify.play(); root.s.mockPlayers = [spotify]; }, () => root.s.players.currentId === "spotify" && root.s.player.playing, () => {
            const p = root.s.player;
            root.same("the record: the disc, the popup, the OSD, the lock and the idle inhibitor's music follow it", [root.frame.buttons.player.player === p, root.frame.owners.player.player === p,
                root.s.osd.sources.mpd.backend === p, root.s.lock.mpd === p, root.s.idle.auto.music], [true, true, true, true, true]);
            root.s.mockPlayers = [];
        });
        root.step("a browser begins", () => { root.s.players.browsers = true; page.play(); root.s.mockPlayers = [page]; }, () => root.s.players.browser, () => {
            root.same("the lock shows no page: mpd's", [root.s.lock.mpd === root.s.mpd, root.frame.buttons.player.player === root.s.player], [true, true]);
            root.s.mockPlayers = [];
        });
        root.step("nobody else", () => {}, () => root.s.player === root.s.mpd, () => {});
        // player.jsonc open.remember false: every open is the file's view, whatever the last one was left on
        root.step("player.jsonc open.remember: left on the player, opened again", () => {
            root.frame.owners.player.viewMode = "player";
            root.frame.owners.player.toggle();
        }, () => root.popup("player"), () => {
            root.check("player.jsonc open.remember false: the open is the file's view", root.frame.owners.player.viewMode === "mini", root.frame.owners.player.viewMode);
        });
        root.step("the player closes", () => root.engine.close(), () => root.shut(), () => {});
        root.step("clock.jsonc open timers: a click opens the timers", () => root.frame.owners.clock.toggle(), () => root.popup("clock"), () => {
            root.check("clock.jsonc open: the tab", root.frame.owners.clock.currentTab === "timers", root.frame.owners.clock.currentTab);
        });
        root.step("the clock closes", () => root.engine.close(), () => root.shut(), () => {});
        root.step("audio.jsonc pill: the microphone's half", () => root.frame.owners.audio.showHalf(1), () => root.popup("audio"), () => {
            const a = root.frame.owners.audio;
            root.check("audio.jsonc pill: the mic's half opens its tab and is the half showing", a.section === "playback" && a.activeHalf === 1,
                a.section + " " + a.activeHalf);
            const sinks = root.s.audio.rows.sinks.map(d => d.name);
            root.same("audio.jsonc hide: a hidden device goes, the default and one a stream plays on stay",
                ["HDMI1", "Speaker", "ACME"].map(w => sinks.some(n => n.indexOf(w) >= 0)), [false, true, true]);
        });
        root.step("the audio closes", () => root.engine.close(), () => root.shut(), () => {});
        // a click outside closes the popups it names
        root.step("clickAway: weather opens", () => root.frame.owners.weather.toggle(), () => root.popup("weather"), () => {
            root.check("clickAway: a popup it names takes the whole track as input", root.engine._catching.length === 1, String(root.engine._catching.length));
            const b = root.engine.thePopup.box;
            root.check("clickAway: a press inside the popup is not outside", root.engine._voidPress((b.x0 + b.x1) / 2, (b.y0 + b.y1) / 2) === false && root.popup("weather"), "");
        });
        root.step("clickAway: a press outside", () => root.engine._voidPress(20, 900), () => root.shut(), () => {
            root.check("clickAway: it closes, and nothing is caught any more", root.engine._catching.length === 0, String(root.engine._catching.length));
        });
        root.step("clickAway: stocks opens", () => root.frame.owners.stocks.toggle(), () => root.popup("stocks"), () => {
            root.check("clickAway: a popup it does not name catches nothing", root.engine._catching.length === 0 && root.engine._voidPress(20, 900) === false && root.popup("stocks"), "");
        });
        root.step("stocks closes", () => root.engine.close(), () => root.shut(), () => {});
        // the special workspace's mark: past the groove's end, on the island's clock
        root.step("workspaces.jsonc special: one is shown", () => {
            const f = root.frame;
            root.railBefore = [f.workspaces.width, f.lengths.centre, f.specialMark.visible];
            root.s.focus.setSpecial("eDP-1", "pad");
        }, () => root.frame.specialMark.reveal === 1, () => {
            const f = root.frame, m = f.specialMark;
            root.same("workspaces.jsonc special: there was no mark; now the island is longer by its room, the groove as long as it was, and it is lit",
                [root.railBefore[2], f.workspaces.width - root.railBefore[0], f.lengths.centre - root.railBefore[1], m.name, m.lit], [false, 0, m.implicitWidth, "pad", true]);
            const sent = [];
            f.workspaces.dispatcher = lua => sent.push(lua);
            f.workspaces.toggleSpecial('a"b');
            root.same("the mark's click: what Hyprland is asked, on the focused display", sent, ['hl.dsp.workspace.toggle_special("a\\"b")']);
            root.s.focus.setSpecial("eDP-1", "");
            root.check("special: out of sight, the mark is there and empty", m.name === "pad" && !m.lit, m.name + " " + m.lit);
        });
        root.step("special: it is gone", () => root.s.focus.handleEvent("destroyworkspacev2", "special:pad,special:pad"), () => !root.frame.specialMark.visible, () => {
            root.same("special: the island is as long as it was", [root.frame.workspaces.width, root.frame.lengths.centre], root.railBefore.slice(0, 2));
        });
        // the outlets: the LLM out of the right bar's foot, the notes under their own button
        root.step("outlets: the notes open", () => root.frame.owners.notes.toggle(), () => root.popup("notes"), () => {
            const b = root.engine.thePopup.box, at = root.frame.buttons.notes.mapToItem(root.frame, 0, 0).x;
            root.check("outlets: \"top\" hangs from the module's own button", b.y0 >= 30 && b.y0 < 60 && b.x0 < at && b.x1 > at, JSON.stringify(b) + " button " + at);
        });
        root.step("the notes close", () => root.engine.close(), () => root.shut(), () => {});
        root.step("outlets: the LLM opens", () => root.frame.owners.llm.toggle(), () => root.popup("llm"), () => {
            const b = root.engine.thePopup.box;
            root.check("outlets: the right bar, at its foot", b.x1 > root.frame.width - 12 && b.x0 > root.frame.width / 2 && b.y1 > root.frame.height - 12, JSON.stringify(b));
        });
        root.step("the LLM closes", () => root.engine.close(), () => root.shut(), () => {});
        root.step("outlets: the displays open", () => root.frame.owners.panorama.toggle(), () => root.popup("panorama"), () => {
            const b = root.engine.thePopup.box, mid = (b.y0 + b.y1) / 2;
            root.check("outlets: any popup can stand on a slim bar (the displays, half way down the right one)",
                       b.y0 > 60 && b.x1 > root.frame.width - 12 && Math.abs(mid - root.frame.height / 2) < 30, JSON.stringify(b));
        });
        root.step("the displays close", () => root.engine.close(), () => root.shut(), () => {});
        root.step("outlets: the clipboard opens by its key", () => root.frame.owners.clipboard.openByKey(), () => root.popup("clipboard"), () => {
            const b = root.engine.thePopup.box;
            root.check("outlets: one without a button too (the clipboard, on the left bar)", b.y0 > 60 && b.x0 < 12 && b.x1 < root.frame.width / 2, JSON.stringify(b));
        });
        root.step("the clipboard closes", () => root.engine.close(), () => root.shut(), () => {});
        // the hidden icons: gone from the bar, the module on, the popup where the icon would be
        root.step("hidden: stocks opens by its key", () => root.frame.owners.stocks.toggleByKey(), () => root.popup("stocks"), () => {
            const f = root.frame, b = root.engine.thePopup.box, clock = f.buttons.clock;
            const end = clock.mapToItem(f, clock.width, 0).x;
            root.check("hidden: the icons are not on the bar, and their modules are on",
                       ["stocks", "aerial", "notifications", "bridge"].every(id => !f.buttons[id].visible && f.placed[id] === undefined) && !!root.s.stocks && !!root.s.bridge, "");
            root.check("hidden: the popup opens where the icon would be (the end of the centre island)", b.y0 >= 30 && b.y0 < 60 && b.x0 < end && b.x1 > end + 40, JSON.stringify(b) + " clock's end " + end);
        });
        root.step("hidden: stocks closes", () => root.engine.close(), () => root.shut(), () => {});
        root.step("hidden: the bell's popup opens", () => root.frame.owners.notifications.toggleByKey(), () => root.popup("notifications"), () => {
            const b = root.engine.thePopup.box;
            root.check("hidden: the last of the right island: at the island's end", b.x1 > root.frame.width - 40, JSON.stringify(b));
        });
        root.step("hidden: the bell's popup closes", () => root.engine.close(), () => root.shut(), () => {});
        // weather.jsonc view (the mock's config is a literal: set here as the file would set it)
        root.step("weather.jsonc view never: opened, then left on detailed", () => {
            root.s.weather.config = Object.assign({}, root.s.weather.config, { view: { start: "normal", remember: "never" } });
            root.frame.owners.weather.toggle();
        }, () => root.popup("weather"), () => {
            const c = root.engine.thePopup.contentItem;
            root.check("weather.jsonc view.start: the open is on it", c.viewMode === "normal", c.viewMode);
            c.viewMode = "detailed";
        });
        root.step("weather closes", () => root.engine.close(), () => root.shut(), () => {});
        root.step("weather.jsonc view never: opened again", () => root.frame.owners.weather.toggle(), () => root.popup("weather"), () => {
            const c = root.engine.thePopup.contentItem;
            root.check("weather.jsonc view.remember never: every open is on start", c.viewMode === "normal" && root.frame.owners.weather.viewMode === "normal",
                c.viewMode + " " + root.frame.owners.weather.viewMode);
        });
        root.step("weather closes again", () => root.engine.close(), () => root.shut(), () => {});
    }
}
