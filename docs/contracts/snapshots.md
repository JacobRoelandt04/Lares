# Contract: system snapshots

The fixed names and formats between the root tool (`tools/snapshot/root/`), the user's tools (`tools/snapshot/lares-snapshot`,
`tools/snapshot/lares-offsite`), the rescue image and the shell (`modules/bar/system_update/`). User page: `docs/snapshots.md`.
A name in here is changed HERE first, then in every part.

One contract, two backends:
- **`btrfs`**: CoW subvolume snapshots of `@` through `snapper -c root`, ESP synced to `/.bootbackup` before every post snapshot,
  whole-`@` rollback at the next restart, signed boot-time UKI rescue (`/boot/EFI/Linux/lares-rescue.efi`), `/home` file history
  via `snapper -c home`, `/etc` & package diff (`files`), and optional Proton Drive off-site backup (`@lares_offsite` packing
  frozen `@home` + `/etc` + machine blueprint into an encrypted restic repository synced by `lares-offsite`). Selected
  automatically (`"backend": "auto"`) when `/` is `btrfs` with a snapper config `"root"`.
- **`restic`** (deprecated, kept): encrypted file-level backups into `/.lares-snapshots`, package-level `pacman -U` undo, GRUB
  rescue image, optional Proton Drive copy.

## 1. Who does what
| Part | Runs as | Owns |
|---|---|---|
| `lares-snapshot-root` (`common.py`, `backend_btrfs.py`, `rollback.py`, `home_history.py`, `offsite_btrfs.py`, `backend_restic.py`; Python stdlib, `python3 -I`) | root | backend detection, snapper or restic, the records, the rule, the guards, the retention, btrfs rollback, `/etc` diff, `/home` file history, btrfs off-site staging |
| `hook` (sh) | root, inside pacman | lets the transaction through when the tool cannot work; else runs the root tool |
| rescue image (`rescue/` on restic; `btrfs_rescue/` UKI on btrfs) | root, before the system | offline restore (`restic`) or offline `@` subvolume rollback + ESP restore (`btrfs`, signed UKI `/boot/EFI/Linux/lares-rescue.efi`) |
| `lares-snapshot` (Python) | you | the CLI (`status`, `list`, `show`, `create`, `keep`, `delete`, `tidy`, `clean-previous`, `plan`, `rollback`, `files`, `home`, `offsite`, `offsite-key`, `rescue`) |
| `lares-offsite` (Python, both backends) | you | the encrypted copy on Proton Drive (`/.lares-offsite/repo` on btrfs; `/.lares-snapshots/repo` on restic) |
| `SnapshotService.qml` | the shell, once | says when, shows the state; holds no rule of its own but `SnapshotRules.js` (section 4) |

The root tool imports nothing from your home. What it shares with the user's tools is copied beside it at install (`snaprules.py`,
`jsonc.py`); the repo has one copy of each (`tools/snapshot/root/snaprules.py`, `tools/lib/jsonc.py`).

