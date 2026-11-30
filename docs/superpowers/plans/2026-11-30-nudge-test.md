# Nudge test: task spec

Add `deskprobe nudge <name-substring>`: the first command that moves the desk.
It sends one "up" frame, waits 2.5 seconds, sends "stop" three times, and logs what
the desk reports. Protocol facts are in `docs/protocol.md`.

## Files

- Create `Sources/deskprobe/Nudge.swift`: all nudge logic.
- Modify `Sources/deskprobe/main.swift`: argument handling and usage text; change
  the "Read-only by design" comment to say `Probe` never writes. Do not change
  `Probe` behaviour.
- Modify `Sources/deskprobe/Info.plist`: usage string becomes
  `Reads from and controls your standing desk.`

## The only bytes that may ever be written

    up    D9 FF 01 00 59
    stop  D9 FF 00 00 58

Define them once as constants. No other write, and no other command (never reset,
never move-to-height). `writeValue` appears in exactly one place, using
`.withoutResponse`.

## Behaviour, in order

1. If standard input is not a terminal (`isatty(STDIN_FILENO) == 0`), print that
   the command must be run in an interactive terminal and exit 2, before touching
   Bluetooth.
2. Connect to the first peripheral whose name contains the substring
   (case-insensitive). Use service `6E400001-B5A3-F393-E0A9-E50E24DCCA9E`, write
   characteristic `6E400002-...`, notify characteristic `6E400003-...`. Subscribe.
3. A valid frame is 5 bytes, byte 0 `0x99`, and byte 4 equal to the sum of bytes
   0-3 masked with `0x7F`. Ignore anything else. Height is byte 3 (cm). Status is
   byte 1: `0x40` stopped, `0x41` down, `0x42` up.
4. Log each change of status or height, and the time of every valid frame, as
   `+<milliseconds since start> ms  status=.. height=.. cm`. Before the prompt,
   log changes only.
5. If not ready within 30 s of launch, exit 1 without writing and report whether
   it connected, found the write characteristic, subscribed, and how many valid
   frames arrived.
6. Ready means a writable characteristic and a latest status of `0x40`; wait for
   that. Then print:
   `Clear the area and stand at the keypad. Press Enter to send ONE up command (stop follows after 2.5 s), Ctrl-C to abort.`
   Read the line off the main thread so Bluetooth keeps running. End of input, or
   no Enter within 60 s, exits 1 without writing.
7. After Enter, require that the latest valid frame is under 1 s old and still
   `0x40`, otherwise exit 1 without writing.
8. Send `up` once. 2.5 s later (raised from 1.0 s for the second test) send `stop` three times, 100 ms apart. Never send
   `up` a second time. Log the time of every write.
9. Log for 3 more seconds. Then print a summary: starting height, final height,
   statuses seen after `up`, number of frames and mean interval between frames,
   and when `0x42` first appeared and `0x40` returned (or "not seen"). Cancel the
   connection and exit 0.

## Safety

- SIGINT, SIGTERM and SIGHUP: if `up` has been sent, send `stop` three times
  100 ms apart, then exit 130. Otherwise exit 130 without writing. Use
  `DispatchSource.makeSignalSource` after `signal(sig, SIG_IGN)`.
- Disconnect or Bluetooth state change after `up` was sent: print
  `LINK LOST. If the desk is moving, stop it at the keypad.` and exit 1.
- Every exit after `up` was sent, other than a lost link, goes through the stop
  frames first. Leave at least 200 ms after the last write before exiting.

## Limits for the implementer

- Never run `deskprobe nudge`, `deskprobe scan` or `deskprobe inspect`. Verify with
  `swift build`, `grep -n writeValue Sources/deskprobe/*.swift` (one hit), and
  running the binary with no arguments (usage, exit 2). You may also run
  `deskprobe nudge x </dev/null`, which must exit 2 at step 1; only do this after
  confirming by reading the code that step 1 precedes any Bluetooth object.
- Edit files only inside this project. No brew, no installs, no killing processes.
- Commit as `feat: add single nudge movement test`, no attribution lines.

## Wake test (`deskprobe wake <name-substring>`)

Checks whether Bluetooth alone can wake an idle desk. Same bytes and safety rules.

- Ready means subscribed with a writable characteristic; no reading is needed.
- Wait 30 s with the keypad untouched, report the age of the last reading, prompt.
- If a reading under 1 s old is not `0x40`, send nothing.
- Send `up` every 100 ms, at most 20 times and for under 2 s, then `stop` three
  times. Any status other than `0x40` or `0x42` ends the test through the stop
  frames.

## Go-to test (`deskprobe goto <name-substring>`)

