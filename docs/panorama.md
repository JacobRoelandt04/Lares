# Panorama: the displays

Plug a display in and it works; then arrange it in a popup. Hyprland applies your saved arrangements itself, from a file Lares
writes, so they hold from the moment Hyprland starts (boot lock, login) and through a crash of the shell. The plan and your 32
decisions: `docs/agent_added_files_and_folders/panorama/PLAN.md`. The measured Hyprland facts: `FACTS.md` beside it. The fixed
names: `docs/contracts/panorama.md`.

## What it does

- **A display you never connected before** is extended at once: placed above the laptop and centred, in its preferred mode, at a
  scale that shows things at the laptop's physical size, but never below 1 (a TV or projector gets Hyprland's own `auto`). It
  takes workspaces 3 and 4. A toast says so, with **Mirror**, **Only external** and **Arrange…**.
- **A combination you have arranged before** (laptop + this dock, laptop + that TV) comes back exactly as you left it, silently.
  A new combination grows from the largest one you saved: the known displays stay where they were and the new one goes on top.
- **A display you plug in turns on.** Switching a display off in its detail lasts until its cable is pulled (or the session ends): the
  next plug lights it again, whatever the saved setup said, and the setup is corrected. While a connected display is off, the popup
  says so ("<display> is off in this setup") with **Enable**. The laptop's own panel is different: "Only external" stays.
- **Four workspaces, always.** The new display shows its own workspace (3) the moment it is plugged; the extra one Hyprland makes
  for a new monitor is taken away at once, with no focus or pointer move. A mirror changes nothing.
- **Unplugging** says "<display> disconnected". Hyprland moves the workspaces over to what is left, and plugging back moves them
  back.
- **The safety rule**: if every screen that is on goes away (for example "Only external", then the cable is pulled), the laptop
  panel comes back at once.

## The popup

ONE popup with TWO TABS behind the one glyph (the user's decision, 2026-11-21): **Displays** (below) and **Presets** (the saved desktops,
docs/presets.md). Each tab keeps its own size (Displays 460 wide; Presets 596, or 304 while no preset is saved) and the popup morphs between them as the clock popup does
between Calendar and Timers: the tab row on top, the tab's own content under it, a switch is one step of size that the engine eases. A
click opens it **by situation**: Displays when a display besides the laptop's is connected or a mirror is up, Presets when only the
laptop's screen is there; "Arrange…" on a toast always opens Displays. A tab you pick (a click, or a two-finger sideways swipe anywhere
on the popup) is yours until the next click decides again. A tab is built when first shown. The glyph is always there; loading a preset
closes the popup and the glyph clears its windows and deals them again once. The displays service reads the monitors' DDC state and the panel's backlight only while
the Displays tab is on show.

### The Displays tab

- The **glyph** sits in the machine island (the right one, after the phone), always. It shows how many displays are in use (one, two or three panes, and "+"
  past three) and a mark while mirroring, with windows tiled on every screen that carries no mark (a master and a stack of two on a lone
  screen, two over each other on a narrower one). Its flourish takes the windows away and deals them in again; the "+" and the mirror mark
  say something, so they only dip and spring back. A click opens the popup; there is no key. **While a cast is being made** (from the click until the TV
  shows it, it fails or you stop it; also when a broken link is made again) the glyph takes its hover colour and deals its windows over and over.
- The **canvas** shows every display as a tile to scale, with its name, resolution, refresh and scale. The tiles have a small gap
  between them (drawn only: Hyprland's edges still touch) and float on one slow clock (the theme popup's Balatro float, gentler: they
  are dealt in when the popup opens, sway, and lean towards the pointer). Hover a tile and that physical screen shows an outline and
  its name. Click a tile and its **settings** open beside the popup.
