"""machine.py -- what this machine IS: the one reader of its hardware (`lares doctor`, `lares init`; the shell has it from the file, Machine.qml).

    Machine().facts(...)   -> the facts, plain data that goes into JSON as it is
    cannot(facts)          -> { "<module>.<ability>": why }: what can never work here, worked out from the facts alone
    last()                 -> the machine file: the facts and `cannot` as `lares doctor` last found them (it alone writes them: lares-doctor.py)
    pairs(old, new)        -> which built-in graphics card of one look is which of another

A FACT is measured, and holds until the hardware or the system under Lares changes: never a level, a mode or anything else of this minute, and
nothing a program says that can be installed at any time (`lares setup` looks for those). Nothing in it is private: no name of a person, a
computer or a network, no address, no serial number.

    version     1; raise it when a key changes its meaning: the file of another version is replaced without a word
    model       { name, kind }       kind: laptop, desktop or "" (the chassis says neither, and there is nothing to tell by)
    names       { cpu, board, gpus: [{ pci, vendor, name }], wifi: { id, maker, name, sub } | null }     raw words (HardwareNames.js makes the short names)
    threads, memory                  of the processor; bytes
    cards       [{ pci, id, name, driver, builtin, separate, here, ports }]   the graphics cards. builtin: false for one in a dock. separate: a card
                                     of its own, false for graphics in the processor. here: on the bus (a laptop's integrated mode takes one off it:
                                     then only the graphics daemon knows it). ports: its sockets and panels by name, null while no driver has the
                                     card (the machine file keeps what the last look saw)
    gpuModes    the graphics modes cardwire offers, by its own names; [] without it
    panel       the connector of the machine's own panel, "" with none;  connectors: every one there is
    battery     { name, limit } | null    limit: it can be told where to stop charging
    profiles    the firmware's power profiles, in the kernel's words
    epp         the processor takes an energy preference: power-profiles-daemon makes profiles of that where the firmware has none
    wifi, wired, bluetooth           is there a card, a socket, an adapter
    backlights, keyboardLight        their names in /sys
    sleep       { suspend, hibernate }    logind's word for each: yes, challenge, no, na, "" (it does not answer); swap: bytes on a disk;
                kernel: the kernel can write the memory to a disk; resume: something says where it is read back from
    system      { family, name, marks, kernel, autologin }   family: arch debian fedora suse nixos or ""; marks: what an icon theme may call its own
                mark, the best name first; autologin: SDDM logs somebody in by itself

LARES_SYSFS_ROOT stands in for /sys and LARES_PROC_ROOT for /proc; what is asked of a program is asked of the one on PATH.
"""
import glob
import json
import os
import re
import subprocess

import atomic

HERE = os.path.dirname(os.path.realpath(__file__))
VERSION = 1
FILE = os.path.join(os.environ.get("XDG_STATE_HOME") or os.path.join(os.path.expanduser("~"), ".local/state"), "lares/machine.json")
CARDWIRE = "org.opengamingcollective.cardwire"
CARDWIRE_MODES = ("Integrated", "Hybrid", "Manual", "Smart")
# what a maker leaves in a field nobody filled in
UNNAMED = re.compile(r"^(to be filled by.*|system (product name|manufacturer|version)|default string|not (applicable|specified|available)|o\.?e\.?m\.?|none|"
                     r"unknown|undefined|invalid|[-x0. ]*)$", re.I)
# SMBIOS chassis types (7.4.1)
LAPTOPS = {"8", "9", "10", "11", "14", "30", "31", "32"}
DESKTOPS = {"3", "4", "5", "6", "7", "13", "15", "16", "17", "23", "24", "35", "36"}


