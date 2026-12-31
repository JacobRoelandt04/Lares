pragma ComponentBehavior: Bound

import QtQuick
import "SysfsParse.js" as S
import "../../common/system"

// =============================================================================
// GraphicsFiles.qml -- what a machine's one graphics chip is doing, from its driver's own files: no helper, no program that has to be there.
//
//   pci            its address on the bus ("0000:03:00.0"); "" reads nothing
//   active         somebody is looking: false reads nothing and forgets the reading
//   poll()         read it now (the service's beat)
//   reading        { util, tempC, watts, vramUsedMB, vramTotalMB }, null for what the driver does not tell | null: nothing to tell at all
//
// WHO TELLS WHAT. amdgpu: the busy share itself, the memory of a card, temperature and power from its hwmon. xe and i915: only how long the chip
// has slept since the start, so a busy share is the difference of two readings and the first one has none (asked again after 250 ms). NVIDIA's
// driver has no such files: NvidiaSmi asks for those. The numbers of its hwmon and its DRM card are another at every start: one listing finds
// them, the first time somebody looks.
// =============================================================================
SysfsFiles {
    id: root

    property string pci: ""
    property bool active: false
    readonly property var reading: root._reading

    readonly property string _dir: root.pci !== "" ? SysRoot.sys + "/bus/pci/devices/" + root.pci : ""
    property var _files: null             // { hwmon, slept }, "" for one that is not there; null until the listing has answered
    property var _reading: null
    property var _prev: null              // { ms, at }: the last count of the time asleep

    onActiveChanged: {
        root._prev = null;
        if (root.active)
            root.poll();
        else
            root._reading = null;
    }
    on_DirChanged: {
        root._files = null;
        root._prev = null;
        root.poll();
    }

    function poll(): void {
        if (!root.active || root._dir === "")
            return;
        if (root._files === null) {
            if (!lane.busy)
                lane.run(["sh", "-c", 'for f in "$0"/hwmon/hwmon*/name "$0"/tile0/gt0/gtidle/idle_residency_ms "$0"/drm/card*/gt/gt0/rc6_residency_ms; do [ -r "$f" ] && echo "$f"; done; :', root._dir], res => {
                    const found = res.out.split("\n");
                    root._files = { hwmon: (found.find(f => f.endsWith("/name")) || "").replace(/\/name$/, ""), slept: found.find(f => f.endsWith("_residency_ms")) || "" };
                    root.poll();
                });
            return;
        }
        const num = f => S.toInt(root.read(f), null);
        const scaled = (n, by) => n === null ? null : Math.round(n / by * 10) / 10;
        const hw = root._files.hwmon, mw = hw === "" ? null : (num(hw + "/power1_average") ?? num(hw + "/power1_input"));
        const r = {
            util: num(root._dir + "/gpu_busy_percent") ?? root._awake(),
            tempC: hw === "" ? null : scaled(num(hw + "/temp1_input"), 1000),
            watts: scaled(mw, 1000000),
            vramUsedMB: scaled(num(root._dir + "/mem_info_vram_used"), 1048576),
            vramTotalMB: scaled(num(root._dir + "/mem_info_vram_total"), 1048576)
        };
        root._reading = Object.values(r).some(v => v !== null) ? r : null;
    }

    // the share of the time since the last reading it did not sleep, in percent
    function _awake(): var {
        const ms = root._files.slept === "" ? null : S.toInt(root.read(root._files.slept), null);
        if (ms === null)
            return null;
        const now = Date.now(), was = root._prev;
        root._prev = { ms: ms, at: now };
        if (was === null) {
            again.restart();
            return null;
        }
        const busy = S.rc6Busy(was.ms, ms, now - was.at);
        return busy === null ? null : Math.round(busy * 100);
    }

    ProcLane { id: lane; timeoutMs: 5000 }
    Timer { id: again; interval: 250; onTriggered: root.poll() }
}
