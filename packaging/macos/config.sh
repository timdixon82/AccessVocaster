# shellcheck shell=sh disable=SC2034
# Shared constants for the macOS packaging scripts. Sourced, never run.

# PLACEHOLDER bundle identifier. Neutral and tied to the project name, not to
# any person's domain (architecture section 8). Tim sets the final value. It
# must not change once users have turned on Launch at login, because the login
# item is registered under this identifier. check-bundle.sh compares the
# built Info.plist with this one constant. The Swift code also names it for
# the cache folder (macos/Sources); change those with this value.
BUNDLE_ID="org.accessvocaster.app"

# The oldest macOS the app supports (Q19). Stated in Info.plist and README.
MIN_MACOS="13.0"

# arm64 only until an x86_64 slice has been built and run on an Intel Mac or
# under Rosetta. The file names carry this, so an untested slice is never
# shipped unlabelled.
ARCH="arm64"

APP_NAME="AccessVocaster"
