#!/bin/bash
# Builds libghostty-vt, the terminal engine of Ghostty, as an XCFramework in HavenKit/Vendor.
# HavenKit uses it as a binary target. The build needs Zig 0.17. Only this script needs Zig.
# COMMIT pins the source, so a moved tag cannot change what we build.

set -euo pipefail

VERSION="vt-1.0.2"
COMMIT="573c4a21e02311ae87844af26b6a7a179f82858e"
SOURCE="https://github.com/ghostty-org/ghostty.git"

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
VENDOR="$ROOT/HavenKit/Vendor"
TARGET="$VENDOR/ghostty-vt.xcframework"
STAMP="$VENDOR/ghostty-vt.commit"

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

echo "Build libghostty-vt. This takes about two minutes..."
(cd "$WORK/ghostty" && zig build -Demit-lib-vt -Demit-xcframework=true -Doptimize=ReleaseFast)

mkdir -p "$VENDOR"
rm -rf "$TARGET"
cp -R "$WORK/ghostty/zig-out/lib/ghostty-vt.xcframework" "$TARGET"
echo "$COMMIT" > "$STAMP"

echo "libghostty-vt $VERSION is in HavenKit/Vendor."
