# Desk Control

A Mac menu bar app for a TiMOTION standing desk that advertises as `stand UP-`.

## Build and open

```bash
./scripts/build-app.sh
open build/DeskControl.app
```

macOS asks for Bluetooth access on first launch. Close the phone app (or turn the
phone's Bluetooth off) first.

## Using it

Click the height in the menu bar.

| Key | Action |
|---|---|
| up, down | Hold to move |
| `1` to `4` | Move to a saved height |
| `S`, then `1` to `4` | Save the current height |
| `■` | Stop |
| `⋯` | Connection status and Quit |

Presets are stored on the Mac, separate from the keypad's own memories.

## Safety

- Keep the space above and below the desk clear. Be able to reach the keypad.
- The app drives presets with up and down commands. It never uses the desk's
  "move to height" command, which "stop" cannot cancel.
- It is not a child lock or a safety device.

## Development

```bash
swift test
./build/DeskControl.app/Contents/MacOS/DeskControl --ui-selftest
```

`swift run desk-e2e` **moves the real desk** between 83 and 93 cm through a fixed
script. It has not been run yet.

`swift run deskprobe` holds the protocol experiments. Several subcommands move the
desk, and in `goto` and `interrupt`, Ctrl-C does not stop it.

Protocol notes: `docs/protocol.md`. Design: `docs/superpowers/specs/`.
