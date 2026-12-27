#!/bin/bash
# v1.11: the visible version always comes from ../VERSION, so project.yml can never fall back to a stale value.
V=$(tr -d "[:space:]" < "$SRCROOT/../VERSION")
P="$TARGET_BUILD_DIR/$INFOPLIST_PATH"
if [ -n "$V" ] && [ -f "$P" ]; then
  /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $V" "$P" && echo "TemkarKeys version from VERSION: $V"
fi
