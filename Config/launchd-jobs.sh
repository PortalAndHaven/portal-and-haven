#!/bin/bash
# Xcode runs this before it signs the app. It writes the launchd job of havend into the app, with
# a name that follows the bundle id of the app. So Haven Dev has a job of its own next to the
# installed Haven. LaunchServices/daemon.plist holds the other keys of the job.

set -euo pipefail

FOLDER="$TARGET_BUILD_DIR/$CONTENTS_FOLDER_PATH/Library/LaunchAgents"
LABEL="$PRODUCT_BUNDLE_IDENTIFIER.daemon"
JOB="$FOLDER/$LABEL.plist"

mkdir -p "$FOLDER"
find "$FOLDER" -name '*.plist' ! -name "$LABEL.plist" -delete
cp "$SRCROOT/LaunchServices/daemon.plist" "$JOB"

/usr/libexec/PlistBuddy \
    -c "Set :Label $LABEL" \
    -c "Set :AssociatedBundleIdentifiers:0 $PRODUCT_BUNDLE_IDENTIFIER" \
    "$JOB"
