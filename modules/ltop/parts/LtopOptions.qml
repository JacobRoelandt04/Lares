pragma ComponentBehavior: Bound

import QtQuick

import "../../common/components"
import "../../common/components/DragIntent.js" as DI
import "../../common/theme"

// =============================================================================
// LtopOptions.qml -- ltop's options (btop's o / F2), the process box's secondary popup: every column of the table
// switched on or off (Task Manager's way; kept in view.json), the update interval and the graphs' symbol. The arrows
// pick a row and Space / Enter switches it (the popup's keys: LtopModel `opt-*`), a click does the same.
//   rows     [{ kind: "col" | "toggle" | "interval" | "symbol", key, label, on | value }]     current   the picked row
//   picked(index)    a click on a row or its switch (index into `rows`)
//   moved(key, to)   a column dragged to a new place: `to` is its index among the draggable columns, after the move
//
// THE ORDER. The "col" rows come in the table's order and are dragged to reorder it: a press on a row and a move of
// `dragThreshold` px lifts it (the whole row is the handle, no grip glyph: the material's rule, the element itself is
// interactive; the switch keeps its own press, a press that does not move is the row's click). The cpu column's own
// settings (`subKeys`: the mini graph "graph", and "percore", round 4: a process's cpu as a share of one core) belong to
// "cpu": drawn as sub-rows under it, they travel with it and are not dragged by themselves. The interval and the symbol
// come after the columns and stay where they are.
//
// THE DRAG is the favourites' ghost (RowFlight, system update / LLM) under the hand: the row is lifted out by RowFlight's
// numbers (scale `liftScale` over `liftMs`) on a raised ShadowBox above every other row, and its place becomes the gap.
// Where the gap goes is DragIntent.js, the launcher's and the notes' drag rule (`vertical`, `reorderOnly`): judged from
// the dragged row's own line against the rows' TARGET places; the line over the gap proposes nothing, so the gap follows
// the hand with no dwell and cannot flap, and it moves at most once a GAP_MS (90 ms) in a fast sweep. The rows slide open on the shell's resize easing
// (`gapMs` OutCubic), each row its own one Behavior. A drop eases the ghost into the gap and its lift out on ONE clock
// (`_landT`), then the row is shown where the ghost stands: nothing jumps.
//
// THE HAND-OVER. `moved` is emitted at the drop; the popup writes the new order and hands back `rows` in it, maybe a turn
// later, maybe never. Until rows arrive in the dropped order the panel holds that order itself (`_held`); rows that never
// come let go after `holdMs` and the rows slide back.
// =============================================================================
Item {
    id: o

    property var rows: []
    property int current: 0
    property real pad: 12
    readonly property real rowH: 24
    // RowFlight's lift (the system update's favourites: flightLiftMs 160, flightLiftScale 1.055)
    property int liftMs: 160
    property real liftScale: 1.055
    property int gapMs: 260
    property real dragThreshold: 6
    property int holdMs: 1500
    signal picked(int index)
    signal moved(string key, int to)

    implicitWidth: 260
    implicitHeight: title.height + 8 + o.rows.length * o.rowH + 2 * o.pad

    // Ctrl+Up / Down for whoever owns the keys: the column at `index` (into rows) moved `by` places, as a drop would.
    function moveBy(index: int, by: int): void {
        const r = o.rows[index];
        const cols = o._colsOf(o.rows);
        const from = r ? cols.indexOf(o.subKeys.indexOf(r.key) >= 0 ? "cpu" : r.key) : -1;
        const to = Math.max(0, Math.min(cols.length - 1, from + by));
        if (from < 0 || to === from || o._dragKey !== "")
            return;
        const ord = cols.slice();
        ord.splice(to, 0, ord.splice(from, 1)[0]);
        o._held = ord;
        holdTimer.restart();
        o.moved(ord[to], to);
    }

    // ---- the order -------------------------------------------------------------------------------------------------------
    readonly property real top0: title.y + title.height + 8
    function _colsOf(rs: var): var {
        const out = [];
        for (let i = 0; i < rs.length; i++)
            if (rs[i].kind === "col" && o.subKeys.indexOf(rs[i].key) < 0)
                out.push(rs[i].key);
        return out;
    }
    readonly property var _cols: o._colsOf(o.rows)
    // the cpu column's sub-rows, in the order they are drawn under it (those the rows have)
    readonly property var subKeys: ["graph", "percore"]
    readonly property var _subs: o.subKeys.filter(k => o.rows.some(r => r.key === k))
    // a delegate per key, the keys sorted: a new order moves delegates, never re-binds one to another row
    readonly property var _stable: o.rows.map(r => r.key).sort()
    readonly property var _indexOf: {
        const m = {};
        for (let i = 0; i < o.rows.length; i++)
            m[o.rows[i].key] = i;
        return m;
    }
    function _unitH(k: string): real {
        return k === "cpu" ? (1 + o._subs.length) * o.rowH : o.rowH;
    }

    property string _dragKey: ""
    property var _dragOrder: []        // the columns without the dragged one
    property int _gap: -1              // its place in _dragOrder
    property var _held: []             // the dropped order, until rows come in it
    property bool _settling: false
    readonly property bool _live: o._dragKey !== "" || o._held.length > 0 || o._settling
    readonly property var _order: {
        if (o._dragKey !== "") {
            const d = o._dragOrder.slice();
            d.splice(o._gap, 0, o._dragKey);
            return d;
        }
        const h = o._held, c = o._cols;
        if (h.length === c.length && c.every(k => h.indexOf(k) >= 0))
            return h;
        return c;
    }
    readonly property var _layout: {
        const L = {};
        let y = o.top0;
        const ord = o._order;
        for (let i = 0; i < ord.length; i++) {
            L[ord[i]] = y;
            y += o.rowH;
            if (ord[i] === "cpu")
                for (let s = 0; s < o._subs.length; s++) {
                    L[o._subs[s]] = y;
                    y += o.rowH;
                }
        }
        for (let s = 0; s < o._subs.length; s++)
            if (L[o._subs[s]] === undefined) {
                L[o._subs[s]] = y;
                y += o.rowH;
            }
        for (let j = 0; j < o.rows.length; j++)
            if (o.rows[j].kind !== "col" && o._subs.indexOf(o.rows[j].key) < 0) {
                L[o.rows[j].key] = y;
                y += o.rowH;
            }
        return L;
    }
    onRowsChanged: {
        // read the rows themselves, not _cols: this handler runs before that binding follows
        if (o._held.length && o._colsOf(o.rows).join(",") === o._held.join(",")) {
            o._held = [];
            holdTimer.stop();
        }
    }
    Timer {
        id: holdTimer
        interval: o.holdMs
        onTriggered: {
            o._settling = true;
            o._held = [];
            settleTimer.restart();
        }
    }
    Timer {
        id: settleTimer
        interval: o.gapMs + 40
        onTriggered: o._settling = false
    }

    // ---- the drag --------------------------------------------------------------------------------------------------------
    property var _intent: null
    property real _grab: 0             // the press below the row's top
    property real _ghostY: 0           // under the hand
    property real _liftF: 0
    property bool _landing: false
    property real _landT: 0
    property real _landFrom: 0
    property real _landTo: 0
    property real _liftAtDrop: 0
    readonly property real _dragH: o._unitH(o._dragKey)
    readonly property real _colsH: (o._cols.length + o._subs.length) * o.rowH
    readonly property real _ghostDrawY: o._landing ? o._landFrom + (o._landTo - o._landFrom) * o._landT : o._ghostY
    readonly property real _liftDraw: o._landing ? o._liftAtDrop * (1 - o._landT) : o._liftF

    function _begin(key: string, py: real): void {
        // hold first: the order with the row at its own place is the order already drawn
        const cols = o._colsOf(o.rows);
        const at = cols.indexOf(key);
        o._dragOrder = cols.filter(k => k !== key);
        o._gap = at;
        o._intent = DI.create(at);
        o._grab = py - o._layout[key];
        o._ghostY = o._layout[key];
        o._held = [];
        holdTimer.stop();
        o._dragKey = key;
        liftAnim.from = o._liftF;
        liftAnim.restart();
    }
    // The ghost may stand half a row past either end of the list, so its own line (the next rule) reaches past the
    // first row's middle and the last's.
    function _follow(py: real): void {
        o._ghostY = Math.max(o.top0 - o.rowH / 2, Math.min(o.top0 + o._colsH - o._dragH + o.rowH / 2, py - o._grab));
    }
    function _step(): void {
        const cells = [];
        let y = o.top0;
        for (let pos = 0; pos < o._dragOrder.length; pos++) {
            if (pos === o._gap)
                y += o._dragH;
            const k = o._dragOrder[pos], h = o._unitH(k);
            cells.push({ key: k, pos: pos, x: 0, y: y, w: o.width, h: h });
            y += h;
        }
        // judged at the dragged row's own line (cpu's, not the middle of cpu + graph), against the TARGET places
        const st = DI.step(o._intent, { x: o.width / 2, y: o._ghostY + o.rowH / 2 }, cells,
                           { now: Date.now(), customSort: true, vertical: true, reorderOnly: true, dragged: { key: o._dragKey } });
        if (st.gap !== o._gap)
            o._gap = st.gap;
    }
    function _drop(): void {
        if (o._dragKey === "" || o._landing)
            return;
        liftAnim.stop();
        const ord = o._order.slice();
        const changed = ord.join(",") !== o._colsOf(o.rows).join(",");
        o._landFrom = o._ghostY;
        o._landTo = o._layout[o._dragKey];
        o._liftAtDrop = o._liftF;
        o._landT = 0;
        o._landing = true;
        landAnim.restart();
        if (changed) {
            o._held = ord;
            o.moved(o._dragKey, o._gap);
        }
    }
    function _landed(): void {
        o._landing = false;
        o._liftF = 0;
        o._dragKey = "";
        o._intent = null;
        if (o._held.length)
            holdTimer.restart();
    }
    NumberAnimation {
        id: liftAnim
        target: o
        property: "_liftF"
        to: 1
        duration: o.liftMs
        easing.type: Easing.OutCubic
    }
    NumberAnimation {
        id: landAnim
        target: o
        property: "_landT"
        from: 0
        to: 1
        duration: o.gapMs
        easing.type: Easing.OutCubic
        onFinished: o._landed()
    }
    FrameAnimation {
        running: o._dragKey !== "" && !o._landing
        onTriggered: o._step()
    }

    // ---- the rows --------------------------------------------------------------------------------------------------------
    component RowFace: Item {
        id: face
        required property var row
        property int ri: -1
        property bool sub: false
        height: o.rowH
        Rectangle {
            anchors.fill: parent
            radius: 6
            visible: face.ri >= 0 && face.ri === o.current
            color: Qt.rgba(Theme.accent.r, Theme.accent.g, Theme.accent.b, 0.16)
        }
        LtopFig {
            x: face.sub ? 22 : 6
            anchors.verticalCenter: parent.verticalCenter
            text: face.row.label
        }
        GrooveToggle {
            visible: face.row.kind === "col" || face.row.kind === "toggle"
            anchors.right: parent.right
            anchors.rightMargin: 6
            anchors.verticalCenter: parent.verticalCenter
            checked: !!face.row.on
            surfaceColor: Theme.surface
            onToggled: o.picked(face.ri)
        }
        LtopFig {
            visible: face.row.kind !== "col" && face.row.kind !== "toggle"
            anchors.right: parent.right
            anchors.rightMargin: 8
            anchors.verticalCenter: parent.verticalCenter
            color: Theme.accent
            font.bold: true
            text: face.row.value || ""
        }
    }

    LtopFig {
        id: title
        x: o.pad
        y: o.pad
        height: 20
        font.family: "Audiowide"
        font.pixelSize: 13
        text: "options"
    }
    Repeater {
        model: o.rows.length
        delegate: Item {
            id: r
            required property int index
            readonly property string key: o._stable[r.index] || ""
            readonly property int ri: o._indexOf[r.key] === undefined ? -1 : o._indexOf[r.key]
            readonly property var row: o.rows[r.ri] || ({ kind: "", label: "" })
            readonly property bool sub: o.subKeys.indexOf(r.key) >= 0
            readonly property bool draggable: r.row.kind === "col" && !r.sub
            readonly property bool carried: o._dragKey !== "" && (r.key === o._dragKey || (r.sub && o._dragKey === "cpu"))
            objectName: "ltopOptRow:" + r.key
            x: o.pad
            y: o._layout[r.key] === undefined ? 0 : o._layout[r.key]
            width: o.width - 2 * o.pad
            height: o.rowH
            opacity: r.carried ? 0 : 1
            Behavior on y {
                enabled: o._live && !r.carried
                NumberAnimation {
                    duration: o.gapMs
                    easing.type: Easing.OutCubic
                }
            }
            RowFace {
                width: r.width
                row: r.row
                ri: r.ri
                sub: r.sub
            }
            MouseArea {
                id: grip
                anchors.fill: parent
                z: -1
                preventStealing: true
                property real pressY: 0
                property bool dragging: false
                onPressed: m => {
                    grip.dragging = false;
                    grip.pressY = grip.mapToItem(o, m.x, m.y).y;
                }
                onPositionChanged: m => {
                    const py = grip.mapToItem(o, m.x, m.y).y;
                    if (!grip.dragging) {
                        if (!r.draggable || o._dragKey !== "" || Math.abs(py - grip.pressY) < o.dragThreshold)
                            return;
                        grip.dragging = true;
                        o._begin(r.key, grip.pressY);
                    }
                    o._follow(py);
                }
                onReleased: {
                    if (grip.dragging)
                        o._drop();
                }
                onCanceled: {
                    if (grip.dragging)
                        o._drop();
                }
                onClicked: {
                    if (!grip.dragging)
                        o.picked(r.ri);
                }
            }
        }
    }

    // the lifted row (and the cpu's sub-rows under it): above every row, deaf to clicks while it stands
    Item {
        id: ghost
        objectName: "ltopOptGhost"
        visible: o._dragKey !== ""
        z: 10
        x: o.pad
        y: o._ghostDrawY
        width: o.width - 2 * o.pad
        height: o._dragH
        scale: 1 + (o.liftScale - 1) * o._liftDraw
        ShadowBox {
            anchors.fill: parent
            visible: o._liftDraw > 0.01
            raised: true
            shadowToAlpha: true
            baseRadius: 6
            surfaceColor: Theme.surface
            backgroundColor: Theme.surface
            bevelColor: Theme.buttonBevel
            shadowColor: Theme.buttonShadow
            shadowWidth: 5 * o._liftDraw
            bevelWidth: 1.5 * o._liftDraw
        }
        RowFace {
            width: ghost.width
            row: o.rows[o._indexOf[o._dragKey]] || ({ kind: "", label: "" })
            ri: o._indexOf[o._dragKey] === undefined ? -1 : o._indexOf[o._dragKey]
        }
        Repeater {
            model: o._dragKey === "cpu" ? o._subs : []
            delegate: RowFace {
                required property int index
                required property string modelData
                y: (1 + index) * o.rowH
                width: ghost.width
                row: o.rows[o._indexOf[modelData]] || ({ kind: "", label: "" })
                ri: o._indexOf[modelData] === undefined ? -1 : o._indexOf[modelData]
                sub: true
            }
        }
        MouseArea {
            anchors.fill: parent
        }
    }
}
