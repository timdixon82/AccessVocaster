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
- The current Mac build needs libusb and the Xcode command-line tools to build, and uses the system Python at /usr/bin/python3. A relocatable build is planned.
- Pending: a packaged install. Today the app must be built from source. A ready-made macOS package, so that you do not need to build it, is planned (step 6 of the build plan). This text will be reworded when that lands.
- The app is ad-hoc signed only. It is not notarised.

## Privacy

No data leaves your computer. The app has no network code. It stores your settings on your Mac only. It does not record or send audio. Do not paste logs that contain device names or serial numbers into a public issue.

## Build and test

You need macOS, the Xcode command-line tools and libusb (for example from Homebrew).

Run the platform-neutral Python tests (the prototype; being replaced by the Rust core):

    python3 -m unittest discover -s tests -v

The Rust crates are `vocaster-protocol` (packet encode, reply checks, capability table, snapshot parser) and `accessvocaster-core` (state model, announcement policy, reminders, settings). They need the Rust toolchain named in `rust-toolchain.toml`; rustup installs it on first use. Run these from the repository root:

    cargo test --locked --all-targets
    cargo test --locked --doc
    cargo fmt --all -- --check
    cargo clippy --locked --all-targets -- -D warnings
    bash scripts/check-rust-rules.sh

The `fuzz/` folder holds cargo-fuzz targets outside the main build. To build them, run `cargo build --manifest-path fuzz/Cargo.toml --bins`.

Build only the device reader:

    mkdir -p build
    clang -O2 -Wall -Wextra -Werror $(pkg-config --cflags libusb-1.0) src/vocaster_usb.c $(pkg-config --libs libusb-1.0) -o build/vocaster-usb
    ./build/vocaster-usb --watch

The reader prints one JSON line per change. Stop it with Control-C. If it reports the control interface is busy, close Vocaster Hub.

Build the Mac menu-bar app, which also generates its tones on your machine:

    ./macos/build.sh

The default build contains no speech files. The app then speaks at run time with your own Mac's system voice. To cache speech inside the app for your own use only, run `./macos/build.sh --with-local-speech`. Never share an app built that way.

On first launch the app is silent until you choose an announcement output from its menu. No login item is installed.

## Release gates

- A release build must not contain Apple-generated speech. Build releases with `./macos/build.sh` and no flags, and check that the app has no `speech` folder in its Resources.

## More documents

- [DESIGN.md](DESIGN.md): design notes and hardware findings.
- [docs/protocol-facts.md](docs/protocol-facts.md): the device facts the reader uses.

## Credits and cross-checks

Protocol facts were cross-checked against the Linux driver, which is a source for checking, not a base for this code: [Linux Scarlett2 mixer driver](https://github.com/torvalds/linux/blob/master/sound/usb/mixer_scarlett2.c). Also useful: [Vocaster notes in alsa-scarlett-gui](https://github.com/geoffreybennett/alsa-scarlett-gui/blob/master/docs/iface-vocaster.md). See [NOTICE](NOTICE).

## Licence

Apache License 2.0. See [LICENSE](LICENSE).
