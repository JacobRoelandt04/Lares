.pragma library

// The spec of config/ltop.jsonc, ltop the system monitor (modules/ltop; the grammar: ../ConfigCheck.js). Its words are .examples/ltop.jsonc's;
// the gate tools/dev/config_spec_check.js holds the two together. The names follow btop's where btop has the setting (cpu_graph_upper ->
// cpu.graphUpper, cpu_invert_lower -> cpu.invertLower, cpu_single_graph -> cpu.singleGraph, proc_per_core -> procPerCore).

// "io" is the disks box's name before round 2 (2026-12-17): still read, as "disks".
var BOXES = ["cpu", "mem", "net", "disks", "proc", "gpu", "sensors", "npu", "io"];
var COLUMNS = ["pid", "name", "cmd", "threads", "user", "mem", "gpu", "gmem", "net", "io", "graph", "cpu"];
var CPU = ["total", "user", "nice", "system", "idle", "iowait", "irq", "softirq", "steal", "guest", "guest_nice", "freq", "watts", "temp"];
var GPU = ["util", "vram", "memutil", "watts", "temp", "clock"];
var SORTS = ["pid", "name", "command", "threads", "user", "memory", "cpu direct", "cpu lazy", "gpu", "gpu memory", "network", "disk"];
var SPLIT = (up, low, words) => ({
    graphUpper: ["word", up, words],
    graphLower: ["word", low, words],
    invertLower: ["bool", true],
    singleGraph: ["bool", false]
});
var SPEC = {
    boxes: ["list", ["cpu", "mem", "net", "disks", "proc", "gpu"], ["word", undefined, BOXES], { min: 1 }],
    presets: ["list", [["cpu", "mem", "net", "disks", "proc", "gpu"], ["cpu", "proc"], ["cpu", "mem", "net", "disks", "gpu"], ["cpu", "gpu", "sensors", "disks", "npu"]],
        ["list", undefined, ["word", undefined, BOXES], { min: 1 }], { min: 1 }],
    mode: ["word", "flat", ["flat", "tree", "apps"]],
    sort: ["word", "cpu lazy", SORTS],
    procPerCore: ["bool", true],
    graphSymbol: ["word", "smooth", ["smooth", "dots", "blocks"]],
    graphSeconds: ["num", 120, 30, 1800],
    cpu: SPLIT("total", "total", CPU),
    gpu: SPLIT("util", "util", GPU),
    columns: ["list", ["pid", "name", "threads", "user", "mem", "gpu", "gmem", "net", "io", "graph", "cpu"], ["word", undefined, COLUMNS], { min: 0 }],
    clock: ["bool", true],
    boxHues: ["num", 0.4, 0, 1],
    size: { w: ["num", 880, 400, 4000], h: ["num", 864, 300, 3000] },
    gpuWatch: { busyPct: ["num", 30, 0, 100], windowS: ["num", 60, 5, 600], resumeS: ["num", 10, 1, 600] },
    power: { estimate: ["bool", true], screenContent: ["bool", true] }
};
