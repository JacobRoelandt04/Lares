#!/usr/bin/env python3
"""fake_air.py WORLD -- the air of a cast on a PRIVATE bus: a NetworkManager and a wpa_supplicant that know Wi-Fi Direct, and a TV that speaks the LG
OLED's recorded dialogue and takes the RTP. Nothing of the machine's is reachable (a dbus-daemon of its own, no service activation).

The world is a directory. Read: `script`, a word a pairing (the last one stands on), `peers` ("none": no TV about). Written: `bus` (the address, once
all is up), `net/` (the interfaces), `sta` (the station: access point, since when), `air.log`, `rtp.ts` (what the TV got, RTP taken off).

Words:  ok | crash (the card falls over while pairing: new devices, the station gone for a second) | refuse (the link is dropped, the Wi-Fi stays) |
noanswer (pairs for ever) | silent (never calls) | mute (stops after M3) | odd (answers M4 with 406) | noplay |
hangup, teardown, linkdies (1 s into
the picture) | freeze (as linkdies, but the interface stays) | pause (pauses for a second, once)

Whatever the word: a pairing within `closing` seconds (0.8) of the end of a link jams the TV, which then answers none any more."""
import os
import re
import shutil
import socket
import subprocess
import sys
import threading
import time

from gi.repository import Gio, GLib

W = sys.argv[1]
MAC = "02:AE:00:00:0A:01"
AP = "02:ae:00:00:0a:02"
NM, NMP = "org.freedesktop.NetworkManager", "/org/freedesktop/NetworkManager"
WPA, WPAP = "fi.w1.wpa_supplicant1", "/fi/w1/wpa_supplicant1"
GROUP = W + "/net/p2p-wlan0-0"
XML = """<node><interface name="org.freedesktop.NetworkManager">
<method name="GetDevices"><arg type="ao" direction="out"/></method>
<method name="AddAndActivateConnection2"><arg type="a{sa{sv}}" direction="in"/><arg type="o" direction="in"/><arg type="o" direction="in"/><arg type="a{sv}" direction="in"/>
 <arg type="o" direction="out"/><arg type="o" direction="out"/><arg type="a{sv}" direction="out"/></method>
<method name="DeactivateConnection"><arg type="o" direction="in"/></method></interface>
<interface name="org.freedesktop.NetworkManager.Device.WifiP2P"><method name="StartFind"><arg type="a{sv}" direction="in"/></method><method name="StopFind"/></interface>
<interface name="org.freedesktop.DBus.Properties"><method name="Get"><arg type="s" direction="in"/><arg type="s" direction="in"/><arg type="v" direction="out"/></method>
<method name="Set"><arg type="s" direction="in"/><arg type="s" direction="in"/><arg type="v" direction="in"/></method></interface></node>"""
IFACES = {i.name: i for i in Gio.DBusNodeInfo.new_for_xml(XML).interfaces}
V = GLib.Variant


def log(text):
    with open(W + "/air.log", "a") as f:
        f.write("%.2f %s\n" % (time.time(), text))


def rd(name, default=""):
    try:
        return open(os.path.join(W, name)).read().strip()
    except OSError:
        return default


def wr(name, text):
    with open(os.path.join(W, name + ".new"), "w") as f:
        f.write(text)
    os.replace(os.path.join(W, name + ".new"), os.path.join(W, name))


