.pragma library

// The spec of config/theme.jsonc: the theme's settings (until 2026-12 the `theme` object of shell.jsonc, where they are still read while
// theme.jsonc does not exist; `lares config migrate` moves them). The grammar: ../ConfigCheck.js; the words are .examples/theme.jsonc's.
// Read by the shell (ShellConfig, ThemeControl, the curtain) and by themectl (targets, pairs, wallpapers).

var PATHS = ["either", undefined, ["path", undefined], ["list", undefined, ["path", undefined]]];

var SPEC = {
    apply: ["word", "themectl", ["shell", "themectl"]],
    targets: ["map", {}, ["bool", undefined], { keys: ["vscode", "wallpaper", "yazi", "hyprland", "kitty", "btop", "starship", "libadwaita", "gtk", "nwg-look",
        "gnome-accent", "evince", "gtk3-ini", "gtk4-ini", "fastfetch", "hyprlock", "windows-vm"] }],
    pairs: ["list", [], ["text", undefined]],
    curtain: ["bool", true],
    curtainRepaint: ["bool", true],
    curtainRepaintFrames: ["int", 2, 1, 60],
    curtainRepaintClassFrames: ["map", {}, ["int", undefined, 1, 60], { sample: true }],
    curtainRepaintDebug: ["bool", false],
    curtainRepaintDebugMs: ["int", 900, 200, 5000],
    curtainStyle: ["word", "cycle", ["radial", "peel", "louvres", "herringbone", "hexes", "argyle", "chevron", "truchet", "cycle"]],
    curtainOrigin: ["word", "cursor", ["cursor", "static", "dynamic"]],
    curtainLive: ["bool", true],
    wallpapers: ["map", {}, { light: PATHS, dark: PATHS }],
    wallpaperFit: ["word", "cover", ["cover", "contain", "tile", "fill"]]
};
