# snapshots -- system snapshots, rollback, `/home` file history, Proton Drive off-site & rescue

## What it is
Lares provides system snapshots under one contract ([contracts/snapshots.md](contracts/snapshots.md)) with two backends:
- **`btrfs` (default on btrfs roots):** uses `snapper` (config `root`) to take instant CoW pre/post subvolume snapshots of `@` around every package transaction, mirrors `/boot` (ESP) into `/.bootbackup` after UKIs are built and signed, rolls the whole `@` subvolume back for the next restart, provides a signed boot-time `Lares Btrfs Rescue` UKI (`/boot/EFI/Linux/lares-rescue.efi`), browses/restores `/home` file history (`snapper -c home`), inspects changed `/etc` config files with safe diffs, and stages encrypted recovery snapshots to Proton Drive via `@lares_offsite`.
- **`restic` (deprecated, kept for ext4 / non-btrfs roots):** copies `/usr`, `/opt`, `/etc`, `/srv`, `/root`, `/var/lib` and `/boot`'s top-level files into an encrypted restic repository at `/.lares-snapshots`, supports package-only `Undo` via `pacman -U`, a GRUB `Lares rescue` entry, and an optional encrypted copy on Proton Drive.

`config/snapshots.jsonc` `"backend": "auto"` (the default) picks `btrfs` whenever `/` is `btrfs` and `/etc/snapper/configs/root` exists, and `restic` otherwise. Setting `"backend": "btrfs"` or `"backend": "restic"` overrides that detection.

## Where it lives
- **Update popup:** a Snapshot notch on the phase rail when a run wants a snapshot, a progress figure on the card while restic runs (instant on btrfs), an idle companion line (`"Snapshot 3 h ago"` / `"No snapshot yet"`), and the side `SnapshotsPage` (`modules/bar/system_update/snapshots/`, mockup `mockups/snapshots.qml`) with a `System (@)` / `Files (/home)` switcher on btrfs when `snapper -c home` is configured.
- **Root part, installed once:** `/usr/local/lib/lares/snapshot/` (`lares-snapshot-root`, `common.py`, `backend_btrfs.py`, `rollback.py`, `home_history.py`, `offsite_btrfs.py`, `btrfs_rescue/`, `backend_restic.py`, `snaprules.py`, `defaults.json`, `hook`), `/etc/pacman.d/hooks/00-lares-snapshot.hook` and `zzz-lares-snapshot-done.hook`, `/usr/share/polkit-1/actions/org.lares.snapshot.policy`, `/etc/polkit-1/rules.d/50-lares-snapshot.rules` (13 per-verb actions: `status`, `list`, `plan`, `files`, `home`, `offsite`, `tidy`, `create`, `keep` without a password for the active local user; `delete`, `rollback`, `home-replace`, `offsite-key` ask for password or face).
- **Your CLI:** `lares snapshot ...` (`tools/snapshot/lares-snapshot`) and `lares snapshot offsite ...` (`tools/snapshot/lares-offsite`).
- **Settings:** `config/snapshots.jsonc` (example `.examples/snapshots.jsonc`; `lares config snapshots` prints non-fatal hints when keys for the inactive backend are set).

---

## On btrfs (`snapper` + whole-`@` rollback + `/home` history + Proton Drive + Rescue UKI)

### What a btrfs snapshot covers (and what it leaves untouched)
- **Covered:** everything inside top-level subvolume `@` mounted at `/` up to subvolume and mount boundaries — packages, `/usr`, `/etc`, `/var/lib` (including `/var/lib/pacman`), `/root`, and `/.bootbackup` (the signed UKI / ESP mirror).
- **Untouched by `@` snapshots and rollbacks:** sibling subvolumes and separate mounts outside `@`, listed in the page's foot line (`@home` at `/home`, `@var_log` at `/var/log`, `@pkg` at `/var/cache/pacman/pkg`, `@ollama` at `/var/lib/ollama`, `@swap` at `/swap`, while internal `@lares_offsite` at `/.lares-offsite` stays outside `@` and hidden from the foot line). Snapper's hourly timeline snapshots on `root` remain managed by snapper's own cleanup and appear as `"and N hourly snapshots"` at the foot of the page.
- **No Lares state inside `@`:** Lares stores no index or database inside `@` (which a rollback would revert). Every row is derived live from snapper's `--utc --jsonout` metadata (`userdata` keys `lares=update|undo|manual|rollback`, `run`, `count`, `crit`, `important=yes`, `keep=yes`, `note`) and each snapshot's own `/var/lib/pacman/local`. Open `pre` snapshots check `/proc/<pid>/stat` starttime liveness and `/var/lib/pacman/db.lck` deterministically and show an `interrupted` pill when a run died mid-transaction. Runtime locks and the change stamp live in `/run/lares/`.

