pragma ComponentBehavior: Bound

import QtQuick
import QtQml.Models
import Quickshell.Io
import "../../common/system"
import "LtopPowerModel.js" as P

// =============================================================================
// LtopPower.qml -- ltop's TOTAL POWER, the whole machine's draw in watts (the cpu box's header beside the battery's in/out). The
// service owns one (LtopService.powerW / powerKind / powerSource) and feeds it every tick, ltop open or not, so the model learns on
// every discharge. The rules are LtopPowerModel.js's: a sensor (tick.power.totalW) when the daemon has one, the battery's watts
// while it discharges, and on AC an estimate learned from how the discharge followed the cpu's and the GPUs' watts and the screen.
//
//   tick            the daemon's tick (tick.power may be missing: an older ltopd)
//   open            ltop's popup is up (the screen is sampled faster then, for the estimate on AC)
//   stateDir        where power-model.json lives ($XDG_STATE_HOME/lares/ltop; "" = nothing read or written: the mock)
//   estimate, screenContent   config/ltop.jsonc `power`
//   backlightFile / backlightMax   the internal panel's backlight (PanelBacklight's device; "" = no panel: no screen term)
//   takeLuma(v, atMs)            a sample of the panel's mean luminance (ScreenLuma, from the ShellScreen hook)
//   totalW (NaN: none), kind ("sensor" | "battery" | "estimate" | ""), source (words for a hover)
//   lumaWanted, lumaIntervalMs   whether and how often the panel should be sampled (learning: 20 s; ltop open on AC: 5 s)
//   flush()                      write the model now (it is written at most once a minute while it learns, and at destruction)
// =============================================================================
Item {
    id: root

    property var tick: null
    property bool open: false
    property string stateDir: ""
    property bool estimate: true
    property bool screenContent: true
    property string backlightFile: PanelBacklight.ready ? PanelBacklight.sysRoot + "/class/backlight/" + PanelBacklight.device + "/brightness" : ""
    property real backlightMax: PanelBacklight.max

    readonly property real totalW: root._out.totalW
    readonly property string kind: root._out.kind
    readonly property string source: root._out.source
    readonly property bool lumaWanted: root.screenContent && root.estimate && root.backlightFile !== ""
        && ((root._status === "discharging" && !root._sensor) || (root.open && root._out.kind === "estimate"))
    readonly property int lumaIntervalMs: root.open ? 5000 : 20000
    // for the probe
    readonly property var model: root._model
    property string lastWhy: ""

    property var _out: ({ totalW: NaN, kind: "", source: "" })
    property string _status: ""
    property bool _sensor: false
    property var _model: null
    property var _tracker: P.newTracker()
    property real _luma: NaN
    property real _lumaAt: 0
    property real _bl: NaN
    property int _n: 0
    property bool _dirty: false
    property bool _dirMade: false

    function takeLuma(v: real, atMs: real): void {
        root._luma = v;
        root._lumaAt = atMs;
    }

    onTickChanged: root._step()
    function _step(): void {
        const t = root.tick;
        if (!t)
            return;
        // the backlight: read on every fifth tick (a sysfs file, no process), and on the first
        const bv = blViews.object as FileView;
        if (bv && (root._n % 5 === 0 || isNaN(root._bl))) {
            bv.reload();
            const raw = parseFloat(bv.text());
            root._bl = isFinite(raw) && root.backlightMax > 0 ? Math.max(0, Math.min(1, raw / root.backlightMax)) : NaN;
        }
        root._n++;
        const wall = typeof t.wall === "number" ? t.wall : Date.now();
        const screen = {
            bl: root.backlightFile !== "" && !isNaN(root._bl) ? root._bl : null,
            luma: isNaN(root._luma) ? null : root._luma,
            lumaAge: isNaN(root._luma) ? null : (wall - root._lumaAt) / 1000
        };
        const o = P.observe(t, screen);
        if (!root._model)
            root._model = P.fromJson(root._loaded, o.hasBattery ? "laptop" : "desktop");
        const cfg = { estimate: root.estimate, screenContent: root.screenContent };
        if (root.estimate) {
            const r = P.track(root._tracker, root._model, o, cfg);
            root.lastWhy = r.why;
            if (r.learnedNow)
                root._dirty = true;
        }
        root._status = o.status;
        root._sensor = o.sensorW !== null;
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
        if (root._path === "" || !root._model || !root._dirty)
            return;
        if (!root._dirMade)
            return;
        root._dirty = false;
        modelFile.setText(JSON.stringify(root._model) + "\n");
    }
    Timer {
        interval: 60000
        repeat: true
        running: root._path !== ""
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
