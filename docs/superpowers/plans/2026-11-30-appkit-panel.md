# AppKit panel: replace SwiftUI to cut memory

Measured with a fake desk: menu bar item alone 12 MB; current SwiftUI panel 23 MB
with an 82 MB peak; a rough AppKit panel 16 MB with no peak. Goal: the same app,
at or near 16 MB, with no large peak.

**Constraints.** Never open Bluetooth: run only `swift build`, `swift test`,
`scripts/build-app.sh`, `DeskControl --render-screenshots` and
`DeskControl --ui-selftest`; never `desk-e2e` or `deskprobe`. Do not change
`DeskCore`, `desk-e2e` or `deskprobe`. No third-party dependencies. Edit only
inside this project. No attribution lines in commits. macOS 14 or later.

## Requirements

- No `import SwiftUI` or `import Combine` anywhere in `Sources/DeskControl`, and
  `otool -L` on the app binary lists neither.
- The panel window, its views and fonts are created on first open, not at launch.
  Snapshot updates before that are only stored.
- Same look as `docs/screenshots/swiftui-reference/*.png`: same sizes (470 x 90
  panel, 15 pt shadow margin), trapezoid, colours, gradients, key layout, raised
  keys with pressed state and glow, seven-segment digits, `cm`, direction mark,
  messages, dimming, save highlight, double blink.
- Draw with plain `NSView` subclasses and `draw(_:)`. Redraw only the views whose
  content changed; a height reading must not redraw the whole panel.
- Same behaviour: `PanelController` monitors, drop animation, outside click and
  Escape closing, `wake()` on open, forced hold end on close and mouse-up, preset
  tooltips, `S` arm for 5 s, the `⋯` menu with link status and Quit.
- Flat keys act on mouse up inside the key. `S` is inert when it cannot save.
  Keys accept the first mouse click.
- Hold keys (safety): `mouseDown` begins exactly one hold; `mouseUp` ends it;
  dragging never begins or restarts one. A forced end (panel close, mouse-up
  monitor, view removed from its window) ends it and releases the key visually.
  The next `mouseDown` must always work, whatever order the forced end and the
  key's own `mouseUp` arrived in. No hold may begin while the panel is closed or
  closing.
- Accessibility: every key has the button role and a label (`Up`, `Down`,
  `Preset 1`, `Save`, `Stop`). Only flat keys support an accessibility press.
- `PanelModel` keeps the logic and notifies the views through a callback.

## Checks

- `--ui-selftest` sends real `NSEvent`s through the window and keeps every current
  check. Add: forced end *before* the key's `mouseUp`, three times in a row, each
  following press working; forced end *after* `mouseUp`; view removed mid-hold.
- `--render-screenshots` writes the same six files from the AppKit views, still
  before any Bluetooth object. Compare each with its reference image yourself and
  fix visible differences.
- `swift test` and `scripts/build-app.sh` pass.

Commit in sensible steps. Report commits, test summary, self-test output,
`otool -L` frameworks, remaining visual differences and untested behaviour.
