# ltop — the system monitor

ltop is btop inside Lares: the same boxes, keys and mouse, in a popup that rises from the bottom-left corner on
Ctrl+Shift+Escape, drawn in the shell's material and theme, with the columns btop lacks (GPU %, GPU memory, network
and disk per process, the app and its window) and boxes for the NPU and every sensor. It lays itself out as btop
does: every box takes the lines it needs, a line or a part gives way by btop's order when the width is gone (`Free:`
before `Used:`, `Top:` before `Total:`), nothing overlaps or shows half at any size, and the spare height is the process
list's (`modules/ltop/data/LtopLayout.js`, btop's `Draw::calcSizes` and each box's draw in pixels). The brief is
`feedback/general.md` ("New system monitoring module"); the fixed names are `docs/contracts/ltop.md`.

## Where it lives

| part | path |
|---|---|
| the collector (root daemon, Rust) | `helpers/ltopd/` (`install.sh`, `units/`, `NOTICE`: btop's Apache-2.0 attribution) |
| the central password check | `helpers/lares-pam/`, `tools/shell/root/lares-password.pam` (`docs/contracts/password_auth.md`) |
| the module | `modules/ltop/` |
| its settings | `config/ltop.jsonc` (example `.examples/ltop.jsonc`) |

## Opening it

**Ctrl+Shift+Escape** opens ltop out of the bottom slim bar's start: it grows out of the bottom-left corner on both
axes (as the toasts do) and rests there, joined to the bottom and left bars, where btop's floating window stood; the key
again closes it. lares.jsonc `outlets.ltop` moves it
(`{ "bar": "left" | "right" | "bottom", "along": px }`; it has no button, so never a top bar) and `modules.ltop: false`
switches the whole module off.

**The keyboard.** Opened by the key, ltop has the keys at once, and the pointer stays with your windows: a wheel or a click
in the window under the pointer reaches that window (PopupKeys "keyHeld", [contracts/popup_keys.md](contracts/popup_keys.md)).
Once the pointer has moved onto ltop, the keys follow the pointer: click into a window and it gets your typing, while ltop
stays open. **Escape** steps back first (a
dialog, the help, the filter, the options or the detail) and then closes. **No letter closes it**: `q` does nothing.

## Keys (btop 1.4.8's, with Escape and q as above)

| key | what |
|---|---|
| 1 2 3 4 / 5 6 7 8 | toggle the cpu, mem, net, proc / gpu, disks, sensors, npu boxes |
| + / −, or the header's `- 1000ms +` | the update interval: 250 ms, 500 ms, 1 s, 2 s, 3 s, 5 s, 10 s (kept) |
| p / P, or a sideways two-finger swipe | the next / previous preset (lists of boxes in ltop.jsonc) |
| Left / Right | the sort column (the header click too); `r` reverses |
| Up Down PageUp PageDown Home End | select a process |
| Enter, or a double click | the detail beside ltop: its graphs, command line, files, Terminate / Kill |
| f or / | the filter (words; `!` first makes it a regex); Delete clears it; Ctrl+U / Ctrl+W / Ctrl+Backspace / Alt+Backspace kill as in every other field (EditKeys) |
| e / E | tree mode / collapse all; with a process selected + − expand and collapse it, Space toggles, C children |
| g | app mode: one row per app, its icon, a click focuses its window |
| t k s | terminate, kill, any signal (btop's confirm dialog first) |
| c % i d | cpu per core, memory as bytes, the disks' I/O mode (a graph per device), the disks box |
| o or F2 | the options beside ltop: every column of the table on / off (a column row dragged up or down reorders the table; the cpu graph and "Per core" travel under cpu), the interval, the graphs' symbol; Ctrl+Up / Down move the picked column |
| the cpu sub-box's `graphs` | the per-core graphs on / off; on, they show at any width, and turned on narrower than the default width (`size.w`) the popup widens to it and gives the width back when they go off |
| the top-right margin's glyph | the default size back (there while the size is your own; the notes' and the bridge's reset) |
| b n y a z | the network interface: previous, next, sync scales, auto, zero the totals |
| u F | pause, follow the selected process |
| ? h F1 | the help |

Every word on a box's border is a click too (`ᶠfilter`, `‹b wlan0 n›`, `ʸsync`...), as btop's mouse has them.

**What ltop keeps.** As btop keeps its config, ltop keeps what you leave it with in
`~/.local/state/lares/ltop/view.json`: the boxes and preset, the sort and its order, flat / tree / apps, per-core,
bytes or %, the disks' I/O mode, the network interface, the columns, the graphs' zoom and symbol, the interval.
`config/ltop.jsonc` holds the defaults a first open starts from. Delete view.json to go back to them.

**A process's CPU %.** By default a share of ONE core, summed (a process on two cores at full load reads 200 %), as
btop's per-core mode and `top` count; off ("Per core" in the options, or `c`), a share of the whole machine (that
process reads 9 % on 22 threads). `procPerCore` in `config/ltop.jsonc` is the default, the toggle is kept.

**The interval.** ltopd writes down a row of figures every second, whoever looks: that is the graphs' history. What you
see comes at your interval, and only while ltop is open: below a second ltopd reads that much faster for it, above a
second it answers that much more rarely, with the seconds in between.

**Mouse and gestures.** Everything btop's mouse does (click to select, sort by a header, scroll the list). The list
scrolls with the shell's one scroll feel; the wheel over a graph zooms its time window (30 s to 30 min); a process row
drawn sideways past 90 px asks to terminate it; a right click opens the signal list; the edges resize ltop, and that
size is kept for the next open.

**Signals.** Your own processes are signalled at once (after the confirm). Another user's or root's ask for your
**password** on the shell's card, with no face scan: ltopd checks it through `/etc/pam.d/lares-password`, Lares'
central password-only service (pam_unix alone: its ~2 s delay after a wrong password, never a lockout).

## Settings

`config/ltop.jsonc`, every key optional, read at the next open; `.examples/ltop.jsonc` lists each with its default:
the boxes it opens with, the presets, flat / tree / apps, the sort, per-core cpu, `graphSymbol` (`smooth` | `dots` |
`blocks`), the time a graph shows, for the cpu and every GPU the split graph -- `graphUpper`, `graphLower`,
`invertLower` (the lower half hangs mirrored from the middle line, btop's look; default true), `singleGraph` --, the
table's `columns` (the command line off by default), the `clock` in the cpu box's border, and `boxHues` (how much of
its btop colour each box's carved edge carries). They are the first open's: what you change in ltop is kept in
view.json (above). A box list naming `"io"` (round 1's name) reads as `"disks"`. Colours
are the shell's theme: there is no ltop theme to keep in step.

## Total power

The cpu box carries the whole machine's draw in watts beside the battery's own figure (which stays the battery's in /
out: 0.00 W when full on AC). What it shows, first that holds:

| shown | when | how |
|---|---|---|
| the sensor | ltopd reads one for the whole machine (RAPL `psys`, a PSU's hwmon) | as read |
| the battery | on battery | the discharge IS the total: nothing else feeds the machine |
| `~` an estimate | on AC with no sensor (charging, full, at the charge limit; a desktop) | the model below |
| nothing | `power.estimate` false and no sensor, or no cpu watts to estimate from | |

**The estimate** is `base + kCpu x cpu + kGpu x gpu + kScreen x screen`: the cpu's RAPL package watts (an Intel
iGPU's are inside it already), the discrete GPUs' own watts (a sleeping card counts 0), and the screen -- the panel's
backlight fraction times the mean light of what is ON it (an OLED's draw follows the light it emits: a white page at
15 % can draw more than a dark one at 100 %). It is learned while you are on battery, from how the discharge follows
those three: both sides smoothed on the same 30 s, a sample taken only when everything is steady (90 s after an
unplug, 30 s after a load step, the battery's figure not moving, a fresh picture of the screen), a least-squares fit
that forgets slowly (~2 h of steady battery time), pulled toward sensible defaults where the data say nothing (a dGPU
that never woke on battery keeps its default) and kept inside physical ranges. Until five minutes of steady battery
time are learned it runs on defaults and says so; its hover text (`powerSource`) says which ("learned 2.1 h"). The
model is `$XDG_STATE_HOME/lares/ltop/power-model.json`, kept across starts; delete it to start learning again.

**It learns in lessons, and then stops.** Learning costs power itself (a still of the screen every 20 s, a tick every
5), so it comes in lessons of ten steady minutes on battery, while the screen can be seen. A lesson first asks what the
model knew: within 10 % of what the battery said, and the next one comes after twice the days (1, 2, 4 ... 32), and
after that one never again -- seven lessons in two months. Further off, and it goes on learning at once.

One more lesson comes, and asks whether the model still holds, when the machine is another than those it was taught on:

| what is new | how that is known |
|---|---|
| a part: the processor, mainboard, memory, panel, Wi-Fi card, a built-in graphics card | the machine file (`Machine.build`) |
| the firmware (BIOS), the kernel's series (7.3, 7.4), the kernel's options | ltopd says them as the shell connects |
| the graphics card that has the panel (a MUX); the panel's size, refresh rate or colour mode | the backlight's device; the compositor |
| what no list foresees: a driver, a dock, a new battery, an old one | the figure itself: the battery's comes every five minutes anyway, and the model is off by more than 15 % to the same side for three hours of battery in a row (at most once a month) |

It still holds: that was all. It does not: what it knew counts for a quarter and the lessons start again. It keeps the
last 16 machines it was taught on, so two kernels or refresh rates that take turns are two lessons, not one a change.

**The screen's light** comes from a tiny still of the internal panel (eDP) every 20 s in a lesson, every 5 s while ltop
is open on AC, never while locked or under a fullscreen window, nothing between stills (a 128 x 72 copy, 32 x 18
samples). Measured in the nested compositor: 25 ms of the shell's CPU a still (0.5 % of a core at 5 s, ~0.13 % at
20 s); each still is also a screencast event, on which the shell's screen-share watch asks `pidof` once. A machine
with no internal panel has no screen term; `power.screenContent: false` uses the backlight alone with an average
picture.

**How good it is.** On synthetic traces with a lagging, noisy gauge the fit recovers its coefficients within a few
percent and estimates AC within ~2 % on average (`tools/dev/ltop_power_cases.js`); on your machine expect more like
5-15 %: what it never saw on battery it cannot know -- the charger's own heat, a battery being charged (charging warms
the pack and the converters), USB devices drawing from the ports, a dGPU busy on AC beyond anything it did on battery,
the panel's real response (the backlight's raw scale is not nits, and the copy is the frame before colour
management). Fullscreen video gets no new still (the bar's window is frozen under it): the last picture stands. The
figure is the machine's own draw: what the charger puts into the battery while charging is not in it.

## Your steps

1. `lares setup` row **R8**: get the program as yourself, then install with sudo (it prints the line):
   `helpers/get.sh ltopd && sudo helpers/ltopd/install.sh`. Undo: `sudo helpers/ltopd/install.sh --uninstall`.
   After ltopd changes, the same line again: the installer replaces the binary and restarts the daemon. Once R8 is done the
   checklist shows only `ok`; `lares setup R8` prints the step and its undo again.
2. Your keybinds: replace kitty's btop line with `hl.bind("CTRL + SHIFT + ESCAPE", hl.dsp.global("lares:ltop"))`, and drop btop's floating window rule.
3. `lares deploy`.

## The daemon

ltopd runs as root so it can see every process (I/O, GPU fdinfo), the Intel GPU's counters, RAPL and NVML, and count
network bytes per process (eBPF). It listens on `/run/lares/ltop.sock`, which only you (and root) can open. Install
it with `lares setup`'s step, which runs `helpers/ltopd/install.sh` with sudo after `helpers/get.sh ltopd` (GitHub's build, else `cargo`'s).

**It never wakes or holds a GPU.** A sleeping card is not touched; an awake one is read only while it drives a
display, has runtime power management off, or a program of yours really uses it (silicon's rule: the session's
plumbing and ltopd itself do not count). The moment the last user leaves, ltopd stops reading it, and the card
sleeps as it would without ltop.

**With ltop closed it lets go of a dGPU** (your rule, 2026-12-19). While ltop is open a card is read whenever the rule
above allows. When ltop closes, ltopd lets go of the dGPU within a beat -- NVML runs in a process of its own
(`ltopd --nvml-child`) and letting go ends that process, so nothing of ltopd stays open on the card -- unless the card
was busy: utilisation averaging `gpuWatch.busyPct` % (30) over the last `windowS` seconds (60). Then it keeps
recording while that holds and lets go the first beat it does not. Let go, it reads only the card's power state
(which never wakes it); it starts recording again once the card has stayed awake `resumeS` seconds (10) for a
program of yours, and judges that program's load after one whole window. A card that cannot sleep anyway -- the
MUX's dGPU-only mode, where it drives the panel, or runtime power management off -- is read whether ltop is open or
not. The three numbers are `config/ltop.jsonc` `gpuWatch`; the shell sends them when it connects.

**The machine's total power** is in every tick where the machine has a sensor for it: RAPL's `psys` domain, else a
whole-machine or PSU hwmon chip (`acpi_power_meter`, `corsairpsu`, ...). This laptop has neither, so the daemon says
null and the shell estimates.

### What it reads, and when

It runs all day, so it does all day what the graphs need and no more:

- **Every second**: the figures of the graphs (the cpu's use and temperature, memory, the disks' and the network's
  bytes, the use of a GPU that is awake), from files it keeps open, into one row of the history. With ltop closed the
  second may come 50 ms late: it then falls in with another of the machine's wake-ups.
- **Every ten seconds** the energy counters, so that a look has its watts at once. **Every minute** whether a card or a
  sensor came or went.
- **For a tick somebody asked for**, the rest: clocks, load, room on the disks, addresses, watts, the battery; every
  sensor while the sensors' box is shown; the processes while their list is, and what they do with the GPU, the network
  and the disks while a column, the order or the detail shows it.

The shell asks for one tick in five minutes while ltop is closed (one every 5 s in a lesson, above): it brings the rows
since the last, so ltop opens with its graphs full.

**The processes** come out of the kernel in one go. A small program of ltopd's in there (eBPF, `bpf/ltop.bpf.c`) writes a
record a process into memory that both see: one system call, where /proc is two or three files a process, written as
text and read back. A kernel that does not take it (older than 6.7), or a build without clang, reads /proc. Their memory
is the kernel's own running count, which on a small process can be a few hundred KB behind /proc's. Only what changed is
sent: most processes of a desktop sleep through a second.

### What it costs

In milliseconds of one core a second (1 ms is 0.1 % of a core), 2026-12-24, the build of before and this one at the same time:

| state | before | now |
|---|---|---|
| closed: ltopd | 1.33 | 0.17 |
| closed: the shell, which had a tick a second to take in | 0.69 | 0.01 |
| open on everything, a tick a second | 3.5 | 1.1 |
| open on everything, at 250 ms | 10.0 | 3.8 |

Closed on the laptop (22 threads, 620 processes, as you). Open as root in a virtual machine, beside 600 processes with 2700 threads: only
root may use the eBPF program, and without it an open ltop costs 2.7 and 7.8. It takes 5 MB of memory, as before.

**A monitor that looks ten times a second shows spikes of 10 %, whatever a daemon costs.** The kernel tells a program's time in
steps of 10 ms, and one step is a tenth of such a look. A cheaper daemon takes longer to fill a step: closed there was one in
nine seconds, now there is one in fifty.

Three quarters of what is left of a closed second is the kernel writing the four files it reads: `/proc/stat` (it adds up every
interrupt of every core for it), `/proc/meminfo`, `/proc/diskstats`, `/proc/net/dev`. The one program it ever starts is itself, for NVML (above).

So it starts at boot (`ltopd.service` enabled). To run it only once ltop has been opened, `sudo systemctl disable
ltopd.service` (the socket stays and starts it on the first open; the history then starts there).

## Checks after a change

- `tools/dev/ltop_shell_probe.sh` (ltop in the mock shell, the real engine and router: a tick in five minutes while
  closed, the corner open with one tick, the interval held only while open, + / −, rows that stood still, a daemon of the
  first protocol, the options by keys, the view kept; ARMs qcloses, escclose, nosize, nohold, nocorner, norelease,
  noview, pluslost, ringlen, nofirst, stale, forget, chatty, twice).
- `tools/dev/ltop_options_drag_probe.sh` (the options' column drag on the real LtopOptions, pressed for real, every frame
  sampled: `moved(key, to)` and its index, the gap opening in steps, no row jumping, the landing where the ghost stood,
  graph under cpu, a drop at its place silent, the clicks kept; `OUT=<dir>` keeps mid-drag PNGs; ARMs nogap, wrongindex).
- `node tools/dev/ltop_layout_cases.js` (THE layout gate: every box set and hardware fixture from 520 x 300 to
  1800 x 1300 -- no part overlaps another or leaves its box, every figure's template fits its slot, no idle line, the
  labels fit; ARMs nodrop, share, pxseries, nolabelfit, nolift).
- `node tools/dev/ltop_model_cases.js` (sort, filter, tree and its guides, apps, the keymap, the figures; ARMs qcloses,
  filterleaks, treeorphan, plusexpands).
- `node tools/dev/ltop_power_cases.js` (total power: the decision, which GPU watts count, the fit recovering known
  coefficients from a lagging noisy gauge, the AC estimate, the file, the lessons over months of made-up battery days;
  ARMs nosmooth, learncharge, igpucount, noridge, nosensor, nogap, noplace, nowatch, nofade) and
  `tools/dev/ltop_power_probe.sh` (LtopPower in QML with scripted ticks, its lessons, PictureProbe's luminance; ARMs
  nosensor, noload, nolearn, noluma, openblind, blind, noplace); `tools/dev/screen_luma_env_probe.sh` (the panel still on a real
  compositor, lock_env, and its cost; ARM noluma).
- `tools/dev/perf/ltop_resize_bench.sh` (what a drag resize costs a step, and Qt's polish / sync / render; `PROFILE=1`
  ranks the QML by self time; `BENCH_SCENE=onlycpu` etc. one box alone). 2026-12-17: 8 ms a step (p90 13) and 1 ms of
  polish; round 1 was 14 / 27 and 24.
- `tools/dev/ltop_keys_env_probe.sh` (the keyboard, nested beside an app: the wheel reaches the window under the pointer with
  ltop open, letters reach ltop with no hover, after the pointer visited ltop a click hands the typing to the window; ARMs
  grab (the old focus grab: the wheel is lost), hover).
- `tools/dev/ltop_grab.sh` (every scene of `mockups/ltop.qml`, light and dark, into a sheet; no warning allowed).
- `tools/dev/lares_deploy_probe.sh` (its `ltop` scenario: R8 as printed on a fake root, with the real installer).

- `cd helpers/ltopd && cargo test --offline` (fixture machines: hybrid laptop with the dGPU asleep / awake for a game /
  awake for nobody, an AMD desktop, an Intel GPU under GuC, no GPU, signals, history, the watch rule's let-go and resume,
  the total power, both protocols on a real socket); the guard arms `--features arm-pollasleep` and `--features arm-plumbing` must
  fail it, and `--features arm-keepnvml` (a let-go keeps NVML) must fail the two let-go tests (they count the fds left
  on the fake card's node). `tests/nvml_child.rs` runs the real NVML process and checks it is gone after a let-go
  (only where no NVIDIA card is on the bus: it would wake one).
- `node tools/dev/ltop_gpu_guard_cases.js` (the guard's one case table, through silicon's JS; `ARM=plumbing` fails).
- `tools/dev/ltopd_root_test.sh` (what only root can run, in a virtual machine: every process as the eBPF program saw it
  against `/proc`, the network's bytes, traffic exclusion on a real `veth` pair, the GPU's nodes, all with the rights the unit gives
  the daemon; ARMs threads, ended, rss, fds, net, eagain, excl, excllan, nodes, rights). After any change to `bpf/ltop.bpf.c`, `bpf.rs`,
  `exclude.rs`, `tasks.rs` or the unit, and once on a new kernel series.
- `tools/dev/perf/ltop_cost.py 180` (PASS under 0.1 % of a core closed; `--against` the build before the change, at the
  same time; `--profile` says which part of a beat: look there before optimising). It runs as you, so it reads /proc;
  `COST=1 tools/dev/ltopd_root_test.sh` is the same as root, with the eBPF program.
