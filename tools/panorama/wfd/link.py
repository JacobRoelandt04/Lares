"""The Wi-Fi side of a cast: the laptop's own connection (its age, the roaming lock), finding the TV and the direct link to it.

THE CARD. The Intel driver pairs only while the laptop's own Wi-Fi has connected ONCE since the driver was attached: after a second connection (a roam,
a resume, any reconnect) the next pairing crashes the firmware (ADVANCED_SYSASSERT 0x2000341B; 71 pairings read back: CAST.md "The law of the card").
Time heals nothing and neither does the radio's off and on; attaching the driver anew does, which is also what the crash itself ends in. So `clean`
is asked before a pairing, `renew` attaches the driver anew where the root step is installed (`lares setup` R9), and nothing here ever reconnects the
laptop's Wi-Fi. No roaming while a cast lives: that authentication crashes it as well.
THE LOCK is the current network's `bssid` in wpa_supplicant's memory: set and taken off without a reconnect, unknown to NetworkManager, and gone by
itself at the next connection, so a cast that dies leaves nothing to repair.
THE TV needs some seconds to close a link. Asked again within the first one it takes the pairing, drops it, and then answers nobody for minutes
(2026-12-23: 0.6 s after; 10 to 12 s after, 10 of 10 paired). So the end of a link is written down (`ended`), for the next run too, and `rest` says
how long to wait.
THE LINK is bound to this program's bus connection ('bind-activation'): NetworkManager takes it down when the program is gone, however it went.
"""
import os
import re
import socket
import subprocess
import time

from gi.repository import Gio, GLib

NM = "org.freedesktop.NetworkManager"
NM_PATH = "/org/freedesktop/NetworkManager"
WPA = "fi.w1.wpa_supplicant1"
WPA_PATH = "/fi/w1/wpa_supplicant1"
PROPS = "org.freedesktop.DBus.Properties"
TYPE_P2P = 30
ACTIVE_UP, ACTIVE_DOWN = 2, 4
UNIT = "lares-wifi-renew.service"
SYSNET = os.environ.get("LARES_CAST_SYSNET") or os.path.join(os.environ.get("LARES_SYSFS_ROOT") or "/sys", "class/net")


class LinkError(Exception):
    pass


class WifiWatch:
    """Observe short Wi-Fi losses, including a failed roam that returns to the same AP.

    NetworkManager can keep the connection active throughout. The supplicant's network
    object identifies the original profile for the lifetime of that supplicant.
    """
    IFACE = WPA + ".Interface"

    def __init__(self, link, path):
        self.link, self.path = link, path
        self.owner = link.call("org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus",
                               "GetNameOwner", GLib.Variant("(s)", (WPA,)))[0]
        self.lost = None
        self.network = self.get("CurrentNetwork")
        self.state = self.get("State")
        self.subscription = link.bus.signal_subscribe(self.owner, PROPS, "PropertiesChanged", path, self.IFACE, 0, self.changed)

    def get(self, name):
        return self.link.get(self.owner, self.path, self.IFACE, name)

    def changed(self, _bus, _sender, _path, _iface, _signal, params):
        state = params.unpack()[1].get("State")
        if state is None:
            return
        if self.state in ("completed", "scanning") and state in ("disconnected", "authenticating", "associating"):
            self.lost = time.monotonic()
            self.link.log("Wi-Fi interrupted")
        self.state = state

    def interrupted(self, since):
        # A failed roam can finish several seconds before Sunshine reports the loss.
        return self.lost is not None and self.lost >= since and time.monotonic() - self.lost <= 8

    def same_network(self):
        return self.get("State") == "completed" and self.get("CurrentNetwork") == self.network

    def close(self):
        self.link.bus.signal_unsubscribe(self.subscription)


def watch_wifi(loop, name, log):
    """Optional and read-only. Without reliable events a client disconnect ends the cast."""
    if name.startswith("wl"):
        try:
            link = Link(loop, log)
            path = link.wpa_interface(name)
            if path:
                watch = WifiWatch(link, path)
                if watch.network and watch.network != "/" and watch.state == "completed":
                    return watch
                watch.close()
        except GLib.Error:
            pass
        log("Wi-Fi interruption detection unavailable")
    return None


