#!/usr/bin/env python3
"""machine_cases.py -- what a machine is and what cannot work on it (tools/lib/machine.py), how `lares doctor` tells it, and what it keeps in the machine
file and says of other hardware (lares-doctor.py `keep`), on fake machines: a /sys, a /proc and a system bus of their own, never the real ones, and a state
folder of their own. `lares init`'s cases (lares_init_cases.py) are tried on the same machines.

    python3 -B tools/dev/machine_cases.py          must end MACHINE RESULT PASS
    ARM=all python3 -B tools/dev/machine_cases.py  every ARM must turn its own check red -> MACHINE ARMS PASS
      anybat      a mouse's battery counts as the machine's
      anypanel    a panel connector with no panel on it counts
      onbus       a card that is off the bus is forgotten
      twice       a card on the bus that cardwire knows too is counted twice
      thisminute  "inhibited", logind's word for this minute, counts as a no
      zram        swap in memory counts as room for the memory
      silence     a logind that does not answer counts as a no
      dock        a card in a dock counts as built in
      off         a card that is switched off, and so has no id, is another card
      moved       a card at another address is another card
      forget      a laptop's card that is switched off is forgotten
      anyslot     a laptop's card that is new is taken for the one that is switched off
      hasty       a look in the first minute of a boot counts
      always      the file is written at every look
      anyversion  the file of another version is believed
      portless    the ports of a card that is off are not kept
      otherports  another card in the slot gets the ports of the one that was there
      named       a report for an issue has the names of the person and the computer in it
      serials     ... a battery's serial number
      addresses   ... mail and network addresses
"""
import json
import os
import pwd
import shutil
import socket
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.join(HERE, "..", "..")
TOOL = ("tools/lib", "tools/shell/lares-doctor.py", ".examples/lares.jsonc")        # what the cases run, in a copy
ARMS = {
    "anybat": (' and self.read(os.path.join(d, "scope")) != "Device"', '', "a mouse's battery"),
    "anypanel": ('if on and re.match(', 'if re.match(', "no panel on it"),
    "onbus": ('                out.append({"pci": v[1]', '                [].append({"pci": v[1]', "off the bus"),
    "twice": ('known = next((c for c in out if c["pci"] == v[1]), None)', 'known = None', "counted once"),
    "thisminute": ('"yes" if "inhibit" in v else v', 'v if "inhibit" not in v else "no"', "this minute"),
    "zram": (' and "/zram" not in w[0]', '', "in memory is no swap"),
    "silence": ('s["suspend"] in ("na", "no")', 's["suspend"] in ("na", "no", "")', "does not answer"),
    "dock": ('!= "removable"', '!= "x"', "in a dock"),
    "beside": ('"0x1022"', '"0x9999"', "in the processor"),
    "off": ('(a["pci"] or a["driver"]) == (b["pci"] or b["driver"])', 'False', "switched off, cardwire knows it"),
    "moved": ('a["id"] == b["id"] != ""', 'False', "to another address"),
    "forget": ('elif not now and f["model"]', 'elif False and f["model"]', "no cardwire: "),
    "anyslot": ('new["model"]["kind"] != "laptop"', 'True', "on a laptop: a second card"),
    "hasty": ('max(0, SETTLED - uptime)', '0', "in the first minute"),
    "always": ('if f != old and', 'if', "is left alone"),
    "anyversion": (' and f.get("version") == VERSION', '', "another version"),
    "portless": ('now["ports"] = was.get("ports")', 'pass', "the ports it had"),
    "otherports": (' and (not was["id"] or now["id"] in ("", was["id"]))', '', "none of the old one's ports"),
    "named": ('for w, into in own_words()]', 'for w, into in []]', "clean: the names"),
    "serials": ('words[f.read(200).strip()] = "<serial>"', 'pass', "clean: a serial number"),
    "addresses": ('        for pattern, into in PATTERNS:\n', '        for pattern, into in []:\n', "clean: addresses"),
}
GB = 2 ** 20                                        # in kB, as /proc says it


def card(pci, ids, driver, **more):
    """A graphics card on the bus: the files of its folder ("->" is a link)."""
    d = "sys/bus/pci/devices/%s/" % pci
    out = {d + "class": "0x030000", d + "vendor": "0x" + ids[:4], d + "device": "0x" + ids[5:], d + "driver": "->../../drivers/" + driver,
           "sys/bus/pci/drivers/%s/x" % driver: ""}
    return dict(out, **{d + k: v for k, v in more.items()})


def processor_beside(pci):
    """What says that AMD's graphics at `pci` are in the processor: the same device has a part of the processor maker's too."""
    d = "sys/bus/pci/devices/%s.2/" % pci.split(".")[0]
    return {d + "class": "0x108000", d + "vendor": "0x1022"}


def no_card(pci):
    return {"sys/bus/pci/devices/%s/%s" % (pci, k): None for k in ("class", "vendor", "device", "driver")}