class Air:
    def __init__(self):
        self.gen, self.pairings, self.active, self.finding = 1, 0, {}, False
        self.closed, self.jammed = float("-inf"), False
        self.net = {"bgscan": "simple"}
        self.config = {"GOIntent": 7, "DeviceName": ""}
        conf = W + "/bus.conf"
        open(conf, "w").write('<!DOCTYPE busconfig PUBLIC "-//freedesktop//DTD D-Bus Bus Configuration 1.0//EN" "http://www.freedesktop.org/standards/dbus/1.0/busconfig.dtd">'
                              '<busconfig><type>system</type><listen>unix:path=%s/s</listen><policy context="default"><allow send_destination="*" eavesdrop="true"/><allow eavesdrop="true"/>'
                              '<allow own="*"/><allow user="*"/></policy></busconfig>' % W)
        self.daemon = subprocess.Popen(["setpriv", "--pdeathsig", "TERM", "dbus-daemon", "--nofork", "--config-file=" + conf], stderr=subprocess.DEVNULL)
        while subprocess.run(["busctl", "--address=unix:path=%s/s" % W, "status"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL).returncode:
            time.sleep(0.02)
        self.bus = Gio.DBusConnection.new_for_address_sync("unix:path=%s/s" % W, Gio.DBusConnectionFlags.AUTHENTICATION_CLIENT | Gio.DBusConnectionFlags.MESSAGE_BUS_CONNECTION, None, None)
        # one subtree handler would do; the paths are few and known, so each is registered as it is named
        self.paths = set()
        for p in (NMP, WPAP):
            self.serve(p)
        self.renew()
        for n in (NM, WPA):
            Gio.bus_own_name_on_connection(self.bus, n, Gio.BusNameOwnerFlags.NONE, None, None)
        wr("bus", "unix:path=%s/s" % W)

    def serve(self, path):
        if path in self.paths:
            return path
        self.paths.add(path)
        for i in IFACES.values():
            self.bus.register_object(path, i, lambda c, who, p, iface, m, args, inv: self.called(p, iface, m, args.unpack(), args, inv), None, None)
        return path

    def renew(self):
        """The card's devices as they are now: a crash makes new ones."""
        self.dev = self.serve("%s/Devices/%d" % (NMP, 10 + self.gen))
        self.peer = self.serve("%s/WifiP2PPeer/%d" % (NMP, self.gen))
        self.ifc = self.serve("%s/Interfaces/%d" % (WPAP, self.gen))
        self.netp = self.serve("%s/Networks/0" % self.ifc)

    # ---- the bus
    def called(self, path, iface, m, a, raw, inv):
        try:
            if m == "Get":
                got = self.prop(path, a[0], a[1])
                if got is None:
                    return inv.return_dbus_error("org.freedesktop.DBus.Error.UnknownObject", "no %s at %s" % (a[1], path))
                return inv.return_value(V.new_tuple(V.new_variant(got)))
            if m == "Set":
                if path == self.netp and a[1] == "Properties":
                    self.net.update(a[2])
                    wr("lock", self.net.get("bssid", ""))
                    log("network %s" % a[2])
                elif a[1] == "P2PDeviceConfig":
                    self.config.update(a[2])
                    log("config %s" % a[2])
                return inv.return_value(None)
            if m == "GetDevices":
                return inv.return_value(V("(ao)", ([NMP + "/Devices/1", self.dev],)))
            if m == "StartFind":
                self.finding = True
                self.found_at = time.monotonic() + 0.2
                return inv.return_value(None)
            if m == "StopFind":
                self.finding = False
                return inv.return_value(None)
            if m == "AddAndActivateConnection2":
                s = raw.get_child_value(0).unpack()
                return inv.return_value(V("(ooa{sv})", (NMP + "/Settings/9", self.pair(s, a[3]), {})))
            if m == "DeactivateConnection":
                self.part(a[0], "asked")
                return inv.return_value(None)
        except Exception as e:                       # noqa: BLE001
            log("FAULT %s %s: %r" % (m, a, e))
            inv.return_dbus_error("x.y.Fault", repr(e))

    def prop(self, path, iface, name):
        if path == self.dev:
            if name == "Peers":
                there = rd("peers") != "none" and time.monotonic() > getattr(self, "found_at", 1e18)
                return V("ao", [self.peer] if there else [])
            return {"DeviceType": V("u", 30), "Interface": V("s", "p2p-dev-wlan0")}.get(name)
        if path == NMP + "/Devices/1":
            return {"DeviceType": V("u", 2), "Interface": V("s", "wlan0")}.get(name)
        if path == self.peer:
            # the sink's element as the LG sends it: a primary sink, a session is free, port 7236
            return {"HwAddress": V("s", MAC), "Name": V("s", "[TV] Living Room OLED 65"), "WfdIEs": V("ay", bytes([0, 0, 6, 0, 0x11, 0x1c, 0x44, 0, 0xc8])), "LastSeen": V("i", 1)}.get(name)
        if path in self.active:
            return V("u", self.active[path]) if name == "State" else None
        if path == WPAP:
            return V("ao", [self.ifc])
        if path == self.ifc:
            network = self.ifc + "/Networks/1" if rd("other-network") else self.netp
            return {"Ifname": V("s", "wlan0"), "CurrentNetwork": V("o", network if rd("sta") else "/"),
                    "State": V("s", getattr(self, "state", "completed")),
                    "P2PDeviceConfig": V("a{sv}", {"GOIntent": V("u", self.config["GOIntent"]), "DeviceName": V("s", self.config["DeviceName"])})}.get(name)
        if path == self.netp:
            return V("a{sv}", {k: V("s", v) for k, v in self.net.items()})

    # ---- a pairing
    def pair(self, settings, options):
        words = rd("script", "ok").split(",")
        word = words[min(self.pairings, len(words) - 1)]
        self.pairings += 1
        if self.dirty():
            word = "crash"
        else:
            self.jammed = self.jammed or time.monotonic() - self.closed < float(rd("closing", "0.8"))
            word = "noanswer" if self.jammed else word
        path = self.serve("%s/ActiveConnection/%d" % (NMP, self.pairings))
        self.active[path] = 1
        ies = bytes(settings["wifi-p2p"]["wfd-ies"])
        sta = rd("sta").split()
        log("pair %d %s peer=%s intent=%s bind=%s locked=%s age=%.1f" % (self.pairings, word, settings["wifi-p2p"]["peer"], self.config["GOIntent"], options.get("bind-activation"),
                                                                        self.net.get("bssid", ""), time.time() - float(sta[1]) if sta else -1))
        port = ies[5] << 8 | ies[6]
        threading.Thread(target=self.go, args=(path, word, port), daemon=True).start()
        return path

    def go(self, path, word, port):
        time.sleep(0.3)
        if word == "noanswer":
            return
        if word == "crash":
            self.part(path, "crash")
            return self.attach()
        if word == "refuse":
            return self.part(path, "refused")
        os.makedirs(GROUP + "/statistics", exist_ok=True)
        open(GROUP + "/statistics/tx_bytes", "w").write("500000\n")
        self.active[path] = 2
        if word != "silent":
            TV(self, path, word, port).run()

    def attach(self):
        """The driver attached anew: other devices, the station gone and back, the kernel's words for it."""
        wr("sta", "")
        self.gen += 1
        self.net = {"bgscan": "simple"}
        wr("lock", "")
        GLib.idle_add(self.renew)
        time.sleep(0.6)
        with open(W + "/klog", "a") as f:
            f.write("iwlwifi 0000:2f:00.0: Detected Intel(R) Wi-Fi 6E AX210 160MHz\nwlan0: associated\n")
        wr("sta", "%s %f" % (AP, time.time()))

    def asked(self):
        """A simulated Wi-Fi transition or the stub systemctl's start of the root step."""
        state = rd("wifi-event")
        if state:
            self.state = state
            self.bus.emit_signal(None, self.ifc, "org.freedesktop.DBus.Properties", "PropertiesChanged",
                                 V("(sa{sv}as)", (WPA + ".Interface", {"State": V("s", state)}, [])))
            os.unlink(W + "/wifi-event")
        if os.path.exists(W + "/renew"):
            os.unlink(W + "/renew")
            log("renew")
            threading.Thread(target=self.attach, daemon=True).start()
        return True

    def dirty(self):
        """THE LAW OF THE CARD: a pairing crashes once the station has connected twice since the driver was attached."""
        return os.path.realpath(W + "/net/wlan0/device/driver").endswith("iwlwifi") and rd("klog").rpartition("Detected Intel")[2].count("wlan0: associated") > 1

    def part(self, path, why):
        if path in self.active:
            log("part %s" % why)
            del self.active[path]
            if os.path.isdir(GROUP):
                self.closed = time.monotonic()
            shutil.rmtree(GROUP, ignore_errors=True)


class TV:
    M3 = ("wfd_audio_codecs: LPCM 00000003 00, AAC 00000001 00\r\nwfd_video_formats: 40 00 01 10 000194FF 155575DF 00000555 00 0000 0000 1F none none, "
          "02 10 000194FF 155575DF 00000555 00 0000 0000 1F none none\r\nwfd_content_protection: HDCP2.1 port=53002\r\n"
          "wfd_client_rtp_ports: RTP/AVP/UDP;unicast %d 0 mode=play\r\n")

    def __init__(self, air, path, word, port):
        self.air, self.path, self.word, self.port = air, path, word, port
        self.rtp = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        self.rtp.bind(("127.0.0.1", 0))
        self.rtp.settimeout(0.1)
        self.got, self.first, self.paused, self.seq = 0, None, word != "pause", 0

    def send(self, head, body="", **h):
        lines = [head] + ["%s: %s" % (k, v) for k, v in h.items()]
        if body:
            lines += ["Content-Type: text/parameters", "Content-Length: %d" % len(body)]
        data = ("\r\n".join(lines) + "\r\n\r\n" + body).encode()
        for part in (data[:20], data[20:]):         # in two pieces: a reader that takes a packet for a message fails
            self.s.sendall(part)
            time.sleep(0.005)

    def ask(self, method, **h):
        self.seq += 1
        self.send("%s rtsp://127.0.0.1/wfd1.0/streamid=0 RTSP/1.0" % method, CSeq=self.seq, **h)

    def listen(self):
        """What came: RTP counted and kept; the interface's counter moves with it. The word's own turn, a second into the picture."""
        out = open(W + "/rtp.ts", "ab")
        while self.path in self.air.active or self.word == "freeze":
            try:
                d = self.rtp.recv(2048)
                if self.first is None:
                    self.first = time.monotonic()
                    log("picture")
                self.got += len(d)
                out.write(d[12:])
                out.flush()
                if os.path.isdir(GROUP + "/statistics"):
                    open(GROUP + "/statistics/tx_bytes", "w").write("%d\n" % (500000 + self.got))
            except (socket.timeout, OSError):
                pass
            if self.first and time.monotonic() - self.first > 1:
                word, self.word = self.word, "ok"
                if word == "hangup":
                    self.s.shutdown(socket.SHUT_RDWR)
                elif word == "teardown":
                    self.ask("TEARDOWN")
                elif word == "linkdies":
                    self.air.part(self.path, "the link died")
                elif word == "pause":
                    self.ask("PAUSE")
                    came = [0, 0]                    # bytes in the first half second of the pause, and after it
                    end = time.monotonic() + 1
                    while time.monotonic() < end:
                        try:
                            came[time.monotonic() > end - 0.5] += len(self.rtp.recv(2048))
                        except socket.timeout:
                            pass
                    log("in the pause %d" % came[1])
                    self.first = None
                    self.ask("PLAY")

    def run(self):
        self.s = None
        for _ in range(30):
            try:
                self.s = socket.create_connection(("127.0.0.1", self.port), 1)
                break
            except OSError:
                time.sleep(0.1)
        if self.s is None:
            return log("nobody listens on %d" % self.port)
        self.s.settimeout(None)
        buf = b""
        while True:
            try:
                data = self.s.recv(65536)
            except OSError:
                data = b""
            if not data:
                return log("the laptop hung up")
            buf += data
            while b"\r\n\r\n" in buf:
                head, rest = buf.split(b"\r\n\r\n", 1)
                size = int((re.search(rb"Content-Length: (\d+)", head) or [0, 0])[1])
                if len(rest) < size:
                    break
                body, buf = rest[:size].decode(), rest[size:]
                try:
                    self.heard(head.decode(), body)
                except OSError:
                    return

    def heard(self, head, body):
        first, cseq = head.split("\r\n")[0], re.search(r"CSeq: (\d+)", head)[1]
        log("heard %s %s" % (first, " | ".join(body.split("\r\n"))))
        if first.startswith("RTSP/"):
            if "server_port" in head and self.word != "noplay":
                time.sleep(0.5)
                threading.Thread(target=self.listen, daemon=True).start()
                self.ask("PLAY", Session=re.search(r"Session: (\d+)", head)[1])
            return
        if first.startswith("OPTIONS"):
            self.send("RTSP/1.0 200 OK", CSeq=cseq, Public="org.wfa.wfd1.0, GET_PARAMETER, SET_PARAMETER")
            return self.send("OPTIONS * RTSP/1.0", CSeq=0, Require="org.wfa.wfd1.0")
        if "wfd_video_formats" in body and first.startswith("GET"):
            if self.word == "mute":
                return
            return self.send("RTSP/1.0 200 OK", self.M3 % self.rtp.getsockname()[1], CSeq=cseq)
        if "wfd_presentation_URL" in body and self.word == "odd":
            return self.send("RTSP/1.0 406 Not Acceptable", CSeq=cseq)
        self.send("RTSP/1.0 200 OK", CSeq=cseq)
        if "TEARDOWN" in body:
            self.ask("TEARDOWN")
        elif "trigger_method: SETUP" in body:
            p = self.rtp.getsockname()[1]
            self.ask("SETUP", Transport="RTP/AVP/UDP;unicast;client_port=%d-%d" % (p, p + 1))


if __name__ == "__main__":
    AIR = Air()
    GLib.timeout_add(50, AIR.asked)
    GLib.MainLoop().run()
