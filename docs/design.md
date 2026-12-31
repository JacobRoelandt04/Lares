# The design language

The whole shell is one material. A new part matches these rules without being told "like the clock". The numbers are defaults of the shared
components; when you type one by hand, first ask which component already has it.

## Material

Everything sits on one surface. Containers, fields and status cards are **carved** into it (`ShadowBox`: a shadow inside the edge, a light bevel
outside). Buttons **stand proud** of it (`ShadowBox` raised, `RaisedButton`: a drop shadow outside, a highlight inside). Same colours and
easings both ways; the spreads differ (shadow 5 and highlight 1.5 on buttons, 3 and 1 on containers).

What hangs from a bar or floats over a window is the surface itself: flat, corners of 20, a ring just outside it and one shadow round both
(`ShellEdge`, from lares.jsonc's `shadow` and `border`). A popup, a toast, the OSD's pill and the password card over a game are one look: the
field draws the popups, `ShellPlate` everything outside it.

A category's colour lives in the inset shadow of its header and in the stripe of its rows. One fact gets one mark, never a second coloured one.
A box that meets a container's corner takes the container's radius, so the two curves are one: 14 normally, 10 in compact views.

## Colour

Colours are tokens of the theme pair in use (`themes/*.json`, read as `Theme.<token>`), and every part must work in light and dark. No hex value
in a component. The ones used most:

| Token | For |
|---|---|
| `surface`, `panelSunk`, `listBox`, `headerBox` | the popup, a sunk panel or hover fill, a carved container, the header box in it (each a shade darker) |
| `bevel`, `border`, `shadowDeep` | the light rim, inset borders and dividers, the deepest shadow |
| `textPrimary`, `textMuted`, `textFaint` | text; secondary text (at least 4.5:1 on the surface); version numbers and disabled things |
| `accent`, `accentHover`, `textOnAccent` | selected, the default answer, an active fill |
| `ok`, `warn`, `error` | states |
| `cat...`, `weather...`, `llm...` | the hues of one module's kinds |

Never animate a colour: ease the fraction (hover, done) and mix two tokens with `Mix.js`. Why, and how the theme switch works:
[contracts/theme.md](contracts/theme.md).

## Layout

- Popup padding is 12 on every side and between the tab row and the first card. Card padding 12, text to rail 6, list row inset 6, header box
  11 by 8.
- Space above equals space below, always. An odd pixel is seen.
- A slot that is reserved keeps its height; when it is blank, what remains is centred.
- A control that several views share is one element of the card, not one per view.
- Views: a module with one honest layout has one. `quiet`, `normal`, `verbose` exist only where each earns its place.

## Type and figures

- The faces come with the shell (`assets/fonts/`; `Fonts` loads the ones the machine has not installed). The font is the user's (`font` in
  lares.jsonc); a component's own default is `Inter`. Titles 16 bold, body 12, figures 11 (10 in compact views), code and terminal text
  `Fonts.mono` bold 12: Consolas where it is installed, else the system's monospace.
- Figures never jitter: each sits in its own fixed slot (`DownloadStats`, `DigitCells`), counts right-aligned against their total. A number that
  stands alone and does not change is plain Text.
- Figures change together: one beat per data source, and a slow figure changes on a fast one's beat, never between two.
- Before anything has started show the plain total ("7 packages"), not "0 / 7".

## Motion

- Text changes at once; only presence fades, 160 ms. Two layouts never fade through each other.
- One clock per motion: one eased fraction drives everything that moves, never a Behavior per part.
- A resize eases 260 ms, OutCubic. What is attached to a moving edge is anchored to it.
- Animate fractions, not heights, where the container can resize too. Positions follow from them.
- A page that becomes another scales with its card and takes its own chrome along; it is not uncovered by a clip.
- Nothing is cut hard: lists fade at their ends, particles at the clip's edge.
- A skeleton has the real component's shape, so the real one lands in place.
- Scrolling is one feel, the browser's: a notch glides, fingers are followed, a fast lift coasts. It is tuned in `ScrollFeel`, never per module.
- Progress never goes backwards, and a list of steps never changes its mind.
- A decorative motion never waits to play later: if its moment is blocked, it is skipped.

## Words

- Text only where it is strictly needed: a title, a name, a value, a short state, a question. Shape, place and motion come first.
- A title says what happens now, in the user's terms: downloading is not installing.
- No subtitle that repeats the title or says nothing ("checked just now" under "Update complete").
- A prompt uses the tool's own words; the hint stands in the placeholder, once.

## Restraint

Make an element that is already there do the work before adding a new one: the icon is the link. A control shows what it is by its shape, label
and state, never by a second glyph. Hover answers with a short fade; what then still needs words gets one line after a rest (`HoverTip`).

Mockup panels have their own layout rules: [contracts/mockup_framework.md](contracts/mockup_framework.md), "The panel standard".
