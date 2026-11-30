# Compact panel attached to the menu bar

User feedback: the panel is too large; it should be compact and load stuck to the
menu bar.

**Constraints.** Never open Bluetooth: run only `swift build`, `swift test`,
`scripts/build-app.sh`, and `DeskControl` with `--render-screenshots`,
`--ui-selftest` or the new `--ui-preview`; never `desk-e2e` or `deskprobe`. Do
not change `DeskCore`, `desk-e2e` or `deskprobe`. Stay with plain AppKit. Edit
only inside this project. No attribution lines in commits.

## Size

- Trapezoid about **340 pt wide at the top, 56 pt high**, bottom narrower by about
  16 pt each side, lower corners radius about 8.
- Same single row and order: `1 2 3 4 S ■`, up, down, height. Flat keys about
  22 x 32 with 13 pt thin lettering; raised keys about 38 x 36; digits about
  16 x 28; `cm`, direction mark, `⋯` and messages scaled to match and still
  legible (message text at least 8 pt, never clipped or overlapping `⋯`).
- Keep colours, raised and pressed states, glow, dimming, blink and all behaviour.
- Put the layout numbers in one place instead of scattered literals.

## Attached to the menu bar

- The top edge of the trapezoid touches the bottom of the menu bar: no gap, no top
  shadow, no top outline. The window has shadow margin only left, right and below.
- Vertical position: window top = `min(statusFrame.minY, screen.visibleFrame.maxY)`
  of the status item's screen. Horizontal: centred on the status item, clamped so
  the whole window stays on that screen. Put this in a pure function.
- Opening: the panel slides down out of the menu bar. The window stays at its final
  frame and the content view moves inside it from fully hidden above to rest, so
  nothing is ever drawn over the menu bar. Closing slides back up the same way.
  Keys keep working correctly, a hold still ends at the start of closing, and
  reopening during the closing animation must leave the panel visible.

## Checks

- `--ui-selftest` keeps every check. Add checks of the frame function (top flush
  with the menu bar, clamped at both screen edges, a second screen with a negative
  origin) and that reopening during close leaves the panel visible.
- New `DeskControl --ui-preview <seconds>`, handled before any Bluetooth object:
  real status item and real panel with fixed sample data and inert actions, open
  the panel, print the status item frame, the panel window frame, the trapezoid's
  top edge in screen coordinates and the screen's visibleFrame, exit after the
  given seconds (at most 30).
- Re-render the six screenshots and look at each one. Leave
  `docs/screenshots/swiftui-reference/` alone.
- `swift test` and `scripts/build-app.sh` pass.

Report commits, check output, preview output and anything untested.

## Addendum: no idle space (overrides the sizes above where they differ)

User feedback: the panel has lots of idle space; prune it.

- The panel's size is **derived from its content**, not fixed in advance. No
  flexible spacers. Expect roughly **310 pt or less wide and 48 pt high**.
- At most about 6 pt between the three groups, 4 pt between the up and down keys,
  6 pt above and below the raised keys, and 6 pt between the slanted edge and the
  nearest content, measured at that content's closest corner.
- `⋯` and `cm` share one narrow column at the right of the digits (`⋯` above,
  `cm` and the direction mark below), so neither adds width of its own.
- The digit area fits three digits (heights of 100 cm and up) with no more room
  than that. With two digits, centre them in it so the spare room is split evenly.
- Messages replace the dashes or sit under them inside the digit and unit area,
  wrapping to two lines if needed, at 8 pt or more, never clipped or overlapping
  `⋯`. Check the longest ones: `Desk reported an invalid height`,
  `Bluetooth permission denied` (as shown), `Move took longer than 30 seconds`.
  Add a seventh screenshot, `7-long-message.png`, and an eighth with height 112
  while moving, `8-three-digits.png`.
