#!/bin/bash
# Xcode runs this before it signs the app. It copies the adapters of the AI tools into the
# resources of the app. An adapter has hidden folders, such as the `.claude-plugin` of a plugin of
# Claude Code. A resource phase of Xcode puts each file in one folder and loses that structure.

set -euo pipefail

FOLDER="$TARGET_BUILD_DIR/$UNLOCALIZED_RESOURCES_FOLDER_PATH/Adapters"

rm -rf "$FOLDER"
mkdir -p "$FOLDER"
cp -R "$SRCROOT/Adapters/." "$FOLDER/"
find "$FOLDER" -name .DS_Store -delete