### What happens automatically during updates
1. **`00-lares-snapshot.hook` (`PreTransaction`, `Install` / `Upgrade` / `Remove`):** on btrfs, every transaction changing at least 1 package takes one read-only `pre` snapshot per `yay`/`pacman` run (`--cleanup-algorithm ""`). Subsequent transactions in the same run (e.g. `yay`'s AUR pass after repo packages) answer `skip run` so one run produces one row. If any critical package changes (kernel, ucode, `systemd-ukify`, `cryptsetup`, `sbctl`, `btrfs-progs`, `snapper`, `nvidia*`, `mesa`, `glibc`, `hyprland`, `quickshell*`, `qt6-*`, …), the snapshot is marked `important=yes`.
2. **`zzz-lares-snapshot-done.hook` (`PostTransaction`):** sorts lexicographically after `90-mkinitcpio-install.hook` and `zz-sbctl.hook`, runs `rsync -rtc --delete --exclude=/EFI/Linux/lares-rescue.efi /boot/ /.bootbackup/` so newly built and Secure-Boot-signed UKIs are mirrored inside `@`, creates (or replaces, for multi-transaction runs) the paired `post` snapshot, and starts `lares-snapshot-root tidy` in the background.
3. **Retention (`tidy` & `clean-previous`):** keeps the newest `keep` (default 5) snapshots, the newest `keepImportant` (default 5) important snapshots, every snapshot marked `Keep` (`keep=yes`), and any pending rollback target. Once the machine has booted into a rolled-back `@`, `tidy` (or clicking **Clean up old root** in the popup / running `lares snapshot clean-previous`) deletes the retired `@lares-previous-*` subvolume immediately without waiting for the next update.

### Changed `/etc` files and world-readable config diffs
- Opening a btrfs card (or running `lares snapshot files <number> [--vs-now] [--diff /etc/<path>]`) compares `/etc` and `/var/lib/pacman/local` across `pre` -> `post` for paired update snapshots, or `<number>` -> live `/` for manual/unpaired snapshots (or with `--vs-now`).
- Clicking `"N /etc files changed (inspect)"` unfolds added (`+`), removed (`−`), and modified (`M`) files in `/etc`.
- Unified diffs are served strictly for world-readable (`o+r`), regular UTF-8 files (`<= 64 KB`) whose every ancestor directory in `/etc` is world-searchable (`o+x`); root-only files such as `/etc/shadow` or `/etc/sudoers.d/*` are marked `root-only` and never diffused.

### `/home` file history and selective restore (`Files (/home)`)
- When `/etc/snapper/configs/home` exists on `@home`, `SnapshotsPage` shows a `System (@)` / `Files (/home)` tab selector (CLI: `lares snapshot home status | ls [<relPath>] | versions <relPath> | restore <snap> <relPath> [--replace]`).
- **Folder browser (`ls`):** merges live `~/<relPath>` with the 25 most recent `/home` snapshots so deleted files appear in place with a `deleted` badge.
- **Distinct versions (`versions`):** collapses consecutive hourly snapshots where a file's size/mtime/SHA-256 (or directory's entry count/mtime) did not change into ranges (`#51–#56 · today 07:56`).
- **Two restore modes (all strictly confined to `~` with zero ancestor symlink traversal, `uid:gid` ownership, and SUID/SGID stripped):**
  1. **Restore copy (`--beside`, passwordless `org.lares.snapshot.home`):** writes `<stem> (restored YYYY-MM-DD HHMM)<ext>` next to the target path without overwriting anything.
  2. **Replace... (`--replace`, two-step confirmation + `org.lares.snapshot.home-replace` password/face):** takes a `snapper -c home` safety snapshot (`"Before restoring <name>"`, `lares=home-restore`) first, stages into a sibling temp path, and atomically swaps into place.

