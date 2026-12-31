pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io
import "modules/common/system"
import "modules/shell"

// tools/dev/qml/machine_check_probe.qml -- MachineCheck, the shell's look at the machine as it starts, with the real `lares doctor --json` on made-up
// machines (MCP_DIR/<name>, `now` is the one it runs on; tools/dev/machine_check_probe.sh makes them and runs this). Every "start" is a MachineCheck of
// its own. Bare it quits. Prints MCP lines and "MCP RESULT PASS|FAIL".
Scope {
    id: root
    readonly property string dir: Quickshell.env("MCP_DIR") || ""
    property int fails: 0
    property int checks: 0
    function check(name: string, ok: bool, detail: string): void {
        root.checks++;
        if (!ok)
            root.fails++;
        console.log("MCP " + (ok ? "ok  " : "FAIL") + " " + name + (ok ? "" : "  [" + detail + "]"));
    }

    property var told: []
    QtObject {
        id: teller
        function notify(key: string, spec: var): void { root.told = root.told.concat([{ key: key, title: spec.title, body: spec.body }]); }
    }
    SysfsFiles { id: files }
    function kept(): var {
        const t = files.read(root.dir + "/state/lares/machine.json");
        return t === "" ? null : JSON.parse(t);
    }
    // the machine becomes another one
    Process { id: change }
    function become(what: string): void {
        change.command = ["ln", "-sfn", what, root.dir + "/now"];
        change.running = true;
    }

    MachineCheck { inSight: true; notifier: teller; command: ["sh", "-c", 'echo looked > "$1"', "sh", root.dir + "/mock"] }
    Component {
        id: shellStart
        MachineCheck { live: true; notifier: teller }
    }
    Item { id: stage }
    property var shell: null
    function start(props: var): void {
        if (root.shell)
            root.shell.destroy();
        root.shell = shellStart.createObject(stage, props);
    }
    readonly property string answers: "What works now: lares doctor"

    Component.onCompleted: {
        if (root.dir === "") {
            bare.start();
            return;
        }
        root.check("with no file Machine says no to nothing", !Machine.known && Machine.battery && Machine.panel && Machine.can("silicon.battery") && Machine.gpuAt("0000:03:00.0") === "", "");
        root.start({});
        poll.start();
    }
    Timer { id: bare; interval: 0; onTriggered: Qt.quit() }

    property int step: 0
    property int waited: 0
    // true once `ok`, and not before `least` ms: what must not happen is given that long. What never comes is the end of the run.
    function wait(ok: bool, name: string, detail: string, least: int): bool {
        root.waited += poll.interval;
        if (ok && root.waited >= least) {
            root.waited = 0;
            return true;
        }
        if (!ok && root.waited >= 8000) {
            root.check(name, false, "never: " + detail);
            root.end();
        }
        return false;
    }
    function end(): void {
        console.log("MCP RESULT " + (root.fails === 0 ? "PASS" : "FAIL") + " (" + (root.checks - root.fails) + "/" + root.checks + ")");
        poll.stop();
        Qt.quit();
    }
    function next(): void {
        const now = JSON.stringify(root.told);
        switch (root.step) {
        case 0:
            if (!root.wait(root.kept() !== null, "the first start makes the machine file", "", 600))
                return;
            root.check("the first start has nothing to say", root.told.length === 0, now);
            root.check("Machine has the first file", Machine.known && !Machine.battery && !Machine.panel && !Machine.can("silicon.battery")
                && Machine.why("silicon.battery") === "no battery" && Machine.can("power.suspend"), JSON.stringify([Machine.known, Machine.battery, Machine.why("silicon.battery")]));
            root.check("a mock shell looks at nothing", files.read(root.dir + "/mock") === "", "");
            root.become("another-card");
            break;
        case 1:
            if (!root.wait(!change.running, "the card is another one", "", 100))
                return;
            root.start({ inSight: false });
            break;
        case 2:
            if (!root.wait(root.kept().cards[0].id === "10de:ffff", "the next start finds the other card", JSON.stringify(root.kept().cards), 800))
                return;
            root.check("the news waits until the user can see it", root.told.length === 0, now);
            root.shell.inSight = true;
            root.check("... and then is one notification, in the doctor's words", now === "[]" && JSON.stringify(root.told) === JSON.stringify([{ key: "machine",
                title: "The hardware has changed", body: "Graphics card: a card of NVIDIA (nvidia) in place of a card of AMD (amdgpu)\n" + root.answers }]), JSON.stringify(root.told));
            root.shell.inSight = false;
            root.shell.inSight = true;
            root.check("it is said once", root.told.length === 1, JSON.stringify(root.told));
            root.start({ inSight: true });
            break;
        case 3:
            if (!root.wait(true, "", "", 800))
                return;
            root.check("the start after that says nothing", root.told.length === 1, now);
            root.become("booting");
            break;
        case 4:
            if (!root.wait(!change.running, "a boot with a battery that was not there", "", 100))
                return;
            root.start({ inSight: true });
            break;
        case 5:
            if (!root.wait(true, "", "", 800))
                return;
            root.check("in the first minute of a boot nothing is said yet", root.told.length === 1 && root.kept().battery === null, now);
            root.become("booted");
            break;
        case 6:
            if (!root.wait(root.told.length === 2, "after the minute it asks again, and says it", now, 100))
                return;
            root.check("... and Machine has the battery too", Machine.battery && Machine.can("silicon.battery"), Machine.why("silicon.battery"));
            root.check("... what it says then", root.told[1].body === "There is a battery now\n" + root.answers, now);
            root.start({ inSight: true, command: ["sh", "-c", "echo 'it broke' >&2; exit 3"] });
            break;
        case 7:
            if (!root.wait(true, "", "", 500))
                return;
            root.check("a doctor that fails says nothing to the user", root.told.length === 2, now);
            root.end();
            return;
        }
        root.step++;
    }
    Timer { id: poll; interval: 50; repeat: true; onTriggered: root.next() }
}
