pragma ComponentBehavior: Bound

import QtQuick

import "../common/components"
import "../common/popup"
import "../common/scroll"
import "../common/theme"
import "parts"
import "data/LtopModel.js" as M
import "data/LtopLayout.js" as L
import "../common/components/EditKeys.js" as EK
import "../common/components/Mix.js" as Mix

// =============================================================================
// LtopPopup.qml -- ltop, the system monitor (btop's replacement: docs/ltop.md). A drop-in content for the bar's popup:
// btop's boxes (cpu, mem, net, disks, proc, gpu) and ltop's (sensors, NPU) laid out by btop's own arithmetic
// (LtopLayout.js: every box at its natural size, the process list takes the rest, nothing overlaps at any size), btop's
// border labels (every key's word on the box it acts on, a click does what the key does), btop's keys
// (LtopModel.keyAction: no letter ever closes, Escape is the only way out), btop's mouse, and Lares' own gestures: a
// sideways two-finger swipe steps the presets (p / P), a wheel over a graph box zooms its time window, a process row
// dragged left asks to terminate it, the process list scrolls with the shell's one feel.
//
// The content contract (docs/contracts/gooey_engine.md section 5):
//   implicitWidth / implicitHeight   the user's size (drag any free edge: PopupEdgeResize), never under the boxes' minimum
//   alongShift, liveResizeActive, hostRoom
//   keyboardFocusRequest             the owner's PopupKeys (`keys`: "hover", and "keyHeld" when opened by its key -- the keys
//                                    without a grab, the pointer left to the windows: docs/contracts/popup_keys.md)
//   handleEscape()                   a dialog, the help, the filter, the options, the detail, in that order
//   secondaryComponent / secondaryOpen / secondaryAnchor / secondarySide / secondaryKey   the process detail (Enter: the
//                                    key is its pid) or the options (o / F2: the key "options")
//
// Inputs: `service` (LtopService), `config` (config/ltop.jsonc's values), `savedSize` ({w, h, shift} or null).
// Outputs: `sizeCommitted(w, h, shift)`, `openSiliconRequested()`, `openAerialRequested()`, `closeRequested()`.
// The view's state (boxes, preset, sort, mode, columns, zoom, interval...) is btop's to remember: the service keeps it in
// view.json, read when the content is built and written as it changes; config/ltop.jsonc holds the defaults.
// =============================================================================
FocusScope {
    id: pop

    property var service: null
    property var config: ({})
    property var savedSize: null
    property PopupKeys keys: null
    property bool canOpenSilicon: false
    property bool canOpenAerial: false
    property real pad: 12
    // How much of its hue a box's carve carries (btop's coloured box lines, subtle): config/ltop.jsonc `boxHues`.
    property real boxHueShare: pop.cfg.hueShare

    signal sizeCommitted(real w, real h, real shift)
    signal openSiliconRequested
    signal openAerialRequested
    signal closeRequested

    // ---- settings: config/ltop.jsonc over the defaults (the spec's: modules/common/config/specs/ltop.js) --------------
    readonly property var cfg: {
        const c = pop.config || {};
        const pick = (o, d) => Object.assign({}, d, o || {});
        return {
            graphSymbol: ["smooth", "dots", "blocks"].indexOf(c.graphSymbol) >= 0 ? c.graphSymbol : "smooth",
            cpu: pick(c.cpu, { graphUpper: "total", graphLower: "total", invertLower: true, singleGraph: false }),
            gpu: pick(c.gpu, { graphUpper: "util", graphLower: "util", invertLower: true, singleGraph: false }),
            presets: c.presets instanceof Array && c.presets.length > 0 ? c.presets.map(l => pop._boxes(l)) : M.PRESETS,
            graphSeconds: c.graphSeconds > 0 ? c.graphSeconds : 120,
            size: pick(c.size, { w: 880, h: 864 }),
            clock: c.clock !== false,
            columns: c.columns instanceof Array ? c.columns : L.PROC_DEFAULT_COLS,
            hueShare: typeof c.boxHues === "number" ? Math.max(0, Math.min(1, c.boxHues)) : 0.4
        };
    }

    // ---- the view's state (view.json over the config: LtopService.savedView) ------------------------------------------
    // "io" is the disks box's name before round 2: read as "disks".
    function _boxes(l: var): var {
        return l.map(b => b === "io" ? "disks" : b).filter((b, i, all) => M.BOXES.indexOf(b) >= 0 && all.indexOf(b) === i);
    }
    property var shown: pop.config && pop.config.boxes instanceof Array ? pop._boxes(pop.config.boxes) : M.PRESETS[0]
    property int preset: 0
    property string mode: pop.config && pop.config.mode === "tree" ? "tree" : pop.config && pop.config.mode === "apps" ? "apps" : "flat"
    property string sortKey: pop.config && M.SORTS.indexOf(pop.config.sort) >= 0 ? pop.config.sort : "cpu lazy"
    property bool reversed: false
    property bool perCore: !(pop.config && pop.config.procPerCore === false)
    property bool memBytes: true
    property bool ioMode: false
    property bool netAuto: true
    property string netIface: ""
    property bool netSync: false
    property var procCols: pop.cfg.columns
    // Every column's place, on or off (the options' drag, round 3): `procCols` (what is on) always follows it. Kept in
    // view.json as `order`; the cpu graph has no place of its own (it stands before cpu: LtopLayout.procPlan).
    property var colOrder: L.PROC_COLS.map(c => c.key)
    // the cpu box's core graphs (the "graphs" label in its sub-box): on, they show at any width (LtopLayout.cpuPlan)
    property bool coreGraphs: true
    property string graphSymbol: pop.cfg.graphSymbol
    property int span: pop.cfg.graphSeconds
    // a session's
    property string filter: ""
    property bool filtering: false
    property string _filterBefore: ""
    property string selectedKey: ""
    property var collapsed: ({})
    property var appsOpen: ({})
    property bool paused: false
    property var _pausedList: []
    property bool following: false
    property var netZero: ({})
    property var dialog: null
    property bool help: false
    property string notice: ""
    property int optIndex: 0

    property bool _restored: false
    function _restore(): void {
        const v = pop.service ? pop.service.savedView : null;
        if (v && typeof v === "object") {
            if (v.shown instanceof Array)
                pop.shown = v.shown.filter(b => M.BOXES.indexOf(b) >= 0);
            if (typeof v.preset === "number")
                pop.preset = v.preset;
            if (["flat", "tree", "apps"].indexOf(v.mode) >= 0)
                pop.mode = v.mode;
            if (M.SORTS.indexOf(v.sort) >= 0)
                pop.sortKey = v.sort;
            pop.reversed = !!v.reversed;
            // a view of version 1 kept per-core off as nobody's choice (the default was off until round 4): the default now
            if (v.v >= 2)
                pop.perCore = !!v.perCore;
            pop.memBytes = v.memBytes !== false;
            pop.ioMode = !!v.ioMode;
            pop.netAuto = v.netAuto !== false;
            if (typeof v.netIface === "string")
                pop.netIface = v.netIface;
            pop.netSync = !!v.netSync;
            if (v.order instanceof Array) {
                const known = v.order.filter(k => L.PROC_COLS.some(c => c.key === k));
                pop.colOrder = known.concat(L.PROC_COLS.map(c => c.key).filter(k => known.indexOf(k) < 0));
            }
            if (v.cols instanceof Array)
                pop.procCols = pop.colOrder.filter(k => v.cols.indexOf(k) >= 0);
            pop.coreGraphs = v.coreGraphs !== false;
            if (v.wBeforeCores > 0)
                pop._wBeforeCores = v.wBeforeCores;
            if (["smooth", "dots", "blocks"].indexOf(v.graphSymbol) >= 0)
                pop.graphSymbol = v.graphSymbol;
            if (v.span > 0)
                pop.span = v.span;
        }
        pop._restored = true;
    }
    readonly property var _view: ({
        v: 2, shown: pop.shown, preset: pop.preset, mode: pop.mode, sort: pop.sortKey, reversed: pop.reversed,
        perCore: pop.perCore, memBytes: pop.memBytes, ioMode: pop.ioMode, netAuto: pop.netAuto, netIface: pop.netIface,
        netSync: pop.netSync, cols: pop.procCols, order: pop.colOrder, coreGraphs: pop.coreGraphs, wBeforeCores: pop._wBeforeCores,
        graphSymbol: pop.graphSymbol, span: pop.span,
        interval: pop.service ? pop.service.interval : 1000
    })
    on_ViewChanged: if (pop._restored && pop.service) pop.service.saveView(pop._view)

    // ---- what is shown: every tick, or every n-th whole beat for an interval over the beat (btop's update_ms) ----------
    property var t: null
    property var _procs: []
    // The open is done (the owner: the engine's slot at rest). The first list lands only then, so its build is no frame of
    // the popup's growth (round 3, "drop on open"); until a list has landed the table shows its skeleton.
    property bool openSettled: true
    property bool _listReady: false
    onOpenSettledChanged: pop._readyList()
    function _readyList(): void {
        if (pop._listReady || !pop.openSettled)
            return;
        pop._listReady = true;
        if (pop.service)
            pop._procs = pop.service.procList;
    }
    readonly property bool listPending: pop.shown.indexOf("proc") >= 0 && pop._procs.length === 0
    property int shownRev: 0
    // the history's absolute sample count at the shown tick (the dot graphs pin their groups to it)
    property int seq: 0
    property int _wholeSeen: 0
    Connections {
        target: pop.service
        function onTickChanged() {
            pop._onTick();
        }
    }
    function _onTick(): void {
        const tk = pop.service ? pop.service.tick : null;
        if (!tk)
            return;
        const beat = pop.service.beatMs;
        if (pop.service.interval > beat && pop.t) {
            if (tk.whole === false)
                return;
            pop._wholeSeen++;
            if (pop._wholeSeen % Math.max(1, Math.round(pop.service.interval / beat)) !== 0)
                return;
        }
        pop.t = tk;
        if (pop._listReady)
            pop._procs = pop.service.procList;
        pop.seq = pop.service.histSeq;
        pop.shownRev++;
    }
    function series(name: string): var {
        return pop.shownRev < 0 || !pop.service ? [] : pop.service.seriesNow(name, L.seriesSpan(pop.span, pop.graphSymbol));
    }
    function procSeries(pid: int, n: int): var {
        return pop.shownRev < 0 || !pop.service ? [] : pop.service.procSeriesNow(pid, n);
    }

    readonly property real memTotal: pop.t ? pop.t.mem.total : 1
    readonly property int cores: pop.service && pop.service.hello ? pop.service.hello.cores : 1

    // ---- metrics: the measures LtopLayout lays out with (whole px). Read the fonts here: the binding follows them --------
    FontMetrics {
        id: fmInter
        font.family: "Inter"
        font.pixelSize: 11
        font.features: { "tnum": 1 }
    }
    FontMetrics {
        id: fmBold
        font.family: "Inter"
        font.pixelSize: 11
        font.bold: true
        font.features: { "tnum": 1 }
    }
    FontMetrics {
        id: fmTitle
        font.family: "Audiowide"
        font.pixelSize: 11
    }
    readonly property var metrics: {
        const fi = fmInter.font;
        const fb = fmBold.font;
        const ft = fmTitle.font;
        const ci = {};
        const cb = {};
        const ct = {};
        return {
            fonts: fi.family + "/" + fb.family + "/" + ft.family,
            lh: 16,
            cw: fmInter.advanceWidth("0"),
            tw: s => ci[s] !== undefined ? ci[s] : (ci[s] = fmInter.advanceWidth(s)),
            twb: s => cb[s] !== undefined ? cb[s] : (cb[s] = fmBold.advanceWidth(s)),
            tt: s => ct[s] !== undefined ? ct[s] : (ct[s] = fmTitle.advanceWidth(s))
        };
    }

    // ---- the machine's facts the layout needs (a new object only when one of them changes) ------------------------------
    readonly property var _factsNow: {
        const tk = pop.t;
        const has = n => pop.shown.indexOf(n) >= 0;
        const gp = tk ? tk.gpus : [];
        const m = tk ? tk.mem : null;
        const sens = tk ? tk.sensors : null;
        const nonNull = v => v !== null && v !== undefined;
        return {
            cores: pop.cores,
            temp: !!(sens && sens.cpu && nonNull(sens.cpu.c)),
            watts: !!(tk && nonNull(tk.cpu.watts)),
            gpuBrief: has("gpu") ? 0 : gp.length,
            coreGraphs: pop.coreGraphs,
            gpus: gp.map(g => ({ state: g.state, temp: nonNull(g.tempC), watts: nonNull(g.watts), pstate: !!g.pstate,
                                 enc: nonNull(g.enc), dec: nonNull(g.dec), vramTotal: !!g.vramTotal,
                                 vramUsed: nonNull(g.vramUsed) && !!g.vramTotal, memUtil: nonNull(g.memUtil) })),
            swap: !!(m && m.swapTotal > 0),
            disks: m ? pop.diskList.map(d => d.mount) : [],
            devices: m ? m.devices.map(d => d.dev) : [],
            io: pop.ioMode,
            sensors: pop.sensorList.length,
            npus: tk ? tk.npus.length : 0,
            procCols: pop.procCols,
            tree: pop.mode === "tree",
            memBytes: pop.memBytes,
            procBanner: pop.paused || pop.following
        };
    }
    readonly property string _factsKey: JSON.stringify(pop._factsNow)
    property var facts: null
    on_FactsKeyChanged: pop.facts = pop._factsNow
    readonly property var diskList: pop.t ? pop.t.mem.disks.filter(d => !d.same) : []
    readonly property var sensorList: {
        const s = pop.t ? pop.t.sensors : null;
        if (!s)
            return [];
        const temps = s.temps.filter(x => x.c !== null && x.c !== undefined).slice().sort((a, b) => b.c - a.c)
                       .map(x => ({ id: "temp." + x.id, label: x.chip === x.label || !x.label ? x.chip : x.label + "  " + x.chip, value: x.c, max: x.crit > 0 ? x.crit : 100, fan: false }));
        const fans = s.fans.map(f => ({ id: "fan." + f.id, label: f.id, value: f.rpm, max: 6000, fan: true }));
        return temps.concat(fans);
    }

    // ---- size: the user's, never under what the boxes need -----------------------------------------------------------
    readonly property var minimum: {
        if (!pop.facts)
            return { w: 400, h: 300 };
        const m = L.minSize(pop.shown, pop.facts, pop.metrics);
        return { w: m.w + 2 * pop.pad, h: m.h + 2 * pop.pad };
    }
    property var liveSize: null
    readonly property var _rest: pop.savedSize && pop.savedSize.w > 0 ? pop.savedSize : { w: pop.cfg.size.w, h: pop.cfg.size.h, shift: 0 }
    readonly property var size: pop.liveSize || pop._rest
    // The asked box as ONE value: the layout reads it, so a step that moves both edges lays out once, not once per axis (round
    // 3: implicitWidth and implicitHeight were two inputs and the whole cascade ran twice a drag step).
    readonly property var _box: ({ w: Math.round(Math.max(pop.minimum.w, pop.size.w)), h: Math.round(Math.max(pop.minimum.h, pop.size.h)) })
    implicitWidth: pop._box.w
    implicitHeight: pop._box.h
    property real alongShift: pop.size.shift || 0
    readonly property bool liveResizeActive: resizer.active
    property var hostRoom: null
    readonly property string keyboardFocusRequest: pop.keys ? pop.keys.request : "onDemand"
    // A swipe steps the presets inside the same box: nothing to hold.
    readonly property bool swipeGestureActive: false

    // ---- the layout: one pass over every box (LtopLayout.layout), at the size the popup ASKED for ----------------------
    readonly property var lay: pop.facts ? L.layout(pop.shown, pop._box.w - 2 * pop.pad, pop._box.h - 2 * pop.pad, pop.facts, pop.metrics)
                                          : ({ boxes: {}, plans: {} })

    // ---- the boxes' hues (btop's box colours, subtle: in the carve's shadow) --------------------------------------------
    function hue(name: string): color {
        switch (name) {
        case "cpu": return Theme.ok;
        case "mem": return Theme.warn;
        case "net": return Theme.catFlatpak;
        case "proc": return Theme.error;
        case "gpu": return Theme.catMultilib;
        case "disks": return Theme.catAur;
        }
        return Theme.accent;
    }

    // ---- the labels on the borders --------------------------------------------------------------------------------------
    readonly property var labelState: ({
        preset: pop.preset, battery: !!(pop.t && pop.t.sensors.battery), filter: pop.filter, filtering: pop.filtering,
        mode: pop.mode, reversed: pop.reversed, paused: pop.paused, perCore: pop.perCore, following: pop.following,
        auto: pop.netAuto, sync: pop.netSync, io: pop.ioMode, selected: !!pop.selected,
        ip: pop._iface() && pop._iface().ipv4 ? pop._iface().ipv4 : "", iface: pop._iface() ? pop._iface().name : "",
        clock: pop.cfg.clock, power: pop.hasPower, shapes: pop.shapes
    })
    // ---- the live slots' shapes (LtopLayout._dyn): every live text with its digits written 0, re-read on each shown tick; the
    // labels re-fit only when a SHAPE changes (a key string: the same shapes notify nothing), so a figure that changes never
    // moves its notch and a slot never holds room its text does not use.
    readonly property var _shapeIds: {
        const ids = ["preset", "clock", "rate", "batsym", "batpct", "battime", "batw", "pwr", "sort", "count", "cpufreq"];
        const n = pop.t ? pop.t.gpus.length : 0;
        for (let i = 0; i < n; i++)
            ids.push("gclock:" + i, "vclock:" + i);
        return ids;
    }
    readonly property string shapeKey: {
        void pop.shownRev;
        void pop.sortKey;
        void pop.selectedIndex;
        void pop.preset;
        const o = {};
        const ids = pop._shapeIds;
        for (let i = 0; i < ids.length; i++)
            o[ids[i]] = pop.dyn(ids[i]).replace(/[0-9]/g, "0");
        return JSON.stringify(o);
    }
    property var shapes: ({})
    onShapeKeyChanged: pop.shapes = JSON.parse(pop.shapeKey)
    // A sub-box's live label (the GPU's clocks, the cpu's frequency) by the same rule: its shape, else its template.
    function shapeOf(id: string, tpl: string): string {
        const s = pop.shapes[id];
        return s !== undefined ? s : tpl;
    }
    // the machine's whole draw (LtopService.powerW / powerKind: a sensor, the discharge, or an estimate)
    readonly property bool hasPower: !!pop.service && pop.service.powerW !== undefined && !isNaN(pop.service.powerW)
    function labelsOf(name: string): var {
        const l = L.boxLabels(name, pop.labelState);
        if (name === "cpu" && !pop.cfg.clock)
            l.top = l.top.filter(x => x.id !== "clock");
        return l;
    }
    readonly property QtObject host: QtObject {
        function dyn(id: string): string {
            return pop.dyn(id);
        }
        function meter(id: string): real {
            const bat = pop.t ? pop.t.sensors.battery : null;
            return id === "batmeter" && bat ? bat.percent / 100 : 0;
        }
        function act(a: string): void {
            if (a === "open-silicon") {
                if (pop.canOpenSilicon)
                    pop.openSiliconRequested();
                return;
            }
            if (a === "open-aerial") {
                if (pop.canOpenAerial)
                    pop.openAerialRequested();
                return;
            }
            pop.act(a, "");
        }
    }
    // A live label's text (the labels' `host.dyn`).
    function dyn(id: string): string {
        {
            const tk = pop.t;
            const bat = tk ? tk.sensors.battery : null;
            switch (id) {
            case "clock": {
                const d = new Date(tk ? tk.wall : 0);
                const p2 = x => (x < 10 ? "0" : "") + x;
                return tk ? p2(d.getHours()) + ":" + p2(d.getMinutes()) + ":" + p2(d.getSeconds()) : "";
            }
            case "preset": return " " + (pop.preset + 1);
            case "rate": return " " + M.interval(pop.service ? pop.service.interval : 1000) + " ";
            case "batsym": return !bat ? "" : bat.status === "charging" ? "▲" : bat.status === "full" ? "■" : "▼";
            case "batpct": return bat ? " " + Math.round(bat.percent) + "% " : "";
            case "battime": return bat && bat.seconds ? " " + M.duration(bat.seconds) : "";
            // btop's: the flow in or out, 0.00W when the pack is full on AC
            case "batw": return bat ? " " + (bat.watts > 0 ? bat.watts : 0).toFixed(2) + "W" : "";
            case "pwr": {
                if (!pop.hasPower)
                    return "";
                const w = pop.service.powerW;
                return " " + (pop.service.powerKind === "estimate" ? "~" : "") + w.toFixed(w < 100 ? 1 : 0) + "W";
            }
            case "ip": {
                const i = pop._iface();
                return i && i.ipv4 ? i.ipv4 : "";
            }
            case "iface": {
                const i = pop._iface();
                return i ? i.name : "";
            }
            case "filter": return pop.filter + (pop.filtering ? "▌" : "");
            case "sort": return pop.sortKey;
            case "cpufreq": return tk ? M.mhz(tk.cpu.freqMHz) : "";
            case "count": return (pop.selectedIndex >= 0 ? pop.selectedIndex + 1 : 0) + "/" + pop.rows.length;
            }
            // a GPU band's clocks: "gclock:<i>" its core, "vclock:<i>" its memory
            const g = tk && id.indexOf("clock:") === 1 ? tk.gpus[Number(id.slice(7))] : null;
            if (g)
                // a clock of 0 is a card resting with its clock stopped (an Intel iGPU in RC6: 0 MHz three beats in four);
                // no figure at all closes the notch (LtopLayout: an empty live slot)
                return id[0] === "g" ? (g.clockMHz > 0 ? M.mhz(g.clockMHz) : g.clockMHz === 0 ? "idle" : "")
                                     : (g.memClockMHz > 0 ? M.mhz(g.memClockMHz) : g.memClockMHz === 0 ? "idle" : "");
            return "";
        }
    }

    // ---- the rows -------------------------------------------------------------------------------------------------------
    readonly property var _all: pop.paused ? pop._pausedList : pop._procs
    readonly property var rows: {
        const all = pop._all;
        const shown = M.filterList(all, pop.filter);
        if (pop.mode === "tree")
            return M.treeList(all, pop.sortKey, pop.reversed, pop.collapsed, pop.filter.trim() !== "" ? shown : null);
        if (pop.mode === "apps")
            return M.appList(shown, pop.service ? pop.service.windows : {}, pop.sortKey, pop.reversed, pop.appsOpen);
        return M.sortList(shown, pop.sortKey, pop.reversed);
    }
    function keyOf(p: var): string {
        return !p ? "" : p.app ? p.key : "pid:" + p.pid;
    }
    readonly property int selectedIndex: {
        const k = pop.selectedKey;
        if (k === "")
            return -1;
        for (let i = 0; i < pop.rows.length; i++)
            if (pop.keyOf(pop.rows[i]) === k)
                return i;
        return -1;
    }
    readonly property var selected: pop.selectedIndex >= 0 ? pop.rows[pop.selectedIndex] : null
    function select(p: var): void {
        pop.selectedKey = pop.keyOf(p);
    }
    function _selectAt(i: int): void {
        if (pop.rows.length === 0)
            return;
        const j = Math.max(0, Math.min(pop.rows.length - 1, i));
        pop.selectedKey = pop.keyOf(pop.rows[j]);
        if (pop.procBox)
            pop.procBox.reveal(j);
    }
    onRowsChanged: if (pop.following && pop.selectedIndex >= 0 && pop.procBox) pop.procBox.reveal(pop.selectedIndex)
    function sortBy(key: string): void {
        if (key === "")
            return;
        if (pop.sortKey === key)
            pop.reversed = !pop.reversed;
        else {
            pop.sortKey = key;
            pop.reversed = false;
        }
    }
    function toggleApp(p: var): void {
        const o = Object.assign({}, pop.appsOpen);
        o[p.key] = !o[p.key];
        pop.appsOpen = o;
    }
    function _toggleCollapse(p: var, to: var): void {
        if (!p || p.app || !(p.kids > 0))
            return;
        const o = Object.assign({}, pop.collapsed);
        o[p.pid] = to === undefined ? !o[p.pid] : to;
        pop.collapsed = o;
    }
    function toggleColumn(key: string): void {
        const on = pop.procCols.indexOf(key) >= 0;
        pop.procCols = on ? pop.procCols.filter(k => k !== key) : pop.colOrder.filter(k => k === key || pop.procCols.indexOf(k) >= 0);
    }
    // A column moved to `to` among the movable ones (every column but the cpu graph): the options' drop, Ctrl+Up / Down.
    function moveColumn(key: string, to: int): void {
        const mov = pop.colOrder.filter(k => k !== "graph");
        const from = mov.indexOf(key);
        if (from < 0)
            return;
        mov.splice(Math.max(0, Math.min(mov.length - 1, to)), 0, mov.splice(from, 1)[0]);
        const ord = [];
        for (let i = 0; i < mov.length; i++) {
            if (mov[i] === "cpu")
                ord.push("graph");
            ord.push(mov[i]);
        }
        pop.colOrder = ord;
        pop.procCols = ord.filter(k => pop.procCols.indexOf(k) >= 0);
        // the highlight follows the row it was on
        const cur = pop.optionRows[pop.optIndex];
        if (cur)
            pop.optIndex = Math.max(0, pop._optionRowsOf(ord).findIndex(r => r.key === cur.key));
    }
    function moveColumnBy(by: int): void {
        const r = pop.optionRows[pop.optIndex];
        if (!r || (r.kind !== "col" && r.key !== "percore"))
            return;
        const key = r.key === "graph" || r.key === "percore" ? "cpu" : r.key;
        const mov = pop.colOrder.filter(k => k !== "graph");
        pop.moveColumn(key, mov.indexOf(key) + by);
    }
    // the core graphs on / off; on at a width too narrow for them the popup widens to its default and gives the width back when
    // they go off again (round 3, the user's: "auto expands ... to the current default width")
    property real _wBeforeCores: 0
    function toggleCoreGraphs(): void {
        if (!pop.coreGraphs) {
            pop.coreGraphs = true;
            const def = pop.cfg.size ? pop.cfg.size.w : 880;
            if (pop.implicitWidth < def) {
                pop._wBeforeCores = pop.implicitWidth;
                pop.sizeCommitted(def, pop.implicitHeight, pop.alongShift);
            } else
                pop._wBeforeCores = 0;
        } else {
            pop.coreGraphs = false;
            if (pop._wBeforeCores > 0)
                pop.sizeCommitted(pop._wBeforeCores, pop.implicitHeight, pop.alongShift);
            pop._wBeforeCores = 0;
        }
    }

    // ---- signals ----------------------------------------------------------------------------------------------------------
    function askSignal(pid: int, sig: int): void {
        const p = pop._all.find(x => x.pid === pid);
        pop.dialog = { kind: "confirm", pid: pid, sig: sig, name: p ? p.comm : String(pid) };
    }
    function openSignals(): void {
        const p = pop.selected;
        if (!p || p.app)
            return;
        pop.dialog = { kind: "signals", pid: p.pid, sig: 15, name: p.comm, idx: M.SIGNALS.findIndex(s => s[0] === 15) };
    }
    function _send(pid: int, sig: int, name: string): void {
        pop.dialog = null;
        if (!pop.service)
            return;
        pop.service.signal(pid, sig, (ok, why) => pop._say(ok ? M.signalName(sig) + " sent to " + name : name + ": " + why));
    }
    function _say(text: string): void {
        pop.notice = text;
        noticeTimer.restart();
    }
    Timer {
        id: noticeTimer
        interval: 4000
        onTriggered: pop.notice = ""
    }

    // ---- the secondary: the process detail (its pid) or the options ("options"), beside the process box ----------------
    property bool secondaryOpen: false
    property var secondaryKey: null
    readonly property string secondarySide: "end"
    readonly property point secondaryAnchor: Qt.point(pop.implicitWidth, procLoader.active ? procLoader.y + procLoader.height / 2 : pop.implicitHeight / 2)
    readonly property bool optionsOpen: pop.secondaryOpen && pop.secondaryKey === "options"
    // The options' rows: the columns in their order (cpu's own settings right after cpu -- its graph, then per core -- where
    // the panel draws them as cpu's sub-rows, so the arrows step through them as drawn), then the interval and the symbol.
    function _optionRowsOf(order: var): var {
        const keys = order.filter(k => k !== "graph");
        const out = [];
        for (let i = 0; i < keys.length; i++) {
            out.push(keys[i]);
            if (keys[i] === "cpu")
                out.push("graph", "percore");
        }
        return out.map(k => {
            // btop's proc_per_core: a process's cpu as a share of one core (600 % for six), or of the whole cpu
            if (k === "percore")
                return { kind: "toggle", key: k, label: "Per core", on: pop.perCore };
            const c = L.PROC_COLS.find(x => x.key === k);
            return { kind: "col", key: k, label: k === "graph" ? "Cpu graph" : k === "mem" ? "Memory" : c.label.replace(":", ""), on: pop.procCols.indexOf(k) >= 0 };
        });
    }
    readonly property var optionRows: pop._optionRowsOf(pop.colOrder)
        .concat([{ kind: "interval", key: "interval", label: "Update interval", value: M.interval(pop.service ? pop.service.interval : 1000) },
                 { kind: "symbol", key: "symbol", label: "Graph symbol", value: pop.graphSymbol }])
    property Component secondaryComponent: Component {
        Item {
            id: sec
            property var secondaryKey: null
            readonly property bool isOptions: sec.secondaryKey === "options"
            implicitWidth: secLoader.item ? (secLoader.item as Item).implicitWidth : 0
            implicitHeight: secLoader.item ? (secLoader.item as Item).implicitHeight : 0
            Loader {
                id: secLoader
                anchors.fill: parent
                sourceComponent: sec.isOptions ? optionsComp : detailComp
            }
            Component {
                id: detailComp
                LtopDetail {
                    service: pop.service
                    pid: typeof sec.secondaryKey === "number" ? sec.secondaryKey : 0
                    onSignalAsked: (pid, sig) => pop.askSignal(pid, sig)
                }
            }
            Component {
                id: optionsComp
                LtopOptions {
                    rows: pop.optionRows
                    current: pop.optIndex
                    onPicked: i => {
                        pop.optIndex = i;
                        pop.act("opt-toggle", "");
                    }
                    onMoved: (key, to) => pop.moveColumn(key, to)
                }
            }
        }
    }
    function openDetail(pid: int): void {
        pop.secondaryKey = pid;
        pop.secondaryOpen = true;
        if (pop.service)
            pop.service.trackPid = pid;
    }
    function closeSecondary(): void {
        pop.secondaryOpen = false;
        if (pop.service)
            pop.service.trackPid = 0;
    }
    function toggleOptions(): void {
        if (pop.optionsOpen) {
            pop.closeSecondary();
            return;
        }
        if (pop.service)
            pop.service.trackPid = 0;
        pop.secondaryKey = "options";
        pop.secondaryOpen = true;
    }
    function _optionToggle(): void {
        const r = pop.optionRows[pop.optIndex];
        if (!r)
            return;
        if (r.kind === "col")
            pop.toggleColumn(r.key);
        else if (r.key === "percore")
            pop.perCore = !pop.perCore;
        else if (r.kind === "interval")
            pop.stepInterval(1, true);
        else {
            const s = ["smooth", "dots", "blocks"];
            pop.graphSymbol = s[(s.indexOf(pop.graphSymbol) + 1) % s.length];
        }
    }

    // ---- the interval (btop's + / -: the ladder, kept in view.json; the owner asks ltopd while ltop is open) -----------
    function stepInterval(d: int, wrap: bool): void {
        if (!pop.service)
            return;
        const l = pop.service.intervals;
        let i = l.indexOf(pop.service.interval) + d;
        if (wrap)
            i = (i + l.length) % l.length;
        i = Math.max(0, Math.min(l.length - 1, i));
        pop.service.setInterval(l[i]);
    }

    // ---- links ------------------------------------------------------------------------------------------------------------
    function openSilicon(): void {
        pop.openSiliconRequested();
    }

    // ---- keys -------------------------------------------------------------------------------------------------------------
    EscapeLayers {
        id: escapes
        EscapeLayer { active: !!pop.dialog; onBack: pop.dialog = null }
        EscapeLayer { active: pop.help; onBack: pop.help = false }
        EscapeLayer { active: pop.filtering; onBack: pop._cancelFilter() }
        EscapeLayer { active: pop.secondaryOpen; onBack: pop.closeSecondary() }
    }
    function handleEscape(): bool {
        return escapes.handleEscape();
    }
    function _cancelFilter(): void {
        pop.filter = pop._filterBefore;
        pop.filtering = false;
    }
    function handleKey(e: var): void {
        const mods = e.modifiers & (Qt.ControlModifier | Qt.AltModifier | Qt.MetaModifier);
        // The filter takes the shell's line-editing kills (EditKeys: Ctrl+U, Ctrl+W, Ctrl+Backspace, Alt+Backspace, as in
        // every other field of the shell): a type-ahead text, its caret always at the end.
        // Ctrl+Up / Down in the options: the picked column moves (the drag's keyboard twin)
        if (pop.optionsOpen && mods === Qt.ControlModifier && (e.key === Qt.Key_Up || e.key === Qt.Key_Down)) {
            pop.moveColumnBy(e.key === Qt.Key_Up ? -1 : 1);
            e.accepted = true;
            return;
        }
        if (pop.filtering && mods !== 0) {
            const kill = EK.queryActionOf(e.key, e.modifiers);
            if (kill !== null) {
                pop.filter = EK.queryAfter(kill, pop.filter);
                e.accepted = true;
                return;
            }
        }
        if (mods !== 0) {
            e.accepted = false;
            return;
        }
        const a = M.keyAction(e.key, e.text, { dialog: !!pop.dialog, filtering: pop.filtering, tree: pop.mode === "tree",
                                               selected: !!pop.selected, options: pop.optionsOpen });
        e.accepted = pop.act(a, e.text);
    }
    // One action by name (the probe, the mockup and the border labels drive these too). Returns whether it was ltop's.
    function act(a: string, text: string): bool {
        const p = pop.selected;
        const page = pop.procBox ? pop.procBox.pageRows : 10;
        switch (a) {
        case "":
            return false;
        case "escape":
            if (!pop.handleEscape())
                pop.closeRequested();
            return true;
        case "dialog-cancel":
            pop.dialog = null;
            return true;
        case "dialog-accept":
            if (pop.dialog.kind === "signals")
                pop._send(pop.dialog.pid, M.SIGNALS[pop.dialog.idx][0], pop.dialog.name);
            else
                pop._send(pop.dialog.pid, pop.dialog.sig, pop.dialog.name);
            return true;
        case "dialog-up":
        case "dialog-down":
            if (pop.dialog.kind === "signals")
                pop.dialog = Object.assign({}, pop.dialog, { idx: Math.max(0, Math.min(M.SIGNALS.length - 1, pop.dialog.idx + (a === "dialog-up" ? -1 : 1))) });
            return true;
        case "dialog-toggle":
        case "dialog-eat":
            return true;
        case "filter":
            pop._filterBefore = pop.filter;
            pop.filtering = true;
            return true;
        case "filter-cancel":
            pop.handleEscape();
            return true;
        case "filter-accept":
            pop.filtering = false;
            return true;
        case "filter-backspace":
            pop.filter = pop.filter.slice(0, -1);
            return true;
        case "filter-clear":
            pop.filter = "";
            return true;
        case "filter-type":
            pop.filter += text;
            return true;
        case "filter-eat":
            return true;
        case "help":
            pop.help = !pop.help;
            return true;
        case "options":
            pop.toggleOptions();
            return true;
        case "opt-up":
        case "opt-down":
            pop.optIndex = Math.max(0, Math.min(pop.optionRows.length - 1, pop.optIndex + (a === "opt-up" ? -1 : 1)));
            return true;
        case "opt-toggle":
            pop._optionToggle();
            return true;
        case "rate-up":
        case "rate-down":
            pop.stepInterval(a === "rate-up" ? 1 : -1, false);
            return true;
        case "preset-next":
        case "preset-prev":
            pop.stepPreset(a === "preset-next" ? 1 : -1);
            return true;
        case "tree":
            pop.mode = pop.mode === "tree" ? "flat" : "tree";
            return true;
        case "apps":
            pop.mode = pop.mode === "apps" ? "flat" : "apps";
            return true;
        case "collapse-all": {
            const o = {};
            for (let i = 0; i < pop._all.length; i++)
                if (pop._all[i].ppid <= 2)
                    o[pop._all[i].pid] = true;
            pop.collapsed = o;
            return true;
        }
        case "expand":
            pop._toggleCollapse(p, false);
            return true;
        case "collapse":
            pop._toggleCollapse(p, true);
            return true;
        case "toggle":
        case "toggle-children":
            if (p && p.app)
                pop.toggleApp(p);
            else
                pop._toggleCollapse(p);
            return true;
        case "pause":
            pop._pausedList = pop._procs;
            pop.paused = !pop.paused;
            return true;
        case "follow":
            pop.following = !pop.following;
            return true;
        case "reverse":
            pop.reversed = !pop.reversed;
            return true;
        case "per-core":
            pop.perCore = !pop.perCore;
            return true;
        case "core-graphs":
            pop.toggleCoreGraphs();
            return true;
        case "size-reset":
            pop.sizeCommitted(pop.cfg.size.w, pop.cfg.size.h, 0);
            return true;
        case "mem-bytes":
            pop.memBytes = !pop.memBytes;
            return true;
        case "sort-prev":
        case "sort-next": {
            const i = M.SORTS.indexOf(pop.sortKey);
            pop.sortKey = M.SORTS[(i + (a === "sort-next" ? 1 : -1) + M.SORTS.length) % M.SORTS.length];
            return true;
        }
        case "select-up":
            pop._selectAt(pop.selectedIndex < 0 ? 0 : pop.selectedIndex - 1);
            return true;
        case "select-down":
            pop._selectAt(pop.selectedIndex + 1);
            return true;
        case "select-pageup":
            pop._selectAt(pop.selectedIndex - page);
            return true;
        case "select-pagedown":
            pop._selectAt(Math.max(0, pop.selectedIndex) + page);
            return true;
        case "select-home":
            pop._selectAt(0);
            return true;
        case "select-end":
            pop._selectAt(pop.rows.length - 1);
            return true;
        case "detail":
            if (p && !p.app)
                pop.secondaryOpen && pop.secondaryKey === p.pid ? pop.closeSecondary() : pop.openDetail(p.pid);
            else if (p && p.app)
                pop.toggleApp(p);
            return true;
        case "terminate":
        case "kill":
            if (p && !p.app)
                pop.askSignal(p.pid, a === "kill" ? 9 : 15);
            return true;
        case "signals":
            pop.openSignals();
            return true;
        case "io-mode":
            pop.ioMode = !pop.ioMode;
            return true;
        case "disks":
            pop.shown = M.toggleBox(pop.shown, "disks");
            return true;
        case "net-prev":
        case "net-next":
            pop._stepIface(a === "net-next" ? 1 : -1);
            return true;
        case "net-auto":
            pop.netAuto = !pop.netAuto;
            return true;
        case "net-sync":
            pop.netSync = !pop.netSync;
            return true;
        case "net-zero": {
            const i = pop._iface();
            if (i) {
                const z = Object.assign({}, pop.netZero);
                z[i.name + ".down"] = i.downTotal;
                z[i.name + ".up"] = i.upTotal;
                pop.netZero = z;
            }
            return true;
        }
        }
        if (a.indexOf("box-") === 0) {
            pop.shown = M.toggleBox(pop.shown, a.slice(4));
            return true;
        }
        return false;
    }
    Keys.onPressed: e => pop.handleKey(e)

    function stepPreset(d: int): void {
        const n = pop.cfg.presets.length;
        pop.preset = ((pop.preset + d) % n + n) % n;
        pop.shown = pop.cfg.presets[pop.preset];
    }
    function _iface(): var {
        if (!pop.t)
            return null;
        const list = pop.t.net.ifaces;
        const name = pop.netAuto || !list.some(i => i.name === pop.netIface) ? pop.t.net.auto : pop.netIface;
        return list.find(i => i.name === name) || null;
    }
    function _stepIface(d: int): void {
        if (!pop.t || pop.t.net.ifaces.length === 0)
            return;
        const list = pop.t.net.ifaces;
        const cur = pop._iface();
        const i = cur ? list.indexOf(cur) : 0;
        pop.netIface = list[((i + d) % list.length + list.length) % list.length].name;
        pop.netAuto = false;
    }

    // ---- the processes are scanned only while the list is on show --------------------------------------------------------
    readonly property bool _wantsProcs: pop.shown.indexOf("proc") >= 0 && !!pop.service
    property bool _holding: false
    on_WantsProcsChanged: pop._syncHold()
    function _syncHold() {
        if (pop._wantsProcs && !pop._holding) {
            pop.service.holdProcs();
            pop._holding = true;
        } else if (!pop._wantsProcs && pop._holding) {
            if (pop.service)
                pop.service.releaseProcs();
            pop._holding = false;
        }
    }
    Component.onCompleted: {
        pop._restore();
        pop._readyList();
        pop._onTick();
        pop._syncHold();
        pop.forceActiveFocus();
    }
    Component.onDestruction: {
        if (pop._holding && pop.service)
            pop.service.releaseProcs();
        if (pop.service && pop.secondaryOpen)
            pop.service.trackPid = 0;
    }
    // A reopen that finds this content still closing.
    function freshen(): void {
        pop.dialog = null;
        pop.help = false;
        pop.filtering = false;
        pop.forceActiveFocus();
    }

    // ---- the boxes ------------------------------------------------------------------------------------------------------
    readonly property LtopProcBox procBox: procLoader.item as LtopProcBox

    component Slot: Loader {
        id: slot
        required property string name
        readonly property var r: pop.lay.boxes[slot.name] || null
        active: !!slot.r
        x: slot.r ? pop.pad + slot.r.x : 0
        y: slot.r ? pop.pad + slot.r.y : 0
        width: slot.r ? slot.r.w : 0
        height: slot.r ? slot.r.h : 0
    }
    Slot {
        name: "cpu"
        sourceComponent: LtopCpuBox {
            ltop: pop
        }
    }
    Slot {
        name: "gpu"
        sourceComponent: LtopGpuBox {
            ltop: pop
        }
    }
    Slot {
        name: "mem"
        sourceComponent: LtopMemBox {
            ltop: pop
        }
    }
    Slot {
        name: "net"
        sourceComponent: LtopNetBox {
            ltop: pop
        }
    }
    Slot {
        name: "disks"
        sourceComponent: LtopDisksBox {
            ltop: pop
        }
    }
    Slot {
        name: "sensors"
        sourceComponent: LtopSensorsBox {
            ltop: pop
        }
    }
    Slot {
        name: "npu"
        sourceComponent: LtopNpuBox {
            ltop: pop
        }
    }
    Slot {
        id: procLoader
        name: "proc"
        sourceComponent: LtopProcBox {
            ltop: pop
        }
    }

    // ---- the one wheel reader ---------------------------------------------------------------------------------------------
    // Sideways (fingers clearly ahead on x): the presets, one per detent. Up / down over the process list: the list;
    // over any other box: the graphs' time window, 1.25x a notch (30 s .. the 30-minute history).
    WheelStepper {
        id: stepper
    }
    property string _axis: ""
    WheelArea {
        anchors.fill: parent
        z: 50
        turned: ev => {
            if (ev.phase === Qt.ScrollEnd || (ev.angleDelta.x === 0 && ev.angleDelta.y === 0 && ev.device !== "wheel")) {
                stepper.end();
                pop._axis = "";
                if (pop.procBox && pop.procBox.contains(pop.procBox.mapFromItem(pop, ev.x, ev.y)))
                    pop.procBox.scrollWheel(ev);
                return;
            }
            const ax = Math.abs(ev.angleDelta.x) + Math.abs(ev.pixelDelta.x);
            const ay = Math.abs(ev.angleDelta.y) + Math.abs(ev.pixelDelta.y);
            if (pop._axis === "" || ev.device === "wheel")
                pop._axis = ax > ay * 1.5 ? "x" : "y";
            if (pop._axis === "x") {
                const s = stepper.feed(-(ev.device === "wheel" ? ev.angleDelta.x : ev.pixelDelta.x * 12), ev.device !== "wheel");
                if (s !== 0)
                    pop.stepPreset(s > 0 ? 1 : -1);
                return;
            }
            if (pop.procBox && pop.procBox.contains(pop.procBox.mapFromItem(pop, ev.x, ev.y))) {
                pop.procBox.scrollWheel(ev);
                return;
            }
            const steps = ev.device === "wheel" ? ev.steps : stepper.feed(ev.pixelDelta.y * 12, true);
            if (steps !== 0)
                pop.span = Math.round(Math.max(30, Math.min(pop.service ? pop.service.historyCap : 1800, pop.span * Math.pow(1.25, steps))));
        }
    }

    // ---- resize ---------------------------------------------------------------------------------------------------------
    PopupEdgeResize {
        id: resizer
        anchors.fill: parent
        z: 900
        hostRoom: pop.hostRoom
        curW: pop.implicitWidth
        curH: pop.implicitHeight
        curShift: pop.alongShift
        minW: pop.minimum.w
        minH: pop.minimum.h
        onResized: (w, h, shift) => pop.liveSize = { w: w, h: h, shift: shift }
        onCommitted: (w, h, shift) => pop.sizeCommitted(w, h, shift)
        onActiveChanged: if (!active) pop.liveSize = null
    }

    // ---- overlays: the confirm and the signal list (btop's dialogs), the help, the notice ----------------------------------
    LtopSignalDialog {
        z: 1000
        visible: !!pop.dialog
        anchors.centerIn: procLoader.active ? procLoader : parent
        dialog: pop.dialog
        onAccepted: pop.act("dialog-accept", "")
        onCancelled: pop.dialog = null
        onPicked: i => pop.dialog = Object.assign({}, pop.dialog, { idx: i })
    }
    // ---- the default size back (the notes popup's and the bridge's reset): in the popup's top-right corner, there while the
    // size is the user's (not config/ltop.jsonc's `size`), gone during a drag. THE CORNER (round 4, "not snug and even"):
    // the glyph is centred in the room between the popup's rounded corner (radius `cornerRadius`, the engine's maxR) and
    // the top-right box's carved corner (radius 10 and its 1 px bevel, its edge `pad` from the side and half a notch below
    // `pad` at the top: LtopBox), at the point as far from both curves as it can be -- on the line through their centres,
    // the same distance from each. Round 3 put it in the top margin flush with the box's right edge: 6 px under the
    // popup's edge, crowding the curve's start.
    property real cornerRadius: 20
    readonly property point _resetAt: {
        const R = pop.cornerRadius, r = 10 + 1;
        const cpx = -R, cpy = R;                                       // the popup's corner centre (x from the right edge)
        const ccx = -(pop.pad + 10), ccy = pop.pad + L.NOTCH.h / 2 + 10; // the box's corner centre
        const dx = cpx - ccx, dy = cpy - ccy, D = Math.hypot(dx, dy) || 1;
        const d = (D + R - r) / 2;                                     // the room's half width on that line
        return Qt.point(pop.implicitWidth + Math.round(cpx + dx / D * (R - d)), Math.round(cpy + dy / D * (R - d)));
    }
    readonly property bool _resized: Math.abs(pop.implicitWidth - Math.max(pop.minimum.w, pop.cfg.size.w)) > 1
                                     || Math.abs(pop.implicitHeight - Math.max(pop.minimum.h, pop.cfg.size.h)) > 1 || pop.alongShift !== 0
    Item {
        id: sizeReset
        z: 950
        property real presence: pop._resized && !resizer.active ? 1 : 0
        Behavior on presence {
            NumberAnimation {
                duration: 160
                easing.type: Easing.OutCubic
            }
        }
        property real hf: resetArea.containsMouse ? 1 : 0
        Behavior on hf {
            NumberAnimation {
                duration: 120
                easing.type: Easing.OutCubic
            }
        }
        visible: presence > 0.01
        opacity: presence
        // an even box about a whole-pixel middle: whole edges
        width: 14
        height: 14
        x: pop._resetAt.x - width / 2
        y: pop._resetAt.y - height / 2
        Text {
            anchors.fill: parent
            horizontalAlignment: Text.AlignHCenter
            verticalAlignment: Text.AlignVCenter
            text: "\uF066"
            font.family: "Symbols Nerd Font"
            font.pixelSize: 10
            color: Mix.c(Theme.textFaint, Theme.accent, sizeReset.hf)
        }
        MouseArea {
            id: resetArea
            anchors.fill: parent
            anchors.margins: -3
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: pop.act("size-reset", "")
        }
    }
    LtopHelp {
        z: 1000
        visible: pop.help
        anchors.centerIn: parent
        maxWidth: pop.width - 24
        onDismissed: pop.help = false
    }
    Rectangle {
        z: 1001
        visible: pop.notice !== ""
        x: Math.round((pop.implicitWidth - width) / 2)
        y: pop.implicitHeight - pop.pad - height - 4
        width: Math.ceil(noticeText.implicitWidth) + 24
        height: 24
        radius: 12
        color: Theme.headerBox
        LtopFig {
            id: noticeText
            anchors.centerIn: parent
            text: pop.notice
        }
    }
}