def dmi(vendor, product, chassis, family="", board="BOARD-1"):
    d = "sys/class/dmi/id/"
    return {d + "sys_vendor": vendor, d + "product_name": product, d + "product_family": family, d + "chassis_type": chassis, d + "board_vendor": vendor, d + "board_name": board}


def proc(memory, swaps="", cmdline="quiet"):
    return {"proc/meminfo": "MemTotal:       %d kB\nMemFree: 1 kB\n" % (memory * GB), "proc/cpuinfo": "processor\t: 0\nmodel name\t: Some CPU 7\n\nprocessor\t: 1\nmodel name\t: Some CPU 7\n",
            "proc/swaps": "Filename\tType\tSize\tUsed\tPriority\n" + swaps, "proc/cmdline": cmdline, "proc/sys/kernel/osrelease": "7.0.0-test"}


KERNEL = {"sys/power/state": "freeze mem disk", "sys/power/disk": "[platform] shutdown reboot"}
INTEL = card("0000:00:02.0", "8086:7d55", "i915")
NVIDIA = card("0000:01:00.0", "10de:28e0", "nvidia")
CARDWIRE = [["Some iGPU", "0000:00:02.0", 128, 1, True, False, False, True, "Intel", "i915", False, "none"],
            ["Some dGPU 4060", "0000:01:00.0", 129, 0, False, True, False, True, "Nvidia", "nvidia", True, "0"]]
LAPTOP = dict({"sys/class/power_supply/BAT0/type": "Battery", "sys/class/power_supply/BAT0/charge_control_end_threshold": "80", "sys/class/power_supply/AC0/type": "Mains",
               "sys/class/drm/card0-eDP-2/status": "disconnected", "sys/class/drm/card1-eDP-1/status": "connected", "sys/class/drm/card1-DP-1/status": "disconnected",
               "sys/class/leds/asus::kbd_backlight/brightness": "0", "sys/class/leds/input4::capslock/brightness": "0", "sys/class/backlight/intel_backlight/brightness": "9",
               "sys/firmware/acpi/platform_profile_choices": "quiet balanced performance", "sys/class/net/wlan0/phy80211/x": "", "sys/class/net/wlan0/type": "1",
               "sys/class/net/eth0/device/x": "", "sys/class/net/eth0/type": "1", "sys/class/net/docker0/type": "1", "sys/class/bluetooth/hci0/x": "", "sys/firmware/efi/x": ""},
              **KERNEL, **INTEL, **proc(24, "/swap/file file %d 0 -2\n" % (26 * GB)), **dmi("SOMEMAKER COMPUTER INC.", "Book 15 X1_X1", "10"))

# name: (files, what logind says, what cardwire knows). "sys/" and "proc/" are the two roots
MACHINES = {
    # its second card is switched off: only cardwire knows it. A program holds it awake at this moment
    "laptop": (LAPTOP, {"CanSuspend": "inhibited", "CanHibernate": "inhibited"}, CARDWIRE),
    "laptop-hybrid": (dict(LAPTOP, **NVIDIA), {"CanSuspend": "yes", "CanHibernate": "challenge"}, CARDWIRE),
    "desktop": (dict({"sys/class/drm/card1-DP-1/status": "connected", "sys/class/drm/card1-HDMI-A-1/status": "disconnected", "sys/class/drm/card1-Writeback-1/status": "unknown",
                      "sys/class/leds/input4::capslock/x": "", "sys/class/leds/phy0-led/x": "", "sys/class/net/eth0/device/x": "", "sys/class/net/eth0/type": "1"},
                     **KERNEL, **card("0000:03:00.0", "1002:7480", "amdgpu"), **proc(32), **dmi("System manufacturer", "System Product Name", "3", board="PRIME-1")),
                {"CanSuspend": "yes", "CanHibernate": "na"}, None),
    "wireless": (dict({"sys/class/power_supply/hidpp_battery_0/type": "Battery", "sys/class/power_supply/hidpp_battery_0/scope": "Device",
                       "sys/class/drm/card1-DP-1/status": "connected", "sys/class/drm/card1-eDP-1/status": "disconnected"},
                      **card("0000:03:00.0", "1002:7480", "amdgpu"), **card("0000:3f:00.0", "10de:2684", "nvidia", removable="removable"), **proc(16)), {}, None),
    # Lenovo's product name is an order number, its family is the name; all of its swap is in memory
    "thinkpad": (dict({"sys/class/power_supply/BAT0/type": "Battery", "sys/class/drm/card1-eDP-1/status": "connected", "sys/class/leds/tpacpi::kbd_backlight/x": "",
                       "sys/class/platform-profile/platform-profile-0/choices": "low-power balanced performance"},
                      **KERNEL, **INTEL, **proc(16, "/dev/zram0 partition %d 0 100\n" % (16 * GB)), **dmi("LENOVO", "21CBCTO1WW", "10", "ThinkPad X1 Carbon Gen 10")),
                 {"CanSuspend": "yes", "CanHibernate": "na"}, None),
    # no list of parts at all: an ARM board
    "board": ({"sys/firmware/devicetree/base/model": "Some Pi 5\0", "sys/class/drm/card1/device": "->../../../devices/platform/axi/gpu", "sys/devices/platform/axi/gpu/driver": "->../../drivers/v3d",
               "sys/devices/platform/drivers/v3d/x": "", "sys/class/drm/card1-HDMI-A-1/status": "connected"}, {}, None),
}


