pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io
import "modules/common/system"

// =============================================================================
// BatteryData on made-up machines: a battery under any name and in either unit, two packs, a mouse's battery, no battery, a pack slid in
// while the shell runs, a pack that stops answering, a charge limit, its own beat. The trees are the runner's ($BRP_DIR/<machine>/sys:
// tools/dev/battery_reader_probe.sh). One `BATREAD <id>: ok|FAIL` line per check, then `BATREAD RESULT PASS|FAIL`.
// =============================================================================
ShellRoot {
    id: root

    readonly property string dir: Quickshell.env("BRP_DIR") || "/nonexistent"
    property var fails: []
    property int checks: 0
    function check(id: string, ok: bool, detail: string): void {
        root.checks++;
        console.log("BATREAD " + id + ": " + (ok ? "ok" : "FAIL") + "  " + detail);
        if (!ok)
            root.fails.push(id);
    }
    function near(a: real, b: real): bool { return Math.abs(a - b) < 0.01 * Math.max(1, Math.abs(b)); }

    component Rig: BatteryData {
        id: m
        required property string name
        property var events: []
        property var plugs: []
        property int readings: 0
        live: root.dir !== "/nonexistent"
        watch: false
        sysRoot: root.dir + "/" + m.name + "/sys"
        onBatteryEvent: kind => m.events.push(kind)
        onAcSwitched: on => m.plugs.push(on)
        onReading: m.readings++
    }
    Rig { id: energy; name: "energy" }                              // BAT0 and ENERGY_*, as an ASUS or a ThinkPad has
    Rig { id: charge; name: "charge" }                              // BATT and CHARGE_*, CURRENT_*
    Rig { id: signed; name: "signed" }                              // macsmc-battery: a negative current while it drains, no voltage by design
    Rig { id: two; name: "two" }                                    // BAT0 rests, BAT1 drains; an empty bay beside them
    Rig { id: mouse; name: "mouse"; watch: true; udevadm: root.dir + "/udevadm-no" }     // a desktop with a wireless mouse
    Rig { id: none; name: "none" }                                  // a desktop
    Rig { id: told; name: "energy"; expected: false }               // the machine file says: none
    Rig { id: limit; name: "limit" }                                // held at a limit of 80
    Rig { id: beat; name: "beat"; beatMs: 200; lowAt: 20 }          // its own beat
    Rig { id: paced; name: "energy"; paced: true; beatMs: 200 }     // somebody else's
    Rig { id: bay; name: "bay"; watch: true; udevadm: root.dir + "/udevadm"; eventGapMs: 300; beatMs: 600000 }

    function put(path: string, text: string): void { writer.createObject(root, { path: root.dir + "/" + path }).setText(text); }
    Component {
        id: writer
        FileView { blockWrites: true; atomicWrites: false; printErrors: true; preload: false }
    }

    property int at: 0
    readonly property var steps: [
        () => {
            const e = energy;
            root.check("energy", e.present && e.percent === 50 && e.status === "Discharging" && root.near(e.estimatedTimeSec, 3 * 3600) && root.near(e.powerNowW, 10) && e.ac === false && !e.plugged,
                       [e.percent, e.status, e.estimatedTimeSec, e.powerNowW, e.ac].join(" "));
            const c = charge;
            root.check("any-name-any-unit", c.present && c.percent === 40 && root.near(c.powerNowW, 11.4) && root.near(c.estimatedTimeSec, 2 * 3600) && root.near(c.figures.conditionPct, 90.9),
                       [c.path.split("/").pop(), c.percent, c.powerNowW, c.estimatedTimeSec, c.present ? c.figures.conditionPct : ""].join(" "));
            const s = signed;
            root.check("signed-flow", s.present && root.near(s.powerNowW, 6) && s.figures.signedW < 0 && root.near(s.estimatedTimeSec, 8 * 3600), [s.path.split("/").pop(), s.powerNowW, s.estimatedTimeSec].join(" "));
            const t = two;
            root.check("two-packs", t.present && t.percent === 65 && t.status === "Discharging" && root.near(t.powerNowW, 13) && root.near(t.estimatedTimeSec, 4 * 3600), [t.percent, t.status, t.powerNowW, t.estimatedTimeSec].join(" "));
            root.check("a-mouse-is-no-battery", !mouse.present && mouse.scans >= 1 && mouse.percent === 0 && mouse.status === "" && !mouse.isFull && mouse.readings === 0, [mouse.present, mouse.scans, mouse.readings].join(" "));
            root.check("no-battery-no-monitor", !mouse.watching && !none.watching && !none.present && none.scans >= 1 && none.readings === 0, [mouse.watching, none.present, none.scans].join(" "));
            root.check("the-machine-file-says-none", told.scans === 0 && !told.present, [told.scans, told.present].join(" "));
            told.expected = true;
            const l = limit;
            root.check("limit", l.present && l.limitOn && l.targetPercent === 80 && l.lowLine === 12 && l.isFull && l.plugged, [l.targetPercent, l.lowLine, l.isFull, l.plugged].join(" "));
            root.check("paced-reads-nothing-by-itself", paced.readings === 0 && !paced.present, String(paced.readings));
            root.check("paced-reads-when-asked", paced.read() && paced.readings === 1 && paced.percent === 50, [paced.readings, paced.percent].join(" "));
            root.check("own-beat", beat.readings >= 3 && beat.percent === 21 && beat.events.length === 0, [beat.readings, beat.percent].join(" "));
            root.put("beat/sys/class/power_supply/BAT0/uevent", "POWER_SUPPLY_STATUS=Discharging\nPOWER_SUPPLY_CAPACITY=20\nPOWER_SUPPLY_ENERGY_FULL=50000000\nPOWER_SUPPLY_ENERGY_NOW=10000000\nPOWER_SUPPLY_POWER_NOW=10000000\n");
            root.check("bay-empty", bay.present && bay.percent === 30 && bay.scans === 1 && bay.watching, [bay.percent, bay.scans, bay.watching].join(" "));
            Quickshell.execDetached(["sh", root.dir + "/slide-in"]);
        },
        () => {
            root.check("... and-then-one", told.scans === 1 && told.percent === 50, [told.scans, told.percent].join(" "));
            root.check("low-once", beat.percent === 20 && beat.events.join() === "low" && beat.lowLine === 20, [beat.percent, beat.events.join(), beat.lowLine].join(" "));
            root.put("beat/sys/class/power_supply/AC/online", "1\n");
            root.put("beat/sys/class/power_supply/BAT0/uevent", "POWER_SUPPLY_STATUS=Charging\nPOWER_SUPPLY_CAPACITY=20\nPOWER_SUPPLY_ENERGY_FULL=50000000\nPOWER_SUPPLY_ENERGY_NOW=10000000\nPOWER_SUPPLY_POWER_NOW=40000000\n");
            root.check("a-second-pack-slid-in", bay.scans === 2 && bay.percent === 60, [bay.scans, bay.percent].join(" "));
        },
        () => {
            root.check("plugged-in", beat.events.join() === "low,chargeStart" && beat.plugs.join() === "true" && beat.plugged && root.near(beat.estimatedTimeSec, 3600), [beat.events.join(), beat.plugs.join(), beat.estimatedTimeSec].join(" "));
            root.kept = beat.readings;
            Quickshell.execDetached(["rm", root.dir + "/beat/sys/class/power_supply/BAT0/uevent"]);
        },
        () => {
            root.check("a-pack-that-stops-answering-goes", !beat.present && beat.status === "" && beat.readings - root.kept <= 2, [beat.present, beat.readings - root.kept].join(" "));
            console.log("BATREAD checks=" + root.checks + " fails=" + root.fails.length);
            console.log("BATREAD RESULT " + (root.fails.length === 0 ? "PASS" : "FAIL " + root.fails.join(" ")));
            Qt.quit();
        }
    ]
    property int kept: 0
    Timer {
        interval: 1400
        repeat: true
        running: energy.live
        onTriggered: root.steps[root.at++]()
    }
}
