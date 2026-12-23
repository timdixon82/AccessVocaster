# Conformance review: pull request 6 (step 3)

Author: Jacob. Date: 2026-12-23. Tier 2. Checked against `architecture.md` sections 3, 4, 6 and 7, `adr-001-portable-core.md` and `step3-brief.md`. Reviewed from the diff (Rust sources, JSON protocol, transport rules). I did not run anything.

Verdict: pass with two small fix-ups before merge.

## 1. Bad replies: which rule wins

Architecture section 4 rule 1 and step 3 brief section 3.4 win. A reply that fails a structural check is dropped, never announced, and that field becomes unknown. Three failures in a row on one register stop reads of that register. Sean's `read_group` does exactly this, and the session stays open. This is the replacement for the firmware lock (Q27, Q28).

The line in `docs/protocol-facts.md` that any bad reply drops the connection is the older prototype behaviour. I could not find that page in the working tree, so I have not read it; Sonja should confirm where it lives. It must change:

1. Reword it: a reply that fails validation is dropped and the field is unknown; the connection drops only on a transfer error (timeout, I/O, refusal, no device) or a bad session-start reply.
2. Jed re-signs the page, because the signed text changes.

Code gap to fix with it: when a register is disabled after three bad replies, the reader says nothing. Emit one `invalid_reply` fault line when that happens, so the front end can say why a control stays unknown.

## 2. `Core::on_reader_restarted`: accept

It is the minimum hook the supervisor needs. It sets every field unknown, which stops reminders, and raises "Reader restarted" once. It is not called on wake. The brief said to tell Jacob before widening the core API; this is now told and approved. Add it to the API list in `architecture.md` section 3. Step 4 must wire it through the C interface.

## 3. `vocaster-transport` as a new crate: fine

It is already in architecture section 3 and section 11. The layout is right: the trait, the rule gate (`check_transfer`, `Device`), `RusbTransport` behind `rusb`, and `SimTransport` behind `sim`. `rusb` is system-library mode with default features off. The self dev-dependency to switch on `sim` for tests is acceptable, since the release check is a symbol and string check on the built binary. `RusbTransport` reads no string descriptors, claims interface 3 only, and calls no reset, set-configuration or detach.

## 4. Empty notification map with 25 ms polling of all groups: acceptable

This is the brief's own fallback for unconfirmed groups, and today no group is confirmed. Three exchanges every 25 ms is a modest load. Two conditions:

- Tim's hardware run must include the audio coexistence test with this polling on.
- `wait_reply_ready` discards notification bits other than bit 0. Harmless while the map is empty. When a map is added, keep the other bits, or changes that arrive during a read are lost.

## 5. No hotplug callback, one-second enumeration poll: acceptable

Architecture section 6 names the poll as the fallback. Enumeration reads descriptors only, so one a second is cheap. Hotplug is optional later work.

## 6. Fix before merge, and debt for step 4

### Fix before merge

1. Watchdog margin. One stalled exchange can block up to 1.5 s (ten 150 ms notification waits) plus 1 s for the reply read, so 2.5 s. The last line may already be 1 s old when the stall begins, which gives 3.5 s against the 3 s watchdog. A stall would then kill the reader and announce "Reader restarted" instead of reporting `timeout`. Bound the whole exchange to about 1 s in total, or lower the notification wait count so the worst case plus the heartbeat interval stays under 3 s. Add a sim scenario test with the real constants.
2. The `invalid_reply` fault on register disable (section 1), with a test.
3. Docs: change the protocol-facts sentence, and add `on_reader_restarted` to the architecture API list.

### Debt for step 4 and later

1. The real `ReaderLauncher`: absolute path from the main bundle, empty environment, no PATH lookup, no settings or environment input. It is not in this pull request, and it is a security-sensitive item for Jed.
2. C interface and Swift wiring of `on_reader_restarted`, and a poll cadence of about 50 ms for `ReaderSupervisor::poll`.
3. Persist notified firmware identities in the settings blob (carried from step 2).
4. Confirm notification bits on hardware, then fill `NOTIFICATION_MAP` and keep unmapped bits (section 4).
5. Optional libusb hotplug.
6. `rusb::Error::Access` maps to `Busy`. Confirm on hardware that this gives the right plain-words message and not a permission case.
7. Packaging linkage check (`otool -L`) on the release reader binary runs in step 4's bundle work.
