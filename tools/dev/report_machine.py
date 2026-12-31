#!/usr/bin/env python3
"""report_machine.py -- a machine made from what `lares doctor --report` says of it, to try Lares on hardware that is not here.

    report_machine.py <report> <folder>     <folder>/sys and <folder>/proc in place of the kernel's, <folder>/bin with a busctl that answers as its
                                            logind and cardwire would, a hyprctl that knows its screens and a brightnessctl that turns nothing,
                                            <folder>/etc, and <folder>/env: the variables that make Lares read all this, one a line

A report is text for people, and says only what `tell_machine` (tools/shell/lares-doctor.py) tells: the rows of "this machine" are read back here,
and what they do not say (an address on the bus, a driver, a charge) gets a likely value. tools/dev/report_machines.sh proves the way back: the doctor
on the made machine prints the same rows. A part whose name is in no list on this computer (hwdata) cannot be given its number, and is said so.

Nothing on the made machine can be written to but by a program that knows the two variables. Give Lares <folder>/bin first in PATH.
"""
import glob
import json
import os
import re
import sys

HERE = os.path.dirname(os.path.realpath(__file__))
sys.path.insert(0, HERE)
import machine_cases as made  # noqa: E402

MAKERS = {"Intel": ("8086", "i915"), "NVIDIA": ("10de", "nvidia"), "AMD": ("1002", "amdgpu")}
SLOTS = {"Intel": "0000:00:02.0", "NVIDIA": "0000:01:00.0", "AMD": "0000:04:00.0"}
LIGHT = {"Intel": "intel_backlight", "NVIDIA": "nvidia_0", "AMD": "amdgpu_bl1"}


def rows(text):
    """{ row: text } of the part "this machine"."""
    out, on = {}, False
    for line in text.splitlines():
        if not line.startswith(" "):
            on = line.strip() == "this machine"
        elif on and len(line) > 15 and line[2] != " ":
            out[line[2:15].strip()] = line[15:].strip()
    return out


def plain(name):
    return re.sub(r"\s+", " ", re.sub(r"\((R|TM|C)\)|[®™©]", " ", name)).strip()


def listed(name):
    """The lists of names of this computer."""
    folders = ["/usr/share"] + (os.environ.get("XDG_DATA_DIRS") or "").split(":") + ["/run/current-system/sw/share"]
    return next((p for d in folders for p in (d + "/hwdata/" + name, d + "/misc/" + name) if d and os.path.exists(p)), "")


def number(want, vendor=None):
    """The number of a part by the name the doctor gives it, "vendor:device" and "vendor:device" of the card itself; "" when no list has it."""
    path = listed("pci.ids")
    if not path:
        return "", ""
    maker = v = d = ""
    short = want.partition(" ")[2] if vendor else want         # (the doctor puts AMD, Intel or NVIDIA before a name that has it not)
    with open(path, encoding="utf-8", errors="replace") as f:
        for line in f:
            if line.startswith("C "):
                break
            if line[0] in "#\n":
                continue
            if line[0] != "\t":
                v, maker = line[:4], plain(line[6:].strip()).split(" ")[0]
                continue
            if vendor and v != vendor:
                continue
            card = line.startswith("\t\t")
            if not card:
                d = line[1:5]
            name = (line[13:] if card else line[7:]).strip()
            inner = re.search(r"\[(.*)\]", name)
            name = plain(inner.group(1) if inner and vendor else name)
            if name in (want, short) or maker + " " + name == want:
                return v + ":" + d, line[2:11].replace(" ", ":") if card else ""
    return "", ""


