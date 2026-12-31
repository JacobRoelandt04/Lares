# Contract: ltop (the system monitor) and ltopd (its collector)

The fixed names between `helpers/ltopd` (the root daemon), `modules/ltop/data/LtopService.qml` (the service, one per
shell) and `modules/ltop/LtopPopup.qml` (the popup). User page: `docs/ltop.md`. The brief is `feedback/general.md`
("New system monitoring module"); the decisions are in the plan the user answered on 2026-12-15 (style A, dense).

## 1. Who does what

- **ltopd** (Rust, root, `ltopd.socket` + `ltopd.service`) owns every reading: the history's figures every beat whoever
  listens, all the others for a tick a client gets, the per-process rows while one watches, the GPU guard, the
  per-process network, signals. It decides nothing about display: no sorting, filtering, tree, app grouping, units, colours.
- **The service** (QML) holds ONE connection, keeps the model the popup reads (processes by pid, the history rings
  continued by every tick), and talks to the user (the auth toast's password-only mode for a signal that needs it). What a
  popup shows it hears from it: `show(popup, { procs, cols, sensors })`, null as it goes. What ltopd is asked for is one
  binding (`_asks`), said once a turn, a line a subject, only what changed; again after every `hello`.
- **The popup** draws. Sorting, filtering, tree, app mode, presets and keys live in `modules/ltop/data/LtopModel.js`
  (pure); where everything goes in `modules/ltop/data/LtopLayout.js` (pure: btop's sizes in pixels, one plan of rects
  per box, the border labels' fit). A box draws its plan and decides no geometry of its own.
- **The interval.** The service holds `rateHolds` (the owner holds one while its popup is ltop's) and asks for a tick
  (`rate`) at the view's interval while it does; with none every 5 s in a lesson of the total power, else every 300 s.
- **The view** the user leaves (boxes, preset, sort, reverse, mode, per-core, bytes, io mode, interface, auto, sync,
  columns, zoom, symbol, interval) is `$XDG_STATE_HOME/lares/ltop/view.json` (`{"v": 1, ...}`) beside `size.json`,
  written by the service (`saveView`, a second's debounce, flushed on destruction). `config/ltop.jsonc` is only the
  first open's.
- **Per-process cpu rings.** While processes are watched the service keeps each pid's last 120 cpu figures
  (`procSeries(pid, n)`: the table's mini graphs, the detail's first graph), dropped on `gone` and when the watch ends. A
  process whose row did not come stood still: its object stays the one it was, and its ring is filled up as it is read.

- **Total power** (`modules/ltop/data/LtopPower.qml`, the rules `LtopPowerModel.js`): the service owns one and feeds
  it every tick. It publishes `powerW` (real, NaN = none), `powerKind` (`"sensor"` | `"battery"` | `"estimate"` | `""`)
  and `powerSource` (words for a hover: the sensor's name, "battery", "estimated from cpu + gpu + screen, learned 2 h",
  "... defaults (learns on battery)", "rough: ..." with no battery). The popup draws them and decides nothing.
  Its settings are config/ltop.jsonc `power` (`estimate`, `screenContent`). The screen term's sampler is
  `modules/common/system/ScreenLuma.qml` in each ShellScreen (internal panels only), asked through the service's
  `lumaWanted` / `lumaIntervalMs` and answering `takeLuma(v)` (mean linear luminance 0..1). The model is
  `$XDG_STATE_HOME/lares/ltop/power-model.json` (`{"v": 1, "seed", "S", "b", "n", "samples", "learnedS", "lumaMean",
  "lumaN", "plan"}`); the mock never reads or writes it. `plan` is the lessons' (LtopPowerModel.js "THE LESSONS"): the wall
  time the next may begin (null: they are over), and hashes of the `place`s the model was taught in -- the kernel's
  series, options and firmware (`hello`), `Machine.build`, the backlight's device, the panel's mode.

## 2. The socket

`/run/lares/ltop.sock` (systemd's `ltopd.socket`, `SocketUser` = the installing user, 0600). ltopd checks the peer
again with `SO_PEERCRED`: root and every `--allow-uid` are let in, anyone else is closed at once. JSON, one object a
line, both ways, UTF-8. A client that lets 8 MiB queue up unread is dropped; a line over 1 MiB from a client drops it.

## 3. ltopd -> client

| `t` | when | fields |
|---|---|---|
| `hello` | at connect | `v` (2), `beatMs`, `historyCap` (the rows the history holds; `historyBeats`: the same), `cpuName`, `cores`, `memTotal`, `host`, `clkTck`, `netPerProcess` (eBPF loaded), `netExclude` (eBPF traffic exclusion loaded), and which boot this is: `kernel`, `cmdline` (without where it was loaded from), `bios` |
| `tick` | at the client's `rate`, and when it asks | `seq`, `wall` (ms), `whole` (on a whole beat), `cpu`, `mem`, `net`, `gpus`, `npus`, `sensors`, `power`, `procs` (null unless a client that gets this tick watches), `past` `{n, series: {name: [oldest .. newest] or one figure that stood through all}}`: the history's rows this client has not had (null: no figure) |
| `detail` | answer | `pid`, `comm`, `state`, `status` (word), `elapsed` (s), `rss`, `pss`, `swap`, `readTotal`, `writeTotal`, `exe`, `cwd`, `ctxVoluntary`, `ctxInvoluntary`, `oomScore`, `cgroup`; or `gone: true` |
| `signal` | answer | `id` (echoed), `pid`, `sig`, `ok`; `why` (words for the card); `needs: "password"` + `owner` when the asker's password is wanted; `dry` in a fixture |
| `exclude` | answer to `exclude` / `excludePoll` | `ok`, `supported` (eBPF exclusion loaded), `gen` (bumps on rule changes), `ifaces` `{ "<name>": [totRx, totTx, exclRx, exclTx] }` read back-to-back |
| `pong` | answer to `ping` | `seq` |
| `error` | an unknown command | `why` |

### The tick's parts

- `cpu`: `total` %, `cores` [%], `freqMHz` (highest core), `load` [1, 5, 15], `uptime` s, `watts` (RAPL package, null
  without it).
- `mem`: `total used available cached free swapTotal swapUsed swapFree` bytes; `disks` [{mount, name, fstype, dev,
  total, used, free, read B/s, write B/s, busy %}] (every physical filesystem once: a btrfs subvolume of one that is there
  is not another); `devices` [{dev, model, size, read, write, busy}] (whole physical disks).
- `net`: `ifaces` [{name, kind wifi|wired|virtual, connected, down, up B/s, downTotal, upTotal, downTop, upTop, ipv4}],
  `auto` (btop's pick: the connected interface with the most traffic).
- `gpus` [{id, pci, vendor intel|amd|nvidia|other, driver, name, separate, display, state, runtime, users, util %, vramUsed,
  vramTotal, tempC, watts, wattsMax, clockMHz, memClockMHz, memUtil, pstate, enc, dec, fan}]. Fields a card cannot give are
  absent. `separate`: a card of its own; false for graphics in the processor, whose memory and power are the machine's.
  `state`: `asleep` (runtime-suspended: nothing read), `idle` (awake, but reading it could keep it awake: nothing read),
  `read`. `letGo: true` (only then present): idle because ltop is closed and the card is not busy (section 5's watch
  rule), not because the guard forbids it. `users`: the real users of its nodes (the guard's list).
- `npus` [{id, driver, vendor, device, state asleep|awake, util %, freqMHz}].
- `power` {totalW, source} (may be missing from an older ltopd): the whole machine's draw from a sensor, read on whole
  beats (a sub-beat repeats it). `source` `"psys"` (RAPL's platform domain, an energy counter differenced over the beat:
  totalW null on its first beat) or `"hwmon:<chip>"` (`acpi_power_meter`, `power_meter`, or a chip whose name says psu:
  power1_input, else power1_average); both null when the machine has no such sensor (the shell estimates). Never the
  battery, never a GPU's own hwmon, never an hwmon under a card the guard keeps untouched. The service shows it over
  every other figure.
- `sensors`: `cpu` {c, crit, id}, `battery` {percent, watts, seconds, status} | null; and while the client asks for the
  sensors `temps` [{id "<chip>/<label>", chip, label, c, crit}] and `fans` [{id, rpm}].
- `procs`: what CHANGED since the last tick with processes: `new` [[pid, comm, cmd, user, uid, start s since boot, kernel
  thread]] (also a process that became another program), `gone` [pid], `rows` [[pid, ppid, state, cpu % of the WHOLE
  machine (to 0.001), mem bytes, threads, nice, read B/s|null, write B/s|null, gpu %|null, gpu mem bytes|null, net down
  B/s|null, net up B/s|null, cpu ticks]] of those with another figure than before. A client upserts all of it; every
  process is new again when somebody starts to watch, and a tick with processes goes to all who do. A share needs two
  looks: the first has zeros. Per-core CPU is the client's (x cores). null is "cannot know" or not asked for, never 0.

## 4. client -> ltopd

| `cmd` | fields | effect |
|---|---|---|
| `quiet` | `draws` [series] | the client speaks this protocol: no tick by itself. `draws`: which of the series that cost a reading of their own its graphs draw (section 7) |
| `rate` | `ms` | a tick this often: 250, 500 (ltopd then reads the fast sources again between its beats: cpu, memory, disks' rates, network, processes; the rest is the last whole beat's), or so many whole beats, rounded up; 0: none. The first of a faster one comes at once. Each client has its own. With no rate under the beat ltopd stays at its beat (the user's rule, 2026-12-17: nothing runs faster in the background) |
| `tick` | | one now, with the last beat's figures (the processes and what only a look needs are read for it) |
| `watch` | `procs` bool, `cols` [`gpu`, `net`, `io`], `sensors` bool | what the client's ticks are for: the processes, with what those columns need (no `cols`: all), and every sensor. What comes into view comes at once |
| `detail` | `pid` | one `detail` answer |
| `signal` | `pid`, `sig` (number), `id`, `password` (only when an answer said `needs`) | one `signal` answer |
| `ping` | | `pong` |
| `open` | `on` bool | ltop is open on this client (dropped when the client goes). "Open" is any client saying so; with none, section 5's watch rule lets go of a dGPU that is not busy. The service says so while a popup holds the rate (`holdRate` / `releaseRate`) and again after every `hello` |
| `gpuWatch` | `busyPct`, `windowS`, `resumeS` | the watch rule's numbers (config/ltop.jsonc `gpuWatch`), clamped to the spec (0-100, 5-600, 1-600); a number left out keeps its default; 30 / 60 / 10 until a client sends one, the last one sent wins. The service sends it after every `hello` and when the config changes |
| `exclude` | `rules` | traffic exclusion rules for aerial (up to 64 strings or `{ process, cmd, dest, port }` objects; `[]` clears this client's rules). Replies with an `exclude` snapshot. Exclusion eBPF probes attach only while rules can match and never alter `ltop`'s own `net` or `procs` counts |
| `excludePoll` | | returns a fresh `exclude` snapshot (`totRx, totTx` from `/proc/net/dev` and `exclRx, exclTx` from eBPF read back-to-back) |

**The two protocols.** A client that never says `quiet` (a shell from before 2026-12-24) gets what it had: a tick a beat
(faster at its `rate`) with every process's row, all sensors and that beat's row of the history as `h` {series: figure};
and the whole past when it says `history` ({`t`: `history`, `len`, `series`}). The service reads both, so shell and daemon
can be replaced in either order. `hello.v` says which the daemon speaks.

## 5. The GPU guard (`helpers/ltopd/src/guard.rs`)

A runtime-suspended card is never touched (no sysfs under it, no hwmon on it, no fdinfo of its nodes, no NVML). An
awake card is read only when reading cannot be what keeps it awake: it drives a display, its runtime PM is off, it has
none, or a real user holds its nodes -- silicon's rule, minus ltopd itself. NVML is opened only while every NVIDIA card
may be read, and shut down the beat that stops being true. ONE case table for silicon's JS and ltopd's Rust:
`tools/dev/ltop_gpu_guard_cases.json` (`node tools/dev/ltop_gpu_guard_cases.js`, `cargo test`; ARMs `plumbing`,
`arm-pollasleep`, `arm-plumbing`).

A connector that says `connected` counts as a display only with a CRTC on it (`enabled` not `disabled`) unless the card
is the boot GPU: NVIDIA's driver keeps a pulled HDMI `connected`.

**The watch rule** (`guard::Watch`, the user's rule of 2026-12-19) decides, inside what the guard allows, whether the
card IS read. ltop open (any client's `open`): whenever the guard allows. Closed: ltopd lets go at once -- nothing
read, NVML's process ended -- unless the card's utilisation averaged >= `busyPct` over the last `windowS` (the samples
taken while it was read); then it keeps reading while that holds and lets go the first beat it does not. Let go, only
`power/runtime_status` is read; reading starts again once the card has stayed awake `resumeS` (counted from the wake or
the let-go, the later) and the guard allows (another real holder), and a reading started while closed is judged
after one whole window. A card that cannot sleep (no runtime PM, `control` on, or a display: the MUX's dGPU-only mode)
is read whenever the guard allows, open or not. The table's `watch` cases (`cargo test`).

**NVML lives in a child process** (`ltopd --nvml-child`, `nvml.rs`): one line each way per reading, killed after 2 s
without an answer; letting go ends it, so the kernel closes every fd it held on the card's nodes (the user saw ltopd
as the dGPU's only holder after a job: what nvmlShutdown or a dlclose that does not unload leaves behind cannot
outlive the process). It dies with the daemon (PDEATHSIG) and its comm is `ltopd` (an ignored holder). ARM
`arm-keepnvml` (a let-go keeps the handle) must fail the fixture tests that count the fds left on the fake card's
node; `tests/nvml_child.rs` checks the real process is gone after a let-go.

## 6. Signals

kill(2)'s rule, enforced by the daemon: the asker's uid is the target's real or saved uid -> sent. Else, an
administrator (group `wheel`) with their password (`password_auth.md`) -> sent. pid 1, 2 and kernel threads never.

## 7. History series names

`cpu.total`, `cpu.core.<n>`, `cpu.temp`, `mem.used|available|cached|free|swap` (% of total), `dev.<dev>.read|write`,
`disk.<mount>.read|write`, `net.<iface>.down|up`, `gpu.<id>.util|vram|memutil|temp`, `npu.<id>.util`; and only while a
client's `quiet` names them (`cpu.user`, `gpu.watts`: config/ltop.jsonc's graph words) `cpu.<field>` (user, nice, system,
idle, iowait, irq, softirq, steal), `cpu.watts`, `cpu.freq`, `gpu.<id>.watts|clock`. One row a whole beat, 30 minutes.
A series that appears late is null before that.
