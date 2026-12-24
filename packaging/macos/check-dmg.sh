#!/bin/sh
# Checks that the disk image carries the licence files, outside the .app.
#   sh packaging/macos/check-dmg.sh <dmg>
# Mounts the image read-only, lists the files, and detaches. Exit 1 on any miss.
set -u
if [ "$#" -ne 1 ] || [ ! -f "$1" ]; then echo "Usage: sh packaging/macos/check-dmg.sh <dmg>" >&2; exit 2; fi
mnt="$(mktemp -d "${TMPDIR:-/tmp}/av-dmg.XXXXXX")"
if ! hdiutil attach -quiet -readonly -nobrowse -noverify -mountpoint "$mnt" "$1"; then
  echo "FAIL: could not mount $1"; rmdir "$mnt"; exit 1
fi
status=0
for f in Licences/NOTICE.txt Licences/libusb-COPYING.txt Licences/libusb-source.txt READ-ME-FIRST.txt; do
  if [ -s "$mnt/$f" ]; then echo "PASS: dmg holds $f"; else echo "FAIL: dmg lacks $f"; status=1; fi
done
grep -q 'GNU LESSER GENERAL PUBLIC LICENSE' "$mnt/Licences/libusb-COPYING.txt" 2>/dev/null || { echo "FAIL: libusb-COPYING.txt is not the LGPL text."; status=1; }
grep -q 'libusb-1.0.30.tar.bz2' "$mnt/Licences/libusb-source.txt" 2>/dev/null || { echo "FAIL: libusb-source.txt lacks the source URL."; status=1; }
hdiutil detach -quiet "$mnt" || hdiutil detach -quiet -force "$mnt"
rmdir "$mnt" 2>/dev/null
exit "$status"
