# AccessVocaster

AccessVocaster is an accessibility companion for the Focusrite Vocaster Two. It speaks and plays tones when you change something on the device, such as mute, gain or microphone selection. It works without Vocaster Hub open.

Version: 0.1.0. This is the first public release number. The same number is in the `VERSION` file, `macos/Info.plist`, `Cargo.toml` and the release tool's manifest, and `scripts/check-rust-rules.sh` fails if they differ. Status: early prototype, not yet a finished release. Nothing here is endorsed by Focusrite.

## What it reads

The device reader reads state and never changes a setting. It sends no write commands, does not detach drivers, does not touch the audio interfaces and sends no firmware commands. It only talks to the device's separate control interface.

It can read: Host and Guest mute, microphone gain, Enhance, Auto Gain, phantom power, which microphone the front panel has selected, and Bluetooth power and volume.

## Supported hardware

| Item | Status |
| --- | --- |
| Focusrite Vocaster Two, firmware 1769, on macOS | Tested by the author |
| Focusrite Vocaster Two, other firmware | Untested. The app still reads it and says the firmware is untested. |
| Focusrite Vocaster One | Not supported. Untested. |
| Windows | Not available. No Windows result yet. |
| Linux | Not supported |

On untested firmware the app reads only the fields confirmed on hardware: Host mute, gain, Enhance and microphone selection.

## Honest limits

- Host mute, gain and Enhance have been confirmed by a physical change on the device. Guest mute is read but its press has not been tested.
- The headphone volume knobs do not appear in the device data. The app cannot announce them.
- Bluetooth power is not proof that a phone is connected.
- No test has yet been run with VoiceOver or JAWS speech together with this app.
- If you play announcements through the Vocaster itself, they can reach a call or recording. Choose a separate output, such as headphones on your computer.
- Building the Mac app from source needs an Apple silicon Mac, libusb and the Xcode command-line tools. It runs on the Rust core and the Rust reader, with no Python. The disk image carries its own pinned libusb, so the image needs neither.
- A ready-made disk image for Apple silicon Macs is built by the project's continuous integration (see Install and first open). It has not yet been tested on a clean machine.
- The app is ad-hoc signed only. It is not notarised.

## Privacy

No data leaves your computer. The app has no network code. It stores your settings on your Mac only. It does not record or send audio. Do not paste logs that contain device names or serial numbers into a public issue.

The identifier of the output you choose is stored on your Mac only, in the app's settings file. For a Bluetooth output that identifier contains the device's address. It is never logged or sent anywhere.

## Install and first open

The disk image is built by the Package macOS workflow and is a workflow artifact for now, not a release. It is for Apple silicon Macs only (arm64). There is no Intel or universal build, and none is planned. The file name says arm64. Minimum macOS version: 13.0. It has not yet been tested on a clean machine.

The app is ad-hoc signed, not signed with a developer identity and not notarised. macOS therefore asks before the first open. The risk is that you are trusting this download without Apple's check, so verify it first.

1. Check the download. Put the `.dmg` file and its `.sha256` file in the same folder. In Terminal, go to that folder and run `shasum -a 256 -c` followed by the name of the `.sha256` file. It must print the dmg file name followed by OK. If it prints anything else, do not open the app.
2. Open the disk image and drag AccessVocaster into Applications.
3. First open. The steps depend on your macOS version.
   - macOS 13 and 14: in Finder, select AccessVocaster in Applications, open its context menu (Control with Return, the right-click key, or the VoiceOver menu command: VO, Shift, M), choose Open, then choose Open in the dialog. You only need to do this once.
   - macOS 15 and later: Apple removed the Control-click override, so the context menu route no longer works for this app. The only route is System Settings. Try to open the app once so macOS records it. Then open System Settings, Privacy and Security, move to the Security section, find the message about AccessVocaster and choose Open Anyway. Confirm with your password. This wording for macOS 15 is unverified on a real Mac.
4. On macOS 13 and 14, if the context menu route is refused, use the System Settings route from step 3 as well.
5. Do not turn off Gatekeeper and do not strip quarantine flags with Terminal. Neither is needed.

To uninstall, follow Remove the app and its data below: turn off Launch at login, quit the app, delete the app, the settings folder and the speech folder.

Build details for reviewers: the package holds `Contents/Helpers/accessvocaster-reader` and `Contents/Frameworks/libusb-1.0.0.dylib`, a libusb built from a pinned source release (see `packaging/macos/libusb.lock`). The hardened runtime is off until the signing decision (Q29). The bundle identifier is a placeholder until it is set.

## Remove the app and its data

Quit the app and delete it. To remove everything it stored, delete these, which hold only your own settings, the output identifier and speech made on your Mac:

