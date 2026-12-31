pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import Quickshell.Io

import "modules/bar/system_update/components"

// machine_lacks_yay.qml -- the live update service where there is no yay, and after installing it. machine_lacks_probe.sh runs it
// with programs of its own in front; without the runner nothing starts (the service would ask the real ones). Prints `MLP ok|FAIL <check>` and `MLP RESULT PASS|FAIL`.
Scope {
    id: root
    property int step: 0
    property int fails: 0
    function check(name: string, ok: bool): void {
        if (!ok)
            root.fails++;
        console.log("MLP " + (ok ? "ok  " : "FAIL") + " " + name);
    }
    readonly property string yay: Quickshell.env("MLP_YAY") || ""
    readonly property var updates: loader.item
    LazyLoader {
        id: loader
        active: root.yay !== ""
        AvailableUpdatesService {
            cacheEnabled: false
            aurEnabled: root.step > 0
            onRefreshFinished: root.next()
            Component.onCompleted: refresh()
        }
    }
    Process {
        id: install
        command: ["cp", root.yay + "pacman", root.yay + "yay"]
        onExited: root.updates.refresh()
    }
    function next(): void {
        root.step++;
        if (root.step === 1) {
            root.check("no yay: noticed, also with the look at the AUR switched off", !root.updates.archReady);
            Qt.callLater(root.updates.refresh);
        } else if (root.step === 2) {
            root.check("no yay: noticed", !root.updates.archReady);
            root.check("Flatpak keeps updates available without yay", root.updates.hasSource && root.updates.sources.join() === "flatpak");
            install.running = true;
        } else {
            root.check("yay is there: noticed at the next look", root.updates.archReady);
            console.log("MLP RESULT " + (root.fails ? "FAIL" : "PASS"));
            Qt.quit();
        }
    }
}
