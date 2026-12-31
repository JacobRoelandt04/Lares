-- lares.lua -- what Lares needs of Hyprland, loaded by ONE line at the end of your hyprland.lua (`lares binds` prints it):
--
--     pcall(dofile, os.getenv("HOME") .. "/.local/state/lares/shell/current/tools/shell/lares.lua")
--
-- (`pcall`: with nothing deployed yet the file is not there, and your config loads without it.) It sets the layer rules, one environment
-- variable, the theme's colours for the borders (once you let it) and what starts at login. Your keys are yours: it binds none but those of a table you write ABOVE that line, key = action:
--
--     lares_keys = {
--         ["ALT + SPACE"] = "launcher",
--         ["SUPER + L"]   = "lock",
--     }
--
-- `lares keys` lists the actions, which keys they have and which are free. An action takes as many keys as you like. What a bind needs beside
-- its key (a volume key also works on the lock screen) is in the actions below, so the table never says it. Lines of your own instead of this file
-- (hl.bind(..., hl.dsp.global("lares:launcher")), the rules, the autostart lines) are as good.
--
-- THE ONE PLACE. tools/shell/lares-config.py READS this file, it has no table of its own: an action is one line of `actions`, `key` is what
-- `lares keys` proposes, `basic` puts it in a newcomer's first table; a rule, a variable and a start line are one call each, their texts built
-- from literals, SHELL, LOCK, SH and LK alone. tools/dev/lares_tool_probe.sh holds the actions to the shell's global shortcuts and the rules to
-- the surfaces it opens; tools/dev/lares_lua_env_probe.sh loads this file in a real Hyprland.

local SHELL = debug.getinfo(1, "S").source:match("^@(.*)/tools/shell/lares%.lua$") or error("lares.lua: loaded from an unknown place")
local LOCK = SHELL:gsub("/shell/current$", "/lock/current")
local function quoted(path) return path:find("[^%w_./-]") and "'" .. path:gsub("'", "'\\''") .. "'" or path end
local SH, LK = quoted(SHELL), quoted(LOCK)             -- the same two, in a shell command

-- name: the shell's global shortcut lares:<name>, or with `run` a name of this file for a command. opt: "locked" also while the session is locked,
-- "nonconsuming" the application gets the key too.
local actions = {
    { name = "launcher", key = "ALT + SPACE", basic = true, does = "The application launcher" },
    { name = "lock", key = "SUPER + L", basic = true, does = "Lock the session" },
    { name = "clipboard", key = "ALT + V", basic = true, does = "The clipboard's history" },
    { name = "osd-volume-up", key = "XF86AudioRaiseVolume", opt = "locked", basic = true, does = "Volume up" },
    { name = "osd-volume-down", key = "XF86AudioLowerVolume", opt = "locked", basic = true, does = "Volume down" },
    { name = "osd-volume-mute", key = "XF86AudioMute", opt = "locked", basic = true, does = "Sound off and on" },
    { name = "osd-mic-mute", key = "XF86AudioMicMute", opt = "locked", basic = true, does = "Microphone off and on" },
    { name = "osd-brightness-up", key = "XF86MonBrightnessUp", opt = "locked", basic = true, does = "Screen brighter" },
    { name = "osd-brightness-down", key = "XF86MonBrightnessDown", opt = "locked", basic = true, does = "Screen darker" },
    { name = "osd-brightness-up-fine", key = "SHIFT + XF86MonBrightnessUp", opt = "locked", does = "Screen brighter, a small step" },
    { name = "osd-brightness-down-fine", key = "SHIFT + XF86MonBrightnessDown", opt = "locked", does = "Screen darker, a small step" },
    { name = "osd-kbd-up", key = "XF86KbdBrightnessUp", opt = "locked", does = "Keyboard light brighter" },
    { name = "osd-kbd-down", key = "XF86KbdBrightnessDown", opt = "locked", does = "Keyboard light darker" },
    { name = "osd-media-toggle", key = "XF86AudioPlay", opt = "locked", does = "Music: play or pause" },
    { name = "osd-media-next", key = "XF86AudioNext", opt = "locked", does = "Music: the next one" },
    { name = "osd-media-prev", key = "XF86AudioPrev", opt = "locked", does = "Music: the one before" },
    { name = "osd-media-stop", key = "XF86AudioStop", opt = "locked", does = "Music: stop" },
    { name = "osd-lockkeys", key = "CAPS + Caps_Lock", opt = "nonconsuming", does = "A card when Caps Lock or Num Lock (MOD2 + Num_Lock) changes" },
    { name = "picker", key = "ALT + PERIOD", does = "Emoji and symbols" },
    { name = "notes", key = "ALT + N", does = "The notes" },
    { name = "ltop", key = "CTRL + SHIFT + ESCAPE", does = "The system monitor" },
    { name = "clock", key = "SUPER + ALT + C", does = "The clock and the calendar" },
    { name = "weather", key = "SUPER + ALT + W", does = "The weather" },
    { name = "stocks", key = "SUPER + ALT + S", does = "The stocks" },
    { name = "player", key = "SUPER + ALT + M", does = "The music player" },
    { name = "audio", key = "SUPER + ALT + V", does = "The sound devices and volumes" },
    { name = "aerial", key = "SUPER + ALT + I", does = "The network and Bluetooth" },
    { name = "bridge", key = "SUPER + ALT + P", does = "The phone" },
    { name = "panorama", key = "SUPER + ALT + D", does = "The displays" },
    { name = "silicon", key = "SUPER + ALT + B", does = "The battery, the processor and the graphics card" },
    { name = "notifications", key = "SUPER + ALT + N", does = "The notifications" },
    { name = "llm", key = "SUPER + ALT + A", does = "The chat with the local model" },
    { name = "theme", key = "SUPER + ALT + T", does = "The themes" },
    { name = "update", key = "SUPER + ALT + U", does = "The system update" },
    { name = "bars", key = "SUPER + F2", does = "Hide or show all the bars" },
    { name = "screenshot", key = "SUPER + SHIFT + S", run = SH .. "/tools/osd/shot.sh region", does = "A screenshot of a region" },
    { name = "restart", key = "SUPER + SHIFT + F12", run = SH .. "/tools/shell/lares restart", does = "Restart a shell that hangs" },
    { name = "dictate", key = "SUPER + ALT + R", does = "Dictate into the focused field" },
    { name = "dictate-nl", key = "SUPER + SHIFT + ALT + R", does = "Dictate in the second language" },
    { name = "dictate-source", key = "SUPER + CTRL + ALT + R", does = "Transcribe the focused window's sound" },
    { name = "dictate-ask", key = "SUPER + ALT + Q", does = "Ask the local model by voice" },
}

