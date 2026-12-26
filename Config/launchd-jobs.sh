#!/bin/bash
# Xcode runs this before it signs the app. It writes the two launchd jobs into the app: the job of
# havend, which runs as the user, and the job of the helper, which runs as an administrator. Their
# names follow the bundle id of the app. So Haven Dev has jobs of its own next to the installed
# Haven. The files in LaunchServices hold the other keys of the jobs.

set -euo pipefail

LIBRARY="$TARGET_BUILD_DIR/$CONTENTS_FOLDER_PATH/Library"

write_job() {
    local folder="$LIBRARY/$1" label="$PRODUCT_BUNDLE_IDENTIFIER.$2" source="$SRCROOT/LaunchServices/$2.plist"
    local job="$folder/$label.plist"

    mkdir -p "$folder"
    find "$folder" -name '*.plist' ! -name "$label.plist" -delete
    cp "$source" "$job"

    /usr/libexec/PlistBuddy \
        -c "Set :Label $label" \
        -c "Set :AssociatedBundleIdentifiers:0 $PRODUCT_BUNDLE_IDENTIFIER" \
        "$job"
}

write_job LaunchAgents daemon
write_job LaunchDaemons helper

HELPER="$PRODUCT_BUNDLE_IDENTIFIER.helper"
/usr/libexec/PlistBuddy \
    -c "Delete :MachServices" \
    -c "Add :MachServices dict" \
    -c "Add :MachServices:$HELPER bool true" \
    "$LIBRARY/LaunchDaemons/$HELPER.plist"
