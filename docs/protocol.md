# Desk Bluetooth protocol

Findings from the Stand Up Please APK, version 0.23 (`com.timotion.standuppls`),
decompiled with jadx 1.5.7. This document describes two protocols the app
supports. This desk uses protocol 1 (see "Observed on the desk").

File references are relative to `research/decompiled/sources/`.

## Device identification

- **Confirmed in code:** the app scans for BLE devices whose advertised name
  starts with `stand UP-`, ignoring devices with no name or RSSI at or below
  -90 dBm. Scans run for 6 seconds. (`com/timotion/standuppls/model/BleScan.java:20,33,54`;
  name prefix at `com/timotion/standuppls/Config.java:11`)
- **Confirmed in code:** the app does not filter on service UUID in the scan;
  it connects to a chosen address and then looks for its service.
  (`com/timotion/standuppls/view/BtDeviceListActivity.java:172-184`)
- **Inferred:** the desk or its Bluetooth dongle advertises as `stand UP-`
  followed by a suffix, probably a serial number. The exact advertised name is
  not in the app and must be read from the scanner.

## Services and characteristics

- **Confirmed in code:** the app uses the Nordic UART Service UUIDs:

  | Role | UUID | App constant |
  |---|---|---|
  | Service | `6e400001-b5a3-f393-e0a9-e50e24dcca9e` | `RX_SERVICE` |
  | Write characteristic | `6e400002-b5a3-f393-e0a9-e50e24dcca9e` | `RX_CHARACTERISTIC` |
  | Notify/read characteristic | `6e400003-b5a3-f393-e0a9-e50e24dcca9e` | `TX_CHARACTERISTIC` |
  | Client characteristic configuration | `00002902-0000-1000-8000-00805f9b34fb` | `CLIENT_CHARACTERISTIC` |

  (`com/timotion/standuppls/service/GattAttributes.java:5-8`)
- **Confirmed in code:** the app finds the service by UUID, then finds the two
  characteristics by UUID. It enables notifications on the TX characteristic,
  writes the CCCD descriptor after a one-second delay, and also performs one
  read of TX. (`com/timotion/standuppls/view/receiver/GattUpdateReceiver.java:85-107`;
  `com/timotion/standuppls/service/BleService.java:270-293`)
- **Inferred:** RX accepts writes and TX supports notify/read, as their names and
  the calls imply. The actual GATT properties have not been read from the desk
  yet and must be confirmed by the scanner.

## Connection and handshake

1. **Confirmed in code:** scan, connect directly with `connectGatt` (no explicit
   pairing or bonding step), then discover services on connection.
   (`com/timotion/standuppls/service/BleService.java:194-215`)
2. **Confirmed in code:** subscribe to TX notifications as above.
3. **Confirmed in code:** the app sends a fixed 8-byte start/query frame,
   `DD 01 00 00 00 00 00 00`, as soon as its screen connects to the BLE service.
   (`com/timotion/standuppls/Config.java:70`;
   `com/timotion/standuppls/view/OperatingActivity.java:681-686`, and the same
   call in `LimitPositionActivity.java:226-232`, `SettingsActivity.java:386`,
   `SensitivityActivity.java:131`, `ErrorDialogActivity.java:91`)
4. **Confirmed in code:** if no valid frame has arrived after service discovery,
   it resends that start frame three times, 100 ms apart, about 1.5-1.7 seconds
   after discovery. It treats the connection as failed if no valid frame arrives
   within 8 seconds. (`com/timotion/standuppls/view/receiver/GattUpdateReceiver.java:25,165-217`)
5. **Confirmed in code:** the first valid frame identifies the protocol:
   - reply starting `9D` with length 11, 14 or 19 and type byte 0, 1 or 2 →
     protocol 2;
   - reply starting `99` with length 5 and a valid checksum → protocol 1 (the app
     labels this protocol type `-10`).

   (`com/timotion/standuppls/view/receiver/GattUpdateReceiver.java:126-162`;
   `com/timotion/standuppls/Config.java:58-66`)
6. **Confirmed in code:** the app blocks all writes after the desk reports
   certain error states (for protocol 2 these include collision, touch,
   overheating and motor over-current flags in a status-1 frame). The block is
   cleared by a protocol-2 status-2 frame, or by a protocol-1 reply whose two
   lowest status bits are clear. It is an error lock, not per-command flow
   control. Despite its name, `isResetRequired` returns false in the cases that
   set the lock.
   (`com/timotion/standuppls/service/BleService.java:120-142,254-263,311-346`)

