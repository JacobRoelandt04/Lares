#!/usr/bin/env python3
"""pty_answers.py -- runs a command in a terminal of its own and answers its questions by what they are about.

  pty_answers.py [--timeout s] [--default <answer>] [--say '<regex>=<answer>'] ... -- <command...>

A question is output that stops at "[q]uit: " or at a --ask regex. Everything printed since the answer before it is what the regexes look at: the
first --say that is found there answers, else the default ("" is Enter alone). The output goes to stdout, each answer shown as <<answer>>; the exit
status is the command's, 124 when it took too long. For the probes of `lares setup --run` (lares_deploy_probe.sh, distros/newcomer.sh).
"""
import argparse
import os
import pty
import re
import select
import sys
import time

ap = argparse.ArgumentParser()
ap.add_argument("--timeout", type=float, default=60)
ap.add_argument("--default", default="")
ap.add_argument("--say", action="append", default=[])
ap.add_argument("--ask", default=r"\[q\]uit: $")
ap.add_argument("command", nargs="+")
args = ap.parse_args()
rules = [r.rsplit("=", 1) for r in args.say]
pid, fd = pty.fork()
if pid == 0:
    os.execvp(args.command[0], args.command)
end, since = time.time() + args.timeout, ""
while True:
    if time.time() > end:
        os.kill(pid, 15)
        print("\n<<too long>>")
        sys.exit(124)
    if not select.select([fd], [], [], 0.2)[0]:
        continue
    try:
        data = os.read(fd, 65536).decode("utf-8", "replace")
    except OSError:
        break
    if not data:
        break
    data = data.replace("\r", "")
    sys.stdout.write(data)
    since += re.sub(r"\x1b\[[0-9;?]*[A-Za-z]", "", data)      # (pacman shows the cursor after its question)
    if re.search(args.ask, since):
        answer = next((a for r, a in rules if re.search(r, since)), args.default)
        sys.stdout.write("<<%s>>" % answer)
        os.write(fd, (answer + "\n").encode())
        since = ""
    sys.stdout.flush()
sys.exit(os.waitstatus_to_exitcode(os.waitpid(pid, 0)[1]))
