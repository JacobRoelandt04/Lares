# Lares on a new machine

The steps in the order that works, each with its reason, and what differs from machine to machine. `lares doctor` can be run after the first step and
between any two: it loads the shell unseen to see whether it starts, says what this machine is, what each module can and cannot do with it and why, and
what could still be set. It changes nothing of yours. Of what could still be set, `TO DO` is what Lares needs, in the order to do it; a `-` is something
you may want, or leave. `lares setup` is that last part as a whole list, what is in place too.

**`lares setup --run` does it with you.** It goes through that same list, shows each step, asks, and does it: the packages, the deploy, the lines in
your config files (a diff first), the root steps (`sudo` asks for your password itself). Nothing happens without an answer, and Enter alone means no;
`q` stops, and the next run goes on from there. First comes what Lares needs, then what can wait, if you want to see it. It never takes a
step back out: the undo of a root step is in `lares setup R<n>`. The steps below are the same ones by hand, and say why.

What it finds of the machine is in `~/.local/state/lares/machine.json`. That is no setting: there is nothing in it to edit or to copy from another
machine, the shell looks again at each start, and says so when the hardware is other than it was (a new graphics card, a disk moved to another
computer).

## The steps

1. **The checkout**, and the command on your `PATH`:
   ```bash
   git clone https://github.com/JacobRoelandt04/Lares.git ~/.config/quickshell
   mkdir -p ~/.local/bin && ln -s ~/.config/quickshell/tools/shell/lares ~/.local/bin/lares
   ```
2. **The packages**: `lares doctor` prints the install lines for your distribution (Arch, Debian, Ubuntu, Fedora, openSUSE Tumbleweed, NixOS)
   with what is missing. First the programs nothing works without, among them Quickshell 0.3.2 or newer; run it again after those.
   Then what the modules use: without one of those, its feature is absent and the rest works. What each thing is for is in
   `tools/shell/needs.tsv`. **On NixOS** that is two lines in your `configuration.nix`, `imports = [ /home/you/.config/quickshell/nix ];` and
   `programs.lares.enable = true;`: the module takes the same list, and brings the lock's password file of step 3, Hyprland and
   power-profiles-daemon along (that one not beside TLP, TuneD or auto-cpufreq)
   (`programs.lares.without = [ "bridge" ];` leaves a part out). The fonts come with Lares (`assets/fonts/`). openSUSE's `quickshell` package is Noctalia's fork: the shell starts
   on it, but Lares is made for Quickshell itself.
3. **The lock's password file**, before anything can lock: root step R2. Without it the lock asks the TTY's own
   `login` stack, so it can always be opened, but a login keyring is not unlocked by it, and that stack may lock your account after three wrong
   passwords. `lares setup R2` prints the step, `lares setup --run R2` does it (NixOS has it from the module).
4. **Your settings.** `~/.config/quickshell/config/` is in no repository. Copy the folder from the other machine
   (`tar czf` and KDE Connect will do), or start empty; then `lares init` writes what this machine's hardware asks for (only files
   that are not there) and prints what your own files lack. Last it asks which programs may take the theme's colours. Until you say yes only
   Lares has them; `lares theme ask` asks again, `lares theme add kitty` takes one ([theme.md](theme.md), "Which programs follow").
5. **Your Hyprland config**: one line at the end of `~/.config/hypr/hyprland.lua`, which `lares binds` prints:
   ```lua
   pcall(dofile, os.getenv("HOME") .. "/.local/state/lares/shell/current/tools/shell/lares.lua")
   ```
   It loads the layer rules, one environment variable and what starts at login, from the deployed copy, so it follows every update. It binds
   no key by itself: `lares keys` prints a table to put above it, with a basic set of keys that are free on your machine, and lists what else can
   have a key. Lines of your own for the same things keep working instead of the file; `lares binds` compares either.
6. **What Lares takes the place of**: another notification daemon has to go, for only one program gets the notifications. `lares setup` names
   the one that runs and the one D-Bus would start again, each with its command; `lares binds` names the lines of your config that start one,
   and those that start another bar or another password agent, which may stay or go.
7. **`lares deploy`**, then log out and in (the autostart line runs `lares start`), or start it at once in the running session:
   `hyprctl dispatch 'hl.dsp.exec_cmd("'$HOME'/.local/state/lares/shell/current/tools/shell/lares start")'`. The first start writes
   `~/.config/hypr/config/panorama.lua` (the displays) by itself when your config already loads it.
8. **The lock, once, by hand** (the power reel), with a way out known first: Ctrl+Alt+F3, log in, and
   `~/.local/state/lares/lock/current/tools/lockscreen/lares-lock --rescue`. Only then hypridle, which locks before it suspends:
   `lares setup` has its lines, and the one that starts it at login. A user unit that is enabled is not enough in a Hyprland started by a login screen.
9. **The rest, each on its own.** `lares doctor` lists what is not there yet, with the command for each: the screen-time daemon, the theme in
   your other programs (`lares theme ask`), dictation (`tools/stt/setup.sh`, about 10 GB), a model for the chat,
   hibernation, silicon's helper (this one, ltop's and the screen-time daemon come ready built from GitHub, for x86_64; elsewhere `cargo` builds
   them), casting to a TV (off as shipped: `"cast": true` in `config/panorama.jsonc`, then `lares setup R9`;
   [panorama.md](panorama.md), "Casting to a TV"). It does not name the group-tabs plugin
   (`make -C tools/hypr-group-tabs && make -C tools/hypr-group-tabs install`) and the two lines of `~/.bashrc`
   (`tools/shell/sudo-offer.bash`, `lares session hook`).

## What differs from machine to machine

