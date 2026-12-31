#!/usr/bin/env python3
"""Run the real Panorama tool with private stand-ins for Sunshine, the network and the LG CLI.
--arm makes the TV ignore Desktop. The automatic connection check must fail.
--arm-retry rejects the recovery launch. The resumed stream check must fail.
"""
import argparse
import json
import os
from pathlib import Path
import select
import subprocess
import sys
import tempfile
import time

TOOL = Path(__file__).resolve().parents[1] / "panorama/lares-cast"
APP = "com.limelight.webos"
SETUP = TOOL.with_name("moonlight.py")


def stub(path, body):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text("""#!/usr/bin/python3
import json, os, sys, time
from pathlib import Path
root = Path(os.environ["XDG_RUNTIME_DIR"])
""" + body)
    path.chmod(0o700)


def wait_for(predicate, failure):
    end = time.monotonic() + 4
    while not predicate():
        assert time.monotonic() < end, failure
        time.sleep(.02)


def run(root, arm, arm_retry):
    data = root / "lares/moonlight"
    cfg = data / "home/.config/sunshine"
    env = dict(HOME=str(root), XDG_DATA_HOME=str(root), XDG_STATE_HOME=str(root), XDG_RUNTIME_DIR=str(root),
               PATH=f"{root}:/usr/bin", ARM=str(int(arm)), ARM_RETRY=str(int(arm_retry)), PYTHONPATH=str(root),
               DBUS_SYSTEM_BUS_ADDRESS=f"unix:path={root}/s")
    (root / "sitecustomize.py").write_text("""
import contextlib, os, socket
from pathlib import Path
def connect(addr, timeout):
    assert addr == ("10.99.0.3", 9922) and timeout <= 1
    if (Path(os.environ["XDG_RUNTIME_DIR"])/"asleep").exists():
        raise TimeoutError()
    return contextlib.nullcontext()
socket.create_connection = connect
""")
    stub(root / "ip", """
name = "wlan0" if (root/"bus").exists() else "eth0"
if "addr" in sys.argv:
    print(json.dumps([dict(ifname=name, addr_info=[dict(local="10.99.0.2", prefixlen=24)])]))
else:
    print(json.dumps([dict(dev=name if not (root/"offline").exists() else "tun0")]))
""")
    stub(data / "sunshine/usr/bin/sunshine", """
assert sys.argv[1] == "-0" and not sys.stdin.read()
cfg = Path(sys.argv[2])
assert cfg.parent == Path.home()/".config/sunshine"
settings = dict(s.split(" = ") for s in cfg.read_text().splitlines())
extended = (root/"warm").exists()
assert settings["stream_audio"] == ("enabled" if extended else "disabled")
assert settings["max_bitrate"] == ("14000" if extended else "10000")
for key in ("keyboard", "mouse", "controller", "native_pen_touch", "upnp", "system_tray"):
    assert settings[key] == "disabled"
assert settings["bind_address"] == "10.99.0.2" and settings["origin_web_ui_allowed"] == "pc"
assert settings["output_name"] == ("LARES-CAST-1" if extended else "eDP-1") and settings["encoder"] == "vaapi" and settings["capture"] == "wlr"
assert json.loads(cfg.with_name("apps.json").read_text())["apps"] == [{"name": "Desktop"}]
if (root/"broken").exists():
    sys.exit(1)
print("Configuration UI available at local host", flush=True)
(root/"host").write_text(str(os.getpid()))
while True:
    for action in ("connect", "disconnect"):
        while not (root/action).exists():
            time.sleep(.02)
        (root/action).unlink()
        print("Info: CLIENT " + action.upper() + "ED", flush=True)
""")
    stub(data / "lg/node_modules/.bin/ares-launch", """
assert sys.argv[1:3] == ["-d", "television"]
profile = Path(os.environ["APPDATA"])/".webos/tv/novacom-devices.json"
assert json.loads(profile.read_text())[0]["name"] == "television"
args = sys.argv[3:]
with (root/"calls").open("a") as out:
    print(json.dumps(args), file=out)
if (root/"expired").exists():
    sys.exit(1)
if (root/"cancel").exists():
    time.sleep(20)
if args == ["--running"]:
    if (root/"warm").exists() and not (root/"closed").exists():
        print("com.limelight.webos - display 0")
        if (root/"closing").exists():
            (root/"closed").touch()
    print("other.app")
elif args[0] == "--close":
    (root/"closing").touch()
elif args[0] == "-p" and os.environ["ARM"] == "0":
    if (root/"retry").exists() and os.environ["ARM_RETRY"] == "1":
        sys.exit(1)
    if (root/"miss").exists():
        (root/"miss").unlink()
    else:
        (root/"connect").touch()
""")

    stub(data / "lg/node_modules/.bin/ares-novacom", """
import subprocess
assert sys.argv[1:4] == ["-d", "television", "--run"]
command = sys.argv[4]
assert not (root/"warm").exists() or (root/"closed").exists()
target = "cd /media/developer/apps/usr/palm/applications/com.limelight.webos/conf"
assert command.count(target) == 1
with (root/"calls").open("a") as out:
    print(json.dumps(["picture"]), file=out)
sys.exit(subprocess.call(["/bin/sh", "-c", command.replace(target, "cd .")], cwd=root))
""")

    def hosts():
        return json.loads(subprocess.check_output([TOOL, "hosts"], env=env, timeout=3))["devices"]

    def setup(*args):
        subprocess.run([sys.executable, "-B", SETUP, *args], env=env, stdout=subprocess.DEVNULL, check=True, timeout=3)

    assert not hosts(), "unpaired host listed"
    (cfg / "credentials").mkdir(parents=True)
    for name in ("cacert.pem", "cakey.pem"):
        (cfg / "credentials" / name).touch()
    state = cfg / "sunshine_state.json"
    state.write_text(json.dumps({"root": {"uniqueid": "test", "named_devices": [{"enabled": False}]}}))
    assert not hosts(), "disabled client listed"
    state.write_text(json.dumps({"root": {"uniqueid": "test", "named_devices": [{"enabled": True}]}}))
    assert [d["id"] for d in hosts()] == ["moonlight"], "host missing"
    profile = root / ".webos/ose/novacom-devices.json"
    profile.parent.mkdir(parents=True)
    original = json.dumps([dict(name="test-screen", host="10.99.0.3", port=9922, username="prisoner")])
    profile.write_text(original)
    setup("--tv", "only")
    (root / "asleep").touch()
    assert not hosts(), "unreachable TV listed"
    (root / "asleep").unlink()
    assert len(hosts()) == 1, "TV missing after wake"
    assert not (root / "calls").exists(), "discovery touched the TV"
    print("PASS discovery requires pairing and never launches")

    ini = root / "moonlight.ini"
    default = "[streaming]\nwidth = 1280\nheight = 720\nnet_fps = 60\nbitrate = 10000\naudio = 1\n[other]\nbitrate = 10000\n"
    changed = "[streaming]\nwidth = 1920\nheight = 1080\nnet_fps = 30\nbitrate = 14000\naudio = 1\n[other]\nbitrate = 10000\n"

    def reset():
        for marker in ("calls", "warm", "closing", "closed", "expired", "broken", "offline", "asleep",
                       "disconnect", "connect", "cancel", "retry", "other-network"):
            (root / marker).unlink(missing_ok=True)

    def session(case):
        reset()
        (root / case).touch()
        if case == "manual":
            setup("--manual")
        elif case == "warm":
            setup("--tv", "only", "--picture")
        elif case == "legacy":
            setup("--tv", "only")
        before = default.replace("width = 1280", "width = 1111\nwidth = 1920") if case == "duplicate" else default
        ini.write_text(before)
        ini.chmod(0o600)
        opts = ["LARES-CAST-1", "--res", "1920x1080", "--fps", "30", "--bitrate", "14M", "--audio"] if case == "warm" else ["eDP-1"]
        proc = subprocess.Popen([TOOL, "start", "--device", "moonlight", "--monitor", *opts],
                                env=env, stdout=subprocess.PIPE, bufsize=0)

        def event():
            assert select.select([proc.stdout], [], [], 8)[0], f"{case} timed out"
            line = proc.stdout.readline()
            assert line, f"{case} unexpected exit"
            return json.loads(line)

        try:
            assert event().get("step") == "trial"
            if case in ("broken", "offline", "asleep"):
                assert event().get("reason") == "moonlight"
                assert event().get("code") == 1 and proc.wait(timeout=2) == 1
                assert not (root / "calls").exists()
            else:
                if case != "manual":
                    assert event().get("step") == "launch"
                if case in ("expired", "manual"):
                    assert event().get("step") == "desktop"
                    (root / "connect").touch()
                if case == "cancel":
                    wait_for((root / "calls").exists, "no launch in progress")
                else:
                    if case in ("warm", "cold", "miss"):
                        mode = event()
                        assert mode["event"] == "mode" and mode["choices"]
                        assert (mode["width"], mode["height"], mode["fps"]) == ((1920, 1080, 30) if case == "warm" else (1280, 720, 60))
                        assert ini.stat().st_mode & 0o777 == 0o660, "the app group cannot use the saved mode"
                    if case == "miss":
                        assert event().get("step") == "launch" and event() == mode
                    assert event().get("state") == "streaming", "Desktop did not connect"
                if case == "warm":
                    (root / "disconnect").touch()
                else:
                    proc.terminate()
                assert event().get("state") == "stopping"
                assert event().get("code") == 0 and proc.wait(timeout=2) == 0
                if case == "manual":
                    assert not (root / "calls").exists()
                else:
                    calls = [json.loads(s) for s in (root / "calls").read_text().splitlines()]
                    assert calls.pop(0) == ["--running"]
                    if case == "warm":
                        assert calls.pop(0) == ["--close", APP]
                        assert calls.pop(0) == calls.pop(0) == ["--running"]
                    if case in ("warm", "cold", "duplicate", "miss"):
                        assert calls.pop(0) == ["picture"]
                    if case == "miss":
                        assert calls[:3] == [calls[3], ["--running"], ["picture"]]
                        del calls[:3]
                    if case not in ("expired", "cancel"):
                        verb, params, app = calls.pop(0)
                        assert verb == "-p" and app == APP
                        assert json.loads(params) == {"host_uuid": "test", "host_app_id": 958645192}
                    assert not calls
            assert ini.read_text() == (changed if case == "warm" else before) and not list(root.glob(".lares.*"))
            assert not list(root.glob("lares-tv-*")) and profile.read_text() == original
            print("PASS", case)
        finally:
            if proc.poll() is None:
                proc.terminate()
                proc.wait(timeout=5)

    for case in ("warm", "cold", "miss", "duplicate", "legacy", "expired", "cancel", "broken", "offline", "asleep", "manual"):
        session(case)

    for flag, value in (("--res", "4K"), ("--fps", "60x"), ("--bitrate", "10M;echo")):
        result = subprocess.run([TOOL, "start", "--device", "moonlight", "--monitor", "eDP-1", flag, value],
                                env=env, capture_output=True, timeout=3)
        assert result.returncode == 1 and b'"failed"' in result.stdout and not (root / "calls").exists()
    print("PASS invalid picture settings rejected before launch")

    def transition(state):
        signal = root / "wifi-event"
        signal.write_text(state)
        wait_for(lambda: not signal.exists(), "no Wi-Fi signal")

    def recovery(case):
        reset()
        transition("completed")
        (root / "warm").touch()
        ini.write_text(default)
        profile.write_text(original)
        setup("--tv", "only", "--picture")
        args = [TOOL, "start", "--device", "moonlight", "--monitor", "LARES-CAST-1",
                "--res", "1920x1080", "--fps", "30", "--bitrate", "14M", "--audio"]
        proc = subprocess.Popen(args, env=env, stdout=subprocess.PIPE, bufsize=0)

        def expect(key, value):
            assert select.select([proc.stdout], [], [], 8)[0], f"{case} timed out waiting for {value}"
            msg = json.loads(proc.stdout.readline())
            assert msg.get(key) == value, f"{case} expected {value}, got {msg}"
            return msg

        try:
            expect("step", "trial")
            expect("step", "launch")
            mode = expect("event", "mode")
            expect("state", "streaming")
            pid = (root / "host").read_text()
            (root / "retry").touch()
            (root / "closed").unlink()
            (root / "closing").unlink()
            transition("scanning")
            if case != "ordinary":
                transition("authenticating")
                transcript = root / "lares/cast/cast.log"
                wait_for(lambda: "Wi-Fi interrupted" in transcript.read_text(), "missed Wi-Fi interruption")
            if case == "different":
                (root / "other-network").write_text("yes")
            if case == "route":
                (root / "offline").touch()
            if case == "new-tv":
                profile.write_text(original.replace("10.99.0.3", "10.99.0.4"))
            if case == "exited":
                (root / "closed").touch()
            if case not in ("stop", "late"):
                transition("completed")
            if case == "stale":
                assert not select.select([proc.stdout], [], [], 8.1)[0], "interrupted a healthy stream"
            (root / "disconnect").touch()
            ordinary = case in ("ordinary", "stale")
            refused = case in ("different", "route", "new-tv")
            if not ordinary:
                expect("event", "lost")
            if case == "stop":
                proc.terminate()
            elif refused:
                expect("event", "failed")
            elif not ordinary:
                if case == "late":
                    transition("completed")
                expect("event", "retry")
                expect("step", "launch")
                if case != "exited":
                    assert expect("event", "mode") == mode
                    expect("state", "streaming")
                    assert (root / "host").read_text() == pid, "host was restarted"
                    transition("authenticating")
                    transition("completed")
                    (root / "disconnect").touch()
            code = int(refused)
            if not code:
                expect("state", "stopping")
            assert expect("event", "ended")["code"] == code and proc.wait(timeout=2) == code
            calls = [json.loads(s)[0] for s in (root / "calls").read_text().splitlines()]
            first = ["--running", "--close", "--running", "--running", "picture", "-p"]
            extra = first if case in ("roam", "late") else ["--running"] if case == "exited" else []
            assert calls == first + extra, (case, calls)
            assert not list(root.glob("lares-tv-*"))
            print("PASS Wi-Fi", case)
        finally:
            if proc.poll() is None:
                proc.terminate()
                proc.wait(timeout=5)

    (root / "sta").write_text("connected")
    air = subprocess.Popen(["setpriv", "--pdeathsig", "TERM", sys.executable, "-B",
                            Path(__file__).parent / "fixtures/cast/fake_air.py", root], env=env)
    try:
        wait_for((root / "bus").exists, "private Wi-Fi bus unavailable")
        for case in ("roam", "late", "ordinary", "stop", "different", "route", "new-tv", "exited", "stale"):
            recovery(case)
    finally:
        air.terminate()
        air.wait(timeout=3)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--arm", action="store_true")
    parser.add_argument("--arm-retry", action="store_true")
    options = parser.parse_args()
    try:
        with tempfile.TemporaryDirectory() as tmp:
            run(Path(tmp), options.arm, options.arm_retry)
    except (AssertionError, subprocess.SubprocessError) as error:
        sys.exit(f"MOONLIGHT RESULT FAIL {error}")
    print("MOONLIGHT RESULT PASS")
