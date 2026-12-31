#!/usr/bin/env python3
"""A stand-in for power-profiles-daemon on a PRIVATE session bus (the silicon probes; it refuses any other bus).

It answers org.freedesktop.UPower.PowerProfiles as power-profiles-daemon 0.30 did on made-up machines (its replies, its refusals and the words of
its errors were read from the real one), and org.lares.PpdStub is how a test drives it:

    Own(b)          take the name, or let it go (the daemon starts, or is gone)
    Machine(s)      firmware | cpu (an energy preference and no more) | nothing (no driver: two profiles that do nothing) | tuned (Fedora's tuned-ppd)
    Outside(s)      another program, or the laptop's key, switches the profile
    Deny(b)         polkit says no from here on
    Ignore(b)       a switch is answered with yes and not done
    Delay(u ms)     every switch takes this long to answer
    Quit()

PPD_STUB_LOG=<file>: one `<ms> SET <profile>` per switch that arrives, with REFUSED behind one that was refused. `ppd-stub ready` on stdout once it is up; the name
itself is not taken before Own(true).
"""
import os
import sys
import time

import gi

gi.require_version("Gio", "2.0")
from gi.repository import Gio, GLib

NAME = "org.freedesktop.UPower.PowerProfiles"
PATH = "/org/freedesktop/UPower/PowerProfiles"
CTL = "org.lares.PpdStub"
XML = """<node><interface name="%s">
<property name="ActiveProfile" type="s" access="readwrite"/><property name="PerformanceDegraded" type="s" access="read"/>
<property name="Profiles" type="aa{sv}" access="read"/><property name="ActiveProfileHolds" type="aa{sv}" access="read"/><property name="Version" type="s" access="read"/>
</interface><interface name="%s">
<method name="Own"><arg type="b" direction="in"/></method><method name="Machine"><arg type="s" direction="in"/></method>
<method name="Outside"><arg type="s" direction="in"/></method><method name="Deny"><arg type="b" direction="in"/></method>
<method name="Ignore"><arg type="b" direction="in"/></method><method name="Delay"><arg type="u" direction="in"/></method><method name="Quit"/>
</interface></node>""" % (NAME, CTL)
MACHINES = {
    "firmware": [("power-saver", {"PlatformDriver": "platform_profile"}), ("balanced", {"PlatformDriver": "platform_profile"}), ("performance", {"PlatformDriver": "platform_profile"})],
    "cpu": [(p, {"CpuDriver": "intel_pstate", "PlatformDriver": "placeholder", "Driver": "multiple"}) for p in ("power-saver", "balanced", "performance")],
    "nothing": [(p, {"PlatformDriver": "placeholder"}) for p in ("power-saver", "balanced")],
    "tuned": [(p, {"Driver": "tuned"}) for p in ("power-saver", "balanced", "performance")],
}

state = {"active": "balanced", "machine": "firmware", "deny": False, "ignore": False, "delay": 0, "own": 0}
loop = GLib.MainLoop()
if not os.environ.get("DBUS_SESSION_BUS_ADDRESS", "").startswith("unix:path=/tmp/dbus-"):
    sys.exit("ppd_stub: no private bus in the environment")
bus = Gio.bus_get_sync(Gio.BusType.SESSION, None)


def props():
    row = lambda p, d: dict({"Profile": GLib.Variant("s", p)}, **{k: GLib.Variant("s", v) for k, v in d.items()})
    return {"ActiveProfile": GLib.Variant("s", state["active"]), "PerformanceDegraded": GLib.Variant("s", ""), "Version": GLib.Variant("s", "0.30"),
            "Profiles": GLib.Variant("aa{sv}", [row(*m) for m in MACHINES[state["machine"]]]), "ActiveProfileHolds": GLib.Variant("aa{sv}", [])}


def changed(*names):
    now = props()
    bus.emit_signal(None, PATH, "org.freedesktop.DBus.Properties", "PropertiesChanged", GLib.Variant("(sa{sv}as)", (NAME, {n: now[n] for n in names}, [])))


def log(text):
    if os.environ.get("PPD_STUB_LOG"):
        with open(os.environ["PPD_STUB_LOG"], "a", encoding="utf-8") as f:
            f.write("%d %s\n" % (time.time() * 1000, text))


def switch(word):
    if word not in [p for p, _ in MACHINES[state["machine"]]]:
        return "Invalid profile name '%s'" % word
    if state["deny"]:
        return "Access denied"
    if not state["ignore"] and word != state["active"]:
        state["active"] = word
        changed("ActiveProfile")
    return ""


def answer_switch(inv, word):
    why = switch(word)
    log("SET %s%s" % (word, " REFUSED " + why if why else ""))
    if why:
        inv.return_dbus_error("org.freedesktop.DBus.Error.AccessDenied" if state["deny"] else "org.freedesktop.DBus.Error.InvalidArgs", why)
    else:
        inv.return_value(None)
    return False


def on_call(_c, _sender, _path, iface, method, args, inv):
    a = args.unpack()
    if iface == "org.freedesktop.DBus.Properties":
        if method == "GetAll":
            inv.return_value(GLib.Variant("(a{sv})", (props(),)))
        elif method == "Get":
            inv.return_value(GLib.Variant("(v)", (props()[a[1]],)))
        else:
            GLib.timeout_add(max(1, state["delay"]), answer_switch, inv, a[2])
        return
    if method == "Own":
        if a[0] and not state["own"]:
            state["own"] = Gio.bus_own_name_on_connection(bus, NAME, 0, None, None)
        elif not a[0] and state["own"]:
            Gio.bus_unown_name(state["own"])
            state["own"] = 0
    elif method == "Machine":
        state["machine"] = a[0]
        changed("Profiles")
    elif method == "Outside":
        state["active"] = a[0]
        changed("ActiveProfile")
    elif method == "Quit":
        GLib.timeout_add(50, loop.quit)
    else:
        state[method.lower()] = a[0]
    inv.return_value(None)


node = Gio.DBusNodeInfo.new_for_xml(XML)
bus.register_object(PATH, node.lookup_interface(NAME), on_call, None, None)
bus.register_object("/org/lares/ppd_stub", node.lookup_interface(CTL), on_call, None, None)
Gio.bus_own_name_on_connection(bus, CTL, 0, lambda *_: print("ppd-stub ready", flush=True), lambda *_: loop.quit())
loop.run()