def build(root, name, change=None, daemon=True):
    """The machine's files under root/sys and root/proc, and its `busctl` in root/bin. change: files that are other than in MACHINES, None for one that is
    not there; daemon False: nothing of cardwire."""
    files, logind, cardwire = MACHINES[name]
    cardwire = daemon and cardwire
    for path, text in dict(files, **(change or {})).items():
        if text is None:
            continue
        p = os.path.join(root, path)
        os.makedirs(os.path.dirname(p), exist_ok=True)
        if text.startswith("->"):
            os.symlink(text[2:], p)
        else:
            with open(p, "w", encoding="utf-8") as f:
                f.write(text + "\n")
    os.makedirs(os.path.join(root, "sys/class"), exist_ok=True)
    os.makedirs(os.path.join(root, "bin"))
    says = {("org.freedesktop.login1.Manager", k): [v] for k, v in logind.items()}
    for n, c in enumerate(cardwire or []):
        says[("%d" % n, "GetDevice")] = [c]
    if cardwire:
        says[("org.opengamingcollective.cardwire.Mode", "AvailableModes")] = [[0, 1, 3]]
    bus = os.path.join(root, "bin/busctl")
    with open(bus, "w", encoding="utf-8") as f:                      # busctl <options> call <name> <path> <interface> <method>
        f.write("#!%s\nimport sys, json\nsays = %r\nn, p, i, m = sys.argv[-4:]\nd = says.get((i, m), says.get((p.split('/')[-1], m)))\n"
                "sys.exit(1) if d is None else print(json.dumps({'type': '', 'data': d}))\n" % (sys.executable, says))
    os.chmod(bus, 0o755)


