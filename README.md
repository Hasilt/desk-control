# Desk Control

A small macOS menu bar app that drives a TiMOTION standing desk over Bluetooth,
styled after a desk keypad.

![The panel showing a live height of 84 cm](docs/screenshots/1-live.png)

> **Unofficial.** Not affiliated with or endorsed by TiMOTION. It moves real
> furniture with a motor. Read [Safety](#safety) first and use it at your own risk.

## Features

- Drops down from the menu bar; native AppKit, no third-party dependencies
- Hold to move up or down
- Four height presets stored on the Mac
- Live height readout, also shown in the menu bar
- Wakes an idle desk without moving it
- Stops sending movement commands on stalls, lost readings, wrong-way movement,
  unexpected desk status, disconnects and Mac sleep

## Screenshots

Rendered by the app from sample data.

| Moving up | Preset moving down |
|---|---|
| ![Moving up](docs/screenshots/2-moving-up.png) | ![Preset moving down](docs/screenshots/3-preset-down.png) |

| Saving a preset | Three-digit height |
|---|---|
| ![Save armed](docs/screenshots/4-save-armed.png) | ![Height of 112 cm while moving](docs/screenshots/8-three-digits.png) |

| Last known height | Bluetooth off | Problem message |
|---|---|---|
| ![Dimmed last known height](docs/screenshots/5-last-known.png) | ![Bluetooth off](docs/screenshots/6-bluetooth-off.png) | ![A long message on two lines](docs/screenshots/7-long-message.png) |

## Compatibility

| | |
|---|---|
| macOS | 14 or later |
| Build tools | Xcode or a Swift toolchain (5.10 or later) |
| Desk | TiMOTION with a Bluetooth dongle advertising a name that starts `stand UP-` |
| Protocol | The app's older 5-byte protocol ("protocol 1" in [the notes](docs/protocol.md)) only |

It has been developed against **one desk**. The vendor's phone app also supports a
newer protocol, which this app does not. The controller rules are covered by tests
against a fake desk, and the protocol by experiments on the real one. The finished
app has not yet had a full end-to-end check on hardware.

## Download

Get the DMG from the [releases page](https://github.com/Hasilt/desk-control/releases),
open it and drag DeskControl to Applications. It is a universal build for Apple silicon and Intel;
only Apple silicon has been tested.

The app is **not signed with an Apple Developer ID or notarized**, so macOS blocks
it the first time. Try to open it, then go to **System Settings > Privacy &
Security** and choose **Open Anyway**. If you would rather not do that, build it
from source.

## Build and run

```bash
git clone https://github.com/Hasilt/desk-control.git
cd desk-control
./scripts/build-app.sh
open build/DeskControl.app
```

The build is ad-hoc signed. macOS asks for Bluetooth access on first launch. Close
the phone app, or turn the phone's Bluetooth off, before connecting.

To look at the panel without connecting to anything (keys do nothing):

```bash
./build/DeskControl.app/Contents/MacOS/DeskControl --ui-preview 20
```

## Using it

Click the height in the menu bar.

| Key | Action |
|---|---|
| ▲ ▼ | Hold to move, release to stop |
| `1` to `4` | Move to a saved height (hover to see it) |
| `S`, then `1` to `4` | Save the current height |
| `■` | Stop; any other key also stops a preset move |
| `⋯` | Connection status and Quit |

Escape or a click outside closes the panel. A preset move continues after the panel
closes; a held move ends.

Presets are separate from the keypad's own memories. Heights are whole centimetres,
and presets land within about 1 cm.

## Safety

- Keep the space above and below the desk clear, including chairs, drawers, cables,
  children and pets. Stay able to reach the physical keypad.
- This is **not** a safety device or a child lock. Collision protection is whatever
  the desk itself provides.
- The app moves presets with up and down commands. It deliberately never sends the
  desk's "move to height" command: in testing, **a stop command did not cancel it**
  and the desk carried on to the target.
- If anything looks wrong, stop the desk at the keypad.

## Development

```bash
swift test
./build/DeskControl.app/Contents/MacOS/DeskControl --ui-selftest
./build/DeskControl.app/Contents/MacOS/DeskControl --render-screenshots docs/screenshots
./scripts/make-dmg.sh
```

| Path | Contents |
|---|---|
| `Sources/DeskCore` | Protocol, movement controller, presets, Bluetooth link |
| `Sources/DeskControl` | Menu bar app and panel |
| `Sources/desk-e2e` | Scripted run against a real desk |
| `Sources/deskprobe` | Protocol experiments |
| `docs/` | [Protocol notes](docs/protocol.md), design, plans and research |

> **Warning:** `swift run desk-e2e` **moves the real desk** between 83 and 93 cm and
> has never been run. Several `swift run deskprobe` subcommands also move it, with
> fixed assumptions about height and clearance. In `goto` and `interrupt`, Ctrl-C
> does **not** stop the desk.

## How the protocol was worked out

By reading the vendor's Android app and confirming behaviour on a real desk, for
interoperability. No vendor code or binaries are included here. The desk uses the
Nordic UART service with short checksummed frames; see
[docs/protocol.md](docs/protocol.md).

## License

[MIT](LICENSE)
