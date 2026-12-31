#!/bin/bash
# Makes a release of Haven and of Portal for the Mac, and publishes it on GitHub.
# A release has one disk image for each app. Each disk image has a signature and the check of
# Apple (notarization). A release also has one update list for each app, for its update check.
#
# Usage: Config/release.sh <version> [--test]
# --test makes the same files and publishes nothing. Only then the files stay on this Mac.
#
# This Mac needs:
# - Xcode with the login of the developer account, as for Config/release-builds.sh
# - the certificate "Developer ID Application" of the team, for the signature of a disk image
# - a notary login in the Keychain, made with `xcrun notarytool store-credentials`.
#   NOTARY_PROFILE is its name.
# - the private key of the updates in the Keychain. UPDATE_KEY_ACCOUNT is its account.
# - the gh tool with a login that can write to the repository
# - for crash reports with files and lines: the sentry-cli tool, and a token of the Sentry
#   organization in the Keychain. SENTRY_TOKEN_ITEM is the name of that Keychain item.
# - for the update of the recipes in Homebrew: what the top of Config/homebrew.sh lists
#
# The script also builds Portal for the iPhone with the same version, for the registered devices
# of the team. That app is no part of the release on GitHub.
#
# The release notes of a version are in Config/ReleaseNotes/<version>.md. The page of the release
# on GitHub and the update window of the apps show them.
#
# The apps read their update list from the newest release.
# So each release is a normal release, also a test version: the address "releases/latest" of GitHub
# skips a pre-release. A published release of this repository cannot change anymore. So the update
# lists go to GitHub together with the disk images, when the script makes the release.

set -euo pipefail

VERSION="${1:?Give the version, for example: Config/release.sh 0.0.1}"
MODE="${2:-}"
REPOSITORY="PortalAndHaven/portal-and-haven"
NOTARY_PROFILE="${NOTARY_PROFILE:-nexus-notary}"
UPDATE_KEY_ACCOUNT="${UPDATE_KEY_ACCOUNT:-portal-and-haven}"
SENTRY_ORGANIZATION="portal-and-haven"
SENTRY_PROJECT="portal-and-haven"
SENTRY_TOKEN_ITEM="${SENTRY_TOKEN_ITEM:-portal-and-haven-sentry}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
NOTES="$ROOT/Config/ReleaseNotes/$VERSION.md"
COMMIT="$(git -C "$ROOT" rev-parse HEAD)"
# The update check compares this number, so each release needs a higher one.
BUILD="$(git -C "$ROOT" rev-list --count HEAD)"
LSREGISTER=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister

if [ -n "$MODE" ] && [ "$MODE" != "--test" ]; then
    echo "Unknown option $MODE. The only option is --test."
    exit 1
fi

if [ ! -f "$NOTES" ]; then
    echo "Write the release notes first: $NOTES"
    exit 1
fi

"$ROOT/Config/check-release-folder.sh" "$COMMIT"

# The tests and the builds take some minutes, and they read the files of this folder. The tag of the
# release names the commit of the start. So a change of the folder in that time stops the release.
stop_after_a_change() {
    if ! "$ROOT/Config/check-release-folder.sh" "$COMMIT"; then
        echo "The folder changed during the release. Nothing is published. Start again with commit ${COMMIT:0:7}."
        exit 1
    fi
}

if [ "$MODE" != "--test" ]; then
    git -C "$ROOT" fetch --quiet origin
    if ! git -C "$ROOT" merge-base --is-ancestor "$COMMIT" origin/main; then
        echo "Push this commit to main first. The tag of the release must name a commit on GitHub."
        exit 1
    fi
    if gh release view "v$VERSION" --repo "$REPOSITORY" > /dev/null 2>&1; then
        echo "The release v$VERSION exists already."
        exit 1
    fi
fi

# Some tests have control characters in their names. The terminal answers those as if a program asked
# it something. The shell then gets the answers as typed text after the release.
swift test --package-path "$ROOT/HavenKit" 2>&1 | LC_ALL=C tr -d '\000-\010\013-\037'

WORK="$(mktemp -d)"
mkdir -p "$WORK/release"

VERSION="$VERSION" BUILD_NUMBER="$BUILD" "$ROOT/Config/release-builds.sh" "$WORK/build" haven portal iphone

GENERATE_APPCAST="$WORK/build/DerivedData/SourcePackages/artifacts/sparkle/Sparkle/bin/generate_appcast"

public_key() {
    unzip -p "$WORK/build/$1.zip" "$1.app/Contents/Info.plist" | plutil -extract SUPublicEDKey raw -o - - 2> /dev/null || true
}

# A release with no public key of the updates can never update.
for app in Haven Portal; do
    if [ -z "$(public_key "$app")" ]; then
        echo "$app has no public key of the updates. Set UPDATE_PUBLIC_KEY in Config/Signing.xcconfig."
        exit 1
    fi
done

# macOS knows each app that it sees as an app that can open. See Config/release-builds.sh.
forget() {
    if [ -e "$1" ]; then
        # An app can hold a second app, such as the updater of Sparkle. macOS knows that one too.
        find "$1" -depth -name "*.app" -exec "$LSREGISTER" -u {} \; > /dev/null 2>&1 || true
        rm -rf "$1"
    fi
    "$LSREGISTER" -u "$1" > /dev/null 2>&1 || true
}