def machine(said):
    """-> (files, what logind says, what cardwire knows, screens as Hyprland tells them, what could not be read back)"""
    files, lost = {}, []
    # the model
    name, _, kind = said.get("model", "").partition(", a ")
    vendor, _, product = name.partition(" ")
    files.update(made.dmi(vendor, name, {"laptop": "10", "desktop": "3"}.get(kind, "1"), board=product or name))
    # the processor and the memory
    cpu = re.match(r"(.*), (\d+) threads, (\d+) GB of memory", said.get("processor", ""))
    cpu_name, threads, memory = (cpu.group(1), int(cpu.group(2)), int(cpu.group(3))) if cpu else ("", 1, 8)
    if not cpu:
        lost.append("processor")
    files.update(made.KERNEL)
    files.update(made.proc(memory, "/swapfile file %d 0 -2\n" % ((memory + 2) * made.GB) if "hibernation" in said.get("sleep", "") else ""))
    files["proc/meminfo"] = "MemTotal:       %d kB\nMemFree:        %d kB\nMemAvailable:   %d kB" % (memory * made.GB, memory * made.GB // 4, memory * made.GB // 2)
    files["proc/cpuinfo"] = "\n\n".join("processor\t: %d\nmodel name\t: %s" % (n, cpu_name) for n in range(threads))
    files["proc/stat"] = "\n".join(["cpu  900 0 300 90000 50 0 10 0 0 0"] + ["cpu%d 90 0 30 9000 5 0 1 0 0 0" % n for n in range(threads)])
    files["proc/uptime"] = "5000.00 9000.00"
    kernel = re.search(r"Linux ([^\s,]+)", said.get("system", ""))
    files["proc/sys/kernel/osrelease"] = kernel.group(1) if kernel else "7.0.0"
    files["sys/firmware/efi/x"] = ""
    # the graphics cards, a DRM card of each that is here
    cards, cardwire = [], []
    for part in said.get("graphics", "").split("; "):
        inside, off, dock = ", in the processor" in part, ", switched off now" in part, ", in a dock" in part
        part = part.split(", ")[0]
        maker = part.split(" ")[0]
        if maker not in MAKERS:
            lost += ["graphics: " + part] if part and not part.startswith("no card") else []
            continue
        vid, driver = MAKERS[maker]
        pid, _ = number(part, vid)
        if not pid:
            lost.append("graphics: %s is in no list of names here" % part)
            pid = vid + ":ffff"
        pci = SLOTS[maker] if SLOTS[maker] not in [c["pci"] for c in cards] else "0000:%02x:00.0" % (0x40 + len(cards))
        cards.append({"pci": pci, "maker": maker, "off": off})
        if off:
            cardwire.append([part, pci, 128 + len(cards), len(cards) - 1, False, True, False, True, maker, driver, True, "0"])
        else:
            files.update(made.card(pci, pid, driver, **({"removable": "removable"} if dock else {})))
            if inside and maker == "AMD":
                files.update(made.processor_beside(pci))
    here = [c for c in cards if not c["off"]]
    # the screens: on the first card, a panel on the card that is not NVIDIA's
    main = next((c for c in here if c["maker"] != "NVIDIA"), here[0] if here else None)
    screens = []
    for n, c in enumerate(here):
        files["sys/class/drm/card%d/device" % n] = "->../../../bus/pci/devices/" + c["pci"]
    for w in re.split(r"[;,] ", said.get("screens", "").split(" (Hyprland")[0]):
        m = re.match(r"([A-Za-z]+(?:-[A-Z])?-\d+)(?: (\d+) x (\d+) at ([\d.]+))?$", w)
        if m and main:
            d = "sys/class/drm/card%d-%s/" % (here.index(main), m.group(1))
            files.update({d + "status": "connected", d + "enabled": "enabled", d + "device": "->../card%d" % here.index(main)})
            if m.group(2):
                screens.append({"name": m.group(1), "width": int(m.group(2)), "height": int(m.group(3)), "scale": float(m.group(4)), "transform": 0})
    # the battery and the mains
    battery = said.get("battery", "none")
    if battery != "none":
        d = "sys/class/power_supply/%s/" % battery.split(",")[0]
        files.update({d + "type": "Battery", d + "capacity": "64", d + "status": "Discharging", d + "uevent":
                      "POWER_SUPPLY_NAME=%s\nPOWER_SUPPLY_TYPE=Battery\nPOWER_SUPPLY_STATUS=Discharging\nPOWER_SUPPLY_PRESENT=1\nPOWER_SUPPLY_VOLTAGE_MIN_DESIGN=15480000\n"
                      "POWER_SUPPLY_VOLTAGE_NOW=15800000\nPOWER_SUPPLY_POWER_NOW=9000000\nPOWER_SUPPLY_ENERGY_FULL_DESIGN=60000000\nPOWER_SUPPLY_ENERGY_FULL=55000000\n"
                      "POWER_SUPPLY_ENERGY_NOW=35200000\nPOWER_SUPPLY_CAPACITY=64" % battery.split(",")[0]})
        files.update({"sys/class/power_supply/AC/type": "Mains", "sys/class/power_supply/AC/online": "0"})
        if "charge limit" in battery:
            files[d + "charge_control_end_threshold"] = "80"
    # the power profiles
    if said.get("profiles") == "the processor's energy preference":
        files["sys/devices/system/cpu/cpufreq/policy0/energy_performance_preference"] = "balance_performance"
    elif said.get("profiles", "none") != "none":
        words = said["profiles"].split(", ")
        files.update({"sys/firmware/acpi/platform_profile_choices": " ".join(words), "sys/firmware/acpi/platform_profile": "balanced" if "balanced" in words else words[0]})
    # the network
    net = said.get("network", "")
    files.update({"sys/class/net/lo/type": "772", "proc/net/dev": "Inter-|   Receive  |  Transmit\n face |bytes packets\n    lo: 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0"})
    if "Wi-Fi" in net:
        d, card_said = "sys/class/net/wlan0/", re.search(r"Wi-Fi \((.*?)\)(?:, |$)", net)
        files.update({d + "phy80211/x": "", d + "type": "1", d + "ifindex": "3", "proc/net/wireless": "Inter-| sta-|   Quality\n face | tus | link level noise\n wlan0: 0000   60.  -50.  -256        0      0      0      0      0        0"})
        files["proc/net/dev"] += "\n wlan0: 1000 10 0 0 0 0 0 0 1000 10 0 0 0 0 0 0"
        pid, own = number(card_said.group(1)) if card_said else ("", "")
        if pid:
            files.update({d + "device/vendor": "0x" + pid[:4], d + "device/device": "0x" + pid[5:]})
            if own:
                files.update({d + "device/subsystem_vendor": "0x" + own[:4], d + "device/subsystem_device": "0x" + own[5:]})
        elif card_said:
            lost.append("network: %s is in no list of names here" % card_said.group(1))
    if "a cable" in net:
        files.update({"sys/class/net/eth0/device/x": "", "sys/class/net/eth0/type": "1", "sys/class/net/eth0/ifindex": "2"})
        files["proc/net/dev"] += "\n  eth0: 1000 10 0 0 0 0 0 0 1000 10 0 0 0 0 0 0"
    if "Bluetooth" in net:
        files["sys/class/bluetooth/hci0/x"] = ""
    # the lights
    lights = said.get("lights", "")
    if "the panel's" in lights:
        d = "sys/class/backlight/%s/" % LIGHT[main["maker"] if main else "Intel"]
        files.update({d + "type": "raw", d + "brightness": "300", d + "actual_brightness": "300", d + "max_brightness": "600"})
    if "the keyboard's" in lights:
        files.update({"sys/class/leds/platform::kbd_backlight/brightness": "1", "sys/class/leds/platform::kbd_backlight/max_brightness": "3"})
    files["sys/class/leds/input4::capslock/brightness"] = "0"
    files["sys/bus/usb/devices/usb1/idVendor"] = "1d6b"
    sleep = said.get("sleep", "")
    logind = {} if "not known" in sleep else {"CanSuspend": "yes" if "suspend" in sleep.split("neither")[0] else "na", "CanHibernate": "yes" if "hibernation" in sleep.split("neither")[0] else "na"}
    return files, logind, cardwire, screens, lost


def write(root, said):
    files, logind, cardwire, screens, lost = machine(said)
    made.MACHINES["reported"] = (files, logind, cardwire or None)
    made.build(root, "reported")
    os.makedirs(os.path.join(root, "etc/sddm.conf.d"))
    system = said.get("system", "").split(", Linux")[0]
    family = next((i for w, i in (("arch", "arch"), ("cachyos", "arch"), ("endeavour", "arch"), ("manjaro", "arch"), ("debian", "debian"), ("ubuntu", "ubuntu"), ("fedora", "fedora"),
                                  ("suse", "opensuse"), ("nixos", "nixos")) if w in system.lower()), "linux")
    with open(os.path.join(root, "etc/os-release"), "w", encoding="utf-8") as f:
        f.write('ID=%s\nNAME="%s"\n' % (family, system))
    if "logs in by itself" in said.get("login", ""):
        with open(os.path.join(root, "etc/sddm.conf.d/autologin.conf"), "w", encoding="utf-8") as f:
            f.write("[Autologin]\nUser=somebody\nSession=hyprland\n")
    for name, text in (("hyprctl", "case \"$*\" in *monitors*) cat <<'M'\n%s\nM\n;; *) exit 1 ;; esac" % json.dumps(screens)), ("brightnessctl", "exit 0")):
        p = os.path.join(root, "bin", name)
        with open(p, "w", encoding="utf-8") as f:
            f.write("#!/bin/sh\n%s\n" % text)
        os.chmod(p, 0o755)
    with open(os.path.join(root, "env"), "w", encoding="utf-8") as f:
        f.write("LARES_SYSFS_ROOT=%s/sys\nLARES_PROC_ROOT=%s/proc\nLARES_OS_RELEASE=%s/etc/os-release\nLARES_ROOT_PREFIX=%s\n" % ((root,) * 4))
    return lost


def main(argv):
    if len(argv) != 2:
        print(__doc__, file=sys.stderr)
        return 2
    with open(argv[0], encoding="utf-8") as f:
        said = rows(f.read())
    if "model" not in said or "graphics" not in said:
        print("report_machine: %s has no \"this machine\" of lares doctor in it" % argv[0], file=sys.stderr)
        return 1
    root = os.path.abspath(argv[1])
    if glob.glob(os.path.join(root, "*")):
        print("report_machine: %s is not empty" % root, file=sys.stderr)
        return 1
    for w in write(root, said):
        print("report_machine: not made as reported: " + w, file=sys.stderr)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
