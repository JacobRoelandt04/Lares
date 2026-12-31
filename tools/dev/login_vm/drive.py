#!/usr/bin/env python3
"""drive.py -- one machine of tools/dev/login_vm.sh: what a person does at it, typed on its keyboard.

    drive.py <distro> <disk.qcow2> <lares.tar> <outdir>      rows and pictures into <outdir>; exit 0 when every row is ok

The keyboard is QEMU's (the login screen and the lock are typed into, as a person does); the commands of the README run in the session itself, started
by its Hyprland, so they are of the login that logind knows. The serial line is the test's own ear: a root shell that looks and writes nothing of
Lares. The machine has no network, and the disk is a throwaway layer on the prepared one.
"""
import os
import re
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "snapshot_vm"))
import vmlib  # noqa: E402

distro, disk, tar, out = sys.argv[1:5]
ARM = os.environ.get("ARM", "")
PW, USER = "lares-test", "newcomer"
KERNEL = os.uname().release
CACHE = os.path.dirname(disk)
REPO = f"/home/{USER}/.config/quickshell"
bad = 0
T0 = time.time()


class Stop(Exception):
    pass


def row(ok, step, said=""):
    global bad
    bad += not ok
    line = "%s\t%s\t%s" % ("ok" if ok else "FAIL", step, " ".join(str(said).split())[:220])
    with open(os.path.join(out, "rows"), "a") as f:
        f.write(line + "\n")
    print("%4d s  %s" % (time.time() - T0, line.replace("\t", "  ")), flush=True)
    return ok


def must(ok, step, said=""):
    if not row(ok, step, said):
        raise Stop


def picture(name):
    p = os.path.join(out, name + ".ppm")
    vm.screendump(p)
    try:
        from PIL import Image
        with Image.open(p) as im:
            im.save(p[:-3] + "png")
            colours = len(im.convert("RGB").resize((160, 90)).getcolors(20000) or [])
        os.unlink(p)
        return colours
    except (ImportError, OSError):
        return 0


KEYS = {"-": "minus", " ": "spc", ".": "dot"}


def type_in(text, enter=True):
    for ch in text:
        vm.monitor("sendkey %s 40" % KEYS.get(ch, ch), 0.12)
    if enter:
        vm.monitor("sendkey ret 40", 0.12)


def until(test, seconds, every=0.5):
    end = time.time() + seconds
    while time.time() < end:
        got = test()
        if got:
            return got
        time.sleep(every)
    return None


def ear(cmd, timeout=60):
    return vm.sh(cmd, timeout, check=False)


def said(cmd):
    st, o = ear(cmd)
    return o.strip() if st == 0 else ""


def answers():
    try:
        vm.sh("true", 3)
        return True
    except (TimeoutError, RuntimeError):
        return False


def as_user(cmd, timeout=60):
    """Beside the session, only to ask: the user, with the session's own names for its sockets."""
    env = f"HOME=/home/{USER} USER={USER} XDG_RUNTIME_DIR=/run/user/1000 DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1000/bus " \
          "HYPRLAND_INSTANCE_SIGNATURE=$(ls -t /run/user/1000/hypr | head -1) WAYLAND_DISPLAY=wayland-1"
    return ear(f"setpriv --reuid 1000 --regid 1000 --init-groups env {env} {cmd}", timeout)


count = 0


def in_session(name, cmd, timeout=120):
    """In the session: Hyprland starts it, as it does what a key or its config runs. (exit status, what it said)"""
    global count
    count += 1
    base = f"/tmp/t{count}"
    vm.put_text(base + ".sh", "#!/usr/bin/env bash\nexec > %s.log 2>&1 < /dev/null\n%s\necho $? > %s.rc\n" % (base, cmd, base))
    ear(f"chmod 755 {base}.sh")
    st, o = as_user(f"""hyprctl dispatch 'hl.dsp.exec_cmd("{base}.sh")'""")
    if st != 0:
        return 125, o
    rc = until(lambda: said(f"cat {base}.rc"), timeout)
    _, o = ear(f"cat {base}.log")
    with open(os.path.join(out, name + ".log"), "w") as f:
        f.write(o)
    return int(rc) if rc else 124, o


def last(o):
    lines = [x for x in o.splitlines() if x.strip()]
    return lines[-1] if lines else ""


def held():
    return as_user(f"/home/{USER}/.local/state/lares/lock/current/tools/lockscreen/lares-lock-held")[0] == 0


