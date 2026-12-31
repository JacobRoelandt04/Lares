.pragma library

// Terminals.js -- the window classes of the usual terminal emulators.

var CLASSES = ["kitty", "Alacritty", "foot", "footclient", "org.wezfurlong.wezterm", "com.mitchellh.ghostty",
               "org.kde.konsole", "konsole", "XTerm", "URxvt", "st-256color", "terminator", "com.gexperts.Tilix",
               "gnome-terminal-server", "org.gnome.Terminal", "org.gnome.Ptyxis", "xfce4-terminal", "rio",
               "cool-retro-term"];

// Is a window's class one of them? Whole, whatever the case.
function has(cls) {
    var c = String(cls || "").toLowerCase();
    return CLASSES.some(function (k) { return k.toLowerCase() === c; });
}
