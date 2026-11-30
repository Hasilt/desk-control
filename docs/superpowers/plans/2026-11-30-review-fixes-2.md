# Review fixes 1 to 7

**Constraints.** Never open Bluetooth: do not run the app without `--ui-selftest`
or `--render-screenshots`, and do not run `desk-e2e` or `deskprobe`. Do not
change `Sources/deskprobe`. No UI rewrite, no timer on/off optimisation, no other
refactoring. Edit only inside this project. No third-party dependencies. One
commit per numbered item, no attribution lines. For each item write the test
first and confirm it fails for the stated reason before fixing. `swift test` and
`scripts/build-app.sh` must pass at every commit.

## 1. A force-ended hold must not restart (safety)

`PanelModel.endHold` (also called on panel close) clears `pressedDirection`, so
the next `DragGesture.onChanged` calls `holdBegan` again while the mouse is down.
After a forced end, ignore that gesture until its `onEnded`. Also refuse
`holdBegan` while the panel is closed or closing (set on close, cleared on open),
and reset the ignore state on open so a lost `onEnded` cannot leave a key dead.
Extend `--ui-selftest`: press, force end, drag (`leftMouseDragged`) without
releasing gives no second `holdBegan`; release; press again works; with the panel
marked closed a press gives no `holdBegan`; reopening restores it.

## 2. No stale height after a link loss or error status (safety)

When the link is not ready, or a reading has status `other`, forget the live
reading (trusted reading and its time). The persisted last known height stays and
is shown as not live. `snapshot.movement` is nil unless a trusted reading is under
1 s old. Tests: preset pressed right after a `0x64` reading sends no up/down
until a new valid reading arrives; after link loss while moving and reconnect with
a silent desk there is no movement arrow and not live; the arrow clears after 1 s
without readings.

## 3. Reject implausible heights (safety)

`DeskProtocol.trustedHeightRange = 30...200` (cm). A height outside it is never
displayed as live, saved, persisted or used to steer; `PresetStore` ignores such
values on save and returns nil for them on load (slots and last known height).
With a normal status and an untrusted height: during a hold or preset move, abort
with `Desk reported an invalid height`; while waking, ignore it and keep waiting
until the deadline; while idle, forget the live reading. Test 0, 255, 29, 201,
30 and 200.

## 4. Monotonic time (safety)

Add `public enum MonotonicClock { public static func now() -> TimeInterval }` in
`DeskCore`, based on `mach_continuous_time` (it advances during sleep). Use it for
the controller in the app and in `desk-e2e`, and for every elapsed-time check in
`GuardedLink`, `desk-e2e` and `AppDelegate`; no movement timing may use `Date`.
Drive the app tick from a timer that a wall-clock change cannot delay (a
`DispatchSourceTimer` on the main queue is suitable). The sleep and terminate
handlers must still send all three stops: they may run on the main queue, where
pumping the run loop does not drain it, so have their wait loop call
`controller.tick()` itself. Test that the stop burst completes under repeated
manual ticks, and that the clock never decreases and advances.

## 5 and 6. Bluetooth reset and late callbacks

5: in `centralManagerDidUpdateState`, every non-powered-on state, including
resetting and unknown, must forget the current peripheral and characteristics, so
a later scan can pick the desk up again.
6: `didDisconnectPeripheral` and `didFailToConnect` do nothing unless the callback
is for the current peripheral, that peripheral is not already connecting or
connected again, and the central is powered on. They must never overwrite
`bluetoothOff` or `unauthorized`, or cancel a newer connection.
Move these decisions into a small pure type in `DeskCore` that
`BluetoothDeskLink` actually uses, and unit test it for both items.

## 7. Keep the error visible when the panel opens

`wake()` must not clear the message. Hold, preset, stop and save actions still do.
A link state change keeps its current behaviour. Update the existing test.
