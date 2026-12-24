#!/bin/sh
# Builds the Mac app for local use: the Rust core as a static library linked
# into the app, and the reader helper inside the bundle. No Python, no
# Homebrew path in this script. The reader links the system libusb through
# pkg-config; a relocatable, pinned libusb comes with the packaging step.
#   sh macos/build.sh          build the app into build/AccessVocaster.app
#   sh macos/build.sh test     build and run the Swift tests
set -eu
cd "$(dirname "$0")/.."
# The oldest macOS the app supports (Q19). Rust and Swift are built for it.
export MACOSX_DEPLOYMENT_TARGET=13.0
target="arm64-apple-macos13.0"  # Apple silicon only, by decision
# CodeQL tracing only: SWIFTC may name the real compiler, because macOS strips
# the tracer from the /usr/bin shim. SWIFTFLAGS adds compiler flags (CodeQL's
# Swift reader cannot load a precompiled bridging header). Both are unset for
# the product build.
swiftc="${SWIFTC:-swiftc}"
extra="${SWIFTFLAGS:-}"
frameworks="-framework AppKit -framework Foundation -framework AVFoundation -framework CoreAudio -framework AudioToolbox -framework Carbon -framework ServiceManagement"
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
  "$swiftc" -swift-version 5 -O -target "$target" -import-objc-header "$header" $extra "$@" macos/Tests/main.swift macos/Tests/Step4cTests.swift \
    -L "$lib" -laccessvocaster_ffi $frameworks -o build/swift-tests
  exec build/swift-tests
fi

app="build/AccessVocaster.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Helpers"
cargo build --locked --release -p vocaster-reader --features rusb
cp target/release/accessvocaster-reader "$app/Contents/Helpers/"
cp macos/Info.plist "$app/Contents/Info.plist"
"$swiftc" -swift-version 5 -O -target "$target" -import-objc-header "$header" $extra macos/Sources/*.swift \
  -L "$lib" -laccessvocaster_ffi $frameworks -o "$app/Contents/MacOS/AccessVocaster"
# Inside out: the helper first, then the app. Never --deep.
codesign --force --sign - "$app/Contents/Helpers/accessvocaster-reader"
codesign --force --sign - "$app"
echo "$app"
