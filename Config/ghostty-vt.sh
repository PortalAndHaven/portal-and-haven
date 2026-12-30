#!/bin/bash
# Builds libghostty-vt, the terminal engine of Ghostty, as an XCFramework in HavenKit/Vendor.
# HavenKit uses it as a binary target. The build needs Zig 0.17. Only this script needs Zig.
# COMMIT pins the source, so a moved tag cannot change what we build.
#
# Usage: Config/ghostty-vt.sh [--checksum]
# --checksum builds nothing and prints the checksum of the library in HavenKit/Vendor. A release compares
# it with Config/ghostty-vt.sha256, so nobody can change the library with no trace in git. Two builds of one
# commit have the same machine code, but not the same checksum. So write the new one after each build for a
# release: Config/ghostty-vt.sh --checksum > Config/ghostty-vt.sha256

set -euo pipefail

VERSION="vt-1.0.2"
COMMIT="573c4a21e02311ae87844af26b6a7a179f82858e"
SOURCE="https://github.com/ghostty-org/ghostty.git"

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
VENDOR="$ROOT/HavenKit/Vendor"
TARGET="$VENDOR/ghostty-vt.xcframework"
STAMP="$VENDOR/ghostty-vt.commit"

if [ "${1:-}" = "--checksum" ]; then
    cd "$TARGET"
    find . \( -type f -o -type l \) -print0 | LC_ALL=C sort -z | xargs -0 shasum -a 256 | shasum -a 256 | cut -d ' ' -f 1
    exit 0
fi

if [ -d "$TARGET" ] && [ "$(cat "$STAMP" 2>/dev/null)" = "$COMMIT" ]; then
    echo "libghostty-vt $VERSION is already in HavenKit/Vendor."
    exit 0
fi

if ! command -v zig >/dev/null; then
    echo "Zig 0.17 is not installed. Install it with: brew install zig" >&2
    exit 1
fi

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

echo "Download Ghostty $VERSION..."
git clone --quiet --depth 1 --branch "$VERSION" "$SOURCE" "$WORK/ghostty" 2>/dev/null

ACTUAL="$(git -C "$WORK/ghostty" rev-parse 'HEAD^{commit}')"
if [ "$ACTUAL" != "$COMMIT" ]; then
    echo "The tag $VERSION points to $ACTUAL, not to $COMMIT. Stop." >&2
    exit 1
fi

# Zig 0.17.1 crashes when it downloads a package in the middle of a build. So all packages come first.
echo "Download the packages of Ghostty..."
(cd "$WORK/ghostty" && zig build --fetch=all)

echo "Build libghostty-vt. This takes about two minutes..."
(cd "$WORK/ghostty" && zig build -Demit-lib-vt -Demit-xcframework=true -Doptimize=ReleaseFast)

mkdir -p "$VENDOR"
rm -rf "$TARGET"
cp -R "$WORK/ghostty/zig-out/lib/ghostty-vt.xcframework" "$TARGET"
echo "$COMMIT" > "$STAMP"

echo "libghostty-vt $VERSION is in HavenKit/Vendor."
