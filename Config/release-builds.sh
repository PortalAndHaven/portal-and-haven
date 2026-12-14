#!/bin/bash
# Builds the release apps: Haven and Portal for the Mac with the signature "Developer ID", and
# Portal for the iPhone for the registered devices of the developer team. Each one uses the
# Production environment of iCloud. Portal for the iPhone uses the production push service.
#
# Usage: Config/release-builds.sh <output folder> [haven] [portal] [iphone]
# Without a name it builds the three. The output folder gets Haven.zip, Portal.zip and
# Portal.ipa, and one archive for each app with its debug symbols.
# DERIVED_DATA=<folder> chooses the build folder of Xcode. The standard is a folder in the
# output folder.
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
    "$LSREGISTER" -u "$1" > /dev/null 2>&1 || true
    if [ -e "$1" ]; then
        rm -rf "$1"
    fi
}

archive() {
    local scheme="$1" destination="$2"
    echo "Archive $scheme..."
    rm -rf "$OUT/$scheme.xcarchive" "$OUT/$scheme-export"
    quiet xcodebuild archive -project "$PROJECT" -scheme "$scheme" -configuration Release \
        -destination "$destination" -archivePath "$OUT/$scheme.xcarchive" \
        -derivedDataPath "$DERIVED" -allowProvisioningUpdates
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

iphone_app() {
    archive PortalPhone "generic/platform=iOS"
    export_archive PortalPhone ExportOptions-iPhone.plist

    rm -f "$OUT/Portal.ipa"
    mv "$OUT/PortalPhone-export/Portal.ipa" "$OUT/Portal.ipa"
    local unpacked
    unpacked="$(mktemp -d -t release-build)"
    unzip -q "$OUT/Portal.ipa" -d "$unpacked"
    echo "Portal.ipa"
    summary "$unpacked/Payload/Portal.app"
    echo "  push service: $(entitlement "$unpacked/Payload/Portal.app" "aps-environment")"
    rm -rf "$unpacked"

    forget "$OUT/PortalPhone.xcarchive/Products/Applications/Portal.app"
    forget "$DERIVED/Build/Intermediates.noindex/ArchiveIntermediates/PortalPhone/InstallationBuildProductsLocation/Applications/Portal.app"
    echo "  ready: $OUT/Portal.ipa"
}

for name in "$@"; do
    case "$name" in
        haven) mac_app Haven ;;
        portal) mac_app Portal ;;
        iphone) iphone_app ;;
        *) echo "No such app: $name. Use haven, portal or iphone." >&2; exit 2 ;;
    esac
done
