# Desk Control: design

A Mac menu bar app that adjusts a TiMOTION standing desk over Bluetooth.

## Scope

In version 1: connection status, current height, hold-to-move up and down,
Sit and Stand presets, Stop.

Not in version 1: sit/stand reminders, global keyboard shortcuts, a command-line
interface for users, Shortcuts actions. The control code must not block adding
these later.

## Known and unknown

- The phone app is "Stand Up Please" on Android. TiMOTION lists the TWD1
  Bluetooth dongle as working with it. The dongle model on this desk is not yet
  confirmed.
- No public description of the Bluetooth protocol was found in an initial search.
- Xcode 27, Swift 6.4 and `adb` are installed. `jadx` is not.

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

Native Swift: SwiftUI `MenuBarExtra` and CoreBluetooth.

| Unit | Job | Depends on |
|---|---|---|
| `DeskProtocol` | Encode commands to bytes, decode bytes to height | Nothing |
| `DeskConnection` | Find, connect, reconnect, send, receive | CoreBluetooth |
| `DeskController` | Hold-to-move, go-to-preset, stop | The two above |
| Menu bar UI | Height, status, buttons | `DeskController` only |

`DeskController` talks to the connection through an interface so tests can use a
fake desk.

## Interface

The menu bar icon opens a panel with:

- connection status and current height
- Up and Down buttons that move the desk while held
- Sit and Stand preset buttons, each with "save current height"
- a Stop button while the desk is moving

The icon shows when the desk is moving.

## Presets

Stored on the Mac. Presets stored on the desk, if any, are never overwritten.

## Movement safety

The app stops sending movement commands (and sends stop, if the protocol has one
and the link is up) when:

- a held button is released, or the panel closes during hold-to-move
- Stop is pressed
- the Bluetooth link drops
- the height stops changing during a move (threshold set from step 0 timings)
- the Mac goes to sleep or the app quits
- any single move exceeds 30 seconds

A preset move continues if the panel closes. A stalled move is never retried.
Collision protection is the desk's own.

## Errors

The panel names the problem (Bluetooth off, permission denied, desk not found,
disconnected) and disables movement until it is resolved. Reconnection is
automatic.

The dongle may allow only one connection, so the phone app may need to be closed.
Step 0 checks this.

## Testing

- `DeskProtocol`: unit tests against bytes taken from the app or the desk.
- `DeskController`: tests against a fake desk covering every automatic stop.
- Real desk, with the user watching: short nudges first, then release, Stop,
  dropped connection and both presets.
