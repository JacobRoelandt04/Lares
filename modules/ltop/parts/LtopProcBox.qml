pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Shapes

import "../../common/components"
import "../../common/icons"
import "../../common/theme"
import "../data/LtopModel.js" as M
import "../data/LtopLayout.js" as L

// =============================================================================
// LtopProcBox.qml -- btop's process box (Proc::draw), drawn where LtopLayout's procPlan puts it. btop's columns (Pid:
// Program: Command: Threads: User: MemB Cpu%, with each process's small cpu graph before its figure) and ltop's (GPU%,
// VRAM, Net, Disk), each one switched on or off in the options (o / F2: kept in view.json). A sorted column's arrow has
// its room in every header, so sorting never cuts a name. btop's tree draws its guides as lines a whole row tall, so
// they join. The borders hold btop's labels (filter, pause, per-core, reverse, tree, apps, sort; select, info,
// terminate, kill, signals, follow, options, the place in the list), and the list has btop's thin scrollbar.
// Rows are a POOL laid on a long content: slot s always shows the row congruent to s modulo the pool (PickerGrid's
// ring), so a scroll rebinds one slot per row crossed and a new beat changes texts, never delegates. The scroll is the
// shell's one feel (ScrollDressing). A row dragged sideways past `swipeTrigger` asks to terminate it; a click selects, a
// double click opens the detail, a right click the signal list.
// =============================================================================
LtopBox {
    id: box

    property var ltop
    readonly property var plan: box.ltop.lay.plans.proc || null
    readonly property var rows: box.ltop.rows
    readonly property real rowH: box.ltop.metrics.lh
    readonly property real swipeTrigger: 90
    readonly property real guideStep: 12
    // The column list stands still through a drag (LtopLayout.procColsKey): only `avail` follows the width, and each cell
    // takes its place from it (procColX / procColW), so a step moves cells without re-running what they show.
    readonly property real avail: box.plan ? box.plan.avail : 0
    readonly property string colsKey: box.plan ? L.procColsKey(box.plan.cols) : ""
    property var cols: []
    onColsKeyChanged: box.cols = box.plan ? box.plan.cols : []
    Component.onCompleted: box.cols = box.plan ? box.plan.cols : []
    function colX(c: var): real {
        return L.procColX(c, box.avail);
    }
    function colW(c: var): real {
        return L.procColW(c, box.avail);
    }
    readonly property var graphCol: box.cols.find(c => c.key === "graph") || null

    labels: box.ltop.labelsOf("proc")
    host: box.ltop.host
    metrics: box.ltop.metrics
    hue: box.ltop.hue("proc")
    hueShare: box.ltop.boxHueShare

    // What a cell reads in the turn the column list shrinks under it (the Repeater drops the delegate a turn later).
    readonly property var noCol: ({ key: "", label: "", align: "l", x: 0, w: 0, sort: "" })
    function sortKeyOf(c: var): string {
        if (c.key === "cpu")
            return box.ltop.sortKey === "cpu direct" ? "cpu direct" : "cpu lazy";
        return c.sort || "";
    }
    function cell(p: var, key: string): string {
        if (!p)
            return "";
        const s = p.collapsed && p.sum ? p.sum : null;
        switch (key) {
        case "pid": return p.app ? (p.count > 1 ? "×" + p.count : String(p.pid)) : String(p.pid);
        case "name": return (p.app ? (p.expanded ? "▾ " : "▸ ") : p.kids > 0 && box.ltop.mode === "tree" ? (p.collapsed ? "[+]" : "[-]") : "") + (p.comm || p.name || "");
        case "cmd": return p.cmd || "";
        case "threads": return String(p.threads || "");
        case "user": return p.user || "";
        case "mem": {
            const m = s ? s.mem : p.mem;
            return box.ltop.memBytes ? M.short(m) : M.pct(m * 100 / Math.max(1, box.ltop.memTotal));
        }
        case "gpu": return p.gpu === null || p.gpu === undefined ? "—" : M.cpuFig(s ? s.gpu : p.gpu);
        case "gmem": return p.gmem === null || p.gmem === undefined ? "—" : M.short(s ? s.gmem : p.gmem);
        case "net": return p.down === null || p.down === undefined ? "—" : M.short(s ? s.down : p.down) + " " + M.short(s ? s.up : p.up);
        case "io": return p.rd === null || p.rd === undefined ? "—" : M.short(s ? s.rd : p.rd) + " " + M.short(s ? s.wr : p.wr);
        case "cpu": {
            const c = s ? s.cpu : p.cpu;
            return M.cpuFig(box.ltop.perCore ? c * box.ltop.cores : c);
        }
        }
        return "";
    }

    // ---- header -------------------------------------------------------------------------------------------------------
    Repeater {
        model: box.cols.length
        delegate: LtopFig {
            id: hc
            required property int index
            readonly property var c: box.cols[hc.index] || box.noCol
            readonly property string key: hc.c.key
            readonly property bool sorted: hc.key !== "" && hc.c.label !== "" && box.sortKeyOf(hc.c) === box.ltop.sortKey
            // the cpu's header spans its graph too, centred over both (LtopLayout `head`)
            x: box.colX(hc.c) + (hc.c.head ? hc.c.head.dx : 0)
            width: hc.c.head ? hc.c.head.w : box.colW(hc.c)
            height: box.rowH
            verticalAlignment: Text.AlignVCenter
            elide: Text.ElideNone
            horizontalAlignment: hc.c.head ? Text.AlignHCenter : hc.c.align === "r" ? Text.AlignRight : Text.AlignLeft
            font.bold: true
            color: hc.sorted ? Theme.accent : Theme.textPrimary
            // The arrow's room is in every column's width (LtopLayout), so this never cuts the name.
            text: hc.c.label + (hc.sorted ? (box.ltop.reversed ? " ↑" : " ↓") : "")
            MouseArea {
                anchors.fill: parent
                enabled: hc.c.label !== ""
                onClicked: box.ltop.sortBy(box.sortKeyOf(hc.c))
            }
        }
    }

    // ---- rows ---------------------------------------------------------------------------------------------------------
    Item {
        id: listArea
        y: box.plan ? box.plan.listY : 0
        width: box.plan ? box.plan.scrollX - 4 : 0
        height: box.plan ? box.plan.listH : 0
        clip: true

        // Before the first list has landed: a silhouette of the rows, one bar a line (the shell's SkeletonBar, the column
        // breathing top to bottom), gone with the presence fade as the rows come in.
        Repeater {
            model: box.ltop.listPending || skelHold.running ? Math.max(0, Math.floor(listArea.height / box.rowH)) : 0
            delegate: SkeletonBar {
                required property int index
                x: 4
                y: index * box.rowH + 4
                width: Math.round((listArea.width - 8) * (0.5 + 0.4 * ((index * 37 + 11) % 17) / 16))
                height: box.rowH - 8
                barColor: Theme.headerBox
                groundColor: Theme.listBox
                pulseTravel: 6
                pulsePhaseMs: index * 60
                showing: box.ltop.listPending
            }
        }
        // the bars stay a fade longer than the wait, so they fade out rather than vanish
        Timer {
            id: skelHold
            interval: 170
        }
        Connections {
            target: box.ltop
            function onListPendingChanged(): void {
                if (!box.ltop.listPending)
                    skelHold.restart();
            }
        }
        Flickable {
            id: table
            anchors.fill: parent
            interactive: false
            contentWidth: width
            contentHeight: box.rows.length * box.rowH
            boundsBehavior: Flickable.StopAtBounds

            readonly property int first: Math.max(0, Math.floor(table.contentY / box.rowH))
            // The ring's size is its modulus: a new size moves every slot to another row and every cell formats again.
            // So it grows in steps of 8 and never shrinks while the box stands (round 2: a drag that grew the list paid
            // ~50 ms each time a row was added; now once per 8 rows, and not at all on the way back).
            readonly property int need: Math.max(1, Math.ceil(Math.max(0, listArea.height) / box.rowH) + 2)
            property int pool: 8
            onNeedChanged: if (table.need > table.pool) table.pool = Math.ceil(table.need / 8) * 8
            Component.onCompleted: table.pool = Math.max(8, Math.ceil(table.need / 8) * 8)

            Repeater {
                model: table.pool
                delegate: Item {
                    id: slot
                    required property int index
                    // The row congruent to this slot (the ring).
                    readonly property int ri: table.first + ((slot.index - table.first) % table.pool + table.pool) % table.pool
                    readonly property var p: slot.ri < box.rows.length ? box.rows[slot.ri] : null
                    readonly property bool selected: !!slot.p && box.ltop.selectedKey === box.ltop.keyOf(slot.p)
                    readonly property var guides: slot.p && slot.p.guides ? slot.p.guides : []
                    readonly property real indent: slot.guides.length * box.guideStep
                    property real drag: 0
                    visible: !!slot.p
                    y: slot.ri * box.rowH
                    width: table.width
                    height: box.rowH

                    Rectangle {
                        anchors.fill: parent
                        radius: 4
                        visible: slot.selected
                        color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.18)
                    }
                    // What a drag reveals: the verb a release past the trigger asks for.
                    LtopFig {
                        visible: slot.drag < -4
                        anchors.right: parent.right
                        anchors.rightMargin: 8
                        anchors.verticalCenter: parent.verticalCenter
                        color: -slot.drag > box.swipeTrigger ? Theme.error : Theme.textMuted
                        text: "terminate"
                    }
                    Item {
                        id: rowBody
                        x: slot.drag
                        width: parent.width
                        height: parent.height
                        readonly property var nameCol: box.cols.find(c => c.key === "name") || null

                        // btop's tree guides, as lines a whole row tall: they join from row to row.
                        Repeater {
                            model: rowBody.nameCol ? slot.guides.length : 0
                            delegate: Item {
                                id: gd
                                required property int index
                                readonly property int code: slot.guides[gd.index] || 0
                                x: rowBody.nameCol.x + gd.index * box.guideStep + 3
                                width: box.guideStep
                                height: box.rowH
                                Rectangle {
                                    visible: gd.code > 0
                                    width: 1
                                    height: gd.code === 3 ? Math.round(box.rowH / 2) + 1 : box.rowH
                                    color: Theme.textFaint
                                }
                                Rectangle {
                                    visible: gd.code >= 2
                                    y: Math.round(box.rowH / 2)
                                    width: box.guideStep - 4
                                    height: 1
                                    color: Theme.textFaint
                                }
                            }
                        }
                        AppIcon {
                            visible: !!slot.p && !!slot.p.app && !!slot.p.cls && !!rowBody.nameCol
                            size: 13
                            cls: slot.p && slot.p.cls ? slot.p.cls : ""
                            x: rowBody.nameCol ? rowBody.nameCol.x : 0
                            anchors.verticalCenter: parent.verticalCenter
                        }
                        // btop's mini cpu graph, before the figure
                        Shape {
                            id: mini
                            visible: !!box.graphCol && !!slot.p && !slot.p.app
                            x: box.graphCol ? box.colX(box.graphCol) : 0
                            y: 2
                            width: box.graphCol ? box.graphCol.w : 0
                            height: box.rowH - 4
                            preferredRendererType: Shape.GeometryRenderer
                            readonly property var vals: mini.visible ? box.ltop.procSeries(slot.p.pid, 20) : []
                            readonly property var pts: {
                                const v = mini.vals;
                                const out = [];
                                const w = mini.width;
                                const h = mini.height;
                                for (let i = 0; i < v.length; i++)
                                    out.push(Qt.point(w - (v.length - 1 - i) * w / 19, h - Math.min(1, (v[i] || 0) / 100) * h));
                                return out;
                            }
                            ShapePath {
                                strokeWidth: 1
                                strokeColor: Theme.ok
                                fillColor: "transparent"
                                PathPolyline {
                                    path: mini.pts
                                }
                            }
                        }
                        Repeater {
                            model: box.cols.length
                            delegate: LtopFig {
                                id: rc
                                required property int index
                                readonly property var c: box.cols[rc.index] || box.noCol
                                // What the cell shows hangs on its KEY, a string: a resize hands every cell a new column
                                // object, and a string that did not change notifies nothing, so the ~330 cells re-place
                                // without formatting their text again (round 2: the drag's cost).
                                readonly property string key: rc.c.key
                                readonly property bool alignRight: rc.c.align === "r"
                                // A tree row's name stands after its guides, an app's after its icon.
                                readonly property real indent: rc.key !== "name" ? 0 : (slot.indent + (!!slot.p && !!slot.p.app && !!slot.p.cls ? 17 : 0))
                                visible: rc.key !== "graph"
                                x: box.colX(rc.c) + rc.indent
                                width: Math.max(0, box.colW(rc.c) - rc.indent)
                                height: box.rowH
                                verticalAlignment: Text.AlignVCenter
                                horizontalAlignment: rc.alignRight ? Text.AlignRight : Text.AlignLeft
                                muted: rc.key === "cmd" || rc.key === "user" || (!!slot.p && slot.p.depth > 0 && slot.p.member !== undefined)
                                color: rc.key === "cpu" && slot.p && slot.p.cpu > 50 ? Theme.warn : rc.muted ? Theme.textMuted : Theme.textPrimary
                                text: rc.visible ? box.cell(slot.p, rc.key) : ""
                            }
                        }
                    }
                    MouseArea {
                        anchors.fill: parent
                        acceptedButtons: Qt.LeftButton | Qt.RightButton
                        property real pressX: 0
                        property bool dragging: false
                        onPressed: ev => {
                            pressX = ev.x;
                            dragging = false;
                        }
                        onPositionChanged: ev => {
                            if (!(ev.buttons & Qt.LeftButton))
                                return;
                            const d = ev.x - pressX;
                            if (!dragging && Math.abs(d) > 8)
                                dragging = true;
                            if (dragging)
                                slot.drag = Math.min(0, d);
                        }
                        onReleased: {
                            if (dragging && -slot.drag > box.swipeTrigger && slot.p && !slot.p.app)
                                box.ltop.askSignal(slot.p.pid, 15);
                            slot.drag = 0;
                        }
                        onCanceled: slot.drag = 0
                        onClicked: ev => {
                            if (dragging || !slot.p)
                                return;
                            box.ltop.select(slot.p);
                            if (ev.button === Qt.RightButton && !slot.p.app)
                                box.ltop.openSignals();
                            else if (slot.p.app)
                                box.ltop.toggleApp(slot.p);
                        }
                        onDoubleClicked: if (slot.p && !slot.p.app) box.ltop.openDetail(slot.p.pid)
                    }
                }
            }
        }
        ScrollDressing {
            id: dressing
            anchors.fill: table
            flick: table
            ground: Theme.listBox
            // The popup's one wheel reader hands the list its wheels (scrollWheel): a second reader here would take
            // the fingers' sideways swipe (the presets) and the graphs' zoom on its way.
            wheelEnabled: false
        }
    }

    // btop's scrollbar: a thin groove with a thumb, only while the list is longer than its box.
    LtopScrollbar {
        visible: !!box.plan && table.contentHeight > listArea.height
        x: box.plan ? box.plan.scrollX : 0
        y: listArea.y
        width: box.plan ? L.SCROLLBAR - 4 : 0
        height: listArea.height
        position: table.contentHeight > 0 ? table.contentY / table.contentHeight : 0
        extent: table.contentHeight > 0 ? listArea.height / table.contentHeight : 1
        onDragged: f => {
            dressing.stopMotion();
            table.contentY = Math.max(0, Math.min(table.contentHeight - listArea.height, f * table.contentHeight));
        }
    }

    // btop's banner when the list stands still or follows a process.
    LtopFig {
        visible: !!box.plan && box.plan.banner > 0
        y: box.plan ? box.plan.listY + box.plan.listH : 0
        width: box.contentWidth
        height: box.rowH
        verticalAlignment: Text.AlignVCenter
        horizontalAlignment: Text.AlignHCenter
        font.bold: true
        color: Theme.accent
        text: box.ltop.paused ? "Process list paused" : box.ltop.following ? "Following process" : ""
    }

    // Keep the selected row in view (the arrow keys, follow).
    function reveal(index: int): void {
        if (index < 0)
            return;
        const top = index * box.rowH;
        if (top < table.contentY)
            dressing.scrollBy(top - table.contentY);
        else if (top + box.rowH > table.contentY + listArea.height)
            dressing.scrollBy(top + box.rowH - listArea.height - table.contentY);
    }
    function scrollWheel(ev: var): void {
        dressing.wheel(ev);
    }
    readonly property int pageRows: Math.max(1, Math.floor(listArea.height / box.rowH) - 1)
    onRowsChanged: {
        const max = Math.max(0, table.contentHeight - listArea.height);
        if (table.contentY > max)
            table.contentY = max;
    }
}
