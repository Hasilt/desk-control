# App review fixes

Same Global Constraints as `2026-11-30-app-build.md`: never open Bluetooth.

1. **Hold keys.** `raisedKey` in `PanelView.swift` puts a zero-distance
   `DragGesture` on a `Button`; on macOS the button may swallow the press. First
   add `DeskControl --ui-selftest`, handled in `main.swift` before any Bluetooth
   object or app delegate exists: host `PanelView` (real, not the screenshot
   variant) with recording actions in an off-screen borderless window, send
   `leftMouseDown` / `leftMouseUp` `NSEvent`s through the window to the centre of
   each raised key and each flat key, pump the run loop, and print PASS/FAIL per
   key: raised keys must call `holdBegan(direction)` on down, before mouse up, and
   `holdEnded` after up; flat keys must call their action once. Exit non-zero on
   any FAIL. Run it against the current code and report that result. Then fix:
   do not wrap hold keys in `Button`. Also clear `pressedDirection` whenever the
   hold is ended by the mouse-up monitor or panel close, so a key cannot stay
   stuck. The self-test must also cover press, release, press again. If synthetic
   events cannot drive SwiftUI this way, say so plainly; do not fake a pass.
2. **Empty preset during a move.** `DeskController.goToPreset` returns early for
   an empty slot even while a preset move or wake is active. Any preset key must
   stop an active preset or waking activity first. Add a failing test, then fix.
3. **Reversal false abort.** Release up, press down at once: the desk coasts 1 cm
   up (tolerated in the first second), then moves down, and the wrong-way height
   check still compares with the original start height and aborts. While
   tolerating opposite movement in the grace period, move the baseline
   `startHeight` to the latest reading. Add a failing test (up coast 90 to 91,
   then down 91, 90, beyond 1 s) and a test that real wrong-way movement still
   aborts; then fix.

One commit per item. `swift test` must pass and `scripts/build-app.sh` succeed.
Re-render the screenshots if the panel changed. Report results and end with a
line made of the words PLAN and DONE joined by a hyphen.
