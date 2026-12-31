pragma ComponentBehavior: Bound

import QtQuick
import Quickshell

import "modules/common/components"
import "modules/shell"
import "modules/shell/ShellLayout.js" as ShellLayout
import "modules/shell/scale/ScaleConfig.js" as ScaleConfig

// =============================================================================
// popup_fit_probe.qml -- no popup is larger than the screen: the REAL ShellFrame over the mock services on one output of PFP_OUT (<w>x<h>@<Hyprland's
// scale>), every popup in every view and with every detail, one after another. Each is measured at rest: is its box inside the screen and off the bars at the
// other edges, and is it drawn at no less than three quarters of its size? PFP_FLOAT=1: the bars are hidden, so every popup floats. With PFP_SHOTS=<folder> each is a picture there too. Prints `PFP ok|FAIL <popup> <view>  <box> in <room>  x<ratio>` and `PFP RESULT PASS|FAIL`. tools/dev/popup_fit_probe.sh runs the sizes.
// =============================================================================
ShellRoot {
    id: root

    readonly property var out: (/^(\d+)x(\d+)@([0-9.]+)$/).exec(Quickshell.env("PFP_OUT") || "1920x1080@1")
    readonly property int outW: Number(root.out[1])
    readonly property int outH: Number(root.out[2])
    readonly property bool floats: Quickshell.env("PFP_FLOAT") === "1"
    readonly property string shots: Quickshell.env("PFP_SHOTS") || ""
    readonly property string only: Quickshell.env("PFP_ONLY") || ""
    readonly property real k: ScaleConfig.autoScale({ width: root.outW, scale: Number(root.out[3]), need: ShellLayout.needed(s.shellConfig.config, "eDP-1") }, 1)

    FloatingWindow {
        implicitWidth: root.outW
        implicitHeight: root.outH
        visible: true
        color: "#808080"
        ShellServices {
            id: s
            mode: "mock"
            windowless: true
        }
        Rectangle {
            id: stage
            anchors.fill: parent
            color: "#808080"
            ScaleRoot {
                factor: root.k
                hostWidth: root.outW
                hostHeight: root.outH
                Loader {
                    id: frameLoader
                    anchors.fill: parent
                    active: s.ready
                    sourceComponent: Component {
                        ShellFrame {
                            services: s
                            screenName: "eDP-1"
                            renderScale: root.k
                            frameScale: root.k
                        }
                    }
                }
            }
        }
    }
    readonly property var frame: frameLoader.item
    Binding {
        target: s
        property: "barsShown"
        value: false
        when: root.floats && s.settled
    }
    readonly property var engine: root.frame ? root.frame.engine : null
    readonly property var content: root.engine && root.engine.thePopup ? root.engine.thePopup.contentItem : null

    // the first item under `it` that has the member `name`
    function find(it: var, name: string): var {
        if (!it)
            return null;
        if (it[name] !== undefined)
            return it;
        for (const c of it.children || []) {
            const f = root.find(c, name);
            if (f)
                return f;
        }
        return null;
    }
    function own(name: string): var {
        return root.find(root.content, name);
    }
    function detail(key: var): void {
        root.content.openDetail(key, Qt.point(root.content.width / 2, root.content.height / 2));
    }
    function panel(key: string): void {
        const p = root.own("_panelKey");
        p._panelKey = key;
    }

    // [popup, view, what brings it there]; the first of a popup opens it
    readonly property var cases: [
        ["notes", "", null], ["windowtray", "", null], ["llm", "", null],
        ["clock", "calendar", null], ["clock", "wiki", () => root.frame.owners.clock.openWiki("discover")],
        ["clock", "timers", () => { root.content.closeWiki(); root.content.currentTab = "timers"; }], ["clock", "screentime", () => root.content.currentTab = "screentime"],
        ["weather", "mini", () => root.content.viewMode = "mini"], ["weather", "normal", () => root.content.viewMode = "normal"],
        ["weather", "normal + detail", () => root.detail({ metric: "temperature", dayIndex: 0 })],
        ["weather", "detailed", () => root.content.viewMode = "detailed"], ["weather", "detailed + detail", () => root.detail({ metric: "sunMoon", dayIndex: 1 })],
        ["player", "player", () => root.content.viewMode = "player"], ["player", "mini", () => root.content.viewMode = "mini"],
        ["stocks", "", null], ["stocks", "detail", () => root.detail(root.own("rows") && root.stockKey())],
        ["aerial", "", null], ["aerial", "a network", () => root.panel("network:" + s.aerial.wifi.networks[0].key)], ["aerial", "saved", () => root.panel("saved")],
        ["aerial", "vpn", () => root.panel("vpn")], ["aerial", "hotspot", () => root.panel("hotspot")], ["aerial", "usage", () => root.panel("usage")],
        ["aerial", "watch", () => root.panel("watch")], ["aerial", "dns", () => root.panel("pad:dns")],
        ["bridge", "", null],
        ["panorama", "displays", () => root.content.currentTab = "displays"], ["panorama", "a display", () => root.content.selected = s.panorama.displays[0].name],
        ["panorama", "presets", () => root.content.currentTab = "presets"],
        ["silicon", "", null], ["silicon", "tuning", () => root.own("openSecondary").openSecondary("tuning")], ["silicon", "gpu", () => root.own("openSecondary").openSecondary("gpu")],
        ["update", "quiet", () => root.content.verbosityMode = "quiet"], ["update", "normal", () => root.content.verbosityMode = "normal"],
        ["update", "verbose", () => root.content.verbosityMode = "verbose"], ["update", "snapshots", () => root.content.secondaryOpen = true],
        ["notifications", "", null], ["power", "", null], ["idle", "", null], ["launcher", "", null], ["clipboard", "", null], ["picker", "", null],
        ["audio", "playback", () => root.content.section = "playback"], ["audio", "cards", () => root.content.section = "cards"], ["theme", "", null],
        ["ltop", "", null], ["ltop", "a program", () => root.content.openDetail(s.ltop.procs && s.ltop.procs.length ? s.ltop.procs[0].pid : 1)],
        ["ltop", "options", () => root.content.toggleOptions()]
    ].filter(c => root.only === "" || root.only.split(" ").indexOf(c[0]) >= 0)
    function stockKey(): var {
        const l = s.stocks && s.stocks.watchlist ? s.stocks.watchlist : [];
        return { symbol: l.length ? (l[0].symbol || l[0]) : "AAPL" };
    }

    // what is out: a popup or a strip of the reels, and its details
    function bodies(): var {
        const e = root.engine;
        return [e.thePopup, e.theReel].concat(e.childPopups, e.reelChildPopups).filter(S => S && S.live);
    }
    function ofOwner(id: string): var {
        return root.bodies().find(S => S.ownerId === id) || null;
    }

    // ---- the measure: in the frame's px, a popup may cover its own bar's face line, never the screen's edge or another bar
    function measure(name: string): void {
        const e = root.engine, W = root.frame.width, H = root.frame.height;
        const bars = root.frame.engine.barsList.filter(b => b && b.visible);
        const t = edge => Math.max(0, ...bars.filter(b => b.edge === edge).map(b => b.thickness !== undefined ? b.thickness : b.height));
        const room = [t("left"), t("top"), W - t("right"), H - t("bottom")];
        const all = root.bodies().filter(S => S.box);
        for (const S of all) {
            const b = S.box, over = Math.max(room[0] - b.x0, room[1] - b.y0, b.x1 - room[2], b.y1 - room[3]);
            const small = S.fit < 0.75, ok = over <= 0.51 && !small;
            if (!ok)
                root.fails++;
            root.count++;
            console.log("PFP " + (ok ? "ok  " : "FAIL") + " " + name + (S.isChild ? " [detail]" : "") + "  " + [b.x0, b.y0, b.x1, b.y1].map(v => Math.round(v)).join(" ")
                        + " in " + room.map(v => Math.round(v)).join(" ") + "  asks " + (S.contentItem ? Math.round(S.contentItem.implicitWidth) + " x " + Math.round(S.contentItem.implicitHeight) : "-")
                        + "  x" + S.ratio.toFixed(3) + (over > 0.51 ? "  OVER " + Math.round(over) : "") + (small ? "  TOO SMALL" : ""));
        }
        if (!all.length) {
            root.fails++;
            console.log("PFP FAIL " + name + "  nothing opened");
        }
    }
    property int fails: 0
    property int count: 0
    property int at: -1
    property int still: 0
    property string was: ""
    property int waited: 0
    function next(): void {
        root.at++;
        root.still = 0;
        root.waited = 0;
        if (root.at >= root.cases.length) {
            console.log("PFP RESULT " + (root.fails || root.count < root.cases.length ? "FAIL" : "PASS") + " " + Quickshell.env("PFP_OUT") + " (" + root.count + " boxes, " + root.fails + " bad)");
            Qt.quit();
            return;
        }
        const c = root.cases[root.at], o = root.frame.owners[c[0]];
        if (!root.ofOwner(o.ownerId)) {
            if ("pinnedOpen" in o)
                o.pinnedOpen = true;
            if (typeof o.open === "function")
                o.open();
        }
        root.todo = c[2];
    }
    property var todo: null
    Timer {
        id: clock
        interval: 40
        repeat: true
        running: s.settled && root.frame !== null && (!root.floats || root.frame.hideT === 1)
        onTriggered: {
            if (root.at < 0) {
                // only where things rest is looked at: the way there may be short
                for (const m of ["openMs", "childMs", "resizeMs", "migrateMs", "childSlideMs", "contentFadeMs"])
                    root.engine[m] = 40;
                root.next();
                return;
            }
            const c = root.cases[root.at], o = root.frame.owners[c[0]];
            root.waited += 40;
            const S = root.ofOwner(o.ownerId);
            const here = !!S && S.phase === "open" && !!S.contentItem;
            if (here && root.todo) {
                try {
                    root.todo();
                } catch (x) {
                    root.fails++;
                    console.log("PFP FAIL " + c[0] + " " + c[1] + "  cannot be brought there: " + x);
                }
                root.todo = null;
                root.still = 0;
                return;
            }
            const now = JSON.stringify(root.bodies().map(x => [x.phase, x.box]));
            root.still = here && now === root.was && now.indexOf('"opening"') < 0 && now.indexOf('"closing"') < 0 ? root.still + 1 : 0;
            root.was = now;
            if (root.still < 5 && root.waited < 4000)
                return;
            if (root.still < 5) {
                root.fails++;
                console.log("PFP FAIL " + c[0] + " " + c[1] + "  never at rest: " + now.slice(0, 200));
            }
            root.measure((c[0] + " " + c[1]).trim());
            if (root.shots !== "") {
                clock.running = false;
                stage.grabToImage(r => {
                    r.saveToFile(root.shots + "/" + Quickshell.env("PFP_OUT") + "." + (c[0] + " " + c[1]).trim().replace(/[^a-z]+/g, "-") + ".png");
                    root.leave(c, o);
                    clock.running = true;
                });
                return;
            }
            root.leave(c, o);
        }
    }
    // the popup closes when its last view has been measured
    function leave(c: var, o: var): void {
        const n = root.cases[root.at + 1];
        if (!n || n[0] !== c[0]) {
            if ("pinnedOpen" in o)
                o.pinnedOpen = false;
            if (typeof o.close === "function")
                o.close();
        }
        root.next();
    }
    Timer {
        interval: 100000
        running: true
        onTriggered: {
            console.log("PFP RESULT FAIL " + Quickshell.env("PFP_OUT") + ": step " + root.at + " never came");
            Qt.quit();
        }
    }
}
