#!/usr/bin/env node
// What a machine calls its parts, its power profiles and its CPU's governors, turned into what Lares shows and sets (hardware_names.sh, HardwareNames.js,
// silicon's HelperProto.js, PowerProfiles.js and SiliconModel.js), and the power limits of a machine that has a range for each.
//
//   node tools/dev/machine_names_cases.js          last line: MACHINE-NAMES RESULT PASS|FAIL
//   node tools/dev/machine_names_cases.js --arms   each fault below, put into a copy of the text; the named case must go red
"use strict";
const fs = require("fs"), path = require("path"), cp = require("child_process"), os = require("os");
const ROOT = path.join(__dirname, "..", "..");
const NAMES = "modules/common/system/HardwareNames.js", SCRIPT = "tools/lib/hardware_names.sh", PROTO = "modules/silicon/data/HelperProto.js", DAEMON = "modules/silicon/data/PowerProfiles.js", MODEL = "modules/silicon/data/SiliconModel.js";

const ARMS = [
    { name: "words", file: PROTO, from: 'quiet: ["quiet", "low-power", "cool", "power-saver"]', to: 'quiet: ["quiet"]', red: "low-power.list" },
    { name: "argument", file: PROTO, from: "v = (status && status.profileWords && status.profileWords[v]) || v;", to: "v = v;", red: "low-power.apply" },
    { name: "readback", file: PROTO, from: "want: profileOf(r.want), got: profileOf(r.got)", to: "want: r.want, got: r.got", red: "low-power.readback" },
    { name: "boot", file: MODEL, from: "Proto.applyWords(lp.patch, status)", to: "Proto.applyWords(lp.patch)", red: "low-power.boot" },
    { name: "lowest", file: MODEL, from: 'genericGovernors(names) && name === "powersave"', to: "false", red: "governor.generic" },
    { name: "floors", file: PROTO, from: "{ pl1: v.pl1, pl2: v.pl2 }", to: "{ pl1: v.pl1, pl2: v.pl1 }", red: "limits.each" },
    { name: "maker", file: PROTO, from: "&& !status.values.caps.zones", to: "", red: "limits.whose" },
    { name: "subname", file: NAMES, from: 'maker === "Intel®" ? _chip(w.sub) : ""', to: '""', red: "wifi.cnvi" },
    { name: "nothing", file: DAEMON, from: '&& profile[k].data !== "placeholder"', to: "", red: "daemon.nothing" },
    { name: "sysfs", file: SCRIPT, from: "in 0x03*) ;;", to: "in 0x99*) ;;", red: "script.gpu" }
];