| | Where |
|---|---|
| a module this machine has no use for | `lares.jsonc` `"modules": { "silicon": false }`: no service, no button, no key, no process; read at the shell's start (a laptop's battery stays on the bar without silicon, and so do its warnings) |
| updates | `lares doctor` lists the enabled sources. Arch uses yay. Flatpak and Snap work independently, and global npm under your home is opt-in in [system_update.jsonc](../.examples/system_update.jsonc). |
| the size | nothing: the shell takes each monitor's scale in Hyprland, lowered where the bar would not fit, and draws a popup that is larger than the screen smaller; another size for the shell alone is `lares.jsonc` `scale.global` |
| the terminal, the file manager | nothing: the system's own; `lares setup` says which it found, `lares.jsonc` `terminal` and `files` name others |
| 12 or 24 hours, the order of a date | nothing: as `LC_TIME` says; `locale.jsonc` writes it another way |
| °C or °F, km or miles | nothing: as `LC_MEASUREMENT` says; `units` in `weather.jsonc` picks others |
| where you are | nothing: geoclue finds the weather's place, and until it has one the city of the system's time zone stands in; the stocks' totals are in the money of the time zone's country, with that country's inflation. `weather.jsonc` `locations` and `stocks.jsonc` `currency`, `inflation`, `dividendWithholding` and `indices` say it better |
| the power profile | nothing: power-profiles-daemon switches it (Fedora's `tuned-ppd`, TLP's `tlp-pd`), or silicon's helper once that is installed, which can tune it too ([silicon.md](silicon.md#without-the-helper-power-profiles-daemon)) |
| an LCD | `lares.jsonc` `"oled": { "enabled": false }` |
| the wallpapers | `theme.jsonc` `wallpapers`: a list may name pictures that are not here (they are left out of the draw) |
| a desktop's DP socket | `panorama.jsonc` `"portLabels": { "usbc": "DisplayPort" }` |
| the phone Bridge draws | nothing: a phone it has no portrait of is a plain one in the shape of its own screen; `lares phone` draws yours ([bridge.md](bridge.md), "Draw your own phone") |
| the displays themselves | the panorama popup; its data is `~/.local/state/lares/panorama/setups.json`, per machine |
| Hyprland's own lines | a git-ignored `config/host.lua` your `hyprland.lua` loads last with `pcall(require, "config/host")`, and a `hypridle.host.conf` for other times |

Nothing has to be switched off by hand for a battery, a backlight, a lid or a keyboard light that is not there: what reads one finds
nothing and does nothing. A machine with one graphics chip has a board of its own kind
([silicon.md](silicon.md#one-graphics-chip)). `silicon` is the one module that is a machine's own (an ASUS laptop's, with an Intel or an AMD CPU:
[what differs](silicon.md#an-amd-cpu)); its power profiles work anywhere.

## Suspend, on a machine nobody has seen sleep

`tools/dev/suspend_lab.py check` says what is known to be in the way, `history 400` every suspend the journal holds. Then, in a terminal of
yours (it asks for root by `sudo`): `stage devices`, `ladder`, `sleep`, each with `--without <module>` for a driver that refuses. The first two
are the kernel's rehearsals, the machine does not sleep. A test that never comes back is filed at the next `check`, with the kernel's last line.

A known one: the temperature sensors of DDR5 memory (`spd5118`) can refuse a suspend or fail to wake. Doing without that driver costs only the sticks'
temperatures. A refused suspend locks the screen and does nothing more.

Hibernation needs no swap partition: a swap FILE on ext4 as large as the memory and the `resume` hook in mkinitcpio; on UEFI systemd notes the
file's place itself (`HibernateLocation`), elsewhere `resume=` and `resume_offset=` say it. The reel offers Hibernate once the
machine's `config/power.jsonc` gives it a command ([power.md](power.md), Limits): wire it when a real hibernate and resume have passed there. On a machine
that cannot hibernate, `lares doctor` says what is missing.

Something does not work there: `lares doctor --report` prints what an issue needs, without your names, addresses and serial numbers.

## To work on the shell there

The dev kit (`tools/dev/`, [tools.md](tools.md)) needs more than the shell does: `mutter` (it hosts the nested Hyprland), `wtype`,
`wf-recorder`, `bubblewrap`, `rsync`, `lua`, `nodejs`, `qt6-shadertools` and `glslang` (the shaders), `python-numpy` and
`python-scipy` (the silkscreens). `tools/dev/lock_env.sh up` is the first thing to try. The quick tier is green but for what is not installed.

## Traps

- **An autologin or a greeter.** `lares-lock-session --boot` is in the autostart of every machine. With SDDM's autologin it is the
  boot's lock; behind a greeter that asked for the password it does nothing. Whatever it is not sure of, it locks.
- **The session's `PATH`** is not your terminal's: `~/.bashrc` is read by terminals only, and hypridle's `command -v screentimed`
  finds nothing in `~/.local/bin` until the session has it (`hl.env("PATH", ...)` in `host.lua`).
- **NVIDIA as the only GPU.** Name every EGL platform file but `09_nvidia_wayland2.json` in
  `__EGL_EXTERNAL_PLATFORM_CONFIG_FILENAMES` (`lares setup`, "NVIDIA EGL platform"), or every frame is held one refresh longer.
- **A dotfile manager that still owns the old files** (chezmoi's source with your old `.config/hypr`, kitty theme and
  starship prompt): an `apply` there puts them back over the new ones.
- **`theme.lua`, `hyprlock-colors.conf` and `hyprpaper.conf`** are written by `themectl`. Tracked in a repository two machines
  share, they differ at every theme switch.
- **`qt.qpa.services: Failed to register with host portal`** in the shell's log is Qt's `xdgdesktopportal` theme registering twice. It
  harms nothing; `~/.config/QtProject/qtlogging.ini` with `[Rules]` and `qt.qpa.services.warning=false` silences it.