**Unknown:** whether the start frame is required before the desk will answer, or
whether it merely wakes the dongle. It is sent unconditionally by the app.

## Commands

Byte values are unsigned hex. Both protocols use big-endian byte order for
multi-byte values.

### Protocol 2 (TX header `DD`, RX header `9D`)

- **Confirmed in code:** outgoing frames are always 8 bytes:

  | Byte | Meaning |
  |---|---|
  | 0 | `DD` |
  | 1 | `00` |
  | 2 | flags plus command nibble, see below |
  | 3 | memory slot: `00` none, `01` M1, `02` M2 |
  | 4-5 | target height for a memory move, big-endian |
  | 6 | touch sensitivity value |
  | 7 | checksum |

  (`com/timotion/standuppls/viewmodel/P2ControlViewModel.java:111-136,139-144`)

- **Confirmed in code:** byte 2 is a bit field. The low nibble carries the
  command; the high bits echo device settings read from the desk:

  | Bits | Meaning |
  |---|---|
  | `0x01` | move up |
  | `0x02` | move down |
  | `0x03` | reset |
  | `0x10` | upper limit is set |
  | `0x20` | lower limit is set |
  | `0x40` | memory auto-movement is enabled |
  | `0x80` | stop automatic memory movement (protocol version 1 only) |

  (`com/timotion/standuppls/viewmodel/P2ControlViewModel.java:111-136,164-168,196-206,485-489`;
  bit meanings from the reply parser at
  `com/timotion/standuppls/protocol2/SyncDeviceInfo.java:46-74`)

- **Confirmed in code:** checksum is the sum of bytes 2 through 6, masked to
  7 bits. (`com/timotion/standuppls/protocol2/Util.java:12-18`)

  Worked example, move to M1 at 950 mm with upper and lower limits set and
  sensitivity 0:

  ```
  flags/command = 0x10 + 0x20 = 0x30   (memory move, no up/down nibble)
  bytes 2..6    = 30 01 03 B6 00
  sum           = 0x30 + 0x01 + 0x03 + 0xB6 + 0x00 = 0xEA = 234
  234 & 0x7F    = 0x6A
  full frame    = DD 00 30 01 03 B6 00 6A
  ```

- **Confirmed in code:** with no limits set, sensitivity 0 and no active memory
  command, the common frames are:

  | Action | Bytes |
  |---|---|
  | Stop / idle | `DD 00 00 00 00 00 00 00` |
  | Move up | `DD 00 01 00 00 00 00 01` |
  | Move down | `DD 00 02 00 00 00 00 02` |
  | Reset | `DD 00 03 00 00 00 00 03` |

  In practice bytes 2 and 6 are replaced with the flags and sensitivity last
  reported by the desk, and byte 7 is recomputed.

- **Confirmed in code:** a memory move sets byte 3 to `01` (M1) or `02` (M2) and
  puts the target height in bytes 4-5. For protocol version 0 the app writes two
  7-bit values (`height >> 7`, `height & 0x7F`); otherwise it writes a normal
  16-bit big-endian value. (`com/timotion/standuppls/viewmodel/P2ControlViewModel.java:208-234`)

### Protocol 1 (TX header `D9`, RX header `99`)

- **Confirmed in code:** outgoing frames are 5 bytes: `D9 FF command parameter checksum`.
  (`com/timotion/standuppls/viewmodel/P1ControlViewModel.java:73-80`)

  | Byte | Meaning |
  |---|---|
  | 0 | `D9` |
  | 1 | `FF` |
  | 2 | command: `00` stop, `01` up, `02` down, `03` reset, `04` move to memory |
  | 3 | parameter; height in centimetres for command `04` |
  | 4 | checksum |

- **Confirmed in code:** checksum is the sum of bytes 0 through 3, masked to
  7 bits (`& 0x7F`; the code uses `WorkQueueKt.MASK`, which is 127).
  (`com/timotion/standuppls/protocol1/Util.java:9-11`;
  `kotlinx/coroutines/scheduling/WorkQueueKt.java:11`)

  Worked example, stop: `0xD9 + 0xFF + 0x00 + 0x00 = 0x1D8`, and
  `0x1D8 & 0x7F = 0x58`.

  Exact frames with no parameter:

  | Action | Bytes |
  |---|---|
  | Stop | `D9 FF 00 00 58` |
  | Move up | `D9 FF 01 00 59` |
  | Move down | `D9 FF 02 00 5A` |
  | Reset | `D9 FF 03 00 5B` |

