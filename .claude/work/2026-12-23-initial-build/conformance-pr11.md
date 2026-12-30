# Conformance review: pull request 11 (step 4c)

Author: Jacob. Date: 2026-12-23. Read-only checkout; nothing run. Checked against `architecture.md`, `adr-001-portable-core.md`, `step4-brief.md`, `answers.md` (Q15, Q16, Q19, Q23).

## Verdict

Pass with two small fix-ups before merge and the rest as debt for 4d.

## 1. Settings in the core, one-time migration

Sound. The core owns the schema, ranges and defaults (`settings.rs`). Swift only stores the text (`SettingsStore`: Application Support, mode 0600, atomic rename, 8 KB read cap) and reads a parsed copy (`AppSettings`). Every change goes through `av_settings_set`, so the core validates. Unknown keys are ignored, errors apply nothing, corrupt or refused text falls back to defaults and shows a menu line. This matches architecture section 3 and brief 5.1 item 3.

Migration (`LegacyOutputKey`): reads the core text first, then the old `outputUID` preference, copies it into the core only if the core has none, and deletes the old key. Only one legacy key existed (4b), so this is complete. A test confirms no code writes the output to preferences.

Fix-up A (before merge): `migrate` deletes the old key in a `defer` even when `hub.set` is refused, which loses the choice. Delete it only after a successful set or when the core already holds a value.

## 2. Hotkeys

Conforms. `RegisterEventHotKey` behind a registrar protocol. No event tap or global monitor, and `check-swift-audio-rules.sh` bans them. Unset by default (Q23). Three actions, none touches the device. The core rejects no modifier, Control with Option, and duplicates. Registration is suspended while the recorder listens. Failure text is the design wording.

Two points for Tim's Mac check, not blockers:

- Verify that a clash with another app returns a failure, not silent success.
- From macOS 15, I understand Option alone, or Option with Shift alone, can fail to register. The core allows them. The "used by another app" text would then mislead. Debt: refuse those two shapes in the Swift recorder with its own wording. Keep the core rule platform neutral.

## 3. Deviations from design.md

- Phantom power switch in Announcements: accept. The core already announced phantom power (`policy.rs`, step 2). The switch only lets the user turn that report off. Phantom power stays a read-only report; nothing sets it. Fix-up B: add the item to `design.md` section 2 and the settings group list (Simon, text only).
- "Silence announcements for now" check item: accept. Design section 4 already says silence can be undone "from the menu", so the item is implied. The hotkey label matches. Debt: the app keeps its own `silenced` flag although the core holds it (`StatusView.silenced`). Derive it from the core status to avoid drift.

## 4. Before merge versus debt for 4d

Before merge: fix-up A, and fix-up B (design text).

Debt for 4d: the `silenced` duplicate; the macOS 15 Option rule; Tim's real-login and VoiceOver spot checks (brief 5.3); keep the bundle identifier a single constant (currently `org.accessvocaster.app`, still Tim's decision, and it must not change once users enable launch at login).

## 5. API list

Updated in `architecture.md` section 3: `on_reader_message` (was `on_reader_event`), `on_sleep`, `on_wake`, `status_text`, the settings schema fields and hotkey encoding, callbacks, and the `AV_OUTPUT_CHOSEN` value. Front end duties now list hotkeys and the login item. No ADR change needed.