### Proton Drive off-site backup on btrfs (`@lares_offsite`)
- On btrfs, `lares snapshot offsite sync` (and the shell's automatic post-update / periodic timer when `offsite.enabled` is `true`) stages an encrypted format-2 `restic` repository inside a dedicated top-level btrfs subvolume `@lares_offsite` mounted at `/.lares-offsite` (mounted at boot via `/etc/systemd/system/\x2elares\x2doffsite.mount`, created automatically on first pack; kept outside `@` so rollbacks and `@` snapshots never duplicate or revert it) and uploads ciphertext packs to Proton Drive. While a finished pack has pending uploads or remote removals, retries and scheduled syncs finish uploading that backlog before packing again (pass `--force-pack` to pack immediately; leftover Proton trash items never block packing).
- **What is packed (bind-mounted at fixed paths in a private mount namespace for fast incremental parent matching and clean `home/`, `etc/`, `blueprint/` restores):**
  - `home/`: `/home/<user>` from a fresh (`<=5 min`) read-only `snapper -c home` snapshot.
  - `etc/`: `/etc` from a fresh (`<=5 min`) `snapper -c root` snapshot or a transient read-only btrfs snapshot of `/` so `/etc` matches `/home`'s freshness without polluting snapper.
  - `blueprint/`: `packages-native.txt` (`pacman --dbpath <snap>/var/lib/pacman -Qqen`), `packages-foreign.txt` (`-Qqem`), `packages-all.txt` (`-Q`), `btrfs-subvolumes.txt`, `mountinfo.txt`, `fstab`, snapper configs, and `RESTORE.md` (step-by-step bare-metal restore instructions).
- **Incremental & low-churn retention:** uses `--skip-if-unchanged` so runs with nothing new add no snapshot, retains snapshots under `offsite.keep` (`daily: 7`, `weekly: 4`, `monthly: 6` by default), prunes at most weekly (`--max-unused 40%`) to avoid Proton Drive repack churn, repairs the index automatically after any preempted/cut backup, streams live packing progress to the UI, and surfaces any `forget`/`prune` error in status and the popup.
- **Smart exclusions:** automatically skips Steam games (`.local/share/Steam`, `.steam`, `Games`, Lutris, Heroic, Flatpak Steam), Trash, containers, VMs, `.ollama`/`.lmstudio`, and browser/Electron/build caches. `~/Music` and `~/Videos` are excluded by default (`offsite.includeMedia: false`) while `offsite.excludeHome` and `offsite.includeHome` in `config/snapshots.jsonc` fine-tune home paths.
- **Disaster recovery key (`offsite-key`):** until confirmed, `SnapshotsPage` and `lares snapshot status` remind you to save the generated repository key in Proton Pass:
  ```bash
  lares snapshot offsite-key                 # prompts password/face, prints the recovery key
  lares snapshot offsite-key --confirm-saved # records /.lares-offsite/key.saved
  ```

### Rolling back on btrfs
- **From the popup:** open a card on `System (@)` and click **Roll back**. An in-page confirmation sheet shows how many packages revert, which packages installed since will be removed, whether `/boot` (ESP) will be restored or left untouched, that `/home`, `/var/log` and the package cache stay untouched, and warns if `quickshell*` or `qt6-*` changes under the deployed shell (`Super+Shift+F12` stays the rescue). Confirming asks polkit (`password` or face).
- **From a terminal:** `lares snapshot plan <n>` inspects the plan; `lares snapshot rollback <n>` (or `lares snapshot undo <n>`) prints the plan, asks `[y/N]`, and stages the rollback.
- **Pending restart & cancelling:** until you restart, the snapshots page shows `"Rollback to #<n> ready — Restart to finish; hibernating keeps the current system."` with **Restart...** (two-step confirmation -> `systemctl reboot`) and **Cancel** (`lares snapshot rollback --cancel`).

### If the system does not boot (btrfs recovery)

#### 1. Boot `Lares Btrfs Rescue` from the `systemd-boot` menu (recommended)
`install.sh` (and `sudo /usr/local/lib/lares/snapshot/lares-snapshot-root rescue-build`) builds a standalone, Secure-Boot-signed UKI at `/boot/EFI/Linux/lares-rescue.efi` (`linux-lts` preferred, else `linux`) that runs entirely in RAM without mounting `@` as root (and is preserved across all ESP restores):
1. Restart and hold `Space` during early boot to open the `systemd-boot` menu.
2. Select **Lares Btrfs Rescue** (`lares-rescue.efi`).
3. Unlock LUKS2 if prompted; the rescue console mounts `subvolid=5` and the ESP, lists every restorable snapshot from `@snapshots/*/info.xml`, and asks for a snapshot number and `yes`.
4. It takes a read-only safety snapshot of the broken `@` (`lares=rollback`), moves `@` to `@lares-previous-<UTC>-<N>`, creates a writable `@` from `@snapshots/<N>/snapshot`, restores `/boot` from `@/.bootbackup` while keeping `/EFI/Linux/lares-rescue.efi` intact, and reboots cleanly.

#### 2. Boot the LTS UKI fallback or an Arch live USB
- If only the mainline kernel broke, pick **Arch Linux LTS** (`arch-linux-lts.efi`) in `systemd-boot`, log in, and run `lares snapshot rollback <number> && systemctl reboot`.
- If the SSD itself died, follow `/blueprint/RESTORE.md` inside your Proton Drive off-site backup (`lares snapshot offsite fetch <dir> --from=<machine>/<repo>` -> `restic restore latest`).

### Btrfs limits
- Local snapshots share the btrfs pool they protect; enable `offsite.enabled: true` and save `lares snapshot offsite-key` so `/home`, `/etc`, and `/blueprint` are backed up encrypted on Proton Drive.
- No per-row byte size is shown on btrfs (btrfs qgroups add overhead on snapshot-heavy roots); the header summary shows the snapshot count and free disk space.
- Rolling back across a `quickshell` or `qt6-*` ABI change can place an older `quickshell` binary under a newer deployed QML snapshot; the rollback sheet warns when those packages change, and `Super+Shift+F12` (`lares restart`) or rebuilding/redeploying fixes it.

---

## On restic (deprecated, kept for ext4 / non-btrfs roots)

### How restic snapshots, Undo and GRUB rescue work
- **Covered:** `/usr`, `/opt`, `/etc`, `/srv`, `/root`, `/var/lib` (minus `/var/lib/ollama`, containers, VM images, flatpak repo, pacman sync DB and caches), and regular files directly in `/boot`, backed up into an encrypted repository at `/.lares-snapshots`.
- **Rule & prime:** runs when an update has at least `rule.minPackages` (40) packages or touches a critical package (never on pure removals).
- **Undo (`pacman -U`) & GRUB rescue (`Lares rescue`):** downgrades packages in the popup's terminal view, or restores full filesystems from the GRUB boot menu.
- **Proton Drive off-site copy:** `proton-drive auth login` -> `lares snapshot offsite try` -> `"offsite": { "enabled": true }` in `config/snapshots.jsonc`.

---

## Settings (`config/snapshots.jsonc`)

| Key | Default | Backend | What it does |
|---|---|---|---|
| `backend` | `"auto"` | both | `"auto"` (`btrfs` when `/` is btrfs with snapper config `root`, else `restic`), `"btrfs"`, or `"restic"` |
| `enabled` | `true` | both | `false`: pacman hooks take no automatic snapshots; `lares snapshot create` still works |
| `keep` | `5` | both | newest snapshots kept (`1` to `50`), on top of snapshots marked `Keep` |
| `keepImportant` | `5` | btrfs | newest `important` snapshots (a critical package changed) kept (`1` to `50`), on top of `keep` |
| `rule.critical` / `rule.criticalAlso` | built-in list | both | on btrfs, marks a snapshot `important`; on restic, triggers a snapshot below `minPackages` |
| `rule.minPackages` | `40` | restic | minimum package count for non-critical updates (`1` to `9999`; ignored on btrfs) |
| `minFreeGB` | `10` | both | refuses the pre-update snapshot when free space after the update would drop below this (`1` to `500`) |
| `onFail` | `"stop"` | both | `"stop"` aborts the update when a snapshot fails ("Update without it" bypasses once); `"continue"` proceeds |
| `maxAddedGB` | `15` | restic | aborts a restic snapshot adding more than this (`1` to `500`; ignored on btrfs) |
| `maxMinutes` | `15` | restic | time limit in minutes (`1` to `120`; ignored on btrfs) |
| `prime` | `true` | restic | background restic prime after updates (ignored on btrfs) |
| `exclude` | `[]` | restic | extra excluded paths under `/var/lib`, `/opt`, `/srv`, `/root` or `/usr/local` (ignored on btrfs) |
| `offsite.enabled` | `false` | both | automatic encrypted Proton Drive off-site sync (`@lares_offsite` on btrfs, `/.lares-snapshots` on restic) |
| `offsite.folder` / `machine` / `onBattery` / `metered` / `everyHours` / `afterUpdate` | see example | both | Proton Drive destination folder, machine label, power/network rules, and cadence |
| `offsite.includeMedia` | `false` | btrfs | `false` skips `~/Music` and `~/Videos`; `true` includes them in `@lares_offsite` |
| `offsite.excludeHome` / `offsite.includeHome` | `[]` | btrfs | extra `~`-relative exclusions or overrides on top of built-in Steam/cache exclusions |
| `offsite.keep` | `{ daily: 7, weekly: 4, monthly: 6 }` | btrfs | offsite restic retention policy (`--keep-daily` 1..90, `--keep-weekly` 0..52, `--keep-monthly` 0..60) |

## Setting it up and undoing it
`lares setup` checks row `R5 system snapshots` for the detected backend and prints the exact commands:
- **On btrfs:**
  1. Ensure `snapper` and `/etc/snapper/configs/root` exist (and optionally `/etc/snapper/configs/home` for `/home` file history & Proton Drive `/home` snapshots).
  2. Run `sudo ~/.local/state/lares/shell/current/tools/snapshot/root/install.sh`. It lists every change and waits for `yes`: removes `snap-pac`, `/etc/pacman.d/hooks/zz-sc-bootbackup.hook`, and any old restic root leftovers, installs the root tool and 13-action polkit rules, builds and signs `/boot/EFI/Linux/lares-rescue.efi` (`sbctl sign -s` when Secure Boot is enrolled), and places `00-lares-snapshot.hook` + `zzz-lares-snapshot-done.hook` **last**.
  3. If using Proton Drive (`"offsite": { "enabled": true }`), run `lares snapshot offsite try`, save your recovery key with `lares snapshot offsite-key` in Proton Pass, and run `lares snapshot offsite-key --confirm-saved`.
- **Uninstall:** `sudo ~/.local/state/lares/shell/current/tools/snapshot/root/uninstall.sh` removes the hooks **first**, then `/boot/EFI/Linux/lares-rescue.efi` (unsigning in `sbctl` if enrolled), the polkit files, and `/usr/local/lib/lares/snapshot` (leaving your snapshots in `/.snapshots`, `/.lares-offsite`, or `/.lares-snapshots` untouched).

## CLI reference
```bash
lares snapshot status
lares snapshot list [--json]
lares snapshot show <short>
lares snapshot create [--note "before config edit"]
lares snapshot keep <short> on|off
lares snapshot delete <short>
lares snapshot plan <short> [--json]                           # alias: undo-plan <short>
lares snapshot rollback <short>                                # btrfs (alias: undo <short>)
lares snapshot rollback --cancel                               # btrfs: cancel pending rollback
lares snapshot clean-previous                                  # btrfs: delete retired @lares-previous-* (alias: tidy)
lares snapshot files <short> [--vs-now] [--diff /etc/<path>]   # btrfs /etc changes & diff; restic changed paths
lares snapshot home status | ls [<relPath>] | versions <relPath>
lares snapshot home restore <snap> <relPath> [--replace] [--yes]
lares snapshot offsite status | try | sync [--dry] | verify | remotes | fetch <dir>
lares snapshot offsite-key [--confirm-saved]                   # btrfs Proton Drive recovery key
lares snapshot rescue status                                   # rebuild on btrfs: sudo lares-snapshot-root rescue-build
```

## How it is built, and checks after a change
| Path | Role |
|---|---|
| `tools/snapshot/root/lares-snapshot-root` | dispatcher + backend detection (`auto` / `btrfs` / `restic`) |
| `tools/snapshot/root/common.py` | shared `Ctx`, settings validation, `Lines`, oplock, run-id detection, `/run/lares/snapshot.stamp` |
| `tools/snapshot/root/backend_btrfs.py` | snapper `--utc --jsonout` wrapper, pre/post hooks, `/proc` interrupted check, `/etc` diff, `tidy` |
| `tools/snapshot/root/rollback.py` | btrfs rollback planner, `@` swap, kernel-crossing ESP restore (`--exclude=/EFI/Linux/lares-rescue.efi`), `--cancel` |
| `tools/snapshot/root/home_history.py` | `/home` file history browser, SHA-256 version deduplication, confined `--beside` & `home-replace` |
| `tools/snapshot/root/offsite_btrfs.py` | `@lares_offsite` subvolume management, frozen `@home`+`/etc`+`/blueprint` restic staging, `offsite-key` |
| `tools/snapshot/root/btrfs_rescue/` | standalone `mkinitcpio` + `ukify` + `sbctl` signed `lares-rescue.efi` builder and busybox `ash` rescue TUI |
| `tools/snapshot/root/backend_restic.py`, `rescue/` | restic backend and GRUB initramfs rescue |
| `tools/snapshot/root/snaprules.py` & `SnapshotRules.js` | shared rule & critical package table (`tools/dev/snapshot_rule_cases.json`) |
| `tools/snapshot/lares-snapshot`, `lares-offsite` | user CLI and Proton Drive off-site sync (both btrfs and restic) |
| `modules/bar/system_update/snapshots/` | `SnapshotService`, `SnapshotsPage`, `SnapshotRow`, `HomeHistoryView`, `SnapshotWords.js`, `SnapshotFixtures.js` |

Checks to run after any change:
- **Rule & CLI cases:** `python3 -B tools/dev/snapshot_cases.py && ARM=all python3 -B tools/dev/snapshot_cases.py`
- **Btrfs backend, rollback, `/home`, offsite & rescue UKI:** `bash tools/dev/snapshot_btrfs_probe.sh` (+ `ARM=all`), `bash tools/dev/snapshot_rollback_probe.sh` (+ `ARM=all`), `bash tools/dev/snapshot_home_probe.sh` (+ `ARM=all`), `bash tools/dev/snapshot_btrfs_offsite_probe.sh` (+ `ARM=all`), `bash tools/dev/snapshot_btrfs_rescue_probe.sh` (+ `ARM=all`)
- **Installer & setup:** `bash tools/dev/snapshot_install_probe.sh` (+ `ARM=all`), `bash tools/dev/snapshot_setup_probe.sh` (+ `ARM=all`), `ONLY="deploy binds setup boost btrfs_r5" bash tools/dev/lares_deploy_probe.sh`
- **Restic & offsite regression:** `bash tools/dev/snapshot_restic_probe.sh`, `bash tools/dev/snapshot_rescue_probe.sh`, `python3 -B tools/dev/snapshot_offsite_cases.py` (+ `ARM=all`)
- **Popup & QML:** `tools/dev/su_snapshot_probe.sh` (+ `ARM=all`), `tools/dev/snapshot_ui_probe.sh` (+ `ARM=all`), `tools/dev/snapshot_engine_probe.sh` (+ `ARM=all`), `tools/dev/su_snapnull_sheet.sh --vs-rev c4031377`, `tools/dev/smoke.sh mockups/snapshots.qml`
- **VM (exclusive tier, KVM):** `bash tools/dev/snapshot_vm.sh`