- **Confirmed in code:** protocol 1's two memory buttons use the same command
  `04` and the same target-height encoding (`height / 10`). Nothing in the frame
  distinguishes M1 from M2. (`com/timotion/standuppls/viewmodel/P1ControlViewModel.java:128-144`)
- **Unknown:** how protocol 1 selects one of two memories, or whether this desk
  firmware has only one memory under protocol 1.

## Height format

- **Confirmed in code:** protocol 2 reports the current height in status-1
  frames at bytes 6-7. It is parsed as a 16-bit big-endian value in millimetres.
  For protocol version 0, each byte contributes only its low 7 bits
  (`((b1 & 0x7F) << 7) | (b2 & 0x7F)`); for other versions it is a plain
  16-bit value. (`com/timotion/standuppls/protocol2/Protocol2Rx.java:72-85`;
  `com/timotion/standuppls/protocol2/DeviceStatus1.java:25-31`;
  `com/timotion/standuppls/util/HexConvert.java:57-73`)
- **Confirmed in code:** the app displays centimetres as `height / 10` and
  inches by converting millimetres to inches, rounded down to one decimal.
  (`com/timotion/standuppls/view/OperatingActivity.java:611-623`)
- **Confirmed in code:** the app's fallback limits are 550 mm and 1400 mm, and
  it clamps protocol-2 desk limits to those values.
  (`com/timotion/standuppls/Config.java:8-9`;
  `com/timotion/standuppls/view/OperatingActivity.java:182-208`)
- **Confirmed in code:** protocol 1 reports height at byte 3 of the 5-byte reply,
  in centimetres; the app multiplies by 10 to get millimetres and ignores the
  value 2550 mm. (`com/timotion/standuppls/view/OperatingActivity.java:765-777`)
- **Confirmed in code:** a protocol-2 status-1 frame is
  `9D 01 flags1 flags2 flags3 battery heightHi heightLo error ... checksum`
  (14 bytes, checksum at byte 13). A status-2 frame (19 bytes) carries lower
  limit, upper limit and four memory heights at bytes 6-17.
  (`com/timotion/standuppls/protocol2/Protocol2Rx.java:72-105`)
- **Confirmed in code:** protocol-2 replies use the same 7-bit checksum rule as
  its commands: sum of bytes 2 through the byte before the checksum, masked to
  7 bits. (`com/timotion/standuppls/protocol2/Util.java:8-18`)
- **Confirmed in code:** protocol 1 reply layout is
  `99 status flags heightCm checksum`, with the checksum equal to the sum of
  bytes 0-3 masked to 7 bits. (`com/timotion/standuppls/protocol1/Util.java:13-31`;
  `com/timotion/standuppls/view/OperatingActivity.java:768`)
- **Unknown:** the exact meaning of protocol 1's status and flag bytes. The app
  checks for `0x41` and `0x42` as "motor moving" and treats `0x40` as stopped,
  and uses individual bits for reset and error states, but the full bit map is
  not documented in code.
  (`com/timotion/standuppls/view/receiver/GattUpdateReceiver.java:157-161`;
  `com/timotion/standuppls/viewmodel/P1ControlViewModel.java:161-169`;
  `com/timotion/standuppls/model/ErrorControl.java:35-68`)

## Movement model

- **Confirmed in code:** while the Up button is held, the app sends a move-up
  command every 100 ms. Down behaves the same. Sending stops on touch-up.
  (`com/timotion/standuppls/view/OperatingActivity.java:238-300,365-409`)
- **Confirmed in code:** releasing the button triggers three stop frames, 100 ms
  apart, in both protocols.
  (`com/timotion/standuppls/viewmodel/P2ControlViewModel.java:176-194`;
  `com/timotion/standuppls/viewmodel/P1ControlViewModel.java:94-112`;
  `com/timotion/standuppls/view/OperatingActivity.java:379-382,402-407`)
- **Confirmed in code:** there is an explicit stop command: command nibble `0`
  under protocol 2, command `00` under protocol 1.
- **Confirmed in code:** memory moves are also repeated every 100 ms. The app
  watches the desk's motor-moving flags and sends stop when the target is
  reached or movement stops.
  (`com/timotion/standuppls/viewmodel/P2ControlViewModel.java:236-274,313-410`;
  `com/timotion/standuppls/viewmodel/P1ControlViewModel.java:146-184,223-298`)
- **Inferred:** each movement frame acts like a momentary button press, so the
  desk is expected to keep moving only while frames keep arriving. The app never
  relies on a single frame continuing the move.
