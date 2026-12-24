#!/bin/sh
# Builds the relocatable Mac app bundle (Apple silicon, arm64 only) with the pinned libusb.
#   sh packaging/macos/build-bundle.sh          release bundle: build/package/AccessVocaster.app
#   sh packaging/macos/build-bundle.sh test     test stage: build/package-test/ holds a reader
#                                               built with the sim feature, for the smoke test only
# The reader is linked against the pinned libusb only: pkg-config is pointed at
# that build and nowhere else, so Homebrew's libusb on a hosted runner is never
# found. check-bundle.sh proves the result. Signing is ad hoc, inside out, never
# --deep. The hardened runtime stays OFF until Q29 is decided.
set -eu
here="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=config.sh
. "$here/config.sh"
cd "$here/../.."
mode="${1:-release}"
case "$mode" in release | test) ;; *) echo "Usage: sh packaging/macos/build-bundle.sh [release|test]" >&2; exit 2 ;; esac
if [ "$(uname -m)" != "$ARCH" ]; then echo "FAIL: this build is for $ARCH and this machine is $(uname -m)." >&2; exit 1; fi

export MACOSX_DEPLOYMENT_TARGET="$MIN_MACOS"
root="$(pwd)"
libusb="$root/build/libusb"
version="$(tr -d '[:space:]' < VERSION)"

if [ ! -f "$libusb/lib/libusb-1.0.0.dylib" ]; then
  rm -rf "$libusb"
  sh packaging/macos/build-libusb.sh "$libusb"
fi

# Reader: the pinned libusb only. PKG_CONFIG_LIBDIR replaces the default search
# path, so no other libusb.pc can be found. The rpath lets the reader find
# Contents/Frameworks from Contents/Helpers.
features="rusb"
if [ "$mode" = "test" ]; then features="rusb,sim"; fi
PKG_CONFIG_LIBDIR="$libusb/lib/pkgconfig" PKG_CONFIG_PATH="" \
  cargo rustc --locked --release -p vocaster-reader --features "$features" --bin accessvocaster-reader --target-dir "build/reader-$mode" \
  -- -C link-arg=-Wl,-rpath,@loader_path/../Frameworks
reader="build/reader-$mode/release/accessvocaster-reader"

if [ "$mode" = "test" ]; then
  stage="build/package-test"
  rm -rf "$stage"
  mkdir -p "$stage/Helpers" "$stage/Frameworks"
  cp "$reader" "$stage/Helpers/"
  cp "$libusb/lib/libusb-1.0.0.dylib" "$stage/Frameworks/"
  codesign --force --sign - "$stage/Frameworks/libusb-1.0.0.dylib"
  codesign --force --sign - "$stage/Helpers/accessvocaster-reader"
  echo "$stage"
  exit 0
fi

# The app. Same flags as macos/build.sh. Keep the framework list in step with it.
target="$ARCH-apple-macos$MIN_MACOS"
frameworks="-framework AppKit -framework Foundation -framework AVFoundation -framework CoreAudio -framework AudioToolbox -framework Carbon -framework ServiceManagement"
cargo build --locked --release -p accessvocaster-ffi
header=crates/accessvocaster-ffi/include/accessvocaster.h
app="build/package/$APP_NAME.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Helpers" "$app/Contents/Frameworks"
# shellcheck disable=SC2086
swiftc -swift-version 5 -O -target "$target" -import-objc-header "$header" macos/Sources/*.swift \
  -L target/release -laccessvocaster_ffi $frameworks -o "$app/Contents/MacOS/$APP_NAME"
cp "$reader" "$app/Contents/Helpers/"
cp "$libusb/lib/libusb-1.0.0.dylib" "$app/Contents/Frameworks/"

# Info.plist: the identifier comes from config.sh, the version from VERSION.
plist="$app/Contents/Info.plist"
cp macos/Info.plist "$plist"
plutil -replace CFBundleIdentifier -string "$BUNDLE_ID" "$plist"
plutil -replace CFBundleVersion -string "$version" "$plist"
plutil -replace CFBundleShortVersionString -string "$version" "$plist"
plutil -replace LSMinimumSystemVersion -string "$MIN_MACOS" "$plist"
plutil -lint "$plist"

# Ad-hoc signing, inside out: libusb, the helper, then the app. Never --deep.
# Hardened runtime is not enabled (no --options runtime) until Q29 is decided.
codesign --force --sign - "$app/Contents/Frameworks/libusb-1.0.0.dylib"
codesign --force --sign - "$app/Contents/Helpers/accessvocaster-reader"
codesign --force --sign - "$app"
echo "$app"
