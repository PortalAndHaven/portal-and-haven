#!/bin/bash
# Builds the release apps: Haven and Portal for the Mac with the signature "Developer ID", and
# Portal for the iPhone for the registered devices of the developer team. Each one uses the
# Production environment of iCloud. Portal for the iPhone uses the production push service.
#
# Usage: Config/release-builds.sh <output folder> [haven] [portal] [iphone] [testflight]
# Without a name it builds the first three. The output folder gets Haven.zip, Portal.zip and
# Portal.ipa, and one archive for each app with its debug symbols. The name testflight gives
# Portal-TestFlight.ipa, which only App Store Connect takes: see Config/testflight.sh.
# DERIVED_DATA=<folder> chooses the build folder of Xcode. The standard is a folder in the
# output folder.
# VERSION=<version> and BUILD_NUMBER=<number> give each app that version and that build number.
# Without them, an app gets the values of the project. Config/release.sh sets the two.
#
# The developer team comes from Config/Signing.local.xcconfig. Xcode makes each signing profile
# itself, so Xcode must have the login of the developer account.
#
# A debug build keeps the Development environment of iCloud. Xcode writes the Production
# environment into the app when it exports an archive for distribution.
#
# macOS knows each app that Xcode builds as an app that can open. Two apps with one bundle id
# confuse macOS: a link can then open the copy in the build folder. So this script packs each
# Mac app in a zip file, takes the record of each loose copy from macOS and deletes that copy.

set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="${1:?Give the output folder}"
shift
mkdir -p "$OUT"
OUT="$(cd "$OUT" && pwd)"
DERIVED="${DERIVED_DATA:-$OUT/DerivedData}"
PROJECT="$ROOT/PortalAndHaven.xcodeproj"
LSREGISTER=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister

if [ "$#" -eq 0 ]; then
    set -- haven portal iphone
fi

# Xcode prints each step of a build. Only the last lines matter when a build fails.
quiet() {
    local log
    log="$(mktemp -t release-build)"
    if ! "$@" > "$log" 2>&1; then
        tail -40 "$log"
        rm -f "$log"
        return 1
    fi
    rm -f "$log"
}

forget() {
    if [ -e "$1" ]; then
        # An app can hold a second app, such as the updater of Sparkle. macOS knows that one too.
        find "$1" -depth -name "*.app" -exec "$LSREGISTER" -u {} \; > /dev/null 2>&1 || true
        rm -rf "$1"
    fi
    "$LSREGISTER" -u "$1" > /dev/null 2>&1 || true
}

archive() {
    local scheme="$1" destination="$2"
    echo "Archive $scheme..."
    rm -rf "$OUT/$scheme.xcarchive" "$OUT/$scheme-export"
    local version=()
    if [ -n "${VERSION:-}" ]; then
        version+=("MARKETING_VERSION=$VERSION")
    fi
    if [ -n "${BUILD_NUMBER:-}" ]; then
        version+=("CURRENT_PROJECT_VERSION=$BUILD_NUMBER")
    fi
    # The bash of macOS reads an empty list as a variable that is not set.
    quiet xcodebuild archive -project "$PROJECT" -scheme "$scheme" -configuration Release \
        -destination "$destination" -archivePath "$OUT/$scheme.xcarchive" \
        -derivedDataPath "$DERIVED" -allowProvisioningUpdates ${version[@]+"${version[@]}"}
}

export_archive() {
    local scheme="$1" options="$2"
    echo "Export $scheme..."
    quiet xcodebuild -exportArchive -archivePath "$OUT/$scheme.xcarchive" \
        -exportPath "$OUT/$scheme-export" -exportOptionsPlist "$ROOT/Config/$options" \
        -allowProvisioningUpdates
}

entitlement() {
    codesign -d --entitlements - --xml "$1" 2> /dev/null | plutil -extract "$2" raw -o - - 2> /dev/null || echo "none"
}

summary() {
    local app="$1"
    codesign --verify --deep --strict "$app"
    # awk reads each line. A filter that stops at the first match ends codesign with an error.
    codesign -dvv "$app" 2>&1 | awk '/^Authority=/ && !found { sub(/^Authority=/, "  signature: "); print; found = 1 }'
    echo "  iCloud environment: $(entitlement "$app" "com\.apple\.developer\.icloud-container-environment")"
}

mac_app() {
    local scheme="$1"
    archive "$scheme" "generic/platform=macOS"
    export_archive "$scheme" ExportOptions-Mac.plist

    local app="$OUT/$scheme-export/$scheme.app"
    echo "$scheme.app"
    summary "$app"
    rm -f "$OUT/$scheme.zip"
    ditto -c -k --keepParent "$app" "$OUT/$scheme.zip"

    forget "$app"
    forget "$OUT/$scheme.xcarchive/Products/Applications/$scheme.app"
    forget "$DERIVED/Build/Intermediates.noindex/ArchiveIntermediates/$scheme/InstallationBuildProductsLocation/Applications/$scheme.app"
    echo "  ready: $OUT/$scheme.zip"
}

# Gives App Store Connect the archive that the export just checked, with the login of Xcode.
upload_to_testflight() {
    # The build read the files of this folder for some minutes.
    if ! "$ROOT/Config/check-release-folder.sh" "${RELEASE_COMMIT:-}"; then
        echo "The folder changed during the build. Nothing is uploaded."
        exit 1
    fi
    local options
    options="$(mktemp -t release-build)"
    cp "$ROOT/Config/ExportOptions-TestFlight.plist" "$options"
    plutil -replace destination -string upload "$options"
    echo "Upload to App Store Connect..."
    quiet xcodebuild -exportArchive -archivePath "$OUT/PortalPhone.xcarchive" \
        -exportPath "$OUT/PortalPhone-upload" -exportOptionsPlist "$options" -allowProvisioningUpdates
    rm -f "$options"
}

iphone_app() {
    local options="$1" package="$2"
    archive PortalPhone "generic/platform=iOS"
    export_archive PortalPhone "$options"

    rm -f "$OUT/$package"
    mv "$OUT/PortalPhone-export/Portal.ipa" "$OUT/$package"
    local unpacked
    unpacked="$(mktemp -d -t release-build)"
    unzip -q "$OUT/$package" -d "$unpacked"
    echo "$package"
    summary "$unpacked/Payload/Portal.app"
    echo "  push service: $(entitlement "$unpacked/Payload/Portal.app" "aps-environment")"
    rm -rf "$unpacked"

    if [ "$package" = "Portal-TestFlight.ipa" ] && [ "${UPLOAD_TO_TESTFLIGHT:-no}" = "yes" ]; then
        upload_to_testflight
    fi

    forget "$OUT/PortalPhone.xcarchive/Products/Applications/Portal.app"
    forget "$DERIVED/Build/Intermediates.noindex/ArchiveIntermediates/PortalPhone/InstallationBuildProductsLocation/Applications/Portal.app"
    echo "  ready: $OUT/$package"
}

for name in "$@"; do
    case "$name" in
        haven) mac_app Haven ;;
        portal) mac_app Portal ;;
        iphone) iphone_app ExportOptions-iPhone.plist Portal.ipa ;;
        testflight) iphone_app ExportOptions-TestFlight.plist Portal-TestFlight.ipa ;;
        *) echo "No such app: $name. Use haven, portal, iphone or testflight." >&2; exit 2 ;;
    esac
done
