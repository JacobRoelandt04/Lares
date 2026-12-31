pragma ComponentBehavior: Bound

import QtQuick
import Quickshell

import "DrmRules.js" as Drm


// =============================================================================
// ScreenLuma.qml -- how bright is what the INTERNAL panel shows: the mean linear luminance (0 black .. 1 white) of one still of it,
// taken every `intervalMs` while `wanted`. ltop's total power reads it (LtopPower: an OLED's draw follows the light it emits).
//
// WHERE. One per ShellScreen, a child of the bar's PanelWindow (a ScreencopyView in a plain Window never gets a recording context), filling it. Only a screen whose output is a laptop panel (eDP / LVDS / DSI) ever samples; a desktop has none.
//
// HOW, per sample (SleepCapture's path): a FRESH ScreencopyView (`live: false`, one frame; a used one already `hasContent`) behind a
// Loader, asked for a frame and polled until it has one; copied through a ShaderEffectSource made at 128 x 72 (the screen drawn into a
// tiny texture: ~9 000 point samples, mipmapped) and judged by PictureProbe at 32 x 18 (each sample a mip average of 4 x 4 of them),
// whose `luma` is the answer. Then the Loader lets go of all of it: between samples nothing exists. A sample that does not land in
// `timeoutMs` (a window frozen under a fullscreen window draws no grab) is dropped and the next is tried at the next interval.
// "unknown" answers nothing; "empty" is a black screen, luma 0, a real answer.
//
//   output        the screen to capture (the PanelWindow's `screen`)       outputName  its name ("eDP-1")
//   wanted        sample now and then (the host says when: ltop asks, the session is not locked, the window is not frozen)
//   intervalMs    between samples (>= 5000)
//   luma / lumaAt the last answer and its wall time (NaN / 0 before one)
//   sampled(luma) each answer
// =============================================================================
Item {
    id: root

    property var output: null
    property string outputName: ""
    property bool wanted: false
    property int intervalMs: 20000
    property int timeoutMs: 3000

    readonly property bool internal: Drm.isPanel(root.outputName, "")
    readonly property real luma: root._luma

    signal sampled(real luma)

    property real _luma: NaN
    property real _lumaAt: 0
    property int _gen: 0
    property int _tries: 0
    readonly property bool _active: root.wanted && root.internal && !!root.output

    Component.onCompleted: if (root._active) pace.start()
    on_ActiveChanged: {
        if (root._active)
            pace.start();
        else
            root._end();
    }

    Timer {
        id: pace
        interval: Math.max(5000, root.intervalMs)
        repeat: true
        triggeredOnStart: true
        running: false
        onTriggered: root._begin()
    }
    function _begin(): void {
        if (!root._active || cap.active)
            return;
        root._gen++;
        root._tries = 0;
        cap.active = true;
        watchdog.restart();
        poll.start();
    }
    function _end(): void {
        pace.stop();
        poll.stop();
        watchdog.stop();
        cap.active = false;
    }
    Timer {
        id: poll
        interval: 50
        repeat: true
        onTriggered: {
            const c = cap.item as ScreenLumaShot;
            if (!c)
                return;
            if (root._tries === 0)
                c.capture();
            root._tries++;
            if (!c.hasContent)
                return;
            poll.stop();
            c.judge();
        }
    }
    Timer {
        id: watchdog
        interval: root.timeoutMs
        onTriggered: {
            poll.stop();
            cap.active = false;
        }
    }
    Connections {
        target: cap.item
        ignoreUnknownSignals: true
        function onJudged(verdict: string, luma: real) {
            watchdog.stop();
            cap.active = false;
            if (verdict === "unknown" || isNaN(luma))
                return;
            root._luma = Math.max(0, Math.min(1, luma));
            root._lumaAt = Date.now();
            root.sampled(root._luma);
        }
    }
    Loader {
        id: cap
        anchors.fill: parent
        active: false
        sourceComponent: root._gen % 2 === 1 ? shotOdd : shotEven
    }
    // two equal components: switching between them builds a fresh view for every sample
    Component {
        id: shotOdd
        ScreenLumaShot {
            output: root.output
            file: root._file
        }
    }
    Component {
        id: shotEven
        ScreenLumaShot {
            output: root.output
            file: root._file
        }
    }
    readonly property string _file: (Quickshell.env("XDG_RUNTIME_DIR") || "/tmp") + "/lares-screen-luma-" + root.outputName + ".xpm"
}
