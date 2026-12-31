pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io

import "../components"
import "../components/JsonComments.js" as JsonComments
import "../system"

// The picture themectl selected for the active theme and mode. Its first
// apply in a session can change the pick after the boot lock has appeared.
// Follow both the slot and the bag without drawing from it ourselves.
Singleton {
    id: root

    readonly property string fit: root._settings.wallpaperFit || "cover"
    readonly property string _home: Quickshell.env("HOME") || ""
    readonly property string _stateHome: Quickshell.env("XDG_STATE_HOME") || (root._home + "/.local/state")
    property var _settings: ({})
    property var _picks: ({})
    property var _active: ({})
    function _select(): void {
        root._active = { name: Theme.themeName, mode: Theme.mode };
    }
    Connections {
        target: Theme
        function onSettled() { root._select(); }
    }

    // The local path forms accepted by themectl's wallpaper target.
    function _expand(path: string): string {
        const dirs = {
            HOME: root._home,
            XDG_STATE_HOME: root._stateHome,
            XDG_CONFIG_HOME: Quickshell.env("XDG_CONFIG_HOME") || root._home + "/.config",
            XDG_DATA_HOME: Quickshell.env("XDG_DATA_HOME") || root._home + "/.local/share",
            XDG_CACHE_HOME: Quickshell.env("XDG_CACHE_HOME") || root._home + "/.cache",
            XDG_RUNTIME_DIR: Quickshell.env("XDG_RUNTIME_DIR")
        };
        const p = path.replace(/\$\{([A-Z_]+)\}/g, (s, key) => dirs[key] || s);
        return p.startsWith("~/") ? root._home + p.slice(1) : p;
    }

    readonly property string source: {
        const byTheme = root._settings.wallpapers?.[root._active.name];
        const slot = byTheme?.[root._active.mode];
        const list = typeof slot === "string" ? [slot] : (slot && typeof slot === "object" && typeof slot.length === "number" ? slot : []);
        const abs = [];
        for (let i = 0; i < list.length; i++) {
            const p = list[i];
            if (typeof p !== "string" || p.length === 0)
                continue;
            const a = root._expand(p);
            if (a.startsWith("/"))
                abs.push(a);
        }
        if (abs.length === 0)
            return "";
        const pick = root._picks[root._active.name + "." + root._active.mode];
        const path = abs.includes(pick) ? pick : abs[0];
        return "file://" + path.split("/").map(part => encodeURIComponent(part)).join("/");
    }

    // The theme's settings: theme.jsonc's top level when it exists, else the `theme` object of the shell's own file (lares.jsonc, or
    // shell.jsonc before it is moved) -- ShellConfig's rule.
    function _read(): void {
        let th = null;
        try {
            const tt = themeFile.textNow();
            if (tt.trim().length > 0) {
                th = JSON.parse(JsonComments.strip(tt));
            } else {
                const t = file.textNow() || formerFile.textNow();
                const obj = t.trim().length > 0 ? JSON.parse(JsonComments.strip(t)) : null;
                th = obj && typeof obj === "object" ? obj.theme : null;
            }
        } catch (e) {
            // a file that does not parse names no picture here; the shell says why
        }
        root._settings = th && typeof th === "object" ? th : {};
    }

    // themectl's bag: per "<theme>.<mode>" slot its `last`, the picture on screen. Anything unreadable is no pick.
    function _readBag(t: string): void {
        let picks = {};
        try {
            const slots = JSON.parse(t).slots;
            for (const k in slots)
                if (slots[k] && typeof slots[k].last === "string")
                    picks[k] = slots[k].last;
        } catch (e) {
            // no bag yet: the first of each list
        }
        root._picks = picks;
    }

    ConfigFile {
        id: file
        path: RepoRoot.dir + "/config/lares.jsonc"
        onLoaded: root._read()
        onLoadFailed: root._read()
    }
    ConfigFile {
        id: formerFile
        path: RepoRoot.dir + "/config/shell.jsonc"
        onLoaded: root._read()
        onLoadFailed: root._read()
    }
    ConfigFile {
        id: themeFile
        path: RepoRoot.dir + "/config/theme.jsonc"
        onLoaded: root._read()
        onLoadFailed: root._read()
    }
    FileView {
        id: bagFile
        path: root._stateHome + "/theme/wallpaper-bag.json"
        blockLoading: true
        printErrors: false
        watchChanges: true
        onFileChanged: bagFile.reload()
        onTextChanged: root._readBag(bagFile.text())
    }
    Component.onCompleted: {
        root._read();
        root._readBag(bagFile.text());
        root._select();
    }
}