- **Unknown:** whether the desk stops by itself when frames stop arriving or
  only on an explicit stop frame. This cannot be answered from code alone; the
  first movement test must check it, and the app must always send stop.

## Presets

- **Confirmed in code:** the phone stores M1 and M2 heights locally in app
  preferences. Saving a preset only writes the local preference; no frame is
  sent to the desk.
  (`com/timotion/standuppls/view/OperatingActivity.java:505-521`;
  `com/timotion/standuppls/util/SettingPrefs.java:89-102`)
- **Confirmed in code:** moving to a preset sends the local height to the desk as
  a memory-move command, not by asking the desk to recall its own stored memory.
  (`com/timotion/standuppls/viewmodel/P2ControlViewModel.java:208-234,300-307`;
  `com/timotion/standuppls/viewmodel/P1ControlViewModel.java:128-144,210-217`)
- **Confirmed in code:** protocol 2 can report four desk-stored memory heights in
  status-2 frames. The app reads them but does not write them, and the UI only
  exposes M1 and M2.
  (`com/timotion/standuppls/protocol2/DeviceStatus2.java:41-75`;
  `com/timotion/standuppls/protocol2/Protocol2Rx.java:87-105`)
- **Unknown:** whether this desk has memories stored on the desk itself, and what
  they contain. The design says the Mac app must never overwrite them.

## Connection limits

- **Confirmed in code:** the app keeps one GATT connection at a time. Before
  connecting again it closes the previous GATT object.
  (`com/timotion/standuppls/service/BleService.java:194-216`)
- **Confirmed in code:** on a disconnect it tries to reconnect up to three times
  when the GATT status is 133. Other failures are reported to the UI.
  (`com/timotion/standuppls/service/BleService.java:53-75`)
- **Confirmed in code:** an explicit disconnect removes the Android bond before
  disconnecting. (`com/timotion/standuppls/service/BleService.java:218-234`)
- **Unknown:** whether the dongle refuses a second concurrent connection. Nothing
  in the app enforces or documents this; it must be tested with the scanner while
  the phone app is open and closed.
- **Unknown:** whether the dongle requires bonding. The app connects without an
  explicit bond request, so bonding is probably not required, but this is
  inferred rather than confirmed.

## Observed on the desk

From `deskprobe scan` and `deskprobe inspect` on 2026-11-30, with the desk moved
from its keypad and no characteristic writes sent. These override anything
inferred above.

- Advertised name: `stand UP- XXXX`. No service UUIDs in the advertisement.
- Service `6E400001`: `6E400003` is notify only (no read); `6E400002` is write
  and write-without-response.
- **Protocol 1.** Every frame is `99 status 01 heightCm checksum`.
- Height frames arrive after subscribing, with no start frame, and continue while
  the desk is idle.
- Status `40` = stopped, `41` = moving down, `42` = moving up (matched against
  the direction of height change). The app's start frame was not needed.
- Heights seen: `47` to `4F` (71 to 79 cm), in 1 cm steps. Status shows movement
  before the height value changes.
- The third byte was always `01`; its meaning is unknown.
- A keypad memory key was also pressed during the capture. Only statuses `40`,
  `41` and `42` appeared, so no separate status for a memory move was seen. The
  capture has no timestamps or key log, so its frames are not identified.
- All observed checksums are consistent with the 7-bit rule. They do not tell it
  apart from an 8-bit sum, because no observed sum had bit 7 set.

### First movement test (2026-11-30)

One up frame `D9 FF 01 00 59`, written without response, then three stop frames
from 1.0 s later.

- The desk accepted the command with no start frame and moved from 77 to 80 cm.
- Status `42` appeared at most about 0.2 s after the write and lasted about 1.2 s.
  `40` returned roughly 0.3 to 0.4 s after the first stop was due (send times were
  not logged, so these are estimates).
- This does **not** show whether the desk stopped because of the stop frames or
  would have stopped by itself.
- Frames arrived about every 100 ms. Height changed 1 cm every 0.2 to 0.3 s once
  moving; the first change took about 0.6 s.
- No frame arrived for the first 10 s after subscribing; they started around a
  keypad press. This suggests the desk stops reporting when idle.

### Second movement test (2026-11-30)

Same single up frame, first stop 2.5 s later.

- The desk did not move; status stayed `40` and frames continued every 100 ms.
- The up frame went out about 11 s after the last keypad movement ended. In the
  first test the gap was about 6 s.
- Unconfirmed explanation: the control box ignores or only wakes on a command
  after some idle time. A lost write-without-response is also possible. Height
  frames continuing does not show that commands are accepted.