## 2. Files
```
/usr/local/lib/lares/snapshot/        root:root 0755
    lares-snapshot-root  common.py  backend_btrfs.py  rollback.py  backend_restic.py
    hook  snaprules.py  jsonc.py  defaults.json  user (one line: your name)  rescue/ (restic)
/etc/pacman.d/hooks/00-lares-snapshot.hook          PreTransaction, Install/Upgrade/Remove, NeedsTargets, AbortOnFail
/etc/pacman.d/hooks/zzz-lares-snapshot-done.hook    PostTransaction, Install/Upgrade/Remove, NeedsTargets (sorts after zz-sbctl / zz-sc*)
/usr/share/polkit-1/actions/org.lares.snapshot.policy   /etc/polkit-1/rules.d/50-lares-snapshot.rules
/etc/lares/snapshot.off               exists = the hook does nothing (the break-glass file; root makes it, root removes it)

# btrfs backend (no Lares state or record files inside @: a rollback replaces @)
/.snapshots/<N>/snapshot              read-only btrfs snapshot of @; /.snapshots/<N>/info.xml holds snapper userdata
/home/.snapshots/<M>/snapshot         read-only btrfs snapshot of @home (when snapper config `home` exists)
/.bootbackup/                         copy of /boot (ESP), updated by `rsync -rt --delete /boot/ /.bootbackup/` right before every post snapshot
/boot/EFI/Linux/lares-rescue.efi      signed standalone boot-time rescue UKI (re-copied to /.bootbackup; excluded from --delete during rescue ESP restore)
/.lares-offsite/                      top-level subvolume `@lares_offsite` (outside `@`), mounted at boot via `/etc/systemd/system/\x2elares\x2doffsite.mount` (`rw,noatime,subvol=/@lares_offsite`); holds `repo/`, `blueprint/`, `key` (0600), `key.saved` (0644), `lock` (0644), `pack-state.json` (0644)
/run/lares/offsite-src/{home,etc,blueprint}  transient private mount-namespace bind mounts used during `offsite pack`
/run/lares/snapshot.oplock            root 0600, flock: one create / keep / tidy / delete / rollback / offsite-pack at a time
/run/lares/snapshot.stamp             0644, touched on every btrfs change; watched by SnapshotService instead of state.json
/var/log/lares-snapshot.log           0644, btrfs tool and rollback step log, cut at 1 MB (lives in @var_log when separate)

# restic backend (deprecated, kept; on a btrfs root with backend="restic" the installer makes /.lares-snapshots a subvolume first)
/etc/grub.d/45_lares_rescue           /boot/lares/rescue-vmlinuz  /boot/lares/rescue.img
/.lares-snapshots/                    root:root 0755; outside every covered path, so no restore can reach it
    repo/            restic, format 2, root:<you>, directories 2750 (setgid), files 0440 (ciphertext)
    oplock           root 0600, flock: one create / keep / tidy / delete at a time
    key              root 0600, the repository's password (one line)
    lock             0644, flock: only forget + prune take it exclusive, off-site upload shared; create never takes it
    records/<short>.json   0644 (section 5)
    index.tsv        0644 (section 5), for the rescue
    state.json       0644 (section 6)
    log              0644, the tool's own log, cut at 1 MB

$XDG_RUNTIME_DIR/lares/snapshot-skip           the one-run skip token (section 7)
$XDG_STATE_HOME/lares/snapshots/offsite.json   (section 9, restic)   offsite-manifest.json beside it
config/snapshots.jsonc                         (section 8)   .examples/snapshots.jsonc
```

## 3. Detection and what a snapshot covers
- **Detection** lives in `lares-snapshot-root`:
  - `"auto"`: selects `"btrfs"` when `statfs("/").f_type == BTRFS_SUPER_MAGIC` (`0x9123683e`) and `/etc/snapper/configs/root` exists; else `"restic"`.
  - `"btrfs"`: selects `"btrfs"`; refused (`repo: false`, reason in `problems`) when `/` is not `btrfs`, `/etc/snapper/configs/root` is missing, or `/` is not mounted from the flat layout's `subvol=/@` (or `@lares-previous-<stamp>` while a rollback is pending).
  - `"restic"`: selects `"restic"` on any filesystem (on a btrfs root, `install.sh` creates `/.lares-snapshots` as its own btrfs subvolume first so snapper snapshots of `@` never copy the restic repository).
- **On btrfs:**
  - A snapshot covers `@` (everything on `/` up to subvolume and mount boundaries, including `/.bootbackup`).
  - Separate subvolumes and mounts are untouched by a snapshot or rollback (`@home` at `/home`, `@var_log` at `/var/log`, `@pkg` at `/var/cache/pacman/pkg`, `@ollama` at `/var/lib/ollama`, `@swap` at `/swap`). `status.excludedSubvolumes` lists the sibling `@*` subvolumes mounted outside `@` (excluding `@snapshots` and `@home_snapshots`).
- **On restic:**
  - Paths: `/usr /opt /etc /srv /root /var/lib`, and every regular file DIRECTLY in `/boot` (never a directory of it). `--one-file-system`.
  - Default excludes (`defaults.json`): `/var/lib/ollama`, `/var/lib/systemd/coredump`, `/var/lib/docker`, `/var/lib/containers`, `/var/lib/containerd`, `/var/lib/libvirt/images`, `/var/lib/machines`, `/var/lib/portables`, `/var/lib/flatpak/repo`, `/var/lib/waydroid`, `/var/lib/pacman/sync`, `/root/.cache`. Never `--exclude-caches`.
  - Protected at a restore: `/usr/local/lib/lares/snapshot`, `/etc/pacman.d/hooks/00-lares-snapshot.hook`, `/etc/pacman.d/hooks/zzz-lares-snapshot-done.hook` (and `zz-lares-snapshot-done.hook`), `/etc/grub.d/45_lares_rescue`, `/etc/lares`, `/etc/fstab`, `/etc/crypttab`, `/usr/share/polkit-1/actions/org.lares.snapshot.policy`, `/etc/polkit-1/rules.d/50-lares-snapshot.rules`.
  - restic: `backup --one-file-system --no-cache --pack-size 64 --read-concurrency 8 --json --tag lares --tag <reason> --host <hostname> --group-by host`.

