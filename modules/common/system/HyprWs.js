.pragma library

// HyprWs.js -- the identity of a workspace in what Hyprland says, and whether a window is fullscreen.
//
// Hyprland 0.57 gives a special or named workspace no number any more: `hyprctl -j` answers { address: "special:default", type: "special", name: ... }
// with no `id`, the events carry the name in the id's field ("special:default,special:default,eDP-1", "dev,dev"), and Quickshell's own
// workspace object reads id -1 for it. Up to 0.56 it was a negative id. So a workspace's key is its number when it has one, else its name,
// and 0 for "none" (`{ address: "", type: "", name: "" }`, the monitor's specialWorkspace with nothing shown, or an empty event).
function key(w) {
    if (!w)
        return 0;
    const id = w.id;
    if (id !== undefined && id !== null && id !== "" && isFinite(Number(id)))
        return Number(id);
    if (w.name)
        return String(w.name);
    return id ? String(id) : 0;
}

// The name of a special workspace as `hl.dsp.workspace.toggle_special` takes it, from its key ("special:default" -> "default"); "" for any
// other workspace, and for the ones a session restore stages its windows on (docs/contracts/session.md): nobody is to open those.
function specialName(key) {
    const m = /^special:(?!lsr-)(.+)$/.exec(String(key));
    return m ? m[1] : "";
}

// Whether a window of `hyprctl -j clients` / `activewindow` hides the bars: its `fullscreen` is a set of bits, 1 maximized (the bars stay on
// show) and 2 fullscreen.
function isFullscreen(w) {
    return !!w && (Number(w.fullscreen) & 2) !== 0;
}