def run(arm=""):
    fails, n = [], 0

    def check(name, got, want):
        nonlocal n
        n += 1
        if got != want:
            fails.append(name)
            print("FAIL %s: %s, not %s" % (name, json.dumps(got)[:300], json.dumps(want)[:300]))

    W = tempfile.mkdtemp(prefix="machine-cases.")
    try:
        for part in TOOL:
            src, dst = os.path.join(ROOT, part), os.path.join(W, part)
            os.makedirs(os.path.dirname(dst), exist_ok=True)
            shutil.copytree(src, dst, ignore=shutil.ignore_patterns("__pycache__")) if os.path.isdir(src) else shutil.copy(src, dst)
        lib, doctor = os.path.join(W, "tools/lib"), os.path.join(W, "tools/shell/lares-doctor.py")
        if arm:
            old, new, _ = ARMS[arm]
            text = {p: open(p, encoding="utf-8").read() for p in (os.path.join(lib, "machine.py"), doctor)}
            hit = [p for p in text if text[p].count(old) == 1]
            if len(hit) != 1:
                print("ARM %s: anchor gone" % arm)
                return ["anchor gone"], 0
            open(hit[0], "w", encoding="utf-8").write(text[hit[0]].replace(old, new))

        def env_of(d, **more):
            return dict({"PATH": os.path.join(d, "bin") + ":/usr/bin", "HOME": d, "XDG_CONFIG_HOME": d, "XDG_STATE_HOME": os.path.join(d, "state"),
                         "LARES_SYSFS_ROOT": os.path.join(d, "sys"), "LARES_PROC_ROOT": os.path.join(d, "proc"), "LARES_OS_RELEASE": os.path.join(d, "os-release")}, **more)
        ask = "import sys, json; sys.path.insert(0, sys.argv[1]); import machine; f = machine.Machine().facts(sys.argv[2], sys.argv[3], sys.argv[4] == 'yes'); print(json.dumps([f, machine.cannot(f)]))"

        def look(name, family="arch", system="Arch Linux", autologin="yes", change=None):
            """-> (the facts, what cannot work)"""
            d = tempfile.mkdtemp(prefix=name + ".", dir=W)
            build(d, name, change)
            r = subprocess.run([sys.executable, "-B", "-c", ask, lib, family, system, autologin], capture_output=True, text=True, timeout=30, env=env_of(d))
            if r.returncode:
                return {"error": r.stderr[-300:]}, {}
            return tuple(json.loads(r.stdout))

        def told(name, family="arch", system="Arch Linux", autologin="yes", screens="[]", config="{}", change=None, state=None, updates=""):
            """-> { row: text }, what `lares doctor` shows of it (tools/shell/lares-doctor.py)"""
            d = tempfile.mkdtemp(prefix=name + ".", dir=W)
            build(d, name, change)
            env = env_of(d, **({"XDG_STATE_HOME": state} if state else {}))
            os.makedirs(os.path.join(d, "quickshell/config"))
            with open(os.path.join(d, "quickshell/config/lares.jsonc"), "w", encoding="utf-8") as c:
                c.write(config)
            tool = [sys.executable, "-B", doctor]
            facts = subprocess.run(tool + ["keep", family, system, autologin], capture_output=True, text=True, timeout=30, env=env).stdout
            r = subprocess.run(tool + ["tell", "Hyprland 1", screens, "DP-1=1.5", updates], input=facts, capture_output=True, text=True, timeout=30, env=env)
            return {line[2:14].strip(): line[15:] for line in r.stdout.splitlines() if line.startswith("  ")} or {"error": r.stderr[-300:]}

        class Home:
            """A home whose machine file goes from look to look, whatever machine it is on."""
            def __init__(self):
                self.state = tempfile.mkdtemp(prefix="state.", dir=W)
                self.file = os.path.join(self.state, "lares/machine.json")

            def look(self, name, change=None, daemon=True, **more):
                """-> (what there is to say of this look, the facts)"""
                d = tempfile.mkdtemp(prefix=name + ".", dir=W)
                build(d, name, change, daemon)
                r = subprocess.run([sys.executable, "-B", doctor, "keep", "arch", "Arch Linux", "yes"], capture_output=True, text=True, timeout=30,
                                   env=env_of(d, **dict({"XDG_STATE_HOME": self.state}, **more)))
                if r.returncode:
                    return {"error": r.stderr[-300:]}, {}
                f = json.loads(r.stdout)
                return f.pop("look"), f

            def says(self, *a, **k):
                """-> the lines of the news, None for none"""
                look, _ = self.look(*a, **k)
                return look["news"] and look["news"]["lines"] if "news" in look else look

            def kept(self):
                with open(self.file, encoding="utf-8") as f:
                    return json.load(f)

        f, no = look("laptop")
        if "error" in f:
            check("it runs", f, {})
            return fails, n
        check("laptop: the model, without its maker's legal form", f["model"], {"name": "SOMEMAKER Book 15 X1_X1", "kind": "laptop"})
        check("laptop: the panel is the connector with one on it", f["panel"], "eDP-1")
        check("laptop: the battery, and that it takes a limit", f["battery"], {"name": "BAT0", "limit": True})
        check("laptop: a card that is off the bus is still one of its two", [(c["pci"], c["here"]) for c in f["cards"]], [("0000:00:02.0", True), ("0000:01:00.0", False)])
        check("laptop: the graphics modes it offers", f["gpuModes"], ["Integrated", "Hybrid", "Smart"])
        check("laptop: a hold of this minute is no answer about the machine", [f["sleep"]["suspend"], f["sleep"]["hibernate"]], ["yes", "yes"])
        check("laptop: what is plugged in as a network", [f["wifi"], f["wired"], f["bluetooth"]], [True, True, True])
        check("laptop: threads and memory", [f["threads"], f["memory"]], [2, 24 * 2 ** 30])
        check("laptop: everything works", no, {})
        check("laptop: which of the two is a card of its own, also while it is off", [c["separate"] for c in f["cards"]], [False, True])
        g, no = look("laptop-hybrid")
        check("laptop, its second card on: a card cardwire knows too is counted once", [(c["pci"], c["id"], c["driver"]) for c in g["cards"]],
              [("0000:00:02.0", "8086:7d55", "i915"), ("0000:01:00.0", "10de:28e0", "nvidia")])
        check("laptop: the cards are the same ones whichever is on", [c["pci"] for c in f["cards"]], [c["pci"] for c in g["cards"]])

        f, no = look("desktop", "debian", "Debian GNU/Linux", "no")
        check("desktop: a name nobody filled in is none; the board has one", f["model"], {"name": "PRIME-1", "kind": "desktop"})
        check("desktop: its one graphics chip is a card", [c["separate"] for c in f["cards"]], [True])
        for what, change, own in (("AMD's, in the processor", processor_beside("0000:03:00.0"), False),
                                  ("AMD's older, on the processor's own bus", dict(no_card("0000:03:00.0"), **card("0000:00:01.0", "1002:9874", "amdgpu")), False),
                                  ("Intel's card", dict(no_card("0000:03:00.0"), **card("0000:03:00.0", "8086:56a0", "xe")), True),
                                  ("a virtual one", dict(no_card("0000:03:00.0"), **card("0000:00:01.0", "1af4:1050", "virtio-pci")), False)):
            check("a card of its own? %s" % what, [c["separate"] for c in look("desktop", change=change)[0]["cards"]], [own])
        check("desktop: no battery, no panel, no profiles, no lights", [f["battery"], f["panel"], f["profiles"], f["backlights"], f["keyboardLight"]], [None, "", [], [], ""])
        check("desktop: its sockets, without the kernel's writeback one", f["connectors"], ["DP-1", "HDMI-A-1"])
        check("desktop: what cannot work", sorted(no), sorted(["power.hibernate", "silicon.battery", "silicon.limit", "silicon.profiles", "silicon.gpu", "aerial.wifi", "aerial.bluetooth",
                                                              "panorama.cast", "osd.panel", "osd.keyboard", "update.update", "snapshots.update", "lock.boot"]))
        for what, text, marks in (("its own word first", 'NAME="Fedora Linux"\nID=fedora\nLOGO=fedora-logo-icon\n', ["fedora-logo-icon", "distributor-logo-fedora"]),
                                  ("no word of its own", "ID=debian\n", ["distributor-logo-debian"]),
                                  ("a family's member", 'ID="opensuse-tumbleweed"\nID_LIKE="opensuse suse"\nLOGO="distributor-logo-Tumbleweed"\n',
                                   ["distributor-logo-Tumbleweed", "distributor-logo-opensuse-tumbleweed", "distributor-logo-opensuse", "distributor-logo-suse"]),
                                  ("a system that says nothing", "", [])):
            check("the system's mark, %s" % what, look("desktop", change={"os-release": text})[0]["system"]["marks"], marks)
        check("desktop: every reason is a line that says why", all(isinstance(v, str) and len(v) > 8 and v.startswith("no") for v in no.values()), True)

        epp = {"sys/devices/system/cpu/cpufreq/policy0/energy_performance_preference": "balance_performance"}
        f, no = look("desktop", change=epp)
        check("a processor with an energy preference: there are profiles to be had, the firmware's or not", [f["epp"], f["profiles"], "silicon.profiles" in no], [True, [], False])

        t = told("desktop", "debian", "Debian GNU/Linux", "no", '[{"name": "DP-1", "width": 2560, "height": 1440, "scale": 1}]',
                 '{ "modules": { "stocks": false } } // mine', updates="flatpak, snap")
        check("told: app updates without Arch", t.get("update"), "no native Arch updates on Debian GNU/Linux; sources: flatpak, snap")
        check("told: the machine", [t.get(k, t) for k in ("model", "battery", "network", "sleep", "screens")],
              ["PRIME-1, a desktop", "none", "a cable", "suspend", "DP-1 2560 x 1440 at 1, the shell at 1.5"])
        check("told: a module with a lack has a row with the reason", t.get("aerial"), "no Wi-Fi card; no Bluetooth adapter")
        check("told: the same reason once", t.get("silicon", "").count("no battery"), 1)
        check("told: what lacks nothing is on the first row, what is switched off on the last", ["weather" in t.get("everything", ""), "aerial" in t.get("everything", ""),
              "stocks" in t.get("everything", ""), t.get("off", "").split(" ")[0]], [True, False, False, "stocks"])

        f, no = look("wireless")
        check("a mouse's battery is not the machine's", f["battery"], None)
        check("a panel connector with no panel on it is no panel", f["panel"], "")
        check("a card in a dock is said to be one", [(c["driver"], c["builtin"]) for c in f["cards"]], [("amdgpu", True), ("nvidia", False)])
        check("a card in a dock makes no graphics modes", "silicon.gpu" in no, True)
        check("a logind that does not answer says no to nothing", [k for k in no if k.startswith("power.")], [])

        f, no = look("thinkpad")
        check("thinkpad: named by its family, not its order number", f["model"]["name"], "LENOVO ThinkPad X1 Carbon Gen 10")
        check("thinkpad: the profiles in the kernel's words, from its newer place", f["profiles"], ["low-power", "balanced", "performance"])
        check("thinkpad: the light in the keyboard, whatever its driver is called", f["keyboardLight"], "tpacpi::kbd_backlight")
        check("thinkpad: no charge limit, and nothing else of the battery", [k for k in no if k in ("silicon.battery", "silicon.limit")], ["silicon.limit"])
        check("swap that is itself in memory is no swap to hibernate to", "no swap on a disk" in no.get("power.hibernate", ""), True)

        # why a machine cannot hibernate: the first thing that is missing
        disk = "Filename\tType\tSize\tUsed\tPriority\n/swapfile file %d 0 -2\n"
        for what, change, says in (("the kernel", {"sys/power/state": "freeze mem"}, "this kernel"), ("a locked kernel", {"sys/power/disk": "[disabled]"}, "this kernel"),
                                   ("little swap", {"proc/swaps": disk % (4 * GB)}, "(4 GB) is small for the memory (16 GB)"), ("no way back", {"proc/swaps": disk % (20 * GB)}, "no boot option"),
                                   ("nothing it can name", {"proc/swaps": disk % (20 * GB), "proc/cmdline": "resume=/dev/x"}, "the system says it cannot")):
            _, no = look("thinkpad", change=change)
            check("no hibernation, because of %s" % what, says in no.get("power.hibernate", ""), True)

        # ---- the machine file, and what is other hardware
        # (the ids are in no list of names, so the words are the same on every machine that runs these cases)
        QUIET = {"news": None, "early": 0, "error": ""}
        h = Home()
        first, f = h.look("desktop")
        check("the first look: nothing to compare with, nothing to say", first, QUIET)
        check("the first look: the file is the facts, and what cannot work", h.kept(), f)
        before = os.stat(h.file)
        check("the same machine again: nothing to say", h.look("desktop")[0], QUIET)
        check("the same machine again: the file is left alone", os.stat(h.file).st_mtime_ns, before.st_mtime_ns)
        check("a new kernel: nothing to say", h.look("desktop", {"proc/sys/kernel/osrelease": "7.1.0-test"})[0], QUIET)
        check("a new kernel: the file has it", h.kept()["system"]["kernel"], "7.1.0-test")
        whole = h.kept()
        odd = dict(whole, battery={"name": "BAT0", "limit": True})           # it would be news, if it were believed
        for what, text in (("thrown away", None), ("broken off", json.dumps(odd)[:300]), ("no machine at all", "[]"), ("of another version", json.dumps(dict(odd, version=0))),
                           ("without its parts", '{"version": 1}'), ("with something written in it", json.dumps(dict(odd, cards=5)))):
            if text is None:
                os.remove(h.file)
            else:
                with open(h.file, "w", encoding="utf-8") as x:
                    x.write(text)
            check("a file %s (another version, or none): made again without a word" % what, [h.look("desktop")[0], h.kept()["cards"]], [QUIET, whole["cards"]])

        said, _ = h.look("thinkpad")
        check("another machine: said as that, and as nothing else", said["news"], {"title": "This is another machine", "lines": ["LENOVO ThinkPad X1 Carbon Gen 10 in place of PRIME-1"]})
        check("another machine: once", h.says("thinkpad"), None)

        h = Home()
        h.look("desktop", card("0000:03:00.0", "1002:fffe", "amdgpu"))
        said, _ = h.look("desktop", card("0000:03:00.0", "10de:ffff", "nvidia"))
        check("another card in the same slot", said["news"], {"title": "The hardware has changed", "lines": ["Graphics card: a card of NVIDIA (nvidia) in place of a card of AMD (amdgpu)"]})
        check("... is said once", h.says("desktop", card("0000:03:00.0", "10de:ffff", "nvidia")), None)
        h.look("desktop", card("0000:03:00.0", "1002:fffe", "amdgpu"))
        check("a card in another slot for the one that is gone: one line", h.says("desktop", dict(no_card("0000:03:00.0"), **card("0000:01:00.0", "10de:ffff", "nvidia"))),
              ["Graphics card: a card of NVIDIA (nvidia) in place of a card of AMD (amdgpu)"])
        two = dict(card("0000:03:00.0", "1002:fffe", "amdgpu"), **card("0000:01:00.0", "10de:ffff", "nvidia"))
        check("a card beside the one there was", h.says("desktop", two), ["New graphics card: a card of AMD (amdgpu)"])
        check("two cards that changed places are the same two (each went to another address)",
              h.says("desktop", dict(card("0000:01:00.0", "1002:fffe", "amdgpu"), **card("0000:03:00.0", "10de:ffff", "nvidia"))), None)
        check("a card taken out", h.says("desktop", card("0000:03:00.0", "10de:ffff", "nvidia")), ["Graphics card gone: a card of AMD (amdgpu)"])
        check("another driver for the same card is no other card", h.says("desktop", card("0000:03:00.0", "10de:ffff", "nouveau")), None)

        h = Home()
        h.look("wireless")
        check("a card in a dock: taken along or left behind, nothing to say", [h.says("wireless", {"sys/bus/pci/devices/0000:3f:00.0/class": None}), h.says("wireless")], [None, None])

        h = Home()
        h.look("laptop-hybrid")
        check("a card switched off, cardwire knows it: nothing to say", h.says("laptop"), None)
        check("... and on again", h.says("laptop-hybrid"), None)
        said, f = h.look("laptop", daemon=False)
        check("a card switched off, and no cardwire: nothing to say", said, QUIET)
        check("... no cardwire: it is still one of the two", [(c["pci"], c["id"], c["here"]) for c in h.kept()["cards"]], [("0000:00:02.0", "8086:7d55", True), ("0000:01:00.0", "10de:28e0", False)])
        check("... no cardwire: and what two cards can do can still be done", "silicon.gpu" in f["cannot"], False)
        check("... and on again, and there once", [h.says("laptop-hybrid", daemon=False), [c["here"] for c in h.kept()["cards"]]], [None, [True, True]])
        moved = dict(no_card("0000:01:00.0"), **card("0000:02:00.0", "10de:28e0", "nvidia"))
        check("a card that a new disk moved to another address: nothing to say", [h.says("laptop-hybrid", moved, daemon=False), [c["pci"] for c in h.kept()["cards"]]],
              [None, ["0000:00:02.0", "0000:02:00.0"]])
        h = Home()
        h.look("laptop-hybrid", card("0000:01:00.0", "1002:fffe", "amdgpu"), daemon=False)
        check("on a laptop: another card in the slot of its second one, and the old one is not kept",
              [h.says("laptop-hybrid", card("0000:01:00.0", "10de:ffff", "nvidia"), daemon=False), len(h.kept()["cards"])],
              [["Graphics card: a card of NVIDIA (nvidia) in place of a card of AMD (amdgpu)"], 2])
        h = Home()
        h.look("laptop", daemon=False)
        check("on a laptop: a second card that is seen for the first time, while the first is switched off, is new and not the first",
              [h.says("laptop", dict(no_card("0000:00:02.0"), **card("0000:01:00.0", "10de:ffff", "nvidia")), daemon=False), [c["here"] for c in h.kept()["cards"]]],
              [["New graphics card: a card of NVIDIA (nvidia)"], [True, False]])

        # which card has which port: seen only while a driver has the card
        def drm(n, pci, *ports):
            d = "sys/class/drm/card%d" % n
            return dict({d + "/device": "->../../../bus/pci/devices/" + pci}, **{"%s-%s/status" % (d, p): "disconnected" for p in ports})
        def ports(kept):
            return [c["ports"] for c in kept["cards"]]
        both = dict(drm(1, "0000:00:02.0", "eDP-1", "Writeback-1"), **drm(0, "0000:01:00.0", "HDMI-A-1", "eDP-2"))
        h = Home()
        h.look("laptop", drm(1, "0000:00:02.0", "eDP-1"))
        check("ports: a card that nobody has seen on: not known", ports(h.kept()), [["DP-1", "eDP-1"], None])
        h.look("laptop-hybrid", both)
        check("ports: each card has its own", ports(h.kept()), [["DP-1", "eDP-1"], ["HDMI-A-1", "eDP-2"]])
        said, _ = h.look("laptop", drm(1, "0000:00:02.0", "eDP-1"))
        check("ports: a card that is off keeps the ports it had, cardwire knows it", [said, ports(h.kept())], [QUIET, [["DP-1", "eDP-1"], ["HDMI-A-1", "eDP-2"]]])
        h.look("laptop-hybrid", drm(1, "0000:00:02.0", "eDP-1"))
        check("ports: ... and so does one that is on without its driver", ports(h.kept())[1], ["HDMI-A-1", "eDP-2"])
        h.look("laptop-hybrid", dict(drm(1, "0000:00:02.0", "eDP-1"), **card("0000:01:00.0", "10de:ffff", "nvidia")), daemon=False)
        check("ports: another card in its slot has none of the old one's ports", ports(h.kept())[1], None)
        check("a card in no list of names is called what cardwire calls it", look("laptop-hybrid", change=card("0000:01:00.0", "10de:ffff", "nvidia"))[0]["cards"][1]["name"], "Some dGPU 4060")

        BAT = "sys/class/power_supply/BAT0/"
        none = {BAT + "type": None, BAT + "charge_control_end_threshold": None}
        h = Home()
        h.look("laptop")
        check("a battery taken out", h.says("laptop", none), ["The battery is gone"])
        check("a battery put in", h.says("laptop"), ["There is a battery now"])
        check("a battery under another name is a battery", [h.says("laptop", dict(none, **{"sys/class/power_supply/BAT1/type": "Battery"})), h.kept()["battery"]],
              [None, {"name": "BAT1", "limit": False}])
        h.look("laptop")
        said, f = h.look("laptop", dict(none, **{"proc/uptime": "12.34 40.00"}))
        check("in the first minute of a boot a battery that is not there may only be late: no news, and when to ask again", said, dict(QUIET, early=48))
        check("... the facts are those of now, the file is the last look's", [f["battery"], h.kept()["battery"]], [None, {"name": "BAT0", "limit": True}])
        said, _ = h.look("laptop", dict(none, **{"proc/uptime": "60.02 40.00"}))
        check("... and after the minute it counts", [said["news"] and said["news"]["lines"], said["early"]], [["The battery is gone"], 0])
        os.remove(h.file)
        said, f = h.look("laptop", {"proc/uptime": "12.34 40.00"})
        check("in the first minute of a boot, with no file: a first one at once, and ask again", [said, h.kept()], [dict(QUIET, early=48), f])

        nowhere = os.path.join(W, "a-file")
        open(nowhere, "w", encoding="utf-8").close()
        said, f = h.look("laptop", XDG_STATE_HOME=nowhere)
        check("a file that cannot be written: why, and the facts all the same", [said, f.get("battery")], [dict(QUIET, error="Not a directory"), {"name": "BAT0", "limit": True}])

        t = told("laptop", change=none, state=h.state)
        check("told: no source despite Arch", t.get("update"), "sources: none enabled and installed (see system_update.jsonc)")
        check("told: what is other than at the last look, and where the file is", [t.get("changed", t), t.get("kept in")], ["The battery is gone", h.file])
        t = told("laptop", change=none, state=h.state)
        check("told: nothing of it the next time", "changed" in t, False)
        check("told: that there is no file, and why", told("laptop", state=nowhere).get("kept in"), "no file: %s/lares/machine.json cannot be written (Not a directory)" % nowhere)

        # what `lares doctor --report` takes out of its text: with the names of whoever runs these cases, which are written nowhere here
        d = tempfile.mkdtemp(prefix="clean.", dir=W)
        build(d, "laptop", {BAT + "serial_number": " SN-90210X\n"})
        login, host = pwd.getpwuid(os.getuid()).pw_name, socket.gethostname()
        text = {"names": "of %s on %s, in /run/media/%s/Holiday/x" % (login, host, login), "home": "%s/.config/x and %s-old, %s/somebody/y" % (d, d, "/home"),
                "serial": "BAT0 sn-90210x", "addresses": "me.too@mail.example.org aa:bb:cc:dd:ee:ff dev_AA_BB_CC_DD_EE_FF 192.0.2.17/24 2001:db8::17 ::1",
                "ids": "UUID=00000000-1111-2222-3333-444444444444 %s" % ("0a" * 16),
                "kept": "Linux 7.3.8-arch1-1, Quickshell 0.3.2, asus::kbd_backlight, 0000:01:00.0, x.qml:12:5: at 10:12:30, a laptop at 1.25, 66e46e07a"}
        r = subprocess.run([sys.executable, "-B", doctor, "clean"], input="\n".join(text.values()) + "\n", capture_output=True, text=True, timeout=30, env=env_of(d))
        got = dict(zip(text, r.stdout.splitlines())) if r.returncode == 0 else {"error": r.stderr[-300:]}
        generic = {"arch", "archlinux", "debian", "fedora", "linux", "localhost", "nixos", "root", "ubuntu", "user"}
        for what, name in (("login", login), ("host", host)):
            if name.lower() not in generic and len(name) > 1:
                check("clean: the names of the person and the computer (%s)" % what, name.lower() in got.get("names", name).lower(), False)
        check("clean: a home is ~, somebody else's has no name", got.get("home", got), "~/.config/x and %s-old, /home/<name>/y" % d)
        check("clean: a serial number of the machine", got.get("serial"), "BAT0 <serial>")
        check("clean: addresses, of mail and of networks", got.get("addresses"), "<mail> <address> dev_<address> <address>/24 <address> <address>")
        check("clean: ids", got.get("ids"), "UUID=<id> <id>")
        check("clean: versions, places on the bus, lines and times stay", got.get("kept"), text["kept"])

        f, no = look("board", "", "Some Linux")
        check("board: named by its device tree", f["model"], {"name": "Some Pi 5", "kind": ""})
        check("board: a card that is on no bus", [(c["driver"], c["builtin"]) for c in f["cards"]], [("v3d", True)])
        check("board: nothing it does not know is an error", [f["battery"], f["threads"], f["memory"], f["names"]["wifi"]], [None, 0, 0, None])
    finally:
        shutil.rmtree(W, ignore_errors=True)
    return fails, n


if __name__ == "__main__":
    if os.environ.get("ARM") == "all":
        def one(a):
            r = subprocess.run([sys.executable, "-B", os.path.abspath(__file__)], env=dict(os.environ, ARM=a), capture_output=True, text=True)
            return r.stdout + r.stderr

        bad = 0
        with ThreadPoolExecutor(8) as pool:
            for a, said in zip(ARMS, pool.map(one, ARMS)):
                ok = any(ARMS[a][2] in x for x in said.splitlines() if x.startswith("FAIL "))
                print("ARM %s: %s" % (a, "fails as it must" if ok else "DID NOT FAIL on '%s' (%s)" % (ARMS[a][2], said[-300:])))
                bad += not ok
        print("MACHINE ARMS " + ("FAIL" if bad else "PASS"))
        sys.exit(1 if bad else 0)
    red, count = run(os.environ.get("ARM", ""))
    print("MACHINE RESULT %s (%d of %d)" % ("FAIL" if red or not count else "PASS", count - len(red), count))
    sys.exit(1 if red or not count else 0)
