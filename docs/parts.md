# One of each: the shared parts

What the shell already has, by the job it does. Look here before writing something new. All paths are under `modules/common/` unless a row says
otherwise; each file's header explains how to use it.

If what you need lives inside another module, move it to `modules/common/`, use it from both, and add its row here in the same commit.

## Popups, keyboard and pointer

| Job | Part | Where |
|---|---|---|
| the piece that opens a module's popup | `PopupOwner` ([contract](contracts/popup_owner.md)); one that pastes: `PastePopupOwner` | `popup/` |
| what Escape takes away, layer by layer | `EscapeLayers`, `EscapeLayer` | `popup/` |
| which window has the focus, asked once | `WindowUnder` | `system/` |
| a popup that takes or gives back the keyboard | `PopupKeys` ([contract](contracts/popup_keys.md)) | `components/` |
| build something once the pointer rests on a button | `HoverIntent` | `components/` |
| the keyboard once the pointer has moved onto a thing | `HoverArm` | `components/` |
| resize a popup by its free edges | `PopupEdgeResize`, `EdgeResize.js` | `components/` |
| a small menu at a point; its rows alone | `FloatingMenu`, `MenuRows` | `components/` |
| read a wheel, a mouse told from fingers | `WheelArea`, `WheelHub` | `scroll/` |
| whole steps from a wheel or a swipe | `WheelStepper`, `SwipeSteps` | `components/` |
| two fingers sideways as "back" | `SwipeScrub` | `components/` |
| scrolling and the fades at the ends | `ScrollDressing`, `CarvedListDressing`; the engine `KineticScroll`, the feel `ScrollFeel` | `components/`, `scroll/` |
| scroll while a selection is dragged past the edge | `SelectionAutoScroll` | `components/` |
| is a drag grouping or reordering | `DragIntent.js` | `components/` |
| a file dragged over a surface | `FileDropOverlay` | `components/` |
| refuse an action | `Shake` | `components/` |

## Boxes, buttons and choices

| Job | Part | Where |
|---|---|---|
| a carved or raised box | `ShadowBox` | `components/` |
| the plate of something that floats on its own, over anything | `ShellPlate` (its ring and shadow: `ShellEdge`, `theme/`) | `components/` |
| a button; a tile with a glyph and a label | `RaisedButton`, `TileButton` | `components/` |
| a button that offers undo for a while | `UndoDrainButton` | `components/` |
| a switch, a slider | `GrooveToggle`, `GrooveSlider` | `components/` |
| tabs, segments | `TabSelector` | `components/` |
| one of many, as a ball in a groove | `SlotRail` | `components/` |
| progress in steps, with a ball | `PhaseRail` | `components/` |
| an engraved groove or ring | `GrooveTrack`, `CarvedPath.js`, `CarvedRing` | `components/` |
| a search field; a secret typed key by key | `CarvedSearchField`, `PasswordBuffer` | `components/` |
| letters typed at an item that is no text field: a query, a terminal | `KeySink`, `ComposeKeys` | `components/` |
| the terminal's line editing keys in a field | `EditKeys` | `components/` |
| a sort order and its menu | `SortControl` | `components/` |
| a chevron, an arrow | `Chevron`, `DirectionArrow` | `components/` |

## Lists, cards and morphs

| Job | Part | Where |
|---|---|---|
| rows that come and go in a wave ([contract](contracts/list_animation.md)) | `AnimatedListRow` | `components/` |
| a header box above a list; a row lifted and flown | `ListSectionHeader`, `RowFlight` | `components/` |
| a list still loading; one missing word | `ListSkeleton`, `SkeletonBar` | `components/` |
| the side cut and fade of rows that can be swiped | `SideFade`, `SideCut` | `components/` |
| a seam that dissolves what goes under it | `SeamFade` | `components/` |
| a card with several views, one clock for the change | `CardViewCycler`, `ViewBlend` | `components/` |
| a tile that becomes the whole page | `MorphCard`, `MorphClock`, `LevelMorph.js` | `components/` |
| a side popup whose content is swapped in place | `SwapCurtain` | `components/` |
| cards that float and tilt | `FloatCard` with one `FloatClock` per popup | `float/` |

## Figures, text and pictures

