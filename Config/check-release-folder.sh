#!/bin/bash
# Checks that a release of this folder has only what the commit has. Config/release.sh and
# Config/testflight.sh run it at their start and again before something goes out.
#
# Usage: Config/check-release-folder.sh [commit]
# With a commit, the folder must still have that commit.
#
# Git does not show a change of a file that .gitignore names. Two of those files go into the apps: the
# terminal engine in HavenKit/Vendor and Config/Signing.local.xcconfig. So this script looks at them too.

set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
COMMIT="${1:-}"
SIGNING="$ROOT/Config/Signing.local.xcconfig"
CHECKSUM="$ROOT/Config/ghostty-vt.sha256"

if [ -n "$(git -C "$ROOT" status --porcelain)" ]; then
    echo "The folder has changes that are not in a commit."
    exit 1
fi

if [ -n "$COMMIT" ] && [ "$(git -C "$ROOT" rev-parse HEAD)" != "$COMMIT" ]; then
    echo "The folder has a different commit than ${COMMIT:0:7}."
    exit 1
fi

if [ "$("$ROOT/Config/ghostty-vt.sh" --checksum)" != "$(cat "$CHECKSUM")" ]; then
    echo "The terminal engine in HavenKit/Vendor is not the one of Config/ghostty-vt.sha256."
    echo "If you did not build it again yourself, remove HavenKit/Vendor and run Config/ghostty-vt.sh. Then write"
    echo "the new checksum with: Config/ghostty-vt.sh --checksum > Config/ghostty-vt.sha256"
    exit 1
fi

if [ -f "$SIGNING" ]; then
    OTHER="$(sed -E 's://.*$::; /^[[:space:]]*$/d; /^[[:space:]]*DEVELOPMENT_TEAM[[:space:]]*=/d' "$SIGNING")"
    if [ -n "$OTHER" ]; then
        echo "Config/Signing.local.xcconfig changes more than the developer team:"
        echo "$OTHER"
        exit 1
    fi
fi
