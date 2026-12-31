# Adding a module, and switching one off

A module is a service (one per shell, it holds the data), an owner (one per screen, it opens the popup), a button, and a popup content. ltop is the
smallest complete example of a popup opened by a key; weather of one opened from the bar.

## The files

| Piece | Where | Rule |
|---|---|---|
| service | `modules/<name>/data/<Name>Service.qml` | `live` is false by default: a host that forgets it cannot reach the machine. Rules without Qt go in a `.js` beside it, with a case table |
| mock | `modules/<name>/data/<Name>Mock.qml` | uses the service's own rule files, or it lies exactly where the bugs are |
| content | `modules/<name>/<Name>Popup.qml` | says its size through `implicitWidth` / `implicitHeight`; assumes nothing about its host |
| owner and button | `modules/<name>/<Name>BarOwner.qml`, `<Name>BarButton.qml` | the owner is a [PopupOwner](contracts/popup_owner.md) and builds no service; the button is a `BarGlyphButton` where it can be |
| mockup | `mockups/<name>.qml` from `mockups/template.qml` | built first: the content is judged there before the shell mounts it |
| page | `docs/<name>.md` | what it is, where it lives, what you can do, its settings, where to change what, traps. A contract in `docs/contracts/` only if others rely on its names |

## Where it is wired

1. `modules/shell/ShellServices.qml`: the service, its mock twin, its row in `flagRows` if screens write a flag into it, `focusedOwner`.
2. `modules/shell/ShellFrame.qml`: the owner in its slot. `modules/shell/ShellLayout.js`: its id in `MODULES`, a default zone.
3. A key: a row in `modules/shell/ShortcutRouter.qml`'s `keys`, and the action of the same name in `tools/shell/lares.lua` (the tool probe holds the two together).
4. A config: `modules/common/config/specs/<name>.js` and its line in `ConfigSpecs.js`, `.examples/<name>.jsonc`, then
   `node tools/dev/config_schema.js` for the schema.
5. A row in `docs/README.md`, one in AGENTS.md only if every job must know it.

## What it is checked with

- `tools/dev/smoke.sh` on the mockup, the owner and the content.
- A probe of its own (`tools/dev/<name>_probe.sh`, harness in `tools/dev/qml/`), with at least one fault that makes it fail. Every new runner needs
  a row in `tools/dev/shell_gates.sh` and in the table of `tools/dev/runner_noload_check.sh`; one that starts a quickshell is a `box` or `env`
  row, never `run`.
- `tools/dev/shell_modules_probe.sh`: add the id to its list. It proves the module is not built when it is switched off.

## Switching one off

`"modules": { "<name>": false }` in lares.jsonc. The shell reads it once, before anything is built: the service, the owner and the button do not exist
then. So whatever waits for a service asks whether it is there at all (`_up(id, service)` in `ShellServices`), a key that would open it does
nothing, and an engine that acts by itself has a `present` that is false.
