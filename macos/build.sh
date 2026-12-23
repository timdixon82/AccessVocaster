#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
app="build/Vocaster Feedback.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
clang -O2 -Wall -Wextra -Werror $(pkg-config --cflags libusb-1.0) src/vocaster_usb.c $(pkg-config --libs libusb-1.0) -o build/vocaster-usb
cp macos/Info.plist "$app/Contents/Info.plist"
cp build/vocaster-usb src/backend.py src/feedback.py "$app/Contents/Resources/"
python3 macos/create_cues.py "$app/Contents/Resources"
# Apple-generated speech must never ship. Cache it only on request, for your own use.
if [ "${1:-}" = "--with-local-speech" ]; then
  python3 macos/create_speech.py build/speech
  mkdir -p "$app/Contents/Resources/speech"
  cp build/speech/*.aiff "$app/Contents/Resources/speech/"
fi
swiftc -swift-version 5 -O src/MacApp.swift -framework AppKit -framework CoreAudio -o "$app/Contents/MacOS/VocasterFeedback"
codesign --force --sign - "$app"
echo "$app"