Checks whether stop alone wakes the desk, and how the move-to-height command
behaves. First downward movement. Add it as a third `Nudge.Mode`; do not change
how `nudge` and `wake` behave.

Allowed frames: `up` (existing modes only), `stop`, and in this mode only
move-to-height `D9 FF 04 <cm> <(0xD9 + 0xFF + 0x04 + cm) & 0x7F>`, built by one
function. `writeValue` still appears exactly once.

1. Same interactive-terminal check. Ready means subscribed with a writable
   characteristic. Wait 30 s, report the age of the last reading, flush typed
   input, prompt:
   `Check UNDER the desk and stand at the keypad. Press Enter to send stop, then move 5 cm DOWN, Ctrl-C to abort.`
2. On Enter send `stop` three times, 100 ms apart. Then wait 2 s. Print whether
   a reading arrived after the first of these stops and how long it took.
3. Require a reading under 1 s old with status `0x40` and height from 65 to 120 cm
   inclusive, otherwise exit 1 without sending a move. Target is that height
   minus 5.
4. Send move-to-height for the target every 100 ms. Stop sending after 80 sends or
   8 s, whichever comes first.
5. End the move early, sending `stop` three times, if any of these happens:
   - status is not `0x40` or `0x41` (includes moving up)
   - height is above start + 1
   - height is below target - 2
   - after `0x41` has been seen, no valid reading for 0.5 s (check on each send tick)
   - `0x41` not seen within 3 s of the first move frame
6. Success: after `0x41` has been seen, 10 consecutive readings with `0x40` while
   move frames are still being sent. The desk stopped by itself. Then send `stop`
   three times.
7. Log every reading and write from the first stop onward. Log 3 s more, then
   print: whether stop alone woke the desk, start, target, final height, error
   (final - target), the reason the move ended (reached, which abort rule, or
   limit), and time from first move frame to `0x41` and to the final `0x40`.
8. All existing Safety rules apply to any movement frame: signals and every exit
   after a move frame go through the stop frames; a lost link prints LINK LOST.
   The existing `upSent` flag (rename to `moveSent`) covers move frames. A signal
   during step 2 may exit without further writes.

## Interrupt test (`deskprobe interrupt <name-substring> silent|stop`)

Does a move-to-height move end promptly when cut off? Add as another
`Nudge.Mode`; do not change how `nudge`, `wake` and `goto` behave. Allowed
frames: `stop` and move-to-height (reuse the existing builder). `writeValue`
still appears exactly once.

1. Same interactive-terminal check. Any other second argument prints usage and
   exits 2. Ready means subscribed with a writable characteristic; no idle wait.
2. Flush typed input, prompt `Stand at the keypad. Press Enter to wake the desk
   (no movement).` On Enter send `stop` three times, 100 ms apart, wait 2 s.
3. Require a reading under 1 s old, status `0x40`, height 70 to 110 cm inclusive,
   otherwise exit 1 without a move. If height is below 90 the target is height + 10
   (UP), else height - 10 (DOWN).
4. Flush typed input again and prompt, stating mode, direction, start and target,
   and to check ABOVE for UP or UNDERNEATH for DOWN: Press Enter to move, Ctrl-C
   to abort. End of input or no Enter within 60 s exits 1 without a move. After
   Enter, send `stop` once, wait 0.5 s, and require again a reading under 1 s old,
   status `0x40`, same height, otherwise exit 1 without a move.
5. Send move-to-height every 100 ms for 1.5 s from the first move frame, at most
   15 sends. Then interrupt:
   - `silent`: write nothing.
   - `stop`: send `stop` three times, 100 ms apart.
   If the moving status for the chosen direction (`0x42` up, `0x41` down) was never
   seen by then, send `stop` three times in either mode and report that.
6. Observe for 8 s after the interruption.
7. At any time from the first move frame to the end of observation, send `stop`
   three times immediately and report the reason if: status is neither `0x40` nor
   the chosen direction's moving status; height goes more than 1 cm the wrong way
   from start; height passes the target by more than 2 cm; or, while sending move
   frames and after movement was seen, no reading arrives for 0.5 s. After such an
   abort send no more move frames.
8. All existing Safety rules apply: signals and every exit after a move frame go
   through the stop frames; a lost link prints LINK LOST. In `silent` mode the
   only stop frames during observation are abort or exit ones.
9. Log every reading and write from the first prompt's Enter onward. Before the
   final exit stops, print: mode, direction, start, target, height at the last
   move frame, final height, travel after the last move frame, time from the last
   move frame to the first `0x40` after it (or "not seen"), abort reason if any,
   and `Result: stopped short of target`, `Result: reached the target` (final
   within 1 cm of target), or `Result: inconclusive`. "Stopped short" requires
   latest status `0x40`, movement seen, no abort, and 3 cm or more remaining.
