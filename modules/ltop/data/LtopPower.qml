pragma ComponentBehavior: Bound

import QtQuick
import QtQml.Models
import Quickshell.Io
import "../../common/system"
import "LtopPowerModel.js" as P

// =============================================================================
// LtopPower.qml -- ltop's TOTAL POWER, the whole machine's draw in watts (the cpu box's header beside the battery's in/out). The
// service owns one (LtopService.powerW / powerKind / powerSource) and feeds it every tick, ltop open or not. The rules are
// LtopPowerModel.js's: a sensor (tick.power.totalW) when the daemon has one, the battery's watts while it discharges, and on AC an
// estimate learned from how the discharge followed the cpu's and the GPUs' watts and the screen. It learns in LESSONS on battery that
// thin out over two months and end; what it was taught in (`place`) and the battery's own figure tell when one is worth it again.
//
//   tick            the daemon's tick (tick.power may be missing: an older ltopd)
//   hello           ltopd's; panelMode: the internal panel's, "" with none
//   place           what the model is taught in, a line of facts (a probe hands its own)
//   open            ltop's popup is up (the screen is sampled faster then, for the estimate on AC)
//   lesson          one is on: the ticks have to come every few seconds
//   stateDir        where power-model.json lives ($XDG_STATE_HOME/lares/ltop; "" = nothing read or written: the mock)
//   estimate, screenContent   config/ltop.jsonc `power`
//   backlightFile / backlightMax   the internal panel's backlight (PanelBacklight's device; "" = no panel: no screen term)
//   takeLuma(v, atMs)            a sample of the panel's mean luminance (ScreenLuma, from the ShellScreen hook)
//   totalW (NaN: none), kind ("sensor" | "battery" | "estimate" | ""), source (words for a hover)
//   lumaWanted, lumaIntervalMs   whether and how often the panel should be sampled (a lesson: 20 s; ltop open on AC: 5 s)
//   flush()                      write the model now (it is written a minute after it changed, and at destruction)
// =============================================================================
Item {
    id: root

    property var tick: null
    property var hello: null
    property string panelMode: ""
    property bool open: false
    property string stateDir: ""
    property bool estimate: true
    property bool screenContent: true
    property string backlightFile: PanelBacklight.ready ? PanelBacklight.sysRoot + "/class/backlight/" + PanelBacklight.device + "/brightness" : ""
    property real backlightMax: PanelBacklight.max

    readonly property real totalW: root._out.totalW
    readonly property string kind: root._out.kind
    readonly property string source: root._out.source
    readonly property bool _looks: root.screenContent && root.estimate && root.backlightFile !== ""
    readonly property bool lumaWanted: root._looks && (root._due || (root.open && root._out.kind === "estimate"))
    readonly property int lumaIntervalMs: root.open ? 5000 : 20000
    // for the probe
    readonly property var model: root._model
    property string lastWhy: ""

    // A lesson is due, on battery. It is on only while the screen can be seen (locked or under a fullscreen window it cannot).
    property bool _due: false
    property bool _seen: false
    readonly property bool lesson: root._due && (root._seen || !root._looks)
    // What the draw hangs on beside the chips' own watts, and no session changes: the kernel's series and options and the firmware (how deep
    // the parts sleep), what the machine is made of, which card has the panel, and the panel's mode.
    property string place: {
        const h = root.hello;
        return !h || !h.kernel || h.bios === undefined || !Machine.known ? "" : [h.kernel.replace(/^(\d+\.\d+).*/, "$1"), h.cmdline, h.bios,
            Machine.build, PanelBacklight.device, root.panelMode].join("\n");
    }

    property var _out: ({ totalW: NaN, kind: "", source: "" })
    property var _model: null
    property var _tracker: P.newTracker()
    property real _luma: NaN
    property real _lumaAt: 0
    property real _bl: NaN
    property real _blAt: 0
    property bool _dirty: false
    property bool _dirMade: false

    function takeLuma(v: real, atMs: real): void {
        root._luma = v;
        root._lumaAt = atMs;
        root._seen = true;
    }

    onTickChanged: root._step()
    function _step(): void {
        const t = root.tick;
        if (!t)
            return;
        const wall = typeof t.wall === "number" ? t.wall : Date.now();
        // the backlight: every few seconds at most (a sysfs file, no process)
        const bv = blViews.object as FileView;
        if (bv && (Math.abs(wall - root._blAt) >= 4500 || isNaN(root._bl))) {
            root._blAt = wall;
            bv.reload();
            const raw = parseFloat(bv.text());
            root._bl = isFinite(raw) && root.backlightMax > 0 ? Math.max(0, Math.min(1, raw / root.backlightMax)) : NaN;
        }
        const screen = {
            bl: root.backlightFile !== "" && !isNaN(root._bl) ? root._bl : null,
            luma: isNaN(root._luma) ? null : root._luma,
            lumaAge: isNaN(root._luma) ? null : (wall - root._lumaAt) / 1000
        };
        const o = P.observe(t, screen);
        if (!root._model)
            root._model = P.fromJson(root._loaded, o.hasBattery ? "laptop" : "desktop");
        const cfg = { estimate: root.estimate, screenContent: root.screenContent };
        root._seen = screen.lumaAge !== null && screen.lumaAge <= P.DEFAULTS.lumaFreshS;
        let due = false;
        if (root.estimate) {
            if (o.status === "discharging" && P.at(root._model, root.place, wall))
                root._dirty = true;
            const r = P.track(root._tracker, root._model, o, cfg);
            root.lastWhy = r.why;
            due = r.lesson;
            if (r.changed)
                root._dirty = true;
        }
        root._due = due;
        const d = P.decide(o, root._tracker, root._model, cfg);
        if (d.kind !== root._out.kind || d.source !== root._out.source || d.totalW !== root._out.totalW)
            root._out = d;
    }

    // ---- power-model.json --------------------------------------------------------------------------------------------------------
    readonly property string _path: root.stateDir === "" ? "" : root.stateDir + "/power-model.json"
    property var _loaded: null
    Component.onCompleted: {
        if (root._path === "")
            return;
        mkdir.running = true;
        try {
            const text = modelFile.text();
            root._loaded = text ? JSON.parse(text) : null;
        } catch (e) {
            root._loaded = null;
        }
    }
    Component.onDestruction: root.flush()
    function flush(): void {
        if (!root._dirMade || !root._model || !root._dirty)
            return;
        root._dirty = false;
        modelFile.setText(JSON.stringify(root._model) + "\n");
    }
    Timer {
        interval: 60000
        running: root._dirty && root._dirMade
        onTriggered: root.flush()
    }
    Process {
        id: mkdir
        command: ["mkdir", "-p", root.stateDir]
        onExited: code => {
            if (code !== 0)
                return;
            root._dirMade = true;
        }
    }
    FileView {
        id: modelFile
        path: root._path
        blockLoading: true
        printErrors: false
    }
    // one FileView per backlight path: a FileView re-pointed reads the PREVIOUS file's bytes, and the panel's device is
    // found a moment after the start (PanelBacklight's scan)
    Instantiator {
        id: blViews
        model: root.backlightFile !== "" ? [root.backlightFile] : []
        delegate: FileView {
            required property string modelData
            path: modelData
            blockAllReads: true
            printErrors: false
        }
    }
}
