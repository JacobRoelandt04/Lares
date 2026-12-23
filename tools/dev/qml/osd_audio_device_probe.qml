pragma ComponentBehavior: Bound

import QtQuick
import Quickshell

import "modules/osd/data/sources"

// =============================================================================
// osd_audio_device_probe.qml -- the volume card of a device that has just been plugged in shows the device's real volume
// (tools/dev/osd_hide_probe.sh runs it offscreen, as its second run).
//
// AudioSource with `live: false` (the simulate*() path is the observers' own path). A node that has just appeared reads 0 until
// it is bound; its real figure lands a moment later, inside the warm-up the switch starts. The user's case (2026-12): a headset
// at 66 % showed 0 %.
//
//   SWITCH    the default sink switches to a new device reading 0: a "device" card
//   LANDING   the device's real 0.66 lands inside the warm-up: the card is said again, "device", 0.66
//   QUIET     past the warm-up a change is an ordinary external one again
//
// Prints `OAD ok|FAIL <check>` and `OAD RESULT PASS|FAIL (n/n checks)`.
// =============================================================================
ShellRoot {
    id: root

    property int fails: 0
    property int checks: 0
    property var reqs: []
    function check(name: string, ok: bool, detail: string): void {
        root.checks++;
        if (!ok)
            root.fails++;
        console.log("OAD " + (ok ? "ok  " : "FAIL") + " " + name + (ok ? "" : "  [" + detail + "]"));
    }
    function last(): var {
        return root.reqs.length > 0 ? root.reqs[root.reqs.length - 1] : null;
    }
    function said(r: var): string {
        return r ? JSON.stringify({ event: r.event, value: r.value, name: r.device ? r.device.name : "" }) : "none";
    }

    AudioSource {
        id: src
        live: false
        warmupMs: 600
        onRequest: req => root.reqs = root.reqs.concat([req])
    }

    property int stage: 0
    property int n0: 0
    Timer {
        id: tick
        interval: 50
        repeat: true
        running: true
        property real t0: Date.now()
        onTriggered: {
            const el = Date.now() - tick.t0;
            if (root.stage === 0) {
                src.simulateReady(0.4, false, "Speakers", "speaker", 0.5, false);
                root.stage = 1;
            } else if (root.stage === 1 && el > 900) {
                // past the start-up warm-up: the headset is plugged in, its node not bound yet (volume 0)
                root.n0 = root.reqs.length;
                src.simulateSink("headphones", "Headset", 0, false);
                const r = root.last();
                root.check("a switch to a new device says a device card", root.reqs.length === root.n0 + 1 && r.event === "device" && r.device.name === "Headset", root.said(r));
                root.stage = 2;
            } else if (root.stage === 2 && el > 1000) {
                // its params land: 66 %
                src.simulateOut(0.66, false);
                const r = root.last();
                root.check("the device's real volume landing inside the warm-up says the card again with it", root.reqs.length === root.n0 + 2 && r.event === "device" && Math.abs(r.value - 0.66) < 0.001, root.said(r) + " n=" + (root.reqs.length - root.n0));
                root.stage = 3;
            } else if (root.stage === 3 && el > 1100) {
                // the same figure again (a second param event) says nothing
                src.simulateOut(0.66, false);
                root.check("the same figure again says nothing", root.reqs.length === root.n0 + 2, "n=" + (root.reqs.length - root.n0));
                root.stage = 4;
            } else if (root.stage === 4 && el > 1900) {
                // past the warm-up: an app moves the volume, an ordinary external card
                src.simulateOut(0.5, false);
                const r = root.last();
                root.check("past the warm-up a change is an ordinary external one", root.reqs.length === root.n0 + 3 && r.event === "external" && Math.abs(r.value - 0.5) < 0.001, root.said(r));
                root.stage = 5;
                tick.stop();
                console.log("OAD RESULT " + (root.fails === 0 ? "PASS" : "FAIL") + " (" + (root.checks - root.fails) + "/" + root.checks + " checks)");
                quitT.start();
            }
        }
    }
    Timer {
        id: quitT
        interval: 0
        onTriggered: Qt.quit()
    }
}
