# Removing Lares

`lares uninstall --run` removes Lares with you. It walks the list below, shows each command or change, asks, and does it. Nothing happens
without an answer, and Enter alone means no.

| Answer | What it does |
|---|---|
| `y` | this step |
| `n`, or Enter | not this one |
| `a` | this step and the rest of its part. Not offered for what cannot be made again: your own data, your displays, Lares itself |
| `q` | stop. What is done stays done, and the next run goes on from there |

`sudo` asks for your password itself, for the steps that need it. `lares uninstall` without the flag prints the same list and changes nothing.
Either way, what is gone is no longer listed the next time.

## The order

1. **What runs as root.** The boot lock, the package hooks, the helpers and their rules. First, because most of them are taken out by their
   own installer (`install.sh --uninstall`), which is in the repository. `lares setup R<n>` prints the same steps one at a time, for when
   you want only one of them gone.
2. **Your own files that name Lares**, with file, line and text: the line that loads `lares.lua`, your keys, hypridle's locks, a line in
   `~/.bashrc`. `--run` shows a diff of each file and turns those lines into comments, so you can still read them and take them back. A line that is
   part of something bigger, and every script, it leaves alone: it offers to open your editor there. Without Lares there is no launcher, no
   lock and no notification daemon, so decide on those before you log out.
3. **What it set up for other programs.** `themectl restore` puts back the files and the settings of other programs that the theme wrote, the screen-time daemon
   goes, a notification daemon you masked comes back.
4. **The shell stops.** `--run` stops it after asking; the bars go and your windows stay. By hand, log out and in. Then the displays:
   `config/panorama.lua` is written by Lares, and `--run` replaces it with plain `hl.monitor` lines for the displays that are plugged in.
   Any other display gets Hyprland's own choice.
5. **What it kept.** First copies and caches, which would be made again. Then what is yours: chats, timers, the clipboard's history, screen
   time, saved sessions. `--run` first offers to put these and your settings in one archive in your home (`lares-kept-<date>.tar.gz`). Your
   notes are ordinary files in a folder of your own and stay.
6. **Lares itself**: `~/.config/quickshell`, with your settings in `config/`.

## Mind these

- **An autologin.** If the machine logs in without a password, it is Lares that locks the screen. The command says so when it finds one, and
  has a step that makes the login screen ask for the password again.
- **The system snapshots** outlive their tool. On btrfs they are snapper's (`snapper list`), elsewhere they are in `/.lares-snapshots`.
- **The packages** stay, other programs use them. `tools/shell/needs.tsv` lists what Lares asked for.
- **Only for a while?** Take the one line out of your Hyprland config and log in again. Nothing else has to go: Lares does nothing until it is started.

## How it is built

`tools/shell/lares-uninstall.sh`, read by `lares`: it uses the paths and the root steps `lares setup` knows. Something new that Lares puts
outside its own folders needs its line there, through `un_cmd`: that prints the command, or asks and runs it, so the printed list and `--run`
cannot differ. `lares-uninstall.py` decides which lines of yours are whole statements, and writes the displays. Checked by the scenario `uninstall` of `tools/dev/lares_deploy_probe.sh`: a home with
everything in it is the same after the command, and after the printed lines nothing of Lares is left and everything else is. The same for
`--run`, in a terminal with typed answers and a stand-in `sudo`.
