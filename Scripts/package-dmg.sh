#!/bin/zsh
set -euo pipefail
TASK_ROOT="${0:A:h:h}"
cd "$TASK_ROOT"
if [ "${SKIP_BUILD:-0}" != "1" ]; then
    "$TASK_ROOT/Scripts/build.sh"
fi
TASK_APP_PATH="$TASK_ROOT/dist/LocalBridge.app"
codesign --verify --deep --strict --all-architectures "$TASK_APP_PATH"
if [ "${ALLOW_UNNOTARIZED:-0}" != "1" ]; then
    TASK_SIGNATURE="$(codesign -dv --verbose=4 "$TASK_APP_PATH" 2>&1)"
    if [[ "$TASK_SIGNATURE" != *"Authority=Developer ID Application:"* ]]; then
        printf 'Release packaging requires a Developer ID Application signature.\n' >&2
        exit 1
    fi
    xcrun stapler validate "$TASK_APP_PATH"
    xcrun syspolicy_check distribution "$TASK_APP_PATH"
fi
TASK_VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$TASK_ROOT/Resources/Info.plist")"
TASK_DMG_PATH="$TASK_ROOT/dist/LocalBridge-${TASK_VERSION}-universal.dmg"
TASK_STAGE="$(mktemp -d "$TASK_ROOT/.build/dmg-stage.XXXXXX")"
trap 'rm -rf "$TASK_STAGE"' EXIT
ditto "$TASK_APP_PATH" "$TASK_STAGE/LocalBridge.app"
ln -s /Applications "$TASK_STAGE/Applications"
cp "$TASK_ROOT/Resources/安装说明.txt" "$TASK_STAGE/安装说明.txt"
sed -i '' "1s/.*/LocalBridge $TASK_VERSION/" "$TASK_STAGE/安装说明.txt"
hdiutil create \
    -volname LocalBridge \
    -srcfolder "$TASK_STAGE" \
    -fs HFS+ \
    -format UDZO \
    -imagekey zlib-level=9 \
    -ov "$TASK_DMG_PATH"
hdiutil verify "$TASK_DMG_PATH"
shasum -a 256 "$TASK_DMG_PATH" | sed "s|$TASK_ROOT/dist/||" > "$TASK_DMG_PATH.sha256"
printf 'Packaged: %s\n' "$TASK_DMG_PATH"
