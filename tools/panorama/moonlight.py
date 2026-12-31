"""One view-only Sunshine desktop on the home LAN. No service, input injection or pairing from the shell."""
import argparse
import ipaddress
import json
import os
from pathlib import Path
import re
import shutil
import socket
import subprocess
import sys
import tempfile
import time
import zlib

DATA = Path(os.environ.get("XDG_DATA_HOME") or Path.home() / ".local/share") / "lares/moonlight"
CFG = DATA / "home/.config/sunshine"
TV = DATA / "television"
PICTURE = DATA / "picture"
APP = "com.limelight.webos"
MODES = {size: {30: 40, 60: 40} for size in ("1920x1080", "1280x720")}


def executable(program):
    portable = DATA / ("sunshine/usr/bin/sunshine" if program == "sunshine" else "lg/node_modules/.bin/" + program)
    return str(portable) if os.access(portable, os.X_OK) else shutil.which(program)


def identity():
    try:
        root = json.loads((CFG / "sunshine_state.json").read_text())["root"]
        if any(isinstance(d, dict) and d.get("enabled", True) not in (False, "false") for d in root["named_devices"]):
            return root["uniqueid"]
    except (OSError, ValueError, KeyError, TypeError):
        pass
    return None


def available():
    return bool(executable("sunshine") and identity() and
                all((CFG / "credentials" / name).is_file() for name in ("cacert.pem", "cakey.pem")))


def private_lan():
    # Bind only the normal LAN interface. In particular never listen on a VPN or Miracast group.
    def ipv4(*args):
        return json.loads(subprocess.check_output(["ip", "-4", "-j", *args], timeout=2))
    interfaces = ipv4("addr", "show", "up")
    for route in sorted(ipv4("route", "show", "default"), key=lambda r: r.get("metric", 0)):
        for link in interfaces:
            if link["ifname"] != route.get("dev") or not link["ifname"].startswith(("wl", "en", "eth")):
                continue
            for record in link["addr_info"]:
                addr = ipaddress.ip_interface(f"{record['local']}/{record['prefixlen']}")
                if any(addr.ip in ipaddress.ip_network(n) for n in ("10.0.0.0/8", "192.168.0.0/16", "172.16.0.0/12")):
                    return addr, link["ifname"]
    raise ValueError("No home network")


def picture(options):
    size = options.get("--res", "1280x720")
    fps = int(options.get("--fps", 60))
    rate = re.fullmatch(r"([0-9]{1,5})([MmKk])", options.get("--bitrate", "10M"))
    limit = MODES.get(size, {}).get(fps)
    if not limit or not rate:
        raise ValueError("Invalid Moonlight mode")
    kbps = int(rate[1]) * (1000 if rate[2].lower() == "m" else 1)
    if not 1000 <= kbps <= 1000 * limit:
        raise ValueError("Invalid Moonlight rate")
    width, height = map(int, size.split("x"))
    return dict(width=width, height=height, net_fps=fps, bitrate=kbps)


def command(monitor, address, quality=None, sound=False):
    if not re.fullmatch(r"[a-zA-Z0-9._-]+", monitor):
        raise ValueError("No laptop display")
    binary = executable("sunshine")
    if not binary:
        raise ValueError("Sunshine missing")
    CFG.mkdir(mode=0o700, parents=True, exist_ok=True)
    env = dict(os.environ, HOME=str(DATA / "home"), XDG_CONFIG_HOME=str(CFG.parent),
               XDG_CACHE_HOME=str(DATA / "home/.cache"), XDG_STATE_HOME=str(DATA / "home/.local/state"),
               DBUS_SYSTEM_BUS_ADDRESS="unix:path=/dev/null")
    if (DATA / "dri/iHD_drv_video.so").is_file():
        env["LIBVA_DRIVERS_PATH"] = str(DATA / "dri")
    # Keep one stable Desktop identifier. Sunshine hashes the name and (when present) the app icon.
    (CFG / "apps.json").write_text(json.dumps({"env": {}, "apps": [{"name": "Desktop"}]}))
    settings = dict(sunshine_name="Lares", capture="wlr", output_name=monitor, encoder="vaapi",
                    hevc_mode=1, av1_mode=1, stream_audio="enabled" if sound else "disabled", keyboard="disabled",
                    mouse="disabled", controller="disabled", native_pen_touch="disabled", system_tray="disabled", upnp="disabled",
                    address_family="ipv4", bind_address=str(address.ip), origin_web_ui_allowed="pc")
    if quality:
        settings["max_bitrate"] = quality["bitrate"]
    conf = CFG / "sunshine.conf"
    conf.write_text("".join(f"{k} = {v}\n" for k, v in settings.items()))
    return [binary, "-0", str(conf)], env, DATA / "sunshine" if (DATA / "sunshine").is_dir() else CFG