- **Dragging** a tile: the card follows your hand, translucent, and the other tiles stop floating and come to rest. The place it will
  take is an outline drawn above everything, and it is decided by the POINTER, not by the carried tile's corner: the tile under the
  pointer is cut by its two diagonals into four triangles, and the triangle is the side the carried tile attaches to; where the
  pointer is along that side (thirds) picks start, centre or end. Outside every tile, the nearest tile and its facing side. So the
  laptop can go left of an ultrawide while the pointer is over the ultrawide. Tiles never overlap and the layout stays in one piece;
  the laptop is always at 0,0. A display that is off waits in a row under the canvas.
- The **settings** of one display. Layout changes wait for Apply.
  - on/off and "Mirror the laptop";
  - resolution: a button with a chevron that opens a menu (the largest first);
  - refresh and rotation side by side as segmented rows (a dropdown when a display has many refresh rates);
  - **Display scale** changes the size of applications in Hyprland. The caption marks the laptop's physical match.
  - **Lares scale** changes the shell immediately on that display. **Configured** returns to the size in
    `lares.jsonc`. **Auto fit** follows Hyprland and shrinks the shell where the bar or popup space needs it.
    A percentage stays fixed. Quick choices are saved separately by display identity.
  - adaptive sync and 8 or 10 bit side by side; colour (sRGB, wide, HDR, with SDR brightness and saturation under HDR);
  - the display's own brightness (DDC; the laptop's panel too where the service reads it; over a DisplayLink dock once `lares setup`'s R7 rule is in): it is written when
    you let go of the slider, or 250 ms after it stops, and the figure is muted while the write is out;
  - which workspaces live there: four plain toggles;
  - **Reset arrangement**: the one quiet action at the foot.
  The settings never animate their own height: a block that comes or goes steps the panel to its final size and the popup eases
  the box (the same for the apply bar, the hints and the parked row of the main popup).
- **Hints** say why a screen is dark:
  - a DisplayLink dock with no picture (the service or the evdi module, with the command to run);
  - a display that is plugged in but off (one click turns it on);
  - settings that did not take;
  - the routine **HDMI is off** explanation lives in the laptop detail when Integrated mode disables the card that drives HDMI
    (`DrmWatch.hdmiAsleep`). It stays in the main view if there is no laptop detail to open.
  A setup name that repeats the only tile label disappears from the caption. Custom names and pending changes still show.
- **Apply** sends your edits. The popup closes, and a toast asks **Keep these display settings?** with a 15 s countdown. Only a
  click on Keep keeps them; Revert, Escape or the timeout puts the old ones back. A display that does not take the new
  settings is reverted at once.

The brightness keys follow focus. On the laptop they move its backlight; on an external with DDC they move the monitor's own
brightness, and the OSD names it; on an external without DDC they move the laptop's backlight.

## Casting to a TV (off until you try it)

**Switch it on.** Set `"cast": true` in `config/panorama.jsonc` (see `.examples/panorama.jsonc`). The change takes
effect immediately. With casting off the shell skips discovery and hides both controls.

### Choose the screen and picture

Open **Displays**. The highlighted cast icon beside **Moonlight** starts the paired host in one click.
The highlight marks the preferred route. Automatic launch requires the selected TV's Developer Mode
service to be reachable on the local network. A remote-only pairing has no fixed TV to check.
The same TV can also appear by name with **Miracast** underneath. Choose its own cast icon for Screen Share.
The two routes have independent settings. The square button stops a connection or cancels an attempt.

- Click a receiver’s name or mode to set resolution, frame rate, bitrate, sound and **Mirror the laptop**.
  Each change saves immediately for the next cast with this display setup. Opening settings never starts a stream.
- New screens extend the desktop. Drag the live tile to position it. Open it for scale and workspace assignments.
  Mirror uses the laptop panel directly. Turning it off gives the TV its own desktop again.
- **Scanning for TVs…** and the spinning refresh button mean discovery is running. Opening the view starts
  a scan when the previous one is at least 30 seconds old. It normally takes about 8 seconds.
  Click refresh to scan sooner, including after an empty result or error. Moonlight can interrupt discovery.
  The selected LG is checked separately when you open Displays and every 12 seconds while it stays
  open without a cast. If the LG is missing, check its power, Developer Mode and saved address.