## 4. The rule (`SnapshotRules.js` and `snaprules.py`, one table: `tools/dev/snapshot_rule_cases.json`)
`wants(names, settings) -> { want, count, critical[] }`:
- **On btrfs** (`settings.backend == "btrfs"`): `want = count >= 1`. Every transaction that installs, upgrades **or removes** at least one package takes one snapshot per run. `critical` marks the snapshot `important=yes` (retained under `keepImportant`). `rule.minPackages` is ignored.
- **On restic** (default): `want = count >= minPackages` (default 40), or a name matches a critical glob (`*` only, whole name, case sensitive). An `Operation = Remove` alone never asks for one (`hook pre` checks whether any target in stdin is being installed/upgraded or removed: on restic, targets not present in the sync DBs / only being removed without upgrades/installs — specifically when every target is already installed and pacman's command line is `-R`, restic answers `skip small` / skips removals).
- Default critical list: `linux linux-lts linux-zen linux-hardened linux-firmware intel-ucode amd-ucode nvidia* mesa glibc gcc-libs systemd systemd-libs systemd-ukify mkinitcpio cryptsetup sbctl btrfs-progs snapper pacman pam sudo polkit sddm hyprland aquamarine quickshell* qt6-base qt6-declarative openssl util-linux dbus wayland bash coreutils python`.
- Once per run (both backends): the run is the TOP-MOST ancestor process of the hook whose comm is one of `yay paru pikaur aura pamac pacman`, as `<pid>:<starttime>` (field 22 of `/proc/<pid>/stat`). A later transaction of a run that already has a pre snapshot answers `skip run` in `hook pre`, and in `hook done` replaces the run's earlier post snapshot so the pre/post pair spans the whole run.
- `notable(critical)`: the critical ones first in list order, at most 4 shown.

## 5. The records
- **Common row shape** returned by `list` (`{ "records": [ ... ] }`, newest first; `before` omitted):
  ```
  { "version": 1, "id": "<64 hex or snapper number>", "short": "142", "time": <unix seconds>,
    "reason": "update" | "undo" | "manual" | "rescue" | "rollback",
    "run": "<pid>:<starttime>" | null,
    "count": 112, "critical": ["linux", "mesa"], "important": true,
    "changed": [ { "name", "from", "to" } ] | null,
    "state": "open" | "done", "interrupted": false,
    "keep": false, "note": "",
    "added": <bytes>, "addedPacked": <bytes>, "post": <int or null> }
  ```
- **On btrfs:**
  - Derived live from `snapper --utc --jsonout -c root list` (only entries with `userdata.lares` in `update | undo | manual | rollback`; `"post"` entries are paired via `pre-number` and never listed as rows of their own).
  - `short` and `id` are the snapper snapshot number as a string (`"142"`).
  - Userdata keys on pre/single snapshots: `lares=<reason>`, `run=<pid:start>`, `count=<n>`, `crit=<a+b>`, `important=yes` (when `critical` is non-empty), `keep=yes` (toggled via `snapper modify --userdata keep=yes` / `keep=`), `note=<text>` (for `undo` or `rollback`, the target `short`). All Lares snapshots are created with `--cleanup-algorithm ""`, so snapper's number/timeline cleanup never deletes them.
  - `changed` for a `pre` snapshot paired with `post` number `M` is `snaprules.changed(installed("/.snapshots/N/snapshot"), installed("/.snapshots/M/snapshot"))`. An open `pre` (no `post` yet) has `state: "open"`, `changed: null`, and `interrupted: true` when its `run` (`<pid>:<starttime>`) is no longer alive in `/proc` and no active pacman lock holds the transaction (`interrupted: false` while the transaction is still running). `single` snapshots (`manual`, `rollback`) have `state: "done"`, `interrupted: false`, and `changed: []`.
  - `added` and `addedPacked` are `0` on btrfs (no qgroup sizes, D12).
- **On restic:**
  - Stored in `/.lares-snapshots/records/<short>.json` (`<short>` = first 8 hex digits of restic id) and `index.tsv` (for the GRUB rescue), rebuilt by `reindex` from `/var/lib/lares/snapshot-record.json` inside each restic snapshot.

## 6. The root tool
| Verb | Who | Answer |
|---|---|---|
| `status` | polkit `org.lares.snapshot.status` (no password) on btrfs; anyone on restic | one JSON object, below |
| `list` | polkit `org.lares.snapshot.list` (no password) on btrfs; anyone on restic | `{ "records": [ <record without before> ] }`, newest first |
| `plan <short>` | polkit `org.lares.snapshot.plan` (no password) | btrfs rollback plan JSON (section 10) |
| `files <short> [--vs-now] [--diff <rel>]` | polkit `org.lares.snapshot.files` (no password) | btrfs `/etc` + package diff JSON; `--diff` only on world-readable (`0644`) regular `/etc` files (never `0600`/`0640` secrets) |
| `home status\|browse\|versions\|restore` | polkit `org.lares.snapshot.home` (no password) | `/home` file history from `snapper -c home` and safe `--beside` copy into `@USER@`'s home (section 12) |
| `home-replace <snap> <rel>` | polkit `org.lares.snapshot.home-replace` (password or face) | takes a `snapper -c home` safety snapshot, then replaces `<rel>` inside `@USER@`'s home in place |
| `offsite status\|pack` | polkit `org.lares.snapshot.offsite` (no password) | btrfs off-site staging into `/.lares-offsite/repo` (never outputs the encryption key) |
| `offsite-key [--confirm-saved]` | polkit `org.lares.snapshot.offsite-key` (password or face) | prints the off-site restic password for Proton Pass or records `/.lares-offsite/key.saved` |
| `create [--note <text>]` | polkit `org.lares.snapshot.create` (no password) | hook lines as in section 7, then `{ "ok": true, "short": "<short>" }` |
| `keep <short> on\|off` | polkit `org.lares.snapshot.keep` (no password) | `{ "ok": true }` |
| `tidy` | `systemd-run --no-block` or polkit `org.lares.snapshot.tidy` (no password) | btrfs: enforces `keep` + `keepImportant`, deletes retired `@lares-previous-*` once booted into `@`; restic: prime, forget + prune, monthly 5 % check |
| `delete <short>` | polkit `org.lares.snapshot.delete` (password or face) | `{ "ok": true }` (btrfs: deletes pre and its paired post; restic: forget + prune) |
| `rollback <short>` | polkit `org.lares.snapshot.rollback` (password or face) | `{ "ok": true, "short": "<short>", "safetyShort": "<n>", "previous": "@lares-previous-<stamp>", "espRestored": bool }` |
| `rollback --cancel` | polkit `org.lares.snapshot.rollback` (password or face) | `{ "ok": true }` |
| `hook pre` / `hook done` | pacman | section 7 |
| `rescue-build` | root in a terminal | btrfs: builds & `sbctl`-signs `/boot/EFI/Linux/lares-rescue.efi` and syncs `/.bootbackup`; restic: builds `/boot/lares/rescue.img` + GRUB |
| `init` / `reindex` / `password` / `dump` | root in a terminal (restic) | text / file |

`status` =
```
{ "version": 1, "backend": "btrfs" | "restic", "backendWhy": "<text>",
  "installed": true, "repo": true, "off": false, "enabled": true,
  "restic": "0.19.1",
  "snapper": { "version": "0.13.2", "config": "root", "otherCount": 23, "timelineCount": 20 } | null,
  "rollback": { "pending": false, "runningOnRollback": false, "to": "", "since": 0, "previous": "" } | null,
  "excludedSubvolumes": ["@home", "@var_log", "@pkg", "@ollama", "@swap"],
  "count": 6, "newest": "<short>", "repoBytes": 0, "freeBytes": n,
  "busy": "" | "create" | "tidy" | "delete" | "rollback",
  "check": { "time", "ok", "text" } | null,
  "rescue": { "built": <unix>, "kernel", "restic", "entry": true } | null,
  "settings": { ...in force, with resolved "backend" },
  "problems": [ "<text>" ] }
```
- On btrfs, `"repo": true` means `/` is `btrfs`, `/etc/snapper/configs/root` exists, `snapper` runs, and the flat `@` layout is recognised (`/` mounted from `@` or `@lares-previous-*`).
- **Pending rollback detection (filesystem fact, no state file):** compare the running root subvolume ID (`btrfs inspect-internal rootid /`) with the subvolume ID of top-level `path @` from `btrfs subvolume list /`.
  - If they differ (running `/` is `@lares-previous-<stamp>`, while top-level `@` is a new writable snapshot): `rollback.pending` is `true` (`previous` names `@lares-previous-<stamp>`).
  - If top-level `@` is missing (a crash between rollback steps 3 and 4): `repo` stays `true`, `problems` names `"@ is missing: run 'lares snapshot rollback --cancel'"`, and `rollback.pending` is `true`.
  - Once rebooted into the new `@` (running root ID == top-level `@` ID) while an older `@lares-previous-<stamp>` still exists: `rollback.pending` is `false`, `rollback.runningOnRollback` is `true`, and the next `tidy` deletes `@lares-previous-<stamp>`.
- Exit status: 0 done; 1 failed; 2 usage; 3 nothing to do; 4 refused; 5 not root where root is needed.
- Polkit: thirteen actions (`status`, `list`, `plan`, `files`, `home`, `offsite`, `tidy`, `create`, `keep`, `delete`, `rollback`, `home-replace`, `offsite-key`), each with `org.freedesktop.policykit.exec.path` and `.exec.argv1`. `50-lares-snapshot.rules` answers `YES` for `status`, `list`, `plan`, `files`, `home`, `offsite`, `tidy`, `create`, `keep` for `@USER@` on an active local session; `delete`, `rollback`, `home-replace` and `offsite-key` use `auth_admin_keep`.
- Test options (`--root`, `--restic`, `--backend`, `--snapper`, `--btrfs`, `--sbctl`, `--ukify`, `--rsync`, `--mount-top`) are refused when `os.geteuid() == 0`.

## 7. The hook's lines (stdout, one per line, at most 25; what the shell's parser reads)
```
lares-snapshot: start 112 packages: linux, mesa, nvidia-open
lares-snapshot: progress 35
lares-snapshot: done 142 added=0 seconds=0
lares-snapshot: skip <code> <text>       small | run | asked | off | chroot | tool | repo
lares-snapshot: failed <code> <text>     space | added | time | lock | restic | snapper | layout | internal
lares-snapshot: notice <text>
```
- On btrfs `progress` is never emitted (CoW snapshot is < 0.1 s); `done <short> added=0 seconds=<n>`.
- In `hook done` on btrfs: `rsync -rt --delete /boot/ /.bootbackup/` runs first (when `/boot` is mounted or non-empty), then the `post` snapshot is created paired with the run's `pre` (deleting any earlier `post` of the same `run` first), `/run/lares/snapshot.stamp` is touched, and `tidy` is spawned via `systemd-run --no-block`.
- The wrapper (`hook`, sh) drains stdin first, then checks `/etc/lares/snapshot.off`, chroot, python + tool, and backend prerequisites (on a btrfs root unless `backend` forces restic: `/usr/bin/snapper` and `/etc/snapper/configs/root`; else `/.lares-snapshots/repo/config`, `key`, and `/usr/bin/restic`). Any tool exit other than `0` or `1` becomes `skip tool` and exits `0`: pacman is never bricked.

## 8. `config/snapshots.jsonc`
```
{ "backend": "auto",
  "enabled": true,
  "rule": { "minPackages": 40, "critical": [...], "criticalAlso": [] },
  "keep": 5, "keepImportant": 5,
  "minFreeGB": 10, "maxAddedGB": 15, "maxMinutes": 15,
  "prime": true,
  "exclude": [],
  "onFail": "stop",
  "offsite": { "enabled": false, "folder": "/my-files/Lares snapshots", "machine": "", "onBattery": false, "metered": false, "everyHours": 24, "afterUpdate": true, "includeMedia": false, "excludeHome": [], "includeHome": [], "keep": { "daily": 7, "weekly": 4, "monthly": 6 } } }
```
- Clamps: `backend` in `"auto" | "btrfs" | "restic"`; `minPackages` 1..9999; `keep` 1..50; `keepImportant` 1..50; `minFreeGB` 1..500; `maxAddedGB` 1..500; `maxMinutes` 1..120; `offsite.keep.daily` 1..90, `weekly` 0..52, `monthly` 0..60.
- Per-backend keys (listed in `status.problems` and as informational `note` lines by `lares config snapshots`):
  - Ignored on `btrfs`: `rule.minPackages`, `maxAddedGB`, `maxMinutes`, `prime`, `exclude`.
  - Ignored on `restic`: `keepImportant`, `offsite.includeMedia`, `offsite.excludeHome`, `offsite.includeHome`, `offsite.keep`.
- Retention on `btrfs` (`tidy`): keeps every snapshot with `keep=yes`, the newest `keep` Lares snapshots, and up to `keepImportant` additional older snapshots marked `important=yes` (newest first); deletes older Lares pre+post pairs (and single snapshots), never touching non-Lares snapper snapshots (`timeline`, etc.).

## 9. Off-site (`lares-offsite`)
- **On restic:** syncs `/.lares-snapshots/repo` directly to Proton Drive (`<folder>/<machine>/<repo_id>/`).
- **On btrfs (Option 1 — personal data + `/etc` + machine blueprint):**
  - Stored in top-level subvolume `@lares_offsite` mounted at `/.lares-offsite` at boot via `/etc/systemd/system/\x2elares\x2doffsite.mount` (`rw,noatime,subvol=/@lares_offsite`, `ConditionPathIsDirectory=/.lares-offsite`; never inside `@`, so `@` snapshots and rollbacks never duplicate or revert it). `status` is strictly read-only and never mounts it.
  - `lares-snapshot-root offsite pack [--force] [--prune]` reads from frozen read-only snapshots of `@home` (`snapper -c home`, <=5 min old or newly taken) and `@` (`snapper -c root` when <=5 min old, else a transient read-only btrfs snapshot `/.lares-offsite/.root-snap.<pid>` deleted in `finally`, with stale crash leftovers also cleaned by `tidy`), updates the persistent blueprint at `/.lares-offsite/blueprint` (`packages-native.txt` / `packages-foreign.txt` / `packages-all.txt` via `pacman --dbpath`, `btrfs-subvolumes.txt`, filtered stable btrfs/system `mountinfo.txt`, `fstab`, snapper configs, `RESTORE.md` — touching only changed files), and bind-mounts them at fixed paths `/run/lares/offsite-src/{home,etc,blueprint}` inside a private mount namespace.
  - Runs `restic backup --one-file-system --skip-if-unchanged --json` with `cwd=/run/lares/offsite-src` on `home`, `etc`, `blueprint` (no arbitrary timeout; periodic free-space guard; `SIGTERM` handler + `PR_SET_PDEATHSIG` + caller stdout pipe-close `POLLERR` monitoring so stopping `lares-offsite` across `pkexec` stops `restic` cleanly; tracks `unindexed` in `pack-state.json` for cut backups only and runs `restic unlock` + `restic repair index` automatically on the next run; streams progress JSON lines into `offsite.json`). Restores produce clean `home/`, `etc/`, `blueprint/` trees.
  - Runs `restic unlock` + `restic forget` every pack using `offsite.keep` (`--keep-daily` / `--keep-weekly` / `--keep-monthly`), and runs `restic prune --max-unused 40%` at most weekly (or on `--prune`), surfacing any `forget` or `prune` failure in `pack-state.json`, `status.problems`, and `offsite.json` (`packWarning`). Setgid `2750` dirs + `0440` `config` are set once at init (O(1) check thereafter); `repoBytes` accumulates `data_added_packed` and refreshes via `restic stats --mode raw-data --json` only on first pack or after weekly prune.
  - `lares-offsite` accepts `--backend=btrfs|restic` (passed by `SnapshotService` to avoid an extra privileged `status` per sync; CLI calls without it query `lares-snapshot-root status`). By design, while a finished pack still has pending uploads or remote removals, even an `afterRun` or `daily` sync resumes the backlog first before taking a new pack (`--force-pack` overrides; leftover Proton trash items never block packing). Syncs `/.lares-offsite/repo` to Proton Drive with the identical manifest, upload order (`config`, `keys`, `data`, `index`, `snapshots`), battery/metered/keyring checks, and monthly verification.
  - `lares snapshot offsite-key` displays the repository encryption key (requiring polkit `auth_admin_keep`) and `--confirm-saved` records `/.lares-offsite/key.saved`.

## 10. Undo (restic) and Rollback (btrfs)
- **On restic (`lares-snapshot undo-plan <short> --json` / `undo <short>`):** unchanged (`{ "ok", "short", "files": [...], "missing": [...], "blockedBy": [...], "takenOver": [...], "newSince": [...], "removedSince": [...] }`, executed via `pacman -U`).
- **On btrfs (`lares-snapshot-root plan <short>` / `lares-snapshot undo-plan <short> --json`):**
  ```
  { "ok": true, "backend": "btrfs", "short": "142", "time": <unix>, "title": "Before 112 packages: linux, mesa",
    "packagesBack": [ { "name": "linux", "now": "7.3.7-arch1-1", "to": "7.3.6-arch1-1" } ],
    "newSince": [ "<name>" ],
    "removedSince": [ { "name": "<name>", "to": "<ver>" } ],
    "kernelCross": true,
    "espCopy": true,
    "quickshell": [ "quickshell-git" ],
    "blockedBy": [] }
  ```
  - `packagesBack`, `newSince` (installed after snapshot, removed by rolling `@` back), and `removedSince` (removed after snapshot, restored by rolling `@` back) compare `installed("/.snapshots/<N>/snapshot")` with `installed("/")`.
  - `kernelCross`: `true` unless every `.efi` UKI in `/boot/EFI/Linux/*.efi` has its `.uname` kernel's module directory `/usr/lib/modules/<uname>` present in `/.snapshots/<N>/snapshot` with matching kernel bytes/version.
  - `espCopy`: `/.snapshots/<N>/snapshot/.bootbackup/EFI/Linux` has at least one `.efi` UKI (or `/boot/loader/entries` + kernel in `.bootbackup`).
  - `quickshell`: names in `packagesBack` / `newSince` / `removedSince` matching `quickshell*` or `qt6-*`.
  - `blockedBy`: non-empty (`"ok": false`) when `kernelCross` is `true` and `espCopy` is `false`, when a rollback is already pending, when a package transaction is running, or when the flat `@` layout is not recognised.
- **`lares-snapshot-root rollback <short>`:**
  1. Guards: no pacman/yay transaction running (`/var/lib/pacman/db.lck` or active package manager transaction), no pending rollback, flat `@` layout recognised, target `<short>` exists in snapper `root` config and is not `0` or a `post` snapshot, `plan(short)["ok"]` (except "no package changes" is still allowed on btrfs because `/etc` or `/var/lib` may have changed!).
  2. Safety snapshot: `snapper -c root create --type single --print-number --cleanup-algorithm "" --description "Before rolling back to <YYYY-MM-DD>" --userdata "lares=rollback,note=<short>"`.
  3. Mount top-level `subvolid=5` of the `/` btrfs device at a private directory inside a private mount namespace (`unshare -m` helper or temporary root-only `/run/lares/mnt.<pid>` unmounted in `finally`).
  4. Rename `@` -> `@lares-previous-<YYYYMMDD-HHMMSS>` (the running system stays on it by subvolume ID).
  5. Create writable snapshot: `btrfs subvolume snapshot <top>/@snapshots/<N>/snapshot <top>/@` (and ensure `<top>/@` is `ro=false`).
  6. ESP restore (only when `kernelCross` is `true`): `rsync -rt --delete <top>/@/.bootbackup/ /boot/`, then if `sbctl` is installed and enrolled (`sbctl --json status` `"installed": true`), verify every `.efi` under `/boot/EFI/` with `sbctl --json verify <efi>`; sign any unsigned `.efi` with `sbctl sign <efi>`; any failure triggers step 7.
  7. Rollback-of-rollback on any failure after step 4: restore `/boot/` from `<top>/@lares-previous-<stamp>/.bootbackup/` if step 6 ran, `btrfs subvolume delete <top>/@` if step 5 ran, rename `@lares-previous-<stamp>` back to `@`.
  8. Touch `/run/lares/snapshot.stamp`.
- **`lares-snapshot-root rollback --cancel`:**
  While `rollback.pending` is `true` (running `/` is `@lares-previous-<stamp>`): restores `/boot/` from `/@lares-previous-<stamp>/.bootbackup/` (when present and `/boot` has EFI files), deletes the unbooted new `@` subvolume (refusing if its subvolume ID equals the running `/` ID!), renames `@lares-previous-<stamp>` back to `@`, and touches `/run/lares/snapshot.stamp`.

## 11. The shell
- `PackageUpdateParser`: unchanged (`lares-snapshot:` line protocol).
- `SnapshotService`:
  - `backend` (`"btrfs"` | `"restic"`), `rollbackState` (`status.rollback`), `snapperInfo` (`status.snapper`), `excludedSubvolumes` (`status.excludedSubvolumes`).
  - When `status` without pkexec returns exit 5 or empty on btrfs (or always via `pkexec` when direct read is unprivileged / root-only), `status`, `list`, and `plan` go through `_privileged` (`org.lares.snapshot.status`, `list`, `plan` — polkit `YES`, no password prompt).
  - Watches `/run/lares/snapshot.stamp` on btrfs and `/.lares-snapshots/state.json` on restic.
  - `rollback(short)` and `cancelRollback()` invoke `_privileged("rollback", ...)`.
- `SnapshotsPage` & `SnapshotRow`:
  - Main row action: **"Roll back"** on btrfs, **"Undo"** on restic — one button, never both.
  - On btrfs: no per-row or summary byte size (summary shows count + free disk space); foot line for snapper's other snapshots (`"and 23 hourly snapshots"` / `"and N other snapper snapshots"`) and excluded subvolumes (`"Leaves /home, /var/log and package cache as they are"`).
  - Rollback confirmation sheet inside `SnapshotsPage`: lists what goes back, what installed since disappears, that `/home` is untouched, any `quickshell`/`qt6` warning (naming `Super+Shift+F12`), and that it finishes at restart.
  - Pending rollback banner at top of `SnapshotsPage`: `"Rollback to <title> ready — Restart to finish; hibernating keeps the current system"`, with **"Restart..."** (confirmation -> `systemctl reboot`) and **"Cancel"**.
  - When `rollbackState.runningOnRollback` is true: subtle status line `"Running on a rolled-back system"` with an interactive `"Clean up old root"` action (`service.cleanPrevious()` -> `org.lares.snapshot.tidy`).
  - Unpaired `pre` snapshots whose update run is no longer active carry an `"interrupted"` pill in `SnapshotRow` and `"Update did not finish"` in the expanded body.
  - Expanded btrfs cards offer an `/etc` changes drill-down (`service.requestFiles(short)` -> `org.lares.snapshot.files`).
  - When `home` snapshots exist (`snapper -c home`), `SnapshotsPage` exposes a `System (@)` | `Files (/home)` mode switcher for browsing `/home` folder history, inspecting distinct file versions, and restoring either a safe side-by-side copy (`Restore copy`) or replacing in place (`Replace...` -> `org.lares.snapshot.home-replace`).

## 12. `/home` file history (`snapper -c home`)
- All paths are strictly relative to `@USER@`'s home directory (`/home/<user>`, resolved from `/usr/local/lib/lares/snapshot/user`); any `..`, null byte, or symlink resolving outside `/home/<user>` is refused (`exit 4`).
- `home status`: `{ "available": bool, "reason": "", "count": int, "newest": "<num>", "oldest": "<num>", "user": "<user>" }`.
- `home browse [<relpath>]`: merges entries of live `/home/<user>/<relpath>` with entries deleted in recent `home` snapshots (`existsNow: false`, `lastSnap: "<num>"`).
- `home versions <relpath>`: distinct versions of `<relpath>` across `/home/.snapshots/*/snapshot/<user>/<relpath>`, newest first (`{ "snap", "time", "kind": "file"|"dir"|"deleted", "size", "mtime", "current" }`).
- `home restore <snap> <relpath> [--beside]`: copies `<relpath>` from snapshot `<snap>` beside the live path as `<stem> (restored <YYYY-MM-DD HHMM>)<ext>`, owned by `<user>` (`uid:gid`), refusing special device or setuid files.
- `home-replace <snap> <relpath>`: requires `org.lares.snapshot.home-replace`, creates a `snapper -c home` safety snapshot (`Before restoring <basename>`), then atomically replaces `/home/<user>/<relpath>` with `<user>` ownership.
