pragma Singleton

import QtQuick
import Quickshell

// =============================================================================
// SysRoot.qml -- where the kernel tells of the hardware: /sys and /proc, or the folders that stand in for them when the shell plays another
// machine (LARES_SYSFS_ROOT, LARES_PROC_ROOT; tools/dev/report_machines.sh makes such folders from a doctor's report). tools/lib/machine.py and the
// other programs of Lares read the same two variables.
//
// Every reader of HARDWARE starts from here; tools/dev/one_of_each.py finds one that does not. What tells of a running program (/proc/<pid>), of the
// load or of the time since the start is this machine's in any case, and stays /proc.
// =============================================================================
Singleton {
    id: root

    readonly property string sys: Quickshell.env("LARES_SYSFS_ROOT") || "/sys"
    readonly property string proc: Quickshell.env("LARES_PROC_ROOT") || "/proc"
    // silicon's helper, told of the stand-ins (it takes them from anybody but root, and then writes only there); [] on the machine itself
    readonly property var helperArgs: (root.sys === "/sys" ? [] : ["--sysfs-root", root.sys]).concat(root.proc === "/proc" ? [] : ["--proc-root", root.proc])
}