- During a cast, picture changes wait for **Apply to stream**. Switching the mirror acts immediately.
  Putting the laptop to sleep ends the session. Start a new cast after waking.

### Moonlight for low delay

Use a trusted LAN. The default is an extended 1280×720 desktop at 60 fps, 10 Mbit/s, sound off.
Choose 720p or 1080p at 30 or 60 fps and a preset from 2 to 40 Mbit/s. When extending, the Hyprland
output follows this size and rate. A mirror leaves the laptop's refresh rate alone. Remote input stays disabled.

Only a cast click starts Sunshine. For Extend, Panorama first prepares the display, so workspaces can move
before the TV connects. With automatic launch, leave the TV on. Panorama opens Moonlight TV and requests
**Desktop**. If the app is open, Panorama closes just that app and waits for it to leave the running list.
If webOS accepts a launch but the TV never connects, Panorama tries once more after seven seconds.
If the chip says **Select Desktop on TV**, use the remote to open Moonlight, select the paired computer
and choose **Desktop** within 90 seconds. Disconnecting from Moonlight also stops the host.
A running stream has the same 15-second handover across a shell restart as Miracast.

**If Wi-Fi drops.** On an automatically launched LG cast, Panorama can retry once per cast.
If the laptop loses Wi-Fi and Moonlight disconnects within eight seconds, **Reconnecting…** keeps
the current desktop in place while Wi-Fi returns. Panorama checks the original network, address
and TV, then reopens Moonlight if the app is still running. **Stop** cancels recovery. Leaving
the stream in the TV app during that short window can also look like a network loss.
An ordinary disconnect, a remote-only session or a laptop without readable wpa_supplicant
events ends as before.

If the laptop keeps switching bands during a cast, try **Aerial → connected network → Radio →
5 GHz only** where 5 GHz coverage is good. Disconnect and rejoin that Wi-Fi once to apply
the saved setting. **Any band** restores the choice of bands on the next connection.

Sunshine captures a fixed output and Moonlight reads its settings at launch. A mirror switch or **Apply to stream**
therefore reconnects once. With TV settings enabled below, the size and frame rate on the status line
are the requested mode. If the app's settings cannot be updated, **TV settings** means the client chooses
the stream. Select the same size, rate and bitrate in Moonlight manually in that case. The host still caps bitrate.

**First setup on a new laptop.** Use Sunshine with Wayland capture, a working VA-API H.264 encoder and a Moonlight
client. The tested host is Sunshine 2026.914.233613. Stop any other Sunshine instance first. Make `sunshine`
available on PATH or unpack its AppImage into `$XDG_DATA_HOME/lares/moonlight/sunshine` (the default data
home is `~/.local/share`). The helper also accepts a private Intel driver at `lares/moonlight/dri/iHD_drv_video.so`.

1. Run `python3 tools/panorama/moonlight.py --pair eDP-1` from the Lares source folder, substituting the internal
   display's name. Add the printed address in Moonlight, enter the TV PIN at the terminal and end the helper
   with Ctrl+C after pairing. Pairing is separate from the shell. Only pair screens you trust.
2. For automatic launch on webOS, install Moonlight TV, keep Developer Mode active and save the TV in webOS
   Dev Manager. Make LG's `ares-launch` available on PATH or install `@webos-tools/cli` under
   `$XDG_DATA_HOME/lares/moonlight/lg`. Run `python3 tools/panorama/moonlight.py --tv only` for one configured
   TV, or replace `only` with its saved name. Use `--manual` to return to the remote. The launcher only tries
   that device on the local subnet. It never wakes the TV.
