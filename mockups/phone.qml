pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import Quickshell.Io

import "modules/common/components"
import "modules/common/config/ConfigCheck.js" as Check
import "modules/common/mockup"
import "modules/common/system"
import "modules/common/theme"
import "modules/bridge"
import "modules/bridge/body"
import "modules/bridge/body/PhoneDesign.js" as Design
import "modules/bridge/data"
import "modules/bridge/data/BridgeScenarios.js" as Scenarios

// =============================================================================
// mockups/phone.qml -- DRAW YOUR OWN PHONE: the editor of the phone in Bridge's popup, on the mockup framework.
//
//   quickshell -p mockups/phone.qml
//
// On the stage: the popup itself, in the phone being drawn (over a mock service: no phone is reached), and the same phone's back,
// which turns under a drag and keeps the pose it is left in. On the panel: every value of PhoneDesign.js FIELDS.
//
// A design is kept in config/phones.json under the phone's name, which is how the shell knows whose it is (PhoneDesigns.qml): the
// popup of the running shell follows by itself. It is written once the hand has rested and the fine pictures are painted, so the
// shell finds them ready; nothing is written while the drawing has no name.
//
// While a value moves the pictures are painted roughly (a few tenths of a second), one at a time: the phone on the stage always
// shows a table and the pictures painted from that very table, never one ahead of the other.
//
// Env: PHONE_FILE=<path>   the designs' file, written in a scripted run too (which otherwise reads and writes none)
//      PHONE_NAME=<name>   the phone to begin with
//      PHONE_SET=<json>    values to set (a design's: {"layout": "bar", "lenses": 3})
//      PHONE_POSE=<tab>    how the back begins: back|lean|right|left|head|foot
//      PHONE_KNOWN=<path>  a file holding `lares-bridge state`'s line, instead of asking
// =============================================================================
MockupWindow {
    id: win

    moduleId: "phone"
    title: "Draw your own phone"
    stageLabel: "Bridge's popup in your phone, and its back (drag it to turn it)"
    content: studio
    stageColor: Theme.surface
    target: knobs
    fitContent: true

    lists: ({
            bodyRows: win.bodyRows,
            paintRows: win.paintRows,
            cameraRows: win.cameraRows,
            keyRows: win.keyRows
        })
    fileBackedLists: ({
            bodyRows: "config/phones.json",
            paintRows: "config/phones.json",
            cameraRows: "config/phones.json",
            keyRows: "config/phones.json"
        })

    tabDefs: [
        {
            name: "Run",
            page: runPage
        },
        {
            name: "Body",
            lists: ["bodyRows", "paintRows"]
        },
        {
            name: "Camera",
            lists: ["cameraRows"]
        },
        {
            name: "Keys",
            lists: ["keyRows"]
        }
    ]

    // =====================================================================
    //  THE DRAWING
    // =====================================================================
    // Every value of a design, as the panel holds it: a word is its place in the list of words.
    QtObject {
        id: knobs
        property real width: 71.5
        property real height: 154
        property real thick: 8.3
        property real corner: 9.6
        property real edge: 0.9
        property real borderSide: 2
        property real borderEnd: 2
        property color frameColor: "#858A91"
        property color backColor: "#5E6670"
        property int finish: 0
        property int layout: 0
        property int lenses: 2
        property real lensSize: 14.6
        property real lensGap: 2.6
        property real lensHeight: 0.7
        property int cameraSide: 0
        property real cameraIn: 5.4
        property real cameraDown: 5.4
        property real bumpMargin: 2.5
        property real bumpCorner: 10
        property real bumpHeight: 1.3
        property real barWide: 100
        property int bumpLook: 0
        property color bumpColor: "#30343A"
        property bool lamp: true
        property real lampX: 0
        property real lampY: 0
        property int volume: 0
        property int volumeSide: 0
        property real volumeAt: 27
        property real volumeLong: 17
        property int powerSide: 0
        property real powerAt: 50.5
        property real powerLong: 10
        property int extra: 0
        property real extraAt: 18
        property real extraLong: 6
        property bool antennas: true
        property int sim: 0
        property int jack: 0
    }
    function _hex(c) {
        const h = v => Math.round(v * 255).toString(16).padStart(2, "0");
        return ("#" + h(c.r) + h(c.g) + h(c.b)).toUpperCase();
    }
    function design() {
        const o = {};
        for (const k in Design.FIELDS) {
            const f = Design.FIELDS[k], v = knobs[k];
            o[k] = f[0] === "word" ? f[2][v] : f[0] === "text" ? win._hex(v) : f[0] === "num" ? Math.round(v * 100) / 100 : v;
        }
        return Check.read(Design.FIELDS, o).settings;
    }
    // Puts a design on the panel. `quiet`: it is what the file says, not a hand's.
    property bool _loading: false
    function show(o, quiet) {
        const d = Check.read(Design.FIELDS, o || {}).settings;
        win._loading = quiet === true;
        for (const k in Design.FIELDS) {
            const f = Design.FIELDS[k];
            knobs[k] = f[0] === "word" ? f[2].indexOf(d[k]) : d[k];
        }
        win._loading = false;
        win._draw();
    }

    // What is on the stage: { sk, decor }, a table and its own pictures.
    property var look: null
    property bool _dirty: false             // the panel is ahead of the file
    property int _roughId: 0
    property bool _more: false              // it moved while a rough set was being painted
    property int _fineId: 0
    property string _fineText: ""
    property string trouble: ""
    readonly property bool fine: win._fineText !== "" && win.look !== null && JSON.stringify(win.look.sk) === win._fineText
    function _touched() {
        if (win._loading)
            return;
        win._dirty = true;
        win._draw();
    }
    function _draw() {
        restTimer.restart();
        if (win._roughId !== 0) {
            win._more = true;
            return;
        }
        win._more = false;
        win._asked = Design.table(win.design());
        win._roughId = baker.ask("rough", win._asked, true);
    }
    property var _asked: null
    property var _askedFine: null
    DesignBaker {
        id: baker
        keep: true
        // (a design without a name yet, and a scripted run's, leave nothing in the cache but one set)
        onBaked: (name, id, rough, base) => {
            if (rough) {
                win._roughId = 0;
                win.trouble = "";
                win.look = { sk: win._asked, decor: base };
                if (win._more)
                    win._draw();
            } else if (id === win._fineId) {
                win._fineId = 0;
                win._fineText = JSON.stringify(win._askedFine);
                if (!win._more && win._roughId === 0)
                    win.look = { sk: win._askedFine, decor: base };
                win._keep();
            }
        }
        onFailed: (name, id, why) => {
            win.trouble = why;
            if (id === win._roughId) {
                win._roughId = 0;
                if (win._more)              // (else the hand never counts as rested, and nothing is kept)
                    win._draw();
            }
            if (id === win._fineId) {
                win._fineId = 0;
                win._keep();                // the values are the user's own, painted or not
            }
        }
    }
    // The hand has rested: the fine pictures, then the file.
    Timer {
        id: restTimer
        interval: 700
        onTriggered: {
            if (win._more || win._roughId !== 0) {
                restTimer.restart();
                return;
            }
            const sk = Design.table(win.design());
            if (JSON.stringify(sk) === win._fineText && win.fine) {
                win._keep();
                return;
            }
            win._askedFine = sk;
            win._fineId = baker.ask(win.phone || "drawing", sk, false);
        }
    }

    // =====================================================================
    //  THE FILE, AND WHOSE PHONE IT IS
    // =====================================================================
    property string phone: ""               // the name on show ("": none yet)
    property var designs: ({})              // the file's: { <name>: <design> }
    property var known: []                  // the phones Bridge knows: [{ name, aspect, w, h }]
    readonly property string file: Quickshell.env("PHONE_FILE")
        || (win.interactive ? (Quickshell.env("XDG_CONFIG_HOME") || (Quickshell.env("HOME") + "/.config")) + "/quickshell/config/phones.json" : "")
    readonly property var knownPhone: win.known.find(k => Design.norm(k.name) === Design.norm(win.phone)) || null
    StateFile {
        id: store
        persist: win.file !== ""
        statePath: win.file
        function toState(): var {
            return { phones: win.designs };
        }
        function fromState(o: var): var {
            win.designs = Check.read({ phones: ["map", {}, Design.FIELDS] }, o).settings.phones;
            return true;
        }
    }
    function _keep() {
        if (win.phone === "" || !win._dirty)
            return;
        const d = Object.assign({}, win.designs);
        d[win.phone] = win.design();
        win.designs = d;
        win._dirty = false;
        store.save();
    }
    // A phone by its name: its design; or a new one, which begins as the unnamed drawing on the stage, else as Lares's plain phone
    // in the shape of its own screen.
    function choose(name) {
        const n = String(name || "").trim();
        if (n === "")
            return;
        win._keep();
        const same = Object.keys(win.designs).find(k => Design.norm(k) === Design.norm(n));
        const unnamed = win.phone === "" && win._dirty;
        win.phone = same || n;
        if (same)
            win.show(win.designs[same], true);
        else if (!unnamed) {
            // (kept once a hand has changed it: a design is worn instead of Lares's own drawing of that phone, so to look must not make one)
            const plain = Check.read(Design.FIELDS, {}).settings, own = win.knownPhone ? win.knownPhone.aspect : 0;
            win.show(own > 0 ? { height: Design.heightFor(plain, own) } : {}, true);
        } else {
            win._touched();
        }
        win._heading();
    }
    function forget() {
        const d = Object.assign({}, win.designs);
        delete d[win.phone];
        win.designs = d;
        win._dirty = false;
        store.save();
        win.phone = "";
        win.show({}, true);
        win._heading();
    }
    function fitScreen() {
        if (win.knownPhone && win.knownPhone.aspect > 0)
            knobs.height = Design.heightFor(win.design(), win.knownPhone.aspect);
    }
    function _knows(text) {
        let l = null;
        try {
            l = JSON.parse(text);
        } catch (e) {
            return;
        }
        win.known = (l.devices || []).filter(d => d.type === "phone").map(d => {
            const s = d.facts && d.facts.screen ? d.facts.screen : null;
            return { name: d.name, aspect: s ? Math.max(s.w, s.h) / Math.min(s.w, s.h) : 0, w: s ? s.w : 0, h: s ? s.h : 0 };
        });
        // the first time there is one phone it can be about: that one
        if (win.phone === "" && !win._dirty && win.known.length === 1)
            win.choose(win.known[0].name);
    }
    readonly property string _knownFile: Quickshell.env("PHONE_KNOWN") || ""
    Process {
        id: ask
        command: win._knownFile !== "" ? ["cat", win._knownFile] : [RepoRoot.dir + "/tools/bridge/lares-bridge", "state"]
        stdout: StdioCollector {
            onStreamFinished: win._knows(this.text)
        }
    }
    // the popup's screen says the name of the phone that is drawn
    function _heading() {
        const l = JSON.parse(Scenarios.lines("other")[0]);
        l.devices[0].name = win.phone || "Your phone";
        svc._onLine(JSON.stringify(l));
    }

    Component.onCompleted: {
        store.ensureLoaded();
        for (const k in Design.FIELDS)
            (knobs as QtObject)[k + "Changed"].connect(() => win._touched());
        const names = Object.keys(win.designs), first = Quickshell.env("PHONE_NAME") || names[0] || "";
        if (first !== "")
            win.choose(first);
        else
            win.show({}, true);
        const set = Quickshell.env("PHONE_SET") || "";
        if (set !== "")
            win.show(Object.assign(win.design(), JSON.parse(set)), false);
        Qt.callLater(win._heading);             // (after the mock service has read its scenario)
        if (win.interactive || win._knownFile !== "")
            ask.running = true;
    }
    Component.onDestruction: {
        win._keep();
        store.flush();
    }

    // =====================================================================
    //  THE STAGE
    // =====================================================================
    Item {
        id: studio

        implicitWidth: front.implicitWidth + Math.max(back.implicitWidth, poses.implicitWidth + 24)
        implicitHeight: Math.max(front.implicitHeight, back.implicitHeight) + 12 + poses.implicitHeight + 12

        BridgeService {
            id: svc
            live: false
            scenario: "other"
            mockLineMs: 0
            mockStepMs: 0
            designs: QtObject {
                readonly property var looks: win.look ? ({ drawn: win.look }) : ({})
                function keyFor(dev: var, devices: var): string {
                    return "drawn";
                }
            }
        }
        BridgePopup {
            id: front
            service: svc
            flipOnOpen: false
        }
        PhoneStage {
            id: back
            objectName: "phoneBack"
            x: front.implicitWidth + (studio.width - front.implicitWidth - back.width) / 2
            width: back.implicitWidth
            height: back.implicitHeight
            design: win.look
            relight: false
            screenGround: Theme.listBox
            pinTurn: 0.5

            property string pose: "back"
            // (the sides a few degrees short of edge-on: exactly there the eye's rays skim the back's plane and a column of pixels glints, and past
            // it the back's glass is a mirror of the room, so the bump seems to float)
            readonly property var at: ({ back: [0.5, 0], lean: [0.4, -16], right: [0.24, 0], left: [0.76, 0], head: [0.5, -90], foot: [0.5, 90] })
            function go(name: string): void {
                back.pose = name;
                turnRun.to = back.at[name][0];
                tiltRun.to = back.at[name][1];
                poseRun.restart();
            }
            ParallelAnimation {
                id: poseRun
                NumberAnimation {
                    id: turnRun
                    target: back
                    property: "pinTurn"
                    duration: 420
                    easing.type: Easing.OutCubic
                }
                NumberAnimation {
                    id: tiltRun
                    target: back
                    property: "pinTilt"
                    duration: 420
                    easing.type: Easing.OutCubic
                }
            }
            Component.onCompleted: back.go(Quickshell.env("PHONE_POSE") || "back")
        }
        // (over the stage's own zones: here a key is looked at, not pressed)
        MouseArea {
            id: turner
            objectName: "phoneTurner"
            anchors.fill: back
            preventStealing: true
            property real x0: 0
            property real y0: 0
            property real turn0: 0
            property real tilt0: 0
            onPressed: ev => {
                poseRun.stop();
                turner.x0 = ev.x;
                turner.y0 = ev.y;
                turner.turn0 = back.pinTurn;
                turner.tilt0 = back.pinTilt;
            }
            onPositionChanged: ev => {
                back.pose = "";
                // the surface nearest the eye follows the hand, as in the popup's free look; a pinned turn is never negative
                back.pinTurn = ((turner.turn0 - (ev.x - turner.x0) / back.lookTurnPx) % 1 + 1) % 1;
                back.pinTilt = Math.max(-90, Math.min(90, turner.tilt0 - (ev.y - turner.y0) / back.lookTiltPx * 90));
            }
        }
        TabSelector {
            id: poses
            anchors.horizontalCenter: back.horizontalCenter
            anchors.bottom: parent.bottom
            anchors.bottomMargin: 12
            slotPaddingAlong: 9
            fontPixelSize: 12
            tabs: [
                { id: "back", label: "Back" },
                { id: "lean", label: "Lean" },
                { id: "right", label: "Right" },
                { id: "left", label: "Left" },
                { id: "head", label: "Head" },
                { id: "foot", label: "Foot" }
            ]
            currentTab: back.pose
            onTabChanged: id => back.go(id)
        }
    }

    // =====================================================================
    //  RUN PAGE
    // =====================================================================
    pages: [
        MockupPage {
            id: runPage

            TipGroup {
                title: "Whose phone"
                blurb: "A design belongs to a phone by its name, the one the phone gives itself: Bridge draws it for that phone from then on."
            }
            TipRow {
                visible: win.known.length > 0
                tip: "The phones Bridge knows. Pick one to draw it. A new one begins as Lares's plain phone, as long as that phone's own screen asks for."
                Label {
                    text: "in Bridge"
                    Layout.preferredWidth: 90
                    color: "#5D5D5F"
                }
                Flow {
                    Layout.fillWidth: true
                    spacing: 6
                    Repeater {
                        model: win.known
                        Button {
                            id: knownPick
                            required property var modelData
                            text: knownPick.modelData.name
                            highlighted: win.knownPhone !== null && win.knownPhone.name === knownPick.modelData.name
                            onClicked: win.choose(knownPick.modelData.name)
                        }
                    }
                }
            }
            TipRow {
                visible: Object.keys(win.designs).length > 0
                tip: "The phones you have drawn, from config/phones.json. Pick one to go on with it."
                Label {
                    text: "drawn"
                    Layout.preferredWidth: 90
                    color: "#5D5D5F"
                }
                Flow {
                    Layout.fillWidth: true
                    spacing: 6
                    Repeater {
                        model: Object.keys(win.designs)
                        Button {
                            id: drawnPick
                            required property string modelData
                            text: drawnPick.modelData
                            highlighted: win.phone === drawnPick.modelData
                            onClicked: win.choose(drawnPick.modelData)
                        }
                    }
                }
            }
            TipRow {
                tip: "A phone by its name, exactly as Bridge's popup shows it (capitals, spaces and dashes do not count). What you have drawn without a name gets this one. A name that is no phone's is a design to share: name it as the `skin` of a device in bridge.jsonc."
                Label {
                    text: "a name"
                    Layout.preferredWidth: 90
                    color: "#5D5D5F"
                }
                TextField {
                    id: nameField
                    objectName: "phoneName"
                    Layout.fillWidth: true
                    placeholderText: "Pixel 9"
                    selectByMouse: true
                    onAccepted: {
                        win.choose(nameField.text);
                        nameField.clear();
                    }
                }
                Button {
                    text: "Draw it"
                    enabled: nameField.text.trim() !== ""
                    onClicked: nameField.accepted()
                }
            }

            TipGroup {
                title: "This drawing"
                blurb: "What moves on the other tabs is painted at once, kept when your hand rests, and worn by the popup of the running shell by itself."
            }
            TipRow {
                tip: "Makes the body as long as the phone's own screen needs at this width and these borders, so what it shows fills its glass. Bridge knows a screen once the phone has been on the cable."
                visible: win.knownPhone !== null && win.knownPhone.aspect > 0
                Button {
                    text: win.knownPhone ? "Fit its screen (" + win.knownPhone.w + " x " + win.knownPhone.h + ")" : ""
                    onClicked: win.fitScreen()
                }
                Item {
                    Layout.fillWidth: true
                }
            }
            TipRow {
                tip: "Start over puts every value back to Lares's plain phone. Forget takes the design out of config/phones.json: the popup draws the phone it drew before there was one."
                Button {
                    text: "Start over"
                    onClicked: win.show({}, false)
                }
                Button {
                    text: "Forget this phone"
                    enabled: win.phone !== "" && win.designs[win.phone] !== undefined
                    onClicked: win.forget()
                }
                Item {
                    Layout.fillWidth: true
                }
            }
            Label {
                objectName: "phoneState"
                Layout.fillWidth: true
                wrapMode: Text.Wrap
                color: win.trouble !== "" ? "#D20F39" : "#8A8A8C"
                font.family: "Audiowide"
                font.pixelSize: 14
                text: {
                    const whose = win.phone === "" ? "not kept yet: give it a name" : win._dirty ? win.phone + ": not kept yet"
                        : win.designs[win.phone] === undefined ? win.phone + ": kept once you change something" : win.phone + ": kept in config/phones.json";
                    if (baker.need.length > 0)
                        return whose + "\nIts pictures cannot be painted: the Python packages " + baker.need.join(", ") + " are not installed (`lares setup` names them for your distribution)";
                    if (win.trouble !== "")
                        return whose + "\nIts pictures could not be painted: " + win.trouble;
                    return whose + "\n" + (win.fine ? "pictures: ready" : "pictures: painting the fine ones");
                }
            }
        }
    ]

    // =====================================================================
    //  VALUES (PhoneDesign.js FIELDS: their defaults and limits are these, tools/dev/phone_design_cases.js)
    // =====================================================================
    readonly property var bodyRows: [
        { label: "width mm", prop: "width", group: "Body", blurb: "Any measure of your phone is in its maker's specifications, or a ruler's work.",
          tip: "How wide the phone is, millimetres. 71.5 is an ordinary phone's.", val: 71.5, from: 60, to: 85, step: 0.1 },
        { label: "height mm", prop: "height", group: "Body",
          tip: "How long it is. One longer than 163.4 mm is drawn smaller, whole, so the popup does not grow past its room.", val: 154, from: 120, to: 180, step: 0.1 },
        { label: "thickness mm", prop: "thick", group: "Body",
          tip: "How thick it is, without the camera. It shows when the phone turns: lean it to see it.", val: 8.3, from: 5, to: 14, step: 0.1 },
        { label: "corner mm", prop: "corner", group: "Body",
          tip: "The radius of the outline's corners, seen from the front. The screen's corners follow it, less the border.", val: 9.6, from: 0.6, to: 16, step: 0.1 },
        { label: "edge mm", prop: "edge", group: "Body",
          tip: "How round the frame's edge is towards the glass. Small is a flat frame with a crisp edge, large a frame that rolls into the back.", val: 0.9, from: 0.3, to: 3, step: 0.1 },
        { label: "side border mm", prop: "borderSide", group: "Screen", blurb: "The black between the screen and the phone's edge.",
          tip: "The border left and right of the screen, the frame's rim included.", val: 2, from: 1, to: 8, step: 0.1 },
        { label: "end border mm", prop: "borderEnd", group: "Screen",
          tip: "The border above and below the screen, the same at both ends. An older phone with a forehead and a chin has 10 or more.", val: 2, from: 1, to: 22, step: 0.1 },
        { label: "back is", prop: "finish", group: "Back",
          tip: "What the back is made of: frosted glass (dull, a soft light on it), glossy glass (the room mirrored in it) or bare matte metal (no glass over it).", val: 0, choices: ["frosted glass", "glossy glass", "matte metal"] }
    ]
    readonly property var paintRows: [
        { label: "frame", prop: "frameColor", group: "Colours", blurb: "The phone's own paint: it is the same in the light and the dark theme.",
          tip: "The metal of the frame, the keys and the rings round the lenses. Pick it a little lighter than it looks on a photo: the light here adds the shade.", val: "#858A91" },
        { label: "back", prop: "backColor", group: "Colours",
          tip: "The colour of the back. The camera's bump is a darker shade of it unless you say otherwise on the Camera tab.", val: "#5E6670" },
        { label: "bump", prop: "bumpColor", group: "Colours",
          tip: "The bump's own colour. It shows when the Camera tab's 'bump looks' is 'its own colour'.", val: "#30343A" }
    ]
    readonly property var cameraRows: [
        { label: "layout", prop: "layout", group: "Lenses", blurb: "Pick the layout nearest to yours: it brings its usual place, and the rest goes on from there.",
          tip: "How the cameras stand: under one another on a pill, on a square, on a round plate, side by side on a bar across the back, or straight on the back with no bump at all.", val: 0, choices: ["pill", "square", "circle", "bar", "no bump"] },
        { label: "lenses", prop: "lenses", group: "Lenses",
          tip: "How many cameras stand out. Three is the most the phone can raise.", val: 2, from: 1, to: 3, step: 1 },
        { label: "lens across mm", prop: "lensSize", group: "Lenses",
          tip: "How wide one lens is with its ring. All are the same size. What becomes too large for the back is made smaller, whole.", val: 14.6, from: 6, to: 22, step: 0.1 },
        { label: "gap mm", prop: "lensGap", group: "Lenses",
          tip: "The space between two lenses.", val: 2.6, from: 0.4, to: 10, step: 0.1 },
        { label: "lens stands out mm", prop: "lensHeight", group: "Lenses",
          tip: "How far a lens stands out of the bump (of the back, without one). Lean the phone to see it.", val: 0.7, from: 0.2, to: 3, step: 0.1 },
        { label: "side", prop: "cameraSide", group: "Place", blurb: "Seen from the back.",
          tip: "Where the cameras stand across the back. 'as usual': at the left for a pill, a square and no bump, in the middle for a circle and a bar.", val: 0, choices: ["as usual", "left", "middle", "right"] },
        { label: "from the side mm", prop: "cameraIn", group: "Place",
          tip: "From the phone's side to the bump (to the lens, without one). It does nothing in the middle. In a round corner the bump is kept inside the outline.", val: 5.4, from: 1, to: 30, step: 0.1 },
        { label: "from the head mm", prop: "cameraDown", group: "Place",
          tip: "From the top of the phone to the bump (to the lens, without one).", val: 5.4, from: 1, to: 60, step: 0.1 },
        { label: "bump margin mm", prop: "bumpMargin", group: "Bump", blurb: "The raised part they stand on.",
          tip: "How much bump there is round the lenses.", val: 2.5, from: 0.6, to: 9, step: 0.1 },
        { label: "bump corner mm", prop: "bumpCorner", group: "Bump",
          tip: "The radius of a square's or a bar's corners. A bar as round as it can be is a long pill. A pill and a circle are always round.", val: 10, from: 0.5, to: 25, step: 0.1 },
        { label: "bump stands out mm", prop: "bumpHeight", group: "Bump",
          tip: "How far the bump stands out of the back.", val: 1.3, from: 0.2, to: 4, step: 0.1 },
        { label: "bar width %", prop: "barWide", group: "Bump",
          tip: "How much of the back's width a bar takes. 100 runs from side to side; it is never shorter than its lenses need.", val: 100, from: 40, to: 100, step: 1 },
        { label: "bump looks", prop: "bumpLook", group: "Bump",
          tip: "What the bump is painted as: a darker shade of the back, the same as the back, the frame's metal, black glass, or the bump colour of the Body tab.", val: 0, choices: ["darker than the back", "like the back", "like the frame", "black glass", "its own colour"] },
        { label: "lamp", prop: "lamp", group: "Lamp", blurb: "The flash, and the microphone's hole near it.",
          tip: "Whether there is a lamp. It stands in the bump where there is room, else beside it.", val: true },
        { label: "lamp across mm", prop: "lampX", group: "Lamp",
          tip: "Moves the lamp to the right (to the left below 0) of where it stands by itself.", val: 0, from: -60, to: 60, step: 0.5 },
        { label: "lamp down mm", prop: "lampY", group: "Lamp",
          tip: "Moves the lamp down (up below 0) from where it stands by itself.", val: 0, from: -60, to: 60, step: 0.5 }
    ]
    readonly property var keyRows: [
        { label: "volume", prop: "volume", group: "Volume", blurb: "Sides are as you look at the screen; lengths are from the head of the phone. Two keys on one side never lie over one another: the volume stands where you say, the others make room.",
          tip: "One long key that rocks, two keys, or none. In the popup the volume keys change your phone's volume.", val: 0, choices: ["one long key", "two keys", "none"] },
        { label: "side", prop: "volumeSide", group: "Volume",
          tip: "On which side the volume is.", val: 0, choices: ["right", "left"] },
        { label: "from the head mm", prop: "volumeAt", group: "Volume",
          tip: "From the top of the phone to where the volume begins.", val: 27, from: 5, to: 120, step: 0.5 },
        { label: "length mm", prop: "volumeLong", group: "Volume",
          tip: "How long it is, both keys together.", val: 17, from: 8, to: 40, step: 0.5 },
        { label: "power side", prop: "powerSide", group: "Power",
          tip: "On which side the power key is. In the popup it wakes your phone's screen and puts it to sleep.", val: 0, choices: ["right", "left"] },
        { label: "from the head mm", prop: "powerAt", group: "Power",
          tip: "From the top of the phone to where the power key begins.", val: 50.5, from: 5, to: 120, step: 0.5 },
        { label: "length mm", prop: "powerLong", group: "Power",
          tip: "How long the power key is.", val: 10, from: 4, to: 25, step: 0.5 },
        { label: "one more key", prop: "extra", group: "One more", blurb: "An action key, a camera key, an alert slider. It is drawn and does nothing.",
          tip: "Whether there is one more key, and on which side.", val: 0, choices: ["none", "left", "right"] },
        { label: "from the head mm", prop: "extraAt", group: "One more",
          tip: "From the top of the phone to where it begins.", val: 18, from: 5, to: 140, step: 0.5 },
        { label: "length mm", prop: "extraLong", group: "One more",
          tip: "How long it is.", val: 6, from: 3, to: 20, step: 0.5 },
        { label: "SIM tray", prop: "sim", group: "Frame", blurb: "What else the frame carries. The USB port and the speaker are always at the foot.",
          tip: "Where the SIM tray is. At the foot it makes room for a headphone socket and goes to the head.", val: 0, choices: ["foot", "left side", "right side", "none"] },
        { label: "headphone socket", prop: "jack", group: "Frame",
          tip: "Where the headphone socket is.", val: 0, choices: ["none", "head", "foot"] },
        { label: "antenna lines", prop: "antennas", group: "Frame",
          tip: "The thin dark lines across a metal frame. A plastic frame has none.", val: true }
    ]
}