def groups():
    """The Wi-Fi Direct group interfaces there are (p2p-wlan0-0; the p2p-dev-* device is no netdev)."""
    try:
        return sorted(n for n in os.listdir(SYSNET) if n.startswith("p2p-") and not n.startswith("p2p-dev"))
    except OSError:
        return []


def wfd_source_ie(port):
    """The Wi-Fi Display element of a source: device information (a source, a session is free), the port of its RTSP server, 200 Mbit/s."""
    return bytes([0, 0, 6, 0x00, 0x10, port >> 8, port & 0xff, 0x00, 0xc8])


def wfd_sink(ies):
    """True when a peer's Wi-Fi Display element says it takes a picture (primary or secondary sink, or both roles)."""
    i = 0
    while i + 3 <= len(ies):
        size = ies[i + 1] << 8 | ies[i + 2]
        if ies[i] == 0 and size >= 6 and i + 3 + size <= len(ies):
            return (ies[i + 4] & 3) != 0
        i += 3 + size
    return False


class Link:
    def __init__(self, loop, log=lambda text: None, note=""):
        """`note`: the file the end of the last link is kept in."""
        self.loop, self.log, self.note = loop, log, note
        address = os.environ.get("DBUS_SYSTEM_BUS_ADDRESS")
        self.bus = Gio.bus_get_sync(Gio.BusType.SYSTEM, None) if not address else Gio.DBusConnection.new_for_address_sync(
            address, Gio.DBusConnectionFlags.AUTHENTICATION_CLIENT | Gio.DBusConnectionFlags.MESSAGE_BUS_CONNECTION, None, None)
        self.locked = None          # the wpa_supplicant network this run locked
        self.intent = None          # (interface path, the GO intent before)
        self.active = ""

    # ---- the bus
    def call(self, dest, path, iface, method, args=None, timeout=5.0):
        return self.bus.call_sync(dest, path, iface, method, args, None, Gio.DBusCallFlags.NONE, int(timeout * 1000), None).unpack()

    def get(self, dest, path, iface, prop):
        """A property, or None when the object (or the right to read it) is not there."""
        try:
            return self.call(dest, path, PROPS, "Get", GLib.Variant("(ss)", (iface, prop)), 3)[0]
        except GLib.Error:
            return None

    def put(self, dest, path, iface, prop, value):
        self.call(dest, path, PROPS, "Set", GLib.Variant("(ssv)", (iface, prop, value)), 3)

    def nm(self, path, iface, prop):
        return self.get(NM, path, NM + "." + iface, prop)

    # ---- the devices (looked up anew each time: a firmware crash replaces them)
    def p2p_device(self):
        for d in self.nm_devices():
            if self.nm(d, "Device", "DeviceType") == TYPE_P2P:
                return d
        return ""

    def nm_devices(self):
        try:
            return self.call(NM, NM_PATH, NM, "GetDevices")[0]
        except GLib.Error:
            return []

    def station(self):
        """The laptop's own Wi-Fi interface beside the direct one ("wlan0" of "p2p-dev-wlan0")."""
        d = self.p2p_device()
        name = self.nm(d, "Device", "Interface") if d else None
        return re.sub(r"^p2p-dev-", "", name or "")

    def station_now(self):
        """(access point, seconds connected) of the laptop's own connection, or None."""
        dev = self.station()
        if not dev:
            return None
        try:
            text = subprocess.run(["iw", "dev", dev, "station", "dump"], stdin=subprocess.DEVNULL, capture_output=True, timeout=3).stdout.decode("utf-8", "replace")
        except (OSError, subprocess.TimeoutExpired):
            return None
        ap, age = re.search(r"^Station (\S+)", text, re.M), re.search(r"connected time:\s*(\d+)", text)
        return (ap.group(1).lower(), int(age.group(1))) if ap and age else None

    def clean(self):
        """False when this card would crash at the next pairing, by the kernel's own log; None when that cannot be told."""
        dev = self.station()
        if os.path.basename(os.path.realpath(os.path.join(SYSNET, dev, "device/driver"))) != "iwlwifi":
            return True
        try:
            text = subprocess.run(["journalctl", "-q", "-b", "--no-pager", "-o", "cat", "_TRANSPORT=kernel"], stdin=subprocess.DEVNULL, capture_output=True,
                                  timeout=5).stdout.decode("utf-8", "replace")
        except (OSError, subprocess.TimeoutExpired):
            return None
        attached = text.rfind("Detected Intel(R) Wi-Fi")
        if attached < 0:
            return None
        return len(re.findall(r"^%s: associated$" % re.escape(dev), text[attached:], re.M)) <= 1

    def renew(self, seconds):
        """Attach the driver anew (a root oneshot the user installed and may start: tools/shell/root/lares-wifi-renew). Why not, or "" once the Wi-Fi is back."""
        try:
            if subprocess.run(["systemctl", "cat", UNIT], stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=5).returncode:
                return "the root step R9 is not installed"
            p = subprocess.Popen(["systemctl", "--no-ask-password", "start", UNIT], stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE)
        except (OSError, subprocess.TimeoutExpired) as e:
            return "systemctl: %s" % e
        if self.loop.wait(lambda: p.poll() is not None, 10) is None or p.returncode:
            return "%s did not run: %s" % (UNIT, (p.stderr.read().decode("utf-8", "replace").strip() if p.returncode else "still busy")[:120])
        self.locked = None
        return "" if self.loop.wait(self.ready, seconds) else "the Wi-Fi did not come back in %d s" % seconds

    def ready(self):
        """The laptop is connected and the direct device is there."""
        return self.station_now() is not None and bool(self.p2p_device())

    # ---- wpa_supplicant
    def wpa_interface(self, name):
        for p in self.get(WPA, WPA_PATH, WPA, "Interfaces") or []:
            if self.get(WPA, p, WPA + ".Interface", "Ifname") == name:
                return p
        return ""

    def lock(self):
        """Keep the laptop on its access point. Why it could not be, or ""."""
        dev, now = self.station(), self.station_now()
        path = self.wpa_interface(dev) if dev else ""
        net = self.get(WPA, path, WPA + ".Interface", "CurrentNetwork") if path else None
        if not now or not net or net == "/":
            return "no Wi-Fi connection" if not now else "wpa_supplicant does not answer"
        if net == self.locked:
            return ""
        if (self.get(WPA, net, WPA + ".Network", "Properties") or {}).get("bssid"):
            return ""                                   # the user's own lock: nothing to do, nothing to give back
        try:
            self.put(WPA, net, WPA + ".Network", "Properties", GLib.Variant("a{sv}", {"bssid": GLib.Variant("s", now[0])}))
        except GLib.Error as e:
            return "the lock was refused: " + e.message[:120]
        self.locked = net
        self.log("lock on %s" % now[0])
        return ""

    def unlock(self):
        net, self.locked = self.locked, None
        if net:
            try:
                self.put(WPA, net, WPA + ".Network", "Properties", GLib.Variant("a{sv}", {"bssid": GLib.Variant("s", "")}))
                self.log("lock off")
            except GLib.Error:
                pass                                    # another connection since: the lock went with the old one

    def _configure(self, path, **values):
        self.put(WPA, path, WPA + ".Interface.P2PDevice", "P2PDeviceConfig", GLib.Variant("a{sv}", values))

    def follow(self):
        """The TV is to own the group (most sinks open the dialogue only then), and it shows the laptop's name."""
        path = self.wpa_interface(self.station())
        if not path:
            return
        before = (self.get(WPA, path, WPA + ".Interface.P2PDevice", "P2PDeviceConfig") or {}).get("GOIntent")
        try:
            self._configure(path, GOIntent=GLib.Variant("u", 0), DeviceName=GLib.Variant("s", socket.gethostname()))
            if before is not None and self.intent is None:
                self.intent = (path, before)
        except GLib.Error as e:
            self.log("no group intent: " + e.message[:120])

    # ---- the TV
    def peers(self):
        """The direct peers there are now: {mac, name, sink, path}. (NetworkManager's LastSeen is the time of the FIRST sight and never moves; a peer
        that went is taken off the list, so one that is listed is there.)"""
        dev, out = self.p2p_device(), []
        for p in (self.nm(dev, "Device.WifiP2P", "Peers") or []) if dev else []:
            mac = self.nm(p, "WifiP2PPeer", "HwAddress")
            if mac:
                out.append({"mac": mac.upper(), "name": self.nm(p, "WifiP2PPeer", "Name") or "", "path": p,
                            "sink": wfd_sink(bytes(self.nm(p, "WifiP2PPeer", "WfdIEs") or b""))})
        return out

    def search(self, pred, seconds):
        """Look for direct peers until pred(peers) is true: its value, or None."""
        dev = self.p2p_device()
        if not dev:
            raise LinkError("NetworkManager has no Wi-Fi Direct device")
        try:
            self.call(NM, dev, NM + ".Device.WifiP2P", "StartFind", GLib.Variant("(a{sv})", ({"timeout": GLib.Variant("i", int(seconds) + 1)},)))
        except GLib.Error as e:
            raise LinkError("the search was refused: " + e.message[:120])
        try:
            return self.loop.wait(lambda: pred(self.peers()), seconds)
        finally:
            try:
                self.call(NM, dev, NM + ".Device.WifiP2P", "StopFind", None)
            except GLib.Error:
                pass

    def find(self, mac, seconds):
        return self.search(lambda peers: next((p for p in peers if p["mac"] == mac.upper()), None), seconds)

    def pair(self, peer, port, seconds):
        """The direct link: (group interface, None), or (None, why)."""
        self.follow()
        settings = {
            "connection": {"id": GLib.Variant("s", "Lares cast"), "type": GLib.Variant("s", "wifi-p2p"), "autoconnect": GLib.Variant("b", False)},
            "wifi-p2p": {"peer": GLib.Variant("s", peer["mac"]), "wfd-ies": GLib.Variant("ay", wfd_source_ie(port))},
            "ipv4": {"method": GLib.Variant("s", "auto"), "never-default": GLib.Variant("b", True)},
            "ipv6": {"method": GLib.Variant("s", "auto"), "never-default": GLib.Variant("b", True), "may-fail": GLib.Variant("b", True)},
        }
        options = {"persist": GLib.Variant("s", "volatile"), "bind-activation": GLib.Variant("s", "dbus-client")}
        try:
            _, self.active, _ = self.call(NM, NM_PATH, NM, "AddAndActivateConnection2",
                                          GLib.Variant("(a{sa{sv}}ooa{sv})", (settings, self.p2p_device(), peer["path"], options)), 15)
        except GLib.Error as e:
            return None, "NetworkManager refused the link: " + e.message[:160]
        end = []

        def done():
            state = self.nm(self.active, "Connection.Active", "State")
            if state is None or state == ACTIVE_DOWN:
                end.append("the link was dropped while pairing")
                return True
            return state == ACTIVE_UP and bool(groups())
        if not self.loop.wait(done, seconds):
            end.append("the TV did not answer in %d s" % seconds)
        if end:
            self.unpair()
            return None, end[0]
        return groups()[0], None

    def on_group(self, ip):
        """This address of ours is on the direct link."""
        for name in groups():
            text = subprocess.run(["ip", "-o", "-4", "addr", "show", "dev", name], stdin=subprocess.DEVNULL, capture_output=True, timeout=2).stdout.decode()
            if " %s/" % ip in text:
                return True
        return False

    def ended(self):
        try:
            with open(self.note, "w") as f:
                f.write(repr(time.time()))         # not rounded: an end in the future is none
        except OSError as e:
            self.log("the link's end was not kept: %s" % e)

    def rest(self, seconds):
        """What is left of these seconds since the last link ended, 0 when they are over."""
        try:
            with open(self.note) as f:
                since = time.time() - float(f.read())
        except (OSError, ValueError):
            return 0
        return seconds - since if 0 <= since < seconds else 0

    def unpair(self):
        path, self.active = self.active, ""
        if path:
            try:
                self.call(NM, NM_PATH, NM, "DeactivateConnection", GLib.Variant("(o)", (path,)))
            except GLib.Error:
                pass
        if self.intent:
            (at, before), self.intent = self.intent, None
            try:
                self._configure(at, GOIntent=GLib.Variant("u", before))
            except GLib.Error:
                pass