- Self-stop behaviour remains untested.

### Third movement test (2026-11-30)

Same single up frame, stop 2.5 s later, sent 0.7 s after a keypad movement ended.

- Up sent at 13958 ms, status `42` from 14110 ms, `40` at 15311 ms, height 81 to
  84 cm. The first stop was not sent until 16576 ms.
- **The desk stops by itself** about 1.35 s after a single up frame (about 1.2 s
  of reported movement). It does not need a stop frame to end a single move.
- Observed once for this timing, upward only. Move-to-height is untested.
- With the second test, this suggests commands are only acted on shortly after
  activity. Not yet confirmed.

### Wake test (2026-11-30)

Desk idle for 30 s, then up frames every 100 ms for 2 s, then three stops.

- The idle desk sent no frames at all after subscribing.
- **Bluetooth alone wakes the desk.** First frame 0.4 s after the first up, status
  `42` after 0.6 s. No keypad press and no start frame.
- Moved from 84 to 89 cm.
- Last up at 66672 ms, first stop at 66774 ms, status `40` at 67344 ms: about
  0.6 s and 2 cm of further travel after the stop.

### Go-to test (2026-11-30)

Idle desk, three stop frames, then move-to-height 84 cm every 100 ms from 89 cm.

- **A stop frame wakes the desk** and it reports height without moving; first
  frame 0.41 s after the first stop.
- Status `41` 0.24 s after the first move frame. Height reached 84 cm after about
  1.8 s; status returned to `40` about 0.6 s later, at 2.4 s.
- The desk stayed at 84 cm while move frames continued. **It stops at the target
  by itself**, with 0 cm error in this one trial.
- Down movement works.

### Interrupt test, silent (2026-11-30)

Move-to-height 83 cm from 93 cm, commands stopped after about 1.5 s.

- Last move frame at 9950 ms; status `40` at 11255 ms, **about 1.3 s later**,
  without any further write.
- Height went from about 89-90 cm to 85 cm after the last frame, **2 cm short of
  the target**. One run, downward. The run was ended with Ctrl-C after the desk
  had stopped, just before the summary.

Unexplained: an earlier run (83 cm, target 93 cm) was ended with Ctrl-C about
0.6 s after the first move frame, which sends three stops. The next connection
read 93 cm. Whether the desk carried on to the target or was moved by keypad is
not yet known.

### Interrupt test, stop (2026-11-30)

**A stop frame does not cancel a move-to-height move.** Upward, 83 cm, target
93 cm.

- Last move frame at 44922 ms (height 86 cm); three stops at 45026-45230 ms.
- Status stayed `42` until 47344 ms, about 2.4 s after the last move frame, and
  the desk **reached the target, 93 cm** (7 cm further).
- In contrast, going silent halted a move-to-height after about 1.3 s, short of
  the target. One run each.
- The earlier Ctrl-C run (which sends three stops) also ended at the target,
  consistent with this.
- The tool's "stopped (40) after last move frame: +-1357 ms" is a reporting bug;
  use the frame times above.
- **Do not rely on Ctrl-C in `deskprobe goto` or `interrupt`:** their abort paths
  send stop. Use the keypad.

### Unattended coast test (2026-11-30)

Log: `docs/research/2026-11-30-auto-test-run1.log`. Up/down every 100 ms, three
stops when the threshold height was read.

| Direction | Height when sending ended | Final | Coast | Stop lead used |
|---|---|---|---|---|
| down | 89 | 88 | 1 cm | 2 (1 cm short of target) |
| up | 89 | 90 | 1 cm | 2 (1 cm short of target) |
| down | 87 | 86 | 1 cm | 1 (on target) |

- Status returned to `40` 0.62 to 0.65 s after the last move frame.
- **A stop lead of 1 cm fits both directions** in these three trials.
- In trial 4, about 0.86 s into an up move, one frame arrived with **status `64`
  and height `0`**. The run aborted and sent stop. A passive listen afterwards
  read status `40`, 88 cm. Cause unknown. The app's bit reading (`0x20`
  unbalanced, `0x04` overheat, see the keypad research) is unconfirmed here.
- The silent trials did not run.

## Open questions

1. What, if anything, cancels a move-to-height move faster than going silent?
   (Stop does not.)
2. Which error statuses occur on this desk, and how are they cleared?
3. Can the phone app and the Mac connect at the same time, or must the phone app
   be closed?
4. What do the other protocol 1 status bits and the third byte mean?
