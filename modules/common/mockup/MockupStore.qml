pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io
import "../system"

// =============================================================================
// MockupStore -- the file side of a mockup's control panel.
//
// "Save" keeps the modified values beside the user's config, in
// config/looks.json (tools/lib/looks.py), through tools/dev/mockup_promote.py
// save. git does not see that folder, so a Save never stands in the way of the
// next `git pull`. The script finds where the module ships each value (its own
// declaration, or -- for a component other modules share -- the module's own
// use of it) and refuses what would break (a binding default, a sentinel, a
// colour literal over a theme token, a protected module): such a row is kept
// too, and only the mockup shows it. Then `lares looks apply` makes the
// deployed copy again with the values laid over it, and the shell restarts on
// it. No source file changes: `lares looks ship <module>` is the command that
// turns the values into a commit.
//
// A mockup a person opens shows the kept values (`loadLooks`), and they are
// what the * marks and Reset compare against. A scripted run (a grab, a probe)
// shows the `val:` entries, so its picture does not depend on whose machine it
// is on; MOCKUP_LOOKS names a file for one that wants it.
//
// A value is kept in the form its entry holds it: a number as a
// number, a colour as "#RRGGBB", a bool as JSON `true`.
//
// Profiles are one JSON file each under `profileDir`, in the same
// {listId: {prop: value}} shape the save script takes
// (tools/dev/mockup_profiles.py). Its `list` brings every profile's values along,
// so Load is a pure in-memory apply and switching between two sets is
// instant.
//
// One profile is reserved: `default.json` is every registered entry at its
// `val:`, rewritten from the QML at every launch. The `val:` entries are the
// source of truth while designing, but a module deployed into the bar reads
// values from JSON, not from QML -- this is that file. Because it is derived,
// saving over it or deleting it is refused on both sides.
// =============================================================================
Scope {
    id: store

    property MockupRegistry registry: null
    // Absolute path of the mockup's own file: its rows are read from it.
    property string mockupFile: ""
    // Directory the profile JSON files live in.
    property string profileDir: ""
    readonly property string scriptsDir: RepoRoot.dir + "/tools/dev"

    // ---- Save ---------------------------------------------------------------
    property string saveStatus: ""
    // One line for the strip: what the last Save did to the module (files, commit, refusals)
    property string saveSummary: ""
    property bool saveSummaryBad: false
    // THE MOCKUP'S FILE, PROVEN BEFORE THE BUTTON IS DRAWN. `mockupFile` is
    // derived from `moduleId` unless the mockup says otherwise, and a deploy
    // finds the kept values' rows by that file's name: with a wrong one they
    // would be kept and never reach the shell. `blockLoading` because the
    // answer is wanted in the same frame as the button.
    readonly property bool mockupFileFound: store._probeText.length > 0
    property string _probeText: ""
    function _probe() {
        let t = "";
        try { t = _mockupProbe.text(); } catch (e) { t = ""; }
        store._probeText = t;
    }
    FileView {
        id: _mockupProbe
        path: store.mockupFile
        blockLoading: true
        printErrors: false
        // A FileView does NOT load again when its path is repointed, and this
        // one is pointed once the window has resolved MOCKUP_REPO.
        onPathChanged: { reload(); store._probe(); }
        onLoaded: store._probe()
        onTextChanged: store._probe()
    }
    Component.onCompleted: store._probe()
    readonly property bool saving: saveProc.running

    // ---- where a Save goes ------------------------------------------------------
    // The tree the mockup belongs to (MockupWindow.repoDir), the mockup's path in it, the file the values are
    // kept in, and why the deployed shell is NOT asked to follow from here ("" = it is).
    property string repoDir: ""
    property string mockupRel: ""
    property string looksFile: ""
    property string shellBlock: ""
    // tools/shell/lares; "" = <repoDir>/tools/shell/lares. A probe names its stub.
    property string lares: ""
    property var _pendingSave: ({})
    // The mockup's name in the file: its own file's (tools/lib/looks.py).
    readonly property string looksName: store.mockupFile.replace(/^.*\//, "").replace(/\.qml$/, "")

    FileView {
        id: looksView
        path: store.looksFile
        blockLoading: true
        printErrors: false
    }
    // The kept values into the mockup, as what is saved: no * on them, and Reset goes back to them.
    function loadLooks() {
        const text = looksView.text();
        if (!text || !store.registry)
            return;
        try {
            const mine = (JSON.parse(text) || {})[store.looksName];
            if (!mine || typeof mine.values !== "object")
                return;
            store.registry.applyValues(mine.values);
            store.registry.adoptDefaults(mine.values);
            store.registry.pickShared(mine.shared || []);
        } catch (e) {
            store.saveSummary = store.looksFile + " is not used: " + e;
            store.saveSummaryBad = true;
        }
    }

    Process {
        id: saveProc
        stdout: StdioCollector {
            id: saveOut
        }
        stderr: StdioCollector {
            id: saveErr
        }
    }
    // A Connections handler rather than onExited on the Process: qmllint
    // cannot see QProcess::ExitStatus and warns on every inline onExited.
    Connections {
        target: saveProc
        function onExited() {
            store._saveDone();
        }
    }
    function saveToMockup() {
        if (saveProc.running || !store.registry)
            return;
        // Not the themed lists (the theme's) nor the file-backed ones (their
        // own file keeps them; a val: saved for them would lie at the next
        // launch): registry.savedIds().
        const changes = store.registry.collect(store.registry.savedIds(), true);
        if (Object.keys(changes).length === 0) {
            store.saveStatus = "nothing to save: no value of the mockup's own differs from the saved one";
            store.saveSummary = "";
            return;
        }
        store._pendingSave = changes;
        const args = ["python3", store.scriptsDir + "/mockup_promote.py", "save", store.mockupRel !== "" ? store.mockupRel : store.mockupFile,
                      JSON.stringify(changes), "--root", store.repoDir !== "" ? store.repoDir : RepoRoot.dir, "--looks", store.looksFile];
        if (store.shellBlock !== "")
            args.push("--no-shell", store.shellBlock);
        const picks = store.registry.sharedKeys(changes);
        if (picks.length > 0)
            args.push("--shared", picks.join(","));
        if (store.lares !== "")
            args.push("--lares", store.lares);
        saveProc.command = args;
        store.saveSummary = "saving…";
        store.saveSummaryBad = false;
        saveProc.running = true;
    }
    function _saveDone() {
        const out = saveOut.text.trim();
        const err = saveErr.text.trim();
        // Adopt exactly what the script kept, so a prop it did not keeps its * and its old default.
        const adopted = {};
        const lines = out.split("\n");
        for (const line of lines) {
            const m = /^(kept|back)\s+(\w+)\.(\w+):/.exec(line);
            if (!m || !store._pendingSave[m[2]])
                continue;
            if (!adopted[m[2]])
                adopted[m[2]] = {};
            adopted[m[2]][m[3]] = store._pendingSave[m[2]][m[3]];
        }
        store.registry.adoptDefaults(adopted);
        store.saveStatus = out + (err.length > 0 ? "\nsave failed:\n" + err : "");
        store.saveSummary = store._summary(lines, err);
        store.saveSummaryBad = err.length > 0 || /FAILED/.test(out);
    }
    // The line under the strip: what happened, the most important first, short enough to read in the panel's
    // width (the whole report is on hover and on the Profiles tab).
    function _summary(lines, err) {
        const count = /^looks: (\d+) kept, (\d+) back to Lares's own, (\d+) only shown by the mockup;/.exec(lines.find(l => l.indexOf("looks: ") === 0) || "");
        const code = /^shell: lares looks apply exited (\d+)/.exec(lines.find(l => /^shell: lares looks apply exited/.test(l)) || "");
        const has = t => lines.some(l => l.indexOf("shell: ") === 0 && l.indexOf(t) > 0);
        const parts = [];
        if (count) {
            if (Number(count[1]) > 0)
                parts.push("saved " + count[1]);
            if (Number(count[2]) > 0)
                parts.push(count[2] + " back to Lares's own");
            if (Number(count[3]) > 0)
                parts.push(count[3] + " only shown here");
        }
        if (code && Number(code[1]) === 0)
            parts.push(has("nothing is deployed") ? "nothing is deployed yet" : has("the shell restarted") ? "the shell restarted with it"
                : has("no shell runs") ? "the next shell wears it" : "the shell wears it already");
        else if (code && Number(code[1]) === 4)
            parts.push("the shell follows later (a package update runs)");
        else if (code)
            parts.push("the shell did NOT follow (lares looks apply)");
        else if (has("not asked: "))
            parts.push("the shell was not asked");
        else if (has("is not there"))
            parts.push("no lares here to ask the shell");
        if (err.length > 0)
            parts.push("FAILED: " + err.split("\n").pop());
        return parts.join("; ");
    }

    // ---- what Save would do with each row (tools/dev/mockup_promote.py plan) -----------------
    // Read once, a moment after load and only for an interactive session: a scripted mode (a grab, a
    // render, a probe) never asks, so its panel is byte for byte what it was.
    property string planError: ""
    Process {
        id: planProc
        stdout: StdioCollector {
            id: planOut
        }
        stderr: StdioCollector {
            id: planErr
        }
    }
    Connections {
        target: planProc
        function onExited() {
            store._planDone();
        }
    }
    function loadPlan() {
        if (planProc.running || !store.registry || store.mockupRel === "")
            return;
        planProc.command = ["python3", store.scriptsDir + "/mockup_promote.py", "plan", store.mockupRel, "--root", store.repoDir];
        planProc.running = true;
    }
    function _planDone() {
        try {
            const o = JSON.parse(planOut.text);
            store.registry.plan = o.rows || {};
            store.planError = "";
        } catch (e) {
            store.planError = planErr.text.trim().split("\n").pop() || String(e);
        }
    }

    // ---- Profiles ---------------------------------------------------------
    property var profiles: ({})
    property var profileNames: []
    property string currentProfile: ""
    property string profileStatus: ""
    readonly property bool profileBusy: profileProc.running

    // The derived profile: every entry's `val:`, rewritten at every launch.
    readonly property string defaultProfileName: "default"
    // The profiles a user made, which is what the Profiles tab lists; the
    // derived one gets a row of its own because its buttons differ.
    readonly property var savedProfileNames: store.profileNames.filter(n => !store.isDefaultProfile(n))
    // Matched the way tools/dev/mockup_profiles.py matches it, so the GUI and a
    // hand-run command refuse the same names.
    function isDefaultProfile(name) {
        return String(name).trim().toLowerCase() === store.defaultProfileName;
    }
    // Every entry's `val:` in the profile shape, normalised through the
    // registry's own helpers so a default value and a saved one are written
    // identically (0.30000000000000004 -> 0.3, colours upper case, a bool
    // left the bool it is -- rounding one through a Number would write the
    // derived default of a switch as 1 and read back as a number for ever --
    // a text as its text, a colour that follows a token as "@<token>").
    function defaultValues() {
        const out = {};
        if (!store.registry)
            return out;
        for (const id of store.registry.listIds) {
            const es = store.registry.entries(id);
            if (es.length === 0)
                continue;
            out[id] = {};
            for (const e of es)
                if (e.val !== undefined)
                    out[id][e.prop] = store.registry.defaultForm(id, e);
        }
        return out;
    }

    Process {
        id: profileProc
        property string mode: ""
        stdout: StdioCollector {
            id: profileOut
        }
        stderr: StdioCollector {
            id: profileErr
        }
    }
    Connections {
        target: profileProc
        function onExited() {
            store._profileDone();
        }
    }
    function _profileRun(mode, args) {
        if (profileProc.running)
            return false;
        profileProc.mode = mode;
        profileProc.command = ["python3", store.scriptsDir + "/mockup_profiles.py"].concat(args);
        profileProc.running = true;
        return true;
    }
    // Latched, not a one-shot at startup: the derived default must be written
    // before anything lists the directory, and there is one process for both,
    // so the write is folded into the first listing and the list follows it
    // from _profileDone. Starting it from Component.onCompleted instead would
    // leave the process busy when MockupWindow calls refreshProfiles(), and
    // that first listing would simply be dropped.
    property bool defaultWritten: false
    // Whether this launch may write the derived default at all. The window
    // decides (MockupWindow._mayWriteDefault): a copy whose mockup file is not
    // the repo's may not write the repo's.
    property bool writeDefault: true

    function refreshProfiles() {
        if (!store.defaultWritten && store.writeDefault && store.registry
                && store._profileRun("default", ["default", store.profileDir, JSON.stringify(store.defaultValues())])) {
            store.defaultWritten = true;
            return;
        }
        store._profileRun("list", ["list", store.profileDir]);
    }
    function saveProfile(name) {
        if (!store.registry)
            return;
        if (store.isDefaultProfile(name)) {
            store.profileStatus = store.defaultProfileName + " is rewritten from the mockup's val: entries at every launch — save under another name";
            return;
        }
        if (store._profileRun("save", ["save", store.profileDir, name, JSON.stringify(store.registry.collect(store.registry.listIds, false))]))
            store.currentProfile = name;
    }
    function deleteProfile(name) {
        if (store.isDefaultProfile(name)) {
            store.profileStatus = store.defaultProfileName + " is rewritten from the mockup's val: entries at every launch — it cannot be deleted";
            return;
        }
        if (store._profileRun("delete", ["delete", store.profileDir, name]) && store.currentProfile === name)
            store.currentProfile = "";
    }
    function loadProfile(name) {
        const p = store.profiles[name];
        if (!p || !store.registry) {
            store.profileStatus = "no profile " + name;
            return;
        }
        store.registry.applyValues(p);
        store.currentProfile = name;
        store.profileStatus = "loaded " + name;
    }
    function validProfileName(s) {
        return /^[A-Za-z0-9][A-Za-z0-9 ._-]{0,63}$/.test(s.trim());
    }
    function _profileDone() {
        const out = profileOut.text.trim();
        const err = profileErr.text.trim();
        if (profileProc.mode === "list") {
            try {
                const o = JSON.parse(out);
                store.profiles = o.profiles || {};
                store.profileNames = o.names || [];
            } catch (e) {
                store.profileStatus = err.length > 0 ? err : "profile list: " + e;
            }
            return;
        }
        // Writing the derived default is routine and happens once per launch,
        // so only its failure is worth a word on the panel; the listing it
        // deferred follows here like any other operation's.
        if (err.length > 0)
            store.profileStatus = err;
        else if (profileProc.mode !== "default")
            store.profileStatus = out;
        Qt.callLater(store.refreshProfiles);
    }
}