- The speech folder: `~/Library/Caches/org.accessvocaster.app`
- The settings file, which holds the chosen output identifier and your shortcuts: the `AccessVocaster` folder in `~/Library/Application Support`.
- The old preferences from an earlier test build, only if you ran one: run `defaults delete org.accessvocaster.app` in Terminal. The app deletes its old output key itself on first launch.
- The login item, only if you turned on Launch at login: turn it off in AccessVocaster Settings first, or remove it in System Settings, General, Login Items.

## Build and test

You need macOS, the Xcode command-line tools and libusb (for example from Homebrew).

The Rust crates are `vocaster-protocol` (packet encode, reply checks, capability table, snapshot parser) and `accessvocaster-core` (state model, announcement policy, reminders, settings). They need the Rust toolchain named in `rust-toolchain.toml`; rustup installs it on first use. Run these from the repository root:

    cargo test --locked --all-targets
    cargo test --locked --doc
    cargo fmt --all -- --check
    cargo clippy --locked --all-targets -- -D warnings
    bash scripts/check-rust-rules.sh

The `fuzz/` folder holds cargo-fuzz targets outside the main build. To build them, run `cargo build --manifest-path fuzz/Cargo.toml --bins`.

Build the device reader, the Mac menu-bar app and run the Swift tests. The app links the Rust core as a static library through the C interface in `crates/accessvocaster-ffi/include/accessvocaster.h`, and starts the reader from `Contents/Helpers` inside its own bundle:

    sh macos/build.sh
    sh macos/build.sh test
    bash scripts/check-app-release.sh build/AccessVocaster.app/Contents/MacOS/AccessVocaster target/release/libaccessvocaster_ffi.a

The reader prints one JSON line per change. For a hardware check, use `scripts/hardware-test.sh`. If the reader reports the control interface is busy, close Vocaster Hub.

The app needs macOS 13 or later. It is silent until you choose an output: open the menu, then the Output submenu, and pick headphones or speakers. Sound is played on that output only, never on the system default. If you pick the Vocaster's own output, the app asks first, because people on your call or in your recording may hear it. If the chosen output is unplugged, the app goes silent and says so in the menu, and speaks again when it returns. Bluetooth outputs are marked in the menu text, because their delay cannot be removed.

Tones are made by the program itself. Speech is made on your own Mac the first time the app runs, with your system voice, and kept in your Caches folder (`~/Library/Caches/org.accessvocaster.app`). While that is happening the menu says "Preparing voices" and speech may start a little late. The folder holds no personal data and is limited in size; delete it at any time and the app makes it again. The repository and the app contain no audio files: `bash scripts/check-no-audio-files.sh .` checks this, and `bash scripts/check-swift-audio-rules.sh` checks that no code can play on the default output.

Open Settings from the menu (Command plus Comma while the app is active). It is one scrolling form: output, voice and volume, what to announce, the muted reminder, keyboard shortcuts, startup and about. Each change applies at once and is saved; there is no Save button. Global keyboard shortcuts are unset until you record one. They use the system hotkey call, which asks for no Accessibility or Input Monitoring permission, and none of them can change the device. Control with Option is refused, because that is the VoiceOver key.

Launch at login is off until you turn it on in Settings. It uses the macOS 13 login item call and no other route. If macOS needs your approval, Settings says where to give it. The app installs no login item otherwise.

For the hardware delay check, start the app from Terminal with `build/AccessVocaster.app/Contents/MacOS/AccessVocaster --latency-probe`. When you quit, it prints one line of numbers to the Terminal window: how long the software took from an announcement to handing the sound to the engine. It records no text and no device identifiers, and sends nothing. It does not include the delay of the output device or of Bluetooth, which only a recording can measure.

## Release gates

- A release build must not contain Apple-generated speech. Build releases with `sh macos/build.sh`, and check that the app has no `speech` folder in its Resources.

## More documents

- [DESIGN.md](DESIGN.md): design notes and hardware findings.
- [docs/protocol-facts.md](docs/protocol-facts.md): the device facts the reader uses.

## Credits and cross-checks

Protocol facts were cross-checked against the Linux driver, which is a source for checking, not a base for this code: [Linux Scarlett2 mixer driver](https://github.com/torvalds/linux/blob/master/sound/usb/mixer_scarlett2.c). Also useful: [Vocaster notes in alsa-scarlett-gui](https://github.com/geoffreybennett/alsa-scarlett-gui/blob/master/docs/iface-vocaster.md). See [NOTICE](NOTICE).

## About

Created by Tim Dixon. Project page: [AccessVocaster on GitHub](https://github.com/timdixon82/AccessVocaster).

## Licence

Apache License 2.0. See [LICENSE](LICENSE).
