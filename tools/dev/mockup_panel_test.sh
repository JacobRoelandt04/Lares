#!/usr/bin/env bash
# Exercises a mockup's control panel end to end, against scratch files so
# nothing real is touched: nudges a value in each of its first and last
# numeric and colour lists, checks the * marks and the per-tab counts, saves
# and reloads a profile, saves the tweaks into a looks file of its own and
# checks they are the saved values now, then deletes the profile.
#
#   tools/dev/sandbox.sh tools/dev/mockup_panel_test.sh <mockup.qml>    from a sandbox copy
#   tools/dev/mockup_panel_test.sh <mockup.qml>                     from the config itself
#
# The sandbox names the real config (MOCKUP_REPO). Run from a copy that does
# not know it (MOCKUP_REPO empty, or a copy made some other way), the TARGET
# check below fails: that configuration's profiles land in the copy (see there).
#
# Prints the mockup's own PANEL_TEST lines; the last is PANEL_TEST RESULT
# PASS or FAIL. Around it: the looks file holds exactly the values Save
# reported, and no file of the tree moved (a Save writes no source file).
set -u
# A probe's window never reaches the user's desktop (the user, 2026-10-24: "Can you not have qs tests appear on my desktop"):
# offscreen, RHI so a ShaderEffect still draws. LARES_SHOW=1 shows it, for a person watching.
[ "${LARES_SHOW:-}" = 1 ] || export QT_QPA_PLATFORM=offscreen QT_QUICK_BACKEND="${QT_QUICK_BACKEND:-rhi}"
cd "$(dirname "$0")/../.." || exit 1
QML="${1:?usage: mockup_panel_test.sh <mockup.qml>}"
[ -f "$QML" ] || { echo "no mockup at $QML"; exit 1; }

tree_state() { { cat "$QML"; find modules -type f -newer "$WORK/started"; } | md5sum; }

WORK="${SCRATCH:-/tmp}/mockup_panel_test"
rm -rf "$WORK"; mkdir -p "$WORK/profiles"
LOOKS="$WORK/looks.json"
touch "$WORK/started"
TREE_BEFORE="$(tree_state)"

LOG="$WORK/run.log"
PANEL_TEST=1 MOCKUP_LOOKS="$LOOKS" PANEL_PROFILE_DIR="$WORK/profiles" \
    timeout 60 quickshell -p "$QML" > "$LOG" 2>&1
sed 's/\x1b\[[0-9;]*m//g' "$LOG" | grep -E "PANEL_TEST|rror"

# THE MOCKUP'S FILE AND THE PROFILES' FOLDER WITHOUT THIS TEST'S REDIRECTION.
# `mockupFile` defaults to mockups/<moduleId>.qml, and a deploy finds the kept
# values' rows by that name: a mockup whose filename differs must declare its own.
# AND THEY HAVE TO BE THE REAL TREE'S. tools/dev/sandbox.sh rsyncs a copy with
# --delete on every call, so a profile written there is gone at the next launch.
# It hands the framework the real tree (MOCKUP_REPO); the test tells the two
# apart by what a copy never has -- a git work tree.
DEFAULT_TARGET=$(sed 's/\x1b\[[0-9;]*m//g' "$LOG" | grep -oE 'PANEL_TEST mockupFile=.*' | head -1 | cut -d= -f2-)
PROFILE_TARGET=$(sed 's/\x1b\[[0-9;]*m//g' "$LOG" | grep -oE 'PANEL_TEST profileDir=.*' | head -1 | cut -d= -f2-)
# in_tree <path>: the path (or its nearest existing ancestor) is inside a git work tree.
in_tree() {
    local p=$1
    while [ -n "$p" ] && [ "$p" != "/" ] && [ ! -d "$p" ]; do p=$(dirname "$p"); done
    git -C "$p" rev-parse --is-inside-work-tree > /dev/null 2>&1
}
if [ -z "$DEFAULT_TARGET" ] || [ -z "$PROFILE_TARGET" ]; then
    echo "PANEL_TEST TARGET: the mockup printed no mockupFile / profileDir line: FAIL"
    exit 1
elif [ ! -f "$DEFAULT_TARGET" ]; then
    echo "PANEL_TEST TARGET: the mockup's file is $DEFAULT_TARGET, which does not exist: FAIL"
    echo "  (give the mockup an explicit mockupFile beside its moduleId)"
    exit 1
elif ! in_tree "$DEFAULT_TARGET" || ! in_tree "$PROFILE_TARGET"; then
    echo "PANEL_TEST TARGET: the mockup is $DEFAULT_TARGET and its profiles $PROFILE_TARGET -- not a git work tree, so a COPY (tools/dev/sandbox.sh): FAIL"
    echo "  (MOCKUP_REPO names the real config: tools/dev/sandbox.sh exports it unless the caller set it, here to '${MOCKUP_REPO-}')"
    exit 1
else
    echo "PANEL_TEST TARGET: the mockup is $DEFAULT_TARGET, its profiles $PROFILE_TARGET (the real tree): ok"
fi

if [ "$(tree_state)" = "$TREE_BEFORE" ]; then echo "PANEL_TEST TREE: the mockup's file and modules/ are as they were: ok"
else echo "PANEL_TEST TREE: the self-test CHANGED a file of the tree: FAIL"; exit 1; fi
# What Save said it kept is what the file holds, no more and no less.
sed 's/\x1b\[[0-9;]*m//g' "$LOG" | sed -n 's/.*PANEL_TEST save: //p' | tr '|' '\n' | sed -n 's/^ *kept \([^:]*\):.*/\1/p' | sort > "$WORK/said"
python3 -c 'import json, os, sys
f = sys.argv[1]
for m in (json.load(open(f)) if os.path.exists(f) else {}).values():
    print("\n".join(l + "." + p for l, rows in m["values"].items() for p in rows))' "$LOOKS" | sort > "$WORK/kept"
if cmp -s "$WORK/said" "$WORK/kept"; then echo "PANEL_TEST LOOKS: the file holds the $(wc -l < "$WORK/kept") value(s) Save reported: ok"
else echo "PANEL_TEST LOOKS: Save reported other values than the file holds: FAIL"; diff "$WORK/said" "$WORK/kept"; exit 1; fi
# The self-test's own verdict is the exit status (it printed FAIL and exited 0, so a caller that reads the status read a pass).
sed 's/\x1b\[[0-9;]*m//g' "$LOG" | grep -q "PANEL_TEST RESULT PASS" || exit 1