def devices():
    # Dev Manager uses the OSE directory even for TVs. Read it without changing the saved profile.
    for profile in ("tv", "ose"):
        path = Path.home() / ".webos" / profile / "novacom-devices.json"
        if path.is_file():
            saved = json.loads(path.read_text())
            if not isinstance(saved, list):
                continue
            for dev in saved:
                if (isinstance(dev, dict) and dev.get("username") == "prisoner" and dev.get("port") == 9922
                        and isinstance(dev.get("name"), str) and dev.get("host")):
                    yield dev


def receiver(address, expected=None):
    """Manual pairing has no fixed destination. An automatic cast must reach exactly its saved LG."""
    if not TV.exists():
        return None
    target = TV.read_text().strip()
    matches = [d for d in devices() if d["name"] == target]
    if len(matches) != 1:
        raise ValueError("Check the saved TV in Dev Manager")
    dev = matches[0]
    if expected is not None and dev != expected:
        raise ValueError("The saved TV changed")
    host = ipaddress.IPv4Address(str(dev["host"]))
    if host not in address.network or host in (address.ip, address.network.network_address, address.network.broadcast_address):
        raise ValueError("TV is outside this network")
    # No broadcast, wake request or login. Allow one dropped packet before hiding the receiver.
    for _ in range(2):
        try:
            with socket.create_connection((str(host), dev["port"]), timeout=0.8):
                return dev
        except OSError:
            pass
    raise ValueError("TV is unreachable")


def discoverable():
    if not available():
        return False
    try:
        address, _ = private_lan()
        receiver(address)
        return True
    except (OSError, ValueError, subprocess.SubprocessError):
        return False


def picture_command(quality):
    """Only numeric settings in the app's streaming section. Abort before replacement on a changed file format."""
    values = " ".join(f"-v {key}={int(quality[key])}" for key in ("width", "height", "net_fps", "bitrate"))
    return r"""set -eu
cd /media/developer/apps/usr/palm/applications/com.limelight.webos/conf
test -f moonlight.ini && test ! -L moonlight.ini || exit 1
umask 077
tmp=$(mktemp .lares.XXXXXX)
trap 'rm -f "$tmp"' EXIT
awk """ + values + r""" '
  /^\[/ { stream = ($0 ~ /^\[streaming\][[:space:]]*$/) }
  stream && /^(width|height|net_fps|bitrate)[[:space:]]*=[[:space:]]*-?[0-9]+[[:space:]]*$/ {
    key = $0
    sub(/[[:space:]]*=.*/, "", key)
    seen[key]++
    value = key=="width" ? width : key=="height" ? height : key=="net_fps" ? net_fps : bitrate
    sub(/-?[0-9]+/, value)
  }
  { print }
  END { if (seen["width"]!=1 || seen["height"]!=1 || seen["net_fps"]!=1 || seen["bitrate"]!=1) exit 1 }
' moonlight.ini > "$tmp"
# The developer account and Moonlight have different owners but share the app group.
# mktemp's 0600 would silently put Moonlight back on its built-in defaults.
test "$(stat -c %g "$tmp")" = "$(stat -c %g moonlight.ini)"
chmod 660 "$tmp"
if ! cmp -s "$tmp" moonlight.ini || test "$(stat -c %a moonlight.ini)" = 600; then
    mv "$tmp" moonlight.ini
fi
echo picture-ready"""