def log_in(step, seconds=60):
    must(until(lambda: said("pids sddm-greeter"), 60) is not None, step + " screen", "SDDM's greeter")
    time.sleep(4)
    picture(step.replace(" ", "-") + "-screen")
    type_in(PW)
    ok = until(lambda: said("ls /run/user/1000/hypr/*/.socket.sock 2> /dev/null") and as_user("hyprctl version")[0] == 0, seconds)
    if not ok:
        picture(step.replace(" ", "-") + "-failed")
        with open(os.path.join(out, step.replace(" ", "-") + ".log"), "w") as f:
            f.write(ear("journalctl -b --no-pager | tail -150; cat /run/user/1000/hypr/*/hyprland.log | tail -100; tail -50 /home/*/.local/share/sddm/*")[1])
    must(ok, step, "Hyprland " + (said("Hyprland --version | head -1 | cut -d' ' -f2") or "?"))


def shell_up(step, seconds=60):
    """The shell runs under its supervisor, answers, and its bar is on the screen."""
    ok = until(lambda: as_user(f"bash {REPO}/tools/shell/lares status > /tmp/status")[0] == 0 and "lares-bar" in as_user("hyprctl layers")[1], seconds, 2)
    time.sleep(3)
    n = picture(step.replace(" ", "-"))
    s = said("cat /tmp/status")
    with open(os.path.join(out, step.replace(" ", "-") + ".log"), "w") as f:
        f.write(s)
    must(ok and n > 20, step, next((x for x in s.splitlines() if x.startswith("shell ")), last(s)) + "; %d colours on the screen" % n)


def unlock(step):
    """Four wrong passwords, each with PAM's own delay, then the right one."""
    for i in range(4):
        type_in("wrong")
        time.sleep(3.5)
    picture(step + "-wrong")
    must(held(), step + " wrong", "four wrong passwords, still locked")
    ok = False
    for _ in range(2):                   # (the first may fall in the delay of the last wrong one)
        type_in(PW)
        ok = until(lambda: not held(), 8)
        if ok:
            break
    o = said("cat /run/user/1000/lares-lock.log | sed 's/\\x1b\\[[0-9;]*m//g'")
    with open(os.path.join(out, step + ".log"), "w") as f:
        f.write(o)
    service = re.findall(r"pam services: password (\S+?),", o)
    must(ok, step, "the right one opens it; PAM service %s" % (service[-1] if service else "?"))
    must(bool(service) and service[-1] == "lares-lock", step + " service", "the lock asks lares-lock, which has no lockout")


