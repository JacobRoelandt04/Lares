# PopupKeys: how a popup holds or gives the keyboard

`modules/common/components/PopupKeys.qml`. One component with NAMED behaviours, so a popup picks how it treats the keyboard
instead of writing its own focus grab, pulse and hover rule. Built in round 3 of ltop (feedback/ltop.md "Active window
behaviour", 2026-12-19); since round 4 (2026-12-22) EVERY popup that asks for the keyboard asks through it (the table at the
end), moved with no change a user can perceive. The survey that planned the move:
`docs/agent_added_files_and_folders/ltop/focus_survey.md`.

## Where it lives

In the popup's OWNER when it holds a focus grab or its state must outlive a parked content, or in the CONTENT when the behaviour is the
content's alone (`target: root`, `live` the content's own "I am up"; a constant `"hover"` / `"none"` needs neither). An owner names the
behaviour in its profile and [PopupOwner](popup_owner.md) builds and wires the rest; the content hands `request` to the engine:

```qml
// the owner
popup { keys: "hover"; keyMode: "keyHeld" }
onGrabCleared: owner.close()              // only "keyGrab" emits it
popupComponent: Component { LtopPopup { keys: owner.keys } }
// the content
property PopupKeys keys: null
readonly property string keyboardFocusRequest: pop.keys ? pop.keys.request : "onDemand"
```

## The names