3. To let Panorama save the picture on that TV, use `python3 tools/panorama/moonlight.py --tv only --picture`
   instead. This requires `ares-novacom` from the same LG CLI. On future cast starts the launcher may save
   only `width`, `height`, `net_fps` and `bitrate` in the app's streaming settings. These also apply to later
   manual sessions. The replacement file allows the owner and existing TV group to read and write it.
   Repeat the command without `--picture` to return to launch only.
4. Open Displays and click refresh. A paired host appears independently of Wi-Fi Direct
   discovery. If the laptop has changed address, update the computer in Moonlight with its current LAN address.

**Traps.** The developer account and the app can have different owners. A private temporary file moved
into place at mode 0600 can make Moonlight silently request its defaults. The mode line confirms the
requested settings. Check the client's viewport, maximum FPS and configured bitrate at Sunshine when
diagnosing a mismatch. The helper owns its own Sunshine configuration and pairing keys under the data home.
Keep them private.
The host binds to the private IPv4 address on the default Ethernet or Wi-Fi interface and disables UPnP. A
private address alone cannot identify your home network. Only cast on a trusted LAN. After a Moonlight TV
or Sunshine upgrade check both automatic launch and the remote fallback.

### Miracast for the built-in receiver

**Prerequisites.** NetworkManager with wpa_supplicant, Wi-Fi Direct, and a TV that speaks Miracast (Screen Share on an LG).
The recorder uses Wayland's `ext-image-copy-capture` on an unrotated output. It builds in the cast's private directory before
pairing. On Arch the packages are `gcc`, `pkgconf`, `wayland`, `wayland-protocols` and `ffmpeg`. Run `lares setup R9` once for
the tool's permissions and the Wi-Fi workaround below.

**Before connecting.** Open Screen Share on the TV. On a first scan, settings offer the sender's modes.
The receiver reports its own supported modes during pairing. Panorama remembers the last successful offer
for the next time. The closest shared size and rate are used when a request cannot be met.

**Starting.** The chip shows progress through preparation, pairing and negotiation. The tool checks capture
and encoding before touching Wi-Fi. Only when the TV asks for a picture does Panorama move workspaces
onto a new extended display (`LARES-CAST-1`, 1920×1080 at 60 Hz, centred above the laptop).

**When it fails** the chip says why for 6 s. Every step has its own deadline and a cast with no picture after 2 minutes ends whatever happened. A link that
could not be made is tried once more; an encoder that died is started again on the same link. What happened, the TV's own words included, is in
`~/.local/state/lares/cast/cast.log` (the cast before it: `cast-prev.log`).

**Your Wi-Fi during a cast.** Intel's Wi-Fi driver crashes at a pairing once the laptop has roamed or reconnected since the driver was attached (measured: 38 of 39;
none of 32 otherwise). The crash costs 5 to 8 s of Wi-Fi and cleans the card, so the pairing after it works. With R9 installed the tool attaches the driver
anew first: the Wi-Fi goes for some 5 s, and nothing crashes. While a cast lives the laptop stays on the access point it is on (roaming would break the link);
that lock needs no reconnect and ends with the cast. If the link breaks all the same, it is made again once ("Reconnecting…").

**Workspaces.** The TV takes 3 and 4 like any external; with a real external there too, that one takes 3 and the TV 4. The "Keep these display
settings?" toast shows during a cast (a cast is a screen share, which holds other toasts back) and under do-not-disturb.

**Lares' size on the TV.** Choose **Lares scale** before casting or on the live tile. Extended screens
default to **Auto fit** unless their connector has a specific scale. A typical 720p display uses 75%
and a 1080p display uses 100%. Mirroring shares the laptop's shell. Its receiver setting takes effect
when extended. Changing Lares scale never restarts the stream.