def drive():
    ear("export PATH=$PATH:/run/current-system/sw/bin:/run/wrappers/bin:/usr/sbin; dmesg -n 1")
    ear("""pids() { local p c; for p in /proc/[0-9]*; do c=$(cat $p/cmdline 2> /dev/null | tr '\\0' ' '); [[ $c =~ $1 ]] && [ "${p#/proc/}" != $BASHPID ] && [ -n "$c" ] && echo "${p#/proc/}"; done; true; }""")
    # the session a person picks at the login screen's corner, once; SDDM remembers it
    ear("systemctl stop display-manager; s=$(ls /usr/share/wayland-sessions/hyprland.desktop /run/current-system/sw/share/wayland-sessions/hyprland.desktop 2> /dev/null | head -1); "
        f"mkdir -p /var/lib/sddm; printf '[Last]\\nUser={USER}\\nSession=%s\\n' \"$s\" > /var/lib/sddm/state.conf; chown -R sddm:sddm /var/lib/sddm; systemctl start display-manager")
    log_in("first login")
    time.sleep(4)
    picture("before-lares")

    # ---- the README: the clone, then `lares setup --run`, with a yes to each step that is not a download
    ear(f"mkdir -p {REPO} && tar -xf /dev/vdb -C {REPO} && chown -R 1000:1000 /home/{USER}/.config", 120)
    if ARM == "nofile":
        ear(f"rm -f {REPO}/modules/shell/ShellFrame.qml")
    if ARM == "badpam":
        ear(f"sed -i 's/^auth.*pam_unix.so/auth required pam_deny.so/' {REPO}/tools/shell/root/lares-lock.pam")
    st, o = as_user(f"bash -c 'cd {REPO} && git init -q -b main && git add -A && git -c user.name=n -c user.email=n@example.org commit -qm clone'", 120)
    must(st == 0, "clone", o)
    ask = f"python3 {REPO}/tools/dev/pty_answers.py --timeout 200 --ask '(\\[q\\]uit|[Pp]assword[^\\n]*): $' --say '[Pp]assword[^\\n]*: $={PW}'"
    st, o = in_session("setup", f"{ask} --default y --say 'See them one by one=n' -- {REPO}/tools/shell/lares setup --run", 240)
    must(st == 0, "setup", last(o))
    # the two of the rest that this is about: the lock's password file, and the lock before sleep. No package: there is no network
    if distro != "nixos":
        st, o = in_session("setup-lock", f"{ask} --default y -- {REPO}/tools/shell/lares setup --run R2", 60)
        must(st == 0, "setup lock", last(o))
    st, o = in_session("setup-sleep", f"{ask} --default '' --say 'See them one by one=y' --say '(?s)hypridle.*Write this to=y' -- {REPO}/tools/shell/lares setup --run", 200)
    row(st in (0, 1) and said(f"grep -c lares-lock-session /home/{USER}/.config/hypr/hypridle.conf") == "2", "setup sleep", last(o))
    row(bool(said(f"grep -h hypridle /home/{USER}/.config/hypr/hyprland.lua")), "setup sleep start", "hypridle starts at login")
    if ARM == "nosleeplock":
        ear(f"sed -i '/before_sleep_cmd/d; /inhibit_sleep/d' /home/{USER}/.config/hypr/hypridle.conf")
    ear(f"sed -i /autogenerated/d /home/{USER}/.config/hypr/hyprland.lua")          # (Hyprland's own bar of warning lies over ours until that is gone)

    # ---- out, and in again: the shell is there by itself
    as_user("""hyprctl dispatch 'hl.dsp.exit()'""")
    must(until(lambda: not said("pids '[Hh]yprland.* --watchdog-fd'"), 30), "log out", "back at the login screen")
    ear("rm -rf /run/user/1000/hypr/*")
    log_in("second login")
    shell_up("shell")

    # ---- the lock, as `loginctl lock-session` and every idle rule ask for it
    in_session("lock", "loginctl lock-session", 15)
    must(until(held, 15), "lock", "the session is locked")
    time.sleep(3)
    picture("lock")
    unlock("unlock")

    # ---- sleep and wake
    pid = said("pids '^[^ ]*quickshell .*shell[.]qml' | sort -n | head -1")
    as_user("""hyprctl dispatch 'hl.dsp.exec_cmd("systemctl suspend")'""")
    asleep = until(lambda: "suspended" in vm.monitor("info status"), 40, 1)
    must(asleep, "sleep", "the machine is suspended")
    time.sleep(2)
    vm.monitor("system_wakeup")
    up = until(lambda: "running" in vm.monitor("info status"), 20)
    back = until(answers, 30, 0)         # the serial line comes back with the machine
    must(up and back, "wake", "it is awake again")
    was = held()
    time.sleep(3)
    picture("wake")
    must(was, "wake locked", "the session was locked before it slept")
    unlock("wake-unlock")
    row(pid != "" and pid == said("pids '^[^ ]*quickshell .*shell[.]qml' | sort -n | head -1"), "same shell", "pid %s before and after" % pid)
    shell_up("after")
    _, o = as_user(f"bash {REPO}/tools/shell/lares doctor", 90)
    with open(os.path.join(out, "doctor.log"), "w") as f:
        f.write(o)
    wrong = re.findall(r"command not found.*|Traceback.*|: line \d+:.*", o)
    row(not wrong, "doctor", wrong[0] if wrong else last(o))
    told = said(f"""python3 -c 'import json; print(" | ".join(r["appName"] + ": " + r["summary"] for r in json.load(open("/home/{USER}/.local/state/lares/notifications/history.json"))["records"]))'""")
    row(told == "", "quiet", told or "nobody was told anything: a new user has done nothing wrong")


os.makedirs(out, exist_ok=True)
layer = vmlib.new_overlay(disk, "login-" + distro)
init = ""
if os.path.exists(disk[:-6] + ".init"):
    init = " lares.init=" + open(disk[:-6] + ".init").read().strip()
vm = vmlib.VM("login-" + distro, layer, mem=int(os.environ.get("MEM", "2560")), cpus=4, efi=False, net=False, vga_dev=os.environ.get("VGA", "VGA,vgamem_mb=32"), extra=[
    "-drive", f"file={tar},if=virtio,format=raw,readonly=on",
    "-kernel", f"/usr/lib/modules/{KERNEL}/vmlinuz", "-initrd", os.path.join(CACHE, "initrd-" + KERNEL),
    "-append", "console=tty0 systemd.hostname=lares-login-vm quiet loglevel=1 systemd.show_status=0 selinux=0 mem_sleep_default=deep" + init,
    "-global", "ICH9-LPC.disable_s3=0"])
try:
    ready = False
    for _ in range(2):                   # (up in 3 s, but once in some 30 starts the serial line stayed mute: start it again. Lares is not on it yet)
        vm.start()
        vm.expect(r"(?s).*", 5)
        ready = until(answers, 60, 0)
        if ready:
            break
        vm.kill()
    must(ready, "start", "systemd is up, %s" % (said(". /etc/os-release; echo $PRETTY_NAME") if ready else "no: the serial line does not answer"))
    drive()
except Stop:
    picture("stopped")
    try:
        with open(os.path.join(out, "journal.log"), "w") as f:
            f.write(ear("journalctl -b --no-pager | tail -400", 30)[1])
    except (TimeoutError, RuntimeError):
        pass
except (TimeoutError, RuntimeError) as e:
    row(False, "run", str(e).splitlines()[0])
    if vm.alive():
        picture("stopped")
finally:
    vm.kill()
    os.unlink(layer)
sys.exit(1 if bad else 0)