class Machine:
    def __init__(self, sysfs=None, proc=None):
        self.sys = sysfs or os.environ.get("LARES_SYSFS_ROOT") or "/sys"
        self.proc = proc or os.environ.get("LARES_PROC_ROOT") or "/proc"

    # ---- reading
    def read(self, path):
        """A small file's text, "" where there is none: `path` under /sys, or absolute."""
        try:
            with open(os.path.join(self.sys, path), encoding="utf-8", errors="replace") as f:
                return f.read().strip()
        except OSError:
            return ""

    def find(self, pattern):
        return sorted(glob.glob(os.path.join(self.sys, pattern)))

    @staticmethod
    def ask(*argv):
        """What a program prints, "" when it is not there, fails or does not answer."""
        try:
            return subprocess.run(argv, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, timeout=3, check=True).stdout.decode("utf-8", "replace")
        except (OSError, subprocess.SubprocessError):
            return ""

    def bus(self, name, path, iface, method):
        """A method of the system bus that takes nothing: its answer's values, [] without one."""
        try:
            return json.loads(self.ask("busctl", "--system", "--json=short", "--timeout=2", "call", name, path, iface, method))["data"]
        except (ValueError, KeyError, TypeError):
            return []

    # ---- the parts
    def model(self):
        d = "class/dmi/id/"
        said = [self.read(d + f) for f in ("sys_vendor", "product_name", "product_family", "board_vendor", "board_name", "chassis_type")]
        vendor, product, family, board_vendor, board, chassis = ["" if UNNAMED.match(s) else s for s in said]
        name = family if vendor.lower() == "lenovo" and family else product      # Lenovo's product name is an order number
        if not name:
            vendor, name = board_vendor or vendor, board
        maker = re.sub(r",?\s+(inc|corp(oration)?|co|ltd|limited|computer|gmbh|international)\b\.?,?", "", vendor, flags=re.I).strip(" ,")
        if maker and not name.lower().startswith(maker.lower()[:4]):
            name = (maker + " " + name).strip()
        name = name or self.read("firmware/devicetree/base/model").strip("\0")
        return {"name": name, "kind": "laptop" if chassis in LAPTOPS else "desktop" if chassis in DESKTOPS else ""}

    def os_release(self):
        """(the system's own name and those of what it is like, the nearest first; the icon it calls its logo)."""
        said = dict(re.findall(r'^(ID|ID_LIKE|LOGO)=["\']?([^"\'\n]*)', self.read(os.environ.get("LARES_OS_RELEASE") or "/etc/os-release"), re.M))
        own = said.get("ID", "")
        return [i for i in dict.fromkeys([own, own.split("-")[0]] + said.get("ID_LIKE", "").split()) if i], said.get("LOGO", "")

    def marks(self):
        ids, logo = self.os_release()
        return [n for n in dict.fromkeys([logo] + ["distributor-logo-" + i for i in ids]) if n]

    def names(self):
        """The raw words the parts are called by (tools/lib/hardware_names.sh)."""
        out = {"cpu": "", "board": "", "gpus": [], "wifi": None}
        for line in self.ask(os.path.join(HERE, "hardware_names.sh"), self.sys, os.path.join(self.proc, "cpuinfo")).splitlines():
            f = [w.strip() for w in line.split("\t")] + [""] * 4
            if f[0] in ("cpu", "board"):
                out[f[0]] = f[1]
            elif f[0] == "gpu":
                out["gpus"].append({"pci": f[1], "vendor": f[2], "name": f[3]})
            elif f[0] == "wifi":
                out["wifi"] = {"id": f[1], "maker": f[2], "name": f[3], "sub": f[4]}
        return out

    def driver(self, device):
        return os.path.basename(os.path.realpath(os.path.join(device, "driver"))) if os.path.exists(os.path.join(device, "driver")) else ""

    def ports(self):
        """{ the folder of a card's device: the names of its connectors }, for the cards a driver has."""
        out = {}
        for d in self.find("class/drm/card*"):
            if re.fullmatch(r"card\d+", os.path.basename(d)):
                names = [os.path.basename(c)[len(os.path.basename(d)) + 1:] for c in self.find("class/drm/%s-*" % os.path.basename(d))]
                out[os.path.realpath(os.path.join(d, "device"))] = [n for n in names if not n.startswith("Writeback")]
        return out

    def separate(self, d):
        """Is the graphics device in folder `d` a card of its own? NVIDIA makes no other kind for these machines. Intel's and AMD's in a processor is on
        the processor's own bus 00, or (AMD, newer) shares its device with parts of the processor, whose maker is AMD the processor maker (1022)."""
        maker, pci = self.read(os.path.join(d, "vendor")), os.path.basename(d)
        if maker in ("0x1002", "0x8086"):
            return pci.split(":")[1] != "00" and not any(self.read(os.path.join(s, "vendor")) == "0x1022" for s in self.find("bus/pci/devices/%s.*" % pci.split(".")[0]))
        return maker == "0x10de"

    def cards(self, names):
        """The graphics cards: those on the bus, a chip's own that is on none (an ARM machine), and what cardwire knows beside them."""
        out, ports = [], self.ports()
        for d in self.find("bus/pci/devices/*"):
            if not self.read(os.path.join(d, "class")).startswith("0x03"):
                continue
            pci = os.path.basename(d)
            out.append({"pci": pci, "id": ":".join(self.read(os.path.join(d, k))[2:] for k in ("vendor", "device")),
                        "name": next((g["name"] for g in names["gpus"] if g["pci"] == pci), ""), "driver": self.driver(d),
                        "builtin": self.read(os.path.join(d, "removable")) != "removable", "separate": self.separate(d), "here": True, "ports": ports.get(os.path.realpath(d))})
        for d in self.find("class/drm/card*"):
            dev = os.path.realpath(os.path.join(d, "device"))
            drv = self.driver(dev)
            if re.fullmatch(r"card\d+", os.path.basename(d)) and drv not in ("", "evdi", "vkms", "udl") and "/pci" not in dev:
                out.append({"pci": "", "id": "", "name": "", "driver": drv, "builtin": True, "separate": False, "here": True, "ports": ports.get(dev)})
        for n in range(8):
            v = self.bus(CARDWIRE, "/org/opengamingcollective/cardwire/Gpu/%d" % n, CARDWIRE + ".Gpu", "GetDevice")
            v = v[0] if len(v) == 1 and isinstance(v[0], list) else v
            if len(v) < 10:
                break
            known = next((c for c in out if c["pci"] == v[1]), None)
            if known:
                known["name"] = known["name"] or v[0]
            else:
                out.append({"pci": v[1], "id": "", "name": v[0], "driver": v[9], "builtin": True, "separate": True, "here": False, "ports": None})
        return out

    def gpu_modes(self):
        v = self.bus(CARDWIRE, "/org/opengamingcollective/cardwire", CARDWIRE + ".Mode", "AvailableModes")
        return [CARDWIRE_MODES[n] for n in (v[0] if v and isinstance(v[0], list) else []) if n in range(4)]

    def connectors(self):
        """[(name, connected)] of every socket and panel."""
        out = [(re.sub(r"^card\d+-", "", os.path.basename(d)), self.read(os.path.join(d, "status")) == "connected") for d in self.find("class/drm/card*-*")]
        return [c for c in out if not c[0].startswith("Writeback")]

    def panel(self):
        """The machine's own panel: eDP, LVDS or DSI with something on it (a card lists connectors that have no panel)."""
        return next((n for n, on in self.connectors() if on and re.match(r"(eDP|LVDS|DSI)-", n)), "")

    def battery(self):
        """The machine's own battery (a mouse's or a keyboard's says scope Device)."""
        for d in self.find("class/power_supply/*"):
            if self.read(os.path.join(d, "type")) == "Battery" and self.read(os.path.join(d, "scope")) != "Device":
                return {"name": os.path.basename(d), "limit": os.path.exists(os.path.join(d, "charge_control_end_threshold"))}
        return None

    def profiles(self):
        files = ["firmware/acpi/platform_profile_choices"] + self.find("class/platform-profile/*/choices")
        return next((w for w in (self.read(f).split() for f in files) if w), [])

    def sleep(self):
        says = {k: (self.bus("org.freedesktop.login1", "/org/freedesktop/login1", "org.freedesktop.login1.Manager", m) or [""])[0]
                for k, m in (("suspend", "CanSuspend"), ("hibernate", "CanHibernate"))}
        # "inhibited" is this minute's (a program holds the machine awake, Lares itself in its hard idle mode): it can
        says = {k: "yes" if "inhibit" in v else v for k, v in says.items()}
        swaps = [w.split() for w in self.read(os.path.join(self.proc, "swaps")).splitlines()[1:]]
        cmdline = self.read(os.path.join(self.proc, "cmdline")).split()
        return dict(says, swap=sum(int(w[2]) * 1024 for w in swaps if len(w) > 2 and "/zram" not in w[0]),
                    kernel="disk" in self.read("power/state").split() and "disabled" not in self.read("power/disk"),
                    resume=any(w.startswith("resume=") for w in cmdline) or os.path.isdir(os.path.join(self.sys, "firmware/efi")))

    def uptime(self):
        """Seconds since the machine started; a long time where nothing says so."""
        said = re.match(r"\d+", self.read(os.path.join(self.proc, "uptime")))
        return int(said.group()) if said else 10 ** 9

    def facts(self, family="", name="", autologin=False):
        names = self.names()
        net = self.find("class/net/*")
        wifi = [d for d in net if os.path.exists(os.path.join(d, "phy80211"))]
        lights = [os.path.basename(d) for d in self.find("class/leds/*")]
        memory = re.search(r"^MemTotal:\s*(\d+)", self.read(os.path.join(self.proc, "meminfo")), re.M)
        return {
            "version": VERSION,
            "model": self.model(),
            "names": names,
            "threads": len(re.findall(r"^processor\s*:", self.read(os.path.join(self.proc, "cpuinfo")), re.M)),
            "memory": int(memory.group(1)) * 1024 if memory else 0,
            "cards": self.cards(names),
            "gpuModes": self.gpu_modes(),
            "panel": self.panel(),
            "connectors": [n for n, _ in self.connectors()],
            "battery": self.battery(),
            "profiles": self.profiles(),
            "epp": bool(self.find("devices/system/cpu/cpufreq/policy*/energy_performance_preference")),
            "wifi": bool(wifi),
            "wired": any(os.path.exists(os.path.join(d, "device")) and d not in wifi and self.read(os.path.join(d, "type")) == "1" for d in net),
            "bluetooth": bool(self.find("class/bluetooth/hci*")),
            "backlights": [os.path.basename(d) for d in self.find("class/backlight/*")],
            "keyboardLight": next((n for n in lights if "kbd_backlight" in n), ""),
            "sleep": self.sleep(),
            "system": {"family": family, "name": name, "marks": self.marks(), "kernel": self.read(os.path.join(self.proc, "sys/kernel/osrelease")), "autologin": autologin},
        }


