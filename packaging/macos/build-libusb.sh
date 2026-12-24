#!/bin/sh
# Builds the pinned libusb for macOS (arm64) from the official release tarball.
#   sh packaging/macos/build-libusb.sh <output-dir>
# The tarball is downloaded into a fresh folder, checked against the SHA-256 in
# libusb.lock (a mismatch stops the build), unpacked and built there, and
# installed into <output-dir>. The dynamic library is given the install name
# @rpath/libusb-1.0.0.dylib so the app bundle can carry it. This script is the
# "build script" that NOTICE points to for the LGPL source offer.
# shortcut: arm64 only; add an x86_64 build and a lipo step when that slice is tested.
set -eu
here="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=config.sh
. "$here/config.sh"
# shellcheck source=libusb.lock
. "$here/libusb.lock"

if [ "$#" -ne 1 ]; then echo "Usage: sh packaging/macos/build-libusb.sh <output-dir>" >&2; exit 2; fi
mkdir -p "$1"
out="$(cd "$1" && pwd)"
if [ -n "$(ls -A "$out")" ]; then echo "FAIL: $out is not empty." >&2; exit 1; fi
if [ "$(uname -m)" != "$ARCH" ]; then echo "FAIL: this build is for $ARCH and this machine is $(uname -m)." >&2; exit 1; fi

work="$(mktemp -d "${TMPDIR:-/tmp}/libusb-build.XXXXXX")"
trap 'rm -rf "$work"' EXIT
mkdir "$work/download" "$work/src" "$work/obj"

tarball="$work/download/libusb-$LIBUSB_VERSION.tar.bz2"
curl --fail --silent --show-error --location --proto '=https' --tlsv1.2 --output "$tarball" "$LIBUSB_URL"
actual="$(shasum -a 256 "$tarball" | awk '{print $1}')"
if [ "$actual" != "$LIBUSB_SHA256" ]; then
  echo "FAIL: libusb tarball checksum mismatch." >&2
  echo "  expected $LIBUSB_SHA256" >&2
  echo "  got      $actual" >&2
  exit 1
fi
echo "libusb $LIBUSB_VERSION tarball checksum matches libusb.lock."

# The tarball holds one top-level folder, libusb-<version>.
tar -xjf "$tarball" -C "$work/src"

export MACOSX_DEPLOYMENT_TARGET="$MIN_MACOS"
export CC="clang -arch $ARCH"
export CFLAGS="-O2 -mmacosx-version-min=$MIN_MACOS"
export LDFLAGS="-mmacosx-version-min=$MIN_MACOS"
(
  cd "$work/obj"
  # pipe2 is only in the newest SDKs; forbid it so the library runs on the oldest supported macOS.
  ac_cv_func_pipe2=no "$work/src/libusb-$LIBUSB_VERSION/configure" --prefix="$out" --disable-static --enable-shared --disable-examples-build --disable-tests-build
  make -j "$(sysctl -n hw.ncpu)"
  make install
)

# The licence text from the verified tarball; make-dmg.sh ships it with the image.
cp "$work/src/libusb-$LIBUSB_VERSION/COPYING" "$out/COPYING"

lib="$out/lib/libusb-1.0.0.dylib"
if [ ! -f "$lib" ]; then echo "FAIL: expected $lib after the build." >&2; ls "$out/lib" >&2; exit 1; fi
install_name_tool -id "@rpath/libusb-1.0.0.dylib" "$lib"
# The change invalidates the signature; the bundle script signs it again.
echo "Built libusb $LIBUSB_VERSION into $out"
