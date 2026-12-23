pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell

import "modules/common/theme"
import "modules/common/mockup"
import "modules/bar/system_update/snapshots"
import "modules/bar/system_update/snapshots/SnapshotFixtures.js" as Fixtures

// =============================================================================
// mockups/snapshots.qml -- the snapshots page of the system update popup (modules/bar/system_update/snapshots), showcasing both
// backends (`btrfs` via snapper + whole-@ rollback, and deprecated `restic`).
//
//   quickshell -p mockups/snapshots.qml
//   (SNAP_BACKEND=btrfs|restic, SNAP_SCENE=<name>, SNAP_MODE=light|dark pick a state at the start)
// =============================================================================
MockupWindow {
    id: win

    moduleId: "snapshots"
    title: "Snapshots mockup"
    content: page
    target: page

    lists: ({
            pageParams: win.pageParams
        })
    tabDefs: [
        { name: "Run", page: runPage },
        { name: "Page", lists: ["pageParams"] }
    ]

    SnapshotService {
        id: svc
        live: false
        runActive: false
        mockBackend: "btrfs"
        mockCreateMs: 6000
        mockPlanMs: 40
        onBattery: Quickshell.env("SNAP_AC") !== "1"
    }

    SnapshotsPage {
        id: page
        service: svc
        fontFamily: Quickshell.env("SNAP_FONT") || "Audiowide"
        runActive: win.running
        onUndoRequested: short => win.undone = short
    }

    property bool running: false
    property string undone: ""
    property string scene: "few"

    function _baseRecords(now) {
        return svc.mockBackend === "btrfs" ? Fixtures.btrfsRecords(now) : Fixtures.records(now);
    }
    function _clone(n) {
        const base = win._baseRecords(Date.now());
        const out = base.slice();
        for (let i = 0; out.length < n; i++) {
            const src = base[(i % (base.length - 1)) + 1];
            const c = Object.assign({}, src);
            if (svc.mockBackend === "btrfs") {
                const s = String(125 - i * 3);
                c.id = s;
                c.short = s;
            } else {
                c.short = ("0123456789abcdef" + (i * 7919 + 4099).toString(16) + "ab").slice(-8);
            }
            c.time = src.time - (i + 1) * 5 * 86400;
            c.keep = false;
            out.push(c);
        }
        return out;
    }
    function setBackend(kind) {
        page.confirmShort = "";
        page.confirmRestart = false;
        page.pick = "";
        svc.mockRollback = { pending: false, runningOnRollback: false, to: "", since: 0, previous: "" };
        svc.mockBackend = kind === "restic" ? "restic" : "btrfs";
        win.setScene(win.scene === "sheet" || win.scene === "sheet-qs" || win.scene === "pending" || win.scene === "pending-confirm" || win.scene === "rolledback" ? "few" : win.scene);
    }
    function setScene(name) {
        win.scene = name;
        page.confirmShort = "";
        page.confirmRestart = false;
        page.viewMode = "system";
        svc.mockState = "ready";
        svc.mockOffsiteKeySaved = true;
        svc.mockOffsiteEnabled = true;
        svc.mockRollback = { pending: false, runningOnRollback: false, to: "", since: 0, previous: "" };
        const now = Date.now();
        const full = win._baseRecords(now);
        if (name === "empty") svc.mockRecords = [];
        else if (name === "one") svc.mockRecords = full.slice(0, 1);
        else if (name === "first") svc.mockRecords = [Object.assign({}, full[3] || full[0], { time: Math.floor(now / 1000) - 4 * 3600, changed: [], added: svc.mockBackend === "btrfs" ? 0 : 12.7e9 })];
        else if (name === "few") svc.mockRecords = full;
        else if (name === "many") svc.mockRecords = win._clone(11);
        else if (name === "missing") svc.mockState = "missing";
        else if (name === "long") {
            const r = full.slice(0, 3).map(x => Object.assign({}, x));
            r[0].title = "";
            r[0].critical = ["linux-firmware-nvidia-extremely-long-package-name", "quickshell-git-with-a-name-that-goes-on", "nvidia-open-dkms", "mesa"];
            r[0].changed = [
                { name: "linux-firmware-nvidia-extremely-long-package-name", from: "20261001.abcdef1-1", to: "20261112.f00dcafe-1" },
                { name: "quickshell-git-with-a-name-that-goes-on", from: "0.3.1.r12.g1234567-1", to: "0.3.2.r4.gabcdef0-1" },
                { name: "nvidia-open-dkms", from: "615.35.01-1", to: "615.40.02-1" },
                { name: "mesa", from: "1:26.2.1-1", to: "1:26.2.2-1" }].concat((r[0].changed || []).slice(4));
            svc.mockRecords = r;
        } else if (name === "unfinished") {
            const r = full.slice(0, 3).map(x => Object.assign({}, x));
            r[0].state = "open";
            r[0].interrupted = true;
            r[0].changed = null;
            r[0].time = Math.floor(now / 1000) - 3 * 3600;
            svc.mockRecords = r;
        } else if (name === "etc-diff") {
            svc.mockBackend = "btrfs";
            svc.mockRecords = Fixtures.btrfsRecords(now);
            svc._mockRead();
            page.pick = "148";
            svc.requestFiles("148");
            svc.requestEtcDiff("148", "/etc/mkinitcpio.conf");
            Qt.callLater(() => {
                const c = page.cards.itemAt(0);
                if (c) {
                    c.etcOpen = true;
                    c.openDiffPath = "/etc/mkinitcpio.conf";
                }
            });
            return;
        } else if (name === "home-docs") {
            svc.mockBackend = "btrfs";
            svc.mockRecords = Fixtures.btrfsRecords(now);
            svc._mockRead();
            page.viewMode = "home";
            svc.browseHome("Documents");
            return;
        } else if (name === "home-versions") {
            svc.mockBackend = "btrfs";
            svc.mockRecords = Fixtures.btrfsRecords(now);
            svc._mockRead();
            page.viewMode = "home";
            svc.browseHome("Documents");
            svc.inspectHomeFile("Documents/budget-2026.csv");
            return;
        } else if (name === "sheet" || name === "sheet-qs") {
            svc.mockBackend = "btrfs";
            const bfull = Fixtures.btrfsRecords(now);
            svc.mockRecords = bfull;
            const targetShort = name === "sheet-qs" ? "145" : "148";
            svc._mockRead();
            svc.planUndo(targetShort);
            page.pick = targetShort;
            page.confirmShort = targetShort;
            return;
        } else if (name === "pending" || name === "pending-confirm") {
            svc.mockBackend = "btrfs";
            const bfull2 = Fixtures.btrfsRecords(now);
            svc.mockRecords = bfull2;
            svc.mockRollback = {
                pending: true, runningOnRollback: false, to: "145",
                since: Math.floor(now / 1000) - 120, previous: "@lares-previous-mock-145"
            };
            page.confirmRestart = (name === "pending-confirm");
        } else if (name === "rolledback") {
            svc.mockBackend = "btrfs";
            svc.mockRecords = Fixtures.btrfsRecords(now);
            svc.mockRollback = {
                pending: false, runningOnRollback: true, to: "145",
                since: Math.floor(now / 1000) - 1800, previous: "@lares-previous-mock-145"
            };
        } else svc.mockRecords = full;

        if (name === "busy") {
            svc.mockRecords = full;
            Qt.callLater(() => svc.create());
        }
        svc._mockRead();
    }
    function setOffsite(kind) {
        const now = Math.floor(Date.now() / 1000);
        svc.mockOffsiteEnabled = kind !== "disabled";
        svc.mockOffsiteKeySaved = kind !== "unsaved-key";
        if (kind === "idle" || kind === "unsaved-key") svc.mockOffsite = { state: "idle", reason: "", lastOk: now - 3600, pending: { files: 0, bytes: 0 }, done: { files: 0, bytes: 0 }, snapshots: ["6a493314", "b01c7e22"], pid: 0 };
        else if (kind === "running") svc.mockOffsite = { state: "running", reason: "", lastOk: now - 86400, pending: { files: 800, bytes: 2.2e9 }, done: { files: 1200, bytes: 1.2e9 }, snapshots: ["b01c7e22"], pid: 4242 };
        else if (kind === "signin") svc.mockOffsite = { state: "error", cause: "signin", reason: "Proton Drive is signed out.", lastOk: 0, pending: { files: 0, bytes: 0 }, done: { files: 0, bytes: 0 }, snapshots: [], pid: 0 };
        else if (kind === "waiting") svc.mockOffsite = { state: "waiting", reason: "The machine is on battery; the copy waits for the charger.", cause: "battery", lastOk: now - 5 * 86400, pending: { files: 10, bytes: 1e8 }, done: { files: 0, bytes: 0 }, snapshots: ["b01c7e22"], pid: 0 };
        else svc.mockOffsite = { state: "off" };
    }

    Component.onCompleted: {
        const mode = Quickshell.env("SNAP_MODE");
        if (mode === "dark" || mode === "light") Theme.setMode(mode);
        const bk = Quickshell.env("SNAP_BACKEND");
        if (bk === "restic" || bk === "btrfs") svc.mockBackend = bk;
        win.setScene(Quickshell.env("SNAP_SCENE") || "few");
        const off = Quickshell.env("SNAP_OFFSITE");
        if (off) win.setOffsite(off);
        const view = Quickshell.env("SNAP_VIEW");
        if (view === "home" || view === "system") page.viewMode = view;
        const hpath = Quickshell.env("SNAP_HOME_PATH");
        if (hpath) { page.viewMode = "home"; svc.browseHome(hpath); }
        const hfile = Quickshell.env("SNAP_HOME_FILE");
        if (hfile) { page.viewMode = "home"; svc.inspectHomeFile(hfile); }
        const open = Quickshell.env("SNAP_OPEN");
        if (open) page.pick = open;
        if (Quickshell.env("SNAP_RUN") === "1") win.running = true;
        if (Quickshell.env("SNAP_UNFOLD") === "1") Qt.callLater(() => { const c = page.cards.itemAt(0); if (c) c.listOpen = true; });
        if (Quickshell.env("SNAP_ETC_OPEN") === "1") Qt.callLater(() => {
            const c = page.cards.itemAt(0);
            if (c) {
                svc.requestFiles(c.short);
                c.etcOpen = true;
            }
        });
    }

    pages: [
        MockupPage {
            id: runPage

            TipGroup {
                title: "Backend"
                blurb: "One contract, two backends: btrfs (snapper + whole-@ rollback) and restic (deprecated, kept)."
            }
            TipRow {
                tip: "Switch between the btrfs backend (Roll back, free space summary, hourly snapper foot line) and the restic backend (Undo via pacman -U, byte sizes, Proton Drive)."
                Layout.fillWidth: true
                spacing: 8
                Button {
                    text: "btrfs (snapper)"
                    highlighted: svc.mockBackend === "btrfs"
                    onClicked: win.setBackend("btrfs")
                }
                Button {
                    text: "restic (legacy)"
                    highlighted: svc.mockBackend === "restic"
                    onClicked: win.setBackend("restic")
                }
                Item { Layout.fillWidth: true }
            }

            TipGroup {
                title: "Scenarios"
                blurb: "One click puts the mock service in a state."
            }
            TipRow {
                tip: "The records the mock serves. Empty: nothing taken yet. First / One / Few: 1 or 7–8 snapshots."
                Layout.fillWidth: true
                spacing: 8
                Repeater {
                    model: ["empty", "first", "one", "few"]
                    delegate: Button {
                        required property string modelData
                        text: modelData
                        onClicked: win.setScene(modelData)
                    }
                }
                Item { Layout.fillWidth: true }
            }
            TipRow {
                tip: "Many: 11 snapshots (the list scrolls). Long: package names that must elide. Unfinished: the newest record is still open with no update running."
                Layout.fillWidth: true
                spacing: 8
                Repeater {
                    model: ["many", "long", "unfinished"]
                    delegate: Button {
                        required property string modelData
                        text: modelData
                        onClicked: win.setScene(modelData)
                    }
                }
                Item { Layout.fillWidth: true }
            }
            TipRow {
                tip: "Not installed: the root tool is missing (the page says how to set it up). Busy: a manual snapshot is being taken. Update running: disables Roll back / Undo and Snapshot now."
                Layout.fillWidth: true
                spacing: 8
                Button { text: "not installed"; onClicked: win.setScene("missing") }
                Button { text: "taking one"; onClicked: win.setScene("busy") }
                CheckBox {
                    text: "update running"
                    checked: win.running
                    onToggled: win.running = checked
                }
                Item { Layout.fillWidth: true }
            }

            TipGroup {
                title: "Btrfs rollback"
                blurb: "Confirmation sheet, pending restart banner, and post-boot line."
            }
            TipRow {
                tip: "Inspect the btrfs rollback confirmation sheet (normal and with a quickshell/qt6 change warning) and the post-boot status line."
                Layout.fillWidth: true
                spacing: 8
                Button { text: "rollback sheet"; onClicked: win.setScene("sheet") }
                Button { text: "sheet (quickshell)"; onClicked: win.setScene("sheet-qs") }
                Button { text: "rolled-back boot"; onClicked: win.setScene("rolledback") }
                Item { Layout.fillWidth: true }
            }
            TipRow {
                tip: "Inspect the pending restart banner ('Restart to finish; hibernating keeps the current system') and its in-banner restart confirmation."
                Layout.fillWidth: true
                spacing: 8
                Button { text: "pending banner"; onClicked: win.setScene("pending") }
                Button { text: "restart confirm"; onClicked: win.setScene("pending-confirm") }
                Item { Layout.fillWidth: true }
            }

            TipGroup {
                title: "Btrfs /etc & /home"
                blurb: "Changed /etc config diff on system snapshots, and /home file history (`snapper -c home`)."
            }
            TipRow {
                tip: "Inspect world-readable /etc diffs on #148, browse ~/Documents (including a deleted CSV), or open distinct snapshot versions with Restore copy / Replace..."
                Layout.fillWidth: true
                spacing: 8
                Button { text: "/etc diff"; onClicked: win.setScene("etc-diff") }
                Button { text: "Files (/home)"; onClicked: win.setScene("home-docs") }
                Button { text: "deleted file versions"; onClicked: win.setScene("home-versions") }
                Item { Layout.fillWidth: true }
            }

            TipGroup {
                title: "Off site"
                blurb: "Proton Drive copy state on both btrfs (@lares_offsite) and restic."
            }
            TipRow {
                tip: "Inspect Proton Drive states, including the btrfs recovery-key reminder ('unsaved-key') before `lares snapshot offsite-key --confirm-saved`."
                Layout.fillWidth: true
                spacing: 8
                Repeater {
                    model: ["idle", "running", "signin", "waiting", "unsaved-key", "disabled"]
                    delegate: Button {
                        required property string modelData
                        text: modelData
                        onClicked: win.setOffsite(modelData)
                    }
                }
                Item { Layout.fillWidth: true }
            }

            TipGroup {
                title: "State"
                blurb: "What the page believes, and the calls the live service would make."
            }
            Label {
                Layout.fillWidth: true
                text: "backend: " + svc.backend + "   scene: " + win.scene + "   rows: " + svc.rows.length
                    + "   open: " + page.openShort + "   sheet: " + (page.confirmShort || "-") + "   busy: " + svc.busyKind
                    + "\npending: " + (svc.rollbackPending ? "#" + svc.rollbackState.to : "no")
                    + "   last undo asked: " + (win.undone || "-") + "   page: " + page.implicitWidth + " x " + page.naturalHeight
                    + "\ncalls: " + svc.calls.slice(-6).join(" | ")
                color: "#8A8A8C"
                font.family: "Audiowide"
                font.pixelSize: 11
                wrapMode: Text.Wrap
            }
        }
    ]

    readonly property var pageParams: [
        {
            label: "width", prop: "pageWidth", group: "Page",
            blurb: "The page beside the update popup.",
            tip: "Width of the page. 380 holds 'Before 112 packages' and a version pair on one line each; the update popup beside it is about as wide.",
            val: 380, from: 300, to: 520, step: 2
        },
        {
            label: "max height", prop: "maxHeight", group: "Page",
            tip: "The tallest the page asks for; past it the cards scroll under a fade. 560 keeps it inside a 1080 px screen under the bar with the popup beside it.",
            val: 560, from: 260, to: 900, step: 10
        },
        {
            label: "padding", prop: "padding", group: "Page",
            tip: "Space round the page, px. 12 is the popup's padding, the same on every side.",
            val: 12, from: 6, to: 24, step: 1
        },
        {
            label: "card gap", prop: "cardGap", group: "Cards",
            tip: "Space between two cards, px.",
            val: 8, from: 2, to: 20, step: 1
        },
        {
            label: "card radius", prop: "cardRadius", group: "Cards",
            tip: "Corner radius of a card. 10 is the compact radius: a card in a list is smaller than the popup (14).",
            val: 10, from: 4, to: 20, step: 1
        },
        {
            label: "open / unfold ms", prop: "openMs", group: "Cards",
            tip: "How long a card takes to open and its package list to unfold. 260 is the shell's resize time.",
            val: 260, from: 0, to: 600, step: 10
        },
        {
            label: "scroll fade", prop: "fadeHeight", group: "Cards",
            tip: "Height of the fade where the list runs under the page's top and foot, px.",
            val: 16, from: 0, to: 40, step: 1
        }
    ]
}
