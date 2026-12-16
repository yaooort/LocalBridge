#!/bin/zsh
set -euo pipefail
TASK_ROOT="${0:A:h:h}"
cd "$TASK_ROOT"
TASK_CONFIGURATION="${CONFIGURATION:-release}"
TASK_IDENTITY="${SIGNING_IDENTITY:--}"
TASK_ARCHITECTURES=(arm64 x86_64)
TASK_BIN_PATHS=()
for TASK_ARCH in "${TASK_ARCHITECTURES[@]}"; do
    TASK_TRIPLE="${TASK_ARCH}-apple-macosx14.0"
    swift build -c "$TASK_CONFIGURATION" --triple "$TASK_TRIPLE"
    TASK_BIN_PATHS+=("$(swift build -c "$TASK_CONFIGURATION" --triple "$TASK_TRIPLE" --show-bin-path)")
done
TASK_APP_PATH="$TASK_ROOT/dist/LocalBridge.app"
mkdir -p "$TASK_APP_PATH/Contents/MacOS" "$TASK_APP_PATH/Contents/Resources"
for TASK_EXECUTABLE in LocalBridge LocalBridgeAskPass; do
    TASK_INPUTS=()
    for TASK_BIN_PATH in "${TASK_BIN_PATHS[@]}"; do
        TASK_INPUTS+=("$TASK_BIN_PATH/$TASK_EXECUTABLE")
    done
    xcrun lipo -create "${TASK_INPUTS[@]}" -output "$TASK_APP_PATH/Contents/MacOS/$TASK_EXECUTABLE"
    xcrun lipo "$TASK_APP_PATH/Contents/MacOS/$TASK_EXECUTABLE" -verify_arch arm64 x86_64
done
cp "$TASK_ROOT/Resources/Info.plist" "$TASK_APP_PATH/Contents/Info.plist"
TASK_ICONSET="$TASK_ROOT/.build/AppIcon.iconset"
mkdir -p "$TASK_ICONSET"
xcrun swift "$TASK_ROOT/Scripts/MakeIcon.swift" "$TASK_ROOT/.build/AppIcon.png"
for TASK_SIZE in 16 32 128 256 512; do
    sips -z "$TASK_SIZE" "$TASK_SIZE" "$TASK_ROOT/.build/AppIcon.png" --out "$TASK_ICONSET/icon_${TASK_SIZE}x${TASK_SIZE}.png" >/dev/null
    TASK_RETINA_SIZE=$((TASK_SIZE * 2))
    sips -z "$TASK_RETINA_SIZE" "$TASK_RETINA_SIZE" "$TASK_ROOT/.build/AppIcon.png" --out "$TASK_ICONSET/icon_${TASK_SIZE}x${TASK_SIZE}@2x.png" >/dev/null
done
iconutil -c icns "$TASK_ICONSET" -o "$TASK_APP_PATH/Contents/Resources/AppIcon.icns"
TASK_SIGN_OPTIONS=(--force --sign "$TASK_IDENTITY" --options runtime)
if [ "$TASK_IDENTITY" = "-" ]; then
    TASK_SIGN_OPTIONS+=(--timestamp=none)
else
    TASK_SIGN_OPTIONS+=(--timestamp)
fi
codesign "${TASK_SIGN_OPTIONS[@]}" "$TASK_APP_PATH/Contents/MacOS/LocalBridgeAskPass"
codesign "${TASK_SIGN_OPTIONS[@]}" "$TASK_APP_PATH"
codesign --verify --deep --strict "$TASK_APP_PATH"
printf 'Built: %s\n' "$TASK_APP_PATH"