def last():
    """What the machine file says, None when there is nothing to go by: no file, a broken one, one of another version."""
    f = atomic.read_json(FILE)
    return f if isinstance(f, dict) and f.get("version") == VERSION else None


def pairs(old, new):
    """The built-in graphics cards of two looks side by side: [(old, new)], None where a look has no card for it. The same card has the same id, also at
    another address: a new disk can move it. Then its place decides: a card that is switched off has no id there, and one with another id is another card
    in that slot. What is left on a desktop is a card in another slot for the one that was; a laptop's cards are soldered in, so there it is none."""
    was, now = ([c for c in f["cards"] if c["builtin"]] for f in (old, new))
    out = []
    for same in (lambda a, b: a["id"] == b["id"] != "", lambda a, b: (a["pci"] or a["driver"]) == (b["pci"] or b["driver"]), lambda a, b: new["model"]["kind"] != "laptop"):
        for a in list(was):
            b = next((b for b in now if same(a, b)), None)
            if b:
                was.remove(a)
                now.remove(b)
                out.append((a, b))
    return out + [(a, None) for a in was] + [(None, b) for b in now]


def _gb(n):
    return "%d GB" % round(n / 2 ** 30) if n >= 2 ** 30 else "%d MB" % round(n / 2 ** 20)


def no_hibernation(f):
    """Why logind says it cannot, the first thing that is missing: logind says only that it cannot."""
    s = f["sleep"]
    if not s["kernel"]:
        return "this kernel does not write the memory to a disk (built or started without it, or locked by Secure Boot)"
    if not s["swap"]:
        return "there is no swap on a disk for the memory to go to"
    if s["swap"] < f["memory"] // 2:
        return "the swap on the disk (%s) is small for the memory (%s)" % (_gb(s["swap"]), _gb(f["memory"]))
    if not s["resume"]:
        return "no boot option says where the memory is read back from (resume=)"
    return "the system does not allow it" if s["hibernate"] == "no" else "the system says it cannot"