disk_image() {
    local app="$1"
    local folder="$WORK/image/$app"
    local image="$WORK/release/$app.dmg"

    echo "Disk image of $app..."
    mkdir -p "$folder/.background"
    ditto -x -k "$WORK/build/$app.zip" "$folder"
    ln -s /Applications "$folder/Applications"
    cp "$ROOT/Config/DiskImage/$app-background.tiff" "$folder/.background/background.tiff"
    cp "$ROOT/Config/DiskImage/$app-DS_Store" "$folder/.DS_Store"
    hdiutil create -volname "$app" -srcfolder "$folder" -ov -format UDZO "$image"
    forget "$folder/$app.app"
    codesign --sign "Developer ID Application" --timestamp "$image"

    echo "The check of Apple for $app.dmg..."
    xcrun notarytool submit "$image" --keychain-profile "$NOTARY_PROFILE" --wait
    xcrun stapler staple "$image"
    spctl --assess --type open --context context:primary-signature --verbose=2 "$image"
}

update_list() {
    local app="$1"
    local list="$2"
    local folder="$WORK/lists/$app"

    mkdir -p "$folder"
    cp "$WORK/release/$app.dmg" "$folder/"
    # generate_appcast takes the release notes from a file with the name of the disk image.
    cp "$NOTES" "$folder/$app.md"
    "$GENERATE_APPCAST" \
        --account "$UPDATE_KEY_ACCOUNT" \
        --download-url-prefix "https://github.com/$REPOSITORY/releases/download/v$VERSION/" \
        --embed-release-notes \
        -o "$WORK/release/$list" \
        "$folder"

    # The app takes only a list with a signature that fits its public key (SURequireSignedFeed). With a
    # wrong list, no installed app finds an update anymore.
    swift "$ROOT/Config/check-update-list.swift" "$WORK/release/$list" "$(public_key "$app")"
}

stop_after_a_change
disk_image Haven
disk_image Portal
update_list Haven haven-appcast.xml
update_list Portal portal-appcast.xml

if [ "$MODE" = "--test" ]; then
    echo "Nothing is published. The files are in $WORK/release, and Portal for the iPhone is $WORK/build/Portal.ipa"
    exit 0
fi

# A crash report in Sentry shows files and lines only with the debug symbols of this build.
# Without the token or the tool, the release goes on with no upload.
SENTRY_TOKEN="$(security find-generic-password -s "$SENTRY_TOKEN_ITEM" -w 2> /dev/null || true)"

SENTRY_HAS_THE_SYMBOLS="no"

if [ -n "$SENTRY_TOKEN" ] && command -v sentry-cli > /dev/null; then
    if SENTRY_AUTH_TOKEN="$SENTRY_TOKEN" sentry-cli debug-files upload \
        --org "$SENTRY_ORGANIZATION" --project "$SENTRY_PROJECT" \
        "$WORK/build/Haven.xcarchive/dSYMs" "$WORK/build/Portal.xcarchive/dSYMs" "$WORK/build/PortalPhone.xcarchive/dSYMs"; then
        SENTRY_HAS_THE_SYMBOLS="yes"
    else
        echo "Warning: the debug symbols did not go to Sentry. The release goes on."
    fi
else
    echo "Warning: no upload of the debug symbols to Sentry. Install sentry-cli and add the Keychain item $SENTRY_TOKEN_ITEM."
fi

stop_after_a_change

# gh gives the four files to GitHub before it publishes the release. After that moment the
# release cannot change anymore.
gh release create "v$VERSION" \
    "$WORK/release/Haven.dmg" "$WORK/release/Portal.dmg" \
    "$WORK/release/haven-appcast.xml" "$WORK/release/portal-appcast.xml" \
    --repo "$REPOSITORY" \
    --target "$COMMIT" \
    --title "Portal and Haven $VERSION" \
    --notes-file "$NOTES" \
    --latest

# Each app reads its list from this address. The list must name the new version, and the disk
# image that it names must exist.
for pair in "haven-appcast.xml:Haven.dmg" "portal-appcast.xml:Portal.dmg"; do
    list="${pair%%:*}"
    image="${pair##*:}"
    if ! curl -fsSL --retry 5 --retry-delay 3 --retry-all-errors "https://github.com/$REPOSITORY/releases/latest/download/$list" | grep -q "<sparkle:shortVersionString>$VERSION<"; then
        echo "Warning: $list of the newest release on GitHub does not name version $VERSION."
    fi
    if ! curl -fsSLI -o /dev/null "https://github.com/$REPOSITORY/releases/download/v$VERSION/$image"; then
        echo "Warning: $image of v$VERSION does not download."
    fi
done

echo "Published https://github.com/$REPOSITORY/releases/tag/v$VERSION"

# The release is public now. So a problem with Homebrew does not make the release fail.
"$ROOT/Config/homebrew.sh" "$VERSION" \
    || echo "Warning: Homebrew does not have Portal and Haven $VERSION yet. Run: Config/homebrew.sh $VERSION"

# The folder takes more than 5 GB, and GitHub has the files of the release. Nobody can make the same debug
# symbols again.
if [ "$SENTRY_HAS_THE_SYMBOLS" = "yes" ]; then
    rm -rf "$WORK"
else
    echo "The debug symbols are in the archives of $WORK/build. Delete $WORK when Sentry has them."
fi
