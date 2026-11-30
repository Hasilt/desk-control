# Desk Control: design

A Mac menu bar app that adjusts a TiMOTION standing desk over Bluetooth.

## Scope

In version 1: connection status, current height, hold-to-move up and down,
four height presets, Stop.

Not in version 1: sit/stand reminders, global keyboard shortcuts, a command-line
interface for users, Shortcuts actions. The control code must not block adding
these later.

## Desk behaviour (from step 0, details in `docs/protocol.md`)

- Advertises as `stand UP- XXXX`; uses protocol 1 over Nordic UART.
- An idle desk sends nothing. A stop frame wakes it without moving it.
- While awake it reports status and height (whole cm) about every 100 ms.
- A single up command moves it briefly, then it stops by itself (about 1.35 s).
- Move-to-height stops at the target by itself when commands keep arriving. A
  stop frame does not cancel it; silence halts it after about 1.3 s. Not used.
- After a stop frame during an up move it travels about 2 cm more (about 0.6 s).

## Step 0: protocol discovery (gate)

1. Copy the Stand Up Please APK from the phone with `adb`.
2. Decompile it and record in `docs/protocol.md`: how the desk is identified,
   service and characteristic UUIDs, any handshake, command bytes, height format,
   and whether one command moves the desk until stopped or must be repeated.
3. Confirm with a small Swift command-line scanner: connect, read the height,
   nudge the desk up and down with the user watching. Before the first nudge, the
   user is at the desk's keypad and knows how to stop it there.

If the code cannot be read (for example, heavy obfuscation), capture the phone's
Bluetooth traffic while pressing buttons and decode that.

No UI work starts until step 3 succeeds. Return to this design before writing
movement code if either is true:

- one command keeps the desk moving until a stop command arrives
- the desk does not report its height

## Structure

Native Swift: an `NSStatusItem` that drops down a custom borderless `NSPanel`
with SwiftUI content, and CoreBluetooth. (`MenuBarExtra`'s window cannot give the
slanted shape or the drop animation.)

| Unit | Job | Depends on |
|---|---|---|
| `DeskProtocol` | Encode commands to bytes, decode bytes to height | Nothing |
| `DeskConnection` | Find, connect, reconnect, send, receive | CoreBluetooth |
| `DeskController` | Hold-to-move, go-to-preset, stop | The two above |
| Menu bar UI | Height, status, buttons | `DeskController` only |

`DeskController` talks to the connection through an interface so tests can use a
fake desk.

## Interface

A glossy black panel styled after a desk keypad, with no brand name. It slides
down from the menu bar icon, wider at the top than the bottom with slanted sides,
about 440 x 80 points (to be tuned on screen). Everything is on one row:

```
▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔  menu bar
╲                                                                 ⋯    ╱
 ╲                                ╭─────╮ ╭─────╮     _               ╱
  ╲     1 │ 2 │ 3 │ 4 │ S │ ■     │  ▲  │ │  ▼  │    |_| |_|         ╱
   ╲                              ╰─────╯ ╰─────╯    |_|   | cm     ╱
    ╲                              ▀▀▀▀▀   ▀▀▀▀▀                   ╱
     ╲____________________________________________________________╱
```

| Key | Action |
|---|---|
| `1` to `4` | Move to that saved height; hover shows it. An empty preset does nothing |
| `S`, then `1` to `4` | Save the current height there; the display blinks. `S` cancels after 5 s. Disabled without a current reading |
| `■` | Stop. Dim when idle, lit while moving. Any other key also stops a preset move |
| up, down | Hold to move, release to stop |
| `⋯` | Connection status and Quit |

Up and down are the only raised keys: lighter than the panel, with a top
highlight and shadow. A held key sinks and glows. Other keys are flat thin white
lettering separated by thin dividers.

Height is shown in large white segmented digits, whole centimetres. Opening the
panel sends stop to wake the desk. Display states: dashes while waking with no
known height, dimmed last known height until the desk answers, live height with a
direction mark while moving, dashes with a short message for a problem.

The menu bar icon shows the height and indicates when the desk is moving.

## Presets

Four, stored on the Mac in whole cm. The keypad's own memories are separate: no
way to read or recall them was found in this desk's protocol, and saving in one
does not update the other.

**The Mac drives preset moves with up and down commands** (chosen 2026-11-30).
The desk's move-to-height command is never sent: a stop frame does not cancel it,
and the desk carries on to the target.

A preset move repeats up or down every 100 ms. When the height comes within the
"stop lead" of the target, it stops sending and sends stop three times. The lead
is set per direction from real-desk tests, to allow for coasting. Expected
accuracy is about 1 cm. There is no automatic correction move. A target within
1 cm of the current height does not move the desk.

Hold-to-move repeats up or down every 100 ms and sends stop three times on
release.

## Movement safety

The app stops sending movement commands (and sends stop, if the protocol has one
and the link is up) when:

- a held button is released, or the panel closes during hold-to-move
- Stop is pressed
- the Bluetooth link drops
- the desk does not start moving within 3 seconds of the first command
- the height does not change for 1.5 seconds while the desk reports moving
- no reading arrives for 0.5 seconds during a move
- the desk reports any status other than stopped, up or down, or moves against
  the requested direction
- the Mac goes to sleep or the app quits
- any single move exceeds 30 seconds

A preset move continues if the panel closes. A stalled move is never retried.
Collision protection is the desk's own.

## Errors

The panel's display area names the problem (Bluetooth off, permission denied, desk not found,
disconnected) and disables movement until it is resolved. Reconnection is
automatic.

The dongle may allow only one connection, so the phone app may need to be closed.
Step 0 checks this.

## Testing

- `DeskProtocol`: unit tests against bytes taken from the app or the desk.
- `DeskController`: tests against a fake desk covering every automatic stop.
- Real desk, with the user watching: short nudges first, then release, Stop,
  dropped connection and presets.
- Unattended real-desk runs (authorised by the user on 2026-11-30) use only up,
  down and stop, target 83 to 93 cm, abort outside 82 to 94 cm, and end entirely
  on the first unexpected reading or movement.
