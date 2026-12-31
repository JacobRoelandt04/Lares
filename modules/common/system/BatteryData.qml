pragma ComponentBehavior: Bound

import QtQuick

import "PowerMath.js" as Pm

// =============================================================================
// BatteryData.qml -- the machine's battery, and the shell's ONE reader of it (ShellServices.battery): the bar, the low-battery warnings, the
// OSD's card, the lock's band, the idle rules and silicon are all handed this. Two would ask the firmware twice.
//
//   present                   there is a battery with something to say; false on a desktop, and every member below is then at rest
//   percent                   0..100
//   status                    the kernel's word ("Charging", "Discharging", "Full", "Not charging", "Unknown"), "" with none
//   isCharging / isDischarging
//   isFull                    "Full", 100 and not discharging, or AT ITS TARGET: plugged in and held at the charge limit
//   chargeStalled             the kernel says Charging and nothing reaches the pack (PowerMath `stalled`)
//   plugged                   on the mains
//   powerNowW                 the flow's size, watts, positive
//   estimatedTimeSec          to full while charging, left while discharging (PowerMath's average), -1 with no estimate
//   limitOn, targetPercent    a charge limit is set, and the charge the pack stops at: the limit, else 100. A reader that draws a level
//                             or holds a line takes it from here, so everything is scaled the way the bar's track is
//   lowLine                   the charge that counts as low: `lowAt` percent OF THE TARGET (12 for 15 at a limit of 80)
//   signal batteryEvent(kind) chargeStart | chargeStop | chargeDone | full | low (PowerMath.step), after the members hold the reading it came with
//   signal acSwitched(on)     the plug moved (the first reading is no news)
//   signal reading            after every reading, equal ones too, and after its events: what wants EVERY reading listens to this
//   path, sample, figures, ac, limitPct    the same reading as PowerMath has it (silicon's facts are built from them)
//
// ANY BATTERY. /sys/class/power_supply is looked through (`_scan`, one sh): every supply of type Battery is the machine's, whatever its name
// (BAT0, BATT, CMB0, macsmc-battery), except one that says it belongs to a DEVICE (a wireless mouse). Two packs are read as one
// (PowerMath.combine). The mains is any supply that is not a battery and says it is online. Looked for at the start, again when udev
// says a supply came or went, and twice more while there is none (a driver that loads late). A machine without a battery (`expected`, the
// machine file's word) is not looked through at all.
//
// THE FIRMWARE ANSWERS, SO IT IS ASKED RARELY. A battery's `uevent` is an ACPI call into the embedded controller (~3 ms; a laptop's controller
// has wedged under a program that asked once a second). It is read every `beatMs`, and once when udev says the mains or the pack
// changed (PowerEventWatcher), at most one of those per `eventGapMs`: an event inside the gap is answered when it ends, so a burst is one read
// and a chatty driver is no 1 Hz poll. `paced`: somebody else's beat asks instead, by `read()` -- silicon's, whose popup shows
// the watts live and reads them with its other figures. No battery: no beat, no monitor, nothing.
// A pack that does not answer keeps its last reading for `_missesMax` tries, then it is gone.
//
// `live: false` reads nothing: a mock hands its readings in by `take()`, or by `publish()` when it has done the maths itself.
// =============================================================================
Item {
    id: root

    property bool live: true
    property bool paced: false
    property int beatMs: 6000
    // The charge that counts as low, of the target (silicon.jsonc battery.lowAt).
    property int lowAt: 15
    // How long "Charging" with nothing flowing lasts before it is called stalled; null is PowerMath's own.
    property var stallMs: null
    property string sysRoot: SysRoot.sys
    // false: this machine has none (Machine). Not known yet is true.
    property bool expected: Machine.battery
    // The udev monitor (false: the beat alone).
    property bool watch: true
    property string udevadm: "udevadm"
    property int eventGapMs: 1500

    // ---- the reading ----
    readonly property var sample: root._r.sample
    readonly property var figures: root._r.figures
    readonly property var ac: root._r.ac
    readonly property var limitPct: root._r.limitPct
    readonly property string path: root._packs.length > 0 ? root._packs[0] : ""

    // (each from the one record: through `sample`, `figures` or `present` a member could meet half of a new reading)
    readonly property bool present: root._r.sample !== null
    readonly property int percent: Math.round(root._r.sample?.pct ?? 0)
    readonly property string status: root._r.sample?.status ?? ""
    readonly property bool isCharging: root.status === "Charging"
    readonly property bool isDischarging: root.status === "Discharging"
    readonly property bool atTarget: root._r.figures?.atTarget === true
    readonly property bool isFull: root.status === "Full" || (root.percent >= 100 && !root.isDischarging) || root.atTarget
    readonly property bool chargeStalled: root._r.figures?.stalled === true
    readonly property bool plugged: root.present && (typeof root.ac === "boolean" ? root.ac : root.isCharging || root.status === "Full")
    readonly property real powerNowW: root._r.sample?.powerNowW ?? 0
    readonly property real estimatedTimeSec: {
        const m = root.isCharging ? root._r.figures?.minutesToFull : root.isDischarging ? root._r.figures?.minutesLeft : null;
        return m > 0 ? m * 60 : -1;
    }
    readonly property bool limitOn: root.present && root.limitPct > 0 && root.limitPct < 100
    readonly property int targetPercent: root.limitOn ? root.limitPct : 100
    readonly property int lowLine: Pm.lowLine({ limitPct: root.targetPercent, lowChargeThreshold: root.lowAt })

    signal batteryEvent(string kind)
    signal acSwitched(bool on)
    signal reading

    // for the probes: how often the machine was looked through, whether the monitor is up, how many readings its events asked for
    readonly property int scans: root._scans
    readonly property bool watching: watcher.watching
    readonly property int eventReads: root._eventReads

    // Read the battery now. -> whether a reading came of it (none: no battery, or it did not answer; before the machine has been
    // looked through the reading follows by itself).
    function read(): bool {
        if (!root.live)
            return false;
        if (!root._scanned) {
            root._asked = true;
            return false;
        }
        if (root._packs.length === 0)
            return false;
        const samples = root._packs.map(d => Pm.parseUevent(files.read(d + "/uevent"))).filter(s => s !== null);
        if (samples.length === 0) {
            if (++root._misses === root._missesMax)
                root.take(null, root._mains(), null);
            return false;
        }
        root._misses = 0;
        let limit = null;
        for (const d of root._packs) {
            const n = parseInt(files.read(d + "/charge_control_end_threshold"), 10);
            if (!isNaN(n))
                limit = limit === null ? n : Math.max(limit, n);
        }
        root.take(Pm.combine(samples), root._mains(), limit);
        return true;
    }

    // One reading (PowerMath's sample, null for none; the mains: true, false or null; the limit or null), with its maths.
    function take(sample: var, ac: var, limitPct: var): void {
        if (sample === null) {
            root.publish(null, null, ac, null, []);
            return;
        }
        const opts = { limitPct: limitPct !== null ? limitPct : 100, stallMs: root.stallMs, lowChargeThreshold: root.lowAt };
        const r = Pm.step(root._maths, { status: sample.status, pct: sample.pct, ac: ac, powerNowW: sample.powerNowW }, Date.now(), opts);
        root.publish(sample, Pm.figures(root._maths, sample, opts), ac, limitPct, r.events);
        if (r.acChanged !== null)
            root.acSwitched(r.acChanged);
    }

    // The one writer: every member from one record, then what happened, then the word that a reading is there.
    function publish(sample: var, figures: var, ac: var, limitPct: var, events: var): void {
        root._r = { sample: sample, figures: figures, ac: ac, limitPct: limitPct };
        for (const k of events)
            root.batteryEvent(k);
        root.reading();
    }

    // ---- Private ----------------------------------------------------------
    property var _r: ({ sample: null, figures: null, ac: null, limitPct: null })
    readonly property var _maths: Pm.newState()
    property var _packs: []
    property var _supplies: []
    property bool _scanned: false
    property bool _asked: false
    property int _scans: 0
    property int _misses: 0
    readonly property int _missesMax: 3
    property int _eventReads: 0
    property double _eventReadAt: 0

    SysfsFiles { id: files }

    // true when any supply that is no battery is online, false when none is, null when the machine names none.
    function _mains(): var {
        let on = null;
        for (const d of root._supplies) {
            const n = parseInt(files.read(d + "/online"), 10);
            if (!isNaN(n))
                on = on === true || n > 0;
        }
        return on;
    }

    ProcLane { id: lane; timeoutMs: 5000 }
    function _scan(): void {
        lane.run(["sh", "-c", "for d in \"$1\"/class/power_supply/*; do\n"
            + "  t=; s=\n"
            + "  [ -r \"$d/type\" ] && read -r t < \"$d/type\"\n"
            + "  [ -r \"$d/scope\" ] && read -r s < \"$d/scope\"\n"
            + "  [ -z \"$t\" ] || [ \"$s\" = Device ] || echo \"$t $d\"\n"
            + "done", "battery-scan", root.sysRoot], res => root._found(res.out));
    }
    function _found(out: string): void {
        const packs = [], supplies = [];
        for (const line of out.split("\n")) {
            const at = line.indexOf(" ");
            if (at > 0)
                (line.substring(0, at) === "Battery" ? packs : supplies).push(line.substring(at + 1));
        }
        const first = !root._scanned, had = root._packs.length > 0;
        root._scans++;
        root._scanned = true;
        root._packs = packs;
        root._supplies = supplies;
        if (packs.length > 0) {
            // (paced, and not asked yet: the beat that paces it asks when it starts)
            if (!first || !root.paced || root._asked)
                root.read();
        } else if (had) {
            root.take(null, root._mains(), null);
        } else if (root._scans < 3) {
            late.interval = root._scans === 1 ? 5000 : 30000;
            late.restart();
        }
    }
    Timer { id: late; onTriggered: if (root.expected) root._scan() }

    // (the handler runs for the first value too, before the completion)
    property bool _up: false
    onExpectedChanged: if (root._up && root.live && root.expected) root._scan()
    Component.onCompleted: {
        root._up = true;
        if (root.live && root.expected)
            root._scan();
    }

    Timer {
        interval: root.beatMs
        repeat: true
        running: root.live && !root.paced && root._packs.length > 0
        onTriggered: root.read()
    }
    Connections {
        target: root.live && !root.paced ? Sleep.watcher : null
        function onResumed(): void { root.read(); }
    }

    PowerEventWatcher {
        id: watcher
        enabled: root.live && root.watch && root._packs.length > 0
        udevadm: root.udevadm
        onChanged: set => {
            if (set) {
                root._scan();
                return;
            }
            const wait = root._eventReadAt + root.eventGapMs - Date.now();
            if (wait > 0) {
                trail.interval = Math.max(1, Math.ceil(wait));
                trail.restart();
            } else {
                root._eventRead();
            }
        }
    }
    function _eventRead(): void {
        root._eventReadAt = Date.now();
        root._eventReads++;
        root.read();
    }
    Timer { id: trail; onTriggered: root._eventRead() }
}
