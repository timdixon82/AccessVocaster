#!/bin/sh
# Makes the disk image and its checksum file from the built app.
#   sh packaging/macos/make-dmg.sh
# Output: build/dist/AccessVocaster-<version>-arm64.dmg and the same name with
# .sha256 added. The image holds the app, a link to Applications for the drag,
# a text file that points to the README first-open steps, and a Licences folder
# (NOTICE, the libusb licence text and the libusb source address) outside the
# .app. No installer scripts. The name carries the architecture, so an untested
# slice is never shipped unlabelled.
set -eu
here="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=config.sh
. "$here/config.sh"
# shellcheck source=libusb.lock
. "$here/libusb.lock"
cd "$here/../.."
app="build/package/$APP_NAME.app"
if [ ! -d "$app" ]; then echo "FAIL: build the app first (build-bundle.sh)." >&2; exit 1; fi
if [ ! -f build/libusb/COPYING ]; then echo "FAIL: build/libusb/COPYING is missing; remove build/libusb and rebuild." >&2; exit 1; fi
version="$(tr -d '[:space:]' < VERSION)"
name="$APP_NAME-$version-$ARCH"
rm -rf build/dmg-staging build/dist
mkdir -p build/dmg-staging build/dist
ditto "$app" "build/dmg-staging/$APP_NAME.app"
ln -s /Applications build/dmg-staging/Applications
# LGPL 2.1: the licence, the notices and the source address travel with every copy.
mkdir build/dmg-staging/Licences
cp NOTICE build/dmg-staging/Licences/NOTICE.txt
cp build/libusb/COPYING build/dmg-staging/Licences/libusb-COPYING.txt
cat > build/dmg-staging/Licences/libusb-source.txt <<EOF
AccessVocaster includes libusb $LIBUSB_VERSION (LGPL-2.1 or later).
Source code: $LIBUSB_URL
SHA-256: $LIBUSB_SHA256
Build script: https://github.com/timdixon82/AccessVocaster/blob/main/packaging/macos/build-libusb.sh
Replacement steps are in NOTICE.txt.
EOF
cat > build/dmg-staging/READ-ME-FIRST.txt <<EOF
AccessVocaster $version, for Apple silicon Macs only (arm64; there is no Intel build), macOS $MIN_MACOS or later.

1. Drag AccessVocaster into the Applications folder.
2. This app is not notarised, so macOS asks before the first open. The steps
   are in the README, in the section "Install and first open":
   https://github.com/timdixon82/AccessVocaster#install-and-first-open
3. Check this file against the .sha256 file beside it. In the folder that
   holds both files, run:
   shasum -a 256 -c <the dmg file name>.sha256
4. Licences and the libusb source address are in the Licences folder.

This package has not yet been tested on a clean machine.
EOF
hdiutil create -quiet -volname "$APP_NAME $version" -srcfolder build/dmg-staging -format UDZO -fs HFS+ -ov "build/dist/$name.dmg"
sh "$here/check-dmg.sh" "build/dist/$name.dmg"
(cd build/dist && shasum -a 256 "$name.dmg" > "$name.dmg.sha256")
cat "build/dist/$name.dmg.sha256"
