#!/bin/bash
# Makes a build of Portal for the iPhone and the iPad for TestFlight, and uploads it when you ask for it.
#
# Usage: Config/testflight.sh <version> [--upload]
# Without --upload it makes and checks the build, and nothing goes to Apple.
#
# This Mac needs Xcode with the login of the developer account, as for Config/release-builds.sh. That
# login also does the upload, so no key of App Store Connect is necessary.
# For crash reports with files and lines, it needs the same Sentry tool and token as Config/release.sh.
#
# App Store Connect takes each build number only one time for a version. The number is the count of
# the commits, so a second build of the same version needs a new commit.

set -euo pipefail

VERSION="${1:?Give the version, for example: Config/testflight.sh 0.9.2}"
MODE="${2:-}"
SENTRY_ORGANIZATION="portal-and-haven"
SENTRY_PROJECT="portal-and-haven"
SENTRY_TOKEN_ITEM="${SENTRY_TOKEN_ITEM:-portal-and-haven-sentry}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
COMMIT="$(git -C "$ROOT" rev-parse HEAD)"
BUILD="$(git -C "$ROOT" rev-list --count HEAD)"

if [ -n "$MODE" ] && [ "$MODE" != "--upload" ]; then
    echo "Unknown option $MODE. The only option is --upload."
    exit 1
fi

"$ROOT/Config/check-release-folder.sh" "$COMMIT"

if [ "$MODE" = "--upload" ]; then
    git -C "$ROOT" fetch --quiet origin
    if ! git -C "$ROOT" merge-base --is-ancestor "$COMMIT" origin/main; then
        echo "Push this commit to main first. The source of a build that other people get must be on GitHub."
        exit 1
    fi
fi

OUT="$(mktemp -d)"
UPLOAD_TO_TESTFLIGHT="no"
if [ "$MODE" = "--upload" ]; then
    UPLOAD_TO_TESTFLIGHT="yes"
fi

echo "Portal $VERSION, build $BUILD, from commit ${COMMIT:0:7}"
VERSION="$VERSION" BUILD_NUMBER="$BUILD" UPLOAD_TO_TESTFLIGHT="$UPLOAD_TO_TESTFLIGHT" RELEASE_COMMIT="$COMMIT" "$ROOT/Config/release-builds.sh" "$OUT" testflight

if [ "$MODE" != "--upload" ]; then
    echo "Nothing is uploaded. The build is $OUT/Portal-TestFlight.ipa"
    exit 0
fi

SENTRY_TOKEN="$(security find-generic-password -s "$SENTRY_TOKEN_ITEM" -w 2> /dev/null || true)"

SENTRY_HAS_THE_SYMBOLS="no"

if [ -n "$SENTRY_TOKEN" ] && command -v sentry-cli > /dev/null; then
    if SENTRY_AUTH_TOKEN="$SENTRY_TOKEN" sentry-cli debug-files upload \
        --org "$SENTRY_ORGANIZATION" --project "$SENTRY_PROJECT" "$OUT/PortalPhone.xcarchive/dSYMs"; then
        SENTRY_HAS_THE_SYMBOLS="yes"
    else
        echo "Warning: the debug symbols did not go to Sentry."
    fi
else
    echo "Warning: no upload of the debug symbols to Sentry. Install sentry-cli and add the Keychain item $SENTRY_TOKEN_ITEM."
fi

echo "Uploaded. App Store Connect shows the build in the tab TestFlight after Apple processed it."

# The folder takes more than 4 GB. Nobody can make the same debug symbols again.
if [ "$SENTRY_HAS_THE_SYMBOLS" = "yes" ]; then
    rm -rf "$OUT"
else
    echo "The debug symbols are in $OUT/PortalPhone.xcarchive. Delete $OUT when Sentry has them."
fi
