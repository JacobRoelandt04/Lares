"""One GLib loop under linear code: `wait` runs it until a condition holds, a deadline passes or a stop is asked for. D-Bus signals, sockets and
pipes all come through it, so nothing in a cast blocks where a stop is not heard."""
import signal
import time

from gi.repository import GLib, GLibUnix


class Stop(Exception):
    """The user (or the shell's end) asked for a stop."""


def listen_to(fd, heard):
    """Call heard(fd, condition) whenever there is something to read or the other end has gone, until it returns False. The source's id."""
    return GLibUnix.fd_add_full(GLib.PRIORITY_DEFAULT, fd, GLib.IOCondition.IN | GLib.IOCondition.HUP | GLib.IOCondition.ERR, heard)


class Loop:
    TICK_MS = 200          # what tells nobody it changed (a netdev, a child's exit) is looked at this often

    def __init__(self):
        self.ctx = GLib.MainContext.default()
        self.stopping = False
        self.deaf = False
        for s in (signal.SIGTERM, signal.SIGINT):
            GLibUnix.signal_add(GLib.PRIORITY_HIGH, s, self._asked)

    def _asked(self):
        self.stopping = True
        return True

    def shut(self):
        """From here on a stop is no news: the cleanup runs to its end."""
        self.deaf = True

    def wait(self, pred, seconds):
        """pred()'s first true value, or None when `seconds` have passed. Raises Stop."""
        end = time.monotonic() + seconds
        tick = GLib.timeout_add(self.TICK_MS, lambda: True)
        try:
            while True:
                if self.stopping and not self.deaf:
                    raise Stop()
                got = pred()
                if got:
                    return got
                left = end - time.monotonic()
                if left <= 0:
                    return None
                last = GLib.timeout_add(max(1, int(left * 1000)), lambda: False) if left * 1000 < self.TICK_MS else 0
                self.ctx.iteration(True)
                if last and self.ctx.find_source_by_id(last):
                    GLib.source_remove(last)
        finally:
            GLib.source_remove(tick)

    def rest(self, seconds):
        self.wait(lambda: False, seconds)
