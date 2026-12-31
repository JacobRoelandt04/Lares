pragma ComponentBehavior: Bound
import QtQuick
import Quickshell

import "modules/common/system"
import "modules/osd/data/sources"

// report_machine_probe.qml -- what the shell's live readers find on the machine they are given (LARES_SYSFS_ROOT, LARES_MACHINE_FILE).
// tools/dev/report_machines.sh starts it on a machine made from a doctor's report and judges the one line it prints: `RMP FOUND <json>`.
// Without the runner nothing is read.
Scope {
    id: root
    readonly property bool asked: !!Quickshell.env("LARES_SYSFS_ROOT")

    LazyLoader {
        id: loader
        active: root.asked
        Item {
            id: readers
            property alias battery: battery
            property alias drm: drm
            property alias light: light
            property alias keys: keys
            BatteryData { id: battery; watch: false }
            DrmWatch { id: drm; udevadm: "no-udevadm-here" }
            BacklightSource { id: light; device: PanelBacklight.device }
            KbdLightSource { id: keys }
        }
    }
    // all have looked (a battery that is not there says nothing: only that the machine was looked through, or need not be)
    readonly property var r: loader.item
    readonly property bool all: !!root.r && PanelBacklight.scanned && root.r.drm.scans > 0 && root.r.drm.connectedSince !== undefined
                                && (root.r.battery.present || !Machine.battery)
    Timer { running: root.all; interval: 600; onTriggered: root.tell() }
    Timer { running: root.asked; interval: 12000; onTriggered: root.tell() }
    Timer { running: !root.asked; interval: 0; onTriggered: Qt.quit() }

    function tell(): void {
        const r = root.r;
        r.light.refresh();
        r.keys.refresh();
        console.info("RMP FOUND " + JSON.stringify({
            battery: r.battery.present ? r.battery.path.split("/").pop() : "", percent: r.battery.percent, limit: r.battery.limitOn,
            backlight: PanelBacklight.device, driver: PanelBacklight.driver, level: r.light.device !== "" ? r.light.raw + "/" + r.light.max : "",
            keyboard: r.keys.led !== "" ? r.keys.raw + "/" + r.keys.max : "",
            connectors: r.drm.connectors.filter(c => c.status === "connected").map(c => c.name).sort(), hdmiAsleep: r.drm.hdmiAsleep, dock: r.drm.displayLinkUsb,
            processor: Machine.cpu, cards: Machine.cards.map(c => Machine.gpuAt(c.pci)), system: Machine.system, wifi: Machine.wifi ? Machine.wifi.name : ""
        }));
        Qt.quit();
    }
}