**Extend or mirror.** The TV then is a normal tile with a small cast mark: drag it, change its scale. Its detail has no Resolution, Refresh or Rotation of a display: the stream's own resolution and frame rate are the only ones, and a TV is not rotated. Its detail has the cast's state,
**Stop casting**, the stream's figures (below), and the stream's quality (resolution, frame rate, bitrate, sound), which is sent only when you press **Apply to stream**
(another bitrate just restarts the encoder; another resolution, frame rate or sound is agreed with the TV anew, which pairs once more: some 20 s, "Restarting…", because the TV needs 10 s to close the old link. If that fails the cast ends and the chip says why). **Mirror the laptop** acts at once, with no Apply and no keep toast: the virtual display is REMOVED and the laptop's own
screen is streamed over the same link; turning it off makes the display again. The choice is remembered
per TV: the next cast of a mirrored TV makes no virtual display at all. (Until 2026-11-23 the display was only switched off, and a cast of a
mirrored TV made one and switched it off in the same instant: that is what closed your windows and restarted the shell.)

**Choosing quality.** The resolution menu lists only the widescreen modes the TV offers that Lares can send. Each size shows
its highest frame rate. Select a size to see its rates. For low delay try 1280×720 at 60 fps and 4M with sound off.
On the tested TV this gave the lowest typical delay. A cast can take several seconds to settle. If it slows down,
the log records the longest gap between successful RTP sends for each encoder run. This can reveal a stall on the
laptop. It cannot tell when the TV displayed a picture.
Try 8M or 1366×768 at 60 fps if offered and the picture needs more detail. For text, start at 1920×1080 at 30 fps.
Bitrate controls compression and can be changed without pairing again.
The presets run from 2M to 20M (14M on H.264 level 3.1). Increase it if motion looks blocky and the link stays steady.
This is a direct wireless link to the TV. A faster router alone won't clear a backlog in the TV.
A saved request the TV cannot play falls back by size and then frame rate. The controls start at the negotiated mode.
The virtual desktop keeps its own dimensions. Changing the stream scales that desktop for the encoder.

**During discovery.** A Miracast click is kept and starts when the scan ends ("Waiting for the scan…").
If a connection fails, the same cast icon retries immediately.

**The figures** in the TV's detail, once a second, all together; at the caption's right how long it has been streaming (and how often it was made again):

| figure | what it says | where it comes from |
|---|---|---|
| Frames sent | frames encoded and sent per second, over the last 3 s: the negotiated rate when all is well | ffmpeg's own progress |
| Dropped frames | frames the sender left out, in the whole cast | ffmpeg |
| Repeated frames | duplicates added by the encoder's rate control across the cast. This excludes the recorder reusing a still image | ffmpeg |
| Encoder behind | how far the stream runs behind its own best moment: 0.0 s when the encoder keeps up, growing when it cannot (a lower resolution or frame rate) | ffmpeg's clock against the wall |
| Data sent | what went to the Wi-Fi card, over the last 3 s | the interface's byte counter |
| Round trip | the Wi-Fi way to the TV and back, measured with one small ping a second | an ICMP echo to the TV |
| Signal, Link rate | how strongly the TV is heard, and the speed the Wi-Fi card sends at (every 5 s) | `iw` |

"–" is "not known right now" (the link is being made again). A figure with no source is not there: a TV that answers no ping has no Round trip. **None of
them is the latency you see**: the TV keeps pictures in a buffer of its own and tells nobody, so the time from your screen to the TV's glass cannot be
measured from here (film both screens with one camera). The TV's own losses and the Wi-Fi's retransmissions are left out for the same reason (the
contract says why). The averages of every cast are the last lines of its log, `~/.local/state/lares/cast/cast.log`.

**Restarting Lares.** Once the picture is streaming, the replacement shell has 15 seconds to pick up the cast after a crash,
`lares restart` or `lares deploy`. The sender and its pairing stay up. This works for casts started on the new version.
If the shell disappears during pairing the attempt ends. If no shell returns in time the sender stops and asks the engine
to remove the virtual display after its usual five-second grace.

**Stop.** Stop casting ends the session immediately. A stop or the TV going away releases the virtual display.
A running cast counts as screen sharing for the idle layer and for notification holds, including when its encoder restarts.