function run(arm) {
    const out = [];
    const check = (name, got, want) => {
        const a = JSON.stringify(got), b = JSON.stringify(want);
        out.push({ name, ok: a === b, text: a === b ? "" : `${a}, not ${b}` });
    };
    const cache = {};
    const text = (rel) => {
        const s = fs.readFileSync(path.join(ROOT, rel), "utf8");
        if (!arm || arm.file !== rel) return s;
        if (s.split(arm.from).length !== 2) throw new Error(`ARM ${arm.name}: its anchor is not in ${rel} once`);
        return s.replace(arm.from, () => arm.to);
    };
    const load = (rel) => {
        if (cache[rel]) return cache[rel];
        let s = text(rel);
        const imports = [];
        s = s.replace(/^\.pragma.*$/m, "").replace(/^\.import\s+"([^"]+)"\s+as\s+(\w+)\s*$/gm, (m, f, n) => { imports.push([n, load(path.join(path.dirname(rel), f))]); return ""; });
        const names = [...s.matchAll(/^(?:function|var)\s+(\w+)/gm)].map((m) => m[1]);
        return cache[rel] = new Function(...imports.map((i) => i[0]), s + "\nreturn {" + names.join(",") + "};")(...imports.map((i) => i[1]));
    };
    const N = load(NAMES), P = load(PROTO), M = load(MODEL), D = load(DAEMON);

    // ---- the parts
    const cpu = { "Intel(R) Core(TM) Ultra 9 185H": "Ultra 9 185H", "13th Gen Intel(R) Core(TM) i7-1360P": "i7-1360P", "Intel(R) Core(TM) i5-8250U CPU @ 1.60GHz": "i5-8250U",
        "AMD Ryzen 7 7840HS w/ Radeon 780M Graphics": "Ryzen 7 7840HS", "AMD Ryzen 9 5950X 16-Core Processor": "Ryzen 9 5950X", "Intel(R) N100": "N100", "": "" };
    Object.keys(cpu).forEach((k) => check("cpu " + k, N.cpuName(k), cpu[k]));
    const gpu = { "NVIDIA GeForce RTX 4060 Laptop GPU": "RTX 4060", "AD107M [GeForce RTX 4060 Max-Q / Mobile]": "RTX 4060", "GB205M [GeForce RTX 5070 Ti Mobile]": "RTX 5070 Ti",
        "AD107GLM [RTX 2000 Ada Generation Laptop GPU]": "RTX 2000 Ada", "Navi 33 [Radeon RX 7700S/7600/7600S/7600M XT/PRO W7600]": "Radeon RX 7700S", "DG2 [Arc A370M]": "Arc A370M", "": "" };
    Object.keys(gpu).forEach((k) => check("gpu " + k, N.gpuName(k), gpu[k]));
    const wifi = (id, name, sub) => N.wifiCard({ id, maker: "", name, sub: sub || "" }).name;
    check("wifi.ax210", N.wifiCard({ id: "pci:8086:2725", name: "Wi-Fi 6E(802.11ax) AX210/AX1675* 2x2 [Typhoon Peak]", sub: "Wi-Fi 6 AX210 160MHz" }),
          { name: "Intel® Wi-Fi 6E AX210", model: "AX210NGW", fcc: "PD9AX210NG", print: N.CARDS["pci:8086:2725"].print });
    check("wifi.cnvi", wifi("pci:8086:7e40", "Meteor Lake PCH CNVi WiFi", "Wi-Fi 6E AX211 160MHz"), "Intel® Wi-Fi 6E AX211");
    check("wifi.cnvi-unnamed", wifi("pci:8086:7e40", "Meteor Lake PCH CNVi WiFi"), "Intel® Wi-Fi");
    check("wifi.mediatek", wifi("pci:14c3:7925", "MT7925 802.11be 160MHz 2x2 PCIe Wireless Network Adapter [Filogic 360]"), "MediaTek MT7925 Wi-Fi 7");
    check("wifi.realtek", wifi("pci:10ec:b852", "RTL8852BE PCIe 802.11ax Wireless Network Controller"), "Realtek RTL8852BE Wi-Fi 6");
    check("wifi.unknown", N.wifiCard({ id: "pci:abcd:0001", maker: "", name: "", sub: "" }), { name: "Wi-Fi card", model: "", fcc: "", print: [] });
    check("wifi.none", N.wifiCard(null).name, "Wi-Fi card");

    // ---- the script, on a sysfs of its own
    const T = fs.mkdtempSync(path.join(process.env.SCRATCH || os.tmpdir(), "mnc."));
    try {
        const put = (f, t) => { fs.mkdirSync(path.dirname(path.join(T, f)), { recursive: true }); fs.writeFileSync(path.join(T, f), t + "\n"); };
        put("cpuinfo", "processor\t: 0\nmodel name\t: AMD Ryzen 7 7840HS w/ Radeon 780M Graphics\nprocessor\t: 1\nmodel name\t: AMD Ryzen 7 7840HS w/ Radeon 780M Graphics");
        put("sys/class/dmi/id/board_name", "BOARD-1");
        const pci = (a, o) => Object.keys(o).forEach((k) => put(`sys/bus/pci/devices/${a}/${k}`, "0x" + o[k]));
        pci("0000:01:00.0", { class: "030000", vendor: "10de", device: "28e0" });
        pci("0000:02:00.0", { class: "028000", vendor: "14c3", device: "7925", subsystem_vendor: "1a3b", subsystem_device: "0001" });
        fs.mkdirSync(path.join(T, "sys/class/net/wlan0/phy80211"), { recursive: true });
        fs.symlinkSync("../../../bus/pci/devices/0000:02:00.0", path.join(T, "sys/class/net/wlan0/device"));
        put("ids/pci.ids", "# a list\n10de  NVIDIA Corporation\n\t28e0  AD107M [GeForce RTX 4060 Max-Q / Mobile]\n14c3  MEDIATEK Corp.\n\t7925  MT7925 802.11be PCIe Wireless Network Adapter\n\t\t1a3b 0001  A laptop's own\nffff  Last");
        const ask = (dir) => {
            const out = { gpus: [] };
            said(dir).split("\n").map((l) => l.split("\t")).forEach((f) => {
                if (f[0] === "gpu") out.gpus.push({ pci: f[1], vendor: f[2], name: f[3] });
                else if (f[0] === "wifi") out.wifi = { id: f[1], maker: f[2], name: f[3], sub: f[4] };
                else out[f[0]] = f[1];
            });
            return out;
        };
        const said = (dir) => cp.execFileSync("sh", ["-c", text(SCRIPT), "sh", T + "/sys", T + "/cpuinfo", T + "/nowhere", dir], { encoding: "utf8" });
        const r = ask(T + "/ids");
        check("script.cpu", [r.cpu, r.board], ["AMD Ryzen 7 7840HS w/ Radeon 780M Graphics", "BOARD-1"]);
        check("script.gpu", r.gpus, [{ pci: "0000:01:00.0", vendor: "10de", name: "AD107M [GeForce RTX 4060 Max-Q / Mobile]" }]);
        check("script.wifi", r.wifi, { id: "pci:14c3:7925", maker: "MEDIATEK Corp.", name: "MT7925 802.11be PCIe Wireless Network Adapter", sub: "A laptop's own" });
        // no list anywhere: the numbers are there, no name is
        const none = ask(T + "/nowhere");
        check("script.nolist", [(none.gpus[0] || {}).name, none.wifi.name], ["", ""]);
        // a card on USB: its numbers stand one folder up, on the device
        fs.rmSync(path.join(T, "sys/class/net/wlan0/device"));
        put("sys/bus/usb/1-2/idVendor", "0bda"); put("sys/bus/usb/1-2/idProduct", "c811");
        fs.mkdirSync(path.join(T, "sys/bus/usb/1-2/1-2:1.0"));
        fs.symlinkSync("../../../bus/usb/1-2/1-2:1.0", path.join(T, "sys/class/net/wlan0/device"));
        put("ids/usb.ids", "0bda  Realtek Semiconductor Corp.\n\tc811  802.11ac NIC");
        check("script.usb", ask(T + "/ids").wifi, { id: "usb:0bda:c811", maker: "Realtek Semiconductor Corp.", name: "802.11ac NIC", sub: "" });
    } finally {
        fs.rmSync(T, { recursive: true });
    }

    // ---- the profiles: the kernel's words on one side, ours on the other
    const status = (list, now) => P.normaliseStatus({ features: { profile: true }, lists: { profiles: list }, values: { profile: now } });
    const profile = (r, k) => r.filter((w) => w.indexOf("profile=") === 0)[0];
    const asus = status(["quiet", "balanced", "performance"], "quiet"), low = status(["low-power", "balanced", "performance"], "low-power");
    check("quiet.list", [asus.lists.profiles, asus.values.profile, P.applyArgv([], { profile: "quiet" }, asus)], [["quiet", "balanced", "performance"], "quiet", ["apply", "profile=quiet"]]);
    check("low-power.list", [low.lists.profiles, low.values.profile], [["quiet", "balanced", "performance"], "quiet"]);
    check("low-power.reach", [M.nextProfile(1, -1, low.lists.profiles), P.validatePatch({ profile: "quiet" }, low).ok], [0, true]);
    check("low-power.apply", P.applyArgv([], { profile: "quiet" }, low), ["apply", "profile=low-power"]);
    const done = P.parseWrite(JSON.stringify({ ok: true, results: [{ knob: "profile", ok: true, code: "ok", want: "low-power", got: "low-power" }] }), 0, "");
    check("low-power.readback", P.mismatches({ profile: "quiet" }, done.results), []);
    const cfg = M.defaultConfig();
    cfg.defaultProfile = "quiet";
    check("low-power.boot", profile(M.bootPlan(cfg, low, { ok: true, apply: {} }).words), "profile=low-power");
    check("low-power.boot-stored", M.bootPlan(cfg, low, { ok: true, apply: { profile: "low-power" } }).action, "same");
    check("cool", P.applyArgv([], { profile: "quiet" }, status(["cool", "balanced", "performance"], "cool")), ["apply", "profile=cool"]);
    // power-profiles-daemon: its answers as `busctl --json=short` prints them (read from 0.30 on made-up machines; tuned-ppd's from its source)
    const says = (active, drivers, words) => D.parse({ code: 0, err: "", out: JSON.stringify({ type: "a{sv}", data: [{ ActiveProfile: { type: "s", data: active },
        Profiles: { type: "aa{sv}", data: (words || ["power-saver", "balanced", "performance"]).map(w => Object.assign({ Profile: { type: "s", data: w } },
            ...Object.keys(drivers).map(k => ({ [k]: { type: "s", data: drivers[k] } })))) } }] }) });
    const has = r => r.ok ? [r.status.values.profile, r.status.lists.profiles, r.status.profileWords.quiet] : r.why;
    const failed = err => D.parse({ code: 1, err: err, out: "" }).why;
    check("daemon.firmware", has(says("power-saver", { PlatformDriver: "platform_profile", Driver: "platform_profile" })), ["quiet", ["quiet", "balanced", "performance"], "power-saver"]);
    check("daemon.cpu", has(says("balanced", { CpuDriver: "intel_pstate", PlatformDriver: "placeholder", Driver: "multiple" }))[0], "balanced");
    check("daemon.nothing", has(says("balanced", { PlatformDriver: "placeholder", Driver: "placeholder" }, ["power-saver", "balanced"])), "power-profiles-daemon finds nothing to set here");
    check("daemon.tuned", has(says("unknown", { Driver: "tuned" }))[0], "unknown");
    check("daemon.why", [failed("Call failed: The name org.freedesktop.UPower.PowerProfiles was not provided by any .service files"),
                         failed("Failed to set property ActiveProfile on interface org.freedesktop.UPower.PowerProfiles: Access denied"), D.parse({ code: 0, err: "", out: "{}" }).why],
          ["power-profiles-daemon is not installed", "power-profiles-daemon: Access denied", "power-profiles-daemon's answer is not understood"]);
    check("daemon.says", ["The name org.freedesktop.UPower.PowerProfiles is owned by :1.7", "The name org.freedesktop.UPower.PowerProfiles does not have an owner",
                          D.PATH + ": org.freedesktop.DBus.Properties.PropertiesChanged ('x', {}, [])", "Monitoring signals"].map(D.monitorSays), ["changed", "lost", "changed", ""]);
    check("both", P.applyArgv([], { profile: "quiet" }, status(["low-power", "quiet", "balanced", "performance"], "low-power")), ["apply", "profile=quiet"]);
    check("top", [status(["low-power", "balanced", "balanced-performance", "performance"], "balanced-performance").values.profile, status(["low-power", "balanced"], "balanced").lists.profiles],
          ["performance", ["quiet", "balanced"]]);
    // ---- the governor a profile's `powersave` is: a driver's own follows the load, the kernel's generic one holds the lowest speed
    const gov = (list, features) => M.linkedPatch(M.defaultConfig(), "quiet", P.normaliseStatus({ features: { profile: true, governor: true }, lists: { profiles: ["quiet"], governors: list }, values: { profile: "quiet" } }));
    check("governor.driver", gov(["performance", "powersave"]).patch.governor, "powersave");
    check("governor.generic", gov(["conservative", "ondemand", "userspace", "powersave", "performance", "schedutil"]).patch.governor, "schedutil");
    check("governor.older", gov(["ondemand", "powersave", "performance"]).patch.governor, "ondemand");
    const none = gov(["userspace", "powersave", "performance"]);
    check("governor.none", [none.patch.governor, none.notes.length], [undefined, 1]);

    // ---- the power limits: the CPU's own registers with one floor, or the laptop maker's with one each (asus-armoury, on AMD)
    const limits = (floor, ceil, zones) => P.normaliseStatus({ features: { profile: true, caps: true }, lists: { profiles: ["quiet"] }, values: { profile: "quiet", caps: { pl1W: ceil.pl1, pl2W: ceil.pl2, zones } }, limits: { capFloorW: floor, capCeilW: ceil } });
    const intel = limits(8, { pl1: 45, pl2: 115 }, { msr: { pl1W: 45, pl2W: 115 }, mmio: null }), amd = limits({ pl1: 15, pl2: 35 }, { pl1: 45, pl2: 65 }, null);
    check("limits.one", intel.limits.capFloorW, { pl1: 8, pl2: 8 });
    check("limits.each", amd.limits.capFloorW, { pl1: 15, pl2: 35 });
    check("limits.whose", [P.limitsAreFirmware(intel), P.limitsAreFirmware(amd), P.limitsAreFirmware(null)], [false, true, false]);
    check("limits.refused", [P.validatePatch({ pl2W: 30 }, amd).why, P.validatePatch({ pl2W: 30, pl1W: 20 }, intel).ok], ["Below the 35 W floor", true]);
    const own = M.defaultConfig();
    own.profiles.quiet.pl1W = 10; own.profiles.quiet.pl2W = 10;
    check("limits.brought-in", [M.linkedPatch(own, "quiet", amd).patch.pl1W, M.linkedPatch(own, "quiet", amd).patch.pl2W], [15, 35]);
    check("custom", status(["quiet", "balanced", "performance"], "custom").values.profile, "custom");
    return out;
}

if (process.argv.includes("--arms")) {
    let bad = 0;
    ARMS.forEach((a) => {
        let red;
        try { red = run(a).filter((c) => !c.ok).map((c) => c.name); } catch (e) { red = ["(" + e.message + ")"]; }
        const ok = red.includes(a.red);
        if (!ok) bad++;
        console.log(`  ARM ${a.name}: ${ok ? "failed as it must" : "did NOT fail on " + a.red} (${red.join(", ") || "nothing red"})`);
    });
    console.log("MACHINE-NAMES ARMS " + (bad ? "FAIL" : "PASS"));
    process.exit(bad ? 1 : 0);
}
const res = run(null);
res.filter((c) => !c.ok).forEach((c) => console.log(`  FAIL ${c.name}: ${c.text}`));
console.log(`MACHINE-NAMES RESULT ${res.every((c) => c.ok) ? "PASS" : "FAIL"} (${res.length} cases)`);
process.exit(res.every((c) => c.ok) ? 0 : 1);