def launch(dev, scratch, loop, done, say, log, quality, check_retry=None):
    """Use LG's CLI on one explicitly selected TV. The launch never gates manual selection."""
    from wfd.loop import Stop
    cli = executable("ares-launch")
    if not cli:
        return False
    # ares-launch may rewrite a foreign profile. Give it a private, ephemeral TV profile.
    path = Path(scratch) / ".webos/tv/novacom-devices.json"
    path.parent.mkdir(parents=True)
    path.write_text(json.dumps([dict(dev, name="television", profile="tv", default=True)]))

    def invoke(*args, tool=cli):
        if done():
            return None
        if check_retry:
            check_retry()
        child = subprocess.Popen(["setpriv", "--pdeathsig", "KILL", "--", tool, "-d", "television", *args],
                                 stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
                                 env=dict(os.environ, APPDATA=scratch))
        try:
            loop.wait(lambda: child.poll() is not None or done(), 4)
            if done() or child.returncode != 0:
                return None
            return child.stdout.read().split()
        finally:
            close(child)
            child.stdout.close()

    say({"event": "step", "step": "launch"})
    # Moonlight TV reads launch parameters on startup. A running instance ignores them.
    apps = invoke("--running")
    if apps is None:
        return False
    if check_retry and APP.encode() not in apps:
        log("Moonlight closed on TV")
        raise Stop()
    if APP.encode() in apps:
        if invoke("--close", APP) is None:
            return False
        # Close is asynchronous. A retiring instance can save its old settings over ours
        # and swallow a second launch. Do not write until webOS confirms it is gone.
        for _ in range(4):
            apps = invoke("--running")
            if apps is None:
                return False
            if APP.encode() not in apps:
                break
            loop.rest(0.2)
        else:
            log("Moonlight still closing")
            return False
        log("Moonlight reopening")
    # Older installs and remote-only setups never opt into changing the TV's preferences.
    if PICTURE.is_file() and PICTURE.read_text().strip() == dev["name"]:
        writer = executable("ares-novacom")
        status = invoke("--run", picture_command(quality), tool=writer) if writer else None
        if done():
            return False
        if status and b"picture-ready" in status:
            say(dict(event="mode", width=quality["width"], height=quality["height"], fps=quality["net_fps"], choices=MODES))
        else:
            log("Moonlight kept the TV's picture settings")
    # Sunshine process.cpp calculate_app_id: absolute signed CRC32 for a single app without artwork.
    crc = zlib.crc32(b"Desktop")
    params = {"host_uuid": identity(), "host_app_id": min(crc, 2**32 - crc)}
    return invoke("-p", json.dumps(params, separators=(",", ":")), APP) is not None


def close(child):
    if child is None or child.poll() is not None:
        return
    child.terminate()
    try:
        child.wait(timeout=3)
    except subprocess.TimeoutExpired:
        child.kill()
        child.wait()


