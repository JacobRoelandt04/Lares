# Contract: ltop (the system monitor) and ltopd (its collector)

The fixed names between `helpers/ltopd` (the root daemon), `modules/ltop/data/LtopService.qml` (the service, one per
shell) and `modules/ltop/LtopPopup.qml` (the popup). User page: `docs/ltop.md`. The brief is `feedback/general.md`
("New system monitoring module"); the decisions are in the plan the user answered on 2026-12-15 (style A, dense).

## 1. Who does what

- **ltopd** (Rust, root, `ltopd.socket` + `ltopd.service`) owns every reading: the totals every beat whoever listens,
  the 30-minute history, the per-process rows while a client watches, the GPU guard, the per-process network (eBPF),
  signals. It decides nothing about display: no sorting, filtering, tree, app grouping, units, colours.
- **The service** (QML) holds ONE connection, keeps the model the popup reads (processes by pid, the history rings
  continued by every tick), asks for `watch` only while a popup shows the process list, and talks to the user (the
  auth toast's password-only mode for a signal that needs it).
- **The popup** draws. Sorting, filtering, tree, app mode, presets and keys live in `modules/ltop/data/LtopModel.js`
  (pure); where everything goes in `modules/ltop/data/LtopLayout.js` (pure: btop's sizes in pixels, one plan of rects
  per box, the border labels' fit). A box draws its plan and decides no geometry of its own.
- **The interval.** The service holds `rateHolds` (the owner holds one while its popup is ltop's) and sends `rate`
  with the interval when it is under the beat and held, `rate 0` otherwise (and again after a reconnect's `hello`).
  Over the beat the popup shows every n-th whole tick itself.
- **The view** the user leaves (boxes, preset, sort, reverse, mode, per-core, bytes, io mode, interface, auto, sync,
  columns, zoom, symbol, interval) is `$XDG_STATE_HOME/lares/ltop/view.json` (`{"v": 1, ...}`) beside `size.json`,
  written by the service (`saveView`, a second's debounce, flushed on destruction). `config/ltop.jsonc` is only the
  first open's.
- **Per-process cpu rings.** While processes are watched the service keeps each pid's last 120 cpu figures
  (`procSeriesNow(pid, n)`: the table's mini graphs, the detail's first graph), dropped on `gone` and when the watch ends.

- **Total power** (`modules/ltop/data/LtopPower.qml`, the rules `LtopPowerModel.js`): the service owns one and feeds
  it every tick. It publishes `powerW` (real, NaN = none), `powerKind` (`"sensor"` | `"battery"` | `"estimate"` | `""`)
  and `powerSource` (words for a hover: the sensor's name, "battery", "estimated from cpu + gpu + screen, learned 2 h",
  "... defaults (learns on battery)", "rough: ..." with no battery). The popup draws them and decides nothing.
  `powerConfig` is config/ltop.jsonc `power` (`estimate`, `screenContent`). The screen term's sampler is
  `modules/common/system/ScreenLuma.qml` in each ShellScreen (internal panels only), asked through the service's
  `lumaWanted` / `lumaIntervalMs` and answering `takeLuma(v)` (mean linear luminance 0..1). The model is
  `$XDG_STATE_HOME/lares/ltop/power-model.json` (`{"v": 1, "seed", "S", "b", "n", "samples", "learnedS", "lumaMean",
  "lumaN"}`); the mock never reads or writes it.

## 2. The socket

`/run/lares/ltop.sock` (systemd's `ltopd.socket`, `SocketUser` = the installing user, 0600). ltopd checks the peer
again with `SO_PEERCRED`: root and every `--allow-uid` are let in, anyone else is closed at once. JSON, one object a
line, both ways, UTF-8. A client that lets 8 MiB queue up unread is dropped; a line over 1 MiB from a client drops it.

## 3. ltopd -> client

| `t` | when | fields |
|---|---|---|
| `hello` | at connect | `v` (1), `beatMs`, `historyBeats`, `cpuName`, `cores`, `memTotal`, `host`, `clkTck`, `netPerProcess` (eBPF loaded), `kernel` |
| `tick` | every beat (the same object to every client) | `seq`, `wall` (ms), `whole` (a whole beat, or a sub-beat a `rate` asked for), `cpu`, `mem`, `net`, `gpus`, `npus`, `sensors`, `power`, `procs` (null unless some client watches), `h` (whole beats only: this beat's history sample `{series: value}`: the same values the ring keeps, so a client continues the `history` answer with no copy of its own of the rule that picks them) |
| `history` | answer | `seq` (the last tick in it), `len`, `series` `{name: [oldest .. newest]}` (null = no figure) |
| `detail` | answer | `pid`, `comm`, `state`, `status` (word), `elapsed` (s), `rss`, `pss`, `swap`, `readTotal`, `writeTotal`, `exe`, `cwd`, `ctxVoluntary`, `ctxInvoluntary`, `oomScore`, `cgroup`; or `gone: true` |
| `signal` | answer | `id` (echoed), `pid`, `sig`, `ok`; `why` (words for the card); `needs: "password"` + `owner` when the asker's password is wanted; `dry` in a fixture |
| `pong` | answer to `ping` | `seq` |
| `error` | an unknown command | `why` |

### The tick's parts

- `cpu`: `total` %, `fields` {user, nice, system, idle, iowait, irq, softirq, steal, guest, guest_nice} %, `cores` [%],
  `freqMHz` (highest core), `freqAvgMHz`, `coreFreqMHz` [MHz|null], `load` [1, 5, 15], `uptime` s, `watts` (RAPL
  package, null without it).
- `mem`: `total used available cached free swapTotal swapUsed swapFree` bytes; `disks` [{mount, name, fstype, dev,
  total, used, free, read B/s, write B/s, busy %, same}] (every physical mount; `same`: another mount of the same source
  came first -- a btrfs subvolume); `devices` [{dev, model, size, rotational, read, write, busy}] (whole physical
  disks).
- `net`: `ifaces` [{name, kind wifi|wired|virtual, connected, down, up B/s, downTotal, upTotal, downTop, upTop, ipv4,
  ipv6, mac, linkMbps}], `auto` (btop's pick: the connected interface with the most traffic).
- `gpus` [{id, pci, vendor intel|amd|nvidia|other, driver, name, bootVga, display, state, runtime, users, attributes,
  util %, vramUsed, vramTotal, gttUsed, tempC, watts, wattsMax, clockMHz, clockMaxMHz, memClockMHz, memUtil, pstate,
  enc, dec, fan, engines {name: %}}]. Fields a card cannot give are absent.
  `state`: `asleep` (runtime-suspended: nothing read), `idle` (awake, but reading it could keep it awake: nothing read),
  `read`. `letGo: true` (only then present): idle because ltop is closed and the card is not busy (section 5's watch
  rule), not because the guard forbids it. `users`: the real users of its nodes (the guard's list). `attributes`: whether its fdinfo gives per-process
  busy time (null: not known yet; false: never -- i915 under GuC).
- `npus` [{id, driver, vendor, device, state asleep|awake, util %, freqMHz}].
- `power` {totalW, source} (may be missing from an older ltopd): the whole machine's draw from a sensor, read on whole
  beats (a sub-beat repeats it). `source` `"psys"` (RAPL's platform domain, an energy counter differenced over the beat:
  totalW null on its first beat) or `"hwmon:<chip>"` (`acpi_power_meter`, `power_meter`, or a chip whose name says psu:
  power1_input, else power1_average); both null when the machine has no such sensor (the shell estimates). Never the
  battery, never a GPU's own hwmon, never an hwmon under a card the guard keeps untouched. The service shows it over
  every other figure.
- `sensors`: `temps` [{id "<chip>/<label>", chip, label, c, crit, nvme}], `fans` [{id, rpm}], `cpu` {c, crit, id},
  `coreTemps` [c per core|null], `battery` {percent, watts, seconds, status} | null.
- `procs`: `new` [[pid, comm, cmd, user, uid, start s since boot, kernel thread]], `gone` [pid], `rows` [[pid, ppid,
  state, cpu % of the WHOLE machine (to 0.001), mem bytes, threads, nice, read B/s|null, write B/s|null, gpu %|null, gpu mem
  bytes|null, net down B/s|null, net up B/s|null, cpu ticks]]. A client upserts `new` (a second watcher makes every
  process new again). Per-core CPU is the client's (x cores). null is "cannot know", never 0.

## 4. client -> ltopd

| `cmd` | fields | effect |
|---|---|---|
| `watch` | `procs` bool | this client wants the process rows (the scan and the eBPF probes run while any client does) |
| `history` | | one `history` answer |
| `detail` | `pid` | one `detail` answer |
| `signal` | `pid`, `sig` (number), `id`, `password` (only when an answer said `needs`) | one `signal` answer |
| `ping` | | `pong` |
| `open` | `on` bool | ltop is open on this client (dropped when the client goes). "Open" is any client saying so; with none, section 5's watch rule lets go of a dGPU that is not busy. The service says so while a popup holds the rate (`holdRate` / `releaseRate`) and again after every `hello` |
| `gpuWatch` | `busyPct`, `windowS`, `resumeS` | the watch rule's numbers (config/ltop.jsonc `gpuWatch`), clamped to the spec (0-100, 5-600, 1-600); a number left out keeps its default; 30 / 60 / 10 until a client sends one, the last one sent wins. The service sends it after every `hello` and when the config changes |
| `rate` | `ms` (0 takes the ask back) | while this client is connected and asks, ltopd beats every 250 or 500 ms (the ask rounded up the ladder 250 / 500 / the beat; the fastest client's ask wins). A sub-beat reads the cpu, memory, disks' rates, network and processes again and repeats the GPUs, sensors and NPUs of the last whole beat; it carries no `h`, so the history stays one sample a whole beat. With no ask ltopd stays at its beat: ltop asks only while its popup is open (the user's rule, 2026-12-17) |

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

`cpu.total`, `cpu.<field>`, `cpu.core.<n>`, `cpu.watts`, `cpu.freq`, `cpu.temp`, `mem.used|available|cached|free|swap`
(% of total), `dev.<dev>.read|write|busy`, `disk.<mount>.read|write`, `net.<iface>.down|up`,
`gpu.<id>.util|vram|memutil|watts|temp|clock`, `npu.<id>.util`, `temp.<sensor id>`, `fan.<id>`, `bat.percent|watts`,
`power.total` (only where a sensor gives it).
A series that appears late is padded with null at its start.
