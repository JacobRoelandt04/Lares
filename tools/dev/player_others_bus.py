#!/usr/bin/env python3
"""player_others_bus.py -- players for tools/dev/player_others_probe.sh: MPRIS programs on a PRIVATE bus, and a web server on this machine's own
address that serves their covers. Reads one command a line from the fifo argv[1]; every call a player gets goes to the log argv[2].

  add <bus> <identity> <desktop entry or ->          a player that is stopped and names no song
  quit <bus>                                         off the bus
  song <bus> <title>|<artist>|<album>|<cover>|<s>    a new song, said in pieces 40 ms apart as programs do (title; artist and album; cover, length)
  state <bus> Playing|Paused|Stopped
  gap <bus>                                          stopped for 300 ms, then playing: what VLC does between two songs
The covers: /good.png a picture, /slow.png the same after 0.6 s, /not.png a page that says it is a picture, /big.png one over the limit
"""
import http.server
import os
import struct
import sys
import threading
import time
import zlib

import dbus
import dbus.mainloop.glib
import dbus.service
from gi.repository import GLib

APP, PLAYER, PROPS = "org.mpris.MediaPlayer2", "org.mpris.MediaPlayer2.Player", "org.freedesktop.DBus.Properties"
fifo, log = sys.argv[1], open(sys.argv[2], "a", buffering=1)


def png(r, g, b, n=64):
    def chunk(kind, data):
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))
    rows = b"".join(b"\0" + bytes((r, g, b)) * n for _ in range(n))
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", n, n, 8, 2, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(rows)) + chunk(b"IEND", b"")


class Web(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        log.write("GET %s\n" % self.path)
        if self.path == "/slow.png":
            time.sleep(0.6)
        body = b"<html>no picture</html>" if self.path == "/not.png" else png(180, 60, 40)
        if self.path == "/big.png":
            body += b"\0" * 300000
        self.send_response(200)
        self.send_header("Content-Type", "image/png")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        try:
            self.wfile.write(body)
        except BrokenPipeError:
            pass

    def log_message(self, *a):
        pass


class Player(dbus.service.Object):
    def __init__(self, name, identity, entry):
        self.short = name
        self.conn = dbus.SessionBus(private=True)
        self.bus = dbus.service.BusName(APP + "." + name, self.conn)
        super().__init__(self.conn, "/org/mpris/MediaPlayer2")
        self.app = {"Identity": identity, "CanQuit": False, "CanRaise": False, "HasTrackList": False,
                    "SupportedUriSchemes": dbus.Array([], signature="s"), "SupportedMimeTypes": dbus.Array([], signature="s")}
        if entry != "-":
            self.app["DesktopEntry"] = entry
        self.at, self.pos, self.n = time.time(), 0.0, 0
        self.p = {"PlaybackStatus": "Stopped", "Metadata": dbus.Dictionary({}, signature="sv"), "Rate": 1.0, "MinimumRate": 1.0, "MaximumRate": 1.0,
                  "Volume": 1.0, "Shuffle": False, "LoopStatus": "None", "CanControl": True, "CanPlay": True, "CanPause": True, "CanSeek": True,
                  "CanGoNext": True, "CanGoPrevious": True}

    def position(self):
        return self.pos + (time.time() - self.at if self.p["PlaybackStatus"] == "Playing" else 0)

    def put(self, **kv):
        self.pos, self.at = self.position(), time.time()
        self.p.update(kv)
        self.PropertiesChanged(PLAYER, dbus.Dictionary(kv, signature="sv"), dbus.Array([], signature="s"))

    def song(self, title, artist, album, cover, length):
        self.n += 1
        self.pos, self.at = 0.0, time.time()
        m = {"mpris:trackid": dbus.ObjectPath("/t/%d" % self.n), "xesam:title": title}
        steps = [dict(m)]
        if artist:
            m["xesam:artist"] = m["xesam:albumArtist"] = dbus.Array([artist], signature="s")
        if album:
            m["xesam:album"] = album
        steps.append(dict(m))
        if cover:
            m["mpris:artUrl"] = cover
        if length:
            m["mpris:length"] = dbus.Int64(int(float(length) * 1e6))
        steps.append(dict(m))
        for i, s in enumerate(steps):
            GLib.timeout_add(40 * i, lambda s=s: self.put(Metadata=dbus.Dictionary(s, signature="sv")) and False)

    def said(self, what):
        log.write("%s %s\n" % (self.short, what))

    @dbus.service.method(PROPS, in_signature="ss", out_signature="v")
    def Get(self, iface, name):
        return self.GetAll(iface)[name]

    @dbus.service.method(PROPS, in_signature="s", out_signature="a{sv}")
    def GetAll(self, iface):
        return self.app if iface == APP else dict(self.p, Position=dbus.Int64(int(self.position() * 1e6)))

    @dbus.service.method(PROPS, in_signature="ssv")
    def Set(self, iface, name, value):
        self.said("Set %s %s" % (name, value))
        self.put(**{str(name): value})

    @dbus.service.signal(PROPS, signature="sa{sv}as")
    def PropertiesChanged(self, iface, changed, gone):
        pass

    @dbus.service.signal(PLAYER, signature="x")
    def Seeked(self, us):
        pass

    @dbus.service.method(PLAYER)
    def Play(self):
        self.said("Play")
        self.put(PlaybackStatus="Playing")

    @dbus.service.method(PLAYER)
    def Pause(self):
        self.said("Pause")
        self.put(PlaybackStatus="Paused")

    @dbus.service.method(PLAYER)
    def Stop(self):
        self.said("Stop")
        self.put(PlaybackStatus="Stopped")

    @dbus.service.method(PLAYER)
    def Next(self):
        self.said("Next")
        self.song("Second", "Band", "Album", "", 100)

    @dbus.service.method(PLAYER)
    def Previous(self):
        self.said("Previous")

    @dbus.service.method(PLAYER, in_signature="ox")
    def SetPosition(self, track, us):
        self.said("SetPosition %d" % round(us / 1e6))
        self.pos, self.at = us / 1e6, time.time()
        self.Seeked(us)

    @dbus.service.method(PLAYER, in_signature="x")
    def Seek(self, us):
        self.said("Seek %d" % round(us / 1e6))


dbus.mainloop.glib.DBusGMainLoop(set_as_default=True)
web = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Web)
threading.Thread(target=web.serve_forever, daemon=True).start()
here = {}


def do(line):
    w = line.split(" ", 2)
    if w[0] == "add":
        identity, entry = w[2].rsplit(" ", 1)
        here[w[1]] = Player(w[1], identity, entry)
    elif w[0] == "quit":
        p = here.pop(w[1])
        p.remove_from_connection()
        p.conn.close()
    elif w[0] == "song":
        here[w[1]].song(*w[2].replace("WEB", "http://127.0.0.1:%d" % web.server_port).split("|"))
    elif w[0] == "state":
        here[w[1]].put(PlaybackStatus=w[2])
    elif w[0] == "gap":
        here[w[1]].put(PlaybackStatus="Stopped")
        GLib.timeout_add(300, lambda: here[w[1]].put(PlaybackStatus="Playing") and False)
    log.write("DID %s\n" % line)


def read(fd, _):
    for line in os.read(fd, 65536).decode().splitlines():
        if line.strip():
            do(line.strip())
    return True


GLib.io_add_watch(os.open(fifo, os.O_RDWR), GLib.IO_IN, read)
log.write("UP\n")
GLib.MainLoop().run()
