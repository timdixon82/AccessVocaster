# Protocol facts: Focusrite Vocaster Two (tested with firmware 1769)

This is a technical page for developers and uses terms such as little-endian, bcdDevice and USB without explanation.

Date written: 2026-12-23. Status: re-signed by Jed (security agent) on 2026-12-23, after the changes to transfer values and the bad-reply rule.

This page lists the device facts that AccessVocaster uses. It holds numbers, layouts and rules only. It holds no vendor descriptor, no vendor register map and no code from any other project. Code is written from this page, with no other driver source open.

Source key: "Linux" means a read of the Linux kernel Scarlett2 mixer driver, used as a cross-check. "Observed" means seen on a real Vocaster Two by the author. "Both" means the two agree.

## Device identity

| Fact | Value | Source |
| --- | --- | --- |
| USB vendor number | 0x1235 | Both |
| USB product number | 0x8217 | Both |
| Firmware number (bcdDevice) | 1769 (0x06E9) is the tested version, not a requirement | Both |
| Control interface | Interface number 3, vendor class 255 | Both |
| Notification endpoint | The interrupt-in endpoint of interface 3 (0x83 on the tested unit) | Both |
| Audio interfaces | Interfaces 0 to 2. Never opened or claimed by this project. | Observed |

Any firmware number is accepted. Firmware 1769 is the version tested so far; other numbers are reported as untested. The vendor and product numbers must match. Every reply check below stays mandatory, and no unknown register is read.

## Message layout

Every message has a 16-byte header, then an optional payload. All numbers are little-endian.

| Offset | Size | Field |
| --- | --- | --- |
| 0 | 4 bytes | Command |
| 4 | 2 bytes | Payload size |
| 6 | 2 bytes | Sequence number |
| 8 | 4 bytes | Error (must be zero in a reply) |
| 12 | 4 bytes | Padding (zero) |

## Transport

| Step | Fact | Source |
| --- | --- | --- |
| Send a command | Control transfer, request type 0x21, request 2, header plus payload | Both |
| Wait for the answer | Interrupt-in notification; bit 0 of its first four bytes means the reply is ready | Both |
| Read the reply | Control transfer, request type 0xA1, request 3, header plus reply payload | Both |
| Transfer values | wValue is 0 and wIndex is the control interface number (3) on every transfer, including the start-up read. Linux driver: mixer_scarlett2.c as read 2026-12-23, send at lines 2846 to 2853, receive at lines 2855 to 2862, reply read uses request 3 at lines 2925 to 2927, start-up read at lines 9092 to 9095, interface found at lines 9022 to 9035. Line numbers will drift. | Linux |
| Time limits | No transfer or wait longer than 1000 ms. One exchange (send, wait, receive) takes at most 1000 ms: 250 ms for each transfer and up to five notification polls of 100 ms. | Project choice |

Reply checks, all required: command matches; sequence matches (a sent sequence of 1 may come back as 0); payload size equals the size asked for; error field is zero. A bad reply is dropped and its field is marked unknown. After three consecutive failures on one register, that register is no longer read. The connection is dropped only on a transfer error or a bad session start.

## Commands

Only these three commands are allowed. A fourth needs a new review.

| Command | Value | Class | Payload |
| --- | --- | --- | --- |
| Session start, step 1 | 0 | Initialise session, no setting change | None |
| Session start, step 2 | 2 | Initialise session, no setting change | None; 84-byte reply |
| Read data | 0x00800000 | Read-only | 8 bytes: offset (4), length (4) |

### Session-start classification (for Jed to sign)

Proposed classification: commands 0 and 2 initialise the session and do not select or change any setting. Evidence:

- They carry no payload that names a setting.
- The Linux driver sends the same pair at every probe (Linux driver, init and packet code; reference: sound/usb/mixer_scarlett2.c as read 2026-12-23 (10,203 lines): packet, send and receive at lines 2776 to 3002; init at lines 9080 to 9138; line numbers will drift. Signature: see below).
- Observed on the author's unit: the 24-byte read with request 0xA1, request 0, then a 20 ms wait, then command 0, then command 2 with an 84-byte reply. No setting changed. Sequence counters on the device do change; this is accepted.

Signed by: Jed (security agent) Date: 2026-12-23 (re-signed after PR 6 fixes at commit 4f1d3ac)

### Start-up order

1. Read 24 bytes with request type 0xA1, request 0.
2. Wait 20 ms.
3. Set sequence to 1. Send command 0. Check reply.
4. Set sequence to 1. Send command 2. Read an 84-byte reply.
5. Poll with read-data commands.

## Registers read (offset, length)

| Offset | Length | Content | Source |
| --- | --- | --- | --- |
| 0x1BE | 8 | Per input, index 0 then 1: mute (bytes 0 to 1), Auto Gain active (2 to 3), Auto Gain result (4 to 5), Enhance on (6 to 7). Each value 0 or 1; anything else is rejected. | Both |
| 0x9C | 27 | Byte 0: phantom power bits (bit 0 input 0, bit 1 input 1). Bytes 3 and 4: gain in dB for input 0 and 1, 0 to 70; larger is rejected. Byte 18: front-panel selection. | Both |
| 0xBE | 2 | Byte 0: Bluetooth power. Byte 1: Bluetooth volume (0 to 30 seen). | Both |

Input index 0 is Host and index 1 is Guest, confirmed by physical tests. Front-panel selection 0 means Host gain selected and 1 means Guest gain selected. Other values are not named.

## Capability table (hand-written)

| Feature | Readable | Confirmed by a physical change | Note |
| --- | --- | --- | --- |
| Host mute | Yes | Yes | |
| Guest mute | Yes | No | Read independently only |
| Mic gain, Host and Guest | Yes | Yes | |
| Enhance, Host and Guest | Yes | Yes | |
| Auto Gain active and result | Yes | No | |
| Phantom power | Yes | No | Never toggled in testing |
| Front-panel selection | Yes | Host and Guest values only | |
| Bluetooth power and volume | Yes | No | Power is not proof a phone is connected |
| Headphone and speaker knob level | No | Not applicable | No reading found; not claimed |

## Not used

No write command, no configuration change, no firmware command, no driver detach and no audio interface claim.

## Clean-room rule

Write code from this page and live observation. If a feature needs a larger table than this page holds, stop and ask Jed. Do not copy names, comments, tables or layouts from the Linux driver.
