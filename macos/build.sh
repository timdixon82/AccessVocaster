#!/bin/sh
# Builds the Mac app for local use: the Rust core as a static library linked
# into the app, and the reader helper inside the bundle. No Python, no
# Homebrew path in this script. The reader links the system libusb through
# pkg-config; a relocatable, pinned libusb comes with the packaging step.
#   sh macos/build.sh          build the app into build/AccessVocaster.app
#   sh macos/build.sh test     build and run the Swift tests
set -eu
cd "$(dirname "$0")/.."
cargo build --locked --release -p accessvocaster-ffi
lib=target/release
header=crates/accessvocaster-ffi/include/accessvocaster.h
mkdir -p build

if [ "${1:-}" = "test" ]; then
  # Everything except main.swift, plus the test runner.
  set --
  for f in macos/Sources/*.swift; do
    case "$f" in */main.swift) ;; *) set -- "$@" "$f" ;; esac
  done
  swiftc -swift-version 5 -O -import-objc-header "$header" "$@" macos/Tests/main.swift \
    -L "$lib" -laccessvocaster_ffi -framework AppKit -framework Foundation -o build/swift-tests
  exec build/swift-tests
fi

app="build/AccessVocaster.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Helpers"
cargo build --locked --release -p vocaster-reader --features rusb
cp target/release/accessvocaster-reader "$app/Contents/Helpers/"
cp macos/Info.plist "$app/Contents/Info.plist"
swiftc -swift-version 5 -O -import-objc-header "$header" macos/Sources/*.swift \
  -L "$lib" -laccessvocaster_ffi -framework AppKit -framework Foundation -o "$app/Contents/MacOS/VocasterFeedback"
# Inside out: the helper first, then the app. Never --deep.
codesign --force --sign - "$app/Contents/Helpers/accessvocaster-reader"
codesign --force --sign - "$app"
echo "$app"
