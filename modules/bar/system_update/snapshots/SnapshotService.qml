pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io

import "../../../common/components"
import "../../../common/locale"
import "../../../common/components/JsonComments.js" as JsonComments
import "../../../common/config/ConfigCheck.js" as Check
import "../../../common/config/ConfigSpecs.js" as Specs
import "../../../common/system"
import "SnapshotRules.js" as Rules
import "SnapshotWords.js" as Words
import "SnapshotFixtures.js" as Fixtures

// =============================================================================
// SnapshotService.qml -- the system snapshots, the shell's part (docs/contracts/snapshots.md section 11; page docs/snapshots.md).
// ONE per shell. Supports both `btrfs` (snapper via pkexec, whole-@ rollback at next restart) and `restic` (deprecated, kept).
// =============================================================================
Item {
    id: root

    property bool live: false
    property bool runActive: false

    property string rootTool: "/usr/local/lib/lares/snapshot/lares-snapshot-root"
    property string userTool: RepoRoot.dir + "/tools/snapshot/lares-snapshot"
    property string offsiteTool: RepoRoot.dir + "/tools/snapshot/lares-offsite"
    property string python: "python3"
    property string pkexec: "pkexec"
    property string pkcheck: "pkcheck"
    property string systemdRun: "systemd-run"
    property string systemctlBin: "systemctl"
    property string testBin: "test"
    property string statePath: "/.lares-snapshots/state.json"
    property string stampPath: "/run/lares/snapshot.stamp"
    property string offsitePath: ""      // $XDG_STATE_HOME/lares/snapshots/offsite.json
    property string configPath: ""       // .../config/snapshots.jsonc
    property int missingRecheckMs: 600000
    property int offsiteAfterRunMs: 120000
    property int offsiteCheckMs: 300000
    property int offsitePlugMs: 5000
    property bool onBattery: false

    readonly property bool ready: root._state === "ready"
    readonly property string phase: root._state
    readonly property var status: root._status
    readonly property string backend: root._status && root._status.backend === "btrfs" ? "btrfs" : "restic"
    readonly property string _knownBackend: root._status && (root._status.backend === "btrfs" || root._status.backend === "restic")
        ? root._status.backend : ""
    readonly property bool isBtrfs: root.backend === "btrfs"
    readonly property var snapperInfo: root._status && root._status.snapper ? root._status.snapper : null
    readonly property var rollbackState: root._status && root._status.rollback ? root._status.rollback : null
    readonly property bool rollbackPending: !!root.rollbackState && root.rollbackState.pending === true
    readonly property bool runningOnRollback: !!root.rollbackState && root.rollbackState.runningOnRollback === true
    readonly property var excludedSubvolumes: root._status && root._status.excludedSubvolumes instanceof Array ? root._status.excludedSubvolumes : []
    readonly property bool offsiteKeySaved: !root._status || root._status.offsiteKeySaved !== false
    readonly property var filesPlans: root._filesPlans
    readonly property bool homeAvailable: root.isBtrfs && !!root._homeStatus && root._homeStatus.available === true
    readonly property var homeStatus: root._homeStatus
    readonly property string homePath: root._homePath
    readonly property var homeEntries: root._homeEntries
    readonly property string homeSelected: root._homeSelected
    readonly property var homeVersionsData: root._homeVersionsData
    readonly property string homeNotice: root._homeNotice
    readonly property var rows: root._rows
    readonly property alias model: rowModel
    readonly property int rowsSerial: root._rowsSerial
    readonly property bool busy: root._acting > 0 || root._status.busy === "create" || root._status.busy === "delete"
        || root._status.busy === "tidy" || root._status.busy === "rollback"
    readonly property string busyKind: root._acting > 0 ? root._actKind : (root._status.busy ? String(root._status.busy) : "")
    readonly property real createProgress: root._createProgress
    readonly property string lastError: root._lastError
    readonly property var undoPlans: root._plans
    readonly property var offsite: root._offsite
    readonly property bool offsiteEnabled: root._offsiteEnabled
    readonly property var settings: root._status.settings ? root._status.settings : ({})
    readonly property var calls: root._calls
    readonly property int refreshCount: root._refreshes
    readonly property real repoBytes: root._status.repoBytes ? Number(root._status.repoBytes) : 0
    readonly property real freeBytes: root._status.freeBytes ? Number(root._status.freeBytes) : 0

    signal failed(string text)

    // ---- the mock's memory -------------------------------------------------------------------------------
    property string mockBackend: "restic"     // "restic" | "btrfs"
    property var mockRecords: Fixtures.records(Date.now())
    property string mockState: "ready"        // "ready" | "missing" | "norepo"
    property var mockOffsite: ({ state: "idle", reason: "", lastOk: Math.floor(Date.now() / 1000) - 86400, pending: { files: 0, bytes: 0 }, done: { files: 0, bytes: 0 }, snapshots: ["6a493314", "b01c7e22"], pid: 0 })
    property bool mockOffsiteEnabled: true
    property real mockFreeBytes: 838 * 1000 * 1000 * 1000
    property var mockSnapper: Fixtures.btrfsSnapperInfo()
    property var mockRollback: ({ pending: false, runningOnRollback: false, to: "", since: 0, previous: "" })
    property var mockExcludedSubvolumes: Fixtures.btrfsExcludedSubvolumes()
    property bool mockOffsiteKeySaved: true
    property bool mockHomeAvailable: true
    property int mockCreateMs: 2400
    property int mockPlanMs: 300

    property string _state: "unknown"
    property var _status: ({})
    property var _rows: []
    property var _records: []
    property int _rowsSerial: 0
    property var _plans: ({})
    property var _filesPlans: ({})
    property var _homeStatus: null
    property string _homePath: ""
    property var _homeEntries: []
    property string _homeSelected: ""
    property var _homeVersionsData: null
    property string _homeNotice: ""
    property var _offsite: ({ state: "off" })
    property bool _offsiteEnabled: false
    property real _offsiteEveryMs: 86400000
    property bool _offsiteAfterUpdate: true
    property var _calls: []
    property int _refreshes: 0
    property int _acting: 0
    property string _actKind: ""
    property real _createProgress: -1
    property string _lastError: ""
    property bool _refreshing: false
    property bool _again: false
    property real _lastToolCheck: 0
    property real _runEndedMs: 0
    property string _shortAtRunStart: ""
    property bool _runStartKnown: false
    property bool _newSinceRun: false
    property bool _pendingLook: false
    property real _lastTriggerMs: 0
    property real _now: Date.now()

    function _record(what: string): void {
        const c = root._calls.slice();
        c.push(what);
        root._calls = c.length > 300 ? c.slice(c.length - 300) : c;
    }

    // ---- the rule ------------------------------------------------------------------------------------------
    function wantsFor(names: var): var {
        const n = [];
        for (let i = 0; i < names.length; i++)
            n.push(String(names[i]));
        if (!root.ready)
            return { want: false, count: n.length, critical: [] };
        return Rules.wants(n, root.settings);
    }
    function rowOf(short: string, serial: int): var {
        for (let i = 0; i < root._rows.length; i++)
            if (root._rows[i].short === short)
                return root._rows[i];
        return null;
    }

    // ---- reading -------------------------------------------------------------------------------------------
    Component.onCompleted: {
        root._readOffsiteEnabled(null);
        root.refresh();
    }
    onRunActiveChanged: {
        if (root.runActive) {
            root._shortAtRunStart = root._rows.length > 0 ? root._rows[0].short : "";
            root._runStartKnown = true;
            root._newSinceRun = false;
            root._runEndedMs = 0;
        } else {
            root._plans = ({});
            root._filesPlans = ({});
            root._runEndedMs = Date.now();
            root._record("runEnded");
            root.refresh();
        }
    }
    // Passwordless polkit read (`code === 0` ONLY: never triggers an interactive password dialog on background refresh/open).
    function _readPrivilegedJson(action: string, args: var, cb: var): void {
        const id = "org.lares.snapshot." + action;
        root._job([root.pkcheck, "--action-id", id, "--process", String(root._pid)], null, (code, lines) => {
            if (code !== 0) {
                cb(-1, null);
                return;
            }
            root._job([root.pkexec, root.rootTool].concat(args), null, (c2, l2) => {
                cb(c2, root._json(l2));
            });
        });
    }
    function _readListAndFinish(st: var, usePkexec: bool): void {
        if (st.installed !== true || st.repo !== true) {
            root._finishRead("norepo", st, []);
            return;
        }
        if (usePkexec) {
            root._readPrivilegedJson("list", ["list"], (c2, ls) => {
                if (c2 !== 0 || !ls) {
                    root._finishRead("unknown", st, []);
                    return;
                }
                if (st.backend === "btrfs") {
                    root._readPrivilegedJson("home", ["home", "status"], (ch, hs) => {
                        root._homeStatus = (ch === 0 && hs) ? hs : { ok: false, available: false };
                        root._finishRead("ready", st, ls.records ? ls.records : []);
                    });
                    return;
                }
                root._homeStatus = null;
                root._finishRead("ready", st, ls.records ? ls.records : []);
            });
            return;
        }
        root._job([root.rootTool, "list"], null, (c2, l2) => {
            if (c2 === 5) {
                root._readPrivilegedJson("list", ["list"], (c3, ls3) => {
                    root._finishRead(c3 === 0 && ls3 ? "ready" : "unknown", st, ls3 && ls3.records ? ls3.records : []);
                });
                return;
            }
            const ls = root._json(l2);
            root._finishRead("ready", st, ls && ls.records ? ls.records : []);
        });
    }
    function refresh(): void {
        root._record("refresh");
        root._refreshes++;
        if (!root.live) {
            root._mockRead();
            return;
        }
        if (root._refreshing) {
            root._again = true;
            return;
        }
        if (root._state === "missing" && Date.now() - root._lastToolCheck < 60000)
            return;
        root._refreshing = true;
        root._lastToolCheck = Date.now();
        root._job([root.testBin, "-x", root.rootTool], null, (code, lines) => {
            if (code !== 0) {
                root._finishRead("missing", {}, null);
                return;
            }
            root._job([root.rootTool, "status"], null, (c1, l1) => {
                if (c1 === 5) {
                    // On btrfs, status/list need root via passwordless polkit YES (`org.lares.snapshot.{status,list}`)
                    root._readPrivilegedJson("status", ["status"], (cp, stp) => {
                        if (cp !== 0 || !stp) {
                            root._finishRead("norepo", {}, []);
                            return;
                        }
                        root._readListAndFinish(stp, true);
                    });
                    return;
                }
                const st = root._json(l1);
                if (c1 !== 0 || !st) {
                    root._finishRead("unknown", {}, null);
                    return;
                }
                root._readListAndFinish(st, false);
            });
        });
    }
    function _finishRead(state: string, st: var, records: var): void {
        const prevPending = root.rollbackPending;
        root._status = st;
        if (records !== null)
            root._publish(records);
        else if (state === "missing")
            root._publish([]);
        if (prevPending !== root.rollbackPending)
            root._plans = ({});
        root._state = state;
        root._refreshing = false;
        root._noteNewSnapshot();
        if (state === "ready" && root._pendingLook) {
            root._pendingLook = false;
            root._offsiteCheck(true);
        }
        if (root._again) {
            root._again = false;
            root.refresh();
        }
    }
    function _publish(records: var): void {
        root._records = records;
        const offs = root._offsite && root._offsite.snapshots ? root._offsite.snapshots : [];
        const bkind = root._status && root._status.backend === "btrfs" ? "btrfs" : "restic";
        const rows = Words.rowsFromList(records, { offsite: offs, runActive: root.runActive, nowMs: Date.now(), backend: bkind, style: Notation.style });
        root._rows = rows;
        root._syncModel(rows);
        root._rowsSerial++;
    }
    // The model keeps one entry per snapshot for as long as it exists: a refresh inserts, removes and moves, and never rebuilds a row.
    function _syncModel(rows: var): void {
        const want = rows.map(r => r.short);
        for (let i = rowModel.count - 1; i >= 0; i--)
            if (want.indexOf(rowModel.get(i).short) < 0)
                rowModel.remove(i);
        for (let i = 0; i < want.length; i++) {
            if (i < rowModel.count && rowModel.get(i).short === want[i])
                continue;
            let at = -1;
            for (let j = i + 1; j < rowModel.count; j++)
                if (rowModel.get(j).short === want[i]) {
                    at = j;
                    break;
                }
            if (at >= 0)
                rowModel.move(at, i, 1);
            else
                rowModel.insert(i, { short: want[i] });
        }
    }
    ListModel {
        id: rowModel
    }
    function _json(lines: var): var {
        const t = lines.join("\n").trim();
        try {
            return JSON.parse(t);
        } catch (e) {
            for (let i = lines.length - 1; i >= 0; i--) {
                try {
                    const d = JSON.parse(lines[i]);
                    if (d && typeof d === "object")
                        return d;
                } catch (e2) {
                }
            }
        }
        return null;
    }
    function _noteNewSnapshot(): void {
        const top = root._rows.length > 0 ? root._rows[0].short : "";
        if (root._runStartKnown && root._runEndedMs > 0 && top !== "" && top !== root._shortAtRunStart && !root._newSinceRun) {
            root._newSinceRun = true;
            offsiteTimer.restart();
        }
    }

    // Watches /run/lares/snapshot.stamp on btrfs, or /.lares-snapshots/state.json on restic.
    FileView {
        id: stateWatch
        path: root.live ? (root.isBtrfs ? root.stampPath : root.statePath) : ""
        watchChanges: path.length > 0
        printErrors: false
        onFileChanged: root.refresh()
    }
    Timer {
        interval: root.missingRecheckMs
        running: root.live && root._state === "missing"
        repeat: true
        onTriggered: root.refresh()
    }

    // ---- the verbs -------------------------------------------------------------------------------------------
    function _refuse(text: string): void {
        root._lastError = text;
        root._record("failed " + text);
        root.failed(text);
    }
    function _begin(kind: string): bool {
        if (!root.ready) {
            root._refuse("Snapshots are not set up.");
            return false;
        }
        if (root.busy) {
            root._refuse("A snapshot job is already running.");
            return false;
        }
        root._lastError = "";
        root._acting++;
        root._actKind = kind;
        return true;
    }
    function _end(): void {
        root._acting = Math.max(0, root._acting - 1);
        root._createProgress = -1;
    }
    function create(): void {
        root._record("create");
        if (root.runActive) {
            root._refuse("An update is running; it takes its own snapshot.");
            return;
        }
        if (!root._begin("create"))
            return;
        root._createProgress = -1;
        if (!root.live) {
            if (root.mockBackend === "btrfs") {
                const maxNum = root.mockRecords.reduce((m, r) => Math.max(m, Number(r.short) || 0), 100);
                const nextS = String(maxNum + 1);
                const rec = { version: 1, id: nextS, short: nextS, time: Math.floor(Date.now() / 1000), reason: "manual",
                    critical: [], important: false, changed: [], count: 0, state: "done", keep: false, note: "", added: 0, addedPacked: 0, post: null };
                root.mockRecords = [rec].concat(root.mockRecords);
                root._end();
                return;
            }
            mockCreate.start();
            return;
        }
        root._privileged("create", ["create"], "create", line => {
            const m = /^lares-snapshot: progress (\d+)/.exec(line);
            if (m)
                root._createProgress = Math.max(0, Math.min(1, Number(m[1]) / 100));
        }, ok => {
            root._end();
            root.refresh();
        });
    }
    function keep(short: string, on: bool): void {
        root._record("keep " + short + " " + (on ? "on" : "off"));
        if (!root._begin("keep"))
            return;
        if (!root.live) {
            root._mockSet(short, r => { r.keep = on; });
            root._end();
            return;
        }
        root._privileged("keep", ["keep", short, on ? "on" : "off"], "keep", null, ok => {
            root._end();
            root.refresh();
        });
    }
    function remove(short: string): void {
        root._record("remove " + short);
        if (!root._begin("delete"))
            return;
        if (!root.live) {
            if (root.mockRollback && root.mockRollback.pending && root.mockRollback.to === short) {
                root._end();
                root._refuse("This snapshot is the target of a pending rollback.");
                return;
            }
            root.mockRecords = root.mockRecords.filter(r => r.short !== short);
            root._mockRead();
            root._end();
            return;
        }
        root._privileged("delete", ["delete", short], "delete", null, ok => {
            root._end();
            root.refresh();
        });
    }
    function rollback(short: string): void {
        root._record("rollback " + short);
        if (root.runActive) {
            root._refuse("An update is running.");
            return;
        }
        if (!root.isBtrfs) {
            root._refuse("Rollback is only for the btrfs backend.");
            return;
        }
        if (!root._begin("rollback"))
            return;
        if (!root.live) {
            const target = root.mockRecords.find(r => r.short === short);
            const maxNum = root.mockRecords.reduce((m, r) => Math.max(m, Number(r.short) || 0), 100);
            const safetyS = String(maxNum + 1);
            const safetyRec = {
                version: 1, id: safetyS, short: safetyS, time: Math.floor(Date.now() / 1000),
                reason: "rollback", critical: [], important: false, changed: [], count: 0, state: "done",
                keep: false, note: short, undoneTime: target ? target.time : 0, added: 0, addedPacked: 0, post: null
            };
            root.mockRollback = {
                pending: true, runningOnRollback: false, to: short,
                since: Math.floor(Date.now() / 1000), previous: "@lares-previous-mock-" + short
            };
            root._plans = ({});
            root.mockRecords = [safetyRec].concat(root.mockRecords);
            root._mockRead();
            root._end();
            return;
        }
        root._privileged("rollback", ["rollback", short], "rollback", null, ok => {
            root._end();
            root._plans = ({});
            root.refresh();
        });
    }
    function cancelRollback(): void {
        root._record("rollback --cancel");
        if (root.runActive) {
            root._refuse("An update is running.");
            return;
        }
        if (!root._begin("rollback"))
            return;
        if (!root.live) {
            root.mockRollback = { pending: false, runningOnRollback: false, to: "", since: 0, previous: "" };
            root._plans = ({});
            root._mockRead();
            root._end();
            return;
        }
        root._privileged("rollback", ["rollback", "--cancel"], "cancel", null, ok => {
            root._end();
            root._plans = ({});
            root.refresh();
        });
    }
    function cleanPrevious(): void {
        root._record("tidy");
        if (root.runActive) {
            root._refuse("An update is running.");
            return;
        }
        if (!root._begin("tidy"))
            return;
        if (!root.live) {
            root.mockRollback = { pending: false, runningOnRollback: false, to: "", since: 0, previous: "" };
            root._mockRead();
            root._end();
            return;
        }
        root._privileged("tidy", ["tidy", "--json"], "clean", null, ok => {
            root._end();
            root.refresh();
        });
    }
    function requestFiles(short: string): void {
        if (!root.isBtrfs && root.mockBackend !== "btrfs")
            return;
        const have = root._filesPlans[short];
        if (have && (have.state === "ok" || have.state === "loading"))
            return;
        root._record("files " + short);
        root._setFilesPlan(short, { state: "loading", data: null, diffs: {}, text: "" });
        if (!root.live) {
            root._setFilesPlan(short, { state: "ok", data: Fixtures.btrfsFiles(short), diffs: {}, text: "" });
            return;
        }
        root._readPrivilegedJson("files", ["files", short], (cp, dp) => {
            if (cp === 0 && dp && dp.ok !== false)
                root._setFilesPlan(short, { state: "ok", data: dp, diffs: {}, text: "" });
            else
                root._setFilesPlan(short, { state: "failed", data: null, diffs: {}, text: dp && dp.error ? String(dp.error) : "Could not inspect /etc changes." });
        });
    }
    function requestEtcDiff(short: string, etcPath: string): void {
        const have = root._filesPlans[short];
        if (!have || have.state !== "ok")
            return;
        const prevDiffs = have.diffs || {};
        if (prevDiffs[etcPath] !== undefined)
            return;
        root._record("diff " + short + " " + etcPath);
        const loadingDiffs = Object.assign({}, prevDiffs);
        loadingDiffs[etcPath] = "Loading diff...";
        root._setFilesPlan(short, Object.assign({}, have, { diffs: loadingDiffs }));
        if (!root.live) {
            const nextDiffs = Object.assign({}, (root._filesPlans[short] && root._filesPlans[short].diffs) || {});
            nextDiffs[etcPath] = Fixtures.btrfsEtcDiff(short, etcPath);
            root._setFilesPlan(short, Object.assign({}, root._filesPlans[short], { diffs: nextDiffs }));
            return;
        }
        root._readPrivilegedJson("files", ["files", short, "--diff", etcPath], (cp, dp) => {
            const cur = root._filesPlans[short];
            if (!cur)
                return;
            const nextDiffs = Object.assign({}, cur.diffs || {});
            if (cp === 0 && dp && dp.ok !== false && typeof dp.diff === "string")
                nextDiffs[etcPath] = dp.diff.length > 0 ? dp.diff : "(no text difference)";
            else
                nextDiffs[etcPath] = dp && dp.error ? String(dp.error) : "Diff unavailable.";
            root._setFilesPlan(short, Object.assign({}, cur, { diffs: nextDiffs }));
        });
    }
    function _setFilesPlan(short: string, entry: var): void {
        const p = Object.assign({}, root._filesPlans);
        p[short] = entry;
        root._filesPlans = p;
    }
    function browseHome(relPath: string): void {
        const rel = String(relPath || "");
        root._record("home browse " + (rel || "~"));
        root._homeSelected = "";
        root._homeVersionsData = null;
        root._homePath = rel;
        if (!root.live) {
            const d = Fixtures.homeEntries(rel, Date.now());
            root._homeEntries = d.entries || [];
            return;
        }
        const args = rel.length > 0 ? ["home", "browse", rel] : ["home", "browse"];
        root._readPrivilegedJson("home", args, (cp, dp) => {
            if (cp === 0 && dp && dp.ok !== false) {
                root._homePath = String(dp.relPath !== undefined ? dp.relPath : rel);
                root._homeEntries = dp.entries instanceof Array ? dp.entries : [];
            } else {
                root._refuse(dp && dp.error ? String(dp.error) : "Could not read /home snapshots.");
            }
        });
    }
    function inspectHomeFile(relPath: string): void {
        const rel = String(relPath || "");
        if (rel.length === 0)
            return;
        root._record("home versions " + rel);
        root._homeSelected = rel;
        root._homeVersionsData = null;
        if (!root.live) {
            root._homeVersionsData = Fixtures.homeVersions(rel, Date.now());
            return;
        }
        root._readPrivilegedJson("home", ["home", "versions", rel], (cp, dp) => {
            if (cp === 0 && dp && dp.ok !== false)
                root._homeVersionsData = dp;
            else
                root._refuse(dp && dp.error ? String(dp.error) : "Could not read file versions.");
        });
    }
    function clearHomeSelection(): void {
        root._homeSelected = "";
        root._homeVersionsData = null;
    }
    function restoreHomeCopy(snap: string, relPath: string): void {
        root._record("home restore " + snap + " " + relPath + " --beside");
        if (!root._begin("create"))
            return;
        if (!root.live) {
            const base = relPath.split("/").pop();
            const dir = relPath.indexOf("/") >= 0 ? relPath.slice(0, relPath.lastIndexOf("/") + 1) : "";
            const dst = dir + base + " (restored #" + snap + ")";
            root._homeNotice = "Restored copy to ~/" + dst;
            root._end();
            return;
        }
        let restoredTo = "";
        root._privileged("home", ["home", "restore", snap, relPath, "--beside"], "restore", line => {
            try {
                const j = JSON.parse(line);
                if (j && j.restoredTo)
                    restoredTo = String(j.restoredTo);
            } catch (e) {}
        }, ok => {
            root._end();
            if (ok)
                root._homeNotice = restoredTo.length > 0 ? ("Restored copy to ~/" + restoredTo) : ("Restored copy from #" + snap);
        });
    }
    function replaceHomeFile(snap: string, relPath: string): void {
        root._record("home-replace " + snap + " " + relPath);
        if (!root._begin("create"))
            return;
        if (!root.live) {
            root._homeNotice = "Replaced ~/" + relPath + " from #" + snap + " (safety snapshot taken)";
            root._end();
            root.inspectHomeFile(relPath);
            return;
        }
        let safetySnap = "";
        root._privileged("home-replace", ["home-replace", snap, relPath], "replace", line => {
            try {
                const j = JSON.parse(line);
                if (j && j.safetySnap)
                    safetySnap = String(j.safetySnap);
            } catch (e) {}
        }, ok => {
            root._end();
            if (ok) {
                root._homeNotice = "Replaced ~/" + relPath + " from #" + snap + (safetySnap ? " (safety #" + safetySnap + ")" : "");
                root.inspectHomeFile(relPath);
            }
        });
    }
    function restartSystem(): void {
        root._record("restart");
        if (!root.live || Quickshell.env("LARES_NO_REBOOT") === "1")
            return;
        root._job([root.systemctlBin, "reboot"], null, (code, lines) => {
            if (code !== 0)
                root._refuse("Could not start a system restart.");
        });
    }

    // pkcheck first (0: allowed, 2: a challenge the shell's own polkit agent answers, anything else: refused), then pkexec of the root tool.
    function _privileged(action: string, args: var, verb: string, onLine: var, done: var): void {
        const id = "org.lares.snapshot." + action;
        root._job([root.pkcheck, "--action-id", id, "--process", String(root._pid)], null, (code, lines) => {
            if (code !== 0 && code !== 2) {
                root._refuse(code === 1 ? "Not allowed." : "The check for permission failed.");
                done(false);
                return;
            }
            root._job([root.pkexec, root.rootTool].concat(args), onLine, (c2, l2) => {
                const d = root._json(l2);
                const ok = c2 === 0 && (!d || d.ok !== false);
                if (!ok)
                    root._refuse(c2 === 126 || c2 === 127 ? "Not authorised." : (d && d.error ? String(d.error) : "The " + verb + " did not work."));
                done(ok);
            });
        });
    }
    readonly property int _pid: root.live ? Number(Quickshell.processId) : 0

    function planUndo(short: string): void {
        const have = root._plans[short];
        if (have && (have.state === "ok" || have.state === "loading"))
            return;
        root._record("plan " + short);
        root._setPlan(short, { state: "loading", plan: null, text: "" });
        if (!root.live) {
            mockPlan.short = short;
            mockPlan.restart();
            return;
        }
        if (root.isBtrfs) {
            root._job([root.rootTool, "plan", short], null, (c0, l0) => {
                if (c0 === 5) {
                    root._readPrivilegedJson("plan", ["plan", short], (cp, dp) => {
                        if (cp === 0 && dp && dp.backend === "btrfs")
                            root._setPlan(short, { state: "ok", plan: dp, text: "" });
                        else
                            root._setPlan(short, { state: "failed", plan: null, text: dp && dp.error ? String(dp.error) : "This cannot be worked out now." });
                    });
                    return;
                }
                const d0 = root._json(l0);
                if (c0 === 0 && d0 && d0.backend === "btrfs")
                    root._setPlan(short, { state: "ok", plan: d0, text: "" });
                else
                    root._setPlan(short, { state: "failed", plan: null, text: d0 && d0.error ? String(d0.error) : "This cannot be worked out now." });
            });
            return;
        }
        root._job([root.python, root.userTool, "undo-plan", short, "--json"], null, (code, lines) => {
            const d = root._json(lines);
            if (code === 0 && d && d.files instanceof Array)
                root._setPlan(short, { state: "ok", plan: d, text: "" });
            else
                root._setPlan(short, { state: "failed", plan: null, text: d && d.error ? String(d.error) : "This cannot be worked out now." });
        });
    }
    function _setPlan(short: string, entry: var): void {
        const p = Object.assign({}, root._plans);
        p[short] = entry;
        root._plans = p;
    }

    // ---- processes: one per ask, destroyed when it ends ----------------------------------------------------------
    function _job(argv: var, onLine: var, cb: var): void {
        if (!root.live) {
            root._record("refused " + argv.join(" "));
            return;
        }
        root._record("run " + argv.join(" "));
        const p = jobComp.createObject(root, { command: argv });
        p.lineIn.connect(line => { if (onLine) onLine(line); });
        p.finished.connect((code, lines) => {
            cb(code, lines);
            p.destroy();
        });
        p.running = true;
    }
    Component {
        id: jobComp
        Process {
            id: p
            signal lineIn(string line)
            signal finished(int code, var lines)
            property var got: []
            stdout: SplitParser {
                onRead: data => {
                    const parts = String(data).split("\n");
                    for (const s of parts) {
                        if (s.length === 0)
                            continue;
                        p.got.push(s);
                        p.lineIn(s);
                    }
                }
            }
            onExited: code => Qt.callLater(() => p.finished(code, p.got))
        }
    }

    // ---- off site --------------------------------------------------------------------------------------------
    FileView {
        id: offsiteFile
        path: root.live ? root.offsitePath : ""
        watchChanges: path.length > 0
        printErrors: false
        onLoaded: root._readOffsiteFile(offsiteFile.text())
        onFileChanged: offsiteFile.reload()
        onLoadFailed: root._readOffsiteFile("")
    }
    function _readOffsiteFile(text: string): void {
        let d = null;
        try {
            d = JSON.parse(text);
        } catch (e) {
            d = null;
        }
        root._offsite = d && typeof d === "object" ? d : { state: "off" };
        if (root._records.length > 0)
            root._publish(root._records);
    }
    ConfigFile {
        id: configFile
        path: root.live && root.configPath.length > 0 ? root.configPath : ""
        watchChanges: path.length > 0
        onLoaded: root._readOffsiteEnabled(configFile.text())
        onLoadFailed: root._readOffsiteEnabled("")
    }
    function _readOffsiteEnabled(text: string): void {
        if (!root.live) {
            root._offsiteEnabled = root.mockOffsiteEnabled;
            root._offsite = root.mockOffsite;
            return;
        }
        let on = false;
        try {
            const d = JSON.parse(JsonComments.strip(text || ""));
            on = !!d && !!d.offsite && d.offsite.enabled === true;
            const o = Check.read(Specs.specOf("snapshots"), d && typeof d === "object" ? d : {}).settings.offsite;
            root._offsiteEveryMs = o.everyHours * 3600000;
            root._offsiteAfterUpdate = o.afterUpdate;
        } catch (e) {
            on = false;
        }
        root._offsiteEnabled = on;
    }
    onMockOffsiteChanged: if (!root.live) root._offsite = root.mockOffsite
    onMockOffsiteEnabledChanged: if (!root.live) root._offsiteEnabled = root.mockOffsiteEnabled

    Timer {
        id: offsiteTimer
        interval: root.offsiteAfterRunMs
        onTriggered: root._offsiteCheck(false)
    }
    Timer {
        interval: root.offsiteCheckMs
        running: root._offsiteEnabled
        repeat: true
        onTriggered: root._offsiteCheck(false)
    }
    on_OffsiteEnabledChanged: if (root._offsiteEnabled && root.live) offsiteTimer.restart()
    onOnBatteryChanged: if (!root.onBattery && root._offsiteEnabled && root.live) plugTimer.restart()
    Timer {
        id: plugTimer
        interval: root.offsitePlugMs
        onTriggered: root._offsiteCheck(false)
    }
    function look(): void {
        if (!root.live)
            return;
        if (!root.ready) {
            root._pendingLook = true;
            return;
        }
        root._offsiteCheck(true);
    }
    function _offsiteCheck(looked: bool): void {
        const why = Words.offsiteDue({ enabled: root._offsiteEnabled, live: root.live, ready: root.ready, runActive: root.runActive, busy: root.busy,
            backend: root._knownBackend,
            offsiteState: root._offsite ? root._offsite.state : "", cause: root._offsite && root._offsite.cause ? root._offsite.cause : "",
            onBattery: root.onBattery, looked: looked === true, lastOkMs: (root._offsite && root._offsite.lastOk ? root._offsite.lastOk : 0) * 1000,
            lastTriggerMs: root._lastTriggerMs, nowMs: Date.now(), runEndedMs: root._runEndedMs, newSinceRun: root._newSinceRun,
            afterMs: root.offsiteAfterRunMs, everyMs: root._offsiteEveryMs, afterUpdate: root._offsiteAfterUpdate });
        if (why === "") {
            if (root._newSinceRun && root.runActive)
                offsiteTimer.restart();
            return;
        }
        root.startOffsite(why);
    }
    function startOffsite(why: string): void {
        root._lastTriggerMs = Date.now();
        root._newSinceRun = false;
        root._record("offsite " + why);
        const argv = [root.systemdRun, "--user", "--unit=lares-offsite", "--collect", "--nice=10", "--quiet", "--expand-environment=no",
                      "--property=SuccessExitStatus=3", root.offsiteTool, "sync"];
        if (root._knownBackend !== "")
            argv.push("--backend=" + root._knownBackend);
        if (why === "retry")
            argv.push("--retry");
        root._job(argv, null, (code, lines) => root._record("offsite exit " + code));
    }

    // ---- the mock ----------------------------------------------------------------------------------------------
    function _mockRead(): void {
        root._readOffsiteEnabled(null);
        if (root.mockState !== "ready") {
            root._status = {};
            root._publish([]);
            root._state = root.mockState;
            return;
        }
        const isBt = root.mockBackend === "btrfs";
        root._status = {
            version: 1,
            backend: isBt ? "btrfs" : "restic",
            backendWhy: isBt ? "auto: / is btrfs with snapper config root" : "auto: / is ext4",
            installed: true,
            repo: true,
            off: false,
            enabled: true,
            count: root.mockRecords.length,
            repoBytes: isBt ? 0 : root.mockRecords.reduce((a, r) => a + (r.added || 0), 0),
            freeBytes: root.mockFreeBytes,
            snapper: isBt ? root.mockSnapper : null,
            rollback: isBt ? root.mockRollback : null,
            excludedSubvolumes: isBt ? root.mockExcludedSubvolumes : [],
            offsiteKeySaved: isBt ? root.mockOffsiteKeySaved : true,
            busy: "",
            settings: { backend: isBt ? "btrfs" : "restic" },
            problems: []
        };
        root._homeStatus = isBt && root.mockHomeAvailable ? Fixtures.homeStatus(Date.now()) : null;
        if (isBt && root.mockHomeAvailable && root._homeEntries.length === 0)
            root._homeEntries = Fixtures.homeEntries(root._homePath, Date.now()).entries || [];
        root._publish(root.mockRecords);
        root._state = "ready";
    }
    function _mockSet(short: string, fn: var): void {
        root.mockRecords = root.mockRecords.map(r => {
            if (r.short !== short)
                return r;
            const c = Object.assign({}, r);
            fn(c);
            return c;
        });
        root._mockRead();
    }
    onMockBackendChanged: if (!root.live) { root._plans = ({}); root._filesPlans = ({}); root._mockRead(); }
    onMockRollbackChanged: if (!root.live) { root._plans = ({}); root._filesPlans = ({}); root._mockRead(); }
    onMockOffsiteKeySavedChanged: if (!root.live) root._mockRead()
    onMockHomeAvailableChanged: if (!root.live) root._mockRead()
    onMockSnapperChanged: if (!root.live) root._mockRead()
    onMockRecordsChanged: if (!root.live && root._state !== "unknown") root._mockRead()
    onMockStateChanged: if (!root.live) root._mockRead()
    Timer {
        id: mockCreate
        interval: 100
        repeat: true
        property int step: 0
        onTriggered: {
            mockCreate.step++;
            root._createProgress = Math.min(1, mockCreate.step * mockCreate.interval / Math.max(1, root.mockCreateMs));
            if (root._createProgress >= 1) {
                mockCreate.stop();
                mockCreate.step = 0;
                const short = ("0123456789abcdef" + Math.random().toString(16).slice(2)).slice(-8);
                const rec = { version: 1, id: short + "0".repeat(56), short: short, time: Math.floor(Date.now() / 1000), reason: "manual", critical: [], changed: [],
                    count: 0, state: "done", keep: false, note: "", added: 0.4 * 1000000000 };
                root.mockRecords = [rec].concat(root.mockRecords);
                root._end();
            }
        }
    }
    Timer {
        id: mockPlan
        property string short: ""
        interval: root.mockPlanMs
        onTriggered: {
            const rec = root._records.find(r => r.short === mockPlan.short);
            const pl = root.mockBackend === "btrfs"
                ? Fixtures.btrfsPlan(mockPlan.short, rec, root.mockRollback && root.mockRollback.pending === true)
                : Fixtures.plan(mockPlan.short, rec);
            root._setPlan(mockPlan.short, { state: "ok", plan: pl, text: "" });
        }
    }
}
