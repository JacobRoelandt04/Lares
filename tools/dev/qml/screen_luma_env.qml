pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland

import "modules/common/system"

// =============================================================================
// screen_luma_env.qml -- ScreenLuma on a REAL compositor (lock_env's nested Hyprland; tools/dev/screen_luma_env_probe.sh): a full-screen
// PanelWindow on the first output draws its left half white and its right half black, and a ScreenLuma in it (told the output is a
// panel: lock_env's are HEADLESS-*) samples it. The mean linear luminance must read ~0.5 (the copy is of the whole output, the window
// included). Then the cost: the process's CPU over PHASE_S seconds without sampling, and over PHASE_S seconds sampling every 5 s.
// Prints `LUMAENV <check> ok|FAIL <detail>`, `LUMAENV cost ...` and one `SCREEN_LUMA_ENV RESULT PASS|FAIL` line.
// =============================================================================
ShellRoot {
    id: root

    property int fails: 0
    readonly property int phaseMs: (parseInt(Quickshell.env("PHASE_S")) || 60) * 1000
    property string phase: "settle"
    property var samples: []
    property real cpuIdle: -1

    function check(name: string, ok: bool, detail: var): void {
        if (!ok)
            root.fails++;
        console.log("LUMAENV " + name + " " + (ok ? "ok" : "FAIL") + (detail !== undefined ? " " + JSON.stringify(detail) : ""));
    }
    function cpuMs(): real {
        stat.reload();
        const f = stat.text().split(") ")[1].split(" ");
        // after the comm: field 3 is index 0, so utime (14) is 11 and stime (15) is 12; clock ticks of 10 ms
        return (parseInt(f[11]) + parseInt(f[12])) * 10;
    }
    FileView {
        id: stat
        path: "/proc/self/stat"
        blockAllReads: true
    }

    PanelWindow {
        id: win
        screen: Quickshell.screens[0]
        anchors {
            top: true
            bottom: true
            left: true
            right: true
        }
        exclusionMode: ExclusionMode.Ignore
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.namespace: "lumaenv"
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
        color: "black"
        mask: Region {}

        Rectangle {
            width: win.width / 2
            height: win.height
            color: "white"
        }
        ScreenLuma {
            id: luma
            anchors.fill: parent
            output: win.screen
            outputName: "eDP-1"
            intervalMs: 5000
            wanted: root.phase === "first" || root.phase === "sampling"
            onSampled: v => {
                root.samples.push({ at: Date.now(), luma: v });
                if (root.phase === "first") {
                    root.check("luma: half white, half black reads 0.5 on a real output", Math.abs(v - 0.5) < 0.04, { luma: v });
                    root.phase = "idle";
                    root._t0 = root.cpuMs();
                    phaseTimer.start();
                }
            }
        }
    }
    property real _t0: 0
    Timer {
        id: phaseTimer
        interval: root.phaseMs
        onTriggered: {
            const now = root.cpuMs();
            if (root.phase === "idle") {
                root.cpuIdle = now - root._t0;
                root.samples = [];
                root.phase = "sampling";
                root._t0 = now;
                phaseTimer.start();
                return;
            }
            const busy = now - root._t0;
            const s = root.phaseMs / 1000;
            console.log("LUMAENV cost " + JSON.stringify({ seconds: s, idleCpuMs: root.cpuIdle, samplingCpuMs: busy, samples: root.samples.length,
                perSampleMs: root.samples.length > 0 ? Math.round((busy - root.cpuIdle) / root.samples.length * 10) / 10 : null,
                pctOfCoreAt5s: Math.round((busy - root.cpuIdle) / root.phaseMs * 1000) / 10 }));
            root.check("sampling: one still every 5 s", root.samples.length >= Math.floor(s / 5) - 1, { samples: root.samples.length });
            root.check("sampling: every still reads the same picture", root.samples.every(x => Math.abs(x.luma - 0.5) < 0.04), root.samples.map(x => Math.round(x.luma * 1000) / 1000));
            console.log("SCREEN_LUMA_ENV RESULT " + (root.fails === 0 ? "PASS" : "FAIL (" + root.fails + " checks)"));
            Qt.callLater(Qt.quit);
        }
    }
    Timer {
        interval: 3000
        running: true
        onTriggered: root.phase = "first"
    }
    Timer {
        interval: 20000
        running: true
        onTriggered: if (root.phase === "first") {
            root.check("luma: a first still within 17 s", false, {});
            console.log("SCREEN_LUMA_ENV RESULT FAIL (no still)");
            Qt.quit();
        }
    }
}