| Job | Part | Where |
|---|---|---|
| a figure that changes beside others; a line of download figures | `DigitCells`, `DownloadStats` | `components/` |
| bytes, rates, time left | `Bytes.js` | `components/` |
| "4 min ago", and when that changes | `RelTime.js`, `BoundaryClock` | `components/` |
| a time or a date as text, in the user's notation | `Notation` (`text(ms, "ddd d MMM HH:mm")`, `clock`, `hour`; a library file is handed `Notation.style`) | `locale/` |
| a name somebody gave, as two spellings of it meet, in any script | `Names.js` (for the tools `tools/lib/names.py`) | `locale/` |
| a country's currency; an amount's sign and decimals | `Money.js` | `locale/` |
| where the machine is, for a default nobody filled in | `SystemPlace` (the city, position and country of the system's time zone; it costs a process, so read it last) | `locale/` |
| Markdown to HTML; the notes editor's lines; a formula | `Markdown.js`, `LiveMarkdown.js`, `MathRender` | `components/`, `system/` |
| fuzzy search | `FuzzyMatch.js` | `components/` |
| a chart of a day; a small line of values | `TimelineChart`, `Sparkline` | `components/` |
| an app's icon, its name from a window class, its colour | `AppIcon`, `AppIcons`, `AppLookup`, `IconColours` | `icons/`, `components/` |
| a picture with round corners; a cover kept small | `RoundedImage`, `CoverThumbs` | `components/` |
| a logo carved in the surface; an icon in one ink | `LogoRelief`, `TrayInk` | `components/` |
| a Canvas or a layer at the glass's resolution | `ScaledCanvas`, `DeviceScale` | `components/` |
| is a captured picture empty | `PictureProbe` | `components/` |
| particles, a squishy ball, motion blur | `ParticleSystem`, `SquishItem`, `MotionBlur` | `particles/`, `components/` |
| a little engraved board with chips and lights | the board toolkit, its own `README.md` | `board/` |

## The bar and the theme

| Job | Part | Where |
|---|---|---|
| a glyph button in the bar | `BarGlyphButton` | `components/` |
| a bar glyph's colour, a bar text's colour, the one hover fade | `BarHues`, `BarText`, `GlyphHoverEase` | `glyphs/`, `theme/` |
| a glyph that plays a motion | `GlyphFlourish`, `PosedGlyph`, `GlyphOutline.js`, `GlyphSignal.js` | `components/` |
| glyphs that play now and then by themselves | `FlourishRegistry`, `FlourishScheduler` | `flourish/` |
| a colour of the theme; a mix of two | `Theme`, `Mix.js` | `theme/`, `components/` |
| the face of code and terminal text; the fonts that come with the shell | `Fonts` (`mono`) | `theme/` |
| a window's part in the theme switch; a thing that keeps moving through it | `ThemeCrossfade`, `ThemeIsland`, `FadeColor` | `components/` |

## Data, processes and the system

| Job | Part | Where |
|---|---|---|
| a config file the user edits, with a spec | `JsonConfig`, `ConfigFile` | `config/`, `components/` |
| what a module remembers between runs; a set of favourites | `StateFile`, `FavoritesStore` | `components/` |
| a program that streams lines, restarted when it dies | `SupervisedStream` | `components/` |
| short programs, one after another | `ProcLane` | `system/` |
| an HTTP request that may be given up | `CurlRequest` | `modules/bar/llm/components/` |
| a text to the clipboard, a secret kept out of the history | `TextCopier` | `components/` |
| a notification with buttons; the notification service | `DesktopNotifier`, `NotificationBus` | `components/`, `notify/` |
| a card on the on-screen display | `OsdBus` | `osd/` |
| a sound; where the system keeps its own | `SoundPlayer`; `SystemSounds` | `components/`; `system/` |
| sudo's or polkit's password | `AskpassServer`, `AuthBus` | `components/`, `auth/` |
| which monitor has the focus, is a window fullscreen, which special workspaces exist | `FocusedScreen`, `FullscreenWatch` | `system/` |
| what a workspace is called | `HyprWs.js` | `system/` |
| suspend and resume | `Sleep` | `system/` |
| what this machine is and what it can do: a battery, a panel, its cards, what its parts are called, what can never work on it | `Machine` (the machine file) | `system/` |
| in a tool: what this machine has (battery, panel, cards, network, sleep) and what can never work on it | `machine.py`: `facts()` looks, `last()` reads the [machine file](contracts/shell.md) | `tools/lib/` |
| the laptop panel's backlight; how bright the screen is | `PanelBacklight`, `ScreenLuma` | `system/` |
| where the kernel tells of the hardware: /sys and /proc, or another machine's in a test | `SysRoot` | `system/` |
| the battery (in the shell: `services.battery`, never a second), a CPU profile held for a while | `BatteryData`, `PowerBus` | `system/`, `power/` |
| a small /sys or /proc file, as it is now | `SysfsFiles` | `system/` |
| a screen share, a download, a package job going on | `ScreenShareWatch`, `DownloadWatch`, `PackageJobWatch` | `system/` |
| the GPU for a local model | `OllamaGpu` | `system/` |
| which displays are plugged in | `DrmWatch` | `system/` |
| the music player's daemon | `MpdService`, `MpdHealth` | `components/` |
| who plays, mpd or another program (in the shell: `services.player`), another program's player | `PlayerChoice`, `OtherPlayer` | `components/` |
| a picture at an address on the net, kept | `WebCovers` | `components/` |
| where this repository is | `RepoRoot` | `system/` |
| a terminal for a program, or a folder opened | `ShellConfig`'s `terminal` and `files`, handed down by `ShellServices`; a tool asks `tools/lib/programs.py` | `tools/shell/lares-open` |
| whether a window is a terminal | `Terminals.has(class)` | `system/` |

## Mockups and tests

A mockup's stage and panel are the framework's ([contract](contracts/mockup_framework.md)); copy `mockups/template.qml`. The runners a test is built
from are in [tools.md](tools.md), "The dev kit".