| in | name | meaning |
|---|---|---|
| input | `mode` | the behaviour of a popup opened by the pointer (default `"hover"`) |
| input | `keyMode` | the behaviour of a popup opened by its key (default: `mode`) |
| input | `target` | the content (`Item`); null while none is built |
| input | `live` | the popup is the owner's and up (`popupMine`) |
| input | `keyOpened` | this opening came from the key: the engine's `keyOwners`, set by `open(..., { byKey: true })` before the content is built, and false once the popup is given back from under another |
| input | `grabWindows` | the windows a `"keyGrab"` holds the keyboard for (the host's; ShellFrame empties it while the keys are let go) |
| input | `released` | the engine's `keysReleased` (THE KEYS LET GO) |
| input | `hold` | `"exclusive"` whatever the behaviour while true (a field typed into: the presets' rename) |
| input | `pulseOnHover` | `"hoverPulse"` pulses when the pointer comes onto the popup (default true; false: only at `pulse()`, the system update's prompt field, the audio rename) |
| input | `grabRequest` | what `"keyGrab"` asks while its grab holds (default `"onDemand"`, notes; `"none"`: the launcher, clipboard, picker) |
| input | `releaseOnOutsidePress` | `"armed"`: a press outside lets go of a latch (HoverArm's, default true) |
| output | `request` | `"none"` / `"onDemand"` / `"exclusive"`: the content's `keyboardFocusRequest` |
| output | `behaviour` | the behaviour in force (`keyOpened ? keyMode : mode`) |
| output | `grabbing`, `grab` | the HyprlandFocusGrab is active; the grab itself (a probe clears it by hand) |
| output | `visited` | the pointer has moved onto the popup since this opening (`"keyHeld"` turned `"hover"`) |
| output | `armed`, `sticky`, `hovered` | `"armed"` holds the keys now; a latch holds them; the pointer is on the target |
| signal | `grabCleared()` | a click outside cleared the `"keyGrab"` |
| signal | `outsidePressed()` | `"armed"`: a press outside the target |
| function | `latch()`, `release(needMotion)` | `"armed"`: hold the keys whatever the pointer does (typed into) / let go (`needMotion`: the next arm needs a new motion) |
| function | `pulse()` | the 120 ms exclusive pulse of `"hoverPulse"` (a content calls it at birth, as notes does); nothing for any other behaviour |

## The behaviours

| behaviour | request | the pointer | for |
|---|---|---|---|
| `"none"` | `"none"` | the windows' | a popup with nothing to type into |
| `"hover"` | `"onDemand"` | the windows'; the keys come with a motion into the popup and go with a click elsewhere | most popups opened by the pointer |
| `"hoverPulse"` | `"onDemand"`, `"exclusive"` for 120 ms when the pointer comes onto it (and at `pulse()`), unless the layer already has the keys | as `"hover"` | a popup with a field typed into straight after a hover (notes with `holdKeys` off) |
| `"held"` | `"exclusive"` for the popup's life | the windows': a wheel or a click in a window beside it reaches the window, and a click does not move the compositor's focus (Hyprland 0.57.2) | a popup whose typing must never leak (notes' `holdKeys`) |
| `"keyHeld"` | `"exclusive"` until the pointer has MOVED onto the popup (HoverArm), then `"onDemand"` | the windows' throughout | a key-opened popup that should have the keys at once and then behave like `"hover"` (ltop) |
| `"keyGrab"` | `grabRequest` while a HyprlandFocusGrab over `grabWindows` holds (while live), `"onDemand"` otherwise | TAKEN: a focus grab takes the pointer from every other window (a wheel there does nothing; the first click outside clears the grab and is not delivered) | a key-opened popup that closes on a click outside (notes with `holdKeys` off, the clipboard, the picker, the launcher) |
| `"armed"` | `"exclusive"` while the pointer has MOVED onto the popup and is on it, or a `latch()` holds; else `"none"` | the windows'; a window being typed in never loses the keys because a popup appeared under the pointer | a popup whose keys matter only while the user is on it (the player's Space, theme, presets, the auth card) |

`"keyHeld"` and `"keyGrab"` are meant for `keyMode`. A motion is a pointer event at a new point in the window: a surface that
maps under a resting pointer never counts (HoverArm).

## The engine's rules stand over it

- The engine hands the layer `popupKeyboardHeld`: `"none"` while `keysReleased` (a window opened or took the focus), whatever
  `request` says; the pointer moving into the popup reclaims the keys (ShellFrame `keyReclaim`). For `"keyHeld"` a release ends
  the held half: what is reclaimed is `"hover"`.
- An `"exclusive"` request clears a HyprlandFocusGrab at once, so no behaviour asks for both (`"keyGrab"` asks `grabRequest`,
  `"onDemand"` or `"none"`).
- The engine asks only the PRIMARY content; a popup asks for its secondary's fields itself.

## Proof

- `tools/dev/ltop_keys_env_probe.sh` (`"keyHeld"`, nested: the wheel reaches the window under the pointer with ltop open, letters
  reach ltop with no hover, after a visit and a click the window types; ARMs `grab` (the old focus grab: the wheel is lost),
  `hover`).
- `tools/dev/notes_keys_env_probe.sh` (`"held"`; ARMs `nohold`, `onDemand`), `tools/dev/shell_hosted_m1_probe.sh` H9 / S1 (notes'
  `"keyGrab"` and `"hoverPulse"`; ARMs `pulse`, `cleared`, `nograb`).

## Which popup has which (round 4, 2026-12-22)

| popup | where | by the pointer | by its key |
|---|---|---|---|
| ltop | owner | `hover` | `keyHeld` |
| notes | owner | `hoverPulse` (`held` with holdKeys) | `keyGrab` (`held` with holdKeys) |
| launcher | owner | `hoverPulse` | `keyGrab` (`grabRequest` none); over the file browser `hover`; after a cleared grab `hoverPulse`; no window to grab for `held` |
| clipboard, picker | owner | `keyGrab` (`grabRequest` none; no window to grab for: `held`) | the same |
| notification manager | content | `hover` | `held` (by key, IPC or "+N more") |
| llm | content | `hoverPulse` (and a pulse after a send) | `keyHeld` |
| system update | content | `hoverPulse`, `pulseOnHover` false (the prompt field's arrival pulses) | -- |
| audio | content | `none`; `hoverPulse` with `pulseOnHover` false while a device is renamed | -- |
| player, theme | content | `armed` | -- |
| presets | content | `armed`, `hold` while a name is typed | -- |
| auth card (a toast, not a popup) | content | `armed` (latched while typed into); asked through the toast's interaction, not `popupKeyboard` | -- |
| clock, stocks | content | `hover` | -- |
| tray strip (the reel slot) | content | `hover` while a menu is out, else `none` | -- |
| bridge | content | `hover` while the cast shows, a screen field wants keys, or a pointer has moved onto it (its own latch: THE FREE LOOK), else `none` | -- |
| aerial | content | `hover` while an open secondary's field wants keys (asked for the child), else `none` | -- |
| panorama | content | `none` (its Presets tab forwards its own request) | -- |
| silicon, weather, wiki, screentime, the window popup, the reels | -- | no request: `none` | -- |