def cannot(f):
    """What can never work on this machine, each with a line that says so and why. What is not named works, or lacks no more than a program
    or a step of set-up.

        power.suspend  power.hibernate  silicon.battery  silicon.limit  silicon.profiles  silicon.gpu  aerial.wifi  aerial.wired
        aerial.bluetooth  panorama.cast  osd.panel  osd.keyboard  update.update  snapshots.update  lock.boot
    """
    s, name = f["sleep"], f["system"]["name"] or "this system"
    out = {
        "power.suspend": s["suspend"] in ("na", "no") and "no sleep: the %s" % ("system does not allow it" if s["suspend"] == "no" else "kernel and the firmware offer none"),
        "power.hibernate": s["hibernate"] in ("na", "no") and "no hibernation: " + no_hibernation(f),
        "silicon.battery": not f["battery"] and "no battery",
        "silicon.limit": not f["battery"] and "no battery" or not f["battery"]["limit"] and "no charge limit: the battery's driver takes none",
        "silicon.profiles": not f["profiles"] and not f["epp"] and "no power profiles: neither the firmware nor the processor offers any",
        "silicon.gpu": sum(c["builtin"] for c in f["cards"]) < 2 and "no graphics modes: they take two graphics cards in the machine itself",
        "aerial.wifi": not f["wifi"] and "no Wi-Fi card",
        "aerial.wired": not f["wired"] and "no socket for a cable",
        "aerial.bluetooth": not f["bluetooth"] and "no Bluetooth adapter",
        "panorama.cast": not f["wifi"] and "no casting to a TV: it goes over Wi-Fi, and there is no card for it",
        "osd.panel": not f["backlights"] and "no panel with a light of its own",
        "osd.keyboard": not f["keyboardLight"] and "no light in the keyboard",
        "update.update": f["system"]["family"] != "arch" and "no native Arch updates on %s" % name,
        "snapshots.update": f["system"]["family"] != "arch" and "no snapshot before an update: pacman starts it, and %s has none" % name,
        "lock.boot": not f["system"]["autologin"] and "no lock at boot: the login asks for the password itself",
    }
    return {k: why for k, why in out.items() if why}
