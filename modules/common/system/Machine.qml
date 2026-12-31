pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io

import "HardwareNames.js" as N

// =============================================================================
// Machine.qml -- the shell's ONE answer to "what is this machine, and what can it do": the machine file, which `lares doctor` writes at every start of
// the shell (MachineCheck; docs/contracts/shell.md section 13; tools/lib/machine.py has every fact by name). It looks at nothing itself.
//
//   known          there is a file. False (a first start's first moments, a broken file) is "nobody knows yet", never "there is none": what is
//                  asked below then answers as if the machine had it
//   can(ability)   false: it can never work on this machine; why(ability) says why, in a line. The names are machine.py's (`cannot`): "power.hibernate"
//   battery        it has one of its own               panel      it has a panel of its own
//   keyboardLight  the light's name in /sys, "" for none and for not known yet
//   cards          the graphics cards built in or docked, [] when not known
//   cpu, board     what the processor ("Ultra 9 185H") and the mainboard are called, "" not known
//   system         what the system is called ("Arch Linux"), "" not known;   marks: what an icon theme may call its mark, the best name first
//   graphics       where its ONE graphics chip is: "processor", or "card" for a card of its own; "" for a machine with two built in, and not known
//   graphicsChip   that one, of `cards`; null for two and for not known
//   gpuAt(pci)     the graphics card at that address, switched off or not ("RTX 4060")
//   wifi           { name, model, fcc, print }: what the Wi-Fi card's label says
//   build          what it is made of, in one line: another line is another machine, or one with another part in it ("" not known)
//
// ONLY WHAT HOLDS UNTIL THE HARDWARE CHANGES is here. A monitor, a phone, a stick, a mode, a level: asked live, by the reader that has it.
// Read as the first of its readers is built, so what is decided then is decided on it; followed after that. LARES_MACHINE_FILE names another file
// (a mock shell that plays another machine: ShellServices.can); a made-up /sys (LARES_SYSFS_ROOT) has none but the one that is named.
// =============================================================================
Singleton {
    id: root

    readonly property string path: Quickshell.env("LARES_MACHINE_FILE") || (Quickshell.env("LARES_SYSFS_ROOT") ? ""
        : (Quickshell.env("XDG_STATE_HOME") || (Quickshell.env("HOME") + "/.local/state")) + "/lares/machine.json")

    readonly property bool known: root._f !== null
    readonly property bool battery: !root.known || !!root._f.battery
    readonly property bool panel: !root.known || !!root._f.panel || (root._f.backlights?.length ?? 0) > 0
    readonly property string keyboardLight: root._f?.keyboardLight ?? ""
    readonly property var cards: root._f?.cards ?? []
    readonly property var graphicsChip: {
        const own = root.cards.filter(c => c.builtin);
        return own.length === 1 ? own[0] : null;
    }
    // (a file from before `separate` was in it does not say: the next start writes a new one)
    readonly property string graphics: root.graphicsChip?.separate === undefined ? "" : root.graphicsChip.separate ? "card" : "processor"
    readonly property string cpu: N.cpuName(root._f?.names?.cpu)
    readonly property string board: root._f?.names?.board ?? ""
    readonly property string system: root._f?.system?.name ?? ""
    readonly property var marks: root._f?.system?.marks ?? ["archlinux-logo"]
    readonly property var wifi: N.wifiCard(root._f?.names?.wifi)
    readonly property string build: {
        const f = root._f;
        // (a card by its place alone: one that is switched off cannot say what it is; the memory in whole GB, the kernel keeps some of it)
        return !f ? "" : [f.model?.name, f.names?.board, f.names?.cpu, Math.round(f.memory / 1073741824) + " GB", f.panel, f.names?.wifi?.id]
            .concat((f.cards ?? []).filter(c => c.builtin).map(c => c.pci)).join(", ");
    }

    function can(ability: string): bool {
        return root.why(ability) === "";
    }
    function why(ability: string): string {
        return root._f?.cannot?.[ability] ?? "";
    }
    // what one module cannot do here, { ability: true } ("aerial" -> { wifi: true }); {} is nothing, or not known
    function lacks(module: string): var {
        const r = {};
        for (const k in root._f?.cannot ?? {})
            if (k.startsWith(module + "."))
                r[k.slice(module.length + 1)] = true;
        return r;
    }
    function gpuAt(pci: string): string {
        const c = root.cards.find(g => g.pci.toLowerCase() === pci.toLowerCase());
        return c ? N.gpuName(c.name) : "";
    }

    // MachineCheck has written it (a file that was not there is not watched).
    function reload(): void {
        file.reload();
    }

    property var _f: root._read(file.text())
    property string _text: ""
    function _read(text: string): var {
        try {
            const f = JSON.parse(text);
            return f && f.version === 1 ? f : null;
        } catch (e) {
            return null;
        }
    }
    FileView {
        id: file
        path: root.path
        blockLoading: true
        printErrors: false
        watchChanges: true
        onFileChanged: file.reload()
        onLoaded: {
            const t = file.text();
            if (t === root._text)
                return;
            root._text = t;
            root._f = root._read(t);
        }
    }
}