def stream(options, say, log):
    from wfd.link import watch_wifi
    from wfd.loop import Loop, Stop, listen_to
    loop = Loop()
    child = watch = None
    ready = streaming = disconnected = False
    connected_at = 0
    result = 0
    pending = b""

    def read(fd, _condition):
        nonlocal pending, ready, streaming, disconnected, connected_at
        data = os.read(fd, 65536)
        if not data:
            return False
        *lines, pending = (pending + data).split(b"\n")
        for line in lines:
            if b"Configuration UI available at" in line:
                ready = True
            elif line.rstrip().endswith(b"Info: CLIENT CONNECTED") and not streaming:
                streaming, disconnected = True, False
                connected_at = time.monotonic()
                say({"event": "state", "state": "streaming"})
            elif line.rstrip().endswith(b"Info: CLIENT DISCONNECTED") and streaming:
                streaming, disconnected = False, True
        return True

    def done():
        return streaming or disconnected or child.poll() is not None

    def open_tv(check_retry=None):
        with tempfile.TemporaryDirectory(prefix="lares-tv-", dir=os.environ.get("XDG_RUNTIME_DIR")) as scratch:
            return launch(dev, scratch, loop, done, say, log, quality, check_retry)

    def recover():
        # Keep the original Sunshine process, display and binding. Never pair or
        # wait for manual selection on this path.
        lost = watch.lost
        deadline = time.monotonic() + 20
        say({"event": "lost"})
        if not loop.wait(lambda: done() or watch.state == "completed", 6):
            raise ValueError("Wi-Fi did not reconnect")
        if done():
            return

        def check():
            if time.monotonic() >= deadline:
                raise ValueError("Moonlight did not reconnect")
            if watch.lost != lost or not watch.same_network() or private_lan() != (address, interface):
                raise ValueError("The Wi-Fi connection changed")

        check()
        if receiver(address, dev) is None:
            raise ValueError("Automatic launch disabled")
        # The reachability check can take a moment. Process a pending Stop or a
        # client that came back on its own before touching the app.
        while loop.ctx.pending():
            loop.ctx.iteration(False)
        if loop.stopping:
            raise Stop()
        if done():
            return
        say({"event": "retry"})
        if open_tv(check):
            loop.wait(done, max(0, deadline - time.monotonic()))
        if not done():
            raise ValueError("Moonlight did not reconnect")

    try:
        os.umask(0o077)
        if not available():
            raise ValueError("Pair Moonlight first")
        say({"event": "step", "step": "trial"})
        address, interface = private_lan()
        quality = picture(options)
        dev = receiver(address)
        if dev:
            watch = watch_wifi(loop, interface, log)
        args, env, cwd = command(options.get("--monitor", ""), address, quality, "--audio" in options)
        # No stdin in the shell. Only a separate, interactive pairing run can accept a new screen.
        child = subprocess.Popen(["setpriv", "--pdeathsig", "KILL", "--", *args], cwd=cwd, env=env,
                                 stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
        listen_to(child.stdout.fileno(), read)
        if not loop.wait(lambda: ready or child.poll() is not None, 15) or child.poll() is not None:
            raise ValueError("Host failed to start")
        if dev and not done():
            try:
                for attempt in range(2):
                    if not open_tv() or loop.wait(done, 7):
                        break
                    if not attempt:
                        log("Moonlight did not connect, reopening once")
            except (OSError, ValueError, KeyError, TypeError):
                log("Moonlight launch unavailable")
        if not done():
            if watch:
                watch.close()
                watch = None
            say({"event": "step", "step": "desktop"})
            if not loop.wait(done, 90):
                raise ValueError("TV did not connect")
        while child.poll() is None:
            if disconnected:
                if not watch or not watch.interrupted(connected_at):
                    raise Stop()
                disconnected = False
                recover()
                watch.close()
                watch = None
            loop.wait(lambda: disconnected or child.poll() is not None, 3600)
        raise ValueError("Host stopped")
    except Stop:
        say({"event": "state", "state": "stopping"})
    except (OSError, ValueError, subprocess.SubprocessError) as e:
        result = 1
        log("Moonlight: " + str(e))
        say({"event": "failed", "reason": "moonlight", "detail": str(e) if isinstance(e, ValueError) else "Host unavailable"})
    finally:
        if watch:
            watch.close()
        close(child)
        if child:
            child.stdout.close()
    say({"event": "ended", "code": result})
    return result


def setup():
    parser = argparse.ArgumentParser(description="Pair Sunshine interactively or select a TV previously saved in webOS Dev Manager.")
    group = parser.add_mutually_exclusive_group(required=True)
    group.add_argument("--pair", metavar="OUTPUT")
    group.add_argument("--tv", metavar="NAME", help="Dev Manager alias, or 'only' for the single configured TV")
    group.add_argument("--manual", action="store_true")
    parser.add_argument("--picture", action="store_true", help="With --tv, allow saving the four streaming settings in Moonlight on this TV")
    opt = parser.parse_args()
    if opt.picture and not opt.tv:
        parser.error("--picture requires --tv")
    os.umask(0o077)
    DATA.mkdir(mode=0o700, parents=True, exist_ok=True)
    if opt.pair:
        address, _ = private_lan()
        args, env, cwd = command(opt.pair, address)
        print(f"Add {address.ip} in Moonlight on your home LAN. Enter the TV PIN here when prompted. Ctrl+C ends pairing.", flush=True)
        os.chdir(cwd)
        os.execve(args[0], args, env)
    elif opt.tv:
        names = [d["name"] for d in devices() if opt.tv in ("only", d["name"])]
        if len(names) != 1 or not executable("ares-launch"):
            sys.exit("Install ares-launch and select exactly one TV from webOS Dev Manager.")
        if opt.picture and not executable("ares-novacom"):
            sys.exit("Install ares-novacom for TV picture settings.")
        TV.write_text(names[0] + "\n")
        if opt.picture:
            PICTURE.write_text(names[0] + "\n")
        else:
            PICTURE.unlink(missing_ok=True)
        print("Moonlight automatic launch enabled.")
    else:
        TV.unlink(missing_ok=True)
        PICTURE.unlink(missing_ok=True)
        print("Select Desktop using the TV remote.")


if __name__ == "__main__":
    try:
        setup()
    except (OSError, ValueError, subprocess.SubprocessError) as exc:
        sys.exit(str(exc))
