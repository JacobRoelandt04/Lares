# PopupOwner: the piece of a module that opens its popup

`modules/common/popup/PopupOwner.qml`. Every module that opens a popup in the bar's engine has one owner per screen, and every owner is this
component plus what is its own: the content it builds, what it remembers between two openings, the facts it hands its bar button. (The window
title's `WindowTrayOwner` is the exception: its strip lives in the reel slot, not in the popup.)

```qml
PopupOwner {
    id: owner
    ownerId: "weather"
    popup.prebuild: true
    popupComponent: Component {
        WeatherPopup { service: owner.service; motionRunning: owner.motionRunning }
    }
}
// the shell mounts it
WeatherBarOwner { id: weatherOwner; host: frame; anchorItem: weatherButton; service: frame.services.weather }
```

## What an owner never does

It builds no service, writes no property on one, answers none of a service's unaddressed requests, registers no shortcut and holds no
once-per-shell watcher. There is one owner per screen over ONE service: two of them writing a flag would leave the last writer's answer. The
host does those things ([shell](shell.md), sections 3 and 4): `ShellServices` reads `sharedFlags` and routes the requests, `ShortcutRouter`
calls `toggleByKey()`. A null service means the module is absent, and nothing opens. A mockup or a probe has no frame: it writes `engine`,
`bar` and `anchorItem`, and does the host's part itself with a `Binding`.

(One exception, by an act and never by a standing binding: a popup that pastes tells its service which window it was opened over.)

## The names

| in | name | meaning |
|---|---|---|
| who | `ownerId` | the engine's id of this popup, and its row in `scale.popups` |
| | `host` | the screen's `ShellFrame`: gives `engine`, `bar` (by `zone`, default the id) and `grabWindows` |
| where | `anchorItem` | the bar button: the popup hangs from its middle, on a whole pixel |
| | `outlet` | a place on another bar, `{ bar, along }` (`along` 0 .. 1 from its start on the screen); while it has a `bar` the popup hangs from it instead. With a `host` it is the user's: lares.jsonc `outlets`, by `ownerId` |
| | `anchorAlong` | no button: where along the bar, -1 its middle |
| what | `popupComponent`, `service`, `ready` | the content; the service; there is something to build it from (default: a service) |
| | `prebuildHeld` | not now: a build ahead of the click would land on something that moves |
| | `shown` | the host's word that the popup's window is being looked at |
| | `room` | read: the most the popup can be on this screen, `{ w, h }` in its content's units, new at each open. Only for a content whose size is the user's; the engine keeps every other inside the screen itself ([The fit](gooey_engine.md)) |

`popup { ... }` is how it behaves, one line per owner:

| `popup.` | meaning |
|---|---|
| `keys`, `keyMode` | how it holds the keyboard, opened by the pointer and by its key: a [PopupKeys](popup_keys.md) name. Empty: the content holds its own `PopupKeys` |
| `grabRequest` | what a `"keyGrab"` asks the layer meanwhile |
| `stack` | it opens over another popup and gives the place back ([THE POPUP STACK](gooey_engine.md)) |
| `prebuild` | the content is built, parked, once the pointer has rested on the button; the content declares `parked` |
| `corner` | it grows out of its bar's corner on both axes |
| `asksFirst` | a toggle only says `asked`; the owner calls `open()` when it knows enough |

| out | name | meaning |
|---|---|---|
| state | `popupMine` | the engine's popup is this owner's |
| | `popupUp` | ... and not under a fullscreen window: what "is it open?" means to whoever would open or close it |
| | `popupPresent`, `popupShown` | on screen in any phase, the closing too; its content is being seen |
| | `motionRunning` | a loop in the content may run: present, `shown`, in a visible window |
| | `keyOpened` | its key opened it: the engine's fact (`keyOwners`), false again once it is given back from under another popup |
| | `sharedFlags` | what the host ORs over the screens and writes on the service; `{ popupOpen }` unless the owner says more |
| | `content`, `adopt(item)` | the content while it exists, for an owner whose content calls `adopt` as it completes |
| | `keys` | its `PopupKeys`, when `popup.keys` names one |
| signal | `asked(byKey)` | the user asked, by button or key: choose what it shows (a tab). Not emitted by `open()` |
| | `opening()`, `prebuilding()` | it is about to open, whoever asked; to be built ahead |
| | `grabCleared()` | a click outside took the keys of a `"keyGrab"` |
| function | `toggle()`, `toggleByKey()` | the button; the key |
| | `open()`, `openByKey()`, `close()` | a request that already knows what it wants |

A content that is still there when it is opened again (it was closing, or parked) gets `freshen()` if it has one.

## Its kin

- **`PastePopupOwner`**: the clipboard and the picker. No button; asks which window has the focus (`WindowUnder`) before it opens, tells the
  service, and stays shut over a fullscreen window unless the config says otherwise.
- **`EscapeLayers`**, `EscapeLayer`: what Escape takes away inside a content, one line per layer, the first that is `active` first. The content's
  `handleEscape()` and `stepBack()`, which the engine calls ([gooey_engine](gooey_engine.md)), are one line each. No layer active: the popup
  closes. So Escape goes back OR closes, never both. `detail: true` marks the side popup: it is put away first only under lares.jsonc
  `"escape": "detail"`. `tries` is for a layer that finds out at the press (a child with layers of its own), and one that answers false does
  something as the popup closes (notes clears its search, the clipboard copies the picked card).

## Proof

`tools/dev/popup_owner_probe.sh` (the base alone on a real engine), `shell_hosted_m1..m3_probe.sh` (real owners on two screens over one set of
services), and the nested key probes of [popup_keys](popup_keys.md). `tools/dev/one_of_each.py` fails when a file outside this folder opens the
engine, holds a focus grab or registers a shortcut of its own.