**If the laptop stays sluggish after an older cast.** Affected Hyprland sessions can retain work from repeated region
captures on fractionally scaled displays. Save your work, log out of Hyprland and log back in once. Restarting Lares
alone leaves the compositor running. The current recorder opens one session on the whole output and releases it on stop.
Frames sent counts encoded frames. A still or late screen can give the encoder the same picture twice.

**After an update, a real try in order.**
1. `lares deploy`, `lares setup R9` (once), `"cast": true`, the TV in Screen Share mode; open the Displays tab: one chip for the TV after about 8 s.
2. Click the receiver name, set a picture, then click its cast icon. Workspaces 3 and 4 stay on the laptop while the chip prepares and connects.
3. With R9 the Wi-Fi goes once for some 5 s and the first pairing holds; without it the chip may say Retrying… once.
4. The display appears while the TV shows its loading circle, and the picture some 5 s later. No keep toast and no "connected" toast should appear. Mirror the
   laptop switches the picture in place and removes the display. Stop, cast again: still mirrored, and no LARES-CAST output is ever listed.
5. Restart the shell mid-stream. The picture should continue, the timer should keep counting and **Stop casting** should still work.
   Stop casting or Cancel on the TV should leave no LARES-CAST output.
6. Compare the mirrored counter readings. In the TV's detail: are all eight figures there (the round trip needs a TV that answers a
   ping), does Dropped or Repeated rise by itself, is Encoder behind 0.0 s at 1080p?
7. While it connects the bar's glyph is blue and deals its windows over and over; it ends its turn when the TV shows the picture and stays
   blue until the cast ends.

## Your steps (once)

1. `lares deploy`.
2. `lares panorama-import`. It shows a plan and the diffs and asks for `yes`. It:
   - keeps your laptop panel's block and the DisplayLink ultrawide's from `~/.config/hypr/config/monitors.lua` as setups;
   - drops the "mirror every HDMI display" rule and the workspace rules;
   - writes `~/.config/hypr/config/panorama.lua` (generated: do not edit it);
   - replaces `require("config/monitors")` in `hyprland.lua` with `pcall(require, "config/panorama")`;
   - keeps a backup under `~/.local/state/lares/panorama/import-<date>/`.
   Until then the popup is read-only and says so.
3. `lares binds`: the "displays -- Panorama" row reads ok.

On another machine whose Hyprland config already has the `pcall(require, "config/panorama")` line there is nothing to import: the generated
file is in no repository, and the shell writes it at its first start.

## A machine with no panel of its own (a desktop)

