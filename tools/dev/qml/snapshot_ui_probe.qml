pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io

import "modules/common/theme"
import "modules/bar/system_update/snapshots"
import "modules/bar/system_update/snapshots/SnapshotWords.js" as Words
import "modules/bar/system_update/snapshots/SnapshotFixtures.js" as Fixtures

// =============================================================================
// snapshot_ui_probe.qml -- the SnapshotService and the snapshots page (docs/contracts/snapshots.md section 11), live against STUBS of the
// root tool, pkexec, pkcheck, systemd-run and the user's tool (tools/dev/snapshot_ui_probe.sh makes them in a private dir and logs argv).
//
//   P1 missing    no root tool: phase "missing", ready false, no row, no error, nothing started but `test -x`
//   P2 rows       the tool's JSON -> rows newest first, the title, the notable packages, the off-site mark; the rule's answer
//   P3 cards      one open card at a time, the newest by default; a pick moves it
//   P4 undo       the plan loads on open; Undo is dead while a run is on and when the plan puts nothing back; the plan line's words
//   P5 verbs      keep / delete go pkcheck then pkexec with the right argv; Delete is gone on a kept card; a refusal is "Not allowed." and pkexec never runs
//   P6 refresh    a change of state.json and the end of a run read again; a refresh keeps every card (delegate identity) and inserts the new one on top
//   P7 offsite    a copy starts `systemd-run --user ...` once a day, never during a run, two minutes (here 0.7 s) after a run that made a snapshot; a mock never;
//                 a copy that waits for the charger starts when it goes in, and what it waits for is said from the battery as it is NOW
//   P8 height     the page asks for the cards' TARGET height at once (the engine eases; the content does not run ahead); a list that goes on
//                 is cut inside a card, never between two
// Bare it quits at once (no SUP_RUN). `SUP ok|FAIL <id>: what`, then `SUP DONE PASS|FAIL`.
// =============================================================================
// qmllint disable missing-property
ShellRoot {
    id: probe
    settings.watchFiles: false
    readonly property bool run: Quickshell.env("SUP_RUN") === "1"
    readonly property string stub: Quickshell.env("SUP_STUB") || ""
    property int checks: 0
    property int fails: 0
    property var failedTexts: []
    function check(id: string, ok: bool, what: string): void {
        probe.checks++;
        if (!ok)
            probe.fails++;
        console.log("SUP " + (ok ? "ok  " : "FAIL ") + id + ": " + what);
    }
    Timer {
        interval: 0
        running: !probe.run
        onTriggered: Qt.quit()
    }

    function findObj(it: Item, name: string): var {
        if (!it)
            return null;
        if (it.objectName === name)
            return it;
        for (let i = 0; i < it.children.length; i++) {
            const r = probe.findObj(it.children[i], name);
            if (r)
                return r;
        }
        return null;
    }
    component Log: FileView {
        blockLoading: true
        blockAllReads: true
        printErrors: false
        watchChanges: false
    }
    Log { id: logSys; path: probe.stub + "/sysrun.log" }
    Log { id: logPx; path: probe.stub + "/pkexec.log" }
    Log { id: logPc; path: probe.stub + "/pkcheck.log" }
    Log { id: logRoot; path: probe.stub + "/root.log" }
    Log { id: logBtrfs; path: probe.stub + "/root_btrfs.log" }
    Log { id: logUser; path: probe.stub + "/usertool.log" }
    function lines(file: string): var {
        const v = file === "sysrun.log" ? logSys : file === "pkexec.log" ? logPx : file === "pkcheck.log" ? logPc
            : file === "root.log" ? logRoot : file === "root_btrfs.log" ? logBtrfs : logUser;
        v.reload();
        return v.text().split("\n").filter(l => l.length > 0);
    }

    // ---- the services ----------------------------------------------------------------------------------------
    component Svc: SnapshotService {
        live: true
        pkexec: probe.stub + "/pkexec"
        pkcheck: probe.stub + "/pkcheck"
        systemdRun: probe.stub + "/systemd-run"
        python: "python3"
        userTool: probe.stub + "/usertool.py"
        offsiteTool: "/stub/lares-offsite"
        statePath: probe.run ? probe.stub + "/state.json" : ""
        onFailed: text => probe.failedTexts = probe.failedTexts.concat([text])
    }
    Svc {
        id: svcM
        rootTool: "/nonexistent/lares-snapshot-root"
        statePath: ""
    }
    Svc {
        id: svcA
        rootTool: probe.stub + "/root"
        offsitePath: probe.run ? probe.stub + "/offsite.json" : ""
        configPath: probe.run ? probe.stub + "/cfgA/config/snapshots.jsonc" : ""
    }
    property bool oRun: true
    Svc {
        id: svcO
        rootTool: probe.stub + "/root"
        statePath: ""
        runActive: probe.oRun
        offsitePath: probe.run ? probe.stub + "/offsiteO.json" : ""
        configPath: probe.run ? probe.stub + "/cfgO/config/snapshots.jsonc" : ""
        offsiteAfterRunMs: 700
        offsiteCheckMs: 250
    }
    Svc {
        id: svcP
        rootTool: probe.stub + "/root"
        statePath: ""
        onBattery: true
        offsitePath: probe.run ? probe.stub + "/offsiteP.json" : ""
        configPath: probe.run ? probe.stub + "/cfgO/config/snapshots.jsonc" : ""
        offsiteCheckMs: 100000000
        offsiteAfterRunMs: 100000000
        offsitePlugMs: 60
    }
    SnapshotService {
        id: svcL
        live: false
        mockRecords: Fixtures.records(Date.now())
        mockOffsite: ({ state: "idle", lastOk: 1000, pending: { files: 0, bytes: 0 }, done: { files: 0, bytes: 0 }, snapshots: [] })
    }
    SnapshotService {
        id: svcK
        live: false
        offsiteAfterRunMs: 700
        offsiteCheckMs: 250
        mockOffsite: ({ state: "idle", lastOk: 1000, pending: { files: 0, bytes: 0 }, done: { files: 0, bytes: 0 }, snapshots: [] })
    }
    property bool btrfsLive: false
    Svc {
        id: svcB
        live: probe.btrfsLive
        rootTool: probe.stub + "/root_btrfs"
        statePath: ""
        stampPath: probe.run ? probe.stub + "/btrfs_stamp" : ""
        offsitePath: probe.run ? probe.stub + "/offsiteO.json" : ""
        configPath: probe.run ? probe.stub + "/cfgO/config/snapshots.jsonc" : ""
        offsiteCheckMs: 100000000
        offsiteAfterRunMs: 100000000
    }

    Window {
        id: win
        visible: true
        width: 420
        height: 700
        color: Theme.surface
        SnapshotsPage {
            id: pageL
            visible: false
            service: svcL
            fontFamily: "Inter"
            pageWidth: 380
            openMs: 0
        }
        SnapshotsPage {
            id: page
            service: svcA
            fontFamily: "Inter"
            runActive: probe.pageRun
            pageWidth: 380
            openMs: 60
            onUndoRequested: short => probe.undoAsked = short
        }
        SnapshotsPage {
            id: pageB
            visible: probe.btrfsLive
            service: svcB
            fontFamily: "Inter"
            pageWidth: 380
            openMs: 40
            onUndoRequested: short => probe.btrfsUndoAsked = short
        }
    }
    property bool pageRun: false
    property string undoAsked: ""
    property string btrfsUndoAsked: ""

    // ---- the sequence ------------------------------------------------------------------------------------------
    property int _i: 0
    property real _t0: 0
    property var steps: []
    property var scratch: ({})
    Timer {
        interval: 40
        repeat: true
        running: probe.run
        onTriggered: {
            if (probe._i >= probe.steps.length) {
                running = false;
                console.log("SUP DONE " + (probe.fails === 0 && probe.checks > 0 ? "PASS" : "FAIL") + " (" + (probe.checks - probe.fails) + "/" + probe.checks + ")");
                Qt.quit();
                return;
            }
            if (probe._t0 === 0)
                probe._t0 = Date.now();
            const w = Date.now() - probe._t0;
            let r;
            try {
                r = probe.steps[probe._i](w);
            } catch (e) {
                probe.check("run." + probe._i, false, "a step threw: " + e);
                r = true;
            }
            if (r === "wait" && w < 8000)
                return;
            if (r === "wait")
                probe.check("run.timeout" + probe._i, false, "a step waited 8 s");
            probe._i++;
            probe._t0 = 0;
        }
    }
    function cardAt(i: int): var {
        return page.cards.itemAt(i);
    }
    function openCards(): var {
        const out = [];
        for (let i = 0; i < page.cards.count; i++)
            if (page.cards.itemAt(i).open)
                out.push(i);
        return out;
    }
    function after(f: var, ms: int): var {
        return w => {
            if (w < ms)
                return "wait";
            f();
            return true;
        };
    }

    Component.onCompleted: Qt.callLater(() => {
        if (!probe.run) {
            Qt.quit();
            return;
        }
        probe.stub_list2 = Quickshell.env("SUP_LIST2") || "";
        probe.stub_list3 = Quickshell.env("SUP_LIST3") || "";
        const S = probe.steps = [];
        const add = f => S.push(f);
        const P = probe.stub;

        // ---------------- P1: no tool ----------------
        add(w => (svcM.phase === "missing" && svcA.phase === "ready") ? true : "wait");
        add(w => {
            probe.check("P1.missing", svcM.phase === "missing" && svcM.ready === false && svcM.rows.length === 0,
                        "no root tool: phase " + svcM.phase + ", ready " + svcM.ready + ", rows " + svcM.rows.length);
            const runs = svcM.calls.filter(c => c.indexOf("run ") === 0);
            probe.check("P1.quiet", runs.length === 1 && runs[0].indexOf("run test -x") === 0 && probe.failedTexts.length === 0,
                        "only `test -x` ran and nothing was said: " + JSON.stringify(runs) + " failed=" + probe.failedTexts.length);
            probe.check("P1.wants", svcM.wantsFor(["linux"]).want === false, "a missing tool wants no snapshot");
        });

        // ---------------- P2: rows ----------------
        add(w => (svcA.rows.length === 3 && !!svcA.offsite.state) ? true : "wait");
        add(w => {
            const r = svcA.rows;
            probe.check("P2.order", r.length === 3 && r[0].short === "aaaa1111" && r[1].short === "bbbb2222" && r[2].short === "cccc3333",
                        "newest first: " + r.map(x => x.short).join(","));
            probe.check("P2.title", r[0].title === "Before 112 packages" && r[2].title === "Manual", "titles: " + r.map(x => x.title).join(" | "));
            probe.check("P2.notable", r[0].notable.length === 2 && r[0].notable[0].name === "linux" && r[0].notable[0].from === "7.3.4.arch1-1" && r[0].notable[0].to === "7.3.5.arch1-1",
                        "notable with from -> to: " + JSON.stringify(r[0].notable));
            probe.check("P2.offsite", r[0].offsite === true && r[1].offsite === false, "the off-site mark follows offsite.json: " + r[0].offsite + "," + r[1].offsite);
            probe.check("P2.rule", svcA.wantsFor(["linux", "a"]).want === true && svcA.wantsFor(["a", "b"]).want === false, "the rule answers through the tool's settings");
            probe.check("P2.model", svcA.model.count === 3 && svcA.model.get(0).short === "aaaa1111", "the model mirrors the rows");
            probe.scratch.refresh0 = svcA.refreshCount;
        });

        // ---------------- P3: one open card ----------------
        add(w => page.cards.count === 3 ? true : "wait");
        add(probe.after(() => {
            const o = probe.openCards();
            probe.check("P3.default", o.length === 1 && o[0] === 0, "the newest card is open by default: " + JSON.stringify(o));
            probe.cardAt(2).toggled();
        }, 200));
        add(probe.after(() => {
            const o = probe.openCards();
            probe.check("P3.oneOpen", o.length === 1 && o[0] === 2, "a click opens that card and shuts the other: " + JSON.stringify(o));
            probe.cardAt(2).toggled();
        }, 200));
        add(probe.after(() => {
            probe.check("P3.shut", probe.openCards().length === 0, "a click on the open card shuts it: " + JSON.stringify(probe.openCards()));
            probe.cardAt(0).toggled();
        }, 200));

        // ---------------- P4: the plan and Undo ----------------
        add(w => (svcA.undoPlans["aaaa1111"] && svcA.undoPlans["aaaa1111"].state === "ok") ? true : "wait");
        add(probe.after(() => {
            const c = probe.cardAt(0);
            const line = probe.findObj(c, "planLine"), undo = probe.findObj(c, "undoButton");
            probe.check("P4.line", !!line && line.text === "2 of 3 packages can be put back; 1 old version is gone.", "the plan's line: '" + (line ? line.text : "none") + "'");
            probe.check("P4.on", undo.enabled === true, "Undo is live when the plan puts packages back");
            probe.check("P4.argv", probe.lines("usertool.log").indexOf("undo-plan aaaa1111 --json") >= 0, "the plan is asked of the user's tool: " + probe.lines("usertool.log"));
            probe.pageRun = true;
        }, 200));
        add(probe.after(() => {
            const undo = probe.findObj(probe.cardAt(0), "undoButton");
            probe.check("P4.runoff", undo.enabled === false, "Undo is dead while an update runs");
            probe.pageRun = false;
        }, 150));
        add(probe.after(() => {
            const undo = probe.findObj(probe.cardAt(0), "undoButton");
            probe.check("P4.runon", undo.enabled === true, "Undo is back when the run ends");
            undo.clicked();
        }, 150));
        add(probe.after(() => {
            probe.check("P4.ask", probe.undoAsked === "aaaa1111", "Undo asks the host to start the undo run: '" + probe.undoAsked + "'");
            probe.cardAt(2).toggled();
        }, 100));
        add(w => (svcA.undoPlans["cccc3333"] && svcA.undoPlans["cccc3333"].state === "ok") ? true : "wait");
        add(probe.after(() => {
            const c = probe.cardAt(2);
            const undo = probe.findObj(c, "undoButton"), line = probe.findObj(c, "planLine");
            probe.check("P4.nothing", undo.enabled === false && line.text.indexOf("Nothing can be put back") === 0,
                        "a plan with no files: Undo dead, the line says so: '" + line.text + "'");
        }, 200));

        // ---------------- P5: keep, delete, refusal ----------------
        add(probe.after(() => {
            probe.cardAt(0).toggled();   // open the newest again
        }, 50));
        add(probe.after(() => {
            const c = probe.cardAt(0);
            probe.findObj(c, "keepButton").clicked();
        }, 250));
        add(w => probe.lines("pkexec.log").length >= 1 ? true : "wait");
        add(probe.after(() => {
            const pc = probe.lines("pkcheck.log"), px = probe.lines("pkexec.log");
            probe.check("P5.keep", pc.some(l => l.indexOf("--action-id org.lares.snapshot.keep --process ") >= 0) && px[0] === probe.stub + "/root keep aaaa1111 on",
                        "keep: pkcheck then pkexec of the root tool: " + JSON.stringify(pc) + " " + JSON.stringify(px));
            probe.scratch.pxBefore = px.length;
            probe.cardAt(1).toggled();   // bbbb2222 is kept in the stub list: open it, a shut card's buttons read invisible whatever they say
        }, 300));
        add(probe.after(() => {
            const k = probe.cardAt(1);
            const del = probe.findObj(k, "deleteButton"), keep = probe.findObj(k, "keepButton");
            probe.check("P5.hiddenKept", svcA.rows[1].keep === true && k.open && keep.visible === true && del.visible === false,
                        "Delete is gone on a kept open card (its Keep is not): keep=" + svcA.rows[1].keep + " keepVisible=" + keep.visible + " deleteVisible=" + del.visible);
            probe.cardAt(0).toggled();
        }, 250));
        add(probe.after(() => {
            probe.findObj(probe.cardAt(0), "deleteButton").clicked();
        }, 250));
        add(w => probe.lines("pkexec.log").length >= 2 ? true : "wait");
        add(probe.after(() => {
            const px = probe.lines("pkexec.log"), pc = probe.lines("pkcheck.log");
            probe.check("P5.delete", px[1] === probe.stub + "/root delete aaaa1111" && pc.some(l => l.indexOf("org.lares.snapshot.delete") >= 0),
                        "delete: no confirm of ours, pkcheck then pkexec: " + JSON.stringify(px));
            probe.check("P5.root", probe.lines("root.log").indexOf("keep aaaa1111 on") >= 0, "the root tool really ran the verb under pkexec: " + probe.lines("root.log"));
            probe.scratch.px = px.length;
            probe.scratch.failed0 = probe.failedTexts.length;
            // the tool says no
            probe.writeFile(probe.stub + "/pkcheck.code", "1");
        }, 300));
        add(probe.after(() => svcA.remove("bbbb2222"), 150));
        add(w => probe.failedTexts.length > probe.scratch.failed0 ? true : "wait");
        add(probe.after(() => {
            probe.check("P5.refused", probe.failedTexts[probe.failedTexts.length - 1] === "Not allowed." && probe.lines("pkexec.log").length === probe.scratch.px,
                        "a refused action says so and pkexec never ran: '" + probe.failedTexts[probe.failedTexts.length - 1] + "' px=" + probe.lines("pkexec.log").length);
            probe.check("P5.errorShown", svcA.lastError === "Not allowed.", "the page can show it: lastError '" + svcA.lastError + "'");
            probe.writeFile(probe.stub + "/pkcheck.code", "0");
        }, 300));

        // ---------------- P6: refresh, identity ----------------
        add(probe.after(() => {
            probe.scratch.items = [probe.cardAt(0), probe.cardAt(1), probe.cardAt(2)];
            probe.scratch.refresh1 = svcA.refreshCount;
            probe.writeFile(probe.stub + "/list.json", probe.stub_list2);
            probe.writeFile(probe.stub + "/state.json", String(Date.now()));
        }, 400));
        add(w => svcA.rows.length === 4 ? true : "wait");
        add(probe.after(() => {
            const it = probe.scratch.items;
            probe.check("P6.statewatch", svcA.refreshCount > probe.scratch.refresh1 && svcA.rows[0].short === "dddd4444",
                        "a change of state.json read the tool again: refreshes " + probe.scratch.refresh1 + " -> " + svcA.refreshCount + ", newest " + svcA.rows[0].short);
            probe.check("P6.identity", page.cards.count === 4 && page.cards.itemAt(1) === it[0] && page.cards.itemAt(2) === it[1] && page.cards.itemAt(3) === it[2],
                        "no card was rebuilt: the three old delegates are the same objects, one below the new one");
            probe.check("P6.open", probe.openCards().length === 1, "still one open card after the refresh: " + JSON.stringify(probe.openCards()));
            probe.scratch.refresh2 = svcA.refreshCount;
            svcO.runActive;   // (read)
        }, 300));

        // ---------------- P7: off site ----------------
        // svcO has been in a run since its start: nothing may have been started
        add(probe.after(() => {
            probe.check("P7.norun", probe.lines("sysrun.log").length === 0 && svcO.phase === "ready" && svcO.offsiteEnabled === true,
                        "no copy while a run is on (service ready, off-site enabled): sysrun=" + probe.lines("sysrun.log").length + " phase=" + svcO.phase + " enabled=" + svcO.offsiteEnabled);
            probe.check("P7.mock", svcK.calls.filter(c => c.indexOf("offsite") >= 0 || c.indexOf("run ") === 0).length === 0,
                        "a mock shell starts nothing: " + JSON.stringify(svcK.calls.filter(c => c.indexOf("offsite") >= 0 || c.indexOf("run ") === 0)));
            probe.oRun = false;
        }, 900));
        add(w => probe.lines("sysrun.log").length >= 1 ? true : "wait");
        add(probe.after(() => {
            const l = probe.lines("sysrun.log");
            probe.check("P7.daily", l.length === 1 && l[0] === "--user --unit=lares-offsite --collect --nice=10 --quiet --expand-environment=no --property=SuccessExitStatus=3 /stub/lares-offsite sync --backend=restic",
                        "a run's end with nothing new, and a day since the last copy: one systemd-run: " + JSON.stringify(l));
        }, 100));
        add(probe.after(() => {
            probe.check("P7.once", probe.lines("sysrun.log").length === 1, "at most once a day: still one after several checks: " + probe.lines("sysrun.log").length);
            probe.scratch.sys0 = 1;
            probe.oRun = true;
        }, 1200));
        // a run that makes a snapshot: the copy comes afterRunMs after it ends
        add(probe.after(() => {
            probe.writeFile(probe.stub + "/list.json", probe.stub_list3);
            probe.writeFile(probe.stub + "/state.json", "x" + Date.now());
        }, 300));
        add(probe.after(() => {
            svcO.refresh();
            probe.oRun = false;
            probe.scratch.endAt = Date.now();
        }, 400));
        add(probe.after(() => {
            probe.check("P7.notyet", probe.lines("sysrun.log").length === 1, "not before the delay: " + probe.lines("sysrun.log").length);
        }, 300));
        add(w => probe.lines("sysrun.log").length >= 2 ? true : "wait");
        add(probe.after(() => {
            const dt = Date.now() - probe.scratch.endAt;
            probe.check("P7.afterRun", probe.lines("sysrun.log").length === 2 && dt >= 650, "two (here 0.7) seconds after a run that made a snapshot: started after " + dt + " ms");
        }, 100));

        // the rule itself: what asks again, and when
        add(w => {
            const H = 3600000, now = 1000 * H;
            const due = o => Words.offsiteDue(Object.assign({ enabled: true, live: true, runActive: false, busy: "", offsiteState: "idle", lastOkMs: now - H,
                                                              lastTriggerMs: now - H, nowMs: now, runEndedMs: 0, newSinceRun: false, afterMs: 120000 }, o));
            const t = [["idle, an hour since the last", {}, ""], ["idle, a day", { lastOkMs: now - 25 * H, lastTriggerMs: now - 25 * H }, "daily"],
                       ["waiting, ten minutes", { offsiteState: "waiting", lastTriggerMs: now - H / 6 }, ""],
                       ["on battery, ten minutes", { offsiteState: "waiting", cause: "battery", onBattery: true, lastTriggerMs: now - H / 6 }, ""],
                       ["on battery, the page opened", { offsiteState: "waiting", cause: "battery", onBattery: true, looked: true, lastTriggerMs: now - H / 6 }, ""],
                       ["the charger is in", { offsiteState: "waiting", cause: "battery", onBattery: false, lastTriggerMs: now - 20000 }, "retry"],
                       ["the charger is in, 3 s after a try", { offsiteState: "waiting", cause: "battery", onBattery: false, lastTriggerMs: now - 3000 }, ""],
                       ["a locked keyring, six minutes", { offsiteState: "waiting", cause: "keyring", lastTriggerMs: now - H / 10 }, "retry"],
                       ["a locked keyring, a minute, the page opened", { offsiteState: "waiting", cause: "keyring", looked: true, lastTriggerMs: now - 61000 }, "retry"],
                       ["asked for a pause, six minutes", { offsiteState: "waiting", cause: "throttled", lastTriggerMs: now - H / 10 }, ""],
                       ["signed out, two minutes, the page opened", { offsiteState: "error", cause: "signin", looked: true, lastTriggerMs: now - 120000 }, "retry"],
                       ["idle, the page opened", { looked: true }, ""], ["waiting, half an hour", { offsiteState: "waiting", lastTriggerMs: now - H / 2 }, "retry"],
                       ["an error, an hour", { offsiteState: "error" }, ""], ["an error, three hours", { offsiteState: "error", lastTriggerMs: now - 3 * H }, "retry"],
                       ["running, an hour", { offsiteState: "running" }, ""], ["running left standing, a new shell", { offsiteState: "running", lastTriggerMs: 0 }, "retry"],
                       ["waiting during an update", { offsiteState: "waiting", lastTriggerMs: now - 9 * H, runActive: true }, ""], ["off", { enabled: false, offsiteState: "waiting", lastTriggerMs: 0 }, ""],
                       ["every 6 h (snapshots.jsonc offsite.everyHours), seven hours", { everyMs: 6 * H, lastOkMs: now - 7 * H, lastTriggerMs: now - 7 * H }, "daily"],
                       ["every 48 h, a day", { everyMs: 48 * H, lastOkMs: now - 25 * H, lastTriggerMs: now - 25 * H }, ""],
                       ["after an update", { newSinceRun: true, runEndedMs: now - 200000 }, "afterRun"],
                       ["after an update, offsite.afterUpdate false", { newSinceRun: true, runEndedMs: now - 200000, afterUpdate: false }, ""],
                       ["... the day still counts", { newSinceRun: true, runEndedMs: now - 200000, afterUpdate: false, lastOkMs: now - 25 * H, lastTriggerMs: now - 25 * H }, "daily"],
                       ["status not loaded yet (ready false)", { ready: false, lastOkMs: 0, lastTriggerMs: 0 }, ""]];
            const bad = t.filter(r => due(r[1]) !== r[2]).map(r => r[0] + ": '" + due(r[1]) + "' for '" + r[2] + "'");
            probe.check("P7.rule", bad.length === 0, "the rule's table (" + t.length + "): " + (bad.length ? bad.join("; ") : "all as they must"));
            return true;
        });

        // the words: what it waits for is the battery's own word, never the file's old one
        add(w => {
            const at = Date.UTC(2026, 10, 22, 12), off = o => Words.offsiteLine(o, true, at, true), ac = o => Words.offsiteLine(o, true, at, false);
            const stale = { state: "waiting", cause: "battery", reason: "The machine is on battery; the copy waits for the charger." };
            const run = { state: "running", done: { files: 1, bytes: 1.24e9 }, pending: { files: 9, bytes: 11.5e9 } };
            const pkRun = { state: "running", pack: { phase: "packing", bytesDone: 1.5e9, totalBytes: 6e9, percent: 0.25 } };
            const pkRep = { state: "running", pack: { phase: "repair" } };
            const pkPr = { state: "running", pack: { phase: "prune" } };
            const pkWarn = { state: "idle", lastOk: at / 1000 - 300, packWarning: "retention (forget) failed: locked" };
            const t = [[off(stale).text, "Proton Drive waits for the charger"], [ac(stale).text, "Proton Drive: the copy starts in a moment"],
                       [ac(run).text, "Copying to Proton Drive"], [ac(run).figure, "1.2 / 12.7 GB"], [ac(run).fraction.toFixed(3), "0.097"],
                       [ac(pkRun).text, "Proton Drive: preparing backup"], [ac(pkRun).figure, "1.5 / 6.0 GB"], [ac(pkRun).fraction.toFixed(3), "0.250"],
                       [ac(pkRep).text, "Proton Drive: repairing index..."], [ac(pkPr).text, "Proton Drive: cleaning up old packs..."],
                       [ac(pkWarn).text, "Proton Drive: retention (forget) failed: locked"], [ac(pkWarn).tone, "warn"],
                       [ac({ state: "running" }).text, "Looking at Proton Drive"], [ac({ state: "running" }).fraction, -1],
                       [ac({ state: "waiting", cause: "keyring", reason: "x" }).text, "Proton Drive waits for the keyring (it opens with your password)"],
                       [ac({ state: "waiting", reason: "Something new." }).text, "Proton Drive: Something new."],
                       [ac({ state: "error", cause: "signin", reason: "x" }).text, "Proton Drive is signed out. Run proton-drive auth login"],
                       [ac({ state: "error", reason: "Broken." }).tone, "bad"], [Words.offsiteLine(run, false, at, false).text, ""]];
            const bad = t.filter(r => r[0] !== r[1]).map(r => "'" + r[0] + "' for '" + r[1] + "'");
            probe.check("P7.words", bad.length === 0, "the line's words (" + t.length + "): " + (bad.length ? bad.join("; ") : "all as they must"));
            return true;
        });
        // the charger: svcP waits for it, its file is fresh (no daily copy due), its timers are out of the way
        add(w => {
            if (svcP.phase === "ready" && svcP.offsite.state === "waiting")
                return true;
            if (w < 4000)
                return "wait";
            probe.check("P7.plugready", false, "the service never read its file: " + svcP.phase + " " + JSON.stringify(svcP.offsite));
            return true;
        });
        add(probe.after(() => {
            svcP._lastTriggerMs = Date.now() - 20000;
            probe.scratch.sysP = probe.lines("sysrun.log").length;
            svcP.look();
        }, 50));
        add(probe.after(() => {
            probe.check("P7.onbattery", probe.lines("sysrun.log").length === probe.scratch.sysP, "on battery the page's opening asks for nothing");
            svcP._lastTriggerMs = Date.now() - 20000;
            svcP.onBattery = false;
        }, 500));
        add(probe.after(() => {
            const sl = probe.lines("sysrun.log");
            probe.check("P7.plug", sl.length === probe.scratch.sysP + 1 && sl[sl.length - 1].indexOf("sync --backend=restic --retry") >= 0,
                        "the charger in: the copy starts with --backend and --retry, once (" + (sl.length - probe.scratch.sysP) + "): " + sl[sl.length - 1]);
            // Verify startOffsite omits --backend when status.backend is unknown (never lies with --backend=restic)
            const prevStatus = svcP._status;
            const beforeUnk = sl.length;
            svcP._status = {};
            svcP.startOffsite("daily");
            svcP._status = prevStatus;
            probe.scratch.beforeUnk = beforeUnk;
        }, 900));
        add(w => probe.lines("sysrun.log").length >= probe.scratch.beforeUnk + 1 ? true : "wait");
        add(probe.after(() => {
            const sl = probe.lines("sysrun.log");
            const last = sl[sl.length - 1] || "";
            probe.check("P7.unknownBackend", last.indexOf("--backend") < 0 && last.indexOf("/stub/lares-offsite sync") >= 0,
                        "unknown status.backend omits --backend instead of guessing restic: " + last);
        }, 100));

        // ---------------- P8: height ----------------
        add(probe.after(() => {
            page.pick = "";
            page.openMs = 500;
            probe.scratch.nh0 = page.naturalHeight;
            probe.cardAt(page.cards.count - 1).toggled();
        }, 200));
        add(probe.after(() => {
            probe.scratch.nhNow = page.naturalHeight;
        }, 20));
        add(probe.after(() => {
            probe.check("P8.target", Math.abs(page.naturalHeight - probe.scratch.nhNow) < 1.5 && page.naturalHeight <= page.maxHeight + 0.5,
                        "the asked height is the target at once, the cards' own easing does not move it: " + probe.scratch.nhNow + " -> " + page.naturalHeight);
        }, 600));

        // a list longer than the page is cut inside a card: at least its title over the cut, at least its foot under it
        add(w => {
            if (pageL.cards.count === 8)
                return true;
            if (w < 4000)
                return "wait";
            probe.check("P8.cutready", false, "the long page has " + pageL.cards.count + " cards");
            return true;
        });
        add(probe.after(() => {
            const bad = [];
            let seen = 0;
            for (const pick of ["-", "6a493314", "c3d4e5f6", "1d2e3f40"])
                for (let mh = 430; mh <= 580; mh += 3) {
                    pageL.pick = pick;
                    pageL.maxHeight = mh;
                    const room = pageL.naturalHeight - pageL._chrome;
                    let y = 0, total = 0, part = null;
                    for (let i = 0; i < pageL.cards.count; i++) {
                        const h = pageL.cards.itemAt(i).targetHeight;
                        if (part === null && room < y + h + pageL.cardGap) part = { p: room - y, h: h };
                        y += h + pageL.cardGap;
                    }
                    if (y - pageL.cardGap <= room + 0.5) continue;       // it fits
                    seen++;
                    if (pageL.naturalHeight > mh + 0.5 || !part || part.p < 37 || part.p > part.h - 9)
                        bad.push(pick + " at " + mh + ": " + (part ? part.p.toFixed(0) + " of " + part.h.toFixed(0) : "past the end") + ", height " + pageL.naturalHeight);
                }
            probe.check("P8.cut", seen > 100 && bad.length === 0, seen + " long lists, every one cut inside a card" + (bad.length ? ": NOT " + bad.length + ", " + bad.slice(0, 2).join("; ") : ""));
        }, 600));

        // theme switch: nothing breaks and the page keeps its size
        add(probe.after(() => {
            const h = page.naturalHeight;
            Theme.toggleMode();
            probe.scratch.th = h;
        }, 100));
        add(probe.after(() => {
            probe.check("P9.theme", Math.abs(page.naturalHeight - probe.scratch.th) < 1, "a theme switch moves nothing: " + probe.scratch.th + " -> " + page.naturalHeight);
        }, 700));

        // ---------------- P10: btrfs polkit reads, Roll back sheet, pending banner, stamp watch ----------------
        add(probe.after(() => {
            page.visible = false;
            probe.scratch.sysBeforeBtrfs = probe.lines("sysrun.log").length;
            probe.btrfsLive = true;
            svcB.refresh();
        }, 50));
        add(w => (svcB.phase === "ready" && svcB.isBtrfs && svcB.rows.length === 3 && svcB.undoPlans["148"] && svcB.undoPlans["148"].state === "ok") ? true : "wait");
        add(probe.after(() => {
            svcB.look();
        }, 100));
        add(probe.after(() => {
            const pc = probe.lines("pkcheck.log");
            const foot = probe.findObj(pageB, "snapperFootLine");
            const offLine = probe.findObj(pageB, "offsiteLine");
            const sysAll = probe.lines("sysrun.log");
            const sysAdded = sysAll.length - probe.scratch.sysBeforeBtrfs;
            const lastSys = sysAll.length > 0 ? sysAll[sysAll.length - 1] : "";
            probe.check("P10.pkread",
                        svcB.isBtrfs && pc.some(l => l.indexOf("org.lares.snapshot.status") >= 0)
                        && pc.some(l => l.indexOf("org.lares.snapshot.list") >= 0)
                        && pc.some(l => l.indexOf("org.lares.snapshot.plan") >= 0)
                        && pc.some(l => l.indexOf("org.lares.snapshot.files") >= 0)
                        && pc.some(l => l.indexOf("org.lares.snapshot.home") >= 0)
                        && !!foot && foot.visible && foot.text.indexOf("and 20 hourly snapshots") >= 0 && foot.text.indexOf("@home, @var_log, @pkg") >= 0
                        && !!offLine && offLine.text === "Proton Drive: save recovery key (lares snapshot offsite-key)"
                        && sysAdded === 1 && lastSys.indexOf("sync --backend=btrfs") >= 0,
                        "btrfs reads via passwordless polkit, shows foot + recovery-key reminder, and triggers overdue Proton Drive sync with --backend=btrfs (sysAdded=" + sysAdded + " lastSys='" + lastSys + "' off='" + (offLine ? offLine.text : "") + "')");
            const c0 = pageB.cards.itemAt(0);
            const btn = probe.findObj(c0, "undoButton");
            probe.check("P10.button",
                        !!btn && btn.text === "Roll back" && btn.enabled === true
                        && svcB.rows[0].addedBytes === 0 && svcB.rows[0].important === true
                        && svcB.wantsFor(["htop"]).want === true,
                        "btrfs open card offers 'Roll back', 0 row bytes, important=true, 1-pkg rule want=true: btn=" + (btn ? btn.text : "none"));
            pageB.cards.itemAt(1).toggled();   // open #145
        }, 250));
        add(w => (svcB.undoPlans["145"] && svcB.undoPlans["145"].state === "ok") ? true : "wait");
        add(probe.after(() => {
            const c1 = pageB.cards.itemAt(1);
            probe.findObj(c1, "undoButton").clicked();
        }, 150));
        add(probe.after(() => {
            const sheet = probe.findObj(pageB, "rollbackSheet");
            const qsw = probe.findObj(pageB, "quickshellWarning");
            const wasOpen = !!sheet && sheet.visible === true && !!qsw && qsw.visible === true;
            const stepped = pageB.stepBack();
            probe.check("P10.sheet",
                        wasOpen && probe.btrfsUndoAsked === ""
                        && stepped === true && pageB.confirmShort === "" && sheet.visible === false,
                        "clicking Roll back opens in-page confirmation sheet (never pacman -U undoRequested) and stepBack dismisses it: stepped=" + stepped);
            // Re-open and confirm rollback to #145
            probe.findObj(pageB.cards.itemAt(1), "undoButton").clicked();
        }, 150));
        add(probe.after(() => {
            const qsw = probe.findObj(pageB, "quickshellWarning");
            const confirmBtn = probe.findObj(pageB, "sheetConfirmButton");
            probe.check("P10.qswarn", !!qsw && qsw.visible === true && !!confirmBtn && confirmBtn.enabled === true,
                        "rollback sheet shows quickshell warning callout and live Roll back confirm button");
            confirmBtn.clicked();
        }, 150));
        add(w => (svcB.rollbackPending === true && svcB.rows.length === 4) ? true : "wait");
        add(probe.after(() => {
            const banner = probe.findObj(pageB, "pendingRollbackBanner");
            const rbtn = probe.findObj(pageB, "pendingRestartButton");
            probe.check("P10.pending",
                        !!banner && banner.visible === true && svcB.rollbackState.to === "145" && svcB.rows[0].short === "150"
                        && !!rbtn && rbtn.visible === true,
                        "rollback confirmed: safety #150 listed, pending banner visible for #145");
            rbtn.clicked();
        }, 200));
        add(probe.after(() => {
            const rnow = probe.findObj(pageB, "confirmRestartNowButton");
            const back = pageB.stepBack();
            probe.check("P10.restartConfirm", !!rnow && back === true && pageB.confirmRestart === false,
                        "Restart... asks two-step confirmation and stepBack cancels it");
            const cbtn = probe.findObj(pageB, "pendingCancelButton");
            cbtn.clicked();
        }, 150));
        add(w => svcB.rollbackPending === false ? true : "wait");
        add(probe.after(() => {
            probe.check("P10.cancelled",
                        svcB.rollbackPending === false && probe.lines("root_btrfs.log").indexOf("rollback --cancel") >= 0,
                        "Cancel button ran rollback --cancel and cleared pending state");
            probe.scratch.bref = svcB.refreshCount;
            probe.writeFile(probe.stub + "/btrfs_stamp", String(Date.now()) + "\n");
        }, 200));
        add(w => svcB.refreshCount > probe.scratch.bref ? true : "wait");
        add(probe.after(() => {
            probe.check("P10.stampwatch", svcB.refreshCount > probe.scratch.bref,
                        "touching /run/lares/snapshot.stamp refreshes SnapshotService on btrfs: " + probe.scratch.bref + " -> " + svcB.refreshCount);
        }, 100));

        // ---------------- P11: Round 2 btrfs interrupted pill, /etc diff, clean-previous, and Files (/home) ----------------
        add(probe.after(() => {
            pageB.pick = "148";
            const c2 = pageB.cards.itemAt(2);
            const pill = probe.findObj(c2, "markPill_interrupted");
            probe.check("P11.interrupted",
                        !!c2 && c2.open === false && svcB.rows[2].unfinished === true
                        && !!pill && pill.visible === true,
                        "collapsed interrupted btrfs card shows 'interrupted' pill in header");
        }, 150));
        add(w => (svcB.filesPlans["148"] && svcB.filesPlans["148"].state === "ok") ? true : "wait");
        add(probe.after(() => {
            const c0 = pageB.cards.itemAt(0);
            const etcBtn = probe.findObj(c0, "etcSummaryButton");
            if (etcBtn)
                etcBtn.clicked();
        }, 100));
        add(probe.after(() => {
            const c0 = pageB.cards.itemAt(0);
            const mkRow = probe.findObj(c0, "etcRow_/etc/mkinitcpio.conf");
            const shRow = probe.findObj(c0, "etcRow_/etc/shadow");
            if (shRow)
                shRow.clicked();
            if (mkRow)
                mkRow.clicked();
        }, 100));
        add(w => {
            const fp = svcB.filesPlans["148"];
            return fp && fp.diffs && typeof fp.diffs["/etc/mkinitcpio.conf"] === "string"
                && fp.diffs["/etc/mkinitcpio.conf"].indexOf("+MODULES=(btrfs nvidia)") >= 0 ? true : "wait";
        });
        add(probe.after(() => {
            const c0 = pageB.cards.itemAt(0);
            const diffTxt = probe.findObj(c0, "etcDiffText");
            const blog = probe.lines("root_btrfs.log");
            probe.check("P11.etcdiff",
                        !!diffTxt && diffTxt.visible && diffTxt.text.indexOf("+MODULES=(btrfs nvidia)") >= 0
                        && blog.indexOf("files 148 --diff /etc/mkinitcpio.conf") >= 0
                        && !blog.some(l => l.indexOf("--diff /etc/shadow") >= 0),
                        "world-readable /etc diff unfolds in card while root-only /etc/shadow never requests a diff");
            // Simulate booted rolled-back root with saved offsite key
            probe.writeFile(probe.stub + "/btrfs_status_cur.json", probe.readText(probe.stub + "/btrfs_status_rolledback.json"));
            probe.writeFile(probe.stub + "/btrfs_stamp", "rb-" + Date.now() + "\n");
        }, 150));
        add(w => svcB.runningOnRollback === true ? true : "wait");
        add(probe.after(() => {
            const rbLine = probe.findObj(pageB, "runningOnRollbackLine");
            const cleanBtn = probe.findObj(pageB, "cleanPreviousButton");
            const offLine = probe.findObj(pageB, "offsiteLine");
            probe.scratch.sawRb = !!rbLine && rbLine.visible && !!cleanBtn && cleanBtn.visible
                && !!offLine && offLine.text.indexOf("Proton Drive: up to date") === 0;
            if (cleanBtn)
                cleanBtn.clicked();
        }, 150));
        add(w => (!svcB.busy && svcB.runningOnRollback === false) ? true : "wait");
        add(probe.after(() => {
            const pc = probe.lines("pkcheck.log");
            const blog = probe.lines("root_btrfs.log");
            probe.check("P11.cleanprev",
                        probe.scratch.sawRb === true && svcB.runningOnRollback === false
                        && pc.some(l => l.indexOf("org.lares.snapshot.tidy") >= 0)
                        && blog.indexOf("tidy --json") >= 0,
                        "'Clean up old root' invokes tidy --json via passwordless polkit and clears rolled-back line");
            const tabs = probe.findObj(pageB, "snapshotsModeTabs");
            probe.scratch.hasModeTabs = !!tabs && tabs.visible === true;
            pageB.viewMode = "home";
        }, 150));
        add(w => !!probe.findObj(pageB, "homeEntry_Documents") ? true : "wait");
        // out and in again, now that the list is there and longer than the page: no binding loop (the run fails on one)
        add(probe.after(() => { pageB.viewMode = "system"; }, 100));
        add(probe.after(() => { pageB.viewMode = "home"; }, 100));
        add(w => !!probe.findObj(pageB, "homeEntry_Documents") ? true : "wait");
        add(probe.after(() => {
            const docRow = probe.findObj(pageB, "homeEntry_Documents");
            if (docRow)
                docRow.clicked();
        }, 100));
        add(w => !!probe.findObj(pageB, "homeEntry_budget.csv") ? true : "wait");
        add(probe.after(() => {
            const budRow = probe.findObj(pageB, "homeEntry_budget.csv");
            probe.scratch.budgetDeleted = !!budRow && budRow.deleted === true;
            if (budRow)
                budRow.clicked();
        }, 100));
        add(w => !!probe.findObj(pageB, "homeRestoreCopyButton_56") ? true : "wait");
        add(probe.after(() => {
            probe.findObj(pageB, "homeRestoreCopyButton_56").clicked();
        }, 100));
        add(w => svcB.homeNotice.indexOf("Restored copy to ~/Documents/budget (restored).csv") >= 0 ? true : "wait");
        add(probe.after(() => {
            const repBtn = probe.findObj(pageB, "homeReplaceButton_56");
            if (repBtn)
                repBtn.clicked();
        }, 100));
        add(probe.after(() => {
            const confBtn = probe.findObj(pageB, "homeConfirmReplaceButton_56");
            if (confBtn)
                confBtn.clicked();
        }, 100));
        add(w => probe.lines("root_btrfs.log").indexOf("home-replace 56 Documents/budget.csv") >= 0 && !svcB.busy ? true : "wait");
        add(probe.after(() => {
            const b1 = pageB.stepBack();   // versions -> Documents
            const b2 = pageB.stepBack();   // Documents -> ~/
            const b3 = pageB.stepBack();   // ~/ -> System (@)
            const blog = probe.lines("root_btrfs.log");
            const pc = probe.lines("pkcheck.log");
            probe.check("P11.homeview",
                        probe.scratch.hasModeTabs === true && probe.scratch.budgetDeleted === true
                        && blog.indexOf("home restore 56 Documents/budget.csv --beside") >= 0
                        && blog.indexOf("home-replace 56 Documents/budget.csv") >= 0
                        && pc.some(l => l.indexOf("org.lares.snapshot.home-replace") >= 0)
                        && b1 && b2 && b3 && pageB.viewMode === "system",
                        "Files (/home) browses deleted files, runs Restore copy & two-step Replace..., and stepBack unwinds to System (@)");
        }, 150));
    })

    property string stub_list2: ""
    property string stub_list3: ""
    FileView {
        id: writer
        printErrors: false
        watchChanges: false
        atomicWrites: false
        blockWrites: true
    }
    function writeFile(path: string, text: string): void {
        writer.path = "";
        writer.path = path;
        writer.setText(text);
    }
    Log { id: readerHelper }
    function readText(path: string): string {
        readerHelper.path = path;
        readerHelper.reload();
        return readerHelper.text();
    }
}