-- Hyprland fades every layer surface in and out (~0.5 s) unless a rule says no_anim, and a rule is per namespace. The edge reservers have none
-- and are empty: nothing to fade.
hl.layer_rule({ name = "lares_bar_noanim", match = { namespace = "^lares-bar$" }, no_anim = true })
hl.layer_rule({ name = "lares_osd_pill_noanim", match = { namespace = "^osd-pill$" }, no_anim = true })
hl.layer_rule({ name = "lares_auth_pill_noanim", match = { namespace = "^auth-pill$" }, no_anim = true })
hl.layer_rule({ name = "lares_curtain_noanim", match = { namespace = "^lares-curtain$" }, no_anim = true })
hl.layer_rule({ name = "lares_toast_pill_noanim", match = { namespace = "^toast-pill$" }, no_anim = true })

-- `quickshell ipc` finds the deployed shell from any terminal
hl.env("QS_CONFIG_PATH", SHELL .. "/shell.qml")

hl.on("hyprland.start", function()
    hl.exec_cmd(LK .. "/tools/lockscreen/lares-lock-session --boot")          -- the boot lock: first; nothing behind a greeter that asked for the password
    hl.exec_cmd(SH .. "/tools/shell/lares start")                             -- the shell: under its supervisor
    hl.exec_cmd(SH .. "/tools/theme/themectl apply --login")                  -- the theme: the desktop's, unless theme.jsonc apply is "shell"
    hl.exec_cmd(LK .. "/tools/lockscreen/lares-lock-warm --if-stale")         -- the lock's shaders: the veils' cache, warmed when stale
end)

-- the colours of the borders and the shadow, when themectl writes them (`lares theme add hyprland`); without the file nothing happens
pcall(require, "config/theme")

local byName = {}
for _, a in ipairs(actions) do byName[a.name] = a end
for key, name in pairs(lares_keys or {}) do
    local a = byName[name]
    if a then
        hl.bind(key, a.run and hl.dsp.exec_cmd(a.run) or hl.dsp.global("lares:" .. name),
                { locked = a.opt == "locked", non_consuming = a.opt == "nonconsuming", description = "lares:" .. name })
    else -- a key that cannot exist: the one way a config file has to say something in Hyprland's own bar of errors, until it is mended
        hl.bind("lares_keys has no action \"" .. tostring(name) .. "\" (lares keys lists them)", hl.dsp.global("lares:none"))
    end
end