- A display never seen takes the **fastest refresh of its preferred size** (a monitor's own "preferred" mode is often 60 Hz); beside a
  laptop's panel the preferred mode stands. A mode you Keep is yours.
- The home display holds workspaces 1-2 (all four when it is the only one); another display takes 3-4.
- The only display is no news: no "connected" toast, and none when it goes to sleep. Toasts offer only Arrange (there is no laptop panel
  to mirror or switch off), the last display that is on cannot be switched off, and the button opens Presets while there is one display.
- A `DP-N` connector is named "USB-C" after a laptop's port; `panorama.jsonc` `"portLabels": { "usbc": "DisplayPort" }` names it otherwise.

## Files

| file | what |
|---|---|
| `~/.local/state/lares/panorama/setups.json` | the setups (the popup's store) |
| `~/.config/hypr/config/panorama.lua` | generated from it: the engine (`tools/panorama/engine.lua`) + the setups; Hyprland requires it |
| `$XDG_RUNTIME_DIR/lares/panorama.json` | what the engine did last (the shell reads it) |
| `config/panorama.jsonc` | tunables (`.examples/panorama.jsonc`): the keep countdown (`keepSeconds`; the engine's own revert follows it), the identify delay, the toasts, `openTab` (the tab a click opens on: the situation's, `displays`, `presets` or `last`), the port words, `cast`, and `castQuality` (what a TV not set up yet streams at) |
| `$XDG_STATE_HOME/lares/panorama/receivers.json` | last successful Miracast mode list per receiver |
| `$XDG_STATE_HOME/lares/panorama/scale.json` | quick shell sizes per display or receiver |
| `$XDG_RUNTIME_DIR/lares/panorama-cast.json` | the engine's table of cast displays (name -> TV) and the names a live cast keeps |
| `$XDG_DATA_HOME/lares/moonlight/` | optional portable host, TV selection and private pairing under `home/.config/sunshine/` |

## Checks after a change

- `node tools/dev/panorama_cases.js --arms` and `lua tools/dev/panorama_cases.lua --arms`: the rules, in both languages.
- `tools/dev/panorama_hypr_facts.py`: the Hyprland facts (a nested Hyprland). Run it after a Hyprland update.
- `tools/dev/panorama_engine_env_probe.sh`: the engine in a nested Hyprland.
- `node tools/dev/panorama_layout_cases.js --arms`: the canvas geometry (the pointer's drop, the relations), pure.
- `tools/dev/panorama_ui_probe.sh` (`ARM=all`): the popup on the mock, driven by real pointer events: drops, the carry and its outline, the
  drawn gap, the float's clock, every height changing in ONE step, the dropdown, the sliders' commit at rest. `mockups/panorama.qml`:
  every number of the popup on its panel (tabs Canvas, Tile, Float, Side); `RESMENU=1` and `STAGE=drag` set a state for a grab
  (`tools/dev/panorama_grab.sh`).
- `tools/dev/panorama_tabs_probe.sh` (`ARM=all`): the machine popup's two tabs on the mock services and a stand-in engine: the tab by situation, the
  owner holding it across a park, the swipe, Escape per tab, the detail closing on the Presets tab, the glyph's deal. `mockups/panorama.qml`
  shows both tabs (`TAB=presets`).
- The sender delay on loopback is measured by `tools/dev/cast_latency.py` (run alone, `--arm` must fail).
- `tools/dev/moonlight_probe.py` exercises the tool with a simulated host, TV and private Wi-Fi bus.
  `--arm` drops the Desktop request and `--arm-retry` rejects the recovery launch. Each must fail.
  The service and popup probes cover handover and the stop control.
- To read a landscape phone clip of the two fullscreen clocks, run `tools/dev/cast_clock.py clip.mp4` (TV left,
  or add `--tv-right`). Add `--csv readings.csv` for timestamps. A blank row means the digits were unclear.
  When at least half the pairs and ten or more are readable after five seconds on the laptop clock, the reader
  also reports that part separately. This works with slow motion. Five or more identical laptop readings at
  the end count as a pause and stay in the CSV only. Both summaries count pairs below 100 ms. Keep both clocks level
  and avoid reflections. Check the extremes against the clip before attributing
  a spike to the stream. The camera can catch a digit changing. This measures the difference between the two screens,
  excluding input delay. The reader needs OpenCV, NumPy, Pillow and DejaVu Sans Mono Bold. `--self-test` uses
  synthetic digits including a long pause. `--arm` swaps the displays and must fail.
- `tools/dev/cast_capture_probe.sh` exercises the recorder on a private 125% output with color bars, motion, session
  teardown and both encoder rates on loopback. `ARM=region` uses the old `wf-recorder` and must fail on a region
  request. With libswscale 9 or later, `ARM=unscaled` must fail when a full-sized picture goes through the pipe.
- The cast tool: `tools/dev/cast_tool_probe.sh` (`ARM=all`): the real tool and the real ffmpeg against a simulated Wi-Fi and TV on a private bus
  (`tools/dev/fixtures/cast/fake_air.py`); every step is made to fail. Its real lines go through `node tools/dev/cast_parse_cases.js --lines`. Then
  `tools/dev/cast_service_probe.sh` and `node tools/dev/cast_parse_cases.js --arms`.
- The Wi-Fi card: `tools/dev/cast_pair_lab.py --history` (every pairing in the journal by the law of the card; reads only). `--live` pairs with a real TV.
- The glyph while a cast is being made: `tools/dev/panorama_castglyph_probe.sh` (`ARM=all`; `film <outdir>` its filmstrip).
- Casting: `tools/dev/panorama_service_probe.sh` (the keeper's order on the real service and the mock, `ARM=all`), `tools/dev/panorama_ui_probe.sh`
  (the two routes, refresh, saved preferences, the tile and detail, and the off-switch picture), the cast cases of the two case tables and the
  cast section of `panorama_engine_env_probe.sh`; `CAST=chips|settings|connecting|tile|detail|failed` on `mockups/panorama.qml` sets a state for a grab.
- `tools/dev/panorama_common_probe.sh`: FocusedScreen's outputs, the DRM watcher, DDC.
- `tools/dev/osd_ddc_probe.sh`: the brightness keys follow focus (DDC, the panel, the fallback).
- `tools/dev/shell_probe.sh`: the real shell in a nested Hyprland, the glyph's click among every button's.
- `PHASE=cast tools/dev/panorama_shell_env_probe.sh`: a whole cast on the live service, the live cast service with a stub tool and the real
  engine (armed, scan, LARES-CAST-1, stream, stop).
- `tools/dev/panorama_shell_env_probe.sh`: the LIVE service inside the real shell in a nested Hyprland: the engine set up the import's
  way, a plug (count, toast, no warning), identify ink by pixels on the right screen, an unplug; a stub ddcutil, refused without it.

## Only your hardware can show (a checklist)

- DisplayLink:
  - the dock's display gives its own description on DVI-I-N, and the imported DVI-I-1 setup binds to it the first time;
  - evdi comes up in time at boot;
  - with the DisplayLink service stopped, the hint and its command appear.
- HDMI in Hybrid mode:
  - the modeset;
  - mirroring across the two GPUs;
  - DDC over the NVIDIA card;
  - HDR, colour and VRR on a TV;
  - a projector falls back to `auto`.
- DDC: its latency, and the brightness keys on an external.
- A real "settings did not take" (a refresh the display refuses).
- Workspaces moving with no pointer jump.
- "Only external" with the lid open, and the lock on the external.
- A known setup with a non-preferred mode: Hyprland's own rule applies first, then the engine's, so watch for a second blink at plug.
- Unplugging HDMI: the NVIDIA driver can keep the port "connected" after the cable is out, so the display engine reads the port itself
  once a second (`cable:` lines in its log, `gone` in `$XDG_RUNTIME_DIR/lares/panorama.json`). Seen working on HDMI, both ways. Not yet
  seen: a display switched off in its detail and then replugged, and any of it on the DisplayLink dock.
- Brightness keys on the external (HDMI): a step should land in well under a second. On the DisplayLink dock too: ddcutil refuses
  the dock's bus (no EDID on it), so the shell speaks DDC/CI to it itself (`tools/panorama/lares-ddc get|set <bus>`, the bus from
  `/sys/class/drm/card*-DVI-I-*/ddc`). That bus is root's until the udev rule of `lares setup` (R7) is installed; without it the
  display's detail says "the dock's brightness bus is not open to you (lares setup)". Measured on the dock: read 0.08 s, 100 -> 70 -> 100.
- After reverting a mirror on the dock: the laptop's windows must keep their distance from the screen's edges.
- A display that is dark and not listed in the popup: `cat /sys/class/drm/card*-HDMI-A-1/status` says whether the machine sees the cable
  at all. On 2026-11-23 it read "disconnected" for 15 minutes with the cable in, and the kernel logged "Unable to read EDID": the plug
  at the DISPLAY's end was loose. Reseat both ends before suspecting anything else.

## Later

