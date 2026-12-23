pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Window
import QtTest
import Quickshell

import "modules/ltop/parts"
import "modules/common/theme"

// =============================================================================
// tools/dev/qml/ltop_options_drag_probe.qml -- ltop's options: a column row dragged to a new place (LtopOptions `moved`),
// pressed, moved and released for real (QtTest) on the real component, every frame sampled at afterAnimating. The host
// here plays the popup: on `moved` it hands back rows in the new order (graph BEFORE cpu, as LtopLayout.PROC_COLS has it,
// so "graph under cpu" is the panel's work). tools/dev/ltop_options_drag_probe.sh runs it. Prints `LOPTD ok|FAIL <check>`,
// `LOPTD RESULT PASS|FAIL (<n>/<n> checks)`; grabs mid-drag PNGs into $LOPTD_OUT when set.
// =============================================================================
Window {
    id: win
    visible: true
    width: 300
    height: 420
    color: Theme.surface

    property int fails: 0
    property int checks: 0
    function check(name: string, ok: bool, detail: string): void {
        win.checks++;
        if (!ok)
            win.fails++;
        console.log("LOPTD " + (ok ? "ok  " : "FAIL") + " " + name + (detail ? "  [" + detail + "]" : ""));
    }
    function same(name: string, got: var, want: var): void {
        win.check(name, JSON.stringify(got) === JSON.stringify(want), JSON.stringify(got) + " want " + JSON.stringify(want));
    }

    // ---- the host -----------------------------------------------------------------------------------------------------------
    property var order: ["pid", "name", "cmd", "threads", "user", "mem", "gpu", "gmem", "net", "io", "cpu"]
    function rowsOf(ord: var): var {
        const out = [];
        for (const k of ord) {
            if (k === "cpu")
                out.push({ kind: "col", key: "graph", label: "Cpu graph", on: true });
            out.push({ kind: "col", key: k, label: k, on: k !== "cmd" });
        }
        return out.concat([{ kind: "interval", key: "interval", label: "Update interval", value: "1s" },
                           { kind: "symbol", key: "symbol", label: "Graph symbol", value: "braille" }]);
    }
    property var events: []
    function taken(): var { const a = win.events; win.events = []; return a; }

    Item {
        id: stage
        x: 10
        y: 10
        width: opts.implicitWidth
        height: opts.implicitHeight
        Rectangle { anchors.fill: parent; color: Theme.surface }
        LtopOptions {
            id: opts
            anchors.fill: parent
            rows: win.rowsOf(win.order)
            current: 4
            onPicked: i => win.events = win.events.concat(["picked " + opts.rows[i].key])
            onMoved: (key, to) => {
                win.events = win.events.concat(["moved " + key + " " + to]);
                const ord = win.order.filter(k => k !== key);
                ord.splice(to, 0, key);
                win.order = ord;
            }
        }
    }
    function rowItem(key: string): Item {
        for (const c of opts.children)
            if (c.objectName === "ltopOptRow:" + key)
                return c;
        return null;
    }
    function ghost(): Item {
        for (const c of opts.children)
            if (c.objectName === "ltopOptGhost")
                return c;
        return null;
    }

    // ---- every frame ----------------------------------------------------------------------------------------------------------
    property var frames: []
    property bool sampling: false
    Connections {
        target: win
        function onAfterAnimating(): void {
            if (!win.sampling)
                return;
            const f = { rows: {}, ghost: win.ghost().visible ? win.ghost().y : null, ghostScale: win.ghost().scale };
            for (const k of win.order.concat(["graph"]))
                f.rows[k] = { y: win.rowItem(k).y, shown: win.rowItem(k).opacity > 0 };
            win.frames.push(f);
        }
    }

    TestCase {
        id: tc
        when: false
        name: "ltopOptionsDrag"
    }
    function waitFor(f: var, ms: int): bool {
        let t = 0;
        while (!f() && t < ms) {
            tc.wait(20);
            t += 20;
        }
        return f();
    }
    function centre(key: string, dx: real): point {
        const it = win.rowItem(key);
        return it.mapToItem(win.contentItem, dx, it.height / 2);
    }
    property string outDir: Quickshell.env("LOPTD_OUT") || ""
    property int grabs: 0
    property var shots: []
    function grab(name: string): void {
        if (!win.outDir)
            return;
        const path = win.outDir + "/" + name + ".png";
        let done = false;
        stage.grabToImage(r => {
            r.saveToFile(path);
            done = true;
        }, Qt.size(stage.width * 2, stage.height * 2));
        win.waitFor(() => done, 3000);
        win.shots.push(path);
    }
    // press on `key`, walk `dy` px in steps of 3, rest, (grab), release; frames sampled from the press to the landing
    function drag(key: string, dy: real, shot: string): void {
        const p = win.centre(key, 60);
        win.frames = [];
        win.sampling = true;
        tc.mousePress(win.contentItem, p.x, p.y);
        const n = Math.max(1, Math.ceil(Math.abs(dy) / 3));
        for (let i = 1; i <= n; i++) {
            tc.mouseMove(win.contentItem, p.x, p.y + dy * i / n, -1, Qt.LeftButton);
            tc.wait(16);
            if (shot && i === Math.round(n * 0.6))
                win.grab(shot + "-a");
        }
        tc.wait(500);
        if (shot)
            win.grab(shot + "-b");
        tc.mouseRelease(win.contentItem, p.x, p.y + dy);
        tc.wait(30);
        if (shot)
            win.grab(shot + "-c");
        win.waitFor(() => !win.ghost().visible, 3000);
        tc.wait(400);
        win.sampling = false;
    }
    // the largest step a shown, uncarried row took between two frames; and whether it went through in-between places
    function motion(key: string): var {
        let jump = 0, mids = 0;
        const ys = win.frames.filter(f => f.rows[key] && f.rows[key].shown).map(f => f.rows[key].y);
        const lo = Math.min(...ys), hi = Math.max(...ys);
        for (let i = 1; i < win.frames.length; i++) {
            const a = win.frames[i - 1].rows[key], b = win.frames[i].rows[key];
            if (a && b && a.shown && b.shown)
                jump = Math.max(jump, Math.abs(b.y - a.y));
        }
        for (const y of ys)
            if (y > lo + 1 && y < hi - 1)
                mids++;
        return { jump: jump, mids: mids, travel: hi - lo };
    }
    // the hand-over at the landing: the last frame with the ghost against the first with the row shown again
    function handover(key: string): var {
        for (let i = 1; i < win.frames.length; i++)
            if (win.frames[i - 1].ghost !== null && win.frames[i].ghost === null)
                return { ghost: win.frames[i - 1].ghost, row: win.frames[i].rows[key].y, scale: win.frames[i - 1].ghostScale };
        return null;
    }
    // the ghost's largest step between two frames while it lands (after the hand let go)
    function ghostJump(): real {
        let j = 0;
        for (let i = 1; i < win.frames.length; i++)
            if (win.frames[i - 1].ghost !== null && win.frames[i].ghost !== null)
                j = Math.max(j, Math.abs(win.frames[i].ghost - win.frames[i - 1].ghost));
        return j;
    }
    function draggableOrder(): var {
        return win.order.slice();
    }
    function drawnOrder(): var {
        // the columns sorted by where they are drawn
        return win.order.concat(["graph"]).slice().sort((a, b) => win.rowItem(a).y - win.rowItem(b).y);
    }

    Timer {
        interval: 400
        running: true
        onTriggered: {
            const R = opts.rowH;
            // a click on a row and on its switch is still `picked`
            let p = win.centre("user", 40);
            tc.mouseClick(win.contentItem, p.x, p.y);
            win.same("a click on a row is picked", win.taken(), ["picked user"]);
            const tg = win.rowItem("mem");
            p = tg.mapToItem(win.contentItem, tg.width - 20, tg.height / 2);
            tc.mouseClick(win.contentItem, p.x, p.y);
            win.same("a click on a row's switch is picked", win.taken(), ["picked mem"]);
            win.same("graph is drawn under cpu, though it comes before it", win.rowItem("graph").y - win.rowItem("cpu").y, R);

            // pid past name and cmd: moved(pid, 2)
            win.drag("pid", 2 * R + 6, "pid-down");
            win.same("a drag of pid past name and cmd emits moved(pid, 2)", win.taken(), ["moved pid 2"]);
            win.same("... and the rows stand in the new order", win.drawnOrder().slice(0, 4), ["name", "cmd", "pid", "threads"]);
            let m = win.motion("name");
            win.check("the gap opens while the hand drags: name went through in-between places", m.mids >= 2 && m.travel >= R - 1,
                      "mids " + m.mids + " travel " + m.travel);
            win.check("no row jumps: name's largest step a frame", m.jump <= 10, "jump " + m.jump);
            let h = win.handover("pid");
            win.check("the landing: the row is shown where the ghost stood, at rest scale", h !== null && Math.abs(h.ghost - h.row) < 0.6 && Math.abs(h.scale - 1) < 0.004,
                      JSON.stringify(h));
            win.check("the ghost lands in steps", win.ghostJump() <= 12, "jump " + win.ghostJump());

            // a drop back at its place: nothing
            win.drag("threads", 9, "");
            win.same("a drop back at its place emits nothing", win.taken(), []);
            win.same("... and the order stays", win.draggableOrder().slice(0, 4), ["name", "cmd", "pid", "threads"]);

            // cpu to the top: its graph goes with it
            const before = win.rowItem("cpu").y;
            win.drag("cpu", -(before - win.rowItem("name").y) - 4, "cpu-up");
            win.same("cpu to the top emits moved(cpu, 0)", win.taken(), ["moved cpu 0"]);
            win.same("... graph stays under cpu", win.rowItem("graph").y - win.rowItem("cpu").y, R);
            win.same("... drawn first, with its graph", win.drawnOrder().slice(0, 3), ["cpu", "graph", "name"]);
            m = win.motion("name");
            win.check("... rows open a two-row gap in steps", m.travel >= 2 * R - 1 && m.mids >= 2 && m.jump <= 14,
                      JSON.stringify(m));
            let gapUnder = true;
            for (const f of win.frames)
                if (f.rows.graph.shown && Math.abs(f.rows.graph.y - f.rows.cpu.y - R) > 0.5)
                    gapUnder = false;
            win.check("... graph under cpu in every frame it is drawn", gapUnder, "");

            // graph is no handle
            win.drag("graph", 2 * R, "");
            win.same("graph is not dragged by itself", win.taken(), []);
            win.check("... no ghost lifted for it", win.frames.every(f => f.ghost === null), "");

            // after all that, the click still works
            p = win.centre("threads", 40);
            tc.mouseClick(win.contentItem, p.x, p.y);
            win.same("a click after the drags is picked", win.taken(), ["picked threads"]);
            win.same("the panel's size is what it was", [opts.implicitWidth, opts.implicitHeight], [260, 20 + 8 + 14 * R + 24]);

            if (win.shots.length)
                console.log("LOPTD shots " + win.shots.join(" "));
            console.log("LOPTD RESULT " + (win.fails === 0 ? "PASS" : "FAIL") + " (" + (win.checks - win.fails) + "/" + win.checks + " checks)");
            Qt.quit();
        }
    }
}
