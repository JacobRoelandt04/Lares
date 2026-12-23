pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell

import "modules/common/theme"
import "modules/common/mockup"
import "modules/shell"
import "modules/theme"

// =============================================================================
// mockups/theme.qml -- the theme popup's mockup (modules/theme): linked pairs of mini desktops. Cards, strands and the float on the stage; every number on the panel.
//
//   quickshell -p mockups/theme.qml
//
// The control is a real ThemeControl in "shell" apply mode with no curtain: a click on a card switches THIS mockup's theme, and the crossfade it runs is the host's, so the
// popup can be watched going through one as a theme island.
// =============================================================================
MockupWindow {
    id: win

    moduleId: "theme"
    title: "Theme mockup"
    content: stageBox
    target: popup.style

    lists: ({
            layoutParams: win.layoutParams,
            floatParams: win.floatParams,
            tiltParams: win.tiltParams,
            dealParams: win.dealParams,
            strandParams: win.strandParams
        })
    tabDefs: [
        { name: "Run", page: runPage },
        { name: "Curtains", page: curtainsPage },
        { name: "Layout", lists: ["layoutParams"] },
        { name: "Float", lists: ["floatParams"] },
        { name: "Tilt", lists: ["tiltParams"] },
        { name: "Deal", lists: ["dealParams"] },
        { name: "Strands", lists: ["strandParams"] }
    ]

    // What ThemeControl reads of a ShellConfig, and never the real file's `apply` or curtain.
    QtObject {
        id: mockCfg
        readonly property bool curtain: false
        readonly property bool curtainLive: false
        readonly property string curtainStyle: "radial"
        readonly property string curtainProblem: ""
    }
    ThemeControl {
        id: themeCtl
        config: mockCfg
    }

    // The stage holds the popup, or (the Curtains tab) the curtain styles' own stage.
    Item {
        id: stageBox
        implicitWidth: win.curtainsTab ? curtainStage.implicitWidth : popup.implicitWidth
        implicitHeight: win.curtainsTab ? curtainStage.implicitHeight : popup.implicitHeight

        ThemePopup {
            id: popup
            visible: !win.curtainsTab
            control: themeCtl
            fontFamily: "Audiowide"
            motionRunning: win.motionOn && !win.curtainsTab
        }

        // ---- THE CURTAINS: the old picture under the stand-alone curtain shader of the chosen style, over the new one. Both pictures are
        // generated here (never the user's wallpaper); nothing is written anywhere.
        Item {
            id: curtainStage
            visible: win.curtainsTab
            implicitWidth: 640
            implicitHeight: 360
            width: 640
            height: 360
            clip: true

            component FixturePicture: Item {
                id: fp
                property bool dark: false
                Rectangle {
                    anchors.fill: parent
                    gradient: Gradient {
                        GradientStop { position: 0.0; color: fp.dark ? "#1B2A3A" : "#F4EFE6" }
                        GradientStop { position: 1.0; color: fp.dark ? "#0E1822" : "#D9E4F2" }
                    }
                }
                Repeater {
                    model: 24 * 14
                    Rectangle {
                        id: blk
                        required property int index
                        readonly property int cx: blk.index % 24
                        readonly property int cy: Math.floor(blk.index / 24)
                        visible: (blk.cx * 5 + blk.cy * 3) % 4 !== 0
                        x: blk.cx * fp.width / 24 + 3
                        y: blk.cy * fp.height / 14 + 3
                        width: fp.width / 24 - 6
                        height: fp.height / 14 - 6
                        radius: 3
                        color: Qt.hsla(((blk.cx * 7 + blk.cy * 13) % 17) / 17, fp.dark ? 0.55 : 0.5, fp.dark ? 0.34 : 0.7, 1)
                    }
                }
                Rectangle {
                    x: fp.width * 0.25
                    y: fp.height * 0.3
                    width: fp.width * 0.5
                    height: fp.height * 0.4
                    radius: 18
                    color: fp.dark ? "#22364B" : "#FBF8F1"
                    border.width: 3
                    border.color: fp.dark ? "#4FB3BF" : "#E07A5F"
                }
            }

            FixturePicture {
                anchors.fill: parent
                dark: true
            }
            FixturePicture {
                id: oldPicture
                width: curtainStage.width
                height: curtainStage.height
                dark: false
                visible: false
            }
            ShaderEffectSource {
                id: oldTexture
                sourceItem: oldPicture
                live: false
                hideSource: false
                visible: false
                textureSize: Qt.size(curtainStage.width, curtainStage.height)
                Component.onCompleted: scheduleUpdate()
            }
            ShaderEffect {
                id: curtainFx
                anchors.fill: parent
                visible: win.curtainsTab && win.curtainP < 1
                property var src: oldTexture
                // the path is computed: the effect may hold Qt's built-in shader (which samples `source`) until the binding lands
                property var source: null
                property vector2d size: Qt.vector2d(curtainFx.width, curtainFx.height)
                property vector2d origin: Qt.vector2d(win.curtainOx * curtainFx.width, win.curtainOy * curtainFx.height)
                property real progress: win.curtainP
                property real soft: 28
                property real seed: 0.37
                fragmentShader: "file://" + Quickshell.shellDir + "/modules/common/components/shaders/curtain_" + win.curtainStyle + ".frag.qsb"
            }
            // the origin: where the stage is clicked
            MouseArea {
                anchors.fill: parent
                onPressed: mouse => {
                    win.curtainOx = mouse.x / width;
                    win.curtainOy = mouse.y / height;
                }
            }
            Rectangle {
                x: win.curtainOx * curtainStage.width - 5
                y: win.curtainOy * curtainStage.height - 5
                width: 10
                height: 10
                radius: 5
                color: "transparent"
                border.width: 2
                border.color: "#EC0000"
            }
        }
    }

    // THE CURTAINS tab's state
    readonly property bool curtainsTab: curtainsPage.visible
    property string curtainStyle: "radial"
    property real curtainP: 0
    property real curtainOx: 0.5
    property real curtainOy: 0.5
    NumberAnimation {
        id: curtainPlay
        target: win
        property: "curtainP"
        from: 0
        to: 1
        // the real reveal: ThemeControl's 800 ms (`_revealMs`), eased in and out (`_ease`)
        duration: 800
        easing.type: Easing.InOutQuad
    }
    // SHEET_GRAB (the cleanup check's picture): the cards' float has a frame clock of its own, so it does not start
    property bool motionOn: win.sheetGrabPath === ""

    pages: [
        MockupPage {
            id: curtainsPage

            TipGroup {
                title: "Theme curtain styles"
                blurb: "The stand-alone curtain shader of each style (curtain_<style>.frag) cutting a generated old picture over a generated new one. Nothing is written."
            }
            TipRow {
                tip: "Which curtain to draw: the eight styles of theme.jsonc `curtainStyle`. The first three sweep a front, the other five are tilings whose cells close one after another from the origin."
                Layout.fillWidth: true
                spacing: 8
                Label {
                    text: "style"
                    color: Theme.textFaint
                    font.family: "Audiowide"
                    font.pixelSize: 14
                }
                ComboBox {
                    Layout.fillWidth: true
                    model: ["radial", "peel", "louvres", "herringbone", "hexes", "argyle", "chevron", "truchet"]
                    currentIndex: model.indexOf(win.curtainStyle)
                    onActivated: win.curtainStyle = currentText
                }
            }
            TipRow {
                tip: "Progress by hand: 0 is the old picture whole, 1 is gone. The shader is the one the switch runs (the real run eases this over 800 ms)."
                Layout.fillWidth: true
                spacing: 8
                Label {
                    text: "progress"
                    color: Theme.textFaint
                    font.family: "Audiowide"
                    font.pixelSize: 14
                }
                Slider {
                    Layout.fillWidth: true
                    from: 0
                    to: 1
                    value: win.curtainP
                    onMoved: {
                        curtainPlay.stop();
                        win.curtainP = value;
                    }
                }
            }
            TipRow {
                tip: "Play: one run, 0 to 1 over 800 ms with the in-out ease of ThemeControl's reveal, from the origin set below."
                Layout.fillWidth: true
                spacing: 8
                Button {
                    text: "Play"
                    onClicked: {
                        curtainPlay.stop();
                        win.curtainP = 0;
                        curtainPlay.start();
                    }
                }
                Button {
                    text: "Reset"
                    onClicked: {
                        curtainPlay.stop();
                        win.curtainP = 0;
                    }
                }
                Item {
                    Layout.fillWidth: true
                }
            }
            TipRow {
                tip: "Where the line starts. Click the stage to set it (the red ring); the middle button puts it back. In the shell this is the theme button's place, or the middle (curtainOrigin)."
                Layout.fillWidth: true
                spacing: 8
                Button {
                    text: "Origin: middle"
                    onClicked: {
                        win.curtainOx = 0.5;
                        win.curtainOy = 0.5;
                    }
                }
                Label {
                    text: Math.round(win.curtainOx * 640) + ", " + Math.round(win.curtainOy * 360)
                    color: Theme.textFaint
                    font.family: "Audiowide"
                    font.pixelSize: 14
                }
                Item {
                    Layout.fillWidth: true
                }
            }
        },
        MockupPage {
            id: runPage

            TipRow {
                tip: "The button's right click: light <-> dark of the pair in force, through ThemeControl, the same call the shell makes."
                Layout.fillWidth: true
                spacing: 8
                Button {
                    text: "Right click"
                    onClicked: themeCtl.click()
                }
                Button {
                    text: "Read the pairs again"
                    onClicked: themeCtl.pairs.rescan()
                }
                Item {
                    Layout.fillWidth: true
                }
            }
            TipRow {
                tip: "The owner's word that the popup is on screen. Off, the one clock stops: every card holds where it is. In the shell this falls when the popup is parked or its window is hidden."
                Layout.fillWidth: true
                spacing: 8
                CheckBox {
                    text: "Motion"
                    checked: win.motionOn
                    onToggled: win.motionOn = checked
                }
                Item {
                    Layout.fillWidth: true
                }
            }
            TipGroup {
                title: "State"
                blurb: "What the popup reads."
            }
            Label {
                Layout.fillWidth: true
                wrapMode: Text.Wrap
                text: "in force: " + Theme.themeName + " " + Theme.mode + "\npairs: " + popup.names.join(", ") + "\nclock: " + (popup.clockOn ? "running" : "held")
                      + "\nhand: " + (popup.currentKey || "none") + "\nkeys armed: " + popup.keysArmed
                color: Theme.textFaint
                font.family: "Audiowide"
                font.pixelSize: 14
            }
        }
    ]

    readonly property var layoutParams: [
        {
            label: "card width",
            prop: "cardWidth",
            group: "Cards",
            blurb: "What a card is: a mini desktop, in the mode's palette on the mode's own gradient ground.",
            tip: "236 px is 16:9 at the height below: the desktop it stands for. Two cards and the gap make the popup's width.",
            val: 236,
            from: 160,
            to: 320,
            step: 1
        },
        {
            label: "card height",
            prop: "cardHeight",
            group: "Cards",
            tip: "133 px keeps 16:9. The islands, windows and lines inside are shares of this, so the mock scales with it.",
            val: 133,
            from: 90,
            to: 180,
            step: 1
        },
        {
            label: "corner radius",
            prop: "cardRadius",
            group: "Cards",
            tip: "14 is the shell's container radius, so a card has the curve of everything around it.",
            val: 14,
            from: 4,
            to: 24,
            step: 1
        },
        {
            label: "shadow reach",
            prop: "shadowWidth",
            group: "Cards",
            tip: "How far the drop shadow reaches. Cards stand proud of the surface; 6 is wider than a button's 5 because they float over it.",
            val: 6,
            from: 0,
            to: 14,
            step: 0.5
        },
        {
            label: "texture scale",
            prop: "faceScale",
            group: "Cards",
            tip: "The face is one held texture at this many times the glass: the tilt and the sway resample it, and 2 keeps 2 px lines clean through a rotation. 1 is softer, 3 costs memory.",
            val: 2,
            from: 1,
            to: 4,
            step: 0.5
        },
        {
            label: "padding",
            prop: "padding",
            group: "Layout",
            blurb: "The popup around the cards.",
            tip: "12 on every side, the shell's padding, so the space above equals the space below.",
            val: 12,
            from: 0,
            to: 24,
            step: 1
        },
        {
            label: "strand gap",
            prop: "strandGap",
            group: "Layout",
            tip: "The room between a pair's two cards, which the strands and the name stand in. 96 keeps the longest name as shown (tokyo night, 79 px in Audiowide; a name's dashes show as spaces) inside it at 12 px.",
            val: 96,
            from: 50,
            to: 180,
            step: 1
        },
        {
            label: "row gap",
            prop: "rowGap",
            group: "Layout",
            tip: "Between two pairs: the padding, as everywhere.",
            val: 12,
            from: 4,
            to: 32,
            step: 1
        },
        {
            label: "rows before it scrolls",
            prop: "maxRows",
            group: "Layout",
            tip: "How many pairs show at once. Four rows at 133 is a popup of 586 px; more pairs scroll inside it.",
            val: 4,
            from: 1,
            to: 8,
            step: 1
        },
        {
            label: "name size",
            prop: "labelSize",
            group: "Layout",
            tip: "The pair's name, body text.",
            val: 12,
            from: 9,
            to: 16,
            step: 1
        },
        {
            label: "name rise",
            prop: "labelRise",
            group: "Layout",
            tip: "How far above the strands' axis the name stands: clear of the widest wave (12) and of the thickest strand.",
            val: 34,
            from: 10,
            to: 60,
            step: 1
        }
    ]

    readonly property var floatParams: [
        {
            label: "drift min",
            prop: "moveAmpMin",
            group: "Drift",
            blurb: "Every card sways on three oscillators of its own (x, y, rotation), each rolling a new size and speed now and then. The phases are INTEGRATED: speed is speed at any age.",
            tip: "Least swing in px. The old picker's cards went 2.6 to 20 px in a full-screen widget; in a popup a card must stay well inside its 12 px of padding.",
            val: 1.2,
            from: 0,
            to: 6,
            step: 0.1
        },
        {
            label: "drift max",
            prop: "moveAmpMax",
            group: "Drift",
            tip: "Most swing in px. 3 leaves 9 px of the padding, and the lift's 5 px still fit.",
            val: 3,
            from: 0,
            to: 10,
            step: 0.1
        },
        {
            label: "drift speed min",
            prop: "moveFreqMin",
            group: "Drift",
            tip: "Slowest swing, rad/s: 0.5 is one sway in 12.5 s.",
            val: 0.5,
            from: 0.05,
            to: 3,
            step: 0.05
        },
        {
            label: "drift speed max",
            prop: "moveFreqMax",
            group: "Drift",
            tip: "Fastest swing, rad/s: 0.9 is one sway in 7 s. Balatro's cards idle about here: alive, never busy.",
            val: 0.9,
            from: 0.05,
            to: 3,
            step: 0.05
        },
        {
            label: "turn min",
            prop: "rotAmpMin",
            group: "Turn",
            blurb: "The sway's rotation, in the card's own plane.",
            tip: "Least turn in degrees, the old picker's 0.4.",
            val: 0.35,
            from: 0,
            to: 3,
            step: 0.05
        },
        {
            label: "turn max",
            prop: "rotAmpMax",
            group: "Turn",
            tip: "Most turn in degrees, the old picker's 0.9.",
            val: 0.8,
            from: 0,
            to: 3,
            step: 0.05
        },
        {
            label: "turn speed min",
            prop: "rotFreqMin",
            group: "Turn",
            tip: "Slowest turn, rad/s.",
            val: 0.4,
            from: 0.05,
            to: 3,
            step: 0.05
        },
        {
            label: "turn speed max",
            prop: "rotFreqMax",
            group: "Turn",
            tip: "Fastest turn, rad/s.",
            val: 1,
            from: 0.05,
            to: 3,
            step: 0.05
        },
        {
            label: "new targets after, min",
            prop: "retargetMin",
            group: "Rolls",
            blurb: "How often an oscillator picks a new size and speed.",
            tip: "Seconds, the old picker's 6: often enough that the sway never reads as a loop.",
            val: 6,
            from: 1,
            to: 20,
            step: 0.5
        },
        {
            label: "new targets after, max",
            prop: "retargetMax",
            group: "Rolls",
            tip: "Seconds, the old picker's 7.",
            val: 7,
            from: 1,
            to: 20,
            step: 0.5
        }
    ]

    readonly property var tiltParams: [
        {
            label: "tilt",
            prop: "tiltMax",
            group: "Tilt",
            blurb: "The card under the pointer leans towards it, on a spring. Balatro's, which the old picker never had.",
            tip: "Degrees at the card's edge. 9 reads as a card in the hand; past 15 the mock's lines start to swim.",
            val: 9,
            from: 0,
            to: 20,
            step: 0.5
        },
        {
            label: "spring",
            prop: "tiltStiffness",
            group: "Tilt",
            tip: "How hard the spring pulls: 140 reaches the pointer in about 200 ms.",
            val: 140,
            from: 20,
            to: 400,
            step: 5
        },
        {
            label: "damping",
            prop: "tiltDamping",
            group: "Tilt",
            tip: "15 at this stiffness is a little under critical: one small overshoot, then still.",
            val: 15,
            from: 4,
            to: 40,
            step: 0.5
        },
        {
            label: "perspective",
            prop: "planeDistance",
            group: "Tilt",
            tip: "The eye's distance in px: smaller is a stronger perspective. 700 on a card of 236 is a card held at reading distance.",
            val: 700,
            from: 200,
            to: 2000,
            step: 10
        },
        {
            label: "lift",
            prop: "liftScale",
            group: "Lift",
            blurb: "The hand on a card: the pointer's, or the keys'.",
            tip: "Scale of the card the hand is on: 1.045 is 5 px each way, inside the padding.",
            val: 1.045,
            from: 1,
            to: 1.12,
            step: 0.005
        },
        {
            label: "click dip",
            prop: "clickKick",
            group: "Lift",
            tip: "A push on the lift's spring when a card is clicked: negative dips it, the answer a card gives before the switch starts.",
            val: -6,
            from: -20,
            to: 20,
            step: 0.5
        }
    ]

    readonly property var dealParams: [
        {
            label: "deal time",
            prop: "dealMs",
            group: "Deal",
            blurb: "The cards land one after the other as the popup opens, like a hand being dealt.",
            tip: "How long one card takes, OutBack. 440 is about the popup's own opening; 0 turns the deal off.",
            val: 440,
            from: 0,
            to: 1000,
            step: 10
        },
        {
            label: "stagger",
            prop: "dealStaggerMs",
            group: "Deal",
            tip: "Between two cards, in reading order.",
            val: 45,
            from: 0,
            to: 150,
            step: 5
        },
        {
            label: "rise",
            prop: "dealRise",
            group: "Deal",
            tip: "How far below its place a card starts, px.",
            val: 16,
            from: 0,
            to: 40,
            step: 1
        },
        {
            label: "turn",
            prop: "dealTurn",
            group: "Deal",
            tip: "How far turned a card starts, degrees, every other one the other way.",
            val: 3.5,
            from: 0,
            to: 12,
            step: 0.5
        }
    ]

    readonly property var strandParams: [
        {
            label: "amplitude 1",
            prop: "strand1Amp",
            group: "Thick strand",
            blurb: "The widest, slowest strand. Three strands per pair, the old picker's numbers: y = sin(x f - t flow) a sin(pi u), so each pinches to nothing at both cards.",
            tip: "Px at the middle.",
            val: 12,
            from: 0,
            to: 24,
            step: 0.5
        },
        {
            label: "wave 1",
            prop: "strand1Wave",
            group: "Thick strand",
            tip: "Rad/px: 0.08 is one wave in 78 px, about one across the gap.",
            val: 0.08,
            from: 0.01,
            to: 0.4,
            step: 0.01
        },
        {
            label: "flow 1",
            prop: "strand1Flow",
            group: "Thick strand",
            tip: "Rad/s the wave travels.",
            val: 0.8,
            from: 0,
            to: 5,
            step: 0.1
        },
        {
            label: "width 1",
            prop: "strand1Width",
            group: "Thick strand",
            tip: "Px at the middle.",
            val: 8,
            from: 0.5,
            to: 16,
            step: 0.5
        },
        {
            label: "alpha 1",
            prop: "strand1Alpha",
            group: "Thick strand",
            tip: "The thick strand is the haze the two others run over.",
            val: 0.45,
            from: 0,
            to: 1,
            step: 0.05
        },
        {
            label: "amplitude 2",
            prop: "strand2Amp",
            group: "Middle strand",
            blurb: "The second strand.",
            tip: "Px at the middle.",
            val: 8,
            from: 0,
            to: 24,
            step: 0.5
        },
        {
            label: "wave 2",
            prop: "strand2Wave",
            group: "Middle strand",
            tip: "Rad/px.",
            val: 0.12,
            from: 0.01,
            to: 0.4,
            step: 0.01
        },
        {
            label: "flow 2",
            prop: "strand2Flow",
            group: "Middle strand",
            tip: "Rad/s.",
            val: 1.2,
            from: 0,
            to: 5,
            step: 0.1
        },
        {
            label: "width 2",
            prop: "strand2Width",
            group: "Middle strand",
            tip: "Px at the middle.",
            val: 5,
            from: 0.5,
            to: 16,
            step: 0.5
        },
        {
            label: "alpha 2",
            prop: "strand2Alpha",
            group: "Middle strand",
            tip: "Alpha.",
            val: 0.7,
            from: 0,
            to: 1,
            step: 0.05
        },
        {
            label: "amplitude 3",
            prop: "strand3Amp",
            group: "Fine strand",
            blurb: "The thinnest, fastest strand, on top.",
            tip: "Px at the middle.",
            val: 4,
            from: 0,
            to: 24,
            step: 0.5
        },
        {
            label: "wave 3",
            prop: "strand3Wave",
            group: "Fine strand",
            tip: "Rad/px.",
            val: 0.15,
            from: 0.01,
            to: 0.4,
            step: 0.01
        },
        {
            label: "flow 3",
            prop: "strand3Flow",
            group: "Fine strand",
            tip: "Rad/s.",
            val: 1.5,
            from: 0,
            to: 5,
            step: 0.1
        },
        {
            label: "width 3",
            prop: "strand3Width",
            group: "Fine strand",
            tip: "Px at the middle.",
            val: 3,
            from: 0.5,
            to: 16,
            step: 0.5
        },
        {
            label: "alpha 3",
            prop: "strand3Alpha",
            group: "Fine strand",
            tip: "Alpha.",
            val: 0.95,
            from: 0,
            to: 1,
            step: 0.05
        },
        {
            label: "end width",
            prop: "strandEndWidth",
            group: "Ends",
            blurb: "Where a strand meets a card.",
            tip: "A strand's width at the card, as a share of its middle: 0 comes to a point, 1 stays full.",
            val: 0.2,
            from: 0,
            to: 1,
            step: 0.05
        },
        {
            label: "tuck",
            prop: "strandTuck",
            group: "Ends",
            tip: "How far under the card a strand starts, px: a card that sways never shows the end.",
            val: 8,
            from: 0,
            to: 24,
            step: 1
        }
    ]
}
