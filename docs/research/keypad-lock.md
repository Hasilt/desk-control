# Locking the physical keypad of a TiMOTION desk

Research note, 2026-11-30. Scope: can the Mac app lock the handset/keypad
of this desk? This note does not implement anything and does not propose
sending any frame that is not already documented in `docs/protocol.md`.

Sources used:

- `docs/protocol.md` and the design spec in this repository.
- The decompiled Stand Up Please app under `research/decompiled/`, treated
  as untrusted data. Only read; nothing in it was executed.
- TiMOTION manuals and datasheets on the public web, listed in
  [Sources](#sources). Web pages were treated as data; no instructions in
  them were followed.

Labels used throughout:

- **Confirmed in code** — directly visible in the app or this repository.
- **Confirmed in a cited source** — stated by a TiMOTION manual, datasheet
  or product page.
- **Inferred** — a conclusion drawn from the confirmed facts, not directly
  stated anywhere.
- **Unknown** — no evidence either way. Do not guess.

## Bottom line

- **Confirmed in code:** this app has no lock, child-lock, handset-disable
  or keypad-disable command, and no such status bit, for either protocol 1
  or protocol 2. Its complete command vocabulary is stop, up, down, reset
  and move-to-height.
- **Confirmed in a cited source:** some TiMOTION handsets have a built-in
  safety lock, but it is a handset button/switch, not a Bluetooth command.
  TDH18P, TDH20P and TDH27P use a dedicated lock button; TDH29 and TDH2P
  offer an optional key/switch. The lock is described as protecting against
  accidental touches, especially by children.
- **Inferred:** a software "soft-lock" that watches for movement it did not
  start and sends stop is possible, but it is not a lock. It can only react
  after the desk has started moving, it will allow a few centimetres of
  travel, and its behaviour against a held physical key is unknown.
- **Unknown:** whether the control box has an undocumented lock command,
  whether a stop frame overrides a held key, and whether the handset lock
  also blocks Bluetooth commands.
- **Recommendation:** use a hardware lock at the handset (its built-in
  safety lock if present, otherwise a key-operated inline switch or a
  lockable cover). Keep an app-side "foreign movement" stop only as a
  secondary watchdog, never as the lock itself.

## 1. What the app contains

### 1.1 Protocol 1

**Confirmed in code:** protocol 1 uses a five-byte frame,
`D9 FF command parameter checksum`. The app only ever writes these command
values:

| Command | Meaning | Code |
|---|---|---|
| `00` | stop | `research/decompiled/sources/com/timotion/standuppls/viewmodel/P1ControlViewModel.java:73-80,89-92` |
| `01` | up | `P1ControlViewModel.java:114-119` |
| `02` | down | `P1ControlViewModel.java:121-126` |
| `03` | reset | `P1ControlViewModel.java:82-87` |
| `04` | move to height (parameter in cm) | `P1ControlViewModel.java:128-144` |

There is no `05` or higher command, no lock frame, and no handset-disable
frame. The only other write in the app is the fixed start frame
`DD 01 00 00 00 00 00 00` (`Config.java:70`), used by several screens.

**Confirmed in code:** the confusingly named `isLockSendCommand` in
`BleService.java` is not a key lock. It is an error-state write gate:

- it is set when a received frame is not a "reset required" frame
  (`BleService.java:120-127`);
- it blocks all writes while true (`BleService.java:254-263`);
- it is cleared by a protocol-2 status-2 frame or by a protocol-1 frame
  whose two lowest status bits are clear (`BleService.java:128-142`);
- `isResetRequired` implements the error test (`BleService.java:311-346`).

So this flag stops the app writing after certain faults. It cannot stop a
physical key and does not disable the handset.

**Confirmed in code:** the app has no protocol-1 status bit that means
"handset pressed" or "keys locked". The only status bits it interprets are
movement direction and fault states.

#### Protocol 1 status byte

The frame is `99 status flags heightCm checksum` (`docs/protocol.md:212-215`).
The app's interpretation, reconstructed from `ErrorControl.java` and the
message mapping in `BaseActivity.java`, is:

| Bit | Mask | App's interpretation | Evidence |
|---|---|---|---|
| 7 | `0x80` | overload / motor current over | `ErrorControl.java:52-54`; `BaseActivity.java:309-310` |
| 6 | `0x40` | ready/valid; clear is treated as a reset condition | `ErrorControl.java:41-42`; present in observed `40`/`41`/`42` |
| 5 | `0x20` | unbalanced | `ErrorControl.java:44-46`; `BaseActivity.java:300` |
| 4 | `0x10` | t-touch protection | `ErrorControl.java:56-58`; `BaseActivity.java:312-314` |
| 3 | `0x08` | collision detected | `ErrorControl.java:59-61`; `BaseActivity.java:315-317` |
| 2 | `0x04` | overuse / overheat | `ErrorControl.java:63-65`; `BaseActivity.java:318-320` |
| 1 | `0x02` | moving up | observed `0x42` = up; `docs/protocol.md:293-299` |
| 0 | `0x01` | moving down | observed `0x41` = down; `docs/protocol.md:293-299` |

Important qualifications:

- **Confirmed in code:** the app only treats `0x41` and `0x42` as "motor
  moving" (`GattUpdateReceiver.java:157-161`; `P1ControlViewModel.java:162-169`).
- **Inferred:** the direction-bit assignment follows from the observed
  height changes: `0x41` accompanied falling height and `0x42` rising
  height (`docs/protocol.md:293-299`).
- **Inferred:** the fault assignments are the app's labels, not a
  manufacturer bit map. The app maps the bits to its own error states in
  the order reset, unbalanced, hall, overload, t-touch, collision, overuse
  (`ErrorControl.java:35-68`), and the UI names those states
  (`BaseActivity.java:285-322`). The exact firmware meaning is not
  published.
- **Inferred:** `0x40` is better read as a "ready/valid" flag than as a
  direction. It is set in the idle status `0x40` and in both moving
  statuses `0x41`/`0x42`. The app treats a cleared `0x40` as a reset
  condition (`ErrorControl.java:41-42`). `docs/protocol.md` calls the idle
  value "stopped", which is an observation, not a proven bit name.
- **Confirmed in code:** the app's frame validator accepts at most one of
  the error bits `0x80`, `0x20`, `0x10`, `0x08`, `0x04` at a time, and
  requires the flags byte to be `0x00` or `0x01`
  (`protocol1/Util.java:13-31`). A frame with several fault bits is
  rejected before it reaches the error UI.

#### Protocol 1 flags byte

The third byte is always `01` in the captures (`docs/protocol.md:300`).

- **Confirmed in code:** only `0x00` or `0x01` can pass validation
  (`protocol1/Util.java:14`).
- **Confirmed in code:** `0x00` makes the app enter its hall/unbalanced
  state (`ErrorControl.java:48-50`) and feeds the write gate through
  `isResetRequired` (`BleService.java:318-320`). The gate's effect depends
  on the status bits, so this is not a simple "keys disabled" flag.
- **Confirmed in code:** `0x01` is the normal observed value and is
  required for a valid frame.
- **Unknown:** the exact meaning of this bit. It is consistent with a
  "hall/height valid" or "normal" flag, but the app never names it.

### 1.2 Protocol 2

**Confirmed in code:** protocol 2 uses an eight-byte frame with header
`DD`. The command nibble is the low nibble of byte 2:

| Nibble | Meaning | Code |
|---|---|---|
| `0` | stop | `P2ControlViewModel.java:170-174` |
| `1` | up | `P2ControlViewModel.java:196-200` |
| `2` | down | `P2ControlViewModel.java:202-206` |
| `3` | reset | `P2ControlViewModel.java:164-168` |

Memory moves use byte 3 = `01` (M1) or `02` (M2) and a target height in
bytes 4-5, without a movement nibble (`P2ControlViewModel.java:208-234`).
The high bits of byte 2 echo device settings: `0x10` upper limit set,
`0x20` lower limit set, `0x40` memory auto-movement enabled, `0x80`
"stop automatic memory movement" for protocol version 1 only
(`P2ControlViewModel.java:111-136,485-489`). There is no lock bit.

**Confirmed in code:** the protocol-2 status bits are:

- byte 2: `0x01` up, `0x02` down, `0x04` move to upper limit, `0x08` move
  to lower limit, `0x10` upper limit set, `0x20` lower limit set,
  `0x40` memory auto-movement, `0x80` auto-movement stop (protocol 1 only)
  (`SyncDeviceInfo.java:46-74`; `Protocol2Rx.java:72-85`);
- byte 3: `0x80` M1, `0x40` M2, `0x20` M3, `0x10` M4, `0x08` memory
  position setting, `0x04` reached upper limit, `0x02` reached lower limit
  (`SyncDeviceInfo.java:63-69`);
- byte 4: low nibble touch sensitivity, `0x10` motor moving up, `0x20`
  motor moving down, `0x40` handset pressing, `0x80` unused
  (`SyncDeviceInfo.java:70-73`);
- byte 8 error byte: `0x80` reset, `0x40` hot, `0x20` imbalance,
  `0x10` collision, `0x08` touch (`ErrorInfo.java:15-22`);
- bytes 9-12: per-motor current/hall/current-over flags
  (`ErrorInfo.java:24-36`).

**Confirmed in code:** the only handset-related status in either protocol
is protocol 2's `handsetPressing` bit (byte 4, mask `0x40`). It is
read-only, and the app never reads it: the only occurrences are the field,
getter and setter (`SyncDeviceInfo.java:16,220-226`). It is not a lock and
it does not say who wins when both the handset and Bluetooth command the
desk.

### 1.3 App-wide absence

**Confirmed in code/resources:** a search of the app's own package for
`lock`, `child`, `handset`, `keypad`, `disable` and `forbid` found only
the error gate and `handsetPressing`. The app's string resources contain
no lock, child-lock or keypad-disable text; the app-specific strings cover
height limits, memory, t-touch sensitivity, reset and error messages
(`research/decompiled/resources/res/values/strings.xml`).

**Unknown:** whether the desk firmware accepts a lock command that the app
does not use. The app is the only protocol description available here, and
it is not a firmware specification. Do not probe undocumented command
values to find out.

## 2. What TiMOTION documents

TiMOTION's naming: `TDH...` is a hand control (handset); `TC...` is a
control box; `TWD1` is the Bluetooth dongle. The key lock documented by
TiMOTION is a handset feature, not a control-box command.

### 2.1 Handsets with a built-in safety lock

#### TDH18P

**Confirmed in a cited source:** the TDH18P has a dedicated "Safety lock
button" (`UM_TDH18P_20211222_Ver.5_EN.pdf`, page 4). Section 7, page 8:

> (1) Lock: Press the "lock" button for one second or do not touch any
> buttons for 20 seconds, then the image will be shown on the display to
> indicate that the lock was completed successfully.
> (2) Unlock: Hold the "lock" button for 3 seconds to unlock the hand
> control.

Source: <https://www.timotion.com/_upload/files/UM_TDH18P_20211222_Ver.5_EN.pdf>

Notes:

- There is no button combination for the lock itself; it is a dedicated
  button held for 1 s (lock) or 3 s (unlock).
- The handset auto-locks after 20 s with no button presses. This matters:
  a TDH18P-style keypad may already be locked when the user next touches
  it.
- The only combination involving the lock button is the metric/imperial
  switch: memory 1 + memory 2 + lock for 5 s (section 8). That is not a
  lock/unlock sequence.
- Product page: <https://www.timotion.com/en/products/controls/tdh18p-series>
  ("With 2 USB charging ports and safety lock button"; compatible with
  TWD1).

#### TDH20P

**Confirmed in a cited source:** same lock behaviour as TDH18P. Section 7,
page 8 of `UM_TDH20P_20210811_Ver.2_EN.pdf`:

> (1) Lock: Press the "lock" button for one second or do not touch any
> buttons for 20 seconds, then the image will be shown on the display to
> indicate that the lock was completed successfully.
> (2) Unlock: Hold the "lock" button for 3 seconds to unlock the hand
> control.

Source: <https://www.timotion.com/_upload/files/UM_TDH20P_20210811_Ver.2_EN.pdf>

Product page: <https://www.timotion.com/en/products/controls/tdh20p-series>
("With 1 or 2 USB charging ports and safety lock button"; compatible with
TWD1). The same page describes the handset as having "safety lock".

#### TDH27P

**Confirmed in a cited source:** the TDH27P has a "Safety lock button"
(page 4) and the same section 7, page 8 wording as TDH18P/TDH20P.

Source: <https://www.timotion.com/_upload/files/UM_TDH27P_20210727_Ver.1_EN.pdf>

Product page: <https://www.timotion.com/en/products/controls/tdh27p-series>
("Safety lock button").

### 2.2 Handsets with an optional key/switch

#### TDH29

**Confirmed in a cited source:** TDH29 is a two-button hand control with
an optional lock-out switch:

> And an optional lock-out switch to prevent any accidental trigger.
> ... Safety key Available ... Optional safety lock switch

Source: <https://www.timotion.com/_upload/files/DataSheet_TDH29-C_EN.pdf>
(page 1). The ordering key on page 3 has "Safety Lock: 0 = Without,
1 = With, standard".

Product page: <https://www.timotion.com/en/products/controls/tdh29-series>.
This is a physical switch/key, not a button sequence. **Unknown:** the
exact switch wiring and whether it disables only the two buttons or the
whole handset.

#### TDH2P

**Confirmed in a cited source:** the TDH2P datasheet lists "Safety key
Available" as a general feature.

Source: <https://www.timotion.com/_upload/files/DataSheet_TDH2P-A_EN.pdf>
(page 1).

**Unknown:** how the safety key operates, and whether it is a key switch
or a removable key. No procedure is given in the datasheet.

### 2.3 The word "lock" can mean a height limit, not a key lock

**Confirmed in a cited source:** the TDH6 handset instructions describe
"Locking the minimum height of the desk" and "Locking the maximum height
of the desk", using arrow-button combinations:

- minimum: place the desk at the desired minimum; press Up and Down
  together; then hold Down and press Up three times with another finger;
  a beep confirms it;
- maximum: the same, but hold Up and press Down three times;
- repeating the steps removes the limit.

Source: <https://www.azdesign.no/images/1.1130.2008060804/manual-up-down-1-knappsats.pdf>

This is a **height limit lock**, not a handset-disable or child lock. It
does not stop the keypad from commanding motion within the allowed range.
The same distinction applies to TDH1, TDH2 and TDH6PR manuals, which have
no key-lock section at all:

- <https://www.timotion.com/_upload/files/UM_TDH1_20210811_Ver.3_EN.pdf>
- <https://www.timotion.com/_upload/files/UM_TDH2_20210811_Ver.3_EN.pdf>
- <https://www.timotion.com/_upload/files/UM_TDH6PR_20210811_Ver.3_EN.pdf>

### 2.4 Control boxes and the Bluetooth dongle

**Confirmed by absence in the cited manuals:** the TC15S and TC16P
control-box manuals describe power, connectors, duty cycle and approvals,
but no key-lock or handset-disable procedure. The TDH6 manual says some
settings (minimum/maximum height) are only possible with a TC15S or TC16P
control box; those are height limits, not key locks.

- <https://www.timotion.com/en/products/control-boxes/tc15s-series>
- <https://www.timotion.com/en/products/control-boxes/tc16p-series>
- TC15P/TC15S manual: <https://fcc.report/FCC-ID/w6jtc15p1/4357612.pdf>
- TC16P manual: <https://fcc.report/FCC-ID/W6JTC16P1/4639993.pdf>

**Confirmed in a cited source:** the TWD1 is a Bluetooth dongle for the
Stand Up Pls app; its datasheet and product page describe no lock feature.

- <https://www.timotion.com/en/products/accessories/twd1-series>
- <https://pre.timotion.com/_upload/files/DataSheet_TWD1-B_EN.pdf>

**Confirmed in a cited source:** TiMOTION's own description of the safety
lock is handset-local and aimed at accidental/child touches:

> The safety lock function can prevent unintentional or accidental touch
> of the hand control, especially for children. The user needs to hold the
> safety lock button to unlock the hand control before adjusting the
> desk's height.

Source: <https://www.timotion.com/en/application/content/home-desks>

This is consistent with the manuals: the lock is a button on the handset,
not a command in the Bluetooth protocol.

### 2.5 What is not documented

- **Unknown:** whether the handset lock also blocks commands arriving over
  the TWD1 Bluetooth path, or only the local buttons. The manuals say
  "unlock the hand control" and "prevent ... touch of the hand control",
  which suggests local buttons, but does not prove it.
- **Unknown:** whether the lock state is stored in the handset, the
  control box, or both, and whether it survives a power cycle.
- **Unknown:** whether any TiMOTION control box exposes a lock input on
  its handset connector that a third-party device could assert.
- **Unknown:** which handset is actually fitted to this desk. The observed
  protocol 1 frames match a public TDH18P + TWD1 project
  (<https://github.com/duchu-net/esphome-timotion-desk-controller>), so a
  TDH18P-family handset is plausible, but that is **inferred**, not
  confirmed. Identify the handset before ordering any replacement.

## 3. Software soft-lock: what it can and cannot do

### 3.1 Definition

A software soft-lock would:

1. remember which movement commands the app sent;
2. watch the desk's status notifications;
3. if the desk reports movement (status `0x41`/`0x42` for protocol 1, or
   the motor-moving bits for protocol 2) that the app did not just command,
   send the documented stop frame;
4. repeat stop while the foreign movement continues, or until the desk
   reports stopped.

This is a movement watchdog. It is not a lock because it acts only after
the desk has already started moving, and it has no way to prevent the
physical key from commanding motion.

### 3.2 Reaction time and travel, using observed facts

Observed values from `docs/protocol.md`:

| Quantity | Observation | Source |
|---|---|---|
| Notification interval while awake | about 100 ms | `docs/protocol.md:318,330` |
| First status after a BLE up frame | 152 ms in test 3; at most about 200 ms in test 1 | `docs/protocol.md:313,339` |
| Desk self-stop after one up frame | about 1.35 s after the frame; about 1.20 s of reported movement | `docs/protocol.md:341-343` |
| Travel rate once moving | 1 cm per 0.2-0.3 s, i.e. about 3.3-5 cm/s | `docs/protocol.md:318-319` |
| Stop frame to idle status after an up move | about 0.57 s, with about 2 cm further travel | `docs/protocol.md:355-356` |
| Idle desk reporting | no frames; first frame 0.4 s after a wake command | `docs/protocol.md:352-353` |
| Move-to-height arrival to idle status | about 0.6 s after reaching the target | `docs/protocol.md:364-365` |

**Inferred:** a foreign key press would be detected at the first
notification that shows a direction. That is roughly one notification
period after the control box starts moving, plus any wake/report delay:

- about 0.1-0.2 s if the desk is already awake and reporting;
- about 0.4-0.6 s if the desk was idle and has to wake/report (the wake
  test saw the first frame 0.4 s after the wake command and status `42`
  at 0.6 s).

Add the app's processing and one write, roughly 0.02-0.1 s. Then add the
desk's stop response, observed as about 0.57 s to idle and about 2 cm of
extra travel. At 3.3-5 cm/s, the total travel from key press to standstill
is roughly:

```
2 cm (stop response) + (0.1 to 0.6 s) x (3.3 to 5 cm/s)
= about 2.3 to 5 cm
```

So a realistic estimate is **about 2-5 cm, with 5-7 cm possible if the
first notification is late**. This is an arithmetic inference from the
observations, not a measured soft-lock result.

**Unknown:** whether the desk's actual motor cut-off is earlier than the
reported idle status. The 2 cm figure is the observed travel after the
stop frame, so it is the conservative number to use.

**Unknown:** how long a connection setup or reconnect would take if the
Mac was not already connected. If the app connects only after the keypad
move starts, the desk could have travelled much farther before the first
notification is even available.

### 3.3 Can a stop frame override a held physical key?

**Unknown, and this is the central problem.**

Reasons it cannot be answered from the available material:

- **Confirmed in code:** protocol 1 has no "handset pressed" bit. The app
  can see only that the desk is moving, not who asked for it
  (`GattUpdateReceiver.java:157-161`). Protocol 2 has `handsetPressing`
  (`SyncDeviceInfo.java:70-73`), but the app never uses it, and the bit
  says nothing about priority.
- **Confirmed in code:** the app's own stop logic is written for moves it
  started. It sends stop when its own memory move reaches a target or when
  its `isMotorMove` flag clears (`P1ControlViewModel.java:146-184`;
  `P2ControlViewModel.java:236-274`). Nothing in that code tests a held
  key.
- **Inferred:** the control box could give local handset input priority
  (stop frames ignored while a key is held), could let the last command
  win (stop works until the key re-asserts), or could OR the inputs
  (stop works only while the key is released). All three are consistent
  with the observations. There is no evidence for any one of them.
- **Unknown:** whether repeated stop frames cause the control box to fault,
  ignore them, or treat them as a stuck command.

The observed facts only show that a stop frame ends a **BLE-initiated**
move: one up frame, then stops, produced idle after about 0.57 s and 2 cm
(`docs/protocol.md:355-356`). They do not show what happens when a key is
physically held.

### 3.4 Reliability when the Mac sleeps or disconnects

**Confirmed in code / design:** the app is designed to stop sending and
send stop when the link drops, the Mac sleeps, or the app quits
(`docs/superpowers/specs/2026-11-30-desk-control-design.md:106-123`).
Those are intentions, not guarantees.

Failure modes:

- **Mac sleeps:** CoreBluetooth notifications and app timers stop. The app
  cannot send stop while asleep. If the user closes the lid or the Mac
  idles into sleep during a keypad move, the desk continues. Even if the
  app gets a brief chance to send stop before sleep, a held key may
  override it (Section 3.3).
- **Bluetooth disconnects or the dongle is removed:** the app cannot send
  stop after the link is gone. A BLE-initiated move may self-stop after
  about 1.35 s (observed for one up frame), but a keypad-initiated move
  does not depend on the link.
- **App crash or quit:** same as disconnect.
- **Bluetooth off / out of range:** same.
- **Single connection:** the dongle may allow only one connection. If the
  phone app is connected, the Mac may be unable to monitor at all. This is
  an open question in `docs/protocol.md:277-279`.
- **Idle reporting:** the desk sends nothing when idle
  (`docs/protocol.md:352`). That is acceptable for movement detection, but
  it means the app cannot tell whether a key is held before motion starts.
- **Notification gaps:** the app's own safety design treats 0.5 s without
  a reading during a move as a reason to stop sending
  (`docs/superpowers/specs/2026-11-30-desk-control-design.md:116`). If the
  link is already down, that stop cannot be delivered.
- **False positives:** the app's own moves, preset moves, phone-app moves
  and keypad moves all look like "movement" in protocol 1. A command
  journal can separate the app's own recent commands, but it cannot
  distinguish a keypad move from a phone-app move, and overlapping
  commands are ambiguous.
- **Timer coalescing / App Nap:** macOS may delay background work. This is
  **inferred** and should be measured; it can add latency to detection and
  to the stop write.

### 3.5 Safety risks

- **Not a child lock.** A child can press and hold a key. The desk would
  move a few centimetres, possibly stop, and then may resume while the key
  is still held (Section 3.3). That is not the behaviour of a lock.
- **A few centimetres is still dangerous.** Fingers, toes, cables and
  objects can be pinched in 2-6 cm of travel. The desk's own t-touch
  anti-collision is the primary protection and must not be disabled or
  degraded.
- **False sense of security.** Calling this a "lock" invites users to
  leave children or obstacles near the desk.
- **Fighting the user.** If someone is deliberately using the keypad, the
  app may repeatedly stop the desk. That is confusing and could provoke
  the user to hold the key harder or press another key.
- **No authentication.** Any BLE client can send the documented movement
  frames. A software lock in one app is not a security boundary.
- **Possible fault/wear.** Repeated stop frames against a held key could
  be treated as a fault or cause unnecessary relay/motor cycling.
  **Unknown.**
- **No safety certification.** This is not a certified safety function.
  Do not rely on it to prevent injury.

### 3.6 Verdict

**Inferred:** a soft-lock is technically possible as a best-effort stop,
with about 2-6 cm of travel and a reaction time of a few hundred
milliseconds. It is not a lock, it fails when the Mac sleeps or
disconnects, and its behaviour against a held key is unknown. It should be
described as a "movement watchdog" or "foreign-movement stop", never as a
keypad lock.

## 4. Hardware options

The connector facts in this section are cited; the risk statements are
inferred unless marked, because they depend on the specific handset and
control box.

### 4.1 Unplug the handset cable

**What it does:** removes the handset from the control box, so its buttons
cannot command motion. This is the simplest true disable.

**Confirmed in a cited source:** TiMOTION handsets use pluggable
connectors; the TDH29 ordering key lists DIN 8P and RJ 10P options
(`DataSheet_TDH29-C_EN.pdf`, page 3), and the TDH6PR manual shows a
"Connection port to TWD1 or TCS1"
(`UM_TDH6PR_20210811_Ver.3_EN.pdf`, page 4).

**Unknown / risks:**

- If the TWD1 dongle is plugged into the handset rather than the control
  box, unplugging the handset may also disable Bluetooth. The phrase
  "a TiMOTION Bluetooth dongle sits next to the keypad" suggests this is
  possible; test before relying on it.
- The control box may report a missing-handset fault or require a reset
  when the handset is reconnected.
- Repeated plug/unplug cycles wear the connector.
- Unplugging is reversible but may still be treated as misuse for
  warranty purposes. Check with the desk manufacturer.

### 4.2 Inline switch or relay on the handset cable

**What it does:** opens the handset's key/data lines (not the motor power)
while "locked". A key-operated inline switch can be manual; a relay can be
controlled by the Mac.

**Risks and caveats:**

- This requires cutting or inserting a connector into the handset cable.
  It will usually void the desk/frame warranty.
- The connector pinout is model-specific (DIN 8P or RJ 10P on TDH29; other
  models may differ). Wrong wiring can short supply lines, cause
  unintended movement, or damage the control box.
- The control box may interpret an open handset line as a stuck key, a
  missing handset, or a fault. **Unknown.**
- A relay adds failure modes: contact welding, chatter, EMI, and a
  failure that leaves the keys enabled. It is not a safety-rated
  interlock.
- Use a proper commercial inline switch or a spare cable/adapter; do not
  splice the only cable. Work with the desk unplugged, and do not cut
  mains wiring.
- TiMOTION's control-box manual tells users to use only approved cables,
  handsets, actuators and optional equipment, and not to substitute other
  equipment (<https://fcc.report/FCC-ID/w6jtc15p1/4357612.pdf>). A
  non-approved inline switch is outside that instruction.

### 4.3 Mains switch or smart plug

**What it does:** cuts power to the control box. This definitely disables
the keypad and Bluetooth.

**Risks:**

- It also disables the Mac app and any monitoring. It is not a selective
  key lock.
- Many desks lose their height reference or require a reset after power
  loss. **Unknown for this desk;** test before using it routinely.
- Abrupt power loss under load is undesirable. Do not cycle it while the
  desk is moving.
- Use a switch/plug rated for the control box's inrush and steady load.
  A cheap smart plug may be unreliable or unsafe.
- It may still affect warranty, and it is a blunt tool for daily use.

### 4.4 Lockable cover over the keypad

**What it does:** physically prevents pressing the keys without touching
the wiring.

**Pros:** no electrical modification, cheap, reversible, no protocol
dependency, works while the Mac sleeps.

**Risks/limits:**

- It is only as strong as its lock and mounting. A determined adult can
  remove it; a child may or may not.
- It must not press the keys itself, and it should leave the display
  visible if the user needs height feedback.
- It does not stop a phone app or another BLE client.
- A custom cover may affect the desk's appearance or warranty; check with
  the manufacturer.

### 4.5 Replace or choose a handset with a built-in lock

**What it does:** uses the manufacturer's intended safety lock. TDH18P,
TDH20P and TDH27P have a lock button; TDH29 and TDH2P offer an optional
key/switch.

**Pros:** designed feature, no cable modification, likely keeps the TWD1
path, and the lock semantics are documented.

**Risks/unknowns:**

- Handset compatibility is not universal. The manuals warn that
  manufacturers may alter settings, and the control box may not support
  every handset function
  (`UM_TDH18P_20211222_Ver.5_EN.pdf`, page 3).
- The connector and pinout must match. TDH18P and TDH20P are listed as
  TWD1-compatible; the TDH27P page does not mention TWD1. None of that
  proves a given handset works with this specific control box.
- **Unknown:** whether the handset lock also blocks BLE commands. If it
  does, locking the keypad would also lock out the Mac app; if it does
  not, the app can still move the desk while the keys are locked.
- A non-approved replacement may void the desk warranty.
- The TDH18P + TWD1 combination is used by a public protocol-1 project
  (<https://github.com/duchu-net/esphome-timotion-desk-controller>), so it
  is a plausible match for this desk. That is **inferred**, not confirmed
  for this unit.

### 4.6 Comparison

| Option | True key disable | Works while Mac sleeps | Electrical modification | Main risk |
|---|---|---|---|---|
| Unplug handset | Yes, if dongle is separate | Yes | No | May also kill Bluetooth; reset/fault; connector wear |
| Inline key switch | Yes, if wired correctly | Yes | Yes, cable | Wrong pinout, fault, warranty, not safety-rated |
| Relay on handset cable | Yes, if wired correctly | Depends on relay power | Yes, cable + electronics | Relay failure, chatter, fault, warranty |
| Mains switch / smart plug | Yes (whole desk) | Yes | No, but mains | Power loss/reset, inrush, not selective |
| Lockable cover | Physical only | Yes | No | Determined user can remove; fit/clearance |
| Handset with built-in lock | Yes, by design | Yes | No (replacement) | Compatibility, cost, may block BLE |
| App soft-lock | No | No | No | Delay, held key, sleep/disconnect, false security |

## 5. Recommendation

**Recommended approach (inferred judgement): a hardware keypad lock at
the handset, not a Bluetooth lock.**

Concretely:

1. **Identify the installed handset.** If it has a padlock button or a
   key/switch (TDH18P/TDH20P/TDH27P-style button, TDH29/TDH2P-style key),
   use that as the lock. This is the manufacturer's intended feature and
   requires no modification.
2. **If it has no lock, prefer a non-invasive lockable cover** if the goal
   is preventing accidental or child key presses. It works while the Mac
   sleeps and cannot be defeated by a protocol bug.
3. **If a hard electrical disable is required**, use a key-operated inline
   switch on the handset cable, installed by a competent person with the
   correct connector and pinout, or unplug the handset when locking. Check
   first whether the dongle is daisy-chained through the handset.
4. **Do not ship a "Lock" toggle that only sends stop frames.** If the app
   offers a foreign-movement stop, label it "best-effort stop" and keep it
   secondary to the hardware lock. It can reduce travel by a few
   centimetres, but it is not a child lock and it fails when the Mac sleeps
   or disconnects.
5. **If replacing the handset is acceptable**, ask TiMOTION or the desk
   OEM to confirm compatibility with this control box. TDH18P and TDH20P
   are the best-documented combination of safety lock and TWD1 support;
   the TDH27P has the lock button but its product page does not mention
   TWD1. Do not assume connector compatibility from product photos.

## 6. Tests needed

Run these with the user at the keypad, the travel path clear, and a hand
on the physical stop. Start with short moves. Abort on unusual noise, a
fault code, or motion that does not stop. Never send an undocumented or
guessed byte; use only the frames already in `docs/protocol.md`
(`D9 FF 00 00 58`, `D9 FF 01 00 59`, `D9 FF 02 00 5A`,
`D9 FF 03 00 5B`, `D9 FF 04 xx cs`).

### 6.1 Identify the hardware

1. Photograph the handset front and back labels; record the model,
   connector type (DIN 8P, RJ 10P, other), and whether a padlock
   button/key/switch is present.
2. Trace the TWD1 dongle: is it plugged into the handset or directly into
   the control box? Photograph the accessible connectors only; do not
   open the control box.
3. Find the desk OEM manual and warranty terms. Confirm whether the
   handset may be replaced and whether an inline switch is permitted.
4. If a lock button/key is present, confirm its operation from the
   matching TiMOTION manual, not from a similar-looking model.

### 6.2 Measure the baseline

5. Record 60 s of idle notifications; confirm the desk is silent when
   idle and note the first frame after a key press.
6. Record a keypad Up, Down and memory move with timestamps. Confirm the
   status values and the notification interval on this unit.
7. Repeat with the app's own Up/Down/move-to-height, logging send and
   receive times. Build a table of command-to-status and stop-to-idle
   latency for this desk.

### 6.3 Test stop against a held key

8. Hold the keypad Up. After movement is confirmed, send only documented
   stop frames every 100 ms for 2 s. Observe: does motion stop? Does it
   resume while the key is held? Does the status return to `0x40`? Does
   the control box fault?
9. Repeat with Down and with a memory key.
10. Send a single stop frame while the key is held, then stop sending.
    Observe whether the desk stays stopped or resumes.
11. Start an app Up move, then press a keypad key in the opposite
    direction. Observe which input wins and what the status shows.
12. Repeat 8-11 at least three times each. Record the worst-case travel
    and latency, not just the typical case.

### 6.4 Test the handset lock (if present)

13. Lock the handset using its documented button/key. Press Up/Down/
    memory: confirm the keys do nothing.
14. While the handset is locked, send a documented BLE Up, Down and
    move-to-height. Confirm whether Bluetooth still moves the desk. This
    answers the key question: does the lock block BLE or only the local
    keys?
15. Unlock; confirm the keys work again. Check whether the lock survives
    a power cycle and whether it auto-locks after 20 s.
16. If the lock blocks BLE, the Mac app cannot use the handset lock as a
    remote-controllable lock. If it does not block BLE, the lock is a
    keypad-only lock and the app can still move the desk.

### 6.5 Test sleep, disconnect and multi-client

17. Start a keypad move, then put the Mac to sleep (or turn Bluetooth off,
    or quit the app). Confirm the desk continues and measure for how long.
    This is expected; it shows why the soft-lock is not a lock.
18. Start an app move, then sleep/disconnect. Confirm the desk self-stops
    after about 1.35 s (observed for one frame) and note any difference
    for move-to-height.
19. Reconnect while the desk is moving. Does the app see the movement?
    Does it send stop? Does it misclassify its own move?
20. Open the phone app and the Mac app at the same time. Determine
    whether the dongle allows both connections, and whether one blocks the
    other. This is still an open question in `docs/protocol.md`.

### 6.6 Test hardware options

21. With the desk idle, unplug the handset. Confirm whether the keypad is
    dead, whether BLE still works, and whether the control box shows a
    fault. Reconnect and confirm height/limits/reset still work.
22. For an inline switch: with the desk unplugged, verify the connector
    pinout and identify the key/data lines. Install the switch so that
    "open" disables the keys and leaves motor power untouched. Test
    continuity, fail-safe behaviour, no unintended movement on toggle,
    BLE coexistence, and keypad deadness when open.
23. For a lockable cover: check that it cannot press the keys, that it
    cannot be easily removed by a child, and that the display remains
    readable.
24. For a replacement handset: confirm compatibility in writing with
    TiMOTION or the desk OEM. Test Up, Down, memory, limits, reset,
    display, TWD1 pairing and the lock function.

### 6.7 Test the software watchdog

25. Unit-test the state machine against a fake desk: own move, preset
    move, foreign move, duplicate notification, stale notification,
    reconnect, sleep, direction reversal, error frame, and a stop that is
    ignored.
26. On the real desk, measure detection latency and travel for a foreign
    key press over at least 20 trials. If the measured travel exceeds the
    acceptable limit (for example, more than 2 cm), do not ship it as a
    safety feature.
27. Verify that the watchdog never sends stop during the app's own
    legitimate move, and that it does not fight a user who is deliberately
    using the keypad.
28. Verify that the watchdog stops sending when the link drops or the app
    goes to sleep, and that it does not claim to be a lock in the UI.

## 7. Open questions

1. Which handset is fitted to this desk? Does it have a lock button/key?
2. Does the handset lock also block commands over the TWD1 Bluetooth
   path?
3. Can a stop frame override a held physical key, and for how long?
4. Does the control box have an undocumented lock command? Do not probe.
5. What are the exact meanings of protocol 1 status bit `0x40` and flags
   bit `0x01`? The app's interpretation is not a manufacturer spec.
6. Does the desk retain its height reference after mains power loss?
7. Does the dongle allow the phone app and the Mac to connect at the same
   time?

## Sources

TiMOTION manuals and datasheets:

- TDH18P manual, version 5, 2021-12-22:
  <https://www.timotion.com/_upload/files/UM_TDH18P_20211222_Ver.5_EN.pdf>
- TDH20P manual, version 2, 2021-08-11:
  <https://www.timotion.com/_upload/files/UM_TDH20P_20210811_Ver.2_EN.pdf>
- TDH27P manual, version 1, 2021-07-27:
  <https://www.timotion.com/_upload/files/UM_TDH27P_20210727_Ver.1_EN.pdf>
- TDH29 datasheet:
  <https://www.timotion.com/_upload/files/DataSheet_TDH29-C_EN.pdf>
- TDH2P datasheet:
  <https://www.timotion.com/_upload/files/DataSheet_TDH2P-A_EN.pdf>
- TDH6 handset instructions:
  <https://www.azdesign.no/images/1.1130.2008060804/manual-up-down-1-knappsats.pdf>
- TDH1 manual:
  <https://www.timotion.com/_upload/files/UM_TDH1_20210811_Ver.3_EN.pdf>
- TDH2 manual:
  <https://www.timotion.com/_upload/files/UM_TDH2_20210811_Ver.3_EN.pdf>
- TDH6PR manual:
  <https://www.timotion.com/_upload/files/UM_TDH6PR_20210811_Ver.3_EN.pdf>
- TDH product flyer:
  <https://www.mepateknik.com/wp-content/uploads/FLY_TDH_EN.pdf>
- TDH18P product page:
  <https://www.timotion.com/en/products/controls/tdh18p-series>
- TDH20P product page:
  <https://www.timotion.com/en/products/controls/tdh20p-series>
- TDH27P product page:
  <https://www.timotion.com/en/products/controls/tdh27p-series>
- TDH29 product page:
  <https://www.timotion.com/en/products/controls/tdh29-series>
- TDH2P product page:
  <https://www.timotion.com/en/products/controls/tdh2p-series>
- TiMOTION home-desk safety-lock description:
  <https://www.timotion.com/en/application/content/home-desks>
- TC15S product page:
  <https://www.timotion.com/en/products/control-boxes/tc15s-series>
- TC16P product page:
  <https://www.timotion.com/en/products/control-boxes/tc16p-series>
- TC15P/TC15S manual:
  <https://fcc.report/FCC-ID/w6jtc15p1/4357612.pdf>
- TC16P manual:
  <https://fcc.report/FCC-ID/W6JTC16P1/4639993.pdf>
- TWD1 product page:
  <https://www.timotion.com/en/products/accessories/twd1-series>
- TWD1 datasheet:
  <https://pre.timotion.com/_upload/files/DataSheet_TWD1-B_EN.pdf>

Third-party protocol-1 project (corroboration only, not a manufacturer
source):

- <https://github.com/duchu-net/esphome-timotion-desk-controller>

## Code reference index

Paths are relative to `research/decompiled/sources/`.

| Topic | Reference |
|---|---|
| Protocol 1 commands | `com/timotion/standuppls/viewmodel/P1ControlViewModel.java:73-144` |
| Protocol 1 frame validation | `com/timotion/standuppls/protocol1/Util.java:13-31` |
| Protocol 1 error/status interpretation | `com/timotion/standuppls/model/ErrorControl.java:35-68` |
| Protocol 1 moving status check | `com/timotion/standuppls/view/receiver/GattUpdateReceiver.java:157-161` |
| Protocol 2 commands and flags | `com/timotion/standuppls/viewmodel/P2ControlViewModel.java:111-234,412-464` |
| Protocol 2 status bits and handset bit | `com/timotion/standuppls/protocol2/SyncDeviceInfo.java:46-74,220-226` |
| Protocol 2 status parsing | `com/timotion/standuppls/protocol2/Protocol2Rx.java:72-105` |
| Protocol 2 error byte | `com/timotion/standuppls/protocol2/ErrorInfo.java:15-36` |
| Write gate (`isLockSendCommand`) | `com/timotion/standuppls/service/BleService.java:50,120-142,254-263,311-346` |
| Error UI names | `com/timotion/standuppls/view/BaseActivity.java:285-322` |
| Start frame | `com/timotion/standuppls/Config.java:70` |
